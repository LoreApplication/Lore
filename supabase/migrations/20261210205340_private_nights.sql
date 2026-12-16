-- 20261209214700_private_nights.sql
--
-- Private ("Only me") nights.
--
-- NOT APPLIED. Nothing in the app, CI or an agent runs this file. Ben/Noah
-- applies it by hand in the Supabase SQL editor, as postgres (the editor's
-- default), after Ben's OK. The plain-English summary is docs/private-nights.md.
-- The audit is supabase/tests/private_nights_audit.sql (pgTAP; run it on a local
-- stack or a Supabase branch, never on live).
--
-- It is one transaction: if any statement fails, nothing changes. It is safe to
-- run again. It checks itself before it commits, then prints a checklist.
-- If it stops with "canceling statement due to lock timeout", the database was
-- busy for a moment: nothing changed, run it again.
--
-- What it adds
--   * nights.visibility   'public' (the default) or 'private'. Every existing
--                         night becomes 'public', so nothing changes for anyone
--                         until an owner switches a night to private. This is
--                         the column the app's "Only me" switch writes.
--   * lore_private.night_hidden_from_caller(uuid)
--                         yes/no: is this night private and NOT the caller's?
--                         SECURITY DEFINER (see section 2 for why), pinned
--                         search_path, reads auth.uid() itself, takes no user id.
--   * RESTRICTIVE policies so a private night, and everything under it, is
--     readable only by its owner:
--       nights, stops, night_photos, night_tags, night_likes, night_comments,
--       and photo / share-card files in Storage (night-photos, night-cards).
--     Postgres ANDs a restrictive policy with every other policy on the table,
--     so these can only hide more, never less. A 'public' night passes them
--     untouched, so every read that works today keeps working: followers,
--     tagged friends, blocks and private accounts behave exactly as before.
--   * Nobody but the owner can like or comment on a private night.
--   * compare_night(uuid): a non-owner comparing against a private night gets
--     no rows, and a participant's own linked night that is private is left out
--     for everyone but that participant.
--   * push_targets_for_night / push_targets_for_tag: return no devices for a
--     private night, so push-notify sends nothing about it to anyone. (Nobody
--     is ever pushed about their own night or their own tag.)
--   * lore_private.badge_metrics: a friend's private night no longer counts
--     toward YOUR Trailblazer / Tastemaker / Plus One. Your own private nights
--     still count toward your own badges.
--
-- What it does not do
--   * Drop or change any existing policy, revoke any existing grant, or switch
--     row level security on or off. The only policies it drops are its own, by
--     exact name, so a re-run applies any edit made to them.
--   * Revoke anything from service_role (the dashboard and push-notify use it;
--     it bypasses RLS and still sees every night).
--   * Touch authenticated's USAGE on schema lore_private. Existing policies,
--     and the new ones here, call lore_private functions; it is checked, never
--     revoked.
--   * Change any existing row except adding the new column with its default.
--   * Change the push webhook triggers (20261209060000_push_webhooks.sql). They
--     send only a row id; push-notify then asks push_targets_for_* who to
--     notify, and that answer is now empty for a private night.
--
-- Order. It expects every earlier file in supabase/migrations to be applied.
-- Three parts replace functions from other files, and are SKIPPED (the
-- checklist says so) if that function doesn't exist yet:
--     compare_night            20261209143834_compare_with_friends.sql
--     push_targets_for_*       20261208070100_device_tokens.sql
--     lore_private.badge_metrics  20261209180000_server_badges.sql
-- If any of those files is applied, or run again, AFTER this one, run this file
-- again straight after: theirs would put back the version without the
-- private-night check. The same goes for 20261208050000_rls_policies.sql, which
-- drops every policy on nights, stops and night_photos when it runs.
-- compare_night has a later, combined version: 20261209230000_compare_night_tagged.sql
-- (#129, applied AFTER this file). It has this file's private-night checks plus
-- the tagged friends who haven't ranked yet. If it is live, section 5 keeps it,
-- so running this file again never undoes it. This file still refuses to run if
-- the older 20261209194955 version (no private-night check) is live.
--
-- Photo links. While the night-photos and night-cards buckets are public,
-- anyone holding a file's public link can open it, private night or not. The
-- Storage rule here covers listing and signed links (the API); public links
-- skip row level security entirely. Making night-photos private is the manual
-- step in docs/security-rls.md.

begin;

-- Adding a column, a constraint or a rule needs a brief exclusive lock on the
-- table. If something else is holding it, give up after five seconds instead
-- of making the app wait behind this file. Nothing is changed; run it again.
set local lock_timeout = '5s';


-- 0. Preconditions ------------------------------------------------------------
do $$
declare
  t        text;
  c        text[];
  v_oids   oid[];
  v_bad    text;
  v_type   regtype;
  v_n      bigint;
begin
  foreach t in array array['users', 'follows', 'nights', 'stops', 'night_photos', 'night_tags'] loop
    if to_regclass('public.' || t) is null then
      raise exception 'public.% is missing; this migration expects it. Nothing was changed.', t;
    end if;
  end loop;

  foreach c slice 1 in array array[
    ['nights', 'id'], ['nights', 'user_id'], ['stops', 'night_id'],
    ['night_photos', 'night_id'], ['night_tags', 'night_id']
  ] loop
    if not exists (select 1 from pg_attribute a
                   where a.attrelid = to_regclass('public.' || c[1])
                     and a.attname = c[2]
                     and a.attnum > 0
                     and not a.attisdropped
                     and a.atttypid = 'uuid'::regtype) then
      raise exception 'public.%.% is missing or is not a uuid; the private-night rules expect a uuid. Nothing was changed.', c[1], c[2];
    end if;
  end loop;

  -- The helper in section 2 is SECURITY DEFINER: it reads nights as whoever
  -- runs this file, so that role must get past RLS on nights.
  if not exists (select 1 from pg_roles where rolname = current_user and (rolsuper or rolbypassrls))
     and exists (select 1 from pg_tables
                 where schemaname = 'public' and tablename = 'nights'
                   and tableowner <> current_user) then
    raise exception 'Run this as postgres (the SQL editor''s default), not %. Nothing was changed.', current_user;
  end if;

  if (select c2.relforcerowsecurity from pg_class c2 where c2.oid = 'public.nights'::regclass) then
    raise exception 'FORCE ROW LEVEL SECURITY is on for public.nights; the helper would be filtered too. Nothing was changed.';
  end if;

  -- The new policies call lore_private.night_hidden_from_caller, as the caller.
  if to_regnamespace('lore_private') is null then
    raise exception 'Schema lore_private is missing. Apply 20261208091000_report_block.sql first. Nothing was changed.';
  end if;
  if not has_schema_privilege('authenticated', 'lore_private', 'USAGE') then
    raise exception 'authenticated has no USAGE on schema lore_private. Apply 20261208091000_report_block.sql first. Nothing was changed.';
  end if;

  -- A policy only works on a table that has row level security ON. If it is
  -- off, a private night would not be private: refuse rather than pretend.
  foreach t in array array['nights', 'stops', 'night_photos', 'night_tags', 'night_likes', 'night_comments'] loop
    if to_regclass('public.' || t) is not null
       and not (select c2.relrowsecurity from pg_class c2 where c2.oid = to_regclass('public.' || t)) then
      raise exception 'Row level security is OFF on public.%; a private night would not be private. Apply 20261208050000_rls_policies.sql (or that table''s migration) first. Nothing was changed.', t;
    end if;
  end loop;

  -- The child-table rules below are for authenticated (like the block and
  -- private-account rules). That is only enough while anon cannot read these
  -- tables at all, which is true today (20261209040000 checked every table).
  foreach t in array array['stops', 'night_photos', 'night_tags', 'night_likes', 'night_comments'] loop
    if to_regclass('public.' || t) is not null
       and has_any_column_privilege('anon', to_regclass('public.' || t), 'SELECT') then
      raise exception 'anon can read public.%; the private-night rule for it covers signed-in users only. Revoke anon''s SELECT first (ask Ben). Nothing was changed.', t;
    end if;
  end loop;

  -- A view that runs as its owner (or a materialized view) reads past row
  -- level security, so it would show private nights to everyone who can read
  -- it. None exists today (public_profiles reads users only). Refuse if one
  -- has appeared rather than leave a hole.
  select array_agg(x.oid) into v_oids
  from (select to_regclass('public.' || n)::oid as oid
        from unnest(array['nights', 'stops', 'night_photos', 'night_tags',
                          'night_likes', 'night_comments']) as n) x
  where x.oid is not null;

  select string_agg(distinct format('%I.%I', vn.nspname, v.relname), ', ')
  into v_bad
  from pg_depend d
  join pg_rewrite rw on rw.oid = d.objid
  join pg_class v on v.oid = rw.ev_class
  join pg_namespace vn on vn.oid = v.relnamespace
  where d.classid = 'pg_rewrite'::regclass
    and d.refclassid = 'pg_class'::regclass
    and d.refobjid = any (v_oids)
    and v.oid <> d.refobjid
    and v.relkind in ('v', 'm')
    and (v.relkind = 'm'
         or not coalesce((select lower(o.option_value) in ('true', 'on', '1', 'yes')
                          from pg_options_to_table(v.reloptions) o
                          where o.option_name = 'security_invoker'), false));

  if v_bad is not null then
    raise exception 'These views read nights or what hangs off them without security_invoker = true, so they would show private nights to others: %. Nothing was changed; ask Ben.', v_bad;
  end if;

  -- If the column is already there (a re-run), it must be the one this file
  -- makes.
  select a.atttypid::regtype into v_type
  from pg_attribute a
  where a.attrelid = 'public.nights'::regclass
    and a.attname = 'visibility' and a.attnum > 0 and not a.attisdropped;

  if v_type is not null then
    if v_type <> 'text'::regtype then
      raise exception 'public.nights.visibility already exists as %, not text. Nothing was changed; ask Ben.', v_type;
    end if;
    execute 'select count(*) from public.nights where visibility is null or visibility not in (''public'', ''private'')'
      into v_n;
    if v_n > 0 then
      raise exception 'public.nights.visibility already exists and % night(s) have a value other than public or private. Nothing was changed; ask Ben.', v_n;
    end if;
  end if;

  if exists (select 1 from pg_constraint k
             where k.conrelid = 'public.nights'::regclass
               and k.conname = 'nights_visibility_check'
               and pg_get_constraintdef(k.oid) !~ '''public''') then
    raise exception 'public.nights has a nights_visibility_check this file did not write. Nothing was changed; ask Ben.';
  end if;

  -- Section 5 copies compare_night from 20261209143834_compare_with_friends.sql.
  -- The older 20261209194955_compare_night_tagged.sql version (which also lists
  -- tagged friends who haven't ranked yet, but has no private-night check) would
  -- be undone without warning. If that version is live, stop: apply
  -- 20261209230000_compare_night_tagged.sql instead. The combined 230000 version
  -- has both 'not_ranked' and 'visibility', so it passes here and section 5
  -- keeps it.
  if exists (select 1 from pg_proc p
             where p.oid = to_regprocedure('public.compare_night(uuid)')
               and p.prosrc ~ 'not_ranked'
               and p.prosrc !~ 'visibility') then
    raise exception 'public.compare_night is the older version from 20261209194955_compare_night_tagged.sql, with no private-night check. Section 5 of this file would undo it. Nothing was changed; apply 20261209230000_compare_night_tagged.sql after this file instead, and tell Ben.';
  end if;

  -- Remembered for the self-test: on the first run, no night may be private.
  perform set_config('lore.private_nights_first_run', (v_type is null)::text, true);
end $$;


-- 1. nights.visibility ------------------------------------------------------------
-- A constant default on a new NOT NULL column is a quick catalog change in
-- Postgres 11+: no table rewrite, and every existing row reads 'public'.
alter table public.nights
  add column if not exists visibility text not null default 'public';

-- Re-runs: make sure the default and NOT NULL are what this file says.
alter table public.nights alter column visibility set default 'public';
alter table public.nights alter column visibility set not null;

do $$
begin
  if not exists (select 1 from pg_constraint k
                 where k.conrelid = 'public.nights'::regclass
                   and k.conname = 'nights_visibility_check') then
    alter table public.nights
      add constraint nights_visibility_check
      check (visibility in ('public', 'private'));
  end if;
end $$;

comment on column public.nights.visibility is
  'public (default): the usual rules. private ("Only me"): readable only by the night''s owner, with its stops, photos, tags, likes, comments and files. See docs/private-nights.md.';

-- The app's switch writes this column. authenticated already has table-level
-- INSERT and UPDATE on nights (20261208050000_rls_policies.sql); these column
-- grants only make sure the switch keeps working if those are ever narrowed
-- to a column list. Only the owner can update a night (nights_update_own).
grant insert (visibility), update (visibility) on public.nights to authenticated;


-- 2. The helper ------------------------------------------------------------------------
-- Is this night private and not the caller's? Used by every child-table rule.
--
-- SECURITY DEFINER, on purpose: a child-table rule has to know the night is
-- private even when the caller can no longer read the night row. Run as the
-- caller, the lookup would find nothing (the night is hidden from them) and
-- answer "not hidden". It returns yes or no and nothing else, takes no user
-- id (it reads auth.uid() itself), and lives in lore_private, which the API
-- does not expose, so it can't be called as an RPC.
--
-- Fails closed: anything other than 'public' counts as hidden, so a value
-- added later is owner-only until these rules are taught about it. No signed-in
-- user (auth.uid() null) means every private night is hidden.
create or replace function lore_private.night_hidden_from_caller(p_night_id uuid)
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
      and n.visibility is distinct from 'public'
      and n.user_id is distinct from auth.uid()
  );
$$;

comment on function lore_private.night_hidden_from_caller(uuid) is
  'True when the night is not public and the caller (auth.uid()) is not its owner. Used by the private_nights_* policies. See supabase/migrations/20261209214700_private_nights.sql.';

-- Policies run as the caller, so authenticated needs EXECUTE. service_role
-- gets it too, for the dashboard. Not anon, not PUBLIC.
revoke all on function lore_private.night_hidden_from_caller(uuid) from public, anon;
grant execute on function lore_private.night_hidden_from_caller(uuid) to authenticated, service_role;


-- 3. Rules on the tables ------------------------------------------------------------------
-- nights: the owner always passes; everyone else only sees public nights.
-- Plain column test, no function call, so it covers anon too at no cost.
drop policy if exists private_nights_hide_nights on public.nights;
create policy private_nights_hide_nights on public.nights
  as restrictive
  for select to anon, authenticated
  using (
    visibility = 'public'
    or user_id = (select auth.uid())
  );

-- Everything that hangs off a night, through its night_id.
drop policy if exists private_nights_hide_stops on public.stops;
create policy private_nights_hide_stops on public.stops
  as restrictive
  for select to authenticated
  using (not lore_private.night_hidden_from_caller(night_id));

drop policy if exists private_nights_hide_night_photos on public.night_photos;
create policy private_nights_hide_night_photos on public.night_photos
  as restrictive
  for select to authenticated
  using (not lore_private.night_hidden_from_caller(night_id));

-- Tags too, including the tagged person's own tag row: "Only me" means the
-- night is not shown to people tagged on it either. The owner still sees them.
drop policy if exists private_nights_hide_night_tags on public.night_tags;
create policy private_nights_hide_night_tags on public.night_tags
  as restrictive
  for select to authenticated
  using (not lore_private.night_hidden_from_caller(night_id));

-- Likes and comments, if their migration is applied. Hidden from everyone but
-- the night's owner, including the person who wrote them (they can't see the
-- night any more either). Nobody but the owner can add one to a private night.
-- night_social_summary runs as the caller, so its counts drop to zero too.
do $$
declare
  t text;
