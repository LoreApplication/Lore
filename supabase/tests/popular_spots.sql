-- supabase/tests/popular_spots.sql
--
-- pgTAP tests for public.popular_spots
-- (supabase/migrations/20261213210000_popular_spots.sql, docs/popular-spots.md).
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after
-- every file in supabase/migrations is applied there:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/popular_spots.sql
--     or  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/popular_spots.sql
-- It is one transaction: the throwaway people, nights and stops, and the two
-- objects PR #201 and the held hints file would add (algo_params and
-- users.share_in_trends, made here only if missing), all go at ROLLBACK.
--
-- People
--   v   the caller in most checks
--   w   a second caller with no blocks and no nights
--   p1 to p5  public accounts
--   q   private account; v follows q
--   b1  v blocked b1
--   b2  b2 blocked v
-- Every spot is in the middle of the Atlantic, so other data in the database
-- can't change an answer.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';

select plan(33);

-- What PR #201 and the held hints file add, if they aren't applied here. First,
-- because a table with pending trigger events can't be altered.
create table if not exists public.algo_params (
  key text primary key, value numeric not null, later_value numeric, note text);
alter table public.users add column if not exists share_in_trends boolean not null default true;
delete from public.algo_params where key = 'popular_spots_min_people';

create temp table person (who text primary key, id uuid) on commit drop;
insert into person values
  ('v',  '00000000-0000-4000-a000-000000000c01'),
  ('w',  '00000000-0000-4000-a000-000000000c02'),
  ('p1', '00000000-0000-4000-a000-000000000c11'),
  ('p2', '00000000-0000-4000-a000-000000000c12'),
  ('p3', '00000000-0000-4000-a000-000000000c13'),
  ('p4', '00000000-0000-4000-a000-000000000c14'),
  ('p5', '00000000-0000-4000-a000-000000000c15'),
  ('q',  '00000000-0000-4000-a000-000000000c21'),
  ('b1', '00000000-0000-4000-a000-000000000c22'),
  ('b2', '00000000-0000-4000-a000-000000000c23');

-- users_require_invite refuses a public.users row without an invites row for
-- it, so the invites go in first.
insert into auth.users (id, email)
select id, 'popular-' || who || '@test.local' from person;
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, p.id, 'POPULAR-TEST' from person p
where not exists (select 1 from public.invites i where i.invitee_id = p.id);
insert into public.users (id, username, display_name)
select id, 'test_popular_' || who, 'Popular ' || who from person
on conflict (id) do nothing;   -- in case a trigger on auth.users already made them

insert into public.follows (follower_id, following_id)
select v.id, q.id from person v, person q where v.who = 'v' and q.who = 'q';
update public.users set is_private = true where id = (select id from person where who = 'q');
insert into public.blocks (blocker_id, blocked_id)
select a.id, b.id from person a, person b
where (a.who, b.who) in (('v', 'b1'), ('b2', 'v'));

-- One row per logged stop, each on its own night.
create temp table log (
  night uuid not null default gen_random_uuid(),
  who text not null, spot text not null,
  lat double precision default 45.0, lng double precision default -30.0,
  area text default 'Test Town', category text default 'Drinks',
  visibility text not null default 'public', copy_of uuid
) on commit drop;

insert into log (who, spot)
select p.who, s.spot
from person p
cross join (values ('Spot five', 5), ('Spot four', 4), ('Spot repeat', 4), ('Spot private night', 4),
                   ('Spot private copy', 4), ('Spot private account', 4), ('Spot v blocked', 4),
                   ('Spot blocked v', 4), ('Spot with v', 4)) as s(spot, people)
where p.who like 'p%' and right(p.who, 1) <= s.people::text;

-- p1 logs the same spot six more times: still four people.
insert into log (who, spot) select 'p1', 'Spot repeat' from generate_series(1, 6);
insert into log (who, spot, visibility) values ('p5', 'Spot private night', 'private');
-- p5 was tagged on p1's night and kept an Only me copy of it.
insert into log (who, spot, visibility, copy_of)
select 'p5', 'Spot private copy', 'private', l.night from log l
where l.who = 'p1' and l.spot = 'Spot private copy';
insert into log (who, spot) values
  ('q', 'Spot private account'), ('b1', 'Spot v blocked'), ('b2', 'Spot blocked v'), ('v', 'Spot with v');

