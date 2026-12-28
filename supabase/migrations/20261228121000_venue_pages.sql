-- 20261228121000_venue_pages.sql
--
-- Free venue pages, and "Loved this week" on Explore. For Noah, step by step: docs/venue-pilot.md.
--
-- NOT APPLIED. Adds one table, one private Storage bucket and three functions. No existing table,
-- row, policy or function changes. Safe to run again. Apply after 20261214045056_explore_v2_data.sql
-- and 20261222150000_supabase_audit_low_fixes.sql. Until it is applied, or while no venue is active,
-- the app shows the place page and Explore exactly as today.
--
-- What it adds
--   public.venues            a bar or restaurant that signed the permission form: its name, spot, logo,
--                            photos, hours and links. Written only by Lore (service_role, or postgres in
--                            the dashboard). Signed-in people read the active ones, never the notes about
--                            the permission. There are no venue logins and no paid tier.
--   Storage venue-media      the venue's own logo and photos, in a folder named by the venue's id.
--                            Private: signed-in people open an active venue's files and nobody uploads
--                            from the app. Turning a venue off closes its files too.
--   public.venue_goes_with(p_venue_id)
--                            up to 3 places people go right before or after it.
--   public.city_pulse(p_lat, p_lng, p_limit)
--                            places near a point that people loved in the last week.
--   public.venue_month_total(p_venue_id, p_month)
--                            service_role only: how many nights a venue had in a finished month.
--
-- Privacy. Everything counted here comes from lore_private.explore_visits and explore_routes and goes
-- through lore_private.explore_people, so the rules in 20261214045056_explore_v2_data.sql hold: only
-- public nights on public accounts, never "Only me", never a home, never someone who turned off
-- Anonymous trends, never someone blocked either way, and the caller is never one of the people
-- counted. No function returns a person, a date or an exact count. The minimums are hard floors:
-- algo_params can raise them, never lower them.
--   venue_goes_with    as hot_routes: 3 other people in the same order, on 2 dates and 2 outings, both
--                      places with 5 people, each night a day old. The dates and outings can't be
--                      switched off here, as they can for hot_routes.
--   city_pulse         every minimum the other answers have, together: 20 people and 40 nights around
--                      there that week (trend_lines), then 5 other people who each loved the place
--                      (trend_lines' own minimum for one line), on 2 dates and 2 outings, a day old.
--   venue_month_total  10 nights by 10 different people, only once the month is over, rounded down to
--                      a ten, so one more night can't be read from it.
--
-- Guests' photos are never on a venue page: only the venue's own. So there is nothing to opt out of.
--
-- Stops store no place id, only a name and a spot (iOS 17's MapKit has no ids). A venue is matched by
-- its name within 150 m, here and in the app (LoreCore PlaceMatch). apple_place_id is for places saved
-- with one.
--
-- Tests: supabase/tests/venue_pages.sql, pgTAP. Local stack or branch DB only.

begin;
set local lock_timeout = '5s';

-- 1. Guard ------------------------------------------------------------------------------------------
do $$
begin
  if to_regclass('lore_private.explore_visits') is null
     or to_regclass('lore_private.explore_routes') is null
     or to_regprocedure('lore_private.explore_people(uuid)') is null
     or to_regprocedure('lore_private.explore_floor(text, numeric)') is null
     or to_regprocedure('lore_private.core_place_key(text, double precision, double precision)') is null then
    raise exception 'Apply 20261214045056_explore_v2_data.sql first. Nothing was changed.';
  end if;
  if to_regclass('storage.buckets') is null or to_regprocedure('storage.foldername(text)') is null then
    raise exception 'Supabase Storage is missing. Nothing was changed.';
  end if;
  if not exists (select 1 from pg_roles r where r.rolname = current_user and (r.rolsuper or r.rolbypassrls)) then
    raise exception 'Run this as postgres (the SQL editor''s default), not %. Nothing was changed.', current_user;
  end if;
end $$;


-- 2. Venues -----------------------------------------------------------------------------------------
create table if not exists public.venues (
  id                   uuid primary key default gen_random_uuid(),
  -- Exactly as Apple Maps writes it: it is how a place on someone's night is recognized.
  name                 text not null check (char_length(btrim(name)) between 1 and 120),
  latitude             double precision not null check (latitude between -90 and 90),
  longitude            double precision not null check (longitude between -180 and 180),
  apple_place_id       text unique check (char_length(apple_place_id) between 1 and 300),
  -- Paths in venue-media: '<id>/logo.png', '<id>/1.jpg'.
  logo_path            text,
  photo_paths          text[] not null default '{}',
  -- One line each, as the venue writes them: 'Mon to Thu, 5 PM to 2 AM'.
  hours                text[] not null default '{}',
  website_url          text check (website_url ~* '^https://[^[:space:]]+$' and char_length(website_url) <= 500),
  booking_url          text check (booking_url ~* '^https://[^[:space:]]+$' and char_length(booking_url) <= 500),
  -- The account's name, without the @.
  instagram            text check (instagram ~ '^[A-Za-z0-9._]{1,30}$'),
  -- The day the venue signed docs/venue-pilot.md. The signed form itself stays with Noah.
  permission_signed_on date,
  is_active            boolean not null default false,
  created_at           timestamptz not null default now(),
  constraint venues_logo_in_own_folder check (logo_path ~ ('^' || id::text || '/[A-Za-z0-9_.-]+$')),
  constraint venues_hours_lines check (
    cardinality(hours) <= 7 and array_position(hours, null) is null
    and char_length(array_to_string(hours, '')) <= 560),
  constraint venues_photo_count check (cardinality(photo_paths) <= 10 and array_position(photo_paths, null) is null),
  -- Nothing goes live without a signed form and at least 5 photos.
  constraint venues_active_is_complete check (
    not is_active or (permission_signed_on is not null and cardinality(photo_paths) >= 5))
);

comment on table public.venues is
  'Bars and restaurants that signed the permission form in docs/venue-pilot.md. Written by Lore only; signed-in people read active ones.';

alter table public.venues enable row level security;
revoke all on public.venues from public, anon, authenticated;
-- Not permission_signed_on, is_active or created_at: those are Lore's own notes.
grant select (id, name, latitude, longitude, apple_place_id, logo_path, photo_paths, hours, website_url,
              booking_url, instagram) on public.venues to authenticated;
grant select, insert, update, delete on public.venues to service_role;

drop policy if exists venues_select_active on public.venues;
create policy venues_select_active on public.venues
  for select to authenticated using (is_active);


-- 3. The venues' own photos -------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('venue-media', 'venue-media', false, 5242880, array['image/jpeg', 'image/png'])
on conflict (id) do nothing;

-- Read only, and only an active venue's folder: the venues read inside follows the policy above.
-- No insert, update or delete policy: the app can't write here. (objects.name: a bare name would be the venue's.)
drop policy if exists lore_venue_media_select_active on storage.objects;
create policy lore_venue_media_select_active on storage.objects
  for select to authenticated
  using (
    bucket_id = 'venue-media'
    and exists (select 1 from public.venues v where v.id::text = (storage.foldername(objects.name))[1])
  );


-- 4. Which logged places are this venue -------------------------------------------------------------
-- Its name, case and accents aside, within 150 m (LoreCore's PlaceMatch.sameSpotMeters).
create or replace function lore_private.venue_place_ids(p_venue_id uuid)
returns text[]
language sql
stable
set search_path = ''
as $$
  select coalesce(array_agg(distinct v.place_id), '{}')
  from public.venues ve
  join lore_private.explore_visits v
    on v.lat between ve.latitude - 0.002 and ve.latitude + 0.002
   and power(v.lat - ve.latitude, 2) + power((v.lng - ve.longitude) * cos(radians(ve.latitude)), 2)
       <= power(0.15 / 111.2, 2)
   and lore_private.core_place_key(v.spot_name, 0, 0) = lore_private.core_place_key(ve.name, 0, 0)
  where ve.id = p_venue_id and ve.is_active;
$$;
revoke all on function lore_private.venue_place_ids(uuid) from public, anon, authenticated, service_role;


-- 5. Goes well with ---------------------------------------------------------------------------------
create or replace function public.venue_goes_with(p_venue_id uuid)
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
  v_uid    uuid := auth.uid();
  v_here   text[];
  v_lat    double precision;
  v_lng    double precision;
  v_min    numeric := lore_private.explore_floor('route_min_people', 3);
  v_dates  numeric := lore_private.explore_floor('route_min_dates', 2);
  v_end    numeric := lore_private.explore_floor('route_endpoint_min_people', 5);
  v_delay  numeric := lore_private.explore_floor('route_delay_hours', 24);
  v_ten    numeric := lore_private.explore_floor('route_bucket_2_people', 10);
  v_twenty numeric := lore_private.explore_floor('route_bucket_3_people', 20);
  v_from   timestamptz;
  v_to     timestamptz;
begin
  if v_uid is null then
    return;
  end if;
  select ve.latitude, ve.longitude into v_lat, v_lng
  from public.venues ve where ve.id = p_venue_id and ve.is_active;
  if not found then
    return;
  end if;
  v_here := lore_private.venue_place_ids(p_venue_id);
  if cardinality(v_here) = 0 then
    return;
  end if;
  select w.starts_at, w.ends_at into v_from, v_to from lore_private.explore_window('month') w;

  return query
  with near as materialized (
    select ne.place_id, ne.person, ne.spot_name, ne.spot_area, ne.spot_category, ne.lat, ne.lng
    from lore_private.explore_near(v_uid, v_lat, v_lng, 25, v_delay, v_from, v_to) ne
  ),
  -- Two stops back to back, one of them here. Each order is counted on its own, as in hot_routes.
  pairs as (
    select case when r.place_ids[1] = any (v_here) then r.place_ids[2] else r.place_ids[1] end as other,
           r.place_ids[1] = any (v_here) as is_after,
           n.user_id as person,
           coalesce(n.tagged_from_night_id, n.id) as outing,
           ((r.starts_at at time zone 'America/New_York') - interval '7 hours')::date as night_out
    from lore_private.explore_routes r
    join public.nights n on n.id = r.night_id and n.visibility = 'public'
    join lore_private.explore_people(v_uid) pe on pe.person = n.user_id
    where r.stop_count = 2
      and (r.place_ids[1] = any (v_here)) <> (r.place_ids[2] = any (v_here))
      and r.refreshed_at > now() - interval '48 hours'
      and r.settled_at <= date_trunc('hour', now(), 'UTC') - v_delay::double precision * interval '1 hour'
      and r.starts_at >= v_from
      and r.ends_at < v_to
  ),
  counted as (
    select pa.other, count(distinct pa.person) as people
    from pairs pa
    group by pa.other, pa.is_after
    having count(distinct pa.person) >= v_min
       and count(distinct pa.night_out) >= v_dates
       and count(distinct pa.outing) >= v_dates
  ),
  graded as (
    select co.other, max(case when co.people >= v_twenty then 3 when co.people >= v_ten then 2 else 1 end) as grade
    from counted co
    group by co.other
  ),
  -- One vote a person on how the place is written.
  votes as (
    select ne.place_id, ne.person,
           mode() within group (order by ne.spot_name) as spot_name,
           mode() within group (order by ne.spot_area) as spot_area,
           mode() within group (order by ne.spot_category) as spot_category,
           min(ne.lat) as lat, min(ne.lng) as lng
    from near ne
    where ne.place_id in (select gr.other from graded gr)
    group by ne.place_id, ne.person
  ),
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
    select vo.place_id,
           mode() within group (order by vo.spot_name) as spot_name,
           mode() within group (order by vo.spot_category) as spot_category,
           min(vo.lat) as lat, min(vo.lng) as lng
    from votes vo
    group by vo.place_id
    having count(*) >= v_end
  )
  select pl.spot_name, ar.spot_area, pl.spot_category, pl.lat, pl.lng
  from graded gr
  join places pl on pl.place_id = gr.other
  left join areas ar on ar.place_id = gr.other
  where (select count(distinct ne.person) from near ne where ne.place_id = any (v_here)) >= v_end
  order by gr.grade desc, pl.spot_name
  limit 3;
end $$;

comment on function public.venue_goes_with(uuid) is
  'Up to 3 places at least 3 other people went right before or after an active venue, on at least 2 dates and outings, a day old at least. Place details only: never who, when or how many.';


-- 6. City pulse -------------------------------------------------------------------------------------
-- Sorted by bucket, then the nearest, then the name, as popular_spots: never by the exact count.
create or replace function public.city_pulse(
  p_lat   double precision,
  p_lng   double precision,
  p_limit integer default 30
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
  v_people  numeric := lore_private.explore_floor('trend_min_people', 20);
  v_nights  numeric := lore_private.explore_floor('trend_min_nights', 40);
  v_min     numeric := lore_private.explore_floor('trend_item_min_people', 5);
  v_outings numeric := lore_private.explore_floor('min_outings', 2);
  v_dates   numeric := lore_private.explore_floor('route_min_dates', 2);
  v_delay   numeric := lore_private.explore_floor('route_delay_hours', 24);
  v_two     numeric := lore_private.explore_floor('heat_strength_2_people', 6);
  v_three   numeric := lore_private.explore_floor('heat_strength_3_people', 12);
  -- Whole New York days, so asking every minute can't show the minute one person was out.
  v_from    timestamptz := (date_trunc('day', now() at time zone 'America/New_York') - interval '7 days')
                             at time zone 'America/New_York';
begin
  if v_uid is null
     or not coalesce(p_lat between -90 and 90 and p_lng between -180 and 180, false) then
    return;
  end if;

  return query
  with week as materialized (
    select v.night_id, v.place_id, v.spot_name, v.spot_area, v.spot_category, v.lat, v.lng,
           n.user_id as person, coalesce(n.tagged_from_night_id, n.id) as outing,
           ((v.happened_at at time zone 'America/New_York') - interval '7 hours')::date as night_out,
           power(v.lat - p_lat, 2) + power((v.lng - p_lng) * cos(radians(p_lat)), 2) as dist
    from lore_private.explore_visits v
    join public.nights n on n.id = v.night_id and n.visibility = 'public'
    join lore_private.explore_people(v_uid) pe on pe.person = n.user_id
    where v.lat between p_lat - 25 / 111.2 and p_lat + 25 / 111.2
      and v.refreshed_at > now() - interval '48 hours'
      and v.settled_at <= date_trunc('hour', now(), 'UTC') - v_delay::double precision * interval '1 hour'
      and v.happened_at >= v_from
      and v.happened_at < now()
  ),
  enough as (
    select 1 as yes
    from week we
    where we.dist <= power(25 / 111.2, 2)
    having count(distinct we.person) >= v_people and count(distinct we.outing) >= v_nights
  ),
  -- "Loved it" on that very stop, read live: a changed mind counts at once.
  loved as (
    select we.*
    from week we
    where we.dist <= power(2.5 / 111.2, 2)
      and exists (select 1 from enough)
      and exists (select 1 from public.stops s
                  where s.night_id = we.night_id and s.bucket = 'loved' and s.place_kind = 'venue'
                    and md5(lore_private.core_place_key(s.name::text, s.latitude, s.longitude)) = we.place_id)
  ),
  shared as (
    select lo.place_id
    from loved lo
    group by lo.place_id
    having count(distinct lo.person) >= v_min
       and count(distinct lo.outing) >= v_outings
       and count(distinct lo.night_out) >= v_dates
  ),
  votes as (
    select lo.place_id, lo.person,
           mode() within group (order by lo.spot_name) as spot_name,
           mode() within group (order by lo.spot_area) as spot_area,
           mode() within group (order by lo.spot_category) as spot_category,
           min(lo.lat) as lat, min(lo.lng) as lng, min(lo.dist) as dist
    from loved lo
    join shared sh on sh.place_id = lo.place_id
    group by lo.place_id, lo.person
  ),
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
           min(vo.lat) as lat, min(vo.lng) as lng, min(vo.dist) as dist
    from votes vo
    group by vo.place_id
  )
  select pl.spot_name, ar.spot_area, pl.spot_category, pl.lat, pl.lng
  from places pl
  left join areas ar on ar.place_id = pl.place_id
  order by case when pl.people >= v_three then 3 when pl.people >= v_two then 2 else 1 end desc,
           pl.dist, pl.spot_name
  limit least(greatest(coalesce(p_limit, 30), 1), 30);
end $$;

comment on function public.city_pulse(double precision, double precision, integer) is
  'Places within 2.5 km that at least 5 other people loved in the last week, on at least 2 dates, once 20 people and 40 nights are around there. Place details only: never who, when or how many.';


-- 7. A venue's month --------------------------------------------------------------------------------
-- For Lore to pass on, never the app. No row until the month is over and 10 nights by 10 different
-- people are behind it. Rounded down to a ten.
create or replace function public.venue_month_total(p_venue_id uuid, p_month date)
returns table (nights integer)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_start timestamp := date_trunc('month', p_month::timestamp);
begin
  -- Two days on, so the last night has had time to be logged and counted.
  if p_month is null
     or now() at time zone 'America/New_York' < v_start + interval '1 month' + interval '2 days' then
    return;
  end if;
  return query
  select ((count(distinct coalesce(n.tagged_from_night_id, n.id)) / 10) * 10)::integer
  from lore_private.explore_visits v
  join public.nights n on n.id = v.night_id and n.visibility = 'public'
  join lore_private.explore_people(null) pe on pe.person = n.user_id
  where v.place_id = any (lore_private.venue_place_ids(p_venue_id))
    and v.refreshed_at > now() - interval '48 hours'
    -- A night belongs to the date it started: until 7 AM it is still the day before.
    and (v.happened_at at time zone 'America/New_York') - interval '7 hours' >= v_start
    and (v.happened_at at time zone 'America/New_York') - interval '7 hours' < v_start + interval '1 month'
  having count(distinct coalesce(n.tagged_from_night_id, n.id)) >= 10
     and count(distinct n.user_id) >= 10;
end $$;

comment on function public.venue_month_total(uuid, date) is
  'service_role only. Public nights at an active venue in a finished month, rounded down to a ten. No row below 10 nights by 10 different people. Never who or when.';


-- 8. Grants -----------------------------------------------------------------------------------------
revoke all on function public.venue_goes_with(uuid) from public, anon, authenticated, service_role;
revoke all on function public.city_pulse(double precision, double precision, integer)
  from public, anon, authenticated, service_role;
revoke all on function public.venue_month_total(uuid, date) from public, anon, authenticated;
grant execute on function public.venue_goes_with(uuid) to authenticated;
grant execute on function public.city_pulse(double precision, double precision, integer) to authenticated;
grant execute on function public.venue_month_total(uuid, date) to service_role;


-- 9. Self-test (writes nothing; a failure undoes the whole file) --------------------------------------
do $$
declare
  f text;
begin
  if not (select c.relrowsecurity from pg_class c where c.oid = 'public.venues'::regclass) then
    raise exception 'Self-test: row level security is off on public.venues';
  end if;
  if has_table_privilege('anon', 'public.venues', 'SELECT')
     or has_any_column_privilege('anon', 'public.venues', 'SELECT')
     or has_any_column_privilege('authenticated', 'public.venues', 'INSERT')
     or has_any_column_privilege('authenticated', 'public.venues', 'UPDATE')
     or has_table_privilege('authenticated', 'public.venues', 'DELETE')
     or has_column_privilege('authenticated', 'public.venues', 'permission_signed_on', 'SELECT') then
    raise exception 'Self-test: public.venues grants are wrong';
  end if;
  if (select b.public from storage.buckets b where b.id = 'venue-media') then
    raise exception 'Self-test: venue-media must be private';
  end if;
  foreach f in array array['public.venue_goes_with(uuid)',
                           'public.city_pulse(double precision, double precision, integer)',
                           'public.venue_month_total(uuid, date)'] loop
    if not (select p.prosecdef from pg_proc p where p.oid = f::regprocedure) then
      raise exception 'Self-test: % should be SECURITY DEFINER', f;
    end if;
    if has_function_privilege('anon', f, 'EXECUTE') then
      raise exception 'Self-test: anon must not call %', f;
    end if;
  end loop;
  if has_function_privilege('authenticated', 'public.venue_month_total(uuid, date)', 'EXECUTE') then
    raise exception 'Self-test: only service_role may call venue_month_total';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
