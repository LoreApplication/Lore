-- supabase/tests/claim_pending_night_tags_by_phone.sql
--
-- pgTAP tests for public.claim_pending_night_tags_by_phone() as defined by
-- supabase/migrations/20261217210000_claim_pending_night_tags_by_phone.sql: someone added to a
-- night by phone number gets it when they join with that number, once the number is verified.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/claim_pending_night_tags_by_phone.sql
-- One transaction: it inserts throwaway users, nights, rows and blocks, and the final
-- ROLLBACK undoes all of it.
--
-- People (fixed uuids so the script is repeatable). Numbers are the auth.users form (no "+").
--   a  inviter: owns night 1 (public), 2 (private), 3 (public, b left it); confirmed 15552030009
--   b  joins with a confirmed number, 15552030002: gets nights 1 and 2
--   c  joined with 15552030003, never confirmed: gets nothing
--   d  typed +15552030004 on the profile only (no auth number): gets nothing
--   f  owns night 4 and blocks b
--   g  confirmed 15552030007, but h claimed g's row through its link first
--   h  claims g's row by link
--   k  confirmed 15552030011, whose only row has expired

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(31);

insert into auth.users (id, email, phone, phone_confirmed_at) values
  ('00000000-0000-4000-a000-000000000d0a', 'bp-a@test.local', '15552030009', now()),
  ('00000000-0000-4000-a000-000000000d0b', 'bp-b@test.local', '15552030002', now()),
  ('00000000-0000-4000-a000-000000000d0c', 'bp-c@test.local', '15552030003', null),
  ('00000000-0000-4000-a000-000000000d0d', 'bp-d@test.local', null, null),
  ('00000000-0000-4000-a000-000000000d0f', 'bp-f@test.local', null, null),
  ('00000000-0000-4000-a000-000000000d10', 'bp-g@test.local', '15552030007', now()),
  ('00000000-0000-4000-a000-000000000d11', 'bp-h@test.local', null, null),
  ('00000000-0000-4000-a000-000000000d12', 'bp-k@test.local', '15552030011', now());

-- users_require_invite refuses a public.users row without an invites row.
insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'PHONE-TEST'
from auth.users u
where u.email like 'bp-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name, phone) values
  ('00000000-0000-4000-a000-000000000d0a', 'test_bp_a', 'Noah', null),
  ('00000000-0000-4000-a000-000000000d0b', 'test_bp_b', 'Sam', null),
  ('00000000-0000-4000-a000-000000000d0c', 'test_bp_c', 'Leo', null),
  -- d's profile number matches a row, but profile numbers are never checked.
  ('00000000-0000-4000-a000-000000000d0d', 'test_bp_d', 'Maya', '+15552030004'),
  ('00000000-0000-4000-a000-000000000d0f', 'test_bp_f', 'Jake', null),
  ('00000000-0000-4000-a000-000000000d10', 'test_bp_g', 'Ben', null),
  ('00000000-0000-4000-a000-000000000d11', 'test_bp_h', 'Dante', null),
  ('00000000-0000-4000-a000-000000000d12', 'test_bp_k', 'Late', null)
  on conflict (id) do nothing;

insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-000000000d01', '00000000-0000-4000-a000-000000000d0a', 'WV Holiday Bar Crawl', 'Sam', '2026-12-12', 'public'),
  ('00000000-0000-4000-b000-000000000d02', '00000000-0000-4000-a000-000000000d0a', 'Quiet one', 'Sam', '2026-12-10', 'private'),
  ('00000000-0000-4000-b000-000000000d03', '00000000-0000-4000-a000-000000000d0a', 'Bar Pisellino', 'Sam', '2026-12-08', 'public'),
  ('00000000-0000-4000-b000-000000000d04', '00000000-0000-4000-a000-000000000d0f', 'Employees Only', 'Sam', '2026-12-07', 'public');

insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-000000000d0f', '00000000-0000-4000-a000-000000000d0b');  -- f blocks b

