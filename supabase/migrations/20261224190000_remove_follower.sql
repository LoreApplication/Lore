-- 20261224190000_remove_follower.sql
--
-- Remove a follower without blocking them (Noah, Dec 24), and the list of your own followers it
-- needs: `follows_select_own` only ever shows the follows you made.
--
-- NOT APPLIED. Creates two functions; no table, row, policy, trigger, index or existing grant
-- changes. Safe to run again (create or replace, same signatures, same grants). Until it is applied
-- the app shows Following on its own, as today, and no "Remove follower".
--
-- public.my_followers() returns table (id, username, display_name, avatar_url, followed_at,
--                                      i_follow_back)
--   The caller's followers and nobody else's: there is no argument to ask about another account.
--   Newest first, 500 at most. Anyone blocked, either way, is left out. Nobody signed in: no rows.
--
-- public.remove_follower(p_follower uuid) returns boolean
--   Deletes the one row where p_follower follows the caller, and any request from them that is
--   still waiting. True when a follow was removed, false when there was none (so a retry is safe).
--   The caller's own follow of them, a request the caller sent, tags and nights are not touched.
--   They can follow again; if the caller's account is private they have to ask.
--
-- Nobody is told. Every trigger on public.follows and public.follow_requests is for insert or
-- update, never delete, so nothing refuses this and nothing is sent; my_activity reads the rows
-- themselves, so "started following you" just goes from the caller's own Activity, and the person
-- removed has no row about it.
--
-- Test: supabase/tests/remove_follower.sql.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null
     or to_regclass('public.follow_requests') is null then
    raise exception 'Apply 20261208091000_report_block.sql and 20261208120000_friend_profiles.sql first. Nothing was changed.';
  end if;
end $$;

create or replace function public.my_followers()
returns table (
  id uuid,
  username text,
  display_name text,
  avatar_url text,
  followed_at timestamptz,
  i_follow_back boolean
)
language sql
stable
security definer
set search_path = ''
as $$
  select u.id,
         u.username::text,
         u.display_name::text,
         u.avatar_url::text,
         f.created_at,
         exists (select 1 from public.follows b
                 where b.follower_id = (select auth.uid()) and b.following_id = u.id)
  from public.follows f
  join public.users u on u.id = f.follower_id
  where f.following_id = (select auth.uid())
    and f.follower_id <> f.following_id
    and not exists (select 1 from public.blocks x
                    where (x.blocker_id = f.follower_id and x.blocked_id = f.following_id)
                       or (x.blocked_id = f.follower_id and x.blocker_id = f.following_id))
  order by f.created_at desc nulls last, u.id
  limit 500;
$$;

create or replace function public.remove_follower(p_follower uuid)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_removed boolean;
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;
  if p_follower is null or p_follower = v_uid then
    return false;
  end if;

  delete from public.follow_requests r
  where r.requester_id = p_follower and r.target_id = v_uid;

  delete from public.follows f
  where f.follower_id = p_follower and f.following_id = v_uid;
  v_removed := found;

  return v_removed;
end
$$;

revoke all on function public.my_followers() from public, anon;
revoke all on function public.remove_follower(uuid) from public, anon;
grant execute on function public.my_followers() to authenticated;
grant execute on function public.remove_follower(uuid) to authenticated;

-- Self-test (writes nothing; a failure undoes the whole file).
do $$
declare
  v_name text;
  v_fn oid;
begin
  foreach v_name in array array['public.my_followers()', 'public.remove_follower(uuid)'] loop
    v_fn := to_regprocedure(v_name)::oid;
    if v_fn is null then
      raise exception 'Self-test: % is missing', v_name;
    end if;
    if not (select p.prosecdef from pg_proc p where p.oid = v_fn) then
      raise exception 'Self-test: % should be SECURITY DEFINER', v_name;
    end if;
    if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                   where p.oid = v_fn and c.setting in ('search_path=""', 'search_path=')) then
      raise exception 'Self-test: % search_path should be empty', v_name;
    end if;
    if has_function_privilege('anon', v_fn, 'EXECUTE')
       or not has_function_privilege('authenticated', v_fn, 'EXECUTE') then
      raise exception 'Self-test: % grants are wrong (authenticated, never anon)', v_name;
    end if;
    if exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
               where p.oid = v_fn and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
      raise exception 'Self-test: PUBLIC can execute %', v_name;
    end if;
  end loop;
  -- tgtype 8 is DELETE: one on follows could refuse the removal, or tell someone about it.
  if exists (select 1 from pg_trigger t
             where t.tgrelid = 'public.follows'::regclass and not t.tgisinternal and (t.tgtype & 8) <> 0) then
    raise exception 'Self-test: public.follows has a delete trigger this file does not know about. Nothing was changed.';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
