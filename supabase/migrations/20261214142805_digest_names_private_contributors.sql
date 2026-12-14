-- 20261214050000_digest_names_private_contributors.sql
--
-- Ben's call on #234's digest question (Slack #database, Dec 13): the shared night digest MAY
-- name a private account's contributor to people on the night who don't follow them ("Yes,
-- that's fine"), as the night page's shared_night_contributions already does. This puts
-- push_targets_for_shared_night_digest back to #227's live body: every contribution from someone
-- still on the night counts and can be named, for everyone on the night who can read it. It
-- removes only #234's per-recipient private-author check ("Dec 14 hardening" in #234 section 4).
-- Unchanged: the recipient must still be able to read the night (shared_night_can_read, the
-- Dec 13 security fix), blocks still hide a contributor (block_between), and nobody is counted
-- for their own contributions.
--
-- Also (Ben's nice-to-have): stops_respect_leave is restated with CREATE OR REPLACE TRIGGER, the
-- same definition as #234 (live as 20261214031345), so re-running never leaves a moment with
-- no trigger. The trigger function is not changed.
--
-- Re-running other files:
--   * Re-running #227 (shared_night_contributions) undoes #234's photo URL check
--     (add_shared_night_photo) and #234's digest change. Its digest body is the same as this
--     file's, but its add_shared_night_photo accepts any https host again. After a #227 re-run,
--     run #234 (overlap_shared_hardening) and then this file again, in that order.
--   * Re-running #234 puts back the stricter digest (private contributors only for their
--     followers). Run this file again after it.
--   * Re-running #204 (overlapping_nights): run #234 and then this file again after it, as #234
--     already says.
--
-- NOT APPLIED. Ben's side applies it by hand, as postgres, after review. Apply it after #234
-- (live as 20261214031345). One transaction; safe to re-run; ends with a self-test.

begin;

set local lock_timeout = '5s';

-- 0. Guard: #227 and #234 are applied -----------------------------------------------------------
do $$
begin
  if to_regprocedure('public.push_targets_for_shared_night_digest(timestamptz, timestamptz)') is null
     or to_regprocedure('lore_private.shared_night_role(uuid, uuid)') is null
     or to_regprocedure('lore_private.shared_night_can_read(uuid, uuid)') is null
     or to_regprocedure('lore_private.shared_night_name(uuid)') is null then
    raise exception 'Apply #227 (shared_night_contributions) first. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.stops_respect_leave()') is null
     or to_regclass('lore_private.left_shared_nights') is null then
    raise exception 'Apply #234 (overlap_shared_hardening) first. Nothing was changed.';
  end if;
end $$;


-- 1. Digest: name and count every contributor still on the night ----------------------------------
-- #227's live body (head 1fe5d79), which #234 replaced. Ben, Dec 13: a private contributor may be
-- named to people on the night who don't follow them.
create or replace function public.push_targets_for_shared_night_digest(p_since timestamptz,
                                                                      p_until timestamptz)
returns table (user_id uuid, token text, environment text, actor text, night_id uuid,
               night_title text, photos integer, lines integer, stops integer, others integer,
               more_nights integer)
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  with added as (
    select p.night_id, p.user_id as author, p.created_at, 'photo'::text as kind
    from public.night_photos p
    join public.nights n on n.id = p.night_id
    where p.created_at >= p_since and p.created_at < p_until and p.user_id <> n.user_id
    union all
    select l.night_id, l.user_id, l.updated_at, 'line' from public.night_lines l
    where l.updated_at >= p_since and l.updated_at < p_until
    union all
    select s.night_id, s.user_id, s.created_at, 'stop' from public.night_stop_additions s
    where s.created_at >= p_since and s.created_at < p_until
  ),
  -- Only from people still on the night.
  valid as (
    select a.* from added a
    where lore_private.shared_night_role(a.night_id, a.author) is not null
  ),
  recipients as (
    select distinct v.night_id, r.uid
    from (select distinct night_id from valid) v
    cross join lateral (
      select n.user_id as uid from public.nights n where n.id = v.night_id
      union
      select t.tagged_user_id from public.night_tags t where t.night_id = v.night_id
    ) r
    where lore_private.shared_night_role(v.night_id, r.uid) is not null
      -- Dec 13 security fix: the title goes only to someone who can read the night: public,
      -- and for a private account the owner or a follower, no block. auth.uid() is null here,
      -- so the recipient's own id is checked.
      and lore_private.shared_night_can_read(v.night_id, r.uid)
  ),
  per_night as (
    select r.uid, r.night_id,
           count(*) filter (where a.kind = 'photo')::int as photos,
           count(*) filter (where a.kind = 'line')::int as lines,
           count(*) filter (where a.kind = 'stop')::int as stops,
           count(*)::int as total,
           (array_agg(a.author order by a.created_at))[1] as first_author,
           count(distinct a.author)::int as authors
    from recipients r
    join valid a on a.night_id = r.night_id
                and a.author <> r.uid
                and not lore_private.block_between(a.author, r.uid)
    group by r.uid, r.night_id
  ),
  ranked as (
    select pn.*,
           row_number() over (partition by pn.uid order by pn.total desc, pn.night_id) as pos,
           count(*) over (partition by pn.uid) as nights
    from per_night pn
  )
  select d.user_id, d.token, d.environment,
         split_part(lore_private.shared_night_name(k.first_author), ' ', 1),
         k.night_id, n.title::text, k.photos, k.lines, k.stops,
         k.authors - 1, (k.nights - 1)::int
  from ranked k
  join public.nights n on n.id = k.night_id
  cross join lateral (
    select t.user_id, t.token, t.environment
    from public.device_tokens t
    where t.user_id = k.uid
    order by t.updated_at desc
    limit 5
  ) d
  where k.pos = 1
$$;

revoke all on function public.push_targets_for_shared_night_digest(timestamptz, timestamptz)
  from public, anon, authenticated;
grant execute on function public.push_targets_for_shared_night_digest(timestamptz, timestamptz)
  to service_role;


-- 2. stops_respect_leave: same trigger, CREATE OR REPLACE instead of drop + create ---------------
create or replace trigger stops_respect_leave
  before update of linked_group_id on public.stops
  for each row
  when (old.linked_group_id is null and new.linked_group_id is not null)
  execute function lore_private.stops_respect_leave();


-- 3. Self-test (writes nothing; a failure undoes the whole file) -------------------------------------
do $$
declare
  v_fn constant regprocedure :=
    to_regprocedure('public.push_targets_for_shared_night_digest(timestamptz, timestamptz)');
begin
  if not (select p.prosecdef from pg_proc p where p.oid = v_fn) then
    raise exception 'Self-test: the digest should be SECURITY DEFINER';
  end if;
  if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) c(setting)
                 where p.oid = v_fn and c.setting like 'search_path=%') then
    raise exception 'Self-test: the digest has no pinned search_path';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE')
     or has_function_privilege('authenticated', v_fn, 'EXECUTE')
     or not has_function_privilege('service_role', v_fn, 'EXECUTE') then
    raise exception 'Self-test: digest grants are wrong';
  end if;
  if position('au.is_private' in pg_get_functiondef(v_fn)) > 0 then
    raise exception 'Self-test: the digest still has the private-author check';
  end if;
  if position('shared_night_can_read' in pg_get_functiondef(v_fn)) = 0
     or position('block_between' in pg_get_functiondef(v_fn)) = 0 then
    raise exception 'Self-test: the digest lost its read or block check';
  end if;
  if (select count(*) from pg_trigger
      where tgname = 'stops_respect_leave' and tgrelid = 'public.stops'::regclass
        and not tgisinternal) <> 1 then
    raise exception 'Self-test: stops_respect_leave trigger is missing';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
