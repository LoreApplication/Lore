-- DRAFT. Not a migration. Never apply. See docs/universe/reservations.md.
--
-- Lore-native requests: asking a partner bar for a table, and where the ask stands.
-- (Branch universe/reservations, behind LaunchFlags.reservationRequests, off in every build. Part 5.)
--
-- NEW DATA TYPE when it ships: a request sent to a venue (a first name, a party size, a time and a
-- note). Before this is a migration, docs/privacy-policy.md and docs/app-store.md say so in the same
-- PR, and the venue form in docs/venue-pilot.md says what a bar sees of a request (decisions D2, D6).
--
-- What it stores:
--   venues (five new columns)    whether a partner bar takes requests, the hours it takes them for (as
--                                minutes of its own day, on its own wall clock), and its largest party.
--                                Written by service_role only, as every venue column is.
--   reservation_slots            a set time at a partner bar, such as a bar crawl's stop: a label, a
--                                start, an end and a size. The crawl feature owns crawls; this is all
--                                reservations needs to know about one. Written by service_role only.
--   reservation_requests         one row per ask: the bar, the set time and the plan when there is one,
--                                who asked, the first name the bar is given, for how many, for when, the
--                                bar's other time, both notes, where it stands, its revision and when it
--                                lapses. Read by its asker only. No client role writes it.
--   reservation_request_events   every step a request took, in order: what it came to, whose step it
--                                was, when. Append-only. Read by the asker only.
--
-- What a bar gets (decision D2) is in 04_partner_desk.sql: a first name, a party size, a time, a note,
-- a set time's label and a status. It never gets requested_by, plan_id or anyone else on the plan.
--
-- What it never stores (decision D3): anything from a confirmation. A table asked for through Lore has
-- no number and no manage link at all.
--
-- The rules (LoreCore's ReservationRequestRules is the other copy; the table is section 12's):
--
--   | From               | Guest may                                           | Bar may                   | Clock  |
--   | requested          | withdraw, ask_to_change (stays requested)           | confirm, offer, cant_do   | expire |
--   | alternate_offered  | accept_offer, turn_down_offer, ask_to_change        | offer again, cant_do      | expire |
--   | confirmed          | withdraw (a cancellation), ask_to_change            | cancel                    | none   |
--   | cant_do, withdrawn, cancelled_by_venue, expired: nothing. A new ask is a new request.             |
--
--   - Every step goes through lore_private.table_request_step, which locks the row first. Two answers
--     at once leave one winner: the second finds the request already answered and is refused.
--   - A request lapses 24 hours after it was made or last changed, or 2 hours before the time asked
--     for, whichever is first. So nothing under 2 hours away can be asked for.
--   - A party of 1 to 50 and no more than the bar's (or the set time's) largest. A time inside the
--     bar's request hours on the bar's own wall clock, or inside the set time. At most 60 days ahead.
--   - The first name is one word of at most 40 characters. A note is at most 280.
--   - A plan has one ask out at a time, and only the plan's owner asks for it (as 01 lets only the
--     owner put a reservation on a plan).
--   - A confirmed table is KEPT while its guest asks to change it (confirmed_for, confirmed_party).
--     An ask for a change that ends without the bar confirming it (the bar can't, the offer is turned
--     down, nobody answers in time) puts the request back to confirmed at the table that stood. Only
--     withdraw and the bar's cancel end a confirmed table. The event for such a step says how the ask
--     ended (cant_do, withdrawn, expired) while the request itself is confirmed again: the one case
--     where an event's status isn't the request's.
--   - A table that stands is a row in public.reservations (provider 'lore'), made on the first
--     confirmation, moved when a change is confirmed, and cancelled when the request closes. It is on
--     the request's plan, so everyone on the plan sees it exactly as they see any reservation (01, 02).
--     The note to the bar is NOT copied to it: it was written for the bar.
--   - Everyone on the plan reads where the ask stands (public.plan_table_request), without the note to
--     the bar. An ask that was taken back or that lapsed is shown to its asker alone.
--   - Never anon.
--
-- Follows 01_reservations.sql and 02_reservation_group.sql, which it needs (reservations,
-- lore_private.is_on_plan, lore_private.owns_plan), 20261228121000_venue_pages.sql (venues),
-- 20261208091000_report_block.sql (lore_private.block_between) and
-- 20261222140000_rate_limits_and_scaling.sql (lore_private.hourly_writes, lore_private.param).
-- Only creates its own objects. Safe to run again, when it is one day run.

create schema if not exists lore_private;

