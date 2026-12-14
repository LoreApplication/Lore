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
-- night's owner can remove a tag (night_tags_delete). It adds two functions and
-- changes nothing else: no table, policy, grant or existing function, and no
-- row when it is applied.
--
--   delete_night(p_night_id)  the owner deletes their own night
--   leave_night(p_night_id)   a tagged person takes themselves off a night
--
-- Functions and not a DELETE grant plus policies, because each one is a single
-- fixed action. A policy that let a tagged person delete their tag would also
-- have to let them update nights to unlink their copy, and a DELETE grant on
-- nights would let any client delete rows without learning which files to
-- remove. Both functions are SECURITY DEFINER with a pinned search_path, act
-- only on auth.uid(), take no user id, and can be run by authenticated only.
--
-- delete_night: what happens to everything on the night
--   Deleted, by the foreign keys (ON DELETE CASCADE), in the one statement:
--     stops, night_photos (contributed ones too), night_tags, night_likes,
--     night_comments, pending_night_tags (#197: an unused invite link then
--     answers 'invalid'), and from #227 night_lines, night_stop_additions,
--     verdict_nudges and verdict_nudge_mutes. The daily digest keeps no rows
--     per night: it reads those tables, so the night drops out of the next one.
--     The night's own row in lore_private.left_shared_nights (#204) goes too.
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
--   leave_shared_night (#204). So there is one notion of leaving: the same
--   unlinking, the same row in lore_private.left_shared_nights, and the same
--   protection from link_my_night, the backfill and stops_respect_leave (#234).
--   Last, the copy pointer is cleared. The caller's nights are kept.
--   The two differ only in which night you point at: leave_shared_night takes
--   YOUR night out of everything it is linked with, leave_night takes YOU off
--   SOMEONE ELSE'S night.
--   left_shared_nights holds nights, not people, so there is nothing to record
--   for someone who has no night of their own there. If they log one later it
--   can link like any new night (QUESTION FOR BEN in the PR).
--   The night, its other tags and other people's copies are not touched. The
--   owner isn't notified. It works on a private night and when one has blocked
--   the other: you can always take your own name off. What the caller added to
--   the night (#227) is hidden by shared_night_contributions once they are
--   untagged, not deleted, as when the owner untags someone. Likes and comments
--   stay (QUESTION FOR BEN in the PR).
--
-- Nothing to learn from either: for a night that is missing, private, blocked
-- or simply not yours, both do nothing and answer exactly as they do for a night
-- id that never existed. That also makes both safe to call twice, and calling
-- delete_night again lists any files still left.
--
-- One transaction: if the guard, a step or the self-test fails, nothing
-- changes. Safe to re-run.
--
-- To undo:
--   drop function if exists public.delete_night(uuid);
--   drop function if exists public.leave_night(uuid);
--
-- Tests: supabase/tests/leave_delete_night.sql, pgTAP. Run it with pg_prove or
-- psql on a local stack or a branch DB, never live.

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


-- 1. delete_night ------------------------------------------------------------------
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


-- 2. leave_night --------------------------------------------------------------------
-- Only rows that are the caller's are matched, so there is no ownership check to
-- get wrong and nothing to tell apart for the caller. On their own night it does
-- nothing: an owner can't be tagged on it by the app (if they were, only that
-- tag goes), and the night itself is never one of the nights left below.
create or replace function public.leave_night(p_night_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  v_uid  uuid := auth.uid();
  v_mine uuid;
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;

  delete from public.night_tags t
  where t.night_id = p_night_id
    and t.tagged_user_id = v_uid;

  -- The caller's own nights tied to it: copies of it, and nights with a stop
  -- linked to one of its stops. Before the pointer is cleared, which is how the
  -- copies are found.
  for v_mine in
    select n.id
    from public.nights n
    where n.tagged_from_night_id = p_night_id
      and n.user_id = v_uid
      and n.id <> p_night_id
    union
    select n.id
    from public.stops theirs
    join public.stops s on s.linked_group_id = theirs.linked_group_id
    join public.nights n on n.id = s.night_id
    where theirs.night_id = p_night_id
      and n.user_id = v_uid
      and n.id <> p_night_id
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


-- 3. Self-test (a failure undoes the whole file) --------------------------------------
do $$
declare
  f        regprocedure;
  v_nobody uuid := gen_random_uuid();
begin
  foreach f in array array['public.delete_night(uuid)'::regprocedure,
                           'public.leave_night(uuid)'::regprocedure] loop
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

  -- Run both as a user id nobody has, on a night id nobody has. Neither finds a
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
  perform set_config('request.jwt.claims', '', true);
end $$;

-- Let PostgREST see the new functions straight away.
notify pgrst, 'reload schema';

commit;
