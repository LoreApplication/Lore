-- 20261216053000_my_city_rank_tiers.sql
--
-- my_city_rank(): ten "Top x% in NYC" tiers instead of five (Ben's call, Dec 16): the bucket is
-- now one of 1, 2, 5, 10, 15, 20, 25, 30, 40, 50 (was 1, 5, 10, 25, 50). Still nothing below the
-- top half, and never a "bottom" bucket.
--
-- Only the tier list and the function comment change. The body, the return type, STABLE,
-- SECURITY DEFINER, search_path = '', and the grants (EXECUTE for authenticated and service_role;
-- revoked from public and anon) are the same as in 20261215161856_my_city_rank.sql, which this
-- builds on and does not edit. No table, row, policy or algo_params value changes.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as postgres, after his
-- OK. Apply 20261215161856_my_city_rank.sql first (the guard below refuses otherwise). The app
-- (LoreCore CityRankBucket) already reads all ten tiers; until this is applied the database keeps
-- sending the old five, which the app also reads.
--
-- One transaction: if the guard or the replace fails, nothing changes. Safe to re-run (create or
-- replace, same signature, same grants).
--
-- Tests: supabase/tests/my_city_rank.sql, pgTAP. Run it on a local stack or a branch DB, never live.

begin;

-- 0. Guard ------------------------------------------------------------------------
do $$
declare
  t text;
begin
  foreach t in array array['users', 'nights', 'stops', 'blocks', 'algo_params'] loop
    if to_regclass('public.' || t) is null then
      raise exception 'public.% is missing. Apply the earlier migrations first. Nothing was changed.', t;
    end if;
  end loop;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing (20261208091000_report_block.sql). Nothing was changed.';
  end if;
  if to_regprocedure('public.my_city_rank()') is null then
    raise exception 'public.my_city_rank is missing. Apply 20261215161856_my_city_rank.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. The function (only the tier array differs from 20261215161856) ------------------
create or replace function public.my_city_rank()
returns table (bucket integer)
language sql
stable
security definer
set search_path = ''
as $$
  with me as (
    select auth.uid() as uid
  ),
  nyc_nights as (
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
    cross join me
    where me.uid is not null
      and (c.user_id = me.uid
           or (not coalesce(u.is_private, false)
               and not lore_private.block_between(me.uid, c.user_id)))
  ),
  floor_value as (
    select coalesce((select p.value from public.algo_params p where p.key = 'city_rank_min_users'), 20) as min_users
  ),
  mine as (
    select c.nights from counted c join me on c.user_id = me.uid
  ),
  ranked as (
    select 100.0 * (select count(*) from counted c where c.nights >= mine.nights)
                 / (select count(*) from counted) as top_percent
    from mine
    where (select count(*) from counted) >= (select min_users from floor_value)
  )
  select b.bucket
  from ranked r
  cross join lateral (
    select min(v) as bucket from unnest(array[1, 2, 5, 10, 15, 20, 25, 30, 40, 50]) as v where r.top_percent <= v
  ) b
  where b.bucket is not null;
$$;

comment on function public.my_city_rank() is
  'Profile''s "Top x% in NYC": the caller''s bucket (1, 2, 5, 10, 15, 20, 25, 30, 40, 50) by public NYC nights, or no row; never below the top half. See 20261215161856_my_city_rank.sql and 20261216053000_my_city_rank_tiers.sql.';

revoke all on function public.my_city_rank() from public, anon;
grant execute on function public.my_city_rank() to authenticated, service_role;

notify pgrst, 'reload schema';

commit;
