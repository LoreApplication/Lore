-- Storage upload limits + leftover anon grant cleanup.
--
-- 1) Buckets had no size or type limits, so any signed-in user could upload any file of any
--    size (a video, a zip, a 2 GB file) into avatars, night-photos or night-cards. The app only
--    ever uploads JPEG (Content-Type image/jpeg in SupabaseAPI.swift), so allow images only and
--    cap sizes well above what the app sends:
--      * night-photos: photos go through UIImage.preparedForUpload() (longest side 1600 px) and
--        jpegData(0.8), so well under 1 MB. Largest existing object: ~1.9 MB. Cap: 10 MB.
--      * night-cards: the rendered share card at jpegData(0.9), about 1-3 MB. No objects yet.
--        Cap: 10 MB.
--      * avatars: EditProfileView uploads the picked photo at full resolution (no downscale)
--        at jpegData(0.8). A 24-48 MP iPhone photo can come out at 5-12 MB. Largest existing:
--        ~1.7 MB. Cap: 15 MB, so no real avatar is rejected. (Follow-up: downscale avatars in
--        the app, then this can drop to 5 MB.)
--    The `public` flag is deliberately untouched: night-photos goes private only after the
--    build that uses signed URLs ships (docs/security-rls.md).
update storage.buckets
   set file_size_limit = 10 * 1024 * 1024,
       allowed_mime_types = array['image/jpeg', 'image/png', 'image/heic']
 where id in ('night-photos', 'night-cards');

update storage.buckets
   set file_size_limit = 15 * 1024 * 1024,
       allowed_mime_types = array['image/jpeg', 'image/png', 'image/heic']
 where id = 'avatars';

-- 2) public.want_to_do is the only public table that still grants anon anything (it had
--    SELECT/INSERT/UPDATE/DELETE/TRUNCATE/REFERENCES/TRIGGER). RLS already blocks anon (no anon
--    policies), so this changes no behavior, but TRUNCATE ignores RLS, so the grant shouldn't exist.
--    Checked Dec 9: no other public table or view grants anon anything.
revoke all on public.want_to_do from anon;
