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

select plan(20);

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

-- 6-20. The same people may sign a photo as may see its night. Storage signs a link only when the
-- caller can read the file's row, so a count of 1 is "gets a link" and 0 is "refused".
--   01 owner  02 follower  03 tagged, not following  04 stranger  05 tagged, then blocked by 01
--   06 tagged, private account, has a photo of their own on the night; only 02 follows them
create function pg_temp.u(p text) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-0000000a5b' || p)::uuid;
$$;
create function pg_temp.reads(p_uid uuid, p_file text) returns integer language plpgsql as $$
declare
  v_me  text := current_user;
  v_out integer;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*)::integer into v_out from storage.objects
  where bucket_id = 'night-photos' and name like '%/' || p_file;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  return v_out;
end $$;

-- Nobody signed in while the fixtures go in: the follow and tag triggers read the caller.
select set_config('request.jwt.claims', '', true);
insert into auth.users (id, email)
select pg_temp.u(x), 'npb-' || x || '@test.local' from unnest(array['02','03','04','05','06']) as x;
insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-0000000a5b' || x)::uuid, null, pg_temp.u(x), 'NPB-TEST'
from unnest(array['02','03','04','05','06']) as x;
insert into public.users (id, username, display_name)
select pg_temp.u(x), 'test_npb_' || x, 'Bucket ' || x from unnest(array['02','03','04','05','06']) as x
on conflict (id) do nothing;
insert into public.follows (follower_id, following_id) values
  (pg_temp.u('02'), pg_temp.u('01')), (pg_temp.u('02'), pg_temp.u('06'));
update public.users set is_private = true where id = pg_temp.u('06');
insert into public.night_tags (night_id, tagged_user_id, tagged_by)
select '00000000-0000-4000-b000-0000000a5b01', pg_temp.u(x), pg_temp.u('01')
from unnest(array['03','05','06']) as x;
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u('01'), pg_temp.u('05'));
insert into storage.objects (bucket_id, name) values
  ('night-photos', pg_temp.u('06') || '/00000000-0000-4000-b000-0000000a5b01/npb-friend.jpg');

select is(pg_temp.reads(pg_temp.u('02'), 'npb-test.jpg'), 1, 'a follower gets a link');
select is(pg_temp.reads(pg_temp.u('03'), 'npb-test.jpg'), 1, 'someone tagged gets a link, following or not');
select is(pg_temp.reads(pg_temp.u('04'), 'npb-test.jpg'), 0, 'a stranger does not');
select is(pg_temp.reads(pg_temp.u('05'), 'npb-test.jpg'), 0, 'someone blocked does not, though still tagged');

-- A friend's photo on the night, from a private account: only for people who follow that friend.
select is(pg_temp.reads(pg_temp.u('06'), 'npb-friend.jpg'), 1, 'a friend gets a link to the photo they added');
select is(pg_temp.reads(pg_temp.u('02'), 'npb-friend.jpg'), 1, 'someone following both gets it too');
select is(pg_temp.reads(pg_temp.u('03'), 'npb-friend.jpg'), 0, 'someone on the night who does not follow them does not');
select is(pg_temp.reads(pg_temp.u('01'), 'npb-friend.jpg'), 0, 'nor does the owner, not following them');
select is(pg_temp.reads(pg_temp.u('05'), 'npb-friend.jpg'), 0, 'nor someone the owner blocked');

-- The owner makes the night private, then public again.
update public.nights set visibility = 'private' where id = '00000000-0000-4000-b000-0000000a5b01';
select is(pg_temp.reads(pg_temp.u('01'), 'npb-test.jpg'), 1, 'private night: the owner still gets a link');
select is(pg_temp.reads(pg_temp.u('02'), 'npb-test.jpg'), 0, 'private night: a follower does not');
select is(pg_temp.reads(pg_temp.u('03'), 'npb-test.jpg'), 0, 'private night: nor someone tagged');
update public.nights set visibility = 'public' where id = '00000000-0000-4000-b000-0000000a5b01';
select is(pg_temp.reads(pg_temp.u('02'), 'npb-test.jpg'), 1, 'public again: the follower does');

-- The owner's account goes private: followers only.
update public.users set is_private = true where id = pg_temp.u('01');
select is(pg_temp.reads(pg_temp.u('02'), 'npb-test.jpg'), 1, 'private account: a follower gets a link');
select is(pg_temp.reads(pg_temp.u('03'), 'npb-test.jpg'), 0, 'private account: someone tagged who does not follow does not');

select * from finish();
rollback;
