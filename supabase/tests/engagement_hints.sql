-- supabase/tests/engagement_hints.sql
--
-- pgTAP tests for supabase/migrations/20261212200100_engagement_hints_stay_in.sql: hints and trends (held file).
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after
-- every file in supabase/migrations is applied there (including 20261212200000 and 20261212200100):
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/engagement_hints.sql
-- It is one transaction: it inserts throwaway users, nights and blocks, runs the
-- engagement job, and the final ROLLBACK undoes all of it. The fixture is the same
-- in the engagement test files, so each file runs on its own.
--
-- What it checks (33): share_in_trends defaults on, is the owner's to change,
-- and turning it off hides trend hints at once (friends_out stays);
-- friends_out counts only readable nights (not a friend's private night, not a
-- blocked author), never names, and carries the night ids it counted; trends: a
-- 5-person private-input venue is named with its count, a 3-person
-- private-input neighborhood shows no venue and no count, a group where the
-- viewer follows 2 of 3 people is hidden from them, an opted-out person and a
-- person who blocked the viewer never count, a 2-person public-night venue is
-- named without a count, cold-start friends_favorite and popular, the
-- geographic filter, raising trend_min_people_private by a row update; no hint
-- text names a person or a time; payloads carry only place fields;
-- trend_impact counts distinct people reached and never across a block;
-- user_hints and trend_reach are closed to other users.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local client_min_messages = warning;

-- The fixture prints nothing (only TAP lines reach pg_prove).
\o /dev/null
-- Fixture (fixed uuids, throwaway; the final ROLLBACK undoes all of it).
-- People. v is the main viewer.
--   v  Vic      the viewer; logged in the West Village 3 days ago
--   f1 Sam      v follows; follows v back (mutual)
--   f2 Ben      v follows
--   f3 Pria     private account, v follows (accepted)
--   p  Pat      private account, v does not follow
--   b  Bo       v blocks b
--   bb Bea      blocks v
--   c  Kemi     public, not followed; tagged v on her night "Halloween"
--   n  Nora     tagged on f1's and f2's nights (out with Sam and Ben)
--   h  Hana     followed by f1, f2 and f3 (3 mutual friends)
--   q  Quinn    private; v has a pending follow request to q
--   s1..s7      strangers (public accounts) who loved places
--   o  Olly     stranger with share_in_trends off
--   x  Xan      follows only f1; no history
--   w  Wren     share_in_trends off; follows f1 and f2
--   z  Zed      lives in Los Angeles; follows no one
insert into auth.users (id, email)
select ('00000000-0000-4000-a000-00000000e' || lpad(to_hex(i), 3, '0'))::uuid, 'eng-' || i || '@test.local'
from generate_series(1, 23) as i;

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-00000000e' || lpad(to_hex(i), 3, '0'))::uuid, null,
       ('00000000-0000-4000-a000-00000000e' || lpad(to_hex(i), 3, '0'))::uuid, 'ENGAGE-TEST'
from generate_series(1, 23) as i
where not exists (select 1 from public.invites x
                  where x.invitee_id = ('00000000-0000-4000-a000-00000000e' || lpad(to_hex(i), 3, '0'))::uuid);

