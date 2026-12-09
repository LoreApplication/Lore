-- 20261208091000_report_block.sql
--
-- Report and block (CB-32).
--
-- NOAH: NOT APPLIED. Nothing in the app or CI runs this file. Paste the whole
-- file into the Supabase SQL editor and run it as postgres (the editor's
-- default). The steps, the checks and a two-account test are in
-- docs/report-block.md.
--
-- It is one transaction: if any statement fails, nothing changes. It is safe
-- to run again. The last thing it does is print a checklist; every line of
-- that checklist should say "ok" (see "Reading the checklist" in the doc).
-- If it stops with "canceling statement due to lock timeout", the database
-- was busy for a moment: nothing changed, run it again.
--
-- Until this is applied the app still works: Report answers "Reporting isn't
-- switched on yet." and Block answers "Blocking isn't switched on yet."
--
-- What it creates
--   * public.blocks    who has blocked whom. You can read, add and remove only
--                      your own blocks. Nobody can see who blocked them.
--   * public.reports   reports of a night, a comment or an account. Write-only
--                      for the app: people can send a report and can never read
--                      one back, not even their own. Read them in the dashboard.
--   * lore_private     a schema the API does not expose, holding the yes/no
--                      helpers the rules below call. Because it is not exposed,
--                      nobody can call them to ask "has X blocked Y?".
--
-- What a block does (both ways, whoever did the blocking)
--   * Removes the follows between the two people, and stops either of them
--     following the other again.                       (trigger on follows)
--   * Stops either of them tagging the other.          (trigger on night_tags)
--   * Hides each one's nights, stops and photos from the other.
--   * Hides each one's tags, likes and comments from the other, and hides a
--     blocked person's tag, like or comment on the blocker's night from
--     everyone, so it does not linger where the blocker can't see it.
--   * Stops either of them liking or commenting on the other's nights.
--   Unblocking removes the block and brings hidden things back. It does not
--   bring the follows back.
--
-- How the hiding is done
--   RESTRICTIVE policies. Postgres ANDs a restrictive policy with every other
--   policy on the table, so these narrow what the existing rules allow and can
--   never widen them. No existing policy is dropped or changed, no grant is
--   revoked, and row level security is not switched on or off for any table
--   this file did not create. The only policies and triggers this file drops
--   are its own, by exact name, so a re-run applies any edit made to them.
--
-- Three things to know
--   * A policy only works on a table that has row level security ON. This file
--     does not switch it on for nights, stops, night_photos or follows; that is
--     20261208050000_rls_policies.sql. If it is off, the checklist says
--     "NOT ENFORCED" for that table.
--   * night_tags, night_likes and night_comments do not have to exist. Their
--     rules are skipped if the table is not there, and the checklist says
--     "SKIPPED". Run this file again after you apply that table's migration.
--   * An OLDER copy of 20261208050000_rls_policies.sql drops every policy on
--     nights, stops, night_photos and follows, including the ones below. The
--     copy in this PR leaves them alone. If you ever run an older copy, run
--     this file again straight after.
--
-- Nothing is revoked from service_role. The dashboard uses that role, and this
-- file grants it the new tables and functions explicitly.

begin;

-- Adding a rule to a table needs a brief exclusive lock on it. If something
-- else is holding that table, give up after five seconds instead of making
-- the app wait behind this file. Nothing is changed; run the file again.
set local lock_timeout = '5s';

-- 0. Preconditions ------------------------------------------------------------
do $$
declare
  t text;
  c text[];
begin
  foreach t in array array['users', 'follows', 'nights', 'stops', 'night_photos'] loop
    if to_regclass('public.' || t) is null then
      raise exception 'public.% is missing; this migration expects it', t;
    end if;
  end loop;

  foreach c slice 1 in array array[
    ['users', 'id'], ['nights', 'id'], ['nights', 'user_id'], ['stops', 'night_id'],
    ['night_photos', 'night_id'], ['follows', 'follower_id'], ['follows', 'following_id']
  ] loop
    if not exists (select 1 from pg_attribute a
                   where a.attrelid = to_regclass('public.' || c[1])
                     and a.attname = c[2]
                     and a.attnum > 0
                     and not a.attisdropped
                     and a.atttypid = 'uuid'::regtype) then
      raise exception 'public.%.% is missing or is not a uuid; the block rules expect a uuid', c[1], c[2];
    end if;
  end loop;

  -- The helpers below are SECURITY DEFINER: they read blocks, nights and
  -- follows as whoever runs this file, so that role must get past RLS.
  if not exists (select 1 from pg_roles where rolname = current_user and (rolsuper or rolbypassrls))
     and exists (select 1 from pg_tables
                 where schemaname = 'public'
                   and tablename in ('users', 'follows', 'nights')
                   and tableowner <> current_user) then
    raise exception 'Run this as postgres (the SQL editor''s default), not %', current_user;
  end if;
