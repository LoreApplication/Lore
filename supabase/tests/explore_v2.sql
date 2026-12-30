-- supabase/tests/explore_v2.sql
--
-- pgTAP tests for supabase/migrations/20261214045056_explore_v2_data.sql:
-- popular_spots, heat_cells, hot_routes, trend_lines and the job that feeds them.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every
-- file in supabase/migrations is applied there:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/explore_v2.sql
--     or  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/explore_v2.sql
-- It is one transaction: the throwaway people, nights and stops, the refresh and the
-- changed parameters all go at ROLLBACK.
--
-- People
--   v         the caller in most checks
--   w         a second caller with no blocks and no nights
--   a1 to a25 public accounts
--   q         private account; v follows q
--   o         share_in_trends off
--   b1        v blocked b1
--   b2        b2 blocked v
-- Every spot is in the middle of the Atlantic, so other data in the database can't
-- change an answer: popular spots and heat at 45 N, routes at 47 N, trends at 50 N.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';
set local client_min_messages = warning;

select plan(110);

-- Fixture -------------------------------------------------------------------------------
create temp table person (who text primary key, id uuid) on commit drop;
insert into person
select x.who, ('00000000-0000-4000-a000-000000000d' || lpad(to_hex(x.n), 2, '0'))::uuid
from (values ('v', 1), ('w', 2), ('q', 3), ('o', 4), ('b1', 5), ('b2', 6)) as x(who, n)
union all
select 'a' || i, ('00000000-0000-4000-a000-000000000d' || lpad(to_hex(16 + i), 2, '0'))::uuid
from generate_series(1, 25) as i;

-- users_require_invite refuses a public.users row without an invites row for it.
insert into auth.users (id, email)
select p.id, 'explore-' || p.who || '@test.local' from person p;
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, p.id, 'EXPLORE-TEST' from person p
where not exists (select 1 from public.invites i where i.invitee_id = p.id);
insert into public.users (id, username, display_name)
select p.id, 'test_explore_' || p.who, 'Explore ' || p.who from person p
on conflict (id) do nothing;   -- in case a trigger on auth.users already made them

insert into public.follows (follower_id, following_id)
select f.id, t.id from person f, person t where f.who = 'v' and t.who = 'q';
update public.users set is_private = true where id = (select p.id from person p where p.who = 'q');
update public.users set share_in_trends = false where id = (select p.id from person p where p.who = 'o');
insert into public.blocks (blocker_id, blocked_id)
select f.id, t.id from person f, person t where (f.who, t.who) in (('v', 'b1'), ('b2', 'v'));

create temp table spot (
  spot_name text primary key, lat double precision, lng double precision,
  category text not null default 'Drinks', area text default 'Testville, ZZ'
) on commit drop;

-- Popular spots and heat: about 2 km apart, so each has a heat cell of its own.
insert into spot (spot_name, lat, lng, category)
select x.nm, 45.00012 + ((x.i - 1) % 5 - 2) * 0.02, -30.00012 + ((x.i - 1) / 5 - 2) * 0.03,
       case when x.nm = 'Spot other' then 'Other' else 'Drinks' end
from unnest(array[
  'Spot two', 'Spot three', 'Spot repeat', 'Spot private night', 'Spot private account',
  'Spot opted out', 'Spot v blocked', 'Spot blocked v', 'Spot with v', 'Spot fresh',
  'Spot aged', 'Spot late stop', 'Sam''s place', 'Spot other', 'Spot last stop',
  'Spot known', 'Spot six', 'Spot old', 'Spot after midnight', 'Spot pals',
  'Spot pals again', 'Spot five'
]) with ordinality as x(nm, i);

-- Routes: 'Four 1' to 'Four 4' and so on.
insert into spot (spot_name, lat, lng)
select x.nm || ' ' || j, 47.00012 + (x.i - 8) * 0.008, -30.00012 + j * 0.006
from unnest(array['Two', 'Four', 'Tri', 'Half', 'Five', 'Ten', 'Twice', 'Gap', 'Priv', 'Acct',
                  'Opt', 'Blk', 'Blk2', 'New', 'Day', 'Pals', 'Again', 'Own', 'Late']) with ordinality as x(nm, i)
cross join generate_series(1, 4) as j;
insert into spot (spot_name, lat, lng) values ('My place', 47.00012, -29.95);

-- A night at these spots, in order, 8:30 PM on. p_ago: how long ago it was logged.
-- p_copy_of: the night this one is a "Rank it too" copy of. Returns the night's id.
create function pg_temp.night(p_who text, p_spots text[], p_days integer default 5,
                              p_ago interval default '3 days', p_visibility text default 'public',
                              p_stops_ago interval default null, p_copy_of uuid default null)
returns uuid
language plpgsql
as $f$
declare
  v_id uuid := gen_random_uuid();
begin
  insert into public.nights (id, user_id, title, person, date, visibility, created_at, tagged_from_night_id)
  values (v_id, (select p.id from pg_temp.person p where p.who = p_who), 'Explore test night', '',
          to_char((now() at time zone 'America/New_York')::date - p_days, 'YYYY-MM-DD'),
          p_visibility, now() - p_ago, p_copy_of);
  insert into public.stops (id, night_id, name, category, area, highlight, sort_order, time_minutes,
                            latitude, longitude, created_at)
  select gen_random_uuid(), v_id, sp.spot_name, sp.category, sp.area, false, x.i::integer - 1,
         1200 + 30 * x.i::integer, sp.lat, sp.lng, now() - coalesce(p_stops_ago, p_ago)
  from unnest(p_spots) with ordinality as x(nm, i)
  join pg_temp.spot sp on sp.spot_name = x.nm;
  return v_id;
end $f$;

-- Three friends out together: a1 logs the night, a2 and a3 rank the same one.
create function pg_temp.pals(p_spots text[], p_days integer) returns void
language plpgsql
as $f$
declare
  v_first uuid := pg_temp.night('a1', p_spots, p_days);
begin
  perform pg_temp.night('a2', p_spots, p_days, p_copy_of => v_first);
  perform pg_temp.night('a3', p_spots, p_days, p_copy_of => v_first);
end $f$;

-- Popular spots and heat. One-stop nights; a1 and a2 are everywhere. Every night is an
-- outing of its own, except the two "pals" spots.
do $$
declare
  s text;
