-- supabase/tests/nights_in_were_you_out.sql
--
-- pgTAP tests for supabase/migrations/20261212200100_engagement_hints_stay_in.sql: Stayed in and Were you out? (held file).
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after
-- every file in supabase/migrations is applied there (including 20261212200000 and 20261212200100):
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/nights_in_were_you_out.sql
-- It is one transaction: it inserts throwaway users, nights and blocks, runs the
-- engagement job, and the final ROLLBACK undoes all of it. The fixture is the same
-- in the engagement test files, so each file runs on its own.
--
-- What it checks (26): nights_in is owner-only (read, write, upsert), validates
-- kinds and refuses rows for someone else; were_you_out_prompt asks about last
-- night with a friend count from readable nights only, shows the same prompt on
-- every channel with one daily_prompts row, stops once answered, for a logged
-- night, below were_you_out_min_friend_nights (recording nothing) and during the
-- back-off after 3 "Not this time"; Stayed in saves a stay-in; bad answers and
-- dates are refused; daily_prompts is written only by the RPCs; and a sweep of
-- every new table shows a user only their own rows after a refresh.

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

create temp table got_wyo (who text, step text, show boolean, friend_count int, night_date text) on commit drop;
create temp table got_misc (what text, n bigint) on commit drop;
grant all on got_wyo, got_misc to authenticated;

-- 1. nights_in --------------------------------------------------------------------
select pg_temp.login('v');
insert into public.nights_in (night_date, kinds) values (pg_temp.d(5), array['movie_tv', 'takeout']);
-- Upsert as the app sends it (on_conflict=user_id,night_date): kinds change, one row.
insert into public.nights_in (night_date, kinds) values (pg_temp.d(5), array['cooked'])
  on conflict (user_id, night_date) do update set night_date = excluded.night_date, kinds = excluded.kinds;
insert into got_misc select 'v_own_rows', count(*) from public.nights_in;
select pg_temp.logout();
select pg_temp.login('f1');
insert into got_misc select 'f1_sees_v', count(*) from public.nights_in where user_id = pg_temp.uid('v');
with x as (update public.nights_in set kinds = '{}' where user_id = pg_temp.uid('v') returning 1)
insert into got_misc select 'f1_updates_v', count(*) from x;
with x as (delete from public.nights_in where user_id = pg_temp.uid('v') returning 1)
insert into got_misc select 'f1_deletes_v', count(*) from x;
select pg_temp.logout();

-- 2. were_you_out_prompt ----------------------------------------------------------
-- v: no night last night; f1 went out (public); f2's private night and blocked b don't count.
select pg_temp.login('v');
insert into got_wyo select 'v', 'first', p.* from public.were_you_out_prompt(pg_temp.tz(), 'feed') p;
insert into got_wyo select 'v', 'again_push', p.* from public.were_you_out_prompt(pg_temp.tz(), 'push') p;
select public.mark_were_you_out_answered(pg_temp.d(1), 'not_this_time');
insert into got_wyo select 'v', 'answered', p.* from public.were_you_out_prompt(pg_temp.tz(), 'feed') p;
select public.mark_were_you_out_answered(pg_temp.d(1), 'stayed_in');
insert into got_misc select 'v_stayed_in_row', count(*) from public.nights_in where night_date = pg_temp.d(1);
insert into got_misc select 'v_prompt_rows', count(*) from public.daily_prompts;
select pg_temp.logout();

-- x follows only f1. Threshold 2: no prompt, nothing recorded. Threshold 1: prompt.
update public.algo_params set value = 2 where key = 'were_you_out_min_friend_nights';
select pg_temp.login('x');
insert into got_wyo select 'x', 'min2', p.* from public.were_you_out_prompt(pg_temp.tz(), 'feed') p;
select pg_temp.logout();
update public.algo_params set value = 1 where key = 'were_you_out_min_friend_nights';
insert into got_misc select 'x_rows_after_min2', count(*) from public.daily_prompts where user_id = pg_temp.uid('x');
-- x logged last night: no prompt.
insert into public.nights (user_id, title, person, date) values (pg_temp.uid('x'), 'Out', '', pg_temp.d(1));
select pg_temp.login('x');
insert into got_wyo select 'x', 'logged', p.* from public.were_you_out_prompt(pg_temp.tz(), 'feed') p;
select pg_temp.logout();

-- w: three "Not this time" in a row, the last 2 days ago: backing off.
insert into public.daily_prompts (user_id, night_date, channel, answer, shown_at, answered_at)
select pg_temp.uid('w'), pg_temp.d(k), 'feed', 'not_this_time', now() - make_interval(days => k), now() - make_interval(days => k)
from generate_series(3, 5) k;
select pg_temp.login('w');
insert into got_wyo select 'w', 'backoff', p.* from public.were_you_out_prompt(pg_temp.tz(), 'feed') p;
select pg_temp.logout();
-- w2 = w with an "out" in between: no back-off.
update public.daily_prompts set answer = 'out' where user_id = pg_temp.uid('w') and night_date = pg_temp.d(4);
select pg_temp.login('w');
insert into got_wyo select 'w', 'no_backoff', p.* from public.were_you_out_prompt(pg_temp.tz(), 'feed') p;
select pg_temp.logout();

-- f3 follows no one: nothing visible, no prompt.
select pg_temp.login('f3');
insert into got_wyo select 'f3', 'first', p.* from public.were_you_out_prompt(pg_temp.tz(), 'feed') p;
select pg_temp.logout();

