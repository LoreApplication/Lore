-- 20261227210000_activity_replies.sql
--
-- Activity shows replies: a comment on a night you commented on, or one you're tagged on. Until now
-- only the night's owner heard about comments, so an answer to yours went unseen.
--
-- NOT APPLIED. Replaces one function, public.my_activity, with the same name, arguments, columns,
-- grants and order; no table, row, policy, trigger or index changes. Safe to run again. Until it is
-- applied Activity is as today. Every app build already reads and opens these rows: they are the
-- 'comment' rows it has, with night_owner_id saying whose night it is.
--
-- The body is 20261223130000_bug_bash_dec23.sql's, with one more CTE (`talking`) and one more branch.
-- Running that file or 20261214154247_my_activity.sql again takes the replies out; run this one again.
--
-- What a caller gets that they didn't before, and nothing else:
--   * only on someone else's night, and only while the caller can read it
--     (lore_private.caller_can_read_night: never an Only me night, a private account they don't
--     follow, or across a block with the owner);
--   * and only while the caller may read that night's comments, as the night_comments SELECT
--     policies decide: the caller follows the night's owner (night_social_can_see_night), the night
--     isn't Only me (night_hidden_from_caller), and no block hides it. Being tagged lets someone
--     read the night, not its comments, so someone tagged who doesn't follow the owner gets no
--     replies;
--   * only while they're tagged on it or a comment of theirs is still there, and only what was
--     written after their first comment or tag;
--   * never their own comments, nor anyone blocked either way with them or with the night's owner.
-- Each is a comment the caller can already read on the night's page.
--
-- No push: nothing in push-notify or the push triggers reads my_activity.
--
-- Tests: supabase/tests/activity_replies.sql and supabase/tests/my_activity.sql.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regprocedure('public.my_activity(integer, timestamptz)') is null
     or to_regprocedure('lore_private.caller_can_read_night(uuid)') is null
     or to_regprocedure('lore_private.shared_night_role(uuid, uuid)') is null
     or to_regprocedure('lore_private.night_blocked_for(uuid, uuid)') is null
     or to_regprocedure('lore_private.block_between(uuid, uuid)') is null
     or to_regprocedure('public.night_social_can_see_night(uuid)') is null
     or to_regprocedure('lore_private.night_hidden_from_caller(uuid)') is null then
    raise exception 'Apply every earlier file in supabase/migrations first (up to 20261223130000_bug_bash_dec23.sql). Nothing was changed.';
  end if;
end $$;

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
  -- Someone else's nights the caller commented on or is tagged on, while the caller can read them
  -- and their comments, and since when. Comments follow the night_comments SELECT policies:
  -- night_comments_select (the comment's author, the night's owner, or the owner's followers),
  -- blocks_hide_night_comments and private_nights_hide_night_comments. Reading the night
  -- (caller_can_read_night) is wider, because a tagged person can read a night whose owner they
  -- don't follow.
  talking as (
    select n.id, n.user_id, n.title, x.since
    from (
      select j.night_id, min(j.at) as since
      from (
        select mc.night_id, mc.created_at as at
        from me join public.night_comments mc on mc.user_id = me.uid
        union all
        select mt.night_id, mt.created_at
        from me join public.night_tags mt on mt.tagged_user_id = me.uid
      ) j
      group by j.night_id
    ) x
    join public.nights n on n.id = x.night_id
    where n.user_id <> (select me.uid from me)
      and lore_private.caller_can_read_night(n.id)
      and public.night_social_can_see_night(n.id)
      and not lore_private.night_hidden_from_caller(n.id)
      and not lore_private.night_blocked_for(n.id, (select me.uid from me))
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
    -- Comments on someone else's night the caller commented on or is tagged on, from then on. As on
    -- the night page, nothing by someone the night's owner blocked, or who blocked them; people the
    -- caller blocked, or who blocked the caller, go at the end with every other row. Only while the
    -- caller may read the night's comments (see talking).
    select 'comment:' || c.id::text, 'comment', c.created_at, c.user_id,
           k.id, k.user_id, k.title, left(c.body, 140)
    from me
    join talking k on true
    join public.night_comments c on c.night_id = k.id
    where c.user_id <> me.uid
      and c.created_at > k.since
      and not lore_private.night_blocked_for(k.id, c.user_id)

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
  select p.*
  from (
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
  -- With ties, by the millisecond, which is all the app keeps of p_before: a page never stops
  -- between two rows its cursor can't tell apart.
  order by date_trunc('milliseconds', e.created_at) desc
  fetch first (least(greatest(coalesce(p_limit, 50), 1), 100)) rows with ties
  ) p
  order by p.created_at desc, p.id desc;
$$;

revoke all on function public.my_activity(integer, timestamptz) from public, anon;
grant execute on function public.my_activity(integer, timestamptz) to authenticated;

-- Self-test (writes nothing; a failure undoes the whole file).
do $$
declare
  v_fn oid := to_regprocedure('public.my_activity(integer, timestamptz)')::oid;
begin
  if not (select p.prosecdef from pg_proc p where p.oid = v_fn)
     or not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                    where p.oid = v_fn and c.setting in ('search_path=""', 'search_path=')) then
    raise exception 'Self-test: my_activity should be SECURITY DEFINER with an empty search_path';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE')
     or not has_function_privilege('authenticated', v_fn, 'EXECUTE')
     or exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
                where p.oid = v_fn and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
    raise exception 'Self-test: my_activity grants are wrong (authenticated, never anon)';
  end if;
  -- Runs for nobody signed in, and answers with nothing.
  if exists (select 1 from public.my_activity(1)) then
    raise exception 'Self-test: my_activity answered someone who is not signed in';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
