-- supabase/tests/deepvision_signals.sql
--
-- pgTAP tests for supabase/migrations/20261219140000_deepvision_signals.sql:
-- public.deepvision_signals, what Lore knows about each stop of a night being logged: the crowd's
-- places around it, the friends who were there, and the venue they agree on.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     pg_prove -d "$DB_URL" supabase/tests/deepvision_signals.sql
-- One transaction ending in ROLLBACK: nothing it inserts survives. Users go through the live
-- users_require_invite trigger via an invite chain (root invite for Ana, the rest invited by Ana).
--
-- People (...-a000-000000000dXX). Ana is the caller unless a step says otherwise.
--   d01 Ana  public
--   d02 Mia  public, mutual follow with Ana
--   d03 Tom  public; Ana follows him, he doesn't follow back (not a friend)
--   d04 Pia  private; approved Ana's follow, doesn't follow Ana
--   d05 Pru  private; follows Ana, Ana doesn't follow her
--   d06 Bo   public, mutual; Ana blocked him
--   d07 Cy   public, mutual; he blocked Ana
--   d08 Sty  public stranger
--   d09 Olu  public, mutual; "Link my nights with friends automatically" is off
--   d0a Kai  public, mutual
--   d0b Lee  public, mutual
--   d0c Noa  public stranger; "Count my nights in trends" is off
-- Each friends scenario has its own date, so nights never mix. Ana's own spot is always
-- 40.7191, -73.9910. Each crowd scenario has its own place a few km away from the others.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(77);

-- People -----------------------------------------------------------------------------------------
create function pg_temp.u(p text) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000000' || p)::uuid $$;

insert into auth.users (id, email)
select pg_temp.u(x), 'deepv' || x || '@test.local'
from unnest(array['d01','d02','d03','d04','d05','d06','d07','d08','d09','d0a','d0b','d0c']) x;

insert into public.invites (id, inviter_id, invitee_id, code_used)
values ('00000000-0000-4000-e000-000000000d01', null, pg_temp.u('d01'), 'DEEPV-ROOT');
insert into public.users (id, username, display_name) values (pg_temp.u('d01'), 'deepv_ana', 'Ana');
insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-000000000' || x)::uuid, pg_temp.u('d01'), pg_temp.u(x), 'DEEPV-TEST'
from unnest(array['d02','d03','d04','d05','d06','d07','d08','d09','d0a','d0b','d0c']) x;
insert into public.users (id, username, display_name) values
  (pg_temp.u('d02'), 'deepv_mia', 'Mia'), (pg_temp.u('d03'), 'deepv_tom', 'Tom'),
  (pg_temp.u('d04'), 'deepv_pia', 'Pia'), (pg_temp.u('d05'), 'deepv_pru', 'Pru'),
  (pg_temp.u('d06'), 'deepv_bo', 'Bo'),   (pg_temp.u('d07'), 'deepv_cy', 'Cy'),
  (pg_temp.u('d08'), 'deepv_sty', 'Sty'), (pg_temp.u('d09'), 'deepv_olu', 'Olu'),
  (pg_temp.u('d0a'), 'deepv_kai', 'Kai'), (pg_temp.u('d0b'), 'deepv_lee', 'Lee'),
  (pg_temp.u('d0c'), 'deepv_noa', 'Noa');
update public.users set is_private = true where id in (pg_temp.u('d04'), pg_temp.u('d05'));
update public.users set auto_link_nights = false where id = pg_temp.u('d09');
-- Everyone counts in trends except Noa, whatever the column's default is.
update public.users set share_in_trends = (id <> pg_temp.u('d0c'))
where id in (select pg_temp.u(x) from unnest(array['d01','d02','d03','d04','d05','d06','d07','d08','d09','d0a','d0b','d0c']) x);

insert into public.follows (follower_id, following_id)
select pg_temp.u(f), pg_temp.u(t)
from (values ('d01','d02'), ('d02','d01'), ('d01','d03'), ('d01','d04'), ('d05','d01'),
             ('d01','d06'), ('d06','d01'), ('d01','d07'), ('d07','d01'),
             ('d01','d09'), ('d09','d01'), ('d01','d0a'), ('d0a','d01'),
             ('d01','d0b'), ('d0b','d01')) v(f, t);

