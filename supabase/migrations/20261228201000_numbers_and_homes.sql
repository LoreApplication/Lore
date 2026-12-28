-- 20261228201000_numbers_and_homes.sql
--
-- Phone numbers and homes, for the update after 1.0.1.
--
-- NOT APPLIED. Apply it by hand, as postgres, after 20261228200000_invite_private_accounts.sql and
-- before the next app update; publish docs/privacy-policy.md with it. No function changes its name,
-- arguments, grants or answer's shape, so 1.0 and 1.0.1 go on working. Safe to run again.
--
--   1. clip_night: a stop is someone's place by the same test public_night uses (place_kind, or the
--      subtype "Someone's place" on one an old build saved as a venue): no name, spot or area.
--   2. users.findable_by_number, "People with my number can find me": on by default; off leaves the
--      account out of match_contacts and match_contact_hashes. Each person changes only their own.
--   3. Contact matching: 6,000 numbers a day (was 10,000) and 20,000 in any 7 days (new). An address
--      book of 3,000 numbers can be checked twice in a day. 1.0 and 1.0.1 send a US number up to three
--      times when the Feed checks, and check at every launch, so the limits leave them room; once they
--      are gone, lower both rows in algo_params ('match_contacts_daily_cap', '..._weekly_cap'). Past a
--      limit the answer is empty, as before, never an error. Still only a count per day is kept, now
--      for 7 days instead of 1; never a number.
--   4. Sign-up with a number another account has: the account is made, without the number. Adding it
--      later in Edit profile answers "taken" (set_my_phone), under its limit of 5 tries a day. Accounts
--      that share a number already are left as they are.
--   5. min_outings goes through lore_private.explore_floor like the other minimums (popular_spots,
--      heat_cells, deepvision_crowd): a value under 2 counts as 2. At today's value of 2 nothing changes.
--   6. An invite for someone not on Lore that nobody claimed is deleted 30 days after it ran out (it
--      lasts 30 days), by the hourly night-plans-cleanup job. The name typed on the night stays.
--      invite_activation_stats stops counting those invites as sent.
--
-- Undo: 1, 3 and 5 by running each function's previous definition again (20261220150001_app_clip.sql,
-- 20261217233000 and 20261220050100, 20261214045056 and 20261219140000) and setting the daily cap
-- back to 10000; 4 with: drop trigger users_phone_taken on public.users; 6 by scheduling the job as in
-- 20261222120000_plan_expiry_cleanup.sql. Keep the column in 2: a build may be reading it.
--
-- Test: supabase/tests/numbers_and_homes.sql.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regprocedure('public.clip_night(uuid, text, text)') is null
     or to_regprocedure('public.match_contacts(text[])') is null
     or to_regprocedure('public.match_contact_hashes(text[])') is null
     or to_regprocedure('public.popular_spots(double precision, double precision, integer, text)') is null
     or to_regprocedure('public.heat_cells(double precision, double precision, text, double precision, integer)') is null
     or to_regprocedure('lore_private.deepvision_crowd(uuid, double precision, double precision)') is null
     or to_regprocedure('lore_private.explore_floor(text, numeric)') is null
     or to_regclass('lore_private.match_contacts_usage') is null
     or to_regclass('lore_private.user_phone_hashes') is null
     or to_regclass('public.pending_night_tags') is null
     or to_regprocedure('lore_private.cleanup_expired_night_plans()') is null then
    raise exception 'Apply every earlier migration first (all but the ones marked for a later update). Nothing was changed.';
  end if;
  -- The column grant below is only safe while a person can update no row but their own.
  if not (select c.relrowsecurity from pg_class c where c.oid = 'public.users'::regclass)
     or exists (select 1 from pg_policies p
                where p.schemaname = 'public' and p.tablename = 'users' and p.cmd in ('UPDATE', 'ALL')
                  and p.permissive = 'PERMISSIVE' and p.policyname <> 'users_update_own') then
    raise exception 'public.users can be updated by more than users_update_own. Nothing was changed.';
  end if;
end $$;


