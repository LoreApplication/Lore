-- 20261213120000_invite_code_blocklist.sql
--
-- New invite codes never contain an obscene word. CB-95.
--
-- NOT APPLIED. Ben applies by hand in the Supabase SQL editor, as postgres,
-- after his OK. Nothing in the app or CI runs this file.
--
-- The bug: users_require_invite() (20261208050000_rls_policies.sql, section 8)
-- picks 20 random characters and checks only that no one else has that code. One
-- real code came out with FUCK in it.
--
-- What changes:
--   1. lore_private.invite_code_is_clean(p_code): the one blocklist. False when the
--      code contains a listed word anywhere, in any case, or spelled with
--      look-alike characters (SHLT, 5H1T, FVCK).
--   2. lore_private.generate_invite_code(): the generator, moved out of the trigger
--      so it can be tested. Same 20 characters, same 32-symbol alphabet. It draws
--      again until the code is clean and unused.
--   3. users_require_invite() calls it. The invite check and the trigger itself are
--      unchanged.
--
-- The alphabet stays as it is: 32 symbols is exactly 5 bits a character, so there
-- is no modulo bias and a code keeps its ~100 bits. The blocklist redraws about
-- 2 codes in 100, which costs a small fraction of one bit.
--
-- Codes already issued are not read or changed.
--
-- To block another word, add it to the list in a new migration that replaces
-- invite_code_is_clean(). Use plain spelling; look-alikes are handled for you.
--
-- Re-running 20261208050000_rls_policies.sql puts the old unfiltered trigger
-- function back. Run this file again after it.
--
-- One transaction: if the guard, a step or the self-test fails, nothing changes.
-- Safe to re-run.
--
-- Tests: supabase/tests/invite_code_blocklist.sql, pgTAP. Run it with pg_prove or
-- psql on a local stack or a branch DB, never live.

begin;

-- 0. Guard ------------------------------------------------------------------------
do $$
begin
  if to_regnamespace('lore_private') is null then
    raise exception 'Schema lore_private is missing. Apply 20261208091000_report_block.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('public.users_require_invite()') is null then
    raise exception 'public.users_require_invite() is missing. Apply 20261208050000_rls_policies.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. The blocklist ------------------------------------------------------------------
-- Both the code and each word are folded the same way before comparing: uppercase,
-- every digit becomes the letter it looks like, L becomes I, and V becomes U.
--     0 O   1 I   2 Z   3 E   4 A   5 S   6 G   7 T   8 B   9 G   L I   V U
-- Words that need an O or I can't be spelled exactly with today's alphabet; they are
-- listed so the list still holds if the alphabet changes.
create or replace function lore_private.invite_code_is_clean(p_code text)
returns boolean
language sql
immutable
set search_path = pg_catalog
as $$
  select p_code is not null and not exists (
    select 1
    from unnest(array[
      'ANAL', 'ANUS', 'ARSE', 'ASS', 'BITCH', 'BONER', 'BOOB', 'BTCH', 'CHINK',
      'CLIT', 'COCK', 'COON', 'CRAP', 'CUM', 'CUNT', 'DAMN', 'DICK', 'DILDO', 'DYKE',
      'FAG', 'FCK', 'FUCK', 'FUK', 'GOOK', 'HELL', 'HITLER', 'HOMO', 'JIZZ', 'KIKE',
      'KKK', 'KUNT', 'NAZI', 'NEGRO', 'NIGGA', 'NIGGER', 'PAKI', 'PEDO', 'PENIS',
      'PISS', 'PORN', 'PRICK', 'PUSSY', 'RAPE', 'RAPIST', 'RETARD', 'SEMEN',
      'SEX', 'SHIT', 'SLUT', 'SPIC', 'TIT', 'TRANNY', 'TURD', 'TWAT', 'VAGINA',
      'WANK', 'WHORE'
    ]) as b(word)
    where strpos(translate(upper(p_code), '0123456789LV', 'OIZEASGTBGIU'),
                 translate(b.word,        '0123456789LV', 'OIZEASGTBGIU')) > 0
  );
