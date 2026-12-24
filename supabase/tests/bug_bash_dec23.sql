-- supabase/tests/bug_bash_dec23.sql
--
-- pgTAP tests for supabase/migrations/20261223130000_bug_bash_dec23.sql: someone's place saved with
-- its rank, the App Clip's own name on a big night, its favorite stop, Activity's pages, and
-- public_night (a night link opened by someone who doesn't follow the owner).
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there: `supabase test db`. One transaction, rolled back at the end.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(51);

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


-- 5. public_night: a night link, for someone who doesn't follow the owner -------------------------------
-- a owns the night and has a public account. b doesn't follow a and isn't tagged. On the night: c1
-- (public, tagged twice), c2 (private account), c3 (public, blocked by b), c4 (public, blocked by a
-- since). c5 follows a.
create function pg_temp.act(p_who text) returns void language sql as $$
  select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-00000000b' || p_who || '","role":"authenticated"}', true);
$$;
insert into public.nights (id, user_id, title, person, date, visibility, score, bucket, rank_index) values
  ('00000000-0000-4000-b000-00000000bb02', '00000000-0000-4000-a000-00000000bba0', 'test_bb23_a''s Friday night',
   'Secret Lastname', '2026-12-18', 'public', 9.1, 'loved', 0),
  ('00000000-0000-4000-b000-00000000bb03', '00000000-0000-4000-a000-00000000bba0', 'Only me', '', '2026-12-17', 'private', null, null, null),
  ('00000000-0000-4000-b000-00000000bb04', '00000000-0000-4000-a000-00000000bba0', 'Quiet', '', '2026-12-16', 'public', null, null, null),
  ('00000000-0000-4000-b000-00000000bb05', '00000000-0000-4000-a000-00000000bba0', 'Gone', '', '2026-12-15', 'public', null, null, null),
  ('00000000-0000-4000-b000-00000000bb06', '00000000-0000-4000-a000-00000000bbc2', 'Private account', '', '2026-12-14', 'public', null, null, null);
insert into public.stops (night_id, name, category, subtype, area, highlight, sort_order, time_minutes, latitude, longitude, bucket, category_rank, place_kind) values
  ('00000000-0000-4000-b000-00000000bb02', 'Corner Bar', 'Drinks', null, 'East Village', true, 1, 1290, 40.72, -73.98, 'loved', 0, 'venue'),
  ('00000000-0000-4000-b000-00000000bb02', 'Nia''s apartment', 'Other', null, 'Chelsea', false, 0, 1140, null, null, 'fine', 0, 'private'),
  ('00000000-0000-4000-b000-00000000bb02', 'Leo''s loft', 'Other', 'Someone''s place', 'Bushwick', false, 2, null, 40.70, -73.92, 'fine', 1, 'venue');
insert into public.night_photos (night_id, user_id, url) values
  ('00000000-0000-4000-b000-00000000bb02', '00000000-0000-4000-a000-00000000bba0',
   '00000000-0000-4000-a000-00000000bba0/00000000-0000-4000-b000-00000000bb02/cover.jpg');
insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id, created_at)
select '00000000-0000-4000-b000-00000000bb02', ('00000000-0000-4000-a000-00000000bbc' || i)::uuid,
       '00000000-0000-4000-a000-00000000bba0', null, '2026-12-18 23:00+00'::timestamptz + i * interval '1 minute'
from generate_series(1, 4) i;
insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id)
select night_id, '00000000-0000-4000-a000-00000000bbc1', '00000000-0000-4000-a000-00000000bba0', id
from public.stops where night_id = '00000000-0000-4000-b000-00000000bb02' and name = 'Corner Bar';
insert into public.follows (follower_id, following_id) values
  ('00000000-0000-4000-a000-00000000bbc5', '00000000-0000-4000-a000-00000000bba0');
update public.users set display_name = 'Quinn Hidden', is_private = true where id = '00000000-0000-4000-a000-00000000bbc2';
insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-00000000bbb0', '00000000-0000-4000-a000-00000000bbc3'),
  ('00000000-0000-4000-a000-00000000bba0', '00000000-0000-4000-a000-00000000bbc4');

select ok((select p.prosecdef and p.prorettype = 'jsonb'::regtype and p.proargnames = array['p_night']
                  and p.proconfig = array['search_path=public, pg_temp']
           from pg_proc p where p.oid = 'public.public_night(uuid)'::regprocedure),
          'public_night(p_night) returns jsonb, SECURITY DEFINER, with its search_path pinned');
select ok(has_function_privilege('authenticated', 'public.public_night(uuid)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.public_night(uuid)', 'EXECUTE')
          and not exists (select 1 from pg_proc p, aclexplode(p.proacl) x
                          where p.oid = 'public.public_night(uuid)'::regprocedure and x.grantee = 0),
          'for signed-in people only');

set local role authenticated;
select pg_temp.act('bb0');
select is((select count(*)::int from public.nights where id = '00000000-0000-4000-b000-00000000bb02'), 0,
          'someone who doesn''t follow the owner can''t read the night itself');
create temp table pn on commit drop as
select public.public_night('00000000-0000-4000-b000-00000000bb02') as j;
select is((select array_agg(k order by k) from pn, jsonb_object_keys(j) k),
          array['date', 'id', 'people', 'stops', 'title', 'user_id'], 'but its link opens, with these six things only');
