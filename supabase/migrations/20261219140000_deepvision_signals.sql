-- 20261219140000_deepvision_signals.sql
--
-- Deepvision's server side: one read-only RPC that tells the app what Lore knows about each stop
-- of a night the caller is logging, so the place guess can use it (LoreCore `Deepvision.rank`).
-- A whole night's stops go in one call and come back in one answer:
--
--   crowd    the places Lore's crowd logged around the stop, each with how busy it is (a bucket,
--            never a count) and whether friends of the caller have logged it;
--   friends  friends whose posted nights have a stop within about 50 m at about the same time:
--            tags the app may suggest;
--   venue    the venue those friends logged there, pooled, so the caller's guess can agree.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as postgres, after his
-- OK. Nothing in the app or CI sends this file to the live project. Apply it after every earlier
-- file; the guard refuses otherwise. One transaction, safe to re-run. It adds four functions and
-- changes no table, column, policy or existing function.
--
--   public.deepvision_signals(p_stops jsonb) -> jsonb
--     p_stops  [{ "key": text, "lat": number, "lng": number, "date": "yyyy-MM-dd",
--                 "from_minutes": 0..1439, "to_minutes": 0..1439 (optional) }]
--              key           names the stop in the answer; means nothing here (64 characters at most)
--              date          the night's date (before 7 AM belongs to the night before)
--              from_minutes  when the caller got there, minutes since local midnight
--              to_minutes    when they left, the same way; missing: the same as from_minutes
--              Only the first 12 are answered. A night has a handful.
--     returns  [{ "key": text,
--                 "crowd":   [{ "name", "category", "latitude", "longitude",
--                               "strength": 1..3, "friends": 0..2 }],          -- at most 8
--                 "friends": [{ "user_id", "username", "display_name", "avatar_url",
--                               "at_venue": bool (their stop is the pooled venue) }],  -- at most 12
--                 "venue":   { "name", "category", "people": integer, "confident": bool,
--                              "weight": integer } }]                          -- or null
--     in the order asked. An entry without a key is skipped. Anything else odd in an entry gives
--     that key the empty answer, the same as "nothing known here". Not an array: [].
--
-- Privacy. It never says more than the caller could already read in the app.
--   * Signed-in callers only. EXECUTE is revoked from PUBLIC and anon. The helpers in
--     lore_private can't be called by anyone.
--   * Read-only. The caller's spots and times are arguments, used for this one read and stored
--     nowhere. Nothing is tagged or linked here: the app suggests, and the person decides.
--   The crowd follows Explore's rules exactly, by reading through lore_private.explore_near:
--   * Only posted nights on public accounts with "Count my nights in trends" on
--     (users.share_in_trends). Never the caller's own, and never across a block, either way.
--   * A place is listed only when at least 3 other people logged it (popular_min_people) on at
--     least 2 separate outings (min_outings), and only from stops at least 3 hours old.
--   * "strength" is Explore's heat bucket (1, 2 from 6 people, 3 from 12), never the count.
--     Coordinates are the stored ones, rounded to 3 decimals (about 100 m).
--   * "friends" is how many of those people are the caller's friends, as 0, 1 or 2 (2 is "two or
--     more"). They are people whose posted nights the caller can already open.
--   Friends at the stop follow the tagging rules:
--   * Friends only: someone the caller follows who also follows the caller, or a private account
--     that approved the caller's follow (lore_private.tag_links_people, the rule a tag already
--     needs before it links two people). A one-sided follow of a public account isn't a friend.
--   * Never across a block, in either direction.
--   * A private account only for a follower it approved (friend_profiles_can_view, through
--     caller_can_read_night), and a private caller only matches people who follow them, as
--     link_my_night does: a tag would otherwise point at a night that person can't open.
--   * Posted nights only. An "Only me" night (nights.visibility) is never used.
--   * Settings > Privacy > "Link my nights with friends automatically" (users.auto_link_nights)
--     off means no friends and no venue, for that person and about that person. A night someone
--     left (lore_private.left_shared_nights) is never used either.
--   * Someone's place (place_kind 'private') is never used. It has no coordinates anyway.
--   * The friends and venue parts have no coordinates, no times, no distances and no night or
--     stop ids: names only.
--
-- The pooled venue. Each friend has one vote, for their stop closest to the caller's spot. A vote
-- weighs more when the friend clearly chose the place themselves:
--   2  a stop on a night they logged themselves
--   1  a stop on a "Rank it too" copy of somebody else's night (it repeats the original's guess)
--  +1  a photo of theirs is on the stop
--  +1  they ranked the stop, so they've looked at it since
-- The venue with the most weight wins, then the most people. A tie on both is no consensus: null.
-- "confident" is two or more people, or one whose vote is worth 3 or more with nobody disagreeing.
-- "weight" is the best single vote for that venue (1 to 4): one friend's clean match counts for
-- everyone who was there. LoreCore's ColocationRules mirrors these numbers.
-- Not used because the schema doesn't have it: how good a friend's location fix was, and whether
-- they picked the place by hand or kept Lore's guess. Neither is stored on stops today.
--
-- Cost: per stop, one indexed read of lore_private.explore_visits (lat, lng) and one of the
-- caller's friends' nights on that date. A night of five stops is one round trip.
--
-- Tests: supabase/tests/deepvision_signals.sql (pgTAP). CI: db-tests.yml. Never live.

