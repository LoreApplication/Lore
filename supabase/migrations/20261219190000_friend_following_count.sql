-- 20261219190000_friend_following_count.sql
--
-- The count beside "Following" on a friend's profile (Ben, Dec 19, #335 finding 178): how many
-- people they follow. The app can't count this itself: row level security on public.follows only
-- shows the follows you made. Creates one read-only function: no table, row, policy, index or
-- existing grant changes.
--
-- NOT APPLIED. Ben applies migrations after his review. Until it is applied the app gets an
-- error for the missing function and shows "Following" with no number, as before.
--
-- public.friend_following_count(p_user uuid) returns integer
--   How many accounts p_user follows, only for someone who follows p_user (the only place the app
--   shows it). Null when: nobody is signed in; p_user is null; the caller doesn't follow p_user
--   (so a private account's number never reaches someone they haven't accepted); or there is a
--   block either way. A number only: never who they follow, and never how many follow them.
--
-- SECURITY DEFINER (other people's follows rows are not readable directly), STABLE,
-- search_path = '' (every name is schema-qualified). EXECUTE for authenticated only.
--
-- One transaction: if the guard or anything after it fails, nothing changes. Safe to re-run.
--
-- Tests: supabase/tests/friend_following_count.sql, pgTAP (CI: .github/workflows/db-tests.yml).

begin;

set local lock_timeout = '5s';

-- 0. Guard ---------------------------------------------------------------------------------
do $$
begin
  if to_regclass('public.follows') is null then
    raise exception 'public.follows is missing. Apply the earlier migrations first. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing (20261208091000_report_block.sql). Nothing was changed.';
  end if;
end $$;


-- 1. friend_following_count -------------------------------------------------------------------
create or replace function public.friend_following_count(p_user uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when exists (select 1 from public.follows mine
                 where mine.follower_id = auth.uid() and mine.following_id = p_user)
         and not lore_private.block_between(auth.uid(), p_user)
    then (select count(distinct f.following_id)::integer
          from public.follows f
          where f.follower_id = p_user and f.following_id <> p_user)
  end;
$$;

comment on function public.friend_following_count(uuid) is
  'How many accounts p_user follows, for someone who follows them; null for anyone else. '
  'See 20261219190000_friend_following_count.sql.';

revoke all on function public.friend_following_count(uuid) from public;
revoke all on function public.friend_following_count(uuid) from anon;
grant execute on function public.friend_following_count(uuid) to authenticated;

commit;
