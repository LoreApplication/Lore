-- 20261217231500_profile_mutuals_friend_city_rank.sql
--
-- The two server reads #318 (friend profile: mutuals line and Top %) calls. Read-only RPCs plus
-- two private helpers and one algo_params row. Creates functions only: no table, policy, index or
-- existing grant changes.
--   public.profile_mutuals(p_user uuid, p_limit integer default 3) returns jsonb
--     The mutuals line: "You and Ben both go out with Jake".
--   public.friend_city_rank(p_user uuid) returns table (bucket integer)
--     A friend's "Top x% in NYC", the same tier my_city_rank() gives that friend.
--
-- Taken from 20261217150000_profile_reads.sql (commit 9427411d, never applied), which this file
-- replaces: that version number collides with 20261217150000_lists.sql, and own_people now ships
-- on its own in 20261217151000_own_people.sql (#317). Changes from 9427411d, from the privacy
-- audit: search_path = '' (as circle), helpers revoked from service_role too, a night someone
-- left (or their "Rank it too" copy of it) never counts, and friend_city_rank's minimum-nights
-- check counts only nights the caller can open.
--
-- NOT APPLIED. Ben applies migrations after his review. Builds on 20261217140000_circle.sql
-- (lore_private.circle_shared, lore_private.circle_pair_nights) and
-- 20261216053000_my_city_rank_tiers.sql (the ten tiers); it edits neither. Apply those first (the
-- guard below refuses otherwise). Until this is applied the app's wrappers get an error and show
-- nothing.
--
-- Applied with the Supabase migration tooling (apply_migration / db push), which runs the file in
-- one transaction, so, like circle, it has no begin; / commit; of its own. If the guard, a create
-- or the self-test fails, nothing changes. Safe to re-run (create or replace, same signatures,
-- same grants; the algo_params row is insert ... on conflict do nothing).
--
-- Tests: supabase/tests/profile_mutuals_friend_city_rank.sql, pgTAP (CI: .github/workflows/db-tests.yml).
--
-- ---------------------------------------------------------------------------------------------
-- public.profile_mutuals(p_user, p_limit) returns jsonb
--   null when: nobody is signed in; p_user is null, has no account, or is the caller; there is a
--   block either way between the caller and p_user; or p_user is a private account the caller
--   doesn't follow (friend_profiles_can_view). Otherwise:
--     {"user_id": p_user,
--      "people": [{"user_id", "username", "display_name", "avatar_url",
--                  "nights_with_you", "nights_with_them"}],     -- at most p_limit, [] if none
--      "total": <how many people qualify, shown or not past the limit>}
--   A person X qualifies when all of these hold:
--     * X is not the caller and not p_user, and has an account.
--     * The caller and X share at least one night out, and p_user and X share at least one, by
--       the circle's rules: posted nights only, night_tags rows only (a pending_night_tags invite
--       never counts), never a private "Only me" night, never a tag across a block, a night and
--       its "Rank it too" copies count once.
--     * Every night counted is one the caller can open (lore_private.caller_can_read_night: the
--       same test as RLS). So the line never stands on a night the caller can't see: not a
--       private night, not a night by a private account the caller doesn't follow, not a night
--       by someone blocked with the caller.
--     * A night that either person of the pair left (lore_private.night_leaves), or that person's
--       own "Rank it too" copy of it, never counts. leave_night already deletes their tags; this
--       also drops the copy it unlinks, which can still name the other person.
--     * The caller can see X: X's account is public, or the caller follows X. A private account
--       the caller doesn't follow is left out entirely: no name, no id and not in "total".
--     * No block either way between X and the caller, or between X and p_user.
--   nights_with_you / nights_with_them count those nights out. Order: their sum desc, then the
--   smaller of the two desc, then user_id. p_limit is clamped to 1..10 (null: 3).
--
-- public.friend_city_rank(p_user) returns table (bucket integer)
--   At most one row, the same shape as my_city_rank(). The bucket is the one my_city_rank()
--   gives p_user themselves: p_user's public NYC nights ranked among everyone with a public NYC
--   night whose account is public and not blocked with p_user (p_user always counted), floor
--   algo_params.city_rank_min_users, tiers 1, 2, 5, 10, 15, 20, 25, 30, 40, 50, never below the
--   top half. So a friend's tier on your screen matches the one on theirs. The tier is a rough,
--   anonymous band over everyone; no other person's nights or position are returned.
--   No row when: nobody is signed in; p_user is null or has no account; a block either way
--   between the caller and p_user; p_user is a private account the caller doesn't follow;
--   p_user turned Anonymous trends off (users.share_in_trends = false: their rank isn't shown to
--   anyone else); fewer than algo_params.friend_city_rank_min_nights (5) of p_user's public NYC
--   nights pass lore_private.caller_can_read_night (so in practice the caller follows p_user, or
--   is tagged on enough of their nights); or my_city_rank's own rules give no bucket.
--   On your own profile (p_user = caller) it is exactly my_city_rank(): no opt-out or
--   minimum-nights check, since it's yours.
--
-- SECURITY DEFINER, STABLE, search_path = '' (every name is schema-qualified), as in
-- 20261217140000_circle.sql. EXECUTE on the two public functions for authenticated only; the
-- lore_private helpers are callable by nobody but their owner (not service_role either).

