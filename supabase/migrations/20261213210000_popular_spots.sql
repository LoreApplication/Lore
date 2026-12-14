-- 20261213210000_popular_spots.sql
--
-- Popular spots near a point, for the first-run "Been to any of these?" grid.
-- Plain-English notes: docs/popular-spots.md.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as
-- postgres, after his OK. Nothing in the app or CI runs this file. Until it is
-- applied, SupabaseAPI.fetchPopularSpots returns an empty list.
--
-- One transaction: if the guard or the self-test fails, nothing changes. Safe to
-- run again. It adds one function and, if public.algo_params exists, one row in
-- it. No table, policy or existing function is touched.
--
-- What it adds
--   public.popular_spots(p_lat, p_lng, p_limit default 12)
--     -> name, area, category, latitude, longitude
--   Places within 25 km that at least 5 different people have logged, the most
--   people first. That order is the only thing it says about how many.
--
-- Privacy
--   * No user id, night id, date, rank or count is returned.
--   * Distinct people are counted, not logs. Each person also has one vote on the
--     spelling, area and category shown, however often they logged the place.
--   * Only public nights on public accounts count. Private ("Only me") nights are
--     for their owner alone, and that includes a private copy of a friend's night.
--     A private account's nights are for its followers, and this answer goes to
--     strangers. Neither counts for anyone, not even a follower.
--   * Blocks: people the caller blocked, or who blocked the caller, don't count.
--     Blocking someone and watching a place drop out would say they had logged
--     it. That tells the caller nothing new: only public accounts count, and
--     anyone can follow one and read the same stops.
--   * The caller doesn't count either, so it is always 5 OTHER people.
--   * The minimum is 5. algo_params.popular_spots_min_people can raise it, never
--     lower it. That table comes with PR #201; without it the minimum is 5.
--   * users.share_in_trends ("Include my nights in anonymous trends") is honored
--     as soon as that column exists. It is in a held migration today.
--
-- SECURITY DEFINER because the caller can't read strangers' nights: row level
-- security would hide nearly everything. Nobody gains any access to the tables.
--
-- A plain query, not a precomputed table: it runs about once per new account, and
-- there is no pg_cron job on main yet (PR #201 adds the first).
--
-- Tests: supabase/tests/popular_spots.sql, pgTAP. Run it on a local stack or a
-- branch DB, never live.

begin;

set local lock_timeout = '5s';

-- 0. Guard ------------------------------------------------------------------------
do $$
declare
  c text[];
begin
  foreach c slice 1 in array array[
    ['users', 'is_private', '20261208120000_friend_profiles.sql'],
    ['nights', 'visibility', '20261209214700_private_nights.sql'],
    ['stops', 'latitude', '20261208070000_stop_coordinates.sql'],
    ['stops', 'longitude', '20261208070000_stop_coordinates.sql'],
    ['blocks', 'blocker_id', '20261208091000_report_block.sql']
  ] loop
    if not exists (select 1 from pg_attribute a
                   where a.attrelid = to_regclass('public.' || c[1])
                     and a.attname = c[2] and a.attnum > 0 and not a.attisdropped) then
      raise exception 'public.%.% is missing. Apply % first. Nothing was changed.', c[1], c[2], c[3];
    end if;
  end loop;

  if to_regprocedure('lore_private.place_key(text,double precision,double precision)') is null then
    raise exception 'lore_private.place_key is missing. Apply 20261209180000_server_badges.sql first. Nothing was changed.';
  end if;

  -- The function reads as whoever runs this file, so that role must get past RLS.
  if not exists (select 1 from pg_roles where rolname = current_user and (rolsuper or rolbypassrls)) then
    raise exception 'Run this as postgres (the SQL editor''s default), not %. Nothing was changed.', current_user;
  end if;
end $$;


-- 1. The function -------------------------------------------------------------------
create or replace function public.popular_spots(
  p_lat   double precision,
  p_lng   double precision,
  p_limit integer default 12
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
  v_min     numeric := 5;  -- the floor: the parameter below can only raise it
  v_param   numeric;
  v_degrees constant double precision := 25.0 / 111.2;  -- 25 km in degrees of latitude
begin
  if v_uid is null
     or not coalesce(p_lat between -90 and 90 and p_lng between -180 and 180, false) then
    return;
  end if;

  if to_regclass('public.algo_params') is not null then
    select a.value into v_param
    from public.algo_params a
    where a.key = 'popular_spots_min_people';
    v_min := greatest(v_min, v_param);  -- greatest ignores a null (no such row)
  end if;

  return query
  with logged as (
    select lore_private.place_key(s.name, s.latitude, s.longitude) as pk,
           n.user_id as person,
           btrim(regexp_replace(s.name, '\s+', ' ', 'g')) as spot_name,
           nullif(btrim(s.area), '') as spot_area,
           s.category::text as spot_category,
           round(s.latitude::numeric, 4)::double precision as lat,
           round(s.longitude::numeric, 4)::double precision as lng
    from public.stops s
    join public.nights n on n.id = s.night_id
    join public.users u on u.id = n.user_id
    -- No coordinates gives null here, which leaves the stop out.
    where power(s.latitude - p_lat, 2)
          + power((s.longitude - p_lng) * cos(radians(p_lat)), 2) <= power(v_degrees, 2)
      and s.name ~ '\S'
      and n.visibility = 'public'
      and not u.is_private
      -- Read through jsonb so this works before and after the column exists.
      and coalesce((to_jsonb(u) ->> 'share_in_trends')::boolean, true)
      and n.user_id <> v_uid
      and not exists (
        select 1 from public.blocks b
        where (b.blocker_id = v_uid and b.blocked_id = n.user_id)
           or (b.blocker_id = n.user_id and b.blocked_id = v_uid)
      )
  ),
  -- One row per place and person, so repeat logs count once and get one vote.
  people as (
    select l.pk, l.person,
           mode() within group (order by l.spot_name) as spot_name,
           mode() within group (order by l.spot_area) as spot_area,
           mode() within group (order by l.spot_category) as spot_category,
           min(l.lat) as lat,
           min(l.lng) as lng
    from logged l
    group by l.pk, l.person
  ),
  places as (
    select count(*) as people,
           mode() within group (order by p.spot_name) as spot_name,
           mode() within group (order by p.spot_area) as spot_area,
           mode() within group (order by p.spot_category) as spot_category,
           min(p.lat) as lat,
           min(p.lng) as lng
    from people p
    group by p.pk
    having count(*) >= v_min
  )
  select pl.spot_name, pl.spot_area, pl.spot_category, pl.lat, pl.lng
  from places pl
  order by pl.people desc,
           power(pl.lat - p_lat, 2) + power((pl.lng - p_lng) * cos(radians(p_lat)), 2),
           pl.spot_name
  limit least(greatest(coalesce(p_limit, 12), 1), 30);
end $$;

comment on function public.popular_spots(double precision, double precision, integer) is
  'Places within 25 km logged by at least 5 other people, from public nights on public accounts. Place details only: never who, when or how many. See docs/popular-spots.md.';

-- Signed-in users only. Supabase grants new functions to every API role by default.
revoke all on function public.popular_spots(double precision, double precision, integer)
  from public, anon, authenticated, service_role;
grant execute on function public.popular_spots(double precision, double precision, integer)
  to authenticated;


-- 2. The tunable minimum --------------------------------------------------------------
-- A tuned value is kept on a re-run. Without the table the function uses 5.
do $$
begin
  if to_regclass('public.algo_params') is null then
    raise notice 'public.algo_params does not exist; popular_spots uses its minimum of 5.';
    return;
  end if;
  insert into public.algo_params (key, value, later_value, note)
  values ('popular_spots_min_people', 5, 5,
          'Popular spots: different people who must have logged a place. Below 5 is treated as 5')
  on conflict (key) do nothing;
end $$;


-- 3. Self-test (a failure undoes the whole file) ----------------------------------------
do $$
declare
  v_me text := current_user;  -- switched back to this, not RESET ROLE
  v_fn oid  := to_regprocedure('public.popular_spots(double precision,double precision,integer)')::oid;
begin
  if not (select p.prosecdef from pg_proc p where p.oid = v_fn)
     or not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                    where p.oid = v_fn and c.setting in ('search_path=""', 'search_path=')) then
    raise exception 'Self-test: popular_spots should be SECURITY DEFINER with an empty search_path';
  end if;
  if not has_function_privilege('authenticated', v_fn, 'EXECUTE')
     or has_function_privilege('anon', v_fn, 'EXECUTE') then
    raise exception 'Self-test: popular_spots should be for authenticated only';
  end if;

  if not pg_has_role(current_user, 'authenticated', 'MEMBER') then
    raise notice 'Self-test: % can''t switch to authenticated; the call is skipped', current_user;
    return;
  end if;

  -- The body is only checked when it runs, so run it once as a made-up user.
  perform set_config('request.jwt.claims',
                     json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform 1 from public.popular_spots(40.7300, -73.9950);
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
end $$;

notify pgrst, 'reload schema';

commit;
