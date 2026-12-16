-- supabase/tests/public_profile_rows_hide_blocked.sql
--
-- pgTAP tests for the blocked-account filter in lore_private.public_profile_rows()
-- (supabase/migrations/20261210220000_public_profile_rows_hide_blocked.sql),
-- read through public.public_profiles.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after
-- every file in supabase/migrations is applied there:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/public_profile_rows_hide_blocked.sql
--     or  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/public_profile_rows_hide_blocked.sql
-- It is one transaction: it inserts three throwaway users and one block, and the
-- final ROLLBACK undoes all of it. Each check is a pgTAP ok/is line; finish()
-- reports any that failed.
--
-- Reads made as authenticated, service_role or anon run inside DO blocks and
-- are written to a temp table as postgres, so a refusal is recorded instead of
-- aborting the transaction. The checks then run as postgres.
--
-- What it covers
--   1. Settings: public_profile_rows() is still SECURITY DEFINER with
--      search_path = '', EXECUTE for authenticated only (not anon, not PUBLIC);
--      public_profiles is still security_invoker = true and security_barrier = true.
--   2. No block: every signed-in user sees all three test accounts.
--   3. blocker blocks blocked:
--        blocked can't see blocker (in the view, or calling the function);
--        blocked still sees bystander and itself;
--        blocker still sees blocked (the Blocked users list needs the name);
--        bystander still sees both.
--   4. No user in the JWT (service_role): nothing is hidden.
--   5. Unblock: blocked sees blocker again.
--   6. anon still can't read public_profiles.
--
-- Fixed ids (so the script is repeatable):
--   blocker    00000000-0000-4000-a000-000000000b71
--   blocked    00000000-0000-4000-a000-000000000b72
--   bystander  00000000-0000-4000-a000-000000000b73

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';

select plan(23);

-- Three accounts. users_require_invite refuses a public.users row without an
-- invites row for it, so the invites go in first.
insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-000000000b71', 'ppblock-blocker@test.local'),
  ('00000000-0000-4000-a000-000000000b72', 'ppblock-blocked@test.local'),
  ('00000000-0000-4000-a000-000000000b73', 'ppblock-bystander@test.local');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select v.invite_id, null, v.user_id, 'PPBLOCK-TEST'
from (values ('00000000-0000-4000-e000-000000000b71'::uuid, '00000000-0000-4000-a000-000000000b71'::uuid),
             ('00000000-0000-4000-e000-000000000b72'::uuid, '00000000-0000-4000-a000-000000000b72'::uuid),
             ('00000000-0000-4000-e000-000000000b73'::uuid, '00000000-0000-4000-a000-000000000b73'::uuid))
     as v(invite_id, user_id)