-- What a partner bar takes --------------------------------------------------------------------------------
-- Minutes of the bar's day. A bar that closes after midnight closes past 1,440: 2 AM is 1,560.
alter table public.venues
  add column if not exists takes_requests        boolean not null default false,
  add column if not exists request_opens_at      integer null,
  add column if not exists request_closes_at     integer null,
  add column if not exists request_largest_party integer null,
  -- An IANA name ("America/New_York"): the wall clock the hours are read on.
  add column if not exists request_time_zone     text null;

alter table public.venues drop constraint if exists venues_request_hours;
alter table public.venues add constraint venues_request_hours check (
  (request_opens_at is null and request_closes_at is null)
  or (request_opens_at between 0 and 1439
      and request_closes_at > request_opens_at
      and request_closes_at <= request_opens_at + 1440));
alter table public.venues drop constraint if exists venues_request_largest_party;
alter table public.venues add constraint venues_request_largest_party check (
  request_largest_party is null or request_largest_party between 1 and 50);
alter table public.venues drop constraint if exists venues_request_time_zone;
alter table public.venues add constraint venues_request_time_zone check (
  request_time_zone is null or char_length(request_time_zone) between 1 and 64);
-- A bar that takes requests says when, for how many and on what clock, and has a live page.
alter table public.venues drop constraint if exists venues_takes_requests_complete;
alter table public.venues add constraint venues_takes_requests_complete check (
  not takes_requests
  or (is_active and request_opens_at is not null and request_closes_at is not null
      and request_largest_party is not null and request_time_zone is not null));

-- The app reads them with the rest of a venue's page (20261228121000's column grant, and its policy
-- venues_select_active). Still written by service_role only.
grant select (takes_requests, request_opens_at, request_closes_at, request_largest_party, request_time_zone)
  on public.venues to authenticated;


-- Set times -------------------------------------------------------------------------------------------------
create table if not exists public.reservation_slots (
  id            uuid primary key default gen_random_uuid(),
  venue_id      uuid not null references public.venues (id) on delete cascade,
  -- "West Village crawl, stop 2". It is shown to the guest and to the bar.
  label         text not null,
  starts_at     timestamptz not null,
  ends_at       timestamptz not null,
  largest_party integer null,
  created_at    timestamptz not null default now(),
  constraint reservation_slots_label check (char_length(btrim(label)) between 1 and 80),
  constraint reservation_slots_span check (ends_at > starts_at and ends_at <= starts_at + interval '12 hours'),
  constraint reservation_slots_largest_party check (largest_party is null or largest_party between 1 and 50)
);

create index if not exists reservation_slots_venue_idx on public.reservation_slots (venue_id, starts_at);

revoke all on table public.reservation_slots from public, anon, authenticated;
grant select on table public.reservation_slots to authenticated;
grant all on table public.reservation_slots to service_role;

alter table public.reservation_slots enable row level security;

-- A set time that hasn't ended, at a bar that takes requests.
drop policy if exists reservation_slots_select_open on public.reservation_slots;
create policy reservation_slots_select_open on public.reservation_slots
  for select to authenticated using (
    ends_at > now()
    and exists (select 1 from public.venues v where v.id = venue_id and v.is_active and v.takes_requests));


-- A request ---------------------------------------------------------------------------------------------------
create table if not exists public.reservation_requests (
  id              uuid primary key default gen_random_uuid(),
  venue_id        uuid not null references public.venues (id) on delete cascade,
  slot_id         uuid null references public.reservation_slots (id) on delete set null,
  -- The plan it is for. A plan that ends or is cancelled leaves the request with its asker.
  plan_id         uuid null references public.night_plans (id) on delete set null,
  requested_by    uuid not null references public.users (id) on delete cascade,
  -- All the bar learns about who (decision D2).
  first_name      text not null,
  party_size      integer not null,
  requested_for   timestamptz not null,
  -- The bar's other time, while one is out.
  offered_for     timestamptz null,
  -- From the guest to the bar, and from the bar to the guest.
  note            text null,
  venue_note      text null,
  status          text not null default 'requested',
  revision        integer not null default 1,
  expires_at      timestamptz not null,
  -- The table the bar has confirmed, while one stands: kept while a change is asked for.
  confirmed_for   timestamptz null,
  confirmed_party integer null,
  -- That table, as everyone on the plan sees it.
  reservation_id  uuid null references public.reservations (id) on delete set null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  constraint reservation_requests_status check (
    status in ('requested', 'confirmed', 'alternate_offered', 'cant_do', 'withdrawn', 'cancelled_by_venue', 'expired')),
  constraint reservation_requests_first_name check (
    char_length(first_name) between 1 and 40 and first_name !~ '[[:space:]]'),
  constraint reservation_requests_party_size check (party_size between 1 and 50),
  constraint reservation_requests_note check (note is null or char_length(note) between 1 and 280),
  constraint reservation_requests_venue_note check (venue_note is null or char_length(venue_note) between 1 and 280),
  constraint reservation_requests_revision check (revision >= 1),
  -- Another time is out exactly while the request says so.
  constraint reservation_requests_offer check ((status = 'alternate_offered') = (offered_for is not null)),
  -- The kept table: both or neither, never on a closed request, and the table itself when confirmed.
  constraint reservation_requests_kept_pair check ((confirmed_for is null) = (confirmed_party is null)),
  constraint reservation_requests_kept_party check (confirmed_party is null or confirmed_party between 1 and 50),
  constraint reservation_requests_kept_open check (
    confirmed_for is null or status in ('requested', 'confirmed', 'alternate_offered')),
  constraint reservation_requests_confirmed check (
    status <> 'confirmed' or (confirmed_for = requested_for and confirmed_party = party_size))
);

