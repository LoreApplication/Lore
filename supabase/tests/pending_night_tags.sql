-- supabase/tests/pending_night_tags.sql
--
-- pgTAP tests for public.pending_night_tags and public.claim_pending_night_tag
-- as defined by supabase/migrations/20261212190000_pending_night_tags.sql.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after
-- every file in supabase/migrations is applied there:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/pending_night_tags.sql
--     or  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/pending_night_tags.sql
-- It is one transaction: it inserts throwaway users, nights, rows and blocks,
-- and the final ROLLBACK undoes all of it.
--
-- People (fixed uuids so the script is repeatable).
--   a  inviter: owns night 1 (public, "Friday at Trick Dog") and night 2 (private)
--   b  claimer
--   c  someone else who gets b's link
--   d  a blocks d
--   e  e blocks a
--   f  owns night 3 (a can't add people to it)
--   g  claims an expired token
--   h  claims the private night's token

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(49);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-000000000c0a', 'pn-a@test.local'),
  ('00000000-0000-4000-a000-000000000c0b', 'pn-b@test.local'),
  ('00000000-0000-4000-a000-000000000c0c', 'pn-c@test.local'),
  ('00000000-0000-4000-a000-000000000c0d', 'pn-d@test.local'),
  ('00000000-0000-4000-a000-000000000c0e', 'pn-e@test.local'),
  ('00000000-0000-4000-a000-000000000c0f', 'pn-f@test.local'),
  ('00000000-0000-4000-a000-000000000c10', 'pn-g@test.local'),
  ('00000000-0000-4000-a000-000000000c11', 'pn-h@test.local');

-- users_require_invite refuses a public.users row without an invites row.
insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'PENDING-TEST'
from auth.users u
where u.email like 'pn-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-000000000c0a', 'test_pn_a', 'Inviter'),
  ('00000000-0000-4000-a000-000000000c0b', 'test_pn_b', 'Claimer'),
  ('00000000-0000-4000-a000-000000000c0c', 'test_pn_c', 'Other'),
  ('00000000-0000-4000-a000-000000000c0d', 'test_pn_d', 'Blocked'),
  ('00000000-0000-4000-a000-000000000c0e', 'test_pn_e', 'Blocker'),
  ('00000000-0000-4000-a000-000000000c0f', 'test_pn_f', 'Stranger'),
  ('00000000-0000-4000-a000-000000000c10', 'test_pn_g', 'Late'),
  ('00000000-0000-4000-a000-000000000c11', 'test_pn_h', 'Private')
  on conflict (id) do nothing;

insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-000000000c01', '00000000-0000-4000-a000-000000000c0a', 'Friday at Trick Dog', 'Priya and Dev', '2026-12-11', 'public'),
  ('00000000-0000-4000-b000-000000000c02', '00000000-0000-4000-a000-000000000c0a', 'Quiet one', 'Sam', '2026-12-10', 'private'),
  ('00000000-0000-4000-b000-000000000c03', '00000000-0000-4000-a000-000000000c0f', 'Not yours', '', '2026-12-09', 'public');

insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-000000000c0a', '00000000-0000-4000-a000-000000000c0d'),  -- a blocks d
  ('00000000-0000-4000-a000-000000000c0e', '00000000-0000-4000-a000-000000000c0a');  -- e blocks a

-- Tokens, read back as postgres between role switches.
create temp table tok (k text primary key, token text) on commit drop;
grant all on tok to authenticated;
create temp table got (k text primary key, status text, night_id uuid, night_title text) on commit drop;
grant all on got to authenticated;


-- 1. Shape and grants --------------------------------------------------------------
select has_table('public', 'pending_night_tags', 'pending_night_tags exists');
select ok((select relrowsecurity from pg_class where oid = 'public.pending_night_tags'::regclass),
          'RLS is on');