-- 0. Guard -------------------------------------------------------------------------------------
do $$
declare
  c text[];
begin
  foreach c slice 1 in array array[
    ['users', 'share_in_trends'], ['users', 'is_private'], ['nights', 'visibility'],
    ['stops', 'latitude'], ['stops', 'longitude'], ['follows', 'following_id'], ['algo_params', 'value']
  ] loop
    if not exists (select 1 from pg_attribute a
                   where a.attrelid = to_regclass('public.' || c[1])
                     and a.attname = c[2]
                     and a.attnum > 0
                     and not a.attisdropped) then
      raise exception 'public.%.% is missing; profile_mutuals_friend_city_rank expects every earlier file in supabase/migrations applied. Nothing was changed.', c[1], c[2];
    end if;
  end loop;
  if to_regprocedure('lore_private.circle_shared(uuid)') is null
     or to_regprocedure('lore_private.circle_pair_nights(uuid, uuid)') is null then
    raise exception 'The circle helpers are missing. Apply 20261217140000_circle.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing. Apply 20261208091000_report_block.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.caller_can_read_night(uuid)') is null
     or to_regprocedure('lore_private.param(text, numeric)') is null then
    raise exception 'lore_private.caller_can_read_night / param are missing. Apply 20261213235415_engagement_core.sql first. Nothing was changed.';
  end if;
  if to_regclass('lore_private.night_leaves') is null then
    raise exception 'lore_private.night_leaves is missing. Apply 20261215171341_leave_delete_night.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('public.friend_profiles_can_view(uuid)') is null then
    raise exception 'public.friend_profiles_can_view is missing. Apply 20261208120000_friend_profiles.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('public.my_city_rank()') is null then
    raise exception 'public.my_city_rank is missing. Apply 20261216053000_my_city_rank_tiers.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. The minimum-nights floor for a friend's rank ----------------------------------------------
insert into public.algo_params (key, value, later_value, note) values
  ('friend_city_rank_min_nights', 5, 5,
   'friend_city_rank: no rank on someone else''s profile until the viewer can open at least this many of their public NYC nights')
on conflict (key) do nothing;


