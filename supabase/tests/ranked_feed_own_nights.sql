-- supabase/tests/ranked_feed_own_nights.sql
--
-- pgTAP tests for supabase/migrations/20261216165822_ranked_feed_own_nights.sql: the viewer's
-- own nights are ranked in public.ranked_feed alongside the people they follow (PR #270,
-- option B), and every access rule still holds.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied: `supabase test db`, or
--     pg_prove -d "$DB_URL" supabase/tests/ranked_feed_own_nights.sql
-- One transaction: it inserts throwaway users, follows, nights, tags and a block, and the
-- final ROLLBACK undoes all of it.
--
-- What it checks (20): your own nights (public and "Only me") are in your ranked feed, ranked
-- by score among the people you follow (not appended after them), with no 48-hour pin and a
-- tunable closeness (feed_own_closeness); a night older than 30 days is left to the
-- newest-first pages; the spread keeps you to 2 in a row too; your "Only me" night never
-- reaches a follower; someone who follows nobody gets only their own nights; a blocked
-- person gets none of yours and you get none of theirs, and their tag on your night stays
-- hidden; a private account sees its own nights; signed out and anon get nothing;
-- ranked_feed is still SECURITY INVOKER with the same columns.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local client_min_messages = warning;

\o /dev/null
-- People (fixed uuids, throwaway).
--   me   Mae    the viewer; public account
--   fr   Faye   Mae follows her and she follows Mae
--   fo   Finn   follows Mae; Mae doesn't follow him
--   st   Stu    follows nobody, nobody follows him
--   bl   Blake  followed Mae both ways, then Mae blocked him
--   pa   Pax    private account; follows nobody
insert into auth.users (id, email)
select ('00000000-0000-4000-a000-0000000f7' || lpad(to_hex(i), 3, '0'))::uuid, 'own-' || i || '@test.local'
from generate_series(1, 6) as i;

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-0000000f7' || lpad(to_hex(i), 3, '0'))::uuid, null,
       ('00000000-0000-4000-a000-0000000f7' || lpad(to_hex(i), 3, '0'))::uuid, 'OWNFEED-TEST'
from generate_series(1, 6) as i
where not exists (select 1 from public.invites x
                  where x.invitee_id = ('00000000-0000-4000-a000-0000000f7' || lpad(to_hex(i), 3, '0'))::uuid);

insert into public.users (id, username, display_name, is_private) values
  ('00000000-0000-4000-a000-0000000f7001', 'test_own_mae',   'Mae',   false),
  ('00000000-0000-4000-a000-0000000f7002', 'test_own_faye',  'Faye',  false),
  ('00000000-0000-4000-a000-0000000f7003', 'test_own_finn',  'Finn',  false),
  ('00000000-0000-4000-a000-0000000f7004', 'test_own_stu',   'Stu',   false),
  ('00000000-0000-4000-a000-0000000f7005', 'test_own_blake', 'Blake', false),
  ('00000000-0000-4000-a000-0000000f7006', 'test_own_pax',   'Pax',   true);

create temp table u (k text primary key, id uuid) on commit drop;
insert into u values
  ('me', '00000000-0000-4000-a000-0000000f7001'), ('fr', '00000000-0000-4000-a000-0000000f7002'),
  ('fo', '00000000-0000-4000-a000-0000000f7003'), ('st', '00000000-0000-4000-a000-0000000f7004'),
  ('bl', '00000000-0000-4000-a000-0000000f7005'), ('pa', '00000000-0000-4000-a000-0000000f7006');
grant select on u to authenticated;
create or replace function pg_temp.uid(p text) returns uuid language sql stable as $$ select id from u where k = p $$;
grant execute on function pg_temp.uid(text) to authenticated;

-- Follows (as postgres, as accept_follow_request would).
insert into public.follows (follower_id, following_id)
select pg_temp.uid(a), pg_temp.uid(b) from (values
  ('me', 'fr'), ('fr', 'me'), ('fo', 'me'), ('me', 'bl'), ('bl', 'me')) as t(a, b);

-- Nights, by hours ago.
create temp table nt (k text primary key, id uuid) on commit drop;
grant select on nt to authenticated;
create or replace function pg_temp.nid(p text) returns uuid language sql stable as $$ select id from nt where k = p $$;
grant execute on function pg_temp.nid(text) to authenticated;
create or replace function pg_temp.night(p_key text, p_owner text, p_title text, p_hours numeric,
                                         p_vis text default 'public', p_bucket text default null)
returns uuid language plpgsql as $$
declare v_id uuid := gen_random_uuid();
begin
  insert into public.nights (id, user_id, title, person, date, visibility, bucket, created_at)
  values (v_id, pg_temp.uid(p_owner), p_title, '',
          to_char((now() - make_interval(secs => p_hours * 3600))::date, 'YYYY-MM-DD'),
          p_vis, p_bucket, now() - make_interval(secs => p_hours * 3600));
  insert into nt values (p_key, v_id);
  return v_id;
end $$;