select is((select j - 'stops' - 'people' from pn),
          '{"id":"00000000-0000-4000-b000-00000000bb02","user_id":"00000000-0000-4000-a000-00000000bba0",
            "title":"test_bb23_a''s Friday night","date":"2026-12-18"}'::jsonb, 'the night''s id, owner, title and date');
select is((select j -> 'stops' from pn),
          '[{"name":"","category":"Other","sort_order":0,"time_minutes":1140,"place_kind":"private"},
            {"name":"Corner Bar","category":"Drinks","sort_order":1,"time_minutes":1290,"place_kind":"venue"},
            {"name":"","category":"Other","sort_order":2,"time_minutes":null,"place_kind":"private"}]'::jsonb,
          'every stop in order, five things each, and no name for someone''s place, even one saved as a venue');
select is((select jsonb_agg(p - 'id' order by n) from pn, jsonb_array_elements(j -> 'people') with ordinality x(p, n)),
          '[{"username":"test_bb23_a","display_name":"Maya Lin","is_private":false},
            {"username":"test_bb23_c1","display_name":"Liker","is_private":false},
            {"username":null,"display_name":null,"is_private":true}]'::jsonb,
          'the owner, then each person once; a private account has no name; nobody blocked, by the caller or the owner');
select is((select array_agg(p ->> 'id' order by n) from pn, jsonb_array_elements(j -> 'people') with ordinality x(p, n) where n < 3),
          array['00000000-0000-4000-a000-00000000bba0', '00000000-0000-4000-a000-00000000bbc1'], 'public accounts by their own ids');
select ok((select (j -> 'people' -> 2 ->> 'id')::uuid is not null and j::text not like '%00000000bbc2%' from pn),
          'a private account''s id is a stand-in, which finds nobody');
select ok((select j::text !~* 'Secret Lastname|East Village|Chelsea|Bushwick|apartment|loft|cover\.jpg|Quinn|bbc[34]|40\.7|73\.9' from pn),
          'nothing private is anywhere in it');
select is(public.public_night('00000000-0000-4000-b000-00000000bb04') -> 'stops', '[]'::jsonb, 'a night with no stops: an empty list');
select is(jsonb_array_length(public.public_night('00000000-0000-4000-b000-00000000bb04') -> 'people'), 1, 'and only its owner');

-- What isn't available, all of it the same.
select is(public.public_night('00000000-0000-4000-b000-00000000bb03'), null::jsonb, 'a private night: nothing');
select is(public.public_night('00000000-0000-4000-b000-00000000bb06'), null::jsonb, 'a private account''s night: nothing');
select is(public.public_night('00000000-0000-4000-b000-00000000bbff'), null::jsonb, 'one that never existed: nothing');
select is(public.public_night(null), null::jsonb, 'no id: nothing');
select throws_ok($$select public.public_night('not-a-night')$$, '22P02', null, 'text that isn''t an id is refused');
select isnt(public.public_night('00000000-0000-4000-b000-00000000bb05'), null::jsonb, 'one night opens');
reset role;
delete from public.nights where id = '00000000-0000-4000-b000-00000000bb05';
set local role authenticated;
select is(public.public_night('00000000-0000-4000-b000-00000000bb05'), null::jsonb, 'and is gone once it''s deleted');

-- Blocks with the owner, either way.
select pg_temp.act('bc4');
select is(public.public_night('00000000-0000-4000-b000-00000000bb02'), null::jsonb, 'someone the owner blocked: nothing, tagged or not');
reset role;
insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-00000000bbc3', '00000000-0000-4000-a000-00000000bba0');
set local role authenticated;
select pg_temp.act('bc3');
select is(public.public_night('00000000-0000-4000-b000-00000000bb02'), null::jsonb, 'someone who blocked the owner: nothing');

-- Followers and the owner read the night itself, and could ask for this too.
select pg_temp.act('bc5');
select is((select count(*)::int from public.nights where id = '00000000-0000-4000-b000-00000000bb02'), 1, 'a follower reads the night itself');
select is(public.public_night('00000000-0000-4000-b000-00000000bb02') ->> 'title', 'test_bb23_a''s Friday night', 'and the public version opens for them');
select pg_temp.act('ba0');
select is(public.public_night('00000000-0000-4000-b000-00000000bb02') ->> 'title', 'test_bb23_a''s Friday night', 'and for its owner');
select is(public.public_night('00000000-0000-4000-b000-00000000bb03'), null::jsonb, 'the owner''s private night has no public version');

-- The owner goes private: links already sent stop opening.
reset role;
update public.users set is_private = true where id = '00000000-0000-4000-a000-00000000bba0';
set local role authenticated;
select pg_temp.act('bb0');
select is(public.public_night('00000000-0000-4000-b000-00000000bb02'), null::jsonb, 'an owner who goes private takes their links with them');
reset role;
update public.users set is_private = false where id = '00000000-0000-4000-a000-00000000bba0';

-- Signed out.
set local request.jwt.claims = '';
select is(public.public_night('00000000-0000-4000-b000-00000000bb02'), null::jsonb, 'nobody signed in: nothing');
set local role anon;
select throws_ok($$select public.public_night('00000000-0000-4000-b000-00000000bb02')$$, '42501', null,
                 'and the app''s key alone can''t call it');
reset role;

select * from finish();
rollback;
