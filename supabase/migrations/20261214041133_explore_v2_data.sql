-- 20261214041133_explore_v2_data.sql
--
-- Explore (the map tab), version 2 data: popular spots, heat, crowd routes, trends.
-- For Noah's side, with examples: docs/explore-v2-data.md.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as
-- postgres, after his OK. Nothing in the app or CI runs this file.
--
-- BEFORE APPLYING: there is no release and no flag after this file. Each layer
-- starts answering by itself once real data passes its minimum. The privacy policy
-- line and the opt-out switch (the held migration 20261212200100) should be out first.
--
-- One transaction: if the guard or the self-test fails, nothing changes. Only the
-- pg_cron schedule comes after it. Safe to run again (tuned algo_params values are kept).
--
-- What it adds
--   users.share_in_trends   the opt-out column only, as in the held migration. Its
--                           UPDATE grant and the switch stay with that migration.
--   public.popular_spots(p_lat, p_lng, p_limit, p_window)
--                           replaces the never-applied 20261213210000_popular_spots.sql
--   public.heat_cells(p_lat, p_lng, p_window, p_radius_km, p_limit)
--   public.hot_routes(p_lat, p_lng, p_window, p_radius_km, p_limit)
--   public.trend_lines(p_lat, p_lng, p_limit)
--   lore_private.explore_visits, lore_private.explore_routes
--                           what the RPCs read; no API role can read them
--   lore_private.refresh_explore()
--                           fills both, hourly by pg_cron ('explore-v2-refresh')
--
-- Privacy. These answers go to strangers. The rules are in two places:
-- refresh_explore decides which stops are stored, and explore_near /
-- explore_people decide, on every call, whose stored stops count for this caller.
--   * Different people are counted, never logs. The caller is never one of them, so
--     a minimum of 3 means 3 OTHER people.
--   * One friend group's night isn't a crowd. A route needs its people on
--     route_min_dates (2) different dates and as many outings. A popular spot or heat
--     cell needs min_outings (2) outings. A night and its "Rank it too" copies are one
--     outing. A cautious default, Ben's to decide: set both keys to 1 to turn it off.
--   * Only public nights on public accounts. Checked again on every call, so a night
--     or account that goes private, a deleted night, an opt-out and a block all
--     count at once, not at the next refresh.
--   * Blocked people, either way, don't count.
--   * users.share_in_trends = false: that person's nights never count.
--   * Nothing is returned about people: no ids, names, dates or counts. Strength
--     and route sizes are buckets. All four are sorted by bucket, never by the exact
--     count: popular_spots by the heat strength buckets, then distance, then name.
--   * An area is free text its owner can write, so it's shown only when 2 of the
--     people counted wrote the same one.
--   * Time cutoffs are rounded: whole hours for ages and trend periods, whole New York
--     days for "month". Asking every minute can't show the minute one person was out.
--     Hours are cut in UTC, because an API caller can set the session's time zone.
--   * hot_routes measures the caller's circle from the first stop it shows. Measured
--     from a stop it left out, moving the circle would find that stop.
--   * Below a minimum there is no row at all. Nothing says a place nearly made it.
--   * Minimums are written here as hard floors (explore_floor). algo_params can raise
--     them, never lower them. Only route_min_dates and min_outings can go down, to 1.
--   * Rows older than 48 hours are ignored. If the job dies, the answers go empty,
--     not stale.
--   * Coordinates are rounded to 3 places, about 100 m.
--
-- Which timestamp
--   A stop happened at: its night's date plus stops.time_minutes, New York time
--   (before 7 AM is the night before, as in the app; no time means 8 PM, the app's
--   default). A night logged before 7 AM under that day's date is the night before. A
--   "Rank it too" copy with its original's date goes by when the original was logged, so
--   both are on one date. Windows use this. Someone can log a night long before or after
--   it, so age uses a second one, settled_at: the latest of nights.created_at, every
--   stops.created_at on the night and every stop's time. A night counts once
--   settled_at is heat_min_age_hours (3) old; for crowd routes, route_delay_hours (24).
--   Both cutoffs are whole hours, so it can take up to an hour more.
--
-- No homes
--   A stop is left out when it has no coordinates, is a private place, has a category
--   other than Dinner, Drinks, Club, Activity or Coffee ("Other" is what the app gives
--   anything it can't place, and where homes land), or has a name like "Sam's place",
--   "Home" or a street address. A place where anyone ended 3 or more nights is treated
--   as a possible home, for everyone, until 10 people have logged it. That check reads
--   every night, including private ones, private accounts and people who opted out. It
--   can only hide a place.
--   What is left: a home typed under an ordinary name, given a venue's category, that
--   Apple Maps matched to a real place, and that 3 public accounts logged.
--
-- The stored rows are keyed by night, not pre-counted. A stored count could not
-- leave out the people this caller has blocked.
--
-- Tests: supabase/tests/explore_v2.sql, pgTAP. Run it on a local stack or a
-- branch DB, never live.

begin;

set local lock_timeout = '5s';

-- 1. Opt-out column ---------------------------------------------------------------
-- The same column and comment as the held migration, which adds it "if not exists".
alter table public.users add column if not exists share_in_trends boolean not null default true;
comment on column public.users.share_in_trends is
  'Include my nights in anonymous trends. Off: none of my nights feed an anonymous aggregate, and I get no trend, new_neighborhood or popular hints.';


-- 2. Guard ------------------------------------------------------------------------
do $$
declare
  c text[];
begin
  foreach c slice 1 in array array[
    ['users', 'is_private'], ['nights', 'visibility'], ['nights', 'date'], ['nights', 'created_at'],
    ['nights', 'tagged_from_night_id'], ['stops', 'latitude'], ['stops', 'longitude'],
    ['stops', 'time_minutes'], ['stops', 'sort_order'], ['stops', 'place_kind'],
    ['stops', 'created_at'], ['blocks', 'blocker_id'], ['algo_params', 'later_value']
  ] loop
    if not exists (select 1 from pg_attribute a
                   where a.attrelid = to_regclass('public.' || c[1])
                     and a.attname = c[2] and a.attnum > 0 and not a.attisdropped) then
      raise exception 'public.%.% is missing; this file expects every earlier file in supabase/migrations applied. Nothing was changed.', c[1], c[2];
    end if;
  end loop;
  if to_regprocedure('lore_private.param(text, numeric)') is null
     or to_regprocedure('lore_private.core_place_key(text, double precision, double precision)') is null
     or to_regprocedure('lore_private.safe_date(text)') is null then
    raise exception 'A helper (param, core_place_key, safe_date) is missing. Apply the earlier migrations first. Nothing was changed.';
  end if;
  -- The functions read as whoever runs this file, so that role must get past RLS.
  if not exists (select 1 from pg_roles r where r.rolname = current_user and (r.rolsuper or r.rolbypassrls)) then
    raise exception 'Run this as postgres (the SQL editor''s default), not %. Nothing was changed.', current_user;
  end if;
  -- Only a warning: the switch ships with the held migration.
  if not exists (select 1 from pg_attribute a where a.attrelid = 'public.users'::regclass
                 and a.attname = 'share_in_trends' and not a.attisdropped)
     or not has_column_privilege('authenticated', 'public.users', 'share_in_trends', 'UPDATE') then
    raise warning 'Nobody can turn share_in_trends off yet. Ship the opt-out before relying on these RPCs.';
  end if;
end $$;


-- 3. Parameters -------------------------------------------------------------------
insert into public.algo_params (key, value, later_value, note) values
  ('min_outings',                      2,    2,    'Popular spots, heat: different outings per place or cell (a night and its Rank it too copies are one). 1 turns this off'),
  ('popular_min_people',               3,    3,    'Popular spots: different people per place. Below 3 is treated as 3'),
  ('heat_min_people',                  3,    3,    'Heat: different people per cell. Below 3 is treated as 3'),
  ('heat_min_age_hours',               3,    3,    'Popular spots, heat, trends: a night counts once it is this old. Below 3 is treated as 3'),
  ('heat_strength_2_people',           6,    6,    'Heat: people for strength 2; also a sort bucket of popular spots. Below 6 is treated as 6'),
  ('heat_strength_3_people',           12,   12,   'Heat: people for strength 3; also a sort bucket of popular spots. Below 12 is treated as 12'),
  ('route_min_people',                 3,    3,    'Crowd routes: different people per route. Below 3 is treated as 3'),
  ('route_min_dates',                  2,    2,    'Crowd routes: different dates behind a route, New York time, and as many different outings. 1 turns this off'),
  ('route_endpoint_min_people',        5,    5,    'Crowd routes: people at the first or last stop before it is shown. Below 5 is treated as 5'),
  ('route_delay_hours',                24,   24,   'Crowd routes: a night counts once it is this old. Below 24 is treated as 24'),
  ('route_bucket_2_people',            10,   10,   'Crowd routes: people for the 10+ label. Below 10 is treated as 10'),
  ('route_bucket_3_people',            20,   20,   'Crowd routes: people for the 20+ label. Below 20 is treated as 20'),
  ('trend_min_people',                 20,   20,   'Trend lines: different people in the area, in each period compared. Below 20 is treated as 20'),
  ('trend_min_nights',                 40,   40,   'Trend lines: nights in the area, in each period compared. Below 40 is treated as 40'),
  ('trend_item_min_people',            5,    5,    'Trend lines: different people behind one line. Below 5 is treated as 5'),
  ('trend_min_rise',                   1.15, 1.15, 'Trend lines: share of people now / share before. Below 1.15 is treated as 1.15'),
  ('trend_strength_2_rise',            1.5,  1.5,  'Trend lines: rise for strength 2'),
  ('trend_strength_3_rise',            2,    2,    'Trend lines: rise for strength 3'),
  ('explore_refresh_interval_minutes', 60,   60,   'pg_cron cadence of lore_private.refresh_explore (run lore_private.schedule_explore_refresh after a change)')
on conflict (key) do nothing;


-- 4. Tables -----------------------------------------------------------------------
-- One row per stop that may count. No user id: the owner is read from nights, live.
-- night_id has no foreign key, here and in explore_routes: the job would lock every night
-- it stores, and block or deadlock with an account deletion. A row left by a deleted night
-- never counts, because every read joins nights.
create table if not exists lore_private.explore_visits (
  night_id      uuid not null,
  pos           integer not null,           -- 1 = the night's first stop, counting left-out ones
  place_id      text not null,              -- md5 of core_place_key
  spot_name     text not null,
  spot_area     text,
  spot_category text not null,
  lat           double precision not null,  -- 3 decimals
  lng           double precision not null,
  cell_lat      double precision not null,  -- centre of its heat cell, 3 decimals
  cell_lng      double precision not null,
  happened_at   timestamptz not null,
  settled_at    timestamptz not null,
  refreshed_at  timestamptz not null default now(),  -- reads ignore rows over 48 hours old
  primary key (night_id, pos)
);
create index if not exists explore_visits_lat_lng_idx on lore_private.explore_visits (lat, lng);
create index if not exists explore_visits_happened_at_idx on lore_private.explore_visits (happened_at);
comment on table lore_private.explore_visits is
  'Stops that may count toward the Explore aggregates, rebuilt by lore_private.refresh_explore(). Read only through the RPCs in 20261214041133_explore_v2_data.sql.';

-- One row per run of 2 to 4 back-to-back stops on one night, recent nights only.
create table if not exists lore_private.explore_routes (
  night_id     uuid not null,
  pos          integer not null,
  stop_count   integer not null check (stop_count between 2 and 4),
  place_ids    text[] not null,
  start_lat    double precision not null,
  start_lng    double precision not null,
  starts_at    timestamptz not null,
  ends_at      timestamptz not null,
  settled_at   timestamptz not null,
  refreshed_at timestamptz not null default now(),
  primary key (night_id, pos, stop_count)
);
create index if not exists explore_routes_start_idx on lore_private.explore_routes (start_lat, start_lng);
comment on table lore_private.explore_routes is
  'Runs of 2 to 4 back-to-back stops, rebuilt by lore_private.refresh_explore(). Read only through public.hot_routes.';

-- For a copy that ran an earlier draft of this file. Does nothing anywhere else.
alter table lore_private.explore_visits drop constraint if exists explore_visits_night_id_fkey;
alter table lore_private.explore_routes drop constraint if exists explore_routes_night_id_fkey;
alter table lore_private.explore_visits add column if not exists refreshed_at timestamptz not null default now();
alter table lore_private.explore_routes add column if not exists refreshed_at timestamptz not null default now();

alter table lore_private.explore_visits enable row level security;
alter table lore_private.explore_routes enable row level security;
revoke all on lore_private.explore_visits, lore_private.explore_routes
  from public, anon, authenticated, service_role;


-- 5. Helpers ----------------------------------------------------------------------
-- Only the SECURITY DEFINER functions below call these, so they run as postgres and
-- need no SECURITY DEFINER of their own. No API role may execute them (section 11).

-- A parameter that can be raised but never lowered below its floor.
create or replace function lore_private.explore_floor(p_key text, p_floor numeric)
returns numeric
language sql
stable
set search_path = ''
as $$
  select greatest(p_floor, lore_private.param(p_key, p_floor));
$$;

-- tonight  5 PM to 7 AM New York time. Until 7 AM it is still last night, as in the app.
-- weekend  Friday 6 PM to Monday 6 AM New York time: the one in progress, else the last one.
-- month    today and the 30 days before it, from midnight New York time.
create or replace function lore_private.explore_window(p_window text, p_now timestamptz default now())
returns table (starts_at timestamptz, ends_at timestamptz)
language plpgsql
stable
set search_path = ''
as $$
declare
  v_local timestamp := p_now at time zone 'America/New_York';
  v_start timestamp;
  v_end   timestamp;
begin
  if p_window = 'tonight' then
    v_start := (v_local - interval '7 hours')::date + time '17:00';
    v_end := v_start + interval '14 hours';
  elsif p_window = 'weekend' then
    v_start := (date_trunc('week', v_local)::date + 4) + time '18:00';  -- this week's Friday
    if v_local < v_start then
      v_start := v_start - interval '7 days';
    end if;
    v_end := v_start + interval '60 hours';
  elsif p_window = 'month' then
    starts_at := (date_trunc('day', v_local) - interval '30 days') at time zone 'America/New_York';
    ends_at := p_now;
    return next;
    return;
  else
    raise exception 'p_window must be tonight, weekend or month' using errcode = '22023';
  end if;
  starts_at := v_start at time zone 'America/New_York';
  ends_at := v_end at time zone 'America/New_York';
  return next;
end $$;

-- The centre of the roughly 500 m square a point falls in, to 3 decimals. Squares are
-- fixed on the map, so asking from somewhere else never moves one.
create or replace function lore_private.explore_cell(p_lat double precision, p_lng double precision)
returns table (cell_lat double precision, cell_lng double precision)
language sql
immutable
set search_path = ''
as $$
  select round(r.mid_lat::numeric, 3)::double precision,
         round(((floor(p_lng / st.lng_step) + 0.5) * st.lng_step)::numeric, 3)::double precision
  from (select (floor(p_lat / 0.0045::double precision) + 0.5) * 0.0045::double precision as mid_lat) r
  cross join lateral (
    select 0.0045::double precision / greatest(cos(radians(r.mid_lat)), 0.05::double precision) as lng_step
  ) st;
$$;

-- "Sam's place", "Home", "my apartment", "house party", "123 Main St".
-- Drops a few real venues with such names ("Rosie's Place"). That's the safe way round.
create or replace function lore_private.explore_homelike(p_name text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(
    x.nm ~ '^((the|my|our|his|her|their) )?(home|house|apartment|apt|flat|crib|dorm|dorm room|place|pad|couch|rooftop|roof|backyard|basement|living room)$'
    or x.nm ~ '(''s|s''|\mmy|\mour|\mhis|\mher|\mtheir) ((new|old) )?(home|house|apartment|apt|flat|crib|dorm|dorm room|place|pad|couch|rooftop|roof|backyard|basement|living room|studio|loft)$'
    or x.nm ~ '\m(apartment|apt|dorm|airbnb|house ?party|housewarming|pre-?game|sublet)\M'
    or x.nm ~ '^[0-9]+[a-z]?(-[0-9]+)? .*\m(street|st|avenue|ave|road|rd|place|pl|boulevard|blvd|drive|dr|lane|ln|court|ct|terrace|way)\.?(,.*| (apt|unit|#).*| [nsew])?$',
    false)
  from (select btrim(regexp_replace(replace(lower(p_name), '’', ''''), '\s+', ' ', 'g')) as nm) x;
$$;

-- Whose nights count for this caller. null = nobody's point of view (the refresh).
-- Blocks are two NOT EXISTS, not one with an OR, so Postgres can hash each of them.
create or replace function lore_private.explore_people(p_viewer uuid)
returns table (person uuid)
language sql
stable
set search_path = ''
as $$
  select u.id
  from public.users u
  where not u.is_private
    and u.share_in_trends
    and u.id is distinct from p_viewer
    and not exists (select 1 from public.blocks b where b.blocker_id = p_viewer and b.blocked_id = u.id)
    and not exists (select 1 from public.blocks b where b.blocked_id = p_viewer and b.blocker_id = u.id);
$$;

-- The stored stops around a point that count for this caller. Every RPC reads
-- through this. outing is the same for a night and its "Rank it too" copies.
create or replace function lore_private.explore_near(
  p_viewer        uuid,
  p_lat           double precision,
  p_lng           double precision,
  p_radius_km     double precision,
  p_min_age_hours numeric,
  p_from          timestamptz,
  p_to            timestamptz
)
returns table (
  person        uuid,
  outing        uuid,
  place_id      text,
  spot_name     text,
  spot_area     text,
  spot_category text,
  lat           double precision,
  lng           double precision,
  cell_lat      double precision,
  cell_lng      double precision,
  happened_at   timestamptz
)
language sql
stable
set search_path = ''
as $$
  select n.user_id, coalesce(n.tagged_from_night_id, n.id), v.place_id, v.spot_name, v.spot_area,
         v.spot_category, v.lat, v.lng, v.cell_lat, v.cell_lng, v.happened_at
  from lore_private.explore_visits v
  join public.nights n on n.id = v.night_id and n.visibility = 'public'
  join lore_private.explore_people(p_viewer) pe on pe.person = n.user_id
  where v.lat between p_lat - p_radius_km / 111.2 and p_lat + p_radius_km / 111.2
    and power(v.lat - p_lat, 2) + power((v.lng - p_lng) * cos(radians(p_lat)), 2)
        <= power(p_radius_km / 111.2, 2)
    and v.refreshed_at > now() - interval '48 hours'
    and v.settled_at <= date_trunc('hour', now(), 'UTC') - p_min_age_hours::double precision * interval '1 hour'
    -- Not "p_from is null or ...": that could not use the index on happened_at.
    and v.happened_at >= coalesce(p_from, '-infinity'::timestamptz)
    and v.happened_at <  coalesce(p_to, 'infinity'::timestamptz);
$$;


-- 6. The job ----------------------------------------------------------------------
-- Rebuilds both tables. Returns the number of visits stored. No statement_timeout here:
-- set on a function, it doesn't change the timer of the call already running. The pg_cron
-- command sets it (schedule_explore_refresh).
create or replace function lore_private.refresh_explore()
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_visits integer;
begin
  -- One run at a time.
  if not pg_try_advisory_xact_lock(hashtext('lore_private.refresh_explore')) then
    return 0;
  end if;

  delete from lore_private.explore_routes;
  delete from lore_private.explore_visits;

  with night_info as (
    select n.id as night_id, n.user_id as person, n.created_at as logged_at,
           n.visibility = 'public'
             and exists (select 1 from lore_private.explore_people(null) pe where pe.person = n.user_id) as countable,
           -- Logged before 7 AM under that day's date: it is about the night before
           -- (LoreCore nightOfDate). A "Rank it too" copy keeps its original's date, so it
           -- goes by when the original was logged. By its own, one night could be two dates.
           case when l.logged_local::date = d.day and extract(hour from l.logged_local) < 7
                then d.day - 1 else d.day end as night_day
    from public.nights n
    left join public.nights src on src.id = n.tagged_from_night_id and src.date = n.date
    cross join lateral (select lore_private.safe_date(n.date::text) as day) d
    cross join lateral (
      select coalesce(src.created_at, n.created_at) at time zone 'America/New_York' as logged_local
    ) l
  ),
  timed as (
    select s.id as stop_id, ni.night_id, ni.person, ni.countable, ni.logged_at,
           s.name::text as spot_name, nullif(btrim(s.area::text), '') as spot_area,
           btrim(s.category::text) as spot_category, s.place_kind,
           s.latitude as raw_lat, s.longitude as raw_lng, s.sort_order, s.created_at as stop_added_at,
           md5(lore_private.core_place_key(s.name::text, s.latitude, s.longitude)) as place_id,
           (ni.night_day + make_interval(mins => m.minutes)) at time zone 'America/New_York' as happened_at
    from public.stops s
    join night_info ni on ni.night_id = s.night_id
    cross join lateral (
      select case when s.time_minutes between 0 and 419 then s.time_minutes + 1440
                  when s.time_minutes between 420 and 1439 then s.time_minutes
                  else 1200 end::integer as minutes
    ) m
  ),
  placed as (
    select t.*,
           (row_number() over (partition by t.night_id
                               order by t.sort_order nulls last, t.happened_at, t.stop_id))::integer as pos,
           count(*) over (partition by t.night_id) as stops_in_night,
           greatest(t.logged_at,
                    max(t.happened_at) over (partition by t.night_id),
                    max(t.stop_added_at) over (partition by t.night_id)) as settled_at
    from timed t
  ),
  -- Someone ended 3 or more nights here. Every night is read for this one step, private
  -- ones, private accounts and opted-out people too: it can only hide a place.
  last_stops as (
    select p.place_id
    from placed p
    where p.place_id is not null and p.pos = p.stops_in_night
    group by p.place_id, p.person
    having count(distinct p.night_id) >= 3
  ),
  -- ... unless 10 different people have logged it publicly: a venue, not a home.
  known_venues as (
    select p.place_id
    from placed p
    where p.place_id is not null and p.countable
    group by p.place_id
    having count(distinct p.person) >= 10
  ),
  clean as (
    select p.night_id, p.pos, p.place_id,
           btrim(regexp_replace(p.spot_name, '\s+', ' ', 'g')) as spot_name,
           p.spot_area, p.spot_category, p.raw_lat, p.raw_lng,
           round(p.raw_lat::numeric, 3)::double precision as lat,
           round(p.raw_lng::numeric, 3)::double precision as lng,
           p.happened_at, p.settled_at
    from placed p
    where p.countable
      and p.place_id is not null
      and p.happened_at is not null
      and p.place_kind = 'venue'
      and lower(p.spot_category) in ('dinner', 'drinks', 'club', 'activity', 'coffee')
      and not lore_private.explore_homelike(p.spot_name)
      and (not exists (select 1 from last_stops ls where ls.place_id = p.place_id)
           or exists (select 1 from known_venues kv where kv.place_id = p.place_id))
  ),
  stored as (
    insert into lore_private.explore_visits
      (night_id, pos, place_id, spot_name, spot_area, spot_category, lat, lng,
       cell_lat, cell_lng, happened_at, settled_at, refreshed_at)
    select c.night_id, c.pos, c.place_id, c.spot_name, c.spot_area, c.spot_category, c.lat, c.lng,
           g.cell_lat, g.cell_lng, c.happened_at, c.settled_at, now()
    from clean c
    cross join lateral lore_private.explore_cell(c.raw_lat, c.raw_lng) g
  )
  -- pos counts left-out stops too, so a route never jumps over one.
  insert into lore_private.explore_routes
    (night_id, pos, stop_count, place_ids, start_lat, start_lng, starts_at, ends_at, settled_at, refreshed_at)
  select a.night_id, a.pos, len.stops, array_agg(b.place_id order by b.pos), a.lat, a.lng,
         min(b.happened_at), max(b.happened_at), max(b.settled_at), now()
  from clean a
  cross join (values (2), (3), (4)) as len(stops)
  join clean b on b.night_id = a.night_id and b.pos between a.pos and a.pos + len.stops - 1
  where a.happened_at > now() - interval '40 days'
  group by a.night_id, a.pos, len.stops, a.lat, a.lng
  having count(*) = len.stops and count(distinct b.place_id) = len.stops;

  select count(*)::integer into v_visits from lore_private.explore_visits;
  return v_visits;
end $$;

-- After changing explore_refresh_interval_minutes, run this again.
create or replace function lore_private.schedule_explore_refresh()
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_min  integer := least(greatest(lore_private.param('explore_refresh_interval_minutes', 60), 5), 1380)::integer;
  -- Minute 7, so the hourly run doesn't start with lore-engagement-refresh.
  v_cron text := case when v_min < 60 then '*/' || v_min || ' * * * *'
                      when v_min < 120 then '7 * * * *'
                      else '7 */' || (v_min / 60) || ' * * *' end;
begin
  if to_regnamespace('cron') is null then
    raise notice 'pg_cron is not enabled: explore-v2-refresh is not scheduled. Enable pg_cron and run select lore_private.schedule_explore_refresh();';
    return null;
  end if;
  execute 'select cron.schedule($1, $2, $3)'
    using 'explore-v2-refresh', v_cron,
          'set statement_timeout = ''10min''; select lore_private.refresh_explore()';
  return v_cron;
end $$;


-- 7. popular_spots ----------------------------------------------------------------
-- The old three-argument version was never applied live. Dropped in case a copy has
-- it: both together would make a three-argument call ambiguous.
drop function if exists public.popular_spots(double precision, double precision, integer);

-- Places within 25 km: busiest bucket first (the heat strength buckets), then the nearest,
-- then by name. Never by the exact count: calls from two points would show who is tied.
-- p_window null = any time.
create or replace function public.popular_spots(
  p_lat    double precision,
  p_lng    double precision,
  p_limit  integer default 12,
  p_window text default null
)
returns table (
  name      text,
  area      text,
  category  text,
  latitude  double precision,
  longitude double precision
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_min     numeric := lore_private.explore_floor('popular_min_people', 3);
  v_outings numeric := greatest(1, lore_private.param('min_outings', 2));
  v_age     numeric := lore_private.explore_floor('heat_min_age_hours', 3);
  v_two     numeric := lore_private.explore_floor('heat_strength_2_people', 6);
  v_three   numeric := lore_private.explore_floor('heat_strength_3_people', 12);
  v_from    timestamptz;
  v_to      timestamptz;
begin
  if v_uid is null
     or not coalesce(p_lat between -90 and 90 and p_lng between -180 and 180, false) then
    return;
  end if;
  if p_window is not null then
    select w.starts_at, w.ends_at into v_from, v_to from lore_private.explore_window(p_window) w;
  end if;

  return query
  with nearby as (
    select ne.place_id, ne.person, ne.outing, ne.spot_name, ne.spot_area, ne.spot_category, ne.lat, ne.lng
    from lore_private.explore_near(v_uid, p_lat, p_lng, 25, v_age, v_from, v_to) ne
  ),
  -- Not just one group's night out.
  shared as (
    select nb.place_id
    from nearby nb
    group by nb.place_id
    having count(distinct nb.outing) >= v_outings
  ),
  -- One row per place and person, so each person has one vote on how it's written.
  votes as (
    select nb.place_id, nb.person,
           mode() within group (order by nb.spot_name) as spot_name,
           mode() within group (order by nb.spot_area) as spot_area,
           mode() within group (order by nb.spot_category) as spot_category,
           min(nb.lat) as lat, min(nb.lng) as lng
    from nearby nb
    join shared sh on sh.place_id = nb.place_id
    group by nb.place_id, nb.person
  ),
  -- The area most people wrote, if at least 2 wrote it.
  areas as (
    select distinct on (ag.place_id) ag.place_id, ag.spot_area
    from (select vo.place_id, vo.spot_area, count(*) as agree
          from votes vo
          where vo.spot_area is not null
          group by vo.place_id, vo.spot_area
          having count(*) >= 2) ag
    order by ag.place_id, ag.agree desc, ag.spot_area
  ),
  places as (
    select vo.place_id, count(*) as people,
           mode() within group (order by vo.spot_name) as spot_name,
           mode() within group (order by vo.spot_category) as spot_category,
           min(vo.lat) as lat, min(vo.lng) as lng
    from votes vo
    group by vo.place_id
    having count(*) >= v_min
  )
  select pl.spot_name, ar.spot_area, pl.spot_category, pl.lat, pl.lng
  from places pl
  left join areas ar on ar.place_id = pl.place_id
  order by case when pl.people >= v_three then 3 when pl.people >= v_two then 2 else 1 end desc,
           power(pl.lat - p_lat, 2) + power((pl.lng - p_lng) * cos(radians(p_lat)), 2),
           pl.spot_name
  limit least(greatest(coalesce(p_limit, 12), 1), 30);
end $$;

comment on function public.popular_spots(double precision, double precision, integer, text) is
  'Places within 25 km logged by at least 3 other people on at least 2 outings, busiest bucket first, then nearest. Place details only: never who, when or how many. See docs/explore-v2-data.md.';


-- 8. heat_cells -------------------------------------------------------------------
create or replace function public.heat_cells(
  p_lat       double precision,
  p_lng       double precision,
  p_window    text,
  p_radius_km double precision default 10,
  p_limit     integer default 300
)
returns table (
  latitude  double precision,
  longitude double precision,
  strength  integer
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_min     numeric := lore_private.explore_floor('heat_min_people', 3);
  v_outings numeric := greatest(1, lore_private.param('min_outings', 2));
  v_age     numeric := lore_private.explore_floor('heat_min_age_hours', 3);
  v_two     numeric := lore_private.explore_floor('heat_strength_2_people', 6);
  v_three   numeric := lore_private.explore_floor('heat_strength_3_people', 12);
  v_radius  double precision := least(greatest(coalesce(p_radius_km, 10), 0.5), 25);
  v_from    timestamptz;
  v_to      timestamptz;
begin
  if v_uid is null
     or not coalesce(p_lat between -90 and 90 and p_lng between -180 and 180, false) then
    return;
  end if;
  select w.starts_at, w.ends_at into v_from, v_to from lore_private.explore_window(p_window) w;

  return query
  with cells as (
    -- 1 km past the radius, then whole cells by their centre: a cell on the edge is
    -- counted in full or left out.
    select ne.cell_lat, ne.cell_lng, count(distinct ne.person) as people,
           power(ne.cell_lat - p_lat, 2) + power((ne.cell_lng - p_lng) * cos(radians(p_lat)), 2) as dist
    from lore_private.explore_near(v_uid, p_lat, p_lng, v_radius + 1, v_age, v_from, v_to) ne
    group by ne.cell_lat, ne.cell_lng
    having count(distinct ne.person) >= v_min
       and count(distinct ne.outing) >= v_outings   -- not just one group's night out
  ),
  graded as (
    select ce.cell_lat, ce.cell_lng, ce.dist,
           case when ce.people >= v_three then 3 when ce.people >= v_two then 2 else 1 end as grade
    from cells ce
    where ce.dist <= power(v_radius / 111.2, 2)
  )
  select gr.cell_lat, gr.cell_lng, gr.grade
  from graded gr
  order by gr.grade desc, gr.dist, gr.cell_lat, gr.cell_lng
  limit least(greatest(coalesce(p_limit, 300), 1), 500);
end $$;

comment on function public.heat_cells(double precision, double precision, text, double precision, integer) is
  'Cells of about 500 m that at least 3 other people went out in, on at least 2 outings, with a strength of 1 to 3. p_window: tonight, weekend or month. Never counts or people. See docs/explore-v2-data.md.';


-- 9. hot_routes -------------------------------------------------------------------
create or replace function public.hot_routes(
  p_lat       double precision,
  p_lng       double precision,
  p_window    text,
  p_radius_km double precision default 10,
  p_limit     integer default 10
)
returns table (
  stops         jsonb,
  people_bucket text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_min    numeric := lore_private.explore_floor('route_min_people', 3);
  v_dates  numeric := greatest(1, lore_private.param('route_min_dates', 2));
  v_end    numeric := lore_private.explore_floor('route_endpoint_min_people', 5);
  v_delay  numeric := lore_private.explore_floor('route_delay_hours', 24);
  v_ten    numeric := lore_private.explore_floor('route_bucket_2_people', 10);
  v_twenty numeric := lore_private.explore_floor('route_bucket_3_people', 20);
  v_radius double precision := least(greatest(coalesce(p_radius_km, 10), 0.5), 25);
  v_from   timestamptz;
  v_to     timestamptz;
begin
  if v_uid is null
     or not coalesce(p_lat between -90 and 90 and p_lng between -180 and 180, false) then
    return;
  end if;
  select w.starts_at, w.ends_at into v_from, v_to from lore_private.explore_window(p_window) w;
  -- Crowd routes show from the next day on. Never tonight.
  if p_window = 'tonight' then
    return;
  end if;

  return query
  -- Runs come from 75 km past the radius. The caller's circle is applied once, in graded,
  -- to the first stop that is shown. Applied to a stop that was left out, the route would
  -- come and go as the circle moved, and give that stop away.
  with runs as (
    select r.place_ids, n.user_id as person,
           coalesce(n.tagged_from_night_id, n.id) as outing,   -- as in explore_near
           -- The date of the night out: until 7 AM it is still the day before.
           ((r.starts_at at time zone 'America/New_York') - interval '7 hours')::date as night_out
    from lore_private.explore_routes r
    join public.nights n on n.id = r.night_id and n.visibility = 'public'
    join lore_private.explore_people(v_uid) pe on pe.person = n.user_id
    where r.start_lat between p_lat - (v_radius + 75) / 111.2 and p_lat + (v_radius + 75) / 111.2
      and power(r.start_lat - p_lat, 2) + power((r.start_lng - p_lng) * cos(radians(p_lat)), 2)
          <= power((v_radius + 75) / 111.2, 2)
      and r.refreshed_at > now() - interval '48 hours'
      and r.settled_at <= date_trunc('hour', now(), 'UTC') - v_delay::double precision * interval '1 hour'
      and r.starts_at >= v_from
      and r.ends_at < v_to
  ),
  candidates as (
    select ru.place_ids, cardinality(ru.place_ids) as stop_count
    from runs ru
    group by ru.place_ids
    having count(distinct ru.person) >= v_min
       and count(distinct ru.night_out) >= v_dates   -- not just one group's night out
       and count(distinct ru.outing) >= v_dates
  ),
  -- The same window, delay and people as the routes. 75 km past the radius too, so it has
  -- every stop of the routes that start in the circle.
  votes as (
    select ne.place_id, ne.person,
           mode() within group (order by ne.spot_name) as spot_name,
           mode() within group (order by ne.spot_area) as spot_area,
           mode() within group (order by ne.spot_category) as spot_category,
           min(ne.lat) as lat, min(ne.lng) as lng
    from lore_private.explore_near(v_uid, p_lat, p_lng, v_radius + 75, v_delay, v_from, v_to) ne
    where ne.place_id in (select x.pid from candidates ca cross join lateral unnest(ca.place_ids) as x(pid))
    group by ne.place_id, ne.person
  ),
  -- The area most people wrote, if at least 2 wrote it.
  areas as (
    select distinct on (ag.place_id) ag.place_id, ag.spot_area
    from (select vo.place_id, vo.spot_area, count(*) as agree
          from votes vo
          where vo.spot_area is not null
          group by vo.place_id, vo.spot_area
          having count(*) >= 2) ag
    order by ag.place_id, ag.agree desc, ag.spot_area
  ),
  places as (
    select vo.place_id, count(*) as people,
           mode() within group (order by vo.spot_name) as spot_name,
           mode() within group (order by vo.spot_category) as spot_category,
           min(vo.lat) as lat, min(vo.lng) as lng
    from votes vo
    group by vo.place_id
  ),
  -- Drop the first and the last stop unless enough people went there.
  trimmed as (
    select distinct
           ca.place_ids[(case when pf.people >= v_end then 1 else 2 end)
                        :(case when pz.people >= v_end then ca.stop_count else ca.stop_count - 1 end)] as place_ids
    from candidates ca
    join places pf on pf.place_id = ca.place_ids[1]
    join places pz on pz.place_id = ca.place_ids[ca.stop_count]
  ),
  -- Keep what starts in the caller's circle once trimmed, and count it again on its own.
  graded as (
    select tr.place_ids, cardinality(tr.place_ids) as stop_count,
           array_to_string(tr.place_ids, '>') as path,
           case when count(distinct ru.person) >= v_twenty then 3
                when count(distinct ru.person) >= v_ten then 2
                else 1 end as grade
    from trimmed tr
    join places ps on ps.place_id = tr.place_ids[1]   -- the first stop that is shown
    join runs ru on ru.place_ids = tr.place_ids
    where cardinality(tr.place_ids) >= 2
      and power(ps.lat - p_lat, 2) + power((ps.lng - p_lng) * cos(radians(p_lat)), 2)
          <= power(v_radius / 111.2, 2)
    group by tr.place_ids
    having count(distinct ru.person) >= v_min
       and count(distinct ru.night_out) >= v_dates
       and count(distinct ru.outing) >= v_dates
  ),
  drawn as (
    select gr.path, gr.grade,
           (select jsonb_agg(jsonb_build_object(
                     'name', pl.spot_name, 'area', ar.spot_area, 'category', pl.spot_category,
                     'latitude', pl.lat, 'longitude', pl.lng) order by x.ord)
            from unnest(gr.place_ids) with ordinality as x(pid, ord)
            join places pl on pl.place_id = x.pid
            left join areas ar on ar.place_id = x.pid) as route_stops,
           gr.stop_count
    from graded gr
    -- A piece of a longer route at least as busy isn't a route of its own.
    where not exists (
      select 1 from graded lo
      where lo.stop_count > gr.stop_count and lo.grade >= gr.grade and strpos(lo.path, gr.path) > 0
    )
  )
  select dr.route_stops, case dr.grade when 3 then '20+' when 2 then '10+' else '3+' end
  from drawn dr
  where jsonb_array_length(dr.route_stops) = dr.stop_count
  order by dr.grade desc, dr.stop_count desc, dr.path
  limit least(greatest(coalesce(p_limit, 10), 1), 30);
end $$;

comment on function public.hot_routes(double precision, double precision, text, double precision, integer) is
  'Runs of 2 to 4 stops that at least 3 other people did back to back, on at least 2 different dates and outings, from the next day on. Nothing for tonight. Never exact counts or people. See docs/explore-v2-data.md.';


-- 10. trend_lines -----------------------------------------------------------------
-- What is rising around a city: the last 7 days against the 7 before, and the last 30
-- against the 30 before. Both sides of a comparison need trend_min_people and
-- trend_min_nights. A line compares shares (people who went to X / everyone out), so a
-- busier week doesn't lift every line. "up" also needs 3 more people than before.
-- "new" means fewer than 3 people went in the period before. If it meant nobody, new or
-- up would say whether one single person had gone.
create or replace function public.trend_lines(
  p_lat   double precision,
  p_lng   double precision,
  p_limit integer default 6
)
returns table (
  period    text,
  kind      text,
  label     text,
  direction text,
  strength  integer
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_people numeric := lore_private.explore_floor('trend_min_people', 20);
  v_nights numeric := lore_private.explore_floor('trend_min_nights', 40);
  v_item   numeric := lore_private.explore_floor('trend_item_min_people', 5);
  v_rise   double precision := lore_private.explore_floor('trend_min_rise', 1.15);
  v_two    double precision := lore_private.param('trend_strength_2_rise', 1.5);
  v_three  double precision := lore_private.param('trend_strength_3_rise', 2);
  v_age    numeric := lore_private.explore_floor('heat_min_age_hours', 3);
  v_now    timestamptz := date_trunc('hour', now(), 'UTC');
  v_lat    double precision;
  v_lng    double precision;
begin
  if v_uid is null
     or not coalesce(p_lat between -90 and 90 and p_lng between -180 and 180, false) then
    return;
  end if;
  -- To 0.1 degree (about 10 km), so moving a little can't compare two areas that
  -- differ by one place.
  v_lat := round(p_lat::numeric, 1);
  v_lng := round(p_lng::numeric, 1);

  return query
  with visits as (
    select pd.span, ne.happened_at >= v_now - make_interval(days => pd.days) as is_now,
           ne.person, ne.outing, ne.spot_category, ne.spot_area
    from (values ('week', 7), ('month', 30)) as pd(span, days)
    join lore_private.explore_near(v_uid, v_lat, v_lng, 25, v_age, v_now - interval '60 days', v_now) ne
      on ne.happened_at >= v_now - make_interval(days => 2 * pd.days)
  ),
  sizes as (
    select vi.span,
           count(distinct vi.person) filter (where vi.is_now) as people_now,
           count(distinct vi.person) filter (where not vi.is_now) as people_before
    from visits vi
    group by vi.span
    having count(distinct vi.person) filter (where vi.is_now) >= v_people
       and count(distinct vi.person) filter (where not vi.is_now) >= v_people
       and count(distinct vi.outing) filter (where vi.is_now) >= v_nights
       and count(distinct vi.outing) filter (where not vi.is_now) >= v_nights
  ),
  items as (
    select vi.span, 'category' as item_kind, vi.spot_category as item_label, vi.person, vi.is_now
    from visits vi
    union all
    select vi.span, 'area', vi.spot_area, vi.person, vi.is_now
    from visits vi
    where vi.spot_area is not null
  ),
  counted as (
    select it.span, it.item_kind,
           mode() within group (order by it.item_label) as item_label,
           count(distinct it.person) filter (where it.is_now) as item_now,
           count(distinct it.person) filter (where not it.is_now) as item_before
    from items it
    group by it.span, it.item_kind, lower(it.item_label)
  ),
  rises as (
    select co.span, co.item_kind, co.item_label, co.item_now, co.item_before,
           case when co.item_before >= 3 then
             (co.item_now::double precision / si.people_now)
             / (co.item_before::double precision / si.people_before)
           end as rise   -- null = fewer than 3 before
    from counted co
    join sizes si on si.span = co.span
    where co.item_now >= v_item
  ),
  lines as (
    select ri.span, ri.item_kind, ri.item_label,
           case when ri.rise is null then 'new' else 'up' end as way,
           case when ri.rise is null or ri.rise >= v_three then 3
                when ri.rise >= v_two then 2 else 1 end as grade
    from rises ri
    where ri.rise is null
       or (ri.rise >= v_rise and ri.item_now >= ri.item_before + 3)
  )
  select li.span, li.item_kind, li.item_label, li.way, li.grade
  from lines li
  order by li.grade desc, li.span desc, li.item_kind, li.item_label
  limit least(greatest(coalesce(p_limit, 6), 1), 20);
end $$;

comment on function public.trend_lines(double precision, double precision, integer) is
  'Categories and areas rising around a city, this week and this month. Only where at least 20 other people and 40 nights are behind both periods compared. Never numbers, places or people. See docs/explore-v2-data.md.';


-- 11. Grants ----------------------------------------------------------------------
-- Signed-in users only. Supabase grants new functions to every API role by default.
revoke all on function public.popular_spots(double precision, double precision, integer, text)
  from public, anon, authenticated, service_role;
revoke all on function public.heat_cells(double precision, double precision, text, double precision, integer)
  from public, anon, authenticated, service_role;
revoke all on function public.hot_routes(double precision, double precision, text, double precision, integer)
  from public, anon, authenticated, service_role;
revoke all on function public.trend_lines(double precision, double precision, integer)
  from public, anon, authenticated, service_role;
grant execute on function public.popular_spots(double precision, double precision, integer, text) to authenticated;
grant execute on function public.heat_cells(double precision, double precision, text, double precision, integer) to authenticated;
grant execute on function public.hot_routes(double precision, double precision, text, double precision, integer) to authenticated;
grant execute on function public.trend_lines(double precision, double precision, integer) to authenticated;

-- The helpers are for the four functions above and the job.
revoke all on function lore_private.explore_floor(text, numeric) from public, anon, authenticated, service_role;
revoke all on function lore_private.explore_window(text, timestamptz) from public, anon, authenticated, service_role;
revoke all on function lore_private.explore_cell(double precision, double precision) from public, anon, authenticated, service_role;
revoke all on function lore_private.explore_homelike(text) from public, anon, authenticated, service_role;
revoke all on function lore_private.explore_people(uuid) from public, anon, authenticated, service_role;
revoke all on function lore_private.explore_near(uuid, double precision, double precision, double precision, numeric, timestamptz, timestamptz)
  from public, anon, authenticated, service_role;
revoke all on function lore_private.refresh_explore() from public, anon, authenticated, service_role;
revoke all on function lore_private.schedule_explore_refresh() from public, anon, authenticated, service_role;


-- 12. First fill --------------------------------------------------------------------
-- Inside the transaction: if the job fails, the whole file is undone.
select lore_private.refresh_explore();


-- 13. Self-test (a failure undoes the whole file) ------------------------------------
do $$
declare
  f     text;
  v_oid oid;
  v_me  text := current_user;  -- switched back to this, not RESET ROLE
begin
  foreach f in array array[
    'public.popular_spots(double precision, double precision, integer, text)',
    'public.heat_cells(double precision, double precision, text, double precision, integer)',
    'public.hot_routes(double precision, double precision, text, double precision, integer)',
    'public.trend_lines(double precision, double precision, integer)'
  ] loop
    v_oid := to_regprocedure(f)::oid;
    if not (select p.prosecdef from pg_proc p where p.oid = v_oid)
       or not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                      where p.oid = v_oid and c.setting in ('search_path=""', 'search_path=')) then
      raise exception 'Self-test: % should be SECURITY DEFINER with an empty search_path', f;
    end if;
    if has_function_privilege('anon', v_oid, 'EXECUTE')
       or not has_function_privilege('authenticated', v_oid, 'EXECUTE') then
      raise exception 'Self-test: % should be for authenticated only', f;
    end if;
  end loop;

  foreach f in array array['lore_private.explore_visits', 'lore_private.explore_routes'] loop
    if has_table_privilege('anon', f, 'SELECT') or has_table_privilege('authenticated', f, 'SELECT') then
      raise exception 'Self-test: % must not be readable by the app roles', f;
    end if;
  end loop;
  if has_function_privilege('authenticated', 'lore_private.refresh_explore()', 'EXECUTE')
     or has_function_privilege('authenticated', 'lore_private.explore_people(uuid)', 'EXECUTE') then
    raise exception 'Self-test: the job and its helpers must not be executable by authenticated';
  end if;

  if not lore_private.explore_homelike('Sam’s  Place') or not lore_private.explore_homelike('123 Main St')
     or lore_private.explore_homelike('House of Yes') or lore_private.explore_homelike('230 Fifth') then
    raise exception 'Self-test: explore_homelike is wrong';
  end if;

  if not pg_has_role(current_user, 'authenticated', 'MEMBER') then
    raise notice 'Self-test: % can''t switch to authenticated; the calls are skipped', current_user;
    return;
  end if;
  -- A function body is only checked when it runs, so run each once as a made-up user.
  perform set_config('request.jwt.claims',
                     json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform 1 from public.popular_spots(40.7300, -73.9950);
  perform 1 from public.popular_spots(40.7300, -73.9950, 12, 'tonight');
  perform 1 from public.heat_cells(40.7300, -73.9950, 'weekend');
  perform 1 from public.hot_routes(40.7300, -73.9950, 'month');
  perform 1 from public.trend_lines(40.7300, -73.9950);
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
end $$;

notify pgrst, 'reload schema';

commit;


-- 14. pg_cron ------------------------------------------------------------------------
-- After the commit: the self-test doesn't use it, and a pg_cron problem then doesn't undo
-- the rest. If this fails, fix it and run select lore_private.schedule_explore_refresh();
-- within 48 hours. After that the answers go empty.
do $$
begin
  if exists (select 1 from pg_available_extensions e where e.name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform lore_private.schedule_explore_refresh();
  else
    raise notice 'pg_cron is not offered by this server; explore-v2-refresh is not scheduled, and the answers go empty after 48 hours.';
  end if;
end $$;
