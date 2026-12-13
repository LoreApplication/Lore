-- supabase/tests/invite_code_blocklist.sql
--
-- pgTAP tests for the invite code generator as defined by
-- supabase/migrations/20261213120000_invite_code_blocklist.sql (CB-95): a new code
-- never contains a blocklisted word, in any case or look-alike spelling.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after
-- every file in supabase/migrations is applied there:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/invite_code_blocklist.sql
--     or  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/invite_code_blocklist.sql
-- It is one transaction: it inserts throwaway users and swaps the blocklist for a
-- stub in section 4, and the final ROLLBACK undoes all of it.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(16);


-- 0. Clients can't call either function ------------------------------------------------
select ok(not has_function_privilege('anon', 'lore_private.invite_code_is_clean(text)', 'EXECUTE')
          and not has_function_privilege('authenticated', 'lore_private.invite_code_is_clean(text)', 'EXECUTE'),
          '0: clients cannot call invite_code_is_clean');
select ok(not has_function_privilege('anon', 'lore_private.generate_invite_code()', 'EXECUTE')
          and not has_function_privilege('authenticated', 'lore_private.generate_invite_code()', 'EXECUTE'),
          '0: clients cannot call generate_invite_code');


-- 1. Blocked ------------------------------------------------------------------------------
-- Each query lists the spellings that got through, so a failure names them.
select is_empty($$
  select w from unnest(array['FUCK', 'SHIT', 'BITCH', 'CUNT', 'COCK', 'DICK', 'PUSSY',
                             'SLUT', 'WHORE', 'ASS', 'TIT', 'SEX', 'NAZI', 'RAPE']) w
  where lore_private.invite_code_is_clean(w) $$,
  '1: plain words are blocked');
select is_empty($$
  select w from unnest(array['fuck', 'Fuck', 'fUcK', 'shit', 'Bitch']) w
  where lore_private.invite_code_is_clean(w) $$,
  '1: case does not matter');
select is_empty($$
  select w from unnest(array[
    'C0CK', 'WH0RE',            -- 0 for O
    'SH1T', 'SHLT', 'D1CK', 'DLCK', 'S1UT', 'SIUT',  -- 1, I and L for each other
    'S3X', 'R4P3',              -- 3 for E, 4 for A
    '4SS', 'A55', '5HIT',       -- 4 for A, 5 for S
    '7IT', 'SHI7', '7W47',      -- 7 for T
    '8ITCH', '8LTCH',           -- 8 for B
    'FVCK', 'CVNT',             -- V for U
    'FA6', 'FA9', 'NA2I',       -- 6 and 9 for G, 2 for Z
    '5hl7', 'pv55y'             -- several at once, lowercase
  ]) w
  where lore_private.invite_code_is_clean(w) $$,
  '1: look-alike spellings are blocked');
select is_empty($$
  select w from unnest(array['FUCKABCDEFGHJKMNPQRS', 'ABCDEFGHFVCKJKMNPQRS',
                             'ABCDEFGHJKMNPQRSFUCK', 'ABCDEFGHJKMNPQRW5HLT']) w
  where lore_private.invite_code_is_clean(w) $$,
  '1: a word at the start, middle or end of a 20-character code is blocked');
select ok(not lore_private.invite_code_is_clean(null), '1: a null code is not clean');


-- 2. Clean codes are still accepted ----------------------------------------------------------
select is_empty($$
  select w from unnest(array['ABCDEFGHJKMNPQRSTUWX', '23456789ABCDEFGHJKMN',
                             'KQ7WXM2RHD9PYBN4CJTG', 'ZPRM8HWK3YDXQ6NBJC5E',
                             'MAYA2345', 'DUCK', 'SHEET', 'TRUCK']) w
  where not lore_private.invite_code_is_clean(w) $$,
  '2: clean codes and harmless near misses pass');


-- 3. What the generator makes -------------------------------------------------------------------
-- Without the blocklist about 2 codes in 100 contain a listed word, so 2000 draws
-- would include around 30.
create temp table made on commit drop as
select lore_private.generate_invite_code() as code from generate_series(1, 2000);

select is((select count(*)::int from made where code ~ '^[A-HJ-NP-Z2-9]{20}$'), 2000,
          '3: every code is 20 characters from the same alphabet as before');
select is_empty('select code from made where not lore_private.invite_code_is_clean(code)',
                '3: no generated code contains a blocked word');
select is((select count(distinct code)::int from made), 2000,
          '3: every code is different');


-- 4. The generator and the signup trigger ask the blocklist ----------------------------------------
-- Swap in a stub that accepts only codes starting with N to Z (12 of 32 first
-- characters). Getting only those back proves a rejected code is drawn again.
create or replace function lore_private.invite_code_is_clean(p_code text)
returns boolean
language sql
immutable
set search_path = pg_catalog
as $$ select strpos('NPQRSTUVWXYZ', left(p_code, 1)) > 0 $$;

select is_empty($$
  select code from (select lore_private.generate_invite_code() as code from generate_series(1, 200)) g
  where strpos('NPQRSTUVWXYZ', left(code, 1)) = 0 $$,
  '4: the generator draws again when the blocklist says no');

insert into auth.users (id, email)
select ('00000000-0000-4000-a000-0000000cb9' || lpad(n::text, 2, '0'))::uuid, 'icb-' || n || '@test.local'
from generate_series(1, 20) n;

select throws_ok($$insert into public.users (id, username, display_name)
                   values ('00000000-0000-4000-a000-0000000cb901', 'test_icb_1', 'ICB')$$,
                 '42501', null,
                 '4: a profile with no invite is still refused');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'ICB-TEST'
from auth.users u
where u.email like 'icb-%@test.local';

select lives_ok($$insert into public.users (id, username, display_name, invite_code)
                  select ('00000000-0000-4000-a000-0000000cb9' || lpad(n::text, 2, '0'))::uuid,
                         'test_icb_' || n, 'ICB', 'FUCK' || lpad(n::text, 4, '0')
                  from generate_series(1, 20) n$$,
                '4: invited profiles can be created');
select is((select count(*)::int from public.users
           where username like 'test\_icb\_%' and invite_code ~ '^[A-HJ-NP-Z2-9]{20}$'), 20,
          '4: the trigger still replaces the code the app sent with a 20-character one');
select is((select count(*)::int from public.users
           where username like 'test\_icb\_%' and strpos('NPQRSTUVWXYZ', left(invite_code, 1)) > 0), 20,
          '4: codes given out at signup went through the blocklist');

select * from finish();

rollback;