insert into public.users (id, username, display_name, is_private) values
  ('00000000-0000-4000-a000-00000000e001', 'test_eng_vic',   'Vic',        false),
  ('00000000-0000-4000-a000-00000000e002', 'test_eng_sam',   'Sam Okafor', false),
  ('00000000-0000-4000-a000-00000000e003', 'test_eng_ben',   'Ben Lee',    false),
  ('00000000-0000-4000-a000-00000000e004', 'test_eng_pria',  'Pria',       true),
  ('00000000-0000-4000-a000-00000000e005', 'test_eng_pat',   'Pat',        true),
  ('00000000-0000-4000-a000-00000000e006', 'test_eng_bo',    'Bo',         false),
  ('00000000-0000-4000-a000-00000000e007', 'test_eng_bea',   'Bea',        false),
  ('00000000-0000-4000-a000-00000000e008', 'test_eng_kemi',  'Kemi',       false),
  ('00000000-0000-4000-a000-00000000e009', 'test_eng_nora',  'Nora',       false),
  ('00000000-0000-4000-a000-00000000e00a', 'test_eng_hana',  'Hana',       false),
  ('00000000-0000-4000-a000-00000000e00b', 'test_eng_quinn', 'Quinn',      true),
  ('00000000-0000-4000-a000-00000000e00c', 'test_eng_s1',    'Stranger1',  false),
  ('00000000-0000-4000-a000-00000000e00d', 'test_eng_s2',    'Stranger2',  false),
  ('00000000-0000-4000-a000-00000000e00e', 'test_eng_s3',    'Stranger3',  false),
  ('00000000-0000-4000-a000-00000000e00f', 'test_eng_s4',    'Stranger4',  false),
  ('00000000-0000-4000-a000-00000000e010', 'test_eng_s5',    'Stranger5',  false),
  ('00000000-0000-4000-a000-00000000e011', 'test_eng_s6',    'Stranger6',  false),
  ('00000000-0000-4000-a000-00000000e012', 'test_eng_s7',    'Stranger7',  false),
  ('00000000-0000-4000-a000-00000000e013', 'test_eng_olly',  'Olly',       false),
  ('00000000-0000-4000-a000-00000000e014', 'test_eng_xan',   'Xan',        false),
  ('00000000-0000-4000-a000-00000000e015', 'test_eng_wren',  'Wren',       false),
  ('00000000-0000-4000-a000-00000000e016', 'test_eng_zed',   'Zed',        false),
  ('00000000-0000-4000-a000-00000000e017', 'test_eng_spare', 'Spare',      false);
update public.users set share_in_trends = false
where id in ('00000000-0000-4000-a000-00000000e013', '00000000-0000-4000-a000-00000000e015');

-- Short names for the rest of the file.
create temp table u (k text primary key, id uuid) on commit drop;
insert into u values
  ('v', '00000000-0000-4000-a000-00000000e001'), ('f1', '00000000-0000-4000-a000-00000000e002'),
  ('f2', '00000000-0000-4000-a000-00000000e003'), ('f3', '00000000-0000-4000-a000-00000000e004'),
  ('p', '00000000-0000-4000-a000-00000000e005'), ('b', '00000000-0000-4000-a000-00000000e006'),
  ('bb', '00000000-0000-4000-a000-00000000e007'), ('c', '00000000-0000-4000-a000-00000000e008'),
  ('n', '00000000-0000-4000-a000-00000000e009'), ('h', '00000000-0000-4000-a000-00000000e00a'),
  ('q', '00000000-0000-4000-a000-00000000e00b'), ('s1', '00000000-0000-4000-a000-00000000e00c'),
  ('s2', '00000000-0000-4000-a000-00000000e00d'), ('s3', '00000000-0000-4000-a000-00000000e00e'),
  ('s4', '00000000-0000-4000-a000-00000000e00f'), ('s5', '00000000-0000-4000-a000-00000000e010'),
  ('s6', '00000000-0000-4000-a000-00000000e011'), ('s7', '00000000-0000-4000-a000-00000000e012'),
  ('o', '00000000-0000-4000-a000-00000000e013'), ('x', '00000000-0000-4000-a000-00000000e014'),
  ('w', '00000000-0000-4000-a000-00000000e015'), ('z', '00000000-0000-4000-a000-00000000e016');
grant select on u to authenticated;
create or replace function pg_temp.uid(p text) returns uuid language sql stable as $$ select id from u where k = p $$;
-- A time zone where it is daytime now (8:00-16:59), so the morning-only hints show.
select set_config('engage.tz', (
  select z from unnest(array['UTC', 'America/New_York', 'America/Los_Angeles', 'Pacific/Honolulu',
                             'Asia/Dubai', 'Asia/Kolkata', 'Asia/Tokyo', 'Australia/Sydney',
                             'Europe/Berlin', 'America/Sao_Paulo']) as z
  where extract(hour from now() at time zone z) between 8 and 16
  limit 1), true);
