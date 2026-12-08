-- Stop photos: tie night_photos rows to a stop, and keep photo writes inside the writer's own nights.
--
-- NOT APPLIED. Noah applies this by hand in the Supabase SQL editor.
-- Do not run it from the app, CI, or an agent.
--
-- Safe to run again: the column and index use IF NOT EXISTS, the helper uses CREATE OR REPLACE, and
-- only the policies created in this file are dropped (by exact name) and created again. Policies
-- that were already on these tables are not dropped or replaced.
--
-- Until this is applied the app still works: a feed select that names stop_id gets 42703 and the app
-- falls back to night_photos(url), per-stop strips stay empty, and stop-photo rows fail their insert
-- and wait in the app's retry list.

begin;

-- 1. night_photos.stop_id --------------------------------------------------------------------------

alter table public.night_photos
  add column if not exists stop_id uuid references public.stops(id) on delete set null;

create index if not exists night_photos_stop_id_idx on public.night_photos (stop_id);

-- 2. Ownership check for writes ------------------------------------------------------------------
-- stops has no user_id: a stop belongs to whoever owns its night (nights.user_id). The check runs as
-- SECURITY DEFINER so it doesn't depend on the caller's nights/stops RLS, and it returns a boolean
-- only, never a user id. A stop must belong to the same night as the photo row.

create or replace function public.night_photo_target_is_mine(p_night_id uuid, p_stop_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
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
$$;

-- service_role keeps execute: Noah's dashboard uses that role. Granting it here also restores it if
-- an earlier draft of this file revoked it (create or replace keeps old grants).
revoke all on function public.night_photo_target_is_mine(uuid, uuid) from public, anon;
grant execute on function public.night_photo_target_is_mine(uuid, uuid) to authenticated, service_role;

-- 3. night_photos row-level security ---------------------------------------------------------------
-- RLS goes on together with a SELECT policy, so applying this can't blank the feed: the owner and
-- people who follow the night's owner can read. Older SELECT policies, if any, still apply too.

alter table public.night_photos enable row level security;

drop policy if exists "stop photos: read own or followed nights" on public.night_photos;
create policy "stop photos: read own or followed nights"
  on public.night_photos
  for select
  to authenticated
  using (
    user_id = auth.uid()
    or exists (
      select 1
      from public.nights n
      where n.id = night_photos.night_id
        and (
          n.user_id = auth.uid()
          or exists (
            select 1
            from public.follows f
            where f.follower_id = auth.uid()
              and f.following_id = n.user_id
          )
        )
    )
  );

-- Writes: the row is yours, its night is yours, and its stop (if any) is in that night.
-- Each write has a permissive policy (so owners can write even if nothing else allows it) and a
-- restrictive twin. Restrictive policies are ANDed with every permissive one, so an older, looser
-- policy (say, one that only checks user_id = auth.uid()) can no longer be used to point stop_id at
-- someone else's stop. The twins cover anon too, because the anon key ships in the app. anon has no
-- uid and no execute on the helper, so a loose older policy can't be used without signing in.
-- A night-level photo (stop_id null) on the caller's own night still passes every guard.

drop policy if exists "stop photos: insert own" on public.night_photos;
create policy "stop photos: insert own"
  on public.night_photos
  for insert
  to authenticated
  with check (user_id = auth.uid() and public.night_photo_target_is_mine(night_id, stop_id));

drop policy if exists "stop photos: insert guard" on public.night_photos;
create policy "stop photos: insert guard"
  on public.night_photos
  as restrictive
  for insert
  to anon, authenticated
  with check (user_id = auth.uid() and public.night_photo_target_is_mine(night_id, stop_id));

drop policy if exists "stop photos: update own" on public.night_photos;
create policy "stop photos: update own"
  on public.night_photos
  for update
  to authenticated
  using (user_id = auth.uid() and public.night_photo_target_is_mine(night_id, stop_id))
  with check (user_id = auth.uid() and public.night_photo_target_is_mine(night_id, stop_id));

drop policy if exists "stop photos: update guard" on public.night_photos;
create policy "stop photos: update guard"
  on public.night_photos
  as restrictive
  for update
  to anon, authenticated
  using (user_id = auth.uid() and public.night_photo_target_is_mine(night_id, stop_id))
  with check (user_id = auth.uid() and public.night_photo_target_is_mine(night_id, stop_id));

drop policy if exists "stop photos: delete own" on public.night_photos;
create policy "stop photos: delete own"
  on public.night_photos
  for delete
  to authenticated
  using (user_id = auth.uid() and public.night_photo_target_is_mine(night_id, stop_id));

drop policy if exists "stop photos: delete guard" on public.night_photos;
create policy "stop photos: delete guard"
  on public.night_photos
  as restrictive
  for delete
  to anon, authenticated
  using (user_id = auth.uid() and public.night_photo_target_is_mine(night_id, stop_id));

-- 4. Storage: writes to night-photos only inside your own {uid}/ folder --------------------------
-- Object names are {uid}/{night_id}/{stop_id}/{uuid}.jpg (older ones: {uid}/{night_id}/{file}.jpg).
-- Nothing here grants write on the whole bucket. Public read is left alone: the app shows
-- /object/public/ URLs. The guards are restrictive like the ones above, cover anon as well, and only
-- look at night-photos; every other bucket passes them unchanged. anon has no uid, so it can't
-- write to night-photos at all.

drop policy if exists "stop photos: upload to own folder" on storage.objects;
create policy "stop photos: upload to own folder"
  on storage.objects
  for insert
  to authenticated
  with check (bucket_id = 'night-photos' and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "stop photos: update own folder" on storage.objects;
create policy "stop photos: update own folder"
  on storage.objects
  for update
  to authenticated
  using (bucket_id = 'night-photos' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'night-photos' and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "stop photos: delete own folder" on storage.objects;
create policy "stop photos: delete own folder"
  on storage.objects
  for delete
  to authenticated
  using (bucket_id = 'night-photos' and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "stop photos: night-photos insert guard" on storage.objects;
create policy "stop photos: night-photos insert guard"
  on storage.objects
  as restrictive
  for insert
  to anon, authenticated
  with check (bucket_id <> 'night-photos' or (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "stop photos: night-photos update guard" on storage.objects;
create policy "stop photos: night-photos update guard"
  on storage.objects
  as restrictive
  for update
  to anon, authenticated
  using (bucket_id <> 'night-photos' or (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id <> 'night-photos' or (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "stop photos: night-photos delete guard" on storage.objects;
create policy "stop photos: night-photos delete guard"
  on storage.objects
  as restrictive
  for delete
  to anon, authenticated
  using (bucket_id <> 'night-photos' or (storage.foldername(name))[1] = auth.uid()::text);

commit;
