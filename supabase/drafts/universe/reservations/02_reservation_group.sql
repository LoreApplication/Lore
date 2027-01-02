-- DRAFT. Not a migration. Never apply. See docs/universe/reservations.md.
--
-- Group reservations: what changed on a reservation, and what each person has seen of it.
-- (Branch universe/reservations, behind LaunchFlags.reservationOnPlans, off in every build. Part 4.)
--
-- No new data type beyond 01_reservations.sql's: a change is the reservation's own time, party size
-- or status, before and after. What a person has seen is a number kept for that person alone.
--
-- What it stores:
--   reservation_changes   one row per change to a reservation's time, party size or status: the
--                         revision it made, what it was and what it became, who and when. Append-only:
--                         a trigger on public.reservations writes it, and no client role can insert,
--                         change or remove a row. Read by whoever may read the reservation.
--   reservation_seen      the newest revision each person has seen of each reservation, so a change is
--                         said once to each person ("Moved to 8:30 PM") and is then just the time.
--                         Readable only by the person it is about. Nobody, not the booker and not the
--                         plan's owner, can read who has or hasn't seen a change.
--
-- What it never stores (decision D3): anything from the confirmation that only the booker may have.
-- There is no column for it in any file here. See README.md, "What is never in this schema".
--
-- The rules (LoreCore's ReservationStoreRules and ReservationGroup mirror them):
--   - Only the booker changes or cancels, and only while it is booked and not over (12 hours after it
--     starts, as Reservation.isOver). A party of 1 to 50. A new time from a day ago to a year ahead.
--   - Every change bumps `revision` (01's reservations_touch) and appends one reservation_changes row.
--     A call that changes nothing is no change: no new revision and no row.
--   - What the booker did is nothing new to the booker: their seen revision moves with each change.
--   - Seen only ever moves forward, never past the reservation's own revision, and only for a
--     reservation the person can see. Marking one you can't see is a quiet nothing.
--   - A cancelled reservation stays on its plan, cancelled, for the plan's page to say so. The plan and
--     its stops are not touched here: the night can still happen.
--   - A block ends the blocked person's place on the plan (blocks_remove_plan_joins), and with it
--     their read of the reservation. The trigger here removes what that left behind: what each of the
--     two had seen of the other's reservations.
--   - Never anon.
--
-- Follows 01_reservations.sql, which it needs (reservations, lore_private.is_on_plan), and
-- 20261208091000_report_block.sql (blocks, lore_private.block_between).
-- Only creates its own objects. Safe to run again, when it is one day run.

create schema if not exists lore_private;

-- What changed ----------------------------------------------------------------------------------------
create table if not exists public.reservation_changes (
  reservation_id  uuid not null references public.reservations (id) on delete cascade,
  -- The revision this change made. The first is 2: revision 1 is the reservation as it was kept.
  revision        integer not null,
  kind            text not null,
  old_starts_at   timestamptz null,
  new_starts_at   timestamptz null,
  old_party_size  integer null,
  new_party_size  integer null,
  -- Always the booker in this draft. Kept as a column so a later rule can't hide who.
  changed_by      uuid null references public.users (id) on delete set null,
  changed_at      timestamptz not null default now(),
  constraint reservation_changes_pkey primary key (reservation_id, revision),
  constraint reservation_changes_kind check (kind in ('time', 'party_size', 'cancelled')),
  constraint reservation_changes_revision check (revision >= 2),
  -- A change says what it changed. A move that also resized is a 'time' change with both pairs set.
  constraint reservation_changes_says_what check (
    (kind = 'time' and old_starts_at is not null and new_starts_at is not null
       and new_starts_at <> old_starts_at)
    or (kind = 'party_size' and old_party_size is not null and new_party_size is not null
       and new_party_size <> old_party_size)
    or (kind = 'cancelled' and old_starts_at is not null)),
  constraint reservation_changes_party_sizes check (
    (old_party_size is null or old_party_size between 1 and 50)
    and (new_party_size is null or new_party_size between 1 and 50))
);

-- What each person has seen -----------------------------------------------------------------------------
create table if not exists public.reservation_seen (
  reservation_id  uuid not null references public.reservations (id) on delete cascade,
  user_id         uuid not null references public.users (id) on delete cascade,
  seen_revision   integer not null,
  seen_at         timestamptz not null default now(),
  constraint reservation_seen_pkey primary key (reservation_id, user_id),
  constraint reservation_seen_revision check (seen_revision >= 1)
);

create index if not exists reservation_seen_user_id_idx on public.reservation_seen (user_id);


-- Table privileges --------------------------------------------------------------------------------
-- Start from nothing, then hand back only reading. Every write goes through the trigger and the
-- functions below. Never anon.
revoke all on table public.reservation_changes from public, anon, authenticated;
revoke all on table public.reservation_seen from public, anon, authenticated;
grant select on table public.reservation_changes to authenticated;
grant select on table public.reservation_seen to authenticated;
grant all on table public.reservation_changes to service_role;
grant all on table public.reservation_seen to service_role;


-- Who may see a reservation -------------------------------------------------------------------------------
-- Its booker, or someone on the plan it is on. Never across a block, whichever way it runs: the block
-- already removed the join, and this says it again in case a join was ever left behind.
create or replace function lore_private.can_see_reservation(p_reservation uuid, p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_reservation is not null
     and p_user is not null
     and exists (
       select 1 from public.reservations r
       where r.id = p_reservation
         and (r.booked_by = p_user
              or (r.plan_id is not null
                  and lore_private.is_on_plan(r.plan_id, p_user)
                  and not lore_private.block_between(r.booked_by, p_user))));
$$;

revoke all on function lore_private.can_see_reservation(uuid, uuid) from public, anon, authenticated;


-- Row level security ----------------------------------------------------------------------------------
alter table public.reservation_changes enable row level security;
alter table public.reservation_seen enable row level security;

-- Whoever may read the reservation may read what changed on it. The sub-select runs under the
-- reader's own policies on public.reservations, so there is one rule for who that is, in 01.
drop policy if exists reservation_changes_select_visible on public.reservation_changes;
create policy reservation_changes_select_visible on public.reservation_changes
  for select to authenticated using (
    exists (select 1 from public.reservations r where r.id = reservation_id));

-- What you have seen is yours alone to read.
drop policy if exists reservation_seen_select_own on public.reservation_seen;
create policy reservation_seen_select_own on public.reservation_seen
  for select to authenticated using (user_id = (select auth.uid()));

-- No insert, update or delete policy on either table, and no privilege for one: see above.


-- Every change is written down, once ---------------------------------------------------------------------
-- After 01's reservations_touch has set the new revision. SECURITY DEFINER because no client role can
-- write either table. A new reservation is seen by its booker at revision 1, and each change the
-- booker makes is seen by the booker as it is made.
create or replace function lore_private.reservations_log_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' then
    if new.revision = old.revision then
      return null;
    end if;
    insert into public.reservation_changes
      (reservation_id, revision, kind, old_starts_at, new_starts_at, old_party_size, new_party_size, changed_by)
    values (
      new.id,
      new.revision,
      case when new.status = 'cancelled' and old.status <> 'cancelled' then 'cancelled'
           when new.starts_at is distinct from old.starts_at then 'time'
           else 'party_size' end,
      case when new.status = 'cancelled' and old.status <> 'cancelled' then old.starts_at
           when new.starts_at is distinct from old.starts_at then old.starts_at end,
      case when new.status = 'cancelled' and old.status <> 'cancelled' then null
           when new.starts_at is distinct from old.starts_at then new.starts_at end,
      case when new.party_size is distinct from old.party_size then old.party_size end,
      case when new.party_size is distinct from old.party_size then new.party_size end,
      auth.uid());
  end if;

  insert into public.reservation_seen (reservation_id, user_id, seen_revision)
  values (new.id, new.booked_by, new.revision)
  on conflict (reservation_id, user_id) do update
    set seen_revision = excluded.seen_revision, seen_at = now()
    where public.reservation_seen.seen_revision < excluded.seen_revision;
  return null;
end $$;

revoke all on function lore_private.reservations_log_change() from public, anon, authenticated;

drop trigger if exists reservations_log_change on public.reservations;
create trigger reservations_log_change
  after insert or update on public.reservations
  for each row execute function lore_private.reservations_log_change();


-- A reservation as one person's page needs it -------------------------------------------------------------
-- What public.plan_reservation (01) returns, with two things more: the revision this person has seen,
-- and the last change. Never anyone else's seen revision. It checks nothing itself: only the
-- functions below call it, after they have checked who is asking.
create or replace function lore_private.reservation_card(p_reservation uuid, p_user uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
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
           'is_mine', r.booked_by = p_user,
           'seen_revision', coalesce((select s.seen_revision from public.reservation_seen s
                                      where s.reservation_id = r.id and s.user_id = p_user), 0),
           'last_change', (select jsonb_build_object(
                                    'kind', c.kind,
                                    'revision', c.revision,
                                    'old_starts_at', c.old_starts_at,
                                    'new_starts_at', c.new_starts_at,
                                    'old_party_size', c.old_party_size,
                                    'new_party_size', c.new_party_size,
                                    'changed_at', c.changed_at)
                           from public.reservation_changes c
                           where c.reservation_id = r.id
                           order by c.revision desc
                           limit 1))
  from public.reservations r
  join public.users u on u.id = r.booked_by
  where r.id = p_reservation;
$$;

revoke all on function lore_private.reservation_card(uuid, uuid) from public, anon, authenticated;


-- public.change_reservation(p_reservation, p_starts_at, p_party_size) --------------------------------------
-- The booker's new time, new party size, or both. Lore can't change a booking made on one of the
-- sites: the booker changes it there first, then tells Lore, and this is the telling. Null for a
-- reservation that isn't the caller's, and the same null for one that doesn't exist. A call that
-- changes nothing returns the reservation as it is.
drop function if exists public.change_reservation(uuid, timestamptz, integer);
create function public.change_reservation(p_reservation uuid, p_starts_at timestamptz default null,
                                          p_party_size integer default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid   uuid := auth.uid();
  v_row   public.reservations;
  v_start timestamptz;
  v_party integer;
begin
  if v_uid is null or p_reservation is null then
    return null;
  end if;
  select * into v_row from public.reservations r
  where r.id = p_reservation and r.booked_by = v_uid
  for update;
  if not found then
    return null;
  end if;
  if v_row.status <> 'booked' or v_row.starts_at + interval '12 hours' <= now() then
    raise exception 'This reservation is over.' using errcode = '23514';
  end if;
  v_start := coalesce(p_starts_at, v_row.starts_at);
  v_party := coalesce(p_party_size, v_row.party_size);
  if v_party not between 1 and 50 then
    raise exception 'A table is for 1 to 50 people.' using errcode = '23514';
  end if;
  if v_start <> v_row.starts_at
     and (v_start < now() - interval '1 day' or v_start > now() + interval '365 days') then
    raise exception 'That time is too far away.' using errcode = '23514';
  end if;
  if v_start <> v_row.starts_at or v_party <> v_row.party_size then
    -- reservations_touch bumps the revision, and reservations_log_change writes the change down.
    update public.reservations r
    set starts_at = v_start, party_size = v_party
    where r.id = v_row.id;
  end if;
  return lore_private.reservation_card(v_row.id, v_uid);
end $$;

revoke all on function public.change_reservation(uuid, timestamptz, integer) from public, anon;
grant execute on function public.change_reservation(uuid, timestamptz, integer) to authenticated;


-- public.cancel_reservation(p_reservation) ------------------------------------------------------------------
-- The booker cancels. The row stays, cancelled, on its plan. Null for a reservation that isn't the
-- caller's or doesn't exist. Cancelling what is already cancelled or over is refused, as a change is.
drop function if exists public.cancel_reservation(uuid);
create function public.cancel_reservation(p_reservation uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.reservations;
begin
  if v_uid is null or p_reservation is null then
    return null;
  end if;
  select * into v_row from public.reservations r
  where r.id = p_reservation and r.booked_by = v_uid
  for update;
  if not found then
    return null;
  end if;
  if v_row.status <> 'booked' or v_row.starts_at + interval '12 hours' <= now() then
    raise exception 'This reservation is over.' using errcode = '23514';
  end if;
  update public.reservations r set status = 'cancelled' where r.id = v_row.id;
  return lore_private.reservation_card(v_row.id, v_uid);
end $$;

revoke all on function public.cancel_reservation(uuid) from public, anon;
grant execute on function public.cancel_reservation(uuid) to authenticated;


-- public.mark_reservation_seen(p_reservation, p_revision) ----------------------------------------------------
-- "You have opened it." Only forward, never past the reservation's own revision, and only for a
-- reservation the caller can see. Anything else is a quiet nothing, so it can't be used to find out
-- which reservations are real.
drop function if exists public.mark_reservation_seen(uuid, integer);
create function public.mark_reservation_seen(p_reservation uuid, p_revision integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid      uuid := auth.uid();
  v_revision integer;
begin
  if v_uid is null or p_reservation is null or p_revision is null or p_revision < 1 then
    return;
  end if;
  if not lore_private.can_see_reservation(p_reservation, v_uid) then
    return;
  end if;
  select r.revision into v_revision from public.reservations r where r.id = p_reservation;
  if not found then
    return;
  end if;
  insert into public.reservation_seen (reservation_id, user_id, seen_revision)
  values (p_reservation, v_uid, least(p_revision, v_revision))
  on conflict (reservation_id, user_id) do update
    set seen_revision = excluded.seen_revision, seen_at = now()
    where public.reservation_seen.seen_revision < excluded.seen_revision;
end $$;

revoke all on function public.mark_reservation_seen(uuid, integer) from public, anon;
grant execute on function public.mark_reservation_seen(uuid, integer) to authenticated;


-- public.my_reservations() -------------------------------------------------------------------------------------
-- Yours, and the ones on plans you are on, soonest first: each as lore_private.reservation_card
-- gives it, with your own seen revision and its last change. An empty list when there are none or
-- nobody is signed in.
drop function if exists public.my_reservations();
create function public.my_reservations()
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
  if v_uid is null then
    return '[]'::jsonb;
  end if;
  select coalesce(jsonb_agg(lore_private.reservation_card(x.id, v_uid) order by x.starts_at, x.id), '[]'::jsonb)
    into v_out
  from (select r.id, r.starts_at
        from public.reservations r
        where lore_private.can_see_reservation(r.id, v_uid)) x;
  return v_out;
end $$;

revoke all on function public.my_reservations() from public, anon;
grant execute on function public.my_reservations() to authenticated;


-- A block --------------------------------------------------------------------------------------------------------
-- blocks_remove_plan_joins already takes each one off the other's plans, so neither reads the other's
-- reservation any more. This removes what was left behind: what each had seen of the other's
-- reservations. Nothing of the blocked person stays attached to the blocker's table.
create or replace function lore_private.blocks_remove_reservation_seen()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.reservation_seen s
  using public.reservations r
  where r.id = s.reservation_id
    and ((r.booked_by = new.blocker_id and s.user_id = new.blocked_id)
      or (r.booked_by = new.blocked_id and s.user_id = new.blocker_id));
  return null;
end $$;

revoke all on function lore_private.blocks_remove_reservation_seen() from public, anon, authenticated;

drop trigger if exists blocks_remove_reservation_seen on public.blocks;
create trigger blocks_remove_reservation_seen
  after insert on public.blocks
  for each row execute function lore_private.blocks_remove_reservation_seen();