-- b left night 3 (leave_night's record).
insert into lore_private.night_leaves (night_id, user_id) values
  ('00000000-0000-4000-b000-000000000d03', '00000000-0000-4000-a000-000000000d0b');

-- The app's hash: lowercase hex SHA-256 of the E.164 string.
create temp table h (k text primary key, hash text) on commit drop;
insert into h
select k, encode(sha256(convert_to(e164, 'UTF8')), 'hex')
from (values ('a', '+15552030009'), ('b', '+15552030002'), ('c', '+15552030003'),
             ('d', '+15552030004'), ('g', '+15552030007'), ('k', '+15552030011')) v(k, e164);

-- Rows, as the inviters' app makes them (written here as postgres, with the inviter set).
-- Tokens are read here as postgres: the claimers' role can't read pending rows.
create temp table r (k text primary key, id uuid, token text) on commit drop;
with ins as (
  insert into public.pending_night_tags (night_id, inviter_id, display_name, phone_hash, expires_at)
  values
    ('00000000-0000-4000-b000-000000000d01', '00000000-0000-4000-a000-000000000d0a', 'Sam',  (select hash from h where k = 'b'), now() + interval '30 days'),
    ('00000000-0000-4000-b000-000000000d01', '00000000-0000-4000-a000-000000000d0a', 'Sammy',(select hash from h where k = 'b'), now() + interval '30 days'),
    ('00000000-0000-4000-b000-000000000d02', '00000000-0000-4000-a000-000000000d0a', 'Sam',  (select hash from h where k = 'b'), now() + interval '30 days'),
    ('00000000-0000-4000-b000-000000000d03', '00000000-0000-4000-a000-000000000d0a', 'Sam',  (select hash from h where k = 'b'), now() + interval '30 days'),
    ('00000000-0000-4000-b000-000000000d04', '00000000-0000-4000-a000-000000000d0f', 'Sam',  (select hash from h where k = 'b'), now() + interval '30 days'),
    ('00000000-0000-4000-b000-000000000d01', '00000000-0000-4000-a000-000000000d0a', 'Leo',  (select hash from h where k = 'c'), now() + interval '30 days'),
    ('00000000-0000-4000-b000-000000000d01', '00000000-0000-4000-a000-000000000d0a', 'Maya', (select hash from h where k = 'd'), now() + interval '30 days'),
    ('00000000-0000-4000-b000-000000000d01', '00000000-0000-4000-a000-000000000d0a', 'Ben',  (select hash from h where k = 'g'), now() + interval '30 days'),
    ('00000000-0000-4000-b000-000000000d01', '00000000-0000-4000-a000-000000000d0a', 'Me',   (select hash from h where k = 'a'), now() + interval '30 days'),
    ('00000000-0000-4000-b000-000000000d01', '00000000-0000-4000-a000-000000000d0a', 'Late', (select hash from h where k = 'k'), now() - interval '1 minute')
  returning id, token, night_id, display_name)
insert into r
select case
         when display_name = 'Sam' and night_id = '00000000-0000-4000-b000-000000000d01' then 'b1'
         when display_name = 'Sammy' then 'b1dup'
         when display_name = 'Sam' and night_id = '00000000-0000-4000-b000-000000000d02' then 'b2'
         when display_name = 'Sam' and night_id = '00000000-0000-4000-b000-000000000d03' then 'b3left'
         when display_name = 'Sam' and night_id = '00000000-0000-4000-b000-000000000d04' then 'b4blocked'
         else lower(display_name) end,
       id, token
from ins;

create temp table got (k text, night_id uuid, night_title text) on commit drop;
grant all on got, r, h to authenticated;


-- 1. Shape and grants --------------------------------------------------------------
select has_function('public', 'claim_pending_night_tags_by_phone', array[]::text[],
                    'claim_pending_night_tags_by_phone() exists');
select ok((select prosecdef from pg_proc where oid = 'public.claim_pending_night_tags_by_phone()'::regprocedure),
          'it is SECURITY DEFINER');
select ok(exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) c(s)
                  where p.oid = 'public.claim_pending_night_tags_by_phone()'::regprocedure
                    and c.s in ('search_path=""', 'search_path=')),
          'it has an empty search_path');
select ok(has_function_privilege('authenticated', 'public.claim_pending_night_tags_by_phone()', 'EXECUTE')
          and not has_function_privilege('anon', 'public.claim_pending_night_tags_by_phone()', 'EXECUTE'),
          'authenticated only, never anon');
select ok((select p.prosrc !~ 'public\.users' from pg_proc p
           where p.oid = 'public.claim_pending_night_tags_by_phone()'::regprocedure),
          'it never reads the unverified profile number');


-- 2. Signed out --------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated"}';
select throws_ok('select * from public.claim_pending_night_tags_by_phone()', '42501', null,
                 'no signed-in user: refused');
reset role;
set local request.jwt.claims = '';


-- 3. Before claiming, the claimer can't see a row ------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000d0b","role":"authenticated"}';
select is((select count(*)::int from public.pending_night_tags), 0,
          'b reads no pending rows (not even the ones for their number)');
reset role;
set local request.jwt.claims = '';


-- 4. Numbers that were never verified claim nothing ------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000d0c","role":"authenticated"}';
insert into got select 'c', * from public.claim_pending_night_tags_by_phone();
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000d0d","role":"authenticated"}';
insert into got select 'd', * from public.claim_pending_night_tags_by_phone();
reset role;
set local request.jwt.claims = '';

select is((select count(*)::int from got where k = 'c'), 0, 'an unconfirmed auth number claims nothing');
select ok((select claimed_at is null from public.pending_night_tags where id = (select id from r where k = 'leo')),
          'and its row is left as it was');