-- Both blocks, with the follows left in place: a block normally removes them, and this checks the
-- RPC's own block rule, not only that side effect.
alter table public.blocks disable trigger blocks_remove_follows;
insert into public.blocks (blocker_id, blocked_id) values
  (pg_temp.u('d01'), pg_temp.u('d06')), (pg_temp.u('d07'), pg_temp.u('d01'));
alter table public.blocks enable trigger blocks_remove_follows;

-- One night with one stop. Returns the stop's id.
create function pg_temp.log(p_user text, p_date text, p_name text, p_minutes integer,
                            p_lat double precision default 40.71912, p_lng double precision default -73.99101,
                            p_visibility text default 'public', p_bucket text default null,
                            p_copy_of uuid default null)
returns uuid language plpgsql as $$
declare
  v_night uuid;
  v_stop  uuid;
begin
  insert into public.nights (user_id, title, person, date, visibility, tagged_from_night_id)
  values (pg_temp.u(p_user), 'Night', '', p_date, p_visibility, p_copy_of)
  returning id into v_night;
  insert into public.stops (night_id, name, category, area, sort_order, time_minutes, latitude, longitude, bucket)
  values (v_night, p_name, 'Drinks', 'LES', 0, p_minutes, p_lat, p_lng, p_bucket)
  returning id into v_stop;
  return v_stop;
end $$;

-- The RPC as someone signed in, with whatever stops are given.
create function pg_temp.call(p_uid text, p_stops jsonb) returns jsonb language plpgsql as $$
declare
  v_me  text := current_user;
  v_out jsonb;
begin
  perform set_config('request.jwt.claims',
                     json_build_object('sub', pg_temp.u(p_uid), 'role', 'authenticated')::text, true);
  set local role authenticated;
  v_out := public.deepvision_signals(p_stops);
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  return v_out;
end $$;

-- One stop to ask about: Ana's spot, 10 PM to 11:30 PM unless given.
create function pg_temp.stop(p_date text, p_from integer default 1320, p_to integer default 1410,
                             p_lat double precision default 40.7191, p_lng double precision default -73.9910,
                             p_key text default 's')
returns jsonb language sql immutable as $$
  select jsonb_build_object('key', p_key, 'lat', p_lat, 'lng', p_lng, 'date', p_date,
                            'from_minutes', p_from, 'to_minutes', p_to) $$;

-- The friends and venue for one stop: { "friends": [...], "venue": {...} }.
create function pg_temp.ask(p_uid text, p_date text, p_from integer default 1320, p_to integer default 1410,
                            p_lat double precision default 40.7191, p_lng double precision default -73.9910)
returns jsonb language sql as $$
  select (pg_temp.call(p_uid, jsonb_build_array(pg_temp.stop(p_date, p_from, p_to, p_lat, p_lng))) -> 0) - 'key' - 'crowd' $$;

-- "Mia,Pia": the suggested friends' names, in the order they came.
create function pg_temp.names(p jsonb) returns text language sql immutable as $$
  select coalesce(string_agg(f ->> 'display_name', ',' order by i), '')
  from jsonb_array_elements(p -> 'friends') with ordinality x(f, i) $$;
create function pg_temp.venue(p jsonb) returns text language sql immutable as $$
  select p #>> '{venue,name}' $$;


-- 1. Who can call it --------------------------------------------------------------------------------
select has_function('public', 'deepvision_signals', array['jsonb'], '1: it exists');
select ok(not has_function_privilege('anon', 'public.deepvision_signals(jsonb)', 'EXECUTE'),
          '1: anon cannot execute it');
select ok(has_function_privilege('authenticated', 'public.deepvision_signals(jsonb)', 'EXECUTE'),
          '1: a signed-in person can');