-- Sweep: after a refresh, as f1, every new table returns only f1's own rows.
select lore_private.refresh_engagement();
insert into public.follow_suggestion_dismissals (user_id, candidate_id) values (pg_temp.uid('v'), pg_temp.uid('h'));
select pg_temp.login('f1');
insert into got_misc
select 'f1_foreign_rows', (select count(*) from public.user_hints where user_id <> pg_temp.uid('f1'))
  + (select count(*) from public.user_follow_suggestions where user_id <> pg_temp.uid('f1'))
  + (select count(*) from public.nights_in where user_id <> pg_temp.uid('f1'))
  + (select count(*) from public.daily_prompts where user_id <> pg_temp.uid('f1'))
  + (select count(*) from public.follow_suggestion_dismissals where user_id <> pg_temp.uid('f1'));
select pg_temp.logout();
insert into got_misc
select 'others_rows', (select count(*) from public.user_hints where user_id <> pg_temp.uid('f1'))
  + (select count(*) from public.user_follow_suggestions where user_id <> pg_temp.uid('f1'))
  + (select count(*) from public.nights_in where user_id <> pg_temp.uid('f1'))
  + (select count(*) from public.daily_prompts where user_id <> pg_temp.uid('f1'))
  + (select count(*) from public.follow_suggestion_dismissals where user_id <> pg_temp.uid('f1'));

\o
select plan(26);

select is((select n from got_misc where what = 'v_own_rows'), 1::bigint, '1: v saves a stay-in and upserts it (one row per night)');
select is((select kinds from public.nights_in where user_id = pg_temp.uid('v') and night_date = pg_temp.d(5)), array['cooked'],
          '1: the upsert replaced the kinds');
select is((select n from got_misc where what = 'f1_sees_v'), 0::bigint, '1: nobody else sees v''s stay-ins');
select is((select n from got_misc where what = 'f1_updates_v') + (select n from got_misc where what = 'f1_deletes_v'), 0::bigint,
          '1: nobody else changes or deletes them');
select ok(pg_temp.refused('anon', null, $$select * from public.nights_in$$), '1: anon cannot read nights_in');
select ok(pg_temp.refused('authenticated', 'v', $$insert into public.nights_in (night_date, kinds) values ('2026-01-01', array['dancing'])$$, '23514'),
          '1: an unknown kind is refused');
select ok(pg_temp.refused('authenticated', 'v', $$insert into public.nights_in (user_id, night_date) values ('00000000-0000-4000-a000-00000000e002', '2026-01-02')$$),
          '1: a stay-in cannot be saved for someone else');

select is((select show::text || ' / ' || friend_count || ' / ' || night_date from got_wyo where who = 'v' and step = 'first'),
          'true / 1 / ' || pg_temp.d(1), '2: v is asked about last night: 1 friend (not a private night, not blocked b)');
select is((select show from got_wyo where who = 'v' and step = 'again_push'), true,
          '2: the same unanswered prompt shows on another channel');
select is((select n from got_misc where what = 'v_prompt_rows'), 1::bigint, '2: one prompt row for the night, across channels');
select is((select channel from public.daily_prompts where user_id = pg_temp.uid('v')), 'feed', '2: the first channel is kept');
select is((select show from got_wyo where who = 'v' and step = 'answered'), false, '2: answered: not asked again');
select is((select answer from public.daily_prompts where user_id = pg_temp.uid('v')), 'stayed_in', '2: the last answer is kept');
select is((select n from got_misc where what = 'v_stayed_in_row'), 1::bigint, '2: Stayed in saves a stay-in for that night');
select is((select show from got_wyo where who = 'x' and step = 'min2'), false, '2: below were_you_out_min_friend_nights: no prompt');
select is((select n from got_misc where what = 'x_rows_after_min2'), 0::bigint, '2: and nothing is recorded');
select is((select show from got_wyo where who = 'x' and step = 'logged'), false, '2: a logged night: no prompt');
select is((select show from got_wyo where who = 'w' and step = 'backoff'), false, '2: three Not this time in a row: backing off');
select is((select show from got_wyo where who = 'w' and step = 'no_backoff'), true, '2: an Out in between: no back-off');
select is((select show::text || ' / ' || friend_count from got_wyo where who = 'f3' and step = 'first'), 'false / 0',
          '2: no visible friend nights: no prompt');
select is((select proargnames from pg_proc where oid = 'public.were_you_out_prompt(text, text)'::regprocedure),
          array['p_tz', 'p_channel', 'show', 'friend_count', 'night_date'],
          '2: were_you_out_prompt returns show, friend_count, night_date only (never names)');
select ok(pg_temp.refused('authenticated', 'v', $$select public.mark_were_you_out_answered('2026-01-01', 'maybe')$$, '22023')
          and pg_temp.refused('authenticated', 'v', $$select public.mark_were_you_out_answered('yesterday', 'out')$$, '22023'),
          '2: a bad answer or date is refused');
select ok(pg_temp.refused('anon', null, $$select * from public.were_you_out_prompt('UTC', 'feed')$$), '2: anon cannot call were_you_out_prompt');
select ok(pg_temp.refused('authenticated', 'v', $$insert into public.daily_prompts (user_id, night_date, channel) values (auth.uid(), '2026-01-01', 'feed')$$),
          '2: daily_prompts is written only by the RPCs');

select is((select n from got_misc where what = 'f1_foreign_rows'), 0::bigint,
          '3: user_hints, user_follow_suggestions, nights_in, daily_prompts, dismissals: f1 reads only its own rows');
select ok((select n from got_misc where what = 'others_rows') > 5, '3: (other people''s rows do exist)');

select * from finish();
rollback;
