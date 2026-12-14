-- 20261212200000_engagement_core.sql
--
-- Engagement core: the relevance-ranked feed, suggested follows, "Who was there?"
-- suggestions, the tunable parameters they read, and the job that precomputes
-- suggested follows. Spec: engagement ALGORITHMS.md (sections 0, 1, 5, 6, 7) and
-- the engagement brief.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as
-- postgres, after his OK. Nothing in the app or CI runs this file. Until it is
-- applied the app keeps today's behaviour: SupabaseAPI.fetchRankedFeed falls back
-- to the chronological feed; fetchSuggestedFollows and fetchWhoWasThereSuggestions
-- return nothing (Err.isMissingFunction is caught).
--
-- Hints, trends, the trend opt-out, Stayed in and "Were you out?" are in
-- 20261212200100_engagement_hints_stay_in.sql, held for a product decision. This
-- file works without it; the job picks hints up if that file is applied later.
--
-- One transaction: if the guard, any create or the self-test fails, nothing
-- changes. Safe to re-run (if not exists / create or replace / drop policy if
-- exists / on conflict do nothing for parameter rows, so tuned values are kept).
--
-- Tests: supabase/tests/engagement_core.sql, pgTAP (40 checks). Run it with
-- pg_prove or psql on a local stack or a branch DB, never live.
--
-- What it adds
--   * public.algo_params(key, value, later_value, note): every tunable number
--     here (feed weights, suggestion scores, job sizes). authenticated may read
--     it; only service_role (and postgres) write it. Changing one is a row update:
--       update public.algo_params set value = 0.5 where key = 'feed_diversity_2nd';
--     later_value is the planned post-launch value, for reference only.
--   * public.ranked_feed(p_offset int default 0, p_limit int default 20)
--     SECURITY INVOKER: it reads nights, stops, night_photos, night_tags,
--     night_likes and night_comments as the caller, so every live RLS policy
--     (private nights, private accounts, blocks, tags) applies exactly as it does
--     to the app's feed query today. Rows: the nights columns, plus the embeds the
--     app's feed select asks for, as JSON arrays with the same keys:
--       stops         stops(*)                    (by sort_order)
--       night_photos  night_photos(url,stop_id)   (by created_at, as the app orders them)
--       night_tags    night_tags(tagged_user_id)
--     plus feed_score double precision, ordered by feed_score desc.
--     CONTRACT NOTE: the score column is feed_score, not score: nights already
--     has a score column (the night's own rating) that the app decodes.
--     Candidates: nights by people the caller follows (the follows rows the
--     caller can read: the same set the app's feed filters on), created in the
--     last feed_candidate_days (30), newest feed_candidate_cap (300). Past those
--     the RPC returns no rows; the app pages on with the chronological feed
--     (SupabaseAPI.fetchRankedFeed documents the hand-off). p_limit is capped at
--     50 (the phone never ranks more than 50 rows).
--     Score (weights in algo_params):
--       recency      0.30  0.5 ^ (age_hours / feed_half_life_hours (36))
--       closeness    0.25  max(tier floor, 0.6 * min(nights out together in
--                          90 days, 5) / 5 + 0.4 * min(caller's likes and
--                          comments on the author in 60 days, 10) / 10);
--                          floor 0.6 out together, 0.35 mutual follow, 0.15 follow
--       you were there 0.15 caller tagged on it; plus feed_tagged_pin_boost (1)
--                          while younger than feed_tagged_pin_hours (48): pinned
--       quality      0.10  0.4 loved night + 0.3 a starred stop + 0.3 photos
--       social       0.10  ln(1 + likes and comments from people the caller
--                          follows) / ln(11), capped at 1
--       novelty      0.10  1 a place on the caller's open Want to try, else 0.6
--                          a place the caller has never logged, else 0.3
--     Older than feed_full_score_days (7): recency only (and their per-night
--     signals are not even read). Diversity: an author's 2nd night x
--     feed_diversity_2nd (0.6), 3rd and later x feed_diversity_3rd (0.35).
--     Spread (Ben, Dec 13: "never more than 2 in a row"): after scoring, the whole
--     candidate list is walked in feed_score order and never shows more than
--     feed_max_run (2) nights in a row by the same person
--     (lore_private.feed_author_spread). A night that would be a 3rd in a row waits
--     until just after the next night by someone else. The only exception is when no
--     one else is left to show. Paging (offset / limit) slices that spread order, so
--     page seams keep the rule too. Rows come in spread order, which is feed_score
--     order except for the nights the spread moved down.
--     All set-based SQL: each signal is one materialized CTE, scoring is one pass
--     over the candidates through one row of lookup maps, no per-row loops beyond
--     what the tables' own RLS policies evaluate on the rows kept.
--     EXPLAIN notes (local Postgres 16, 2,000 users, 97,782 follows, 20,000
--     nights, 60,000 stops, 39k likes; a viewer following 49 people, 230
--     candidates): 50-65 ms per page. Every filter on an RLS table is written as
--     "column = any(array)" or "column = (select auth.uid())", leakproof
--     conditions Postgres applies through an index before the RLS policies, so the
--     policies only run on the rows kept: nights via nights_user_id_created_at_idx
--     (new), tags via night_tags_tagged_user_id_idx / night_tags_one_per_person,
--     stops via stops_night_id_idx, photos via night_photos_night_id_idx, likes
--     and comments via their night_id / user_id indexes. No sequential scans. A
--     plain "column in (select ...)" here was 11 s (RLS ran on all 20k nights).
--     Most of the remaining time is the RLS policy functions on stops and likes.
--   * public.user_follow_suggestions: precomputed by the job, no direct access for the app (read through suggested_follows).
--     public.suggested_follows(p_limit int default 30) reads it (3 ms) and
--     re-checks follows, blocks, pending requests and dismissals live.
--     Tiers (score = tier base + in-tier score below 100):
--       1 out together (300): nights the caller can read where both were there
--         (owner or tagged); "Rank it too" copies collapse to one night
--         (coalesce(tagged_from_night_id, id), as PR #189). "You were out
--         together 3×", or "Tagged you on <title>" for one night the candidate
--         tagged the caller on (re-checked as readable when served).
--       2 out with your friends (200): readable nights where the candidate was
--         with people the caller follows. "Out with Sam and Ben 2×".
--       3 mutual friends (100): mutual friends = lore_private.friends_of(caller)
--         (follow either way, no blocks) connected to the candidate either way.
--         In-tier score = suggest_per_mutual (5) x mutuals - suggest_degree3_penalty
--         (2) when no one the caller follows follows the candidate, so 14 mutuals
--         at 3rd degree beat 1 at 2nd. "14 mutual friends".
--       4 contacts: there is no server-side contact store (match_contacts reads
--         the numbers the phone sends and keeps none), so tier 4 is not returned.
--         The app merges match_contacts results at the bottom, ranked by mutual
--         count (LoreCore mergingContactMatches). CONTRACT NOTE.
--     public.follow_suggestion_dismissals: the × on a card hides that person for
--     suggest_dismiss_days (90). Owner-only RLS.
--   * public.who_was_there_suggestions(p_with uuid[] default '{}', p_limit int default 12)
--     Live (23 ms), only people the caller follows (the taggable set), never
--     blocked, never the caller or anyone in p_with:
--       1 people the caller often goes out with: >= who_min_count (2) readable
--         nights together in who_days (180), recency-weighted. "Out 6×".
--       2 people usually out with anyone in p_with: >= 2 readable nights with
--         them. "with Sam".
--       3 mutual follows, most recent follow first. "Mutual".
--   * The job, lore_private.refresh_engagement(): every refresh_interval_minutes
--     (20) by pg_cron. Bounded: only users active in the last active_user_days
--     (14: opened the app, i.e. called suggested_follows, or logged a night),
--     stalest first, at most refresh_max_users_per_run (1000) per run, in batches
--     of refresh_batch_size (500). One run at a time (advisory lock). On the seed
--     above: 1,000 users in 31.5 s (about 31 ms each; about 43 ms once the held
--     hints file adds its work). At launch scale every active user is refreshed
--     every run. public.engagement_refresh() is the same job for service_role only.
--
-- Shared helpers (lore_private), defined once here. PR #189 (together_stats) and
-- the held file can switch to them:
--   param(key, default)                  a parameter value
--   core_place_key(name, lat, lng)       LoreCore placeKey exactly as PR #189
--       keys it inline: name lower-cased, NFD with U+0300-U+036F removed,
--       whitespace collapsed, trimmed; lat/lng rounded to 4 places half away from
--       zero, as Swift's Int((x * 10_000).rounded()). 'name|lat|lng', or null for
--       a blank name or missing / out-of-range coordinates. (The older
--       lore_private.place_key folds no accents and rounds differently.)
--   caller_can_read_night(night_id)      the four live SELECT policies on
--       public.nights (nights_select, blocks_hide_nights,
--       private_accounts_hide_nights, private_nights_hide_nights) and-ed, calling
--       the same helpers they call (can_see_night, night_tags_caller_is_tagged,
--       block_between, friend_profiles_can_view). No new visibility rule.
--   caller_readable_nights(ids), caller_readable_tags(night_ids)
--       the same rules written as joins, for checking hundreds of nights at once
--       (caller_can_read_night costs about five SECURITY DEFINER calls per night:
--       85 ms for 446 nights vs a few ms set-based).
--   caller_night_candidates(from, to)    the cheap superset to check: the caller's
--       own nights, followed people's and nights tagging the caller, by date.
--   as_viewer(uid)                       sets request.jwt claims for the rest of
--       the transaction, so the job can ask "could this viewer read it?" for each
--       viewer in a batch. postgres only.
-- The pgTAP file checks caller_can_read_night, caller_readable_nights and
-- caller_readable_tags against RLS for 8 viewers, night by night and tag by tag.
-- If a nights or night_tags SELECT policy changes, change these with it.
--
-- Scheduling. pg_cron is available on the project but was NOT enabled on
-- 2026-12-12 (list_extensions: installed_version null). This file enables it
-- (create extension if not exists pg_cron) when the server offers it and schedules
-- 'lore-engagement-refresh' every refresh_interval_minutes. After changing that
-- parameter run: select lore_private.schedule_engagement_refresh();
-- Alternative without pg_cron: a scheduled Edge Function (Supabase Cron
-- integration or any scheduler) that POSTs /rest/v1/rpc/engagement_refresh with
-- the service_role key every 20 minutes.
--
-- SECURITY DEFINER functions all have search_path = '' and schema-qualify every
-- name. EXECUTE: ranked_feed, suggested_follows, who_was_there_suggestions for
-- authenticated only; engagement_refresh for service_role only; the job, as_viewer
-- and touch_engagement_seen for postgres only; the read-only helpers for
-- authenticated (ranked_feed runs as the caller and needs them).
begin;

-- 0. Guard ------------------------------------------------------------------------
do $$
declare
  c text[];
begin
  foreach c slice 1 in array array[
    ['nights', 'visibility'], ['nights', 'date'], ['nights', 'bucket'], ['nights', 'created_at'],
    ['nights', 'tagged_from_night_id'], ['stops', 'highlight'], ['stops', 'latitude'],
    ['stops', 'longitude'], ['night_tags', 'tagged_user_id'], ['users', 'is_private'],
    ['follows', 'following_id'], ['blocks', 'blocked_id'], ['follow_requests', 'target_id'],
    ['want_to_do', 'done_at']
  ] loop
    if not exists (select 1 from pg_attribute a
                   where a.attrelid = to_regclass('public.' || c[1])
                     and a.attname = c[2] and a.attnum > 0 and not a.attisdropped) then
      raise exception 'public.%.% is missing; this file expects every earlier file in supabase/migrations applied. Nothing was changed.', c[1], c[2];
    end if;
  end loop;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null
     or to_regprocedure('public.can_see_night(uuid)') is null
     or to_regprocedure('public.night_tags_caller_is_tagged(uuid)') is null
     or to_regprocedure('public.friend_profiles_can_view(uuid)') is null
     or to_regprocedure('lore_private.friends_of(uuid)') is null
     or to_regprocedure('lore_private.safe_date(text)') is null then
    raise exception 'A helper (block_between, can_see_night, night_tags_caller_is_tagged, friend_profiles_can_view, friends_of, safe_date) is missing. Apply the earlier migrations first. Nothing was changed.';
  end if;
end $$;


-- 1. Parameters -------------------------------------------------------------------
create table if not exists public.algo_params (
  key         text primary key check (key ~ '^[a-z0-9_]{1,64}$'),
  value       numeric not null,
  later_value numeric,
  note        text
);
comment on table public.algo_params is
  'Tunable thresholds and weights for the engagement job and RPCs. Read on every run, so a row update changes behaviour without an app release. later_value is the planned post-launch value, for reference only.';

alter table public.algo_params enable row level security;
drop policy if exists algo_params_read on public.algo_params;
create policy algo_params_read on public.algo_params for select to authenticated using (true);
revoke all on public.algo_params from public, anon, authenticated;
grant select on public.algo_params to authenticated;
grant select, insert, update, delete on public.algo_params to service_role;

insert into public.algo_params (key, value, later_value, note) values
  ('refresh_interval_minutes',      20,   20,   'pg_cron cadence of lore_private.refresh_engagement (re-run schedule_engagement_refresh after a change)'),
  ('active_user_days',              14,   14,   'Only users active this recently are refreshed'),
  ('refresh_max_users_per_run',     1000, 1000, 'Users refreshed per run, stalest first (about 30 ms each)'),
  ('refresh_batch_size',            500,  500,  'Users per batch inside a run'),
  ('feed_w_recency',                0.30, 0.30, 'Feed weight: recency'),
  ('feed_w_closeness',              0.25, 0.25, 'Feed weight: closeness to the author'),
  ('feed_w_you_were_there',         0.15, 0.15, 'Feed weight: the viewer is tagged on the night'),
  ('feed_w_quality',                0.10, 0.10, 'Feed weight: loved night, starred stop, photos'),
  ('feed_w_social',                 0.10, 0.10, 'Feed weight: likes and comments from people the viewer follows'),
  ('feed_w_novelty',                0.10, 0.10, 'Feed weight: a Want to try place or a place the viewer has never logged'),
  ('feed_half_life_hours',          36,   36,   'Recency half-life'),
  ('feed_full_score_days',          7,    7,    'Older nights are scored on recency only'),
  ('feed_candidate_days',           30,   30,   'Feed candidates: nights this recent'),
  ('feed_candidate_cap',            300,  300,  'Feed candidates: at most this many, newest first, before scoring'),
  ('feed_diversity_2nd',            0.6,  0.6,  'Multiplier on an author''s 2nd night'),
  ('feed_diversity_3rd',            0.35, 0.35, 'Multiplier on an author''s 3rd and later nights'),
  ('feed_max_run',                  2,    2,    'Never more than this many nights in a row by one person (0 turns the spread off)'),
  ('feed_tagged_pin_hours',         48,   48,   'A night the viewer is tagged on is pinned near the top this long'),
  ('feed_tagged_pin_boost',         1,    1,    'Score added to pin it'),
  ('feed_together_days',            90,   90,   'Closeness: nights out together in this window'),
  ('feed_interaction_days',         60,   60,   'Closeness: the viewer''s likes and comments on the author in this window'),
  ('suggest_tier1_base',            300,  300,  'Suggested follows: base score, out together / tagged you'),
  ('suggest_tier2_base',            200,  200,  'Suggested follows: base score, out with your friends'),
  ('suggest_tier3_base',            100,  100,  'Suggested follows: base score, mutual friends'),
  ('suggest_per_night',             20,   20,   'Suggested follows: in-tier score per night together'),
  ('suggest_per_mutual',            5,    5,    'Suggested follows: in-tier score per mutual friend'),
  ('suggest_degree3_penalty',       2,    2,    'Suggested follows: penalty for a 3rd-degree person (less than one mutual)'),
  ('suggest_days',                  365,  365,  'Suggested follows: nights this recent'),
  ('suggest_max',                   30,   30,   'Suggested follows stored per viewer'),
  ('suggest_dismiss_days',          90,   90,   'How long a dismissed suggestion stays hidden'),
  ('who_days',                      180,  180,  'Who was there: nights this recent'),
  ('who_min_count',                 2,    2,    'Who was there: nights together (or pair count) before it counts'),
  ('who_half_life_days',            60,   60,   'Who was there: recency weighting')
on conflict (key) do nothing;


-- 2. Shared helpers ---------------------------------------------------------------
create or replace function lore_private.param(p_key text, p_default numeric)
returns numeric
language sql
stable
set search_path = ''
as $$
  select coalesce((select a.value from public.algo_params a where a.key = p_key), p_default);
$$;

-- LoreCore placeKey, keyed exactly as PR #189 keys it inline.
create or replace function lore_private.core_place_key(p_name text, p_lat double precision, p_lng double precision)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when p_name is null or p_lat is null or p_lng is null
         or p_lat not between -90 and 90 or p_lng not between -180 and 180 then null
    else nullif(btrim(regexp_replace(
                  regexp_replace(normalize(lower(p_name), NFD), '[̀-ͯ]', '', 'g'),
                  '\s+', ' ', 'g')), '')
         || '|' || ((sign(p_lat) * floor(abs(p_lat) * 10000 + 0.5))::bigint)::text
         || '|' || ((sign(p_lng) * floor(abs(p_lng) * 10000 + 0.5))::bigint)::text
  end;
$$;

-- The four live SELECT policies on public.nights, and-ed, for auth.uid().
create or replace function lore_private.caller_can_read_night(p_night_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.nights n
    where n.id = p_night_id
      and auth.uid() is not null
      and (
        n.user_id = auth.uid()
        or (
          -- nights_select (permissive)
          (public.can_see_night(n.id) or public.night_tags_caller_is_tagged(n.id))
          -- blocks_hide_nights (restrictive)
          and not lore_private.block_between(auth.uid(), n.user_id)
          -- private_accounts_hide_nights (restrictive)
          and public.friend_profiles_can_view(n.user_id)
          -- private_nights_hide_nights (restrictive)
          and n.visibility = 'public'
        )
      )
  );
$$;

-- The cheap superset of nights the caller might read, dated p_from..p_to
-- (yyyy-MM-dd, inclusive; null p_to = no upper bound): the caller's own nights,
-- nights of people the caller follows, and nights tagging the caller. Callers
-- then keep only those caller_can_read_night says yes to, so the (costlier)
-- visibility check runs on these rows only, through the indexes on
-- nights(user_id, date) and night_tags(tagged_user_id).
create or replace function lore_private.caller_night_candidates(p_from text, p_to text)
returns uuid[]
language sql
stable
security definer
set search_path = ''
as $$
  select array(
    select n.id from public.nights n
    where n.user_id = any(array(select f.following_id from public.follows f
                                where f.follower_id = auth.uid()) || auth.uid())
      and n.date >= p_from and (p_to is null or n.date <= p_to)
    union
    select n.id from public.nights n
    where n.id = any(array(select t.night_id from public.night_tags t
                           where t.tagged_user_id = auth.uid()))
      and n.date >= p_from and (p_to is null or n.date <= p_to)
  );
$$;

-- Set-based forms of the same rules, for jobs and RPCs that check hundreds of
-- nights at once (caller_can_read_night costs about five SECURITY DEFINER calls
-- per night). Same terms, written as joins: the pgTAP file checks both against
-- RLS for every fixture viewer and night. If a nights or night_tags SELECT policy
-- changes, change caller_can_read_night, caller_readable_nights and
-- caller_readable_tags with it.
--   caller_readable_nights(ids): the given nights the caller can read
--     (nights_select: owner, follows the owner, or tagged; blocks_hide_nights;
--     private_accounts_hide_nights; private_nights_hide_nights).
--   caller_readable_tags(night_ids): the tag rows on those nights the caller can
--     read (night_tags_select: their own tag, or the night is theirs or a followed
--     person's; blocks_hide_night_tags; private_nights_hide_night_tags).
create or replace function lore_private.caller_readable_nights(p_ids uuid[])
returns table (id uuid, user_id uuid, title text, date text, bucket text,
               created_at timestamptz, tagged_from_night_id uuid)
language sql
stable
security definer
set search_path = ''
as $$
  with me as (select auth.uid() as uid)
  select n.id, n.user_id, n.title, n.date, n.bucket, n.created_at, n.tagged_from_night_id
  from public.nights n
  cross join me
  where n.id = any(p_ids)
    and me.uid is not null
    and (
      n.user_id = me.uid
      or (
        (exists (select 1 from public.follows f where f.follower_id = me.uid and f.following_id = n.user_id)
         or exists (select 1 from public.night_tags t where t.night_id = n.id and t.tagged_user_id = me.uid))
        and not exists (select 1 from public.blocks b
                        where (b.blocker_id = me.uid and b.blocked_id = n.user_id)
                           or (b.blocker_id = n.user_id and b.blocked_id = me.uid))
        and not exists (select 1 from public.users u
                        where u.id = n.user_id and u.is_private
                          and not exists (select 1 from public.follows f
                                          where f.follower_id = me.uid and f.following_id = u.id))
        and n.visibility = 'public'
      )
    );
$$;

create or replace function lore_private.caller_readable_tags(p_night_ids uuid[])
returns table (night_id uuid, tagged_user_id uuid, tagged_by uuid)
language sql
stable
security definer
set search_path = ''
as $$
  with me as (select auth.uid() as uid)
  select t.night_id, t.tagged_user_id, t.tagged_by
  from public.night_tags t
  join public.nights n on n.id = t.night_id
  cross join me
  where t.night_id = any(p_night_ids)
    and me.uid is not null
    and (t.tagged_user_id = me.uid
         or n.user_id = me.uid
         or exists (select 1 from public.follows f where f.follower_id = me.uid and f.following_id = n.user_id))
    and not exists (select 1 from public.blocks b
                    where (b.blocker_id = me.uid and b.blocked_id in (t.tagged_user_id, t.tagged_by))
                       or (b.blocked_id = me.uid and b.blocker_id in (t.tagged_user_id, t.tagged_by))
                       or (b.blocker_id = t.tagged_user_id and b.blocked_id = t.tagged_by)
                       or (b.blocker_id = t.tagged_by and b.blocked_id = t.tagged_user_id))
    and (n.visibility = 'public' or n.user_id = me.uid);
$$;

create or replace function lore_private.as_viewer(p_uid uuid)
returns void
language sql
volatile
set search_path = ''
as $$
  select set_config('request.jwt.claim.sub', coalesce(p_uid::text, ''), true),
         set_config('request.jwt.claims',
                    case when p_uid is null then ''
                         else json_build_object('sub', p_uid, 'role', 'authenticated')::text end,
                    true);
$$;


-- 3. Activity and refresh bookkeeping ---------------------------------------------
-- Who has opened the app lately (touched by suggested_follows; my_hints too once the held file is applied).
create table if not exists lore_private.engagement_seen (
  user_id uuid primary key references auth.users(id) on delete cascade,
  seen_at timestamptz not null default now()
);
create table if not exists lore_private.engagement_refresh_state (
  user_id      uuid primary key references auth.users(id) on delete cascade,
  refreshed_at timestamptz not null default now()
);
alter table lore_private.engagement_seen enable row level security;
alter table lore_private.engagement_refresh_state enable row level security;
revoke all on lore_private.engagement_seen, lore_private.engagement_refresh_state
  from public, anon, authenticated;

-- caller_night_candidates reads nights by owner and date.
create index if not exists nights_user_id_date_idx on public.nights (user_id, date);

create or replace function lore_private.touch_engagement_seen(p_uid uuid)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  insert into lore_private.engagement_seen as e (user_id, seen_at)
  select p_uid, now()
  where p_uid is not null and exists (select 1 from auth.users au where au.id = p_uid)
  on conflict (user_id) do update set seen_at = excluded.seen_at
    where e.seen_at < now() - interval '1 hour';
$$;


-- 4. Indexes ----------------------------------------------------------------------
create index if not exists nights_user_id_created_at_idx on public.nights (user_id, created_at desc);


-- 5. Helpers ----------------------------------------------------------------------
-- Who follows the caller, without blocks. Caller only: takes no user id.
create or replace function lore_private.caller_followers()
returns table (follower_id uuid, followed_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select f.follower_id, f.created_at
  from public.follows f
  where f.following_id = auth.uid()
    and not lore_private.block_between(auth.uid(), f.follower_id);
$$;
revoke all on function lore_private.caller_followers() from public, anon;
grant execute on function lore_private.caller_followers() to authenticated, service_role;


-- 6. ranked_feed ------------------------------------------------------------------
-- The feed's author spread (Ben, Dec 13: "never more than 2 in a row"). Takes the
-- authors of the feed in score order and returns the order to show them in, as
-- 1-based positions into p_authors. Walks the list in order; a night that would
-- make more than p_max_run in a row by one person waits, and the next night by
-- someone else goes first. Everything else keeps its order, and nothing is dropped.
-- Only when no one else is left does a longer run show. p_max_run < 1 or null:
-- unchanged order. Pure (no table reads); LoreCore feedAuthorSpread is the same rule.
create or replace function lore_private.feed_author_spread(p_authors uuid[], p_max_run integer)
returns integer[]
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_n        integer := coalesce(cardinality(p_authors), 0);
  v_used     boolean[];
  v_out      integer[] := '{}';
  v_run_by   uuid;
  v_run_len  integer := 0;
  v_first    integer := 1;
  v_pick     integer;
  v_i        integer;
begin
  if v_n = 0 then
    return v_out;
  end if;
  if p_max_run is null or p_max_run < 1 then
    return array(select g from generate_series(1, v_n) as g);
  end if;
  v_used := array_fill(false, array[v_n]);
  for k in 1..v_n loop
    while v_used[v_first] loop
      v_first := v_first + 1;
    end loop;
    v_pick := v_first;
    if v_run_len >= p_max_run and p_authors[v_pick] is not distinct from v_run_by then
      v_i := v_pick + 1;
      while v_i <= v_n and (v_used[v_i] or p_authors[v_i] is not distinct from v_run_by) loop
        v_i := v_i + 1;
      end loop;
      if v_i <= v_n then
        v_pick := v_i;
      end if;
    end if;
    v_used[v_pick] := true;
    v_out := v_out || v_pick;
    if v_run_len > 0 and p_authors[v_pick] is not distinct from v_run_by then
      v_run_len := v_run_len + 1;
    else
      v_run_by := p_authors[v_pick];
      v_run_len := 1;
    end if;
  end loop;
  return v_out;
end;
$$;

revoke all on function lore_private.feed_author_spread(uuid[], integer) from public, anon;
grant execute on function lore_private.feed_author_spread(uuid[], integer) to authenticated, service_role;

create or replace function public.ranked_feed(p_offset integer default 0, p_limit integer default 20)
returns table (
  id uuid,
  user_id uuid,
  title text,
  person text,
  date text,
  score double precision,
  bucket text,
  created_at timestamptz,
  card_url text,
  rank_index integer,
  tagged_from_night_id uuid,
  visibility text,
  stops jsonb,
  night_photos jsonb,
  night_tags jsonb,
  feed_score double precision
)
language sql
stable
security invoker
set search_path = ''
as $$
  with
  prm as (
    select lore_private.param('feed_w_recency', 0.30)::float8        as w_rec,
           lore_private.param('feed_w_closeness', 0.25)::float8      as w_clo,
           lore_private.param('feed_w_you_were_there', 0.15)::float8 as w_there,
           lore_private.param('feed_w_quality', 0.10)::float8        as w_q,
           lore_private.param('feed_w_social', 0.10)::float8         as w_soc,
           lore_private.param('feed_w_novelty', 0.10)::float8        as w_nov,
           greatest(lore_private.param('feed_half_life_hours', 36), 1)::float8 as half_life,
           lore_private.param('feed_full_score_days', 7)::float8     as full_days,
           lore_private.param('feed_candidate_days', 30)::int        as cand_days,
           lore_private.param('feed_candidate_cap', 300)::int        as cand_cap,
           lore_private.param('feed_diversity_2nd', 0.6)::float8     as div2,
           lore_private.param('feed_diversity_3rd', 0.35)::float8    as div3,
           lore_private.param('feed_max_run', 2)::int                as max_run,
           lore_private.param('feed_tagged_pin_hours', 48)::float8   as pin_hours,
           lore_private.param('feed_tagged_pin_boost', 1)::float8    as pin_boost,
           lore_private.param('feed_together_days', 90)::int         as together_days,
           lore_private.param('feed_interaction_days', 60)::int      as inter_days
  ),
  -- Filters on RLS tables are written as "column = any(array)" / "column =
  -- (select auth.uid())": leakproof conditions Postgres may apply through an index
  -- before the tables' RLS policies, so policies run only on the rows kept (as the
  -- app's own feed query, user_id=in.(...), does today). "column in (select ...)"
  -- would be a join, applied after RLS had run on every row of the table.
  followed as materialized (
    select coalesce(array_agg(f.following_id), '{}'::uuid[]) as a
    from public.follows f
    where f.follower_id = (select auth.uid())
  ),
  -- Bounded candidate set: followed authors, recent, newest first, capped.
  cand as materialized (
    select n.*
    from public.nights n
    where n.user_id = any((select a from followed)::uuid[])
      and n.created_at > now() - make_interval(days => (select cand_days from prm))
    order by n.created_at desc, n.id desc
    limit (select cand_cap from prm)
  ),
  -- Only nights young enough to get the full score need the per-night signals:
  -- older ones are scored on recency alone.
  cids as materialized (
    select coalesce(array_agg(c.id), '{}'::uuid[]) as a
    from cand c
    where c.created_at > now() - make_interval(days => (select full_days from prm)::int)
  ),
  authors as materialized (select distinct c.user_id from cand c),
  -- You were there: the caller's own tag rows on candidate nights.
  tagged_me as materialized (
    select distinct t.night_id
    from public.night_tags t
    where t.tagged_user_id = (select auth.uid())
      and t.night_id = any((select a from cids)::uuid[])
  ),
  -- Nights the caller was on in the closeness window: their own, and ones tagging them.
  my_recent as materialized (
    select n.id, coalesce(n.tagged_from_night_id, n.id) as k
    from public.nights n
    where n.user_id = (select auth.uid())
      and n.created_at > now() - make_interval(days => (select together_days from prm))
    union
    select n.id, coalesce(n.tagged_from_night_id, n.id)
    from public.nights n
    where n.id = any(array(select t.night_id from public.night_tags t
                           where t.tagged_user_id = (select auth.uid())))
      and n.created_at > now() - make_interval(days => (select together_days from prm))
  ),
  my_recent_ids as materialized (select coalesce(array_agg(m.id), '{}'::uuid[]) as a from my_recent m),
  together as materialized (
    select x.person, count(distinct x.k)::int as nights
    from (
      select n.user_id as person, m.k
      from my_recent m join public.nights n on n.id = m.id
      union all
      select t.tagged_user_id, m.k
      from public.night_tags t join my_recent m on m.id = t.night_id
      where t.night_id = any((select a from my_recent_ids)::uuid[])
    ) x
    where x.person in (select a.user_id from authors a)
    group by x.person
  ),
  interactions as materialized (
    select y.author, count(*)::int as n
    from (
      select n.user_id as author
      from public.nights n
      join (select l.night_id from public.night_likes l
            where l.user_id = (select auth.uid())
              and l.created_at > now() - make_interval(days => (select inter_days from prm))) l
        on l.night_id = n.id
      where n.user_id = any((select a from followed)::uuid[])
      union all
      select n.user_id
      from public.nights n
      join (select cm.night_id from public.night_comments cm
            where cm.user_id = (select auth.uid())
              and cm.created_at > now() - make_interval(days => (select inter_days from prm))) cm
        on cm.night_id = n.id
      where n.user_id = any((select a from followed)::uuid[])
    ) y
    where y.author in (select a.user_id from authors a)
    group by y.author
  ),
  followers as materialized (select cf.follower_id from lore_private.caller_followers() cf),
  stop_sig as materialized (
    select s.night_id,
           bool_or(coalesce(s.highlight, false)) as starred,
           array_agg(lore_private.core_place_key(s.name, s.latitude, s.longitude))
             filter (where s.latitude is not null) as keys,
           array_agg(lower(btrim(s.name))) as names
    from public.stops s
    where s.night_id = any((select a from cids)::uuid[])
    group by s.night_id
  ),
  photo_sig as materialized (
    select distinct p.night_id from public.night_photos p
    where p.night_id = any((select a from cids)::uuid[])
  ),
  social as materialized (
    select z.night_id, count(*)::int as n
    from (
      select l.night_id, l.user_id from public.night_likes l
      where l.night_id = any((select a from cids)::uuid[])
        and l.user_id = any((select a from followed)::uuid[])
      union all
      select cm.night_id, cm.user_id from public.night_comments cm
      where cm.night_id = any((select a from cids)::uuid[])
        and cm.user_id = any((select a from followed)::uuid[])
    ) z
    group by z.night_id
  ),
  my_keys as materialized (
    select distinct lore_private.core_place_key(s.name, s.latitude, s.longitude) as k
    from public.stops s
    where s.night_id = any(array(select n.id from public.nights n where n.user_id = (select auth.uid())))
      and s.latitude is not null
  ),
  want as materialized (
    select lore_private.core_place_key(w.place_name, w.lat, w.lng) as k,
           lower(btrim(w.place_name)) as name
    from public.want_to_do w
    where w.user_id = (select auth.uid()) and w.done_at is null
  ),
  novelty as materialized (
    select ss.night_id,
           case
             when exists (select 1 from want w
                          where w.k = any(ss.keys)
                             or (w.k is null and w.name = any(ss.names))) then 1.0
             when exists (select 1 from unnest(ss.keys) as u(k)
                          where u.k is not null and u.k not in (select mk.k from my_keys mk where mk.k is not null)) then 0.6
             else 0.3
           end::float8 as v
    from stop_sig ss
  ),
  -- One row of lookup maps (night or author id -> signal), so scoring is a single
  -- pass over the candidates with no join per signal.
  maps as materialized (
    select
      (select coalesce(jsonb_object_agg(t.night_id::text, true), '{}'::jsonb) from tagged_me t) as there,
      (select coalesce(jsonb_object_agg(t.person::text, t.nights), '{}'::jsonb) from together t) as together,
      (select coalesce(jsonb_object_agg(i.author::text, i.n), '{}'::jsonb) from interactions i) as inter,
      (select coalesce(jsonb_object_agg(f.follower_id::text, true), '{}'::jsonb) from followers f) as follows_me,
      (select coalesce(jsonb_object_agg(ss.night_id::text, ss.starred), '{}'::jsonb) from stop_sig ss) as starred,
      (select coalesce(jsonb_object_agg(ph.night_id::text, true), '{}'::jsonb) from photo_sig ph) as photos,
      (select coalesce(jsonb_object_agg(so.night_id::text, so.n), '{}'::jsonb) from social so) as social,
      (select coalesce(jsonb_object_agg(nv.night_id::text, nv.v), '{}'::jsonb) from novelty nv) as novelty
  ),
  scored as (
    select c.*,
           extract(epoch from (now() - c.created_at)) / 3600.0 as age_h,
           (mp.there ? c.id::text) as there,
           coalesce((mp.together ->> c.user_id::text)::int, 0) as together_n,
           coalesce((mp.inter ->> c.user_id::text)::int, 0) as inter_n,
           (mp.follows_me ? c.user_id::text) as mutual,
           (case when c.bucket = 'loved' then 0.4 else 0 end
            + case when coalesce((mp.starred ->> c.id::text)::boolean, false) then 0.3 else 0 end
            + case when mp.photos ? c.id::text then 0.3 else 0 end)::float8 as quality,
           least(1.0, ln(1 + coalesce((mp.social ->> c.id::text)::int, 0)) / ln(11))::float8 as social,
           coalesce((mp.novelty ->> c.id::text)::float8, 0.3) as novelty
    from cand c
    cross join maps mp
  ),
  raw as (
    select s.*,
           power(0.5, greatest(s.age_h, 0) / prm.half_life) as recency,
           greatest(
             case when s.together_n > 0 then 0.6 when s.mutual then 0.35 else 0.15 end,
             0.6 * least(s.together_n, 5) / 5.0 + 0.4 * least(s.inter_n, 10) / 10.0
           ) as closeness,
           prm.*
    from scored s cross join prm
  ),
  raw2 as (
    select r.*,
           case
             when r.age_h > r.full_days * 24 then r.w_rec * r.recency
             else r.w_rec * r.recency
                + r.w_clo * r.closeness
                + r.w_there * (case when r.there then 1 else 0 end)
                + r.w_q * r.quality
                + r.w_soc * r.social
                + r.w_nov * r.novelty
                + case when r.there and r.age_h < r.pin_hours then r.pin_boost else 0 end
           end as raw_score
    from raw r
  ),
  ranked as (
    select r.*,
           r.raw_score * case row_number() over (partition by r.user_id
                                                 order by r.raw_score desc, r.created_at desc, r.id desc)
                           when 1 then 1.0
                           when 2 then r.div2
                           else r.div3
                         end as fs
    from raw2 r
  ),
  -- Spread: never more than feed_max_run nights in a row by one person, over the
  -- whole candidate list, so every page and every page seam keeps the rule.
  ordered as materialized (
    select array_agg(r.id order by r.fs desc, r.created_at desc, r.id desc) as ids,
           array_agg(r.user_id order by r.fs desc, r.created_at desc, r.id desc) as authors
    from ranked r
  ),
  spread as materialized (
    select o.ids[sp.src] as id, sp.pos
    from ordered o
    cross join lateral unnest(lore_private.feed_author_spread(o.authors, (select max_run from prm)))
      with ordinality as sp(src, pos)
  ),
  page as (
    select r.*, sp.pos
    from ranked r
    join spread sp on sp.id = r.id
    order by sp.pos
    offset greatest(coalesce(p_offset, 0), 0)
    limit least(greatest(coalesce(p_limit, 20), 1), 50)
  )
  select pg.id, pg.user_id, pg.title, pg.person, pg.date, pg.score, pg.bucket, pg.created_at,
         pg.card_url, pg.rank_index, pg.tagged_from_night_id, pg.visibility,
         coalesce((select jsonb_agg(to_jsonb(s) order by s.sort_order nulls last, s.id)
                   from public.stops s where s.night_id = pg.id), '[]'::jsonb),
         coalesce((select jsonb_agg(jsonb_build_object('url', p.url, 'stop_id', p.stop_id)
                                    order by p.created_at, p.id)
                   from public.night_photos p where p.night_id = pg.id), '[]'::jsonb),
         coalesce((select jsonb_agg(jsonb_build_object('tagged_user_id', t.tagged_user_id)
                                    order by t.created_at, t.id)
                   from public.night_tags t where t.night_id = pg.id), '[]'::jsonb),
         pg.fs::float8
  from page pg
  order by pg.pos;
$$;

revoke all on function public.ranked_feed(integer, integer) from public, anon;
grant execute on function public.ranked_feed(integer, integer) to authenticated;


-- 7. Suggested follows: tables ----------------------------------------------------
create table if not exists public.user_follow_suggestions (
  user_id         uuid not null references public.users(id) on delete cascade,
  candidate_id    uuid not null references public.users(id) on delete cascade,
  tier            smallint not null check (tier between 1 and 4),
  reason          text not null,
  mutual_count    integer not null default 0,
  score           double precision not null,
  reason_night_id uuid references public.nights(id) on delete set null,
  reason_user_ids uuid[] not null default '{}',
  computed_at     timestamptz not null default now(),
  primary key (user_id, candidate_id),
  check (user_id <> candidate_id)
);
create index if not exists user_follow_suggestions_rank_idx
  on public.user_follow_suggestions (user_id, score desc);
create index if not exists user_follow_suggestions_candidate_idx
  on public.user_follow_suggestions (candidate_id);
comment on table public.user_follow_suggestions is
  'Precomputed suggested follows per viewer, written by lore_private.refresh_engagement. No direct access for the app roles. Read through public.suggested_follows.';
alter table public.user_follow_suggestions enable row level security;
drop policy if exists user_follow_suggestions_select_own on public.user_follow_suggestions;
-- No policy and no grant for authenticated, on purpose: the app reads only through
-- public.suggested_follows, which re-checks blocks, dismissals and night visibility.
-- A direct SELECT would skip those checks (a night title after the night went
-- private, who blocked the viewer).
revoke all on public.user_follow_suggestions from public, anon, authenticated;
grant select, insert, update, delete on public.user_follow_suggestions to service_role;

create table if not exists public.follow_suggestion_dismissals (
  user_id      uuid not null default auth.uid() references public.users(id) on delete cascade,
  candidate_id uuid not null references public.users(id) on delete cascade,
  dismissed_at timestamptz not null default now(),
  primary key (user_id, candidate_id)
);
create index if not exists follow_suggestion_dismissals_candidate_idx
  on public.follow_suggestion_dismissals (candidate_id);
alter table public.follow_suggestion_dismissals enable row level security;
drop policy if exists follow_suggestion_dismissals_select_own on public.follow_suggestion_dismissals;
drop policy if exists follow_suggestion_dismissals_insert_own on public.follow_suggestion_dismissals;
drop policy if exists follow_suggestion_dismissals_delete_own on public.follow_suggestion_dismissals;
create policy follow_suggestion_dismissals_select_own on public.follow_suggestion_dismissals for select to authenticated
  using (user_id = (select auth.uid()));
create policy follow_suggestion_dismissals_insert_own on public.follow_suggestion_dismissals for insert to authenticated
  with check (user_id = (select auth.uid()) and candidate_id <> user_id);
create policy follow_suggestion_dismissals_delete_own on public.follow_suggestion_dismissals for delete to authenticated
  using (user_id = (select auth.uid()));
revoke all on public.follow_suggestion_dismissals from public, anon, authenticated;
grant select, delete on public.follow_suggestion_dismissals to authenticated;
grant insert (candidate_id) on public.follow_suggestion_dismissals to authenticated;
grant select, insert, update, delete on public.follow_suggestion_dismissals to service_role;


-- 8. Suggested follows: the per-batch refresh -------------------------------------
create or replace function lore_private.refresh_follow_suggestions(p_users uuid[])
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_t1      numeric := lore_private.param('suggest_tier1_base', 300);
  v_t2      numeric := lore_private.param('suggest_tier2_base', 200);
  v_t3      numeric := lore_private.param('suggest_tier3_base', 100);
  v_night   numeric := lore_private.param('suggest_per_night', 20);
  v_mutual  numeric := lore_private.param('suggest_per_mutual', 5);
  v_deg3    numeric := lore_private.param('suggest_degree3_penalty', 2);
  v_days    int := lore_private.param('suggest_days', 365)::int;
  v_max     int := lore_private.param('suggest_max', 30)::int;
  v_dismiss int := lore_private.param('suggest_dismiss_days', 90)::int;
  v_uid     uuid;
  v_n       int := 0;
  v_saved_sub text := current_setting('request.jwt.claim.sub', true);
  v_saved     text := current_setting('request.jwt.claims', true);
begin
  foreach v_uid in array coalesce(p_users, '{}') loop
    continue when not exists (select 1 from public.users u where u.id = v_uid);
    perform lore_private.as_viewer(v_uid);
    delete from public.user_follow_suggestions s where s.user_id = v_uid;

    insert into public.user_follow_suggestions
      (user_id, candidate_id, tier, reason, mutual_count, score, reason_night_id, reason_user_ids)
    with
    fol as (select f.following_id as uid from public.follows f where f.follower_id = v_uid),
    excluded as (
      select v_uid as uid
      union select fol.uid from fol
      union select b.blocked_id from public.blocks b where b.blocker_id = v_uid
      union select b.blocker_id from public.blocks b where b.blocked_id = v_uid
      union select r.target_id from public.follow_requests r where r.requester_id = v_uid
      union select d.candidate_id from public.follow_suggestion_dismissals d
            where d.user_id = v_uid and d.dismissed_at > now() - make_interval(days => v_dismiss)
    ),
    -- Nights the viewer can read: theirs, people they follow, nights tagging them.
    vis as (
      select n.id, n.user_id as owner, n.title, coalesce(n.tagged_from_night_id, n.id) as k,
             lore_private.safe_date(n.date) as d
      from lore_private.caller_readable_nights(lore_private.caller_night_candidates(
                to_char(current_date - v_days, 'YYYY-MM-DD'), null)) n
    ),
    vis_ids as materialized (select array_agg(v.id) as a from vis v),
    -- Who was on each: the owner, and tagged people whose tag row the viewer may
    -- read (night_tags_select and blocks_hide_night_tags, as the viewer).
    parts as (
      select v.id, v.k, v.d, v.owner, v.owner as person from vis v
      union
      select v.id, v.k, v.d, v.owner, t.tagged_user_id
      from vis v
      join lore_private.caller_readable_tags((select a from vis_ids)) t on t.night_id = v.id
    ),
    mine as (select distinct p.id from parts p where p.person = v_uid),
    -- Tier 1: out together.
    t1 as (
      select p.person as cand, count(distinct p.k)::int as n, max(p.d) as last_d
      from parts p
      where p.id in (select mine.id from mine)
        and p.person not in (select e.uid from excluded e)
      group by p.person
    ),
    tagged_you as (
      select distinct on (p.owner) p.owner as cand, p.id as night_id, p.d
      from parts p join vis v on v.id = p.id
      where p.person = v_uid and p.owner <> v_uid
      order by p.owner, p.d desc nulls last, p.id
    ),
    -- Tier 2: out with people the viewer follows.
    pairs as (
      select c.person as cand, f.person as friend, count(distinct c.k)::int as n
      from parts c
      join parts f on f.id = c.id and f.person in (select fol.uid from fol)
      where c.person not in (select e.uid from excluded e)
        and c.person not in (select t1.cand from t1)
      group by c.person, f.person
    ),
    t2 as (
      select pr.cand,
             (select count(distinct p2.k)::int from parts p2
               where p2.person = pr.cand
                 and p2.id in (select pf.id from parts pf where pf.person in (select fol.uid from fol))) as n,
             array_agg(pr.friend order by pr.n desc, pr.friend) as friends
      from pairs pr
      group by pr.cand
    ),
    -- Tier 3: mutual friends (friends_of: follow either way, no blocks).
    -- A private account the viewer doesn't follow is left out: its follows and followers
    -- must not surface as "1 mutual friend" suggestions.
    mutual_base as (
      select fr.friend_id as m from lore_private.friends_of(v_uid) fr
      where not exists (select 1 from public.users pu
                        where pu.id = fr.friend_id and pu.is_private
                          and fr.friend_id not in (select fol.uid from fol))
      limit 500
    ),
    edges as (
      select f.following_id as cand, f.follower_id as m, true as m_follows
      from public.follows f where f.follower_id in (select mb.m from mutual_base mb)
      union all
      select f.follower_id, f.following_id, false
      from public.follows f where f.following_id in (select mb.m from mutual_base mb)
    ),
    mutuals as (
      select e.cand, count(distinct e.m)::int as n,
             bool_or(e.m_follows and e.m in (select fol.uid from fol)) as second_degree
      from edges e
      where e.cand not in (select x.uid from excluded x)
      group by e.cand
    ),
    t3 as (
      select mu.cand,
             mu.n || case when mu.n = 1 then ' mutual friend' else ' mutual friends' end as reason,
             v_t3 + least(99, greatest(0, v_mutual * mu.n - case when mu.second_degree then 0 else v_deg3 end)) as score
      from mutuals mu
      where mu.cand not in (select t1.cand from t1)
        and mu.cand not in (select t2.cand from t2)
      order by 3 desc, mu.cand
      limit 200
    ),
    named as (
      select u.id, split_part(coalesce(nullif(btrim(u.display_name), ''), u.username), ' ', 1) as first_name
      from public.users u
    ),
    all_rows as (
      select t1.cand, 1 as tier,
             case when t1.n = 1 and ty.night_id is not null and nullif(btrim(v.title), '') is not null
                  then 'Tagged you on ' || btrim(v.title)
                  else 'You were out together ' || t1.n || '×' end as reason,
             v_t1 + least(99, v_night * t1.n
                              + 10 * power(0.5, greatest(current_date - coalesce(t1.last_d, current_date), 0) / 30.0)) as score,
             case when t1.n = 1 then ty.night_id end as reason_night_id,
             '{}'::uuid[] as reason_user_ids
      from t1
      left join tagged_you ty on ty.cand = t1.cand
      left join vis v on v.id = ty.night_id
      union all
      select t2.cand, 2,
             'Out with ' || (select string_agg(nm.first_name, ' and ' order by array_position(t2.friends, nm.id))
                             from named nm where nm.id = any(t2.friends[1:2]))
               || ' ' || t2.n || '×',
             v_t2 + least(99, v_night * t2.n),
             null,
             t2.friends[1:2]
      from t2
      where t2.n >= 1
      union all
      select t3.cand, 3, t3.reason, t3.score, null, '{}'::uuid[]
      from t3
    )
    select v_uid, r.cand, r.tier, r.reason, coalesce(mu.n, 0), r.score, r.reason_night_id, r.reason_user_ids
    from all_rows r
    join public.users u on u.id = r.cand
    left join mutuals mu on mu.cand = r.cand
    order by r.score desc, r.cand
    limit v_max;

    v_n := v_n + 1;
  end loop;
  perform set_config('request.jwt.claim.sub', coalesce(v_saved_sub, ''), true);
  perform set_config('request.jwt.claims', coalesce(v_saved, ''), true);
  return v_n;
end $$;


-- 9. Suggested follows: the read --------------------------------------------------
create or replace function public.suggested_follows(p_limit integer default 30)
returns table (
  user_id uuid,
  username text,
  display_name text,
  avatar_url text,
  tier integer,
  reason text,
  mutual_count integer,
  score double precision
)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_dismiss int := lore_private.param('suggest_dismiss_days', 90)::int;
begin
  if v_uid is null then return; end if;
  perform lore_private.touch_engagement_seen(v_uid);
  return query
    select u.id, u.username::text, u.display_name::text, u.avatar_url::text, s.tier::integer,
           case when s.reason_night_id is not null and not lore_private.caller_can_read_night(s.reason_night_id)
                then 'You were out together'
                else s.reason end,
           s.mutual_count, s.score
    from public.user_follow_suggestions s
    join public.users u on u.id = s.candidate_id
    where s.user_id = v_uid
      and not exists (select 1 from public.follows f where f.follower_id = v_uid and f.following_id = s.candidate_id)
      and not lore_private.block_between(v_uid, s.candidate_id)
      and not exists (select 1 from public.follow_requests r where r.requester_id = v_uid and r.target_id = s.candidate_id)
      and not exists (select 1 from public.follow_suggestion_dismissals d
                      where d.user_id = v_uid and d.candidate_id = s.candidate_id
                        and d.dismissed_at > now() - make_interval(days => v_dismiss))
      -- A friend named in the reason who has since blocked or been blocked: drop the row.
      and not exists (select 1 from unnest(s.reason_user_ids) as ru(id)
                      where lore_private.block_between(v_uid, ru.id)
                         or lore_private.block_between(s.candidate_id, ru.id))
    order by s.score desc, s.candidate_id
    limit least(greatest(coalesce(p_limit, 30), 1), 50);
end $$;

revoke all on function public.suggested_follows(integer) from public, anon;
grant execute on function public.suggested_follows(integer) to authenticated;


-- 10. Who was there ----------------------------------------------------------------
create or replace function public.who_was_there_suggestions(p_with uuid[] default '{}', p_limit integer default 12)
returns table (
  user_id uuid,
  username text,
  display_name text,
  avatar_url text,
  reason text,
  score double precision
)
language sql
stable
security definer
set search_path = ''
as $$
  with
  me as (select auth.uid() as uid),
  prm as (
    select lore_private.param('who_days', 180)::int as days,
           greatest(lore_private.param('who_min_count', 2)::int, 1) as min_n,
           greatest(lore_private.param('who_half_life_days', 60), 1)::float8 as half_life
  ),
  -- The taggable set: people the caller follows, no blocks either way.
  taggable as (
    select f.following_id as uid, f.created_at
    from public.follows f, me
    where f.follower_id = me.uid
      and not lore_private.block_between(me.uid, f.following_id)
  ),
  with_ids as (
    select distinct w.id from unnest(coalesce(p_with, '{}'::uuid[])) as w(id), me
    where w.id is not null and w.id <> me.uid
  ),
  vis as (
    select n.id, n.user_id as owner, coalesce(n.tagged_from_night_id, n.id) as k,
           lore_private.safe_date(n.date) as d
    from lore_private.caller_readable_nights(lore_private.caller_night_candidates(
              to_char(current_date - (select days from prm), 'YYYY-MM-DD'), null)) n
  ),
  vis_ids as materialized (select array_agg(v.id) as a from vis v),
  parts as (
    select v.id, v.k, v.d, v.owner as person from vis v
    union
    select v.id, v.k, v.d, t.tagged_user_id
    from vis v
    join lore_private.caller_readable_tags((select a from vis_ids)) t on t.night_id = v.id
  ),
  mine as (select distinct p.id from parts p, me where p.person = me.uid),
  companions as (
    select x.person, count(*)::int as n, sum(x.w) as weighted
    from (
      select distinct on (p.person, p.k) p.person, p.k,
             power(0.5, greatest(current_date - coalesce(p.d, current_date), 0) / prm.half_life) as w
      from parts p cross join prm
      where p.id in (select mine.id from mine)
      order by p.person, p.k, p.d desc nulls last
    ) x
    group by x.person
  ),
  pairs as (
    select c.person, w.person as with_id, count(distinct c.k)::int as n
    from parts c
    join parts w on w.id = c.id and w.person in (select wi.id from with_ids wi)
    where c.person <> w.person
    group by c.person, w.person
  ),
  best_pair as (
    select distinct on (pr.person) pr.person, pr.with_id, pr.n
    from pairs pr
    order by pr.person, pr.n desc, pr.with_id
  ),
  followers as (select cf.follower_id from lore_private.caller_followers() cf),
  scored as (
    select t.uid,
           case
             when coalesce(c.n, 0) >= prm.min_n then 3000 + 100 * c.weighted
             when coalesce(bp.n, 0) >= prm.min_n then 2000 + bp.n
             when t.uid in (select fo.follower_id from followers fo)
               then 1000 + extract(epoch from t.created_at) / 1e10
             else null
           end::float8 as score,
           case
             when coalesce(c.n, 0) >= prm.min_n then 'Out ' || c.n || '×'
             when coalesce(bp.n, 0) >= prm.min_n then
               'with ' || (select split_part(coalesce(nullif(btrim(u.display_name), ''), u.username), ' ', 1)
                           from public.users u where u.id = bp.with_id)
             else 'Mutual'
           end as reason
    from taggable t
    cross join prm
    left join companions c on c.person = t.uid
    left join best_pair bp on bp.person = t.uid
    where t.uid not in (select wi.id from with_ids wi)
  )
  select u.id, u.username::text, u.display_name::text, u.avatar_url::text, s.reason, s.score
  from scored s
  join public.users u on u.id = s.uid
  cross join me
  where s.score is not null and me.uid is not null
  order by s.score desc, u.id
  limit least(greatest(coalesce(p_limit, 12), 1), 50);
$$;

revoke all on function public.who_was_there_suggestions(uuid[], integer) from public, anon;
grant execute on function public.who_was_there_suggestions(uuid[], integer) to authenticated;

revoke all on function lore_private.refresh_follow_suggestions(uuid[]) from public, anon, authenticated, service_role;



-- 11. The job ----------------------------------------------------------------------
create or replace function lore_private.refresh_engagement()
returns integer
language plpgsql
volatile
security definer
set search_path = ''
set statement_timeout = '5min'
as $$
declare
  v_days  int := lore_private.param('active_user_days', 14)::int;
  v_max   int := lore_private.param('refresh_max_users_per_run', 1000)::int;
  v_batch int := greatest(lore_private.param('refresh_batch_size', 500)::int, 1);
  v_users uuid[];
  v_slice uuid[];
  i       int := 1;
begin
  -- One run at a time.
  if not pg_try_advisory_xact_lock(hashtext('lore_private.refresh_engagement')) then
    return 0;
  end if;

  select coalesce(array_agg(a.uid order by st.refreshed_at nulls first, a.uid), '{}') into v_users
  from (
    select x.uid from (
      select e.user_id as uid from lore_private.engagement_seen e
      where e.seen_at > now() - make_interval(days => v_days)
      union
      select n.user_id from public.nights n
      where n.date >= to_char(current_date - v_days, 'YYYY-MM-DD')
    ) x
    join public.users u on u.id = x.uid
  ) a
  left join lore_private.engagement_refresh_state st on st.user_id = a.uid;
  v_users := v_users[1:v_max];

  -- Hints and trends (20261212200100, held for a product decision) join the job
  -- once that file is applied.
  if cardinality(v_users) > 0 and to_regprocedure('lore_private.build_trend_groups()') is not null then
    execute 'select lore_private.build_trend_groups()';
  end if;

  while i <= cardinality(v_users) loop
    v_slice := v_users[i:i + v_batch - 1];
    perform lore_private.refresh_follow_suggestions(v_slice);
    if to_regprocedure('lore_private.refresh_user_hints(uuid[])') is not null then
      execute 'select lore_private.refresh_user_hints($1)' using v_slice;
    end if;
    insert into lore_private.engagement_refresh_state (user_id, refreshed_at)
    select s.uid, now() from unnest(v_slice) as s(uid)
    on conflict (user_id) do update set refreshed_at = excluded.refreshed_at;
    i := i + v_batch;
  end loop;

  if to_regclass('lore_private.trend_reach') is not null then
    execute 'delete from lore_private.trend_reach r where r.month < (date_trunc(''month'', now()) - interval ''2 months'')::date';
  end if;
  delete from lore_private.engagement_seen e where e.seen_at < now() - interval '120 days';
  return cardinality(v_users);
end $$;

-- For service_role only: the Edge Function / scheduled-trigger alternative to pg_cron.
create or replace function public.engagement_refresh()
returns integer
language sql
volatile
security definer
set search_path = ''
as $$
  select lore_private.refresh_engagement();
$$;

create or replace function lore_private.schedule_engagement_refresh()
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_min int := least(greatest(lore_private.param('refresh_interval_minutes', 20)::int, 5), 59);
  v_cron text := '*/' || v_min || ' * * * *';
begin
  if to_regnamespace('cron') is null then
    raise notice 'pg_cron is not enabled: lore-engagement-refresh is not scheduled. Enable pg_cron and run select lore_private.schedule_engagement_refresh(); or schedule public.engagement_refresh() from an Edge Function.';
    return null;
  end if;
  execute 'select cron.schedule($1, $2, $3)'
    using 'lore-engagement-refresh', v_cron, 'select lore_private.refresh_engagement()';
  return v_cron;
end $$;


-- 12. Grants ----------------------------------------------------------------------
revoke all on function lore_private.param(text, numeric) from public, anon;
revoke all on function lore_private.core_place_key(text, double precision, double precision) from public, anon;
revoke all on function lore_private.caller_can_read_night(uuid) from public, anon;
revoke all on function lore_private.caller_night_candidates(text, text) from public, anon;
revoke all on function lore_private.caller_readable_nights(uuid[]) from public, anon;
revoke all on function lore_private.caller_readable_tags(uuid[]) from public, anon;
grant execute on function lore_private.param(text, numeric) to authenticated, service_role;
grant execute on function lore_private.core_place_key(text, double precision, double precision) to authenticated, service_role;
grant execute on function lore_private.caller_can_read_night(uuid) to authenticated, service_role;
grant execute on function lore_private.caller_night_candidates(text, text) to authenticated, service_role;
grant execute on function lore_private.caller_readable_nights(uuid[]) to authenticated, service_role;
grant execute on function lore_private.caller_readable_tags(uuid[]) to authenticated, service_role;
revoke all on function lore_private.as_viewer(uuid) from public, anon, authenticated, service_role;
revoke all on function lore_private.touch_engagement_seen(uuid) from public, anon, authenticated, service_role;
revoke all on function lore_private.refresh_engagement() from public, anon, authenticated, service_role;
revoke all on function lore_private.schedule_engagement_refresh() from public, anon, authenticated, service_role;
revoke all on function public.engagement_refresh() from public, anon, authenticated;
grant execute on function public.engagement_refresh() to service_role;


-- 13. pg_cron ---------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform lore_private.schedule_engagement_refresh();
  else
    raise notice 'pg_cron is not offered by this server; lore-engagement-refresh is not scheduled (use public.engagement_refresh from a scheduled Edge Function).';
  end if;
end $$;


-- 14. Self-test (writes nothing; a failure undoes the whole file) ------------------
do $$
declare
  f text;
  v_oid oid;
begin
  foreach f in array array['public.ranked_feed(integer, integer)', 'public.suggested_follows(integer)',
                           'public.who_was_there_suggestions(uuid[], integer)'] loop
    v_oid := to_regprocedure(f)::oid;
    if v_oid is null then raise exception 'Self-test: % is missing', f; end if;
    if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                   where p.oid = v_oid and c.setting in ('search_path=""', 'search_path=')) then
      raise exception 'Self-test: % search_path should be empty', f;
    end if;
    if has_function_privilege('anon', v_oid, 'EXECUTE')
       or not has_function_privilege('authenticated', v_oid, 'EXECUTE') then
      raise exception 'Self-test: % grants are wrong (authenticated, never anon)', f;
    end if;
  end loop;
  if (select p.prosecdef from pg_proc p where p.oid = to_regprocedure('public.ranked_feed(integer, integer)')) then
    raise exception 'Self-test: ranked_feed must be SECURITY INVOKER so RLS applies';
  end if;
  if has_function_privilege('authenticated', to_regprocedure('lore_private.refresh_follow_suggestions(uuid[])'), 'EXECUTE') then
    raise exception 'Self-test: refresh_follow_suggestions must not be executable by authenticated';
  end if;
  if has_table_privilege('authenticated', 'public.user_follow_suggestions', 'SELECT')
     or has_table_privilege('anon', 'public.user_follow_suggestions', 'SELECT')
     or has_table_privilege('authenticated', 'public.user_follow_suggestions', 'INSERT')
     or has_table_privilege('authenticated', 'public.user_follow_suggestions', 'UPDATE') then
    raise exception 'Self-test: user_follow_suggestions must have no direct access for the app roles (RPC only)';
  end if;
  if exists (select 1 from public.suggested_follows(30))
     or exists (select 1 from public.who_was_there_suggestions('{}', 12))
     or exists (select 1 from public.ranked_feed(0, 20)) then
    raise exception 'Self-test: an RPC returned rows without a signed-in user';
  end if;
  foreach f in array array['lore_private.as_viewer(uuid)', 'lore_private.refresh_engagement()',
                           'lore_private.refresh_follow_suggestions(uuid[])', 'public.engagement_refresh()'] loop
    if has_function_privilege('authenticated', to_regprocedure(f), 'EXECUTE')
       or has_function_privilege('anon', to_regprocedure(f), 'EXECUTE') then
      raise exception 'Self-test: % must not be executable by authenticated or anon', f;
    end if;
  end loop;
  if has_table_privilege('authenticated', 'public.algo_params', 'UPDATE')
     or has_table_privilege('authenticated', 'public.algo_params', 'INSERT')
     or has_table_privilege('anon', 'public.algo_params', 'SELECT') then
    raise exception 'Self-test: algo_params must be read-only for authenticated and closed to anon';
  end if;
  if lore_private.core_place_key('  Café   Rose ', 40.71234, -73.98765) <> 'cafe rose|407123|-739877' then
    raise exception 'Self-test: core_place_key does not match LoreCore placeKey (got %)',
      lore_private.core_place_key('  Café   Rose ', 40.71234, -73.98765);
  end if;
  if lore_private.feed_author_spread(array['00000000-0000-4000-8000-00000000000a', '00000000-0000-4000-8000-00000000000a',
                                           '00000000-0000-4000-8000-00000000000a', '00000000-0000-4000-8000-00000000000b']::uuid[], 2)
     <> array[1, 2, 4, 3] then
    raise exception 'Self-test: feed_author_spread must never show 3 in a row by one person';
  end if;
  if lore_private.core_place_key('x', null, 1) is not null or lore_private.core_place_key('  ', 1, 1) is not null then
    raise exception 'Self-test: core_place_key should be null without coordinates or a name';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
