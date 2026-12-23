-- supabase/tests/sweep_dec24.sql
--
-- pgTAP tests for supabase/migrations/20261224120000_sweep_dec24.sql: photos of someone no longer on
-- a night, server-made times on follows and tags, no push for your own claim, and the invite rows
-- a deleted account had claimed.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there: `supabase test db`. One transaction, rolled back at the end.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(24);

-- a owns the night. b is tagged on it and added a photo. c follows a.
insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-0000000024a0', 'sw24-a@test.local'),
  ('00000000-0000-4000-a000-0000000024b0', 'sw24-b@test.local'),
  ('00000000-0000-4000-a000-0000000024c0', 'sw24-c@test.local');
insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'SW24-TEST'
from auth.users u
where u.email like 'sw24-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);
insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-0000000024a0', 'test_sw24_a', 'Ana'),
  ('00000000-0000-4000-a000-0000000024b0', 'test_sw24_b', 'Bo'),
  ('00000000-0000-4000-a000-0000000024c0', 'test_sw24_c', 'Cy')
  on conflict (id) do nothing;
insert into public.follows (follower_id, following_id) values
  ('00000000-0000-4000-a000-0000000024c0', '00000000-0000-4000-a000-0000000024a0');
insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-000000002401', '00000000-0000-4000-a000-0000000024a0', 'Smalls', '', '2026-12-19', 'public');
insert into public.night_tags (night_id, tagged_user_id, tagged_by) values
  ('00000000-0000-4000-b000-000000002401', '00000000-0000-4000-a000-0000000024b0', '00000000-0000-4000-a000-0000000024a0');
insert into public.night_photos (id, night_id, user_id, url) values
  ('00000000-0000-4000-d000-0000000024a1', '00000000-0000-4000-b000-000000002401', '00000000-0000-4000-a000-0000000024a0',
   '00000000-0000-4000-a000-0000000024a0/00000000-0000-4000-b000-000000002401/a.jpg'),
  ('00000000-0000-4000-d000-0000000024b1', '00000000-0000-4000-b000-000000002401', '00000000-0000-4000-a000-0000000024b0',
   '00000000-0000-4000-a000-0000000024b0/00000000-0000-4000-b000-000000002401/b.jpg');
insert into storage.objects (bucket_id, name) values
  ('night-photos', '00000000-0000-4000-a000-0000000024a0/00000000-0000-4000-b000-000000002401/a.jpg'),
  ('night-photos', '00000000-0000-4000-a000-0000000024b0/00000000-0000-4000-b000-000000002401/b.jpg');

