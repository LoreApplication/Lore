-- 20261220100000_feed_owner_ranks.sql
--
-- The facelift's feed cards (facelift-v2 mockups, #365): a friend's night shows "#1 · 9.6" on its
-- cover when it is one of its owner's top 3 nights, and only the score otherwise. The feed's
-- nights select can't say that on its own: rank_index counts private nights too, so its number
-- could point at a better night the viewer can't see. This function answers it the way the
-- profile shelf answers "#1" (20261217160000_profile_shelf.sql).
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as postgres, after his
-- OK. Until it is applied the app gets no ranks (it treats a missing function as "no rank") and
-- every feed card shows its score only, as it does today.
--
-- Needs 20261217160000_profile_shelf.sql (users.show_top_night) applied first.
--
-- What it does
--   public.feed_owner_ranks(p_night_ids uuid[]) returns (night_id, owner_rank) for each asked-for
--   night that is one of its owner's top 3 by rank_index, when all of these hold:
--     - the caller is signed in and may read the night (lore_private.caller_can_read_night: the
--       same rules as row level security on nights, so private nights, private accounts and
--       blocks all count);
--     - the owner shows their top night (users.show_top_night); a hidden #1 hides the ranks
--       under it too, so nothing hints at it;
--     - the caller may read every night the owner ranked above it. A better night the caller
--       can't see (a private night, say) means no rank at all, never a "#2" with no #1 in sight.
--   owner_rank is 1 + the number of the owner's ranked nights above it, so gaps in rank_index
--   don't skip a number. Nights not ranked, ranked 4th or lower, or not answered for any reason
--   simply have no row. At most 200 ids per call; more gets no rows.
--   SECURITY DEFINER (rank_index on nights the caller can't read must still be counted), STABLE,
--   search_path ''. EXECUTE for authenticated and service_role only.
--
-- One transaction: if the guard or anything after it fails, nothing changes. Safe to re-run.
--
-- Tests: supabase/tests/feed_owner_ranks.sql, pgTAP. Run it on a local stack or a branch DB, never
-- live.

begin;

set local lock_timeout = '5s';

-- 0. Guard ---------------------------------------------------------------------------------
do $$
begin
  if to_regclass('public.nights') is null or to_regclass('public.users') is null then
    raise exception 'public.nights or public.users is missing. Apply the earlier migrations first. Nothing was changed.';
  end if;

  if not exists (select 1 from pg_attribute a
                 where a.attrelid = 'public.nights'::regclass
                   and a.attname = 'rank_index' and a.attnum > 0 and not a.attisdropped) then
    raise exception 'public.nights.rank_index is missing (20261208043000_rank_bucket_and_order.sql). Nothing was changed.';
  end if;

  if not exists (select 1 from pg_attribute a
                 where a.attrelid = 'public.users'::regclass
                   and a.attname = 'show_top_night' and a.attnum > 0 and not a.attisdropped) then
    raise exception 'public.users.show_top_night is missing (20261217160000_profile_shelf.sql). Apply it first. Nothing was changed.';
  end if;

  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing (20261208091000_report_block.sql). Nothing was changed.';
  end if;

  if to_regprocedure('lore_private.caller_can_read_night(uuid)') is null then
    raise exception 'lore_private.caller_can_read_night is missing (20261213235415_engagement_core.sql). Nothing was changed.';
  end if;
end $$;


-- 1. feed_owner_ranks -------------------------------------------------------------------------
create or replace function public.feed_owner_ranks(p_night_ids uuid[])
returns table (night_id uuid, owner_rank integer)
language sql
stable
security definer
set search_path = ''
as $$
  with me as (
    select auth.uid() as uid
  ),
  asked as (
    select n.id, n.user_id, n.rank_index
    from public.nights n
    cross join me
    where me.uid is not null
      and coalesce(cardinality(p_night_ids), 0) between 1 and 200
      and n.id = any (p_night_ids)
      and n.rank_index is not null
      and lore_private.caller_can_read_night(n.id)
  ),
  shown as (
    select a.id, a.user_id, a.rank_index
    from asked a
    join public.users u on u.id = a.user_id
    cross join me
    where u.show_top_night
      and not lore_private.block_between(me.uid, a.user_id)
  ),
  ranked as (
    select s.id,
           1 + (select count(*)::integer
                from public.nights b
                where b.user_id = s.user_id
                  and b.rank_index is not null
                  and b.rank_index < s.rank_index) as owner_rank,
           exists (select 1
                   from public.nights b
                   where b.user_id = s.user_id
                     and b.rank_index is not null
                     and b.rank_index < s.rank_index
                     and not lore_private.caller_can_read_night(b.id)) as above_hidden
    from shown s
  )
  select r.id, r.owner_rank
  from ranked r
  where r.owner_rank <= 3
    and not r.above_hidden;
$$;

comment on function public.feed_owner_ranks(uuid[]) is
  'Facelift feed cards: owner_rank (1 to 3) for asked-for nights the caller may read, when the owner shows '
  'their top night and the caller may read every night ranked above. No row otherwise. '
  'See 20261220100000_feed_owner_ranks.sql.';

revoke all on function public.feed_owner_ranks(uuid[]) from public, anon, authenticated;
grant execute on function public.feed_owner_ranks(uuid[]) to authenticated, service_role;

commit;
