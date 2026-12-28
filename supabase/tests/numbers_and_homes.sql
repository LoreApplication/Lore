-- supabase/tests/numbers_and_homes.sql
--
-- pgTAP tests for supabase/migrations/20261228201000_numbers_and_homes.sql: someone's place in the App
-- Clip, "People with my number can find me", the daily and weekly limits on contact matching, one
-- account per number at sign-up, the floor under min_outings, and invites nobody claimed.
--
-- How to run: local stack or branch DB only, after every migration:
--     supabase test db
-- One transaction, undone by the final ROLLBACK.
--
-- 1 Olive (+15552019001) owns a night. 2 Finn (+15552019002). 3 Sol checks contacts. 4-9 sign up here.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(46);

create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000f9' || lpad(n::text, 4, '0'))::uuid $$;
create function pg_temp.be(n integer) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(n), 'role', 'authenticated')::text, true) $$;
insert into auth.users (id, email) select pg_temp.u(n), 'nah-' || n || '@test.local' from generate_series(1, 9) n;
insert into public.users (id, username, display_name) select pg_temp.u(n), 'test_nah_' || n, (array['Olive', 'Finn', 'Sol'])[n]
from generate_series(1, 3) n;
update public.users set phone = '+1555201900' || right(id::text, 1) where id in (pg_temp.u(1), pg_temp.u(2));

-- 1. clip_night ---------------------------------------------------------------------------------
insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-00000000f901', pg_temp.u(1), 'WV Holiday Bar Crawl', '', '2026-12-19', 'public');
insert into public.stops (night_id, name, category, subtype, area, sort_order, time_minutes, place_kind, latitude, longitude) values
  ('00000000-0000-4000-b000-00000000f901', 'Dante', 'drinks', null, 'West Village', 0, 1200, 'venue', 40.72, -74.0),
  ('00000000-0000-4000-b000-00000000f901', 'Olive''s flat', 'other', 'Someone''s place', 'Chelsea', 1, 1300, 'venue', 40.74, -73.99),
  ('00000000-0000-4000-b000-00000000f901', 'Sam''s flat', 'other', 'Someone''s place', 'Chelsea', 2, 1400, 'private', null, null);
insert into public.pending_night_tags (id, night_id, inviter_id, display_name, token) values
  ('00000000-0000-4000-d000-00000000f901', '00000000-0000-4000-b000-00000000f901', pg_temp.u(1), 'Jo', 'abcd0000abcd0000abcd0000abcdf901');
create temp table clip as select public.clip_night(null, null, 'abcd0000abcd0000abcd0000abcdf901') as j;
select is((select j -> 'stops' -> 0 from clip),
  '{"name":"Dante","time_minutes":1200,"place_kind":"venue","latitude":40.72,"longitude":-74.0}'::jsonb, '1: a bar as before');
select is((select j -> 'stops' -> 1 from clip),
  '{"name":"","time_minutes":1300,"place_kind":"private","latitude":null,"longitude":null}'::jsonb, '1: someone''s place an old build saved as a venue');
select is((select j -> 'stops' -> 2 from clip),
  '{"name":"","time_minutes":1400,"place_kind":"private","latitude":null,"longitude":null}'::jsonb, '1: someone''s place');
select is((select j ->> 'area' from clip), 'West Village', '1: never a home''s area, though more stops share it');

-- 2. "People with my number can find me" -----------------------------------------------------------
create function pg_temp.found(p_phone text) returns text language sql as $$
  select coalesce((select string_agg(m.username, ',') from public.match_contacts(array[p_phone]) m), '-') || ' '
      || coalesce((select string_agg(m.username, ',') from public.match_contact_hashes(
           array[encode(sha256(convert_to(p_phone, 'UTF8')), 'hex')]) m), '-') $$;