begin
  foreach s in array array['Spot two', 'Spot three', 'Spot repeat', 'Spot repeat', 'Spot private night',
                           'Spot private account', 'Spot opted out', 'Spot v blocked', 'Spot blocked v',
                           'Spot with v', 'Spot fresh', 'Spot aged', 'Spot late stop', 'Sam''s place',
                           'Spot other', 'Spot old'] loop
    perform pg_temp.night('a1', array[s]);
    perform pg_temp.night('a2', array[s]);
  end loop;
  perform pg_temp.night('a3', array['Spot three']);
  perform pg_temp.night('a3', array['Spot private night'], p_visibility => 'private');
  perform pg_temp.night('q', array['Spot private account']);
  perform pg_temp.night('o', array['Spot opted out']);
  perform pg_temp.night('b1', array['Spot v blocked']);
  perform pg_temp.night('b2', array['Spot blocked v']);
  perform pg_temp.night('v', array['Spot with v']);
  perform pg_temp.night('a3', array['Spot fresh'], p_ago => '2 hours');
  perform pg_temp.night('a3', array['Spot aged'], p_ago => '4 hours');
  -- An old night with a stop added an hour ago.
  perform pg_temp.night('a3', array['Spot late stop'], p_stops_ago => '1 hour');
  perform pg_temp.night('a3', array['Sam''s place']);
  perform pg_temp.night('a3', array['Spot other']);
  -- Three people, but one of them 40 days ago.
  perform pg_temp.night('a3', array['Spot old'], p_days => 40);
  -- a1 ended three nights here. Four people in all: it could be a1's home.
  perform pg_temp.night('a1', array['Spot last stop'], d) from generate_series(5, 7) as d;
  perform pg_temp.night('a' || i, array['Spot last stop']) from generate_series(2, 4) as i;
  -- The same, but twelve people know it.
  perform pg_temp.night('a1', array['Spot known'], d) from generate_series(5, 7) as d;
  perform pg_temp.night('a' || i, array['Spot known']) from generate_series(2, 12) as i;
  perform pg_temp.night('a' || i, array['Spot six']) from generate_series(1, 6) as i;
  -- Five people, and farther from 45, -30 than 'Spot aged', which has three.
  perform pg_temp.night('a' || i, array['Spot five']) from generate_series(1, 5) as i;
  -- Three friends on one night out, and three friends on two.
  perform pg_temp.pals(array['Spot pals'], 5);
  perform pg_temp.pals(array['Spot pals again'], 5);
  perform pg_temp.pals(array['Spot pals again'], 6);
  -- Logged at 1:30 AM under that day's date: the night before.
  perform pg_temp.night('a1', array['Spot after midnight'], p_days => 5, p_ago => now()
    - (((now() at time zone 'America/New_York')::date - 5 + time '01:30') at time zone 'America/New_York'));
end $$;

-- Routes. A route needs two dates, so every set but 'Pals', 'Own' and 'Late' has them: what
-- hides it is then the rule it is there for.
do $$
declare
  s      text;
  v_late uuid;
begin
  foreach s in array array['Two', 'Four', 'Twice', 'Twice', 'Priv', 'Acct', 'Opt', 'Blk', 'Blk2', 'New', 'Day'] loop
    perform pg_temp.night('a1', array[s || ' 1', s || ' 2', s || ' 3', s || ' 4'], 5);
    perform pg_temp.night('a2', array[s || ' 1', s || ' 2', s || ' 3', s || ' 4'], 6);
  end loop;
  perform pg_temp.night('a3', array['Four 1', 'Four 2', 'Four 3', 'Four 4']);
  perform pg_temp.night('a3', array['Priv 1', 'Priv 2', 'Priv 3', 'Priv 4'], p_visibility => 'private');
  perform pg_temp.night('q', array['Acct 1', 'Acct 2', 'Acct 3', 'Acct 4']);
  perform pg_temp.night('o', array['Opt 1', 'Opt 2', 'Opt 3', 'Opt 4']);
  perform pg_temp.night('b1', array['Blk 1', 'Blk 2', 'Blk 3', 'Blk 4']);
  perform pg_temp.night('b2', array['Blk2 1', 'Blk2 2', 'Blk2 3', 'Blk2 4']);
  perform pg_temp.night('a3', array['New 1', 'New 2', 'New 3', 'New 4'], p_ago => '20 hours');
  perform pg_temp.night('a3', array['Day 1', 'Day 2', 'Day 3', 'Day 4'], p_ago => '26 hours');
  perform pg_temp.night('a' || i, array['Tri 1', 'Tri 2', 'Tri 3'], 5 + i % 2) from generate_series(1, 3) as i;
  -- Three people did the route; two more went to its first stop.
  perform pg_temp.night('a' || i, array['Half 1', 'Half 2', 'Half 3'], 5 + i % 2) from generate_series(1, 3) as i;
  perform pg_temp.night('a' || i, array['Half 1']) from generate_series(4, 5) as i;
  perform pg_temp.night('a' || i, array['Five 1', 'Five 2', 'Five 3'], 5 + i % 2) from generate_series(1, 5) as i;
  perform pg_temp.night('a' || i, array['Ten 1', 'Ten 2'], 5 + i % 2) from generate_series(1, 10) as i;
  perform pg_temp.night('a' || i, array['Gap 1', 'My place', 'Gap 2'], 5 + i % 2) from generate_series(1, 5) as i;
  -- Three friends: one night out, the same three on two dates, and one night out that
  -- each of them logged on their own.
  perform pg_temp.pals(array['Pals 1', 'Pals 2', 'Pals 3', 'Pals 4'], 5);
  perform pg_temp.pals(array['Again 1', 'Again 2', 'Again 3', 'Again 4'], 5);
  perform pg_temp.pals(array['Again 1', 'Again 2', 'Again 3', 'Again 4'], 12);
  perform pg_temp.night('a' || i, array['Own 1', 'Own 2', 'Own 3', 'Own 4'], 5) from generate_series(1, 3) as i;
  -- One night out again: logged at 1:30 AM on the way home, and ranked by the other two later.
  v_late := pg_temp.night('a1', array['Late 1', 'Late 2', 'Late 3', 'Late 4'], 5, now()
    - (((now() at time zone 'America/New_York')::date - 5 + time '01:30') at time zone 'America/New_York'));
  perform pg_temp.night('a2', array['Late 1', 'Late 2', 'Late 3', 'Late 4'], 5, p_copy_of => v_late);
  perform pg_temp.night('a3', array['Late 1', 'Late 2', 'Late 3', 'Late 4'], 5, p_copy_of => v_late);
end $$;

-- Trends. a1 to a20 go out twice this week and twice the week before: exactly 20 people
-- and 40 nights on each side. Every night is at places of its own. People this week and
-- the week before: Club 6 / 2, Dinner 9 / 5, Coffee 4 / 0, Activity 10 / 9, Drinks 20 / 20.
-- Clubs are the only stops in Newtown.
do $$
declare
  r       record;
  v_spots text[];
