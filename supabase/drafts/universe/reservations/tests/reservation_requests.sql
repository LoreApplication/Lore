-- DRAFT. Not a migration. Never apply. See docs/universe/reservations.md.
--
-- supabase/drafts/universe/reservations/tests/reservation_requests.sql
--
-- A pgTAP draft for 03_reservation_requests.sql (and the parts of 01 and 02 it stands on), in the
-- style of supabase/tests/plan_joins.sql: what can be asked of a partner bar and what can't; who reads
-- a request (its asker, all of it; the people on its plan, where it stands and never the note to the
-- bar; nobody else, nothing); that no client role writes a request directly; every cell of the
-- transition table of section 12, for each side; that a confirmed table is kept while a change is
-- asked for; that the table that stands is a reservation on the plan; the clock; a block; the cap.
--
-- NOT RUN. Nothing on this branch runs psql or supabase, and db-tests.yml does not read this folder.
-- It is here to be reviewed by reading, and to move to supabase/tests/ with the schema when a
-- database session turns the drafts into migrations (README.md, "What has to be true").
--
-- How it would run then: on a local stack or a branch DB, never live, as postgres, after every file
-- in supabase/migrations is applied there:
--     pg_prove -d "$DB_URL" supabase/tests/reservation_requests.sql
-- One transaction with throwaway users; the final ROLLBACK undoes everything.
--
-- People: a asks and owns the plan. m and k are on the plan. s is on nothing. a blocks k near the end.
-- Bars: 1 takes requests all day, for up to 10. 2 takes them from 5 to 6 PM in New York. 3 has a
-- page and takes none.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(188);

