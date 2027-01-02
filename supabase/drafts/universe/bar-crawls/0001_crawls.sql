-- 0001_crawls.sql
--
-- DRAFT. NEVER APPLIED. Not a migration: never copy this into supabase/migrations/, never run it
-- against Supabase, and CI doesn't read it. Written by Part 1 of docs/universe/bar-crawls.md
-- (universe/bar-crawls), as the server twin of the local rules in LoreCore's Crawl*.swift.
--
-- A bar crawl: a night with 3 to 8 stops in an order the host chose, a walk between each, and room
-- for a set number of people. A crawl IS a night_plans row, so its link (share_token), its life
-- (expires_at, 2 days after it starts) and its cleanup are the ones plans already have. This file
-- adds the rows beside it.
--
-- Would build on 20261228123000_nights_people_can_join.sql and 20261228121000_venue_pages.sql.
--
-- What it adds
--   public.crawl_details     one per crawl: who may join (link or approval), the cap, whether joining
--                            asks "I'm 21 or older", who hosts (a person or a bar), the time zone the
--                            times are told in, and when it was called off.
--   public.crawl_stops       the route: position 1 to 8, the bar's name and spot, when the group gets
--                            there, and the walk to the next one.
--   public.crawl_page(p_token, p_plan)
--                            the crawl as this caller may see it: the twin of CrawlVisibility.snapshot.
--   public.save_crawl(...)   make one, or change one of yours: the twin of CrawlDraft.problems() and
--                            LocalCrawlStore.save.
--   public.cancel_crawl(p_plan)
--                            call one of yours off.
--   public.set_crawl_host(p_plan, p_venue)
--                            service_role only: "hosted by" a bar on its route.
--
-- Privacy. Nobody reads these tables: row level security is on with no policy, and every read goes
-- through crawl_page. Signed out (the web page), a crawl is its name, its time, its route, its host
-- line and its cap. No person's full name, no id, no link code. A stop is always a bar with a spot on
-- the map: a home can't be a stop, so a route never says where anyone lives. On a bar's crawl, the
-- person who set it up is never named to anyone.
--
-- What it leaves for later files: who's going, who asked and the waitlist (0002, which replaces
-- crawl_page with the one that knows people, and makes "full" true); the night itself (0003); the
-- morning after (0004); partner bars (0005).
--
-- !! A CHANGE TO A LIVE FUNCTION THAT MUST SHIP WITH THIS, AND IS NOT IN THIS FILE !!
--   lore_private.can_join_plan (20261228123000) must refuse a plan that has a crawl_details row:
--       and not exists (select 1 from public.crawl_details d where d.plan_id = p_plan.id)
--   Without it, 1.0's join_plan and 1.1's join_open_plan would put someone on a crawl's night_plans
--   row through plan_joins, past the cap, past "ask to join" and past the 21+ ask. Crawl rows keep
--   link_joins false, so today that door is "people the owner follows", which is still a door.
--   It changes a function that is live, so it is a real, reviewed migration on the day bar crawls
--   ship. Not now, and not from this folder.
--
-- Limits: 3 to 8 stops, a cap of 2 to 60 (or none), a start at most 60 days ahead, a name of 1 to 80
-- characters, and the 30 open plans per person that night_plans already enforces.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regclass('public.night_plans') is null
     or to_regclass('public.venues') is null
     or to_regprocedure('lore_private.block_between(uuid, uuid)') is null
     or not exists (select 1 from information_schema.columns
                    where table_schema = 'public' and table_name = 'night_plans' and column_name = 'look') then
    raise exception 'Apply 20261228121000_venue_pages.sql and 20261228123000_nights_people_can_join.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. Tables ------------------------------------------------------------------------------------------
