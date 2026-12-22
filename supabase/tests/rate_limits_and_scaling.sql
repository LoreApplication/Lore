-- supabase/tests/rate_limits_and_scaling.sql
--
-- pgTAP tests for supabase/migrations/20261222140000_rate_limits_and_scaling.sql. Run on a local
-- stack or in CI (db-tests.yml), never live. One transaction, rolled back at the end.
--
-- People (fixed uuids, ...-a000-0000000ec0NN)
--   1 ana    does the writing; 2 bo and 3 cat follow ana and have a phone each
--   4 dee    another writer, so one person's count isn't the next one's
--   5 eve    a private account
--   6 to 9   logins with no profile yet, for sign-up
--   10 to 49 extra people to follow, tag and rank

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';
set local client_min_messages = warning;

select plan(89);

create function pg_temp.u(i int) returns uuid language sql immutable as
  $$select ('00000000-0000-4000-a000-0000000ec0' || lpad(i::text, 2, '0'))::uuid$$;
create function pg_temp.n(i int) returns uuid language sql immutable as
  $$select ('00000000-0000-4000-b000-0000000e' || lpad(i::text, 4, '0'))::uuid$$;
create function pg_temp.act(i int) returns void language sql as
  $$select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(i), 'role', 'authenticated')::text, true)$$;
-- Nobody signed in, for the rows a test needs in place: those aren't counted.
create function pg_temp.setup() returns void language sql as $$select set_config('request.jwt.claims', '', true)$$;
create function pg_temp.used(i int, k text) returns int language sql as
  $$select coalesce(sum(writes), 0)::int from lore_private.hourly_writes where user_id = pg_temp.u(i) and kind = k$$;
create function pg_temp.day(back int) returns text language sql as
  $$select to_char((now() at time zone 'UTC')::date - back, 'YYYY-MM-DD')$$;
grant execute on all functions in schema pg_temp to anon, authenticated, service_role;

insert into auth.users (id, email) select pg_temp.u(i), 'limits-' || i || '@test.local' from generate_series(1, 49) i;
insert into public.invites (inviter_id, invitee_id, code_used)
select null, pg_temp.u(i), 'LIMITS-TEST' from generate_series(1, 49) i;
insert into public.users (id, username)
select pg_temp.u(i), 'test_limits_' || i from generate_series(1, 49) i where i not between 6 and 9;
update public.users set is_private = true where id = pg_temp.u(5);
insert into public.follows (follower_id, following_id) values
  (pg_temp.u(2), pg_temp.u(1)), (pg_temp.u(3), pg_temp.u(1)), (pg_temp.u(1), pg_temp.u(4)), (pg_temp.u(4), pg_temp.u(1));
insert into public.nights (id, user_id, title, person, date)
select pg_temp.n(i), pg_temp.u(4), 'Dee ' || i, '', pg_temp.day(1) from generate_series(1, 5) i;

-- 1. Hourly caps ----------------------------------------------------------------------------------------
select is((select count(*)::int from lore_private.hourly_writes), 0, '1: writes with nobody signed in aren''t counted');
select results_eq($$select key, value::int from public.algo_params where key like 'hourly\_cap\_%' order by key$$,
  $$values ('hourly_cap_comments', 120), ('hourly_cap_follows', 400), ('hourly_cap_likes', 500),
           ('hourly_cap_nights', 60), ('hourly_cap_past_nights', 200), ('hourly_cap_places', 1000),
           ('hourly_cap_tags', 600), ('hourly_cap_uploads', 2000)$$,
  '1: the caps (places and uploads are from 20261222150000)');
select is((select count(*)::int from pg_trigger t
           where t.tgfoid = 'lore_private.hourly_write_cap()'::regprocedure and t.tgenabled = 'O'), 8,
          '1: on eight tables (want_to_do is from 20261222150000)');