begin
  foreach t in array array['night_likes', 'night_comments'] loop
    if to_regclass('public.' || t) is null then
      raise notice 'public.% does not exist; its private-night rules are skipped. Run this file again after its migration.', t;
      continue;
    end if;

    if not exists (select 1 from information_schema.columns c
                   where c.table_schema = 'public' and c.table_name = t
                     and c.column_name = 'night_id' and c.udt_name = 'uuid') then
      raise exception 'public.% lacks a uuid night_id; the private-night rules expect one. Nothing was changed.', t;
    end if;

    execute format('drop policy if exists %I on public.%I', 'private_nights_hide_' || t, t);
    execute format($p$
      create policy %I on public.%I
        as restrictive
        for select to authenticated
        using (not lore_private.night_hidden_from_caller(night_id))
    $p$, 'private_nights_hide_' || t, t);

    execute format('drop policy if exists %I on public.%I', 'private_nights_no_write_' || t, t);
    execute format($p$
      create policy %I on public.%I
        as restrictive
        for insert to authenticated
        with check (not lore_private.night_hidden_from_caller(night_id))
    $p$, 'private_nights_no_write_' || t, t);
  end loop;
end $$;


-- 4. Photo and share-card files ----------------------------------------------------------
-- Files live in Storage under <owner id>/<night id>/...  in night-photos
-- (night photos and stop photos) and night-cards (share cards). This stops
-- anyone but the owner listing them or asking Storage for a signed link when
-- the night is private. Every other bucket, and your own folder, pass
-- unchanged; so does a path whose second folder isn't a night id.
--
-- authenticated only, like the block rule on Storage: Postgres checks EXECUTE
-- on every function in a policy when a query starts, so naming anon here would
-- make every anon-key Storage call fail. Public links (/object/public/...) skip
-- row level security altogether; see the header.
do $$
begin
  drop policy if exists lore_private_nights_hide_files on storage.objects;
  create policy lore_private_nights_hide_files on storage.objects
    as restrictive
    for select to authenticated
    using (
      bucket_id not in ('night-photos', 'night-cards')
      or (storage.foldername(name))[1] = (select auth.uid())::text
      or case
           when (storage.foldername(name))[2]
                ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
             then not lore_private.night_hidden_from_caller(((storage.foldername(name))[2])::uuid)
           else true
         end
    );