select is((select count(*)::int from got where k = 'd'), 0, 'a number typed on the profile claims nothing');
select ok((select claimed_at is null from public.pending_night_tags where id = (select id from r where k = 'maya')),
          'and its row is left as it was');
select is((select count(*)::int from public.night_tags
           where tagged_user_id in ('00000000-0000-4000-a000-000000000d0c', '00000000-0000-4000-a000-000000000d0d')),
          0, 'neither is tagged anywhere');


-- 5. A verified number gets its nights --------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000d0b","role":"authenticated"}';
insert into got select 'b', * from public.claim_pending_night_tags_by_phone();
reset role;
set local request.jwt.claims = '';

select is((select count(*)::int from got where k = 'b'), 2, 'b gets two nights, each once (the duplicate row adds no answer)');
select is((select night_title from got where k = 'b' and night_id = '00000000-0000-4000-b000-000000000d01'),
          'WV Holiday Bar Crawl', 'the public night comes with its title');
select ok(exists (select 1 from got where k = 'b' and night_id = '00000000-0000-4000-b000-000000000d02' and night_title is null),
          'the private night is claimed, without its title');
select is((select tagged_by from public.night_tags
           where night_id = '00000000-0000-4000-b000-000000000d01'
             and tagged_user_id = '00000000-0000-4000-a000-000000000d0b' and stop_id is null),
          '00000000-0000-4000-a000-000000000d0a'::uuid, 'b is tagged on the whole night, tagged by the inviter');
select is((select count(*)::int from public.pending_night_tags
           where id in (select id from r where k in ('b1', 'b1dup', 'b2'))
             and claimed_by = '00000000-0000-4000-a000-000000000d0b' and claimed_at is not null),
          3, 'the rows are marked claimed by b');
select ok((select claimed_at is null from public.pending_night_tags where id = (select id from r where k = 'b4blocked')),
          'a row from someone with a block is passed over and left unclaimed');
select is((select count(*)::int from public.night_tags
           where night_id = '00000000-0000-4000-b000-000000000d04'
             and tagged_user_id = '00000000-0000-4000-a000-000000000d0b'), 0, 'and b is not tagged there');
select ok((select claimed_at is null from public.pending_night_tags where id = (select id from r where k = 'b3left')),
          'a night b left is passed over and left unclaimed');
select is((select count(*)::int from public.night_tags
           where night_id = '00000000-0000-4000-b000-000000000d03'
             and tagged_user_id = '00000000-0000-4000-a000-000000000d0b'), 0, 'and b is not put back on it');


-- 6. Single use --------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000d0b","role":"authenticated"}';
insert into got select 'b-again', * from public.claim_pending_night_tags_by_phone();
reset role;
set local request.jwt.claims = '';
select is((select count(*)::int from got where k = 'b-again'), 0, 'calling again claims nothing new');
select is((select count(*)::int from public.night_tags
           where night_id = '00000000-0000-4000-b000-000000000d01'
             and tagged_user_id = '00000000-0000-4000-a000-000000000d0b'), 1, 'and adds no second tag');

-- The claimed row's link is now b's: anyone else opening it gets 'invalid'.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000d11","role":"authenticated"}';
select is((select status from public.claim_pending_night_tag((select token from r where k = 'b1'))),
          'invalid', 'a row claimed by number can''t then be claimed through its link');
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000d0b","role":"authenticated"}';
select is((select status from public.claim_pending_night_tag((select token from r where k = 'b1'))),
          'claimed', 'while b opening the same link reads it as theirs');
reset role;
set local request.jwt.claims = '';

-- A row its link claimed first is not taken by number.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000d11","role":"authenticated"}';
select is((select status from public.claim_pending_night_tag((select token from r where k = 'ben'))),
          'claimed', 'h claims g''s row through the link');
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000d10","role":"authenticated"}';
insert into got select 'g', * from public.claim_pending_night_tags_by_phone();
reset role;
set local request.jwt.claims = '';
select is((select count(*)::int from got where k = 'g'), 0, 'then g, with the verified number, gets nothing');
select is((select claimed_by from public.pending_night_tags where id = (select id from r where k = 'ben')),
          '00000000-0000-4000-a000-000000000d11'::uuid, 'and the row stays h''s');


-- 7. Expired and own rows -------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000d12","role":"authenticated"}';
insert into got select 'k', * from public.claim_pending_night_tags_by_phone();
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000d0a","role":"authenticated"}';
insert into got select 'a', * from public.claim_pending_night_tags_by_phone();
reset role;
set local request.jwt.claims = '';
select is((select count(*)::int from got where k = 'k'), 0, 'an expired row is not claimed');
select is((select count(*)::int from got where k = 'a'), 0, 'the inviter''s own number on their own night is not claimed');
select ok((select bool_and(claimed_at is null) from public.pending_night_tags
           where id in (select id from r where k in ('late', 'me'))),
          'and both rows are left as they were');

select * from finish();
rollback;
