-- 20261209230000_compare_night_tagged.sql
--
-- compare_night: also return tagged friends who haven't ranked the night yet,
-- combined with #132's private-night rules.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as
-- postgres, after his OK. Nothing in the app or CI runs this file.
--
-- Apply order: #132 (20261209214700_private_nights.sql) FIRST, then this file,
-- and only after #109 (optional nightId in SBCompareRow) has merged. This file
-- refuses to run until public.nights.visibility exists. It is one transaction:
-- if the guard or anything else fails, nothing changes. Safe to re-run: create
-- or replace, same signature, same eight return columns, same grants.
--
-- It replaces #132's section 5 version of compare_night with one function that
-- has both PRs' rules. If 20261209214700 is run again AFTER this file, its
-- section 5 sees this combined version (it has both 'not_ranked' and
-- 'visibility') and keeps it, and its checklist item 9 says "ok (combined
-- version ...)". Keep both words in this function's body for that check.
--
-- Who comes back, in this order
--   1. The owner's row (is_owner true).
--   2. Ranked friends, by name: everyone with a linked copy (a night with
--      tagged_from_night_id = this night) and a tag on the night. One row per
--      person: if someone has two copies, the newest (created_at, then id) is
--      the one used.
--   3. Not yet ranked, by name: everyone tagged on the night (whole-night or
--      stop tag) with no linked copy. night_id, bucket and rank_index are null,
--      is_owner is false. This includes the caller, when they are tagged and
--      haven't ranked: the app shows "You haven't ranked yet." and Rank it too.
--   "By name" is display name, else username, case-insensitive, then user id.
--
-- Who never comes back, and who gets nothing
--   * No rows at all unless the caller is signed in AND is the owner or has a
--     tag on the night that isn't hidden by a block (below).
--   * Private nights (#132): a night that isn't 'public' gives no rows to
--     anyone but its owner. A friend's copy that isn't 'public' is left out for
--     everyone but that friend. A friend whose only (newest) copy is private
--     appears in neither list: their copy is hidden from ranked, and having a
--     copy keeps them out of not-yet-ranked. That is the safe default.
--   * Tags hidden by a block: a tag stays in night_tags after the tagger and
--     the tagged person block each other, and RLS (blocks_hide_night_tags)
--     hides it from everyone. This function is SECURITY DEFINER, so it applies
--     the same rule itself: such a tag doesn't count for access, for a ranked
--     copy, or as a not-yet-ranked row. The tagger is always the owner (the
--     night_tags write policies require tagged_by = auth.uid() on your own night).
--   * Blocks with the caller: anyone the caller blocked, or who blocked the
--     caller, is dropped from every group.
--   * Private accounts (friend_profiles, 20261208120000): every row, the
--     owner's included, must be the caller's own or pass
--     public.friend_profiles_can_view(user_id). That is exactly the rule RLS
--     uses for nights (private_accounts_hide_nights: user_id = auth.uid() or
--     friend_profiles_can_view(user_id)). So a private account the caller
--     doesn't follow is not listed, ranked or not. That includes the night's
--     owner: if the owner's account is private, a tagged friend who doesn't
--     follow them gets no owner row (no bucket or rank), only the other rows.
--     The owner looking at their own night, and the caller's own row, always
--     pass. (Tightening: the earlier versions listed all of these.)
--
-- Tests: supabase/tests/compare_night_tagged.sql, pgTAP. Run it with
-- `supabase test db` or pg_prove on a local stack or a branch DB, never live.

begin;

-- 0. Guard ------------------------------------------------------------------------
do $$
begin
  if to_regclass('public.nights') is null
     or not exists (select 1 from pg_attribute a
                    where a.attrelid = 'public.nights'::regclass
                      and a.attname = 'visibility'
                      and a.attnum > 0
                      and not a.attisdropped) then
    raise exception 'public.nights.visibility does not exist. Apply #132 first (20261209214700_private_nights.sql), then this file. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing. Apply 20261208091000_report_block.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('public.friend_profiles_can_view(uuid)') is null then
    raise exception 'public.friend_profiles_can_view is missing. Apply 20261208120000_friend_profiles.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. compare_night ----------------------------------------------------------------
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
set search_path = pg_catalog, public, pg_temp
as $$
  with caller as (select auth.uid() as uid),
  -- The night being compared: public, or the caller's own (#132).
  base as (
    select n.id, n.user_id
    from public.nights n
    cross join caller
    where n.id = p_night_id
      and (n.visibility = 'public' or n.user_id = caller.uid)
  ),
  -- The owner, or someone with a tag that isn't hidden by a block.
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
  -- Each tagged person's newest copy linked to this night (one per person).
  -- EXISTS, not a JOIN: one row however many tags that person has.
  newest_copy as (
    select distinct on (n.user_id) n.user_id, n.id, n.bucket, n.rank_index, n.visibility
    from public.nights n
    join base on n.tagged_from_night_id = base.id
    where n.user_id <> base.user_id
      and exists (
        select 1 from public.night_tags t
        where t.night_id = base.id and t.tagged_user_id = n.user_id
          and not lore_private.block_between(t.tagged_user_id, t.tagged_by)
      )
    order by n.user_id, n.created_at desc nulls last, n.id
  ),
  ranked as (
    -- the original night (the owner's ranking)
    select n.user_id, n.id as night_id, n.bucket, n.rank_index, true as is_owner
    from public.nights n join base on base.id = n.id
    union all
    -- that copy, unless it is private and not the caller's (#132)
    select n.user_id, n.id, n.bucket, n.rank_index, false
    from newest_copy n
    cross join caller
    where n.visibility = 'public' or n.user_id = caller.uid
  ),
  -- Tagged, no linked copy yet (any copy, private or not). Never the owner.
  -- The caller is included: "You haven't ranked yet."
  not_ranked as (
    select distinct t.tagged_user_id as user_id
    from public.night_tags t
    join base on t.night_id = base.id
    where t.tagged_user_id <> base.user_id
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
  cross join caller
  where exists (select 1 from allowed)
    and not exists (
      select 1 from public.blocks b
      where (b.blocker_id = caller.uid and b.blocked_id = m.user_id)
         or (b.blocked_id = caller.uid and b.blocker_id = m.user_id)
    )
    -- private accounts the caller doesn't follow, the owner included: the nights
    -- rule (private_accounts_hide_nights). The caller's own row always passes.
    and (m.user_id = caller.uid or public.friend_profiles_can_view(m.user_id))
  order by m.grp, m.is_owner desc,
           lower(coalesce(nullif(u.display_name, ''), u.username)), u.id;
$$;

revoke all on function public.compare_night(uuid) from public, anon;
grant execute on function public.compare_night(uuid) to authenticated;


-- 2. Self-test (writes nothing; a failure undoes the whole file) ----------------------
do $$
declare
  v_fn oid := to_regprocedure('public.compare_night(uuid)')::oid;
begin
  if not (select p.prosecdef from pg_proc p where p.oid = v_fn) then
    raise exception 'Self-test: compare_night should be SECURITY DEFINER';
  end if;
  if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                 where p.oid = v_fn and c.setting like 'search_path=%') then
    raise exception 'Self-test: compare_night has no pinned search_path';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE')
     or not has_function_privilege('authenticated', v_fn, 'EXECUTE') then
    raise exception 'Self-test: compare_night grants are wrong (authenticated only)';
  end if;
  if exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
             where p.oid = v_fn and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
    raise exception 'Self-test: PUBLIC can execute compare_night';
  end if;
end $$;

commit;
