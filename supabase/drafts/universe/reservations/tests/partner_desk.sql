-- DRAFT. Not a migration. Never apply. See docs/universe/reservations.md.
--
-- supabase/drafts/universe/reservations/tests/partner_desk.sql
--
-- A pgTAP draft for 04_partner_desk.sql (and 03_reservation_requests.sql, which it stands on), in the
-- style of supabase/tests/plan_joins.sql: a desk's token is kept only as a hash; a token that opens
-- nothing gets nothing; a desk reads only its own bar's requests, and each as the seven things a bar
-- is handed and nothing else (decision D2); a desk answers only its own bar's requests, with the
-- bar's steps alone; the guest reads the answer; neither the signed-out visitor nor the app can call
-- a desk function; the caps; a closed desk.
--
-- NOT RUN. Nothing on this branch runs psql or supabase, and db-tests.yml does not read this folder.
-- It is here to be reviewed by reading, and to move to supabase/tests/ with the schema when a
-- database session turns the drafts into migrations (README.md, "What has to be true").
--
-- How it would run then: on a local stack or a branch DB, never live, as postgres, after every file
-- in supabase/migrations is applied there:
--     pg_prove -d "$DB_URL" supabase/tests/partner_desk.sql
-- One transaction with throwaway users; the final ROLLBACK undoes everything.
--
-- People: a asks bar 1 for a table for a's plan, which m is on. s asks bar 2.
-- Bars: 1 and 2 take requests all day. Each has a desk.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(51);

