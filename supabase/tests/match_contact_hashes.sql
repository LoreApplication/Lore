-- supabase/tests/match_contact_hashes.sql
--
-- pgTAP tests for supabase/migrations/20261220050000_match_contact_hashes.sql: first run's
-- "Already on Lore" matches hashed, normalised phone numbers, with a rate limit and nothing kept.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/match_contact_hashes.sql
-- One transaction: the final ROLLBACK undoes everything, the cap change included.
--
-- People: a (caller), b ("555-201-0002" as typed at sign-up), c ("+44 20 7946 0958"),
-- d ("(555) 201-0004", blocked by a), e (caller with a tiny allowance).
-- Test vectors (lowercase hex SHA-256 of the E.164 string, the same as the app's PhoneHash):
--   +15552010001  74be353cde383ad65d836254153b9d25613fb7fbf989d172a643ce170e44791d
--   +15552010002  9abf474ff29766f8c09b2f702b52a80123e8e041278481cd4c1ed5a33161d23d
--   +442079460958 f0bf0228144d9fe2bdf1da2d8ca698f17bf1410ee688b075c27062e47b6f0b6d
--   +15552010004  95a34bb88b2c62402135b61dca5da6bcd1e5a0771fcc922871ef9800fff64eaf
--   +15552010009  7990cba4826e4a4cc0f1717707ad65ac7cb7437cfbae9a843839098ff64326fa (nobody)

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(22);

-- Shape and grants
select has_function('public', 'match_contact_hashes', array['text[]'], 'match_contact_hashes(text[]) exists');
select ok(not has_function_privilege('anon', 'public.match_contact_hashes(text[])', 'EXECUTE'),
  'anon cannot call it');
select ok(not has_function_privilege('authenticated', 'lore_private.phone_hash(text)', 'EXECUTE'),
  'the app roles cannot call the hash helper');

-- Normalising: the app's PhoneNumber.e164 vectors
select is(lore_private.phone_e164('(555) 201-0001'), '+15552010001', 'e164: (555) 201-0001');
select is(lore_private.phone_e164('1 555 201 0001'), '+15552010001', 'e164: 1 555 201 0001');
select is(lore_private.phone_e164('+1 (555) 201-0001'), '+15552010001', 'e164: +1 (555) 201-0001');
select is(lore_private.phone_e164('+44 20 7946 0958'), '+442079460958', 'e164: +44 20 7946 0958');
select ok(lore_private.phone_e164('201-0001') is null, 'e164: too short');
select ok(lore_private.phone_e164('+1 055 201 0001') is null, 'e164: area code starting with 0');
select ok(lore_private.phone_e164('(555) 101-0001') is null, 'e164: exchange starting with 1');
select ok(lore_private.phone_e164('call 555 201 0001') is null, 'e164: a letter');

-- Hashing
select is(lore_private.phone_hash('555.201.0001'),
  '74be353cde383ad65d836254153b9d25613fb7fbf989d172a643ce170e44791d', 'hash of +15552010001');
select is(lore_private.phone_hash('+44 20 7946 0958'),
  'f0bf0228144d9fe2bdf1da2d8ca698f17bf1410ee688b075c27062e47b6f0b6d', 'hash of +442079460958');

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-0000000c4a01', 'mch-a@test.local'),
  ('00000000-0000-4000-a000-0000000c4a02', 'mch-b@test.local'),
  ('00000000-0000-4000-a000-0000000c4a03', 'mch-c@test.local'),
  ('00000000-0000-4000-a000-0000000c4a04', 'mch-d@test.local'),
  ('00000000-0000-4000-a000-0000000c4a05', 'mch-e@test.local');
insert into public.invites (id, inviter_id, invitee_id, code_used) values
  ('00000000-0000-4000-e000-0000000c4a01', null, '00000000-0000-4000-a000-0000000c4a01', 'MCH-TEST'),
  ('00000000-0000-4000-e000-0000000c4a02', null, '00000000-0000-4000-a000-0000000c4a02', 'MCH-TEST'),
  ('00000000-0000-4000-e000-0000000c4a03', null, '00000000-0000-4000-a000-0000000c4a03', 'MCH-TEST'),
  ('00000000-0000-4000-e000-0000000c4a04', null, '00000000-0000-4000-a000-0000000c4a04', 'MCH-TEST'),
  ('00000000-0000-4000-e000-0000000c4a05', null, '00000000-0000-4000-a000-0000000c4a05', 'MCH-TEST');
insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-0000000c4a01', 'test_mch_a', 'Hash caller'),
  ('00000000-0000-4000-a000-0000000c4a02', 'test_mch_b', 'Dante'),
  ('00000000-0000-4000-a000-0000000c4a03', 'test_mch_c', 'Pisellino'),
  ('00000000-0000-4000-a000-0000000c4a04', 'test_mch_d', 'Blocked'),
  ('00000000-0000-4000-a000-0000000c4a05', 'test_mch_e', 'Small allowance')
on conflict (id) do nothing;
update public.users set phone = '+15552010001' where id = '00000000-0000-4000-a000-0000000c4a01';
update public.users set phone = '555-201-0002' where id = '00000000-0000-4000-a000-0000000c4a02';
update public.users set phone = '+44 20 7946 0958' where id = '00000000-0000-4000-a000-0000000c4a03';
update public.users set phone = '(555) 201-0004' where id = '00000000-0000-4000-a000-0000000c4a04';
insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-0000000c4a01', '00000000-0000-4000-a000-0000000c4a04');

set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000c4a01","role":"authenticated"}';
set local role authenticated;

-- a sends: own number, b's, c's (in capitals), d's (blocked), a nobody, and two malformed strings.
select results_eq(
  $$ select id, matched_hash from public.match_contact_hashes(array[
       '74be353cde383ad65d836254153b9d25613fb7fbf989d172a643ce170e44791d',
       '9abf474ff29766f8c09b2f702b52a80123e8e041278481cd4c1ed5a33161d23d',
       'F0BF0228144D9FE2BDF1DA2D8CA698F17BF1410EE688B075C27062E47B6F0B6D',
       '95a34bb88b2c62402135b61dca5da6bcd1e5a0771fcc922871ef9800fff64eaf',
       '7990cba4826e4a4cc0f1717707ad65ac7cb7437cfbae9a843839098ff64326fa',
       '+15552010002', 'not-a-hash']) order by id $$,
  $$ values ('00000000-0000-4000-a000-0000000c4a02'::uuid, '9abf474ff29766f8c09b2f702b52a80123e8e041278481cd4c1ed5a33161d23d'::text),
            ('00000000-0000-4000-a000-0000000c4a03'::uuid, 'f0bf0228144d9fe2bdf1da2d8ca698f17bf1410ee688b075c27062e47b6f0b6d'::text) $$,
  'a: b and c found by hash (however their numbers were typed); not a, not the blocked d');

select is((select count(*) from public.match_contact_hashes(array['+15552010002', '5552010002'])),
  0::bigint, 'a raw number matches nothing: only hashes are read');
select is((select count(*) from public.match_contact_hashes(null)), 0::bigint, 'null: nothing');
reset role;

-- The rate limit: five well-formed hashes counted (the two malformed strings cost nothing), and
-- the raw-number call cost nothing either.
select is((select m.numbers from lore_private.match_contacts_usage m
           where m.user_id = '00000000-0000-4000-a000-0000000c4a01' and m.day = current_date),
  5, 'a: five hashes counted toward the shared daily cap');

-- Nothing sent is kept: the counter is the only thing written, and it holds no hash.
select is((select count(*)::integer from information_schema.columns
           where table_schema = 'lore_private' and table_name = 'match_contacts_usage'),
  3, 'the usage table is still just user, day and count');
select is((select count(*) from public.pending_night_tags
           where phone_hash = '7990cba4826e4a4cc0f1717707ad65ac7cb7437cfbae9a843839098ff64326fa'),
  0::bigint, 'a non-user''s hash was not stored');

-- e has an allowance of 1 left: only the first hash (in sorted order) is checked.
insert into public.algo_params (key, value) values ('match_contacts_daily_cap', 3)
on conflict (key) do update set value = excluded.value;
insert into lore_private.match_contacts_usage (user_id, day, numbers)
values ('00000000-0000-4000-a000-0000000c4a05', current_date, 2);
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000c4a05","role":"authenticated"}';
set local role authenticated;
select results_eq(
  $$ select id from public.match_contact_hashes(array[
       'f0bf0228144d9fe2bdf1da2d8ca698f17bf1410ee688b075c27062e47b6f0b6d',
       '9abf474ff29766f8c09b2f702b52a80123e8e041278481cd4c1ed5a33161d23d']) $$,
  $$ values ('00000000-0000-4000-a000-0000000c4a02'::uuid) $$,
  'e near the cap: one hash checked (9abf... sorts first), so only b');
select is((select count(*) from public.match_contact_hashes(array[
       'f0bf0228144d9fe2bdf1da2d8ca698f17bf1410ee688b075c27062e47b6f0b6d'])),
  0::bigint, 'e over the cap: nothing, and no error');
reset role;
select is((select m.numbers from lore_private.match_contacts_usage m
           where m.user_id = '00000000-0000-4000-a000-0000000c4a05' and m.day = current_date),
  3, 'e: counted up to the cap, never past it');

select * from finish();
rollback;
