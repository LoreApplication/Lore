-- DRAFT. Not a migration. Never apply. See docs/universe/reservations.md.
--
-- supabase/drafts/universe/reservations/tests/reservation_group.sql
--
-- A pgTAP draft for 02_reservation_group.sql (and the parts of 01_reservations.sql it stands on), in
-- the style of supabase/tests/plan_joins.sql: what changed on a reservation is written down once and
-- can't be edited; only the booker changes or cancels; everyone on the plan reads the reservation and
-- its changes and nobody else does; what a person has seen is readable by that person alone; seen
-- only moves forward; a block removes the blocked person's read and what they had seen; the client
-- roles hold only the privileges they need.
--
-- NOT RUN. Nothing on this branch runs psql or supabase, and db-tests.yml does not read this folder.
-- It is here to be reviewed by reading, and to move to supabase/tests/ with the schema when a
-- database session turns the drafts into migrations (README.md, "What has to be true").
--
-- How it would run then: on a local stack or a branch DB, never live, as postgres, after every file
-- in supabase/migrations is applied there:
--     pg_prove -d "$DB_URL" supabase/tests/reservation_group.sql
-- One transaction with throwaway users; the final ROLLBACK undoes everything.
--
-- People: b booked the table and owns the plan. m and k are on the plan. s is on nothing.
-- b blocks k near the end.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(69);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-000000000f71', 'resv-b@test.local'),
  ('00000000-0000-4000-a000-000000000f72', 'resv-m@test.local'),
  ('00000000-0000-4000-a000-000000000f73', 'resv-s@test.local'),
  ('00000000-0000-4000-a000-000000000f74', 'resv-k@test.local');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'RESV-TEST'
from auth.users u
where u.email like 'resv-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-000000000f71', 'test_resv_b', 'Ben'),
  ('00000000-0000-4000-a000-000000000f72', 'test_resv_m', 'Sam'),
  ('00000000-0000-4000-a000-000000000f73', 'test_resv_s', 'Sol'),
  ('00000000-0000-4000-a000-000000000f74', 'test_resv_k', 'Kit')
  on conflict (id) do nothing;