begin
  for r in
    select i, k, (array[3, 4, 10, 11])[k] as days
    from generate_series(1, 20) as i cross join generate_series(1, 4) as k
  loop
    insert into pg_temp.spot (spot_name, lat, lng, category, area)
    select c.cat || ' ' || r.i || '-' || r.k, 50.00012 + r.i * 0.001, -30.00012 + r.k * 0.001, c.cat,
           case c.cat when 'Club' then 'Newtown, ZZ' else 'Oldtown, ZZ' end
    from unnest(array['Drinks', 'Club', 'Dinner', 'Coffee', 'Activity']) as c(cat);

    v_spots := array['Drinks'];
    if (r.k = 1 and r.i <= 6) or (r.k = 3 and r.i <= 2) then v_spots := v_spots || 'Club'::text; end if;
    if (r.k = 1 and r.i <= 9) or (r.k = 3 and r.i <= 5) then v_spots := v_spots || 'Dinner'::text; end if;
    if r.k = 1 and r.i <= 4 then v_spots := v_spots || 'Coffee'::text; end if;
    if (r.k = 1 and r.i <= 10) or (r.k = 3 and r.i <= 9) then v_spots := v_spots || 'Activity'::text; end if;
    perform pg_temp.night('a' || r.i, array(select c.cat || ' ' || r.i || '-' || r.k from unnest(v_spots) as c(cat)), r.days);
  end loop;
end $$;

-- Answers, one set per step. Whole rows are kept as jsonb, to see every column.
create temp table got (step text, pos bigint, r jsonb) on commit drop;

-- Calls an RPC as someone (null: signed in with no user id) and keeps the answer.
create function pg_temp.ask(p_step text, p_who text, p_call text) returns void
language plpgsql
as $f$
declare
  v_me   text := current_user;  -- switched back to this, not RESET ROLE
  v_rows jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_strip_nulls(jsonb_build_object(
    'sub', (select p.id from pg_temp.person p where p.who = p_who), 'role', 'authenticated'))::text, true);
  set local role authenticated;
  execute format('select coalesce(jsonb_agg(to_jsonb(f)), ''[]''::jsonb) from %s f', p_call) into v_rows;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  insert into pg_temp.got
  select p_step, e.pos, e.r from jsonb_array_elements(v_rows) with ordinality as e(r, pos);
end $f$;

create function pg_temp.shown(p_step text, p_spot text) returns boolean
language sql as $f$
  select exists (select 1 from pg_temp.got g where g.step = p_step and g.r ->> 'name' = p_spot);
$f$;

-- The strength of the cell a spot is in; null when the cell isn't there.
create function pg_temp.heat(p_step text, p_spot text) returns integer
language sql as $f$
  select (g.r ->> 'strength')::integer
  from pg_temp.spot sp
  cross join lateral lore_private.explore_cell(sp.lat, sp.lng) c
  join pg_temp.got g on g.step = p_step
   and (g.r ->> 'latitude')::double precision = c.cell_lat
   and (g.r ->> 'longitude')::double precision = c.cell_lng
  where sp.spot_name = p_spot;
$f$;

-- The routes that start at one of these stops, as 'Four 2>Four 3 3+', or 'none'.
create function pg_temp.routes(p_step text, p_set text) returns text
language sql as $f$
  select coalesce(string_agg(y.path || ' ' || y.bucket, ', ' order by y.pos), 'none')
  from (
    select g.pos, g.r ->> 'people_bucket' as bucket,
           (select string_agg(e.s ->> 'name', '>' order by e.o)
            from jsonb_array_elements(g.r -> 'stops') with ordinality as e(s, o)) as path
    from pg_temp.got g where g.step = p_step
  ) y
  where y.path like p_set || ' %';
$f$;

create function pg_temp.rows_in(p_step text) returns integer
language sql as $f$
  select count(*)::integer from pg_temp.got g where g.step = p_step;
$f$;

-- The calls -----------------------------------------------------------------------------
create temp table after_midnight (happened_at timestamptz) on commit drop;
do $$
declare
  v_flip uuid;