select ok(not has_table_privilege('anon', 'public.pending_night_tags', 'SELECT')
          and not has_table_privilege('anon', 'public.pending_night_tags', 'INSERT'),
          'anon can neither read nor insert');
select ok(not has_table_privilege('authenticated', 'public.pending_night_tags', 'UPDATE'),
          'authenticated cannot update');
select ok(has_column_privilege('authenticated', 'public.pending_night_tags', 'night_id', 'INSERT')
          and has_column_privilege('authenticated', 'public.pending_night_tags', 'display_name', 'INSERT')
          and has_column_privilege('authenticated', 'public.pending_night_tags', 'phone_hash', 'INSERT'),
          'authenticated inserts night_id, display_name and phone_hash');
select ok(not has_column_privilege('authenticated', 'public.pending_night_tags', 'token', 'INSERT')
          and not has_column_privilege('authenticated', 'public.pending_night_tags', 'inviter_id', 'INSERT')
          and not has_column_privilege('authenticated', 'public.pending_night_tags', 'expires_at', 'INSERT')
          and not has_column_privilege('authenticated', 'public.pending_night_tags', 'claimed_by', 'INSERT')
          and not has_column_privilege('authenticated', 'public.pending_night_tags', 'claimed_at', 'INSERT'),
          'token, inviter, expiry and claim columns come from defaults only');
select ok((select prosecdef from pg_proc where oid = 'public.claim_pending_night_tag(text)'::regprocedure),
          'claim_pending_night_tag is SECURITY DEFINER');
select ok(exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) c(s)
                  where p.oid = 'public.claim_pending_night_tag(text)'::regprocedure
                    and c.s in ('search_path=""', 'search_path=')),
          'claim_pending_night_tag has an empty search_path');
select ok(has_function_privilege('authenticated', 'public.claim_pending_night_tag(text)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.claim_pending_night_tag(text)', 'EXECUTE'),
          'claim_pending_night_tag: authenticated only');
-- The app hashes the E.164 number with SHA-256 (PhoneHash in the app); the same
-- vector is in LoreAppTests, so both sides agree on the format.
select is(encode(sha256(convert_to('+15552010001', 'UTF8')), 'hex'),
          '74be353cde383ad65d836254153b9d25613fb7fbf989d172a643ce170e44791d',
          'phone_hash format: lowercase hex sha256 of the E.164 string');


-- 2. The inviter adds people (as a) -------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000c0a","role":"authenticated"}';

select lives_ok($$
  with ins as (
    insert into public.pending_night_tags (night_id, display_name, phone_hash)
    values ('00000000-0000-4000-b000-000000000c01', 'Priya',
            '74be353cde383ad65d836254153b9d25613fb7fbf989d172a643ce170e44791d')
    returning token)
  insert into tok select 'priya', token from ins
$$, 'the owner adds someone to their own night');

select lives_ok($$
  with ins as (
    insert into public.pending_night_tags (night_id, display_name)
    values ('00000000-0000-4000-b000-000000000c01', 'Dev'),
           ('00000000-0000-4000-b000-000000000c01', 'Dee'),
           ('00000000-0000-4000-b000-000000000c01', 'Eli'),
           ('00000000-0000-4000-b000-000000000c01', 'Gus'),
           ('00000000-0000-4000-b000-000000000c01', 'Mine'),
           ('00000000-0000-4000-b000-000000000c02', 'Hana')
    returning display_name, token)
  insert into tok select lower(display_name), token from ins
$$, 'two people in a row on one night (no phone number needed), and one on a private night');

select is((select count(*)::int from public.pending_night_tags), 7, 'the inviter reads their own rows');
select ok((select bool_and(token ~ '^[0-9a-f]{32}$') from tok), 'every token is 32 hex characters (128 bits)');
select is((select count(distinct token)::int from tok), 7, 'every token is different');
select ok((select bool_and(inviter_id = '00000000-0000-4000-a000-000000000c0a'
                           and expires_at between now() + interval '29 days 23 hours' and now() + interval '30 days 1 hour'
                           and claimed_by is null and claimed_at is null)
           from public.pending_night_tags),
          'inviter is the caller, expiry 30 days out, unclaimed');

