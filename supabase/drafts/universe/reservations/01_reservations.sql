-- DRAFT. Not a migration. Never apply. See docs/universe/reservations.md.
--
-- public.reservations: a table someone booked, which the people on its plan can see.
-- (Branch universe/reservations, behind LaunchFlags.reservationOnPlans, off in every build. Part 1.)
--
-- NEW DATA TYPE when it ships: reservation details (venue, time, party size, provider). Before this is
-- a migration, docs/privacy-policy.md and docs/app-store.md say so in the same PR (decision D6).
--
-- What it stores:
--   reservations   one row per reservation a person keeps on Lore's server: where, when, for how many,
--                  which site it was booked on, and the plan it is on. Written by its booker only. Read
--                  by its booker, and by the people on its plan.
--
-- What it never stores (decision D3): the confirmation number, the manage link and the name on the
-- booking. They stay in the Keychain on the booker's phone. There is no column for them here, and
-- LoreCore's ReservationStoreRules.asSeen drops them for anyone but the booker in every store.
--
-- The rules (LoreCore's ReservationRules and ReservationStoreRules mirror them):
--   - A party of 1 to 50, notes of at most 280 characters, a venue name of 1 to 120.
--   - Only the booker inserts, updates or deletes. The client can't choose the revision or the times
--     the row was made and changed: a trigger sets them.
--   - Every change to the time, the party size or the status bumps `revision`.
--   - A reservation goes on a plan only when its booker owns that plan (README.md, open questions).
--   - "On the plan" is the plan's owner and the people with a plan_joins row. A block already removes
--     the join (blocks_remove_plan_joins), so a blocked person stops seeing it with no code here.
--   - Never anon.
--
-- Follows 20261220120100_plan_joins.sql and 20261228123000_nights_people_can_join.sql, which it needs
-- (night_plans, plan_joins), and 20261228121000_venue_pages.sql (venues).
-- Only creates its own objects. Safe to run again, when it is one day run.

create schema if not exists lore_private;

create table if not exists public.reservations (
  id              uuid primary key default gen_random_uuid(),
  booked_by       uuid not null references public.users (id) on delete cascade,
  -- The plan it is on. A plan that ends or is cancelled leaves the reservation with its booker.
  plan_id         uuid null references public.night_plans (id) on delete set null,
  provider        text not null,
  venue_name      text not null,
  venue_address   text null,
  venue_lat       double precision null,
  venue_lng       double precision null,
  -- A partner venue with a page of its own, when it is one. Never set for the four sites' venues.
  venue_id        uuid null references public.venues (id) on delete set null,
  -- An IANA name ("America/New_York"), for a table in another city. Null means the booker's own.
  venue_time_zone text null,
  starts_at       timestamptz not null,
  party_size      integer not null,
  -- "Dining Room", "Chef's Counter": the seating, as the confirmation says it.
  experience      text null,
  -- A fact from the confirmation. No amount, no total, no payment (decision D8).
  is_prepaid      boolean not null default false,
  notes           text null,
  status          text not null default 'booked',
  cancelled_at    timestamptz null,
  revision        integer not null default 1,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  constraint reservations_provider check (provider in ('resy', 'opentable', 'sevenrooms', 'tock', 'lore')),
  constraint reservations_venue_name check (char_length(btrim(venue_name)) between 1 and 120),
  constraint reservations_venue_address check (venue_address is null or char_length(venue_address) <= 200),
  constraint reservations_venue_spot check (
    (venue_lat is null and venue_lng is null)
    or (venue_lat between -90 and 90 and venue_lng between -180 and 180)),
  constraint reservations_venue_time_zone check (venue_time_zone is null or char_length(venue_time_zone) between 1 and 64),
  constraint reservations_party_size check (party_size between 1 and 50),
  constraint reservations_experience check (experience is null or char_length(experience) <= 80),
  constraint reservations_notes check (notes is null or char_length(notes) <= 280),
  constraint reservations_status check (status in ('booked', 'cancelled')),
  constraint reservations_cancelled_at check ((status = 'cancelled') = (cancelled_at is not null)),
  constraint reservations_revision check (revision >= 1)
);

create index if not exists reservations_booked_by_idx on public.reservations (booked_by);
create index if not exists reservations_plan_id_idx on public.reservations (plan_id) where plan_id is not null;
-- For the clean-up in 05_retention.sql.
create index if not exists reservations_starts_at_idx on public.reservations (starts_at);


-- Table privileges --------------------------------------------------------------------------------
-- Start from nothing, then grant back only what the policies govern. Never anon.
revoke all on table public.reservations from public, anon, authenticated;
grant select, delete on table public.reservations to authenticated;
-- The booker says where, when and for how many. Never the id, the revision or the timestamps.
grant insert (booked_by, plan_id, provider, venue_name, venue_address, venue_lat, venue_lng, venue_id,
              venue_time_zone, starts_at, party_size, experience, is_prepaid, notes)
  on table public.reservations to authenticated;
-- A change of plan, time, party size, notes or status. Never the booker or the provider.
grant update (plan_id, venue_name, venue_address, venue_lat, venue_lng, venue_time_zone, starts_at,
              party_size, experience, is_prepaid, notes, status)
  on table public.reservations to authenticated;
grant all on table public.reservations to service_role;


-- Who is on a plan ----------------------------------------------------------------------------------
-- True when p_user owns p_plan or has joined it, and the plan hasn't ended. SECURITY DEFINER because
-- night_plans is readable by its owner only.
create or replace function lore_private.is_on_plan(p_plan uuid, p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_plan is not null
     and p_user is not null
     and exists (
       select 1 from public.night_plans p
       where p.id = p_plan
         and p.expires_at > now()
         and (p.user_id = p_user
              or exists (select 1 from public.plan_joins j where j.plan_id = p.id and j.user_id = p_user)));
$$;

-- True when p_user owns p_plan: the only person who may put a reservation on it.
create or replace function lore_private.owns_plan(p_plan uuid, p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_plan is not null
     and p_user is not null
     and exists (select 1 from public.night_plans p
                 where p.id = p_plan and p.user_id = p_user and p.expires_at > now());
$$;

revoke all on function lore_private.is_on_plan(uuid, uuid) from public, anon, authenticated;
revoke all on function lore_private.owns_plan(uuid, uuid) from public, anon, authenticated;
-- The policies below call them as the signed-in person.
grant execute on function lore_private.is_on_plan(uuid, uuid) to authenticated, service_role;
grant execute on function lore_private.owns_plan(uuid, uuid) to authenticated, service_role;


-- The revision and the timestamps ---------------------------------------------------------------------
-- The client can't write them (no column grant). Every change to the time, the party size or the
-- status bumps the revision, which is how each person's page knows there is something new to say once.
create or replace function lore_private.reservations_touch()
returns trigger
language plpgsql
security invoker
set search_path = pg_catalog, public
as $$
begin
  new.updated_at := now();
  if new.starts_at is distinct from old.starts_at
     or new.party_size is distinct from old.party_size
     or new.status is distinct from old.status then
    new.revision := old.revision + 1;
  end if;
  -- Cancelled is the end: it isn't booked again, a new booking is a new row.
  if old.status = 'cancelled' and new.status <> 'cancelled' then
    raise exception 'A cancelled reservation stays cancelled.' using errcode = '23514';
  end if;
  if new.status = 'cancelled' and old.status <> 'cancelled' then
    new.cancelled_at := now();
  end if;
  return new;
end $$;

revoke all on function lore_private.reservations_touch() from public, anon, authenticated;

drop trigger if exists reservations_touch on public.reservations;
create trigger reservations_touch
  before update on public.reservations
  for each row execute function lore_private.reservations_touch();


-- Row level security ----------------------------------------------------------------------------------
alter table public.reservations enable row level security;

-- The booker reads their own.
drop policy if exists reservations_select_own on public.reservations;
create policy reservations_select_own on public.reservations
  for select to authenticated using (booked_by = (select auth.uid()));

-- Everyone on its plan reads it. There is nothing private in the row: see the top of this file.
drop policy if exists reservations_select_on_plan on public.reservations;
create policy reservations_select_on_plan on public.reservations
  for select to authenticated using (
    plan_id is not null and lore_private.is_on_plan(plan_id, (select auth.uid())));

-- The booker keeps one, on no plan or on a plan of their own.
drop policy if exists reservations_insert_own on public.reservations;
create policy reservations_insert_own on public.reservations
  for insert to authenticated with check (
    booked_by = (select auth.uid())
    and (plan_id is null or lore_private.owns_plan(plan_id, (select auth.uid()))));

drop policy if exists reservations_update_own on public.reservations;
create policy reservations_update_own on public.reservations
  for update to authenticated
  using (booked_by = (select auth.uid()))
  with check (
    booked_by = (select auth.uid())
    and (plan_id is null or lore_private.owns_plan(plan_id, (select auth.uid()))));

drop policy if exists reservations_delete_own on public.reservations;
create policy reservations_delete_own on public.reservations
  for delete to authenticated using (booked_by = (select auth.uid()));


-- public.plan_reservation(p_plan) -----------------------------------------------------------------------
-- The reservation on a plan, for its owner and the people on it: what LoreCore's ReservationCard needs
-- and no more. Null for a plan with none, and the same null for a plan the caller isn't on, a plan that
-- has ended and a plan that doesn't exist, so it can't be used to find out which plans are real.
-- A booked reservation before a cancelled one, then the soonest.
drop function if exists public.plan_reservation(uuid);
create function public.plan_reservation(p_plan uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_out jsonb;
begin
  if v_uid is null or p_plan is null or not lore_private.is_on_plan(p_plan, v_uid) then
    return null;
  end if;
  select jsonb_build_object(
           'id', r.id,
           'plan_id', r.plan_id,
           'provider', r.provider,
           'venue_name', r.venue_name,
           'venue_address', r.venue_address,
           'venue_lat', r.venue_lat,
           'venue_lng', r.venue_lng,
           'venue_time_zone', r.venue_time_zone,
           'starts_at', r.starts_at,
           'party_size', r.party_size,
           'experience', r.experience,
           'is_prepaid', r.is_prepaid,
           'notes', r.notes,
           'status', r.status,
           'cancelled_at', r.cancelled_at,
           'revision', r.revision,
           'updated_at', r.updated_at,
           'booked_by', r.booked_by,
           'booked_by_name', u.display_name,
           'is_mine', r.booked_by = v_uid)
    into v_out
  from public.reservations r
  join public.users u on u.id = r.booked_by
  where r.plan_id = p_plan
  order by (r.status = 'cancelled'), r.starts_at, r.id
  limit 1;
  return v_out;
end $$;

revoke all on function public.plan_reservation(uuid) from public, anon;
grant execute on function public.plan_reservation(uuid) to authenticated;
