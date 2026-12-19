-- night_photos_bucket_private: turn off public reads on the night-photos bucket.
--
-- NOT APPLIED. Ben applies it by hand, after the launch build is the one people are on
-- (see "Timing" below). Privacy audit, Dec 17 2026: MUST FIX P1.
--
-- The leak: night-photos is a public bucket, and Storage serves a public bucket's files at
--   https://<project>.supabase.co/storage/v1/object/public/night-photos/<owner>/<night>/<file>
-- without asking row level security. Every read rule on these files (blocks, private accounts,
-- private nights, followers only) only covers signed links, so anyone holding a photo's link,
-- signed in or not, can open it for good:
--   * someone who was later blocked, or who unfollowed a private account, or was removed;
--   * anyone at all, once the night is made private;
--   * anyone a follower forwards the link to.
-- The policies already in place (lore_night_photos_select and the restrictive block, private
-- account and private night guards on storage.objects) take over as soon as the bucket is
-- private: a signed link is only handed out to someone who may see the night.
--
-- Timing: the app signs every night photo before showing it (SupabaseAPI.signedURLs, one hour
-- links) and only falls back to the public URL when signing fails, so the launch build works
-- before and after this change. Builds from before signed URLs (Dec 9) show broken photos once
-- this runs. docs/security-rls.md ("make night photos private") is the same step.
--
-- Avatars stay public on purpose (profile pictures are shown to everyone). night-cards has been
-- private since 20261210222950_storage_night_cards_private.sql.
--
-- Safe to re-run. Only the bucket's public flag changes; no policy, file or row is touched.

begin;

update storage.buckets set public = false where id = 'night-photos';

do $$
begin
  if exists (select 1 from storage.buckets b where b.id = 'night-photos' and b.public) then
    raise exception 'Self-test: the night-photos bucket is still public';
  end if;
end $$;

commit;