create or replace function pg_temp.tz() returns text language sql stable as $$ select current_setting('engage.tz') $$;
create or replace function pg_temp.d(p_days int) returns text language sql stable as
  $$ select to_char(((now() at time zone pg_temp.tz()) - interval '7 hours')::date - p_days, 'YYYY-MM-DD') $$;
grant execute on function pg_temp.uid(text), pg_temp.d(int), pg_temp.tz() to authenticated;

-- Follows (inserted as postgres, as accept_follow_request would).
insert into public.follows (follower_id, following_id)
select pg_temp.uid(a), pg_temp.uid(b) from (values
  ('v', 'f1'), ('v', 'f2'), ('v', 'f3'), ('v', 'b'), ('f1', 'v'),
  ('f1', 'h'), ('f2', 'h'), ('f3', 'h'),
  ('x', 'f1'), ('w', 'f1'), ('w', 'f2')) as t(a, b);
insert into public.follow_requests (requester_id, target_id) values (pg_temp.uid('v'), pg_temp.uid('q'));

-- Nights. pg_temp.d(1) is last night (UTC, 7 AM cutoff); d(k) is k-1 nights before it.
create temp table nt (k text primary key, id uuid) on commit drop;
grant select on nt to authenticated;
create or replace function pg_temp.nid(p text) returns uuid language sql stable as $$ select id from nt where k = p $$;
grant execute on function pg_temp.nid(text) to authenticated;
create or replace function pg_temp.night(p_key text, p_owner text, p_title text, p_days int,
                                         p_vis text default 'public', p_bucket text default null)
returns uuid language plpgsql as $$
declare v_id uuid := gen_random_uuid();
begin
  insert into public.nights (id, user_id, title, person, date, visibility, bucket, created_at)
  values (v_id, pg_temp.uid(p_owner), p_title, '', pg_temp.d(p_days), p_vis, p_bucket,
          now() - make_interval(hours => greatest(p_days - 1, 0) * 24 + 10));
  insert into nt values (p_key, v_id);
  return v_id;
end $$;
create or replace function pg_temp.stop(p_night text, p_name text, p_area text, p_lat float8, p_lng float8,
                                        p_bucket text default null, p_star boolean default false)
returns void language sql as $$
  insert into public.stops (night_id, name, category, area, latitude, longitude, bucket, highlight)
  values (pg_temp.nid(p_night), p_name, 'drinks', p_area, p_lat, p_lng, p_bucket, p_star);
$$;
create or replace function pg_temp.tag(p_night text, p_who text) returns void language sql as $$
  insert into public.night_tags (night_id, tagged_user_id, tagged_by)
  select n.id, pg_temp.uid(p_who), n.user_id from public.nights n where n.id = pg_temp.nid(p_night);
$$;

