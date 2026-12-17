-- 20261216190000_circle.sql
--
-- Profile v2's People tab: the circle web. Two read-only RPCs and three private
-- helpers. Creates functions only: no table, row, policy, index or existing grant
-- changes.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as
-- postgres, after his OK. Nothing in the app or CI runs this file against live.
-- The app keeps Profile v2 behind LaunchFlags.profileV2 (off), and until this is
-- applied its wrapper sees Err.isMissingFunction.
--
-- One transaction: if the guard, a create or the self-test fails, nothing
-- changes. Safe to re-run (create or replace, same signatures, same grants).
--
-- Tests: supabase/tests/circle.sql, pgTAP (CI: .github/workflows/db-tests.yml).
--
-- ---------------------------------------------------------------------------
-- What "a shared night" is (the real schema, read Dec 16)
--   * Posted: a public.nights row with visibility = 'public'. Drafts never reach
--     the server (LogDraftStore is on the phone), and a private ("Only me") night
--     is readable by its owner only, so it is not shared with anyone and does not
--     count, not even for its owner's own circle.
--   * On the night: its owner, or a public.night_tags row for them (whole night
--     or any stop). night_tags has no status column: a row is an accepted tag.
--     Someone not on Lore yet is a pending_night_tags row, which never counts by
--     itself; once claimed it becomes a night_tags row. Leaving a night
--     (leave_night) deletes the person's tags, so a left / declined night stops
--     counting. A tag between two people with a block between them (tagged_user_id
--     vs tagged_by) does not count, as RLS hides it (blocks_hide_night_tags).
--   * One night out, one count: a "Rank it too" copy (nights.tagged_from_night_id)
--     and its original are the same night out, keyed coalesce(tagged_from_night_id,
--     id), as together_stats does. So A's night tagging B plus B's copy tagging A
--     is 1 night, not 2. The key's date is the latest parsed date among its nights
--     (lore_private.safe_date of nights.date, yyyy-MM-dd).
--   * Deleted accounts: delete_my_account removes the auth.users row, which
--     cascades to public.users, their nights and their tags; on top of that every
--     member must still have a public.users row.
--
-- public.circle(p_user uuid) returns jsonb
--   null when: nobody is signed in; p_user is null or has no account; there is a
--   block either way between the caller and p_user; or p_user is a private account
--   the caller doesn't follow (friend_profiles_can_view). Otherwise:
--     {
--       "user_id": p_user,
--       "members": [ {"user_id", "username", "display_name", "avatar_url",
--                     "nights_together", "weight", "last_night_at", "is_mutual"} ],
--       "edges": [ {"a", "b", "nights_together"} ],
--       "private_count": 0
--     }
--   members (strongest first)
--     Everyone who shares at least 2 nights with p_user dated within the last 12
--     months, minus p_user, minus anyone with a block either way with p_user or
--     with the caller, minus deleted accounts. Ranked by weight desc, then
--     last_night_at desc, then user_id asc; the top 8 are the circle.
--       weight           sum over shared nights: 2 if dated within the last 90
--                        days (date >= today - 90), 1 if within 12 months
--                        (date >= today - 12 months), else 0
--       nights_together  every shared night, any age (so it matches what
--                        nights_together() lists for p_user's own circle)
--       last_night_at    the latest shared night's date, "yyyy-MM-dd"
--       is_mutual        caller <> p_user and the member is also in the caller's
--                        own circle (same rules, computed for the caller); always
--                        false on your own profile
--     Visibility: the caller sees all 8 on their own profile. On anyone else's a
--     member is shown only if their account is public, the caller follows them, or
--     they are the caller. The rest are counted in private_count, and nothing about
--     them (id, name, counts, edges) is in the JSON.
--   edges
--     One per pair of SHOWN members (a < b by uuid) who share at least 2 nights
--     within 12 months and have no block between them; nights_together counts
--     their shared nights of any age. Lines to p_user are implied by members.
--   members and edges are [] when empty, never null.
--
-- public.nights_together(p_a uuid, p_b uuid) returns setof uuid
--   The nights p_a and p_b were both on (rules above), one id per night out,
--   newest first (date, then created_at, then id), and only nights the caller
--   can read (lore_private.caller_can_read_night: the same test as RLS). Of a
--   night and its copies, the original is returned when readable, else the
--   newest readable copy. Empty when: nobody is signed in; p_a or p_b is null,
--   missing, or they are the same; a block either way between the caller and
--   either of them, or between the two; or either is a private account the
--   caller doesn't follow (the caller's own account always passes).
--
-- Cost: every lookup starts from one person and goes through existing indexes
-- (nights_user_id_idx, night_tags_tagged_user_id_idx, night_tags_one_per_person
-- on (night_id, ...), blocks_pkey / blocks_blocked_id_idx, follows_pkey). circle()
-- reads p_user's nights, the caller's (for is_mutual) and at most 8 members'
-- (for edges). No new index is needed.
--
-- SECURITY DEFINER, STABLE, search_path = public (every name is also schema-
-- qualified). EXECUTE on the two public functions for authenticated only; the
-- lore_private helpers are callable by nobody but their owner.