create index if not exists reservation_requests_requested_by_idx on public.reservation_requests (requested_by);
-- The desk's list (04).
create index if not exists reservation_requests_venue_idx on public.reservation_requests (venue_id, requested_for);
-- The clock.
create index if not exists reservation_requests_due_idx on public.reservation_requests (expires_at)
  where status in ('requested', 'alternate_offered');
-- A plan has one ask out at a time.
create unique index if not exists reservation_requests_one_open_per_plan
  on public.reservation_requests (plan_id)
  where plan_id is not null and status in ('requested', 'confirmed', 'alternate_offered');
-- For the clean-up in 05_retention.sql.
create index if not exists reservation_requests_requested_for_idx on public.reservation_requests (requested_for);


-- Every step, in order ----------------------------------------------------------------------------------------
create table if not exists public.reservation_request_events (
  request_id   uuid not null references public.reservation_requests (id) on delete cascade,
  -- The request's revision after this step. The first is 1: the ask itself.
  revision     integer not null,
  -- What the step came to: the request's status after it, except when a kept table stood through a
  -- change that didn't happen (see the top of this file).
  status       text not null,
  side         text not null,
  happened_at  timestamptz not null default now(),
  -- The time asked for or offered at this step, when the step was about a time.
  for_time     timestamptz null,
  party_size   integer null,
  constraint reservation_request_events_pkey primary key (request_id, revision),
  constraint reservation_request_events_status check (
    status in ('requested', 'confirmed', 'alternate_offered', 'cant_do', 'withdrawn', 'cancelled_by_venue', 'expired')),
  constraint reservation_request_events_side check (side in ('guest', 'venue', 'clock')),
  constraint reservation_request_events_revision check (revision >= 1),
  constraint reservation_request_events_party_size check (party_size is null or party_size between 1 and 50)
);


-- Table privileges --------------------------------------------------------------------------------
-- Start from nothing, then hand back only reading. Every write goes through the functions below.
-- Never anon.
revoke all on table public.reservation_requests from public, anon, authenticated;
revoke all on table public.reservation_request_events from public, anon, authenticated;
grant select on table public.reservation_requests to authenticated;
grant select on table public.reservation_request_events to authenticated;
grant all on table public.reservation_requests to service_role;
grant all on table public.reservation_request_events to service_role;


-- Row level security ----------------------------------------------------------------------------------
alter table public.reservation_requests enable row level security;
alter table public.reservation_request_events enable row level security;

-- The whole row, with the note to the bar, is its asker's alone. Everyone else on the plan reads
-- public.plan_table_request, which leaves the note out.
drop policy if exists reservation_requests_select_own on public.reservation_requests;
create policy reservation_requests_select_own on public.reservation_requests
  for select to authenticated using (requested_by = (select auth.uid()));

-- The sub-select runs under the reader's own policy on reservation_requests: one rule for who.
drop policy if exists reservation_request_events_select_own on public.reservation_request_events;
create policy reservation_request_events_select_own on public.reservation_request_events
  for select to authenticated using (
    exists (select 1 from public.reservation_requests q where q.id = request_id));

-- No insert, update or delete policy on either table, and no privilege for one: see above.


-- Rate limits ---------------------------------------------------------------------------------------------
-- In the style of 20261222140000_rate_limits_and_scaling.sql, and counted in its table. An ask and a
-- change to an ask both reach a bar, so they are counted together. Tune with, for example:
--   update public.algo_params set value = 20 where key = 'hourly_cap_table_requests';
insert into public.algo_params (key, value, later_value, note) values
  ('hourly_cap_table_requests', 10, 10, 'Table requests, and changes to one, that one account can send to partner bars in an hour')
on conflict (key) do nothing;

