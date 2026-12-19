-- supabase/tests/match_contacts_count_numbers.sql
--
-- pgTAP tests for supabase/migrations/20261217233000_match_contacts_count_numbers.sql: the
-- match_contacts daily cap counts phone numbers, not the spellings the app sends for each one.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/match_contacts_count_numbers.sql
-- One transaction: the final ROLLBACK undoes everything, the cap change included.
--
-- People: a and c (callers), b (+15550180002) and d (+15550180004) on Lore.
-- The cap is set to 5 for this file. Checks 2 and 7 fail before the migration: the eight
-- spellings of two numbers counted 8 (over the cap), and c's 18 spellings of six numbers were cut
-- to the first 5 strings, so b and d went unmatched.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(8);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-0000000c0b01', 'mcn-a@test.local'),
  ('00000000-0000-4000-a000-0000000c0b02', 'mcn-b@test.local'),
  ('00000000-0000-4000-a000-0000000c0b03', 'mcn-c@test.local'),
  ('00000000-0000-4000-a000-0000000c0b04', 'mcn-d@test.local');
insert into public.invites (id, inviter_id, invitee_id, code_used) values
  ('00000000-0000-4000-e000-0000000c0b01', null, '00000000-0000-4000-a000-0000000c0b01', 'MCN-TEST'),
  ('00000000-0000-4000-e000-0000000c0b02', null, '00000000-0000-4000-a000-0000000c0b02', 'MCN-TEST'),
  ('00000000-0000-4000-e000-0000000c0b03', null, '00000000-0000-4000-a000-0000000c0b03', 'MCN-TEST'),
  ('00000000-0000-4000-e000-0000000c0b04', null, '00000000-0000-4000-a000-0000000c0b04', 'MCN-TEST');
insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-0000000c0b01', 'test_mcn_a', 'Count caller'),
  ('00000000-0000-4000-a000-0000000c0b02', 'test_mcn_b', 'Dante'),
  ('00000000-0000-4000-a000-0000000c0b03', 'test_mcn_c', 'Count other'),
  ('00000000-0000-4000-a000-0000000c0b04', 'test_mcn_d', 'Kemi')
on conflict (id) do nothing;
update public.users set phone = '+15550180002' where id = '00000000-0000-4000-a000-0000000c0b02';
update public.users set phone = '+15550180004' where id = '00000000-0000-4000-a000-0000000c0b04';

insert into public.algo_params (key, value) values ('match_contacts_daily_cap', 5)
on conflict (key) do update set value = excluded.value;

set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000c0b01","role":"authenticated"}';
set local role authenticated;

-- 1. a sends b's number in its three US spellings and a UK number in its five (as the app's
--    ContactSync.normalizeVariants does): b is found.
select results_eq(
  $$ select id, matched_phone from public.match_contacts(array[
       '5550180002', '15550180002', '+15550180002',
       '447700900123', '7700900123', '17700900123', '+17700900123', '+447700900123']) $$,
  $$ values ('00000000-0000-4000-a000-0000000c0b02'::uuid, '+15550180002'::text) $$,
  'a: b found from the spellings of two numbers');
reset role;
-- 2. Two numbers, so two counted (before the fix: eight).
select is((select m.numbers from lore_private.match_contacts_usage m
           where m.user_id = '00000000-0000-4000-a000-0000000c0b01' and m.day = current_date),
  2, 'a: two numbers counted, not eight spellings');

set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000c0b01","role":"authenticated"}';
set local role authenticated;
-- 3. One set of 10 digits behind three country codes (and +1) is three numbers, not one: a
--    list of prefixes can't stretch one count into many lookups.
select is((select count(*) from public.match_contacts(
            array['+445550189009', '+495550189009', '+335550189009', '+15550189009'])),
  0::bigint, 'a: four prefixes of one number match nobody');
reset role;
select is((select m.numbers from lore_private.match_contacts_usage m
           where m.user_id = '00000000-0000-4000-a000-0000000c0b01' and m.day = current_date),
  5, 'a: three country codes cost three (2 + 3 = the cap of 5)');

set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000c0b01","role":"authenticated"}';
set local role authenticated;
-- 5. Over the cap: nothing, as before.
select is((select count(*) from public.match_contacts(array['+15550180004', '5550180004'])),
  0::bigint, 'a over the cap: d''s number finds nobody');
reset role;
select is((select m.numbers from lore_private.match_contacts_usage m
           where m.user_id = '00000000-0000-4000-a000-0000000c0b01' and m.day = current_date),
  5, 'a: nothing counted past the cap');

set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000c0b03","role":"authenticated"}';
set local role authenticated;
-- 7. c sends six numbers in three spellings each (18 strings) with an allowance of 5: the
--    first five numbers are checked whole, b and d among them.
select results_eq(
  $$ select id from public.match_contacts(array[
       '5550180001', '15550180001', '+15550180001',
       '5550180002', '15550180002', '+15550180002',
       '5550180003', '15550180003', '+15550180003',
       '5550180004', '15550180004', '+15550180004',
       '5550180005', '15550180005', '+15550180005',
       '5550180006', '15550180006', '+15550180006']) order by id $$,
  $$ values ('00000000-0000-4000-a000-0000000c0b02'::uuid), ('00000000-0000-4000-a000-0000000c0b04'::uuid) $$,
  'c: 18 spellings of six numbers check the first five numbers, b and d found');
reset role;
select is((select m.numbers from lore_private.match_contacts_usage m
           where m.user_id = '00000000-0000-4000-a000-0000000c0b03' and m.day = current_date),
  5, 'c: five numbers counted');

select * from finish();
rollback;
