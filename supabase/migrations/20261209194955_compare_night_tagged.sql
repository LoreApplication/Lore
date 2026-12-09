-- compare_night: also return tagged friends who haven't ranked the night yet.
--
-- NOT APPLIED. Ben applies migrations; nothing in the app or CI runs this file.
-- Safe to re-run: create or replace only, same signature, same return columns.
--
-- What changes (Ben's decision, #database, Dec 9)
--   * Every person tagged on the night (night_tags, whole-night or stop tag) who has no
--     ranked copy yet (no night of theirs with tagged_from_night_id = this night) now
--     comes back too, with night_id, bucket and rank_index null and is_owner false.
--     A null night_id is how the app tells "hasn't ranked yet" from a ranked row.
--   * The caller never comes back as a not-yet-ranked row, and neither does the owner.
--   * Nobody comes back twice: a friend who is tagged and has a copy appears once, as
--     ranked. The ranked branch now checks the tag with EXISTS instead of a JOIN, so a
--     friend tagged on the night and on a stop (two night_tags rows) no longer doubles
--     their ranked row.
--   * Order: the owner first, then ranked friends by name, then not-yet-ranked friends
--     by name (display name, else username, case-insensitive; then user id). The old
--     function had no ORDER BY, so its order was whatever the plan produced; the app
--     shows friends in the order returned, so ranked friends are sorted too.
--
-- What doesn't change
--   * Signature compare_night(p_night_id uuid), the eight return columns and their types
--     (no DROP needed), SECURITY DEFINER, search_path, STABLE, grants.
--   * The access check (`allowed`): only the owner or someone tagged on the night gets
--     rows; anon and everyone else get none. Copied unchanged, except that a tag hidden
--     by a block no longer counts (see "Tags hidden by a block" below).
--   * The block filter: anyone the caller blocked or who blocked the caller is dropped,
--     now including not-yet-ranked rows. Copied unchanged.
--
-- Tags hidden by a block (pass 3 review)
--   A tag stays in night_tags after the tagger and the tagged person block each other;
--   RLS (blocks_hide_night_tags, restrictive) hides it from everyone. This function is
--   SECURITY DEFINER, so it skips RLS and must apply the same rule itself: a tag with
--   lore_private.block_between(tagged_user_id, tagged_by) doesn't count for access, for
--   a ranked copy, or as a not-yet-ranked row. Without it, another tagged friend saw a
--   person the owner had blocked listed as "hasn't ranked yet", and someone who blocked
--   the owner could still open the night's list. Test: supabase/tests/compare_night_tagged.sql.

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
            and not lore_private.block_between(t.tagged_user_id, t.tagged_by)
        )
      )
  ),
  ranked as (
    -- the original night (the owner's ranking)
    select n.user_id, n.id as night_id, n.bucket, n.rank_index, true as is_owner
    from public.nights n join base on base.id = n.id
    union all
    -- each tagged person's own night linked to it (EXISTS: one row per copy, however
    -- many tags that person has on the night)
    select n.user_id, n.id, n.bucket, n.rank_index, false
    from public.nights n join base on n.tagged_from_night_id = base.id
    where exists (
      select 1 from public.night_tags t
      where t.night_id = base.id and t.tagged_user_id = n.user_id
        and not lore_private.block_between(t.tagged_user_id, t.tagged_by)
    )
  ),
  not_ranked as (
    -- tagged on the night, no linked copy yet; never the caller or the owner
    select distinct t.tagged_user_id as user_id
    from public.night_tags t
    join base on t.night_id = base.id
    cross join caller
    where t.tagged_user_id <> caller.uid
      and t.tagged_user_id <> base.user_id
      and not lore_private.block_between(t.tagged_user_id, t.tagged_by)
      and not exists (
        select 1 from public.nights n
        where n.tagged_from_night_id = base.id and n.user_id = t.tagged_user_id
      )
  ),
  mine as (
    select r.user_id, r.night_id, r.bucket, r.rank_index, r.is_owner, 0 as grp
    from ranked r
    union all
    select p.user_id, null::uuid, null::text, null::integer, false, 1 as grp
    from not_ranked p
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
    )
  order by m.grp, m.is_owner desc,
           lower(coalesce(nullif(u.display_name, ''), u.username)), u.id;
$$;

revoke all on function public.compare_night(uuid) from public, anon;
grant execute on function public.compare_night(uuid) to authenticated;