create table if not exists public.crawl_details (
  plan_id       uuid primary key references public.night_plans (id) on delete cascade,
  -- 'link': whoever holds the link. 'approval': "Ask to join", and the host says yes.
  access        text not null default 'link',
  -- Room for this many, the host included. Null: no limit.
  spot_cap      integer null,
  -- Joining asks "I'm 21 or older" first. A yes is kept on the RSVP (0002), never a birthday.
  asks_21       boolean not null default true,
  -- 'person': night_plans.user_id hosts. 'bar': host_venue_id does, and user_id set it up for them.
  host_kind     text not null default 'person',
  -- No foreign key, as night_plans.host_venue_id has none: a venue turned off doesn't take crawls with it.
  host_venue_id uuid null,
  -- An IANA name ('America/New_York'): the times on the page are the crawl's, not the reader's.
  time_zone     text not null,
  cancelled_at  timestamptz null,
  constraint crawl_details_access check (access in ('link', 'approval')),
  constraint crawl_details_cap check (spot_cap is null or spot_cap between 2 and 60),
  constraint crawl_details_host check (
    (host_kind = 'person' and host_venue_id is null)
    -- A bar never sees who asks, so it can't approve: a bar's crawl is always a link crawl.
    or (host_kind = 'bar' and host_venue_id is not null and access = 'link')),
  constraint crawl_details_time_zone check (char_length(time_zone) between 1 and 64)
);

create table if not exists public.crawl_stops (
  plan_id            uuid not null references public.night_plans (id) on delete cascade,
  position           smallint not null,
  -- The venue's page, when the bar has one. Null for every other bar.
  venue_id           uuid null,
  name               text not null,
  area               text null,
  arrives_at         timestamptz not null,
  -- Always there: "no spot on the map" is a problem save_crawl refuses.
  lat                double precision not null,
  lng                double precision not null,
  -- The walk to the next stop. Null on the last one.
  walk_minutes_next  integer null,
  walk_meters_next   integer null,
  constraint crawl_stops_pkey primary key (plan_id, position),
  constraint crawl_stops_position check (position between 1 and 8),
  constraint crawl_stops_name check (char_length(btrim(name)) between 1 and 120),
  constraint crawl_stops_area check (area is null or char_length(area) <= 120),
  constraint crawl_stops_spot check (lat between -90 and 90 and lng between -180 and 180),
  constraint crawl_stops_walk check (
    (walk_minutes_next is null and walk_meters_next is null)
    or (walk_minutes_next between 1 and 600 and walk_meters_next between 0 and 100000))
);

comment on table public.crawl_details is
  'A bar crawl: the night_plans row with this id is one. Deleted with the plan, 2 days after it starts.';
comment on table public.crawl_stops is
  'A crawl''s route, in the order the host chose. Always bars with a spot on the map, never a home.';

-- Nobody reads or writes these but the functions below.
alter table public.crawl_details enable row level security;
alter table public.crawl_stops enable row level security;
revoke all on table public.crawl_details, public.crawl_stops from public, anon, authenticated;


-- 2. lore_private.crawl_stops_shown ---------------------------------------------------------------
-- The route as every reader gets it. The walk to the next stop rides on the stop it leaves from.
create or replace function lore_private.crawl_stops_shown(p_plan uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'position', s.position, 'name', s.name, 'area', s.area, 'venue_id', s.venue_id,
           'arrives_at', s.arrives_at, 'lat', s.lat, 'lng', s.lng,
           'walk_minutes_next', s.walk_minutes_next, 'walk_meters_next', s.walk_meters_next))
         order by s.position), '[]'::jsonb)
  from public.crawl_stops s
  where s.plan_id = p_plan;
$$;

revoke all on function lore_private.crawl_stops_shown(uuid) from public, anon, authenticated;


