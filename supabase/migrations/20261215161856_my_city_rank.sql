-- 20261214200000_my_city_rank.sql
--
-- my_city_rank(): Profile's "Top x% in NYC" row (Ben's pick, Dec 14, on #241). Read-only: it adds
-- one algo_params row and one function, and changes no other table, row, policy or grant.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as postgres, after his
-- OK. Nothing in the app or CI runs this file. Until it is applied, SupabaseAPI.fetchMyCityRank
-- gets an error, returns nil, and Profile shows no rank row.
--
-- One transaction: if the guard or the create fails, nothing changes. Safe to re-run (create or
-- replace, same signature, same grants; the algo_params row is insert ... on conflict do nothing).
--
-- Tests: supabase/tests/my_city_rank.sql, pgTAP. Run it on a local stack or a branch DB, never live.
--
-- What it returns: for the signed-in caller (auth.uid()), at most one row:
--   bucket  integer  1, 5, 10, 25 or 50: "Top <bucket>% in NYC" by nights logged.
-- No row when: nobody is signed in; the caller has no NYC night; fewer people than
-- algo_params.city_rank_min_users (20) are counted; or the caller is outside the top half. There
-- is never a "bottom" answer, and no raw percentile, count or position leaves the database.
--
-- How it counts (there is no users.city column):
--   * An NYC night is a public night (visibility = 'public') with at least one stop inside the
--     NYC bounding box: latitude 40.4774 to 40.9176, longitude -74.2591 to -73.7004 (the five
--     boroughs). The score is how many such nights a person has.
--   * People counted: everyone with at least one NYC night whose account is public, minus anyone
--     the caller blocked or who blocked the caller (lore_private.block_between), as the rest of
--     the app hides them. The caller is always counted with their own public NYC nights, even
--     with a private account (a private account is hidden from others, not from itself).
--   * top percent = 100 * (people with at least as many NYC nights as the caller, the caller
--     included) / people counted. The bucket is the smallest of 1, 5, 10, 25, 50 at or above it.
--     Ties rank at the worse place (Ben's review, Dec 14), so 20 people with 1 night each are all
--     at 100% and none sees a rank.
--
-- SECURITY DEFINER with search_path = '' (every name is schema-qualified), STABLE. It has to count
-- other people's nights, which RLS hides from the caller; it returns only the caller's bucket.
-- EXECUTE for authenticated only; revoked from public and anon.

begin;

-- 0. Guard ------------------------------------------------------------------------
do $$
declare
  t text;
begin
  foreach t in array array['users', 'nights', 'stops', 'blocks', 'algo_params'] loop
    if to_regclass('public.' || t) is null then
      raise exception 'public.% is missing. Apply the earlier migrations first (#201 for algo_params). Nothing was changed.', t;
    end if;
  end loop;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing (20261208091000_report_block.sql). Nothing was changed.';
  end if;
end $$;


-- 1. The floor ----------------------------------------------------------------------
insert into public.algo_params (key, value, later_value, note) values
  ('city_rank_min_users', 20, 20,
   'my_city_rank: no rank until at least this many people (the caller included) have a public NYC night')
on conflict (key) do nothing;


-- 2. The function -------------------------------------------------------------------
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
    select min(v) as bucket from unnest(array[1, 5, 10, 25, 50]) as v where r.top_percent <= v
  ) b
  where b.bucket is not null;
$$;

comment on function public.my_city_rank() is
  'Profile''s "Top x% in NYC": the caller''s bucket (1, 5, 10, 25, 50) by public NYC nights, or no row. See 20261214200000_my_city_rank.sql.';

revoke all on function public.my_city_rank() from public, anon;
grant execute on function public.my_city_rank() to authenticated, service_role;

notify pgrst, 'reload schema';

commit;