end $$;


-- 1. A schema the API does not expose -------------------------------------------
-- PostgREST only serves the schemas listed under Settings > API > Exposed
-- schemas (public by default). Never add lore_private to that list.
create schema if not exists lore_private;
revoke all on schema lore_private from public, anon;
grant usage on schema lore_private to authenticated, service_role;


-- 2. Tables -----------------------------------------------------------------------
-- blocks: one row per "blocker has blocked blocked". The foreign keys point at
-- auth.users, not public.users, so the API sees no relationship through this
-- table, and the rows go when either account is deleted.
create table if not exists public.blocks (
  blocker_id uuid not null,
  blocked_id uuid not null,
  created_at timestamptz not null default now(),
  constraint blocks_pkey primary key (blocker_id, blocked_id),
  constraint blocks_blocker_id_fkey
    foreign key (blocker_id) references auth.users (id) on delete cascade,
  constraint blocks_blocked_id_fkey
    foreign key (blocked_id) references auth.users (id) on delete cascade,
  constraint blocks_not_self check (blocker_id <> blocked_id)
);

-- "Who has blocked this person" (the primary key covers the other direction).
create index if not exists blocks_blocked_id_idx on public.blocks (blocked_id, blocker_id);

-- reports: one row per report. The target_* columns have no foreign keys on
-- purpose, so a report outlives the night, comment or account it is about.
-- They are also not called night_id or user_id on purpose: the delete-account
-- function clears every table that has columns with those names, and a person
-- must not be able to erase the reports about them by deleting their account.
create table if not exists public.reports (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  -- Who sent it. Set by the trigger below, never by the app. Becomes null if
  -- the reporter later deletes their account; the report stays.
  reporter_id uuid,
  target_type text not null,
  -- The account behind the reported thing. For a night or a comment the
  -- trigger looks it up; the app's value is ignored.
  target_user_id uuid,
  target_night_id uuid,
  target_comment_id uuid,
  reason text not null,
  note text,
  -- The night's title or the comment's text when the report was sent, so
  -- there is something to review even if it is deleted afterwards.
  snapshot text,
  -- For the reviewer. Edit these in the dashboard; the app cannot.
  status text not null default 'open',
  reviewed_at timestamptz,
  review_note text,
  constraint reports_reporter_id_fkey
    foreign key (reporter_id) references auth.users (id) on delete set null,
  constraint reports_target_type_check check (target_type in ('night', 'comment', 'user')),
  constraint reports_reason_check check (reason in ('spam', 'harassment', 'inappropriate', 'other')),
  constraint reports_note_check check (note is null or char_length(note) <= 1000),
  constraint reports_status_check check (status in ('open', 'reviewed', 'actioned', 'dismissed')),
  constraint reports_target_check check (
    (target_type = 'night' and target_night_id is not null)
    or (target_type = 'comment' and target_comment_id is not null)
    or (target_type = 'user' and target_user_id is not null)
  )
);

-- One open report per person per thing: a second tap on Report is refused
-- (the app treats that as "already reported").
create unique index if not exists reports_one_open_per_target
  on public.reports (reporter_id, target_type,
                     (coalesce(target_comment_id, target_night_id, target_user_id)))
  where status = 'open';

create index if not exists reports_reporter_id_created_at_idx
  on public.reports (reporter_id, created_at desc);
create index if not exists reports_status_created_at_idx
  on public.reports (status, created_at desc);
create index if not exists reports_target_user_id_idx on public.reports (target_user_id);


-- 3. Table privileges -----------------------------------------------------------
-- New tables aren't granted to authenticated by default in this project, so
-- without these the app gets "permission denied" even though the policies
-- allow the call. Start the client roles from nothing so a re-run ends in the
-- same place, then grant back only what the app uses. Never anon.
revoke all on table public.blocks, public.reports from public, anon, authenticated;