select pg_temp.night('v_home', 'v', 'Home turf', 3);
select pg_temp.stop('v_home', 'Cafe Home', 'West Village, NY', 40.7350, -74.0030, 'fine');
select pg_temp.night('c_hal', 'c', 'Halloween', 5);
select pg_temp.tag('c_hal', 'v');
select pg_temp.night('f1_last', 'f1', 'Karaoke for Kemi', 1, 'public', 'loved');
select pg_temp.stop('f1_last', 'Nom Wah', 'Chinatown, NY', 40.7144, -73.9982, 'loved', true);
insert into public.night_photos (night_id, user_id, url) values (pg_temp.nid('f1_last'), pg_temp.uid('f1'), 'test/f1/1.jpg');
select pg_temp.tag('f1_last', 'n');
select pg_temp.tag('f1_last', 'f2');
-- b (whom v blocks) is tagged on f1's night: v must never see that tag.
select pg_temp.tag('f1_last', 'b');
select pg_temp.night('f1_old', 'f1', 'Jazz at Smalls', 10);
select pg_temp.tag('f1_old', 'v');
select pg_temp.tag('f1_old', 'f2');
select pg_temp.night('v_out', 'v', 'Out with Sam', 6);
select pg_temp.tag('v_out', 'f1');
-- p (private account v doesn't follow) tagged v; s7 tagged v on a private night.
-- v can read neither, so neither title may ever reach v.
select pg_temp.night('p_tag', 'p', 'Pat secret party', 6);
select pg_temp.tag('p_tag', 'v');
select pg_temp.night('s7_hidden', 's7', 'Hidden night', 6, 'private');
select pg_temp.tag('s7_hidden', 'v');
select pg_temp.night('f2_n1', 'f2', 'Dumplings', 4);
select pg_temp.stop('f2_n1', 'Nom Wah', 'Chinatown, NY', 40.7144, -73.9982, 'loved');
select pg_temp.tag('f2_n1', 'n');
select pg_temp.night('f2_priv', 'f2', 'Secret night', 1, 'private');
select pg_temp.night('f3_n1', 'f3', 'Pria public night', 2);
select pg_temp.night('p_n1', 'p', 'Pat night', 2);
select pg_temp.night('b_last', 'b', 'Bo night', 1);
select pg_temp.night('bb_n1', 'bb', 'Bea night', 2);
select pg_temp.night('z_home', 'z', 'LA night', 3);
select pg_temp.stop('z_home', 'Home LA', 'Los Angeles, CA', 34.0500, -118.2500, 'fine');

-- Trend input.
-- Venue A, Bar Pisellino (West Village): s1..s5 private nights, plus o (opted out)
-- and bb (blocks v). For v: 5 people, all unfollowed -> venue named, count 5.
select pg_temp.night('a_' || k, k, 'A night', 3, 'private') from unnest(array['s1','s2','s3','s4','s5','o','bb']) k;
select pg_temp.stop('a_' || k, 'Bar Pisellino', 'West Village, NY', 40.7340, -74.0040, 'loved')
from unnest(array['s1','s2','s3','s4','s5','o','bb']) k;
-- Area B, Fort Greene: s6, s7 (private nights) and p (private account) -> 3 people,
-- all unfollowed by v -> neighborhood only, no count; v never logged there.
select pg_temp.night('b_' || k, k, 'B night', 4, 'private') from unnest(array['s6','s7']) k;
select pg_temp.night('b_p', 'p', 'B night', 4);
select pg_temp.stop('b_' || k, 'Spot ' || k, 'Fort Greene, NY', 40.6900 + i * 0.001, -73.9750, 'loved')
from unnest(array['s6','s7','p']) with ordinality as t(k, i);
-- Area C, Chelsea: f1, f2 and s1 private nights. For v only 1 of 3 is unfollowed:
-- no trend. For x (follows only f1) 2 are unfollowed: a Chelsea trend.
select pg_temp.night('c_' || k, k, 'C night', 2, 'private') from unnest(array['f1','f2','s1']) k;
select pg_temp.stop('c_' || k, 'Chelsea spot ' || k, 'Chelsea, NY', 40.7465 + i * 0.001, -74.0014, 'loved')
from unnest(array['f1','f2','s1']) with ordinality as t(k, i);
-- Venue D, Taco Spot (Los Angeles): s2, s3 public nights 20 days ago -> Popular for z only.
select pg_temp.night('d_' || k, k, 'D night', 20) from unnest(array['s2','s3']) k;
select pg_temp.stop('d_' || k, 'Taco Spot', 'Los Angeles, CA', 34.0510, -118.2510, 'loved')
from unnest(array['s2','s3']) k;

-- Blocks last (as in real life: the block trigger removes follows between them).
insert into public.blocks (blocker_id, blocked_id) values
  (pg_temp.uid('v'), pg_temp.uid('b')),
  (pg_temp.uid('bb'), pg_temp.uid('v'));

-- Everyone the job should refresh has opened the app lately.
insert into lore_private.engagement_seen (user_id, seen_at) select id, now() from u on conflict do nothing;

-- Run as a signed-in user: pg_temp.login('v') then plain SQL, then pg_temp.logout().
create or replace function pg_temp.login(p text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', coalesce(pg_temp.uid(p)::text, ''), true);
  perform set_config('request.jwt.claims',
                     json_build_object('sub', pg_temp.uid(p), 'role', 'authenticated')::text, true);
  set local role authenticated;
end $$;
create or replace function pg_temp.logout() returns void language plpgsql as $$
begin
  reset role;
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claims', '', true);
end $$;
grant execute on function pg_temp.login(text), pg_temp.logout() to authenticated;
-- Does this statement fail with this SQLSTATE when run as role p_role (as user p_user)?
create or replace function pg_temp.refused(p_role text, p_user text, p_sql text, p_state text default '42501')
returns boolean language plpgsql as $$
declare v_ok boolean := false;
begin
  begin
    if p_user is not null then
      perform set_config('request.jwt.claim.sub', pg_temp.uid(p_user)::text, true);
      perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.uid(p_user), 'role', p_role)::text, true);
    end if;
    execute format('set local role %I', p_role);
    execute p_sql;
  exception when others then
    v_ok := (sqlstate = p_state);
  end;
  reset role;
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claims', '', true);
  return v_ok;