-- Counts one write of p_kind by p_user, and says whether it is inside the cap. The caller returns
-- 'too_many' when it isn't; the count of a refused write stays, so hammering doesn't reset it.
create or replace function lore_private.count_hourly_write(p_user uuid, p_kind text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_minute timestamptz := pg_catalog.date_trunc('minute', pg_catalog.now());
  v_used   bigint;
begin
  if p_user is null then
    return true;
  end if;
  -- One at a time per person and kind, so calls at once can't all pass the count.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('lore.hourly_writes:' || p_kind || ':' || p_user::text, 0));
  delete from lore_private.hourly_writes w
  where w.user_id = p_user and w.kind = p_kind and w.minute < v_minute - interval '1 hour';
  insert into lore_private.hourly_writes as w (user_id, kind, minute, writes)
  values (p_user, p_kind, v_minute, 1)
  on conflict (user_id, kind, minute) do update set writes = w.writes + 1;
  select pg_catalog.sum(w.writes) into v_used
  from lore_private.hourly_writes w
  where w.user_id = p_user and w.kind = p_kind;
  -- No setting, no cap.
  return v_used <= lore_private.param('hourly_cap_' || p_kind, 'Infinity');
end $$;

revoke all on function lore_private.count_hourly_write(uuid, text) from public, anon, authenticated;


-- When a request lapses -----------------------------------------------------------------------------------
create or replace function lore_private.table_request_expiry(p_made timestamptz, p_for timestamptz)
returns timestamptz
language sql
immutable
set search_path = ''
as $$
  select least(p_made + interval '24 hours', p_for - interval '2 hours');
$$;

revoke all on function lore_private.table_request_expiry(timestamptz, timestamptz) from public, anon, authenticated;


-- What is wrong with asking -----------------------------------------------------------------------------------
-- Null when p_venue can be asked for a table for p_party at p_for, else the reason, in LoreCore's
-- ReservationRequestProblem's words: 'party', 'not_found', 'not_taking', 'party_too_large',
-- 'too_soon', 'too_far', 'outside_slot', 'outside_hours'.
create or replace function lore_private.table_request_problem(p_venue uuid, p_slot uuid, p_for timestamptz,
                                                              p_party integer, p_now timestamptz)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v        public.venues;
  s        public.reservation_slots;
  v_minute integer;
begin
  if p_party is null or p_party not between 1 and 50 then
    return 'party';
  end if;
  select * into v from public.venues x where x.id = p_venue and x.is_active;
  if not found then
    return 'not_found';
  end if;
  if not v.takes_requests then
    return 'not_taking';
  end if;
  if p_slot is not null then
    -- A set time the bar doesn't have is outside every set time it has.
    select * into s from public.reservation_slots x where x.id = p_slot and x.venue_id = v.id;
    if not found then
      return 'outside_slot';
    end if;
  end if;
  if p_party > coalesce(s.largest_party, v.request_largest_party) then
    return 'party_too_large';
  end if;
  if p_for is null or p_for - interval '2 hours' <= p_now then
    return 'too_soon';
  end if;
  if p_for - p_now > interval '60 days' then
    return 'too_far';
  end if;
  if p_slot is not null then
    -- The set time's own window stands in for the bar's hours.
    if p_for < s.starts_at or p_for >= s.ends_at then
      return 'outside_slot';
    end if;
  else
    v_minute := (extract(hour from p_for at time zone v.request_time_zone)::integer * 60
                 + extract(minute from p_for at time zone v.request_time_zone)::integer);
    -- A bar that closes after midnight is open in the small hours of the next day.
    if not ((v_minute >= v.request_opens_at and v_minute < v.request_closes_at)
            or (v_minute + 1440 >= v.request_opens_at and v_minute + 1440 < v.request_closes_at)) then
      return 'outside_hours';
    end if;
  end if;
  return null;
end $$;

revoke all on function lore_private.table_request_problem(uuid, uuid, timestamptz, integer, timestamptz)
  from public, anon, authenticated;


-- The table that stands, as a reservation ---------------------------------------------------------------------
-- Keeps public.reservations in step with a request: made on the first confirmation, moved when a
-- change is confirmed, cancelled when the request closes. 01's trigger bumps the reservation's
-- revision and 02's writes the change down, so the people on the plan are told once, as for any
-- reservation. (02 counts every change as seen by the booker. Here the booker is the asker, who is
-- told by the request itself: "Juniper Room had to cancel".)
create or replace function lore_private.table_request_settle(p_request uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  r    public.reservation_requests;
  v_id uuid;
begin
  select * into r from public.reservation_requests q where q.id = p_request;
  if not found then
    return;
  end if;
  if r.confirmed_for is not null then
    if r.reservation_id is not null then
      update public.reservations x
      set starts_at = r.confirmed_for, party_size = r.confirmed_party
      where x.id = r.reservation_id and x.status = 'booked'
        and (x.starts_at <> r.confirmed_for or x.party_size <> r.confirmed_party);
      return;
    end if;
    -- The note to the bar is not carried over: a reservation's notes are read by everyone on the plan.
    insert into public.reservations
      (booked_by, plan_id, provider, venue_name, venue_lat, venue_lng, venue_id, venue_time_zone, starts_at, party_size)
    select r.requested_by,
           case when lore_private.owns_plan(r.plan_id, r.requested_by) then r.plan_id end,
           'lore', v.name, v.latitude, v.longitude, v.id, v.request_time_zone, r.confirmed_for, r.confirmed_party
    from public.venues v
    where v.id = r.venue_id
    returning id into v_id;
    update public.reservation_requests q set reservation_id = v_id where q.id = r.id;
  elsif r.reservation_id is not null then
    update public.reservations x set status = 'cancelled'
    where x.id = r.reservation_id and x.status = 'booked';
  end if;
end $$;

revoke all on function lore_private.table_request_settle(uuid) from public, anon, authenticated;


-- One step ------------------------------------------------------------------------------------------------------
-- The one place that says what may follow what. Null when the step was taken, else why it wasn't, in
-- LoreCore's ReservationRequestProblem's words: 'not_found', 'not_your_step', 'closed', 'not_now',
-- 'not_due', 'nothing_new', and what table_request_problem says. A refused step changes nothing,
-- with one exception that is the clock's own doing: a request that is past its time lapses first,
-- and that stays.
--
-- It checks nobody: the functions that call it (below, and 04's desk_answer) have already checked who
-- is asking and whose request it is. p_side is 'guest', 'venue' or 'clock'.
create or replace function lore_private.table_request_step(p_request uuid, p_action text, p_side text,
                                                           p_time timestamptz default null,
                                                           p_party integer default null,
                                                           p_note text default null)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_now        timestamptz := pg_catalog.now();
  r            public.reservation_requests;
  v_kept       boolean;
  v_note       text := nullif(pg_catalog.btrim(pg_catalog.left(coalesce(p_note, ''), 280)), '');
  v_problem    text;
  -- The request after the step.
  n_status     text;
  n_for        timestamptz;
  n_party      integer;
  n_offered    timestamptz;
  n_venue_note text;
  n_expires    timestamptz;
  n_kept_for   timestamptz;
  n_kept_party integer;
  -- What the event says, when it isn't the new status, and what the step was about.
  e_said       text;
  e_time       timestamptz;
  e_party      integer;
  v_way        text;
begin
  -- The lock is what makes two answers at once leave one winner.
  select * into r from public.reservation_requests q where q.id = p_request for update;
  if not found then
    return 'not_found';
  end if;
  if (p_action in ('accept_offer', 'turn_down_offer', 'withdraw', 'ask_to_change') and p_side is distinct from 'guest')
     or (p_action in ('confirm', 'offer', 'cant_do', 'cancel') and p_side is distinct from 'venue')
     or (p_action = 'expire' and p_side is distinct from 'clock') then
    return 'not_your_step';
  end if;
  if r.status in ('cant_do', 'withdrawn', 'cancelled_by_venue', 'expired') then
    return 'closed';
  end if;

  -- The clock first: what has lapsed has lapsed before anything else happens to it.
  if p_action <> 'expire' and r.status in ('requested', 'alternate_offered') and v_now >= r.expires_at then
    perform lore_private.table_request_step(r.id, 'expire', 'clock');
    select * into r from public.reservation_requests q where q.id = p_request for update;
    if r.status in ('cant_do', 'withdrawn', 'cancelled_by_venue', 'expired') then
      return 'closed';
    end if;
  end if;

  -- A confirmed table standing behind a newer ask.
  v_kept := r.status <> 'confirmed' and r.confirmed_for is not null;
  n_status := r.status;       n_for := r.requested_for;       n_party := r.party_size;
  n_offered := r.offered_for; n_venue_note := r.venue_note;   n_expires := r.expires_at;
  n_kept_for := r.confirmed_for;                              n_kept_party := r.confirmed_party;

  -- v_way: 'close' ends the request as n_status; 'back' ends the ask for a change as e_said and
  -- leaves the kept table as the table.
  case p_action
  -- The guest
  when 'withdraw' then
    if r.status not in ('requested', 'confirmed') then return 'not_now'; end if;
    n_status := 'withdrawn'; v_way := 'close';
  when 'accept_offer' then
    if r.status <> 'alternate_offered' or r.offered_for is null then return 'not_now'; end if;
    n_status := 'confirmed'; n_for := r.offered_for; n_offered := null;
    n_kept_for := r.offered_for; n_kept_party := r.party_size;
    e_time := r.offered_for; e_party := r.party_size;
  when 'turn_down_offer' then
    if r.status <> 'alternate_offered' then return 'not_now'; end if;
    e_time := case when v_kept then r.offered_for end;
    if v_kept then e_said := 'withdrawn'; v_way := 'back'; else n_status := 'withdrawn'; v_way := 'close'; end if;
  when 'ask_to_change' then
    p_time := coalesce(p_time, r.requested_for);
    p_party := coalesce(p_party, r.party_size);
    if v_kept and p_time = r.confirmed_for and p_party = r.confirmed_party then
      -- Asking for the table that stands is taking the ask back.
      e_said := 'withdrawn'; e_time := r.requested_for; v_way := 'back';
    else
      if p_time = r.requested_for and p_party = r.party_size then return 'nothing_new'; end if;
      v_problem := lore_private.table_request_problem(r.venue_id, r.slot_id, p_time, p_party, v_now);
      if v_problem is not null then return v_problem; end if;
      if r.status = 'confirmed' then
        n_kept_for := r.requested_for; n_kept_party := r.party_size;
      end if;
      n_status := 'requested'; n_for := p_time; n_party := p_party; n_offered := null; n_venue_note := null;
      n_expires := lore_private.table_request_expiry(v_now, p_time);
      e_time := p_time; e_party := p_party;
    end if;

  -- The bar
  when 'confirm' then
    if r.status <> 'requested' then return 'not_now'; end if;
    n_status := 'confirmed'; n_offered := null; n_venue_note := null;
    n_kept_for := r.requested_for; n_kept_party := r.party_size;
    e_time := r.requested_for; e_party := r.party_size;
  when 'offer' then
    if r.status not in ('requested', 'alternate_offered') then return 'not_now'; end if;
    if p_time is null or p_time = r.requested_for or p_time is not distinct from r.offered_for then
      return 'nothing_new';
    end if;
    if p_time <= v_now then return 'too_soon'; end if;
    if p_time - v_now > interval '60 days' then return 'too_far'; end if;
    n_status := 'alternate_offered'; n_offered := p_time; n_venue_note := v_note;
    e_time := p_time;
  when 'cant_do' then
    if r.status not in ('requested', 'alternate_offered') then return 'not_now'; end if;
    n_venue_note := v_note; e_time := case when v_kept then r.requested_for end;
    if v_kept then e_said := 'cant_do'; v_way := 'back'; else n_status := 'cant_do'; v_way := 'close'; end if;
  when 'cancel' then
    if r.status <> 'confirmed' then return 'not_now'; end if;
    n_status := 'cancelled_by_venue'; n_venue_note := v_note; v_way := 'close';

  -- The clock
  when 'expire' then
    if r.status not in ('requested', 'alternate_offered') then return 'not_now'; end if;
    if v_now < r.expires_at then return 'not_due'; end if;
    e_time := case when v_kept then r.requested_for end;
    if v_kept then e_said := 'expired'; v_way := 'back'; else n_status := 'expired'; v_way := 'close'; end if;
  else
    return 'not_now';
  end case;

  if v_way = 'close' then
    n_offered := null; n_kept_for := null; n_kept_party := null;
  elsif v_way = 'back' then
    -- The ask for a change ended, and the table that stood is the table again.
    e_party := r.party_size;
    n_status := 'confirmed'; n_for := r.confirmed_for; n_party := r.confirmed_party; n_offered := null;
  end if;

  update public.reservation_requests q
  set status = n_status, requested_for = n_for, party_size = n_party, offered_for = n_offered,
      venue_note = n_venue_note, expires_at = n_expires, confirmed_for = n_kept_for,
      confirmed_party = n_kept_party, revision = r.revision + 1, updated_at = v_now
  where q.id = r.id;
  insert into public.reservation_request_events (request_id, revision, status, side, happened_at, for_time, party_size)
  values (r.id, r.revision + 1, coalesce(e_said, n_status), p_side, v_now, e_time, e_party);
  perform lore_private.table_request_settle(r.id);
  return null;
end $$;

revoke all on function lore_private.table_request_step(uuid, text, text, timestamptz, integer, text)
  from public, anon, authenticated;


-- A request as one person reads it ------------------------------------------------------------------------------
-- The asker gets all of it. Anyone else gets where it stands and no more: never the note to the bar,
-- never when it lapses, and nothing at all for an ask that was taken back or that lapsed (nobody is
-- told a friend's ask went unanswered). It checks nothing itself: only the functions below call it,
-- after they have checked who is asking.
create or replace function lore_private.table_request_card(p_request uuid, p_user uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when q.requested_by = p_user then
      jsonb_build_object(
        'id', q.id,
        'venue_id', q.venue_id,
        'venue_name', v.name,
        'slot_id', q.slot_id,
        'slot_label', s.label,
        'plan_id', q.plan_id,
        'first_name', q.first_name,
        'party_size', q.party_size,
        'requested_for', q.requested_for,
        'offered_for', q.offered_for,
        'note', q.note,
        'venue_note', q.venue_note,
        'status', q.status,
        'revision', q.revision,
        'expires_at', q.expires_at,
        'confirmed_for', q.confirmed_for,
        'confirmed_party', q.confirmed_party,
        'reservation_id', q.reservation_id,
        'asked_by_name', u.display_name,
        'is_mine', true)
    when q.status in ('withdrawn', 'expired') then null
    else
      jsonb_build_object(
        'id', q.id,
        'venue_id', q.venue_id,
        'venue_name', v.name,
        'plan_id', q.plan_id,
        'party_size', q.party_size,
        'requested_for', q.requested_for,
        'offered_for', q.offered_for,
        'venue_note', q.venue_note,
        'status', q.status,
        'revision', q.revision,
        'asked_by_name', u.display_name,
        'is_mine', false)
    end
  from public.reservation_requests q
  join public.venues v on v.id = q.venue_id
  join public.users u on u.id = q.requested_by
  left join public.reservation_slots s on s.id = q.slot_id
  where q.id = p_request;
$$;

revoke all on function lore_private.table_request_card(uuid, uuid) from public, anon, authenticated;


-- public.request_table(...) ---------------------------------------------------------------------------------------
-- A new ask. {"ok": true, "request": {...}} when it is kept, else {"ok": false, "problem": "..."} and
-- nothing is kept: 'no_name', 'too_many', 'not_now' (the plan already has an ask out), and what
-- table_request_problem says. 'not_found' for a plan that isn't the caller's, the same as for a bar
-- that doesn't exist. Null for a caller who isn't signed in.
drop function if exists public.request_table(uuid, timestamptz, integer, text, text, uuid, uuid);
create function public.request_table(p_venue uuid, p_for timestamptz, p_party integer, p_first_name text,
                                     p_note text default null, p_plan uuid default null, p_slot uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_now     timestamptz := pg_catalog.now();
  -- The first word of what was typed, so a whole name typed by habit isn't handed to the bar.
  v_name    text := pg_catalog.left(pg_catalog.split_part(
                      pg_catalog.btrim(pg_catalog.regexp_replace(coalesce(p_first_name, ''), '[[:space:]]+', ' ', 'g')),
                      ' ', 1), 40);
  v_note    text := nullif(pg_catalog.btrim(pg_catalog.left(coalesce(p_note, ''), 280)), '');
  v_problem text;
  v_id      uuid;
begin
  if v_uid is null then
    return null;
  end if;
  if v_name = '' then
    return jsonb_build_object('ok', false, 'problem', 'no_name');
  end if;
  v_problem := lore_private.table_request_problem(p_venue, p_slot, p_for, p_party, v_now);
  if v_problem is not null then
    return jsonb_build_object('ok', false, 'problem', v_problem);
  end if;
  if p_plan is not null and not lore_private.owns_plan(p_plan, v_uid) then
    return jsonb_build_object('ok', false, 'problem', 'not_found');
  end if;
  if not lore_private.count_hourly_write(v_uid, 'table_requests') then
    return jsonb_build_object('ok', false, 'problem', 'too_many');
  end if;
  begin
    insert into public.reservation_requests
      (venue_id, slot_id, plan_id, requested_by, first_name, party_size, requested_for, note, expires_at)
    values (p_venue, p_slot, p_plan, v_uid, v_name, p_party, p_for, v_note,
            lore_private.table_request_expiry(v_now, p_for))
    returning id into v_id;
  exception when unique_violation then
    -- reservation_requests_one_open_per_plan: the plan has an ask out already.
    return jsonb_build_object('ok', false, 'problem', 'not_now');
  end;
  insert into public.reservation_request_events (request_id, revision, status, side, happened_at, for_time, party_size)
  values (v_id, 1, 'requested', 'guest', v_now, p_for, p_party);
  return jsonb_build_object('ok', true, 'request', lore_private.table_request_card(v_id, v_uid));
end $$;

revoke all on function public.request_table(uuid, timestamptz, integer, text, text, uuid, uuid) from public, anon;
grant execute on function public.request_table(uuid, timestamptz, integer, text, text, uuid, uuid) to authenticated;


-- public.answer_table_request(p_request, p_action, p_time, p_party) ---------------------------------------------
-- The guest's steps on their own request: 'accept_offer', 'turn_down_offer', 'withdraw' and
-- 'ask_to_change' (with a new time, a new party size, or both). The same answer as request_table.
-- 'not_found' for a request that isn't the caller's, the same as for one that doesn't exist. A bar's
-- step ('confirm' and the rest) is 'not_your_step' here whoever asks.
drop function if exists public.answer_table_request(uuid, text, timestamptz, integer);
create function public.answer_table_request(p_request uuid, p_action text, p_time timestamptz default null,
                                            p_party integer default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_problem text;
begin
  if v_uid is null then
    return null;
  end if;
  if p_request is null or not exists (select 1 from public.reservation_requests q
                                      where q.id = p_request and q.requested_by = v_uid) then
    return jsonb_build_object('ok', false, 'problem', 'not_found');
  end if;
  if p_action is null or p_action not in ('accept_offer', 'turn_down_offer', 'withdraw', 'ask_to_change') then
    return jsonb_build_object('ok', false, 'problem', 'not_your_step');
  end if;
  -- A change is a new ask to the bar, and is counted as one.
  if p_action = 'ask_to_change' and not lore_private.count_hourly_write(v_uid, 'table_requests') then
    return jsonb_build_object('ok', false, 'problem', 'too_many');
  end if;
  v_problem := lore_private.table_request_step(p_request, p_action, 'guest', p_time, p_party);
  if v_problem is not null then
    return jsonb_build_object('ok', false, 'problem', v_problem,
                              'request', lore_private.table_request_card(p_request, v_uid));
  end if;
  return jsonb_build_object('ok', true, 'request', lore_private.table_request_card(p_request, v_uid));
end $$;

revoke all on function public.answer_table_request(uuid, text, timestamptz, integer) from public, anon;
grant execute on function public.answer_table_request(uuid, text, timestamptz, integer) to authenticated;


-- public.my_table_requests() ------------------------------------------------------------------------------------
-- Every ask the caller has made, soonest first. An empty list for nobody.
drop function if exists public.my_table_requests();
create function public.my_table_requests()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(lore_private.table_request_card(q.id, auth.uid()) order by q.requested_for, q.id), '[]'::jsonb)
  from public.reservation_requests q
  where q.requested_by = auth.uid();
$$;

revoke all on function public.my_table_requests() from public, anon;
grant execute on function public.my_table_requests() to authenticated;


-- public.plan_table_request(p_plan) -----------------------------------------------------------------------------
-- Where the ask on a plan stands, for its owner and the people on it: the one still open, else the
-- one that last had something happen to it. Null for a plan with none, and the same null for a plan
-- the caller isn't on, a plan that has ended and a plan that doesn't exist. Never across a block.
drop function if exists public.plan_table_request(uuid);
create function public.plan_table_request(p_plan uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_id  uuid;
begin
  if v_uid is null or p_plan is null or not lore_private.is_on_plan(p_plan, v_uid) then
    return null;
  end if;
  select q.id into v_id
  from public.reservation_requests q
  where q.plan_id = p_plan
    and (q.requested_by = v_uid or not lore_private.block_between(q.requested_by, v_uid))
  order by (q.status in ('cant_do', 'withdrawn', 'cancelled_by_venue', 'expired')), q.updated_at desc, q.id
  limit 1;
  if v_id is null then
    return null;
  end if;
  return lore_private.table_request_card(v_id, v_uid);
end $$;

revoke all on function public.plan_table_request(uuid) from public, anon;
grant execute on function public.plan_table_request(uuid) to authenticated;


-- The clock -------------------------------------------------------------------------------------------------------
-- Lapses every request that is past its time, and says how many. When this is a migration it is run
-- every minute by pg_cron, scheduled the way 20261213235415_engagement_core.sql schedules its job; this
-- draft schedules nothing. Between runs a lapsed request can still read as waiting for up to a
-- minute, but no step can be taken on it in that minute: table_request_step lapses it first.
create or replace function lore_private.lapse_table_requests()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id    uuid;
  v_count integer := 0;
begin
  for v_id in
    select q.id from public.reservation_requests q
    where q.status in ('requested', 'alternate_offered') and q.expires_at <= pg_catalog.now()
    order by q.expires_at
    for update skip locked
  loop
    if lore_private.table_request_step(v_id, 'expire', 'clock') is null then
      v_count := v_count + 1;
    end if;
  end loop;
  return v_count;
end $$;

revoke all on function lore_private.lapse_table_requests() from public, anon, authenticated;
