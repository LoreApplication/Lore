-- supabase/tests/invite_code_safe_alphabet.sql
--
-- pgTAP tests for supabase/migrations/20261213233000_invite_code_safe_alphabet.sql
-- (CB-95): new invite codes use the 24-symbol alphabet with no vowels, and codes
-- in the older formats still work.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after
-- every file in supabase/migrations is applied there:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/invite_code_safe_alphabet.sql
--     or  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/invite_code_safe_alphabet.sql
-- It is one transaction: it inserts throwaway users and invites, and the final
-- ROLLBACK undoes all of it.
--
-- What it covers
--   1. 200 new profiles, made through the real insert trigger: every code is 20
--      characters from the new alphabet, whatever code the client sent.
--   2. The trigger still refuses a profile with no invite.
--   3. Old-format codes still pass code_is_valid (as anon) and redeem_invite (as
--      a new user), and aren't rewritten. The person who joins with one gets a
--      new-format code.
--
-- People (fixed uuids so the script is repeatable), all ending c95 + three digits.
--   001-200  new profiles for part 1
--   901      has a 20-character code in the old 32-symbol alphabet
--   902      has a short code in the oldest format (letters plus four digits)
--   903      joins with 901's code

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(18);

create temp table people on commit drop as
select n,
       ('00000000-0000-4000-a000-000000c95' || lpad(n::text, 3, '0'))::uuid as id,
       ('00000000-0000-4000-e000-000000c95' || lpad(n::text, 3, '0'))::uuid as invite_id
from (select generate_series(1, 200) as n union all select generate_series(901, 903)) s;

insert into auth.users (id, email)
select p.id, 'cb95-' || p.n || '@test.local' from people p;

-- users_require_invite refuses a public.users row without an invites row for
-- it, so the invites go in first. 903 gets theirs from redeem_invite in part 3.
insert into public.invites (id, inviter_id, invitee_id, code_used)
select p.invite_id, null, p.id, 'CB95-TEST' from people p where p.n <> 903;

insert into public.users (id, username, display_name, invite_code)
select p.id, 'test_cb95_' || p.n, 'CB-95 ' || p.n, 'CLIENT' || p.n
from people p where p.n <> 903;

create temp table new_codes on commit drop as
select u.invite_code::text as code
from public.users u join people p on p.id = u.id
where p.n <= 200;


-- 1. New codes ---------------------------------------------------------------------------
select is((select count(*)::int from new_codes), 200, '1: 200 profiles were made');
select is((select count(*)::int from new_codes
           where code ~ '^[BCDFGHJLMNPQRSTVWXZ26789]{20}$'), 200,
          '1: every new code is 20 characters from the new alphabet');
select is((select count(*)::int from new_codes where code ~* '[AEIOUY]'), 0,
          '1: no new code has a vowel');
select is((select count(*)::int from new_codes where code ~* '[01345K]'), 0,
          '1: no new code has 0, 1, 3, 4, 5 or K');
select is((select count(distinct code)::int from new_codes), 200, '1: the codes are all different');
-- 4,000 characters, so the chance that a fair draw misses any one symbol is
-- about 10^-72.
select is((select string_agg(distinct s.ch collate "C", '' order by s.ch collate "C")
           from new_codes c, regexp_split_to_table(c.code, '') as s(ch)),
          '26789BCDFGHJLMNPQRSTVWXZ', '1: all 24 symbols are used');


-- 2. The invite check ----------------------------------------------------------------------
select throws_ok(
  $$insert into public.users (id, username)
    values ('00000000-0000-4000-a000-000000c95999', 'test_cb95_uninvited')$$,
  '42501', null, '2: a profile with no invite is still refused');
select ok(not has_function_privilege('anon', 'public.users_require_invite()', 'EXECUTE')
          and not has_function_privilege('authenticated', 'public.users_require_invite()', 'EXECUTE'),
          '2: the app roles still can''t execute users_require_invite()');


-- 3. Old-format codes ------------------------------------------------------------------------
update public.users set invite_code = 'AEUYK345BCDFGHJLMN26'
where id = '00000000-0000-4000-a000-000000c95901';
update public.users set invite_code = 'TESTER0134'
where id = '00000000-0000-4000-a000-000000c95902';

-- Answers are collected under the caller's role and checked as postgres, because
-- pgTAP's own tables belong to postgres.
create temp table got (step text primary key, answer boolean) on commit drop;
grant insert on got to anon, authenticated;
create temp table one_new_code on commit drop as select min(code) as code from new_codes;
grant select on one_new_code to anon;

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
insert into got values
  ('old', public.code_is_valid('AEUYK345BCDFGHJLMN26')),
  ('old typed', public.code_is_valid(' aeuyk345bcdfghjlmn26 ')),
  ('oldest', public.code_is_valid('TESTER0134')),
  ('new', public.code_is_valid((select code from one_new_code))),
  ('unknown', public.code_is_valid('AEUYK345BCDFGHJLMN27'));
reset role;

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000c95903","role":"authenticated"}';
insert into got values ('redeem', public.redeem_invite('AEUYK345BCDFGHJLMN26'));
reset role;
set local request.jwt.claims = '';

insert into public.users (id, username, display_name)
values ('00000000-0000-4000-a000-000000c95903', 'test_cb95_903', 'CB-95 903');

select is((select answer from got where step = 'old'), true,
          '3: a 20-character code in the old alphabet is valid');
select is((select answer from got where step = 'old typed'), true,
          '3: the same code in lowercase with spaces around it is valid');
select is((select answer from got where step = 'oldest'), true,
          '3: a short letters-plus-digits code is valid while someone has it');
select is((select answer from got where step = 'new'), true, '3: a new-format code is valid');
select is((select answer from got where step = 'unknown'), false, '3: a code nobody has is not valid');
select is((select answer from got where step = 'redeem'), true, '3: redeem_invite accepts the old-format code');
select is((select i.inviter_id from public.invites i
           where i.invitee_id = '00000000-0000-4000-a000-000000c95903'
             and i.code_used = 'AEUYK345BCDFGHJLMN26'),
          '00000000-0000-4000-a000-000000c95901'::uuid,
          '3: the invite is recorded against the old code''s owner');
select ok(exists (select 1 from public.follows f
                  where f.follower_id = '00000000-0000-4000-a000-000000c95903'
                    and f.following_id = '00000000-0000-4000-a000-000000c95901'),
          '3: the new user follows the old code''s owner');
select matches((select u.invite_code::text from public.users u
                where u.id = '00000000-0000-4000-a000-000000c95903'),
               '^[BCDFGHJLMNPQRSTVWXZ26789]{20}$',
               '3: someone who joins with an old code gets a new-format code');
select is((select u.invite_code::text from public.users u
           where u.id = '00000000-0000-4000-a000-000000c95901'),
          'AEUYK345BCDFGHJLMN26', '3: the old code itself is left alone');

select * from finish();

rollback;