end $$;

-- Probe tables, filled as signed-in users, checked as postgres.
create temp table got_hint (who text, step text, kind text, title text, subtitle text, place_name text,
                            neighborhood text, count integer, night_date text, payload jsonb) on commit drop;
create temp table got_misc (what text, n bigint) on commit drop;
grant all on got_hint, got_misc to authenticated;

-- 2. Run the job ------------------------------------------------------------------
update public.algo_params set value = 5 where key in ('trend_hints_max', 'new_neighborhood_hints_max');
insert into got_misc select 'refreshed', lore_private.refresh_engagement();
create temp table dump_hints on commit drop as select * from public.user_hints;

select pg_temp.login('v');
insert into got_hint select 'v', 'first', h.* from public.my_hints(pg_temp.tz()) h;
insert into got_misc select 'v_reads_other_hints', count(*) from public.user_hints where user_id <> pg_temp.uid('v');
insert into got_misc select 'v_impact', public.trend_impact();
insert into got_misc select 'v_params', count(*) from public.algo_params;
select pg_temp.logout();
select pg_temp.login('x');
insert into got_hint select 'x', 'first', h.* from public.my_hints(pg_temp.tz()) h;
select pg_temp.logout();
select pg_temp.login('w');
insert into got_hint select 'w', 'first', h.* from public.my_hints(pg_temp.tz()) h;
select pg_temp.logout();
select pg_temp.login('z');
insert into got_hint select 'z', 'first', h.* from public.my_hints(pg_temp.tz()) h;
select pg_temp.logout();
select pg_temp.login('s1');
insert into got_misc select 's1_impact', public.trend_impact();
select pg_temp.logout();
select pg_temp.login('o');
insert into got_misc select 'o_impact', public.trend_impact();
select pg_temp.logout();
select pg_temp.login('bb');
insert into got_misc select 'bb_impact', public.trend_impact();
select pg_temp.logout();

-- 3. Opt-out is reciprocal at once, before any refresh ------------------------------
select pg_temp.login('v');
update public.users set share_in_trends = false where id = pg_temp.uid('v');
with x as (update public.users set share_in_trends = false where id = pg_temp.uid('s1') returning 1)
insert into got_misc select 'v_updates_other_share', count(*) from x;
insert into got_hint select 'v', 'opted_out', h.* from public.my_hints(pg_temp.tz()) h;
update public.users set share_in_trends = true where id = pg_temp.uid('v');
select pg_temp.logout();

