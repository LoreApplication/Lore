-- public_profiles: hide an account from anyone it has blocked.
--
-- NOT APPLIED. Ben owns migrations; apply after 20261208091000_report_block (blocks table).
--
-- Before: public_profiles returned every user, so someone you blocked could still find you
-- in user search (searchUsers reads this view) and see your name and avatar.
--
-- Only ONE direction is hidden here, on purpose:
--   * Accounts that blocked the caller disappear (the caller can't know about that block, so
--     the app can't filter them).
--   * Accounts the caller blocked stay visible in the view, because the app's Blocked users
--     list (fetchBlockedUsers) reads their names from here so they can be unblocked. The app
--     already drops them from search, contacts and the tag picker (SupabaseAPI.removingBlocked).
--
-- Same columns, same options (security_invoker = false so it can read past users RLS;
-- security_barrier = true), same grants as 20261208050000_rls_policies.sql section 6.
-- The view runs as its owner, so it reads public.blocks regardless of blocks RLS;
-- auth.uid() still comes from the caller's JWT. With no JWT (service role) nothing is hidden.
-- Safe to re-run.

create or replace view public.public_profiles
  with (security_invoker = false, security_barrier = true)
as
  select u.id, u.username, u.display_name, u.avatar_url
  from public.users u
  where not exists (
    select 1
    from public.blocks b
    where b.blocker_id = u.id
      and b.blocked_id = (select auth.uid())
  );

alter view public.public_profiles set (security_invoker = false, security_barrier = true);

revoke all on public.public_profiles from public, anon, authenticated;
grant select on public.public_profiles to authenticated;
