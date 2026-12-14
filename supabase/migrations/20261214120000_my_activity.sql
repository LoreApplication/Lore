-- 20261214120000_my_activity.sql
--
-- my_activity(p_limit, p_before): the Activity tab's inbox (Explore v1, mockups/people-search
-- option B). Read-only: it creates one function and changes no table, row, policy or grant.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as postgres, after his
-- OK. Nothing in the app or CI runs this file. Until it is applied, SupabaseAPI.fetchMyActivity
-- gets Err.isMissingFunction and the Activity tab shows its empty state.
--
-- One transaction: if the guard, the create or the self-test fails, nothing changes. Safe to
-- re-run (create or replace, same signature, same grants).
--
-- Tests: supabase/tests/my_activity.sql, pgTAP. Run it with pg_prove or psql on a local stack or
-- a branch DB, never live.
--
-- What it returns: the signed-in caller's (auth.uid()) newest events first, one row each:
--   id                  text         stable key, e.g. 'like:<night_likes.id>'
--   kind                text         like | comment | tag | photos | line | stop | nudge |
--                                    follower | follow_request
--   created_at          timestamptz  when it happened (photos: the newest photo in the group)
--   actor_id            uuid         who did it
--   actor_username      text
--   actor_display_name  text
--   actor_avatar_url    text
--   night_id            uuid         null for follower and follow_request
--   night_owner_id      uuid         the night's owner (null for follower and follow_request), so the
--                                    app opens comments on someone else's night with the right owner
--   night_title         text         null for follower and follow_request
--   detail              text         comment: the first 140 characters of the comment;
--                                    photos: how many; line: the line; stop: the stop's name;
--                                    otherwise null
--
-- The events (each by someone other than the caller):
--   like            a like on one of the caller's nights
--   comment         a comment on one of the caller's nights
--   tag             someone tagged the caller on their night (whole night or any stop; one row
--                   per night, the first tag)
--   photos          photos someone added to a shared night the caller owns or is tagged on
--                   (#227), grouped per person, night and day
--   line            someone's line on such a night (#227 night_lines)
--   stop            a missing stop someone added to such a night (#227 night_stop_additions)
--   nudge           a verdict nudge sent to the caller (#227 verdict_nudges), unless the caller
--                   muted nudges for that night or for all nights
--   follower        someone follows the caller
--   follow_request  someone asked to follow the caller (a private account)
-- A photo, line or stop the night's owner added to their own night is not a contribution and is
-- left out. So is anything the caller did.
--
-- Privacy
--   * Contributions (photos, lines, stops) show only while the contributor is still on the night,
--     by the rule the night page uses (lore_private.shared_night_role: photos any role, lines and
--     stops 'tagged'). Untagging doesn't delete a contribution, so without this check a removed or
--     blocked contributor's name, line, stop and photo count would keep showing here.
--   * Verdict nudges from a private account the caller doesn't follow are left out, as the push is.
--   * No signed-in user: no rows. anon cannot execute it.
--   * Blocks: nothing from anyone the caller blocked or who blocked the caller
--     (lore_private.block_between), even events from before the block.
--   * Somebody else's night (tag, contributions on a night the caller is tagged on, nudges) only
--     while the caller can read it, by the exact rule RLS uses
--     (lore_private.caller_can_read_night, #201): public, the owner's account is visible to the
--     caller (public, or a private account the caller follows), no block. So a tag on a private
--     night, or by a private account the caller doesn't follow, never shows its title.
--   * The caller's own nights count whatever their visibility: they are the caller's.
--   * Likes, comments, follows and follow requests are things the actor did to the caller, so
--     the actor's name shows even when the actor's account is private.
--   * Actors whose account no longer exists are left out.
--
-- Paging: p_limit rows (default 50, clamped to 1..100), created_at older than p_before when given
-- (newest first, ties broken by id). The app passes the last row's created_at for the next page.
--
-- SECURITY DEFINER with search_path = '' (every name is schema-qualified), STABLE.
-- EXECUTE for authenticated only; revoked from public and anon.

begin;

-- 0. Guard ------------------------------------------------------------------------
do $$
declare
  t text;
begin
  foreach t in array array['users', 'nights', 'night_likes', 'night_comments', 'night_tags',
                           'night_photos', 'follows', 'follow_requests', 'blocks', 'night_lines',
                           'night_stop_additions', 'verdict_nudges', 'verdict_nudge_mutes'] loop
    if to_regclass('public.' || t) is null then
      raise exception 'public.% is missing. Apply the earlier migrations first (#227 for the shared-night tables). Nothing was changed.', t;
    end if;
  end loop;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing (20261208091000_report_block.sql). Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.shared_night_role(uuid, uuid)') is null then
    raise exception 'lore_private.shared_night_role is missing: apply #227 (20261213210000_shared_night_contributions.sql) first. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.caller_can_read_night(uuid)') is null then
    raise exception 'lore_private.caller_can_read_night is missing: apply #201 (20261212200000_engagement_core.sql) first. Nothing was changed.';
  end if;
end $$;


-- 1. The function -------------------------------------------------------------------
create or replace function public.my_activity(p_limit integer default 50,
                                              p_before timestamptz default null)
returns table (
  id text,
  kind text,
  created_at timestamptz,
  actor_id uuid,
  actor_username text,
  actor_display_name text,
  actor_avatar_url text,
  night_id uuid,
  night_owner_id uuid,
  night_title text,
  detail text
)
language sql
stable
security definer
set search_path = ''
as $$
  with me as (
    select auth.uid() as uid
  ),
  -- Nights the caller owns or is tagged on, for shared-night contributions. Someone else's
  -- night only while the caller can read it.
  shared as (
    select n.id, n.user_id, n.title
    from me
    join public.nights n on n.user_id = me.uid
    union
    select n.id, n.user_id, n.title
    from me
    join public.night_tags t on t.tagged_user_id = me.uid
    join public.nights n on n.id = t.night_id
    where n.user_id <> me.uid
      and lore_private.caller_can_read_night(n.id)
  ),
  events as (
    -- Likes on the caller's nights.
    select 'like:' || l.id::text as id, 'like'::text as kind, l.created_at, l.user_id as actor_id,
           n.id as night_id, n.user_id as night_owner_id, n.title as night_title, null::text as detail
    from me
    join public.nights n on n.user_id = me.uid
    join public.night_likes l on l.night_id = n.id
    where l.user_id <> me.uid

    union all
    -- Comments on the caller's nights.
    select 'comment:' || c.id::text, 'comment', c.created_at, c.user_id,
           n.id, n.user_id, n.title, left(c.body, 140)
    from me
    join public.nights n on n.user_id = me.uid
    join public.night_comments c on c.night_id = n.id
    where c.user_id <> me.uid

    union all
    -- Tags on someone else's night: one row per night, the first tag.
    select x.id, x.kind, x.created_at, x.actor_id, x.night_id, x.night_owner_id, x.night_title, x.detail
    from (
      select distinct on (t.night_id)
             'tag:' || t.night_id::text as id, 'tag'::text as kind, t.created_at,
             coalesce(t.tagged_by, n.user_id) as actor_id,
             n.id as night_id, n.user_id as night_owner_id, n.title as night_title, null::text as detail
      from me
      join public.night_tags t on t.tagged_user_id = me.uid
      join public.nights n on n.id = t.night_id
      where n.user_id <> me.uid
        and coalesce(t.tagged_by, n.user_id) <> me.uid
        and lore_private.caller_can_read_night(n.id)
      order by t.night_id, t.created_at, t.id
    ) x

    union all
    -- Photos someone else added to a shared night, per person, night and (UTC) day.
    select 'photos:' || p.night_id::text || ':' || p.user_id::text || ':'
             || to_char(date_trunc('day', p.created_at at time zone 'UTC'), 'YYYY-MM-DD'),
           'photos', max(p.created_at), p.user_id, s.id, s.user_id, s.title, count(*)::text
    from me
    join shared s on true
    join public.night_photos p on p.night_id = s.id
    where p.user_id <> me.uid
      and p.user_id <> s.user_id
      -- Only people still on the night, as the night page: untagged or blocked contributors are hidden.
      and lore_private.shared_night_role(s.id, p.user_id) is not null
      and (p_before is null or p.created_at < p_before)
    group by p.night_id, p.user_id, s.id, s.user_id, s.title,
             date_trunc('day', p.created_at at time zone 'UTC')

    union all
    -- Someone's line on a shared night.
    select 'line:' || nl.id::text, 'line', nl.created_at, nl.user_id, s.id, s.user_id, s.title, nl.body
    from me
    join shared s on true
    join public.night_lines nl on nl.night_id = s.id
    where nl.user_id <> me.uid
      and nl.user_id <> s.user_id
      and lore_private.shared_night_role(s.id, nl.user_id) = 'tagged'

    union all
    -- A missing stop someone added to a shared night.
    select 'stop:' || a.id::text, 'stop', a.created_at, a.user_id, s.id, s.user_id, s.title, a.name
    from me
    join shared s on true
    join public.night_stop_additions a on a.night_id = s.id
    where a.user_id <> me.uid
      and a.user_id <> s.user_id
      and lore_private.shared_night_role(s.id, a.user_id) = 'tagged'

    union all
    -- A verdict nudge to the caller, unless muted for that night or for every night.
    select 'nudge:' || v.id::text, 'nudge', v.created_at, v.from_user, n.id, n.user_id, n.title, null
    from me
    join public.verdict_nudges v on v.to_user = me.uid
    join public.nights n on n.id = v.night_id
    join public.users su on su.id = v.from_user
    where v.from_user <> me.uid
      and lore_private.caller_can_read_night(n.id)
      -- As the nudge push: never a private account the caller doesn't follow.
      and (not coalesce(su.is_private, false)
           or exists (select 1 from public.follows sf
                      where sf.follower_id = me.uid and sf.following_id = v.from_user))
      and not exists (select 1
                      from public.verdict_nudge_mutes m
                      where m.user_id = me.uid
                        and (m.night_id is null or m.night_id = v.night_id))

    union all
    -- New followers.
    select 'follower:' || f.follower_id::text, 'follower', f.created_at, f.follower_id,
           null::uuid, null::uuid, null::text, null::text
    from me
    join public.follows f on f.following_id = me.uid
    where f.follower_id <> me.uid

    union all
    -- Follow requests waiting for the caller.
    select 'follow_request:' || r.requester_id::text, 'follow_request', r.created_at,
           r.requester_id, null::uuid, null::uuid, null::text, null::text
    from me
    join public.follow_requests r on r.target_id = me.uid
    where r.requester_id <> me.uid
  )
  select e.id, e.kind, e.created_at, e.actor_id,
         u.username, u.display_name, u.avatar_url,
         e.night_id, e.night_owner_id, e.night_title, e.detail
  from me
  join events e on true
  join public.users u on u.id = e.actor_id
  where me.uid is not null
    and e.actor_id <> me.uid
    and not lore_private.block_between(me.uid, e.actor_id)
    and (p_before is null or e.created_at < p_before)
  order by e.created_at desc, e.id desc
  limit least(greatest(coalesce(p_limit, 50), 1), 100);
$$;

comment on function public.my_activity(integer, timestamptz) is
  'The Activity tab: likes, comments, tags, shared-night contributions, verdict nudges, followers and follow requests for auth.uid(), newest first. Read-only. Respects blocks and night visibility (caller_can_read_night). 20261214120000_my_activity.sql';

revoke all on function public.my_activity(integer, timestamptz) from public, anon;
grant execute on function public.my_activity(integer, timestamptz) to authenticated;


-- 2. Self-test (writes nothing; a failure undoes the whole file) ----------------------
do $$
declare
  v_fn oid := to_regprocedure('public.my_activity(integer, timestamptz)')::oid;
  v_n int;
begin
  if v_fn is null then
    raise exception 'Self-test: public.my_activity(integer, timestamptz) is missing';
  end if;
  if not (select p.prosecdef from pg_proc p where p.oid = v_fn) then
    raise exception 'Self-test: my_activity should be SECURITY DEFINER';
  end if;
  if (select p.provolatile from pg_proc p where p.oid = v_fn) <> 's' then
    raise exception 'Self-test: my_activity should be STABLE';
  end if;
  if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                 where p.oid = v_fn and c.setting in ('search_path=""', 'search_path=')) then
    raise exception 'Self-test: my_activity search_path should be empty ('''')';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE')
     or not has_function_privilege('authenticated', v_fn, 'EXECUTE') then
    raise exception 'Self-test: my_activity grants are wrong (authenticated, never anon)';
  end if;
  if (select p.proacl is null from pg_proc p where p.oid = v_fn)
     or exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
                where p.oid = v_fn and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
    raise exception 'Self-test: PUBLIC can execute my_activity';
  end if;
  -- No signed-in user here (no request.jwt.claims): no rows.
  select count(*) into v_n from public.my_activity(50, null);
  if v_n <> 0 then
    raise exception 'Self-test: my_activity returned % rows without a signed-in user', v_n;
  end if;
end $$;

-- PostgREST picks up the new function on its next schema reload; ask for one now.
notify pgrst, 'reload schema';

commit;
