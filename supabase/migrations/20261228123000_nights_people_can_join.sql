-- 20261228123000_nights_people_can_join.sql
--
-- Nights people can join (Lore 1.1): a plan made from scratch, a few days ahead, that anyone holding
-- its link can say yes to. Builds on 20261220120100_plan_joins.sql and
-- 20261222120000_plan_expiry_cleanup.sql. Until this is applied the app doesn't show it.
--
-- NOT APPLIED. Apply it by hand, after those two, and publish docs/privacy-policy.md first: it is what
-- says plans can now be kept longer than 3 days and who sees that you're in.
-- Test: supabase/tests/nights_people_can_join.sql.
--
-- Additive, and 1.0 and 1.0.1 go on as they are: they make plans with title, starts_at and stops, whose
-- link_joins stays false, so only friends the owner follows can join those, as those versions say.
--
-- What it does
--   1. night_plans gets a look (the sky), link_joins, a host (host_label, host_venue_id) and taken_off.
--      plan_joins gets shown. A link_joins plan may have no stops. A stop may carry more than its name: "at"
--      (its time), "area", "lat", "lng", "cat" and "home" (someone's place,
--      which never carries a spot); 1.0 and 1.0.1 read only the name.
--   2. A plan lives until 2 days after it starts, and at least 3 days, as before. One made on Monday
--      for Saturday used to be deleted on Thursday.
--   3. link_joins: whoever holds the link can say yes, up to 12 hours after it starts. Never the owner,
--      never across a block, never someone the owner took off. A join is still never a tag: the owner
--      confirms who came when they log the night.
--   4. plan_invite: the invite. Signed out (the web page), it is only the title, the time, the stops'
--      names and times, the look, the host, the owner's first name and how many stars to draw (12 at
--      most), and only for a link_joins plan. Signed in, it also says who's in, by name and photo, to
--      people who can open the plan, and only people who said yes on the invite, which says so (shown).
--      On a plan made by 1.0 or 1.0.1, still only its owner.
--   5. join_open_plan: "I'm in".
--   6. Hosted by a place: a label only the service role can set, with set_plan_host, before anyone is
--      in. On a hosted plan nobody reads who's in, the plan's owner included; someone going sees only
--      friends (each follows the other). plan_host_total gives the total from 10 people on, to the
--      service role only. host_venue_id has no foreign key: another migration owns the venues.
--   7. A stop marked "home" never leaves the server with an area or a spot, whatever was saved with it:
--      plan_invite, plan_by_token and my_joined_plans pass on its name and time (lore_private.plan_stops_shown).
--   8. A block takes each of the two off the other's plans, blocks made before this included. Undoing
--      the block doesn't put them back; someone the owner blocked counts as taken off.
--      Plans by someone else stay as they are; plan_invite already hides the two from each other there.
--
-- Limits: 300 people on a plan, 60 open plans joined per person, a start at most 60 days ahead, 12
-- stops (the app offers 6), 30 open plans per person as before.
--
-- Safe to run again.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regclass('public.plan_joins') is null
     or to_regprocedure('lore_private.cleanup_expired_night_plans()') is null then
    raise exception 'Apply 20261220120100_plan_joins.sql and 20261222120000_plan_expiry_cleanup.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. Columns -------------------------------------------------------------------------------------
alter table public.night_plans
  add column if not exists look          text not null default 'midnight',
  add column if not exists link_joins    boolean not null default false,
  add column if not exists host_label    text null,
  add column if not exists host_venue_id uuid null,
  add column if not exists taken_off     uuid[] not null default '{}';

alter table public.plan_joins
  add column if not exists shown boolean not null default false;

alter table public.night_plans drop constraint if exists night_plans_look;
alter table public.night_plans add constraint night_plans_look
  check (look in ('midnight', 'dusk', 'dawn', 'ember'));
alter table public.night_plans drop constraint if exists night_plans_host;
alter table public.night_plans add constraint night_plans_host
  check (host_label is null or (link_joins and char_length(btrim(host_label)) between 1 and 60));
-- 0-12 stops on a plan open to its link; the others keep their 1-12.
alter table public.night_plans drop constraint if exists night_plans_stops_shape;
alter table public.night_plans add constraint night_plans_stops_shape
  check (case when jsonb_typeof(stops) = 'array' then jsonb_array_length(stops) between (case when link_joins then 0 else 1 end) and 12
              else false end);