-- comments
select pg_temp.act(1);
set local role authenticated;
select lives_ok($$insert into public.night_comments (night_id, user_id, body) select pg_temp.n(1), auth.uid(), 'c' || i from generate_series(1, 120) i$$,
                '1: 120 comments in an hour are fine');
select throws_ok($$insert into public.night_comments (night_id, user_id, body) values (pg_temp.n(1), auth.uid(), 'one more')$$,
                 'P0001', 'Too many comments in the last hour. Try again later.', '1: one more isn''t');
delete from public.night_comments where user_id = auth.uid();
select throws_ok($$insert into public.night_comments (night_id, user_id, body) values (pg_temp.n(1), auth.uid(), 'again')$$,
                 'P0001', null, '1: deleting them all doesn''t start the count over');
select lives_ok($$insert into public.night_likes (night_id, user_id) values (pg_temp.n(1), auth.uid())$$, '1: other writes go on');
select pg_temp.act(4);
select lives_ok($$insert into public.night_comments (night_id, user_id, body) values (pg_temp.n(1), auth.uid(), 'dee')$$,
                '1: and so does the next person');
select throws_ok($$insert into public.night_comments (night_id, user_id, body) values (pg_temp.n(1), pg_temp.u(2), 'as bo')$$,
                 '42501', null, '1: a comment in someone else''s name is refused as before');
reset role;
select is(pg_temp.used(1, 'comments'), 120, '1: a refused comment isn''t counted');
select is(pg_temp.used(2, 'comments'), 0, '1: nor is a forged one, on the person it names');
-- An hour on.
update lore_private.hourly_writes set minute = minute - interval '30 minutes' where user_id = pg_temp.u(1);
set local role authenticated;
select pg_temp.act(1);
select throws_ok($$insert into public.night_comments (night_id, user_id, body) values (pg_temp.n(1), auth.uid(), 'early')$$,
                 'P0001', null, '1: half an hour later it is still too many');
reset role;
update lore_private.hourly_writes set minute = minute - interval '31 minutes' where user_id = pg_temp.u(1);
set local role authenticated;
select lives_ok($$insert into public.night_comments (night_id, user_id, body) values (pg_temp.n(1), auth.uid(), 'later')$$,
                '1: an hour later it isn''t');
reset role;
select is((select count(*)::int from lore_private.hourly_writes where user_id = pg_temp.u(1) and kind = 'comments'), 1,
          '1: and the old count is gone');

-- likes
update public.algo_params set value = 3 where key = 'hourly_cap_likes';
delete from lore_private.hourly_writes;
delete from public.night_likes where user_id = pg_temp.u(1);
set local role authenticated;
select lives_ok($$insert into public.night_likes (night_id, user_id) select pg_temp.n(i), auth.uid() from generate_series(1, 3) i$$, '1: likes up to the cap');
select throws_ok($$insert into public.night_likes (night_id, user_id) values (pg_temp.n(4), auth.uid())$$, 'P0001', null, '1: and not past it');
delete from public.night_likes where user_id = auth.uid();
select throws_ok($$insert into public.night_likes (night_id, user_id) values (pg_temp.n(4), auth.uid())$$, 'P0001', null,
                 '1: unliking doesn''t make room');

-- follows and requests share one count
reset role;
update public.algo_params set value = 5 where key = 'hourly_cap_follows';
set local role authenticated;
select lives_ok($$select public.request_follow(pg_temp.u(i)) from generate_series(10, 13) i$$, '1: follows up to the cap');
select is(public.request_follow(pg_temp.u(5)), 'requested', '1: a request to a private account counts with them');
select throws_ok($$select public.request_follow(pg_temp.u(14))$$, 'P0001', 'Too many follows in the last hour. Try again later.',
                 '1: a follow past the cap is refused');
select is(public.request_follow(pg_temp.u(10)), 'following', '1: following someone you follow writes nothing, so it still answers');
select throws_ok($$insert into public.follows (follower_id, following_id, created_at) values (auth.uid(), pg_temp.u(14), '2020-01-01')$$,
                 'P0001', null, '1: a backdated row counts all the same');
