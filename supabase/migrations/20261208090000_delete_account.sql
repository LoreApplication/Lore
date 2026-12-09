-- 20261208090000_delete_account.sql
--
-- Delete account (CB-31): a signed-in person can permanently delete their own
-- account and everything in it.
--
-- NOAH: NOT APPLIED. Nothing in the app or CI runs this file. Paste the whole
-- file into the Supabase SQL editor and run it as postgres (the editor's
-- default). The steps, the checks and a throwaway-account test are in
-- docs/delete-account.md.
--
-- It is one transaction: if any statement fails, nothing changes. It is safe
-- to run again. It only adds things, and deletes no data when it is applied:
--   * delete_my_account(p_dry_run)  deletes the CALLER's rows and login
--   * list_my_account_files()       lists the CALLER's files in Storage
--   * two Storage policies (lore_account_files_*) so a person can remove the
--     files in their own folder
-- It drops no policy it did not create, changes no existing policy, function,
-- table or grant, and revokes nothing from service_role.
--
-- Before it commits it tests itself: it runs delete_my_account as a made-up
-- user id that nobody has, as a dry run. If a table or column isn't what the
-- function expects, the error shows up here, now, and nothing is installed.
--
-- Until this is applied the app's Delete account button answers "Deleting
-- accounts isn't switched on yet." and deletes nothing.

begin;

-- 0. Preconditions -----------------------------------------------------------
-- Both functions are SECURITY DEFINER: they run as whoever runs this file.
-- That role has to get past row level security, delete from auth.users, and
-- read storage.objects. postgres does all three.
do $$
declare
  t text;
  c text[];
begin
  foreach t in array array['users', 'invites', 'follows', 'nights', 'stops', 'night_photos'] loop
    if to_regclass('public.' || t) is null then
      raise exception 'public.% is missing; this migration expects it', t;
    end if;
  end loop;

  -- delete_my_account finds a night's stops and photos through uuid columns.
  -- A column of another type would be skipped without a word, so refuse here.
  foreach c slice 1 in array array[
    ['users', 'id'], ['nights', 'id'], ['nights', 'user_id'], ['stops', 'id'],
    ['stops', 'night_id'], ['night_photos', 'night_id']
  ] loop
    if not exists (select 1 from pg_attribute a
                   where a.attrelid = to_regclass('public.' || c[1])
                     and a.attname = c[2]
                     and a.attnum > 0
                     and not a.attisdropped
                     and a.atttypid = 'uuid'::regtype) then
      raise exception 'public.%.% is missing or is not a uuid; delete_my_account expects a uuid', c[1], c[2];
    end if;
  end loop;

  if not exists (select 1 from pg_roles
                 where rolname = current_user and (rolsuper or rolbypassrls)) then
    raise exception 'Run this as postgres (the SQL editor''s default), not %', current_user;
  end if;

  if not has_table_privilege(current_user, 'auth.users', 'DELETE') then
    raise exception '% may not delete from auth.users, so the login could not be removed', current_user;
  end if;

  if not has_table_privilege(current_user, 'storage.objects', 'SELECT') then
    raise exception '% may not read storage.objects, so leftover files could not be detected', current_user;
  end if;
end $$;


-- 1. Storage: a person can see and remove the files in their own folder -------
-- SQL must not delete Storage files: deleting a storage.objects row leaves the
-- file itself behind (newer Supabase projects refuse the delete outright). So
-- the app removes the files through the Storage API, as the signed-in person,
-- before it asks for the account to be deleted. The Storage API needs SELECT
-- and DELETE on the rows for that.
--
-- Every upload goes to <user id>/... in these three buckets. These policies
-- reach that folder and nothing else. Keep the bucket list the same as the
-- one in both functions below.
drop policy if exists lore_account_files_select_own on storage.objects;
create policy lore_account_files_select_own on storage.objects
  for select to authenticated
  using (bucket_id in ('avatars', 'night-photos', 'night-cards')
         and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists lore_account_files_delete_own on storage.objects;
create policy lore_account_files_delete_own on storage.objects
  for delete to authenticated
  using (bucket_id in ('avatars', 'night-photos', 'night-cards')
         and (storage.foldername(name))[1] = (select auth.uid())::text);


-- 2. list_my_account_files ----------------------------------------------------
-- Every Storage file in the caller's own folder: avatars (old ones too, each
-- upload is a new file), night and stop photos, and saved share cards. Reads
-- storage.objects directly so it also finds files whose night_photos row was
-- never written. Returns names only, and only the caller's.
create or replace function public.list_my_account_files()
returns table (bucket_id text, name text)
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  select o.bucket_id::text, o.name::text
  from storage.objects o
  where auth.uid() is not null
    and o.bucket_id in ('avatars', 'night-photos', 'night-cards')
    and (storage.foldername(o.name))[1] = auth.uid()::text
  order by o.bucket_id, o.name;
