-- supabase/tests/bug_bash_dec23.sql
--
-- pgTAP tests for supabase/migrations/20261223130000_bug_bash_dec23.sql: someone's place saved with
-- its rank, the App Clip's own name on a big night, its favorite stop, and Activity's pages.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there: `supabase test db`. One transaction, rolled back at the end.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(23);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-00000000bba0', 'bb23-a@test.local'),
  ('00000000-0000-4000-a000-00000000bbb0', 'bb23-b@test.local');
insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'BB23-TEST'
from auth.users u
where u.email like 'bb23-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);
insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-00000000bba0', 'test_bb23_a', 'Maya Lin'),
  ('00000000-0000-4000-a000-00000000bbb0', 'test_bb23_b', 'Zed Young')
  on conflict (id) do nothing;
insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-00000000bb01', '00000000-0000-4000-a000-00000000bba0', 'Big one', '', '2026-12-19', 'public');


-- 1. Someone's place, saved with its rank ------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000bba0","role":"authenticated"}';

create temp table reply on commit drop as
select * from public.add_stop_with_rank(
  p_night_id => '00000000-0000-4000-b000-00000000bb01', p_name => 'Sam''s place', p_category => 'Other',
  p_bucket => 'loved', p_category_rank => 0, p_stop_id => '00000000-0000-4000-c000-00000000bb01',
  p_subtype => 'Someone''s place', p_latitude => 40.7, p_longitude => -74.0);
select is((select id || '|' || bucket || '|' || category_rank || '|' || sort_order from reply),
          '00000000-0000-4000-c000-00000000bb01|loved|0|0', 'someone''s place saves with its rank, and says so');
select lives_ok($$select public.add_stop_with_rank(
  p_night_id => '00000000-0000-4000-b000-00000000bb01', p_name => 'Smalls', p_category => 'Drinks',
  p_bucket => 'fine', p_category_rank => 0, p_stop_id => '00000000-0000-4000-c000-00000000bb02',
  p_subtype => 'Jazz bar', p_latitude => 40.7344, p_longitude => -74.0027)$$, 'a public place saves too');
select lives_ok($$select public.add_stop_with_rank(
  p_night_id => '00000000-0000-4000-b000-00000000bb01', p_name => 'Mars', p_category => 'Drinks',
  p_bucket => 'fine', p_category_rank => 1)$$, 'and one with no subtype, no id and no spot');
select throws_ok($$select public.add_stop_with_rank(
  p_night_id => '00000000-0000-4000-b000-00000000bb01', p_name => 'Sam''s place', p_category => 'Other',
  p_bucket => 'loved', p_category_rank => 0, p_stop_id => '00000000-0000-4000-c000-00000000bb01',
  p_subtype => 'Someone''s place')$$, '23505', null, 'a retry of a stop already saved is still a 23505');
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000bbb0","role":"authenticated"}';
select throws_ok($$select public.add_stop_with_rank(
  p_night_id => '00000000-0000-4000-b000-00000000bb01', p_name => 'Mine now', p_category => 'Other',
  p_bucket => 'loved', p_category_rank => 0, p_subtype => 'Someone''s place')$$, '42501', null,
  'someone else''s night is still refused');
select is((select count(*)::int from public.stops where id = '00000000-0000-4000-c000-00000000bb01'), 0,
          'someone who wasn''t there can''t see the place');
reset role;
set local request.jwt.claims = '';

select ok((select place_kind = 'private' and latitude is null and longitude is null from public.stops
           where id = '00000000-0000-4000-c000-00000000bb01'), 'it is private, with no spot on the map');
select ok((select place_kind = 'venue' and latitude = 40.7344 and longitude = -74.0027 from public.stops
           where id = '00000000-0000-4000-c000-00000000bb02'), 'a public place keeps its spot');
select is((select sort_order from public.stops where night_id = '00000000-0000-4000-b000-00000000bb01' and name = 'Mars'),
          2, 'with no sort order it goes last');


-- 2. The Clip's own name, on a night with more than six --------------------------------------------
insert into public.pending_night_tags (id, night_id, inviter_id, display_name, token, created_at)
select ('00000000-0000-4000-d000-00000000bb0' || i)::uuid, '00000000-0000-4000-b000-00000000bb01',
       '00000000-0000-4000-a000-00000000bba0', 'Friend' || i || ' Test',
       'bb23bb23bb23bb23bb23bb23bb23000' || i, now() - interval '1 hour' + i * interval '1 minute'
from generate_series(1, 8) i;
create temp table clip on commit drop as
select public.clip_night(null, null, 'bb23bb23bb23bb23bb23bb23bb230008') as mine,
       public.clip_night(null, null, 'bb23bb23bb23bb23bb23bb23bb230002') as early;