reset role;
-- A private account with more people waiting than the cap.
insert into public.follow_requests (requester_id, target_id) select pg_temp.u(i), pg_temp.u(5) from generate_series(20, 30) i;
select pg_temp.act(5);
set local role authenticated;
select lives_ok($$select public.accept_follow_request(pg_temp.u(20))$$, '1: accepting a request');
select is(public.set_account_private(false), false, '1: going public');
reset role;
select is((select count(*)::int from public.follows where following_id = pg_temp.u(5)), 12, '1: lets everyone waiting in, whatever the cap');
select is(pg_temp.used(5, 'follows'), 0, '1: which counts for nobody');

-- nights: an import is counted apart from tonight
delete from lore_private.hourly_writes;
select pg_temp.act(1);
set local role authenticated;
select lives_ok($$insert into public.nights (user_id, title, person, date) select auth.uid(), 'Past', '', pg_temp.day(30 + i) from generate_series(1, 200) i$$,
                '1: importing 200 past nights in an hour is fine');
select throws_ok($$insert into public.nights (user_id, title, person, date) values (auth.uid(), 'Past', '', pg_temp.day(400))$$,
                 'P0001', 'Too many past nights in the last hour. Try again later.', '1: 201 isn''t');
select lives_ok($$insert into public.nights (user_id, title, person, date) select auth.uid(), 'Now', '', pg_temp.day(1) from generate_series(1, 60) i$$,
                '1: last night still saves after an import, up to 60');
select throws_ok($$insert into public.nights (user_id, title, person, date, created_at) values (auth.uid(), 'Now', '', pg_temp.day(0), '2020-01-01')$$,
                 'P0001', 'Too many nights in the last hour. Try again later.', '1: and not past it, backdated or not');
select lives_ok($$update public.nights set title = 'Edited' where user_id = auth.uid() and title = 'Now'$$, '1: editing nights isn''t counted');
reset role;

-- tags and pending invites share one count
update public.algo_params set value = 6 where key = 'hourly_cap_tags';
select pg_temp.setup();
insert into public.nights (id, user_id, title, person, date) values
  (pg_temp.n(11), pg_temp.u(1), 'Group', '', pg_temp.day(1)), (pg_temp.n(12), pg_temp.u(4), 'Dee group', '', pg_temp.day(1));
select pg_temp.act(1);
set local role authenticated;
select lives_ok($$insert into public.night_tags (night_id, tagged_user_id, tagged_by) select pg_temp.n(11), pg_temp.u(i), auth.uid() from generate_series(10, 13) i$$,
                '1: tags');
select lives_ok($$insert into public.pending_night_tags (night_id, display_name) select pg_temp.n(11), 'Friend ' || i from generate_series(1, 2) i$$,
                '1: and invites, up to the cap');
select throws_ok($$insert into public.pending_night_tags (night_id, display_name) values (pg_temp.n(11), 'Friend 3')$$, 'P0001',
                 'Too many tags in the last hour. Try again later.', '1: an invite past it');
select throws_ok($$insert into public.night_tags (night_id, tagged_user_id, tagged_by) values (pg_temp.n(11), pg_temp.u(14), auth.uid())$$, 'P0001', null,
                 '1: and a tag past it are refused');
select pg_temp.act(4);
select lives_ok($$insert into public.night_tags (night_id, tagged_user_id, tagged_by) values (pg_temp.n(12), pg_temp.u(14), auth.uid())$$,
                '1: someone else can still tag');
-- Claiming ana's invite writes a tag by ana, who is at the cap.
reset role;
create temp table link as select token from public.pending_night_tags where night_id = pg_temp.n(11) order by display_name limit 1;
grant select on link to authenticated;
select pg_temp.act(30);
set local role authenticated;
select is((select status from public.claim_pending_night_tag((select token from link))), 'claimed',
          '1: claiming an invite works though its sender is at the cap');