select throws_ok($$
  insert into public.pending_night_tags (night_id, display_name)
  values ('00000000-0000-4000-b000-000000000c03', 'Sneaky')
$$, '42501', null, 'nobody adds people to a night they do not own');

select throws_ok($$
  insert into public.pending_night_tags (night_id, display_name, token)
  values ('00000000-0000-4000-b000-000000000c01', 'Chosen', '0123456789abcdef0123456789abcdef')
$$, '42501', null, 'the app cannot choose a token');

select throws_ok($$
  insert into public.pending_night_tags (night_id, display_name, phone_hash)
  values ('00000000-0000-4000-b000-000000000c01', 'Raw', '+15552010001')
$$, '23514', null, 'a raw phone number is refused: hashes only');

select throws_ok($$
  insert into public.pending_night_tags (night_id, display_name)
  values ('00000000-0000-4000-b000-000000000c01', '   ')
$$, '23514', null, 'a blank name is refused');

select throws_ok($$
  update public.pending_night_tags set expires_at = now() + interval '1 year'
$$, '42501', null, 'the inviter cannot extend or edit a row');


-- 3. Nobody else reads or deletes them (as c) -----------------------------------------
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000c0c","role":"authenticated"}';
select is((select count(*)::int from public.pending_night_tags), 0, 'someone else reads none of them');
delete from public.pending_night_tags;
reset role;
set local request.jwt.claims = '';
select is((select count(*)::int from public.pending_night_tags), 7, 'and deletes none of them');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.pending_night_tags $$, '42501', null, 'anon cannot read the table');
select throws_ok($$ select * from public.claim_pending_night_tag('00000000000000000000000000000000') $$,
                 '42501', null, 'anon cannot call claim_pending_night_tag');
reset role;
set local request.jwt.claims = '';

-- Expire Gus's token (as postgres).
update public.pending_night_tags set expires_at = now() - interval '1 minute'
where token = (select token from tok where k = 'gus');


-- 4. Claiming ----------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated"}';
select throws_ok($$ select * from public.claim_pending_night_tag('00000000000000000000000000000000') $$,
                 '42501', null, 'a caller with no user id is refused');

-- b claims Priya's link: tagged on night 1 by a, and told the night's title.
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000c0b","role":"authenticated"}';
insert into got select 'b1', * from public.claim_pending_night_tag((select token from tok where k = 'priya'));
-- Again, uppercased with spaces around it: the same answer.
insert into got select 'b2', * from public.claim_pending_night_tag(upper(' ' || (select token from tok where k = 'priya') || ' '));
reset role;
set local request.jwt.claims = '';

select is((select status from got where k = 'b1'), 'claimed', 'b claims the link');
select is((select night_id from got where k = 'b1'), '00000000-0000-4000-b000-000000000c01'::uuid, 'and gets its night');
select is((select night_title from got where k = 'b1'), 'Friday at Trick Dog', 'and its title');
select is((select count(*)::int from public.night_tags
           where night_id = '00000000-0000-4000-b000-000000000c01'
             and tagged_user_id = '00000000-0000-4000-a000-000000000c0b'
             and tagged_by = '00000000-0000-4000-a000-000000000c0a'
             and stop_id is null), 1,
          'one normal whole-night tag, tagged by the inviter');
select ok((select claimed_by = '00000000-0000-4000-a000-000000000c0b' and claimed_at is not null
           from public.pending_night_tags where token = (select token from tok where k = 'priya')),
          'the row is marked claimed by b');
select is((select status || '/' || night_title from got where k = 'b2'), 'claimed/Friday at Trick Dog',
          'claiming again is idempotent (case and spaces ignored)');

