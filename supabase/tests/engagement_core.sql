-- supabase/tests/engagement_core.sql
--
-- pgTAP tests for supabase/migrations/20261212200000_engagement_core.sql: the engagement core.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after
-- every file in supabase/migrations is applied there (including 20261212200000):
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/engagement_core.sql
-- It is one transaction: it inserts throwaway users, nights and blocks, runs the
-- engagement job, and the final ROLLBACK undoes all of it. The fixture is the same
-- in the engagement test files, so each file runs on its own.
--
-- What it checks (49): caller_can_read_night, caller_readable_nights and
-- caller_readable_tags return exactly what RLS returns, for 8 viewers, night by
-- night and tag by tag; algo_params is read-only for authenticated and closed to
-- anon; authenticated can't run the job or impersonate a viewer; ranked_feed
-- returns exactly the nights today's feed query returns under RLS (no private
-- night, private account, blocked or unfollowed author), in feed_score order,
-- with the stops / night_photos / night_tags embeds (a blocked person's tag left
-- out), paging, the 50-row cap, the pin for a fresh night tagging the viewer and
-- the 2nd-night diversity multiplier, the author spread (never more than 2 in a row,
-- nothing dropped, page seams keep it, feed_max_run 0 turns it off); suggested_follows tiers 1-3 and their
-- reasons, exclusions (followed, blocked either way, pending request), no reason
-- or tier from nights the viewer can't read, live drop-outs after a dismissal, a
-- follow or a block, owner-only storage; who_was_there_suggestions "Out 2×",
-- "with Sam", only people the viewer follows, never blocked; anon refused.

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

create temp table got_vis (who text, via text, night_id uuid) on commit drop;
create temp table got_tags (who text, via text, night_id uuid, tagged uuid) on commit drop;
create temp table got_params (n bigint) on commit drop;
grant all on got_vis, got_tags, got_params to authenticated;

-- 0. The visibility helpers agree with RLS, row by row ----------------------------
-- As each viewer: the nights and night_tags rows RLS returns; then, as postgres
-- (which bypasses RLS) with the viewer's claims, what each helper says.
do $$
declare k text;
begin
  foreach k in array array['v', 'f1', 'f3', 'p', 'x', 'bb', 's1', 'c'] loop
    perform pg_temp.login(k);
    insert into got_vis select k, 'rls', n.id from public.nights n where n.id in (select id from nt);
    insert into got_tags select k, 'rls', t.night_id, t.tagged_user_id from public.night_tags t where t.night_id in (select id from nt);
    perform pg_temp.logout();
    perform set_config('request.jwt.claim.sub', pg_temp.uid(k)::text, true);
    insert into got_vis select k, 'helper', n.id from public.nights n
      where n.id in (select id from nt) and lore_private.caller_can_read_night(n.id);
    insert into got_vis select k, 'set', r.id from lore_private.caller_readable_nights(array(select id from nt)) r;
    insert into got_tags select k, 'set', r.night_id, r.tagged_user_id from lore_private.caller_readable_tags(array(select id from nt)) r;
    perform set_config('request.jwt.claim.sub', '', true);
  end loop;
end $$;
select pg_temp.login('v');
insert into got_params select count(*) from public.algo_params;
select pg_temp.logout();

create temp table got_feed (step text, pos int, id uuid, user_id uuid, title text, feed_score float8,
                            stops jsonb, night_photos jsonb, night_tags jsonb) on commit drop;
create temp table got_plain (id uuid) on commit drop;
create temp table got_sugg (step text, user_id uuid, tier int, reason text, mutual_count int, score float8) on commit drop;
create temp table got_who (step text, user_id uuid, reason text, score float8) on commit drop;
create temp table got_misc (what text, n bigint) on commit drop;
grant all on got_feed, got_plain, got_sugg, got_who, got_misc to authenticated;

-- 1. ranked_feed ------------------------------------------------------------------
select pg_temp.login('v');
-- What today's feed query returns for v (same filter, RLS on): the reference set. Since
-- #270 the feed asks for the people v follows plus v (FeedView.feedAuthors), and
-- 20261216165822_ranked_feed_own_nights.sql ranks v's own nights in ranked_feed too.
insert into got_plain select n.id from public.nights n
  where (n.user_id in (select f.following_id from public.follows f where f.follower_id = pg_temp.uid('v'))
         or n.user_id = pg_temp.uid('v'))
    and n.created_at > now() - interval '30 days';