reset role;
-- 5,000 other rows, so the count has something to be slow on.
insert into auth.users (id, email) select md5('hw' || i)::uuid, 'hw-' || i || '@test.local' from generate_series(1, 500) i;
insert into lore_private.hourly_writes (user_id, kind, minute, writes)
select md5('hw' || i)::uuid, 'likes', now() - make_interval(mins => m), 1 from generate_series(1, 500) i, generate_series(1, 10) m;
analyze lore_private.hourly_writes;
create function pg_temp.scans(t text, out seq bigint, out read bigint, out idx bigint) language sql volatile as
  $$select seq_scan, seq_tup_read, idx_scan from pg_stat_xact_user_tables where relid = t::regclass$$;
create temp table before_like as select * from pg_temp.scans('lore_private.hourly_writes');
select pg_temp.act(3);
set local role authenticated;
insert into public.night_likes (night_id, user_id) select id, auth.uid() from public.nights where title = 'Edited' limit 1;
reset role;
select ok((select s.seq = b.seq and s.idx > b.idx from pg_temp.scans('lore_private.hourly_writes') s, before_like b),
          '1: the count is read from the index');

-- 2. New-night pushes -------------------------------------------------------------------------------------
select pg_temp.setup();
insert into public.device_tokens (token, user_id, environment) values
  (repeat('e2', 32), pg_temp.u(2), 'sandbox'), (repeat('e3', 32), pg_temp.u(3), 'sandbox');
insert into public.nights (id, user_id, title, person, date, visibility)
select pg_temp.n(i), pg_temp.u(1), 'Push ' || i, '', pg_temp.day(1), case when i = 100 then 'private' else 'public' end
from generate_series(100, 120) i;
create function pg_temp.push(i int) returns int language sql volatile as
  $$select count(*)::int from public.push_targets_for_night(pg_temp.n(i))$$;
set local role service_role;
select is(pg_temp.push(100), 0, '2: a private night goes to nobody');
select is(array(select pg_temp.push(i) from generate_series(101, 105) i), array[2, 2, 2, 2, 2],
          '2: five nights in an hour go to both followers (the private one used no place)');
select is(pg_temp.push(106), 0, '2: the sixth goes to nobody');
select is(pg_temp.push(103), 2, '2: asking again about one that went out gets the same answer (push-notify''s pages)');
select is((select count(*)::int from public.push_targets_for_night(pg_temp.n(1))), 0, '2: a night nobody has a phone for');
reset role;
select is((select count(*)::int from lore_private.night_push_log where author_id = pg_temp.u(4)), 0, '2: uses no place');
-- Deleting and adding the same night again.
delete from public.nights where id = pg_temp.n(105);
select is((select count(*)::int from lore_private.night_push_log where author_id = pg_temp.u(1)), 5, '2: a deleted night keeps its place');
insert into public.nights (id, user_id, title, person, date) values (pg_temp.n(105), pg_temp.u(1), 'Push 105', '', pg_temp.day(1));
select is(pg_temp.push(105), 0, '2: so adding it again under the same id sends nothing');
update public.nights set id = pg_temp.n(130) where id = pg_temp.n(101);
insert into public.nights (id, user_id, title, person, date) values (pg_temp.n(101), pg_temp.u(1), 'Push 101', '', pg_temp.day(1));
select is(pg_temp.push(101), 0, '2: nor does moving a night to a new id and reusing the old one');
-- Someone else's nights.
insert into public.follows (follower_id, following_id) values (pg_temp.u(2), pg_temp.u(4));
select is(pg_temp.push(2), 1, '2: another author isn''t held back');
-- Later that day, then the next.
update lore_private.night_push_log set pushed_at = now() - interval '61 minutes' where author_id = pg_temp.u(1);
select is(array(select pg_temp.push(i) from generate_series(106, 110) i), array[2, 2, 2, 2, 2], '2: an hour later there are five more');
update lore_private.night_push_log set pushed_at = now() - interval '2 hours' where author_id = pg_temp.u(1);
select is(pg_temp.push(111), 0, '2: ten in a day is the most');
update lore_private.night_push_log set pushed_at = now() - interval '49 hours' where author_id = pg_temp.u(1);
select is(pg_temp.push(111), 2, '2: the next day it goes out again');
select is((select count(*)::int from lore_private.night_push_log where author_id = pg_temp.u(1)), 1, '2: and the old rows are gone');
select ok(has_function_privilege('service_role', 'public.push_targets_for_night(uuid)', 'execute')
          and not has_function_privilege('authenticated', 'public.push_targets_for_night(uuid)', 'execute')
          and not has_function_privilege('anon', 'public.push_targets_for_night(uuid)', 'execute'), '2: only push-notify can ask');