where not exists (select 1 from public.invites i where i.invitee_id = v.user_id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-000000000b71', 'test_ppblock_blocker', 'PP Blocker'),
  ('00000000-0000-4000-a000-000000000b72', 'test_ppblock_blocked', 'PP Blocked'),
  ('00000000-0000-4000-a000-000000000b73', 'test_ppblock_bystander', 'PP Bystander')
  on conflict (id) do nothing;   -- in case a trigger on auth.users already made them

-- What each caller saw: one row per (step, viewer, test account visible).
-- via is 'view' (public_profiles) or 'fn' (public_profile_rows() directly).
create temp table seen (step text, viewer text, via text, profile_id uuid) on commit drop;
create temp table outcome (step text primary key, refused boolean, msg text) on commit drop;

-- Reads the three test accounts from public_profiles (and, for authenticated,
-- from the function) as p_role with p_sub in the JWT, then switches back.
create function pg_temp.look(p_step text, p_viewer text, p_role text, p_sub uuid)
returns void
language plpgsql
as $f$
declare
  v_me   text := current_user;  -- switched back to this, not RESET ROLE
  v_view uuid[];
  v_fn   uuid[];
begin
  perform set_config('request.jwt.claims',
                     case when p_sub is null then json_build_object('role', p_role)
                          else json_build_object('sub', p_sub, 'role', p_role) end::text, true);
  execute format('set local role %I', p_role);
  select array_agg(p.id) into v_view
  from public.public_profiles as p
  where p.id in ('00000000-0000-4000-a000-000000000b71', '00000000-0000-4000-a000-000000000b72',
                 '00000000-0000-4000-a000-000000000b73');
  select array_agg(p.id) into v_fn
  from lore_private.public_profile_rows() as p
  where p.id in ('00000000-0000-4000-a000-000000000b71', '00000000-0000-4000-a000-000000000b72',
                 '00000000-0000-4000-a000-000000000b73');
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  insert into seen select p_step, p_viewer, 'view', x from unnest(coalesce(v_view, '{}')) as x;
  insert into seen select p_step, p_viewer, 'fn', x from unnest(coalesce(v_fn, '{}')) as x;
end $f$;

create function pg_temp.sees(p_step text, p_viewer text, p_via text, p_profile uuid)
returns boolean
language sql
as $f$
  select exists (select 1 from seen as s
                 where s.step = p_step and s.viewer = p_viewer and s.via = p_via
                   and s.profile_id = p_profile);
$f$;


-- 1. Settings ----------------------------------------------------------------------------
select ok(to_regprocedure('lore_private.public_profile_rows()') is not null,
          '1: lore_private.public_profile_rows() exists');
select ok((select p.prosecdef from pg_proc p where p.oid = to_regprocedure('lore_private.public_profile_rows()')),
          '1: public_profile_rows() is SECURITY DEFINER');
select ok(exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                  where p.oid = to_regprocedure('lore_private.public_profile_rows()')
                    and c.setting in ('search_path=""', 'search_path=')),
          '1: public_profile_rows() has search_path = ''''');
select ok(has_function_privilege('authenticated', to_regprocedure('lore_private.public_profile_rows()'), 'EXECUTE'),
          '1: authenticated can execute public_profile_rows()');
select ok(not has_function_privilege('anon', to_regprocedure('lore_private.public_profile_rows()'), 'EXECUTE'),
          '1: anon can''t execute public_profile_rows()');
-- A null ACL means the defaults, which include PUBLIC; grantee 0 is PUBLIC.
select ok((select p.proacl is not null from pg_proc p where p.oid = to_regprocedure('lore_private.public_profile_rows()'))
          and not exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
                          where p.oid = to_regprocedure('lore_private.public_profile_rows()')
                            and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
          '1: PUBLIC can''t execute public_profile_rows()');
select ok(exists (select 1 from pg_class c
                  where c.oid = to_regclass('public.public_profiles')
                    and 'security_invoker=true' = any (c.reloptions)),
          '1: public_profiles is still security_invoker = true');
select ok(exists (select 1 from pg_class c
                  where c.oid = to_regclass('public.public_profiles')
                    and 'security_barrier=true' = any (c.reloptions)),
          '1: public_profiles is still security_barrier = true');
select ok(pg_has_role(current_user, 'authenticated', 'MEMBER')
          and pg_has_role(current_user, 'anon', 'MEMBER')
          and pg_has_role(current_user, 'service_role', 'MEMBER'),
          'setup: the runner can switch to authenticated, anon and service_role (run as postgres)');


-- 2. No block: everyone sees everyone ---------------------------------------------------
select pg_temp.look('none', 'blocked', 'authenticated', '00000000-0000-4000-a000-000000000b72');
select pg_temp.look('none', 'blocker', 'authenticated', '00000000-0000-4000-a000-000000000b71');

select is((select count(*) from seen as s where s.step = 'none' and s.viewer = 'blocked' and s.via = 'view'),
          3::bigint, '2: with no block, a signed-in user sees all three accounts');
select ok(pg_temp.sees('none', 'blocked', 'view', '00000000-0000-4000-a000-000000000b71'),
          '2: with no block, blocked sees blocker');
select is((select count(*) from seen as s where s.step = 'none' and s.viewer = 'blocker' and s.via = 'view'),
          3::bigint, '2: with no block, blocker sees all three accounts');


-- 3. blocker blocks blocked ----------------------------------------------------------------
insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-000000000b71', '00000000-0000-4000-a000-000000000b72');

select pg_temp.look('blocked', 'blocked',   'authenticated', '00000000-0000-4000-a000-000000000b72');
select pg_temp.look('blocked', 'blocker',   'authenticated', '00000000-0000-4000-a000-000000000b71');
select pg_temp.look('blocked', 'bystander', 'authenticated', '00000000-0000-4000-a000-000000000b73');

select ok(not pg_temp.sees('blocked', 'blocked', 'view', '00000000-0000-4000-a000-000000000b71'),
          '3: blocked can''t see blocker in public_profiles');
select ok(not pg_temp.sees('blocked', 'blocked', 'fn', '00000000-0000-4000-a000-000000000b71'),
          '3: blocked can''t see blocker in public_profile_rows()');
select ok(pg_temp.sees('blocked', 'blocked', 'view', '00000000-0000-4000-a000-000000000b73'),
          '3: blocked still sees bystander');
select ok(pg_temp.sees('blocked', 'blocked', 'view', '00000000-0000-4000-a000-000000000b72'),
          '3: blocked still sees their own profile');
select ok(pg_temp.sees('blocked', 'blocker', 'view', '00000000-0000-4000-a000-000000000b72'),
          '3: blocker still sees blocked (Blocked users list needs the name)');
select is((select count(*) from seen as s where s.step = 'blocked' and s.viewer = 'blocker' and s.via = 'view'),
          3::bigint, '3: blocker still sees all three accounts');
select is((select count(*) from seen as s where s.step = 'blocked' and s.viewer = 'bystander' and s.via = 'view'),
          3::bigint, '3: bystander still sees all three accounts');


-- 4. No user in the JWT (service_role): nothing hidden -------------------------------------
select pg_temp.look('blocked', 'service', 'service_role', null);

select is((select count(*) from seen as s where s.step = 'blocked' and s.viewer = 'service' and s.via = 'view'),
          3::bigint, '4: service_role with no user sees all three accounts');


-- 5. Unblock: blocker is visible again -------------------------------------------------------
delete from public.blocks
where blocker_id = '00000000-0000-4000-a000-000000000b71'
  and blocked_id = '00000000-0000-4000-a000-000000000b72';

select pg_temp.look('unblocked', 'blocked', 'authenticated', '00000000-0000-4000-a000-000000000b72');

select ok(pg_temp.sees('unblocked', 'blocked', 'view', '00000000-0000-4000-a000-000000000b71'),
          '5: after unblock, blocked sees blocker again');
select is((select count(*) from seen as s where s.step = 'unblocked' and s.viewer = 'blocked' and s.via = 'view'),
          3::bigint, '5: after unblock, blocked sees all three accounts');


-- 6. anon still can't read public_profiles -------------------------------------------------
do $$
declare
  v_me      text := current_user;
  v_refused boolean := false;
  v_msg     text;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  begin
    set local role anon;
    perform 1 from public.public_profiles limit 1;
  exception when insufficient_privilege then
    v_refused := true;
    v_msg := sqlerrm;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  insert into outcome values ('anon', v_refused, v_msg);
end $$;

select ok((select o.refused and o.msg like 'permission denied%' from outcome as o where o.step = 'anon'),
          '6: anon can''t read public_profiles (permission denied)');

select * from finish();

-- Nothing is kept: not the test users, invites or block.
rollback;