begin;

-- 0. Guard ------------------------------------------------------------------------
do $$
declare
  c text[];
begin
  foreach c slice 1 in array array[
    ['nights', 'visibility'], ['nights', 'tagged_from_night_id'], ['nights', 'date'],
    ['nights', 'user_id'], ['night_tags', 'tagged_user_id'], ['night_tags', 'tagged_by'],
    ['follows', 'following_id'], ['blocks', 'blocked_id'], ['users', 'is_private'],
    ['users', 'avatar_url'], ['users', 'display_name']
  ] loop
    if not exists (select 1 from pg_attribute a
                   where a.attrelid = to_regclass('public.' || c[1])
                     and a.attname = c[2]
                     and a.attnum > 0
                     and not a.attisdropped) then
      raise exception 'public.%.% is missing; circle expects every earlier file in supabase/migrations applied. Nothing was changed.', c[1], c[2];
    end if;
  end loop;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing. Apply 20261208091000_report_block.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.safe_date(text)') is null then
    raise exception 'lore_private.safe_date is missing. Apply 20261209191952_server_badges.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('public.friend_profiles_can_view(uuid)') is null then
    raise exception 'public.friend_profiles_can_view is missing. Apply 20261208120000_friend_profiles.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.caller_can_read_night(uuid)') is null then
    raise exception 'lore_private.caller_can_read_night is missing. Apply 20261213235415_engagement_core.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. lore_private.circle_shared(p_user) -----------------------------------------------
-- Every (other person, night-out key, date) that p_user shares. One row per person
-- per night out. No visibility here: callers decide what may be shown.
create or replace function lore_private.circle_shared(p_user uuid)
returns table (other_id uuid, night_key uuid, night_date date)
language sql
stable
security definer
set search_path = public
as $$
  with
  -- Posted nights p_user is on: their own, or tagged (not across a block).
  mine as (
    select n.id, coalesce(n.tagged_from_night_id, n.id) as k, lore_private.safe_date(n.date) as d
    from public.nights n
    where n.user_id = p_user
      and n.visibility = 'public'
    union
    select n.id, coalesce(n.tagged_from_night_id, n.id), lore_private.safe_date(n.date)
    from public.night_tags t
    join public.nights n on n.id = t.night_id
    where t.tagged_user_id = p_user
      and n.visibility = 'public'
      and not exists (select 1 from public.blocks b
                      where (b.blocker_id = t.tagged_user_id and b.blocked_id = t.tagged_by)
                         or (b.blocker_id = t.tagged_by and b.blocked_id = t.tagged_user_id))
  ),
  -- Everyone else on those nights: the owner and the tagged.
  others as (
    select n.user_id as other_id, m.k, m.d
    from mine m
    join public.nights n on n.id = m.id
    union all
    select t.tagged_user_id, m.k, m.d
    from mine m
    join public.night_tags t on t.night_id = m.id
    where not exists (select 1 from public.blocks b
                      where (b.blocker_id = t.tagged_user_id and b.blocked_id = t.tagged_by)
                         or (b.blocker_id = t.tagged_by and b.blocked_id = t.tagged_user_id))
  )
  select o.other_id, o.k, max(o.d)
  from others o
  where o.other_id <> p_user
  group by o.other_id, o.k;