-- 3. Phone hashes ----------------------------------------------------------------------------------------------
create function pg_temp.h(p text) returns text language sql immutable as $$select encode(sha256(p::bytea), 'hex')$$;
grant execute on function pg_temp.h(text) to authenticated;
select pg_temp.act(6);
set local role authenticated;
select lives_ok($$insert into public.users (id, username, phone) values (auth.uid(), 'test_limits_6', '(212) 555-0166')$$,
                '3: signing up with a number works for the app''s role');
select pg_temp.act(7);
select lives_ok($$insert into public.users (id, username) values (auth.uid(), 'test_limits_7')$$, '3: and without one');
select pg_temp.act(8);
select lives_ok($$insert into public.users (id, username, phone) values (auth.uid(), 'test_limits_8', 'not a number')$$, '3: and with one nobody can read');
select lives_ok($$update public.users set display_name = 'Eight' where id = auth.uid()$$, '3: so does editing a profile');
select throws_ok($$select count(*) from lore_private.user_phone_hashes$$, '42501', null, '3: the app can''t read the table');
reset role;
set local role anon;
select throws_ok($$insert into public.users (id, username, phone) values (pg_temp.u(9), 'test_limits_9', '2125550169')$$, '42501',
                 'permission denied for table users', '3: signed out, sign-up is refused where it was before');
reset role;
set local role service_role;
select lives_ok($$insert into public.users (id, username, phone) values (pg_temp.u(9), 'test_limits_9', '2125550169')$$, '3: the service role can add one');
reset role;
select results_eq($$select user_id, phone_hash from lore_private.user_phone_hashes where user_id in (pg_temp.u(6), pg_temp.u(7), pg_temp.u(8), pg_temp.u(9)) order by 1$$,
                  $$values (pg_temp.u(6), pg_temp.h('+12125550166')), (pg_temp.u(9), pg_temp.h('+12125550169'))$$, '3: only readable numbers have a row');
create function pg_temp.found(p text) returns text language sql volatile as
  $$select string_agg(username, ',' order by username) from public.match_contact_hashes(array[pg_temp.h(p)])$$;