-- Five people, five spellings, coordinates a metre or so apart: one spot. p1 logs
-- it five times with its own area and category, which still count as one vote.
insert into log (who, spot, lat, area, category) values
  ('p1', 'spot  SPELLED', 45.00101, 'Only p1 says this', 'Coffee'),
  ('p1', 'spot  SPELLED', 45.00101, 'Only p1 says this', 'Coffee'),
  ('p1', 'spot  SPELLED', 45.00101, 'Only p1 says this', 'Coffee'),
  ('p1', 'spot  SPELLED', 45.00101, 'Only p1 says this', 'Coffee'),
  ('p1', 'spot  SPELLED', 45.00101, 'Only p1 says this', 'Coffee'),
  ('p2', ' Spot spelled ', 45.00102, 'Test Town', 'Drinks'),
  ('p3', 'Spot spelled', 45.00099, 'Test Town', 'Drinks'),
  ('p4', 'Spot spelled', 45.00098, null, 'Drinks'),
  ('p5', 'SPOT SPELLED', 45.00100, '', 'Club');

-- Too far away (about 110 km), and no coordinates.
insert into log (who, spot, lat) select who, 'Spot far', 46.0 from person where who like 'p%';
insert into log (who, spot, lat, lng) select who, 'Spot nowhere', null, null from person where who like 'p%';

-- Six people: first in the list. v isn't one of them.
insert into log (who, spot) select who, 'Spot six' from person where who in ('p1', 'p2', 'p3', 'p4', 'p5', 'w');

-- Originals before the copy that links to one of them.
insert into public.nights (id, user_id, title, person, date, visibility, tagged_from_night_id)
select l.night, p.id, 'Popular test night', '', '2026-12-01', l.visibility, l.copy_of
from log l join person p using (who)
order by l.copy_of nulls first;
insert into public.stops (id, night_id, name, category, area, highlight, sort_order, latitude, longitude)
select gen_random_uuid(), l.night, l.spot, l.category, l.area, false, 0, l.lat, l.lng from log l;

-- Answers, one set per step. Whole rows are kept as jsonb, to see every column.
create temp table got (step text, pos bigint, r jsonb) on commit drop;

-- Calls popular_spots as someone (null: signed in with no user id) and keeps the answer.
create function pg_temp.ask(p_step text, p_who text, p_lat double precision default 45.0,
                            p_lng double precision default -30.0, p_limit integer default 30)
returns void
language plpgsql
as $f$
declare
  v_me   text := current_user;  -- switched back to this, not RESET ROLE
  v_rows jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_strip_nulls(jsonb_build_object(
    'sub', (select id from pg_temp.person where who = p_who), 'role', 'authenticated'))::text, true);
  set local role authenticated;
  select coalesce(jsonb_agg(to_jsonb(f)), '[]'::jsonb) into v_rows
  from public.popular_spots(p_lat, p_lng, p_limit) f;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  insert into pg_temp.got select p_step, e.pos, e.r from jsonb_array_elements(v_rows) with ordinality as e(r, pos);
end $f$;

create function pg_temp.shown(p_step text, p_spot text) returns boolean
language sql as $f$
  select exists (select 1 from pg_temp.got where step = p_step and lower(r ->> 'name') = lower(p_spot));
$f$;

do $$
begin
  perform pg_temp.ask('v', 'v');
  perform pg_temp.ask('w', 'w');
  perform pg_temp.ask('nobody', null);
  perform pg_temp.ask('limit 1', 'v', p_limit => 1);
  perform pg_temp.ask('limit 0', 'v', p_limit => 0);
  perform pg_temp.ask('no place', 'v', p_lat => null);
  perform pg_temp.ask('bad place', 'v', p_lat => 'NaN');

  insert into public.algo_params (key, value) values ('popular_spots_min_people', 2);
  perform pg_temp.ask('minimum 2', 'v');
  update public.algo_params set value = 6 where key = 'popular_spots_min_people';
  perform pg_temp.ask('minimum 6', 'w');
  delete from public.algo_params where key = 'popular_spots_min_people';

  update public.users set share_in_trends = false
  where id = (select id from pg_temp.person where who = 'p5');
  perform pg_temp.ask('p5 opted out', 'v');
end $$;

-- anon is refused outright. Run in a block so the error is caught, not fatal.
create temp table anon_check (refused boolean) on commit drop;
do $$
declare
  v_me text := current_user;
  v_refused boolean := false;
begin
  begin
    set local role anon;
    perform 1 from public.popular_spots(45.0, -30.0);
  exception when insufficient_privilege then
    v_refused := true;
  end;
  execute format('set local role %I', v_me);
  insert into anon_check values (v_refused);
end $$;


-- 0. Grants and settings ---------------------------------------------------------------
select is((select string_agg(a.grantee::regrole::text, ',' order by a.grantee::regrole::text)
           from pg_proc p, aclexplode(p.proacl) as a
           where p.oid = 'public.popular_spots(double precision,double precision,integer)'::regprocedure
             and a.privilege_type = 'EXECUTE' and a.grantee <> p.proowner),
          'authenticated', '0: only authenticated (besides the owner) can execute popular_spots');