select ok((select exists (select 1 from jsonb_array_elements(mine -> 'tagged_new') t where t ->> 'name' = 'Friend8') from clip),
          'the eighth person''s own name is there');
select is((select jsonb_array_length(mine -> 'tagged_new') from clip), 6, 'still six names at most');
select is((select string_agg(t ->> 'name', ',' order by n)
           from clip, jsonb_array_elements(early -> 'tagged_new') with ordinality x(t, n)),
          'Friend1,Friend2,Friend3,Friend4,Friend5,Friend6', 'and they are shown oldest first, as before');


-- 3. The Clip's favorite stop -------------------------------------------------------------------
insert into public.stops (night_id, name, category, sort_order, place_kind) values
  ('00000000-0000-4000-b000-00000000bb01', repeat('Long name ', 7) || 'Bar', 'Drinks', 5, 'venue'),
  ('00000000-0000-4000-b000-00000000bb01', 'The  Dead   Rabbit', 'Drinks', 6, 'venue');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000bbb0","role":"authenticated"}';
-- As the Clip has it: cut to 60, trailing space trimmed.
select public.clip_add_take('00000000-0000-4000-b000-00000000bb01', 'loved', btrim(left(repeat('Long name ', 7), 60)),
                            'bb23bb23bb23bb23bb23bb23bb230008', null, false);
select is((select favorite_stop from public.clip_takes), repeat('Long name ', 7) || 'Bar',
          'a name over 60 characters is kept, whole');
select public.clip_add_take('00000000-0000-4000-b000-00000000bb01', 'loved', 'The Dead Rabbit', null, null, false);
select is((select favorite_stop from public.clip_takes), 'The  Dead   Rabbit', 'and one with doubled spaces');
select public.clip_add_take('00000000-0000-4000-b000-00000000bb01', 'loved', 'Sam''s place', null, null, false);
select is((select favorite_stop from public.clip_takes), null, 'someone''s place is never a favorite');
select public.clip_add_take('00000000-0000-4000-b000-00000000bb01', 'loved', '  ', null, null, false);
select is((select favorite_stop from public.clip_takes), null, 'nor is a blank');
reset role;
set local request.jwt.claims = '';
select ok(not has_function_privilege('authenticated', 'lore_private.clip_stop_key(text)', 'EXECUTE'),
          'the name helper is not callable from the app');


-- 4. Activity's pages, with rows at the same time ----------------------------------------------------
-- Five people like the night: two at one moment, one a few microseconds before, one earlier, one later.
insert into auth.users (id, email)
select ('00000000-0000-4000-a000-00000000bbc' || i)::uuid, 'bb23-c' || i || '@test.local' from generate_series(1, 5) i;
insert into public.invites (inviter_id, invitee_id, code_used)
select null, u.id, 'BB23-TEST' from auth.users u
where u.email like 'bb23-c%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);
insert into public.users (id, username, display_name)
select ('00000000-0000-4000-a000-00000000bbc' || i)::uuid, 'test_bb23_c' || i, 'Liker' from generate_series(1, 5) i
  on conflict (id) do nothing;
insert into public.night_likes (night_id, user_id, created_at)
select '00000000-0000-4000-b000-00000000bb01', ('00000000-0000-4000-a000-00000000bbc' || i)::uuid, t::timestamptz
from (values (1, '2030-01-01 21:00:02+00'), (2, '2030-01-01 21:00:01.123456+00'), (3, '2030-01-01 21:00:01.123456+00'),
             (4, '2030-01-01 21:00:01.123400+00'), (5, '2030-01-01 21:00:00+00')) v(i, t);
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000bba0","role":"authenticated"}';
create temp table page1 on commit drop as select * from public.my_activity(2, null);
-- The app's cursor: the oldest row's time, cut to milliseconds.
create temp table page2 on commit drop as
select * from public.my_activity(2, (select date_trunc('milliseconds', min(created_at)) from page1));
select is((select string_agg(right(actor_username, 2), ',' order by actor_username) from page1), 'c1,c2,c3,c4',
          'a page of 2 goes on to the end of its last millisecond');
select is((select actor_username from page2 order by created_at desc, id desc limit 1), 'test_bb23_c5',
          'and the next page starts right after it');
select is((select count(*)::int from (select id from page1 intersect select id from page2) x), 0, 'no row is on both');
select is((select count(*)::int from public.my_activity(1, null)), 1, 'with nothing at the same time, a page is p_limit rows');
select ok((select bool_and(a.created_at >= b.created_at)
           from (select created_at, row_number() over () n from public.my_activity(100, null)) a
           join (select created_at, row_number() over () n from public.my_activity(100, null)) b on b.n = a.n + 1),
          'newest first');
reset role;
set local request.jwt.claims = '';
select is((select count(*)::int from public.my_activity(50, null)), 0, 'nobody signed in: no rows');

select * from finish();
rollback;
