-- supabase/tests/stop_left_minutes.sql
--
-- pgTAP tests for supabase/migrations/20261229125000_stop_left_minutes.sql. Never live: a local stack or
-- a branch DB, as postgres (`supabase test db`). One transaction, undone by the final ROLLBACK.
--
-- 1 Olive owns the night. 2 Finn follows her. 3 Sol follows nobody.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(11);

create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000ed' || lpad(n::text, 4, '0'))::uuid $$;
create function pg_temp.be(n integer) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(n), 'role', 'authenticated')::text, true) $$;
insert into auth.users (id, email) select pg_temp.u(n), 'left-' || n || '@test.local' from generate_series(1, 3) n;
insert into public.users (id, username, display_name)
select pg_temp.u(n), 'test_left_' || n, (array['Olive', 'Finn', 'Sol'])[n] from generate_series(1, 3) n;
insert into public.follows (follower_id, following_id) values (pg_temp.u(2), pg_temp.u(1));
insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-00000000ed01', pg_temp.u(1), 'WV Holiday Bar Crawl', '', '2026-12-19', 'public');
insert into public.stops (id, night_id, name, category, sort_order, time_minutes, place_kind) values
  ('00000000-0000-4000-c000-00000000ed01', '00000000-0000-4000-b000-00000000ed01', 'Smalls', 'Club', 0, 1395, 'venue'),
  ('00000000-0000-4000-c000-00000000ed02', '00000000-0000-4000-b000-00000000ed01', 'Sam''s flat', 'Other', 1, 80, 'private');

select is((select left_minutes from public.stops where id = '00000000-0000-4000-c000-00000000ed01'), null, 'none until it is set');

set local role authenticated;
select pg_temp.be(1);
update public.stops set left_minutes = 90 where id = '00000000-0000-4000-c000-00000000ed01';
select is((select left_minutes from public.stops where id = '00000000-0000-4000-c000-00000000ed01'), 90, 'the owner sets it');
update public.stops set left_minutes = 200 where id = '00000000-0000-4000-c000-00000000ed02';
select is((select left_minutes from public.stops where id = '00000000-0000-4000-c000-00000000ed02'), 200, 'on a home too, and reads it back');
select throws_ok($$update public.stops set left_minutes = 1440 where id = '00000000-0000-4000-c000-00000000ed01'$$, '23514', null, 'a time of day');
select throws_ok($$update public.stops set left_minutes = -1 where id = '00000000-0000-4000-c000-00000000ed01'$$, '23514', null, 'never below zero');

select pg_temp.be(2);
select is((select left_minutes from public.stops where id = '00000000-0000-4000-c000-00000000ed01'), 90, 'a follower reads it with the stop');
select is((select count(*)::int from public.stops where id = '00000000-0000-4000-c000-00000000ed02'), 0, 'and nothing of the home');
update public.stops set left_minutes = 100 where id = '00000000-0000-4000-c000-00000000ed01';
select is((select left_minutes from public.stops where id = '00000000-0000-4000-c000-00000000ed01'), 90, 'nobody else changes it');

select pg_temp.be(3);
select ok(public.public_night('00000000-0000-4000-b000-00000000ed01')::text not like '%left_minutes%', 'the public night leaves it out');

select pg_temp.be(1);
update public.stops set left_minutes = null where id = '00000000-0000-4000-c000-00000000ed01';
select is((select left_minutes from public.stops where id = '00000000-0000-4000-c000-00000000ed01'), null, 'and takes it off');
reset role;
select ok(not has_column_privilege('anon', 'public.stops', 'left_minutes', 'UPDATE'), 'not without an account');

select * from finish();
rollback;