grant execute on function pg_temp.found(text) to authenticated;
select pg_temp.act(1);
select is(pg_temp.found('+12125550166'), 'test_limits_6', '3: a contact is matched');
update public.users set phone = '+1 212 555 0177' where id = pg_temp.u(6);
select ok(pg_temp.found('+12125550166') is null and pg_temp.found('+12125550177') = 'test_limits_6', '3: a new number replaces the old one');
update public.users set phone = '212-555-0177' where id = pg_temp.u(9);
select is(pg_temp.found('+12125550177'), 'test_limits_6,test_limits_9', '3: two accounts with one number are both found');
update public.users set phone = null where id = pg_temp.u(6);
select is(pg_temp.found('+12125550177'), 'test_limits_9', '3: a removed number no longer matches');
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(9), pg_temp.u(1));
select ok(pg_temp.found('+12125550177') is null, '3: nor does someone who blocked you');
delete from public.users where id = pg_temp.u(9);
select is((select count(*)::int from lore_private.user_phone_hashes where user_id = pg_temp.u(9)), 0, '3: a deleted account''s hash goes with it');
-- 2,000 accounts: the function reads the index, not the accounts.
insert into auth.users (id, email) select md5('ph' || i)::uuid, 'ph-' || i || '@test.local' from generate_series(1, 2000) i;
insert into public.invites (inviter_id, invitee_id, code_used) select null, md5('ph' || i)::uuid, 'LIMITS-TEST' from generate_series(1, 2000) i;
insert into public.users (id, username, phone)
select md5('ph' || i)::uuid, 'test_ph_' || i, '+1646555' || lpad(i::text, 4, '0') from generate_series(1, 2000) i;
analyze public.users;
analyze lore_private.user_phone_hashes;
create temp table before_match as
select 'u' as t, * from pg_temp.scans('public.users') union all select 'h', * from pg_temp.scans('lore_private.user_phone_hashes');
select is(pg_temp.found('+16465551234'), 'test_ph_1234', '3: one in 2,000 is found');
select ok((select s.read = b.read from pg_temp.scans('public.users') s, before_match b where b.t = 'u')
          and (select s.read = b.read and s.idx > b.idx from pg_temp.scans('lore_private.user_phone_hashes') s, before_match b where b.t = 'h'),
          '3: from the index, without reading every account');

-- 4. City counts --------------------------------------------------------------------------------------------------
create function pg_temp.nyc(i int) returns int language sql volatile as
  $$select nights from lore_private.city_night_counts where user_id = pg_temp.u(i) and city = 'nyc'$$;
select pg_temp.setup();
insert into public.nights (id, user_id, title, person, date) select pg_temp.n(i), pg_temp.u(40), 'City', '', pg_temp.day(1) from generate_series(200, 202) i;
select is(pg_temp.nyc(40), null, '4: nights with no stops don''t count');
insert into public.stops (id, night_id, name, category, latitude, longitude) values
  (pg_temp.n(900), pg_temp.n(200), 'Dante', 'dinner', 40.7303, -74.0021), (pg_temp.n(901), pg_temp.n(200), 'Lucien', 'dinner', 40.7240, -73.9890),
  (pg_temp.n(902), pg_temp.n(201), 'Insa', 'dinner', 40.6810, -73.9940), (pg_temp.n(903), pg_temp.n(202), 'Bestia', 'dinner', 34.0336, -118.2290);
select is(pg_temp.nyc(40), 2, '4: two nights in the city, one of them with two stops, and one in Los Angeles');
delete from public.stops where id = pg_temp.n(901);
select is(pg_temp.nyc(40), 2, '4: one of a night''s two stops goes: still two');
delete from public.stops where id = pg_temp.n(900);
select is(pg_temp.nyc(40), 1, '4: its last one goes: one');
update public.stops set latitude = 40.75, longitude = -73.98 where id = pg_temp.n(903);
select is(pg_temp.nyc(40), 2, '4: a stop that moves into the city counts');
update public.stops set latitude = null, longitude = null where id = pg_temp.n(903);
select is(pg_temp.nyc(40), 1, '4: and one that moves out doesn''t');
update public.nights set visibility = 'private' where id = pg_temp.n(201);
select is(pg_temp.nyc(40), null, '4: "Only me" takes a night out');
update public.nights set visibility = 'public' where id = pg_temp.n(201);
select is(pg_temp.nyc(40), 1, '4: and public puts it back');
update public.nights set user_id = pg_temp.u(41) where id = pg_temp.n(201);
select ok(pg_temp.nyc(40) is null and pg_temp.nyc(41) = 1, '4: a night that changes hands counts for its new owner');
delete from public.nights where id = pg_temp.n(201);
select is(pg_temp.nyc(41), null, '4: a deleted night doesn''t count');

