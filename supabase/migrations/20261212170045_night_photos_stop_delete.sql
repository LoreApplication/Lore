-- 20261212170000_night_photos_stop_delete.sql
--
-- Removing a stop in Edit Night also removes that stop's photos. BB-36.
--
-- NOT APPLIED. Ben applies by hand in the Supabase SQL editor, as postgres,
-- after his OK. Nothing in the app or CI runs this file.
--
-- The bug: night_photos.stop_id was created ON DELETE SET NULL
-- (20261208033000_night_photos_stop_id.sql), and night_photos has only SELECT
-- and INSERT for authenticated (20261208050000_rls_policies.sql grants
-- "select, insert" and adds no delete policy). So when Edit Night deletes a
-- stop, its photo rows stay with stop_id null, and they show up as whole-night
-- photos in Edit Night, in friends' feeds and on the share card. Nothing the
-- app can do deletes them.
--
-- What changes (live as of Dec 12, read with pg_constraint / pg_policies /
-- information_schema.role_table_grants):
--     night_photos_stop_id_fkey  FOREIGN KEY (stop_id) REFERENCES stops(id) ON DELETE SET NULL
--     night_photos policies      SELECT (4) and INSERT (night_photos_insert_own_night), no DELETE
--     grants to authenticated    SELECT, INSERT
--   1. night_photos.stop_id becomes ON DELETE CASCADE: deleting a stop deletes
--      its photo rows in the same statement. A photo with stop_id null (a
--      whole-night photo) is not touched by any stop delete.
--   2. New policy night_photos_delete_own_night: the night's owner can delete
--      its photo rows. Same ownership check as night_photos_insert_own_night
--      (the row is yours, its night is yours, its stop if any is in that
--      night). Only authenticated; anon gets nothing.
--   3. grant delete on public.night_photos to authenticated. No UPDATE.
--
-- Why CASCADE and not SET NULL plus an app-side delete: nothing relies on SET
-- NULL. Checked on main and live:
--   * The only stop delete in the app is Edit Night removing stops
--     (SupabaseAPI.saveEditedStops). Stops that stay keep their ids, so a
--     save never deletes and re-inserts a stop (the old delete-and-reinsert
--     replaceStops never reached main).
--   * delete_my_account deletes rows that hang off a stop (night_photos,
--     night_tags) before the stops themselves, so it is unaffected.
--   * No trigger, view or function reads a night_photos row whose stop was
--     deleted. The only trigger on night_photos (badges_photos_ins) is
--     AFTER INSERT. lore_private.badge_metrics counts nights with photos, so
--     a night whose only photos were on a removed stop stops counting; that
--     is the intended result.
--   * night_tags.stop_id is already ON DELETE CASCADE; this makes photos match.
--   * Live has 0 night_photos rows (0 with stop_id null), so there are no
--     orphans to keep or clean up.
-- A cascade also works for every app build: one in the wild that deletes a
-- stop now loses its photo rows too, instead of leaving them on the night.
--
-- Storage: SQL can't delete Storage files (see 20261208090000_delete_account.sql).
-- The app deletes a removed stop's files itself, through the Storage API, from
-- <uid>/<night_id>/<stop_id>/..., which lore_account_files_delete_own and
-- "stop photos: delete own folder" already allow (first folder = auth.uid()).
-- It deletes a file only once its night_photos row is gone, so before this
-- file is applied it keeps the files (and logs that it did).
--
-- One transaction: if the guard, a step or the self-test fails, nothing
-- changes. Safe to re-run: the FK on stop_id is dropped (whatever its name)
-- and made again, the policy is dropped by name and made again, and the grant
-- is idempotent.
--
-- Tests: supabase/tests/night_photos_stop_delete.sql, pgTAP. Run it with
-- pg_prove or psql on a local stack or a branch DB, never live.

begin;

-- 0. Guard ------------------------------------------------------------------------
do $$
begin
  if to_regclass('public.night_photos') is null or to_regclass('public.stops') is null
     or to_regclass('public.nights') is null then
    raise exception 'public.night_photos, public.stops or public.nights is missing. Nothing was changed.';
  end if;
  if (select count(*) from information_schema.columns
      where table_schema = 'public' and table_name = 'night_photos'
        and column_name in ('night_id', 'user_id', 'stop_id', 'url')) <> 4 then
    raise exception 'public.night_photos is missing night_id, user_id, stop_id or url. Apply 20261208033000_night_photos_stop_id.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('public.night_photo_target_is_mine(uuid,uuid)') is null then
    raise exception 'public.night_photo_target_is_mine(uuid, uuid) is missing. Apply 20261208033000_night_photos_stop_id.sql and 20261209080000_live_security_fixes.sql first. Nothing was changed.';
  end if;
  if not exists (select 1 from pg_class where oid = 'public.night_photos'::regclass and relrowsecurity) then
    raise exception 'Row level security is off on public.night_photos. Apply 20261208050000_rls_policies.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. stop_id: ON DELETE CASCADE ---------------------------------------------------------
