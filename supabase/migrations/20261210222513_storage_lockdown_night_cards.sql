-- Live version 20261210222513 (storage_lockdown_night_cards), applied Dec 10 2026 5:25 PM ET by Code Bot with Ben's OK.
-- H1 from the Dec 10 2026 security audit (reviews/security-audit.md). Applied live with Ben's OK ("Fix it now").
--
-- What this does:
--   * Drops the live "night-cards public read" policy. It let any role (anon or signed in) read and
--     LIST every object in night-cards through the Storage API, which goes through RLS.
--   * Adds lore_night_cards_select, mirroring lore_night_photos_select: your own folder, or a night
--     you can see (can_see_night on folder[2]).
--   * Adds night-cards to the private-account and block Storage rules, the same way night-photos has them.
--
-- What this does NOT do yet (waits on the app fix, branch ben/storage-signed-cards):
--   * night-photos stays public = true. The app on main signs feed photos, but the Nights strip,
--     Spots, Edit night and the share-card editor still load photos by their stored public URL
--     (SupabaseAPI.photoIndex), so a private bucket would blank those screens.
--   * night-cards stays public = true. The app never signs card URLs (it writes a public URL to
--     nights.card_url). Public /object/public/ links skip RLS, so this does not close guessable links.
--   Follow-up live step once a build with the app fix ships:
--     update storage.buckets set public = false where id in ('night-photos', 'night-cards');

drop policy if exists "night-cards public read" on storage.objects;

drop policy if exists lore_night_cards_select on storage.objects;
create policy lore_night_cards_select on storage.objects
  for select to authenticated
  using (
    bucket_id = 'night-cards'
    and (
      (storage.foldername(name))[1] = (select auth.uid())::text
      or case
        when (storage.foldername(name))[2] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
          then public.can_see_night(((storage.foldername(name))[2])::uuid)
        else false
      end
    )
  );

drop policy if exists lore_private_accounts_hide_night_cards on storage.objects;
create policy lore_private_accounts_hide_night_cards on storage.objects
  as restrictive
  for select to anon, authenticated
  using (
    bucket_id <> 'night-cards'
    or (storage.foldername(name))[1] = (select auth.uid())::text
    or case
      when (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        then public.friend_profiles_can_view(((storage.foldername(name))[1])::uuid)
      else true
    end
  );

drop policy if exists lore_blocks_hide_night_cards on storage.objects;
create policy lore_blocks_hide_night_cards on storage.objects
  as restrictive
  for select to authenticated
  using (
    bucket_id <> 'night-cards'
    or (storage.foldername(name))[1] = (select auth.uid())::text
    or case
      when (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        then not lore_private.block_between((select auth.uid()), ((storage.foldername(name))[1])::uuid)
      else true
    end
  );
