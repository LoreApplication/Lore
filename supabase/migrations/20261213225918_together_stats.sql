-- 20261212180000_together_stats.sql
--
-- together_stats(other_user): the numbers on a friend profile's "Together"
-- card. Read-only: it creates one function and changes no table, row, policy
-- or grant.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as
-- postgres, after his OK. Nothing in the app or CI runs this file. Until it is
-- applied, SupabaseAPI.fetchTogetherStats throws Err.isMissingFunction.
--
-- One transaction: if the guard, the create or the self-test fails, nothing
-- changes. Safe to re-run (create or replace, same signature, same grants).
--
-- Tests: supabase/tests/together_stats.sql, pgTAP. Run it with pg_prove or psql
-- on a local stack or a branch DB, never live.
--
-- What it returns: always exactly one row, for the signed-in caller
-- (auth.uid()) and other_user:
--   nights_together  integer  nights out the two of you shared (below)
--   matched_spots    integer  places you have both rated
--   same_band_spots  integer  of those, places you both put in the same band
--                             (taste match = same_band_spots / matched_spots)
--   loved_together   text[]   up to 3 names of places you both rated 'loved'
-- Zeros and an empty array when there is nothing to show, or the caller may not
-- see anything (see "Privacy").
--
-- Nights together: the distinct union of
--   (a) the caller's nights that tag other_user (whole night or a stop);
--   (b) other_user's nights that tag the caller;
--   (c) the caller's "Rank it too" copies of other_user's nights
--       (nights.tagged_from_night_id), and other_user's copies of the caller's.
-- A night and its Rank it too copies are one night out: each night counts under
-- coalesce(tagged_from_night_id, id), so the original and every copy share one
-- key, and the count is of distinct keys.
--
-- Spots: a place is keyed exactly as LoreCore's placeKey(name:latitude:longitude:)
-- (Packages/LoreCore/Sources/LoreCore/PlaceKey.swift), the key the places map
-- groups by:
--   name       case- and accent-insensitive, whitespace runs collapsed to one
--              space, trimmed (lower, NFD, combining marks U+0300-U+036F removed)
--   lat, lng   rounded to 4 decimal places, half away from zero, as Swift's
--              Int((x * 10_000).rounded())
-- Stops with no coordinates, out-of-range coordinates, a blank name or no
-- bucket are not spots (the map skips coordinate-less stops the same way). A
-- person's band for a place is the bucket on their most recent stop there
-- (night date, then night created_at, newest first). loved_together lists the
-- caller's own spelling of each name, most recently visited by the caller first,
-- one per name.
--
-- Privacy (the same rules RLS applies when the caller reads other_user's nights)
--   * No signed-in user, other_user null, missing or the caller: zeros.
--   * Either of you has blocked the other (lore_private.block_between): zeros.
--   * other_user's nights count only if the caller could read them: visibility
--     'public' (20261209214700 private nights), the account passes
--     public.friend_profiles_can_view (public, or the caller follows it;
--     20261208120000), and the caller follows other_user or is tagged on that
--     night (can_see_night, 20261208050000). Only those nights' stops are used
--     for spots and bands.
--   * So for a private account the caller doesn't follow, only side (a) counts:
--     the caller's own nights tagging them. Spots are 0 and loved_together is
--     empty, and nothing of theirs (place names, bands, nights) is read into the
--     result.
--   * The caller's own nights count whatever their visibility: they are the
--     caller's, and the result goes only to the caller.
--   * Only counts and the caller's own place names come back; no ids, dates or
--     other_user's spelling of a name.
--
-- SECURITY DEFINER with search_path = '' (every name is schema-qualified), STABLE.
-- EXECUTE for authenticated only; revoked from public and anon.

begin;

-- 0. Guard ------------------------------------------------------------------------
do $$
declare
  c text[];
begin
  foreach c slice 1 in array array[
    ['nights', 'visibility'], ['nights', 'tagged_from_night_id'], ['nights', 'date'],
    ['nights', 'created_at'], ['stops', 'bucket'], ['stops', 'latitude'], ['stops', 'longitude'],
    ['night_tags', 'tagged_user_id'], ['follows', 'following_id']
  ] loop
    if not exists (select 1 from pg_attribute a
                   where a.attrelid = to_regclass('public.' || c[1])
                     and a.attname = c[2]
                     and a.attnum > 0
                     and not a.attisdropped) then
      raise exception 'public.%.% is missing; together_stats expects every earlier file in supabase/migrations applied. Nothing was changed.', c[1], c[2];
    end if;
  end loop;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing. Apply 20261208091000_report_block.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('public.friend_profiles_can_view(uuid)') is null then
    raise exception 'public.friend_profiles_can_view is missing. Apply 20261208120000_friend_profiles.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. together_stats ---------------------------------------------------------------
create or replace function public.together_stats(other_user uuid)
returns table (
  nights_together integer,
  matched_spots integer,
  same_band_spots integer,
  loved_together text[]
)
language sql
stable
security definer
set search_path = ''
as $$
  with
  -- The two people. No row (so every count below is 0) unless signed in, a
  -- different account that exists, and no block either way.
  pair as (
    select me.uid as me,
           u.id as them,
           public.friend_profiles_can_view(u.id) as can_view,
           exists (select 1 from public.follows f
                   where f.follower_id = me.uid and f.following_id = u.id) as i_follow
    from (select auth.uid() as uid) me
    join public.users u on u.id = together_stats.other_user
    where me.uid is not null
      and u.id <> me.uid
      and not lore_private.block_between(me.uid, u.id)
  ),
  -- Every night of the caller's own.
  my_nights as (
    select n.id, n.tagged_from_night_id, n.date, n.created_at
    from public.nights n
    join pair p on n.user_id = p.me
  ),
  -- The nights of other_user the caller could read: not private, the account is
  -- public or followed, and the caller follows them or is tagged on the night.
  their_nights as (
    select n.id, n.tagged_from_night_id, n.date, n.created_at
    from public.nights n
    join pair p on n.user_id = p.them
    where p.can_view
      and n.visibility = 'public'
      and (p.i_follow
           or exists (select 1 from public.night_tags t
                      where t.night_id = n.id and t.tagged_user_id = p.me))
  ),
  -- One key per night out: a Rank it too copy shares its original's key.
  together_keys as (
    -- (a) the caller's nights that tag other_user
    select coalesce(n.tagged_from_night_id, n.id) as k
    from my_nights n
    cross join pair p
    where exists (select 1 from public.night_tags t
                  where t.night_id = n.id and t.tagged_user_id = p.them)
    union
    -- (b) other_user's (readable) nights that tag the caller
    select coalesce(n.tagged_from_night_id, n.id)
    from their_nights n
    cross join pair p
    where exists (select 1 from public.night_tags t
                  where t.night_id = n.id and t.tagged_user_id = p.me)
    union
    -- (c) the caller's copies of other_user's (readable) nights
    select n.tagged_from_night_id
    from my_nights n
    join their_nights o on o.id = n.tagged_from_night_id
    union
    -- (c) other_user's (readable) copies of the caller's nights
    select n.tagged_from_night_id
    from their_nights n
    join my_nights m on m.id = n.tagged_from_night_id
  ),
  -- Rated stops on those nights, keyed like LoreCore's placeKey.
  rated as (
    select 'me'::text as who, s.id, s.name, s.bucket, s.latitude, s.longitude, n.date, n.created_at
    from public.stops s
    join my_nights n on n.id = s.night_id
    where s.bucket is not null
    union all
    select 'them'::text, s.id, s.name, s.bucket, s.latitude, s.longitude, n.date, n.created_at
    from public.stops s
    join their_nights n on n.id = s.night_id
    where s.bucket is not null
  ),
  keyed as (
    select r.who, r.id, r.bucket, r.date, r.created_at,
           btrim(r.name) as display_name,
           btrim(regexp_replace(
             regexp_replace(normalize(lower(r.name), NFD), '[̀-ͯ]', '', 'g'),
             '\s+', ' ', 'g')) as name_key,
           (sign(r.latitude) * floor(abs(r.latitude) * 10000 + 0.5))::bigint as lat_key,
           (sign(r.longitude) * floor(abs(r.longitude) * 10000 + 0.5))::bigint as lng_key
    from rated r
    where r.name is not null
      and r.latitude between -90 and 90
      and r.longitude between -180 and 180
  ),
  -- Each person's band for a place: the bucket on their most recent stop there.
  latest as (
    select distinct on (k.who, k.name_key, k.lat_key, k.lng_key)
           k.who, k.name_key, k.lat_key, k.lng_key, k.bucket, k.display_name, k.date, k.created_at
    from keyed k
    where k.name_key <> ''
    order by k.who, k.name_key, k.lat_key, k.lng_key,
             k.date desc nulls last, k.created_at desc nulls last, k.id
  ),
  matched as (
    select m.display_name, m.date, m.created_at,
           m.bucket as my_band, t.bucket as their_band
    from latest m
    join latest t
      on t.who = 'them'
     and t.name_key = m.name_key
     and t.lat_key = m.lat_key
     and t.lng_key = m.lng_key
    where m.who = 'me'
  ),
  -- Both loved it. One entry per name (two branches of one chain are one name),
  -- the caller's most recent visit first.
  loved as (
    select x.display_name, x.date, x.created_at
    from (
      select distinct on (lower(m.display_name)) m.display_name, m.date, m.created_at
      from matched m
      where m.my_band = 'loved' and m.their_band = 'loved'
      order by lower(m.display_name), m.date desc nulls last, m.created_at desc nulls last
    ) x
    order by x.date desc nulls last, x.created_at desc nulls last, lower(x.display_name)
    limit 3
  )
  select
    (select count(*)::integer from together_keys tk where tk.k is not null),
    (select count(*)::integer from matched),
    (select count(*)::integer from matched m where m.my_band = m.their_band),
    coalesce((select array_agg(l.display_name order by l.date desc nulls last,
                                                     l.created_at desc nulls last,
                                                     lower(l.display_name))
              from loved l),
             '{}'::text[]);
$$;

revoke all on function public.together_stats(uuid) from public, anon;
grant execute on function public.together_stats(uuid) to authenticated;


-- 2. Self-test (writes nothing; a failure undoes the whole file) ----------------------
do $$
declare
  v_fn oid := to_regprocedure('public.together_stats(uuid)')::oid;
  v_row record;
  v_n int;
begin
  if v_fn is null then
    raise exception 'Self-test: public.together_stats(uuid) is missing';
  end if;
  if not (select p.prosecdef from pg_proc p where p.oid = v_fn) then
    raise exception 'Self-test: together_stats should be SECURITY DEFINER';
  end if;
  if (select p.provolatile from pg_proc p where p.oid = v_fn) <> 's' then
    raise exception 'Self-test: together_stats should be STABLE';
  end if;
  if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                 where p.oid = v_fn and c.setting in ('search_path=""', 'search_path=')) then
    raise exception 'Self-test: together_stats search_path should be empty ('''')';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE')
     or not has_function_privilege('authenticated', v_fn, 'EXECUTE') then
    raise exception 'Self-test: together_stats grants are wrong (authenticated, never anon)';
  end if;
  if (select p.proacl is null from pg_proc p where p.oid = v_fn)
     or exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
                where p.oid = v_fn and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
    raise exception 'Self-test: PUBLIC can execute together_stats';
  end if;
  if (select p.proargnames from pg_proc p where p.oid = v_fn)
     <> array['other_user', 'nights_together', 'matched_spots', 'same_band_spots', 'loved_together'] then
    raise exception 'Self-test: together_stats columns should be nights_together, matched_spots, same_band_spots, loved_together';
  end if;
  -- No signed-in user here (no request.jwt.claims): one row, all zeros.
  select count(*) into v_n from public.together_stats(gen_random_uuid());
  if v_n <> 1 then
    raise exception 'Self-test: together_stats should return exactly one row, got %', v_n;
  end if;
  select * into v_row from public.together_stats(gen_random_uuid());
  if v_row.nights_together <> 0 or v_row.matched_spots <> 0 or v_row.same_band_spots <> 0
     or cardinality(v_row.loved_together) <> 0 then
    raise exception 'Self-test: together_stats returned data without a signed-in user';
  end if;
end $$;

-- PostgREST picks up the new function on its next schema reload; ask for one now.
notify pgrst, 'reload schema';

commit;