begin;

set local lock_timeout = '5s';

-- 0. Guard ------------------------------------------------------------------------------------
do $$
declare
  f text;
  c text[];
begin
  foreach f in array array[
    'lore_private.block_between(uuid, uuid)', 'lore_private.tag_links_people(uuid, uuid)',
    'lore_private.caller_can_read_night(uuid)', 'lore_private.night_minutes(integer)',
    'public.friend_profiles_can_view(uuid)', 'lore_private.param(text, numeric)',
    'lore_private.explore_floor(text, numeric)',
    'lore_private.explore_near(uuid, double precision, double precision, double precision, numeric, timestamp with time zone, timestamp with time zone)'
  ] loop
    if to_regprocedure(f) is null then
      raise exception '% is missing; this file expects every earlier file in supabase/migrations applied. Nothing was changed.', f;
    end if;
  end loop;
  if to_regclass('lore_private.left_shared_nights') is null then
    raise exception 'lore_private.left_shared_nights is missing. Nothing was changed.';
  end if;
  foreach c slice 1 in array array[
    ['stops', 'place_kind'], ['stops', 'latitude'], ['stops', 'longitude'], ['stops', 'time_minutes'],
    ['stops', 'bucket'], ['nights', 'visibility'], ['nights', 'tagged_from_night_id'],
    ['users', 'auto_link_nights'], ['users', 'is_private'], ['users', 'share_in_trends'],
    ['night_photos', 'stop_id']
  ] loop
    if not exists (select 1 from pg_attribute a
                   where a.attrelid = to_regclass('public.' || c[1])
                     and a.attname = c[2] and a.attnum > 0 and not a.attisdropped) then
      raise exception 'public.%.% is missing. Nothing was changed.', c[1], c[2];
    end if;
  end loop;
end $$;


-- 1. Distance ---------------------------------------------------------------------------------
-- Meters between two coordinates (great circle), as LoreCore's distanceMeters.
create or replace function lore_private.meters_between(p_lat1 double precision, p_lng1 double precision,
                                                       p_lat2 double precision, p_lng2 double precision)
returns double precision
language sql
immutable
set search_path = ''
as $$
  select 2 * 6371000 * asin(least(1, sqrt(
           power(sin(radians(p_lat2 - p_lat1) / 2), 2)
           + cos(radians(p_lat1)) * cos(radians(p_lat2)) * power(sin(radians(p_lng2 - p_lng1) / 2), 2))));
$$;