comment on column public.night_plans.link_joins is
  'Whoever holds the link can join. False on plans made by 1.0 and 1.0.1: only people the owner follows.';
comment on column public.night_plans.taken_off is
  'Who the owner took off, so the link does not let them back on. Deleted with the plan.';
comment on column public.plan_joins.shown is
  'They said yes on the invite, which says who can see it. Without it only the owner sees the join.';

-- The owner picks the look, and makes a plan open to its link. The host stays out of reach.
grant insert (look, link_joins), update (look) on table public.night_plans to authenticated;


-- 2. How long a plan lives -------------------------------------------------------------------------
create or replace function lore_private.night_plans_set_expiry()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if new.starts_at > new.created_at + interval '60 days' then
    raise exception 'A plan can start up to 60 days ahead.' using errcode = '23514';
  end if;
  new.expires_at := greatest(new.created_at + interval '3 days', new.starts_at + interval '2 days');
  return new;
end $$;

revoke all on function lore_private.night_plans_set_expiry() from public, anon, authenticated;

drop trigger if exists night_plans_expiry_from_start on public.night_plans;
drop trigger if exists night_plans_expiry_from_new_start on public.night_plans;
-- Only a start more than a day ahead needs it: every other plan keeps the 3 days it has now.
create trigger night_plans_expiry_from_start
  before insert on public.night_plans
  for each row when (new.starts_at > new.created_at + interval '1 day')
  execute function lore_private.night_plans_set_expiry();
create trigger night_plans_expiry_from_new_start
  before update of starts_at on public.night_plans
  for each row when (new.starts_at is distinct from old.starts_at)
  execute function lore_private.night_plans_set_expiry();


-- 3. Who may join ------------------------------------------------------------------------------------
create or replace function lore_private.can_join_plan(p_plan public.night_plans, p_joiner uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_joiner is not null
     and p_plan.user_id <> p_joiner
     and p_plan.expires_at > now()
     and case when p_plan.link_joins
              then not (p_joiner = any (p_plan.taken_off))
                   and (p_plan.starts_at is null or now() < p_plan.starts_at + interval '12 hours')
              else exists (select 1 from public.follows f
                           where f.follower_id = p_plan.user_id and f.following_id = p_joiner)
         end
     and not exists (select 1 from public.blocks b
                     where (b.blocker_id = p_plan.user_id and b.blocked_id = p_joiner)
                        or (b.blocker_id = p_joiner and b.blocked_id = p_plan.user_id));
$$;

revoke all on function lore_private.can_join_plan(public.night_plans, uuid) from public, anon, authenticated;

-- The limits, whichever function joins.
create or replace function lore_private.plan_joins_enforce_limit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext('lore_private.plan_joins_enforce_limit'),
                                           pg_catalog.hashtext(new.plan_id::text));
  if (select count(*) from public.plan_joins j where j.plan_id = new.plan_id) >= 300
     or (select count(*) from public.plan_joins j join public.night_plans p on p.id = j.plan_id
         where j.user_id = new.user_id and p.expires_at > now()) >= 60 then
    raise exception 'This plan is full.' using errcode = '23514';
  end if;
  return new;
end $$;

revoke all on function lore_private.plan_joins_enforce_limit() from public, anon, authenticated;

drop trigger if exists plan_joins_limit on public.plan_joins;
create trigger plan_joins_limit
  before insert on public.plan_joins
  for each row execute function lore_private.plan_joins_enforce_limit();

-- Someone the owner took off stays off. Leaving on your own is not that.
create or replace function lore_private.plan_joins_remember_taken_off()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.night_plans p
  set taken_off = pg_catalog.array_append(p.taken_off, old.user_id)
  where p.id = old.plan_id and p.link_joins and p.user_id = auth.uid() and old.user_id <> p.user_id
    and not (old.user_id = any (p.taken_off));
  return null;
end $$;

revoke all on function lore_private.plan_joins_remember_taken_off() from public, anon, authenticated;

drop trigger if exists plan_joins_taken_off on public.plan_joins;
create trigger plan_joins_taken_off
  after delete on public.plan_joins
  for each row execute function lore_private.plan_joins_remember_taken_off();


