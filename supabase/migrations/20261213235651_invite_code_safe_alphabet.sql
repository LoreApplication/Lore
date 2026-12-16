-- Copied from live migration history (supabase_migrations.schema_migrations) on Dec 15 2026
-- to align the repo with live. Everything below this header is the SQL live recorded for
-- 20261213235651_invite_code_safe_alphabet, unchanged. Already applied on live
-- (its own "NOT APPLIED" note below predates the apply).

-- 20261213233000_invite_code_safe_alphabet.sql
--
-- New invite codes are drawn from an alphabet with no vowels. CB-95.
--
-- NOT APPLIED. Ben applies by hand in the Supabase SQL editor, as postgres,
-- after his OK. Nothing in the app or CI runs this file.
--
-- What changes: only how users_require_invite() (20261208050000_rls_policies.sql,
-- section 8) makes the code for a new profile.
--   Alphabet  BCDFGHJLMNPQRSTVWXZ26789 (24 symbols)
--             no A E I O U Y, no digit that reads as a vowel (0 1 3 4), no K,
--             and no 5, which reads as S
--   Length    20, as before. 24^20 is about 4 x 10^27 codes (about 92 bits; the
--             old 32-symbol alphabet gave 100).
--   Draw      each character comes from its own 32 random bits, so every symbol
--             is equally likely to within 1 part in 100 million.
--   No loop   the old function checked for an existing copy of the code and drew
--             again. With this many codes that can't realistically happen, so the
--             code is drawn once.
--
-- What doesn't change
--   * Existing codes. No row is updated, and code_is_valid() and redeem_invite()
--     compare a code to the stored one without looking at its format, so codes
--     in the old alphabet keep working.
--   * The invite check, the trigger itself and the function's grants (CREATE OR
--     REPLACE keeps them).
--
-- Running 20261208050000_rls_policies.sql again puts the old generator back. Run
-- this file again straight after.
--
-- One transaction, safe to re-run.
--
-- Tests: supabase/tests/invite_code_safe_alphabet.sql, pgTAP. Run it on a local
-- stack or a branch DB, never live.

begin;

-- 0. Guard ------------------------------------------------------------------------
do $$
begin
  if to_regprocedure('public.users_require_invite()') is null
     or not exists (select 1 from pg_trigger t
                    where t.tgrelid = to_regclass('public.users')
                      and t.tgfoid = to_regprocedure('public.users_require_invite()')
                      and not t.tgisinternal) then
    raise exception 'users_require_invite() or its trigger on public.users is missing. Apply 20261208050000_rls_policies.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. The generator ------------------------------------------------------------------
create or replace function public.users_require_invite()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_alphabet constant text := 'BCDFGHJLMNPQRSTVWXZ26789';  -- 24 symbols
begin
  if not exists (select 1 from public.invites i where i.invitee_id = new.id) then
    raise exception 'No invite found for this account. Sign up again with a friend''s invite code.'
      using errcode = '42501';
  end if;

  -- The client's invite_code is thrown away. One v4 UUID (strong random) per
  -- character: its first 8 hex digits are 32 random bits, none of them the
  -- version or variant bits.
  new.invite_code := (
    select string_agg(
             substr(v_alphabet,
                    (('x' || substr(gen_random_uuid()::text, 1, 8))::bit(32)::bigint
                     % length(v_alphabet))::int + 1,
                    1),
             '')
    from generate_series(1, 20)
  );
  return new;
end $$;

commit;
