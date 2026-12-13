-- 20261213210000_leave_delete_night.sql
--
-- Delete night and Leave this night.
--
-- NOT APPLIED. Ben applies by hand in the Supabase SQL editor, as postgres,
-- after his OK. Nothing in the app or CI runs this file.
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
--     stops, night_photos rows, night_tags, night_likes, night_comments, and
--     any later table that cascades from nights (pending_night_tags in #197).
--     The share card's url and the cover photo id are columns on the night.
--   Kept, unlinked: a tagged person's own copy ("Rank it too"). It is their
--     night, with their stops, photos and ranking. nights.tagged_from_night_id
--     is ON DELETE SET NULL, so the copy becomes an ordinary night of theirs.
--   Kept: other people's want_to_do rows saved from the night (theirs, no
--     foreign key), reports about it (no foreign key on purpose, so moderation
--     still has them), and badges already earned.
--   Counts worked out from the tables (compare_night, together_stats in #189)
--     drop the night on their own.
--   Files: SQL can't delete Storage files (see 20261208090000_delete_account.sql),
--     so the function returns the caller's own files for that night and the app
--     removes them through the Storage API, which lore_account_files_delete_own
--     already allows. Rows first, then files: a file that fails to delete is an
--     orphan to try again, while a deleted file with its row still there would
--     be a broken photo on a live night.
--
-- leave_night: what happens
--   Every tag of the caller on that night goes, whole-night and per-stop, and
--   the caller's own copy of it is unlinked and kept. The night, its other tags
--   and other people's copies are not touched. The owner isn't notified.
--   It works on a private night and when one has blocked the other: you can
--   always take your own name off.
--
-- Nothing to learn from either: for a night that is missing, private, blocked
-- or simply not yours, both do nothing and answer exactly as they do for a night
-- id that never existed. That also makes both safe to call twice, and calling
-- delete_night again lists any files still left.
--
-- Not the same as leave_shared_night (the overlapping nights work, not merged).
-- That one unlinks the caller's OWN night from friends' nights at the same
-- place. This one removes the caller from SOMEONE ELSE'S night.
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
  if to_regclass('public.nights') is null or to_regclass('public.stops') is null
     or to_regclass('public.night_photos') is null or to_regclass('public.night_tags') is null then
    raise exception 'public.nights, stops, night_photos or night_tags is missing. Nothing was changed.';
  end if;
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'nights'
                   and column_name = 'tagged_from_night_id') then
    raise exception 'public.nights.tagged_from_night_id is missing. Apply 20261209143834_compare_with_friends.sql first. Nothing was changed.';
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

  -- stops, photos and tags must go with the night. The app's copy depends on it.
  select string_agg(t.tbl, ', ') into v_bad
  from (values ('stops'), ('night_photos'), ('night_tags')) as t(tbl)
  where not exists (select 1 from pg_constraint c
                    where c.contype = 'f'
                      and c.conrelid = to_regclass('public.' || t.tbl)
                      and c.confrelid = 'public.nights'::regclass
                      and c.confdeltype = 'c');
  if v_bad is not null then
    raise exception 'These tables do not cascade from nights: %. Nothing was changed.', v_bad;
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
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;

  delete from public.nights n
  where n.id = p_night_id
    and n.user_id = v_uid;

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
-- get wrong and nothing to tell apart for the caller. An owner can't be tagged
-- on their own night by the app; if they were, this removes only that tag.
create or replace function public.leave_night(p_night_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;

  delete from public.night_tags t
  where t.night_id = p_night_id
    and t.tagged_user_id = v_uid;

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

  -- Run both as a user id nobody has, on a night id nobody has. Every statement
  -- in them runs against the real tables and matches no rows.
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
