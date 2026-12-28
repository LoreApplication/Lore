-- supabase/tests/venue_pages.sql
--
-- pgTAP tests for supabase/migrations/20261228121000_venue_pages.sql: venue pages, what a venue goes
-- well with, "Loved this week" and a venue's month. Never live: a local stack or a branch DB, as
-- postgres (`supabase test db`). One transaction, undone by the final ROLLBACK.
--
-- People: w asks, with no nights of their own. a1 to a21 are public accounts. Every spot is in the
-- middle of the Atlantic (43 N), so nothing else in the database can change an answer.
--
-- Each of a1 to a21 has a night 3 and 4 days ago: 21 people and 42 nights.
--   Pair Five    a1 to a5, right after Juniper Room, loved, both days: shown everywhere
--   Pair Four    a6 to a9, the same: one person short
--   Pair Split   a10 and a11 after Juniper Room, a12 before it, a13 and a14 alone: 5 people there, but
--                never 3 in one order. Not loved.
--   Pair Date    a15 to a19 after Juniper Room, loved, all on one date
--   Filler       a20 and a21
-- Juniper Room itself is loved by a1 to a6.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local client_min_messages = warning;

select plan(43);

create function pg_temp.u(p_who text) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000e1' || lpad(case when p_who = 'w' then '99' else substr(p_who, 2) end, 4, '0'))::uuid;
$$;
create function pg_temp.v(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-b000-000000e1' || lpad(n::text, 4, '0'))::uuid;
$$;

create temp table person on commit drop as
  select 'w'::text as who union all select 'a' || i from generate_series(1, 21) as i;
insert into auth.users (id, email) select pg_temp.u(who), 'venue-' || who || '@test.local' from person;
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, pg_temp.u(who), 'VENUE-TEST' from person
where not exists (select 1 from public.invites i where i.invitee_id = pg_temp.u(who));
insert into public.users (id, username, display_name)
select pg_temp.u(who), 'test_venue_' || who, 'Venue ' || who from person on conflict (id) do nothing;

create temp table spot (spot_name text primary key, lat double precision, lng double precision) on commit drop;
insert into spot values ('Juniper Room', 43.0001, -30.0001), ('Pair Five', 43.0041, -30.0001),
  ('Pair Four', 43.0081, -30.0001), ('Pair Split', 43.0001, -30.0061), ('Pair Date', 43.0041, -30.0061),
  ('Filler', 43.0081, -30.0061);

-- p_loved: the stops this person loved. The rest are fine.
create function pg_temp.night(p_who text, p_spots text[], p_date date, p_loved text[] default '{}')
returns void language plpgsql as $f$
declare
  v_id uuid := gen_random_uuid();
begin
  insert into public.nights (id, user_id, title, person, date, visibility, created_at)
  values (v_id, pg_temp.u(p_who), 'Venue test night', '', to_char(p_date, 'YYYY-MM-DD'), 'public', now() - interval '50 hours');
  insert into public.stops (id, night_id, name, category, area, highlight, sort_order, time_minutes, latitude,
                            longitude, created_at, bucket)
  select gen_random_uuid(), v_id, sp.spot_name, 'Drinks', 'Testville, ZZ', false, x.i::integer - 1,
         1200 + 30 * x.i::integer, sp.lat, sp.lng, now() - interval '50 hours',
         case when sp.spot_name = any (p_loved) then 'loved' else 'fine' end
  from unnest(p_spots) with ordinality as x(nm, i)
  join pg_temp.spot sp on sp.spot_name = x.nm;
end $f$;

do $$
declare
  v_today date := (now() at time zone 'America/New_York')::date;
  -- The month before last: long over, whatever today is.
  v_month date := (date_trunc('month', v_today::timestamp) - interval '2 months')::date;
  d integer;
  i integer;
begin
  foreach d in array array[3, 4] loop
    for i in 1..5 loop
      perform pg_temp.night('a' || i, array['Juniper Room', 'Pair Five'], v_today - d, array['Juniper Room', 'Pair Five']);
    end loop;
    for i in 6..9 loop
      perform pg_temp.night('a' || i, array['Juniper Room', 'Pair Four'], v_today - d,
                            array['Pair Four'] || case when i = 6 then array['Juniper Room'] else '{}'::text[] end);
    end loop;
    for i in 10..11 loop perform pg_temp.night('a' || i, array['Juniper Room', 'Pair Split'], v_today - d); end loop;
    perform pg_temp.night('a12', array['Pair Split', 'Juniper Room'], v_today - d);
    for i in 13..14 loop perform pg_temp.night('a' || i, array['Pair Split'], v_today - d); end loop;
    for i in 15..19 loop
      perform pg_temp.night('a' || i, case when d = 3 then array['Juniper Room', 'Pair Date'] else array['Filler'] end,
                            v_today - d, array['Pair Date']);
    end loop;
    for i in 20..21 loop perform pg_temp.night('a' || i, array['Filler'], v_today - d); end loop;
  end loop;
  -- 12 nights by 10 people, one of them on the month's last date.
  for i in 1..10 loop perform pg_temp.night('a' || i, array['Juniper Room'], v_month + i); end loop;
  perform pg_temp.night('a1', array['Juniper Room'], v_month + 14);
  perform pg_temp.night('a2', array['Juniper Room'], (v_month + interval '1 month' - interval '1 day')::date);
end $$;
select lore_private.refresh_explore();

insert into public.venues (id, name, latitude, longitude, logo_path, photo_paths, hours, website_url, instagram,
                           permission_signed_on, is_active)
select pg_temp.v(n), x.nm, 43.0002, -30.0002, pg_temp.v(n) || '/logo.png',
       array(select pg_temp.v(n) || '/' || i || '.jpg' from generate_series(1, 5) i), array['Every day, 5 PM to 2 AM'],
       'https://juniper.example', 'juniperroom', current_date, x.live
from (values (1, 'JUNIPER  room', true), (2, 'Closed Room', false)) as x(n, nm, live);
insert into storage.objects (bucket_id, name)
values ('venue-media', pg_temp.v(1) || '/1.jpg'), ('venue-media', pg_temp.v(2) || '/1.jpg');

-- One value, asked as this person ('ERROR <code>' when refused).
create function pg_temp.ask(p_who text, p_sql text, p_role text default 'authenticated')
returns text language plpgsql as $$
declare
  v_me text := current_user;
  v text;
begin
  perform set_config('request.jwt.claims',
                     json_strip_nulls(json_build_object('sub', case when p_who is null then null else pg_temp.u(p_who) end,
                                                        'role', p_role))::text, true);
  begin
    execute format('set local role %I', p_role);
    execute p_sql into v;
  exception when others then
    v := 'ERROR ' || sqlstate;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;
create function pg_temp.pulse(p_who text default 'w', p_lat double precision default 43.0) returns text language sql as $$
  select pg_temp.ask(p_who, format('select string_agg(name, '','' order by ord) from public.city_pulse(%s, -30.0)
                                    with ordinality as c(name, area, category, latitude, longitude, ord)', p_lat));
$$;
create function pg_temp.pairs(p_who text default 'w', p_venue integer default 1) returns text language sql as $$
  select pg_temp.ask(p_who, format('select string_agg(name, '','') from public.venue_goes_with(%L)', pg_temp.v(p_venue)));
$$;
create function pg_temp.month(p_back integer default 2, p_venue integer default 1, p_role text default 'service_role')
returns text language sql as $$
  select pg_temp.ask(null, format('select coalesce(max(nights)::text, ''none'') from public.venue_month_total(%L, %L)', pg_temp.v(p_venue),
    (date_trunc('month', now() at time zone 'America/New_York') - make_interval(months => p_back))::date), p_role);
$$;

-- Who reads and writes venues ----------------------------------------------------------------------
select is(pg_temp.ask('w', $$select string_agg(name, ',') from public.venues$$), 'JUNIPER  room', 'signed-in people read active venues only');
select is(pg_temp.ask(null, $$select count(*)::text from public.venues$$, 'anon'), 'ERROR 42501', 'signed out: nothing');
select is(pg_temp.ask('w', $$select max(permission_signed_on)::text from public.venues$$), 'ERROR 42501', 'the permission note is not readable');
select is(pg_temp.ask('w', $$insert into public.venues (name, latitude, longitude) values ('X', 1, 1) returning name$$), 'ERROR 42501', 'nobody adds a venue from the app');
select is(pg_temp.ask('w', $$update public.venues set name = 'X' returning name$$), 'ERROR 42501', 'nobody changes one');
select is(pg_temp.ask('w', $$delete from public.venues returning name$$), 'ERROR 42501', 'nobody deletes one');
select is(pg_temp.ask(null, $$select count(*)::text from public.venues where name in ('JUNIPER  room', 'Closed Room')$$, 'service_role'), '2', 'service_role reads both');
select is(pg_temp.ask(null, $$update public.venues set hours = '{Late}' where name = 'Closed Room' returning hours[1]$$, 'service_role'), 'Late', 'service_role writes');

select throws_ok(format('update public.venues set permission_signed_on = null, is_active = true where id = %L', pg_temp.v(2)), '23514', null, 'not live without a signed form');
select throws_ok(format('update public.venues set photo_paths = photo_paths[1:4], is_active = true where id = %L', pg_temp.v(2)), '23514', null, 'not live with 4 photos');
select throws_ok(format('update public.venues set photo_paths = photo_paths || photo_paths || photo_paths where id = %L', pg_temp.v(2)), '23514', null, 'at most 10 photos');
select throws_ok(format('update public.venues set website_url = ''javascript:alert(1)'' where id = %L', pg_temp.v(2)), '23514', null, 'links are https');
select throws_ok(format('update public.venues set instagram = ''a/b'' where id = %L', pg_temp.v(2)), '23514', null, 'an Instagram name is only a name');
select throws_ok(format('update public.venues set logo_path = ''other/logo.png'' where id = %L', pg_temp.v(2)), '23514', null, 'a logo is in the venue''s own folder');

-- Its files ----------------------------------------------------------------------------------------
select ok(not (select b.public from storage.buckets b where b.id = 'venue-media'), 'the bucket is private');
select is(pg_temp.ask('w', $$select string_agg(name, ',') from storage.objects where bucket_id = 'venue-media'$$), pg_temp.v(1) || '/1.jpg', 'only an active venue''s files open');
select is(pg_temp.ask(null, $$select count(*)::text from storage.objects where bucket_id = 'venue-media'$$, 'anon'), '0', 'none signed out');
select is(pg_temp.ask('w', $$insert into storage.objects (bucket_id, name) values ('venue-media', 'x/1.jpg') returning name$$), 'ERROR 42501', 'nobody uploads from the app');

-- Goes well with -----------------------------------------------------------------------------------
select is(pg_temp.pairs(), 'Pair Five', 'one order, 3 people, 2 dates, 5 people at the place: only Pair Five');
select is(pg_temp.pairs('w', 2), null, 'nothing for a venue that is off');
select is(pg_temp.ask(null, format('select count(*)::text from public.venue_goes_with(%L)', pg_temp.v(1)), 'anon'), 'ERROR 42501', 'signed out: refused');
select is(pg_temp.pairs('a5'), null, 'you are never one of the people counted');

-- City pulse ---------------------------------------------------------------------------------------
select is(pg_temp.pulse(), 'Juniper Room,Pair Five', 'loved by 5 others on 2 dates, the busier bucket first');
select is(pg_temp.pulse('w', 43.2), null, 'not from across town');
select is(pg_temp.ask(null, 'select count(*)::text from public.city_pulse(43.0, -30.0)', 'anon'), 'ERROR 42501', 'signed out: refused');
select is(pg_temp.pulse('a5'), 'Juniper Room', 'your own night never counts for you');

-- A venue's month ----------------------------------------------------------------------------------
select is(pg_temp.month(), '10', '12 nights by 10 people: 10');
select is(pg_temp.month(0), 'none', 'never a month that is not over');
select is(pg_temp.month(3), 'none', 'none for a month with no nights');
select is(pg_temp.month(2, 1, 'authenticated'), 'ERROR 42501', 'the app can''t ask');
select is(pg_temp.month(2, 1, 'anon'), 'ERROR 42501', 'nor anyone signed out');

-- What takes someone out, at once, everywhere ------------------------------------------------------------
-- What p_sql gives after p_change, which is then undone.
create function pg_temp.after(p_change text, p_sql text) returns text language plpgsql as $$
declare
  v text;
begin
  begin
    execute p_change;
    execute p_sql into v;
    raise exception 'undo' using errcode = 'UNDO1';
  exception when sqlstate 'UNDO1' then
    null;
  end;
  return v;
end $$;
create function pg_temp.all_three() returns text language sql as $$
  select concat_ws(' | ', coalesce(pg_temp.pairs(), '-'), coalesce(pg_temp.pulse(), '-'), pg_temp.month());
$$;
-- The same after something changes for a5, who is $1.
create function pg_temp.a5(p_change text, p_sql text default 'select pg_temp.all_three()') returns text language sql as $$
  select pg_temp.after(replace(p_change, '$1', quote_literal(pg_temp.u('a5'))), p_sql);
$$;

select is(pg_temp.all_three(), 'Pair Five | Juniper Room,Pair Five | 10', 'with nobody taken out');
select is(pg_temp.a5($$update public.nights set visibility = 'private' where user_id = $1$$), '- | Juniper Room | none', 'an Only me night never counts');
select is(pg_temp.a5($$update public.users set share_in_trends = false where id = $1$$), '- | Juniper Room | none', 'nor someone who turned off Anonymous trends');
select is(pg_temp.a5($$update public.users set is_private = true where id = $1$$), '- | Juniper Room | none', 'nor a private account');
select is(pg_temp.a5($$insert into public.blocks (blocker_id, blocked_id) values ($1, pg_temp.u('w'))$$), '- | Juniper Room | 10', 'nor someone who blocked you (a venue''s month has no viewer)');
select is(pg_temp.a5($$delete from public.nights where user_id = $1$$), '- | Juniper Room | none', 'nor a deleted night');
select is(pg_temp.a5($$update public.stops set bucket = 'meh' where name = 'Pair Five' and night_id in (select id from public.nights where user_id = $1)$$,
                     'select pg_temp.pulse()'), 'Juniper Room', 'a changed mind counts at once');
select is(pg_temp.after($$update public.users set share_in_trends = false where id in (pg_temp.u('a20'), pg_temp.u('a21'))$$,
                        'select pg_temp.pulse()'), null, 'under 20 people around there, no row at all');

-- The floors hold, and stale data goes empty ---------------------------------------------------------------
select is(pg_temp.after($$update public.algo_params set value = 1, later_value = 1
                          where key in ('trend_min_people', 'trend_min_nights', 'trend_item_min_people', 'min_outings', 'route_min_dates',
                                        'route_min_people', 'route_endpoint_min_people', 'route_delay_hours')$$,
                        'select pg_temp.all_three()'), 'Pair Five | Juniper Room,Pair Five | 10', 'algo_params can''t lower a minimum');
select is(pg_temp.after($$with r as (update lore_private.explore_routes set settled_at = now() - interval '20 hours')
                          update lore_private.explore_visits set settled_at = now() - interval '20 hours'$$,
                        'select coalesce(pg_temp.pairs(), pg_temp.pulse())'), null, 'nothing under a day old');
select is(pg_temp.after($$update lore_private.explore_visits set refreshed_at = now() - interval '49 hours'$$,
                        'select pg_temp.all_three()'), '- | - | none', 'nothing once the refresh stops');
select is(pg_temp.after(format('update public.venues set is_active = false where id = %L', pg_temp.v(1)),
                        $$select concat_ws('|', coalesce(pg_temp.pairs(), '-'), pg_temp.month(),
                            pg_temp.ask('w', 'select count(*)::text from storage.objects where bucket_id = ''venue-media'''))$$),
          '-|none|0', 'turning a venue off closes its page, its files and its totals');

select * from finish();
rollback;