-- 2. The crowd around a spot ------------------------------------------------------------------
-- The places within about 200 m that pass Explore's minimums for this viewer, busiest bucket
-- first, then nearest, then by name (as popular_spots: never by the exact count). Read through
-- explore_near, so whose stops count is decided in one place.
create or replace function lore_private.deepvision_crowd(p_viewer uuid, p_lat double precision, p_lng double precision)
returns jsonb
language sql
stable
set search_path = ''
as $$
  with nearby as (
    select ne.place_id, ne.person, ne.outing, ne.spot_name, ne.spot_category, ne.lat, ne.lng
    from lore_private.explore_near(p_viewer, p_lat, p_lng, 0.2,
                                   lore_private.explore_floor('heat_min_age_hours', 3), null, null) ne
  ),
  -- Not just one group's night out.
  shared as (
    select nb.place_id
    from nearby nb
    group by nb.place_id
    having count(distinct nb.outing) >= greatest(1, lore_private.param('min_outings', 2))
  ),
  -- One row per place and person, so each person has one vote on how it's written.
  votes as (
    select nb.place_id, nb.person,
           mode() within group (order by nb.spot_name) as spot_name,
           mode() within group (order by nb.spot_category) as spot_category,
           min(nb.lat) as lat, min(nb.lng) as lng
    from nearby nb
    join shared sh on sh.place_id = nb.place_id
    group by nb.place_id, nb.person
  ),
  places as (
    select vo.place_id, count(*) as people,
           count(*) filter (where lore_private.tag_links_people(p_viewer, vo.person)
                              and exists (select 1 from public.follows f
                                          where f.follower_id = p_viewer and f.following_id = vo.person)) as friends,
           mode() within group (order by vo.spot_name) as spot_name,
           mode() within group (order by vo.spot_category) as spot_category,
           min(vo.lat) as lat, min(vo.lng) as lng
    from votes vo
    group by vo.place_id
    having count(*) >= lore_private.explore_floor('popular_min_people', 3)
  ),
  listed as (
    select pl.spot_name, pl.spot_category,
           round(pl.lat::numeric, 3)::double precision as lat, round(pl.lng::numeric, 3)::double precision as lng,
           case when pl.people >= lore_private.explore_floor('heat_strength_3_people', 12) then 3
                when pl.people >= lore_private.explore_floor('heat_strength_2_people', 6) then 2
                else 1 end as strength,
           least(pl.friends, 2)::integer as friends,
           power(pl.lat - p_lat, 2) + power((pl.lng - p_lng) * cos(radians(p_lat)), 2) as far
    from places pl
    order by strength desc, far, pl.spot_name
    limit 8
  )
  select coalesce(jsonb_agg(jsonb_build_object(
                    'name', li.spot_name, 'category', li.spot_category, 'latitude', li.lat, 'longitude', li.lng,
                    'strength', li.strength, 'friends', li.friends)
                  order by li.strength desc, li.far, li.spot_name), '[]'::jsonb)
  from listed li;
$$;


-- 3. Friends at a stop, and the venue they agree on ---------------------------------------------
-- { "friends": [...], "venue": {...} or null } for one stop of the caller's. Arguments are
-- checked by deepvision_signals. Reads as the signed-in caller (auth.uid()).
create or replace function lore_private.deepvision_friends(p_lat double precision, p_lng double precision, p_date text,
                                                           p_from_minutes integer, p_to_minutes integer)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  c_empty  constant jsonb := '{"friends": [], "venue": null}'::jsonb;
  c_meters constant double precision := 50;
  -- A stop only stores when it began, so someone who got there an hour before may still be there.
  c_slack  constant integer := 60;
  v_uid    uuid := auth.uid();
  v_private boolean;
  v_from   integer;
  v_to     integer;