-- 3. public.crawl_page -----------------------------------------------------------------------------
-- By its token (the link), or by its id for whoever set it up (0002 adds: and people on it). Null for
-- anything the caller can't open: a wrong code, a crawl that's gone, a block either way.
--
-- The twin of CrawlVisibility.snapshot(of:in:for:now:), as far as Part 1 goes:
--   signed out            the route, the host line, the cap. The host by first name. No code.
--   signed in             the same, with the host's name and photo (a person's crawl only).
--   whoever set it up     also the link's code, and "mine".
--   a bar's crawl         the host line is the bar. The person who set it up is named to nobody,
--                         themselves included: "mine" is the only sign.
--   called off            it still opens, and says so, until the plan is deleted.
-- "people" is empty and "full" is false here: nobody can be on a crawl until 0002.
create or replace function public.crawl_page(p_token text default null, p_plan uuid default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_plan    public.night_plans;
  v_details public.crawl_details;
  v_mine    boolean;
  v_host    jsonb;
begin
  if p_token is not null then
    if p_token !~ '^[0-9a-f]{32}$' then return null; end if;
    select * into v_plan from public.night_plans p where p.share_token = p_token and p.expires_at > now();
  elsif p_plan is not null and v_uid is not null then
    select * into v_plan from public.night_plans p
    where p.id = p_plan and p.expires_at > now() and p.user_id = v_uid;
  else
    return null;
  end if;
  if v_plan.id is null then return null; end if;

  select * into v_details from public.crawl_details d where d.plan_id = v_plan.id;
  -- A plan that isn't a crawl has its own page (plan_invite).
  if v_details.plan_id is null then return null; end if;

  v_mine := coalesce(v_plan.user_id = v_uid, false);
  if v_uid is not null and not v_mine and lore_private.block_between(v_plan.user_id, v_uid) then
    return null;
  end if;

  if v_details.host_kind = 'bar' then
    select jsonb_build_object('kind', 'bar', 'venue_id', v.id, 'name', v.name) into v_host
    from public.venues v where v.id = v_details.host_venue_id and v.is_active;
    -- The bar's page was turned off: the crawl keeps its route, and says no more about who hosts.
    v_host := coalesce(v_host, jsonb_build_object('kind', 'bar'));
  else
    select case when v_uid is null
                then jsonb_build_object('kind', 'person', 'name', split_part(btrim(u.display_name), ' ', 1))
                else jsonb_build_object('kind', 'person', 'id', u.id, 'username', u.username,
                                        'name', u.display_name, 'avatar_url', u.avatar_url) end
      into v_host
    from public.users u where u.id = v_plan.user_id;
  end if;

  return jsonb_build_object(
    'id', v_plan.id,
    'token', case when v_mine then v_plan.share_token end,
    'name', v_plan.title,
    'starts_at', v_plan.starts_at,
    'time_zone', v_details.time_zone,
    'expires_at', v_plan.expires_at,
    'look', v_plan.look,
    'host', v_host,
    'stops', lore_private.crawl_stops_shown(v_plan.id),
    'access', v_details.access,
    'spot_cap', v_details.spot_cap,
    'asks_21', v_details.asks_21,
    'cancelled_at', v_details.cancelled_at,
    'mine', v_mine,
    -- Joining closes 12 hours after the start (CrawlRules.openFor), or when it's called off.
    'open', v_details.cancelled_at is null and now() < v_plan.starts_at + interval '12 hours',
    'full', false,
    'people', '[]'::jsonb);
end $$;

revoke all on function public.crawl_page(text, uuid) from public;
grant execute on function public.crawl_page(text, uuid) to anon, authenticated;


-- 4. public.save_crawl -----------------------------------------------------------------------------
-- Make a crawl (p_plan null) or change one of yours. Returns {"id", "token"}, or {"problems": [...]}
-- with the same names CrawlDraftProblem has, and then nothing was written. Null when p_plan isn't a
-- crawl of the caller's that can still change (gone, called off, or more than 12 hours past its start).
--
-- p_stops, in route order: [{"name", "area", "lat", "lng", "at", "venue_id", "walk_min", "walk_m"}].
-- "walk_min" and "walk_m" are the walk to the next stop, as the phone's map gave it; the last stop
-- has none. The server doesn't redo the map's work: it checks each walk is there and that the time
-- at the next stop leaves room for it.
--
-- The night_plans row keeps the stops' names too, so the plan's own readers (Your plans on 1.0 and
-- 1.1, for its owner) show a crawl as a plan with its stops. link_joins stays false.
create or replace function public.save_crawl(
  p_plan      uuid,
  p_name      text,
  p_starts_at timestamptz,
  p_time_zone text,
  p_stops     jsonb,
  p_look      text default 'midnight',
  p_access    text default 'link',
  p_spot_cap  integer default null,
  p_asks_21   boolean default true)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid      uuid := auth.uid();
  v_plan     public.night_plans;
  v_details  public.crawl_details;
  v_count    integer;
  v_problems jsonb := '[]'::jsonb;
  v_names    jsonb;
begin
  if v_uid is null then return null; end if;
  if p_name is null or char_length(btrim(p_name)) not between 1 and 80
     or p_starts_at is null or p_starts_at > now() + interval '60 days'
     or p_look is null or p_look not in ('midnight', 'dusk', 'dawn', 'ember')
     or p_access is null or p_access not in ('link', 'approval')
     or p_time_zone is null
     or not exists (select 1 from pg_catalog.pg_timezone_names z where z.name = p_time_zone)
     or p_stops is null or jsonb_typeof(p_stops) <> 'array' then
    raise exception 'save_crawl: bad arguments' using errcode = '22023';
  end if;

  if p_plan is not null then
    select * into v_plan from public.night_plans p
    where p.id = p_plan and p.user_id = v_uid and p.expires_at > now() for update;
    if v_plan.id is null then return null; end if;
    select * into v_details from public.crawl_details d where d.plan_id = p_plan;
    if v_details.plan_id is null or v_details.cancelled_at is not null
       or now() >= v_plan.starts_at + interval '12 hours' then
      return null;
    end if;
  end if;

  -- The problems, as CrawlDraft.problems() names them.
  v_count := jsonb_array_length(p_stops);
  if v_count < 3 then v_problems := v_problems || '["tooFewStops"]'::jsonb; end if;
  if v_count > 8 then v_problems := v_problems || '["tooManyStops"]'::jsonb; end if;
  if p_spot_cap is not null and p_spot_cap not between 2 and 60 then
    v_problems := v_problems || '["capOutOfRange"]'::jsonb;
  end if;
  -- A bar's crawl stays a link crawl, and its bar stays on the route.
  if v_details.host_kind = 'bar' then
    if p_access <> 'link' then v_problems := v_problems || '["barHostNeedsLink"]'::jsonb; end if;
    if not exists (select 1 from jsonb_array_elements(p_stops) s(stop)
                   where s.stop ->> 'venue_id' = v_details.host_venue_id::text) then
      v_problems := v_problems || '["hostNotOnRoute"]'::jsonb;
    end if;
  end if;
  -- 0002 adds capBelowGoing: a cap under the number already going.

  if v_count between 1 and 8 then
    if exists (select 1 from jsonb_array_elements(p_stops) with ordinality s(stop, n)
               where jsonb_typeof(s.stop) <> 'object'
                  or char_length(btrim(coalesce(s.stop ->> 'name', ''))) not between 1 and 120
                  or coalesce((s.stop ->> 'home')::boolean, false)) then
      raise exception 'save_crawl: a stop needs a name, and is never a home' using errcode = '22023';
    end if;
    if exists (select 1 from jsonb_array_elements(p_stops) s(stop)
               where jsonb_typeof(s.stop -> 'lat') is distinct from 'number'
                  or jsonb_typeof(s.stop -> 'lng') is distinct from 'number') then
      v_problems := v_problems || '["noSpot"]'::jsonb;
    end if;
    -- The first stop is the start.
    if (p_stops -> 0 ->> 'at')::timestamptz is distinct from p_starts_at then
      v_problems := v_problems || '["outOfOrder"]'::jsonb;
    end if;
    -- Each stop after the first: later than the one before it, by at least the walk.
    if exists (select 1
               from jsonb_array_elements(p_stops) with ordinality a(stop, n)
               join jsonb_array_elements(p_stops) with ordinality b(stop, n) on b.n = a.n + 1
               where (b.stop ->> 'at')::timestamptz is null
                  or (b.stop ->> 'at')::timestamptz <= (a.stop ->> 'at')::timestamptz) then
      v_problems := v_problems || '["outOfOrder"]'::jsonb;
    elsif exists (select 1
                  from jsonb_array_elements(p_stops) with ordinality a(stop, n)
                  join jsonb_array_elements(p_stops) with ordinality b(stop, n) on b.n = a.n + 1
                  where (a.stop ->> 'walk_min')::integer is null
                     or (b.stop ->> 'at')::timestamptz
                        < (a.stop ->> 'at')::timestamptz + make_interval(mins => (a.stop ->> 'walk_min')::integer)) then
      v_problems := v_problems || '["notEnoughTimeToWalk"]'::jsonb;
    end if;
  end if;

  if jsonb_array_length(v_problems) > 0 then
    return jsonb_build_object('problems', v_problems);
  end if;

  select jsonb_agg(jsonb_build_object('name', btrim(s.stop ->> 'name')) order by s.n) into v_names
  from jsonb_array_elements(p_stops) with ordinality s(stop, n);

  if p_plan is null then
    -- The token and the expiry are made by the table and its triggers, as for every plan, and the
    -- 30 open plans limit is the plans' own trigger.
    insert into public.night_plans (user_id, title, starts_at, stops, look, link_joins)
    values (v_uid, btrim(p_name), p_starts_at, v_names, p_look, false)
    returning * into v_plan;
    insert into public.crawl_details (plan_id, access, spot_cap, asks_21, time_zone)
    values (v_plan.id, p_access, p_spot_cap, coalesce(p_asks_21, true), p_time_zone);
  else
    update public.night_plans p
    set title = btrim(p_name), starts_at = p_starts_at, stops = v_names, look = p_look
    where p.id = p_plan
    returning * into v_plan;
    update public.crawl_details d
    set access = p_access, spot_cap = p_spot_cap, asks_21 = coalesce(p_asks_21, true), time_zone = p_time_zone
    where d.plan_id = p_plan;
    delete from public.crawl_stops s where s.plan_id = p_plan;
    -- 0002 adds here: a raised cap moves people up from the waitlist (lore_private.crawl_move_up).
  end if;

  insert into public.crawl_stops (plan_id, position, venue_id, name, area, arrives_at, lat, lng,
                                  walk_minutes_next, walk_meters_next)
  select v_plan.id, s.n, nullif(s.stop ->> 'venue_id', '')::uuid, btrim(s.stop ->> 'name'),
         nullif(left(s.stop ->> 'area', 120), ''), (s.stop ->> 'at')::timestamptz,
         (s.stop ->> 'lat')::double precision, (s.stop ->> 'lng')::double precision,
         case when s.n < v_count then (s.stop ->> 'walk_min')::integer end,
         case when s.n < v_count then coalesce((s.stop ->> 'walk_m')::integer, 0) end
  from jsonb_array_elements(p_stops) with ordinality s(stop, n);

  return jsonb_build_object('id', v_plan.id, 'token', v_plan.share_token);
end $$;

revoke all on function public.save_crawl(uuid, text, timestamptz, text, jsonb, text, text, integer, boolean)
  from public, anon;
grant execute on function public.save_crawl(uuid, text, timestamptz, text, jsonb, text, text, integer, boolean)
  to authenticated;


-- 5. public.cancel_crawl ---------------------------------------------------------------------------
-- Call one of yours off. False when it isn't yours, isn't a crawl, or is gone. Twice is fine. The row
-- stays until the plan's own expiry, so the link says "called off" and doesn't just stop opening.
create or replace function public.cancel_crawl(p_plan uuid)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or p_plan is null then return false; end if;
  perform 1 from public.night_plans p
  where p.id = p_plan and p.user_id = v_uid and p.expires_at > now() for update;
  if not found then return false; end if;
  update public.crawl_details d
  set cancelled_at = coalesce(d.cancelled_at, now())
  where d.plan_id = p_plan;
  return found;
end $$;

revoke all on function public.cancel_crawl(uuid) from public, anon;
grant execute on function public.cancel_crawl(uuid) to authenticated;


-- 6. public.set_crawl_host -------------------------------------------------------------------------
-- "Hosted by Juniper Room": only Lore sets it (there are no venue logins), as set_plan_host. False
-- when there's no such crawl, it's called off, it asks for approval, the venue isn't active, or the
-- venue isn't a stop on the route. A null venue hands the crawl back to the person who set it up.
-- 0002 adds: false once anyone but that person is on it, since they said yes to a crawl that wasn't
-- a bar's.
create or replace function public.set_crawl_host(p_plan uuid, p_venue uuid default null)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_details public.crawl_details;
begin
  perform 1 from public.night_plans p where p.id = p_plan and p.expires_at > now() for update;
  if not found then return false; end if;
  select * into v_details from public.crawl_details d where d.plan_id = p_plan;
  if v_details.plan_id is null or v_details.cancelled_at is not null then return false; end if;

  if p_venue is null then
    update public.crawl_details d set host_kind = 'person', host_venue_id = null where d.plan_id = p_plan;
    return true;
  end if;
  if v_details.access <> 'link'
     or not exists (select 1 from public.venues v where v.id = p_venue and v.is_active)
     or not exists (select 1 from public.crawl_stops s where s.plan_id = p_plan and s.venue_id = p_venue) then
    return false;
  end if;
  update public.crawl_details d set host_kind = 'bar', host_venue_id = p_venue where d.plan_id = p_plan;
  return true;
end $$;

revoke all on function public.set_crawl_host(uuid, uuid) from public, anon, authenticated;
grant execute on function public.set_crawl_host(uuid, uuid) to service_role;


comment on function public.crawl_page(text, uuid) is
  'A bar crawl as the caller may see it. Signed out: its name, time, route, host line and cap, and no person''s full name. Null when it can''t be opened.';
comment on function public.save_crawl(uuid, text, timestamptz, text, jsonb, text, text, integer, boolean) is
  'Makes a bar crawl, or changes one of the caller''s. Returns its id and link code, or the problems that stopped it.';

-- Self-test (writes nothing; a failure undoes the whole file).
do $$
begin
  if has_function_privilege('anon', 'public.save_crawl(uuid, text, timestamptz, text, jsonb, text, text, integer, boolean)', 'EXECUTE')
     or has_function_privilege('anon', 'public.cancel_crawl(uuid)', 'EXECUTE')
     or has_function_privilege('anon', 'public.set_crawl_host(uuid, uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.set_crawl_host(uuid, uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'lore_private.crawl_stops_shown(uuid)', 'EXECUTE')
     or has_table_privilege('anon', 'public.crawl_details', 'SELECT')
     or has_table_privilege('authenticated', 'public.crawl_details', 'SELECT, INSERT, UPDATE, DELETE')
     or has_table_privilege('anon', 'public.crawl_stops', 'SELECT')
     or has_table_privilege('authenticated', 'public.crawl_stops', 'SELECT, INSERT, UPDATE, DELETE') then
    raise exception 'Self-test: a client role can do more than it should';
  end if;
  if not (select c.relrowsecurity from pg_catalog.pg_class c where c.oid = 'public.crawl_details'::regclass)
     or not (select c.relrowsecurity from pg_catalog.pg_class c where c.oid = 'public.crawl_stops'::regclass) then
    raise exception 'Self-test: a crawl table is readable without its function';
  end if;
  if public.crawl_page() is not null or public.crawl_page('not a code') is not null then
    raise exception 'Self-test: crawl_page answered without a crawl';
  end if;
end $$;

commit;


-- pgTAP outline (becomes supabase/tests/crawls.sql on the day this graduates) ---------------------------
--
--   Setup: three users (Noah, Sam, a stranger Kit), Sam blocked by nobody, an active venue "Juniper
--   Room" and an inactive one. Noah saves a three-stop crawl through save_crawl.
--
--   save_crawl
--     1. signed out: returns null, writes nothing.
--     2. three good stops: returns an id and a 32-hex token; night_plans has one row with
--        link_joins false and the three names; crawl_details has the defaults (link, no cap, asks_21);
--        crawl_stops has positions 1, 2, 3 and the last has no walk.
--     3. two stops -> {"problems": ["tooFewStops"]}; nine -> ["tooManyStops"]; nothing written.
--     4. a stop with no lat/lng -> ["noSpot"].
--     5. the third stop earlier than the second -> ["outOfOrder"].
--     6. ten minutes between two stops with a 12 minute walk -> ["notEnoughTimeToWalk"].
--     7. a cap of 1, and of 61 -> ["capOutOfRange"]; 2 and 60 are fine; null is fine.
--     8. a stop marked "home": raises 22023.
--     9. a start 61 days ahead, an unknown time zone, an unknown look: each raises 22023.
--    10. Sam changing Noah's crawl: null, and the crawl is as it was.
--    11. Noah changing it: same id, same token, the stops replaced, expires_at follows the new start.
--    12. changing a crawl called off, or 13 hours past its start: null.
--    13. the 31st open plan: the plans' own limit refuses it, and no crawl_details row is left behind.
--
--   crawl_page
--    14. no arguments, a malformed token, a token of a plan that isn't a crawl: null.
--    15. anon by token: name, starts_at, time_zone, stops in order with their walks, the cap; host is
--        {"kind": "person", "name": "Noah"} (first name only); no "token"; "mine" false; people [].
--    16. Sam by token: the host has Noah's id, username, full name and photo; still no "token".
--    17. Noah by token, and by id: "token" is there and "mine" is true.
--    18. Sam by id (not by token): null.
--    19. Kit blocks Noah, then Noah blocks Kit: null for Kit by token both ways. Anon still opens it.
--    20. after set_crawl_host: host is {"kind": "bar", "venue_id", "name": "Juniper Room"} for anon,
--        Sam and Noah alike, and the result holds Noah's id, username and name nowhere.
--    21. the venue turned off: host is {"kind": "bar"} and nothing else.
--    22. called off: still opens, "cancelled_at" set, "open" false.
--    23. past expires_at: null. After cleanup_expired_night_plans(): no crawl_details, no crawl_stops.
--    24. "open" is true until 12 hours after the start and false after.
--
--   cancel_crawl
--    25. Sam: false, nothing changes. Noah: true. Noah again: true, and cancelled_at didn't move.
--
--   set_crawl_host
--    26. authenticated and anon can't execute it.
--    27. a venue that isn't on the route, an inactive venue, an approval crawl: false.
--    28. a venue on the route: true; save_crawl to 'approval' after -> ["barHostNeedsLink"]; a route
--        without the bar -> ["hostNotOnRoute"].
--    29. a null venue: true, and the crawl is Noah's again.
--
--   Privileges
--    30. anon and authenticated have no privilege on either table; row level security is on.
--    31. every function here has search_path '' (proconfig) and is security definer.
--
--   With the can_join_plan change (its own migration):
--    32. join_plan and join_open_plan on a crawl's token: 'unavailable', and plan_joins has no row.