create function pg_temp.as_user(p_uid uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
$$;
create function pg_temp.photos() returns integer language sql as $$
  select count(*)::integer from public.night_photos where night_id = '00000000-0000-4000-b000-000000002401';
$$;
create function pg_temp.files() returns integer language sql as $$
  select count(*)::integer from storage.objects
  where bucket_id = 'night-photos' and name like '%/00000000-0000-4000-b000-000000002401/%';
$$;


-- 1. Photos of someone no longer on the night -------------------------------------------------------
select pg_temp.as_user('00000000-0000-4000-a000-0000000024c0');
set local role authenticated;
select is(pg_temp.photos(), 2, 'a follower sees the photos of everyone on the night');
select is(pg_temp.files(), 2, 'and their files');
reset role;

select pg_temp.as_user('00000000-0000-4000-a000-0000000024b0');
set local role authenticated;
select is(pg_temp.photos(), 2, 'someone tagged sees them too');
select public.leave_night('00000000-0000-4000-b000-000000002401');
reset role;

select pg_temp.as_user('00000000-0000-4000-a000-0000000024c0');
set local role authenticated;
select is(pg_temp.photos(), 1, 'once they leave, a follower no longer sees their photo');
select is(pg_temp.files(), 1, 'nor its file');
select is((select count(*)::int from public.night_photos where id = '00000000-0000-4000-d000-0000000024a1'), 1,
          'the owner''s own photo stays');
reset role;

select pg_temp.as_user('00000000-0000-4000-a000-0000000024a0');
set local role authenticated;
select is(pg_temp.photos(), 1, 'the owner doesn''t see it either, as on the night''s page');
select is(pg_temp.files(), 1, 'nor its file');
reset role;

select pg_temp.as_user('00000000-0000-4000-a000-0000000024b0');
set local role authenticated;
select is(pg_temp.files(), 1, 'the person who added it still has their own file');
select ok(public.rejoin_night('00000000-0000-4000-b000-000000002401'), 'they rejoin');
reset role;

select pg_temp.as_user('00000000-0000-4000-a000-0000000024c0');
set local role authenticated;
select is(pg_temp.photos(), 2, 'and their photo is back');
select is(pg_temp.files(), 2, 'with its file');
reset role;


-- 2. Times on follows and tags ----------------------------------------------------------------------
select pg_temp.as_user('00000000-0000-4000-a000-0000000024b0');
set local role authenticated;
insert into public.follows (follower_id, following_id, created_at)
values ('00000000-0000-4000-a000-0000000024b0', '00000000-0000-4000-a000-0000000024a0', '2099-01-01');
reset role;
select is((select created_at from public.follows
           where follower_id = '00000000-0000-4000-a000-0000000024b0'
             and following_id = '00000000-0000-4000-a000-0000000024a0'), now(), 'a follow has the server''s time');

select pg_temp.as_user('00000000-0000-4000-a000-0000000024a0');
set local role authenticated;
insert into public.night_tags (night_id, tagged_user_id, tagged_by, created_at)
values ('00000000-0000-4000-b000-000000002401', '00000000-0000-4000-a000-0000000024c0',
        '00000000-0000-4000-a000-0000000024a0', '2099-01-01');
select is((select created_at from public.night_tags where night_id = '00000000-0000-4000-b000-000000002401'
           and tagged_user_id = '00000000-0000-4000-a000-0000000024c0'), now(), 'so does a tag');
update public.night_tags set created_at = '2099-01-01'
where night_id = '00000000-0000-4000-b000-000000002401' and tagged_user_id = '00000000-0000-4000-a000-0000000024c0';
select is((select created_at from public.night_tags where night_id = '00000000-0000-4000-b000-000000002401'
           and tagged_user_id = '00000000-0000-4000-a000-0000000024c0'), now(), 'and it can''t be moved');
reset role;
insert into public.follows (follower_id, following_id, created_at)
values ('00000000-0000-4000-a000-0000000024a0', '00000000-0000-4000-a000-0000000024c0', '2026-01-01');
select is((select created_at from public.follows
           where follower_id = '00000000-0000-4000-a000-0000000024a0'
             and following_id = '00000000-0000-4000-a000-0000000024c0'), '2026-01-01'::timestamptz,
          'the server''s own functions still set it');


-- 3. Claiming your own spot sends you no push -------------------------------------------------------
create table lore_private.sweep_test_pushes (tbl text, id uuid);
create or replace function lore_private.push_notify_webhook()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into lore_private.sweep_test_pushes values (tg_table_name, new.id);
  return null;
end $$;

insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-000000002402', '00000000-0000-4000-a000-0000000024a0', 'Dante', '', '2026-12-20', 'public');
insert into public.pending_night_tags (night_id, inviter_id, display_name, token) values
  ('00000000-0000-4000-b000-000000002402', '00000000-0000-4000-a000-0000000024a0', 'Bo',
   '24242424242424242424242424242424');
delete from lore_private.sweep_test_pushes;

select pg_temp.as_user('00000000-0000-4000-a000-0000000024b0');
set local role authenticated;
select is((select status from public.claim_pending_night_tag('24242424242424242424242424242424')), 'claimed',
          'the link claims the spot');
reset role;
select is((select count(*)::int from public.night_tags where night_id = '00000000-0000-4000-b000-000000002402'
           and tagged_user_id = '00000000-0000-4000-a000-0000000024b0'), 1, 'they are on the night');
select is((select count(*)::int from lore_private.sweep_test_pushes), 0, 'and get no push about their own tap');

select pg_temp.as_user('00000000-0000-4000-a000-0000000024a0');
set local role authenticated;
insert into public.night_tags (night_id, tagged_user_id, tagged_by)
values ('00000000-0000-4000-b000-000000002402', '00000000-0000-4000-a000-0000000024c0',
        '00000000-0000-4000-a000-0000000024a0');
reset role;
select is((select count(*)::int from lore_private.sweep_test_pushes where tbl = 'night_tags'), 1,
          'being tagged by a friend still asks for one');


-- 4. A deleted account's claimed invite rows ----------------------------------------------------------
update public.pending_night_tags set phone_hash = 'h1:' || repeat('ab', 32)
where token = '24242424242424242424242424242424';
insert into public.pending_night_tags (night_id, inviter_id, display_name, phone_hash) values
  ('00000000-0000-4000-b000-000000002402', '00000000-0000-4000-a000-0000000024a0', 'Theo', repeat('cd', 32));
select is((select claimed_by from public.pending_night_tags where token = '24242424242424242424242424242424'),
          '00000000-0000-4000-a000-0000000024b0'::uuid, 'the invite row says who claimed it');
set local request.jwt.claims = '';
delete from auth.users where id = '00000000-0000-4000-a000-0000000024b0';
select ok((select phone_hash is null and expires_at <= now() and claimed_at is not null
           from public.pending_night_tags where token = '24242424242424242424242424242424'),
          'when their account goes, so does the hash of their number, and the invite ends');
select pg_temp.as_user('00000000-0000-4000-a000-0000000024a0');
set local role authenticated;
select is((select array_agg(x ->> 'name') from jsonb_array_elements(
             public.own_people('00000000-0000-4000-a000-0000000024a0') -> 'not_on_lore') x),
          array['Theo'], '"Your people" doesn''t offer to send them the used link again');
reset role;
select is((select count(*)::int from public.pending_night_tags
           where display_name = 'Theo' and expires_at > now()), 1, 'an invite nobody claimed is left alone');

select * from finish();
rollback;