select pg_temp.night('me_fresh',   'me', 'Mae just now',      2, 'public', 'loved');
insert into public.night_photos (night_id, user_id, url) values (pg_temp.nid('me_fresh'), pg_temp.uid('me'), 'test/own/1.jpg');
select pg_temp.night('me_only',    'me', 'Mae only me',      26, 'private');
select pg_temp.night('me_old',     'me', 'Mae five days',   120);
select pg_temp.night('me_ancient', 'me', 'Mae forty days', 960);
select pg_temp.night('fr_1',       'fr', 'Faye last night',  26);
select pg_temp.night('fr_3',       'fr', 'Faye three days',  72);
select pg_temp.night('fr_priv',    'fr', 'Faye only me',     10, 'private');
select pg_temp.night('fo_1',       'fo', 'Finn night',        5);
select pg_temp.night('st_1',       'st', 'Stu night',         3);
select pg_temp.night('bl_1',       'bl', 'Blake night',       4);
select pg_temp.night('pa_1',       'pa', 'Pax night',         6);

-- Mae tags Faye and Blake on her fresh night (before the block, as in real life).
insert into public.night_tags (night_id, tagged_user_id, tagged_by)
select pg_temp.nid('me_fresh'), pg_temp.uid(k), pg_temp.uid('me') from unnest(array['fr', 'bl']) k;

-- Mae blocks Blake: the block trigger removes the follows both ways.
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.uid('me'), pg_temp.uid('bl'));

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
create or replace function pg_temp.refused(p_role text, p_sql text, p_state text default '42501')
returns boolean language plpgsql as $$
declare v_ok boolean := false;
begin
  begin
    execute format('set local role %I', p_role);
    execute p_sql;
  exception when others then
    v_ok := (sqlstate = p_state);
  end;
  reset role;
  return v_ok;
end $$;

create temp table got (who text, step text, pos int, id uuid, user_id uuid, feed_score float8,
                       night_tags jsonb) on commit drop;
create temp table got_misc (what text, n bigint) on commit drop;
grant all on got, got_misc to authenticated;

-- Each viewer's ranked feed.
do $$
declare k text;
begin
  foreach k in array array['me', 'fr', 'fo', 'st', 'bl', 'pa'] loop
    perform pg_temp.login(k);
    insert into got select k, 'feed', row_number() over (), f.id, f.user_id, f.feed_score, f.night_tags
      from public.ranked_feed(0, 50) f;
    perform pg_temp.logout();
  end loop;
end $$;

-- Mae's feed again with feed_own_closeness at 1 (from 0.35): only her own nights move.
update public.algo_params set value = 1 where key = 'feed_own_closeness';
select pg_temp.login('me');
insert into got select 'me', 'own_close_1', row_number() over (), f.id, f.user_id, f.feed_score, null
  from public.ranked_feed(0, 50) f;
select pg_temp.logout();
update public.algo_params set value = 0.35 where key = 'feed_own_closeness';

-- Spread: Mae logs 3 more loved nights in the last hour; with the diversity multipliers at 1
-- her 6 nights outscore Faye's 2, and the spread must still keep her to 2 in a row.
select pg_temp.night('me_run_' || g, 'me', 'Mae run ' || g, g / 4.0, 'public', 'loved') from generate_series(1, 3) g;
update public.algo_params set value = 1 where key in ('feed_diversity_2nd', 'feed_diversity_3rd');
select pg_temp.login('me');
insert into got select 'me', 'spread', row_number() over (), f.id, f.user_id, f.feed_score, null
  from public.ranked_feed(0, 50) f;
select pg_temp.logout();
update public.algo_params set value = 0 where key = 'feed_max_run';
select pg_temp.login('me');
insert into got select 'me', 'unspread', row_number() over (), f.id, f.user_id, f.feed_score, null
  from public.ranked_feed(0, 50) f;
select pg_temp.logout();
update public.algo_params set value = 2 where key = 'feed_max_run';
update public.algo_params set value = 0.6 where key = 'feed_diversity_2nd';
update public.algo_params set value = 0.35 where key = 'feed_diversity_3rd';

-- Signed in as no one (authenticated role, no user id).
set local role authenticated;
insert into got_misc select 'signed_out', count(*) from public.ranked_feed(0, 50);
reset role;
\o

select plan(20);

-- The viewer's own nights, ranked.
select set_eq($$select id from got where who = 'me' and step = 'feed'$$,
              $$select pg_temp.nid(k) from unnest(array['me_fresh', 'me_only', 'me_old', 'fr_1', 'fr_3']) k$$,
              'me: the ranked feed is the people I follow plus me (my own nights included), under RLS');
select ok((select count(*) from got where who = 'me' and step = 'feed' and user_id = pg_temp.uid('me')) = 3,
          'me: my public nights and my "Only me" night are all in my ranked feed');
select ok(not exists (select 1 from got where who = 'me' and id = pg_temp.nid('me_ancient')),
          'me: my night from 40 days ago is past the 30-day window (the newest-first pages carry it)');
