-- Lore hot-read query plans: EXPLAIN (ANALYZE, BUFFERS) for the reads the app makes most.
--
-- ============================================================================================
--  READ-ONLY. RUN ONLY AGAINST A LOCAL OR SEEDED DATABASE (for example a local Supabase stack,
--  `supabase start`). DO NOT RUN THIS AGAINST THE LIVE / PRODUCTION DATABASE.
-- ============================================================================================
--
-- * EXPLAIN ANALYZE really executes each statement. Every statement here is a SELECT, the whole
--   file runs in one READ ONLY transaction (any write would error), and it ends in ROLLBACK.
-- * Not a migration. No schema changes. Nothing here is applied by `supabase db push`.
-- * Each statement mirrors one PostgREST call in LoreApp/SupabaseAPI.swift (named above it).
--   PostgREST's own SQL differs in detail (it wraps rows in json_agg), so read these plans for
--   index use, row counts and buffers rather than exact timings.
-- * The file switches to the `authenticated` role with the viewer's JWT claims, as PostgREST
--   does, so row level security runs exactly as it does for the app. Both settings are
--   transaction-local (set_config(..., true)) and end with the ROLLBACK.
-- * SECURITY DEFINER functions (friend_profile, compare_night, match_contacts,
--   night_social_summary) show only as a Function Scan; their inner plan is not shown.
--
-- Placeholders (psql variables). Only viewer_id is required:
--   viewer_id     uuid of the signed-in user to act as                      (required)
--   friend_id     uuid of someone they follow   default: their first follow, else viewer_id
--   night_id      uuid of a night they own or are tagged on
--                                               default: their newest night, else a zero uuid
--   search_text   user search text              default: a
--   phones        text[] literal of phone numbers
--                                               default: {+15555550100,+15555550101}
--
-- Run (local stack; 54322 is the local Supabase Postgres port):
--   psql 'postgresql://postgres:postgres@127.0.0.1:54322/postgres' \
--        -v viewer_id=<uuid> -f supabase/perf/hot_queries.sql > /tmp/lore-hot-queries.log
--   bash scripts/perf-report.sh --no-tests --sql /tmp/lore-hot-queries.log
-- Each statement is preceded by a line `== perf-query: <name>`; the report script reads the
-- `Execution Time` that follows it. Budgets: docs/perf/budgets.txt (section `db`).

\set ON_ERROR_STOP on
\pset pager off

\if :{?viewer_id}
\else
  \echo 'Set the viewer first: psql ... -v viewer_id=<uuid> -f supabase/perf/hot_queries.sql'
  \quit
\endif

BEGIN READ ONLY;

-- Act as the app does: role authenticated, auth.uid() = viewer_id. 10 s cap per statement.
select set_config('role', 'authenticated', true),
       set_config('request.jwt.claims',
                  json_build_object('sub', :'viewer_id', 'role', 'authenticated')::text, true),
       set_config('statement_timeout', '10s', true);

-- fetchFollowedIds: the id list the feed filters on (also used below).
\echo '== perf-query: followed_ids'
EXPLAIN (ANALYZE, BUFFERS)
select f.following_id
from public.follows f
where f.follower_id = :'viewer_id';

select coalesce(string_agg(f.following_id::text, ','), '') as followed_ids
from public.follows f
where f.follower_id = :'viewer_id' \gset
-- The leaderboard's people: my follows plus me.
select concat_ws(',', nullif(:'followed_ids', ''), :'viewer_id') as board_ids \gset

\if :{?friend_id}
\else
select coalesce((select f.following_id::text from public.follows f
                 where f.follower_id = :'viewer_id' order by f.following_id limit 1),
                :'viewer_id') as friend_id \gset
\endif
\if :{?night_id}
\else
select coalesce((select n.id::text from public.nights n
                 where n.user_id = :'viewer_id' order by n.created_at desc limit 1),
                '00000000-0000-0000-0000-000000000000') as night_id \gset
\endif
\if :{?search_text}
\else
\set search_text 'a'
\endif
\if :{?phones}
\else
\set phones '{+15555550100,+15555550101}'
\endif

