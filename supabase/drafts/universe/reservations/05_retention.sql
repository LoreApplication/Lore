-- DRAFT. Not a migration. Never apply. See docs/universe/reservations.md.
--
-- The clean-up: a reservation, a request for a table and a set time are deleted 30 days after their
-- time. (Branch universe/reservations. Part 6.)
--
-- Follows 01 to 04 in this folder, in the style of 20261222120000_plan_expiry_cleanup.sql: one
-- SECURITY DEFINER function in lore_private that no client role can call, FOR UPDATE SKIP LOCKED so
-- two runs never wait for each other, and a count of what went.
--
-- NOT A PROMISE YET. docs/privacy-policy.md says how long each thing is kept, and it says nothing
-- about reservations because nothing is collected in this phase. Before this is a migration the
-- policy says "30 days after the reservation's time" in the same PR (decision D6), and this file's
-- one number and the policy's are the same number.
--
-- What goes, and when. "Its time" is a moment, not a date on anyone's phone:
--   reservation_requests      30 days after the latest time it was ever about: the time asked for,
--                             the bar's other time, or the table that stood. Whatever its status: a
--                             confirmed request never closes by itself, so it goes here. Its events go
--                             with it (reservation_request_events.request_id is on delete cascade).
--   reservations              30 days after starts_at, booked or cancelled. What changed on it and
--                             who has seen that go with it (reservation_changes and reservation_seen
--                             are on delete cascade). One that a request still points at waits for
--                             the request, so a request never loses its table while it is still here.
--   reservation_slots         30 days after ends_at, once no request points at it.
--   lore_private.desk_calls   counts older than the hour they are counted over. count_desk_call
--                             deletes a desk's old counts on that desk's next call, so a desk that
--                             stops calling would leave its last hour behind for good.
--
-- What it leaves alone:
--   venues                    the five request columns are the bar's settings, not anyone's history.
--   lore_private.venue_desks  a desk is closed by hand (close_venue_desk). Its row is a hash and a
--                             label, and the bar's link has to keep working.
--   lore_private.hourly_writes  owned by 20261222140000_rate_limits_and_scaling.sql.
--   Anything on a phone. The confirmation number and the manage link were never here to delete
--   (decision D3); the phone drops them itself when a table is cancelled or becomes a logged night.
--
-- How it would be run: once a day by pg_cron, scheduled the way 20261222120000_plan_expiry_cleanup.sql
-- schedules its own job (after the commit, and only where the server offers pg_cron). This draft
-- schedules nothing. Unlike plans it is not run on normal traffic: a day late on a 30 day rule is
-- inside what the policy would say, and a reservation being read should not pay for a sweep.
--
-- Safe to run again, when it is one day run.

create schema if not exists lore_private;

-- 01 and 03 already index reservations (starts_at) and reservation_requests (requested_for) for this.
create index if not exists reservation_slots_ends_at_idx on public.reservation_slots (ends_at);

-- Deletes what is past its 30 days and says how many of each went:
--   {"requests": 2, "reservations": 3, "slots": 1, "desk_calls": 40}
-- Requests first, so that the reservations and set times they point at are free to go in the same run.
create or replace function lore_private.clean_up_reservations()
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  -- The one number. docs/privacy-policy.md has to say the same.
  c_keep         constant interval := interval '30 days';
  -- The desk's counts are over an hour (04's count_desk_call).
  c_keep_calls   constant interval := interval '1 hour';
  v_before       constant timestamptz := pg_catalog.now() - c_keep;
  v_requests     integer;
  v_reservations integer;
  v_slots        integer;
  v_calls        integer;
begin
  -- requested_for is never null and never later than the latest of the three, so it narrows the
  -- search by its index before the three are compared.
  delete from public.reservation_requests q
  where q.id in (select o.id from public.reservation_requests o
                 where o.requested_for < v_before
                   and greatest(o.requested_for, o.offered_for, o.confirmed_for) < v_before
                 for update skip locked);
  get diagnostics v_requests = row_count;

  delete from public.reservations r
  where r.id in (select o.id from public.reservations o
                 where o.starts_at < v_before
                   and not exists (select 1 from public.reservation_requests q where q.reservation_id = o.id)
                 for update skip locked);
  get diagnostics v_reservations = row_count;

  delete from public.reservation_slots s
  where s.id in (select o.id from public.reservation_slots o
                 where o.ends_at < v_before
                   and not exists (select 1 from public.reservation_requests q where q.slot_id = o.id)
                 for update skip locked);
  get diagnostics v_slots = row_count;

  delete from lore_private.desk_calls c
  where c.minute < pg_catalog.date_trunc('minute', pg_catalog.now()) - c_keep_calls;
  get diagnostics v_calls = row_count;

  return pg_catalog.jsonb_build_object('requests', v_requests, 'reservations', v_reservations,
                                       'slots', v_slots, 'desk_calls', v_calls);
end $$;

-- It deletes everyone's old rows, so nobody signed in, and nobody signed out, may call it.
revoke all on function lore_private.clean_up_reservations() from public, anon, authenticated;

comment on function lore_private.clean_up_reservations() is
  'Deletes reservations, table requests and set times 30 days after their time, and a partner desk''s call counts after their hour. Returns how many of each. Not scheduled by this draft.';