-- Who and where -----------------------------------------------------------------------------------
create function pg_temp.u(p_who text) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000000f9' || (case p_who when 'a' then 1 when 'm' then 2 else 3 end))::uuid;
$$;
create function pg_temp.v(p_n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-d000-000000000f9' || p_n)::uuid;
$$;

insert into auth.users (id, email) values
  (pg_temp.u('a'), 'desk-a@test.local'), (pg_temp.u('m'), 'desk-m@test.local'), (pg_temp.u('s'), 'desk-s@test.local');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'DESK-TEST'
from auth.users u
where u.email like 'desk-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  (pg_temp.u('a'), 'test_desk_a', 'Ben Askerson'), (pg_temp.u('m'), 'test_desk_m', 'Samantha'),
  (pg_temp.u('s'), 'test_desk_s', 'Sol')
  on conflict (id) do nothing;

insert into public.night_plans (id, user_id, title, stops, share_token, created_at, expires_at) values
  ('00000000-0000-4000-b000-000000000f91', pg_temp.u('a'), 'Thursday at Juniper Room',
   '[{"name":"Juniper Room"}]', 'ffffffffffffffffffffffffffffff91', now(), now() + interval '5 days');
insert into public.plan_joins (plan_id, user_id) values
  ('00000000-0000-4000-b000-000000000f91', pg_temp.u('m'));

insert into public.venues (id, name, latitude, longitude, logo_path, photo_paths, hours, permission_signed_on, is_active)
select pg_temp.v(n), x.nm, 40.7336 + n, -74.0027, pg_temp.v(n) || '/logo.png',
       array(select pg_temp.v(n) || '/' || i || '.jpg' from generate_series(1, 5) i), array['Every day, 5 PM to 2 AM'],
       current_date, true
from (values (1, 'Juniper Room'), (2, 'Low Tide')) as x(n, nm);
update public.venues set takes_requests = true, request_opens_at = 0, request_closes_at = 1440,
                         request_largest_party = 10, request_time_zone = 'America/New_York'
where id in (pg_temp.v(1), pg_temp.v(2));

insert into public.reservation_slots (id, venue_id, label, starts_at, ends_at, largest_party) values
  ('00000000-0000-4000-c000-000000000f91', pg_temp.v(1), 'West Village crawl, stop 2',
   now() + interval '4 days', now() + interval '4 days 45 minutes', 8);

-- Helpers -----------------------------------------------------------------------------------------
-- Every helper here is called as postgres, and puts the session back as it was.
create function pg_temp.t(p_more interval default '0') returns timestamptz language sql stable as $$
  select now() + interval '3 days' + p_more;
$$;

-- A new ask, as p_who. The request's id.
create function pg_temp.ask(p_who text, p_venue integer, p_for timestamptz, p_party integer, p_name text,
                            p_note text default null, p_plan uuid default null, p_slot uuid default null)
returns uuid language plpgsql as $$
declare v jsonb;
begin
  perform set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', pg_temp.u(p_who)), true);
  set local role authenticated;
  v := public.request_table(pg_temp.v(p_venue), p_for, p_party, p_name, p_note, p_plan, p_slot);
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return (v -> 'request' ->> 'id')::uuid;
end $$;

-- The desk's two functions, as the Edge Function would call them: service_role, and nobody signed in.
create function pg_temp.inbox(p_token text) returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;
  v := public.desk_requests(p_token);
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;
create function pg_temp.answer(p_token text, p_request uuid, p_action text, p_time timestamptz default null,
                               p_note text default null)
returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;
  v := public.desk_answer(p_token, p_request, p_action, p_time, p_note);
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;
create function pg_temp.went(p_answer jsonb) returns text language sql immutable as $$
  select case when p_answer is null then null when (p_answer ->> 'ok')::boolean then 'ok' else p_answer ->> 'problem' end;
$$;

-- The two desks, and the requests. Tokens are kept in settings: they exist nowhere else.
select set_config('test.desk1', lore_private.open_venue_desk(pg_temp.v(1), 'The host stand'), true);
select set_config('test.desk2', lore_private.open_venue_desk(pg_temp.v(2)), true);
select set_config('test.r1', pg_temp.ask('a', 1, pg_temp.t(), 6, 'Ben Askerson', 'A birthday, nothing fancy.',
                                         '00000000-0000-4000-b000-000000000f91')::text, true);
select set_config('test.r2', pg_temp.ask('a', 1, now() + interval '4 days 10 minutes', 8, 'Ben', null, null,
                                         '00000000-0000-4000-c000-000000000f91')::text, true);
select set_config('test.r3', pg_temp.ask('s', 2, pg_temp.t('1 hour'), 2, 'Sol')::text, true);

-- 0. Shape (9) --------------------------------------------------------------------------------------
select has_table('lore_private', 'venue_desks', '0: venue_desks exists, out of the app''s reach');
select has_table('lore_private', 'desk_calls', '0: desk_calls exists');
select has_function('public', 'desk_requests', array['text'], '0: desk_requests(text) exists');
select has_function('public', 'desk_answer', array['text', 'uuid', 'text', 'timestamp with time zone', 'text'],
                    '0: desk_answer exists');
select ok(not has_table_privilege('anon', 'lore_private.venue_desks', 'select')
          and not has_table_privilege('authenticated', 'lore_private.venue_desks', 'select')
          and not has_table_privilege('anon', 'lore_private.desk_calls', 'select')
          and not has_table_privilege('authenticated', 'lore_private.desk_calls', 'select'),
          '0: no client role reads a desk or its counts');
select ok(not has_function_privilege('anon', 'public.desk_requests(text)', 'execute')
          and not has_function_privilege('anon', 'public.desk_answer(text, uuid, text, timestamptz, text)', 'execute'),
          '0: a signed-out visitor calls neither desk function');
select ok(not has_function_privilege('authenticated', 'public.desk_requests(text)', 'execute')
          and not has_function_privilege('authenticated', 'public.desk_answer(text, uuid, text, timestamptz, text)', 'execute'),
          '0: and neither does the app: a guest has no business at a desk');
select ok(has_function_privilege('service_role', 'public.desk_requests(text)', 'execute')
          and has_function_privilege('service_role', 'public.desk_answer(text, uuid, text, timestamptz, text)', 'execute'),
          '0: the Edge Function''s role calls both');
select ok(not has_function_privilege('service_role', 'lore_private.open_venue_desk(uuid, text)', 'execute')
          and not has_function_privilege('authenticated', 'lore_private.open_venue_desk(uuid, text)', 'execute'),
          '0: a desk is opened by hand, by nobody''s code');

-- 1. Tokens (9) -------------------------------------------------------------------------------------
select ok(current_setting('test.desk1') ~ '^[0-9a-f]{64}$', '1: a token is 64 hex characters');
select isnt(current_setting('test.desk1'), current_setting('test.desk2'), '1: each desk has its own');
select is((select count(*)::int from lore_private.venue_desks d
           where d.token_hash = sha256(convert_to(current_setting('test.desk1'), 'UTF8')) and d.venue_id = pg_temp.v(1)),
          1, '1: it is kept as its hash');
select is((select count(*)::int from lore_private.venue_desks d
           where to_jsonb(d)::text like '%' || current_setting('test.desk1') || '%'),
          0, '1: and the token itself is in no column');
select is(pg_temp.inbox('nope'), null, '1: a token that isn''t one opens nothing');
select is(pg_temp.inbox(upper(current_setting('test.desk1'))), null, '1: nor one in capitals');
select is(pg_temp.inbox(repeat('0', 64)), null, '1: nor one nobody was handed');
select is(pg_temp.answer(repeat('0', 64), current_setting('test.r1')::uuid, 'confirm'), null,
          '1: and it answers nothing');
select throws_ok(format('select lore_private.open_venue_desk(%L)', '00000000-0000-4000-d000-000000000f99'),
                 '23514', null, '1: a bar that takes no requests gets no desk');

-- 2. A desk reads its own bar's requests, as rows (11) ------------------------------------------
select is(pg_temp.went(pg_temp.inbox(current_setting('test.desk1'))), 'ok', '2: bar 1''s desk opens');
select is(jsonb_array_length(pg_temp.inbox(current_setting('test.desk1')) -> 'requests'), 2, '2: and lists bar 1''s two requests');
select is((select array_agg(r ->> 'id' order by r ->> 'id') from jsonb_array_elements(pg_temp.inbox(current_setting('test.desk1')) -> 'requests') r),
          (select array_agg(x order by x) from unnest(array[current_setting('test.r1'), current_setting('test.r2')]) x),
          '2: those two and no other');
select is((select array_agg(r ->> 'id') from jsonb_array_elements(pg_temp.inbox(current_setting('test.desk2')) -> 'requests') r),
          array[current_setting('test.r3')], '2: bar 2''s desk lists bar 2''s one');
-- Decision D2: seven keys, PartnerDeskRow's, on every row.
select is((select count(*)::int from jsonb_array_elements(pg_temp.inbox(current_setting('test.desk1')) -> 'requests') r
           where (select array_agg(k order by k) from jsonb_object_keys(r) k)
                 <> array['first_name', 'id', 'note', 'party_size', 'slot_label', 'status', 'time']),
          0, '2: every row has a first name, a size, a time, a note, a label, a status and its id, and nothing else');
select is(pg_temp.inbox(current_setting('test.desk1')) -> 'requests' -> 0 ->> 'first_name', 'Ben',
          '2: the bar is given a first name');
select is(pg_temp.inbox(current_setting('test.desk1')) -> 'requests' -> 0 ->> 'note', 'A birthday, nothing fancy.',
          '2: and the note written for it');
select is(pg_temp.inbox(current_setting('test.desk1')) -> 'requests' -> 1 ->> 'slot_label', 'West Village crawl, stop 2',
          '2: a set time is named by its label');
select ok(pg_temp.inbox(current_setting('test.desk1'))::text not like '%Askerson%'
          and pg_temp.inbox(current_setting('test.desk1'))::text not like '%test_desk_a%',
          '2: never the rest of the name, or the account''s');
select ok(pg_temp.inbox(current_setting('test.desk1'))::text not like '%' || pg_temp.u('a')::text || '%'
          and pg_temp.inbox(current_setting('test.desk1'))::text not like '%00000000-0000-4000-b000-000000000f91%'
          and pg_temp.inbox(current_setting('test.desk1'))::text not like '%00000000-0000-4000-c000-000000000f91%',
          '2: never who asked, the plan, or the set time''s id');
select ok(pg_temp.inbox(current_setting('test.desk1'))::text not like '%Samantha%'
          and pg_temp.inbox(current_setting('test.desk1'))::text not like '%Sol%',
          '2: and never anyone else: not who is on the plan, not another bar''s guest');

-- 3. A desk answers its own bar's requests (12) -------------------------------------------------
select is(pg_temp.went(pg_temp.answer(current_setting('test.desk1'), current_setting('test.r3')::uuid, 'confirm')),
          'not_found', '3: bar 1 cannot answer bar 2''s request');
select is(pg_temp.went(pg_temp.answer(current_setting('test.desk1'), '00000000-0000-4000-f000-000000000f99', 'confirm')),
          'not_found', '3: which reads the same as a request that doesn''t exist');
select is((select status from public.reservation_requests where id = current_setting('test.r3')::uuid), 'requested',
          '3: bar 2''s request is untouched');
select is(pg_temp.went(pg_temp.answer(current_setting('test.desk1'), current_setting('test.r1')::uuid, 'withdraw')),
          'not_your_step', '3: a guest''s step is not a bar''s');
select is(pg_temp.went(pg_temp.answer(current_setting('test.desk1'), current_setting('test.r1')::uuid, 'offer')),
          'nothing_new', '3: an offer names another time');
select is(pg_temp.went(pg_temp.answer(current_setting('test.desk1'), current_setting('test.r1')::uuid, 'offer',
                                      pg_temp.t('15 minutes'), 'The back booth is free then.')),
          'ok', '3: bar 1 offers another time');
select is(pg_temp.inbox(current_setting('test.desk1')) -> 'requests' -> 0 ->> 'status', 'alternate_offered',
          '3: and its row says so');
select is((pg_temp.inbox(current_setting('test.desk1')) -> 'requests' -> 0 ->> 'time')::timestamptz, pg_temp.t('15 minutes'),
          '3: with the time now on the table: its own offer');
select is(pg_temp.answer(current_setting('test.desk1'), current_setting('test.r1')::uuid, 'confirm') ->> 'problem',
          'not_now', '3: it cannot confirm what it has offered against');
select is(pg_temp.answer(current_setting('test.desk1'), current_setting('test.r1')::uuid, 'confirm') -> 'request' ->> 'status',
          'alternate_offered', '3: a refused answer comes back with the row as it stands');
select is(pg_temp.went(pg_temp.answer(current_setting('test.desk1'), current_setting('test.r2')::uuid, 'confirm')),
          'ok', '3: bar 1 confirms the set-time request');
select is((select count(*)::int from public.reservations r
           where r.provider = 'lore' and r.booked_by = pg_temp.u('a') and r.venue_id = pg_temp.v(1) and r.party_size = 8),
          1, '3: and that table is a reservation, booked through Lore');

-- 4. The guest reads the answer, and the app is not a desk (4) --------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', pg_temp.u('a')), true);
set local role authenticated;
select is(public.plan_table_request('00000000-0000-4000-b000-000000000f91') ->> 'venue_note', 'The back booth is free then.',
          '4: a reads what the bar said');
select is(public.plan_table_request('00000000-0000-4000-b000-000000000f91') ->> 'status', 'alternate_offered',
          '4: and that it offered another time');
select throws_ok($$select public.desk_requests(current_setting('test.desk1'))$$, '42501', null,
                 '4: even holding the link, the app cannot read a desk');
select throws_ok($$select public.desk_answer(current_setting('test.desk1'), current_setting('test.r1')::uuid, 'confirm')$$,
                 '42501', null, '4: or confirm its own table through one');
reset role;

-- 5. The caps (3) -----------------------------------------------------------------------------------
update public.algo_params set value = 0 where key = 'hourly_cap_desk_answers';
select is(pg_temp.went(pg_temp.answer(current_setting('test.desk1'), current_setting('test.r1')::uuid, 'cant_do')),
          'too_many', '5: past the cap, an answer is not taken');
select is((select status from public.reservation_requests where id = current_setting('test.r1')::uuid), 'alternate_offered',
          '5: and the request is as it was');
update public.algo_params set value = 0 where key = 'hourly_cap_desk_reads';
select is(pg_temp.went(pg_temp.inbox(current_setting('test.desk1'))), 'too_many', '5: reads have their own cap');
update public.algo_params set value = 600 where key = 'hourly_cap_desk_reads';
update public.algo_params set value = 120 where key = 'hourly_cap_desk_answers';

-- 6. A closed desk (3) ------------------------------------------------------------------------------
select lore_private.close_venue_desk((select id from lore_private.venue_desks where venue_id = pg_temp.v(1)));
select is(pg_temp.inbox(current_setting('test.desk1')), null, '6: a closed desk''s link opens nothing');
select is(pg_temp.answer(current_setting('test.desk1'), current_setting('test.r1')::uuid, 'cant_do'), null,
          '6: and answers nothing');
select is(pg_temp.went(pg_temp.inbox(current_setting('test.desk2'))), 'ok', '6: the other bar''s desk is as it was');

select * from finish();
rollback;