insert into got_feed select 'first', row_number() over (), f.id, f.user_id, f.title, f.feed_score, f.stops, f.night_photos, f.night_tags
  from public.ranked_feed(0, 50) f;
insert into got_feed select 'page2', row_number() over (), f.id, f.user_id, f.title, f.feed_score, f.stops, f.night_photos, f.night_tags
  from public.ranked_feed(2, 2) f;
insert into got_misc select 'cap', count(*) from public.ranked_feed(0, 500);
select pg_temp.logout();

-- A night f2 logged 2 hours ago, tagging v: pinned to the top.
insert into public.nights (id, user_id, title, person, date, created_at)
values ('00000000-0000-4000-b000-00000000e0f1', pg_temp.uid('f2'), 'Just now with Vic', '', pg_temp.d(1), now() - interval '2 hours');
insert into public.night_tags (night_id, tagged_user_id, tagged_by)
values ('00000000-0000-4000-b000-00000000e0f1', pg_temp.uid('v'), pg_temp.uid('f2'));
-- Turn the 2nd-night multiplier to 0: each author's 2nd night must score 0.
update public.algo_params set value = 0 where key = 'feed_diversity_2nd';
select pg_temp.login('v');
insert into got_feed select 'pinned', row_number() over (), f.id, f.user_id, f.title, f.feed_score, null, null, null
  from public.ranked_feed(0, 50) f;
select pg_temp.logout();
update public.algo_params set value = 0.6 where key = 'feed_diversity_2nd';
delete from public.nights where id = '00000000-0000-4000-b000-00000000e0f1';

-- Spread (Ben, Dec 13: never more than 2 in a row). Sam (f1) logs 4 loved nights in the last
-- few hours, so on score alone his 4 nights are the top 4. The multipliers are set to 1 so only
-- the spread can move them.
insert into public.nights (id, user_id, title, person, date, bucket, created_at)
select ('00000000-0000-4000-b000-00000000051' || g)::uuid, pg_temp.uid('f1'), 'Sam run ' || g, '', pg_temp.d(1),
       'loved', now() - make_interval(hours => g)
from generate_series(1, 4) as g;
update public.algo_params set value = 1 where key in ('feed_diversity_2nd', 'feed_diversity_3rd');
select pg_temp.login('v');
insert into got_feed select 'spread', row_number() over (), f.id, f.user_id, f.title, f.feed_score, null, null, null
  from public.ranked_feed(0, 50) f;
insert into got_feed select 'spread_p2', row_number() over (), f.id, f.user_id, f.title, f.feed_score, null, null, null
  from public.ranked_feed(2, 2) f;
select pg_temp.logout();
update public.algo_params set value = 0 where key = 'feed_max_run';
select pg_temp.login('v');
insert into got_feed select 'unspread', row_number() over (), f.id, f.user_id, f.title, f.feed_score, null, null, null
  from public.ranked_feed(0, 50) f;
select pg_temp.logout();
update public.algo_params set value = 2 where key = 'feed_max_run';
update public.algo_params set value = 0.6 where key = 'feed_diversity_2nd';
update public.algo_params set value = 0.35 where key = 'feed_diversity_3rd';
delete from public.nights where id in (select ('00000000-0000-4000-b000-00000000051' || g)::uuid from generate_series(1, 4) as g);

-- 2. Suggested follows ------------------------------------------------------------
select lore_private.refresh_engagement();
select pg_temp.login('v');
insert into got_sugg select 'first', s.user_id, s.tier, s.reason, s.mutual_count, s.score from public.suggested_follows(30) s;
-- Dismiss Hana.
insert into public.follow_suggestion_dismissals (candidate_id) values (pg_temp.uid('h'));
select pg_temp.logout();
-- The stored table is not readable by the app at all (review fix: a direct SELECT skipped the
-- RPC's checks). The old "points at nights v can read" check now runs as postgres, with v's
-- identity set, through the same helper the RPC uses.
select set_config('request.jwt.claim.sub', pg_temp.uid('v')::text, true);
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.uid('v'), 'role', 'authenticated')::text, true);
insert into got_misc select 'v_unreadable_reason_nights', count(*) from public.user_follow_suggestions s
  where s.user_id = pg_temp.uid('v') and s.reason_night_id is not null
    and not lore_private.caller_can_read_night(s.reason_night_id);