select ok((select findable_by_number from public.users where id = pg_temp.u(2)), '2: on by default');
select pg_temp.be(3);
set local role authenticated;
select is(pg_temp.found('+15552019002'), 'test_nah_2 test_nah_2', '2: on, both checks find Finn');
select pg_temp.be(2);
update public.users set findable_by_number = false where id = pg_temp.u(2);
select is((select findable_by_number from public.users), false, '2: Finn turns it off and can read it back');
update public.users set findable_by_number = false where id = pg_temp.u(1);
select pg_temp.be(3);
select is(pg_temp.found('+15552019002'), '- -', '2: off, neither does');
select is(pg_temp.found('+15552019001'), 'test_nah_1 test_nah_1', '2: nobody can turn it off for someone else');
select throws_ok($$update public.users set phone = '+15552019009' where id = auth.uid()$$, '42501', null, '2: the number itself still can''t be written');
select pg_temp.be(2);
select is(public.my_phone(), '+15552019002', '2: Finn keeps the number');
update public.users set findable_by_number = true where id = pg_temp.u(2);
select pg_temp.be(3);
select is(pg_temp.found('+15552019002'), 'test_nah_2 test_nah_2', '2: and on again');
reset role;
select ok(not has_column_privilege('anon', 'public.users', 'findable_by_number', 'SELECT'), '2: closed to anyone signed out');

-- 3. A day and a week --------------------------------------------------------------------------------
select is((select string_agg(key || '=' || value, ' ' order by key) from public.algo_params where key like 'match_contacts%cap'),
  'match_contacts_daily_cap=6000 match_contacts_weekly_cap=20000', '3: the limits');
create function pg_temp.used() returns integer language sql as $$
  select coalesce(sum(numbers), 0)::int from lore_private.match_contacts_usage where user_id = pg_temp.u(3) $$;
-- A 3,000 number address book: hashed at sign-up, then as numbers in Find friends, the same day.
delete from lore_private.match_contacts_usage where user_id = pg_temp.u(3);
update public.users set phone = '+12125550999' where id = pg_temp.u(2);
set local role authenticated;
select is((select count(*)::int from generate_series(0, 9) b, lateral public.match_contact_hashes(
  array(select encode(sha256(convert_to('+1212555' || lpad(((b * 300) + g)::text, 4, '0'), 'UTF8')), 'hex') from generate_series(0, 299) g)) m),
  1, '3: 3,000 numbers at sign-up: Finn is found');
select is((select count(*)::int from generate_series(0, 9) b, lateral public.match_contacts(
  array(select '+1212555' || lpad(((b * 300) + g)::text, 4, '0') from generate_series(0, 299) g)) m),
  1, '3: and again in Find friends the same day');
select is((select count(*)::int from public.match_contacts(array['+15552019001'])), 0, '3: then nothing more today, and no error');
select is((select count(*)::int from public.match_contact_hashes(array[encode(sha256('+15552019001'), 'hex')])), 0, '3: by hash either');
reset role;
select is(pg_temp.used(), 6000, '3: 6,000 counted, never past the limit');
-- Six days of it. The week runs out first.
update lore_private.match_contacts_usage set day = current_date - 1 where user_id = pg_temp.u(3);
insert into lore_private.match_contacts_usage (user_id, day, numbers) values
  (pg_temp.u(3), current_date - 3, 6000), (pg_temp.u(3), current_date - 6, 6000), (pg_temp.u(3), current_date - 7, 6000);
set local role authenticated;
select is((select count(*)::int from generate_series(0, 9) b, lateral public.match_contacts(
  array(select '+1212556' || lpad(((b * 300) + g)::text, 4, '0') from generate_series(0, 299) g)) m), 0, '3: today''s share of the week');
reset role;
select is((select numbers from lore_private.match_contacts_usage where user_id = pg_temp.u(3) and day = current_date), 2000, '3: is the 2,000 left of 20,000');
select is(pg_temp.used(), 20000, '3: and the day before the 7 is gone');
set local role authenticated;
select is((select count(*)::int from public.match_contacts(array['+15552019001'])), 0, '3: the week is used up');
reset role;
update lore_private.match_contacts_usage set day = day - 1 where user_id = pg_temp.u(3);
set local role authenticated;
select is((select count(*)::int from public.match_contacts(array['+15552019001'])), 1, '3: the next day some is free again');
reset role;
select ok(not has_function_privilege('authenticated', 'lore_private.match_numbers_left(uuid)', 'EXECUTE'), '3: no one can call the count');