$$;


-- 2. lore_private.circle_ranked(p_user, p_viewer) -------------------------------------
-- p_user's circle before visibility: the top 8 by weight among people with >= 2
-- shared nights within 12 months, excluding blocks (either way) with p_user or
-- p_viewer, deleted accounts and p_user.
create or replace function lore_private.circle_ranked(p_user uuid, p_viewer uuid)
returns table (user_id uuid, nights_together integer, weight integer, last_night_at date, rank integer)
language sql
stable
security definer
set search_path = public
as $$
  with agg as (
    select s.other_id,
           count(*)::integer as total,
           count(*) filter (where s.night_date >= (current_date - interval '12 months')::date)::integer as within_year,
           coalesce(sum(case when s.night_date >= current_date - 90 then 2
                             when s.night_date >= (current_date - interval '12 months')::date then 1
                             else 0 end), 0)::integer as weight,
           max(s.night_date) as last_night_at
    from lore_private.circle_shared(p_user) s
    join public.users u on u.id = s.other_id
    where not exists (select 1 from public.blocks b
                      where (b.blocker_id = s.other_id and b.blocked_id in (p_user, p_viewer))
                         or (b.blocked_id = s.other_id and b.blocker_id in (p_user, p_viewer)))
    group by s.other_id
  )
  select a.other_id, a.total, a.weight, a.last_night_at,
         (row_number() over (order by a.weight desc, a.last_night_at desc nulls last, a.other_id))::integer
  from agg a
  where a.within_year >= 2
  order by a.weight desc, a.last_night_at desc nulls last, a.other_id
  limit 8;
$$;


-- 3. lore_private.circle_pair_nights(p_a, p_b) ----------------------------------------
-- The nights (ids, every copy) both p_a and p_b are on, with their night-out key.
create or replace function lore_private.circle_pair_nights(p_a uuid, p_b uuid)
returns table (night_id uuid, night_key uuid)
language sql
stable
security definer
set search_path = public
as $$
  with on_night as (
    select n.id, n.user_id as person
    from public.nights n
    where n.user_id in (p_a, p_b) and n.visibility = 'public'
    union
    select n.id, t.tagged_user_id
    from public.night_tags t
    join public.nights n on n.id = t.night_id
    where t.tagged_user_id in (p_a, p_b)
      and n.visibility = 'public'
      and not exists (select 1 from public.blocks b
                      where (b.blocker_id = t.tagged_user_id and b.blocked_id = t.tagged_by)
                         or (b.blocker_id = t.tagged_by and b.blocked_id = t.tagged_user_id))
  )
  select o.id, coalesce(n.tagged_from_night_id, n.id)
  from on_night o
  join public.nights n on n.id = o.id
  where p_a <> p_b
  group by o.id, n.tagged_from_night_id, n.id
  having count(distinct o.person) = 2;
$$;

revoke all on function lore_private.circle_shared(uuid) from public, anon, authenticated;
revoke all on function lore_private.circle_ranked(uuid, uuid) from public, anon, authenticated;
revoke all on function lore_private.circle_pair_nights(uuid, uuid) from public, anon, authenticated;