$$;

revoke all on function lore_private.invite_code_is_clean(text) from public, anon, authenticated;


-- 2. The generator -------------------------------------------------------------------
create or replace function lore_private.generate_invite_code()
returns text
language plpgsql
volatile
set search_path = pg_catalog, public
as $$
declare
  v_alphabet constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';  -- 32 symbols, no 0/O/1/I
  v_bytes bytea;
  v_code  text;
  v_i     int;
begin
  loop
    -- 32 bytes from two v4 UUIDs (strong random). Bytes 6, 8, 22 and 24 carry
    -- the UUID version/variant bits, so skip them. 20 x 5 bits = 100 bits.
    v_bytes := decode(replace(gen_random_uuid()::text, '-', '')
                      || replace(gen_random_uuid()::text, '-', ''), 'hex');
    v_code := '';
    v_i := 0;
    while length(v_code) < 20 loop
      if v_i not in (6, 8, 22, 24) then
        v_code := v_code || substr(v_alphabet, (get_byte(v_bytes, v_i) % 32) + 1, 1);
      end if;
      v_i := v_i + 1;
    end loop;
    exit when lore_private.invite_code_is_clean(v_code)
          and not exists (select 1 from public.users u where u.invite_code = v_code);
  end loop;
  return v_code;
end $$;

revoke all on function lore_private.generate_invite_code() from public, anon, authenticated;


-- 3. The trigger function uses it ------------------------------------------------------
create or replace function public.users_require_invite()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if not exists (select 1 from public.invites i where i.invitee_id = new.id) then
    raise exception 'No invite found for this account. Sign up again with a friend''s invite code.'
      using errcode = '42501';
  end if;

  new.invite_code := lore_private.generate_invite_code();
  return new;
end $$;

revoke all on function public.users_require_invite() from public, anon, authenticated;


-- 4. Self-test (writes nothing; a failure undoes the whole file) ---------------------------
do $$
declare
  v_code text;
begin
  -- A clean code must pass, or the generator below would never finish.
  if not lore_private.invite_code_is_clean('ABCDEFGHJKMNPQRSTUWX') then
    raise exception 'Self-test: a clean code was rejected';
  end if;
  foreach v_code in array array['FUCK', 'fuck', 'XYFUCKYX', 'FVCK', 'SHLT', '5H1T', '8ITCH', 'C0CK', '7W47', 'S3X', 'DAMN', 'HE11'] loop
    if lore_private.invite_code_is_clean(v_code) then
      raise exception 'Self-test: % should be blocked', v_code;
    end if;
  end loop;

  for i in 1..500 loop
    v_code := lore_private.generate_invite_code();
    if v_code !~ '^[A-HJ-NP-Z2-9]{20}$' or not lore_private.invite_code_is_clean(v_code) then
      raise exception 'Self-test: the generator returned a bad code';
    end if;
  end loop;

  if not exists (select 1 from pg_trigger t
                 where t.tgrelid = 'public.users'::regclass
                   and t.tgfoid = 'public.users_require_invite()'::regprocedure
                   and t.tgenabled <> 'D') then
    raise exception 'Self-test: public.users has no enabled users_require_invite trigger';
  end if;
  if has_function_privilege('anon', 'lore_private.generate_invite_code()', 'EXECUTE')
     or has_function_privilege('authenticated', 'lore_private.generate_invite_code()', 'EXECUTE')
     or has_function_privilege('anon', 'lore_private.invite_code_is_clean(text)', 'EXECUTE')
     or has_function_privilege('authenticated', 'lore_private.invite_code_is_clean(text)', 'EXECUTE') then
    raise exception 'Self-test: clients must not be able to call the invite code functions';
  end if;
end $$;

commit;
