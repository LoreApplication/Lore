-- DRAFT. Not a migration. Never apply. See docs/universe/reservations.md.
--
-- supabase/drafts/universe/reservations/tests/retention.sql
--
-- A pgTAP draft for 05_retention.sql (and 01 to 04, which it stands on), in the style of
-- supabase/tests/plan_expiry_cleanup.sql: what is 30 days past its time goes, with everything that
-- hangs off it; what is 29 days past, or still to come, stays exactly as it was; a request's time is
-- the latest time it was ever about; a reservation or a set time that a request still points at
-- waits for the request; a desk's old counts go and its last hour stays; a second run finds nothing;
-- and no client role can call the clean-up.
--
-- NOT RUN. Nothing on this branch runs psql or supabase, and db-tests.yml does not read this folder.
-- It is here to be reviewed by reading, and to move to supabase/tests/ with the schema when a
-- database session turns the drafts into migrations (README.md, "What has to be true").
--
-- How it would run then: on a local stack or a branch DB, never live, as postgres, after every file
-- in supabase/migrations is applied there:
--     pg_prove -d "$DB_URL" supabase/tests/retention.sql
-- One transaction with throwaway users; the final ROLLBACK undoes everything.
--
-- Every row is made by hand, as postgres, with its time set where the test needs it: the guest's and
-- the desk's functions refuse a time in the past, which is the only kind the clean-up cares about.
--
-- People: a booked and asked. m is on a's plan and has seen a's table.
-- Bar 1 takes requests and has a desk.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(42);