begin
  perform lore_private.refresh_explore();
  insert into after_midnight
  select v.happened_at from lore_private.explore_visits v where v.spot_name = 'Spot after midnight';

  -- Two places where each person wrote an area of their own.
  update lore_private.explore_visits v set spot_area = 'Area of ' || p.who
  from public.nights n join pg_temp.person p on p.id = n.user_id
  where n.id = v.night_id and v.spot_name in ('Spot aged', 'Four 3');

  perform pg_temp.ask('pop v', 'v', 'public.popular_spots(45, -30, 30)');
  perform pg_temp.ask('pop w', 'w', 'public.popular_spots(45, -30, 30)');
  perform pg_temp.ask('pop named', 'v', 'public.popular_spots(p_lat => 45, p_lng => -30, p_limit => 1)');
  perform pg_temp.ask('pop month', 'v', 'public.popular_spots(45, -30, 30, ''month'')');
  perform pg_temp.ask('pop nobody', null, 'public.popular_spots(45, -30, 30)');
  perform pg_temp.ask('pop bad place', 'v', 'public.popular_spots(''NaN'', -30, 30)');
  perform pg_temp.ask('pop far', 'v', 'public.popular_spots(46, -30, 30)');

  perform pg_temp.ask('heat v', 'v', 'public.heat_cells(45, -30, ''month'')');
  perform pg_temp.ask('heat w', 'w', 'public.heat_cells(45, -30, ''month'')');
  perform pg_temp.ask('heat limit', 'v', 'public.heat_cells(45, -30, ''month'', 10, 1)');
  perform pg_temp.ask('heat huge', 'v', 'public.heat_cells(46, -30, ''month'', 5000)');
  perform pg_temp.ask('heat nobody', null, 'public.heat_cells(45, -30, ''month'')');

  perform pg_temp.ask('routes v', 'v', 'public.hot_routes(47, -30, ''month'', 10, 30)');
  perform pg_temp.ask('routes w', 'w', 'public.hot_routes(47, -30, ''month'', 10, 30)');
  -- 'Four 2' is inside this circle and 'Four 1', which is never shown, is outside it.
  perform pg_temp.ask('routes edge', 'v', 'public.hot_routes(46.952, -29.982, ''month'', 0.5, 30)');
  perform pg_temp.ask('routes tonight', 'v', 'public.hot_routes(47, -30, ''tonight'', 10, 30)');
  perform pg_temp.ask('routes nobody', null, 'public.hot_routes(47, -30, ''month'', 10, 30)');

  perform pg_temp.ask('trends v', 'v', 'public.trend_lines(50, -30)');
  perform pg_temp.ask('trends nobody', null, 'public.trend_lines(50, -30)');

  -- Parameters can't lower a floor ...
  update public.algo_params set value = 0
  where key in ('popular_min_people', 'heat_min_people', 'heat_min_age_hours', 'heat_strength_2_people',
                'heat_strength_3_people', 'route_min_people', 'route_endpoint_min_people', 'route_delay_hours',
                'route_bucket_2_people', 'route_bucket_3_people', 'trend_min_people', 'trend_min_nights',
                'trend_item_min_people', 'trend_min_rise');
  perform pg_temp.ask('pop low', 'v', 'public.popular_spots(45, -30, 30)');
  perform pg_temp.ask('heat low', 'v', 'public.heat_cells(45, -30, ''month'')');
  perform pg_temp.ask('routes low', 'v', 'public.hot_routes(47, -30, ''month'', 10, 30)');
  perform pg_temp.ask('trends low', 'v', 'public.trend_lines(50, -30)');
  -- ... and with them still at 0: 19 people, then 20 people on 39 nights.
  update public.users set share_in_trends = false where id = (select p.id from pg_temp.person p where p.who = 'a20');
  perform pg_temp.ask('trends 19 people', 'v', 'public.trend_lines(50, -30)');
  update public.users set share_in_trends = true where id = (select p.id from pg_temp.person p where p.who = 'a20');
  select s.night_id into v_flip from public.stops s where s.name = 'Drinks 20-2';
  update public.nights set visibility = 'private' where id = v_flip;
  perform pg_temp.ask('trends 39 nights', 'v', 'public.trend_lines(50, -30)');
  update public.nights set visibility = 'public' where id = v_flip;

  -- They can raise one.
  update public.algo_params set value = 4 where key in ('popular_min_people', 'heat_min_people', 'route_min_people');
  update public.algo_params set value = 21 where key = 'trend_min_people';
  perform pg_temp.ask('pop high', 'v', 'public.popular_spots(45, -30, 30)');
  perform pg_temp.ask('heat high', 'v', 'public.heat_cells(45, -30, ''month'')');
  perform pg_temp.ask('routes high', 'v', 'public.hot_routes(47, -30, ''month'', 10, 30)');
  perform pg_temp.ask('trends high', 'v', 'public.trend_lines(50, -30)');
  update public.algo_params set value = 3 where key in ('popular_min_people', 'heat_min_people', 'route_min_people');

  -- A switch to private counts at once, with no refresh.
  select s.night_id into v_flip from public.stops s join public.nights n on n.id = s.night_id
  where s.name = 'Spot three' and n.user_id = (select p.id from pg_temp.person p where p.who = 'a3');
  update public.nights set visibility = 'private' where id = v_flip;
  perform pg_temp.ask('pop flipped', 'v', 'public.popular_spots(45, -30, 30)');
  perform pg_temp.ask('heat flipped', 'v', 'public.heat_cells(45, -30, ''month'')');
  update public.nights set visibility = 'public' where id = v_flip;

  -- The friend group rule: stricter at 3, still 2 when its rows are gone. At 1 it is off for routes;
  -- min_outings can't go under 2 (20261228201000_numbers_and_homes.sql).
  update public.algo_params set value = 1 where key in ('min_outings', 'route_min_dates');
  perform pg_temp.ask('pop pals 1', 'v', 'public.popular_spots(45, -30, 30)');
  perform pg_temp.ask('heat pals 1', 'v', 'public.heat_cells(45, -30, ''month'')');
  perform pg_temp.ask('routes pals 1', 'v', 'public.hot_routes(47, -30, ''month'', 10, 30)');
  update public.algo_params set value = 3 where key in ('min_outings', 'route_min_dates');
  perform pg_temp.ask('pop pals 3', 'v', 'public.popular_spots(45, -30, 30)');
  perform pg_temp.ask('heat pals 3', 'v', 'public.heat_cells(45, -30, ''month'')');
  perform pg_temp.ask('routes pals 3', 'v', 'public.hot_routes(47, -30, ''month'', 10, 30)');
  delete from public.algo_params where key in ('min_outings', 'route_min_dates');
  perform pg_temp.ask('pop pals gone', 'v', 'public.popular_spots(45, -30, 30)');
  perform pg_temp.ask('heat pals gone', 'v', 'public.heat_cells(45, -30, ''month'')');
  perform pg_temp.ask('routes pals gone', 'v', 'public.hot_routes(47, -30, ''month'', 10, 30)');
  insert into public.algo_params (key, value) values ('min_outings', 2), ('route_min_dates', 2);

  -- Ages are cut at the whole hour: a second short of 3 (24) hours before it, then on it.
  update lore_private.explore_visits set settled_at = date_trunc('hour', now(), 'UTC') - interval '3 hours' + interval '1 second'
  where spot_name = 'Spot aged';
  update lore_private.explore_routes set settled_at = date_trunc('hour', now(), 'UTC') - interval '24 hours' + interval '1 second'
  where night_id in (select v.night_id from lore_private.explore_visits v where v.spot_name = 'Day 1');
  perform pg_temp.ask('pop hour early', 'v', 'public.popular_spots(45, -30, 30)');
  perform pg_temp.ask('routes hour early', 'v', 'public.hot_routes(47, -30, ''month'', 10, 30)');
  update lore_private.explore_visits set settled_at = date_trunc('hour', now(), 'UTC') - interval '3 hours'
  where spot_name = 'Spot aged';
  update lore_private.explore_routes set settled_at = date_trunc('hour', now(), 'UTC') - interval '24 hours'
  where night_id in (select v.night_id from lore_private.explore_visits v where v.spot_name = 'Day 1');
  perform pg_temp.ask('pop hour', 'v', 'public.popular_spots(45, -30, 30)');
  perform pg_temp.ask('routes hour', 'v', 'public.hot_routes(47, -30, ''month'', 10, 30)');

  -- A deleted night counts no more at once, with its stored rows still there.
  select n.id into v_flip from public.nights n join public.stops s on s.night_id = n.id
  where s.name = 'Spot aged' and n.user_id = (select p.id from pg_temp.person p where p.who = 'a3');
  delete from public.nights where id = v_flip;
  perform pg_temp.ask('pop deleted', 'v', 'public.popular_spots(45, -30, 30)');

  -- A third person at a club the week before.
  update public.algo_params set value = 20 where key = 'trend_min_people';
  update lore_private.explore_visits set spot_category = 'Club', spot_area = 'Newtown, ZZ' where spot_name = 'Drinks 3-3';
  perform pg_temp.ask('trends three before', 'v', 'public.trend_lines(50, -30)');
  update lore_private.explore_visits set spot_category = 'Drinks', spot_area = 'Oldtown, ZZ' where spot_name = 'Drinks 3-3';

  -- The job last ran 48 hours ago, then 47.
  update lore_private.explore_visits set refreshed_at = now() - interval '48 hours';
  update lore_private.explore_routes set refreshed_at = now() - interval '48 hours';
  perform pg_temp.ask('stale', 'v', 'public.popular_spots(45, -30, 30)');
  perform pg_temp.ask('stale', 'v', 'public.heat_cells(45, -30, ''month'')');
  perform pg_temp.ask('stale', 'v', 'public.hot_routes(47, -30, ''month'', 10, 30)');
  perform pg_temp.ask('stale', 'v', 'public.trend_lines(50, -30)');
  update lore_private.explore_visits set refreshed_at = now() - interval '47 hours';
  update lore_private.explore_routes set refreshed_at = now() - interval '47 hours';
  perform pg_temp.ask('pop not stale', 'v', 'public.popular_spots(45, -30, 30)');
  perform pg_temp.ask('heat not stale', 'v', 'public.heat_cells(45, -30, ''month'')');
  perform pg_temp.ask('routes not stale', 'v', 'public.hot_routes(47, -30, ''month'', 10, 30)');
  perform pg_temp.ask('trends not stale', 'v', 'public.trend_lines(50, -30)');
