-- supabase/tests/share_in_trends_opt_out.sql
--
-- pgTAP tests for supabase/migrations/20261215190000_share_in_trends_opt_out.sql: a signed-in
-- person can turn their own users.share_in_trends off and on, can't change anyone else's, and
-- an opted-out person's nights drop out of the Explore trend RPCs from
-- 20261214045056_explore_v2_data.sql (popular_spots, heat_cells, hot_routes, trend_lines) at
-- once, with no refresh.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/share_in_trends_opt_out.sql
-- One transaction: everything it makes goes at ROLLBACK.
--
-- People
--   v          the caller of the Explore RPCs
--   m          turns share_in_trends off, then on again
--   x          someone else: m tries to change x's row
--   t1 to t19  public accounts
-- Every spot is in the middle of the South Atlantic, so other data in the database can't change
-- an answer: popular spots and heat at 40 S, routes at 38 S, trends at 36 S.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';
set local client_min_messages = warning;

select plan(25);

-- Fixture -------------------------------------------------------------------------------
create temp table person (who text primary key, id uuid) on commit drop;
insert into person
select x.who, ('00000000-0000-4000-a000-0000000007' || lpad(to_hex(x.n), 2, '0'))::uuid
from (values ('v', 1), ('m', 2), ('x', 3)) as x(who, n)
union all
select 't' || i, ('00000000-0000-4000-a000-0000000007' || lpad(to_hex(16 + i), 2, '0'))::uuid
from generate_series(1, 19) as i;

-- users_require_invite refuses a public.users row without an invites row for it.
insert into auth.users (id, email)
select p.id, 'optout-' || p.who || '@test.local' from person p;
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, p.id, 'OPTOUT-TEST' from person p
where not exists (select 1 from public.invites i where i.invitee_id = p.id);
insert into public.users (id, username, display_name)
select p.id, 'test_optout_' || p.who, 'Opt-out ' || p.who from person p
on conflict (id) do nothing;

create temp table spot (
  spot_name text primary key, lat double precision, lng double precision,
  category text not null default 'Drinks', area text default 'Testville, ZZ'
) on commit drop;

-- Popular spots and heat: one place.
insert into spot (spot_name, lat, lng) values ('Opt spot', -40.00012, -20.00012);
-- Routes: 'Opt 1' to 'Opt 4', about 500 m apart.
insert into spot (spot_name, lat, lng)
select 'Opt ' || j, -38.00012, -20.00012 + j * 0.006 from generate_series(1, 4) as j;

-- A night at these spots, in order, 8:30 PM on. Returns the night's id.
create function pg_temp.night(p_who text, p_spots text[], p_days integer default 5)
returns uuid
language plpgsql
as $f$
declare
  v_id uuid := gen_random_uuid();
begin
  insert into public.nights (id, user_id, title, person, date, visibility, created_at)
  values (v_id, (select p.id from pg_temp.person p where p.who = p_who), 'Opt-out test night', '',
          to_char((now() at time zone 'America/New_York')::date - p_days, 'YYYY-MM-DD'),
          'public', now() - interval '3 days');
  insert into public.stops (id, night_id, name, category, area, highlight, sort_order, time_minutes,
                            latitude, longitude, created_at)
  select gen_random_uuid(), v_id, sp.spot_name, sp.category, sp.area, false, x.i::integer - 1,
         1200 + 30 * x.i::integer, sp.lat, sp.lng, now() - interval '3 days'
  from unnest(p_spots) with ordinality as x(nm, i)
  join pg_temp.spot sp on sp.spot_name = x.nm;
  return v_id;
end $f$;

do $$
begin
  -- Popular spots and heat: t1, t2 and m, three outings. Exactly the 3 people needed.
  perform pg_temp.night(w, array['Opt spot']) from unnest(array['t1', 't2', 'm']) as w;
  -- Routes: t1, t2 and m, on two dates. Exactly the 3 people needed.
  perform pg_temp.night('t1', array['Opt 1', 'Opt 2', 'Opt 3', 'Opt 4'], 5);
  perform pg_temp.night('t2', array['Opt 1', 'Opt 2', 'Opt 3', 'Opt 4'], 6);
  perform pg_temp.night('m',  array['Opt 1', 'Opt 2', 'Opt 3', 'Opt 4'], 5);