-- The inviter removes the tag; b's link doesn't put it back.
delete from public.night_tags
where night_id = '00000000-0000-4000-b000-000000000c01' and tagged_user_id = '00000000-0000-4000-a000-000000000c0b';
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000c0b","role":"authenticated"}';
insert into got select 'b3', * from public.claim_pending_night_tag((select token from tok where k = 'priya'));

-- c has b's link: reads as an unknown token.
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000c0c","role":"authenticated"}';
insert into got select 'c1', * from public.claim_pending_night_tag((select token from tok where k = 'priya'));
insert into got select 'c2', * from public.claim_pending_night_tag('ffffffffffffffffffffffffffffffff');
insert into got select 'c3', * from public.claim_pending_night_tag('not a token; drop table x');
insert into got select 'c4', * from public.claim_pending_night_tag(null);

-- a opens their own link.
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000c0a","role":"authenticated"}';
insert into got select 'a1', * from public.claim_pending_night_tag((select token from tok where k = 'mine'));

-- d (blocked by a) and e (blocks a).
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000c0d","role":"authenticated"}';
insert into got select 'd1', * from public.claim_pending_night_tag((select token from tok where k = 'dee'));
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000c0e","role":"authenticated"}';
insert into got select 'e1', * from public.claim_pending_night_tag((select token from tok where k = 'eli'));

-- g: an expired token.
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000c10","role":"authenticated"}';
insert into got select 'g1', * from public.claim_pending_night_tag((select token from tok where k = 'gus'));

-- h: the private night's token.
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000c11","role":"authenticated"}';
insert into got select 'h1', * from public.claim_pending_night_tag((select token from tok where k = 'hana'));
reset role;
set local request.jwt.claims = '';

select is((select status from got where k = 'b3'), 'claimed', 'a claimed link still answers claimed for its claimer');
select is((select count(*)::int from public.night_tags
           where night_id = '00000000-0000-4000-b000-000000000c01'
             and tagged_user_id = '00000000-0000-4000-a000-000000000c0b'), 0,
          'but a tag the inviter removed is not put back');
select is((select status || coalesce(night_id::text, '') || coalesce(night_title, '') from got where k = 'c1'),
          'invalid', 'someone else holding a claimed link gets invalid and no night');
select is((select string_agg(status, ',' order by k) from got where k in ('c2', 'c3', 'c4')),
          'invalid,invalid,invalid', 'unknown, malformed and null tokens are invalid');
select is((select status from got where k = 'a1'), 'own', 'the inviter cannot claim their own link');
select is((select status || coalesce(night_id::text, '') from got where k = 'd1'), 'invalid',
          'a blocked claimer gets invalid (the block is not revealed)');
select is((select status || coalesce(night_id::text, '') from got where k = 'e1'), 'invalid',
          'a claimer who blocked the inviter gets invalid');
select is((select status from got where k = 'g1'), 'expired', 'an expired token is refused');
select is((select count(*)::int from public.pending_night_tags
           where token in (select token from tok where k in ('mine', 'dee', 'eli', 'gus'))
             and claimed_by is null and claimed_at is null), 4,
          'own, blocked and expired tokens stay unclaimed');
select is((select count(*)::int from public.night_tags
           where tagged_user_id in ('00000000-0000-4000-a000-000000000c0c', '00000000-0000-4000-a000-000000000c0d',
                                    '00000000-0000-4000-a000-000000000c0e', '00000000-0000-4000-a000-000000000c10')), 0,
          'and none of them tags anyone');
select is((select status || '/' || night_id::text || '/' || coalesce(night_title, '(none)') from got where k = 'h1'),
          'claimed/00000000-0000-4000-b000-000000000c02/(none)',
          'a private night is claimed, without its title');


