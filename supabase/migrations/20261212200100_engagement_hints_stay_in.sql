-- 20261212200100_engagement_hints_stay_in.sql
--
-- HOLD FOR A PRODUCT DECISION. Do not apply until Noah and Ben decide.
--
-- Engagement, the rest: feed hints and anonymous place trends, the trend opt-out
-- (users.share_in_trends), trend_impact, Stayed in (nights_in), the one-a-day
-- "Were you out?" prompt (daily_prompts), and their precompute in the job.
-- Spec: engagement ALGORITHMS.md (sections 2, 3, 4, 7) with the coordinator's
-- decisions, and the engagement brief.
--
-- NOT APPLIED. Ben applies migrations by hand, as postgres, after his OK. Until
-- it is applied the app keeps today's behaviour: fetchMyHints returns nothing,
-- fetchTrendImpact 0, fetchWereYouOutPrompt "don't show", and answerWereYouOut,
-- saveNightIn and setShareInTrends report "not saved".
--
-- Needs 20261212200000_engagement_core.sql first (algo_params, the shared
-- helpers and the job); the guard refuses to run without it. The job starts
-- refreshing hints on its next run once this file is applied.
--
-- One transaction; safe to re-run. Tests: supabase/tests/engagement_hints.sql
-- (33 checks) and supabase/tests/nights_in_were_you_out.sql (26 checks), pgTAP,
-- on a local stack or a branch DB, never live.
--
-- What it adds
--   * public.users.share_in_trends boolean not null default true ("Include my
--     nights in anonymous trends"). The owner may update it (column UPDATE grant;
--     users_update_own limits it to their row). Off: none of their nights feed any
--     anonymous aggregate, and they get no trend, new_neighborhood or popular
--     hint, at once (my_hints filters on read). friends_out and friends_favorite
--     still show: they come from nights the user can already see.
--   * public.user_hints (owner-read RLS, written by the job) and
--     public.my_hints(p_tz text default null) returning (kind, title, subtitle,
--     place_name, neighborhood, count, night_date, payload).
--     CONTRACT CHANGES: my_hints takes p_tz (the server has no time zone per
--     user; null = UTC); US spelling: column neighborhood, kinds friends_out,
--     trend, new_neighborhood, friends_favorite, popular.
--       friends_out       live: distinct people (not the caller) behind nights
--                         dated last night (7 AM cutoff, p_tz) that the caller can
--                         read; shown before friends_out_until_hour (18) local and
--                         at >= hint_min_friends. Count only; payload.night_ids
--                         lists exactly those nights.
--       trend / new_neighborhood   anonymous place trends near the caller
--                         (new_neighborhood: an area the caller never logged).
--       friends_favorite  cold start: a venue loved on >= 2 nights the caller can
--                         read in 60 days, not yet logged by the caller.
--       popular           cold start: the most-loved venue on public nights in 30
--                         days near the caller.
--   * public.trend_impact(): distinct people this calendar month who were shown a
--     trend the caller's nights fed (lore_private.trend_reach, unreadable by
--     authenticated). "Received", not "tapped": the server records no taps.
--   * public.nights_in(id, user_id default auth.uid(), night_date yyyy-MM-dd,
--     kinds text[] subset of movie_tv, cooked, takeout, games, friends_over,
--     early_night, created_at), unique (user_id, night_date). Owner-only RLS for
--     every operation; never counted, trended or shown anywhere server-side.
--   * public.daily_prompts(user_id, night_date, channel push|feed|debrief, answer,
--     shown_at, answered_at), primary key (user_id, night_date): one prompt per
--     night across every channel. Owner-read; written only by the RPCs below.
--   * public.were_you_out_prompt(p_tz text, p_channel text default 'feed')
--     returns (show, friend_count, night_date). CONTRACT CHANGE: takes p_tz.
--     show when: no night and no stay-in logged for last night; that night's
--     prompt not answered; no prompt for another night shown today (local); not
--     backing off (after 3 "not_this_time" in a row, at most weekly for 3 weeks);
--     >= were_you_out_min_friend_nights readable friend nights last night.
--     Records the prompt on first show; the same unanswered prompt keeps showing on
--     any channel. VOLATILE: call with POST.
--   * public.mark_were_you_out_answered(p_night_date text, p_answer text):
--     'out' | 'stayed_in' | 'not_this_time'; 'stayed_in' also saves a nights_in
--     row with no kinds (the streak is safe at once).
--
-- Trend rules
--   * A love = a stop with bucket 'loved', a starred stop or a stop on a loved
--     night; only from users with share_in_trends. Grouped by venue
--     (core_place_key) and by neighborhood.
--   * Neighborhood = stops.area normalized: the app stores Apple's "locality,
--     administrative area" there (e.g. "Brooklyn, NY"), not a true neighborhood.
--     Stops with no area form no area trend (no geohash fallback: a cell has no
--     name). Storing placemark.subLocality in the app would give real
--     neighborhoods with no change here.
--   * Public input = a public night on a public account; private input = a
--     private night or any night on a private account. The viewer's own nights
--     and anyone blocked either way are taken out first.
--   * Private input counts only when the group then has >=
--     trend_min_people_private (3) people, >= trend_min_unfollowed_private (2)
--     of them not followed by the viewer, inside trend_window_days (14);
--     otherwise the group falls back to its public input, which needs >=
--     trend_min_people_public (2).
--   * A venue is named only at >= trend_venue_min_people (5) people when private
--     input counts, or from public input alone; otherwise the neighborhood only.
--     The exact count is shown only at >= 5; below, count is null and the copy
--     says "a few people". Never names, faces, photos, friend counts or times
--     ("lately", "this month"); coordinates only for a named venue.
--   * Score = loves in the window / (weekly public loves over the previous 8
--     weeks + 1). Near = within trend_radius_km (40) of the centre of the viewer's
--     own stops in 180 days (no filter for a viewer with none). Venues the viewer
--     has logged are skipped. No per-city auto-raise (no city data):
--     city_wau_raise_threshold is stored for later.
--
-- Push (for Ben's push-notify; no second push path here). New kinds, documented
-- only: were_you_out at 11:00 local for users where were_you_out_prompt(tz,
-- 'push') shows; push-notify needs a per-user time zone first (e.g. a tz column on
-- device_tokens). Copy "A friend went out last night" / "A few friends went out
-- last night", actions I was out / Stayed in / Not this time, each calling
-- mark_were_you_out_answered. rank_it_too is not part of this file.
begin;

-- 0. Guard ------------------------------------------------------------------------
do $$
begin
  if to_regclass('public.algo_params') is null
     or to_regprocedure('lore_private.param(text, numeric)') is null
     or to_regprocedure('lore_private.core_place_key(text, double precision, double precision)') is null
     or to_regprocedure('lore_private.caller_readable_nights(uuid[])') is null
     or to_regprocedure('lore_private.caller_night_candidates(text, text)') is null
     or to_regprocedure('lore_private.as_viewer(uuid)') is null
     or to_regprocedure('lore_private.touch_engagement_seen(uuid)') is null
     or to_regprocedure('lore_private.refresh_engagement()') is null then
    raise exception 'Apply 20261212200000_engagement_core.sql first (algo_params, the shared helpers and the job are missing). Nothing was changed.';
  end if;
  if to_regclass('public.stops') is null or to_regclass('public.users') is null then
    raise exception 'public.stops / public.users are missing. Nothing was changed.';
  end if;
end $$;


-- 1. Parameters -------------------------------------------------------------------
insert into public.algo_params (key, value, later_value, note) values
  ('trend_min_people_private',      3,    5,    'Distinct people a trend needs before private nights may count'),
  ('trend_min_unfollowed_private',  2,    2,    'Of those, how many the viewer must not follow'),
  ('trend_min_people_public',       2,    2,    'Distinct people a public-only trend needs (quality knob)'),
  ('trend_venue_min_people',        5,    5,    'Below this a private-inclusive trend names the neighborhood only; exact counts only at or above it'),
  ('trend_window_days',             14,   7,    'Window for trends'),
  ('trend_baseline_weeks',          8,    8,    'Weeks before the window used as the trend baseline'),
  ('trend_radius_km',               40,   40,   'Trends near the viewer: km from the centre of their own recent stops'),
  ('trend_hints_max',               2,    2,    'trend rows stored per viewer'),
  ('new_neighborhood_hints_max',    1,    1,    'new_neighborhood rows stored per viewer'),
  ('friends_favorite_min_nights',   2,    2,    'Visible nights loving a venue for Your friends'' favorites'),
  ('friends_favorite_days',         60,   60,   'Window for Your friends'' favorites'),
  ('popular_days',                  30,   30,   'Window for Popular on Lore'),
  ('city_wau_raise_threshold',      1000, null, 'City WAU at which later_value should apply (auto-raise not built: no city data)'),
  ('hint_min_friends',              1,    1,    'Friends needed for the went-out-last-night hint'),
  ('friends_out_until_hour',        18,   18,   'Local hour after which the friends_out hint is no longer shown'),
  ('night_end_hour',                7,    7,    'Local hour a night ends (PR #195): before it, it is still the night before'),
  ('were_you_out_min_friend_nights', 1,   2,    'Visible friend nights last night needed for Were you out?'),
  ('were_you_out_backoff_after',    3,    3,    'Not this time answers in a row before backing off to weekly'),
  ('were_you_out_backoff_weeks',    3,    3,    'How long the weekly back-off lasts')
on conflict (key) do nothing;


-- 2. Helpers ----------------------------------------------------------------------
create or replace function lore_private.area_key(p_area text)
returns text
language sql
immutable
set search_path = ''
as $$
  select nullif(btrim(regexp_replace(lower(coalesce(p_area, '')), '\s+', ' ', 'g')), '');
$$;

-- The caller's last night (yyyy-MM-dd): the local evening before the current
-- night, with the night_end_hour cutoff. Unknown or null time zone: UTC.
create or replace function lore_private.last_night_date(p_tz text)
returns date
language plpgsql
stable
set search_path = ''
as $$
declare
  v_local timestamp;
begin
  begin
    v_local := now() at time zone coalesce(nullif(btrim(p_tz), ''), 'UTC');
  exception when others then
    v_local := now() at time zone 'UTC';
  end;
  return (v_local - make_interval(hours => lore_private.param('night_end_hour', 7)::int))::date - 1;
end $$;

create or replace function lore_private.local_now(p_tz text)
returns timestamp
language plpgsql
stable
set search_path = ''
as $$
begin
  return now() at time zone coalesce(nullif(btrim(p_tz), ''), 'UTC');
exception when others then
  return now() at time zone 'UTC';
end $$;


-- 3. Opt-out ----------------------------------------------------------------------
alter table public.users add column if not exists share_in_trends boolean not null default true;
comment on column public.users.share_in_trends is
  'Include my nights in anonymous trends. Off: none of my nights feed an anonymous aggregate, and I get no trend, new_neighborhood or popular hints.';
grant update (share_in_trends) on public.users to authenticated;


-- 4. Tables -----------------------------------------------------------------------
create table if not exists public.user_hints (
  user_id      uuid not null references public.users(id) on delete cascade,
  kind         text not null check (kind in ('trend', 'new_neighborhood', 'friends_favorite', 'popular')),
  rank         smallint not null check (rank between 1 and 10),
  title        text not null,
  subtitle     text,
  place_name   text,
  neighborhood text,
  count        integer,
  payload      jsonb not null default '{}'::jsonb,
  computed_at  timestamptz not null default now(),
  primary key (user_id, kind, rank)
);
comment on table public.user_hints is
  'Precomputed hints per viewer, written by lore_private.refresh_engagement. Owner-read only. Read through public.my_hints.';
alter table public.user_hints enable row level security;
drop policy if exists user_hints_select_own on public.user_hints;
create policy user_hints_select_own on public.user_hints for select to authenticated
  using (user_id = (select auth.uid()));
revoke all on public.user_hints from public, anon, authenticated;
grant select on public.user_hints to authenticated;
grant select, insert, update, delete on public.user_hints to service_role;

-- Which viewers were shown a trend that a contributor's nights fed (trend_impact).
create table if not exists lore_private.trend_reach (
  contributor_id uuid not null references auth.users(id) on delete cascade,
  month          date not null,
  viewer_id      uuid not null references auth.users(id) on delete cascade,
  primary key (contributor_id, month, viewer_id)
);
create index if not exists trend_reach_viewer_idx on lore_private.trend_reach (viewer_id);
alter table lore_private.trend_reach enable row level security;
revoke all on lore_private.trend_reach from public, anon, authenticated;

-- Trend window scans read nights by date (text yyyy-MM-dd, so text order is date order).
create index if not exists nights_date_idx on public.nights (date);


-- 5. Trend building blocks (temporary tables, one set per run) ---------------------
-- _eng_loves:   every love in the baseline + window, opted-in contributors only
-- _eng_members: (win, level, gkey, person) with their public / all love counts
-- _eng_groups:  per (win, level, gkey) label, location, people and love counts
-- win 'trend' = trend_window_days; win 'month' = popular_days (public input only)
create or replace function lore_private.build_trend_groups()
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_win   int := lore_private.param('trend_window_days', 14)::int;
  v_base  int := lore_private.param('trend_baseline_weeks', 8)::int;
  v_month int := lore_private.param('popular_days', 30)::int;
  v_from  text := to_char(current_date - greatest(v_win + 7 * v_base, v_month), 'YYYY-MM-DD');
begin
  drop table if exists pg_temp._eng_loves, pg_temp._eng_members, pg_temp._eng_groups;

  create temp table _eng_loves on commit drop as
  select n.user_id as person,
         n.id as night_id,
         (n.visibility = 'public' and not u.is_private) as is_public,
         lore_private.core_place_key(s.name, s.latitude, s.longitude) as venue_key,
         btrim(s.name) as venue_name,
         lore_private.area_key(s.area) as area_key,
         btrim(s.area) as area_name,
         s.latitude, s.longitude,
         lore_private.safe_date(n.date) as night_day
  from public.nights n
  join public.users u on u.id = n.user_id
  join public.stops s on s.night_id = n.id
  where u.share_in_trends
    and n.date >= v_from
    and n.date <= to_char(current_date + 1, 'YYYY-MM-DD')
    and (s.bucket = 'loved' or coalesce(s.highlight, false) or n.bucket = 'loved');

  create temp table _eng_members on commit drop as
  with tagged as (
    select 'trend'::text as win, l.* from _eng_loves l where l.night_day > current_date - v_win
    union all
    select 'month', l.* from _eng_loves l where l.night_day > current_date - v_month and l.is_public
  ),
  by_level as (
    select t.win, 'venue'::text as level, t.venue_key as gkey, t.person, t.is_public, t.night_id
    from tagged t where t.venue_key is not null
    union all
    select t.win, 'area', t.area_key, t.person, t.is_public, t.night_id
    from tagged t where t.area_key is not null
  )
  select b.win, b.level, b.gkey, b.person,
         count(*) filter (where b.is_public)::int as loves_pub,
         count(*)::int as loves_all,
         count(distinct b.night_id) filter (where b.is_public)::int as nights_pub,
         bool_or(b.is_public) as has_pub,
         bool_or(not b.is_public) as has_private
  from by_level b
  group by b.win, b.level, b.gkey, b.person;
  create index on _eng_members (person);

  create temp table _eng_groups on commit drop as
  with base as (
    select l.venue_key, l.area_key from _eng_loves l
    where l.is_public
      and l.night_day <= current_date - v_win
      and l.night_day > current_date - v_win - 7 * v_base
  ),
  base_counts as (
    select 'venue'::text as level, b.venue_key as gkey, count(*)::numeric as n
    from base b where b.venue_key is not null group by b.venue_key
    union all
    select 'area', b.area_key, count(*)::numeric
    from base b where b.area_key is not null group by b.area_key
  ),
  labels as (
    select t.win, 'venue'::text as level, t.venue_key as gkey,
           mode() within group (order by t.venue_name) as label,
           mode() within group (order by t.area_key) as area_key,
           mode() within group (order by t.area_name) filter (where t.area_key is not null) as area_label,
           avg(t.latitude) as lat, avg(t.longitude) as lng
    from (select 'trend'::text as win, l.* from _eng_loves l where l.night_day > current_date - v_win
          union all
          select 'month', l.* from _eng_loves l where l.night_day > current_date - v_month and l.is_public) t
    where t.venue_key is not null
    group by t.win, t.venue_key
    union all
    select t.win, 'area', t.area_key,
           mode() within group (order by t.area_name),
           t.area_key, mode() within group (order by t.area_name),
           avg(t.latitude), avg(t.longitude)
    from (select 'trend'::text as win, l.* from _eng_loves l where l.night_day > current_date - v_win
          union all
          select 'month', l.* from _eng_loves l where l.night_day > current_date - v_month and l.is_public) t
    where t.area_key is not null
    group by t.win, t.area_key
  )
  select lb.win, lb.level, lb.gkey, lb.label, lb.area_key, lb.area_label, lb.lat, lb.lng,
         count(m.person) filter (where m.has_pub)::int as n_pub,
         count(m.person)::int as n_all,
         bool_or(m.has_private) as has_private,
         sum(m.loves_pub)::int as loves_pub,
         sum(m.loves_all)::int as loves_all,
         sum(m.nights_pub)::int as nights_pub,
         coalesce(max(bc.n), 0) / greatest(v_base, 1) as baseline_weekly
  from labels lb
  join _eng_members m on m.win = lb.win and m.level = lb.level and m.gkey = lb.gkey
  left join base_counts bc on bc.level = lb.level and bc.gkey = lb.gkey
  group by lb.win, lb.level, lb.gkey, lb.label, lb.area_key, lb.area_label, lb.lat, lb.lng;
end $$;


-- 6. Per-batch hint refresh -------------------------------------------------------
create or replace function lore_private.refresh_user_hints(p_users uuid[])
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_min_priv  int := lore_private.param('trend_min_people_private', 3)::int;
  v_min_unf   int := lore_private.param('trend_min_unfollowed_private', 2)::int;
  v_min_pub   int := greatest(lore_private.param('trend_min_people_public', 2)::int, 1);
  v_venue_min int := lore_private.param('trend_venue_min_people', 5)::int;
  v_radius    numeric := lore_private.param('trend_radius_km', 40);
  v_max_trend int := lore_private.param('trend_hints_max', 2)::int;
  v_max_new   int := lore_private.param('new_neighborhood_hints_max', 1)::int;
  v_ff_min    int := lore_private.param('friends_favorite_min_nights', 2)::int;
  v_ff_days   int := lore_private.param('friends_favorite_days', 60)::int;
  v_month     date := date_trunc('month', now())::date;
  v_users     uuid[];
  v_uid       uuid;
  v_saved_sub text := current_setting('request.jwt.claim.sub', true);
  v_saved     text := current_setting('request.jwt.claims', true);
begin
  select coalesce(array_agg(distinct u.id), '{}') into v_users
  from public.users u where u.id = any(p_users);
  if cardinality(v_users) = 0 then return 0; end if;

  if to_regclass('pg_temp._eng_groups') is null then
    perform lore_private.build_trend_groups();
  end if;

  delete from public.user_hints h where h.user_id = any(v_users);

  -- Viewers, their home (centre of their own recent stops) and areas they have logged.
  drop table if exists pg_temp._eng_viewers;
  create temp table _eng_viewers on commit drop as
  select u.id as viewer, u.share_in_trends,
         (select avg(s.latitude) from public.nights n join public.stops s on s.night_id = n.id
           where n.user_id = u.id and s.latitude between -90 and 90
             and n.date >= to_char(current_date - 180, 'YYYY-MM-DD')) as home_lat,
         (select avg(s.longitude) from public.nights n join public.stops s on s.night_id = n.id
           where n.user_id = u.id and s.longitude between -180 and 180
             and n.date >= to_char(current_date - 180, 'YYYY-MM-DD')) as home_lng,
         coalesce((select array_agg(distinct lore_private.area_key(s.area))
                   from public.nights n join public.stops s on s.night_id = n.id
                   where n.user_id = u.id and lore_private.area_key(s.area) is not null), '{}') as areas,
         coalesce((select array_agg(distinct lore_private.core_place_key(s.name, s.latitude, s.longitude))
                   from public.nights n join public.stops s on s.night_id = n.id
                   where n.user_id = u.id
                     and lore_private.core_place_key(s.name, s.latitude, s.longitude) is not null), '{}') as venues
  from public.users u
  where u.id = any(v_users);

  -- Per viewer and group: people after taking out the viewer and blocks, and how
  -- many of the rest the viewer follows. Only for viewers who share in trends.
  drop table if exists pg_temp._eng_cand;
  create temp table _eng_cand on commit drop as
  with rel as (
    select v.viewer, v.viewer as person, true as drop_it, false as followed from _eng_viewers v
    union all
    select v.viewer, b.blocked_id, true, false from _eng_viewers v join public.blocks b on b.blocker_id = v.viewer
    union all
    select v.viewer, b.blocker_id, true, false from _eng_viewers v join public.blocks b on b.blocked_id = v.viewer
    union all
    select v.viewer, f.following_id, false, true from _eng_viewers v join public.follows f on f.follower_id = v.viewer
  ),
  rel1 as (
    select r.viewer, r.person, bool_or(r.drop_it) as drop_it, bool_or(r.followed) as followed
    from rel r group by r.viewer, r.person
  ),
  corr as (
    select r.viewer, m.win, m.level, m.gkey,
           count(*) filter (where r.drop_it)::int as drop_all,
           count(*) filter (where r.drop_it and m.has_pub)::int as drop_pub,
           count(*) filter (where r.drop_it and m.has_private and not m.has_pub)::int as drop_priv_only,
           count(*) filter (where r.followed and not r.drop_it)::int as followed_all
    from rel1 r
    join _eng_members m on m.person = r.person
    group by r.viewer, m.win, m.level, m.gkey
  )
  select v.viewer, g.win, g.level, g.gkey, g.label, g.area_key, g.area_label, g.lat, g.lng,
         g.n_all - coalesce(c.drop_all, 0) as n_all_v,
         g.n_pub - coalesce(c.drop_pub, 0) as n_pub_v,
         g.n_all - coalesce(c.drop_all, 0) - coalesce(c.followed_all, 0) as unfollowed_v,
         g.has_private, g.loves_pub, g.loves_all, g.nights_pub, g.baseline_weekly,
         (v.areas <> '{}'::text[]) as has_history,
         (g.area_key = any(v.areas)) as known_area
  from _eng_viewers v
  join _eng_groups g
    on v.home_lat is null
    or g.lat is null
    or 111.32 * sqrt(power(g.lat - v.home_lat, 2)
                     + power((g.lng - v.home_lng) * cos(radians(v.home_lat)), 2)) <= v_radius
  left join corr c on c.viewer = v.viewer and c.win = g.win and c.level = g.level and c.gkey = g.gkey
  where v.share_in_trends
    and not (g.level = 'venue' and g.gkey = any(v.venues));

  -- Which people each candidate counts: private-inclusive when it passes the
  -- private rules, else public input only.
  drop table if exists pg_temp._eng_pick;
  create temp table _eng_pick on commit drop as
  with judged as (
    select c.*,
           (c.has_private and c.n_all_v >= v_min_priv and c.unfollowed_v >= v_min_unf) as private_ok
    from _eng_cand c
    where c.win = 'trend'
  ),
  sized as (
    select j.*,
           case
             when j.level = 'venue' and j.private_ok and j.n_all_v >= v_venue_min then true
             when j.level = 'area' and j.private_ok then true
             else false
           end as use_private
    from judged j
  ),
  scored as (
    select s.*,
           case when s.use_private then s.n_all_v else s.n_pub_v end as used_n,
           (case when s.use_private then s.loves_all else s.loves_pub end)::numeric
             / (s.baseline_weekly + 1) as score
    from sized s
  ),
  eligible as (
    select s.*,
           case when s.area_key is null or coalesce(s.known_area, false) or not s.has_history
                then 'trend' else 'new_neighborhood' end as kind
    from scored s
    where s.used_n >= case when s.use_private then v_min_priv else v_min_pub end
      and s.used_n >= 1
  ),
  one_per_area as (
    select e.*,
           row_number() over (partition by e.viewer, coalesce(e.area_key, e.gkey)
                              order by (e.level = 'venue') desc, e.score desc, e.used_n desc, e.gkey) as rn_area
    from eligible e
  ),
  ranked as (
    select o.*,
           row_number() over (partition by o.viewer, o.kind order by o.score desc, o.used_n desc, o.gkey) as rn
    from one_per_area o
    where o.rn_area = 1
  )
  select r.* from ranked r
  where (r.kind = 'trend' and r.rn <= v_max_trend)
     or (r.kind = 'new_neighborhood' and r.rn <= v_max_new);

  insert into public.user_hints (user_id, kind, rank, title, subtitle, place_name, neighborhood, count, payload)
  select p.viewer, p.kind, p.rn,
         case
           when p.kind = 'new_neighborhood' then 'New neighborhood for you'
           when p.level = 'venue' and p.area_label is not null then 'Trending in ' || p.area_label
           when p.level = 'venue' then 'Trending on Lore'
           else 'Trending neighborhood'
         end,
         case
           when p.level = 'venue' and p.used_n >= v_venue_min then p.used_n || ' people loved it lately'
           when p.level = 'venue' then 'A few people loved it lately'
           when p.used_n >= v_venue_min then p.used_n || ' people loved spots there lately'
           else 'A few people loved a spot there lately'
         end,
         case when p.level = 'venue' then p.label end,
         case when p.level = 'venue' then p.area_label else p.label end,
         case when p.used_n >= v_venue_min then p.used_n end,
         jsonb_strip_nulls(jsonb_build_object(
           'level', p.level,
           'source', case when p.use_private then 'anonymous' else 'public' end,
           'window', 'lately',
           'place_key', case when p.level = 'venue' then p.gkey end,
           'latitude',  case when p.level = 'venue' then split_part(p.gkey, '|', 2)::numeric / 10000 end,
           'longitude', case when p.level = 'venue' then split_part(p.gkey, '|', 3)::numeric / 10000 end))
  from _eng_pick p;

  -- Remember who fed each trend shown (trend_impact). Counted people only.
  insert into lore_private.trend_reach (contributor_id, month, viewer_id)
  select distinct m.person, v_month, p.viewer
  from _eng_pick p
  join _eng_members m on m.win = p.win and m.level = p.level and m.gkey = p.gkey
  where m.person <> p.viewer
    and (p.use_private or m.has_pub)
    and not exists (select 1 from public.blocks b
                    where (b.blocker_id = p.viewer and b.blocked_id = m.person)
                       or (b.blocker_id = m.person and b.blocked_id = p.viewer))
  on conflict do nothing;

  -- Cold start 1: Your friends' favorites, from nights each viewer can read.
  foreach v_uid in array v_users loop
    continue when exists (select 1 from public.user_hints h where h.user_id = v_uid);
    perform lore_private.as_viewer(v_uid);
    insert into public.user_hints (user_id, kind, rank, title, subtitle, place_name, neighborhood, count, payload)
    select v_uid, 'friends_favorite', row_number() over (order by f.nights desc, f.last_day desc, f.venue_key)::smallint,
           'Your friends'' favorites',
           'Loved on ' || f.nights || ' nights you can see',
           f.venue_name, f.area_name, f.nights,
           jsonb_build_object('level', 'venue', 'source', 'friends', 'window', 'lately',
                              'place_key', f.venue_key,
                              'latitude', split_part(f.venue_key, '|', 2)::numeric / 10000,
                              'longitude', split_part(f.venue_key, '|', 3)::numeric / 10000)
    from (
      select x.venue_key,
             mode() within group (order by x.venue_name) as venue_name,
             mode() within group (order by x.area_name) as area_name,
             count(distinct x.night_id)::int as nights,
             max(x.night_day) as last_day
      from (
        select n.id as night_id, lore_private.safe_date(n.date) as night_day,
               lore_private.core_place_key(s.name, s.latitude, s.longitude) as venue_key,
               btrim(s.name) as venue_name, btrim(s.area) as area_name
        from lore_private.caller_readable_nights(lore_private.caller_night_candidates(
                    to_char(current_date - v_ff_days, 'YYYY-MM-DD'), null)) n
        join public.stops s on s.night_id = n.id
        where n.user_id <> v_uid
          and (s.bucket = 'loved' or coalesce(s.highlight, false) or n.bucket = 'loved')
      ) x
      join _eng_viewers v on v.viewer = v_uid
      where x.venue_key is not null
        and not (x.venue_key = any(v.venues))
      group by x.venue_key
      having count(distinct x.night_id) >= v_ff_min
      order by count(distinct x.night_id) desc, max(x.night_day) desc, x.venue_key
      limit 2
    ) f;
  end loop;
  perform set_config('request.jwt.claim.sub', coalesce(v_saved_sub, ''), true);
  perform set_config('request.jwt.claims', coalesce(v_saved, ''), true);

  -- Cold start 2: Popular on Lore, public input only, for viewers with nothing yet.
  insert into public.user_hints (user_id, kind, rank, title, subtitle, place_name, neighborhood, count, payload)
  select p.viewer, 'popular', 1, 'Popular on Lore this month',
         case when p.n_pub_v >= v_venue_min then 'Loved by ' || p.n_pub_v || ' people this month'
              else 'Loved by a few people this month' end,
         p.label, p.area_label,
         case when p.n_pub_v >= v_venue_min then p.n_pub_v end,
         jsonb_build_object('level', 'venue', 'source', 'public', 'window', 'this_month',
                            'place_key', p.gkey,
                            'latitude', split_part(p.gkey, '|', 2)::numeric / 10000,
                            'longitude', split_part(p.gkey, '|', 3)::numeric / 10000)
  from (
    select c.*, row_number() over (partition by c.viewer order by c.nights_pub desc, c.n_pub_v desc, c.gkey) as rn
    from _eng_cand c
    where c.win = 'month' and c.level = 'venue' and c.n_pub_v >= v_min_pub
      and not exists (select 1 from public.user_hints h where h.user_id = c.viewer)
  ) p
  where p.rn = 1;

  insert into lore_private.trend_reach (contributor_id, month, viewer_id)
  select distinct m.person, v_month, h.user_id
  from public.user_hints h
  join _eng_members m on m.win = 'month' and m.level = 'venue' and m.gkey = h.payload->>'place_key' and m.has_pub
  where h.user_id = any(v_users) and h.kind = 'popular' and m.person <> h.user_id
    and not exists (select 1 from public.blocks b
                    where (b.blocker_id = h.user_id and b.blocked_id = m.person)
                       or (b.blocker_id = m.person and b.blocked_id = h.user_id))
  on conflict do nothing;

  return cardinality(v_users);
end $$;


-- 7. RPCs -------------------------------------------------------------------------
create or replace function public.my_hints(p_tz text default null)
returns table (
  kind text,
  title text,
  subtitle text,
  place_name text,
  neighborhood text,
  count integer,
  night_date text,
  payload jsonb
)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_night  date;
  v_local  timestamp;
  v_share  boolean;
  v_ids    uuid[];
  v_people int;
begin
  if v_uid is null then return; end if;
  perform lore_private.touch_engagement_seen(v_uid);

  select u.share_in_trends into v_share from public.users u where u.id = v_uid;
  if not found then return; end if;

  v_night := lore_private.last_night_date(p_tz);
  v_local := lore_private.local_now(p_tz);

  -- friends_out: live, from nights the caller can read. Count only.
  if extract(hour from v_local) < lore_private.param('friends_out_until_hour', 18) then
    select array_agg(x.id order by x.created_at desc), count(distinct x.user_id)::int
      into v_ids, v_people
    from (
      select n.id, n.user_id, n.created_at
      from lore_private.caller_readable_nights(lore_private.caller_night_candidates(
                  to_char(v_night, 'YYYY-MM-DD'), to_char(v_night, 'YYYY-MM-DD'))) n
      where n.user_id <> v_uid
    ) x;
    if coalesce(v_people, 0) >= greatest(lore_private.param('hint_min_friends', 1)::int, 1) then
      kind := 'friends_out';
      title := case when v_people = 1 then '1 friend went out last night'
                    else v_people || ' friends went out last night' end;
      subtitle := case when v_people = 1 then 'Tap to see their night' else 'Tap to see their nights' end;
      place_name := null; neighborhood := null;
      count := v_people;
      night_date := to_char(v_night, 'YYYY-MM-DD');
      payload := jsonb_build_object('night_ids', to_jsonb(v_ids));
      return next;
    end if;
  end if;

  return query
    select h.kind, h.title, h.subtitle, h.place_name, h.neighborhood, h.count, null::text, h.payload
    from public.user_hints h
    where h.user_id = v_uid
      and (v_share or h.kind = 'friends_favorite')
    order by array_position(array['trend', 'new_neighborhood', 'friends_favorite', 'popular'], h.kind), h.rank;
end $$;

create or replace function public.trend_impact()
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select case when auth.uid() is null then 0 else
    (select count(distinct r.viewer_id)::integer
     from lore_private.trend_reach r
     where r.contributor_id = auth.uid()
       and r.month = date_trunc('month', now())::date
       and r.viewer_id <> auth.uid()
       and not lore_private.block_between(auth.uid(), r.viewer_id))
  end;
$$;


-- 8. Grants -----------------------------------------------------------------------
revoke all on function lore_private.area_key(text) from public, anon;
grant execute on function lore_private.area_key(text) to authenticated, service_role;
revoke all on function lore_private.last_night_date(text) from public, anon;
revoke all on function lore_private.local_now(text) from public, anon;
grant execute on function lore_private.last_night_date(text) to authenticated, service_role;
grant execute on function lore_private.local_now(text) to authenticated, service_role;
revoke all on function lore_private.build_trend_groups() from public, anon, authenticated, service_role;
revoke all on function lore_private.refresh_user_hints(uuid[]) from public, anon, authenticated, service_role;
revoke all on function public.my_hints(text) from public, anon;
grant execute on function public.my_hints(text) to authenticated;
revoke all on function public.trend_impact() from public, anon;
grant execute on function public.trend_impact() to authenticated;


-- 9. nights_in --------------------------------------------------------------------
create table if not exists public.nights_in (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null default auth.uid() references public.users(id) on delete cascade,
  night_date text not null check (night_date ~ '^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$'),
  kinds      text[] not null default '{}'
             check (kinds <@ array['movie_tv', 'cooked', 'takeout', 'games', 'friends_over', 'early_night']::text[]
                    and cardinality(kinds) <= 6),
  created_at timestamptz not null default now(),
  unique (user_id, night_date)
);
comment on table public.nights_in is
  'Stayed in, per night. Owner-only. Never posts, never counted, trended or shown to anyone else. Keeps the week streak alive client-side.';
alter table public.nights_in enable row level security;
drop policy if exists nights_in_select_own on public.nights_in;
drop policy if exists nights_in_insert_own on public.nights_in;
drop policy if exists nights_in_update_own on public.nights_in;
drop policy if exists nights_in_delete_own on public.nights_in;
create policy nights_in_select_own on public.nights_in for select to authenticated
  using (user_id = (select auth.uid()));
create policy nights_in_insert_own on public.nights_in for insert to authenticated
  with check (user_id = (select auth.uid()));
create policy nights_in_update_own on public.nights_in for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy nights_in_delete_own on public.nights_in for delete to authenticated
  using (user_id = (select auth.uid()));
revoke all on public.nights_in from public, anon, authenticated;
grant select, delete on public.nights_in to authenticated;
-- Upsert (on_conflict=user_id,night_date) needs INSERT and UPDATE on the sent columns.
grant insert (night_date, kinds) on public.nights_in to authenticated;
grant update (night_date, kinds) on public.nights_in to authenticated;
grant select, insert, update, delete on public.nights_in to service_role;


-- 10. daily_prompts ----------------------------------------------------------------
create table if not exists public.daily_prompts (
  user_id     uuid not null references public.users(id) on delete cascade,
  night_date  text not null check (night_date ~ '^\d{4}-\d{2}-\d{2}$'),
  channel     text not null check (channel in ('push', 'feed', 'debrief')),
  answer      text check (answer in ('out', 'stayed_in', 'not_this_time')),
  shown_at    timestamptz not null default now(),
  answered_at timestamptz,
  primary key (user_id, night_date)
);
comment on table public.daily_prompts is
  'One Were you out? prompt per user per night, across push, feed card and morning debrief. Written only by were_you_out_prompt and mark_were_you_out_answered.';
create index if not exists daily_prompts_user_shown_idx on public.daily_prompts (user_id, shown_at desc);
alter table public.daily_prompts enable row level security;
drop policy if exists daily_prompts_select_own on public.daily_prompts;
create policy daily_prompts_select_own on public.daily_prompts for select to authenticated
  using (user_id = (select auth.uid()));
revoke all on public.daily_prompts from public, anon, authenticated;
grant select on public.daily_prompts to authenticated;
grant select, insert, update, delete on public.daily_prompts to service_role;



-- 11. were_you_out_prompt ------------------------------------------------------------
create or replace function public.were_you_out_prompt(p_tz text, p_channel text default 'feed')
returns table (show boolean, friend_count integer, night_date text)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid       uuid := auth.uid();
  v_night     date;
  v_night_txt text;
  v_local     timestamp;
  v_channel   text := case when p_channel in ('push', 'feed', 'debrief') then p_channel else 'feed' end;
  v_row       public.daily_prompts%rowtype;
  v_nights    int;
  v_people    int;
  v_after     int := lore_private.param('were_you_out_backoff_after', 3)::int;
  v_weeks     int := lore_private.param('were_you_out_backoff_weeks', 3)::int;
  v_streak    int;
  v_last_no   timestamptz;
begin
  if v_uid is null or not exists (select 1 from public.users u where u.id = v_uid) then
    show := false; friend_count := 0; night_date := null;
    return next; return;
  end if;

  v_night := lore_private.last_night_date(p_tz);
  v_night_txt := to_char(v_night, 'YYYY-MM-DD');
  v_local := lore_private.local_now(p_tz);
  night_date := v_night_txt;

  -- Visible friend nights last night (people, not the caller; readable only).
  select count(*)::int, count(distinct x.user_id)::int into v_nights, v_people
  from (
    select n.id, n.user_id
    from lore_private.caller_readable_nights(lore_private.caller_night_candidates(v_night_txt, v_night_txt)) n
    where n.user_id <> v_uid
  ) x;
  friend_count := coalesce(v_people, 0);

  -- Already logged or stayed in: nothing to ask.
  if exists (select 1 from public.nights n where n.user_id = v_uid and n.date = v_night_txt)
     or exists (select 1 from public.nights_in s where s.user_id = v_uid and s.night_date = v_night_txt) then
    show := false; return next; return;
  end if;

  select * into v_row from public.daily_prompts d where d.user_id = v_uid and d.night_date = v_night_txt;
  if found then
    -- The same prompt, on whichever channel: keep showing until answered.
    show := v_row.answer is null;
    return next; return;
  end if;

  -- At most one prompt a day: none for another night shown today (local).
  if exists (select 1 from public.daily_prompts d
             where d.user_id = v_uid
               and d.shown_at > now() - interval '36 hours'
               and (d.shown_at at time zone coalesce(nullif(btrim(p_tz), ''), 'UTC'))::date = v_local::date) then
    show := false; return next; return;
  end if;

  -- Back-off after too many "Not this time" in a row.
  select count(*)::int, max(z.shown_at) into v_streak, v_last_no
  from (
    select d.answer, d.shown_at,
           sum(case when d.answer is distinct from 'not_this_time' then 1 else 0 end)
             over (order by d.night_date desc) as breaks
    from public.daily_prompts d
    where d.user_id = v_uid and d.answer is not null
  ) z
  where z.breaks = 0;
  if v_streak >= v_after
     and v_last_no > now() - make_interval(weeks => v_weeks)
     and exists (select 1 from public.daily_prompts d
                 where d.user_id = v_uid and d.shown_at > now() - interval '7 days') then
    show := false; return next; return;
  end if;

  if coalesce(v_nights, 0) < greatest(lore_private.param('were_you_out_min_friend_nights', 1)::int, 1) then
    show := false; return next; return;
  end if;

  insert into public.daily_prompts (user_id, night_date, channel)
  values (v_uid, v_night_txt, v_channel)
  on conflict on constraint daily_prompts_pkey do nothing;
  show := true;
  return next;
end $$;


-- 12. mark_were_you_out_answered ---------------------------------------------------
create or replace function public.mark_were_you_out_answered(p_night_date text, p_answer text)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;
  if p_answer is null or p_answer not in ('out', 'stayed_in', 'not_this_time') then
    raise exception 'Answer must be out, stayed_in or not_this_time.' using errcode = '22023';
  end if;
  if p_night_date is null or p_night_date !~ '^\d{4}-\d{2}-\d{2}$'
     or lore_private.safe_date(p_night_date) is null
     or lore_private.safe_date(p_night_date) > current_date + 1
     or lore_private.safe_date(p_night_date) < current_date - 30 then
    raise exception 'Night date must be yyyy-MM-dd, within the last 30 days.' using errcode = '22023';
  end if;
  if not exists (select 1 from public.users u where u.id = v_uid) then
    raise exception 'No profile for this account.' using errcode = '42501';
  end if;

  insert into public.daily_prompts as d (user_id, night_date, channel, answer, answered_at)
  values (v_uid, p_night_date, 'feed', p_answer, now())
  on conflict (user_id, night_date) do update
    set answer = excluded.answer, answered_at = excluded.answered_at;

  if p_answer = 'stayed_in' then
    insert into public.nights_in (user_id, night_date, kinds)
    values (v_uid, p_night_date, '{}')
    on conflict (user_id, night_date) do nothing;
  end if;
end $$;

revoke all on function public.were_you_out_prompt(text, text) from public, anon;
grant execute on function public.were_you_out_prompt(text, text) to authenticated;
revoke all on function public.mark_were_you_out_answered(text, text) from public, anon;
grant execute on function public.mark_were_you_out_answered(text, text) to authenticated;



-- 13. Self-test (writes nothing; a failure undoes the whole file) ------------------
do $$
declare
  f text;
  v_oid oid;
  r record;
begin
  foreach f in array array['public.my_hints(text)', 'public.trend_impact()'] loop
    v_oid := to_regprocedure(f)::oid;
    if v_oid is null then raise exception 'Self-test: % is missing', f; end if;
    if not (select p.prosecdef from pg_proc p where p.oid = v_oid) then
      raise exception 'Self-test: % should be SECURITY DEFINER', f;
    end if;
    if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                   where p.oid = v_oid and c.setting in ('search_path=""', 'search_path=')) then
      raise exception 'Self-test: % search_path should be empty', f;
    end if;
    if has_function_privilege('anon', v_oid, 'EXECUTE')
       or not has_function_privilege('authenticated', v_oid, 'EXECUTE') then
      raise exception 'Self-test: % grants are wrong (authenticated, never anon)', f;
    end if;
  end loop;
  foreach f in array array['lore_private.refresh_user_hints(uuid[])', 'lore_private.build_trend_groups()'] loop
    if has_function_privilege('authenticated', to_regprocedure(f), 'EXECUTE')
       or has_function_privilege('anon', to_regprocedure(f), 'EXECUTE') then
      raise exception 'Self-test: % must not be executable by authenticated or anon', f;
    end if;
  end loop;
  if has_table_privilege('authenticated', 'lore_private.trend_reach', 'SELECT') then
    raise exception 'Self-test: trend_reach must not be readable by authenticated';
  end if;
  if not has_column_privilege('authenticated', 'public.users', 'share_in_trends', 'UPDATE') then
    raise exception 'Self-test: authenticated should be able to update its own share_in_trends';
  end if;
  -- No signed-in user here: no hints, no impact.
  if exists (select 1 from public.my_hints('UTC')) then
    raise exception 'Self-test: my_hints returned rows without a signed-in user';
  end if;
  if public.trend_impact() <> 0 then
    raise exception 'Self-test: trend_impact returned a count without a signed-in user';
  end if;
  if (select count(*) from public.algo_params where key like 'trend_%' or key like 'were_you_out_%') < 10 then
    raise exception 'Self-test: algo_params is missing the hint and prompt launch values';
  end if;
  foreach f in array array['public.were_you_out_prompt(text, text)', 'public.mark_were_you_out_answered(text, text)'] loop
    v_oid := to_regprocedure(f)::oid;
    if v_oid is null then raise exception 'Self-test: % is missing', f; end if;
    if not (select p.prosecdef from pg_proc p where p.oid = v_oid) then
      raise exception 'Self-test: % should be SECURITY DEFINER', f;
    end if;
    if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                   where p.oid = v_oid and c.setting in ('search_path=""', 'search_path=')) then
      raise exception 'Self-test: % search_path should be empty', f;
    end if;
    if has_function_privilege('anon', v_oid, 'EXECUTE')
       or not has_function_privilege('authenticated', v_oid, 'EXECUTE') then
      raise exception 'Self-test: % grants are wrong (authenticated, never anon)', f;
    end if;
  end loop;
  if has_table_privilege('anon', 'public.nights_in', 'SELECT')
     or has_table_privilege('authenticated', 'public.daily_prompts', 'INSERT')
     or has_table_privilege('authenticated', 'public.daily_prompts', 'UPDATE') then
    raise exception 'Self-test: nights_in / daily_prompts grants are wrong';
  end if;
  select * into r from public.were_you_out_prompt('UTC', 'feed');
  if r.show then
    raise exception 'Self-test: were_you_out_prompt said show without a signed-in user';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