-- Who and where -----------------------------------------------------------------------------------
create function pg_temp.u(p_who text) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000000fa' || (case p_who when 'a' then 1 else 2 end))::uuid;
$$;
-- A reservation's, a request's and a set time's id, by a number.
create function pg_temp.r(p_n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-8000-000000000fa' || p_n)::uuid;
$$;
create function pg_temp.q(p_n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-9000-000000000fa' || p_n)::uuid;
$$;
create function pg_temp.s(p_n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-c000-000000000fa' || p_n)::uuid;
$$;
-- So many days ago. Fixed for the whole transaction, as now() is.
create function pg_temp.ago(p_days numeric) returns timestamptz language sql stable as $$
  select now() - p_days * interval '1 day';
$$;

insert into auth.users (id, email) values
  (pg_temp.u('a'), 'keep-a@test.local'), (pg_temp.u('m'), 'keep-m@test.local');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'KEEP-TEST'
from auth.users u
where u.email like 'keep-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  (pg_temp.u('a'), 'test_keep_a', 'Ben'), (pg_temp.u('m'), 'test_keep_m', 'Sam')
  on conflict (id) do nothing;

insert into public.venues (id, name, latitude, longitude, logo_path, photo_paths, hours, permission_signed_on, is_active)
values ('00000000-0000-4000-d000-000000000fa1', 'Juniper Room', 40.7336, -74.0027,
        '00000000-0000-4000-d000-000000000fa1/logo.png',
        array(select '00000000-0000-4000-d000-000000000fa1/' || i || '.jpg' from generate_series(1, 5) i),
        array['Every day, 5 PM to 2 AM'], current_date, true);
update public.venues set takes_requests = true, request_opens_at = 0, request_closes_at = 1440,
                         request_largest_party = 10, request_time_zone = 'America/New_York'
where id = '00000000-0000-4000-d000-000000000fa1';

-- Reservations ------------------------------------------------------------------------------------
--   1  31 days ago, booked, moved once, seen by m   goes, with its change and both people's "seen"
--   2  40 days ago, cancelled                         goes
--   3  29 days ago, booked                            stays
--   4  in 2 days, booked                              stays
--   5  5 days ago, cancelled                          stays
--   6  35 days ago, the table of request 1            goes in the same run as request 1
--   7  31 days ago, the table of request 4            waits for request 4
insert into public.reservations (id, booked_by, provider, venue_name, starts_at, party_size) values
  (pg_temp.r(1), pg_temp.u('a'), 'resy', 'Carbone', pg_temp.ago(32), 4),
  (pg_temp.r(2), pg_temp.u('a'), 'opentable', 'Gramercy Tavern', pg_temp.ago(40), 2),
  (pg_temp.r(3), pg_temp.u('a'), 'sevenrooms', 'Dante', pg_temp.ago(29), 6),
  (pg_temp.r(4), pg_temp.u('a'), 'tock', 'Atomix', pg_temp.ago(-2), 2),
  (pg_temp.r(5), pg_temp.u('a'), 'resy', 'Carbone', pg_temp.ago(5), 4),
  (pg_temp.r(6), pg_temp.u('a'), 'lore', 'Juniper Room', pg_temp.ago(35), 6),
  (pg_temp.r(7), pg_temp.u('a'), 'lore', 'Juniper Room', pg_temp.ago(31), 2);
-- 02's trigger writes the change down, and 01's sets the time of a cancellation.
update public.reservations set starts_at = pg_temp.ago(31) where id = pg_temp.r(1);
update public.reservations set status = 'cancelled' where id in (pg_temp.r(2), pg_temp.r(5));
insert into public.reservation_seen (reservation_id, user_id, seen_revision) values
  (pg_temp.r(1), pg_temp.u('m'), 2), (pg_temp.r(3), pg_temp.u('m'), 1);

-- Set times ---------------------------------------------------------------------------------------
--   1  ended 33 days ago, request 3 was for it        goes in the same run as request 3
--   2  ended 31 days ago, request 4 points at it      waits for request 4
--   3  ends in 4 days                                 stays
insert into public.reservation_slots (id, venue_id, label, starts_at, ends_at, largest_party) values
  (pg_temp.s(1), '00000000-0000-4000-d000-000000000fa1', 'West Village crawl, stop 2',
   pg_temp.ago(33) - interval '45 minutes', pg_temp.ago(33), 8),
  (pg_temp.s(2), '00000000-0000-4000-d000-000000000fa1', 'East Village crawl, stop 1',
   pg_temp.ago(31) - interval '45 minutes', pg_temp.ago(31), 8),
  (pg_temp.s(3), '00000000-0000-4000-d000-000000000fa1', 'West Village crawl, stop 2',
   pg_temp.ago(-4) - interval '45 minutes', pg_temp.ago(-4), 8);

-- Requests ----------------------------------------------------------------------------------------
--   1  confirmed for 35 days ago, its table is reservation 6     goes
--   2  lapsed, asked for 45 days ago, three steps                goes, with its steps
--   3  confirmed for a set time 33 days ago                      goes
--   4  a table 31 days ago still stands on it, and a change is asked for 10 days ago: its latest
--      time is 10 days ago                                       stays, and keeps 7 and set time 2
--      (Made by hand to hold both. The guest's function would refuse a time outside the set time.)
--   5  asked for 31 days ago, the bar offered 29 days ago        stays: the offer is its latest time
--   6  asked for 3 days from now                                 stays
insert into public.reservation_requests
  (id, venue_id, slot_id, requested_by, first_name, party_size, requested_for, offered_for, status, revision,
   expires_at, confirmed_for, confirmed_party, reservation_id)
values
  (pg_temp.q(1), '00000000-0000-4000-d000-000000000fa1', null, pg_temp.u('a'), 'Ben', 6, pg_temp.ago(35), null,
   'confirmed', 2, pg_temp.ago(36), pg_temp.ago(35), 6, pg_temp.r(6)),
  (pg_temp.q(2), '00000000-0000-4000-d000-000000000fa1', null, pg_temp.u('a'), 'Ben', 4, pg_temp.ago(45), null,
   'expired', 3, pg_temp.ago(46), null, null, null),
  (pg_temp.q(3), '00000000-0000-4000-d000-000000000fa1', pg_temp.s(1), pg_temp.u('a'), 'Ben', 8,
   pg_temp.ago(33) - interval '30 minutes', null, 'confirmed', 2, pg_temp.ago(34),
   pg_temp.ago(33) - interval '30 minutes', 8, null),
  (pg_temp.q(4), '00000000-0000-4000-d000-000000000fa1', pg_temp.s(2), pg_temp.u('a'), 'Ben', 2, pg_temp.ago(10), null,
   'requested', 3, pg_temp.ago(11), pg_temp.ago(31), 2, pg_temp.r(7)),
  (pg_temp.q(5), '00000000-0000-4000-d000-000000000fa1', null, pg_temp.u('a'), 'Ben', 2, pg_temp.ago(31), pg_temp.ago(29),
   'alternate_offered', 2, pg_temp.ago(32), null, null, null),
  (pg_temp.q(6), '00000000-0000-4000-d000-000000000fa1', null, pg_temp.u('a'), 'Ben', 5, pg_temp.ago(-3), null,
   'requested', 1, pg_temp.ago(-1), null, null, null);
insert into public.reservation_request_events (request_id, revision, status, side, for_time, party_size) values
  (pg_temp.q(1), 1, 'requested', 'guest', pg_temp.ago(35), 6), (pg_temp.q(1), 2, 'confirmed', 'venue', null, null),
  (pg_temp.q(2), 1, 'requested', 'guest', pg_temp.ago(45), 4), (pg_temp.q(2), 2, 'alternate_offered', 'venue', pg_temp.ago(45), null),
  (pg_temp.q(2), 3, 'expired', 'clock', null, null),
  (pg_temp.q(6), 1, 'requested', 'guest', pg_temp.ago(-3), 5);

-- The desk's counts ---------------------------------------------------------------------------------
-- Three hours old and 61 minutes old go. An hour old to the minute, and this minute's, are still
-- inside the hour that count_desk_call counts over, and stay.
select set_config('test.desk', lore_private.open_venue_desk('00000000-0000-4000-d000-000000000fa1'), true);
insert into lore_private.desk_calls (desk_id, kind, minute, calls)
select d.id, 'reads', date_trunc('minute', now()) - x.back, x.calls
from lore_private.venue_desks d,
     (values (interval '3 hours', 40), (interval '61 minutes', 1), (interval '1 hour', 5), (interval '0', 2)) as x(back, calls)
where d.venue_id = '00000000-0000-4000-d000-000000000fa1';

-- 0. Shape (8) --------------------------------------------------------------------------------------
select has_function('lore_private', 'clean_up_reservations', '0: clean_up_reservations() exists, out of the app''s reach');
select function_returns('lore_private', 'clean_up_reservations', 'jsonb', '0: and says what went');
select is((select prosecdef from pg_proc where oid = 'lore_private.clean_up_reservations()'::regprocedure), true,
          '0: it is security definer: it deletes everyone''s old rows');
select ok(not has_function_privilege('anon', 'lore_private.clean_up_reservations()', 'execute'),
          '0: a signed-out visitor can''t call it');
select ok(not has_function_privilege('authenticated', 'lore_private.clean_up_reservations()', 'execute'),
          '0: nor can the app');
select ok(not has_function_privilege('service_role', 'lore_private.clean_up_reservations()', 'execute'),
          '0: nor an Edge Function: only the database''s own job runs it');
select has_index('public', 'reservation_slots', 'reservation_slots_ends_at_idx', '0: set times are indexed by when they end');

-- The app can't reach it by name either.
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', pg_temp.u('a')), true);
set local role authenticated;
select throws_ok('select lore_private.clean_up_reservations()', '42501', null, '0: called as the app, it is refused');
reset role;
select set_config('request.jwt.claims', '', true);

-- 1. Before (5) -------------------------------------------------------------------------------------
select is((select count(*)::int from public.reservations where booked_by = pg_temp.u('a')), 7, '1: seven reservations');
select is((select count(*)::int from public.reservation_changes c where c.reservation_id = pg_temp.r(1)), 1,
          '1: the move was written down');
select is((select count(*)::int from public.reservation_seen s where s.reservation_id = pg_temp.r(1)), 2,
          '1: and the booker and m have each seen the table');
select is((select count(*)::int from public.reservation_requests where requested_by = pg_temp.u('a')), 6, '1: six requests');
select is((select count(*)::int from lore_private.desk_calls), 4, '1: four counts');

-- 2. The run (1) ------------------------------------------------------------------------------------
select is(lore_private.clean_up_reservations(),
          '{"requests": 3, "reservations": 3, "slots": 1, "desk_calls": 2}'::jsonb,
          '2: it says what went');

-- 3. Reservations (8) -------------------------------------------------------------------------------
select is((select array_agg(r.id order by r.id) from public.reservations r where r.booked_by = pg_temp.u('a')),
          array[pg_temp.r(3), pg_temp.r(4), pg_temp.r(5), pg_temp.r(7)],
          '3: the three that were 30 days past and free to go are gone, and no other');
select is((select count(*)::int from public.reservation_changes c where c.reservation_id = pg_temp.r(1)), 0,
          '3: a reservation''s changes go with it');
select is((select count(*)::int from public.reservation_seen s where s.reservation_id = pg_temp.r(1)), 0,
          '3: and who had seen them');
select is((select count(*)::int from public.reservation_changes c where c.reservation_id = pg_temp.r(5)), 1,
          '3: a cancellation 5 days old keeps its change');
select is((select s.seen_revision from public.reservation_seen s
           where s.reservation_id = pg_temp.r(3) and s.user_id = pg_temp.u('m')), 1,
          '3: 29 days is not 30: the table and what m saw of it are as they were');
select is((select r.status from public.reservations r where r.id = pg_temp.r(4)), 'booked', '3: a table to come is untouched');
select is((select r.starts_at from public.reservations r where r.id = pg_temp.r(7)), pg_temp.ago(31),
          '3: a table a request still points at waits for the request');
select is((select count(*)::int from public.users u where u.id in (pg_temp.u('a'), pg_temp.u('m'))), 2,
          '3: nobody''s account is touched');

-- 4. Requests (7) -----------------------------------------------------------------------------------
select is((select array_agg(q.id order by q.id) from public.reservation_requests q where q.requested_by = pg_temp.u('a')),
          array[pg_temp.q(4), pg_temp.q(5), pg_temp.q(6)],
          '4: the three that were 30 days past their latest time are gone, and no other');
select is((select count(*)::int from public.reservation_request_events e where e.request_id in (pg_temp.q(1), pg_temp.q(2))), 0,
          '4: a request''s steps go with it');
select is((select count(*)::int from public.reservation_request_events e where e.request_id = pg_temp.q(6)), 1,
          '4: a request to come keeps its own');
select is((select q.status from public.reservation_requests q where q.id = pg_temp.q(5)), 'alternate_offered',
          '4: asked for 31 days ago, offered 29 days ago: it stays, exactly as it stood');
select is((select q.reservation_id from public.reservation_requests q where q.id = pg_temp.q(4)), pg_temp.r(7),
          '4: a request that stays keeps its table');
select is((select q.slot_id from public.reservation_requests q where q.id = pg_temp.q(4)), pg_temp.s(2),
          '4: and its set time');
select is((select q.status from public.reservation_requests q where q.id = pg_temp.q(6)), 'requested',
          '4: the clean-up is not the clock: a request still waiting is left waiting');

-- 5. Set times and the desk (6) -----------------------------------------------------------------------
select is((select array_agg(s.id order by s.id) from public.reservation_slots s
           where s.venue_id = '00000000-0000-4000-d000-000000000fa1'),
          array[pg_temp.s(2), pg_temp.s(3)], '5: the set time that ended 33 days ago is gone, and no other');
select is((select array_agg(c.calls order by c.calls) from lore_private.desk_calls c), array[2, 5],
          '5: the desk''s counts from before its last hour are gone');
select is((select count(*)::int from lore_private.venue_desks d where d.venue_id = '00000000-0000-4000-d000-000000000fa1'
             and d.revoked_at is null), 1, '5: the desk itself is still open');
select is((select v.takes_requests from public.venues v where v.id = '00000000-0000-4000-d000-000000000fa1'), true,
          '5: and the bar''s settings are as they were');
select is(public.desk_requests(current_setting('test.desk')) -> 'ok', 'true'::jsonb, '5: its link still opens');
select is((select array_agg((r ->> 'id')::uuid order by r ->> 'id') from jsonb_array_elements(public.desk_requests(current_setting('test.desk')) -> 'requests') r),
          array[pg_temp.q(6)], '5: on the one request whose evening is still to come');

-- 6. Again, and later (7) -----------------------------------------------------------------------------
select is(lore_private.clean_up_reservations() - 'desk_calls',
          '{"requests": 0, "reservations": 0, "slots": 0}'::jsonb, '6: a second run finds nothing');
-- The change on request 4 was for a time that is now 30 days past too.
update public.reservation_requests set requested_for = pg_temp.ago(30.5) where id = pg_temp.q(4);
select is(lore_private.clean_up_reservations() - 'desk_calls',
          '{"requests": 1, "reservations": 1, "slots": 1}'::jsonb,
          '6: once its request is past, the request, its table and its set time go together');
select is((select count(*)::int from public.reservations r where r.id = pg_temp.r(7)), 0, '6: the table');
select is((select count(*)::int from public.reservation_slots s where s.id = pg_temp.s(2)), 0, '6: the set time');
-- Exactly 30 days is not yet past 30 days; a moment more is.
update public.reservations set starts_at = pg_temp.ago(30) where id = pg_temp.r(3);
select is(lore_private.clean_up_reservations() -> 'reservations', '0'::jsonb, '6: 30 days to the moment stays');
update public.reservations set starts_at = pg_temp.ago(30) - interval '1 second' where id = pg_temp.r(3);
select is(lore_private.clean_up_reservations() -> 'reservations', '1'::jsonb, '6: a second more and it goes');
select is((select count(*)::int from public.reservations r where r.booked_by = pg_temp.u('a')), 2,
          '6: what is left is the table to come and the cancellation from 5 days ago');

select * from finish();
rollback;