end $$;

-- Windows. The stored times are moved to just inside and just outside each window, so
-- the answer doesn't depend on the day these tests run. A route needs two dates, so on the
-- weekend a2's runs go a day later than the rest. Tonight has one date, so there the rule
-- is off: what hides the routes is that it's tonight.
do $$
declare
  w       text;
  v_a2    uuid := (select p.id from pg_temp.person p where p.who = 'a2');
  v_later interval;
begin
  foreach w in array array['tonight', 'weekend'] loop
    update public.algo_params set value = case when w = 'tonight' then 1 else 2 end where key = 'route_min_dates';
    v_later := case when w = 'tonight' then interval '0' else interval '1 day' end;

    update lore_private.explore_visits set happened_at = (select x.starts_at from lore_private.explore_window(w) x);
    update lore_private.explore_routes r set starts_at = x.starts_at, ends_at = x.starts_at
    from lore_private.explore_window(w) x;
    update lore_private.explore_routes r set starts_at = r.starts_at + v_later, ends_at = r.ends_at + v_later
    from public.nights n where n.id = r.night_id and n.user_id = v_a2;
    perform pg_temp.ask('heat in ' || w, 'v', format('public.heat_cells(45, -30, %L)', w));
    perform pg_temp.ask('pop in ' || w, 'v', format('public.popular_spots(45, -30, 30, %L)', w));
    perform pg_temp.ask('routes in ' || w, 'v', format('public.hot_routes(47, -30, %L, 10, 30)', w));

    update lore_private.explore_visits
    set happened_at = (select x.starts_at from lore_private.explore_window(w) x) - interval '1 minute';
    update lore_private.explore_routes r set starts_at = x.starts_at - interval '1 minute', ends_at = x.starts_at
    from lore_private.explore_window(w) x;
    update lore_private.explore_routes r set starts_at = r.starts_at + v_later, ends_at = r.ends_at + v_later
    from public.nights n where n.id = r.night_id and n.user_id = v_a2;
    perform pg_temp.ask('before ' || w, 'v', format('public.heat_cells(45, -30, %L)', w));
    perform pg_temp.ask('before ' || w, 'v', format('public.popular_spots(45, -30, 30, %L)', w));
    perform pg_temp.ask('before ' || w, 'v', format('public.hot_routes(47, -30, %L, 10, 30)', w));
  end loop;
end $$;

-- What each role is refused. Run in a block so the error is caught, not fatal.
create temp table refused (who text, what text, yes boolean) on commit drop;
do $$
declare
  v_me  text := current_user;
  c     text[];
  v_yes boolean;
begin
  foreach c slice 1 in array array[
    ['anon', 'public.popular_spots(45, -30)'],
    ['anon', 'public.heat_cells(45, -30, ''month'')'],
    ['anon', 'public.hot_routes(47, -30, ''month'')'],
    ['anon', 'public.trend_lines(50, -30)'],
    ['authenticated', 'lore_private.explore_visits'],
    ['authenticated', 'lore_private.explore_routes'],
    ['authenticated', 'lore_private.explore_people(null)'],
    ['authenticated', 'lore_private.refresh_explore()']
  ] loop
    v_yes := false;
    begin
      execute format('set local role %I', c[1]);
      execute 'select 1 from ' || c[2] || ' limit 1';
    exception when insufficient_privilege then
      v_yes := true;
    end;
    execute format('set local role %I', v_me);
    insert into refused values (c[1], c[2], v_yes);
  end loop;
end $$;


-- 0. Grants, columns and the job (16) ---------------------------------------------------------------
select ok(r.yes, '0: ' || r.who || ' is refused ' || r.what) from refused r order by r.who, r.what;
select is((select count(*)::integer from pg_proc p
           where p.pronamespace = 'public'::regnamespace
             and p.proname in ('popular_spots', 'heat_cells', 'hot_routes', 'trend_lines')
             and p.prosecdef and has_function_privilege('authenticated', p.oid, 'EXECUTE')
             and exists (select 1 from unnest(p.proconfig) as c(setting)
                         where c.setting in ('search_path=""', 'search_path='))), 4,
          '0: one of each, SECURITY DEFINER, empty search_path, for authenticated');
select is((select p.proargnames from pg_proc p where p.proname = 'popular_spots' and p.pronamespace = 'public'::regnamespace),
          array['p_lat', 'p_lng', 'p_limit', 'p_window', 'name', 'area', 'category', 'latitude', 'longitude'],
          '0: popular_spots returns the place only, no count');
select is((select p.proargnames from pg_proc p where p.proname = 'heat_cells' and p.pronamespace = 'public'::regnamespace),
          array['p_lat', 'p_lng', 'p_window', 'p_radius_km', 'p_limit', 'latitude', 'longitude', 'strength'],
          '0: heat_cells returns a centre and a strength, no count');
select is((select p.proargnames from pg_proc p where p.proname = 'hot_routes' and p.pronamespace = 'public'::regnamespace),
          array['p_lat', 'p_lng', 'p_window', 'p_radius_km', 'p_limit', 'stops', 'people_bucket'],
          '0: hot_routes returns stops and a bucket, no count');