select set_config('request.jwt.claim.sub', '', true);
select set_config('request.jwt.claims', '', true);
-- Live changes after the refresh: v follows Kemi, Nora blocks v.
insert into public.follows (follower_id, following_id) values (pg_temp.uid('v'), pg_temp.uid('c'));
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.uid('n'), pg_temp.uid('v'));
select pg_temp.login('v');
insert into got_sugg select 'live', s.user_id, s.tier, s.reason, s.mutual_count, s.score from public.suggested_follows(30) s;
select pg_temp.logout();
delete from public.blocks where blocker_id = pg_temp.uid('n');
delete from public.follows where follower_id = pg_temp.uid('v') and following_id = pg_temp.uid('c');
-- Pat (private, v does not follow) follows v and follows Zed. Through Pat, Zed would show up
-- as "1 mutual friend", which would leak who a private account follows (review fix).
insert into public.follows (follower_id, following_id) values (pg_temp.uid('p'), pg_temp.uid('v')), (pg_temp.uid('p'), pg_temp.uid('z'));
select lore_private.refresh_engagement();
select pg_temp.login('v');
insert into got_sugg select 'private_mutual', s.user_id, s.tier, s.reason, s.mutual_count, s.score from public.suggested_follows(30) s;
select pg_temp.logout();
delete from public.follows where follower_id = pg_temp.uid('p') and following_id in (pg_temp.uid('v'), pg_temp.uid('z'));

-- 3. Who was there ----------------------------------------------------------------
select pg_temp.login('v');
insert into got_who select 'none', w.user_id, w.reason, w.score from public.who_was_there_suggestions('{}', 12) w;
insert into got_who select 'with_sam', w.user_id, w.reason, w.score
  from public.who_was_there_suggestions(array[pg_temp.uid('f1')], 12) w;
insert into got_who select 'with_blocked', w.user_id, w.reason, w.score
  from public.who_was_there_suggestions(array[pg_temp.uid('b')], 12) w;
select pg_temp.logout();

\o
select plan(49);

-- Shared helpers and parameters
select set_eq($$select who, night_id from got_vis where via = 'rls'$$,
              $$select who, night_id from got_vis where via = 'helper'$$,
              '0: caller_can_read_night matches RLS on nights for 8 viewers, night by night');
select set_eq($$select who, night_id from got_vis where via = 'rls'$$,
              $$select who, night_id from got_vis where via = 'set'$$,
              '0: caller_readable_nights (set-based) matches RLS on nights for 8 viewers');
select set_eq($$select who, night_id, tagged from got_tags where via = 'rls'$$,
              $$select who, night_id, tagged from got_tags where via = 'set'$$,
              '0: caller_readable_tags (set-based) matches RLS on night_tags for 8 viewers');
select ok((select count(*) from got_vis where via = 'rls' and who = 'v') > 3
          and (select count(*) from got_tags where via = 'rls') > 5, '0: the probes saw rows (not vacuous)');
select ok(not exists (select 1 from got_vis where who = 'v' and night_id in (pg_temp.nid('f2_priv'), pg_temp.nid('p_n1'), pg_temp.nid('b_last'), pg_temp.nid('p_tag'), pg_temp.nid('s7_hidden')))
          and not exists (select 1 from got_tags where who = 'v' and tagged = pg_temp.uid('b')),
          '0: v reads no private night, private account, blocked or hidden-tag night, nor blocked b''s tag');
select is((select n from got_params), (select count(*) from public.algo_params), '0: authenticated reads algo_params');
select ok(pg_temp.refused('authenticated', 'v', $$update public.algo_params set value = 99 where key = 'feed_candidate_cap'$$),
          '0: authenticated cannot change algo_params');
select ok(pg_temp.refused('anon', null, $$select * from public.algo_params$$), '0: anon cannot read algo_params');
select ok(pg_temp.refused('authenticated', 'v', $$select lore_private.refresh_engagement()$$)
          and pg_temp.refused('authenticated', 'v', $$select lore_private.as_viewer(gen_random_uuid())$$)
          and pg_temp.refused('authenticated', 'v', $$select public.engagement_refresh()$$),
          '0: authenticated cannot run the job or impersonate a viewer');

-- ranked_feed
select set_eq($$select id from got_feed where step = 'first'$$, $$select id from got_plain$$,
              '1: ranked_feed returns exactly the nights today''s feed query returns (same RLS, the follows plus v)');
select ok((select count(*) from got_plain) >= 4, '1: the reference feed is not empty');
select ok(not exists (select 1 from got_feed where id in (pg_temp.nid('f2_priv'), pg_temp.nid('b_last'),
                                                             pg_temp.nid('p_n1'), pg_temp.nid('c_hal'), pg_temp.nid('c_f1'))),
          '1: no private night, blocked author, unfollowed private account or unfollowed author');
