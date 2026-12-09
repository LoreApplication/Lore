-- DRAFT: compare-with-friends read path. NOT APPLIED. Ben owns migrations.
-- Kept in supabase/drafts/ (not supabase/migrations/) so no tool picks it up.
-- When Ben approves, it moves to supabase/migrations/ with a timestamped name.
-- See docs/compare-with-friends-plan.md for the open question this depends on.
--
-- Goal: two people tagged on the same night can see how each of them ranked it.
-- Read-only for callers. No existing policy, grant or table is changed except one
-- new nullable column and one index.

-- 1. Link a person's own logged night to the night they were tagged on.
alter table public.nights
  add column if not exists tagged_from_night_id uuid null
  references public.nights (id) on delete set null;
create index if not exists nights_tagged_from_night_id_idx
  on public.nights (tagged_from_night_id) where tagged_from_night_id is not null;

-- 2. One function is the whole read path. SECURITY DEFINER so it can read each
--    participant's night row, but it only answers for a caller who is the owner or
--    is tagged on the night, and it drops anyone either side has blocked.
create or replace function public.compare_night(p_night_id uuid)
returns table (
  user_id uuid,
  username text,
  display_name text,
  avatar_url text,
  night_id uuid,
  bucket text,
  rank_index integer,
  is_owner boolean
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  with caller as (select auth.uid() as uid),
  base as (select n.id, n.user_id from public.nights n where n.id = p_night_id),
  allowed as (
    select 1
    from base, caller
    where caller.uid is not null
      and (
        base.user_id = caller.uid
        or exists (
          select 1 from public.night_tags t
          where t.night_id = base.id and t.tagged_user_id = caller.uid
        )
      )
  ),
  mine as (
    -- the original night (the owner's ranking)
    select n.user_id, n.id as night_id, n.bucket, n.rank_index, true as is_owner
    from public.nights n join base on base.id = n.id
    union all
    -- each tagged person's own night linked to it
    select n.user_id, n.id, n.bucket, n.rank_index, false
    from public.nights n join base on n.tagged_from_night_id = base.id
    join public.night_tags t on t.night_id = base.id and t.tagged_user_id = n.user_id
  )
  select u.id, u.username, u.display_name, u.avatar_url,
         m.night_id, m.bucket, m.rank_index, m.is_owner
  from mine m
  join public.users u on u.id = m.user_id
  where exists (select 1 from allowed)
    and not exists (
      select 1 from public.blocks b, caller
      where (b.blocker_id = caller.uid and b.blocked_id = m.user_id)
         or (b.blocked_id = caller.uid and b.blocker_id = m.user_id)
    );
$$;

revoke all on function public.compare_night(uuid) from public, anon;
grant execute on function public.compare_night(uuid) to authenticated;

-- Checks Ben can run after applying (read-only):
--   select * from public.compare_night('<night id>');   -- as owner: owner + linked tagged nights
--   as an untagged user: 0 rows. As anon: permission denied.