select is((select p.proargnames from pg_proc p where p.proname = 'trend_lines' and p.pronamespace = 'public'::regnamespace),
          array['p_lat', 'p_lng', 'p_limit', 'period', 'kind', 'label', 'direction', 'strength'],
          '0: trend_lines returns words and a strength, no count');
select is((select count(*)::integer from pg_class c
           where c.oid in ('lore_private.explore_visits'::regclass, 'lore_private.explore_routes'::regclass)
             and c.relrowsecurity and not exists (select 1 from pg_policy p where p.polrelid = c.oid)), 2,
          '0: both tables have RLS on and no policy');
select is((select count(*)::integer from pg_constraint c where c.contype = 'f'
           and c.conrelid in ('lore_private.explore_visits'::regclass, 'lore_private.explore_routes'::regclass)), 0,
          '0: neither table has a foreign key, so the job locks no nights');
select ok((select p.prosrc like '%''set statement_timeout = ''''10min''''; select lore_private.refresh_explore()''%'
           from pg_proc p where p.oid = 'lore_private.schedule_explore_refresh()'::regprocedure),
          '0: the pg_cron command sets its own time limit');

-- 1. Nothing about people (3) ------------------------------------------------------------------
select is((select count(*)::integer from got g join person p on g.r::text like '%' || p.id || '%'), 0,
          '1: no user id appears in any answer');
select is((select count(*)::integer from got g
           join public.nights n on n.title = 'Explore test night' and g.r::text like '%' || n.id || '%'), 0,
          '1: no night id appears in any answer');
select is((select count(*)::integer from got g
           where g.r::text like '%test_explore_%' or g.r::text like '%Explore test night%'), 0,
          '1: no username or night title appears in any answer');

-- 2. popular_spots (28) ----------------------------------------------------------------------------
select ok(not pg_temp.shown('pop v', 'Spot two'), '2: two people: nothing');
select ok(pg_temp.shown('pop v', 'Spot three'), '2: three people: a row');
select ok(not pg_temp.shown('pop v', 'Spot repeat'), '2: four logs by two people: nothing');
select ok(not pg_temp.shown('pop v', 'Spot private night'), '2: a private night doesn''t count');
select ok(not pg_temp.shown('pop v', 'Spot private account'), '2: a private account doesn''t count, even for a follower');
select ok(not pg_temp.shown('pop v', 'Spot opted out'), '2: share_in_trends off doesn''t count');
select ok(not pg_temp.shown('pop v', 'Spot v blocked'), '2: someone the caller blocked doesn''t count');
select ok(not pg_temp.shown('pop v', 'Spot blocked v'), '2: someone who blocked the caller doesn''t count');
select ok(pg_temp.shown('pop w', 'Spot v blocked') and pg_temp.shown('pop w', 'Spot blocked v'),
          '2: both still count for a caller with no blocks');
select ok(not pg_temp.shown('pop v', 'Spot with v') and pg_temp.shown('pop w', 'Spot with v'),
          '2: the caller is never one of the three');
select ok(not pg_temp.shown('pop v', 'Spot fresh'), '2: a night logged 2 hours ago doesn''t count');
select ok(pg_temp.shown('pop v', 'Spot aged'), '2: a night logged 4 hours ago does');
select ok(not pg_temp.shown('pop v', 'Spot late stop'), '2: an old night with a stop added an hour ago doesn''t');
select ok(not pg_temp.shown('pop v', 'Sam''s place'), '2: a place named like a home is left out');
select ok(not pg_temp.shown('pop v', 'Spot other'), '2: category Other is left out');
select ok(not pg_temp.shown('pop v', 'Spot last stop'), '2: someone''s repeated last stop is left out for everyone');
select ok(pg_temp.shown('pop v', 'Spot known'), '2: ... unless ten people have logged it');
select is((select g.r from got g where g.step = 'pop v' and g.r ->> 'name' = 'Spot three'),
          jsonb_build_object('name', 'Spot three', 'area', 'Testville, ZZ', 'category', 'Drinks',
                             'latitude', 44.98, 'longitude', -30.06),
          '2: the place, with coordinates to 3 decimals');
select is((select g.r ->> 'name' from got g where g.step = 'pop named' and g.pos = 1), 'Spot known',
          '2: the old three-argument call works, busiest bucket first');
select is((select array_agg(g.r ->> 'name' order by g.pos) from got g
           where g.step = 'pop v' and g.r ->> 'name' in ('Spot five', 'Spot aged', 'Spot six', 'Spot known')),
          array['Spot known', 'Spot six', 'Spot aged', 'Spot five'],
          '2: inside a bucket the nearest is first, even with fewer people');
select ok(not pg_temp.shown('pop v', 'Spot pals') and pg_temp.shown('pop v', 'Spot pals again'),
          '2: three friends on one night out: nothing; the same three on two: a row');
select is((select g.r -> 'area' from got g where g.step = 'pop v' and g.r ->> 'name' = 'Spot aged'), 'null'::jsonb,
          '2: an area only one person wrote isn''t shown');
select ok(not pg_temp.shown('pop hour early', 'Spot aged') and pg_temp.shown('pop hour', 'Spot aged'),
          '2: the 3 hours are cut at the whole hour');
select ok(not pg_temp.shown('pop deleted', 'Spot aged'), '2: a deleted night stops counting at once');
select ok(pg_temp.shown('pop v', 'Spot old') and not pg_temp.shown('pop month', 'Spot old')
          and pg_temp.shown('pop month', 'Spot three'), '2: month leaves out a night from 40 days ago; no window keeps it');
select is(pg_temp.rows_in('pop nobody') + pg_temp.rows_in('pop bad place') + pg_temp.rows_in('pop far'), 0,
          '2: nothing without a user id, for NaN, or 111 km away');
select ok(not pg_temp.shown('pop low', 'Spot two') and not pg_temp.shown('pop low', 'Spot fresh')
          and pg_temp.shown('pop low', 'Spot three'), '2: algo_params can''t lower the 3 people or the 3 hours');
select ok(not pg_temp.shown('pop high', 'Spot three') and not pg_temp.shown('pop flipped', 'Spot three'),
          '2: algo_params can raise it; a night switched to private stops counting at once');

