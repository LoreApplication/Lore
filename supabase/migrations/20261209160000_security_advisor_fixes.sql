-- 20261209160000_security_advisor_fixes.sql
--
-- Supabase security advisor warnings, Dec 9 2026. See docs/security-advisors.md.
--
-- NOT APPLIED. Ben/Noah applies this by hand in the Supabase SQL editor, as
-- postgres (the editor's default). Nothing in the app, CI or an agent runs it.
--
-- It is one transaction: if any statement fails, nothing changes. It is safe to
-- run again. It checks itself before it commits, then prints a checklist; every
-- line should say "ok" (or "DASHBOARD" for the one setting SQL can't change).
--
-- It needs these applied first (all are live as of Dec 9):
--   20261208050000_rls_policies.sql      (public_profiles, users RLS)
--   20261208091000_report_block.sql      (lore_private schema)
--   20261208120000_friend_profiles.sql   (friend_profiles_can_view*)
-- It does NOT depend on 20261209060000_push_webhooks.sql (not applied) or on
-- draft PR #71 (not applied). If PR #71's version of public_profiles is live,
-- this file stops before changing anything (see section 1).
--
-- What each warning gets
--
--   (a) "Security Definer View: public.public_profiles"
--       FIXED. The view now runs as the caller (security_invoker = true). The
--       read past users RLS moves into one narrow SECURITY DEFINER function,
--       lore_private.public_profile_rows(), which returns only id, username,
--       display_name and avatar_url, has search_path = '', and lives in a schema
--       the API does not expose. Signed-in users see exactly what they saw
--       before (every account, those four columns). anon still can't read it.
--
--   (b) "SECURITY DEFINER function executable by anon"
--       anon could run four SECURITY DEFINER functions in public:
--         code_is_valid(text)                    KEPT for anon. Sign-up checks the
--         username_is_available(text)            invite code and the username
--                                                before an account exists. Both
--                                                return true/false only.
--         friend_profiles_can_view(uuid)         anon REVOKED. Policy helpers; the
--         friend_profiles_can_view_night(uuid)   signed-out app never needs them.
--       Every SECURITY DEFINER function in the repo already pins search_path, so
--       none is changed for that. The checklist lists any live function that
--       still doesn't.
--
--   (c) "RLS Enabled No Policy: public.invites"
--       INTENTIONAL, no change. invites is default-deny on purpose: the app
--       never reads or writes it directly. redeem_invite(), users_require_invite()
--       and delete_my_account() are SECURITY DEFINER and write or read it as the
--       table owner. The client roles have no grants on it either. Adding a
--       policy would only open a door nobody uses.
--
--   (d) "Leaked Password Protection Disabled"
--       A dashboard setting, not SQL. Authentication > Sign In / Providers >
--       Email > "Prevent use of leaked passwords" (newer dashboards: maybe
--       Authentication > Attack Protection). Pro plan and up.
--
-- What it does not do
--   * Drop or change any policy, table, or RLS setting.
--   * Revoke anything from service_role. The dashboard uses that role.
--   * Touch code_is_valid or username_is_available.
--
-- If an older file is ever run again
--   * 20261208050000_rls_policies.sql recreates public_profiles as a definer
--     view. Run this file again straight after.
--   * 20261208120000_friend_profiles.sql grants anon the two helpers again.
--     Run this file again straight after.

begin;

-- Replacing a view or changing a function's grants needs a brief lock. If the
-- database is busy, give up after five seconds instead of making the app wait.
-- Nothing is changed; run the file again.
set local lock_timeout = '5s';


-- 0. Preconditions -----------------------------------------------------------------
do $$
begin
  if to_regclass('public.users') is null then
    raise exception 'public.users is missing; this migration expects it';
  end if;

  if to_regprocedure('public.friend_profiles_can_view(uuid)') is null
     or to_regprocedure('public.friend_profiles_can_view_night(uuid)') is null then
    raise exception 'Apply 20261208120000_friend_profiles.sql first (friend_profiles_can_view / _night are missing). Nothing was changed.';
  end if;

  -- lore_private.public_profile_rows() is SECURITY DEFINER: it reads users as
  -- whoever runs this file, so that role must get past users RLS, exactly as
  -- the old definer view did.
  if not exists (select 1 from pg_roles where rolname = current_user and (rolsuper or rolbypassrls))
     and not exists (select 1 from pg_tables
                     where schemaname = 'public' and tablename = 'users'
                       and tableowner = current_user) then
    raise exception 'Run this as postgres (the SQL editor''s default), not %', current_user;
  end if;

  if (select c.relforcerowsecurity from pg_class c where c.oid = 'public.users'::regclass) then
    raise exception 'FORCE ROW LEVEL SECURITY is on for public.users; public_profile_rows() would only see the caller''s row. Nothing was changed.';
  end if;

  -- If a later change has added a filter (say PR #71's blocked-account one) to
  -- public_profile_rows(), running this file again would replace the function
  -- below and silently drop it. Stop instead.
  if to_regprocedure('lore_private.public_profile_rows()') is not null
     and pg_get_functiondef(to_regprocedure('lore_private.public_profile_rows()')) ~* '\mwhere\M' then
    raise exception 'lore_private.public_profile_rows() has been changed since this file was written (it now has a WHERE clause). Running this file would undo that. Nothing was changed; ask Ben.';
  end if;
end $$;


-- 1. (a) public_profiles runs as the caller ------------------------------------------
-- Before: the view ran as its owner (security_invoker = false) so it could read
-- every users row past RLS, which only shows a signed-in user their own row.
-- Now: the owner's read happens inside this one function instead, and the view
-- runs with the caller's rights. The caller needs EXECUTE on the function, which
-- only authenticated (and service_role) have.
--
-- lore_private is not an exposed API schema (Project Settings > Data API >
-- Exposed schemas must never list it), so nobody can call this function as an
-- RPC. It can only be reached through the view. The caller also needs USAGE on
-- lore_private; 20261208091000_report_block.sql grants it, and section 4 checks.
--
-- The four columns are the whole contract. Never add phone, invite_code, bio,
-- taste_tags or is_private here: every signed-in user would see them for every
-- account. Column types come from public.users so the view keeps its types.
create schema if not exists lore_private;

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
  from public.users as u;
$$;

-- Same audience as the view: signed-in users, plus service_role for the
-- dashboard. Not anon, not PUBLIC.
revoke all on function lore_private.public_profile_rows() from public, anon;
grant execute on function lore_private.public_profile_rows() to authenticated, service_role;

-- Draft PR #71 (claude/public-profiles-hide-blocked) adds a blocked-account
-- filter to the view. It is not applied. If it ever is, replacing the view here
-- would silently drop that filter, so stop instead. To have both, move #71's
-- NOT EXISTS (... public.blocks ...) filter into public_profile_rows() above.
--
-- CREATE OR REPLACE keeps the view's grants and anything that depends on it.
-- It refuses if a column's type would change (for example a varchar(n) column,
-- whose length a function result can't carry); then the view is dropped and
-- created again in this same transaction. If something depends on the view,
-- that drop fails and the whole file rolls back with nothing changed.
do $$
declare
  v_old  text := pg_get_viewdef(to_regclass('public.public_profiles'));
  v_view text := $v$
    create or replace view public.public_profiles
      with (security_invoker = true, security_barrier = true)
    as
      select p.id, p.username, p.display_name, p.avatar_url
      from lore_private.public_profile_rows() as p
  $v$;
begin
  if v_old is not null and v_old ~* '\mblocks\M' then
    raise exception 'public_profiles already filters on public.blocks (draft PR #71 looks applied). Replacing it would drop that filter. Nothing was changed; ask Ben.';
  end if;

  begin
    execute v_view;
  exception when invalid_table_definition then
    raise notice 'public_profiles: % (dropping and re-creating the view)', sqlerrm;
    execute 'drop view public.public_profiles';
    execute replace(v_view, 'create or replace view', 'create view');
  end;
end $$;

-- Belt and braces: CREATE OR REPLACE VIEW already replaces the options.
alter view public.public_profiles set (security_invoker = true, security_barrier = true);

-- Same grants as 20261208050000_rls_policies.sql section 6: SELECT for signed-in
-- users only. A freshly created view picks up Supabase's default grants (which
-- include anon), so they are reset here. service_role is granted, never revoked.
revoke all on public.public_profiles from public, anon, authenticated;
grant select on public.public_profiles to authenticated;
grant select on public.public_profiles to service_role;


-- 2. (b) SECURITY DEFINER functions anon can execute ---------------------------------
-- friend_profiles_can_view(uuid) and friend_profiles_can_view_night(uuid)
-- (20261208120000_friend_profiles.sql) were granted to anon because the
-- private-account RESTRICTIVE policies are written "to anon, authenticated".
-- anon does not need them:
--   * nights, stops and night_photos: anon has no table privileges at all
--     (20261208050000_rls_policies.sql section 3), so its reads are refused
--     before any policy runs. Same answer as before.
--   * storage.objects (lore_private_accounts_hide_night_photos): that policy is
--     RESTRICTIVE for anon on the whole table, and Postgres checks EXECUTE on
--     every function in a policy when the query starts. So ANY Storage API call
--     that goes through RLS with only the anon key (list, sign, info,
--     authenticated download), in ANY bucket, now fails with "permission denied
--     for function friend_profiles_can_view" instead of returning rows. Lore's
--     signed-out screens make no Storage calls, and public bucket links
--     (/object/public/...) are served without row level security, so the app
--     is unaffected. Signed-in calls are unchanged.
-- Signed-in users keep EXECUTE (their policies call these), and so does
-- service_role.
revoke all on function public.friend_profiles_can_view(uuid) from public, anon;
revoke all on function public.friend_profiles_can_view_night(uuid) from public, anon;
grant execute on function public.friend_profiles_can_view(uuid) to authenticated, service_role;
grant execute on function public.friend_profiles_can_view_night(uuid) to authenticated, service_role;

-- code_is_valid(text) and username_is_available(text) stay executable by anon on
-- purpose and are not touched here. Sign-up calls both before an account exists
-- (SupabaseAPI.swift, authd: false). Each returns a boolean and nothing else,
-- pins search_path = pg_catalog, public, and schema-qualifies every table.
-- Invite codes are 20 random characters (about 100 bits), so code_is_valid
-- can't be used to guess one; usernames are public to every signed-in user.


-- 3. (c) invites: RLS on, no policies, on purpose ------------------------------------
-- No statement. See the header. If a future feature needs the app to read
-- invites, add a policy scoped to auth.uid() (and a grant) in that feature's
-- own migration.


-- 4. Self-test ----------------------------------------------------------------------
-- Runs as a made-up signed-in user and as anon, then switches back. An error here
-- stops the whole file and nothing is changed.
do $$
declare
  v_all    bigint;
  v_seen   bigint;
  v_anon   boolean;
  v_me     text := current_user;  -- switched back to this, not RESET ROLE
begin
  -- Grants, checked without switching role.
  if not has_table_privilege('authenticated', 'public.public_profiles', 'SELECT') then
    raise exception 'Self-test: authenticated can''t read public_profiles';
  end if;
  if has_table_privilege('anon', 'public.public_profiles', 'SELECT') then
    raise exception 'Self-test: anon can read public_profiles';
  end if;
  if not has_function_privilege('authenticated', 'lore_private.public_profile_rows()', 'EXECUTE') then
    raise exception 'Self-test: authenticated can''t execute public_profile_rows()';
  end if;
  if has_function_privilege('anon', 'lore_private.public_profile_rows()', 'EXECUTE') then
    raise exception 'Self-test: anon can execute public_profile_rows()';
  end if;
  -- The view now runs as the caller, so the caller also needs USAGE on
  -- lore_private (20261208091000_report_block.sql grants it). has_function_privilege
  -- doesn't check that, and the role-switch half below can be skipped, so check
  -- it here: without it every read of public_profiles would fail.
  if not has_schema_privilege('authenticated', 'lore_private', 'USAGE')
     or not has_schema_privilege('service_role', 'lore_private', 'USAGE') then
    raise exception 'Self-test: authenticated or service_role has no USAGE on schema lore_private. Apply 20261208091000_report_block.sql first. Nothing was changed.';
  end if;
  if has_function_privilege('anon', 'public.friend_profiles_can_view(uuid)', 'EXECUTE')
     or has_function_privilege('anon', 'public.friend_profiles_can_view_night(uuid)', 'EXECUTE') then
    raise exception 'Self-test: anon can still execute friend_profiles_can_view / _night';
  end if;
  if not has_function_privilege('authenticated', 'public.friend_profiles_can_view(uuid)', 'EXECUTE')
     or not has_function_privilege('authenticated', 'public.friend_profiles_can_view_night(uuid)', 'EXECUTE') then
    raise exception 'Self-test: authenticated lost EXECUTE on friend_profiles_can_view / _night';
  end if;

  -- The real thing, as the roles the API uses. postgres is a member of both on
  -- Supabase; if not, say so and skip this half.
  if not (pg_has_role(current_user, 'authenticated', 'MEMBER')
          and pg_has_role(current_user, 'anon', 'MEMBER')) then
    raise notice 'Self-test: % can''t switch to authenticated/anon; role checks skipped', current_user;
    return;
  end if;

  select count(*) into v_all from public.users;

  perform set_config('request.jwt.claims',
                     json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true);

  -- A signed-in user sees every account through the view, as before.
  set local role authenticated;
  select count(*) into v_seen from public.public_profiles;
  -- Reading nights runs the private-account policies, which call the two
  -- helpers: proves signed-in users can still execute them.
  perform 1 from public.nights limit 1;
  execute format('set local role %I', v_me);

  -- The made-up user owns no row, so a view still filtered by users RLS would
  -- show 0. The two counts are separate statements, so a sign-up or deletion in
  -- between can move them apart by a little; that is not a failure.
  if (v_all > 0 and coalesce(v_seen, 0) = 0) or abs(coalesce(v_seen, 0) - v_all) > 5 then
    raise exception 'Self-test: a signed-in user saw % of % accounts in public_profiles', v_seen, v_all;
  end if;

  -- anon still can't read the view.
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  begin
    set local role anon;
    perform 1 from public.public_profiles limit 1;
    v_anon := true;
  exception when insufficient_privilege then
    v_anon := false;
  end;
  execute format('set local role %I', v_me);

  if v_anon then
    raise exception 'Self-test: anon could read public_profiles';
  end if;

  perform set_config('request.jwt.claims', '', true);
end $$;


-- Let PostgREST see the changed view straight away.
notify pgrst, 'reload schema';

commit;


-- 5. The checklist -------------------------------------------------------------------
-- The SQL editor shows this as the result of the run. Read-only; safe to run on
-- its own any time.
select x."check", x.result
from (
  select 1 as ord,
         '(a) public_profiles runs as the caller' as "check",
         case when exists (select 1 from pg_class c
                           where c.oid = to_regclass('public.public_profiles')
                             and 'security_invoker=true' = any (c.reloptions))
              then 'ok' else 'NOT FIXED: run this file again' end as result

  union all
  select 2, '(a) public_profiles and public_profile_rows(): signed-in users can read, anon can''t',
         case when has_table_privilege('authenticated', 'public.public_profiles', 'SELECT')
                   and not has_table_privilege('anon', 'public.public_profiles', 'SELECT')
                   and has_schema_privilege('authenticated', 'lore_private', 'USAGE')
                   and has_function_privilege('authenticated', to_regprocedure('lore_private.public_profile_rows()'), 'EXECUTE')
                   and not has_function_privilege('anon', to_regprocedure('lore_private.public_profile_rows()'), 'EXECUTE')
              then 'ok' else 'WRONG GRANTS: run this file again' end

  union all
  select 3, '(b) anon can run only code_is_valid and username_is_available',
         coalesce(
           (select 'REVIEW: anon can also run '
                   || string_agg(p.oid::regprocedure::text, ', ' order by p.oid::regprocedure::text)
            from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.prosecdef
              and has_function_privilege('anon', p.oid, 'EXECUTE')
              and p.oid not in (coalesce(to_regprocedure('public.code_is_valid(text)')::oid, 0::oid),
                                coalesce(to_regprocedure('public.username_is_available(text)')::oid, 0::oid))
              and not exists (select 1 from pg_depend d
                              where d.classid = 'pg_proc'::regclass
                                and d.objid = p.oid and d.deptype = 'e')
            having count(*) > 0),
           'ok')

  union all
  select 4, '(b) every SECURITY DEFINER function pins search_path',
         coalesce(
           (select 'REVIEW: no search_path on '
                   || string_agg(p.oid::regprocedure::text, ', ' order by p.oid::regprocedure::text)
            from pg_proc p
            where p.pronamespace in ('public'::regnamespace, 'lore_private'::regnamespace)
              and p.prosecdef
              and not exists (select 1 from unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                              where c.setting like 'search_path=%')
              and not exists (select 1 from pg_depend d
                              where d.classid = 'pg_proc'::regclass
                                and d.objid = p.oid and d.deptype = 'e')
            having count(*) > 0),
           'ok')

  union all
  select 5, '(c) tables with RLS on and no policies',
         coalesce(
           (select case when string_agg(c.relname::text, ', ' order by c.relname) = 'invites'
                        then 'ok (invites only: intentional, the app has no direct access)'
                        else 'REVIEW: ' || string_agg(c.relname::text, ', ' order by c.relname)
                             || ' (only invites is expected)'
                   end
            from pg_class c
            where c.relnamespace = 'public'::regnamespace
              and c.relkind in ('r', 'p')
              and c.relrowsecurity
              and not exists (select 1 from pg_policy pol where pol.polrelid = c.oid)
            having count(*) > 0),
           'ok (none)')

  union all
  select 6, '(d) leaked-password protection',
         'DASHBOARD: Authentication > Sign In / Providers > Email > turn on "Prevent use of leaked passwords"'
) x
order by x.ord;