-- 4. public.circle(p_user) --------------------------------------------------------------
create or replace function public.circle(p_user uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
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
  ranked as (
    select r.* from lore_private.circle_ranked(p_user, v_uid) r
  ),
  vis as (
    select r.*, u.username, u.display_name, u.avatar_url,
           (v_own
            or r.user_id = v_uid
            or not coalesce(u.is_private, false)
            or exists (select 1 from public.follows f
                       where f.follower_id = v_uid and f.following_id = r.user_id)) as shown
    from ranked r
    join public.users u on u.id = r.user_id
  ),
  shown as (
    select v.* from vis v where v.shown
  ),
  my_circle as (
    select m.user_id from lore_private.circle_ranked(v_uid, v_uid) m
    where not v_own
  ),
  edges as (
    select a.user_id as a, s.other_id as b,
           count(*)::integer as nights_together
    from shown a
    cross join lateral lore_private.circle_shared(a.user_id) s
    join shown b on b.user_id = s.other_id
    where a.user_id < b.user_id
      and not lore_private.block_between(a.user_id, b.user_id)
    group by a.user_id, s.other_id
    having count(*) filter (where s.night_date >= (current_date - interval '12 months')::date) >= 2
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
               'weight', s.weight,
               'last_night_at', to_char(s.last_night_at, 'YYYY-MM-DD'),
               'is_mutual', exists (select 1 from my_circle m where m.user_id = s.user_id))
             order by s.rank)
      from shown s), '[]'::jsonb),
    'edges', coalesce((
      select jsonb_agg(jsonb_build_object('a', e.a, 'b', e.b, 'nights_together', e.nights_together)
             order by e.a, e.b)
      from edges e), '[]'::jsonb),
    'private_count', (select count(*)::integer from vis v where not v.shown)
  )
  into v_result;

  return v_result;
end
$$;

revoke all on function public.circle(uuid) from public, anon;
grant execute on function public.circle(uuid) to authenticated;


-- 5. public.nights_together(p_a, p_b) ---------------------------------------------------
create or replace function public.nights_together(p_a uuid, p_b uuid)
returns setof uuid
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or p_a is null or p_b is null or p_a = p_b then
    return;
  end if;
  if (select count(*) from public.users u where u.id in (p_a, p_b)) <> 2 then
    return;
  end if;
  if lore_private.block_between(v_uid, p_a)
     or lore_private.block_between(v_uid, p_b)
     or lore_private.block_between(p_a, p_b) then
    return;
  end if;
  if not public.friend_profiles_can_view(p_a) or not public.friend_profiles_can_view(p_b) then
    return;
  end if;

  return query
  select x.id
  from (
    select distinct on (p.night_key)
           n.id, n.date, n.created_at
    from lore_private.circle_pair_nights(p_a, p_b) p
    join public.nights n on n.id = p.night_id
    where lore_private.caller_can_read_night(n.id)
    order by p.night_key, (n.id = p.night_key) desc, n.created_at desc, n.id
  ) x
  order by lore_private.safe_date(x.date) desc nulls last, x.created_at desc nulls last, x.id;
end
$$;

revoke all on function public.nights_together(uuid, uuid) from public, anon;
grant execute on function public.nights_together(uuid, uuid) to authenticated;


-- 6. Self-test (writes nothing; a failure undoes the whole file) ------------------------
do $$
declare
  f text;
  v_oid oid;
begin
  foreach f in array array['public.circle(uuid)', 'public.nights_together(uuid, uuid)'] loop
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
                   where p.oid = v_oid and c.setting = 'search_path=public') then
      raise exception 'Self-test: % search_path should be public', f;
    end if;
    if has_function_privilege('anon', v_oid, 'EXECUTE')
       or not has_function_privilege('authenticated', v_oid, 'EXECUTE') then
      raise exception 'Self-test: % grants are wrong (authenticated, never anon)', f;
    end if;
    if exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
               where p.oid = v_oid and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
      raise exception 'Self-test: PUBLIC can execute %', f;
    end if;
  end loop;
  foreach f in array array['lore_private.circle_shared(uuid)', 'lore_private.circle_ranked(uuid, uuid)',
                           'lore_private.circle_pair_nights(uuid, uuid)'] loop
    v_oid := to_regprocedure(f)::oid;
    if has_function_privilege('anon', v_oid, 'EXECUTE')
       or has_function_privilege('authenticated', v_oid, 'EXECUTE') then
      raise exception 'Self-test: % should not be callable by the app roles', f;
    end if;
  end loop;
  -- No signed-in user here (no request.jwt.claims): null and no rows.
  if public.circle(gen_random_uuid()) is not null then
    raise exception 'Self-test: circle returned data without a signed-in user';
  end if;
  if exists (select 1 from public.nights_together(gen_random_uuid(), gen_random_uuid())) then
    raise exception 'Self-test: nights_together returned rows without a signed-in user';
  end if;
end $$;

-- PostgREST picks up the new functions on its next schema reload; ask for one now.
notify pgrst, 'reload schema';

commit;