-- 4. Raising a threshold is one row update -----------------------------------------
update public.algo_params set value = 5 where key = 'trend_min_people_private';
select lore_private.refresh_engagement();
select pg_temp.login('v');
insert into got_hint select 'v', 'raised', h.* from public.my_hints(pg_temp.tz()) h;
select pg_temp.logout();

\o
select plan(33);

-- algo_params and share_in_trends
select ok(pg_temp.refused('authenticated', 'v', $$update public.algo_params set value = 99 where key = 'trend_venue_min_people'$$),
          '2: authenticated cannot change the trend thresholds');
select is((select share_in_trends from public.users where id = pg_temp.uid('s2')), true, '2: share_in_trends defaults to true');
select is((select n from got_misc where what = 'v_updates_other_share'), 0::bigint, '2: a user cannot change someone else''s share_in_trends');
select is((select share_in_trends from public.users where id = pg_temp.uid('v')), true, '2: v turned its own share_in_trends off and on again');

-- friends_out
select is((select count from got_hint where who = 'v' and step = 'first' and kind = 'friends_out'), 1,
          '3: friends_out counts 1 friend (not f2''s private night, not blocked b, not v)');
select is((select title from got_hint where who = 'v' and step = 'first' and kind = 'friends_out'), '1 friend went out last night',
          '3: friends_out says "1 friend", no names');
select is((select payload->'night_ids' from got_hint where who = 'v' and step = 'first' and kind = 'friends_out'),
          jsonb_build_array(pg_temp.nid('f1_last')), '3: friends_out carries exactly the night it counted');
select is((select night_date from got_hint where who = 'v' and step = 'first' and kind = 'friends_out'), pg_temp.d(1),
          '3: friends_out is about last night in the caller''s time zone');

-- Trends for v
select is((select place_name || ' / ' || count || ' / ' || subtitle from got_hint
           where who = 'v' and step = 'first' and kind = 'trend' and payload->>'level' = 'venue'),
          'Bar Pisellino / 5 / 5 people loved it lately',
          '4: venue trend: 5 people from private nights, not opted-out o, not bb who blocked v');
select is((select title from got_hint where who = 'v' and step = 'first' and place_name = 'Bar Pisellino'),
          'Trending in West Village, NY', '4: the venue trend names its neighborhood');
select is((select coalesce(place_name, '-') || ' / ' || coalesce(count::text, 'null') || ' / ' || subtitle from got_hint
           where who = 'v' and step = 'first' and neighborhood = 'Fort Greene, NY'),
          '- / null / A few people loved a spot there lately',
          '4: 3 people (private input) in Fort Greene: neighborhood only, no venue, no count');
select is((select kind from got_hint where who = 'v' and step = 'first' and neighborhood = 'Fort Greene, NY'),
          'new_neighborhood', '4: an area v never logged is a new neighborhood');
select ok(not exists (select 1 from got_hint where who = 'v' and neighborhood = 'Chelsea, NY'),
          '4: Chelsea (2 of its 3 people followed by v) is not shown to v');
select ok(not exists (select 1 from got_hint where payload->>'level' = 'area' and payload ? 'latitude'),
          '4: a neighborhood trend carries no coordinates');
select is((select place_name || ' / ' || coalesce(count::text, 'null') || ' / ' || (payload->>'source') from got_hint
           where who = 'v' and step = 'first' and neighborhood = 'Chinatown, NY'),
          'Nom Wah / null / public', '4: 2 people on public nights may name the venue, without an exact count');
select ok(not exists (select 1 from got_hint h, public.users us
                      where h.who in ('v', 'x', 'w', 'z')
                        and us.id in (select id from u)
                        and concat_ws(' ', h.title, h.subtitle, h.place_name, h.neighborhood, h.payload::text)
                            ~* ('\m(' || us.username || '|' || regexp_replace(us.display_name, '\s.*', '') || ')\M')),
          '4: no hint text names any person');