select ok(not exists (select 1 from pg_proc p, aclexplode(p.proacl) a
                      where p.oid = 'public.deepvision_signals(jsonb)'::regprocedure
                        and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
          '1: PUBLIC cannot execute it');
select ok(not has_function_privilege('authenticated', 'lore_private.deepvision_crowd(uuid, double precision, double precision)', 'EXECUTE')
          and not has_function_privilege('authenticated', 'lore_private.deepvision_friends(double precision, double precision, text, integer, integer)', 'EXECUTE')
          and not has_function_privilege('anon', 'lore_private.deepvision_crowd(uuid, double precision, double precision)', 'EXECUTE')
          and not has_function_privilege('anon', 'lore_private.deepvision_friends(double precision, double precision, text, integer, integer)', 'EXECUTE'),
          '1: the helpers can''t be called from the app: nobody can ask about another viewer');
-- Called as a role with nobody signed in. The error is caught here and read back as postgres: pgTAP's
-- own tables aren't writable by anon.
create function pg_temp.state_as(p_role text) returns text language plpgsql as $$
declare
  v_me    text := current_user;
  v_state text := 'no error';
  -- Built before the role changes: only the RPC itself runs as that role.
  v_stops jsonb := jsonb_build_array(pg_temp.stop('2026-12-01'));
begin
  execute format('set local role %I', p_role);
  begin
    perform public.deepvision_signals(v_stops);
  exception when others then
    v_state := sqlstate;
  end;
  execute format('set local role %I', v_me);
  return v_state;
end $$;
select is(pg_temp.state_as('anon'), '42501', '1: a call as anon is refused');
select is(pg_temp.state_as('authenticated'), '42501', '1: no signed-in user: refused');


-- 2. Friends at the stop: overlap ---------------------------------------------------------------------
select is(pg_temp.ask('d01', '2026-12-01'), '{"friends": [], "venue": null}'::jsonb,
          '2: nobody was there: empty, not an error');

select pg_temp.log('d02', '2026-12-01', 'Attaboy', 1330);
select is(pg_temp.names(pg_temp.ask('d01', '2026-12-01')), 'Mia', '2: a friend at the same spot and time is suggested');
select is(pg_temp.venue(pg_temp.ask('d01', '2026-12-01')), 'Attaboy', '2: ... and her place comes back');
select is(pg_temp.ask('d01', '2026-12-01') #>> '{venue,confident}', 'false',
          '2: one unranked stop with no photo isn''t a confident venue');
select is(pg_temp.ask('d01', '2026-12-01') #>> '{venue,weight}', '2', '2: ... and her vote weighs 2: her own night, nothing more');
select is((select string_agg(k, ',' order by k)
           from jsonb_array_elements(pg_temp.ask('d01', '2026-12-01') -> 'friends') f, jsonb_object_keys(f) k),
          'at_venue,avatar_url,display_name,user_id,username', '2: a friend is who they are and nothing else');
select is((select string_agg(k, ',' order by k) from jsonb_object_keys(pg_temp.ask('d01', '2026-12-01') -> 'venue') k),
          'category,confident,name,people,weight', '2: the venue has no coordinates, distance or time');

-- 111 m north, then 2 hours before she got there, then 2.5 hours after she left.
select is(pg_temp.names(pg_temp.ask('d01', '2026-12-01', 1320, 1410, 40.72012)), '', '2: 111 m away: not suggested');
select is(pg_temp.names(pg_temp.ask('d01', '2026-12-01', 1080, 1200)), '', '2: they came two hours after you left: not suggested');
select is(pg_temp.names(pg_temp.ask('d01', '2026-12-01', 60, 120)), '', '2: you came hours after them: not suggested');
select is(pg_temp.names(pg_temp.ask('d01', '2026-12-01', 1380, null)), 'Mia', '2: they got there under an hour before you: still there');
select is(pg_temp.names(pg_temp.ask('d01', '2026-12-02')), '', '2: another night: not suggested');

-- Either side of midnight is the same night.
select pg_temp.log('d02', '2026-12-03', 'Attaboy', 15);
select is(pg_temp.names(pg_temp.ask('d01', '2026-12-03', 1410, 60)), 'Mia', '2: 12:15 AM is inside 11:30 PM to 1 AM');

-- Arguments that make no sense.
select is(pg_temp.ask('d01', 'last night'), '{"friends": [], "venue": null}'::jsonb, '2: a bad date: empty');
select is(pg_temp.ask('d01', '2026-12-01', 5000, 5100), '{"friends": [], "venue": null}'::jsonb, '2: a bad time: empty');
select is(pg_temp.ask('d01', '2026-12-01', 1320, 1410, 0, 0), '{"friends": [], "venue": null}'::jsonb, '2: 0,0 is no place');
select is(pg_temp.ask('d01', '2026-12-01', 1320, 1410, 91, -73.9910), '{"friends": [], "venue": null}'::jsonb,
          '2: a latitude off the map: empty');


-- 3. Who counts as a friend -------------------------------------------------------------------------------
select pg_temp.log(x, '2026-12-04', 'Attaboy', 1330)
from unnest(array['d03','d04','d05','d06','d07','d08','d09']) x;
select is(pg_temp.names(pg_temp.ask('d01', '2026-12-04')), 'Pia',
          '3: of everyone there, only the private friend who approved you: not a one-sided follow, a private '
          'account you don''t follow, a block either way, a stranger, or someone with linking off');
select is(pg_temp.ask('d01', '2026-12-04') #>> '{venue,people}', '1', '3: ... and nobody else counts towards the venue');
select is(pg_temp.names(pg_temp.ask('d06', '2026-12-04')), '', '3: the person Ana blocked sees nobody either');

-- Blocks, one at a time, both ways round.
select pg_temp.log('d06', '2026-12-05', 'Attaboy', 1330);
select is(pg_temp.names(pg_temp.ask('d01', '2026-12-05')), '', '3: someone you blocked is never suggested');
select pg_temp.log('d07', '2026-12-06', 'Attaboy', 1330);
select is(pg_temp.names(pg_temp.ask('d01', '2026-12-06')), '', '3: someone who blocked you is never suggested');
select pg_temp.log('d01', '2026-12-07', 'Attaboy', 1330);
select is(pg_temp.names(pg_temp.ask('d07', '2026-12-07')) || pg_temp.names(pg_temp.ask('d06', '2026-12-07')), '',
          '3: and you''re never suggested to either of them');
select is(pg_temp.names(pg_temp.ask('d02', '2026-12-07')), 'Ana', '3: ... while a friend does get you');

-- A private account: hidden from a non-follower, there for a follower it approved.
select pg_temp.log('d05', '2026-12-08', 'Attaboy', 1330);
select is(pg_temp.names(pg_temp.ask('d01', '2026-12-08')), '', '3: a private account you don''t follow is hidden');
insert into public.follows (follower_id, following_id) values (pg_temp.u('d01'), pg_temp.u('d05'));
select is(pg_temp.names(pg_temp.ask('d01', '2026-12-08')), 'Pru', '3: once she approves your follow, she''s suggested');

-- Opt-outs and private nights.
select is(pg_temp.names(pg_temp.ask('d09', '2026-12-07')), '', '3: with your own linking setting off, no suggestions');
select pg_temp.log('d02', '2026-12-09', 'Attaboy', 1330, p_visibility => 'private');
select is(pg_temp.names(pg_temp.ask('d01', '2026-12-09')), '', '3: an "Only me" night is never used');
select pg_temp.log('d02', '2026-12-10', 'Attaboy', 1330);
insert into lore_private.left_shared_nights (night_id, user_id)
select n.id, n.user_id from public.nights n where n.user_id = pg_temp.u('d02') and n.date = '2026-12-10';
select is(pg_temp.names(pg_temp.ask('d01', '2026-12-10')), '', '3: a night someone left is never used');


-- 4. The pooled venue ----------------------------------------------------------------------------------------
-- Two bars next door to each other. Mia logged and ranked hers; Kai's is a copy of somebody else's night.
select pg_temp.log('d02', '2026-12-11', 'Attaboy', 1330, p_bucket => 'loved');
select pg_temp.log('d0a', '2026-12-11', 'Corner Tap', 1335, 40.71911, -73.99100,
                   p_copy_of => (select s.night_id from public.stops s join public.nights n on n.id = s.night_id
                                 where n.user_id = pg_temp.u('d08') limit 1));
select is(pg_temp.venue(pg_temp.ask('d01', '2026-12-11')), 'Attaboy',
          '4: the place a friend logged and ranked beats one from a copied night, though that one is nearer');
select is(pg_temp.names(pg_temp.ask('d01', '2026-12-11')), 'Mia,Kai', '4: both were there: the one at the venue first');
select is(pg_temp.ask('d01', '2026-12-11') #>> '{venue,weight}', '3', '4: logged herself and ranked: a vote worth 3');

-- Two friends agree (spelled differently), one doesn't.
select pg_temp.log('d02', '2026-12-12', 'Attaboy', 1330);
select pg_temp.log('d0a', '2026-12-12', ' attaboy ', 1340);
select pg_temp.log('d0b', '2026-12-12', 'Corner Tap', 1335, p_bucket => 'fine');
select is(pg_temp.ask('d01', '2026-12-12') -> 'venue' ->> 'people', '2', '4: two friends at one place outweigh one at another');
select is(pg_temp.ask('d01', '2026-12-12') #>> '{venue,confident}', 'true', '4: ... and two people is confident');
select is(pg_temp.ask('d01', '2026-12-12') #>> '{venue,weight}', '2',
          '4: the weight is the best single vote, not the sum: nobody there both logged and ranked it');

-- A straight tie.
select pg_temp.log('d02', '2026-12-13', 'Attaboy', 1330);
select pg_temp.log('d0a', '2026-12-13', 'Corner Tap', 1330);
select ok(pg_temp.venue(pg_temp.ask('d01', '2026-12-13')) is null
          and pg_temp.names(pg_temp.ask('d01', '2026-12-13')) = 'Kai,Mia',
          '4: friends who disagree evenly are no consensus, and are still both suggested');

-- A photo of hers on a stop she logged and ranked: the strongest vote there is.
select pg_temp.log('d02', '2026-12-14', 'Attaboy', 1330, p_bucket => 'loved');
insert into public.night_photos (night_id, user_id, stop_id, url)
select s.night_id, pg_temp.u('d02'), s.id, 'https://example.test/deepv/' || s.id || '.jpg'
from public.stops s join public.nights n on n.id = s.night_id
where n.user_id = pg_temp.u('d02') and n.date = '2026-12-14';
select is(pg_temp.ask('d01', '2026-12-14') -> 'venue', '{"name": "Attaboy", "category": "Drinks", "people": 1, "confident": true, "weight": 4}'::jsonb,
          '4: one friend who logged, ranked and photographed it: confident alone, at full weight');


-- 5. A whole night in one call ------------------------------------------------------------------------------
create temporary table deepv_night on commit drop as
select pg_temp.call('d01', jsonb_build_array(
         pg_temp.stop('2026-12-01', p_key => 'first'),
         pg_temp.stop('2026-12-02', p_key => 'second'),
         pg_temp.stop('2026-12-11', p_key => 'third'))) as answer;
select is((select jsonb_array_length(answer) from deepv_night), 3, '5: three stops asked, three answered');
select is((select string_agg(e ->> 'key', ',' order by i) from deepv_night, jsonb_array_elements(answer) with ordinality x(e, i)),
          'first,second,third', '5: in the order asked, each under its own key');
select is((select string_agg(coalesce(e #>> '{venue,name}', '-'), ',' order by i)
           from deepv_night, jsonb_array_elements(answer) with ordinality x(e, i)),
          'Attaboy,-,Attaboy', '5: each stop gets its own answer');
select is((select string_agg(k, ',' order by k) from deepv_night, jsonb_object_keys(answer -> 0) k),
          'crowd,friends,key,venue', '5: an answer is its key, the crowd, the friends and the venue');

select is(jsonb_array_length(pg_temp.call('d01', (select jsonb_agg(pg_temp.stop('2026-12-01', p_key => 'k' || g))
                                                  from generate_series(1, 15) g))), 12,
          '5: only the first 12 stops are answered');
select is(pg_temp.call('d01', null), '[]'::jsonb, '5: no stops: an empty list');
select is(pg_temp.call('d01', '{"key": "s"}'::jsonb), '[]'::jsonb, '5: not a list: an empty list');
select is(pg_temp.call('d01', '[]'::jsonb), '[]'::jsonb, '5: an empty list: an empty list');
select is(pg_temp.call('d01', '[7, "x", {"lat": 40.7191, "lng": -73.991}, {"key": ""}, {"key": 5}]'::jsonb), '[]'::jsonb,
          '5: entries that aren''t stops, or have no key, are skipped');
select is(pg_temp.call('d01', '[{"key": "odd", "lat": "north", "lng": 1e400, "date": 20261201, "from_minutes": 1320.5}]'::jsonb),
          '[{"key": "odd", "crowd": [], "friends": [], "venue": null}]'::jsonb,
          '5: a stop that makes no sense gets the empty answer, not an error');
select is(pg_temp.call('d01', jsonb_build_array(pg_temp.stop('2026-12-01') - 'to_minutes')) #>> '{0,venue,name}', 'Attaboy',
          '5: when you left is optional');
select is(pg_temp.call('d01', jsonb_build_array(pg_temp.stop('2026-12-01') || '{"to_minutes": "late"}'::jsonb)) #> '{0,friends}',
          '[]'::jsonb, '5: a leaving time that isn''t a number: no friends rather than a guess');


-- 6. The crowd around a stop --------------------------------------------------------------------------------
-- Stored Explore visits, written straight in (the hourly refresh has its own tests in
-- explore_v2.sql). Each is on its own night, settled long enough ago to count.
create temporary sequence deepv_day;
create function pg_temp.visit(p_user text, p_place text, p_lat double precision, p_lng double precision,
                              p_visibility text default 'public', p_copy_of uuid default null,
                              p_settled interval default '5 hours', p_category text default 'Drinks')
returns uuid language plpgsql as $$
declare
  v_night uuid;
begin
  insert into public.nights (user_id, title, person, date, visibility, tagged_from_night_id)
  values (pg_temp.u(p_user), 'Crowd night', '', to_char(date '2026-06-01' + nextval('deepv_day')::integer, 'YYYY-MM-DD'),
          p_visibility, p_copy_of)
  returning id into v_night;
  insert into lore_private.explore_visits (night_id, pos, place_id, spot_name, spot_area, spot_category, lat, lng,
                                           cell_lat, cell_lng, happened_at, settled_at, refreshed_at)
  values (v_night, 1, md5(p_place), p_place, 'Testville', p_category, p_lat, p_lng, p_lat, p_lng,
          now() - interval '10 days', now() - p_settled, now());
  return v_night;
end $$;

-- The crowd list for one spot, as someone.
create function pg_temp.crowd(p_uid text, p_lat double precision, p_lng double precision) returns jsonb language sql as $$
  select pg_temp.call(p_uid, jsonb_build_array(pg_temp.stop('2026-01-01', 1320, 1410, p_lat, p_lng))) #> '{0,crowd}' $$;
create function pg_temp.spots(p jsonb) returns text language sql immutable as $$
  select coalesce(string_agg(e ->> 'name', ',' order by i), '') from jsonb_array_elements(p) with ordinality x(e, i) $$;

-- 6a. Three other people on three nights: listed. Mia is Ana's friend; Tom and Sty aren't.
select pg_temp.visit(x, 'The Long Bar', 41.000, -73.000) from unnest(array['d02','d03','d08']) x;
select is(pg_temp.crowd('d01', 41.0003, -73.0002),
          '[{"name": "The Long Bar", "category": "Drinks", "latitude": 41, "longitude": -73, "strength": 1, "friends": 1}]'::jsonb,
          '6: a place three other people logged is listed, with a bucket and how many are friends');
select is((select string_agg(k, ',' order by k) from jsonb_object_keys(pg_temp.crowd('d01', 41.0003, -73.0002) -> 0) k),
          'category,friends,latitude,longitude,name,strength', '6: a place is its name and bucket: never who, when or how many');
select is(pg_temp.crowd('d08', 41.0003, -73.0002), '[]'::jsonb,
          '6: your own night doesn''t count: for one of the three, only two others were there');
select is(pg_temp.crowd('d01', 41.0040, -73.0002), '[]'::jsonb, '6: 400 m away is not around the stop');
select is(pg_temp.crowd('d0a', 41.0003, -73.0002) #>> '{0,friends}', '0', '6: for someone with no friends among them, friends is 0');

-- 6b. Only two people: not enough.
select pg_temp.visit(x, 'Two Stools', 41.100, -73.000) from unnest(array['d02','d03']) x;
select is(pg_temp.crowd('d01', 41.1001, -73.0001), '[]'::jsonb, '6: two people is under the minimum of three');

-- 6c. One group's night out: three people, one outing ("Rank it too" copies).
select pg_temp.visit('d02', 'One Big Night', 41.200, -73.000);
select pg_temp.visit(x, 'One Big Night', 41.200, -73.000,
                     p_copy_of => (select v.night_id from lore_private.explore_visits v where v.spot_name = 'One Big Night' limit 1))
from unnest(array['d03','d08']) x;
select is(pg_temp.crowd('d01', 41.2001, -73.0001), '[]'::jsonb, '6: three people on one shared night is one outing: not listed');

-- 6d. Blocks, either way, take people out of the count.
select pg_temp.visit(x, 'Block Party', 41.300, -73.000) from unnest(array['d03','d08','d06','d07']) x;
select is(pg_temp.crowd('d01', 41.3001, -73.0001), '[]'::jsonb,
          '6: someone you blocked and someone who blocked you don''t count: two left, not listed');
select is(pg_temp.spots(pg_temp.crowd('d02', 41.3001, -73.0001)), 'Block Party', '6: ... while for Mia all four count');

-- 6e. Private accounts, people who opted out of trends, and "Only me" nights never count.
select pg_temp.visit(x, 'Quiet Room', 41.400, -73.000) from unnest(array['d03','d08','d04']) x;
select is(pg_temp.crowd('d01', 41.4001, -73.0001), '[]'::jsonb, '6: a private account doesn''t count, even one that approved you');
select pg_temp.visit(x, 'Opt Out Inn', 41.500, -73.000) from unnest(array['d03','d08','d0c']) x;
select is(pg_temp.crowd('d01', 41.5001, -73.0001), '[]'::jsonb, '6: someone with "Count my nights in trends" off doesn''t count');
select pg_temp.visit(x, 'Only Me Bar', 41.600, -73.000) from unnest(array['d03','d08']) x;
select pg_temp.visit('d0a', 'Only Me Bar', 41.600, -73.000, p_visibility => 'private');
select is(pg_temp.crowd('d01', 41.6001, -73.0001), '[]'::jsonb, '6: an "Only me" night doesn''t count');

-- 6f. Too fresh: a stop under three hours old could say where someone is right now.
select pg_temp.visit(x, 'Just Now', 41.700, -73.000) from unnest(array['d02','d03']) x;
select pg_temp.visit('d08', 'Just Now', 41.700, -73.000, p_settled => '1 hour');
select is(pg_temp.crowd('d01', 41.7001, -73.0001), '[]'::jsonb, '6: a stop under three hours old doesn''t count yet');

-- 6g. Busier places come first, as a bucket. Six people is strength 2.
select pg_temp.visit(x, 'Packed House', 41.8010, -73.000) from unnest(array['d02','d03','d08','d09','d0a','d0b']) x;
select pg_temp.visit(x, 'Near And Quiet', 41.8000, -73.000) from unnest(array['d02','d03','d08']) x;
select is(pg_temp.spots(pg_temp.crowd('d01', 41.8001, -73.0001)), 'Packed House,Near And Quiet',
          '6: the busier place first, though the other is nearer');
select is(pg_temp.crowd('d01', 41.8001, -73.0001) #>> '{0,strength}', '2', '6: six people is strength 2, not a count');
select is(pg_temp.crowd('d01', 41.8001, -73.0001) #>> '{0,friends}', '2', '6: four friends among them reads as 2: "two or more"');

-- 6h. The crowd doesn't depend on the linking setting, and each stop of a night gets its own.
select is(pg_temp.spots(pg_temp.crowd('d09', 41.0003, -73.0002)), 'The Long Bar',
          '6: with linking off there are no friends to suggest, but the crowd''s places still come');
select is((select string_agg(pg_temp.spots(e -> 'crowd'), '|' order by i)
           from jsonb_array_elements(pg_temp.call('d01', jsonb_build_array(
                  pg_temp.stop('2026-01-01', 1320, 1410, 41.0003, -73.0002, 'a'),
                  pg_temp.stop('2026-01-01', 1320, 1410, 41.1001, -73.0001, 'b'),
                  pg_temp.stop('2026-01-01', 1320, 1410, 41.8001, -73.0001, 'c')))) with ordinality x(e, i)),
          'The Long Bar||Packed House,Near And Quiet', '6: three stops, three crowds, one call');

-- 6i. At most eight places for a stop.
select pg_temp.visit(x, 'Strip ' || g, 41.900 + g * 0.0001, -73.000)
from unnest(array['d02','d03','d08']) x, generate_series(1, 10) g;
select is(jsonb_array_length(pg_temp.crowd('d01', 41.9005, -73.0001)), 8, '6: at most eight places come back for a stop');


-- 7. Read-only ------------------------------------------------------------------------------------------------
select ok(not exists (select 1 from public.night_tags t where t.tagged_by = pg_temp.u('d01'))
          and not exists (select 1 from public.stops s join public.nights n on n.id = s.night_id
                          where n.user_id = pg_temp.u('d02') and s.linked_group_id is not null),
          '7: asking writes nothing: nobody was tagged and no stop was linked');
select is((select p.provolatile::text from pg_proc p where p.oid = 'public.deepvision_signals(jsonb)'::regprocedure), 's',
          '7: the function is STABLE: it cannot write');

select * from finish();
rollback;