end $$;

-- Trends: t1 to t19 and m go out twice this week and twice the week before: exactly 20 people
-- and 40 nights on each side. Each night is at a place of its own. t1 to t5 also went to a club
-- this week, in Newtown, and nobody did the week before: a "new" line.
do $$
declare
  r       record;
  v_spots text[];
begin
  for r in
    select w.who, w.n, k, (array[3, 4, 10, 11])[k] as days
    from (select 't' || i as who, i as n from generate_series(1, 19) as i
          union all select 'm', 20) w
    cross join generate_series(1, 4) as k
  loop
    insert into pg_temp.spot (spot_name, lat, lng, category, area)
    values ('Trend drinks ' || r.who || '-' || r.k, -36.00012 + r.n * 0.001, -20.00012 + r.k * 0.001,
            'Drinks', 'Oldtown, ZZ'),
           ('Trend club ' || r.who || '-' || r.k, -36.00012 + r.n * 0.001, -19.99012 + r.k * 0.001,
            'Club', 'Newtown, ZZ');
    v_spots := array['Trend drinks ' || r.who || '-' || r.k];
    if r.k = 1 and r.n <= 5 then
      v_spots := v_spots || ('Trend club ' || r.who || '-' || r.k);
    end if;
    perform pg_temp.night(r.who, v_spots, r.days);
  end loop;
end $$;

-- Runs one statement as someone signed in. Returns the number of rows it touched, or
-- 'error <sqlstate>'. The role and the claims are undone with the block on an error.
create function pg_temp.as_user(p_who text, p_sql text) returns text
language plpgsql
as $f$
declare
  v_me text := current_user;  -- switched back to this, not RESET ROLE
  v_n  bigint;
begin
  begin
    perform set_config('request.jwt.claims', jsonb_build_object(
      'sub', (select p.id from pg_temp.person p where p.who = p_who), 'role', 'authenticated')::text, true);
    set local role authenticated;
    execute p_sql;
    get diagnostics v_n = row_count;
    execute format('set local role %I', v_me);
    perform set_config('request.jwt.claims', '', true);
    return v_n::text;
  exception when others then
    return 'error ' || sqlstate;
  end;
end $f$;

create function pg_temp.id_of(p_who text) returns uuid
language sql as $f$ select p.id from pg_temp.person p where p.who = p_who $f$;

create function pg_temp.sharing(p_who text) returns boolean
language sql as $f$ select u.share_in_trends from public.users u where u.id = pg_temp.id_of(p_who) $f$;

-- Explore answers, one set per step, as in explore_v2.sql.
create temp table got (step text, pos bigint, r jsonb) on commit drop;

create function pg_temp.ask(p_step text, p_who text, p_call text) returns void
language plpgsql
as $f$
declare
  v_me   text := current_user;
  v_rows jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object(
    'sub', pg_temp.id_of(p_who), 'role', 'authenticated')::text, true);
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

-- The routes that start at one of these stops, as 'Opt 2>Opt 3 3+', or 'none'.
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
language sql as $f$ select count(*)::integer from pg_temp.got g where g.step = p_step $f$;

create function pg_temp.ask_all(p_step text) returns void
language plpgsql
as $f$
begin
  perform pg_temp.ask('pop '    || p_step, 'v', 'public.popular_spots(-40, -20, 30)');
  perform pg_temp.ask('heat '   || p_step, 'v', 'public.heat_cells(-40, -20, ''month'')');
  perform pg_temp.ask('routes ' || p_step, 'v', 'public.hot_routes(-38, -20, ''month'', 10, 30)');
  perform pg_temp.ask('trends ' || p_step, 'v', 'public.trend_lines(-36, -20)');
end $f$;


