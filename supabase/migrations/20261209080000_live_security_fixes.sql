-- 20261209080000_live_security_fixes.sql
--
-- Live security fixes found in the Dec 9 database review. DRAFT for Ben to review
-- and apply by hand. Nothing in the app or CI runs this file.
--
-- Apply AFTER #62, #52, #59 and #63 (see "How to apply" in the PR). It is safe to
-- run again: every statement either drops by exact name first, or is create-or-
-- replace, or a revoke that is a no-op the second time. It is one transaction, so
-- if anything fails nothing changes.
--
-- What each part does, in plain English
--
--   1. Photo files, avatars and share cards (Storage).
--      Before: any signed-in person could replace or overwrite ANY other person's
--      avatar, and any share card in the night-cards bucket. Three old rules said
--      only "you are signed in" and did not look at whose folder the file is in.
--      Now: you can add or replace files only inside your own folder. Every file
--      in these buckets lives at  <your user id>/...  (avatars: <uid>/avatar_N.jpg,
--      night-cards: <uid>/<night id>/card_N.jpg), so the rule is simply "the first
--      folder in the path is my user id". Reading is unchanged: avatars and share
--      cards stay public, so existing links keep working. Deleting your own files
--      is already allowed by lore_account_files_delete_own (account deletion).
--      Also removes a duplicate "read" rule on night-cards.
--
--   2. Photo-to-stop check (night_photos).
--      Before: you could attach a photo to a night of yours but point it at a stop
--      that belongs to someone else's night. The check that stops this
--      (night_photo_target_is_mine) existed but the live insert rule no longer
--      used it. Now the insert rule uses it again.
--
--   3. Extra table permissions.
--      The signed-in role was able to TRUNCATE (wipe) device_tokens, night_tags
--      and want_to_do, and to add triggers and foreign keys to them. Row rules do
--      not apply to TRUNCATE. The app never needs any of these three. They are
--      removed; select/insert/update/delete are unchanged.
--
--   4. search_path on two functions.
--      username_is_available and night_photo_target_is_mine run with elevated
--      rights, and only pinned the search path to "public". They now pin it to
--      pg_catalog, public like every other such function, so a look-alike object
--      can never be picked up first. Bodies are identical to what is live today.
--
-- Two things this file can NOT do (both are dashboard steps for Ben)
--   * Leaked-password protection is OFF. Turn it on in the Supabase dashboard:
--     Authentication -> Providers (or Sign In / Providers) -> Email -> "Prevent
--     use of leaked passwords". It is a setting, not SQL.
--   * Migration history does not match the files. The live database recorded the
--     Dec 8 migrations under different version numbers than the file names. Before
--     anyone ever runs `supabase db push`, run `supabase migration repair` so the
--     CLI does not try to re-run old files. Applying files by hand in the SQL
--     editor (as with this one) is unaffected.

begin;

set local lock_timeout = '5s';

-- 1. Storage ---------------------------------------------------------------------

-- 1a. Drop the loose rules. Exact names, as read from the live project on Dec 9.
drop policy if exists "Users can update their own avatar" on storage.objects;
drop policy if exists "Users can upload their own avatar" on storage.objects;
drop policy if exists "night-cards auth update" on storage.objects;
drop policy if exists "night-cards auth insert" on storage.objects;
drop policy if exists "night-cards upload" on storage.objects;
-- Same rule as "night-cards public read", so one of the two goes.
drop policy if exists "night-cards read" on storage.objects;

-- 1b. Own-folder rules. avatars: the app uploads to <uid>/avatar_<time>.jpg with
--     x-upsert. night-cards: <uid>/<night id>/card_<time>.jpg with x-upsert. An upsert
--     needs INSERT + UPDATE + SELECT; SELECT on your own folder is already given by
--     lore_account_files_select_own, and these buckets are public for reads anyway.
--     (storage.foldername(name))[1] is the first folder of the path.
drop policy if exists lore_avatars_insert_own on storage.objects;
create policy lore_avatars_insert_own on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

drop policy if exists lore_avatars_update_own on storage.objects;
create policy lore_avatars_update_own on storage.objects
  for update to authenticated
  using (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  )
  with check (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

drop policy if exists lore_night_cards_insert_own on storage.objects;
create policy lore_night_cards_insert_own on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'night-cards'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

drop policy if exists lore_night_cards_update_own on storage.objects;
create policy lore_night_cards_update_own on storage.objects
  for update to authenticated
  using (
    bucket_id = 'night-cards'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  )
  with check (
    bucket_id = 'night-cards'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

-- Deletes: lore_account_files_delete_own (20261208090000_delete_account) already
-- allows deleting your own folder in avatars, night-photos and night-cards, so no
-- new delete rule is added (a second one would only duplicate it). The same goes for
-- reads of your own folder (lore_account_files_select_own).
--
-- PR #59 only sets bucket size and file-type limits; it adds no storage.objects
-- policies, so it does not overlap with anything above. The night-photos bucket's
-- rules ("stop photos: ...", lore_night_photos_*) are not touched.

-- 2. night_photos insert: bring the stop check back ----------------------------------
-- night_photo_target_is_mine(night, stop) is true only when the night is the
-- caller's and, if a stop is given, that stop belongs to that same night.
drop policy if exists night_photos_insert_own_night on public.night_photos;
create policy night_photos_insert_own_night on public.night_photos
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (select 1 from public.nights n
                where n.id = night_photos.night_id and n.user_id = (select auth.uid()))
    and public.night_photo_target_is_mine(night_id, stop_id)
  );

-- 3. Take back permissions the app never uses ----------------------------------------
revoke truncate, trigger, references
  on public.device_tokens, public.night_tags, public.want_to_do
  from authenticated;

-- 4. Pin search_path (bodies identical to the live functions on Dec 9) -------------------
create or replace function public.username_is_available(name text)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $function$
  select case
    when $1 is null or btrim($1) = '' then false
    else not exists (
      select 1
      from public.users as u
      where lower(btrim(u.username)) = lower(btrim($1))
    )
  end;
$function$;

create or replace function public.night_photo_target_is_mine(p_night_id uuid, p_stop_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $function$
  select exists (
    select 1
    from public.nights n
    where n.id = p_night_id
      and n.user_id = auth.uid()
      and (
        p_stop_id is null
        or exists (
          select 1
          from public.stops s
          where s.id = p_stop_id
            and s.night_id = n.id
        )
      )
  );
$function$;

-- Put the grants back exactly as they are live (create or replace keeps them; this
-- only makes a re-run end in the same place). username_is_available: anon can call it
-- (sign-up asks before anyone is logged in). night_photo_target_is_mine: signed-in only.
revoke all on function public.username_is_available(text) from public;
grant execute on function public.username_is_available(text) to anon, authenticated, service_role;
revoke all on function public.night_photo_target_is_mine(uuid, uuid) from public, anon;
grant execute on function public.night_photo_target_is_mine(uuid, uuid) to authenticated, service_role;

notify pgrst, 'reload schema';

commit;