-- fetchFeed, page 0: nights by followed user_ids, newest first, 20 a page, with the richest
-- embed (select=*,stops(*),night_photos(url,stop_id),night_tags(tagged_user_id),
-- night_photos.order=created_at.asc).
\echo '== perf-query: feed_page_0'
EXPLAIN (ANALYZE, BUFFERS)
select n.*, st.stops, ph.night_photos, tg.night_tags
from public.nights n
left join lateral (
  select coalesce(json_agg(s), '[]') as stops
  from public.stops s where s.night_id = n.id
) st on true
left join lateral (
  select coalesce(json_agg(json_build_object('url', p.url, 'stop_id', p.stop_id)
                           order by p.created_at asc), '[]') as night_photos
  from public.night_photos p where p.night_id = n.id
) ph on true
left join lateral (
  select coalesce(json_agg(json_build_object('tagged_user_id', t.tagged_user_id)), '[]') as night_tags
  from public.night_tags t where t.night_id = n.id
) tg on true
where n.user_id = any (string_to_array(:'followed_ids', ',')::uuid[])
order by n.created_at desc, n.id desc
limit 20 offset 0;

-- fetchFeed, page 3 (offset 60): how deep paging costs.
\echo '== perf-query: feed_page_3'
EXPLAIN (ANALYZE, BUFFERS)
select n.*, st.stops, ph.night_photos, tg.night_tags
from public.nights n
left join lateral (
  select coalesce(json_agg(s), '[]') as stops
  from public.stops s where s.night_id = n.id
) st on true
left join lateral (
  select coalesce(json_agg(json_build_object('url', p.url, 'stop_id', p.stop_id)
                           order by p.created_at asc), '[]') as night_photos
  from public.night_photos p where p.night_id = n.id
) ph on true
left join lateral (
  select coalesce(json_agg(json_build_object('tagged_user_id', t.tagged_user_id)), '[]') as night_tags
  from public.night_tags t where t.night_id = n.id
) tg on true
where n.user_id = any (string_to_array(:'followed_ids', ',')::uuid[])
order by n.created_at desc, n.id desc
limit 20 offset 60;

-- enrichFeed: author names for a feed page (public_profiles, id=in.(...)).
\echo '== perf-query: feed_profiles'
EXPLAIN (ANALYZE, BUFFERS)
select pp.id, pp.username, pp.display_name, pp.avatar_url
from public.public_profiles pp
where pp.id = any (string_to_array(:'followed_ids', ',')::uuid[]);

-- FeedView.loadSocial: like and comment counts for page 0 (rpc/night_social_summary).
\echo '== perf-query: feed_social'
EXPLAIN (ANALYZE, BUFFERS)
select *
from public.night_social_summary(array(
  select n.id from public.nights n
  where n.user_id = any (string_to_array(:'followed_ids', ',')::uuid[])
  order by n.created_at desc, n.id desc
  limit 20));

-- fetchMyLibrary: every night of mine with its stops, oldest first (rankings, my library).
\echo '== perf-query: my_library'
EXPLAIN (ANALYZE, BUFFERS)
select n.id, n.user_id, n.title, n.person, n.date, n.score, n.created_at, n.bucket, n.rank_index,
       st.stops
from public.nights n
left join lateral (
  select coalesce(json_agg(json_build_object(
           'id', s.id, 'name', s.name, 'category', s.category, 'subtype', s.subtype,
           'area', s.area, 'highlight', s.highlight, 'sort_order', s.sort_order,
           'time_minutes', s.time_minutes, 'latitude', s.latitude, 'longitude', s.longitude,
           'bucket', s.bucket, 'category_rank', s.category_rank)), '[]') as stops
  from public.stops s where s.night_id = n.id
) st on true
where n.user_id = :'viewer_id'
order by n.created_at asc;

-- fetchMyNights: profile stats and year in review (select=*,stops(*), date desc, limit 1000).
\echo '== perf-query: my_nights'
EXPLAIN (ANALYZE, BUFFERS)
select n.*, st.stops
from public.nights n
left join lateral (
  select coalesce(json_agg(s), '[]') as stops
  from public.stops s where s.night_id = n.id
) st on true
where n.user_id = :'viewer_id'
order by n.date desc
limit 1000;