select ok(not exists (select 1 from got_hint h
                      where concat_ws(' ', h.title, h.subtitle, h.place_name, h.neighborhood)
                            ~* '(\d{1,2}(:\d{2})? ?(am|pm)|\d{1,2}:\d{2}|tonight|yesterday at)'),
          '4: no hint text carries a time');
select ok(not exists (select 1 from got_hint h, jsonb_object_keys(h.payload) k
                      where k not in ('level', 'source', 'window', 'place_key', 'latitude', 'longitude', 'night_ids')),
          '4: hint payloads carry only place fields (and friends_out night ids)');

-- Trends for x, w, z
select is((select count from got_hint where who = 'x' and place_name = 'Bar Pisellino'), 6,
          '5: x (not blocked by bb) counts bb too: 6 people');
select is((select count(*) from got_hint where who = 'x' and neighborhood = 'Chelsea, NY' and place_name is null), 1::bigint,
          '5: Chelsea passes for x, who follows only 1 of its 3 people');
select is((select string_agg(kind, ',' order by kind) from got_hint where who = 'w'), 'friends_favorite,friends_out',
          '5: opted-out w gets no trend, new_neighborhood or popular hint, only friends_favorite');
select is((select place_name || ' / ' || count || ' / ' || subtitle from got_hint where who = 'w' and kind = 'friends_favorite'),
          'Nom Wah / 2 / Loved on 2 nights you can see', '5: friends_favorite: a venue loved on 2 nights w can read');
select is((select kind || ' / ' || place_name || ' / ' || coalesce(count::text, 'null') || ' / ' || subtitle from got_hint where who = 'z'),
          'popular / Taco Spot / null / Loved by a few people this month',
          '5: z in Los Angeles: no New York trends, Popular from 2 public nights, no exact count');

-- Opt-out and thresholds
select ok(exists (select 1 from got_hint where who = 'v' and step = 'opted_out' and kind = 'friends_out')
          and not exists (select 1 from got_hint where who = 'v' and step = 'opted_out' and kind in ('trend', 'new_neighborhood', 'popular')),
          '6: turning share_in_trends off hides trend hints at once; friends_out stays');
select ok(not exists (select 1 from got_hint where who = 'v' and step = 'raised' and neighborhood = 'Fort Greene, NY')
          and exists (select 1 from got_hint where who = 'v' and step = 'raised' and place_name = 'Bar Pisellino'),
          '6: trend_min_people_private = 5 drops the 3-person neighborhood, keeps the 5-person venue');

-- Impact
select is((select n from got_misc where what = 's1_impact'),
          (select count(distinct viewer_id) from lore_private.trend_reach where contributor_id = pg_temp.uid('s1')
             and viewer_id <> pg_temp.uid('s1')),
          '7: trend_impact counts the distinct people shown a trend s1 fed');
select ok((select n from got_misc where what = 's1_impact') >= 2, '7: s1 helped at least v and x');
select is((select n from got_misc where what = 'o_impact'), 0::bigint, '7: opted-out o helped nobody');
select ok(not exists (select 1 from lore_private.trend_reach where contributor_id = pg_temp.uid('bb') and viewer_id = pg_temp.uid('v')),
          '7: bb (who blocked v) is never counted as feeding v''s trends');

-- Owner-only storage
select is((select n from got_misc where what = 'v_reads_other_hints'), 0::bigint, '8: v reads no one else''s user_hints rows');
select ok(pg_temp.refused('authenticated', 'v', $$select * from lore_private.trend_reach$$), '8: trend_reach is closed to authenticated');
select ok(pg_temp.refused('anon', null, $$select * from public.my_hints('UTC')$$), '8: anon cannot call my_hints');
select ok(pg_temp.refused('authenticated', 'v', $$select lore_private.refresh_user_hints(array[auth.uid()])$$)
          and pg_temp.refused('authenticated', 'v', $$select lore_private.build_trend_groups()$$),
          '8: authenticated cannot run the hint refresh');

select * from finish();
rollback;
