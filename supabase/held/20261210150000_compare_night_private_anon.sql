-- 20261210150000_compare_night_private_anon.sql
--
-- compare_night: a tagged friend whose own copy of the night is private now
-- comes back as one anonymous row ("Someone else who was there") instead of
-- not at all. Product decision, Noah, Dec 10.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as
-- postgres, after his OK. Nothing in the app or CI runs this file.
--
-- Apply order: #132 (20261209214700_private_nights.sql), then #129
-- (20261209230000_compare_night_tagged.sql), then this file. Apply it only
-- once an app build that reads the new rows is out: a build without it fails
-- to read the whole comparison when an anonymous row (null user_id) comes
-- back. This file refuses to run unless #132's nights.visibility exists. It is
-- one transaction: if the guard or anything else fails, nothing changes. Safe
-- to re-run.
--
-- What changes from 20261209230000 (everything else is the same body)
--   * One more return column, status: 'owner', 'ranked', 'not_ranked' or
--     'private'. Adding a column changes the return type, so the function is
--     dropped and created again (same name, same uuid argument, same grants),
--     inside the transaction.
--   * A tagged friend whose newest linked copy is private (and isn't the
--     caller's) gets one row with status 'private' and every other column
--     null or false: no user_id, username, display_name, avatar_url,
--     night_id, bucket or rank_index, and is_owner false. Before, that friend
--     was left out. These rows come last, after the not-yet-ranked group.
--   * Every guard still applies to that friend first, by their real id, before
--     the id is dropped: the tag must not be hidden by a block, the caller and
--     the friend must not have blocked each other, and a private account the
--     caller doesn't follow is still left out entirely (not even anonymous).
--     A friend the caller can't see at all stays invisible, as before.
--   * Anonymous rows are sorted among themselves without their names, so the
--     order says nothing about who they are.
--
-- Re-running other files after this one
--   * #132 (20261209214700) again: its section 5 sees 'not_ranked' and
--     'visibility' in this body and keeps it ("combined version ...; kept."),
--     and checklist item 9 says "ok (combined version ...)". Keep both words in
--     this function's body for that check.
--   * #129 (20261209230000) again: its create or replace can't change the
--     return type back, so it stops with an error and its transaction undoes
--     everything. Nothing changes; run this file again if you meant to.
--
-- Who comes back, in this order (status in brackets)
--   1. The owner's row ('owner').
--   2. Ranked friends, by name ('ranked'): the newest linked copy per person,
--      public, or the caller's own.
--   3. Not yet ranked, by name ('not_ranked'): tagged, no linked copy.
--   4. Someone else who was there ('private'): newest linked copy is private
--      and not the caller's. No identity, no night, no score, no rank.
--   "By name" is display name, else username, case-insensitive, then user id.
--   Nobody gets any row unless they are signed in and are the owner or have a
--   tag on the night that isn't hidden by a block; a private night gives rows
--   to its owner only. See 20261209230000 for the full rules.
--   Privacy audit (Dec 17, also in 20261217230000_privacy_audit_fixes.sql): a
--   tagged person who doesn't follow a private-account owner gets no rows at all
--   (before, they got every row but the owner's).
--
-- Tests: supabase/tests/compare_night_tagged.sql, pgTAP. Run it with
-- pg_prove or psql on a local stack or a branch DB, never live.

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
    raise exception 'public.nights.visibility does not exist. Apply #132 first (20261209214700_private_nights.sql), then 20261209230000_compare_night_tagged.sql, then this file. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing. Apply 20261208091000_report_block.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('public.friend_profiles_can_view(uuid)') is null then
    raise exception 'public.friend_profiles_can_view is missing. Apply 20261208120000_friend_profiles.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. compare_night ----------------------------------------------------------------
-- The return type gains a column, which create or replace can't do.
drop function if exists public.compare_night(uuid);

create function public.compare_night(p_night_id uuid)
returns table (
  user_id uuid,
  username text,
  display_name text,
  avatar_url text,
  night_id uuid,
  bucket text,
  rank_index integer,
  is_owner boolean,
  status text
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
        or (
          exists (
            select 1 from public.night_tags t
            where t.night_id = base.id and t.tagged_user_id = caller.uid
              and not lore_private.block_between(t.tagged_user_id, t.tagged_by)
          )
          -- Privacy audit (Dec 17, 20261217230000_privacy_audit_fixes.sql): a private
          -- account's night is unreadable to a non-follower (private_accounts_hide_nights),
          -- tagged or not, so they get no rows at all.
          and public.friend_profiles_can_view(base.user_id)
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
    select n.user_id, n.id as night_id, n.bucket, n.rank_index, true as is_owner, 'owner'::text as status
    from public.nights n join base on base.id = n.id
    union all
    -- that copy, unless it is private and not the caller's (#132)
    select n.user_id, n.id, n.bucket, n.rank_index, false, 'ranked'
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
  -- The newest copy is private and isn't the caller's: shown, but only as
  -- "someone else who was there". The real id stays inside this function, for
  -- the block and private-account checks below, and is never returned.
  private_copy as (
    select n.user_id
    from newest_copy n
    cross join caller
    where n.visibility <> 'public' and n.user_id <> caller.uid
  ),
  mine as (
    select r.user_id, r.night_id, r.bucket, r.rank_index, r.is_owner, r.status, 0 as grp
    from ranked r
    union all
    select p.user_id, null::uuid, null::text, null::integer, false, 'not_ranked', 1 as grp
    from not_ranked p
    union all
    select x.user_id, null::uuid, null::text, null::integer, false, 'private', 2 as grp
    from private_copy x
  ),
  visible as (
    select m.*, u.username, u.display_name, u.avatar_url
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
  )
  -- Anonymous ('private') rows: every identifying or score column is null.
  select case when v.grp = 2 then null else v.user_id end,
         case when v.grp = 2 then null else v.username end,
         case when v.grp = 2 then null else v.display_name end,
         case when v.grp = 2 then null else v.avatar_url end,
         v.night_id, v.bucket, v.rank_index, v.is_owner, v.status
  from visible v
  order by v.grp, v.is_owner desc,
           -- no names for anonymous rows, so their order doesn't hint at who they are
           case when v.grp = 2 then null
                else lower(coalesce(nullif(v.display_name, ''), v.username)) end,
           v.user_id;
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
  -- #132's section 5 keeps a compare_night whose body has both words.
  if not exists (select 1 from pg_proc p
                 where p.oid = v_fn and p.prosrc ~ 'not_ranked' and p.prosrc ~ 'visibility') then
    raise exception 'Self-test: the body must mention not_ranked and visibility, or a re-run of #132 would replace it';
  end if;
  if not exists (select 1 from pg_proc p
                 where p.oid = v_fn and 'status' = any (p.proargnames)) then
    raise exception 'Self-test: compare_night has no status column';
  end if;
  if exists (select 1 from public.compare_night(gen_random_uuid())) then
    raise exception 'Self-test: compare_night returned rows for a night that does not exist';
  end if;
end $$;

-- PostgREST picks up the new column on its next schema reload; ask for one now.
notify pgrst, 'reload schema';

commit;