-- Drop every foreign key on night_photos(stop_id), whatever it is called, then
-- add the one. Existing rows already satisfy it (they satisfied the old one).
do $$
declare
  r record;
begin
  for r in
    select c.conname
    from pg_constraint c
    where c.conrelid = 'public.night_photos'::regclass
      and c.contype = 'f'
      and c.conkey = array[(select a.attnum from pg_attribute a
                            where a.attrelid = 'public.night_photos'::regclass
                              and a.attname = 'stop_id')]::smallint[]
  loop
    execute format('alter table public.night_photos drop constraint %I', r.conname);
  end loop;
end $$;

alter table public.night_photos
  add constraint night_photos_stop_id_fkey
  foreign key (stop_id) references public.stops (id) on delete cascade;

-- The cascade looks rows up by stop_id. Already on live; here in case it isn't.
create index if not exists night_photos_stop_id_idx on public.night_photos (stop_id);


-- 2. Owner-only DELETE -------------------------------------------------------------------
-- The same check as night_photos_insert_own_night (20261209080000_live_security_fixes.sql).
drop policy if exists night_photos_delete_own_night on public.night_photos;
create policy night_photos_delete_own_night on public.night_photos
  for delete to authenticated
  using (
    user_id = (select auth.uid())
    and exists (select 1 from public.nights n
                where n.id = night_photos.night_id and n.user_id = (select auth.uid()))
    and public.night_photo_target_is_mine(night_id, stop_id)
  );

grant delete on public.night_photos to authenticated;


-- 3. Self-test (writes nothing; a failure undoes the whole file) ---------------------------
do $$
declare
  v_fks  int;
  v_def  text;
  v_qual text;
begin
  select count(*), max(pg_get_constraintdef(c.oid))
    into v_fks, v_def
  from pg_constraint c
  where c.conrelid = 'public.night_photos'::regclass
    and c.contype = 'f'
    and c.conkey = array[(select a.attnum from pg_attribute a
                          where a.attrelid = 'public.night_photos'::regclass
                            and a.attname = 'stop_id')]::smallint[];
  if v_fks <> 1 then
    raise exception 'Self-test: expected one foreign key on night_photos(stop_id), found %', v_fks;
  end if;
  if not exists (select 1 from pg_constraint c
                 where c.conrelid = 'public.night_photos'::regclass
                   and c.conname = 'night_photos_stop_id_fkey'
                   and c.confrelid = 'public.stops'::regclass
                   and c.confdeltype = 'c'
                   and c.convalidated) then
    raise exception 'Self-test: night_photos_stop_id_fkey should reference stops(id) ON DELETE CASCADE, got %', v_def;
  end if;

  -- The night_id foreign key is left as it was: a photo still goes with its night.
  if not exists (select 1 from pg_constraint c
                 where c.conrelid = 'public.night_photos'::regclass and c.contype = 'f'
                   and c.confrelid = 'public.nights'::regclass and c.confdeltype = 'c') then
    raise exception 'Self-test: night_photos should still cascade from nights';
  end if;

  select p.qual into v_qual
  from pg_policies p
  where p.schemaname = 'public' and p.tablename = 'night_photos'
    and p.policyname = 'night_photos_delete_own_night'
    and p.cmd = 'DELETE' and p.permissive = 'PERMISSIVE'
    and p.roles = array['authenticated']::name[];
  if v_qual is null then
    raise exception 'Self-test: night_photos_delete_own_night (permissive, DELETE, authenticated) is missing';
  end if;
  if v_qual !~ 'auth\.uid\(\)' or v_qual !~ 'nights' or v_qual !~ 'night_photo_target_is_mine' then
    raise exception 'Self-test: night_photos_delete_own_night should check the night''s owner, got %', v_qual;
  end if;

  -- No other DELETE policy for anon or authenticated (one would widen who can delete).
  if exists (select 1 from pg_policies p
             where p.schemaname = 'public' and p.tablename = 'night_photos'
               and p.cmd in ('DELETE', 'ALL') and p.permissive = 'PERMISSIVE'
               and p.policyname <> 'night_photos_delete_own_night') then
    raise exception 'Self-test: night_photos has another permissive DELETE policy';
  end if;

  if not has_table_privilege('authenticated', 'public.night_photos', 'DELETE') then
    raise exception 'Self-test: authenticated should have DELETE on public.night_photos';
  end if;
  if has_table_privilege('anon', 'public.night_photos', 'DELETE') then
    raise exception 'Self-test: anon must not have DELETE on public.night_photos';
  end if;
  if has_table_privilege('authenticated', 'public.night_photos', 'UPDATE') then
    raise exception 'Self-test: authenticated must not have UPDATE on public.night_photos';
  end if;
  if not (select relrowsecurity from pg_class where oid = 'public.night_photos'::regclass) then
    raise exception 'Self-test: row level security is off on public.night_photos';
  end if;
  if to_regclass('public.night_photos_stop_id_idx') is null then
    raise exception 'Self-test: night_photos_stop_id_idx is missing';
  end if;
end $$;

-- The app's delete goes through PostgREST; reload its schema cache now.
notify pgrst, 'reload schema';

commit;