select is((select count(*) from (select feed_score, lag(feed_score) over (order by pos) prev
                                 from got where who = 'me' and step = 'feed') t where prev < feed_score),
          0::bigint, 'me: rows come in feed_score order, my nights included');
select ok((select pos from got where who = 'me' and step = 'feed' and id = pg_temp.nid('me_fresh'))
          < (select pos from got where who = 'me' and step = 'feed' and id = pg_temp.nid('fr_1'))
          and (select pos from got where who = 'me' and step = 'feed' and id = pg_temp.nid('me_old'))
          > (select pos from got where who = 'me' and step = 'feed' and id = pg_temp.nid('fr_3')),
          'me: my nights are ranked among Faye''s by score (fresh one above hers, 5-day-old one below), not appended');
select ok((select feed_score from got where who = 'me' and step = 'feed' and id = pg_temp.nid('me_fresh')) < 1,
          'me: my own fresh night is not pinned to the top like a night I am tagged on');
select ok(abs((select feed_score from got where who = 'me' and step = 'own_close_1' and id = pg_temp.nid('me_fresh'))
              - (select feed_score from got where who = 'me' and step = 'feed' and id = pg_temp.nid('me_fresh'))
              - 0.25 * (1 - 0.35)) < 1e-9
          and (select feed_score from got where who = 'me' and step = 'own_close_1' and id = pg_temp.nid('fr_1'))
              = (select feed_score from got where who = 'me' and step = 'feed' and id = pg_temp.nid('fr_1')),
          'me: feed_own_closeness sets my own nights'' closeness and leaves Faye''s score alone');
select is((select count(*) from (select user_id, lag(user_id) over (order by pos) p1, lag(user_id, 2) over (order by pos) p2
                                 from got where who = 'me' and step = 'spread') t
           where user_id = p1 and user_id = p2), 0::bigint,
          'me: the spread keeps my own nights to 2 in a row as well');
select ok((select array_agg(user_id = pg_temp.uid('me') order by pos) from got where who = 'me' and step = 'unspread' and pos <= 3)
          = array[true, true, true]
          and (select count(*) from got where who = 'me' and step = 'spread')
              = (select count(*) from got where who = 'me' and step = 'unspread'),
          'me: spread fixture: unspread my nights fill the top 3; spread, every night is still there');

-- Blocks.
select ok(not exists (select 1 from got where who = 'me' and id = pg_temp.nid('bl_1')),
          'me: no night by the person I blocked');
select is((select jsonb_agg(t->>'tagged_user_id')
           from got g, jsonb_array_elements(g.night_tags) t
           where g.who = 'me' and g.step = 'feed' and g.id = pg_temp.nid('me_fresh')),
          jsonb_build_array(pg_temp.uid('fr')::text),
          'me: my own night''s tags leave out the person I blocked');
select set_eq($$select id from got where who = 'bl' and step = 'feed'$$,
              $$select pg_temp.nid('bl_1')$$,
              'blocked: only their own night, none of mine (the block removed the follows)');

-- My nights in other people's feeds.
select set_eq($$select id from got where who = 'fr' and step = 'feed'$$,
              $$select pg_temp.nid(k) from unnest(array['me_fresh', 'me_old', 'fr_1', 'fr_3', 'fr_priv']) k$$,
              'Faye: my public nights and her own nights (her "Only me" one too), never my "Only me" night');
select set_eq($$select id from got where who = 'fo' and step = 'feed'$$,
              $$select pg_temp.nid(k) from unnest(array['me_fresh', 'me_old', 'fo_1']) k$$,
              'Finn (follows me one way): my public nights and his own, never my "Only me" night');
select set_eq($$select id from got where who = 'st' and step = 'feed'$$,
              $$select pg_temp.nid('st_1')$$,
              'Stu (follows nobody): only his own night; nothing from anyone he doesn''t follow');
select set_eq($$select id from got where who = 'pa' and step = 'feed'$$,
              $$select pg_temp.nid('pa_1')$$,
              'Pax (private account): sees his own night');
select ok(not exists (select 1 from got where who <> 'me' and id = pg_temp.nid('me_only')),
          'nobody else ever gets my "Only me" night');

-- Signed out, anon, shape.
select is((select n from got_misc where what = 'signed_out'), 0::bigint,
          'signed out (no user id): no rows');
select ok(pg_temp.refused('anon', $$select * from public.ranked_feed(0, 20)$$)
          and not (select p.prosecdef from pg_proc p where p.oid = 'public.ranked_feed(integer, integer)'::regprocedure),
          'anon cannot call ranked_feed; it is still SECURITY INVOKER, so RLS applies as the caller');
select is((select proargnames[3:18] from pg_proc where oid = 'public.ranked_feed(integer, integer)'::regprocedure),
          array['id', 'user_id', 'title', 'person', 'date', 'score', 'bucket', 'created_at', 'card_url', 'rank_index',
                'tagged_from_night_id', 'visibility', 'stops', 'night_photos', 'night_tags', 'feed_score'],
          'ranked_feed columns are unchanged (the app decodes them as before)');

select * from finish();
rollback;