-- 2. lore_private.city_rank_bucket_for(p_subject) --------------------------------------------
-- my_city_rank() for p_subject instead of auth.uid(): the same counting, floor and tiers.
create or replace function lore_private.city_rank_bucket_for(p_subject uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  with nyc_nights as (
    select n.user_id, count(*)::integer as nights
    from public.nights n
    where n.visibility = 'public'
      and exists (select 1 from public.stops s
                  where s.night_id = n.id
                    and s.latitude between 40.4774 and 40.9176
                    and s.longitude between -74.2591 and -73.7004)
    group by n.user_id
  ),
  counted as (
    select c.user_id, c.nights
    from nyc_nights c
    join public.users u on u.id = c.user_id
    where p_subject is not null
      and (c.user_id = p_subject
           or (not coalesce(u.is_private, false)
               and not lore_private.block_between(p_subject, c.user_id)))
  ),
  floor_value as (
    select coalesce((select p.value from public.algo_params p where p.key = 'city_rank_min_users'), 20) as min_users
  ),
  mine as (
    select c.nights from counted c where c.user_id = p_subject
  ),
  ranked as (
    select 100.0 * (select count(*) from counted c where c.nights >= mine.nights)
                 / (select count(*) from counted) as top_percent
    from mine
    where (select count(*) from counted) >= (select min_users from floor_value)
  )
  select (select min(v) from unnest(array[1, 2, 5, 10, 15, 20, 25, 30, 40, 50]) as v where r.top_percent <= v)
  from ranked r;
$$;


-- 3. lore_private.readable_nights_with(p_a, p_b) ---------------------------------------------
-- How many nights out p_a and p_b were both on (circle rules) that the caller can open: a night
-- out counts when at least one of its copies is readable. A night either of them left, or their
-- own "Rank it too" copy of it, is skipped.
create or replace function lore_private.readable_nights_with(p_a uuid, p_b uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select count(distinct p.night_key)::integer
  from lore_private.circle_pair_nights(p_a, p_b) p
  where lore_private.caller_can_read_night(p.night_id)
    and not exists (select 1 from lore_private.night_leaves l
                    where l.user_id in (p_a, p_b)
                      and (l.night_id in (p.night_id, p.night_key)
                           or p.night_id = any (l.copies)));
$$;

-- Owner only: not the app roles, and not service_role either (as circle's helpers).
revoke all on function lore_private.city_rank_bucket_for(uuid) from public, anon, authenticated, service_role;
revoke all on function lore_private.readable_nights_with(uuid, uuid) from public, anon, authenticated, service_role;


-- 4. public.profile_mutuals(p_user, p_limit) ---------------------------------------------------
create or replace function public.profile_mutuals(p_user uuid, p_limit integer default 3)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_limit integer := least(greatest(coalesce(p_limit, 3), 1), 10);
  v_result jsonb;
begin
  if v_uid is null or p_user is null or p_user = v_uid then
    return null;
  end if;
  if not exists (select 1 from public.users u where u.id = p_user) then
    return null;
  end if;
  if lore_private.block_between(v_uid, p_user) then
    return null;
  end if;
  if not public.friend_profiles_can_view(p_user) then
    return null;
  end if;

  with
  candidates as (
    select distinct a.other_id as user_id
    from lore_private.circle_shared(v_uid) a
    join lore_private.circle_shared(p_user) b on b.other_id = a.other_id
    where a.other_id <> v_uid and a.other_id <> p_user
  ),
  visible as (
    select c.user_id, u.username, u.display_name, u.avatar_url
    from candidates c
    join public.users u on u.id = c.user_id
    where (not coalesce(u.is_private, false)
           or exists (select 1 from public.follows f
                      where f.follower_id = v_uid and f.following_id = c.user_id))
      and not lore_private.block_between(c.user_id, v_uid)
      and not lore_private.block_between(c.user_id, p_user)
  ),
  counted as (
    select v.*,
           lore_private.readable_nights_with(v_uid, v.user_id) as with_you,
           lore_private.readable_nights_with(p_user, v.user_id) as with_them
    from visible v
  ),
  ranked as (
    select c.*,
           row_number() over (order by c.with_you + c.with_them desc,
                                       least(c.with_you, c.with_them) desc,
                                       c.user_id) as rn
    from counted c
    where c.with_you >= 1 and c.with_them >= 1
  )
  select jsonb_build_object(
    'user_id', p_user,
    'people', coalesce((
      select jsonb_agg(jsonb_build_object(
               'user_id', r.user_id,
               'username', r.username,
               'display_name', r.display_name,
               'avatar_url', r.avatar_url,
               'nights_with_you', r.with_you,
               'nights_with_them', r.with_them)
             order by r.rn)
      from ranked r
      where r.rn <= v_limit), '[]'::jsonb),
    'total', (select count(*)::integer from ranked)
  )
  into v_result;

  return v_result;
end
$$;

comment on function public.profile_mutuals(uuid, integer) is
  'The "You and Ben both go out with Jake" line: people the caller and p_user both go out with, counting only nights the caller can open and naming only people the caller can see; null when blocked, private and not followed, or your own. See 20261217231500_profile_mutuals_friend_city_rank.sql.';

revoke all on function public.profile_mutuals(uuid, integer) from public, anon;
grant execute on function public.profile_mutuals(uuid, integer) to authenticated;


-- 5. public.friend_city_rank(p_user) -----------------------------------------------------------
create or replace function public.friend_city_rank(p_user uuid)
returns table (bucket integer)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_share boolean;
  v_nights integer;
  v_bucket integer;
begin
  if v_uid is null or p_user is null then
    return;
  end if;
  select u.share_in_trends into v_share from public.users u where u.id = p_user;
  if not found then
    return;
  end if;

  if p_user <> v_uid then
    if lore_private.block_between(v_uid, p_user) then
      return;
    end if;
    if not public.friend_profiles_can_view(p_user) then
      return;
    end if;
    if not coalesce(v_share, true) then
      return;
    end if;
    -- Only p_user's public NYC nights the caller can open.
    select count(*)::integer into v_nights
    from public.nights n
    where n.user_id = p_user
      and n.visibility = 'public'
      and exists (select 1 from public.stops s
                  where s.night_id = n.id
                    and s.latitude between 40.4774 and 40.9176
                    and s.longitude between -74.2591 and -73.7004)
      and lore_private.caller_can_read_night(n.id);
    if v_nights < lore_private.param('friend_city_rank_min_nights', 5) then
      return;
    end if;
  end if;

  v_bucket := lore_private.city_rank_bucket_for(p_user);
  if v_bucket is not null then
    bucket := v_bucket;
    return next;
  end if;
end
$$;

comment on function public.friend_city_rank(uuid) is
  'Someone''s "Top x% in NYC" tier as my_city_rank() gives it to them, or no row (blocked, private and not followed, Anonymous trends off, fewer than friend_city_rank_min_nights of their public NYC nights readable by the caller, or no tier). See 20261217231500_profile_mutuals_friend_city_rank.sql.';

revoke all on function public.friend_city_rank(uuid) from public, anon;
grant execute on function public.friend_city_rank(uuid) to authenticated;


-- 6. Self-test (writes nothing; a failure undoes the whole file) -------------------------------
do $$
declare
  f text;
  v_oid oid;
begin
  foreach f in array array['public.profile_mutuals(uuid, integer)', 'public.friend_city_rank(uuid)',
                           'lore_private.city_rank_bucket_for(uuid)',
                           'lore_private.readable_nights_with(uuid, uuid)'] loop
    v_oid := to_regprocedure(f)::oid;
    if v_oid is null then
      raise exception 'Self-test: % is missing', f;
    end if;
    if not (select p.prosecdef from pg_proc p where p.oid = v_oid) then
      raise exception 'Self-test: % should be SECURITY DEFINER', f;
    end if;
    if (select p.provolatile from pg_proc p where p.oid = v_oid) <> 's' then
      raise exception 'Self-test: % should be STABLE', f;
    end if;
    if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                   where p.oid = v_oid and c.setting in ('search_path=""', 'search_path=')) then
      raise exception 'Self-test: % search_path should be empty', f;
    end if;
    if exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
               where p.oid = v_oid and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
      raise exception 'Self-test: PUBLIC can execute %', f;
    end if;
  end loop;
  foreach f in array array['public.profile_mutuals(uuid, integer)', 'public.friend_city_rank(uuid)'] loop
    v_oid := to_regprocedure(f)::oid;
    if has_function_privilege('anon', v_oid, 'EXECUTE')
       or not has_function_privilege('authenticated', v_oid, 'EXECUTE') then
      raise exception 'Self-test: % grants are wrong (authenticated, never anon)', f;
    end if;
  end loop;
  foreach f in array array['lore_private.city_rank_bucket_for(uuid)',
                           'lore_private.readable_nights_with(uuid, uuid)'] loop
    v_oid := to_regprocedure(f)::oid;
    if has_function_privilege('anon', v_oid, 'EXECUTE')
       or has_function_privilege('authenticated', v_oid, 'EXECUTE')
       or has_function_privilege('service_role', v_oid, 'EXECUTE') then
      raise exception 'Self-test: % should not be callable by anon, authenticated or service_role', f;
    end if;
  end loop;
  -- No signed-in user here (no request.jwt.claims): null and no rows.
  if public.profile_mutuals(gen_random_uuid(), 3) is not null then
    raise exception 'Self-test: profile_mutuals returned data without a signed-in user';
  end if;
  if exists (select 1 from public.friend_city_rank(gen_random_uuid())) then
    raise exception 'Self-test: friend_city_rank returned a row without a signed-in user';
  end if;
end $$;

-- PostgREST picks up the new functions on its next schema reload; ask for one now.
notify pgrst, 'reload schema';