-- 4. A number another account has, at sign-up ------------------------------------------------------------
create function pg_temp.sign_up(n integer, p_phone text) returns text language plpgsql as $$
begin
  perform pg_temp.be(n);
  insert into public.users (id, username, phone, invite_code) values (pg_temp.u(n), 'test_nah_' || n, p_phone, 'X');
  return coalesce(public.my_phone(), 'none');
exception when others then return 'ERROR ' || sqlstate;
end $$;
set local role authenticated;
select is(pg_temp.sign_up(4, '(555) 201-9004'), '(555) 201-9004', '4: a free number is kept as typed');
select is(pg_temp.sign_up(5, '555.201.9001'), 'none', '4: Olive''s number, spelled another way: an account, no number');
select is(pg_temp.sign_up(6, null), 'none', '4: no number is fine');
select is(pg_temp.sign_up(7, '+44 20 7946 0958'), '+44 20 7946 0958', '4: a number from abroad');
select is(pg_temp.sign_up(8, '442079460958'), 'none', '4: the same without its plus');
select is(pg_temp.sign_up(9, 'not a number'), 'not a number', '4: something that isn''t a number never fails a sign-up');
select is(public.set_my_phone('+15552019001'), 'taken', '4: adding it later says what it always did');
select pg_temp.be(5);
select is(public.set_my_phone('+15552019015'), 'saved', '4: and a free one can be added');
select pg_temp.be(3);
select is((select string_agg(username, ',') from public.match_contacts(array['+15552019001'])), 'test_nah_1', '4: Olive''s number still finds Olive alone');
reset role;
select is((select count(*)::int from public.users where id in (select pg_temp.u(n) from generate_series(4, 9) n)), 6, '4: six accounts made');
select is((select count(*)::int from lore_private.user_phone_hashes h where h.user_id = pg_temp.u(8)), 0, '4: a dropped number leaves no hash');
-- Two accounts that shared a number before: both stay, both are found.
update public.users set phone = '+15552019001' where id = pg_temp.u(9);
select is((select count(*)::int from public.users where phone = '+15552019001'), 2, '4: an older pair is left alone');
set local role authenticated;
select is((select count(*)::int from public.match_contacts(array['+15552019001'])), 2, '4: and both still match');
select pg_temp.be(9);
select is(public.set_my_phone(null), 'saved', '4: either can take it off');
select is(public.set_my_phone('+15552019001'), 'taken', '4: but not put it back');
reset role;

-- 5. min_outings ------------------------------------------------------------------------------------------
update public.algo_params set value = 1 where key = 'min_outings';
select is(lore_private.explore_floor('min_outings', 2), 2::numeric, '5: 1 counts as 2');
select is((select count(*)::int from pg_proc p where p.pronamespace in ('public'::regnamespace, 'lore_private'::regnamespace)
           and p.prosrc ~ 'param\(''min_outings'''), 0, '5: nothing reads it without the floor');

-- 6. Invites nobody claimed ---------------------------------------------------------------------------------
insert into public.pending_night_tags (id, night_id, inviter_id, display_name, expires_at, claimed_at, claimed_by) values
  ('00000000-0000-4000-d000-00000000f902', '00000000-0000-4000-b000-00000000f901', pg_temp.u(1), 'Old', now() - interval '31 days', null, null),
  ('00000000-0000-4000-d000-00000000f903', '00000000-0000-4000-b000-00000000f901', pg_temp.u(1), 'Expired', now() - interval '29 days', null, null),
  ('00000000-0000-4000-d000-00000000f904', '00000000-0000-4000-b000-00000000f901', pg_temp.u(1), 'Finn', now() - interval '31 days', now() - interval '50 days', pg_temp.u(2));
select is(lore_private.cleanup_expired_pending_tags(), 1, '6: one is deleted');
select is((select string_agg(display_name, ',' order by display_name) from public.pending_night_tags where inviter_id = pg_temp.u(1)),
  'Expired,Finn,Jo', '6: not an open one, one that just ran out, or one that was claimed');
select is(lore_private.cleanup_expired_pending_tags(), 0, '6: nothing left to delete');
select ok(not has_function_privilege('authenticated', 'lore_private.cleanup_expired_pending_tags()', 'EXECUTE'), '6: only the job runs it');

select * from finish();
rollback;
