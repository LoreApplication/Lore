-- 20261214130000_leave_delete_night.sql
--
-- Delete night and Leave this night.
--
-- NOT APPLIED. Ben applies by hand in the Supabase SQL editor, as postgres,
-- after his OK. Nothing in the app or CI runs this file. Apply it after the
-- overlapping nights work (#204, #227) and its hardening (#234); the guard
-- refuses to run without them.
--
-- Before this file nobody can delete a night from the app (authenticated has no
-- DELETE grant and there is no DELETE policy on public.nights), and only the
-- night's owner can remove a tag (night_tags_delete).
--
--   delete_night(p_night_id)  the owner deletes their own night
--   leave_night(p_night_id)   a tagged person takes themselves off a night
--   rejoin_night(p_night_id)  they put themselves back; true when they are on it
--   my_left_nights()          the nights the caller left and could rejoin now
--
-- What else it adds or changes
--   * Two tables in lore_private (no client access): night_leaves, one row per
--     person per night they left, and night_leave_links, their stops' links then.
--   * Three BEFORE triggers that keep someone off a night they left, whatever
--     does the writing: left_no_tag (night_tags), stops_respect_night_leave
--     (stops) and nights_respect_leave (nights).
--   * link_my_night (#234) and claim_pending_night_tag (#197) are replaced by
--     their current bodies plus the one check marked "leave_night". If either
--     changes before this file is applied, copy the new body here first.
--   * The push_night_tags trigger skips the tags rejoin_night puts back.
--   No policy, and no row of an existing table, changes when it is applied.
--
-- Functions and not a DELETE grant plus policies, because each one is a single
-- fixed action. A policy that let a tagged person delete their tag would also
-- have to let them update nights to unlink their copy, and a DELETE grant on
-- nights would let any client delete rows without learning which files to
-- remove. All four are SECURITY DEFINER with a pinned search_path, act only on
-- auth.uid(), take no user id, and can be run by authenticated only.
--
-- delete_night: what happens to everything on the night
--   Deleted, by the foreign keys (ON DELETE CASCADE), in the one statement:
--     stops, night_photos (contributed ones too), night_tags, night_likes,
--     night_comments, pending_night_tags (#197: an unused invite link then
--     answers 'invalid'), and from #227 night_lines, night_stop_additions,
--     verdict_nudges and verdict_nudge_mutes. The daily digest keeps no rows
--     per night: it reads those tables, so the night drops out of the next one.
--     The night's own row in lore_private.left_shared_nights (#204) goes too, and
--     so does the record of who left it.
--     The share card's url and cover_photo_id (#210) are columns on the night.
--   Kept, unlinked: friends' own nights, with their stops, photos and ranking.
--     * A "Rank it too" copy: nights.tagged_from_night_id is ON DELETE SET
--       NULL, so it becomes an ordinary night of theirs.
--     * A linked stop (#204): stops.linked_group_id is a label, the id of the
--       stop the group started from. Where that is a stop on this night, the
--       friends' stops get a fresh label first, one per group. So nothing on a
--       friend's night points at the deleted one, friends who were at the same
--       stop stay linked with each other, and someone left alone has a group of
--       their own, which is how set_stop_people leaves a stop unlinked. It is
--       not set to null: link_my_night never merges two groups, and that is
--       what keeps a stop someone was taken out of from being linked back.
--       Links kept for someone who left another night get the fresh label too.
--   Kept: other people's want_to_do rows saved from the night (theirs, no
--     foreign key), reports about it (no foreign key on purpose, so moderation
--     still has them), and badges already earned.
--   A follow suggestion's reason can hold the night's title ("Tagged you on
--     ..."), and suggested_follows hides it by looking the night up. With the
--     night gone there is nothing to look up, so the reason is replaced with
--     the line suggested_follows itself falls back to.
--   Counts worked out from the tables (compare_night, together_stats) drop the
--     night on their own.
--   Files: SQL can't delete Storage files (see 20261208090000_delete_account.sql),
--     so the function returns the caller's own files for that night and the app
--     removes them through the Storage API, which lore_account_files_delete_own
--     already allows. Rows first, then files: a file that fails to delete is an
--     orphan to try again, while a deleted file with its row still there would
--     be a broken photo on a live night.
--     Not covered: a photo a friend added to the night (#227) is a file in the
--     friend's folder, which the owner may not delete. Its row goes and nothing
--     shows it, but the file stays until that friend deletes their account.
--
-- leave_night: what happens
--   Every tag of the caller on that night goes, whole-night and per-stop. Then
--   each of the caller's own nights that is tied to it, as a copy
--   (tagged_from_night_id) or by a linked stop, is left through
--   leave_shared_night (#204), so its links go and it is not linked again
--   automatically. Last, the copy pointer is cleared. The caller's nights stay.
--   The two differ in which night you point at: leave_shared_night takes YOUR
--   night out of everything it is linked with, leave_night takes YOU off SOMEONE
--   ELSE'S night. left_shared_nights holds nights, so what leave_night needs to
--   remember about a person is in night_leaves.
--   The night, its other tags and other people's copies are not touched, and the
--   owner isn't notified. It works on a private night and when one has blocked
--   the other: you can always take your own name off.
--   Stays (Ben, Dec 13): the caller's likes and comments, and the owner's typed
--   "with" text, even where it names the caller. What the caller added to the
--   night (#227) is hidden by shared_night_contributions while they are off it,
--   not deleted, and shows again if they rejoin.
--
-- What someone who left can still read. Leaving takes away what the tag gave them
--   and nothing else. If they follow the owner they see the night as any follower
--   does, with its stops, photos, likes and comments. If they don't, the night,
--   its stops, its photos and other people's likes and comments are gone for them.
--   Their own like and comment rows are theirs to read and delete either way
--   (night_likes_select, night_comments_select).
--
-- Leaving holds (Ben, Dec 13): until that person rejoins, nothing puts them back
--   * A tag from the owner, from set_stop_people or from any other path is
--     skipped, not refused, as a tag on someone you have a block with is: the app
--     saves a night's tags in one request, and one name must not lose the others.
--   * claim_pending_night_tag answers 'invalid' and leaves the token unused.
--   * No stop of theirs shares a link group with a stop of that night, not through
--     a third friend's stop either. link_my_night passes over such a pair, also
--     for a night they log later, and the trigger covers everything else: the
--     backfill, an older link_my_night, and "+ Add to my night", which still adds
--     the stop but doesn't link it. Whoever is joining the group stays out of it.
--   * No night of theirs can become a copy of it again.
--   Nights they log later still link with everyone else's.
--
-- rejoin_night: what happens
--   The left record is cleared, and what leave_night took is put back as it was:
--   the tags (one on a stop deleted since is dropped; if that leaves none, they
--   get a whole-night tag), the copy pointer, the links, and automatic linking for
--   the nights leave_night turned it off for. A night they had already taken out
--   of its links themselves stays out. Nobody is asked and nobody is notified.
--   It works only while the night is open to them: public, no block with the
--   owner, and the owner's account visible to them. Otherwise it changes nothing,
--   and they can rejoin later if that changes.
--
-- Nothing to learn from any of them. For a night that is missing, private, blocked
-- or that you were never on, each answers exactly as it does for a night id that
-- never existed: rejoin_night says false, and my_left_nights leaves it out. All
-- are safe to call twice, and calling delete_night again lists any files still left.
--
-- One transaction: if the guard, a step or the self-test fails, nothing
-- changes. Safe to re-run.
--
-- To undo:
--   drop function if exists public.delete_night(uuid), public.leave_night(uuid),
--     public.rejoin_night(uuid), public.my_left_nights();
--   drop trigger if exists left_no_tag on public.night_tags;
--   drop trigger if exists stops_respect_night_leave on public.stops;
--   drop trigger if exists nights_respect_leave on public.nights;
--   then put back link_my_night (20261214040000, section 1),
--   claim_pending_night_tag (20261212190000, section 3) and the push_night_tags
--   trigger (20261209060000), and only after that
--   drop table if exists lore_private.night_leave_links, lore_private.night_leaves;
--
-- If one of those three files is ever run again, run this one again after it. The
-- three triggers here hold in the meantime.
--
-- Tests: supabase/tests/leave_delete_night.sql and leave_rejoin_night.sql, pgTAP.
-- Run them with pg_prove or psql on a local stack or a branch DB, never live.

begin;
set local lock_timeout = '5s';

-- 0. Guard ------------------------------------------------------------------------
do $$
declare
  v_bad text;
begin
  if to_regclass('public.nights') is null or to_regclass('public.stops') is null then
    raise exception 'public.nights or public.stops is missing. Nothing was changed.';
  end if;
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'nights'
                   and column_name = 'tagged_from_night_id') then
    raise exception 'public.nights.tagged_from_night_id is missing. Apply compare_with_friends first. Nothing was changed.';
  end if;
  if to_regprocedure('public.leave_shared_night(uuid)') is null
     or not exists (select 1 from information_schema.columns
                    where table_schema = 'public' and table_name = 'stops'
                      and column_name = 'linked_group_id') then
    raise exception 'leave_shared_night or stops.linked_group_id is missing. Apply overlapping_nights (#204) first. Nothing was changed.';
  end if;
  if not exists (select 1 from pg_trigger
                 where tgname = 'stops_respect_leave' and tgrelid = 'public.stops'::regclass
                   and not tgisinternal) then
    raise exception 'The stops_respect_leave trigger is missing. Apply overlap_shared_hardening (#234) first. Nothing was changed.';
  end if;
  if to_regprocedure('public.link_my_night(uuid)') is null
     or to_regprocedure('lore_private.tag_links_people(uuid, uuid)') is null then
    raise exception 'link_my_night or tag_links_people is missing. Apply overlap_shared_hardening (#234) first. Nothing was changed.';
  end if;
  if to_regprocedure('public.claim_pending_night_tag(text)') is null then
    raise exception 'claim_pending_night_tag is missing. Apply pending_night_tags (#197) first. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null
     or to_regprocedure('public.friend_profiles_can_view(uuid)') is null then
    raise exception 'block_between or friend_profiles_can_view is missing. Apply the earlier migrations first. Nothing was changed.';
  end if;
  if to_regclass('public.user_follow_suggestions') is null then
    raise exception 'public.user_follow_suggestions is missing. Apply engagement_core (#201) first. Nothing was changed.';
  end if;

  -- The functions run as whoever runs this file. That role has to get past row
  -- level security and read storage.objects. postgres does both.
  if not exists (select 1 from pg_roles
                 where rolname = current_user and (rolsuper or rolbypassrls)) then
    raise exception 'Run this as postgres (the SQL editor''s default), not %. Nothing was changed.', current_user;
  end if;
  if not has_table_privilege(current_user, 'storage.objects', 'SELECT') then
    raise exception '% may not read storage.objects, so a night''s files could not be listed. Nothing was changed.', current_user;
  end if;
  if not exists (select 1 from pg_policies
                 where schemaname = 'storage' and tablename = 'objects'
                   and policyname = 'lore_account_files_delete_own') then
    raise exception 'The Storage policy lore_account_files_delete_own is missing, so the app could not remove a night''s files. Apply 20261208090000_delete_account.sql first. Nothing was changed.';
  end if;

  -- All of these must go with the night. delete_night depends on it.
  select string_agg(t.tbl, ', ') into v_bad
  from (values ('public.stops'), ('public.night_photos'), ('public.night_tags'),
               ('public.night_likes'), ('public.night_comments'), ('public.pending_night_tags'),
               ('public.night_lines'), ('public.night_stop_additions'),
               ('public.verdict_nudges'), ('public.verdict_nudge_mutes'),
               ('lore_private.left_shared_nights')) as t(tbl)
  where not exists (select 1 from pg_constraint c
                    where c.contype = 'f'
                      and c.conrelid = to_regclass(t.tbl)
                      and c.confrelid = 'public.nights'::regclass
                      and c.confdeltype = 'c');
  if v_bad is not null then
    raise exception 'These tables are missing or do not cascade from nights: %. Nothing was changed.', v_bad;
  end if;

  -- Any other foreign key to nights or stops has to let the delete through.
  select string_agg(format('%s (%s)', c.conname, c.conrelid::regclass), ', ') into v_bad
  from pg_constraint c
  where c.contype = 'f'
    and c.confrelid in ('public.nights'::regclass, 'public.stops'::regclass)
    and c.confdeltype not in ('c', 'n');
  if v_bad is not null then
    raise exception 'These foreign keys would block deleting a night: %. Nothing was changed.', v_bad;
  end if;

  -- A tagged person's copy must survive: unlinked, never deleted.
  if not exists (select 1 from pg_constraint c
                 where c.contype = 'f'
                   and c.conrelid = 'public.nights'::regclass
                   and c.confrelid = 'public.nights'::regclass
                   and c.confdeltype = 'n')
     or exists (select 1 from pg_constraint c
                where c.contype = 'f'
                  and c.conrelid = 'public.nights'::regclass
                  and c.confrelid = 'public.nights'::regclass
                  and c.confdeltype <> 'n') then
    raise exception 'nights.tagged_from_night_id must be ON DELETE SET NULL, or deleting a night would delete friends'' copies. Nothing was changed.';
  end if;
end $$;


-- 1. Who left what ------------------------------------------------------------------
-- One row per person per night they left, with what rejoin_night puts back. No
-- client access: the functions below are the only way in.
create table if not exists lore_private.night_leaves (
  night_id    uuid not null references public.nights (id) on delete cascade,
  user_id     uuid not null references public.users (id) on delete cascade,
  left_at     timestamptz not null default now(),
  -- Their tags: [{stop_id (null: the whole night), tagged_by, created_at}].
  tags        jsonb not null default '[]'::jsonb,
  -- Their own nights that were copies of it.
  copies      uuid[] not null default '{}',
  -- Their own nights this put into left_shared_nights (not ones already there).
  nights_left uuid[] not null default '{}',
  primary key (night_id, user_id)
);
create index if not exists night_leaves_user_id_idx on lore_private.night_leaves (user_id);

-- The link group each of their stops was in. The stop says whose it is.
create table if not exists lore_private.night_leave_links (
  night_id uuid not null references public.nights (id) on delete cascade,
  stop_id  uuid not null references public.stops (id) on delete cascade,
  group_id uuid not null,
  primary key (night_id, stop_id)
);
create index if not exists night_leave_links_stop_id_idx on lore_private.night_leave_links (stop_id);
create index if not exists night_leave_links_group_id_idx on lore_private.night_leave_links (group_id);

alter table lore_private.night_leaves enable row level security;
alter table lore_private.night_leave_links enable row level security;
revoke all on lore_private.night_leaves, lore_private.night_leave_links from public, anon, authenticated;

-- Has the owner of one of these nights left the other?
create or replace function lore_private.left_between(p_night_a uuid, p_night_b uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.nights a
    join public.nights b on b.id = p_night_b
    join lore_private.night_leaves l
      on (l.night_id = a.id and l.user_id = b.user_id)
      or (l.night_id = b.id and l.user_id = a.user_id)
    where a.id = p_night_a
  );
$$;

-- p_uid's own nights tied to p_night_id: copies of it, and nights with a stop
-- linked to one of its stops.
create or replace function lore_private.nights_tied_to(p_night_id uuid, p_uid uuid)
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select n.id
  from public.nights n
  where n.tagged_from_night_id = p_night_id
    and n.user_id = p_uid
    and n.id <> p_night_id
  union
  select n.id
  from public.stops theirs
  join public.stops s on s.linked_group_id = theirs.linked_group_id
  join public.nights n on n.id = s.night_id
  where theirs.night_id = p_night_id
    and n.user_id = p_uid
    and n.id <> p_night_id;
$$;

-- Someone else's night that a tag would let the caller read: what
-- caller_can_read_night (#201) asks besides being a follower or tagged.
create or replace function lore_private.night_open_to_caller(p_night_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.nights n
    where n.id = p_night_id
      and n.user_id <> auth.uid()
      and n.visibility = 'public'
      and not lore_private.block_between(auth.uid(), n.user_id)
      and public.friend_profiles_can_view(n.user_id)
  );
$$;

revoke all on function lore_private.left_between(uuid, uuid) from public, anon, authenticated;
revoke all on function lore_private.nights_tied_to(uuid, uuid) from public, anon, authenticated;
revoke all on function lore_private.night_open_to_caller(uuid) from public, anon, authenticated;


-- 2. delete_night ------------------------------------------------------------------
-- Returns the caller's own files for the night that are still in Storage. The
-- app deletes those next. An empty answer means there is nothing left to do,
-- whether or not there was ever a night.
create or replace function public.delete_night(p_night_id uuid)
returns table (bucket_id text, name text)
language plpgsql
volatile
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  v_uid  uuid := auth.uid();
  v_date public.nights.date%type;
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;

  select n.date into v_date
  from public.nights n
  where n.id = p_night_id
    and n.user_id = v_uid;

  if found then
    -- link_my_night's lock for that date, so a friend saving the same night at
    -- this moment can't link a stop to one that is going.
    perform pg_advisory_xact_lock(hashtextextended('lore.link_night:' || v_date, 0));

    -- Friends' stops whose group is named after a stop on this night: a fresh
    -- name per group (see the header).
    with labels as materialized (
      select s.id as old_label, gen_random_uuid() as new_label
      from public.stops s
      where s.night_id = p_night_id
    ), kept as (
      update lore_private.night_leave_links k
      set group_id = l.new_label
      from labels l
      where k.group_id = l.old_label
        and k.night_id <> p_night_id
    )
    update public.stops f
    set linked_group_id = l.new_label
    from labels l
    where f.linked_group_id = l.old_label
      and f.night_id <> p_night_id;

    -- The line suggested_follows shows when the night can't be read.
    update public.user_follow_suggestions g
    set reason = 'You were out together', reason_night_id = null
    where g.reason_night_id = p_night_id;

    delete from public.nights n
    where n.id = p_night_id
      and n.user_id = v_uid;
  end if;

  -- Only the caller's folder, and only for a night that is gone: the files of a
  -- night that still exists are never offered up for deletion.
  return query
    select o.bucket_id::text, o.name::text
    from storage.objects o
    where o.bucket_id in ('night-photos', 'night-cards')
      and (storage.foldername(o.name))[1] = v_uid::text
      and lower((storage.foldername(o.name))[2]) = p_night_id::text
      and not exists (select 1 from public.nights n where n.id = p_night_id)
    order by 1, 2;
end
$$;

revoke all on function public.delete_night(uuid) from public, anon;
grant execute on function public.delete_night(uuid) to authenticated;


-- 3. leave_night --------------------------------------------------------------------
-- Only rows that are the caller's are matched, so there is no ownership check to
-- get wrong and nothing to tell apart for the caller. On their own night it does
-- nothing, and nothing is recorded for someone who isn't on the night.
create or replace function public.leave_night(p_night_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  v_uid    uuid := auth.uid();
  v_date   public.nights.date%type;
  v_tags   jsonb;
  v_copies uuid[];
  v_tied   uuid[];
  v_mine   uuid;
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;

  select n.date into v_date
  from public.nights n
  where n.id = p_night_id
    and n.user_id <> v_uid;
  if not found then
    return;
  end if;
  -- link_my_night's lock for that date, so a save can't link the two meanwhile. A
  -- double tap waits here too, and then finds nothing left to do.
  perform pg_advisory_xact_lock(hashtextextended('lore.link_night:' || v_date, 0));

  -- What there is to leave, read before any of it goes.
  select jsonb_agg(jsonb_build_object('stop_id', t.stop_id, 'tagged_by', t.tagged_by,
                                      'created_at', t.created_at))
  into v_tags
  from public.night_tags t
  where t.night_id = p_night_id
    and t.tagged_user_id = v_uid;
  v_copies := array(select n.id from public.nights n
                    where n.tagged_from_night_id = p_night_id and n.user_id = v_uid);
  v_tied := array(select t.id from lore_private.nights_tied_to(p_night_id, v_uid) as t(id));
  if v_tags is null and cardinality(v_tied) = 0 then
    return;
  end if;

  insert into lore_private.night_leaves (night_id, user_id, tags, copies, nights_left)
  values (p_night_id, v_uid, coalesce(v_tags, '[]'::jsonb), v_copies,
          array(select t.id from unnest(v_tied) as t(id)
                where not exists (select 1 from lore_private.left_shared_nights l
                                  where l.night_id = t.id)))
  on conflict (night_id, user_id) do nothing;
  insert into lore_private.night_leave_links (night_id, stop_id, group_id)
  select p_night_id, s.id, s.linked_group_id
  from public.stops s
  where s.night_id = any(v_tied)
    and s.linked_group_id is not null
  on conflict (night_id, stop_id) do nothing;

  delete from public.night_tags t
  where t.night_id = p_night_id
    and t.tagged_user_id = v_uid;

  -- A night already left, with nothing linked since, is as it should be.
  for v_mine in
    select t.id from unnest(v_tied) as t(id)
    where not exists (select 1 from lore_private.left_shared_nights l where l.night_id = t.id)
       or exists (select 1 from public.stops s
                  where s.night_id = t.id and s.linked_group_id is not null)
  loop
    perform public.leave_shared_night(v_mine);
  end loop;

  update public.nights n
  set tagged_from_night_id = null
  where n.tagged_from_night_id = p_night_id
    and n.user_id = v_uid;
end
$$;

revoke all on function public.leave_night(uuid) from public, anon;
grant execute on function public.leave_night(uuid) to authenticated;


-- 4. rejoin_night and my_left_nights --------------------------------------------------
-- True when the caller is on the night afterwards, so a call whose reply was lost
-- can be made again. False for everything else, all alike (see the header).
create or replace function public.rejoin_night(p_night_id uuid)
returns boolean
language plpgsql
volatile
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  v_uid   uuid := auth.uid();
  v_date  public.nights.date%type;
  v_owner uuid;
  v_leave lore_private.night_leaves%rowtype;
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;

  select n.date, n.user_id into v_date, v_owner
  from public.nights n
  where n.id = p_night_id
    and lore_private.night_open_to_caller(n.id);
  if not found then
    return false;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('lore.link_night:' || v_date, 0));

  -- First, or the triggers below would undo the rest.
  delete from lore_private.night_leaves l
  where l.night_id = p_night_id
    and l.user_id = v_uid
  returning l.* into v_leave;

  if found then
    -- The push_night_tags trigger reads this: their own tap shouldn't send them
    -- "tagged you on a night".
    perform set_config('lore.rejoining', 'on', true);
    insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id, created_at)
    select p_night_id, v_uid, t.tagged_by, t.stop_id, t.created_at
    from jsonb_to_recordset(v_leave.tags) as t(stop_id uuid, tagged_by uuid, created_at timestamptz)
    where t.stop_id is null
       or exists (select 1 from public.stops s where s.id = t.stop_id and s.night_id = p_night_id)
    on conflict on constraint night_tags_one_per_person do nothing;
    -- Every stop they were tagged at is gone: the night itself, then.
    if jsonb_array_length(v_leave.tags) > 0
       and not exists (select 1 from public.night_tags t
                       where t.night_id = p_night_id and t.tagged_user_id = v_uid) then
      insert into public.night_tags (night_id, tagged_user_id, tagged_by)
      values (p_night_id, v_uid, v_owner);
    end if;
    perform set_config('lore.rejoining', '', true);

    -- Automatic linking again, unless they have tapped Leave on that night since
    -- (leave_shared_night moves left_at).
    delete from lore_private.left_shared_nights l
    where l.night_id = any(v_leave.nights_left)
      and l.user_id = v_uid
      and l.left_at = v_leave.left_at;

    update public.nights n
    set tagged_from_night_id = p_night_id
    where n.id = any(v_leave.copies)
      and n.user_id = v_uid
      and n.tagged_from_night_id is null;

    -- stops_respect_night_leave still keeps a stop out of a group that holds
    -- another night they have left.
    update public.stops s
    set linked_group_id = k.group_id
    from lore_private.night_leave_links k, public.nights n
    where k.night_id = p_night_id
      and s.id = k.stop_id
      and n.id = s.night_id
      and n.user_id = v_uid
      and s.linked_group_id is null;
    delete from lore_private.night_leave_links k
    using public.stops s, public.nights n
    where k.night_id = p_night_id
      and s.id = k.stop_id
      and n.id = s.night_id
      and n.user_id = v_uid;
  end if;

  return exists (select 1 from public.night_tags t
                 where t.night_id = p_night_id and t.tagged_user_id = v_uid)
      or exists (select 1 from lore_private.nights_tied_to(p_night_id, v_uid));
end
$$;

-- Where the app offers Rejoin: one row per night, or one per copy the caller has
-- of it. Only nights rejoin_night would put them back on.
create or replace function public.my_left_nights()
returns table (night_id uuid, copy_id uuid)
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  select l.night_id, c.id
  from lore_private.night_leaves l
  left join public.nights c on c.id = any(l.copies) and c.user_id = l.user_id
  where l.user_id = auth.uid()
    and lore_private.night_open_to_caller(l.night_id)
  order by l.left_at desc, l.night_id, c.id
$$;

revoke all on function public.rejoin_night(uuid) from public, anon;
grant execute on function public.rejoin_night(uuid) to authenticated;
revoke all on function public.my_left_nights() from public, anon;
grant execute on function public.my_left_nights() to authenticated;


-- 5. Leaving holds: the triggers --------------------------------------------------------
-- A tag on someone who left is skipped. For a signed-in person who is neither the
-- night's owner nor the one being tagged it is passed straight on, and the
-- night_tags insert rule refuses it. Skipping it for them would answer differently
-- from any other tag they try, and so tell them that someone had left (the same
-- reasoning as night_tags_block_guard).
create or replace function lore_private.night_tags_respect_leave()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (select 1
             from lore_private.night_leaves l
             join public.nights n on n.id = l.night_id
             where l.night_id = new.night_id
               and l.user_id = new.tagged_user_id
               and (auth.uid() is null or auth.uid() in (n.user_id, l.user_id))) then
    return null;
  end if;
  return new;
end $$;

drop trigger if exists left_no_tag on public.night_tags;
create trigger left_no_tag
  before insert or update on public.night_tags
  for each row execute function lore_private.night_tags_respect_leave();

-- A stop never joins a link group that holds a stop on a night its owner left, or
-- a stop of someone who left its night. Unlike stops_respect_leave (#234) this
-- holds for the person themselves too: their way back is rejoin_night.
create or replace function lore_private.stops_respect_night_leave()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (select 1
             from public.stops o
             where o.linked_group_id = new.linked_group_id
               and o.night_id <> new.night_id
               and lore_private.left_between(new.night_id, o.night_id)) then
    new.linked_group_id := null;
  end if;
  return new;
end $$;

drop trigger if exists stops_respect_night_leave on public.stops;
create trigger stops_respect_night_leave
  before insert or update of linked_group_id on public.stops
  for each row
  when (new.linked_group_id is not null)
  execute function lore_private.stops_respect_night_leave();

-- A night of theirs is saved as usual, but not as a copy of one they left (a save
-- that was waiting to be retried, or an older build).
create or replace function lore_private.nights_respect_leave()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (select 1 from lore_private.night_leaves l
             where l.night_id = new.tagged_from_night_id
               and l.user_id = new.user_id) then
    new.tagged_from_night_id := null;
  end if;
  return new;
end $$;

drop trigger if exists nights_respect_leave on public.nights;
create trigger nights_respect_leave
  before insert or update of tagged_from_night_id on public.nights
  for each row
  when (new.tagged_from_night_id is not null)
  execute function lore_private.nights_respect_leave();

revoke all on function lore_private.night_tags_respect_leave() from public, anon, authenticated;
revoke all on function lore_private.stops_respect_night_leave() from public, anon, authenticated;
revoke all on function lore_private.nights_respect_leave() from public, anon, authenticated;

-- The same trigger as 20261209060000_push_webhooks.sql, except for the tags
-- rejoin_night puts back. Clients can't set lore.rejoining.
do $$
begin
  if exists (select 1 from pg_trigger
             where tgname = 'push_night_tags' and tgrelid = 'public.night_tags'::regclass) then
    drop trigger push_night_tags on public.night_tags;
    create trigger push_night_tags
      after insert on public.night_tags
      for each row
      when (coalesce(current_setting('lore.rejoining', true), '') <> 'on')
      execute function lore_private.push_notify_webhook();
  end if;
end $$;


-- 6. Leaving holds: the two functions that link and tag on their own ---------------------
-- #234's body, with one more "continue when".
create or replace function public.link_my_night(p_night uuid)
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid   uuid := auth.uid();
  v_night public.nights%rowtype;
  v_me_private boolean;
  r       record;
  v_mine  uuid;
  v_their uuid;
  v_done  uuid[] := '{}';
begin
  if v_uid is null then
    raise exception 'link_my_night: not signed in' using errcode = '42501';
  end if;
  select * into v_night from public.nights n where n.id = p_night;
  if v_night.id is null or v_night.user_id <> v_uid then
    raise exception 'link_my_night: not your night' using errcode = '42501';
  end if;
  if v_night.visibility <> 'public' or v_night.date is null then
    return 0;
  end if;
  -- Section 4b: the caller's setting is off, or they left this night's links.
  if not coalesce((select u.auto_link_nights from public.users u where u.id = v_uid), true)
     or exists (select 1 from lore_private.left_shared_nights l where l.night_id = p_night) then
    return 0;
  end if;

  -- Dec 13 security fix (Ben's review): see the theirs CTE below.
  v_me_private := coalesce((select u.is_private from public.users u where u.id = v_uid), false);

  -- Two friends saving the same night at once don't race.
  perform pg_advisory_xact_lock(hashtextextended('lore.link_night:' || v_night.date, 0));

  for r in
    with friends as (
      select f.following_id as uid
      from public.follows f
      join public.follows b on b.follower_id = f.following_id and b.following_id = v_uid
      where f.follower_id = v_uid
      union
      -- Dec 14 hardening: someone the caller tagged on this night, only if they let the caller
      -- in (follow the caller, or are a private account the caller follows). A tag alone is not
      -- a relationship: anyone can tag a public account.
      select t.tagged_user_id from public.night_tags t
      where t.night_id = p_night
        and lore_private.tag_links_people(v_uid, t.tagged_user_id)
      union
      -- Dec 14 hardening: an owner who tagged the caller on their night this date, only if the
      -- caller let them in (the caller's automatic run after a save is not consent to a stranger
      -- who tagged them).
      select n.user_id from public.night_tags t join public.nights n on n.id = t.night_id
      where t.tagged_user_id = v_uid and n.date = v_night.date
        and t.tagged_by = n.user_id
        and lore_private.tag_links_people(n.user_id, v_uid)
    ),
    mine as (
      select s.id, lore_private.core_place_key(s.name, s.latitude, s.longitude) as k,
             lore_private.night_minutes(s.time_minutes) as m
      from public.stops s
      where s.night_id = p_night and s.place_kind = 'venue' and s.time_minutes is not null
    ),
    theirs as (
      select s.id, s.created_at, lore_private.core_place_key(s.name, s.latitude, s.longitude) as k,
             lore_private.night_minutes(s.time_minutes) as m
      from public.nights n
      join friends fr on fr.uid = n.user_id
      join public.stops s on s.night_id = n.id
      where n.date = v_night.date
        and n.user_id <> v_uid
        and n.visibility = 'public'
        and not lore_private.block_between(v_uid, n.user_id)
        -- Dec 13 security fix (Ben's review). The friends set includes anyone the caller
        -- tagged, and anyone can tag a private account they don't follow; this function
        -- reads that person's stops as its owner, so a venue/time match used to link them
        -- (count 1, linked_group_id set) and tell the caller where a private account was.
        -- Both sides must be able to see each other's account:
        --   * the caller may see the friend (not a private account they don't follow), and
        --   * the friend may see the caller (a private caller is linked only with their
        --     followers), so a private account's own save never links them into the group
        --     of someone who can't see them (set_stop_people would hand that person its id).
        and public.friend_profiles_can_view(n.user_id)
        and (not v_me_private
             or exists (select 1 from public.follows f
                        where f.follower_id = n.user_id and f.following_id = v_uid))
        -- Section 4b: never auto-link to a friend with the setting off, or to a night they left.
        and coalesce((select u.auto_link_nights from public.users u where u.id = n.user_id), true)
        and not exists (select 1 from lore_private.left_shared_nights l where l.night_id = n.id)
        and s.place_kind = 'venue'
        and s.time_minutes is not null
    )
    select m.id as mine, t.id as theirs
    from mine m
    join theirs t on t.k = m.k
    where m.k is not null and abs(m.m - t.m) <= 90
    order by abs(m.m - t.m), t.created_at, t.id
  loop
    select s.linked_group_id into v_mine from public.stops s where s.id = r.mine;
    select s.linked_group_id into v_their from public.stops s where s.id = r.theirs;
    -- Never merge two groups (a stop someone was taken out of stays out).
    continue when v_mine is not null and v_their is not null;
    -- leave_night: nor join two sides where one person has left another's night,
    -- counting everyone already in either stop's group.
    continue when exists (
      select 1
      from public.stops a, public.stops b
      where (a.id = r.mine or a.linked_group_id = v_mine)
        and (b.id = r.theirs or b.linked_group_id = v_their)
        and lore_private.left_between(a.night_id, b.night_id));
    update public.stops s
    set linked_group_id = coalesce(v_mine, v_their, r.theirs)
    where s.id in (r.mine, r.theirs) and s.linked_group_id is null;
    v_done := v_done || r.mine;
  end loop;

  return (select count(distinct x)::integer from unnest(v_done) x);
end $$;

revoke all on function public.link_my_night(uuid) from public, anon;
grant execute on function public.link_my_night(uuid) to authenticated;

-- #197's body, with one more 'invalid'.
create or replace function public.claim_pending_night_tag(token text)
returns table (status text, night_id uuid, night_title text)
language plpgsql
volatile
security definer
set search_path = ''
as $function$
#variable_conflict use_column
declare
  v_uid uuid := auth.uid();
  v_token text := pg_catalog.lower(pg_catalog.btrim(coalesce(claim_pending_night_tag.token, '')));
  v_row public.pending_night_tags%rowtype;
  v_title text;
  v_owner uuid;
  v_public boolean;
  v_show boolean := false;
begin
  if v_uid is null then
    raise exception 'Sign in to claim this night.' using errcode = '42501';
  end if;

  if v_token !~ '^[0-9a-f]{32}$' then
    return query select 'invalid'::text, null::uuid, null::text;
    return;
  end if;

  -- Locked, so two claims of one token can't both win.
  select p.* into v_row
  from public.pending_night_tags p
  where p.token = v_token
  for update;

  if not found then
    return query select 'invalid'::text, null::uuid, null::text;
    return;
  end if;

  -- A block either way reads as an unknown token, whatever the token's state: checked
  -- before the claimed branch, so a claimer the inviter later blocks can't keep
  -- re-reading the night through the old link. The token stays as it was.
  if lore_private.block_between(v_row.inviter_id, v_uid) then
    return query select 'invalid'::text, null::uuid, null::text;
    return;
  end if;

  -- leave_night: a link doesn't put someone back on a night they left; rejoin_night
  -- does. The token stays as it was.
  if exists (select 1 from lore_private.night_leaves l
             where l.night_id = v_row.night_id and l.user_id = v_uid) then
    return query select 'invalid'::text, null::uuid, null::text;
    return;
  end if;

  select n.title, n.user_id, (n.visibility = 'public') into v_title, v_owner, v_public
  from public.nights n
  where n.id = v_row.night_id;

  -- Already claimed. By the caller: the same answer again, nothing written.
  -- By anyone else: the same answer as an unknown token.
  if v_row.claimed_at is not null then
    if v_row.claimed_by = v_uid then
      -- The title only if this caller may read the night today (a removed tag or a
      -- private account closes it), the same test the night's own policies use.
      v_show := v_public and public.friend_profiles_can_view(v_owner)
                and public.can_see_night(v_row.night_id);
      return query select 'claimed'::text, v_row.night_id,
                          case when v_show then v_title else null end;
    else
      return query select 'invalid'::text, null::uuid, null::text;
    end if;
    return;
  end if;

  if v_row.inviter_id = v_uid then
    return query select 'own'::text, null::uuid, null::text;
    return;
  end if;

  if v_row.expires_at <= pg_catalog.now() then
    return query select 'expired'::text, null::uuid, null::text;
    return;
  end if;

  -- The same tag the night's owner would have made: the whole night, tagged by them.
  insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id)
  values (v_row.night_id, v_uid, v_row.inviter_id, null)
  on conflict on constraint night_tags_one_per_person do nothing;

  update public.pending_night_tags p
  set claimed_by = v_uid, claimed_at = pg_catalog.now()
  where p.id = v_row.id;

  v_show := v_public and public.friend_profiles_can_view(v_owner)
            and public.can_see_night(v_row.night_id);
  return query select 'claimed'::text, v_row.night_id,
                      case when v_show then v_title else null end;
end
$function$;

revoke all on function public.claim_pending_night_tag(text) from public, anon;
grant execute on function public.claim_pending_night_tag(text) to authenticated;


-- 7. Self-test (a failure undoes the whole file) --------------------------------------
do $$
declare
  f        regprocedure;
  v_nobody uuid := gen_random_uuid();
begin
  foreach f in array array['public.delete_night(uuid)'::regprocedure,
                           'public.leave_night(uuid)'::regprocedure,
                           'public.rejoin_night(uuid)'::regprocedure,
                           'public.my_left_nights()'::regprocedure] loop
    if not (select p.prosecdef from pg_proc p where p.oid = f) then
      raise exception 'Self-test: % should be SECURITY DEFINER', f;
    end if;
    if not exists (select 1 from pg_proc p, unnest(p.proconfig) as cfg
                   where p.oid = f and cfg = 'search_path=pg_catalog, public, pg_temp') then
      raise exception 'Self-test: % should have a pinned search_path', f;
    end if;
    if not has_function_privilege('authenticated', f, 'EXECUTE') then
      raise exception 'Self-test: authenticated should be able to run %', f;
    end if;
    if has_function_privilege('anon', f, 'EXECUTE') then
      raise exception 'Self-test: anon must not be able to run %', f;
    end if;
    if exists (select 1 from pg_proc p, aclexplode(p.proacl) a
               where p.oid = f and a.grantee = 0) then
      raise exception 'Self-test: PUBLIC must not be able to run %', f;
    end if;
  end loop;

  if (select count(*) from pg_trigger g
      where not g.tgisinternal
        and ((g.tgrelid = 'public.night_tags'::regclass and g.tgname = 'left_no_tag')
             or (g.tgrelid = 'public.stops'::regclass and g.tgname = 'stops_respect_night_leave')
             or (g.tgrelid = 'public.nights'::regclass and g.tgname = 'nights_respect_leave'))) <> 3 then
    raise exception 'Self-test: a trigger that keeps people off a night they left is missing';
  end if;
  if has_table_privilege('authenticated', 'lore_private.night_leaves', 'SELECT')
     or has_table_privilege('authenticated', 'lore_private.night_leave_links', 'SELECT') then
    raise exception 'Self-test: authenticated must not be able to read who left a night';
  end if;

  -- Run all four as a user id nobody has, on a night id nobody has. None finds a
  -- row to change.
  perform set_config('request.jwt.claims',
                     json_build_object('sub', v_nobody, 'role', 'authenticated')::text, true);
  if auth.uid() is distinct from v_nobody then
    raise exception 'Self-test could not act as a test user (auth.uid() did not follow request.jwt.claims)';
  end if;
  if exists (select 1 from public.delete_night(gen_random_uuid())) then
    raise exception 'Self-test: delete_night listed files for a user id that does not exist';
  end if;
  perform public.leave_night(gen_random_uuid());
  if public.rejoin_night(gen_random_uuid()) then
    raise exception 'Self-test: rejoin_night said yes to a night that does not exist';
  end if;
  if exists (select 1 from public.my_left_nights()) then
    raise exception 'Self-test: my_left_nights listed a night for a user id that does not exist';
  end if;
  perform set_config('request.jwt.claims', '', true);
end $$;

-- Let PostgREST see the new functions straight away.
notify pgrst, 'reload schema';

commit;