-- 1. clip_night: someone's place ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.clip_night(p_night uuid, p_share text DEFAULT NULL::text, p_claim text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_share text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_share, '')));
  v_claim text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_claim, '')));
  v_night uuid := p_night;
  v_tag public.pending_night_tags%rowtype;
  v_has_tag boolean := false;
  v_share_ok boolean := false;
  v_claim_tag uuid := null;
  v_owner uuid;
  v_title text;
  v_date text;
  v_visibility text;
  v_cover_id uuid;
  v_username text;
  v_display text;
  v_cover text;
begin
  -- A personal link: its pending tag, for this night (or the night it names), not expired. A
  -- claimed tag still opens the night (to ask from, or for its claimer), but has nothing to claim.
  if v_claim ~ '^[0-9a-f]{32}$' then
    select p.* into v_tag from public.pending_night_tags p where p.token = v_claim;
    if found and (v_night is null or v_tag.night_id = v_night) and v_tag.expires_at > pg_catalog.now()
       and (v_uid is null or not lore_private.block_between(v_tag.inviter_id, v_uid)) then
      v_night := v_tag.night_id;
      v_has_tag := true;
      if v_tag.claimed_at is null then
        v_claim_tag := v_tag.id;
      end if;
    end if;
  end if;

  -- The owner's share (#357). Without its table, a share token opens nothing.
  if v_night is not null and v_share ~ '^[0-9a-f]{32}$' and to_regclass('public.night_share_links') is not null then
    select exists (select 1 from public.night_share_links l
                   where l.token = v_share and l.night_id = v_night and l.expires_at > pg_catalog.now())
    into v_share_ok;
  end if;

  if not (v_has_tag or v_share_ok) then
    return null;
  end if;

  select n.user_id, n.title, n.date, n.visibility, n.cover_photo_id, u.username, u.display_name
  into v_owner, v_title, v_date, v_visibility, v_cover_id, v_username, v_display
  from public.nights n
  join public.users u on u.id = n.user_id
  where n.id = v_night;

  if not found or v_visibility is distinct from 'public' then
    return null;
  end if;
  if v_uid is not null and lore_private.block_between(v_owner, v_uid) then
    return null;
  end if;

  -- Lore's own titles start with the owner's username ("maya_b's Friday night").
  if v_username is not null and v_username <> ''
     and pg_catalog.lower(pg_catalog.left(v_title, pg_catalog.length(v_username) + 3))
         in (pg_catalog.lower(v_username) || '''s ', pg_catalog.lower(v_username) || '’s ') then
    v_title := pg_catalog.substr(v_title, pg_catalog.length(v_username) + 4);
  end if;

  -- The cover the owner picked, if it's their own photo, else their first of the night. Never one
  -- a friend added: they shared it with the night, not with anyone holding a link.
  select p.url into v_cover from public.night_photos p
  where p.id = v_cover_id and p.night_id = v_night and p.user_id = v_owner;
  if v_cover is null then
    select p.url into v_cover from public.night_photos p
    where p.night_id = v_night and p.user_id = v_owner
    order by p.created_at, p.id
    limit 1;
  end if;

  return pg_catalog.jsonb_build_object(
    'id', v_night,
    'title', pg_catalog.left(pg_catalog.btrim(v_title), 60),
    'date', pg_catalog.left(v_date, 10),
    'area', (select s.area from public.stops s
             where s.night_id = v_night and pg_catalog.btrim(coalesce(s.area, '')) <> ''
               and not (s.place_kind <> 'venue' or coalesce(s.subtype = 'Someone''s place', false))
             group by s.area
             order by pg_catalog.count(*) desc, pg_catalog.min(s.sort_order)
             limit 1),
    'owner_name', coalesce(nullif(pg_catalog.split_part(pg_catalog.btrim(coalesce(v_display, '')), ' ', 1), ''),
                           v_username),
    'stops', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
               'name', case when s.is_home then '' else pg_catalog.left(s.name, 60) end,
               'time_minutes', s.time_minutes,
               'place_kind', case when s.is_home then 'private' else 'venue' end,
               'latitude', case when s.is_home then null else s.latitude end,
               'longitude', case when s.is_home then null else s.longitude end)
             order by s.sort_order, s.time_minutes nulls last, s.id)
      from (select st.*, (st.place_kind <> 'venue' or coalesce(st.subtype = 'Someone''s place', false)) as is_home
            from public.stops st
            where st.night_id = v_night
            order by st.sort_order, st.time_minutes nulls last, st.id
            limit 12) s), '[]'::jsonb),
    'tagged_new', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
               'id', p.id,
               'name', pg_catalog.split_part(pg_catalog.btrim(p.display_name), ' ', 1))
             order by p.created_at, p.id)
      from (select pt.* from public.pending_night_tags pt
            where pt.night_id = v_night and pt.claimed_at is null and pt.expires_at > pg_catalog.now()
            -- The caller's own link first, so its name is always in the six.
            order by (pt.id = v_claim_tag) desc nulls last, pt.created_at, pt.id
            limit 6) p), '[]'::jsonb),
    'on_lore', coalesce((
      select pg_catalog.jsonb_agg(x.name order by x.first_at)
      from (select coalesce(nullif(pg_catalog.split_part(pg_catalog.btrim(coalesce(u.display_name, '')), ' ', 1), ''),
                            u.username) as name,
                   pg_catalog.min(t.created_at) as first_at
            from public.night_tags t
            join public.users u on u.id = t.tagged_user_id
            where t.night_id = v_night and t.tagged_user_id <> v_owner
              and not coalesce(u.is_private, true)
              and (v_uid is null or (t.tagged_user_id <> v_uid
                                     and not lore_private.block_between(t.tagged_user_id, v_uid)))
            group by u.id, u.display_name, u.username
            order by pg_catalog.min(t.created_at)
            limit 8) x), '[]'::jsonb),
    'claim_tag_id', v_claim_tag,
    'can_ask', v_share_ok or v_has_tag,
    'cover_path', v_cover
  );
end
$function$;


-- 2. "People with my number can find me" ---------------------------------------------------------------
alter table public.users add column if not exists findable_by_number boolean not null default true;
comment on column public.users.findable_by_number is
  'People with my number can find me (Settings > Privacy). Off: match_contacts and match_contact_hashes leave this account out.';
grant select (findable_by_number), update (findable_by_number) on public.users to authenticated;


-- 3. Contact matching: a day's allowance and a week's -----------------------------------------------------
insert into public.algo_params (key, value, later_value, note) values
  ('match_contacts_daily_cap', 6000, 6000, ''), ('match_contacts_weekly_cap', 20000, 20000, '')
on conflict (key) do nothing;
-- Only from the old value: a number someone chose since stays.
update public.algo_params set value = 6000, later_value = 6000
where key = 'match_contacts_daily_cap' and value = 10000;
update public.algo_params set note = 'Contact numbers one account can check in a day (match_contacts and match_contact_hashes together)'
where key = 'match_contacts_daily_cap';
update public.algo_params set note = 'The same in any 7 days, today included'
where key = 'match_contacts_weekly_cap';

-- What this person may still check now. Locks today's row until the caller's transaction ends, so
-- calls at once can't all spend it. Rows older than the 7 days go.
create or replace function lore_private.match_numbers_left(p_user uuid)
returns integer
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_today integer;
  v_week  bigint;
begin
  insert into lore_private.match_contacts_usage (user_id, day, numbers)
  values (p_user, current_date, 0)
  on conflict (user_id, day) do nothing;
  select m.numbers into v_today
  from lore_private.match_contacts_usage m
  where m.user_id = p_user and m.day = current_date
  for update;
  delete from lore_private.match_contacts_usage m
  where m.user_id = p_user and m.day < current_date - 6;
  select coalesce(pg_catalog.sum(m.numbers), 0) into v_week
  from lore_private.match_contacts_usage m
  where m.user_id = p_user;
  return greatest(0, least(lore_private.param('match_contacts_daily_cap', 6000) - v_today,
                           lore_private.param('match_contacts_weekly_cap', 20000) - v_week))::integer;
end $$;

revoke all on function lore_private.match_numbers_left(uuid) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.match_contacts(phones text[])
 RETURNS TABLE(id uuid, username text, display_name text, avatar_url text, matched_phone text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
#variable_conflict use_column
declare
  v_uid     uuid := auth.uid();
  v_left    integer;
  v_numbers integer;
  v_wanted  text[];
begin
  if v_uid is null or match_contacts.phones is null then
    return;
  end if;

  v_wanted := array(
    select distinct w.p
    from unnest((match_contacts.phones)[1:300]) as w(p)
    where w.p is not null
      and length(regexp_replace(w.p, '[^0-9]', '', 'g')) >= 7);
  if cardinality(v_wanted) = 0 then
    return;
  end if;

  v_left := lore_private.match_numbers_left(v_uid);

  -- Each number (last 10 digits) and what it costs; numbers in a fixed order, kept while the
  -- running cost fits what is left of the allowance.
  with sent as (
    select w.p as sp, regexp_replace(w.p, '[^0-9]', '', 'g') as sd
    from unnest(v_wanted) as w(p)
  ), keyed as (
    select sp, sd, right(sd, 10) as num from sent
  ), cost as (
    select k.num,
           1 + greatest(count(distinct k.sd) filter (where k.sd <> k.num and k.sd <> '1' || k.num) - 1, 0)
             as c
    from keyed k
    group by k.num
  ), running as (
    select c2.num, sum(c2.c) over (order by c2.num rows between unbounded preceding and current row) as total
    from cost c2
  ), kept as (
    select r.num, r.total from running r where r.total <= v_left
  )
  select coalesce(array_agg(k.sp), '{}'::text[]),
         coalesce((select max(kp.total) from kept kp), 0)::integer
  into v_wanted, v_numbers
  from keyed k
  join kept on kept.num = k.num;

  if coalesce(cardinality(v_wanted), 0) = 0 then
    return;
  end if;
  update lore_private.match_contacts_usage m
  set numbers = m.numbers + v_numbers
  where m.user_id = v_uid and m.day = current_date;

  return query
    -- matched_phone is the caller's own input, never u.phone.
    select u.id, u.username::text, u.display_name::text, u.avatar_url::text,
           wanted.p::text
    from public.users u
    join unnest(v_wanted) as wanted(p) on u.phone = wanted.p
    where u.id <> v_uid
      and u.findable_by_number
      and not lore_private.block_between(v_uid, u.id)
    limit 300;
end $function$;

CREATE OR REPLACE FUNCTION public.match_contact_hashes(hashes text[])
 RETURNS TABLE(id uuid, username text, display_name text, avatar_url text, matched_hash text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
#variable_conflict use_column
declare
  v_uid    uuid := auth.uid();
  v_left   integer;
  v_wanted text[];
begin
  if v_uid is null or match_contact_hashes.hashes is null then
    return;
  end if;

  -- The first 300 strings, well-formed hashes only, each once, in a fixed order.
  v_wanted := array(
    select distinct lower(w.h)
    from unnest((match_contact_hashes.hashes)[1:300]) as w(h)
    where w.h is not null
      and lower(w.h) ~ '^[0-9a-f]{64}$'
    order by 1);
  if coalesce(cardinality(v_wanted), 0) = 0 then
    return;
  end if;

  v_left := lore_private.match_numbers_left(v_uid);

  v_wanted := v_wanted[1:v_left];
  if coalesce(cardinality(v_wanted), 0) = 0 then
    return;
  end if;

  update lore_private.match_contacts_usage m
  set numbers = m.numbers + cardinality(v_wanted)
  where m.user_id = v_uid and m.day = current_date;

  return query
    -- matched_hash is the caller's own input, never anything stored about u.
    select u.id, u.username::text, u.display_name::text, u.avatar_url::text, w.h::text
    from unnest(v_wanted) as w(h)
    join lore_private.user_phone_hashes p on p.phone_hash = w.h
    join public.users u on u.id = p.user_id
    where u.id <> v_uid
      and u.findable_by_number
      and not lore_private.block_between(v_uid, u.id)
    limit 300;
end $function$;


-- 4. One account per number, at sign-up -----------------------------------------------------------------
create or replace function lore_private.users_phone_taken()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_digits text := '+' || pg_catalog.regexp_replace(coalesce(new.phone, ''), '[^0-9]', '', 'g');
  -- A number from abroad typed without its "+" isn't E.164 yet, and is still that number.
  v_hash   text := coalesce(lore_private.phone_hash(new.phone), lore_private.phone_hash(v_digits));
begin
  -- set_my_phone's lock, so two people can't both be the first with a number.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('lore.set_my_phone:' || coalesce(v_hash, v_digits), 0));
  if exists (select 1 from lore_private.user_phone_hashes h where h.phone_hash = v_hash and h.user_id <> new.id)
     or exists (select 1 from public.users u
                where u.phone in (new.phone, v_digits, pg_catalog.substr(v_digits, 2)) and u.id <> new.id) then
    new.phone := null;
  end if;
  return new;
exception when others then
  -- The account matters more than its number.
  new.phone := null;
  return new;
end $$;

revoke all on function lore_private.users_phone_taken() from public, anon, authenticated;

drop trigger if exists users_phone_taken on public.users;
create trigger users_phone_taken
  before insert on public.users
  for each row when (new.phone is not null)
  execute function lore_private.users_phone_taken();


-- 5. min_outings: the same floor as the others -------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.popular_spots(p_lat double precision, p_lng double precision, p_limit integer DEFAULT 12, p_window text DEFAULT NULL::text)
 RETURNS TABLE(name text, area text, category text, latitude double precision, longitude double precision)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid     uuid := auth.uid();
  v_min     numeric := lore_private.explore_floor('popular_min_people', 3);
  v_outings numeric := lore_private.explore_floor('min_outings', 2);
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
end $function$;

CREATE OR REPLACE FUNCTION public.heat_cells(p_lat double precision, p_lng double precision, p_window text, p_radius_km double precision DEFAULT 10, p_limit integer DEFAULT 300)
 RETURNS TABLE(latitude double precision, longitude double precision, strength integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid     uuid := auth.uid();
  v_min     numeric := lore_private.explore_floor('heat_min_people', 3);
  v_outings numeric := lore_private.explore_floor('min_outings', 2);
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
end $function$;

CREATE OR REPLACE FUNCTION lore_private.deepvision_crowd(p_viewer uuid, p_lat double precision, p_lng double precision)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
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
    having count(distinct nb.outing) >= lore_private.explore_floor('min_outings', 2)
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
$function$;

update public.algo_params set note = 'Popular spots, heat: different outings per place or cell (a night and its Rank it too copies are one). Below 2 is treated as 2'
where key = 'min_outings';


-- 6. Invites nobody claimed ----------------------------------------------------------------------------------
create or replace function lore_private.cleanup_expired_pending_tags()
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_gone integer;
begin
  delete from public.pending_night_tags p
  where p.claimed_at is null and p.expires_at < pg_catalog.now() - interval '30 days';
  get diagnostics v_gone = row_count;
  return v_gone;
end $$;

revoke all on function lore_private.cleanup_expired_pending_tags() from public, anon, authenticated;


-- Self-test (a failure undoes the whole file) -------------------------------------------------------------------
do $$
begin
  if has_column_privilege('anon', 'public.users', 'findable_by_number', 'SELECT, UPDATE')
     or has_column_privilege('authenticated', 'public.users', 'phone', 'UPDATE')
     or has_column_privilege('authenticated', 'public.users', 'id', 'UPDATE')
     or has_function_privilege('authenticated', 'public.clip_night(uuid, text, text)', 'EXECUTE')
     or has_function_privilege('anon', 'public.match_contacts(text[])', 'EXECUTE')
     or has_function_privilege('anon', 'public.match_contact_hashes(text[])', 'EXECUTE') then
    raise exception 'Self-test: a client role can do more than it should';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;


-- The hourly job that already deletes ended plans. After the commit, so a pg_cron problem doesn't undo
-- the rest. The same name replaces the job.
do $$
begin
  if to_regclass('cron.job') is null then
    raise notice 'pg_cron is not enabled: expired invites are not deleted.';
    return;
  end if;
  execute 'select cron.schedule($1, $2, $3)'
    using 'night-plans-cleanup', '37 * * * *',
          'select lore_private.cleanup_expired_night_plans(); select lore_private.cleanup_expired_pending_tags()';
end $$;