select ok((select refused from anon_check), '0: anon is refused');
select ok((select p.prosecdef from pg_proc p
           where p.oid = 'public.popular_spots(double precision,double precision,integer)'::regprocedure),
          '0: popular_spots is SECURITY DEFINER');
select ok(exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                  where p.oid = 'public.popular_spots(double precision,double precision,integer)'::regprocedure
                    and c.setting in ('search_path=""', 'search_path=')),
          '0: popular_spots has an empty search_path');

-- 1. Nothing about people --------------------------------------------------------------
select is((select p.proargnames from pg_proc p
           where p.oid = 'public.popular_spots(double precision,double precision,integer)'::regprocedure),
          array['p_lat', 'p_lng', 'p_limit', 'name', 'area', 'category', 'latitude', 'longitude'],
          '1: the columns are name, area, category, latitude, longitude: no user, night, date or count');
select is((select count(*)::int from got g, person p where g.r::text like '%' || p.id || '%'), 0,
          '1: no user id appears in any answer');
select is((select count(*)::int from got g, log l where g.r::text like '%' || l.night || '%'), 0,
          '1: no night id appears in any answer');
select is((select count(*)::int from got g where g.r::text like '%test_popular_%' or g.r::text like '%Popular test night%'), 0,
          '1: no username or night title appears in any answer');

-- 2. Five different people ---------------------------------------------------------------
select ok(pg_temp.shown('v', 'Spot five'), '2: five people: included');
select ok(not pg_temp.shown('v', 'Spot four'), '2: four people: left out');
select ok(not pg_temp.shown('v', 'Spot repeat'), '2: ten logs by four people: left out');
select ok(not pg_temp.shown('v', 'Spot with v'), '2: the caller doesn''t count toward the five');
select ok(pg_temp.shown('w', 'Spot with v'), '2: ... but does for someone else');

-- 3. Private nights and accounts ---------------------------------------------------------
select ok(not pg_temp.shown('v', 'Spot private night'), '3: a private night doesn''t count');
select ok(not pg_temp.shown('v', 'Spot private copy'), '3: a private copy of a public night doesn''t count');
select ok(not pg_temp.shown('v', 'Spot private account'),
          '3: a private account doesn''t count, even for a follower');
select ok(not pg_temp.shown('w', 'Spot private account'), '3: ... or for anyone else');
select ok(not pg_temp.shown('p5 opted out', 'Spot five'),
          '3: someone who turned anonymous trends off doesn''t count');

-- 4. Blocks ------------------------------------------------------------------------------
select ok(not pg_temp.shown('v', 'Spot v blocked'), '4: someone the caller blocked doesn''t count');
select ok(not pg_temp.shown('v', 'Spot blocked v'), '4: someone who blocked the caller doesn''t count');
select ok(pg_temp.shown('w', 'Spot v blocked') and pg_temp.shown('w', 'Spot blocked v'),
          '4: both still count for a caller with no blocks');

-- 5. The minimum ---------------------------------------------------------------------------
select ok(pg_temp.shown('minimum 2', 'Spot five') and not pg_temp.shown('minimum 2', 'Spot four'),
          '5: algo_params can''t lower the minimum below 5');
select ok(not pg_temp.shown('minimum 6', 'Spot five'), '5: algo_params can raise it');

-- 6. One row per place -----------------------------------------------------------------------
select is((select count(*)::int from got where step = 'v' and lower(r ->> 'name') = 'spot spelled'), 1,
          '6: spellings that differ by case and spaces are one spot');
select is((select r from got where step = 'v' and lower(r ->> 'name') = 'spot spelled'),
          '{"name": "Spot spelled", "area": "Test Town", "category": "Drinks", "latitude": 45.001, "longitude": -30}'::jsonb,
          '6: each person gets one vote on the name, area and category; coordinates have 4 places');

-- 7. Near, ordered, limited ---------------------------------------------------------------------
select ok(not pg_temp.shown('v', 'Spot far'), '7: a spot over 25 km away is left out');
select ok(not pg_temp.shown('v', 'Spot nowhere'), '7: stops without coordinates are left out');
select is((select r ->> 'name' from got where step = 'v' and pos = 1), 'Spot six',
          '7: the spot with the most people is first');
select is((select count(*)::int from got where step = 'limit 1'), 1, '7: p_limit is honored');
select is((select count(*)::int from got where step = 'limit 0'), 1, '7: p_limit is at least 1');

-- 8. Calls that get nothing ------------------------------------------------------------------------
select is((select count(*)::int from got where step = 'nobody'), 0, '8: a session with no user id gets nothing');
select is((select count(*)::int from got where step = 'no place'), 0, '8: a null latitude gets nothing');
select is((select count(*)::int from got where step = 'bad place'), 0, '8: NaN gets nothing');

select * from finish();

rollback;