-- 1. The grant ---------------------------------------------------------------------------
select ok(has_column_privilege('authenticated', 'public.users', 'share_in_trends', 'UPDATE'),
          'grant: authenticated can update users.share_in_trends');
select ok(not has_column_privilege('anon', 'public.users', 'share_in_trends', 'UPDATE'),
          'grant: anon can''t');
select ok((select c.relrowsecurity from pg_class c where c.oid = 'public.users'::regclass),
          'grant: row level security is still on for public.users');
select is(pg_temp.sharing('m'), true, 'default: on');

-- 2. Your own row, nobody else's ----------------------------------------------------------
select is(pg_temp.as_user('m', format('update public.users set share_in_trends = false where id = %L', pg_temp.id_of('m'))),
          '1', 'own row: m turns it off');
select is(pg_temp.sharing('m'), false, 'own row: m is off');
select is(pg_temp.as_user('m', format('update public.users set share_in_trends = true where id = %L', pg_temp.id_of('m'))),
          '1', 'own row: m turns it back on');
select is(pg_temp.sharing('m'), true, 'own row: m is on');

select is(pg_temp.as_user('m', format('update public.users set share_in_trends = false where id = %L', pg_temp.id_of('x'))),
          '0', 'someone else''s row: m''s update touches nothing');
select is(pg_temp.sharing('x'), true, 'someone else''s row: x is still on');

-- With no WHERE at all, only m's own row changes.
update public.users set share_in_trends = false where id = pg_temp.id_of('x');
select is(pg_temp.as_user('m', 'update public.users set share_in_trends = true'),
          '1', 'no filter: one row, m''s own');
select is(pg_temp.sharing('x'), false, 'no filter: x is untouched');
update public.users set share_in_trends = true where id = pg_temp.id_of('x');

-- The grant is this column only.
select is(pg_temp.as_user('m', format('update public.users set username = %L where id = %L',
                                      'test_optout_renamed', pg_temp.id_of('m'))),
          'error 42501', 'column only: m can''t change a column that isn''t granted');

-- Signed out: no row at all.
select is(pg_temp.as_user(null, 'update public.users set share_in_trends = false'),
          '0', 'signed out: an update touches nothing');

-- 3. The Explore trend RPCs ------------------------------------------------------------
do $$
begin
  perform lore_private.refresh_explore();
  perform pg_temp.ask_all('on');
end $$;

select ok(pg_temp.shown('pop on', 'Opt spot'), 'on: popular_spots counts m (3 people)');
select is(pg_temp.heat('heat on', 'Opt spot'), 1, 'on: heat_cells counts m');
select is(pg_temp.routes('routes on', 'Opt'), 'Opt 2>Opt 3 3+', 'on: hot_routes counts m');
select ok(pg_temp.rows_in('trends on') > 0, 'on: trend_lines counts m (20 people)');

-- m turns it off in the app, as m. No refresh.
select is(pg_temp.as_user('m', format('update public.users set share_in_trends = false where id = %L', pg_temp.id_of('m'))),
          '1', 'off: m turns it off');
do $$ begin perform pg_temp.ask_all('off'); end $$;

select ok(not pg_temp.shown('pop off', 'Opt spot'), 'off: popular_spots drops m''s nights');
select is(pg_temp.heat('heat off', 'Opt spot'), null, 'off: heat_cells drops m''s nights');
select is(pg_temp.routes('routes off', 'Opt'), 'none', 'off: hot_routes drops m''s nights');
select is(pg_temp.rows_in('trends off'), 0, 'off: trend_lines drops m''s nights');

-- And back on, again at once.
select is(pg_temp.as_user('m', format('update public.users set share_in_trends = true where id = %L', pg_temp.id_of('m'))),
          '1', 'on again: m turns it back on');
do $$ begin perform pg_temp.ask_all('on again'); end $$;
select ok(pg_temp.shown('pop on again', 'Opt spot') and pg_temp.rows_in('trends on again') > 0,
          'on again: m''s nights count again');

select * from finish();

rollback;