-- 3. heat_cells (18) -----------------------------------------------------------------------------------
select is(pg_temp.heat('heat v', 'Spot two'), null, '3: two people: no cell');
select is(pg_temp.heat('heat v', 'Spot three'), 1, '3: three people: strength 1');
select is(pg_temp.heat('heat v', 'Spot six'), 2, '3: six people: strength 2');
select is(pg_temp.heat('heat v', 'Spot known'), 3, '3: twelve people: strength 3');
select is(pg_temp.heat('heat v', 'Spot repeat'), null, '3: four logs by two people: no cell');
select is(pg_temp.heat('heat v', 'Spot private night'), null, '3: a private night doesn''t count');
select is(pg_temp.heat('heat v', 'Spot private account'), null, '3: a private account doesn''t count');
select is(pg_temp.heat('heat v', 'Spot opted out'), null, '3: share_in_trends off doesn''t count');
select ok(pg_temp.heat('heat v', 'Spot v blocked') is null and pg_temp.heat('heat v', 'Spot blocked v') is null
          and pg_temp.heat('heat w', 'Spot v blocked') = 1 and pg_temp.heat('heat w', 'Spot blocked v') = 1,
          '3: blocks either way don''t count, for the two people in them only');
select ok(pg_temp.heat('heat v', 'Spot fresh') is null and pg_temp.heat('heat v', 'Spot aged') = 1,
          '3: 2 hours old doesn''t count, 4 hours old does');
select ok(pg_temp.heat('heat v', 'Sam''s place') is null and pg_temp.heat('heat v', 'Spot other') is null
          and pg_temp.heat('heat v', 'Spot last stop') is null, '3: possible homes are left out');
select is((select count(*)::integer from got g where g.step = 'heat v'
           and ((g.r ->> 'latitude')::numeric <> round((g.r ->> 'latitude')::numeric, 3)
                or (g.r ->> 'longitude')::numeric <> round((g.r ->> 'longitude')::numeric, 3))), 0,
          '3: centres have 3 decimals');
select is((select g.r ->> 'strength' from got g where g.step = 'heat limit'), '3', '3: p_limit keeps the strongest');
select is(pg_temp.rows_in('heat huge') + pg_temp.rows_in('heat nobody'), 0,
          '3: the radius stops at 25 km; nothing without a user id');
select ok(pg_temp.heat('heat low', 'Spot two') is null and pg_temp.heat('heat low', 'Spot fresh') is null
          and pg_temp.heat('heat low', 'Spot three') = 1, '3: algo_params can''t lower the floors or the strength cuts');
select is(pg_temp.heat('heat high', 'Spot three'), null, '3: algo_params can raise the 3');
select is(pg_temp.heat('heat flipped', 'Spot three'), null, '3: a night switched to private stops counting at once');
select ok(pg_temp.heat('heat v', 'Spot pals') is null and pg_temp.heat('heat v', 'Spot pals again') = 1,
          '3: three friends on one night out: no cell; the same three on two: strength 1');

-- 4. hot_routes (22) --------------------------------------------------------------------------------------
select is(pg_temp.routes('routes v', 'Two'), 'none', '4: two people: nothing');
select is(pg_temp.routes('routes v', 'Four'), 'Four 2>Four 3 3+',
          '4: three people, four stops: shown without the first and last stop');
select is(pg_temp.routes('routes v', 'Tri'), 'none', '4: three people, three stops: one stop is left, so nothing');
select is(pg_temp.routes('routes v', 'Half'), 'Half 1>Half 2 3+', '4: an end stop five people went to is kept');
select is(pg_temp.routes('routes v', 'Five'), 'Five 1>Five 2>Five 3 3+',
          '4: five people: the whole route, and not its pieces');
select is(pg_temp.routes('routes v', 'Ten'), 'Ten 1>Ten 2 10+', '4: ten people: 10+');
select is(pg_temp.routes('routes v', 'Twice'), 'none', '4: four nights by two people: nothing');
select is(pg_temp.routes('routes v', 'Gap'), 'none', '4: a route never jumps over a stop that was left out');
select is(pg_temp.routes('routes v', 'Priv') || pg_temp.routes('routes v', 'Acct') || pg_temp.routes('routes v', 'Opt'),
          'nonenonenone', '4: private nights, private accounts and share_in_trends off don''t count');
select is(pg_temp.routes('routes v', 'Blk') || pg_temp.routes('routes v', 'Blk2'), 'nonenone',
          '4: blocks either way don''t count');
select is(pg_temp.routes('routes w', 'Blk') || ' ' || pg_temp.routes('routes w', 'Blk2'),
          'Blk 2>Blk 3 3+ Blk2 2>Blk2 3 3+', '4: ... but do for a caller with no blocks');
select is(pg_temp.routes('routes v', 'New') || ' ' || pg_temp.routes('routes v', 'Day'), 'none Day 2>Day 3 3+',
          '4: 20 hours old doesn''t count, 26 hours old does');
select is(pg_temp.rows_in('routes tonight') + pg_temp.rows_in('routes in tonight') + pg_temp.rows_in('routes nobody'), 0,
          '4: nothing for tonight, even with routes in it; nothing without a user id');
select is((select string_agg(distinct k.key, ',' order by k.key)
           from got g cross join lateral jsonb_array_elements(g.r -> 'stops') as e(s)
           cross join lateral jsonb_object_keys(e.s) as k(key) where g.step = 'routes v'),
          'area,category,latitude,longitude,name', '4: a stop is the place only');
select is(pg_temp.routes('routes low', 'Two') || ' ' || pg_temp.routes('routes low', 'Four') || ' '
          || pg_temp.routes('routes low', 'New') || ' ' || pg_temp.routes('routes low', 'Ten'),
          'none Four 2>Four 3 3+ none Ten 1>Ten 2 10+', '4: algo_params can''t lower the people, the ends, the delay or the buckets');
select is(pg_temp.routes('routes high', 'Four'), 'none', '4: algo_params can raise the 3');
select is(pg_temp.routes('routes edge', 'Four'), 'Four 2>Four 3 3+',
          '4: the circle is measured from the first stop shown, so it can''t locate a hidden one');
select is(pg_temp.routes('routes v', 'Pals') || ' ' || pg_temp.routes('routes v', 'Own'), 'none none',
          '4: three friends on one date: nothing, as copies or each with a night of their own');
select is(pg_temp.routes('routes v', 'Late'), 'none',
          '4: a night logged at 1:30 AM and its copies from later on are one date');
select is(pg_temp.routes('routes v', 'Again'), 'Again 2>Again 3 3+', '4: the same three on two dates: a route');
select is((select jsonb_agg(e.s -> 'area' order by e.o)
           from got g cross join lateral jsonb_array_elements(g.r -> 'stops') with ordinality as e(s, o)
           where g.step = 'routes v' and g.r -> 'stops' -> 0 ->> 'name' = 'Four 2'),
          '["Testville, ZZ", null]'::jsonb, '4: an area only one person wrote isn''t shown');
