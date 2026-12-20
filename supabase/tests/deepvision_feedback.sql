-- supabase/tests/deepvision_feedback.sql
--
-- pgTAP tests for supabase/migrations/20261220120000_deepvision_feedback.sql:
-- public.deepvision_feedback, the write-only RPC that stores which place a person confirmed or
-- picked for a stop of a night they kept; its table, lore_private.deepvision_feedback; and
-- lore_private.deepvision_hand_picked.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     pg_prove -d "$DB_URL" supabase/tests/deepvision_feedback.sql
-- One transaction ending in ROLLBACK: nothing it inserts survives. Users go through the live
-- users_require_invite trigger via an invite chain (root invite for Ana, the rest invited by Ana).
--
-- People (...-a000-000000000fXX). Ana is the caller unless a step says otherwise.
--   f01 Ana
--   f02 Mia  has her own night on Ana's date, at another place
--   f03 Tom  fills up his 500 rows
-- Nights (every place name is made up):
--   Ana  2026-12-01  posted     Osteria Luna, The Velvet Fox, and "A friend's flat" (someone's place)
--   Ana  2026-12-02  "Only me"  Night Owl Club
--   Ana  2026-12-03  posted     Made Up Diner
--   Mia  2026-12-01  posted     Pretend Tavern
--   Tom  2026-12-04  posted     The Velvet Fox
-- An entry's spot is 40.719123, -73.991049 unless given: 40.7191, -73.991 once rounded.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(82);

-- People -----------------------------------------------------------------------------------------
create function pg_temp.u(p text) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000000' || p)::uuid $$;

insert into auth.users (id, email)
select pg_temp.u(x), 'dvfb' || x || '@test.local'
from unnest(array['f01','f02','f03']) x;

insert into public.invites (id, inviter_id, invitee_id, code_used)
values ('00000000-0000-4000-e000-000000000f01', null, pg_temp.u('f01'), 'DVFB-ROOT');
insert into public.users (id, username, display_name) values (pg_temp.u('f01'), 'dvfb_ana', 'Ana');
insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-000000000' || x)::uuid, pg_temp.u('f01'), pg_temp.u(x), 'DVFB-TEST'
from unnest(array['f02','f03']) x;
insert into public.users (id, username, display_name) values
  (pg_temp.u('f02'), 'dvfb_mia', 'Mia'), (pg_temp.u('f03'), 'dvfb_tom', 'Tom');

-- One night with one stop per name. Returns the night's id.
create function pg_temp.log(p_user text, p_date text, p_names text[], p_visibility text default 'public')
returns uuid language plpgsql as $$
declare
  v_night uuid;
begin
  insert into public.nights (user_id, title, person, date, visibility)
  values (pg_temp.u(p_user), 'Night', '', p_date, p_visibility)
  returning id into v_night;
  insert into public.stops (night_id, name, category, area, sort_order, time_minutes, latitude, longitude)
  select v_night, x.name, 'Drinks', 'LES', (x.i - 1)::integer, 1330, 40.71912, -73.99101
  from unnest(p_names) with ordinality x(name, i);
  return v_night;
end $$;

select pg_temp.log('f01', '2026-12-01', array['Osteria Luna', 'The Velvet Fox']);
-- Someone's place on the same night: a name and an area, never coordinates.
insert into public.stops (night_id, name, category, area, sort_order, time_minutes, place_kind)
select n.id, 'A friend''s flat', 'Drinks', 'LES', 9, 1400, 'private'
from public.nights n
where n.user_id = pg_temp.u('f01') and n.date = '2026-12-01';
select pg_temp.log('f01', '2026-12-02', array['Night Owl Club'], 'private');
select pg_temp.log('f01', '2026-12-03', array['Made Up Diner']);
select pg_temp.log('f02', '2026-12-01', array['Pretend Tavern']);
select pg_temp.log('f03', '2026-12-04', array['The Velvet Fox']);

-- The RPC as someone signed in (p_uid null: the authenticated role with nobody signed in).
create function pg_temp.send(p_uid text, p_date text, p_stops jsonb) returns integer language plpgsql as $$
declare
  v_me  text := current_user;
  v_out integer;
begin
  perform set_config('request.jwt.claims',
                     case when p_uid is null then ''
                          else json_build_object('sub', pg_temp.u(p_uid), 'role', 'authenticated')::text end, true);
  set local role authenticated;
  v_out := public.deepvision_feedback(p_date, p_stops);
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  return v_out;
end $$;

-- One entry: the place, when, and what the person did.
create function pg_temp.entry(p_venue text, p_minutes integer default 1339, p_choice text default 'confirmed',
                              p_lat double precision default 40.719123, p_lng double precision default -73.991049)
returns jsonb language sql immutable as $$
  select jsonb_build_object('venue', p_venue, 'lat', p_lat, 'lng', p_lng, 'minutes', p_minutes, 'choice', p_choice) $$;

-- How many rows someone has, on one date or in all. Read as postgres: the app roles can't.
create function pg_temp.stored(p_uid text, p_date date default null) returns integer language sql as $$
  select count(*)::integer from lore_private.deepvision_feedback f
  where f.user_id = pg_temp.u(p_uid) and (p_date is null or f.night_date = p_date) $$;

-- Runs one statement as a role with nobody signed in. The error is caught here and read back as
-- postgres: pgTAP's own tables aren't writable by anon.
create function pg_temp.state_as(p_role text, p_sql text) returns text language plpgsql as $$
declare
  v_me    text := current_user;
  v_state text := 'no error';
begin
  execute format('set local role %I', p_role);
  begin
    execute p_sql;
  exception when others then
    v_state := sqlstate;
  end;
  execute format('set local role %I', v_me);
  return v_state;
end $$;


-- 1. Who can call it, and who can read the table ---------------------------------------------------
select has_function('public', 'deepvision_feedback', array['text', 'jsonb'], '1: it exists');
select ok(not has_function_privilege('anon', 'public.deepvision_feedback(text, jsonb)', 'EXECUTE'),
          '1: anon cannot execute it');
select ok(has_function_privilege('authenticated', 'public.deepvision_feedback(text, jsonb)', 'EXECUTE'),
          '1: a signed-in person can');
select ok(not exists (select 1 from pg_proc p, aclexplode(p.proacl) a
                      where p.oid = 'public.deepvision_feedback(text, jsonb)'::regprocedure
                        and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
          '1: PUBLIC cannot execute it');
select ok((select p.prosecdef and p.provolatile = 'v'
                  and exists (select 1 from unnest(coalesce(p.proconfig, '{}'::text[])) c(setting)
                              where c.setting like 'search_path=%')
           from pg_proc p where p.oid = 'public.deepvision_feedback(text, jsonb)'::regprocedure),
          '1: it is SECURITY DEFINER with a pinned search_path');
select ok(not has_function_privilege('authenticated', 'lore_private.deepvision_hand_picked(uuid, date, text)', 'EXECUTE')
          and not has_function_privilege('anon', 'lore_private.deepvision_hand_picked(uuid, date, text)', 'EXECUTE')
          and not has_function_privilege('authenticated', 'lore_private.deepvision_clean(text, integer)', 'EXECUTE')
          and not has_function_privilege('anon', 'lore_private.deepvision_clean(text, integer)', 'EXECUTE')
          and not exists (select 1 from pg_proc p, aclexplode(p.proacl) a
                          where p.oid in ('lore_private.deepvision_hand_picked(uuid, date, text)'::regprocedure,
                                          'lore_private.deepvision_clean(text, integer)'::regprocedure)
                            and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
          '1: the helpers can''t be called from the app: nobody can ask what someone else picked');

select has_table('lore_private', 'deepvision_feedback', '1: the table exists, outside the API''s schema');
select ok((select c.relrowsecurity from pg_class c where c.oid = 'lore_private.deepvision_feedback'::regclass)
          and not exists (select 1 from pg_policy p where p.polrelid = 'lore_private.deepvision_feedback'::regclass),
          '1: row level security is on, with no policies');
select ok(not exists (select 1
                      from unnest(array['anon', 'authenticated']::name[]) r(role_name),
                           unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p(privilege)
                      where has_table_privilege(r.role_name, 'lore_private.deepvision_feedback'::regclass, p.privilege)),
          '1: anon and authenticated have no privilege on the table');
select ok(exists (select 1 from pg_constraint k
                  where k.conrelid = 'lore_private.deepvision_feedback'::regclass and k.contype = 'f'
                    and k.confrelid = 'public.users'::regclass and k.confdeltype = 'c'),
          '1: deleting the account deletes the rows');


-- 2. Not signed in ------------------------------------------------------------------------------------
select is(pg_temp.state_as('anon', format('select public.deepvision_feedback(%L, %L::jsonb)', '2026-12-01',
                                          jsonb_build_array(pg_temp.entry('Osteria Luna')))),
          '42501', '2: a call as anon is refused');
select is(pg_temp.send(null, '2026-12-01', jsonb_build_array(pg_temp.entry('Osteria Luna'))), 0,
          '2: no signed-in user: 0, not an error');
select is((select count(*)::integer from lore_private.deepvision_feedback), 0, '2: ... and nothing was stored either time');


-- 3. A kept night's entry is stored --------------------------------------------------------------------
select is(pg_temp.send('f01', '2026-12-01', jsonb_build_array(
            pg_temp.entry('Osteria Luna', 1339, 'option2')
            || '{"category": "Dinner", "venue_lat": 40.71915, "venue_lng": -73.99102, "altitude_m": 12.6,
                 "accuracy_m": 8.2, "rank": 2, "guess": "The Velvet Fox"}'::jsonb)), 1,
          '3: an entry for a place on a night you kept is stored');
select is(pg_temp.stored('f01'), 1, '3: one entry, one row');
select is((select f.latitude from lore_private.deepvision_feedback f where f.user_id = pg_temp.u('f01')),
          40.7191::double precision, '3: the latitude is rounded to 4 decimals (40.719123 was sent)');
select is((select f.longitude from lore_private.deepvision_feedback f where f.user_id = pg_temp.u('f01')),
          (-73.991)::double precision, '3: the longitude too (-73.991049 was sent)');
select is((select f.minutes from lore_private.deepvision_feedback f where f.user_id = pg_temp.u('f01')),
          1335, '3: 10:19 PM is floored to the quarter hour, 10:15 PM');
select is((select to_jsonb(f) - 'created_at' from lore_private.deepvision_feedback f where f.user_id = pg_temp.u('f01')),
          jsonb_build_object(
            'user_id', pg_temp.u('f01'), 'night_date', '2026-12-01', 'venue', 'Osteria Luna', 'category', 'Dinner',
            'venue_latitude', 40.71915, 'venue_longitude', -73.99102, 'latitude', 40.7191, 'longitude', -73.991,
            'altitude_m', 13, 'accuracy_m', 8, 'minutes', 1335, 'choice', 'option2', 'option_rank', 2,
            'guess', 'The Velvet Fox'),
          '3: the whole row: who, the date, the place, its pin, the rounded spot, whole meters, the choice');
select is((select f.created_at from lore_private.deepvision_feedback f where f.user_id = pg_temp.u('f01')),
          now(), '3: ... stamped now');

-- The name is matched whatever its case and spacing, and stored tidied.
select is(pg_temp.send('f01', '2026-12-01', jsonb_build_array(pg_temp.entry('  the VELVET   fox ', 1380))), 1,
          '3: the place name matches the stop whatever its case and spacing');
select is((select f.venue from lore_private.deepvision_feedback f
           where f.user_id = pg_temp.u('f01') and f.minutes = 1380),
          'the VELVET fox', '3: ... and is stored trimmed, with single spaces');
select ok((select f.category is null and f.venue_latitude is null and f.venue_longitude is null
                  and f.altitude_m is null and f.accuracy_m is null and f.option_rank is null and f.guess is null
           from lore_private.deepvision_feedback f
           where f.user_id = pg_temp.u('f01') and f.minutes = 1380),
          '3: everything optional may be left out');


-- 4. Only a night the person kept --------------------------------------------------------------------------
select is(pg_temp.send('f01', '2026-12-01', jsonb_build_array(pg_temp.entry('Pretend Tavern', 1200))), 0,
          '4: a place that isn''t on your night that date is skipped, though it is on someone else''s');
select is(pg_temp.send('f02', '2026-12-01', jsonb_build_array(pg_temp.entry('Osteria Luna', 1200))), 0,
          '4: ... and the other way round: Ana''s place is not on Mia''s night');
select is(pg_temp.send('f01', '2026-12-05', jsonb_build_array(pg_temp.entry('Osteria Luna', 1200))), 0,
          '4: a date with no night of yours: nothing, so a night never saved teaches the server nothing');
select is(pg_temp.send('f01', '2026-12-03', jsonb_build_array(pg_temp.entry('Osteria Luna', 1200))), 0,
          '4: a place from another of your nights doesn''t count for this date');
select is(pg_temp.send('f01', '2026-12-01', jsonb_build_array(pg_temp.entry('A friend''s flat', 1200))), 0,
          '4: someone''s place is never stored');
select is(pg_temp.send('f01', '2026-12-02', jsonb_build_array(pg_temp.entry('Night Owl Club', 1200))), 0,
          '4: an "Only me" night is never stored');
select is(pg_temp.send('f01', '2026-12-01', jsonb_build_array(
            pg_temp.entry('Pretend Tavern', 1200), pg_temp.entry('The Velvet Fox', 1200, 'changed'),
            pg_temp.entry('A friend''s flat', 1215))), 1,
          '4: in one call, the entry that passes is stored and the others are not');
select is(pg_temp.stored('f01'), 3, '4: three rows so far, all from the kept night');
select is(pg_temp.stored('f02') + pg_temp.stored('f01', '2026-12-02') + pg_temp.stored('f01', '2026-12-05'), 0,
          '4: nothing for Mia, the "Only me" date or the date with no night');

-- The same entry once the night is posted.
update public.nights set visibility = 'public' where user_id = pg_temp.u('f01') and date = '2026-12-02';
select is(pg_temp.send('f01', '2026-12-02', jsonb_build_array(pg_temp.entry('Night Owl Club', 1200))), 1,
          '4: once that night is posted, the same entry is stored');


-- 5. Odd input stores nothing and raises nothing ---------------------------------------------------------------
select is(pg_temp.send('f01', '2026-12-01', null), 0, '5: no stops: 0');
select is(pg_temp.send('f01', '2026-12-01', '{"venue": "Osteria Luna"}'::jsonb), 0, '5: not a list: 0');
select is(pg_temp.send('f01', '2026-12-01', '[]'::jsonb), 0, '5: an empty list: 0');
select is(pg_temp.send('f01', '2026-12-01', 'null'::jsonb), 0, '5: a JSON null: 0');
select is(pg_temp.send('f01', 'last night', jsonb_build_array(pg_temp.entry('Osteria Luna', 600))), 0, '5: a bad date: 0');
select is(pg_temp.send('f01', '2026-02-30', jsonb_build_array(pg_temp.entry('Osteria Luna', 600))), 0,
          '5: a date that looks right but is no day: 0');
select is(pg_temp.send('f01', '2026-12-1', jsonb_build_array(pg_temp.entry('Osteria Luna', 600))), 0,
          '5: a date not written yyyy-MM-dd: 0');
select is(pg_temp.send('f01', null, jsonb_build_array(pg_temp.entry('Osteria Luna', 600))), 0, '5: no date: 0');

select is(pg_temp.send('f01', '2026-12-01', '[7, "x", null, [], {}]'::jsonb), 0, '5: entries that aren''t entries are skipped');
select is(pg_temp.send('f01', '2026-12-01', jsonb_build_array(
            pg_temp.entry('Osteria Luna', 600) - 'venue',
            pg_temp.entry('Osteria Luna', 600) || '{"venue": 5}'::jsonb,
            pg_temp.entry('   ', 600),
            pg_temp.entry('', 600))), 0,
          '5: no place name, one that isn''t text, or a blank one: skipped');
select is(pg_temp.send('f01', '2026-12-01', jsonb_build_array(
            pg_temp.entry('Osteria Luna', 600, 'confirmed', 91, -73.991),
            pg_temp.entry('Osteria Luna', 600, 'confirmed', 40.7191, 181),
            pg_temp.entry('Osteria Luna', 600, 'confirmed', 0, 0),
            pg_temp.entry('Osteria Luna', 600, 'confirmed', 0.00001, -0.00001),
            pg_temp.entry('Osteria Luna', 600) - 'lat',
            pg_temp.entry('Osteria Luna', 600) || '{"lat": "north"}'::jsonb,
            pg_temp.entry('Osteria Luna', 600) || '{"lng": 1e400}'::jsonb,
            pg_temp.entry('Osteria Luna', 600) || '{"lng": null}'::jsonb)), 0,
          '5: a spot off the map, at 0,0, missing or not a number: skipped');
select is(pg_temp.send('f01', '2026-12-01', jsonb_build_array(
            pg_temp.entry('Osteria Luna', 1440),
            pg_temp.entry('Osteria Luna', -1),
            pg_temp.entry('Osteria Luna', 600) || '{"minutes": 600.5}'::jsonb,
            pg_temp.entry('Osteria Luna', 600) || '{"minutes": "late"}'::jsonb,
            pg_temp.entry('Osteria Luna', 600) || '{"minutes": 1e400}'::jsonb,
            pg_temp.entry('Osteria Luna', 600) - 'minutes')), 0,
          '5: a time that isn''t a whole minute of the day: skipped');
select is(pg_temp.send('f01', '2026-12-01', jsonb_build_array(
            pg_temp.entry('Osteria Luna', 600, 'liked'),
            pg_temp.entry('Osteria Luna', 600, 'Confirmed'),
            pg_temp.entry('Osteria Luna', 600) || '{"choice": 2}'::jsonb,
            pg_temp.entry('Osteria Luna', 600) - 'choice')), 0,
          '5: a choice that isn''t one of the five: skipped');
select is(pg_temp.stored('f01', '2026-12-01'), 3, '5: none of that stored a row');

-- Optional parts that make no sense are left out; the entry is kept.
select is(pg_temp.send('f01', '2026-12-01', jsonb_build_array(
            pg_temp.entry('Osteria Luna', 600)
            || '{"rank": 7, "altitude_m": "high", "accuracy_m": -3, "venue_lat": 95, "venue_lng": 10,
                 "guess": 12, "category": {}}'::jsonb)), 1,
          '5: an entry whose optional parts make no sense is still stored');
select ok((select f.option_rank is null and f.altitude_m is null and f.accuracy_m is null
                  and f.venue_latitude is null and f.venue_longitude is null and f.guess is null and f.category is null
           from lore_private.deepvision_feedback f
           where f.user_id = pg_temp.u('f01') and f.night_date = '2026-12-01' and f.minutes = 600),
          '5: ... with those parts empty');
select is(pg_temp.send('f01', '2026-12-01', jsonb_build_array(
            pg_temp.entry('Osteria Luna', 615)
            || jsonb_build_object('guess', repeat('g', 200), 'category', repeat('c', 60), 'venue_lat', 40.7, 'rank', 2.5,
                                  'altitude_m', 1e400))), 1,
          '5: long text and numbers too big for a column don''t raise');
select is((select char_length(f.guess) || ',' || char_length(f.category) || ',' || (f.venue_latitude is null)::text
                  || ',' || (f.option_rank is null)::text || ',' || (f.altitude_m is null)::text
           from lore_private.deepvision_feedback f
           where f.user_id = pg_temp.u('f01') and f.night_date = '2026-12-01' and f.minutes = 615),
          '120,40,true,true,true',
          '5: the guess is cut to 120 characters, the category to 40, and half a pin, rank 2.5 or a huge altitude are dropped');


-- 6. Only the first 12 are read -------------------------------------------------------------------------------------
select is(pg_temp.send('f01', '2026-12-03', (select jsonb_agg(pg_temp.entry('Made Up Diner', 600 + g * 15) order by g)
                                             from generate_series(1, 15) g)), 12,
          '6: 15 entries sent, 12 stored');
select is(pg_temp.stored('f01', '2026-12-03'), 12, '6: ... 12 rows');
select is((select max(f.minutes) from lore_private.deepvision_feedback f
           where f.user_id = pg_temp.u('f01') and f.night_date = '2026-12-03'),
          780, '6: ... the first 12, in the order sent');
select is(pg_temp.send('f01', '2026-12-03', (select jsonb_agg(to_jsonb(g)) from generate_series(1, 12) g)
                                            || jsonb_build_array(pg_temp.entry('Made Up Diner', 1000))), 0,
          '6: a good entry after 12 odd ones is not read');


-- 7. A re-send replaces ---------------------------------------------------------------------------------------------
update lore_private.deepvision_feedback set created_at = now() - interval '2 days'
where user_id = pg_temp.u('f01') and night_date = '2026-12-01' and minutes = 1335;
-- The same stop again: 10:24 PM and a few meters off are the same quarter hour and rounded spot.
select is(pg_temp.send('f01', '2026-12-01', jsonb_build_array(
            pg_temp.entry('Osteria Luna', 1344, 'changed', 40.719138, -73.991012)
            || '{"guess": "Night Owl Club"}'::jsonb)), 1,
          '7: sending the same stop again is stored');
select is((select count(*)::integer from lore_private.deepvision_feedback f
           where f.user_id = pg_temp.u('f01') and f.night_date = '2026-12-01' and f.minutes = 1335),
          1, '7: ... as the same row, not a second one');
select is((select f.choice || '|' || f.guess || '|' || coalesce(f.category, '-') || '|' || coalesce(f.option_rank::text, '-')
           from lore_private.deepvision_feedback f
           where f.user_id = pg_temp.u('f01') and f.night_date = '2026-12-01' and f.minutes = 1335),
          'changed|Night Owl Club|-|-', '7: the newer choice wins, and what it left out is gone');
select is((select f.created_at from lore_private.deepvision_feedback f
           where f.user_id = pg_temp.u('f01') and f.night_date = '2026-12-01' and f.minutes = 1335),
          now(), '7: created_at is refreshed');
select is(pg_temp.send('f01', '2026-12-01', jsonb_build_array(
            pg_temp.entry('Osteria Luna', 720, 'option2'), pg_temp.entry('Osteria Luna', 725, 'option3'))), 2,
          '7: two entries in one call for the same quarter hour and spot both count');
select is((select string_agg(f.choice, ',') from lore_private.deepvision_feedback f
           where f.user_id = pg_temp.u('f01') and f.night_date = '2026-12-01' and f.minutes = 720),
          'option3', '7: ... and leave one row, the later one');


-- 8. 500 rows a person --------------------------------------------------------------------------------------------------
select is(pg_temp.send('f03', '2026-12-04', jsonb_build_array(pg_temp.entry('The Velvet Fox', 1200))), 1,
          '8: Tom''s first entry is stored');
insert into lore_private.deepvision_feedback (user_id, night_date, venue, latitude, longitude, minutes, choice)
select pg_temp.u('f03'), date '2026-11-01', 'Filler', (10 + g * 0.0001)::double precision, 20, 0, 'confirmed'
from generate_series(1, 499) g;
select is(pg_temp.stored('f03'), 500, '8: with 499 more written straight in, he has 500');
select is(pg_temp.send('f03', '2026-12-04', jsonb_build_array(pg_temp.entry('The Velvet Fox', 1300))), 0,
          '8: at 500 rows a new entry is skipped, without an error');
select is(pg_temp.send('f03', '2026-12-04', jsonb_build_array(
            pg_temp.entry('The Velvet Fox', 1300), pg_temp.entry('The Velvet Fox', 1200, 'searched'))), 1,
          '8: ... but one already stored can still be replaced');
select is((select f.choice from lore_private.deepvision_feedback f
           where f.user_id = pg_temp.u('f03') and f.night_date = '2026-12-04'),
          'searched', '8: ... and was');
select is(pg_temp.stored('f03'), 500, '8: still 500 rows, none deleted');
select is(pg_temp.send('f01', '2026-12-01', jsonb_build_array(pg_temp.entry('The Velvet Fox', 900))), 1,
          '8: someone else''s limit is their own: Ana can still send');


-- 9. Picked by hand? ----------------------------------------------------------------------------------------------------------
-- Ana's 2026-12-01 by now: Osteria Luna changed (10:15 PM), option3 (12:00 PM) and confirmed
-- (10:00 and 10:15 AM); The Velvet Fox confirmed (11:00 PM, 3:00 PM) and changed (8:00 PM).
select ok(lore_private.deepvision_hand_picked(pg_temp.u('f01'), '2026-12-01', 'Osteria Luna'),
          '9: a place she picked herself is hand-picked');
select ok(lore_private.deepvision_hand_picked(pg_temp.u('f01'), '2026-12-01', '  osteria   LUNA '),
          '9: ... whatever the case and spacing of the name');
select ok(not lore_private.deepvision_hand_picked(pg_temp.u('f01'), '2026-12-02', 'Night Owl Club'),
          '9: a place where she kept Lore''s guess is not');
select ok(not lore_private.deepvision_hand_picked(pg_temp.u('f01'), '2026-12-03', 'Made Up Diner'),
          '9: ... however many times she confirmed it');
select ok(lore_private.deepvision_hand_picked(pg_temp.u('f03'), '2026-12-04', 'The Velvet Fox'),
          '9: a search counts as a hand pick');
select ok(not lore_private.deepvision_hand_picked(pg_temp.u('f01'), '2026-12-04', 'Osteria Luna')
          and not lore_private.deepvision_hand_picked(pg_temp.u('f02'), '2026-12-01', 'Osteria Luna')
          and not lore_private.deepvision_hand_picked(pg_temp.u('f01'), '2026-12-01', 'Pretend Tavern'),
          '9: another date, another person or another place: not hand-picked');
select ok(not lore_private.deepvision_hand_picked(null, '2026-12-01', 'Osteria Luna')
          and not lore_private.deepvision_hand_picked(pg_temp.u('f01'), null, 'Osteria Luna')
          and not lore_private.deepvision_hand_picked(pg_temp.u('f01'), '2026-12-01', null),
          '9: nothing to ask about: false, not null');


-- 10. Write-only -----------------------------------------------------------------------------------------------------------------
select is(pg_temp.state_as('anon', 'select count(*) from lore_private.deepvision_feedback'), '42501',
          '10: anon cannot read the table');
select is(pg_temp.state_as('authenticated', 'select count(*) from lore_private.deepvision_feedback'), '42501',
          '10: a signed-in person cannot read it either, not even their own rows');
select is(pg_temp.state_as('authenticated',
                           'insert into lore_private.deepvision_feedback (user_id, night_date, venue, latitude, longitude, minutes, choice) '
                           || format('values (%L, %L, %L, 1, 1, 0, %L)', pg_temp.u('f01'), '2026-12-01', 'Osteria Luna', 'confirmed')),
          '42501', '10: ... or write to it except through the RPC');
select is(pg_temp.state_as('authenticated',
                           format('select lore_private.deepvision_hand_picked(%L, %L, %L)', pg_temp.u('f01'), '2026-12-01', 'Osteria Luna')),
          '42501', '10: ... or ask what someone picked');
select ok((select bool_and(f.latitude = round(f.latitude::numeric, 4)::double precision
                           and f.longitude = round(f.longitude::numeric, 4)::double precision
                           and f.minutes % 15 = 0)
           from lore_private.deepvision_feedback f),
          '10: every row stored has a spot of 4 decimals at most and a time on the quarter hour');
select is(pg_temp.state_as(current_user::text,
                           'insert into lore_private.deepvision_feedback (user_id, night_date, venue, latitude, longitude, minutes, choice) '
                           || format('values (%L, %L, %L, 40.719123, -73.991049, 0, %L)', pg_temp.u('f01'), '2026-12-09', 'Osteria Luna', 'confirmed')),
          '23514', '10: the table itself refuses a finer spot, whoever writes it');
select ok(not exists (select 1 from public.nights n where n.user_id in (pg_temp.u('f01'), pg_temp.u('f02'), pg_temp.u('f03'))
                                                      and n.date not in ('2026-12-01', '2026-12-02', '2026-12-03', '2026-12-04'))
          and (select count(*) from public.stops s join public.nights n on n.id = s.night_id
               where n.user_id in (pg_temp.u('f01'), pg_temp.u('f02'), pg_temp.u('f03'))) = 7,
          '10: sending feedback never adds or changes a night or a stop');

select * from finish();
rollback;