select ok(exists (select 1 from got_feed where step = 'first' and id = pg_temp.nid('f3_n1')),
          '1: a followed private account''s public night is in');
select is((select count(*) from (select feed_score, lag(feed_score) over (order by pos) prev from got_feed where step = 'first') t
           where prev < feed_score), 0::bigint, '1: rows come in feed_score order, highest first (no one has 3 nights here, so the spread moves nothing)');
select ok((select pos from got_feed where step = 'first' and id = pg_temp.nid('f1_last'))
          < (select pos from got_feed where step = 'first' and id = pg_temp.nid('f1_old')),
          '1: last night''s loved night with photos ranks above a 10-day-old one by the same author');
select is((select stops->0->>'name' from got_feed where step = 'first' and id = pg_temp.nid('f1_last')), 'Nom Wah',
          '1: stops embed (stops(*))');
select is((select night_photos from got_feed where step = 'first' and id = pg_temp.nid('f1_last')),
          '[{"url": "test/f1/1.jpg", "stop_id": null}]'::jsonb, '1: night_photos embed (url, stop_id)');
select is((select jsonb_agg(t->>'tagged_user_id' order by t->>'tagged_user_id')
           from got_feed g, jsonb_array_elements(g.night_tags) t where g.step = 'first' and g.id = pg_temp.nid('f1_last')),
          jsonb_build_array(pg_temp.uid('f2')::text, pg_temp.uid('n')::text),
          '1: night_tags embed (tagged_user_id), without blocked b''s tag');
select is((select array_agg(id order by pos) from got_feed where step = 'page2'),
          (select array_agg(id order by pos) from got_feed where step = 'first' and pos in (3, 4)),
          '1: offset 2, limit 2 is rows 3 and 4');
select ok((select n from got_misc where what = 'cap') <= 50, '1: p_limit is capped at 50');
select is((select title from got_feed where step = 'pinned' and pos = 1), 'Just now with Vic',
          '1: a fresh night tagging v is pinned to the top');
select is((select count(*) from (select user_id, feed_score, row_number() over (partition by user_id order by feed_score desc) rn
                                 from got_feed where step = 'pinned') t where rn = 2 and feed_score <> 0), 0::bigint,
          '1: feed_diversity_2nd applies to each author''s 2nd night');
-- Spread: never more than 2 in a row by one person.
select is((select array_agg(user_id = pg_temp.uid('f1') order by pos) from got_feed where step = 'unspread' and pos <= 4),
          array[true, true, true, true], '1: spread fixture: with feed_max_run 0, Sam''s 4 fresh nights are the top 4');
select is((select array_agg(user_id = pg_temp.uid('f1') order by pos) from got_feed where step = 'spread' and pos <= 4),
          array[true, true, false, true], '1: spread: Sam''s 3rd night waits until just after one night by someone else');
select is((select count(*) from (select user_id, lag(user_id) over (order by pos) p1, lag(user_id, 2) over (order by pos) p2
                                 from got_feed where step = 'spread') t
           where user_id = p1 and user_id = p2),
          0::bigint, '1: spread: never 3 in a row by one person (6 by Sam, 2 by others: a a b a a c a a)');
select set_eq($$select id from got_feed where step = 'spread'$$, $$select id from got_feed where step = 'unspread'$$,
              '1: spread: every night is still in the feed (only the order changes)');
select is((select array_agg(id order by pos) from got_feed where step = 'spread_p2'),
          (select array_agg(id order by pos) from got_feed where step = 'spread' and pos in (3, 4)),
          '1: spread: offset 2, limit 2 is rows 3 and 4 of the spread order (page seams keep the rule)');
select is(lore_private.feed_author_spread(array[pg_temp.uid('f1'), pg_temp.uid('f1'), pg_temp.uid('f1'), pg_temp.uid('f1'),
                                                pg_temp.uid('f2'), pg_temp.uid('f3')], 2),
          array[1, 2, 5, 3, 4, 6], 'feed_author_spread: a a a a b c -> a a b a a c');
select is(lore_private.feed_author_spread(array[pg_temp.uid('f1'), pg_temp.uid('f1'), pg_temp.uid('f1')], 2),
          array[1, 2, 3], 'feed_author_spread: with no one else left, the rest still show (nothing is dropped)');
select ok(lore_private.feed_author_spread(array[pg_temp.uid('f1'), pg_temp.uid('f1'), pg_temp.uid('f1')], 0) = array[1, 2, 3]
          and lore_private.feed_author_spread('{}'::uuid[], 2) = '{}'::int[],
          'feed_author_spread: feed_max_run 0 keeps the order; an empty feed stays empty');