begin
  if v_uid is null then
    return c_empty;
  end if;

  select coalesce(u.is_private, false) into v_private
  from public.users u
  where u.id = v_uid and coalesce(u.auto_link_nights, true);
  if not found then
    return c_empty;   -- no profile yet, or the caller's setting is off
  end if;

  v_from := lore_private.night_minutes(p_from_minutes);
  v_to := greatest(v_from, lore_private.night_minutes(coalesce(p_to_minutes, p_from_minutes)));

  return (
    with friends as (
      select f.following_id as uid
      from public.follows f
      join public.users u on u.id = f.following_id
      where f.follower_id = v_uid
        and f.following_id <> v_uid
        and coalesce(u.auto_link_nights, true)
        and lore_private.tag_links_people(v_uid, f.following_id)
        and not lore_private.block_between(v_uid, f.following_id)
        and public.friend_profiles_can_view(f.following_id)
        and (not v_private
             or exists (select 1 from public.follows b
                        where b.follower_id = f.following_id and b.following_id = v_uid))
    ),
    -- Each friend's closest stop to the caller's, so nobody votes twice.
    near as (
      select distinct on (n.user_id)
             n.user_id as uid, btrim(s.name) as name, s.category,
             lower(regexp_replace(btrim(s.name), '\s+', ' ', 'g')) as venue_key,
             lore_private.meters_between(p_lat, p_lng, s.latitude, s.longitude) as meters,
             case when n.tagged_from_night_id is null then 2 else 1 end
               + case when exists (select 1 from public.night_photos p
                                   where p.stop_id = s.id and p.user_id = n.user_id) then 1 else 0 end
               + case when s.bucket is not null then 1 else 0 end as weight
      from friends fr
      join public.nights n on n.user_id = fr.uid and n.date = p_date
      join public.stops s on s.night_id = n.id
      where n.visibility = 'public'
        and lore_private.caller_can_read_night(n.id)
        and not exists (select 1 from lore_private.left_shared_nights l where l.night_id = n.id)
        and s.place_kind = 'venue'
        and btrim(s.name) <> ''
        and s.latitude is not null and s.longitude is not null
        and lore_private.night_minutes(s.time_minutes) between v_from - c_slack and v_to + c_slack
        and lore_private.meters_between(p_lat, p_lng, s.latitude, s.longitude) <= c_meters
      order by n.user_id, meters, n.created_at, s.id
    ),
    votes as (
      select x.venue_key, sum(x.weight) as score, count(*) as people, max(x.weight) as top_weight
      from near x
      group by x.venue_key
    ),
    best as (
      select v.*
      from votes v
      where not exists (select 1 from votes o
                        where o.venue_key <> v.venue_key
                          and (o.score, o.people) >= (v.score, v.people))
    )
    select jsonb_build_object(
      'friends', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'user_id', f.id, 'username', f.username, 'display_name', f.display_name,
                 'avatar_url', f.avatar_url, 'at_venue', f.at_venue)
               order by f.at_venue desc, f.sort_name, f.id)
        from (select u.id, u.username, u.display_name, u.avatar_url,
                     coalesce(x.venue_key = (select b.venue_key from best b), false) as at_venue,
                     lower(coalesce(nullif(btrim(u.display_name), ''), u.username)) as sort_name
              from near x
              join public.users u on u.id = x.uid
              order by at_venue desc, sort_name, u.id
              limit 12) f), '[]'::jsonb),
      'venue', (
        select jsonb_build_object(
                 'name', (select x.name from near x where x.venue_key = b.venue_key
                          order by x.weight desc, x.meters, x.uid limit 1),
                 'category', (select x.category from near x where x.venue_key = b.venue_key
                              order by x.weight desc, x.meters, x.uid limit 1),
                 'people', b.people,
                 'confident', b.people >= 2
                              or (b.score >= 3 and (select count(*) from votes) = 1),
                 'weight', b.top_weight)
        from best b))
  );
end $$;


-- 4. deepvision_signals -------------------------------------------------------------------------
create or replace function public.deepvision_signals(p_stops jsonb)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  c_max    constant integer := 12;
  v_uid    uuid := auth.uid();
  v_out    jsonb := '[]'::jsonb;
  v_stop   jsonb;
  v_key    text;
  v_date   text;
  v_lat    numeric;
  v_lng    numeric;
  v_from   numeric;
  v_to     numeric;
  v_crowd  jsonb;
  v_people jsonb;
