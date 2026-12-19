-- supabase/tests/night_photos_bucket_private.sql
--
-- pgTAP tests for supabase/migrations/20261217220000_night_photos_bucket_private.sql (privacy
-- audit P1): the night-photos bucket is private, so its files are only served through signed
-- links, which row level security decides.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/night_photos_bucket_private.sql
-- One transaction: the final ROLLBACK undoes everything it inserts.
--
-- Check 1 fails before the migration (the bucket was public, so any link opened the photo).

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(5);

-- 1-3. Bucket flags.
select is((select b.public from storage.buckets b where b.id = 'night-photos'), false,
  'night-photos is private: a photo link no longer opens without a signed link');
select is((select b.public from storage.buckets b where b.id = 'night-cards'), false,
  'night-cards stays private (control)');
select is((select b.public from storage.buckets b where b.id = 'avatars'), true,
  'avatars stay public: profile pictures are for everyone (control)');

-- 4-5. With the bucket private, the read rules decide. A signed-out caller gets nothing from
-- night-photos; the owner still gets their own file (so the app can sign it).
insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-0000000a5b01', 'npb-owner@test.local');
insert into public.invites (id, inviter_id, invitee_id, code_used) values
  ('00000000-0000-4000-e000-0000000a5b01', null, '00000000-0000-4000-a000-0000000a5b01', 'NPB-TEST');
insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-0000000a5b01', 'test_npb_owner', 'Bucket owner')
on conflict (id) do nothing;
insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-0000000a5b01', '00000000-0000-4000-a000-0000000a5b01',
   'WV Holiday Bar Crawl', '', '2026-12-12', 'public');
insert into storage.objects (bucket_id, name) values
  ('night-photos', '00000000-0000-4000-a000-0000000a5b01/00000000-0000-4000-b000-0000000a5b01/npb-test.jpg');

set local role anon;
select is((select count(*) from storage.objects
           where bucket_id = 'night-photos' and name like '%npb-test.jpg'),
  0::bigint, 'signed out: no night-photos file can be read (or signed)');
reset role;

set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000a5b01","role":"authenticated"}';
set local role authenticated;
select is((select count(*) from storage.objects
           where bucket_id = 'night-photos' and name like '%npb-test.jpg'),
  1::bigint, 'the owner can still read their own file, so the app can sign it (control)');
reset role;

select * from finish();
rollback;