-- Who and where -----------------------------------------------------------------------------------
create function pg_temp.u(p_who text) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000000f8' || (case p_who when 'a' then 1 when 'm' then 2 when 's' then 3 else 4 end))::uuid;
$$;
create function pg_temp.v(p_n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-d000-000000000f8' || p_n)::uuid;
$$;

insert into auth.users (id, email) values
  (pg_temp.u('a'), 'resq-a@test.local'), (pg_temp.u('m'), 'resq-m@test.local'),
  (pg_temp.u('s'), 'resq-s@test.local'), (pg_temp.u('k'), 'resq-k@test.local');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'RESQ-TEST'
from auth.users u
where u.email like 'resq-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  (pg_temp.u('a'), 'test_resq_a', 'Ben Askerson'), (pg_temp.u('m'), 'test_resq_m', 'Sam'),
  (pg_temp.u('s'), 'test_resq_s', 'Sol'), (pg_temp.u('k'), 'test_resq_k', 'Kit')
  on conflict (id) do nothing;

-- a's plan, with m and k on it, made as postgres.
insert into public.night_plans (id, user_id, title, stops, share_token, created_at, expires_at) values
  ('00000000-0000-4000-b000-000000000f81', pg_temp.u('a'), 'Thursday at Juniper Room',
   '[{"name":"Juniper Room"}]', 'ffffffffffffffffffffffffffffff81', now(), now() + interval '5 days');
insert into public.plan_joins (plan_id, user_id) values
  ('00000000-0000-4000-b000-000000000f81', pg_temp.u('m')),
  ('00000000-0000-4000-b000-000000000f81', pg_temp.u('k'));

-- Three bars with live pages (as supabase/tests/venue_pages.sql makes one), then what each takes.
insert into public.venues (id, name, latitude, longitude, logo_path, photo_paths, hours, permission_signed_on, is_active)
select pg_temp.v(n), x.nm, 40.7336 + n, -74.0027, pg_temp.v(n) || '/logo.png',
       array(select pg_temp.v(n) || '/' || i || '.jpg' from generate_series(1, 5) i), array['Every day, 5 PM to 2 AM'],
       current_date, true
from (values (1, 'Juniper Room'), (2, 'Low Tide'), (3, 'Paper Lantern')) as x(n, nm);
update public.venues set takes_requests = true, request_opens_at = 0, request_closes_at = 1440,
                         request_largest_party = 10, request_time_zone = 'America/New_York'
where id = pg_temp.v(1);
update public.venues set takes_requests = true, request_opens_at = 1020, request_closes_at = 1080,
                         request_largest_party = 8, request_time_zone = 'America/New_York'
where id = pg_temp.v(2);

-- A set time at bar 1, three days out, for up to 8.
insert into public.reservation_slots (id, venue_id, label, starts_at, ends_at, largest_party) values
  ('00000000-0000-4000-c000-000000000f81', pg_temp.v(1), 'West Village crawl, stop 2',
   now() + interval '3 days', now() + interval '3 days 45 minutes', 8);

-- The tests below make many requests. The cap has its own section at the end.
update public.algo_params set value = 100000 where key = 'hourly_cap_table_requests';

-- Helpers -----------------------------------------------------------------------------------------
-- Every helper here is called as postgres. Nothing inside a "set local role authenticated" block
-- below calls a pg_temp function: the app's role is given only what the app has.
-- The time every test asks for unless it says otherwise.
create function pg_temp.t(p_more interval default '0') returns timestamptz language sql stable as $$
  select now() + interval '3 days' + p_more;
$$;

-- A new ask, as p_who. The whole answer.
create function pg_temp.ask(p_who text, p_venue integer, p_for timestamptz, p_party integer default 6,
                            p_name text default 'Ben', p_note text default null, p_plan uuid default null,
                            p_slot uuid default null)
returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', pg_temp.u(p_who)), true);
  set local role authenticated;
  v := public.request_table(pg_temp.v(p_venue), p_for, p_party, p_name, p_note, p_plan, p_slot);
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;

-- How an ask went: 'ok', or the problem.
create function pg_temp.went(p_answer jsonb) returns text language sql immutable as $$
  select case when p_answer is null then null when (p_answer ->> 'ok')::boolean then 'ok' else p_answer ->> 'problem' end;
$$;

-- A guest's step, as p_who.
create function pg_temp.guest(p_who text, p_request uuid, p_action text, p_time timestamptz default null,
                              p_party integer default null)
returns text language plpgsql as $$
declare v jsonb;
begin
  perform set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', pg_temp.u(p_who)), true);
  set local role authenticated;
  v := public.answer_table_request(p_request, p_action, p_time, p_party);
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return pg_temp.went(v);
end $$;

-- A fresh request by a, at bar 1, on no plan, brought to p_state through the rules themselves.
create function pg_temp.fresh(p_state text) returns uuid language plpgsql as $$
declare v_id uuid;
begin
  v_id := (pg_temp.ask('a', 1, pg_temp.t()) -> 'request' ->> 'id')::uuid;
  if p_state = 'confirmed' then
    perform lore_private.table_request_step(v_id, 'confirm', 'venue');
  elsif p_state = 'alternate_offered' then
    perform lore_private.table_request_step(v_id, 'offer', 'venue', pg_temp.t('15 minutes'), null, 'The back booth is free then.');
  elsif p_state = 'cant_do' then
    perform lore_private.table_request_step(v_id, 'cant_do', 'venue');
  elsif p_state = 'withdrawn' then
    perform lore_private.table_request_step(v_id, 'withdraw', 'guest');
  elsif p_state = 'cancelled_by_venue' then
    perform lore_private.table_request_step(v_id, 'confirm', 'venue');
    perform lore_private.table_request_step(v_id, 'cancel', 'venue');
  elsif p_state = 'expired' then
    update public.reservation_requests set expires_at = now() - interval '1 minute' where id = v_id;
    perform lore_private.table_request_step(v_id, 'expire', 'clock');
  end if;
  return v_id;
end $$;

-- One cell of the table: a fresh request in p_state, then p_action by p_side (its own side unless one
-- is given). 'ok: <the status it came to>', or why it was refused. The clock's step is tried when due.
create function pg_temp.cell(p_state text, p_action text, p_side text default null) returns text language plpgsql as $$
declare
  v_id      uuid := pg_temp.fresh(p_state);
  v_side    text := coalesce(p_side, case when p_action in ('confirm', 'offer', 'cant_do', 'cancel') then 'venue'
                                          when p_action = 'expire' then 'clock' else 'guest' end);
  v_problem text;
begin
  if p_action = 'expire' then
    update public.reservation_requests set expires_at = now() - interval '1 minute'
    where id = v_id and status in ('requested', 'alternate_offered');
  end if;
  v_problem := lore_private.table_request_step(
    v_id, p_action, v_side,
    case p_action when 'offer' then pg_temp.t('30 minutes') when 'ask_to_change' then pg_temp.t('1 hour') end);
  return coalesce(v_problem, 'ok: ' || (select status from public.reservation_requests where id = v_id));
end $$;

create function pg_temp.req(p_id uuid) returns public.reservation_requests language sql stable as $$
  select * from public.reservation_requests where id = p_id;
$$;

-- 0. Shape (17) -------------------------------------------------------------------------------------
select has_table('public', 'reservation_requests', '0: reservation_requests exists');
select has_table('public', 'reservation_request_events', '0: reservation_request_events exists');
select has_table('public', 'reservation_slots', '0: reservation_slots exists');
select has_column('public', 'venues', 'takes_requests', '0: a venue says whether it takes requests');
select is((select column_default from information_schema.columns
           where table_schema = 'public' and table_name = 'venues' and column_name = 'takes_requests'),
          'false', '0: and by default it does not');
select is((select relrowsecurity from pg_class where oid = 'public.reservation_requests'::regclass), true,
          '0: row level security is on for reservation_requests');
select is((select relrowsecurity from pg_class where oid = 'public.reservation_request_events'::regclass), true,
          '0: row level security is on for reservation_request_events');
select is((select relrowsecurity from pg_class where oid = 'public.reservation_slots'::regclass), true,
          '0: row level security is on for reservation_slots');
select has_function('public', 'request_table',
                    array['uuid', 'timestamp with time zone', 'integer', 'text', 'text', 'uuid', 'uuid'],
                    '0: request_table exists');
select has_function('public', 'answer_table_request', array['uuid', 'text', 'timestamp with time zone', 'integer'],
                    '0: answer_table_request exists');
select has_function('public', 'plan_table_request', array['uuid'], '0: plan_table_request(uuid) exists');
select has_function('public', 'my_table_requests', '0: my_table_requests() exists');
-- Decision D3: nothing from a confirmation is a column anywhere.
select is((select count(*)::int from information_schema.columns
           where table_schema = 'public'
             and table_name in ('reservation_requests', 'reservation_request_events', 'reservation_slots')
             and column_name ~ '(confirmation|manage|booking)'),
          0, '0: no table here has a column for a number, a manage link or a name on a booking');
select ok(not has_table_privilege('anon', 'public.reservation_requests', 'select')
          and not has_table_privilege('anon', 'public.reservation_request_events', 'select')
          and not has_table_privilege('anon', 'public.reservation_slots', 'select'),
          '0: a signed-out visitor reads none of the tables');
select ok(not has_function_privilege('anon', 'public.request_table(uuid, timestamptz, integer, text, text, uuid, uuid)', 'execute')
          and not has_function_privilege('anon', 'public.answer_table_request(uuid, text, timestamptz, integer)', 'execute')
          and not has_function_privilege('anon', 'public.plan_table_request(uuid)', 'execute')
          and not has_function_privilege('anon', 'public.my_table_requests()', 'execute'),
          '0: a signed-out visitor calls none of the functions');
select ok(not has_table_privilege('authenticated', 'public.reservation_requests', 'insert')
          and not has_table_privilege('authenticated', 'public.reservation_requests', 'update')
          and not has_table_privilege('authenticated', 'public.reservation_requests', 'delete')
          and not has_table_privilege('authenticated', 'public.reservation_request_events', 'insert')
          and not has_table_privilege('authenticated', 'public.reservation_request_events', 'update')
          and not has_table_privilege('authenticated', 'public.reservation_request_events', 'delete'),
          '0: the app writes neither table directly');
select ok(not has_function_privilege('authenticated', 'lore_private.table_request_step(uuid, text, text, timestamptz, integer, text)', 'execute')
          and not has_function_privilege('authenticated', 'lore_private.lapse_table_requests()', 'execute'),
          '0: and cannot take a step as the bar or as the clock');

-- 1. What can't be asked (14) ---------------------------------------------------------------------
select is(pg_temp.went(pg_temp.ask('a', 1, pg_temp.t(), 0)), 'party', '1: a party of none');
select is(pg_temp.went(pg_temp.ask('a', 1, pg_temp.t(), 51)), 'party', '1: a party of 51');
select is(pg_temp.went(pg_temp.ask('a', 1, pg_temp.t(), 11)), 'party_too_large', '1: more than the bar''s largest party');
select is(pg_temp.went(pg_temp.ask('a', 1, now() + interval '2 hours')), 'too_soon', '1: two hours away is too close to ask');
select is(pg_temp.went(pg_temp.ask('a', 1, now() - interval '1 hour')), 'too_soon', '1: so is a time that has been');
select is(pg_temp.went(pg_temp.ask('a', 1, now() + interval '61 days')), 'too_far', '1: further ahead than a bar is asked');
select is(pg_temp.went(pg_temp.ask('a', 3, pg_temp.t())), 'not_taking', '1: a bar that takes no requests');
select is(pg_temp.went(pg_temp.ask('a', 9, pg_temp.t())), 'not_found', '1: a bar that doesn''t exist');
select is(pg_temp.went(pg_temp.ask('a', 1, pg_temp.t(), 6, '   ')), 'no_name', '1: a table needs a first name');
-- Bar 2 takes tables from 5 to 6 PM in New York.
select is(pg_temp.went(pg_temp.ask('a', 2, ((now() at time zone 'America/New_York')::date + 3 + time '12:00') at time zone 'America/New_York')),
          'outside_hours', '1: noon is outside bar 2''s hours');
select is(pg_temp.went(pg_temp.ask('a', 2, ((now() at time zone 'America/New_York')::date + 3 + time '18:00') at time zone 'America/New_York')),
          'outside_hours', '1: so is the minute it closes');
select is(pg_temp.went(pg_temp.ask('a', 2, ((now() at time zone 'America/New_York')::date + 3 + time '17:30') at time zone 'America/New_York')),
          'ok', '1: and 5:30 PM is inside them');
select is(pg_temp.went(pg_temp.ask('m', 1, pg_temp.t(), 6, 'Sam', null, '00000000-0000-4000-b000-000000000f81')),
          'not_found', '1: only a plan''s owner asks for a table for it');
select is((select count(*)::int from public.reservation_requests), 1, '1: nothing that was refused was kept');

-- 2. An ask (13) -------------------------------------------------------------------------------------
select set_config('test.req', (pg_temp.ask('a', 1, pg_temp.t(), 6, '  Ben   Askerson ', '  A birthday, nothing fancy. ',
                                           '00000000-0000-4000-b000-000000000f81') -> 'request' ->> 'id'), true);
select isnt(current_setting('test.req'), '', '2: a asks bar 1 for a table for the plan');
select is((pg_temp.req(current_setting('test.req')::uuid)).status, 'requested', '2: it is waiting on the bar');
select is((pg_temp.req(current_setting('test.req')::uuid)).first_name, 'Ben',
          '2: the bar is given the first word of the name and no more');
select is((pg_temp.req(current_setting('test.req')::uuid)).note, 'A birthday, nothing fancy.', '2: the note is trimmed');
select is((pg_temp.req(current_setting('test.req')::uuid)).revision, 1, '2: at revision 1');
select is((pg_temp.req(current_setting('test.req')::uuid)).expires_at, now() + interval '24 hours',
          '2: it lapses a day on, which comes before two hours ahead of the table');
select is((select count(*)::int from public.reservation_request_events
           where request_id = current_setting('test.req')::uuid and revision = 1 and status = 'requested' and side = 'guest'),
          1, '2: its first step is written down');
select is((pg_temp.req((pg_temp.ask('a', 1, now() + interval '5 hours') -> 'request' ->> 'id')::uuid)).expires_at,
          now() + interval '3 hours', '2: asked on the day, it lapses two hours before the table');
select is(pg_temp.went(pg_temp.ask('a', 1, pg_temp.t('1 hour'), 4, 'Ben', null, '00000000-0000-4000-b000-000000000f81')),
          'not_now', '2: a plan has one ask out at a time');
-- A set time.
select is(pg_temp.went(pg_temp.ask('a', 1, pg_temp.t(), 9, 'Ben', null, null, '00000000-0000-4000-c000-000000000f81')),
          'party_too_large', '2: a set time has its own largest party');
select is(pg_temp.went(pg_temp.ask('a', 1, pg_temp.t('45 minutes'), 8, 'Ben', null, null, '00000000-0000-4000-c000-000000000f81')),
          'outside_slot', '2: and its own window');
select is(pg_temp.went(pg_temp.ask('a', 2, pg_temp.t(), 8, 'Ben', null, null, '00000000-0000-4000-c000-000000000f81')),
          'outside_slot', '2: and is one bar''s alone');
select is(pg_temp.went(pg_temp.ask('a', 1, pg_temp.t('10 minutes'), 8, 'Ben', null, null, '00000000-0000-4000-c000-000000000f81')),
          'ok', '2: inside all three, it is asked');

-- 3. Who reads it (17) ---------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', pg_temp.u('a')), true);
set local role authenticated;
select is((select count(*)::int from public.reservation_requests where id = current_setting('test.req')::uuid),
          1, '3: a reads the request');
select is((select count(*)::int from public.reservation_request_events where request_id = current_setting('test.req')::uuid),
          1, '3: and its steps');
select is(public.plan_table_request('00000000-0000-4000-b000-000000000f81') ->> 'note', 'A birthday, nothing fancy.',
          '3: a''s own card has the note a wrote');
select is(public.plan_table_request('00000000-0000-4000-b000-000000000f81') ->> 'is_mine', 'true', '3: and says it is a''s');
select ok(jsonb_array_length(public.my_table_requests()) >= 1, '3: it is in a''s list');
reset role;

select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', pg_temp.u('m')), true);
set local role authenticated;
select is((select count(*)::int from public.reservation_requests), 0, '3: m, on the plan, reads no request row');
select is((select count(*)::int from public.reservation_request_events), 0, '3: and no steps');
select is(public.plan_table_request('00000000-0000-4000-b000-000000000f81') ->> 'status', 'requested',
          '3: m reads where the ask on the plan stands');
select is(public.plan_table_request('00000000-0000-4000-b000-000000000f81') ->> 'asked_by_name', 'Ben Askerson',
          '3: and who asked');
select is((select array_agg(k order by k) from jsonb_object_keys(public.plan_table_request('00000000-0000-4000-b000-000000000f81')) k),
          array['asked_by_name', 'id', 'is_mine', 'offered_for', 'party_size', 'plan_id', 'requested_for', 'revision',
                'status', 'venue_id', 'venue_name', 'venue_note'],
          '3: m gets the card and nothing more');
select ok(public.plan_table_request('00000000-0000-4000-b000-000000000f81')::text not like '%birthday%',
          '3: never the note to the bar');
select is(public.my_table_requests(), '[]'::jsonb, '3: and it is not in m''s list');
reset role;
select is(pg_temp.guest('m', current_setting('test.req')::uuid, 'withdraw'), 'not_found', '3: m cannot take a''s ask back');

select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', pg_temp.u('s')), true);
set local role authenticated;
select is((select count(*)::int from public.reservation_requests), 0, '3: s, on nothing, reads no request');
select is(public.plan_table_request('00000000-0000-4000-b000-000000000f81'), null, '3: and gets nothing for the plan');
reset role;
select is(pg_temp.guest('s', current_setting('test.req')::uuid, 'ask_to_change', pg_temp.t('1 hour')), 'not_found',
          '3: and cannot change it');
select is((pg_temp.req(current_setting('test.req')::uuid)).revision, 1, '3: the request is untouched');

-- 4. Nobody writes one directly (6) ---------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', pg_temp.u('a')), true);
set local role authenticated;
select throws_ok($$insert into public.reservation_requests (venue_id, requested_by, first_name, party_size, requested_for, status, expires_at)
                   values ('00000000-0000-4000-d000-000000000f81', '00000000-0000-4000-a000-000000000f81', 'Ben', 4,
                           now() + interval '3 days', 'confirmed', now() + interval '1 day')$$,
                 '42501', null, '4: a cannot write a request as confirmed');
select throws_ok($$update public.reservation_requests set status = 'confirmed'$$,
                 '42501', null, '4: or confirm their own table');
select throws_ok($$delete from public.reservation_requests$$, '42501', null, '4: or delete one');
select throws_ok($$insert into public.reservation_request_events (request_id, revision, status, side)
                   values (current_setting('test.req')::uuid, 2, 'confirmed', 'venue')$$,
                 '42501', null, '4: or write a step as the bar');
select throws_ok($$select lore_private.table_request_step(current_setting('test.req')::uuid, 'confirm', 'venue')$$,
                 '42501', null, '4: and the step function itself is out of reach');
reset role;
select is(pg_temp.guest('a', current_setting('test.req')::uuid, 'confirm'), 'not_your_step',
          '4: the bar''s step is not a guest''s, through the function either');

-- 5. Every cell of the table, for the side whose step it is (63) -----------------------------
select is(pg_temp.cell(x.state, x.action), x.expected, '5: ' || x.state || ' then ' || x.action)
from (values
  ('requested', 'accept_offer', 'not_now'),        ('requested', 'turn_down_offer', 'not_now'),
  ('requested', 'withdraw', 'ok: withdrawn'),      ('requested', 'ask_to_change', 'ok: requested'),
  ('requested', 'confirm', 'ok: confirmed'),       ('requested', 'offer', 'ok: alternate_offered'),
  ('requested', 'cant_do', 'ok: cant_do'),         ('requested', 'cancel', 'not_now'),
  ('requested', 'expire', 'ok: expired'),
  ('alternate_offered', 'accept_offer', 'ok: confirmed'),  ('alternate_offered', 'turn_down_offer', 'ok: withdrawn'),
  ('alternate_offered', 'withdraw', 'not_now'),            ('alternate_offered', 'ask_to_change', 'ok: requested'),
  ('alternate_offered', 'confirm', 'not_now'),             ('alternate_offered', 'offer', 'ok: alternate_offered'),
  ('alternate_offered', 'cant_do', 'ok: cant_do'),         ('alternate_offered', 'cancel', 'not_now'),
  ('alternate_offered', 'expire', 'ok: expired'),
  ('confirmed', 'accept_offer', 'not_now'),        ('confirmed', 'turn_down_offer', 'not_now'),
  ('confirmed', 'withdraw', 'ok: withdrawn'),      ('confirmed', 'ask_to_change', 'ok: requested'),
  ('confirmed', 'confirm', 'not_now'),             ('confirmed', 'offer', 'not_now'),
  ('confirmed', 'cant_do', 'not_now'),             ('confirmed', 'cancel', 'ok: cancelled_by_venue'),
  ('confirmed', 'expire', 'not_now')
) as x(state, action, expected);

-- Nothing more happens to a closed request: a new ask is a new request.
select is(pg_temp.cell(s.state, a.action), 'closed', '5: ' || s.state || ' then ' || a.action)
from (values ('cant_do'), ('withdrawn'), ('cancelled_by_venue'), ('expired')) as s(state),
     (values ('accept_offer'), ('turn_down_offer'), ('withdraw'), ('ask_to_change'), ('confirm'), ('offer'),
             ('cant_do'), ('cancel'), ('expire')) as a(action);

-- 6. No step is taken for another side (4) ---------------------------------------------------
select is(pg_temp.cell('requested', 'confirm', 'guest'), 'not_your_step', '6: a guest cannot confirm');
select is(pg_temp.cell('requested', 'withdraw', 'venue'), 'not_your_step', '6: a bar cannot take the ask back');
select is(pg_temp.cell('requested', 'expire', 'venue'), 'not_your_step', '6: only the clock lapses one');
select is(pg_temp.cell('alternate_offered', 'accept_offer', 'clock'), 'not_your_step', '6: and the clock accepts nothing');

-- 7. The bar answers, and the table is a reservation on the plan (14) ----------------------
select is(lore_private.table_request_step(current_setting('test.req')::uuid, 'offer', 'venue', pg_temp.t('15 minutes'), null,
                                          'The back booth is free then.'),
          null, '7: the bar offers another time');
select is((pg_temp.req(current_setting('test.req')::uuid)).offered_for, pg_temp.t('15 minutes'), '7: which is kept as the offer');
select is((pg_temp.req(current_setting('test.req')::uuid)).requested_for, pg_temp.t(), '7: the time asked for stays until it is taken');
select is((select count(*)::int from public.reservations where provider = 'lore' and plan_id = '00000000-0000-4000-b000-000000000f81'),
          0, '7: an offer is not a table');
select is(pg_temp.guest('a', current_setting('test.req')::uuid, 'accept_offer'), 'ok', '7: a says that works');
select is((pg_temp.req(current_setting('test.req')::uuid)).status, 'confirmed', '7: and it is confirmed');
select is((pg_temp.req(current_setting('test.req')::uuid)).requested_for, pg_temp.t('15 minutes'), '7: at the offered time');
select is((select count(*)::int from public.reservations r
           where r.id = (pg_temp.req(current_setting('test.req')::uuid)).reservation_id
             and r.provider = 'lore' and r.status = 'booked' and r.booked_by = pg_temp.u('a')
             and r.plan_id = '00000000-0000-4000-b000-000000000f81' and r.venue_id = pg_temp.v(1)
             and r.venue_name = 'Juniper Room' and r.starts_at = pg_temp.t('15 minutes') and r.party_size = 6),
          1, '7: the table is a reservation on the plan, booked through Lore');
select is((select notes from public.reservations where id = (pg_temp.req(current_setting('test.req')::uuid)).reservation_id),
          null, '7: the note to the bar is not on it');
select is((select array_agg(e.status order by e.revision) from public.reservation_request_events e
           where e.request_id = current_setting('test.req')::uuid),
          array['requested', 'alternate_offered', 'confirmed'], '7: every step is written down, in order');
select is((select array_agg(e.side order by e.revision) from public.reservation_request_events e
           where e.request_id = current_setting('test.req')::uuid),
          array['guest', 'venue', 'guest'], '7: with whose step it was');

select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', pg_temp.u('m')), true);
set local role authenticated;
select is(public.plan_reservation('00000000-0000-4000-b000-000000000f81') ->> 'provider', 'lore',
          '7: m, on the plan, sees the table as any reservation');
select is(public.plan_table_request('00000000-0000-4000-b000-000000000f81') ->> 'status', 'confirmed',
          '7: and reads that it is confirmed');
select ok(public.plan_reservation('00000000-0000-4000-b000-000000000f81')::text not like '%birthday%',
          '7: and still never the note to the bar');
reset role;

-- 8. A confirmed table is kept while a change is asked for (19) -----------------------------
select is(pg_temp.guest('a', current_setting('test.req')::uuid, 'ask_to_change', pg_temp.t('1 hour'), 8), 'ok',
          '8: a asks to move the confirmed table and make it 8');
select is((pg_temp.req(current_setting('test.req')::uuid)).status, 'requested', '8: the new ask is waiting on the bar');
select is((pg_temp.req(current_setting('test.req')::uuid)).confirmed_for, pg_temp.t('15 minutes'), '8: the table that stood is kept');
select is((pg_temp.req(current_setting('test.req')::uuid)).confirmed_party, 6, '8: with its size');
select is((select starts_at from public.reservations where id = (pg_temp.req(current_setting('test.req')::uuid)).reservation_id),
          pg_temp.t('15 minutes'), '8: and the reservation on the plan has not moved');
select is(lore_private.table_request_step(current_setting('test.req')::uuid, 'cancel', 'venue'), 'not_now',
          '8: the bar answers the ask before it can cancel');
select is(lore_private.table_request_step(current_setting('test.req')::uuid, 'cant_do', 'venue', null, null, 'Nothing that late.'),
          null, '8: the bar can''t do the change');
select is((pg_temp.req(current_setting('test.req')::uuid)).status, 'confirmed', '8: and the table is still the table');
select is((pg_temp.req(current_setting('test.req')::uuid)).requested_for, pg_temp.t('15 minutes'), '8: at the time that stood');
select is((pg_temp.req(current_setting('test.req')::uuid)).party_size, 6, '8: for the party that stood');
select is((select e.status from public.reservation_request_events e
           where e.request_id = current_setting('test.req')::uuid order by e.revision desc limit 1),
          'cant_do', '8: the step says how the ask for the change ended');
select is((select status from public.reservations where id = (pg_temp.req(current_setting('test.req')::uuid)).reservation_id),
          'booked', '8: the reservation was never cancelled');

select is(pg_temp.guest('a', current_setting('test.req')::uuid, 'ask_to_change', pg_temp.t('2 hours')), 'ok', '8: a asks again');
select is(lore_private.table_request_step(current_setting('test.req')::uuid, 'offer', 'venue', pg_temp.t('90 minutes')), null,
          '8: the bar offers another time');
select is(pg_temp.guest('a', current_setting('test.req')::uuid, 'turn_down_offer'), 'ok', '8: a says no thanks');
select is((pg_temp.req(current_setting('test.req')::uuid)).status, 'confirmed', '8: and still has the table');

select is(pg_temp.guest('a', current_setting('test.req')::uuid, 'ask_to_change', pg_temp.t('2 hours')), 'ok', '8: a asks once more');
select is(lore_private.table_request_step(current_setting('test.req')::uuid, 'confirm', 'venue'), null, '8: and the bar says yes');
select is((select starts_at from public.reservations where id = (pg_temp.req(current_setting('test.req')::uuid)).reservation_id),
          pg_temp.t('2 hours'), '8: now the reservation on the plan moves, and 02 tells the plan once');

-- 9. The clock (7) ---------------------------------------------------------------------------------
select is(pg_temp.guest('a', current_setting('test.req')::uuid, 'ask_to_change', pg_temp.t('3 hours')), 'ok', '9: a asks for a later time');
update public.reservation_requests set expires_at = now() - interval '1 minute' where id = current_setting('test.req')::uuid;
select ok(lore_private.lapse_table_requests() >= 1, '9: the clock lapses what is due');
select is((pg_temp.req(current_setting('test.req')::uuid)).status, 'confirmed', '9: no answer about a change leaves the table');
select is((select e.status || ' by ' || e.side from public.reservation_request_events e
           where e.request_id = current_setting('test.req')::uuid order by e.revision desc limit 1),
          'expired by clock', '9: and the step says nobody answered');
select is(lore_private.lapse_table_requests(), 0, '9: it lapses once');
-- An answer that comes too late finds it lapsed.
select set_config('test.late', pg_temp.fresh('requested')::text, true);
update public.reservation_requests set expires_at = now() - interval '1 minute' where id = current_setting('test.late')::uuid;
select is(lore_private.table_request_step(current_setting('test.late')::uuid, 'confirm', 'venue'), 'closed',
          '9: a bar''s yes after the time to answer is not taken');
select is((pg_temp.req(current_setting('test.late')::uuid)).status, 'expired', '9: the request lapsed first, and that stays');

-- 10. Taking it back, and the bar's cancel (5) ----------------------------------------------
select is(pg_temp.guest('a', current_setting('test.req')::uuid, 'withdraw'), 'ok', '10: a takes the confirmed table back');
select is((select status from public.reservations where id = (pg_temp.req(current_setting('test.req')::uuid)).reservation_id),
          'cancelled', '10: the reservation on the plan is cancelled, and stays there to say so');
select is((pg_temp.req(current_setting('test.req')::uuid)).confirmed_for, null, '10: no table is kept on a closed request');
select is(pg_temp.went(pg_temp.ask('a', 1, pg_temp.t('1 hour'), 4, 'Ben', null, '00000000-0000-4000-b000-000000000f81')),
          'ok', '10: the plan can ask again once its ask is closed');
select is(lore_private.table_request_step((select id from public.reservation_requests
                                           where plan_id = '00000000-0000-4000-b000-000000000f81' and status = 'requested'),
                                          'cant_do', 'venue', null, null, 'A full house.'),
          null, '10: and the bar can say it can''t');

-- 11. Where a closed ask is read (4) --------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', pg_temp.u('m')), true);
set local role authenticated;
select is(public.plan_table_request('00000000-0000-4000-b000-000000000f81') ->> 'status', 'cant_do',
          '11: m reads that the bar can''t');
select is(public.plan_table_request('00000000-0000-4000-b000-000000000f81') ->> 'venue_note', 'A full house.',
          '11: with what the bar said');
reset role;
-- An ask that was taken back is its asker's alone to read.
update public.reservation_requests set status = 'withdrawn'
where plan_id = '00000000-0000-4000-b000-000000000f81' and status = 'cant_do';
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', pg_temp.u('m')), true);
set local role authenticated;
select is(public.plan_table_request('00000000-0000-4000-b000-000000000f81'), null,
          '11: m is told nothing about an ask a took back');
reset role;
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', pg_temp.u('a')), true);
set local role authenticated;
select is(public.plan_table_request('00000000-0000-4000-b000-000000000f81') ->> 'status', 'withdrawn',
          '11: a still reads their own');
reset role;

-- 12. A block (2) ---------------------------------------------------------------------------------
select is(pg_temp.went(pg_temp.ask('a', 1, pg_temp.t('2 hours'), 4, 'Ben', null, '00000000-0000-4000-b000-000000000f81')),
          'ok', '12: a asks again for the plan');
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u('a'), pg_temp.u('k'));
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', pg_temp.u('k')), true);
set local role authenticated;
select is(public.plan_table_request('00000000-0000-4000-b000-000000000f81'), null,
          '12: k, blocked, no longer reads where the ask stands');
reset role;

-- 13. The cap (3) ---------------------------------------------------------------------------------
update public.algo_params set value = 0 where key = 'hourly_cap_table_requests';
select is(pg_temp.went(pg_temp.ask('a', 1, pg_temp.t())), 'too_many', '13: past the cap, an ask is not kept');
select is(pg_temp.guest('a', (select id from public.reservation_requests
                              where plan_id = '00000000-0000-4000-b000-000000000f81' and status = 'requested'),
                        'ask_to_change', pg_temp.t('3 hours')),
          'too_many', '13: and neither is a change to one');
select is(pg_temp.guest('a', (select id from public.reservation_requests
                              where plan_id = '00000000-0000-4000-b000-000000000f81' and status = 'requested'),
                        'withdraw'),
          'ok', '13: taking one back is never capped');

select * from finish();
rollback;