begin
  if v_uid is null then
    raise exception 'deepvision_signals: not signed in' using errcode = '42501';
  end if;
  if p_stops is null or jsonb_typeof(p_stops) <> 'array' then
    return v_out;
  end if;

  for v_stop in
    select x.e from jsonb_array_elements(p_stops) with ordinality x(e, i) order by x.i limit c_max
  loop
    -- "is distinct from": a missing key has no type at all, and null <> 'string' is not true.
    if jsonb_typeof(v_stop) is distinct from 'object'
       or jsonb_typeof(v_stop -> 'key') is distinct from 'string' then
      continue;
    end if;
    v_key := v_stop ->> 'key';
    if v_key is null or v_key = '' or length(v_key) > 64 then
      continue;
    end if;

    -- Numbers are read as numeric first: a JSON number can be too big for the column types.
    v_lat  := case when jsonb_typeof(v_stop -> 'lat') = 'number' then (v_stop ->> 'lat')::numeric end;
    v_lng  := case when jsonb_typeof(v_stop -> 'lng') = 'number' then (v_stop ->> 'lng')::numeric end;
    v_from := case when jsonb_typeof(v_stop -> 'from_minutes') = 'number' then (v_stop ->> 'from_minutes')::numeric end;
    v_to   := case when jsonb_typeof(v_stop -> 'to_minutes') = 'number' then (v_stop ->> 'to_minutes')::numeric end;
    v_date := case when jsonb_typeof(v_stop -> 'date') = 'string' then v_stop ->> 'date' end;

    v_crowd := '[]'::jsonb;
    v_people := '{"friends": [], "venue": null}'::jsonb;
    if v_lat is not null and v_lng is not null
       and v_lat between -90 and 90 and v_lng between -180 and 180
       and not (v_lat = 0 and v_lng = 0) then
      v_crowd := lore_private.deepvision_crowd(v_uid, v_lat::double precision, v_lng::double precision);
      if v_date is not null and v_date ~ '^\d{4}-\d{2}-\d{2}$'
         and v_from is not null and v_from between 0 and 1439 and v_from = trunc(v_from)
         and (v_to is null or (v_to between 0 and 1439 and v_to = trunc(v_to)))
         and (v_stop -> 'to_minutes' is null or jsonb_typeof(v_stop -> 'to_minutes') in ('number', 'null')) then
        v_people := lore_private.deepvision_friends(v_lat::double precision, v_lng::double precision, v_date,
                                                    v_from::integer, v_to::integer);
      end if;
    end if;

    v_out := v_out || jsonb_build_array(jsonb_build_object(
      'key', v_key, 'crowd', v_crowd, 'friends', v_people -> 'friends', 'venue', v_people -> 'venue'));
  end loop;
  return v_out;
end $$;

comment on function public.deepvision_signals(jsonb) is
  'Deepvision: for each of up to 12 stops of a night the caller is logging, the places Lore''s crowd logged around it (Explore''s rules and minimums; a strength bucket, never a count), the friends whose posted nights have a stop within about 50 m at about the same time, and the venue they most confidently logged there. Read-only. See supabase/migrations/20261219140000_deepvision_signals.sql.';

revoke all on function lore_private.meters_between(double precision, double precision, double precision, double precision)
  from public, anon, authenticated;
revoke all on function lore_private.deepvision_crowd(uuid, double precision, double precision)
  from public, anon, authenticated;
revoke all on function lore_private.deepvision_friends(double precision, double precision, text, integer, integer)
  from public, anon, authenticated;
revoke all on function public.deepvision_signals(jsonb) from public, anon;
grant execute on function public.deepvision_signals(jsonb) to authenticated;


-- 5. Self-test (writes nothing; a failure undoes the whole file) -------------------------------
do $$
declare
  v_fn oid := to_regprocedure('public.deepvision_signals(jsonb)')::oid;
  v_helpers oid[] := array[
    to_regprocedure('lore_private.meters_between(double precision, double precision, double precision, double precision)')::oid,
    to_regprocedure('lore_private.deepvision_crowd(uuid, double precision, double precision)')::oid,
    to_regprocedure('lore_private.deepvision_friends(double precision, double precision, text, integer, integer)')::oid];
begin
  if v_fn is null or exists (select 1 from unnest(v_helpers) h where h is null) then
    raise exception 'Self-test: deepvision_signals or one of its helpers is missing';
  end if;
  if not (select p.prosecdef and p.provolatile = 's' from pg_proc p where p.oid = v_fn) then
    raise exception 'Self-test: deepvision_signals should be SECURITY DEFINER and STABLE';
  end if;
  if exists (select 1 from pg_proc p
             where p.oid = any (v_helpers || v_fn)
               and not exists (select 1 from unnest(coalesce(p.proconfig, '{}'::text[])) c(setting)
                               where c.setting like 'search_path=%')) then
    raise exception 'Self-test: a function has no pinned search_path';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE')
     or not has_function_privilege('authenticated', v_fn, 'EXECUTE')
     or exists (select 1 from unnest(v_helpers) h
                where has_function_privilege('anon', h, 'EXECUTE')
                   or has_function_privilege('authenticated', h, 'EXECUTE'))
     or exists (select 1 from pg_proc p, aclexplode(p.proacl) a
                where p.oid = any (v_helpers || v_fn) and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
    raise exception 'Self-test: the grants are wrong (deepvision_signals: authenticated only; the helpers: nobody)';
  end if;
  -- A thousandth of a degree of latitude is about 111 m.
  if abs(lore_private.meters_between(40.7190, -73.9910, 40.7200, -73.9910) - 111.2) > 0.5 then
    raise exception 'Self-test: meters_between is off';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
