-- 20261224180000_profile_people.sql
--
-- Everyone on someone's profile (Noah, Dec 24): their People tab lists all of their people.
-- circle() keeps returning the 8 strongest for the web; this is the list under it.
--
-- NOT APPLIED. Creates one read-only function; no table, row, policy, index or existing grant
-- changes. Safe to run again (create or replace, same signature, same grants). Until it is applied
-- the app falls back to circle().
--
-- public.profile_people(p_user uuid) returns jsonb
--   Privacy is circle()'s, unchanged: built on lore_private.circle_shared, so only nights the
--   caller can read and tags the caller can see count, never "Only me" nights, and never across a
--   block. Null in the same cases as circle(): nobody signed in, no such account, a block either
--   way, or a private account the caller doesn't follow.
--     { "user_id": p_user,
--       "members": [ {"user_id", "username", "display_name", "avatar_url",
--                     "nights_together", "last_night_at", "is_mutual"} ],
--       "private_count": 0 }
--   members: everyone with at least 1 shared night the caller can read, of any age, most nights
--     first, then the latest, then id; 200 at most. A private account the caller doesn't follow is
--     only counted, in private_count (as circle does), except the caller, who always shows.
--   is_mutual: the caller has a night with them too; always false on your own profile.
--
-- Test: supabase/tests/profile_people.sql.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regprocedure('lore_private.circle_shared(uuid)') is null
     or to_regprocedure('lore_private.block_between(uuid, uuid)') is null
     or to_regprocedure('public.friend_profiles_can_view(uuid)') is null then
    raise exception 'Apply 20261217140000_circle.sql first. Nothing was changed.';
  end if;
end $$;

create or replace function public.profile_people(p_user uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_own boolean;
  v_result jsonb;
begin
  if v_uid is null or p_user is null then
    return null;
  end if;
  if not exists (select 1 from public.users u where u.id = p_user) then
    return null;
  end if;
  v_own := (v_uid = p_user);
  if not v_own then
    if lore_private.block_between(v_uid, p_user) then
      return null;
    end if;
    if not public.friend_profiles_can_view(p_user) then
      return null;
    end if;
  end if;

  with
  agg as (
    select s.other_id as user_id,
           count(*)::integer as nights_together,
           max(s.night_date) as last_night_at
    from lore_private.circle_shared(p_user) s
    where not exists (select 1 from public.blocks b
                      where (b.blocker_id = s.other_id and b.blocked_id in (p_user, v_uid))
                         or (b.blocked_id = s.other_id and b.blocker_id in (p_user, v_uid)))
    group by s.other_id
  ),
  vis as (
    select a.*, u.username, u.display_name, u.avatar_url,
           (v_own
            or a.user_id = v_uid
            or not coalesce(u.is_private, false)
            or exists (select 1 from public.follows f
                       where f.follower_id = v_uid and f.following_id = a.user_id)) as shown
    from agg a
    join public.users u on u.id = a.user_id
  ),
  shown as (
    select v.* from vis v
    where v.shown
    order by v.nights_together desc, v.last_night_at desc nulls last, v.user_id
    limit 200
  ),
  mine as (
    select distinct s.other_id
    from lore_private.circle_shared(v_uid) s
    where not v_own
  )
  select jsonb_build_object(
    'user_id', p_user,
    'members', coalesce((
      select jsonb_agg(jsonb_build_object(
               'user_id', s.user_id,
               'username', s.username,
               'display_name', s.display_name,
               'avatar_url', s.avatar_url,
               'nights_together', s.nights_together,
               'last_night_at', to_char(s.last_night_at, 'YYYY-MM-DD'),
               'is_mutual', exists (select 1 from mine m where m.other_id = s.user_id))
             order by s.nights_together desc, s.last_night_at desc nulls last, s.user_id)
      from shown s), '[]'::jsonb),
    'private_count', (select count(*)::integer from vis v where not v.shown)
  )
  into v_result;

  return v_result;
end
$$;

revoke all on function public.profile_people(uuid) from public, anon;
grant execute on function public.profile_people(uuid) to authenticated;

-- Self-test (writes nothing; a failure undoes the whole file).
do $$
declare
  v_fn oid := to_regprocedure('public.profile_people(uuid)')::oid;
begin
  if v_fn is null then
    raise exception 'Self-test: profile_people is missing';
  end if;
  if not (select p.prosecdef from pg_proc p where p.oid = v_fn) then
    raise exception 'Self-test: profile_people should be SECURITY DEFINER';
  end if;
  if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                 where p.oid = v_fn and c.setting in ('search_path=""', 'search_path=')) then
    raise exception 'Self-test: profile_people search_path should be empty';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE')
     or not has_function_privilege('authenticated', v_fn, 'EXECUTE') then
    raise exception 'Self-test: profile_people grants are wrong (authenticated, never anon)';
  end if;
  if exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
             where p.oid = v_fn and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
    raise exception 'Self-test: PUBLIC can execute profile_people';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