-- blocks: read and remove your own; add one by naming the two ids. No UPDATE,
-- and created_at cannot be set from the app.
grant select, delete on public.blocks to authenticated;
grant insert (blocker_id, blocked_id) on public.blocks to authenticated;

-- reports: INSERT only, and only these columns. No SELECT, UPDATE or DELETE,
-- so the app can never read a report back or change one.
grant insert (target_type, target_user_id, target_night_id, target_comment_id, reason, note)
  on public.reports to authenticated;

-- The dashboard connects as service_role.
grant all on table public.blocks, public.reports to service_role;

alter table public.blocks enable row level security;
alter table public.reports enable row level security;


-- 4. Helpers ----------------------------------------------------------------------
-- SECURITY DEFINER so they read blocks and nights as the table owner: the
-- caller's own policies would only show the blocks the caller made, never the
-- ones made against them. Each returns yes or no and nothing else.

-- Is there a block between these two accounts, in either direction?
create or replace function lore_private.block_between(p_a uuid, p_b uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select exists (
    select 1
    from public.blocks b
    where (b.blocker_id = p_a and b.blocked_id = p_b)
       or (b.blocker_id = p_b and b.blocked_id = p_a)
  );
$$;

-- Is there a block between this account and the owner of this night?
create or replace function lore_private.night_blocked_for(p_night_id uuid, p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select exists (
    select 1
    from public.nights n
    where n.id = p_night_id
      and lore_private.block_between(n.user_id, p_user)
  );
$$;

-- Policies run as the caller, so authenticated needs EXECUTE. service_role
-- gets it too, for the dashboard.
revoke all on function lore_private.block_between(uuid, uuid) from public, anon;
revoke all on function lore_private.night_blocked_for(uuid, uuid) from public, anon;
grant execute on function lore_private.block_between(uuid, uuid) to authenticated, service_role;
grant execute on function lore_private.night_blocked_for(uuid, uuid) to authenticated, service_role;


-- 5. blocks: rules and what a new block does --------------------------------------
drop policy if exists blocks_select_own on public.blocks;
create policy blocks_select_own on public.blocks
  for select to authenticated
  using (blocker_id = (select auth.uid()));

drop policy if exists blocks_insert_own on public.blocks;
create policy blocks_insert_own on public.blocks
  for insert to authenticated
  with check (blocker_id = (select auth.uid()) and blocked_id <> blocker_id);

drop policy if exists blocks_delete_own on public.blocks;
create policy blocks_delete_own on public.blocks
  for delete to authenticated
  using (blocker_id = (select auth.uid()));

-- A new block removes the follows between the two people. SECURITY DEFINER
-- because the blocker may not delete the other person's follow themselves.
create or replace function lore_private.blocks_remove_follows()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  delete from public.follows f
  where (f.follower_id = new.blocker_id and f.following_id = new.blocked_id)
     or (f.follower_id = new.blocked_id and f.following_id = new.blocker_id);
  return null;
end $$;

revoke all on function lore_private.blocks_remove_follows() from public, anon, authenticated;

drop trigger if exists blocks_remove_follows on public.blocks;
create trigger blocks_remove_follows
  after insert on public.blocks
  for each row execute function lore_private.blocks_remove_follows();


-- 6. No following across a block ----------------------------------------------------
-- A trigger, not a policy, so it holds whether or not RLS is on for follows,
-- for every way a follow can be written (the app, redeem_invite, the
-- dashboard), and so nothing that rebuilds the follows policies can drop it.
-- 42501 is the same code an RLS refusal uses; the app shows one plain line.
--
-- A signed-in person may only write a follow of their own, and someone using
-- the app's key without signing in may not write one at all. Both are refused
-- here, with the same words, before the block list is looked at. This trigger
-- runs before the follows policies, so without that check anyone could send a
-- follow in someone else's name and read from the answer whether those two
-- people have a block between them. The not-signed-in half matters until
-- 20261208050000_rls_policies.sql is applied: before that, the key inside the
-- app can be enough to write to follows. The app and redeem_invite only ever
-- write the caller's own follow, signed in. The dashboard and the SQL editor
-- are neither signed in nor anonymous, and are not affected by that check.
create or replace function lore_private.follows_block_guard()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if (v_uid is not null or coalesce(auth.jwt() ->> 'role', '') = 'anon')
     and new.follower_id is distinct from v_uid then
    raise exception 'You can''t follow this account.' using errcode = '42501';
  end if;
  if lore_private.block_between(new.follower_id, new.following_id) then
    raise exception 'You can''t follow this account.' using errcode = '42501';
  end if;
  return new;
end $$;

revoke all on function lore_private.follows_block_guard() from public, anon, authenticated;

drop trigger if exists blocks_no_follow on public.follows;
create trigger blocks_no_follow
  before insert or update on public.follows
  for each row execute function lore_private.follows_block_guard();


-- 7. Blocked people's nights, stops and photos are hidden ------------------------------
-- Your own rows always pass. Everything else passes unless there is a block
-- between you and the night's owner.
drop policy if exists blocks_hide_nights on public.nights;
create policy blocks_hide_nights on public.nights
  as restrictive
  for select to authenticated
  using (
    user_id = (select auth.uid())
    or not lore_private.block_between((select auth.uid()), user_id)
  );

drop policy if exists blocks_hide_stops on public.stops;
create policy blocks_hide_stops on public.stops
  as restrictive
  for select to authenticated
  using (not lore_private.night_blocked_for(night_id, (select auth.uid())));

drop policy if exists blocks_hide_night_photos on public.night_photos;
create policy blocks_hide_night_photos on public.night_photos
  as restrictive
  for select to authenticated
  using (not lore_private.night_blocked_for(night_id, (select auth.uid())));


-- 8. Tags (only if friend-tagging has created night_tags) ------------------------------
-- The guard function is created either way; it is only attached if the table
-- exists. It SKIPS a blocked tag instead of failing: the app saves a night's
-- tags in one request, and one blocked name must not lose the others.
--
-- A tag written in someone else's name is passed straight on without looking
-- at the block list: the night_tags insert rule refuses it either way. This
-- trigger runs before that rule, so checking blocks first would let anyone
-- learn whether two other people have a block between them.
create or replace function lore_private.night_tags_block_guard()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if auth.uid() is not null and new.tagged_by is distinct from auth.uid() then
    return new;
  end if;
  if lore_private.block_between(new.tagged_by, new.tagged_user_id) then
    return null;
  end if;
  return new;
end $$;

revoke all on function lore_private.night_tags_block_guard() from public, anon, authenticated;

do $$
begin
  if to_regclass('public.night_tags') is null then
    raise notice 'public.night_tags does not exist; its block rules are skipped. Run this file again after it is created.';
    return;
  end if;

  if (select count(*) from information_schema.columns c
      where c.table_schema = 'public' and c.table_name = 'night_tags'
        and c.column_name in ('night_id', 'tagged_user_id', 'tagged_by')) <> 3 then
    raise exception 'public.night_tags lacks night_id, tagged_user_id or tagged_by; the block rules expect them';
  end if;

  drop trigger if exists blocks_no_tag on public.night_tags;
  create trigger blocks_no_tag
    before insert or update on public.night_tags
    for each row execute function lore_private.night_tags_block_guard();

  -- A tag is hidden from you when you and the tagged person, or you and the
  -- tagger, have a block between you. It is hidden from everyone when the
  -- tagged person and the tagger have a block between them.
  drop policy if exists blocks_hide_night_tags on public.night_tags;
  create policy blocks_hide_night_tags on public.night_tags
    as restrictive
    for select to authenticated
    using (
      not lore_private.block_between((select auth.uid()), tagged_user_id)
      and not lore_private.block_between((select auth.uid()), tagged_by)
      and not lore_private.block_between(tagged_user_id, tagged_by)
    );
end $$;


-- 9. Likes and comments (only if their migration has created the tables) ----------------
-- A like or comment is hidden from you when there is a block between you and
-- its author, or between you and the night's owner. It is hidden from everyone
-- but its author when the author and the night's owner have a block between
-- them, so a blocked person's comment does not stay on the blocker's night
-- for their friends to read. You always still see your own rows, as the
-- likes-and-comments rules promise, so you can always remove them.
-- night_social_summary counts through these rules, so the counts drop too.
do $$
declare
  t text;
begin
  foreach t in array array['night_likes', 'night_comments'] loop
    if to_regclass('public.' || t) is null then
      raise notice 'public.% does not exist; its block rules are skipped. Run this file again after it is created.', t;
      continue;
    end if;

    if (select count(*) from information_schema.columns c
        where c.table_schema = 'public' and c.table_name = t
          and c.column_name in ('night_id', 'user_id') and c.udt_name = 'uuid') <> 2 then
      raise exception 'public.% lacks a uuid night_id or user_id; the block rules expect them', t;
    end if;

    execute format('drop policy if exists %I on public.%I', 'blocks_hide_' || t, t);
    execute format($p$
      create policy %I on public.%I
        as restrictive
        for select to authenticated
        using (
          user_id = (select auth.uid())
          or (not lore_private.block_between((select auth.uid()), user_id)
              and not lore_private.night_blocked_for(night_id, (select auth.uid()))
              and not lore_private.night_blocked_for(night_id, user_id))
        )
    $p$, 'blocks_hide_' || t, t);

    -- No liking or commenting on a night whose owner you have a block with.
    execute format('drop policy if exists %I on public.%I', 'blocks_no_write_' || t, t);
    execute format($p$
      create policy %I on public.%I
        as restrictive
        for insert to authenticated
        with check (not lore_private.night_blocked_for(night_id, user_id))
    $p$, 'blocks_no_write_' || t, t);
  end loop;
end $$;


-- 10. Photo files ----------------------------------------------------------------------
-- Night photos live in Storage under <owner id>/<night id>/... . This stops a
-- blocked person asking Storage for a signed link to the other person's files.
-- It narrows reads of the night-photos bucket only; every other bucket, and
-- your own folder, pass unchanged. Like every Storage read rule, it does
-- nothing while the bucket is public (see docs/security-rls.md).
do $$
begin
  drop policy if exists lore_blocks_hide_night_photos on storage.objects;
  create policy lore_blocks_hide_night_photos on storage.objects
    as restrictive
    for select to authenticated
    using (
      bucket_id <> 'night-photos'
      or (storage.foldername(name))[1] = (select auth.uid())::text
      or case
           when (storage.foldername(name))[1]
                ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
             then not lore_private.block_between((select auth.uid()),
                                                 ((storage.foldername(name))[1])::uuid)
           else true
         end
    );
exception when insufficient_privilege then
  raise warning 'Could not add the Storage rule (%). The checklist will say so.', sqlerrm;
end $$;


-- 11. reports: what a new report gets, and who may send one ------------------------------
-- Runs before every insert. For a signed-in person it fills in who sent the
-- report, looks up whose night or comment it is, keeps a copy of the title or
-- text, and refuses a report on yourself or more than 50 reports in a day.
-- From the dashboard (no signed-in person) the row is taken as written.
create or replace function lore_private.reports_before_insert()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_uid    uuid := auth.uid();
  v_owner  uuid;
  v_night  uuid;
  v_text   text;
begin
  if v_uid is null then
    return new;
  end if;

  if (select count(*) from public.reports r
      where r.reporter_id = v_uid and r.created_at > now() - interval '1 day') >= 50 then
    raise exception 'You''ve sent a lot of reports today. Try again tomorrow.';
  end if;

  new.reporter_id := v_uid;
  new.status := 'open';
  new.reviewed_at := null;
  new.review_note := null;
  new.snapshot := null;
  new.note := nullif(btrim(new.note), '');

  if new.target_type = 'night' then
    select n.user_id, n.title::text into v_owner, v_text
    from public.nights n
    where n.id = new.target_night_id;
    if v_owner is null then
      raise exception 'That night is no longer there.';
    end if;
    new.target_user_id := v_owner;
    new.target_comment_id := null;
    new.snapshot := left(v_text, 1000);

  elsif new.target_type = 'comment' then
    if to_regclass('public.night_comments') is null then
      raise exception 'Comments can''t be reported yet.';
    end if;
    -- Built as text because night_comments may not exist when this file runs.
    execute 'select c.user_id, c.night_id, c.body::text
             from public.night_comments c where c.id = $1'
      into v_owner, v_night, v_text
      using new.target_comment_id;
    if v_owner is null then
      raise exception 'That comment is no longer there.';
    end if;
    new.target_user_id := v_owner;
    new.target_night_id := v_night;
    new.snapshot := left(v_text, 1000);

  elsif new.target_type = 'user' then
    if not exists (select 1 from public.users u where u.id = new.target_user_id) then
      raise exception 'That account is no longer there.';
    end if;
    new.target_night_id := null;
    new.target_comment_id := null;
  end if;

  if new.target_user_id = v_uid then
    raise exception 'You can''t report yourself.';
  end if;

  return new;
end $$;

revoke all on function lore_private.reports_before_insert() from public, anon, authenticated;

drop trigger if exists reports_before_insert on public.reports;
create trigger reports_before_insert
  before insert on public.reports
  for each row execute function lore_private.reports_before_insert();

-- Only as yourself (the trigger above has already set reporter_id). There is
-- deliberately no SELECT, UPDATE or DELETE policy: reports are write-only.
drop policy if exists reports_insert_own on public.reports;
create policy reports_insert_own on public.reports
  for insert to authenticated
  with check (reporter_id = (select auth.uid()));


-- Let PostgREST see the new tables straight away.
notify pgrst, 'reload schema';

commit;


-- 12. The checklist ---------------------------------------------------------------------
-- The SQL editor shows this as the result of the run. Every line should say
-- "ok". The same query is in docs/report-block.md to run on its own any time.
with rules(ord, tbl, what, names) as (
  values
    (3, 'nights',         'Blocked people''s nights are hidden',   array['blocks_hide_nights']),
    (4, 'stops',          'Blocked people''s stops are hidden',    array['blocks_hide_stops']),
    (5, 'night_photos',   'Blocked people''s photos are hidden',   array['blocks_hide_night_photos']),
    (7, 'night_tags',     'Blocked people''s tags are hidden',     array['blocks_hide_night_tags']),
    (9, 'night_likes',    'Blocked people''s likes are hidden',    array['blocks_hide_night_likes', 'blocks_no_write_night_likes']),
    (10, 'night_comments', 'Blocked people''s comments are hidden', array['blocks_hide_night_comments', 'blocks_no_write_night_comments'])
)
select x."check", x.result
from (
  select 1 as ord, 'Blocks table' as "check",
         case when (select c.relrowsecurity from pg_class c where c.oid = to_regclass('public.blocks'))
              then 'ok' else 'MISSING: run this file again' end as result
  union all
  select 2, 'Reports table',
         case when (select c.relrowsecurity from pg_class c where c.oid = to_regclass('public.reports'))
              then 'ok' else 'MISSING: run this file again' end
  union all
  select r.ord, r.what,
         case
           when to_regclass('public.' || r.tbl) is null
             then 'SKIPPED: public.' || r.tbl || ' does not exist yet. Run this file again after its migration.'
           when (select count(*) from pg_policies p
                 where p.schemaname = 'public' and p.tablename = r.tbl
                   and p.policyname = any (r.names)) < cardinality(r.names)
             then 'MISSING: run this file again'
           when not (select c.relrowsecurity from pg_class c where c.oid = to_regclass('public.' || r.tbl))
             then 'NOT ENFORCED: row level security is off on public.' || r.tbl
                  || '. Apply 20261208050000_rls_policies.sql, then run this file again.'
           else 'ok'
         end
  from rules r
  union all
  select 6, 'Blocked people can''t follow each other',
         case when exists (select 1 from pg_trigger g
                           where g.tgrelid = to_regclass('public.follows')
                             and g.tgname = 'blocks_no_follow' and not g.tgisinternal)
              then 'ok' else 'MISSING: run this file again' end
  union all
  select 8, 'Blocked people can''t tag each other',
         case
           when to_regclass('public.night_tags') is null
             then 'SKIPPED: public.night_tags does not exist yet. Run this file again after its migration.'
           when exists (select 1 from pg_trigger g
                        where g.tgrelid = to_regclass('public.night_tags')
                          and g.tgname = 'blocks_no_tag' and not g.tgisinternal)
             then 'ok'
           else 'MISSING: run this file again'
         end
  union all
  select 11, 'Blocked people can''t open each other''s photo files',
         case when exists (select 1 from pg_policies p
                           where p.schemaname = 'storage' and p.tablename = 'objects'
                             and p.policyname = 'lore_blocks_hide_night_photos')
              then 'ok' else 'MISSING: the Storage rule was not added. Tell Ben.' end
) x
order by x.ord;