-- Checks Ben can run after applying (read-only):
--   select * from public.compare_night('<night id>');
--     -- as owner: owner row first, then linked tagged nights, then tagged friends
--     -- who haven't ranked (night_id, bucket, rank_index all null, is_owner false)
--   -- as an untagged user: 0 rows. As anon: permission denied.
--   -- no user_id appears twice:
--   select user_id, count(*) from public.compare_night('<night id>') group by 1 having count(*) > 1;  -- 0 rows
--
-- Test 1: a blocked tagged friend must not appear (ranked or not).
--   Pick a night the caller can see with a tagged friend the caller has blocked, or
--   who blocked the caller:
--     select t.night_id, t.tagged_user_id
--     from public.night_tags t join public.blocks b
--       on (b.blocker_id = '<caller id>' and b.blocked_id = t.tagged_user_id)
--       or (b.blocked_id = '<caller id>' and b.blocker_id = t.tagged_user_id)
--     limit 5;
--   Then, as the caller:
--     select * from public.compare_night('<night id>') where user_id = '<blocked id>';   -- 0 rows
--
-- Test 2: a tagged friend who hasn't ranked yet appears with empty fields.
--   Find one:
--     select t.night_id, t.tagged_user_id
--     from public.night_tags t join public.nights o on o.id = t.night_id
--     where t.tagged_user_id <> o.user_id
--       and not exists (select 1 from public.nights n
--                       where n.tagged_from_night_id = t.night_id and n.user_id = t.tagged_user_id)
--     limit 5;
--   Then, as the night's owner:
--     select night_id, bucket, rank_index, is_owner
--     from public.compare_night('<night id>') where user_id = '<tagged id>';
--     -- exactly 1 row: null, null, null, false (unless a block is in place: then 0 rows)
--
-- Both tests as one self-contained script with throwaway users (LOCAL STACK OR BRANCH DB
-- ONLY, never live: it inserts rows, then rolls everything back). Every select below must
-- return 0 rows; any row means a failure. Uuids are fixed so the script is repeatable.
--   begin;
--   insert into auth.users (id, email) values
--     ('00000000-0000-4000-a000-00000000000a', 'owner@test.local'),
--     ('00000000-0000-4000-a000-00000000000b', 'ranked@test.local'),
--     ('00000000-0000-4000-a000-00000000000c', 'pending@test.local'),
--     ('00000000-0000-4000-a000-00000000000d', 'blocked@test.local');
--   insert into public.users (id, username, display_name) values
--     ('00000000-0000-4000-a000-00000000000a', 'test_owner', 'Owner'),
--     ('00000000-0000-4000-a000-00000000000b', 'test_ranked', 'Ranked'),
--     ('00000000-0000-4000-a000-00000000000c', 'test_pending', 'Pending'),
--     ('00000000-0000-4000-a000-00000000000d', 'test_blocked', 'Blocked')
--     on conflict (id) do nothing;   -- in case a trigger on auth.users already made them
--   insert into public.nights (id, user_id, title, person, date, bucket, rank_index, tagged_from_night_id) values
--     ('00000000-0000-4000-b000-000000000001', '00000000-0000-4000-a000-00000000000a', 'Test night', '', now(), 'loved', 0, null),
--     ('00000000-0000-4000-b000-000000000002', '00000000-0000-4000-a000-00000000000b', 'Test night', '', now(), 'fine', 2, '00000000-0000-4000-b000-000000000001');
--   insert into public.night_tags (night_id, tagged_user_id, tagged_by) values
--     ('00000000-0000-4000-b000-000000000001', '00000000-0000-4000-a000-00000000000b', '00000000-0000-4000-a000-00000000000a'),
--     ('00000000-0000-4000-b000-000000000001', '00000000-0000-4000-a000-00000000000c', '00000000-0000-4000-a000-00000000000a'),
--     ('00000000-0000-4000-b000-000000000001', '00000000-0000-4000-a000-00000000000d', '00000000-0000-4000-a000-00000000000a');
--   insert into public.blocks (blocker_id, blocked_id) values
--     ('00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-a000-00000000000d');
--   select set_config('role', 'authenticated', true),
--          set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-00000000000a","role":"authenticated"}', true);
--   create temp table got on commit drop as
--     select row_number() over () as pos, * from public.compare_night('00000000-0000-4000-b000-000000000001');
--   -- Test 1: the blocked tagged friend is not returned.
--   select 'FAIL blocked friend returned' from got where user_id = '00000000-0000-4000-a000-00000000000d';
--   -- Test 2: the not-yet-ranked friend is returned once, last, with empty fields.
--   select 'FAIL pending friend' from (select count(*) c from got
--     where user_id = '00000000-0000-4000-a000-00000000000c'
--       and night_id is null and bucket is null and rank_index is null and not is_owner and pos = 3) x
--     where c <> 1;
--   -- Ranked rows unchanged: owner first, then the ranked friend; 3 rows in all.
--   select 'FAIL ranked rows' where (select count(*) from got) <> 3
--     or not exists (select 1 from got where pos = 1 and is_owner and bucket = 'loved')
--     or not exists (select 1 from got where pos = 2 and user_id = '00000000-0000-4000-a000-00000000000b'
--                    and night_id = '00000000-0000-4000-b000-000000000002' and rank_index = 2);
--   rollback;
