-- 20261210220000_public_profile_rows_hide_blocked.sql
--
-- public_profiles hides accounts that have blocked you (replaces draft PR #71's
-- 20261209080000_public_profiles_hide_blocked.sql, which was never applied).
--
-- NOT APPLIED. Nothing in the app, CI or an agent runs this file. Ben/Noah
-- applies it by hand in the Supabase SQL editor, as postgres (the editor's
-- default), after Ben's OK. The test is supabase/tests/public_profile_rows_hide_blocked.sql
-- (pgTAP; run it on a local stack or a Supabase branch, never on live).
--
-- It is one transaction: if any statement fails, nothing changes. It is safe to
-- run again. It checks itself before it commits, then prints a checklist; every
-- line should say "ok". If it stops with "canceling statement due to lock
-- timeout", the database was busy for a moment: nothing changed, run it again.
--
-- It needs these applied first (all are live as of Dec 10):
--   20261208091000_report_block.sql            (public.blocks, lore_private)
--   20261209160000_security_advisor_fixes.sql  (lore_private.public_profile_rows(),
--                                               public_profiles as security_invoker)
--
-- The problem
--   public_profiles returned every account, so someone you blocked could still
--   find you in user search (searchUsers reads this view) and see your name and
--   avatar.
--
-- The change
--   One filter, added to lore_private.public_profile_rows(), the SECURITY DEFINER
--   function public_profiles reads from (as 20261209160000 asked: "move #71's
--   NOT EXISTS (... public.blocks ...) filter into public_profile_rows()").
--   Rows for accounts that have blocked the caller are left out. Nothing else
--   changes: same name, no arguments, same four columns and types, SQL, STABLE,
--   SECURITY DEFINER, search_path = '', owner postgres, EXECUTE for
--   authenticated and service_role only.
--
--   public_profiles itself is NOT touched: it stays security_invoker = true,
--   security_barrier = true, with the same definition and grants. Draft #71
--   recreated the view as security_invoker = false, which would have undone the
--   advisor fix; this file does not.
--
-- Only one direction is hidden, on purpose
--   * Accounts that blocked you disappear. You can't know about that block, so
--     the app can't filter them itself.
--   * Accounts YOU blocked stay in the view. The app needs their names: the
--     Blocked users list (fetchBlockedUsers) reads them from public_profiles so
--     you can unblock them, and the blocked-profile page (PR #148) shows their
--     header with an Unblock button. The app already drops your own blocks from
--     search, contacts and the tag picker (SupabaseAPI.removingBlocked).
--
-- Notes
--   * The function runs as its owner, so it reads public.blocks past blocks RLS
--     (which only shows you your own blocks). auth.uid() still comes from the
--     caller's JWT. With no user in the JWT (service_role, the dashboard) the
--     filter matches nothing and every account is returned, as before.
--   * blocks_blocked_id_idx (blocked_id, blocker_id) covers the lookup.
--   * After this, running 20261209160000_security_advisor_fixes.sql again stops
--     before changing anything (its precondition sees the WHERE clause here).
--     That is intended: it would otherwise drop this filter.

begin;

-- Replacing a function needs a brief lock. If the database is busy, give up
-- after five seconds instead of making the app wait. Nothing is changed.
set local lock_timeout = '5s';


-- 0. Preconditions -----------------------------------------------------------------
do $$
begin
  if to_regclass('public.users') is null then
    raise exception 'public.users is missing; this migration expects it';
  end if;

  if to_regclass('public.blocks') is null then
    raise exception 'Apply 20261208091000_report_block.sql first (public.blocks is missing). Nothing was changed.';
  end if;

  if to_regprocedure('lore_private.public_profile_rows()') is null then
    raise exception 'Apply 20261209160000_security_advisor_fixes.sql first (lore_private.public_profile_rows() is missing). Nothing was changed.';
  end if;

  if not exists (select 1 from pg_class c
                 where c.oid = to_regclass('public.public_profiles')
                   and 'security_invoker=true' = any (c.reloptions)) then
    raise exception 'public_profiles is not security_invoker = true. Apply 20261209160000_security_advisor_fixes.sql first. Nothing was changed.';
  end if;

  -- public_profile_rows() is SECURITY DEFINER: it reads users and blocks as
  -- whoever runs this file, so that role must get past RLS on both.
  if not exists (select 1 from pg_roles where rolname = current_user and (rolsuper or rolbypassrls))
     and exists (select 1 from pg_tables
                 where schemaname = 'public'
                   and tablename in ('users', 'blocks')
                   and tableowner <> current_user) then
    raise exception 'Run this as postgres (the SQL editor''s default), not %', current_user;
  end if;

  if exists (select 1 from pg_class c
             where c.oid in ('public.users'::regclass, 'public.blocks'::regclass)
               and c.relforcerowsecurity) then
    raise exception 'FORCE ROW LEVEL SECURITY is on for public.users or public.blocks; public_profile_rows() would not see every row. Nothing was changed.';
  end if;
end $$;


-- 1. The filter -----------------------------------------------------------------------
-- Same signature, settings and body as 20261209160000 section 1, plus the WHERE.
-- The four columns are the whole contract. Never add phone, invite_code, bio,
-- taste_tags or is_private here: every signed-in user would see them for every
-- account.
create or replace function lore_private.public_profile_rows()
returns table (
  id           public.users.id%type,
  username     public.users.username%type,
  display_name public.users.display_name%type,
  avatar_url   public.users.avatar_url%type
)
language sql
stable
security definer
set search_path = ''
as $$
  select u.id, u.username, u.display_name, u.avatar_url
  from public.users as u
  -- Leave out accounts that have blocked the caller. Accounts the caller
  -- blocked stay (the app's Blocked users list needs their names).
  where not exists (
    select 1
    from public.blocks as b
    where b.blocker_id = u.id
      and b.blocked_id = (select auth.uid())
  );
$$;

-- CREATE OR REPLACE keeps the grants; set them again so a re-run always ends in
-- the same place. Signed-in users plus service_role. Not anon, not PUBLIC.
revoke all on function lore_private.public_profile_rows() from public, anon;
grant execute on function lore_private.public_profile_rows() to authenticated, service_role;


-- 2. Self-test ----------------------------------------------------------------------
-- Grants and settings, without switching role. An error stops the whole file and
-- nothing is changed. (The two-account test is supabase/tests/.)
do $$
declare
  v_fn oid := to_regprocedure('lore_private.public_profile_rows()');
begin
  if not (select p.prosecdef from pg_proc p where p.oid = v_fn) then
    raise exception 'Self-test: public_profile_rows() is not SECURITY DEFINER';
  end if;
  if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                 where p.oid = v_fn and c.setting in ('search_path=""', 'search_path=')) then
    raise exception 'Self-test: public_profile_rows() lost search_path = ''''';
  end if;
  if not has_function_privilege('authenticated', v_fn, 'EXECUTE')
     or not has_function_privilege('service_role', v_fn, 'EXECUTE') then
    raise exception 'Self-test: authenticated or service_role can''t execute public_profile_rows()';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE') then
    raise exception 'Self-test: anon can execute public_profile_rows()';
  end if;
  if not exists (select 1 from pg_class c
                 where c.oid = to_regclass('public.public_profiles')
                   and 'security_invoker=true' = any (c.reloptions)) then
    raise exception 'Self-test: public_profiles is no longer security_invoker = true';
  end if;
end $$;


-- Let PostgREST see the change straight away.
notify pgrst, 'reload schema';

commit;


-- 3. The checklist -------------------------------------------------------------------
-- Read-only; safe to run on its own any time.
select x."check", x.result
from (
  select 1 as ord,
         'public_profile_rows() hides accounts that blocked the caller' as "check",
         case when pg_get_functiondef(to_regprocedure('lore_private.public_profile_rows()')) ~* 'public\.blocks'
              then 'ok' else 'NOT APPLIED: run this file again' end as result

  union all
  select 2, 'public_profiles still runs as the caller (security_invoker = true)',
         case when exists (select 1 from pg_class c
                           where c.oid = to_regclass('public.public_profiles')
                             and 'security_invoker=true' = any (c.reloptions))
              then 'ok' else 'WRONG: ask Ben (20261209160000 should have set this)' end

  union all
  select 3, 'signed-in users can read, anon can''t',
         case when has_table_privilege('authenticated', 'public.public_profiles', 'SELECT')
                   and not has_table_privilege('anon', 'public.public_profiles', 'SELECT')
                   and has_function_privilege('authenticated', to_regprocedure('lore_private.public_profile_rows()'), 'EXECUTE')
                   and not has_function_privilege('anon', to_regprocedure('lore_private.public_profile_rows()'), 'EXECUTE')
              then 'ok' else 'WRONG GRANTS: run this file again' end
) x
order by x.ord;
