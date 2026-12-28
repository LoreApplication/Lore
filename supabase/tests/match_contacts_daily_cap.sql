-- supabase/tests/match_contacts_daily_cap.sql
--
-- pgTAP tests for supabase/migrations/20261217220100_match_contacts_daily_cap.sql (privacy
-- audit P2): one account can only check match_contacts_daily_cap phone numbers a day, so it
-- can't walk a range of numbers to learn who is on Lore.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/match_contacts_daily_cap.sql
-- One transaction: the final ROLLBACK undoes everything, the cap change included.
--
-- People: a (caller), b (friend, +15550170002), c (second caller).
-- The cap is set to 5 for this file. Check 3 fails before the migration: without a cap, the
-- sixth number still finds b.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(11);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-0000000c0a01', 'mcc-a@test.local'),
  ('00000000-0000-4000-a000-0000000c0a02', 'mcc-b@test.local'),
  ('00000000-0000-4000-a000-0000000c0a03', 'mcc-c@test.local');
insert into public.invites (id, inviter_id, invitee_id, code_used) values
  ('00000000-0000-4000-e000-0000000c0a01', null, '00000000-0000-4000-a000-0000000c0a01', 'MCC-TEST'),
  ('00000000-0000-4000-e000-0000000c0a02', null, '00000000-0000-4000-a000-0000000c0a02', 'MCC-TEST'),
  ('00000000-0000-4000-e000-0000000c0a03', null, '00000000-0000-4000-a000-0000000c0a03', 'MCC-TEST');
insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-0000000c0a01', 'test_mcc_a', 'Cap caller'),
  ('00000000-0000-4000-a000-0000000c0a02', 'test_mcc_b', 'Dante'),
  ('00000000-0000-4000-a000-0000000c0a03', 'test_mcc_c', 'Cap other')
on conflict (id) do nothing;
update public.users set phone = '+15550170002' where id = '00000000-0000-4000-a000-0000000c0a02';

insert into public.algo_params (key, value) values ('match_contacts_daily_cap', 5)
on conflict (key) do update set value = excluded.value;

-- 1-2. The counter table is closed to the app roles.
select ok(not has_table_privilege('authenticated', 'lore_private.match_contacts_usage', 'SELECT'),
  'authenticated can''t read the counter');
select ok(not has_table_privilege('anon', 'lore_private.match_contacts_usage', 'SELECT'),
  'anon can''t read the counter');

set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000c0a01","role":"authenticated"}';
set local role authenticated;

-- a checks five numbers that match nobody: today's allowance is used up.
select is((select count(*) from public.match_contacts(
            array['+15550179001', '+15550179002', '+15550179003', '+15550179004', '+15550179005'])),
  0::bigint, 'a: five unknown numbers match nobody');
reset role;
select is((select m.numbers from lore_private.match_contacts_usage m
           where m.user_id = '00000000-0000-4000-a000-0000000c0a01' and m.day = current_date),
  5, 'a: five numbers counted today');

set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000c0a01","role":"authenticated"}';
set local role authenticated;
-- 3. Over the cap, even a real friend's number matches nothing (no error).
select is((select count(*) from public.match_contacts(array['+15550170002'])),
  0::bigint, 'a over the cap: b''s number finds nobody (before the fix it found b)');
reset role;
select is((select m.numbers from lore_private.match_contacts_usage m
           where m.user_id = '00000000-0000-4000-a000-0000000c0a01' and m.day = current_date),
  5, 'a: numbers past the cap are not counted');

-- 4. Another account has its own allowance.
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000c0a03","role":"authenticated"}';
set local role authenticated;
select results_eq(
  $$ select id, matched_phone from public.match_contacts(array['+15550170002']) $$,
  $$ values ('00000000-0000-4000-a000-0000000c0a02'::uuid, '+15550170002'::text) $$,
  'c: b''s number finds b (own allowance)');
reset role;

-- 5. A new day: a's count starts again and yesterday's row is cleared.
update lore_private.match_contacts_usage set day = current_date - 1
where user_id = '00000000-0000-4000-a000-0000000c0a01';
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000c0a01","role":"authenticated"}';
set local role authenticated;
select results_eq(
  $$ select id from public.match_contacts(array['+15550170002']) $$,
  $$ values ('00000000-0000-4000-a000-0000000c0a02'::uuid) $$,
  'a the next day: b''s number finds b again');
reset role;
select is((select m.numbers from lore_private.match_contacts_usage m
           where m.user_id = '00000000-0000-4000-a000-0000000c0a01' and m.day = current_date - 1),
  5, 'a: yesterday''s count is kept, for the weekly cap (20261228201000_numbers_and_homes.sql)');
update lore_private.match_contacts_usage set day = current_date - 7
where user_id = '00000000-0000-4000-a000-0000000c0a01' and day = current_date - 1;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000c0a01","role":"authenticated"}';
set local role authenticated;
select from public.match_contacts(array['+15550170002']);
reset role;
select is((select count(*) from lore_private.match_contacts_usage m
           where m.user_id = '00000000-0000-4000-a000-0000000c0a01' and m.day < current_date),
  0::bigint, 'a: a count over 7 days old is deleted');

-- 6. No signed-in user (no sub in the claims): nothing.
set local request.jwt.claims = '{}';
select is((select count(*) from public.match_contacts(array['+15550170002'])),
  0::bigint, 'no signed-in user: nothing returned');

select * from finish();
rollback;