-- b's plan, with m and k on it, made as postgres.
insert into public.night_plans (id, user_id, title, stops, share_token, created_at, expires_at) values
  ('00000000-0000-4000-b000-000000000f71', '00000000-0000-4000-a000-000000000f71', 'Thursday at Carbone',
   '[{"name":"Carbone"}]', 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee', now(), now() + interval '2 days');
insert into public.plan_joins (plan_id, user_id) values
  ('00000000-0000-4000-b000-000000000f71', '00000000-0000-4000-a000-000000000f72'),
  ('00000000-0000-4000-b000-000000000f71', '00000000-0000-4000-a000-000000000f74');

-- 0. Shape (11) -----------------------------------------------------------------------
select has_table('public', 'reservation_changes', '0: reservation_changes exists');
select has_table('public', 'reservation_seen', '0: reservation_seen exists');
select is((select relrowsecurity from pg_class where oid = 'public.reservation_changes'::regclass), true,
          '0: row level security is on for reservation_changes');
select is((select relrowsecurity from pg_class where oid = 'public.reservation_seen'::regclass), true,
          '0: row level security is on for reservation_seen');
select has_function('public', 'change_reservation', array['uuid', 'timestamp with time zone', 'integer'],
                    '0: change_reservation(uuid, timestamptz, integer) exists');
select has_function('public', 'cancel_reservation', array['uuid'], '0: cancel_reservation(uuid) exists');
select has_function('public', 'mark_reservation_seen', array['uuid', 'integer'],
                    '0: mark_reservation_seen(uuid, integer) exists');
select has_function('public', 'my_reservations', '0: my_reservations() exists');
-- Decision D3: nothing from the confirmation that only the booker may have is a column anywhere.
select is((select count(*)::int from information_schema.columns
           where table_schema = 'public'
             and table_name in ('reservations', 'reservation_changes', 'reservation_seen')
             and column_name ~ '(confirm|manage|booking)'),
          0, '0: no table here has a column for the number, the link or the name on it');
select ok(not has_table_privilege('anon', 'public.reservation_changes', 'select')
          and not has_table_privilege('anon', 'public.reservation_seen', 'select'),
          '0: a signed-out visitor reads neither table');
select ok(not has_function_privilege('anon', 'public.my_reservations()', 'execute')
          and not has_function_privilege('anon', 'public.change_reservation(uuid, timestamptz, integer)', 'execute')
          and not has_function_privilege('anon', 'public.cancel_reservation(uuid)', 'execute')
          and not has_function_privilege('anon', 'public.mark_reservation_seen(uuid, integer)', 'execute'),
          '0: a signed-out visitor calls none of the functions');

-- 1. The booker keeps a reservation on their own plan (6) ------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000f71","role":"authenticated"}', true);
set local role authenticated;

select lives_ok($$insert into public.reservations (booked_by, plan_id, provider, venue_name, starts_at, party_size)
                  values ('00000000-0000-4000-a000-000000000f71', '00000000-0000-4000-b000-000000000f71',
                          'resy', 'Carbone', now() + interval '1 day', 4)$$,
                '1: b keeps a reservation on b''s own plan');
-- The reservation's id, kept in a setting so every role below can use it.
select set_config('test.res_id', (select id::text from public.reservations where venue_name = 'Carbone'), true);
select is((select seen_revision from public.reservation_seen
           where reservation_id = current_setting('test.res_id')::uuid),
          1, '1: the booker has seen it as it was kept');
select is((select count(*)::int from public.reservation_changes), 0, '1: a new reservation has no changes');
select is(jsonb_array_length(public.my_reservations()), 1, '1: it is in b''s list');
select is(public.my_reservations() -> 0 ->> 'is_mine', 'true', '1: and is b''s own');
select is((public.my_reservations() -> 0 ->> 'seen_revision')::int, 1, '1: with nothing new to say to b');
reset role;

-- 2. Who reads it (8) -------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000f72","role":"authenticated"}', true);
set local role authenticated;
select is((select count(*)::int from public.reservations), 1, '2: m, on the plan, reads the reservation');
select is(public.my_reservations() -> 0 ->> 'is_mine', 'false', '2: it is in m''s list, as someone else''s');
select is(public.my_reservations() -> 0 ->> 'booked_by_name', 'Ben', '2: and says who booked it');
select is((public.my_reservations() -> 0 ->> 'seen_revision')::int, 0, '2: m hasn''t opened it');
select is((select count(*)::int from public.reservation_seen), 0, '2: m reads nothing of what b has seen');
reset role;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000f73","role":"authenticated"}', true);
set local role authenticated;
select is((select count(*)::int from public.reservations), 0, '2: s, on nothing, reads no reservation');
select is(public.my_reservations(), '[]'::jsonb, '2: and has an empty list');
select is(public.plan_reservation('00000000-0000-4000-b000-000000000f71'), null,
          '2: and gets nothing for the plan');
reset role;

-- 3. Only the booker changes it, and every change is written down once (19) -----------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000f72","role":"authenticated"}', true);
set local role authenticated;
select is(public.change_reservation(current_setting('test.res_id')::uuid, now() + interval '3 days', null),
          null, '3: m cannot change it');
select is(public.cancel_reservation(current_setting('test.res_id')::uuid), null, '3: m cannot cancel it');
select throws_ok($$insert into public.reservation_changes (reservation_id, revision, kind, old_party_size, new_party_size)
                   values (current_setting('test.res_id')::uuid, 2, 'party_size', 4, 40)$$,
                 '42501', null, '3: nobody can write a change directly');
select throws_ok($$insert into public.reservation_seen (reservation_id, user_id, seen_revision)
                   values (current_setting('test.res_id')::uuid, '00000000-0000-4000-a000-000000000f72', 9)$$,
                 '42501', null, '3: nobody can write what they have seen directly');
select throws_ok($$update public.reservation_seen set seen_revision = 9$$,
                 '42501', null, '3: or change it directly');
reset role;
select is((select revision from public.reservations where id = current_setting('test.res_id')::uuid),
          1, '3: the reservation is untouched');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000f71","role":"authenticated"}', true);
set local role authenticated;
select set_config('test.new_time', (now() + interval '1 day 30 minutes')::text, true);
select is((public.change_reservation(current_setting('test.res_id')::uuid,
                                     current_setting('test.new_time')::timestamptz, null) ->> 'revision')::int,
          2, '3: b moves it, and the revision goes up');
select is((select kind from public.reservation_changes
           where reservation_id = current_setting('test.res_id')::uuid and revision = 2),
          'time', '3: the move is written down');
select is((select new_starts_at from public.reservation_changes
           where reservation_id = current_setting('test.res_id')::uuid and revision = 2),
          current_setting('test.new_time')::timestamptz, '3: with the new time');
select is((public.change_reservation(current_setting('test.res_id')::uuid,
                                     current_setting('test.new_time')::timestamptz, 4) ->> 'revision')::int,
          2, '3: saying the same again is no change');
select is((select count(*)::int from public.reservation_changes), 1, '3: and writes nothing down');
select is((public.change_reservation(current_setting('test.res_id')::uuid, null, 5) ->> 'revision')::int,
          3, '3: b makes it a table for 5');
select is((select kind from public.reservation_changes
           where reservation_id = current_setting('test.res_id')::uuid and revision = 3),
          'party_size', '3: the new party size is written down');
select is((public.my_reservations() -> 0 -> 'last_change' ->> 'new_party_size')::int, 5,
          '3: and is the last change on the card');
select throws_ok($$select public.change_reservation(current_setting('test.res_id')::uuid, null, 0)$$,
                 '23514', null, '3: a table for nobody is refused');
select throws_ok($$select public.change_reservation(current_setting('test.res_id')::uuid, now() + interval '3 years', null)$$,
                 '23514', null, '3: a time years away is refused');
select is((select seen_revision from public.reservation_seen
           where reservation_id = current_setting('test.res_id')::uuid),
          3, '3: what b did is nothing new to b');
select throws_ok($$delete from public.reservation_changes$$, '42501', null,
                 '3: not even the booker can remove a change');
select throws_ok($$update public.reservation_changes set new_party_size = 50$$, '42501', null,
                 '3: or rewrite one');
reset role;

-- 4. A change is said once to each person (11) ------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000f72","role":"authenticated"}', true);
set local role authenticated;
select is((select count(*)::int from public.reservation_changes), 2, '4: m reads what changed');
select is(public.my_reservations() -> 0 -> 'last_change' ->> 'kind', 'party_size', '4: the card has the last change');
select is((public.my_reservations() -> 0 ->> 'seen_revision')::int, 0, '4: which m hasn''t seen');
select lives_ok($$select public.mark_reservation_seen(current_setting('test.res_id')::uuid, 3)$$,
                '4: m opens it');
select is((public.my_reservations() -> 0 ->> 'seen_revision')::int, 3, '4: and has now seen it');
select lives_ok($$select public.mark_reservation_seen(current_setting('test.res_id')::uuid, 1)$$,
                '4: an older revision is taken quietly');
select is((select seen_revision from public.reservation_seen), 3, '4: and seen doesn''t go back');
select lives_ok($$select public.mark_reservation_seen(current_setting('test.res_id')::uuid, 99)$$,
                '4: a revision that doesn''t exist yet is taken quietly');
select is((select seen_revision from public.reservation_seen), 3, '4: and seen doesn''t run ahead');
reset role;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000f73","role":"authenticated"}', true);
set local role authenticated;
select is((select count(*)::int from public.reservation_changes), 0, '4: s reads none of the changes');
select lives_ok($$select public.mark_reservation_seen(current_setting('test.res_id')::uuid, 3)$$,
                '4: s marking it seen is a quiet nothing');
reset role;

-- 5. Cancel (7) ---------------------------------------------------------------------------------
select is((select count(*)::int from public.reservation_seen
           where user_id = '00000000-0000-4000-a000-000000000f73'),
          0, '5: nothing was kept for s, who can''t see it');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000f71","role":"authenticated"}', true);
set local role authenticated;
select is(public.cancel_reservation(current_setting('test.res_id')::uuid) ->> 'status', 'cancelled',
          '5: b cancels it');
select is((select kind from public.reservation_changes
           where reservation_id = current_setting('test.res_id')::uuid and revision = 4),
          'cancelled', '5: the cancellation is written down');
select throws_ok($$select public.cancel_reservation(current_setting('test.res_id')::uuid)$$,
                 '23514', null, '5: it can''t be cancelled twice');
select throws_ok($$select public.change_reservation(current_setting('test.res_id')::uuid, null, 6)$$,
                 '23514', null, '5: or changed once it is cancelled');
reset role;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000f72","role":"authenticated"}', true);
set local role authenticated;
select is(public.my_reservations() -> 0 ->> 'status', 'cancelled', '5: it stays on the plan, cancelled, for m');
select is(public.plan_reservation('00000000-0000-4000-b000-000000000f71') ->> 'status', 'cancelled',
          '5: and the plan''s page is told the same');
reset role;

-- 6. A block (5) ---------------------------------------------------------------------------------
-- k opened it before the block.
insert into public.reservation_seen (reservation_id, user_id, seen_revision) values
  (current_setting('test.res_id')::uuid, '00000000-0000-4000-a000-000000000f74', 4);
insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-000000000f71', '00000000-0000-4000-a000-000000000f74');
select is((select count(*)::int from public.reservation_seen
           where user_id = '00000000-0000-4000-a000-000000000f74'),
          0, '6: the block removes what k had seen of b''s reservation');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000f74","role":"authenticated"}', true);
set local role authenticated;
select is((select count(*)::int from public.reservations), 0, '6: k no longer reads the reservation');
select is((select count(*)::int from public.reservation_changes), 0, '6: or what changed on it');
select is(public.my_reservations(), '[]'::jsonb, '6: and it is gone from k''s list');
select lives_ok($$select public.mark_reservation_seen(current_setting('test.res_id')::uuid, 4)$$,
                '6: k marking it seen is a quiet nothing');
reset role;

-- 7. What goes with what (2) ----------------------------------------------------------------------
select is((select count(*)::int from public.reservation_seen
           where user_id = '00000000-0000-4000-a000-000000000f74'),
          0, '7: nothing was kept for k after the block');
select is((select count(*)::int from pg_constraint
           where contype = 'f' and confrelid = 'public.reservations'::regclass and confdeltype = 'c'
             and conrelid in ('public.reservation_changes'::regclass, 'public.reservation_seen'::regclass)),
          2, '7: deleting a reservation deletes its changes and what was seen of it');

select * from finish();
rollback;