-- As the app does it, through RLS, with the rank read straight after.
update public.users set is_private = true where id not in (select pg_temp.u(i) from generate_series(42, 45) i);
update public.algo_params set value = 3 where key = 'city_rank_min_users';
select pg_temp.act(42);
set local role authenticated;
insert into public.nights (id, user_id, title, person, date) values (pg_temp.n(210), auth.uid(), 'A', '', pg_temp.day(1)), (pg_temp.n(211), auth.uid(), 'B', '', pg_temp.day(1));
insert into public.stops (night_id, name, category, latitude, longitude) select pg_temp.n(i), 'Dante', 'dinner', 40.7303, -74.0021 from generate_series(210, 211) i;
select is((select count(*)::int from public.my_city_rank()), 0, '4: too few people: no rank');
select throws_ok($$select count(*) from lore_private.city_night_counts$$, '42501', null, '4: the app can''t read the counts');
reset role;
select pg_temp.setup();
insert into public.nights (id, user_id, title, person, date) select pg_temp.n(170 + i), pg_temp.u(i), 'C', '', pg_temp.day(1) from generate_series(43, 45) i;
insert into public.stops (night_id, name, category, latitude, longitude) select pg_temp.n(170 + i), 'Dante', 'dinner', 40.7303, -74.0021 from generate_series(43, 45) i;
select pg_temp.act(42);
set local role authenticated;
select is((select bucket from public.my_city_rank()), 25, '4: first of four is the top 25%, as soon as the others'' stops are saved');
reset role;
create temp table before_rank as select * from pg_temp.scans('public.nights');
create temp table before_stops as select * from pg_temp.scans('public.stops');
set local role authenticated;
select is((select bucket from public.my_city_rank()), 25, '4: the same again');
reset role;
select ok((select s.seq = b.seq and s.idx = b.idx from pg_temp.scans('public.nights') s, before_rank b)
          and (select s.seq = b.seq and s.idx = b.idx from pg_temp.scans('public.stops') s, before_stops b), '4: without reading a night or a stop');
update public.nights set visibility = 'private' where id = pg_temp.n(210);
delete from public.users where id = pg_temp.u(45);
set local role authenticated;
select is((select bucket from public.my_city_rank()), null, '4: level with everyone is the bottom, so no rank, straight away');
reset role;
-- After all of the above, every row is what a fresh count gives.
select is((select count(*)::int from (
             (select user_id, nights from lore_private.city_night_counts where city = 'nyc'
              except select n.user_id, count(*)::int from public.nights n
                     where n.visibility = 'public' and exists (select 1 from public.stops s where s.night_id = n.id
                       and s.latitude between 40.4774 and 40.9176 and s.longitude between -74.2591 and -73.7004) group by 1)
             union all
             (select n.user_id, count(*)::int from public.nights n
              where n.visibility = 'public' and exists (select 1 from public.stops s where s.night_id = n.id
                and s.latitude between 40.4774 and 40.9176 and s.longitude between -74.2591 and -73.7004) group by 1
              except select user_id, nights from lore_private.city_night_counts where city = 'nyc')) x), 0,
          '4: the counts match the nights');

-- 5. Small fixes ---------------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_class where relkind = 'i'
           and relname in ('night_photos_night_id_idx', 'nights_user_id_idx', 'user_badges_user_idx', 'app_errors_user_id_idx')), 0, '5: the four extra indexes are gone');
select is((select count(*)::int from pg_class where relkind = 'i'
           and relname in ('night_photos_night_id_created_at_idx', 'nights_user_id_created_at_idx', 'user_badges_pkey', 'app_errors_user_id_created_at_idx')), 4,
          '5: the four that cover them are not');
select ok((select 'search_path=""' = any (proconfig) from pg_proc where oid = 'public.own_people(uuid)'::regprocedure), '5: own_people''s search_path is empty');

select * from finish();
rollback;