-- 5. Cap and cascade ---------------------------------------------------------------------
insert into public.pending_night_tags (night_id, inviter_id, display_name)
select '00000000-0000-4000-b000-000000000c01', '00000000-0000-4000-a000-000000000c0a', 'Filler ' || g
from generate_series(1, 44) g;   -- 6 already on night 1, so 50 now
select throws_ok($$
  insert into public.pending_night_tags (night_id, inviter_id, display_name)
  values ('00000000-0000-4000-b000-000000000c01', '00000000-0000-4000-a000-000000000c0a', 'One too many')
$$, '54000', null, 'at most 50 per night');

delete from public.nights where id = '00000000-0000-4000-b000-000000000c01';
select is((select count(*)::int from public.pending_night_tags
           where night_id = '00000000-0000-4000-b000-000000000c01'), 0,
          'deleting the night deletes its pending rows');

-- 6. Review fixes: a block closes an old link, and a private account's title stays private
-- (as postgres for the setup, then as j).
--   i  a private account that owns night 5 (public)
--   j  claims the links below
insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-000000000c12', 'pn-i@test.local'),
  ('00000000-0000-4000-a000-000000000c13', 'pn-j@test.local');
insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'PENDING-TEST'
from auth.users u
where u.email in ('pn-i@test.local', 'pn-j@test.local')
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);
insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-000000000c12', 'test_pn_i', 'Private inviter'),
  ('00000000-0000-4000-a000-000000000c13', 'test_pn_j', 'Late claimer')
  on conflict (id) do nothing;
update public.users set is_private = true where id = '00000000-0000-4000-a000-000000000c12';
insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-000000000c04', '00000000-0000-4000-a000-000000000c0a', 'Saturday at Zed', '', '2026-12-12', 'public'),
  ('00000000-0000-4000-b000-000000000c05', '00000000-0000-4000-a000-000000000c12', 'Private account night', '', '2026-12-12', 'public');
insert into public.pending_night_tags (night_id, inviter_id, display_name) values
  ('00000000-0000-4000-b000-000000000c04', '00000000-0000-4000-a000-000000000c0a', 'Zed'),
  ('00000000-0000-4000-b000-000000000c05', '00000000-0000-4000-a000-000000000c12', 'Ivy');
delete from tok;
insert into tok select lower(display_name), token from public.pending_night_tags
where display_name in ('Zed', 'Ivy');
delete from got;

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000c13","role":"authenticated"}';
insert into got select 'j1', * from public.claim_pending_night_tag((select token from tok where k = 'zed'));
insert into got select 'j3', * from public.claim_pending_night_tag((select token from tok where k = 'ivy'));
reset role;
set local request.jwt.claims = '';

-- a then blocks j and removes j's tag; j's old link must not read the night again.
insert into public.blocks (blocker_id, blocked_id)
values ('00000000-0000-4000-a000-000000000c0a', '00000000-0000-4000-a000-000000000c13');
delete from public.night_tags
where night_id = '00000000-0000-4000-b000-000000000c04'
  and tagged_user_id = '00000000-0000-4000-a000-000000000c13';
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000c13","role":"authenticated"}';
insert into got select 'j2', * from public.claim_pending_night_tag((select token from tok where k = 'zed'));
reset role;
set local request.jwt.claims = '';

select is((select status || '/' || coalesce(night_title, '(none)') from got where k = 'j1'),
          'claimed/Saturday at Zed', 'claim: a public night by a public account still answers with its title');
select is((select status || coalesce(night_id::text, '') || coalesce(night_title, '') from got where k = 'j2'),
          'invalid', 'claim, then block, then claim again: invalid, with no night and no title');
select is((select count(*)::int from public.night_tags
           where night_id = '00000000-0000-4000-b000-000000000c04'
             and tagged_user_id = '00000000-0000-4000-a000-000000000c13'), 0,
          'and the blocked claimer is not tagged again');
select is((select status || '/' || coalesce(night_title, '(none)') from got where k = 'j3'),
          'claimed/(none)', 'a private-account inviter: claimed, but the night title is not returned');

select * from finish();
rollback;