select is(pg_temp.routes('routes hour early', 'Day') || ' ' || pg_temp.routes('routes hour', 'Day'), 'none Day 2>Day 3 3+',
          '4: the 24 hours are cut at the whole hour');

-- 5. trend_lines (7) ------------------------------------------------------------------------------------------
select is((select jsonb_agg(g.r order by g.pos) from got g where g.step = 'trends v'),
          '[{"period": "week", "kind": "area", "label": "Newtown, ZZ", "direction": "new", "strength": 3},
            {"period": "week", "kind": "category", "label": "Club", "direction": "new", "strength": 3},
            {"period": "week", "kind": "category", "label": "Dinner", "direction": "up", "strength": 2}]'::jsonb,
          '5: 20 people and 40 nights in both weeks: what rose, and not Coffee (4 people), Activity (up 11%) or the month');
select is((select jsonb_agg(g.r order by g.pos) from got g where g.step = 'trends low'),
          (select jsonb_agg(g.r order by g.pos) from got g where g.step = 'trends v'),
          '5: algo_params can''t lower the people behind a line or the rise');
select is(pg_temp.rows_in('trends 19 people'), 0, '5: 19 people: nothing, though algo_params says 0');
select is(pg_temp.rows_in('trends 39 nights'), 0, '5: 39 nights: nothing, though algo_params says 0');
select is(pg_temp.rows_in('trends high'), 0, '5: algo_params can raise the 20');
select is(pg_temp.rows_in('trends nobody'), 0, '5: nothing without a user id');
select is((select string_agg((g.r ->> 'label') || ' ' || (g.r ->> 'direction'), ', ' order by g.pos)
           from got g where g.step = 'trends three before'),
          'Newtown, ZZ up, Club up, Dinner up', '5: new with two people the week before (above), up with three');

-- 6. Windows, times, homes, the friend group rule and a dead job (16) -------------------------------------------------
select ok(pg_temp.heat('heat in tonight', 'Spot three') = 1 and pg_temp.shown('pop in tonight', 'Spot three'),
          '6: heat and popular spots answer for tonight');
select ok(pg_temp.heat('heat in weekend', 'Spot three') = 1 and pg_temp.shown('pop in weekend', 'Spot three')
          and pg_temp.routes('routes in weekend', 'Four') = 'Four 2>Four 3 3+', '6: all three answer for the weekend');
select is(pg_temp.rows_in('before tonight') + pg_temp.rows_in('before weekend'), 0,
          '6: a minute before the window starts is outside it');
select is((select tstzrange(x.starts_at, x.ends_at) from lore_private.explore_window('tonight', '2026-12-13 02:00-05') x),
          tstzrange('2026-12-12 17:00-05', '2026-12-13 07:00-05'), '6: at 2 AM, tonight is still the evening before');
select is((select tstzrange(x.starts_at, x.ends_at) from lore_private.explore_window('tonight', '2026-12-13 07:00-05') x),
          tstzrange('2026-12-13 17:00-05', '2026-12-14 07:00-05'), '6: from 7 AM it is the coming evening');
select is((select tstzrange(x.starts_at, x.ends_at) from lore_private.explore_window('weekend', '2026-12-18 17:59-05') x),
          tstzrange('2026-12-11 18:00-05', '2026-12-14 06:00-05'), '6: until Friday 6 PM, the weekend is the last one');
select is((select tstzrange(x.starts_at, x.ends_at) from lore_private.explore_window('weekend', '2026-12-21 01:00-05') x),
          tstzrange('2026-12-18 18:00-05', '2026-12-21 06:00-05'), '6: early Monday is still the weekend');
select is((select tstzrange(x.starts_at, x.ends_at) from lore_private.explore_window('month', '2026-12-31 12:00-05') x),
          tstzrange('2026-12-01 00:00-05', '2026-12-31 12:00-05'), '6: month is the last 30 days, from midnight');
select throws_ok($$select * from lore_private.explore_window('now')$$, '22023', null, '6: any other window is an error');
select is((select t.happened_at from after_midnight t),
          ((now() at time zone 'America/New_York')::date - 6 + time '20:30') at time zone 'America/New_York',
          '6: a night logged at 1:30 AM under that day''s date is the night before');
select is((select string_agg(x.nm, ', ' order by x.ord)
           from unnest(array['Home', 'my  apartment', 'Sam’s Place', 'Kemi''s rooftop', 'House party', '123 Main St',
                             '45-10 21st Street, Apt 3', 'House of Yes', '230 Fifth', 'Pete''s Candy Store',
                             'The Rooftop at Pier 17', '169 Bar', null]) with ordinality as x(nm, ord)
           where not lore_private.explore_homelike(x.nm)),
          'House of Yes, 230 Fifth, Pete''s Candy Store, The Rooftop at Pier 17, 169 Bar',
          '6: home-like names');
select ok(not pg_temp.shown('pop pals 1', 'Spot pals') and pg_temp.shown('pop pals 1', 'Spot pals again')
          and pg_temp.heat('heat pals 1', 'Spot pals') is null and pg_temp.heat('heat pals 1', 'Spot pals again') = 1
          and pg_temp.routes('routes pals 1', 'Pals') = 'Pals 2>Pals 3 3+'
          and pg_temp.routes('routes pals 1', 'Own') = 'Own 2>Own 3 3+',
          '6: route_min_dates at 1 turns the rule off for routes; min_outings at 1 is still 2');
select ok(not pg_temp.shown('pop pals 3', 'Spot pals again') and pg_temp.heat('heat pals 3', 'Spot pals again') is null
          and pg_temp.routes('routes pals 3', 'Again') = 'none' and pg_temp.shown('pop pals 3', 'Spot three'),
          '6: ... and at 3 make it stricter');
select ok(not pg_temp.shown('pop pals gone', 'Spot pals') and pg_temp.shown('pop pals gone', 'Spot pals again')
          and pg_temp.heat('heat pals gone', 'Spot pals') is null and pg_temp.heat('heat pals gone', 'Spot pals again') = 1
          and pg_temp.routes('routes pals gone', 'Pals') = 'none'
          and pg_temp.routes('routes pals gone', 'Again') = 'Again 2>Again 3 3+',
          '6: ... and without their rows it is still 2');
select is(pg_temp.rows_in('stale'), 0, '6: all four are empty once the job hasn''t run for 48 hours');
select ok(pg_temp.rows_in('pop not stale') > 0 and pg_temp.rows_in('heat not stale') > 0
          and pg_temp.rows_in('routes not stale') > 0 and pg_temp.rows_in('trends not stale') = 3,
          '6: ... and all four still answer at 47');

select * from finish();

rollback;