-- What the functions below pass on of a plan's stops: someone's place without its area or spot.
create or replace function lore_private.plan_stops_shown(p_stops jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select coalesce(jsonb_agg(case when jsonb_typeof(s.stop) = 'object'
                                      and coalesce(s.stop -> 'home', 'false'::jsonb) not in ('false'::jsonb, 'null'::jsonb)
                                 then s.stop - array['area', 'lat', 'lng'] else s.stop end order by s.n), '[]'::jsonb)
  from jsonb_array_elements(case when jsonb_typeof(p_stops) = 'array' then p_stops else '[]'::jsonb end)
    with ordinality as s(stop, n);
$$;

revoke all on function lore_private.plan_stops_shown(jsonb) from public, anon, authenticated;

-- As in 20261220120100_plan_joins.sql and 20261222120000_plan_expiry_cleanup.sql, but for the stops.
create or replace function public.plan_by_token(p_token text)
returns table (plan_id uuid, title text, starts_at timestamptz, stops jsonb, owner_name text, joined boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select p.id, p.title, p.starts_at, lore_private.plan_stops_shown(p.stops), u.display_name,
         exists (select 1 from public.plan_joins j where j.plan_id = p.id and j.user_id = auth.uid())
  from public.night_plans p
  join public.users u on u.id = p.user_id
  where p_token ~ '^[0-9a-f]{32}$'
    and p.share_token = p_token
    and (p.user_id = auth.uid() or lore_private.can_join_plan(p, auth.uid()));
$$;

revoke all on function public.plan_by_token(text) from public, anon;
grant execute on function public.plan_by_token(text) to authenticated;

CREATE OR REPLACE FUNCTION public.my_joined_plans()
 RETURNS TABLE(plan_id uuid, title text, starts_at timestamp with time zone, expires_at timestamp with time zone, stops jsonb, owner_name text, joined_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    return;
  end if;
  perform lore_private.cleanup_expired_night_plans();
  return query
    select p.id,
           case when b.blocked then 'A plan' else p.title end,
           case when b.blocked then null else p.starts_at end,
           p.expires_at,
           case when b.blocked then '[]'::jsonb else lore_private.plan_stops_shown(p.stops) end,
           case when b.blocked then null else u.display_name::text end,
           j.joined_at
    from public.plan_joins j
    join public.night_plans p on p.id = j.plan_id
    join public.users u on u.id = p.user_id
    cross join lateral (select lore_private.block_between(p.user_id, v_uid) as blocked) b
    where j.user_id = v_uid
      and p.expires_at > now()
    order by p.starts_at nulls last, p.created_at, p.id;
end $function$;

-- A block ends each one's place on the other's plans, as it ends follows between them.
create or replace function lore_private.blocks_remove_plan_joins()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.plan_joins j
  using public.night_plans p
  where p.id = j.plan_id
    and ((p.user_id = new.blocker_id and j.user_id = new.blocked_id)
      or (p.user_id = new.blocked_id and j.user_id = new.blocker_id));
  return null;
end $$;

revoke all on function lore_private.blocks_remove_plan_joins() from public, anon, authenticated;

drop trigger if exists blocks_remove_plan_joins on public.blocks;
create trigger blocks_remove_plan_joins
  after insert on public.blocks
  for each row execute function lore_private.blocks_remove_plan_joins();

delete from public.plan_joins j
using public.night_plans p
where p.id = j.plan_id and lore_private.block_between(p.user_id, j.user_id);


-- 4. public.plan_invite ------------------------------------------------------------------------------
-- By its token (the link), or by its id for its owner and people on it (Your plans). Null for anything
-- the caller can't open: a wrong token, an ended plan, a block, someone taken off. Asked with neither,
-- it answers null, which is how the app finds out this is live.
create or replace function public.plan_invite(p_token text default null, p_plan uuid default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_plan   public.night_plans;
  v_mine   boolean;
  v_in     boolean;
  v_can    boolean;
  v_owner  text;
  v_total  integer;
  v_stops  jsonb;
  v_people jsonb := '[]'::jsonb;
begin
  if p_token is not null then
    if p_token !~ '^[0-9a-f]{32}$' then return null; end if;
    select * into v_plan from public.night_plans p where p.share_token = p_token and p.expires_at > now();
  elsif p_plan is not null and v_uid is not null then
    select * into v_plan from public.night_plans p
    where p.id = p_plan and p.expires_at > now()
      and (p.user_id = v_uid
           or exists (select 1 from public.plan_joins j where j.plan_id = p.id and j.user_id = v_uid));
  else
    return null;
  end if;
  if v_plan.id is null then return null; end if;

  v_mine := coalesce(v_plan.user_id = v_uid, false);
  v_in := v_uid is not null and exists (select 1 from public.plan_joins j
                                        where j.plan_id = v_plan.id and j.user_id = v_uid);
  v_can := lore_private.can_join_plan(v_plan, v_uid);
  if v_uid is null then
    if not v_plan.link_joins then return null; end if;
  elsif not v_mine then
    if lore_private.block_between(v_plan.user_id, v_uid) or v_uid = any (v_plan.taken_off)
       or not (v_in or v_can or v_plan.link_joins) then
      return null;
    end if;
  end if;

  select u.display_name into v_owner from public.users u where u.id = v_plan.user_id;
  select count(*) into v_total from public.plan_joins j where j.plan_id = v_plan.id;
  -- A place holds the link too: under 10 people, a hosted plan's stars would tell it the total.
  if v_plan.host_label is not null and v_total < 10 then v_total := 0; end if;
  -- A plan from 1.0 or 1.0.1: only its owner, and each person their own, ever sees a join.
  if not v_plan.link_joins and not v_mine then v_total := v_in::integer; end if;

  -- Signed out: the stops' names and times only.
  select coalesce(jsonb_agg(jsonb_strip_nulls(
           jsonb_build_object('name', left(s.stop ->> 'name', 120), 'at', left(s.stop ->> 'at', 40))
           || case when v_uid is null then '{}'::jsonb
                   else jsonb_build_object('area', s.stop -> 'area', 'lat', s.stop -> 'lat',
                                           'lng', s.stop -> 'lng', 'cat', s.stop -> 'cat',
                                           'home', s.stop -> 'home') end) order by s.n), '[]'::jsonb)
    into v_stops
  from jsonb_array_elements(lore_private.plan_stops_shown(v_plan.stops)) with ordinality as s(stop, n)
  where jsonb_typeof(s.stop) = 'object' and s.stop ->> 'name' is not null;

  if v_uid is not null and not (v_mine and v_plan.host_label is not null) then
    select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'username', x.username, 'display_name', x.display_name,
                                                 'avatar_url', x.avatar_url) order by x.joined_at, x.id), '[]'::jsonb)
      into v_people
    from (select u.id, u.username, u.display_name, u.avatar_url, j.joined_at
          from public.plan_joins j
          join public.users u on u.id = j.user_id
          where j.plan_id = v_plan.id
            and (u.id = v_uid
                 or (((j.shown and v_plan.link_joins) or v_mine)
                     and not lore_private.block_between(u.id, v_uid)
                     and (v_plan.host_label is null
                          or (exists (select 1 from public.follows f
                                      where f.follower_id = v_uid and f.following_id = u.id)
                              and exists (select 1 from public.follows f
                                          where f.follower_id = u.id and f.following_id = v_uid)))))
          order by j.joined_at, u.id
          limit 300) x;
  end if;

  return jsonb_build_object(
    'id', v_plan.id,
    'token', case when v_mine then v_plan.share_token end,
    'title', v_plan.title,
    'starts_at', v_plan.starts_at,
    'expires_at', v_plan.expires_at,
    'stops', v_stops,
    'look', v_plan.look,
    'host', v_plan.host_label,
    'owner', case when v_uid is null then split_part(btrim(v_owner), ' ', 1) else v_owner end,
    'link_joins', v_plan.link_joins,
    'mine', v_mine,
    'joined', v_in,
    'open', case when v_uid is null
                 then v_plan.starts_at is null or now() < v_plan.starts_at + interval '12 hours'
                 else v_can end,
    'stars', least(v_total, 12),
    'people', v_people);
end $$;

revoke all on function public.plan_invite(text, uuid) from public;
grant execute on function public.plan_invite(text, uuid) to anon, authenticated;


-- 5. public.join_open_plan: "I'm in" -------------------------------------------------------------------
-- Returns 'joined', 'full' or 'unavailable'. Saying it twice is fine. Also for a plan made by 1.0 or
-- 1.0.1, under that plan's own rule. "Can't make it" is leaving: the existing delete on plan_joins.
create or replace function public.join_open_plan(p_token text)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid  uuid := auth.uid();
  v_plan public.night_plans;
begin
  if v_uid is null or p_token is null or p_token !~ '^[0-9a-f]{32}$' then
    return 'unavailable';
  end if;
  perform lore_private.cleanup_expired_night_plans();
  select * into v_plan from public.night_plans p where p.share_token = p_token;
  if not found or not lore_private.can_join_plan(v_plan, v_uid) then
    return 'unavailable';
  end if;
  -- Joined by 1.0.1 before: they've now seen who can see it.
  update public.plan_joins j set shown = true where j.plan_id = v_plan.id and j.user_id = v_uid;
  if not found then
    insert into public.plan_joins (plan_id, user_id, shown) values (v_plan.id, v_uid, true)
      on conflict (plan_id, user_id) do nothing;
  end if;
  return 'joined';
exception
  when foreign_key_violation then return 'unavailable';
  when check_violation then return 'full';
end $$;

revoke all on function public.join_open_plan(text) from public, anon;
grant execute on function public.join_open_plan(text) to authenticated;


-- 6. Hosted by a place ---------------------------------------------------------------------------------
-- Restrictive, so it narrows the policies from plan_joins.sql: on a hosted plan the owner reads no
-- joins. (A caller can only see night_plans rows of their own.)
drop policy if exists plan_joins_hosted_stay_private on public.plan_joins;
create policy plan_joins_hosted_stay_private on public.plan_joins
  as restrictive for select to authenticated using (
    user_id = (select auth.uid())
    or not exists (select 1 from public.night_plans p where p.id = plan_id and p.host_label is not null)
  );

-- "Hosted by Juniper Room". False when there's no such plan, it isn't open to its link, or someone is
-- in already: they said yes to a plan that wasn't hosted (or one that was). A null label takes it off.
create or replace function public.set_plan_host(p_plan uuid, p_label text, p_venue uuid default null)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  perform 1 from public.night_plans p where p.id = p_plan and p.link_joins for update;
  if not found or exists (select 1 from public.plan_joins j where j.plan_id = p_plan) then
    return false;
  end if;
  update public.night_plans p
  set host_label = nullif(btrim(p_label), ''),
      host_venue_id = case when nullif(btrim(p_label), '') is not null then p_venue end
  where p.id = p_plan;
  return true;
end $$;

revoke all on function public.set_plan_host(uuid, text, uuid) from public, anon, authenticated;
grant execute on function public.set_plan_host(uuid, text, uuid) to service_role;

-- How many are in on a hosted plan. Null under 10, or when it isn't hosted. Read-only, never a name.
create or replace function public.plan_host_total(p_plan uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select case when count(j.user_id) >= 10 then count(j.user_id)::integer end
  from public.night_plans p
  left join public.plan_joins j on j.plan_id = p.id
  where p.id = p_plan and p.host_label is not null;
$$;

revoke all on function public.plan_host_total(uuid) from public, anon, authenticated;
grant execute on function public.plan_host_total(uuid) to service_role;

comment on function lore_private.cleanup_expired_night_plans() is
  'Deletes every night plan past its expires_at (3 days after it was made, or 2 days after it starts, whichever is later), with its joins, and returns how many plans.';

-- Self-test (writes nothing; a failure undoes the whole file).
do $$
begin
  if has_function_privilege('authenticated', 'public.set_plan_host(uuid, text, uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.plan_host_total(uuid)', 'EXECUTE')
     or has_function_privilege('anon', 'public.plan_host_total(uuid)', 'EXECUTE')
     or has_function_privilege('anon', 'public.join_open_plan(text)', 'EXECUTE')
     or has_column_privilege('authenticated', 'public.night_plans', 'host_label', 'INSERT, UPDATE')
     or has_column_privilege('authenticated', 'public.night_plans', 'taken_off', 'INSERT, UPDATE')
     or has_column_privilege('authenticated', 'public.night_plans', 'link_joins', 'UPDATE') then
    raise exception 'Self-test: a client role can do more than it should';
  end if;
end $$;

commit;
