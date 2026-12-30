-- 20261228200000_invite_private_accounts.sql
--
-- Joining with the invite code of someone whose account is private sends them a follow request, as
-- following them in the app does. Before, it made the follow straight away. Their OK decides now.
--
-- Applied to live Dec 28, 2026 (version 20261228211152). It replaces one function, public.redeem_invite, and
-- touches no table, row, policy, trigger or grant. Safe for 1.0 and 1.0.1: same name, argument and
-- true/false answer. Safe to run again. Starts from its definition in
-- 20261222130000_supabase_security_perf_audit.sql (the guard checks that it is the one here).
--
--   inviter is public      as before: followed at once.
--   inviter is private     a follow request instead. Already following them: nothing changes.
--   a block, either way    no follow and no request. The invite is still recorded and the answer is
--                          still true (it was false), so the answer doesn't tell anyone about a block.
-- Every case still writes the invites row: sign-up goes on, the inviter is credited, and
-- invite_activation_stats counts it as before.
--
-- The other functions that write follows (request_follow, accept_follow_request, set_account_private)
-- already ask first; no trigger writes one, and the follows table's own trigger covers the app.
--
-- Check it (read only):
--   select prosrc like '%follow_requests%' from pg_proc where oid = 'public.redeem_invite(text)'::regprocedure;
-- Undo: run the "CREATE OR REPLACE FUNCTION public.redeem_invite" statement in
-- 20261222130000_supabase_security_perf_audit.sql again. Requests already made stay and can be answered.
--
-- Test: supabase/tests/invite_private_accounts.sql.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regclass('public.follow_requests') is null
     or to_regprocedure('lore_private.block_between(uuid, uuid)') is null
     or to_regprocedure('lore_private.lock_follow_targets(uuid[], boolean)') is null
     or not exists (select 1 from pg_proc p where p.oid = to_regprocedure('public.redeem_invite(text)')
                    and p.prosrc like '%lore.redeem_invite:%') then
    raise exception 'Apply 20261222130000_supabase_security_perf_audit.sql and 20261222150000_supabase_audit_low_fixes.sql first. Nothing was changed.';
  end if;
end $$;

create or replace function public.redeem_invite(code text)
returns boolean
language plpgsql
volatile
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_uid     uuid := auth.uid();
  v_code    text := upper(btrim(coalesce(redeem_invite.code, '')));
  v_inviter uuid;
  v_private boolean;
begin
  if v_uid is null or v_code = '' then
    return false;
  end if;

  -- One redemption per person at a time, so a double tap can't leave two invites rows.
  perform pg_advisory_xact_lock(hashtextextended('lore.redeem_invite:' || v_uid::text, 0));

  -- Already redeemed (a retried signup): nothing more to do.
  if exists (select 1 from public.invites i where i.invitee_id = v_uid) then
    return true;
  end if;

  select u.id into v_inviter
  from public.users u
  where u.invite_code = v_code and u.id <> v_uid
  limit 1;

  if v_inviter is null then
    return false;
  end if;

  insert into public.invites (invitee_id, inviter_id, code_used)
  values (v_uid, v_inviter, v_code);

  -- As request_follow: before is_private and the block are read, so either change waits or is done.
  perform lore_private.lock_follow_targets(array[v_inviter], true);
  select u.is_private into v_private from public.users u where u.id = v_inviter;

  if lore_private.block_between(v_uid, v_inviter)
     or exists (select 1 from public.follows f
                where f.follower_id = v_uid and f.following_id = v_inviter) then
    return true;
  end if;

  begin
    if v_private is distinct from false then
      -- Their OK decides, as for any other follow of a private account.
      insert into public.follow_requests (requester_id, target_id)
      values (v_uid, v_inviter)
      on conflict (requester_id, target_id) do nothing;
    else
      insert into public.follows (follower_id, following_id)
      values (v_uid, v_inviter)
      on conflict do nothing;
      delete from public.follow_requests r
      where r.requester_id = v_uid and r.target_id = v_inviter;
    end if;
  exception
    when foreign_key_violation then
      raise warning 'redeem_invite: follow skipped (%)', sqlerrm;
  end;

  return true;
exception when others then
  raise warning 'redeem_invite failed: %', sqlerrm;
  return false;
end $function$;

commit;
