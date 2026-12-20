-- 20261220050000_open_signup.sql
--
-- Open sign-up. Anyone can make an account; an invite code no longer has to come first.
-- Reverses the invite-only decision of 20261208050000_rls_policies.sql (section 8). Needs
-- Noah's and Ben's OK.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as postgres, after
-- his OK. Nothing in the app or CI runs this file against live.
--
-- What changes
--   * users_require_invite() (the BEFORE INSERT trigger on public.users) refuses a profile
--     with no invites row only while app_config.signup_requires_invite is on. This file
--     seeds it as 'false': sign-up is open.
--   * Nothing else. Invite codes stay attribution only: redeem_invite() still records who
--     brought whom (public.invites) and makes the new account follow the inviter, exactly as
--     before. Every new profile still gets its own server-made invite code, so people who
--     arrive cold can bring their friends too.
--
-- The switch: one app_config row, readable by anyone, written only by postgres/service_role.
--     signup_requires_invite = 'false'   open sign-up (seeded here)
--     anything else, or no row           invite-only, as before this file
--   Back to invite-only, as postgres in the SQL editor:
--     update public.app_config set value = 'true', updated_at = now()
--     where key = 'signup_requires_invite';
--   Open again: set it back to 'false'. It takes effect on the next sign-up; no deploy.
--   Note: the app from this PR has no invite code field, so with the switch on only people
--   who arrive through a friend's invite link can finish sign-up.
--
-- The code generator is the one 20261213235651_invite_code_safe_alphabet.sql put in
-- (24-symbol alphabet, 20 characters), unchanged. Running 20261208050000_rls_policies.sql or
-- 20261213235651 again puts the old, always-on gate back: run this file again straight after.
--
-- One transaction, safe to re-run (create or replace keeps the trigger and the function's
-- grants; the app_config row is insert ... on conflict do nothing, so a re-run never flips a
-- switch someone has set).
--
-- Tests: supabase/tests/open_signup.sql, pgTAP. Run it on a local stack or a branch DB, never live.

begin;

-- 0. Guard ------------------------------------------------------------------------
do $$
begin
  if to_regclass('public.app_config') is null then
    raise exception 'public.app_config is missing. Apply 20261216170000_app_config.sql first. Nothing was changed.';
  end if;
  if to_regclass('public.invites') is null then
    raise exception 'public.invites is missing. Nothing was changed.';
  end if;
  if to_regprocedure('public.users_require_invite()') is null
     or not exists (select 1 from pg_trigger t
                    where t.tgrelid = to_regclass('public.users')
                      and t.tgfoid = to_regprocedure('public.users_require_invite()')
                      and not t.tgisinternal) then
    raise exception 'users_require_invite() or its trigger on public.users is missing. Apply 20261208050000_rls_policies.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. The switch -------------------------------------------------------------------
insert into public.app_config (key, value)
values ('signup_requires_invite', 'false')
on conflict (key) do nothing;


-- 2. The trigger function -----------------------------------------------------------
create or replace function public.users_require_invite()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_alphabet constant text := 'BCDFGHJLMNPQRSTVWXZ26789';  -- 24 symbols
  v_required boolean;
begin
  -- Invite-only unless the switch is exactly 'false'. No row: invite-only (fails closed).
  v_required := coalesce((select lower(btrim(c.value)) <> 'false'
                          from public.app_config c
                          where c.key = 'signup_requires_invite'), true);

  if v_required
     and not exists (select 1 from public.invites i where i.invitee_id = new.id) then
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

revoke all on function public.users_require_invite() from public, anon, authenticated;

comment on table public.app_config is
  'Public app settings (min_ios_version: oldest allowed iOS app version; signup_requires_invite: ''false'' means open sign-up). Read by anyone, written only by postgres/service_role.';

commit;