exception when insufficient_privilege then
  raise warning 'Could not add the Storage rule (%). The checklist will say so.', sqlerrm;
end $$;

-- The same files for anon (the app's key, nobody signed in): it never needs to
-- list or sign night-photos or night-cards files, so it gets none of them
-- through the API. No function call, so it can't make anon Storage calls fail
-- the way a function-based rule would. Today anon Storage calls already fail
-- (lore_private_accounts_hide_night_photos calls a function anon can't run);
-- this keeps private-night files hidden from anon even if that ever changes.
-- Public links (/object/public/...) don't use row level security and are
-- unaffected.
do $$
begin
  drop policy if exists lore_private_nights_hide_files_anon on storage.objects;
  create policy lore_private_nights_hide_files_anon on storage.objects
    as restrictive
    for select to anon
    using (bucket_id not in ('night-photos', 'night-cards'));
exception when insufficient_privilege then
  raise warning 'Could not add the anon Storage rule (%). The checklist will say so.', sqlerrm;
end $$;


-- 5. compare_night --------------------------------------------------------------------------
-- Same function as 20261209143834_compare_with_friends.sql, same signature,
-- result and grants. Two changes:
--   * the night being compared must be public, or the caller's own; otherwise
--     the answer is no rows at all (a tagged friend comparing against a
--     private night gets nothing), and
--   * a participant's own linked night that is private is left out, except for
--     that participant.
-- Still SECURITY DEFINER (it has to read other participants' nights, which the
-- caller may not follow), still answers only for auth.uid(), never a passed id.
-- Skipped when the combined 20261209230000_compare_night_tagged.sql version is
-- already live: it has these checks, so a re-run of this file keeps it.
do $do$
begin
  if to_regprocedure('public.compare_night(uuid)') is null then
    raise notice 'public.compare_night does not exist; skipped. Run this file again after 20261209143834_compare_with_friends.sql.';
    return;
  end if;

  -- The combined version (20261209230000_compare_night_tagged.sql, #129) already
  -- has these private-night checks plus the not-yet-ranked rows: keep it.
  if exists (select 1 from pg_proc p
             where p.oid = to_regprocedure('public.compare_night(uuid)')
               and p.prosrc ~ 'not_ranked'
               and p.prosrc ~ 'visibility') then
    raise notice 'public.compare_night is the combined version from 20261209230000_compare_night_tagged.sql; kept.';
    return;
  end if;

  execute $fn$
    create or replace function public.compare_night(p_night_id uuid)
    returns table (
      user_id uuid,
      username text,
      display_name text,
      avatar_url text,
      night_id uuid,
      bucket text,
      rank_index integer,
      is_owner boolean
    )
    language sql
    stable
    security definer
    set search_path = pg_catalog, public, pg_temp
    as $body$
      with caller as (select auth.uid() as uid),
      base as (
        select n.id, n.user_id
        from public.nights n
        cross join caller
        where n.id = p_night_id
          and (n.visibility = 'public' or n.user_id = caller.uid)
      ),
      allowed as (
        select 1
        from base, caller
        where caller.uid is not null
          and (
            base.user_id = caller.uid
            or exists (
              select 1 from public.night_tags t
              where t.night_id = base.id and t.tagged_user_id = caller.uid
            )
          )
      ),
      mine as (
        -- the original night (the owner's ranking)
        select n.user_id, n.id as night_id, n.bucket, n.rank_index, true as is_owner
        from public.nights n join base on base.id = n.id
        union all
        -- each tagged person's own night linked to it, unless it is private
        -- and not the caller's
        select n.user_id, n.id, n.bucket, n.rank_index, false
        from public.nights n join base on n.tagged_from_night_id = base.id
        join public.night_tags t on t.night_id = base.id and t.tagged_user_id = n.user_id
        cross join caller
        where n.visibility = 'public' or n.user_id = caller.uid
      )
      select u.id, u.username, u.display_name, u.avatar_url,
             m.night_id, m.bucket, m.rank_index, m.is_owner
      from mine m
      join public.users u on u.id = m.user_id
      where exists (select 1 from allowed)
        and not exists (
          select 1 from public.blocks b, caller
          where (b.blocker_id = caller.uid and b.blocked_id = m.user_id)
             or (b.blocked_id = caller.uid and b.blocker_id = m.user_id)
        );
    $body$
  $fn$;

  -- The grants it had (create or replace keeps them; this only makes a re-run
  -- end in the same place).
  revoke all on function public.compare_night(uuid) from public, anon;
  grant execute on function public.compare_night(uuid) to authenticated;
end
$do$;


-- 6. Push targets -------------------------------------------------------------------------
-- Same functions as 20261208070100_device_tokens.sql. The only change is
-- "and n.visibility = 'public'": a private night gives no devices, so
-- push-notify sends nothing about it, to anyone. The answer is read when
-- push-notify asks: 8 seconds after a night is saved, but straight away for a
-- tag. So a night that is saved public and switched to private afterwards may
-- already have been announced, and its tags certainly have. The app should
-- send "visibility": "private" in the night's first save whenever the person
-- has already chosen Only me; see docs/private-nights.md.
do $do$
begin
  if to_regprocedure('public.push_targets_for_night(uuid)') is null
     or to_regprocedure('public.push_targets_for_tag(uuid)') is null then
    raise notice 'push_targets_for_night / push_targets_for_tag do not exist; skipped. Run this file again after 20261208070100_device_tokens.sql.';
    return;
  end if;

  execute $fn$
    create or replace function public.push_targets_for_night(p_night_id uuid)
    returns table (user_id uuid, token text, environment text,
                   actor text, night_id uuid, night_title text)
    language plpgsql
    stable
    security definer
    set search_path = pg_catalog, public
    as $body$
    declare
      v_sql text;
    begin
      v_sql := $q$
        select distinct d.user_id, d.token, d.environment,
               u.username::text, n.id, n.title::text
        from public.nights n
        join public.users u on u.id = n.user_id
        join public.follows f on f.following_id = n.user_id
                             and f.follower_id <> n.user_id
        cross join lateral (
          select t.user_id, t.token, t.environment
          from public.device_tokens t
          where t.user_id = f.follower_id
          order by t.updated_at desc
          limit 5
        ) d
        where n.id = $1
          and n.visibility = 'public'
      $q$;

      if to_regclass('public.night_tags') is not null then
        v_sql := v_sql || $q$
          and not exists (select 1
                          from public.night_tags g
                          where g.night_id = n.id
                            and g.tagged_user_id = f.follower_id)
        $q$;
      end if;

      return query execute v_sql using p_night_id;
    end
    $body$
  $fn$;

  execute $fn$
    create or replace function public.push_targets_for_tag(p_tag_id uuid)
    returns table (user_id uuid, token text, environment text,
                   actor text, night_id uuid, night_title text)
    language plpgsql
    stable
    security definer
    set search_path = pg_catalog, public
    as $body$
    begin
      if to_regclass('public.night_tags') is null then
        return;
      end if;

      return query execute $q$
        select d.user_id, d.token, d.environment,
               u.username::text, n.id, n.title::text
        from public.night_tags g
        join public.nights n on n.id = g.night_id
        join public.users u on u.id = g.tagged_by
        cross join lateral (
          select t.user_id, t.token, t.environment
          from public.device_tokens t
          where t.user_id = g.tagged_user_id
          order by t.updated_at desc
          limit 5
        ) d
        where g.id = $1
          and n.visibility = 'public'
          and g.tagged_user_id <> g.tagged_by
          and exists (select 1
                      from public.follows f
                      where f.follower_id = g.tagged_user_id
                        and f.following_id = g.tagged_by)
          and not exists (select 1
                          from public.night_tags e
                          where e.night_id = g.night_id
                            and e.tagged_user_id = g.tagged_user_id
                            and (e.created_at, e.id) < (g.created_at, g.id))
      $q$ using p_tag_id;
    end
    $body$
  $fn$;

  -- These return device tokens: service_role only, exactly as before.
  revoke execute on function public.push_targets_for_night(uuid) from public, anon, authenticated;
  revoke execute on function public.push_targets_for_tag(uuid) from public, anon, authenticated;
  grant execute on function public.push_targets_for_night(uuid) to service_role;
  grant execute on function public.push_targets_for_tag(uuid) to service_role;
end
$do$;


-- 7. Badges --------------------------------------------------------------------------------
-- Same function as 20261209180000_server_badges.sql. Two changes, both about
-- OTHER people's private nights, which you must not be able to learn about
-- from your own badge progress:
--   * friend_places (Trailblazer, Tastemaker) counts friends' public nights only;
--   * plus_one counts tags on public nights only.
-- Your own nights, private or not, still count toward your own badges.
-- Grants are untouched (create or replace keeps them).
do $do$
begin
  if to_regprocedure('lore_private.badge_metrics(uuid)') is null then
    raise notice 'lore_private.badge_metrics does not exist; skipped. Run this file again after 20261209180000_server_badges.sql.';
    return;
  end if;

  execute $fn$
    create or replace function lore_private.badge_metrics(p_uid uuid)
    returns table (kind text, value integer)
    language sql
    stable
    security definer
    set search_path = pg_catalog, public, lore_private
    as $body$
      with my_nights as (
        select n.id, n.created_at, lore_private.safe_date(n.date) as d
        from public.nights n where n.user_id = p_uid
      ),
      my_stops as (
        select s.*, mn.d as night_date, mn.created_at as night_created
        from public.stops s join my_nights mn on mn.id = s.night_id
      ),
      weeks as (
        select distinct ((d - date '2001-01-01') / 7) as w from my_nights where d is not null
      ),
      runs as (
        select w, w - row_number() over (order by w) as grp from weeks
      ),
      my_places as (
        select lore_private.place_key(name, latitude, longitude) as pk,
               min(night_created) as first_at
        from my_stops
        group by 1
      ),
      friends as (select friend_id from lore_private.friends_of(p_uid)),
      friend_places as (
        select fs.fid, lore_private.place_key(fs.name, fs.latitude, fs.longitude) as pk,
               min(fs.night_created) as first_at
        from (
          select n.user_id as fid, s.name, s.latitude, s.longitude, n.created_at as night_created
          from public.nights n
          join friends f on f.friend_id = n.user_id
          join public.stops s on s.night_id = n.id
          where n.visibility = 'public'
        ) fs
        group by 1, 2
      ),
      spot_months as (
        select lore_private.place_key(name, latitude, longitude) as pk,
               count(distinct date_trunc('month', coalesce(night_date, night_created::date))) as months
        from my_stops
        group by 1
      )
      select 'regular', (select count(*) from my_nights)::int
      union all select 'critic', (select count(*) from my_stops where bucket is not null)::int
      union all select 'explorer', (select count(distinct lower(btrim(area))) from my_stops
                                    where area is not null and btrim(area) <> '')::int
      union all select 'on_a_roll', coalesce((select max(c) from (select count(*) c from runs group by grp) r), 0)::int
      union all select 'night_owl', (select count(*) from my_stops
                                     where time_minutes is not null and time_minutes < 300)::int
      union all select 'crew', (select count(distinct t.tagged_user_id) from public.night_tags t
                                where t.tagged_by = p_uid and t.tagged_user_id <> p_uid)::int
      union all select 'loyal', coalesce((select max(months) from spot_months), 0)::int
      union all select 'big_night', (select count(*) from (
                                       select night_id from my_stops group by night_id having count(*) >= 5) b)::int
      union all select 'storyteller', (select count(distinct p.night_id) from public.night_photos p
                                       join my_nights mn on mn.id = p.night_id)::int
      union all select 'weekend_warrior', (select count(*) from my_nights
                                           where d is not null and extract(isodow from d) in (5, 6))::int
      union all select 'weeknight_hero', (select count(*) from my_nights
                                          where d is not null and extract(isodow from d) between 1 and 4)::int
      union all select 'early_bird', (select count(*) from my_stops
                                      where time_minutes is not null and time_minutes >= 300 and time_minutes < 720)::int
      union all select 'plus_one', (select count(distinct t.night_id) from public.night_tags t
                                    join public.nights n on n.id = t.night_id
                                    where t.tagged_user_id = p_uid and t.tagged_by <> p_uid
                                      and n.visibility = 'public')::int
      -- Rough NYC box. A stop with coordinates outside it counts as a day trip.
      union all select 'day_tripper', (select count(*) from my_stops
                                       where latitude is not null and longitude is not null
                                         and not (latitude between 40.49 and 40.92
                                                  and longitude between -74.27 and -73.68))::int
      -- Spots you logged first: a friend logged the same spot later, and none logged it before.
      union all select 'trailblazer', (select count(*) from my_places mp
                                       where exists (select 1 from friend_places fp
                                                     where fp.pk = mp.pk and fp.first_at > mp.first_at)
                                         and not exists (select 1 from friend_places fp
                                                         where fp.pk = mp.pk and fp.first_at <= mp.first_at))::int
      -- Friends who logged a spot after you did, one per friend and spot.
      union all select 'tastemaker', (select count(*) from friend_places fp
                                      join my_places mp on mp.pk = fp.pk
                                      where fp.first_at > mp.first_at)::int;
    $body$
  $fn$;
end
$do$;


-- 8. Self-test -----------------------------------------------------------------------------
-- Writes nothing. An error here stops the whole file and nothing is changed.
do $$
declare
  v_me     text := current_user;  -- switched back to this, not RESET ROLE
  v_fn     oid  := to_regprocedure('lore_private.night_hidden_from_caller(uuid)')::oid;
  v_n      bigint;
  t        text;
begin
  -- On the first run every night must have come out public.
  if current_setting('lore.private_nights_first_run', true) = 'true' then
    select count(*) into v_n from public.nights where visibility is distinct from 'public';
    if v_n > 0 then
      raise exception 'Self-test: % existing night(s) did not come out public', v_n;
    end if;
  end if;

  -- The helper: definer, pinned search_path, signed-in users only.
  if v_fn is null then
    raise exception 'Self-test: lore_private.night_hidden_from_caller was not created';
  end if;
  if not (select p.prosecdef from pg_proc p where p.oid = v_fn) then
    raise exception 'Self-test: night_hidden_from_caller should be SECURITY DEFINER';
  end if;
  if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                 where p.oid = v_fn and c.setting like 'search_path=%') then
    raise exception 'Self-test: night_hidden_from_caller has no pinned search_path';
  end if;
  if not has_function_privilege('authenticated', v_fn, 'EXECUTE') then
    raise exception 'Self-test: authenticated can''t execute night_hidden_from_caller';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE') then
    raise exception 'Self-test: anon can execute night_hidden_from_caller';
  end if;
  if not has_function_privilege('service_role', v_fn, 'EXECUTE') then
    raise exception 'Self-test: service_role lost EXECUTE on night_hidden_from_caller';
  end if;
  -- Kept, never revoked: existing policies need it too.
  if not has_schema_privilege('authenticated', 'lore_private', 'USAGE')
     or not has_schema_privilege('service_role', 'lore_private', 'USAGE') then
    raise exception 'Self-test: authenticated or service_role lost USAGE on schema lore_private';
  end if;
  if not has_column_privilege('authenticated', 'public.nights', 'visibility', 'UPDATE')
     or not has_column_privilege('authenticated', 'public.nights', 'visibility', 'INSERT') then
    raise exception 'Self-test: authenticated can''t write nights.visibility; the app switch would fail';
  end if;

  -- As the roles the API uses. postgres is a member of both on Supabase; if
  -- not, say so and skip this half.
  if not pg_has_role(current_user, 'authenticated', 'MEMBER') then
    raise notice 'Self-test: % can''t switch to authenticated; role checks skipped', current_user;
    return;
  end if;

  -- A made-up signed-in user. Every read below runs the new rules (and all the
  -- old ones); a permission error in any of them would break the feed, so it
  -- has to show up here, now, while nothing is committed.
  perform set_config('request.jwt.claims',
                     json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true);
  set local role authenticated;

  perform 1 from public.nights limit 1;
  perform 1 from public.stops limit 1;
  perform 1 from public.night_photos limit 1;
  perform 1 from public.night_tags limit 1;
  foreach t in array array['night_likes', 'night_comments'] loop
    if to_regclass('public.' || t) is not null then
      execute format('select 1 from public.%I limit 1', t);
    end if;
  end loop;
  if to_regclass('storage.objects') is not null then
    perform 1 from storage.objects limit 1;
  end if;

  -- A night id nobody has is not hidden (the rules only ever narrow).
  if lore_private.night_hidden_from_caller(gen_random_uuid()) then
    raise exception 'Self-test: a night that does not exist came back hidden';
  end if;

  if to_regprocedure('public.compare_night(uuid)') is not null then
    if exists (select 1 from public.compare_night(gen_random_uuid())) then
      raise exception 'Self-test: compare_night returned rows for a night that does not exist';
    end if;
  end if;

  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
end $$;


-- Let PostgREST see the new column straight away.
notify pgrst, 'reload schema';

commit;


-- 9. The checklist ---------------------------------------------------------------------------
-- The SQL editor shows this as the result of the run. Read-only: copy from
-- "with rules" to the end to run it on its own any time.
with rules(ord, tbl, names, what) as (
  values
    (2, 'nights',         array['private_nights_hide_nights'],
        'Private nights are hidden from everyone but the owner'),
    (3, 'stops',          array['private_nights_hide_stops'],
        'Their stops are hidden'),
    (4, 'night_photos',   array['private_nights_hide_night_photos'],
        'Their photo rows are hidden'),
    (5, 'night_tags',     array['private_nights_hide_night_tags'],
        'Their tags are hidden (tagged friends included)'),
    (6, 'night_likes',    array['private_nights_hide_night_likes', 'private_nights_no_write_night_likes'],
        'Their likes are hidden, and only the owner can like them'),
    (7, 'night_comments', array['private_nights_hide_night_comments', 'private_nights_no_write_night_comments'],
        'Their comments are hidden, and only the owner can comment')
)
select x."check", x.result
from (
  select 1 as ord, 'nights.visibility (public by default, public or private only)' as "check",
         case when exists (select 1 from information_schema.columns c
                           where c.table_schema = 'public' and c.table_name = 'nights'
                             and c.column_name = 'visibility' and c.is_nullable = 'NO'
                             and c.column_default like '''public''%')
                   and exists (select 1 from pg_constraint k
                               where k.conrelid = 'public.nights'::regclass
                                 and k.conname = 'nights_visibility_check')
              then 'ok' else 'MISSING: run this file again' end as result
  union all
  select r.ord, r.what,
         case
           when to_regclass('public.' || r.tbl) is null
             then 'SKIPPED: public.' || r.tbl || ' does not exist yet. Run this file again after its migration.'
           when (select count(*) from pg_policies p
                 where p.schemaname = 'public' and p.tablename = r.tbl
                   and p.policyname = any (r.names) and p.permissive = 'RESTRICTIVE') < cardinality(r.names)
             then 'MISSING: run this file again'
           when not (select c.relrowsecurity from pg_class c where c.oid = to_regclass('public.' || r.tbl))
             then 'NOT ENFORCED: row level security is off on public.' || r.tbl
           else 'ok'
         end
  from rules r
  union all
  select 8, 'Their photo and share-card files can''t be listed or signed by others',
         case when (select count(*) from pg_policies p
                    where p.schemaname = 'storage' and p.tablename = 'objects'
                      and p.policyname in ('lore_private_nights_hide_files',
                                           'lore_private_nights_hide_files_anon')) = 2
              then 'ok' else 'MISSING: a Storage rule was not added. Tell Ben.' end
  union all
  select 9, 'compare_night gives others nothing for a private night',
         case
           when to_regprocedure('public.compare_night(uuid)') is null
             then 'SKIPPED: apply 20261209143834_compare_with_friends.sql, then run this file again'
           when pg_get_functiondef(to_regprocedure('public.compare_night(uuid)')) ~ 'visibility'
                and pg_get_functiondef(to_regprocedure('public.compare_night(uuid)')) ~ 'not_ranked'
             then 'ok (combined version from 20261209230000_compare_night_tagged.sql)'
           when pg_get_functiondef(to_regprocedure('public.compare_night(uuid)')) ~ 'visibility'
             then 'ok (apply 20261209230000_compare_night_tagged.sql next for not-yet-ranked friends)'
           when pg_get_functiondef(to_regprocedure('public.compare_night(uuid)')) ~ 'not_ranked'
             then 'REPLACED by an older compare_night_tagged version with no private-night check. Apply 20261209230000_compare_night_tagged.sql. Tell Ben.'
           else 'OLD VERSION: run this file again'
         end
  union all
  select 10, 'No push about a private night (push_targets_for_night / _tag)',
         case
           when to_regprocedure('public.push_targets_for_night(uuid)') is null
                or to_regprocedure('public.push_targets_for_tag(uuid)') is null
             then 'SKIPPED: apply 20261208070100_device_tokens.sql, then run this file again'
           when pg_get_functiondef(to_regprocedure('public.push_targets_for_night(uuid)')) ~ 'visibility'
                and pg_get_functiondef(to_regprocedure('public.push_targets_for_tag(uuid)')) ~ 'visibility'
             then 'ok'
           else 'OLD VERSION: run this file again'
         end
  union all
  select 11, 'Friends'' private nights don''t count toward your badges',
         case
           when to_regprocedure('lore_private.badge_metrics(uuid)') is null
             then 'SKIPPED: apply 20261209180000_server_badges.sql, then run this file again'
           when pg_get_functiondef(to_regprocedure('lore_private.badge_metrics(uuid)')) ~ 'visibility'
             then 'ok'
           else 'OLD VERSION: run this file again'
         end
  union all
  select 12, 'Signed-in users keep USAGE on schema lore_private',
         case when has_schema_privilege('authenticated', 'lore_private', 'USAGE')
              then 'ok' else 'BROKEN: grant usage on schema lore_private to authenticated; tell Ben' end
  union all
  select 13, 'Photo links',
         case when exists (select 1 from storage.buckets b
                           where b.id in ('night-photos', 'night-cards') and b.public)
              then 'NOTE: night-photos and/or night-cards is a public bucket, so anyone holding a file''s public link can open it, private night or not. See "make night photos private" in docs/security-rls.md.'
              else 'ok' end
) x
order by x.ord;