$$;

-- Signed-in people only. service_role is left as it is (not revoked): it has
-- no auth.uid(), so this returns nothing for it.
revoke all on function public.list_my_account_files() from public, anon;
grant execute on function public.list_my_account_files() to authenticated;


-- 3. delete_my_account ----------------------------------------------------------
-- Deletes everything that belongs to auth.uid(), children before parents, then
-- the profile, then the login. It takes no user id: the only account it can
-- touch is the caller's. It is one transaction, so it is all or nothing.
--
-- p_dry_run = true runs every delete and then undoes all of them. The app
-- calls that first, before it removes any file, so an account that can't be
-- deleted (say a new table still points at it) is found out while everything
-- is still intact.
--
-- p_dry_run = false is the real thing. It refuses (SQLSTATE LORE1) while the
-- account still has files in Storage, so a deleted account never leaves
-- photos behind.
--
-- What it deletes, in order:
--   1. rows that hang off the person's stops: every public table with a uuid
--      stop_id column (night_tags, night_photos)
--   2. rows that hang off the person's nights: every public table with a uuid
--      night_id column (night_tags, night_photos, likes and comments on those
--      nights if such tables exist), with stops last
--   3. their nights
--   4. follows in both directions, invites in both directions, and tags of
--      them or by them
--   5. every other row of theirs: every public table with a user_id column
--      (night_photos, want_to_do, device_tokens, app_errors, likes, comments)
--   6. their public.users row, then their auth.users row
--
-- Steps 1, 2 and 5 find tables by column name, so a table added later is
-- covered as long as it uses stop_id, night_id or user_id. A table that points
-- at a user some other way is NOT guessed at: if its foreign key blocks the
-- delete, the whole call fails and nothing is deleted. docs/delete-account.md
-- has the query that lists those.
--
-- statement_timeout: API calls are normally cut off after a few seconds. The
-- API applies this setting to the call instead, so a big account has time to
-- finish. If it were ever cut off anyway, the transaction rolls back whole.
create or replace function public.delete_my_account(p_dry_run boolean)
returns void
language plpgsql
volatile
security definer
set search_path = pg_catalog, public, pg_temp
set statement_timeout = '60s'
as $$
declare
  v_uid   uuid := auth.uid();
  v_files bigint;
  r       record;
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;

  if p_dry_run is null then
    raise exception 'p_dry_run must be true or false.' using errcode = '22004';
  end if;

  if not p_dry_run then
    select count(*) into v_files
    from storage.objects o
    where o.bucket_id in ('avatars', 'night-photos', 'night-cards')
      and (storage.foldername(o.name))[1] = v_uid::text;

    if v_files > 0 then
      raise exception 'This account still has % file(s) in Storage. Remove them through the Storage API first.', v_files
        using errcode = 'LORE1';
    end if;
  end if;

  begin
    -- Check deferred foreign keys now, not at commit, so a dry run is honest.
    set constraints all immediate;

    -- Hold the profile row. An insert that is in flight on a table with a
    -- foreign key to public.users waits for this delete and then fails,
    -- instead of slipping in behind it. (Tables with no such key get no
    -- protection from this.)
    perform 1 from public.users u where u.id = v_uid for update;

    -- 1. Rows that hang off this person's stops.
    for r in
      select c.relname as tbl
      from pg_class c
      join pg_attribute a on a.attrelid = c.oid
      where c.relnamespace = 'public'::regnamespace
        and c.relkind in ('r', 'p')
        and a.attname = 'stop_id'
        and a.attnum > 0
        and not a.attisdropped
        and a.atttypid = 'uuid'::regtype
      order by c.relname
    loop
      execute format(
        'delete from public.%I t
         where t.stop_id in (select s.id
                             from public.stops s
                             join public.nights n on n.id = s.night_id
                             where n.user_id = $1)', r.tbl)
      using v_uid;
    end loop;

    -- 2. Rows that hang off this person's nights. stops goes last: the other
    --    tables can point at a stop.
    for r in
      select c.relname as tbl
      from pg_class c
      join pg_attribute a on a.attrelid = c.oid
      where c.relnamespace = 'public'::regnamespace
        and c.relkind in ('r', 'p')
        and a.attname = 'night_id'
        and a.attnum > 0
        and not a.attisdropped
        and a.atttypid = 'uuid'::regtype
      order by (c.relname = 'stops'), c.relname
    loop
      execute format(
        'delete from public.%I t
         where t.night_id in (select n.id from public.nights n where n.user_id = $1)', r.tbl)
      using v_uid;
    end loop;

    -- 3. The nights themselves.
    delete from public.nights n where n.user_id = v_uid;

    -- 4. Rows that link this person to someone else, in both directions.
    delete from public.follows f where f.follower_id = v_uid or f.following_id = v_uid;
    delete from public.invites i where i.invitee_id = v_uid or i.inviter_id = v_uid;
    if to_regclass('public.night_tags') is not null then
      delete from public.night_tags t where t.tagged_user_id = v_uid or t.tagged_by = v_uid;
    end if;

    -- 5. Every other row that is this person's.
    for r in
      select c.relname as tbl, (a.atttypid = 'uuid'::regtype) as is_uuid
      from pg_class c
      join pg_attribute a on a.attrelid = c.oid
      where c.relnamespace = 'public'::regnamespace
        and c.relkind in ('r', 'p')
        and a.attname = 'user_id'
        and a.attnum > 0
        and not a.attisdropped
        and a.atttypid in ('uuid'::regtype, 'text'::regtype, 'character varying'::regtype)
      order by c.relname
    loop
      execute format('delete from public.%I t where t.user_id = %s',
                     r.tbl, case when r.is_uuid then '$1' else '$1::text' end)
      using v_uid;
    end loop;

    -- 6. The profile, then the login. Deleting the auth.users row also removes
    --    the person's sessions, refresh tokens and identities (auth's own
    --    cascades).
    delete from public.users u where u.id = v_uid;
    delete from auth.users au where au.id = v_uid;

    if p_dry_run then
      -- Undo everything above. Caught three lines down.
      raise exception 'dry run' using errcode = 'LORE0';
    end if;
  exception when sqlstate 'LORE0' then
    null;
  end;
end
$$;

-- Signed-in people only. service_role is left as it is (not revoked): it has
-- no auth.uid(), so the function refuses it with "Not signed in."
revoke all on function public.delete_my_account(boolean) from public, anon;
grant execute on function public.delete_my_account(boolean) to authenticated;


-- 4. Self-test --------------------------------------------------------------------
-- Runs both functions as a user id nobody has. Every statement in them runs
-- against the real tables and matches no rows, and the dry run undoes itself
-- anyway. An error here stops the whole file and nothing is installed.
do $$
declare
  v_nobody uuid := gen_random_uuid();
begin
  perform set_config('request.jwt.claims',
                     json_build_object('sub', v_nobody, 'role', 'authenticated')::text, true);

  if auth.uid() is distinct from v_nobody then
    raise exception 'Self-test could not act as a test user (auth.uid() did not follow request.jwt.claims)';
  end if;

  perform public.delete_my_account(true);

  if exists (select 1 from public.list_my_account_files()) then
    raise exception 'Self-test found files for a user id that does not exist';
  end if;

  perform set_config('request.jwt.claims', '', true);
end $$;


-- Let PostgREST see the new functions straight away.
notify pgrst, 'reload schema';

commit;