select ok(pg_temp.refused('anon', null, $$select * from public.ranked_feed(0, 20)$$), '1: anon cannot call ranked_feed');
select is((select proargnames[3:18] from pg_proc where oid = 'public.ranked_feed(integer, integer)'::regprocedure),
          array['id', 'user_id', 'title', 'person', 'date', 'score', 'bucket', 'created_at', 'card_url', 'rank_index',
                'tagged_from_night_id', 'visibility', 'stops', 'night_photos', 'night_tags', 'feed_score'],
          '1: ranked_feed columns: the nights columns, the three embeds, feed_score');

-- suggested_follows
select is((select tier || ' / ' || reason from got_sugg where step = 'first' and user_id = pg_temp.uid('c')),
          '1 / Tagged you on Halloween', '2: tier 1: Kemi tagged v on a night v can see');
select is((select tier || ' / ' || reason from got_sugg where step = 'first' and user_id = pg_temp.uid('n')),
          '2 / Out with Ben and Sam 2×', '2: tier 2: Nora out with two people v follows, most frequent first');
select is((select tier || ' / ' || reason || ' / ' || mutual_count from got_sugg where step = 'first' and user_id = pg_temp.uid('h')),
          '3 / 3 mutual friends / 3', '2: tier 3: Hana, followed by 3 of v''s friends');
select ok(not exists (select 1 from got_sugg where user_id in (pg_temp.uid('v'), pg_temp.uid('f1'), pg_temp.uid('f2'),
                                                               pg_temp.uid('f3'), pg_temp.uid('b'), pg_temp.uid('bb'), pg_temp.uid('q'))),
          '2: never v, people v follows, blocked either way, or a pending request');
select ok(not exists (select 1 from got_sugg where reason ~* '(Pat secret party|Hidden night)')
          and not exists (select 1 from got_sugg where user_id in (pg_temp.uid('p'), pg_temp.uid('s7')) and tier = 1),
          '2: nights v cannot read (private account, private night) give no reason and no tier');
select ok((select bool_and(tier = 1) from (select tier from got_sugg where step = 'first' order by score desc limit 1) t),
          '2: tier 1 ranks first');
select ok(not exists (select 1 from got_sugg where step = 'live' and user_id in (pg_temp.uid('h'), pg_temp.uid('c'), pg_temp.uid('n'))),
          '2: dismissed, newly followed and newly blocking people drop out at once, before a refresh');
select ok(pg_temp.refused('authenticated', 'v', $$select * from public.user_follow_suggestions$$),
          '2: the app cannot read user_follow_suggestions directly (RPC only)');
select ok(not exists (select 1 from got_sugg where step = 'private_mutual' and user_id = pg_temp.uid('z')),
          '2: a private account v does not follow adds no "mutual friend" suggestions');
select is((select n from got_misc where what = 'v_unreadable_reason_nights'), 0::bigint,
          '2: every night a stored suggestion points at is one v can read under RLS');
select ok(pg_temp.refused('anon', null, $$select * from public.suggested_follows(30)$$), '2: anon cannot call suggested_follows');
select ok(pg_temp.refused('authenticated', 'v', $$insert into public.user_follow_suggestions (user_id, candidate_id, tier, reason, score) values (auth.uid(), '00000000-0000-4000-a000-00000000e00a', 1, 'x', 1)$$),
          '2: authenticated cannot write suggestions');

-- who_was_there_suggestions
select is((select reason from got_who where step = 'none' and user_id = pg_temp.uid('f1')), 'Out 2×',
          '3: Sam, out with v twice, comes first with "Out 2×"');
select is((select reason from got_who where step = 'with_sam' and user_id = pg_temp.uid('f2')), 'with Sam',
          '3: with Sam tagged, Ben (out with Sam twice) is suggested "with Sam"');
select ok(not exists (select 1 from got_who where step = 'with_sam' and user_id = pg_temp.uid('f1')),
          '3: people already tagged are not suggested');
select ok(not exists (select 1 from got_who where user_id in (pg_temp.uid('b'), pg_temp.uid('n'), pg_temp.uid('c'), pg_temp.uid('v'))),
          '3: only people v follows, never blocked b, never v');
select ok(pg_temp.refused('anon', null, $$select * from public.who_was_there_suggestions('{}', 12)$$), '3: anon cannot call who_was_there_suggestions');

select * from finish();
rollback;