-- fetchMapNights(friends: true): friends' places on the map (newest 300 nights, with stops
-- and their coordinates, plus the author's username).
\echo '== perf-query: map_friends'
EXPLAIN (ANALYZE, BUFFERS)
select n.id, n.user_id, n.title, n.person, n.date, n.score, n.created_at,
       json_build_object('username', u.username) as users,
       st.stops
from public.nights n
left join public.users u on u.id = n.user_id
left join lateral (
  select coalesce(json_agg(json_build_object(
           'name', s.name, 'category', s.category, 'subtype', s.subtype, 'area', s.area,
           'highlight', s.highlight, 'sort_order', s.sort_order, 'time_minutes', s.time_minutes,
           'latitude', s.latitude, 'longitude', s.longitude)), '[]') as stops
  from public.stops s where s.night_id = n.id
) st on true
where n.user_id = any (string_to_array(:'followed_ids', ',')::uuid[])
order by n.created_at desc
limit 300;

-- fetchLeaderboardNights: owner and score of every night of mine and my follows, keyset paged
-- by id (first page of 1000).
\echo '== perf-query: leaderboard_nights'
EXPLAIN (ANALYZE, BUFFERS)
select n.id, n.user_id, n.score
from public.nights n
where n.user_id = any (string_to_array(:'board_ids', ',')::uuid[])
order by n.id asc
limit 1000;

-- fetchLeaderboardProfiles: names and avatars for the board.
\echo '== perf-query: leaderboard_profiles'
EXPLAIN (ANALYZE, BUFFERS)
select pp.id, pp.username, pp.display_name, pp.avatar_url
from public.public_profiles pp
where pp.id = any (string_to_array(:'board_ids', ',')::uuid[]);

-- fetchFriendProfile: rpc/friend_profile.
\echo '== perf-query: friend_profile'
EXPLAIN (ANALYZE, BUFFERS)
select * from public.friend_profile(:'friend_id'::uuid);

-- fetchNights(of:): a friend's profile page is a feed page filtered to one user_id.
\echo '== perf-query: friend_nights_page_0'
EXPLAIN (ANALYZE, BUFFERS)
select n.*, st.stops, ph.night_photos, tg.night_tags
from public.nights n
left join lateral (
  select coalesce(json_agg(s), '[]') as stops
  from public.stops s where s.night_id = n.id
) st on true
left join lateral (
  select coalesce(json_agg(json_build_object('url', p.url, 'stop_id', p.stop_id)
                           order by p.created_at asc), '[]') as night_photos
  from public.night_photos p where p.night_id = n.id
) ph on true
left join lateral (
  select coalesce(json_agg(json_build_object('tagged_user_id', t.tagged_user_id)), '[]') as night_tags
  from public.night_tags t where t.night_id = n.id
) tg on true
where n.user_id = any (array[:'friend_id']::uuid[])
order by n.created_at desc, n.id desc
limit 20 offset 0;

-- Compare with friends: rpc/compare_night (supabase/migrations/20261209143834_compare_with_friends.sql).
-- The app doesn't call it yet; it is the read path that feature will use.
\echo '== perf-query: compare_night'
EXPLAIN (ANALYZE, BUFFERS)
select * from public.compare_night(:'night_id'::uuid);

-- searchUsers: public_profiles, username=ilike.*text*, id=neq.me, limit 20.
\echo '== perf-query: search_users'
EXPLAIN (ANALYZE, BUFFERS)
select pp.id, pp.username, pp.display_name, pp.avatar_url
from public.public_profiles pp
where pp.username ilike '%' || :'search_text' || '%'
  and pp.id <> :'viewer_id'::uuid
limit 20;

-- Same search on username OR display name. The app searches username only today; this is for
-- comparison if display-name search is added.
\echo '== perf-query: search_users_display_name'
EXPLAIN (ANALYZE, BUFFERS)
select pp.id, pp.username, pp.display_name, pp.avatar_url
from public.public_profiles pp
where (pp.username ilike '%' || :'search_text' || '%'
       or pp.display_name ilike '%' || :'search_text' || '%')
  and pp.id <> :'viewer_id'::uuid
limit 20;

-- matchContacts: rpc/match_contacts (Find Friends from the address book, 300 numbers a call).
\echo '== perf-query: match_contacts'
EXPLAIN (ANALYZE, BUFFERS)
select * from public.match_contacts(:'phones'::text[]);

ROLLBACK;
