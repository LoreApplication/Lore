-- 20261229170000_activity_ranked.sql
--
-- Activity: "Sam ranked WV Holiday Bar Crawl", for people on it who had already ranked it.
--
-- NOT APPLIED. Apply it by hand, as postgres, AFTER 20261229140000_activity_invites.sql: it replaces one
-- function, public.my_activity, starting from that file's version, and stops without changing anything
-- when that file isn't applied. Same name, arguments, columns and grants. Nothing is stored, no table,
-- trigger or policy changes, and no push: nothing in push-notify or the push triggers reads my_activity.
-- It needs nothing from 20261229160000_follow_tag_notifications.sql and works before or after it.
-- Running activity_invites (or an older my_activity) again takes the row out; run this again.
--
-- One new kind of row:
--   'ranked'  someone tagged on a night ranked it (their own copy of it, nights.tagged_from_night_id),
--             after the caller, tagged on it too, had ranked theirs. actor = them; the night's id, owner
--             and title. Never where it landed: no score, bucket or place, and detail is empty. Only
--               * for someone tagged on the night who can read it now and has ranked it: until you add
--                 yours, nothing says a friend added theirs. The night's owner gets no such row: the app
--                 already tells them, from the copies themselves (ActivityPrompts, "Sam added their side");
--               * while their copy is shared with friends: an Only me ranking is never mentioned;
--               * while they are tagged on the night, never across a block (with the caller, the owner or
--                 whoever tagged them), and never a private account the caller doesn't follow.
--             Dated when their copy was made, which is when they ranked it, except for a copy that was
--             saved without a rank and ranked later. One row per person and night.
--             Rankings from before this file is applied show too, at their own dates.
--
-- Builds before 1.1 skip a kind they don't know and still count it for the next page.
--
-- Undo: run the my_activity statement in 20261229140000_activity_invites.sql again.
--
-- Test: supabase/tests/activity_ranked.sql.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regprocedure('public.my_activity(integer, timestamptz)') is null
     or not exists (select 1 from pg_proc p where p.oid = to_regprocedure('public.my_activity(integer, timestamptz)')
                    and p.prosrc like '%public.clip_takes k%') then
    raise exception 'Apply 20261229140000_activity_invites.sql first: this file replaces its my_activity. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.shared_night_role(uuid, uuid)') is null
     or to_regprocedure('public.friend_profiles_can_view(uuid)') is null then
    raise exception 'shared_night_role or friend_profiles_can_view is missing. Apply every earlier migration first. Nothing was changed.';
  end if;
end $$;

-- As in 20261229140000_activity_invites.sql, with ranked_by_me and the 'ranked' branch added.
CREATE OR REPLACE FUNCTION public.my_activity(p_limit integer DEFAULT 50, p_before timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS TABLE(id text, kind text, created_at timestamp with time zone, actor_id uuid, actor_username text, actor_display_name text, actor_avatar_url text, night_id uuid, night_owner_id uuid, night_title text, detail text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  -- Friends' nights the caller was on and has ranked (their own copy, nights.tagged_from_night_id, Only
  -- me or not), and since when.
  ranked_by_me as (
    select s.id, s.user_id, s.title, min(m.created_at) as since
    from me
    join public.nights m on m.user_id = me.uid
    join shared s on s.id = m.tagged_from_night_id and s.user_id <> me.uid
    where m.rank_index is not null or m.bucket is not null
    group by s.id, s.user_id, s.title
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
    -- Tags on someone else's night: one row per night, the first tag. A shared night by a private
    -- account the caller doesn't follow has no id, owner or title here: only who added them, and when.
    -- The row's own id carries the night's, which leave_night takes. An Only me night has no row.
    select x.id, x.kind, x.created_at, x.actor_id, x.night_id, x.night_owner_id, x.night_title, x.detail
    from (
      select distinct on (t.night_id)
             'tag:' || t.night_id::text as id, 'tag'::text as kind, t.created_at,
             coalesce(t.tagged_by, n.user_id) as actor_id,
             case when r.ok then n.id end as night_id, case when r.ok then n.user_id end as night_owner_id,
             case when r.ok then n.title end as night_title, null::text as detail
      from me
      join public.night_tags t on t.tagged_user_id = me.uid
      join public.nights n on n.id = t.night_id
      cross join lateral (select lore_private.caller_can_read_night(n.id) as ok) r
      where n.user_id <> me.uid
        and coalesce(t.tagged_by, n.user_id) <> me.uid
        and (r.ok or (n.visibility = 'public' and not lore_private.block_between(me.uid, n.user_id)))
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
    -- Someone who joined from the caller's invite: one row per person, at the first of
    --   * their profile, when they signed up with the caller's invite link or code (public.invites);
    --   * their claim of a spot the caller saved for them on a night (pending_night_tags), when the
    --     account was made after the spot was saved and at most 7 days before the claim, and no
    --     invites row says someone else brought them.
    -- No night with it: only who, and when.
    select 'joined:' || j.who::text, 'joined', j.at, j.who, null::uuid, null::uuid, null::text, null::text
    from (
      select distinct on (x.who) x.who, x.at
      from (
        select i.invitee_id as who, greatest(i.created_at, ju.created_at) as at
        from me
        join public.invites i on i.inviter_id = me.uid
        join public.users ju on ju.id = i.invitee_id
        where i.created_at is not null
        union all
        select p.claimed_by, p.claimed_at
        from me
        join public.pending_night_tags p on p.inviter_id = me.uid
        join public.users ju on ju.id = p.claimed_by
        where p.claimed_at is not null
          and ju.created_at > p.created_at
          and p.claimed_at < ju.created_at + interval '7 days'
          and not exists (select 1 from public.invites o
                          where o.invitee_id = p.claimed_by and o.inviter_id is distinct from me.uid)
      ) x
      where x.who <> (select me.uid from me)
      order by x.who, x.at
    ) j

    union all
    -- A take on the caller's night, while its author is tagged on it (as night_takes: someone who asked
    -- to be added shows nowhere until the owner adds them, and an untag hides theirs). Never which take
    -- it was, nor the favorite stop: a Fine or Meh is its author's alone. Dated when the owner could
    -- first see it. A changed take is the same row at the same time.
    select 'take:' || k.night_id::text || ':' || k.user_id::text, 'take',
           greatest(k.created_at, tt.created_at), k.user_id, n.id, n.user_id, n.title, null::text
    from me
    join public.nights n on n.user_id = me.uid
    join public.clip_takes k on k.night_id = n.id
    join public.night_tags tt on tt.night_id = n.id and tt.tagged_user_id = k.user_id
    where k.user_id <> me.uid

    union all
    -- Someone else on a friend's night ranked it after the caller had. Never where it landed. As
    -- compare_night names people: their newest copy, only while it is shared with friends, while they are
    -- on the night with no block between them and its owner, and never a private account the caller
    -- doesn't follow.
    select 'ranked:' || x.id::text || ':' || x.who::text, 'ranked', x.at, x.who, x.id, x.user_id, x.title, null::text
    from (
      select distinct on (b.id, c.user_id) b.*, c.user_id as who, c.created_at as at,
             c.visibility = 'public' and (c.rank_index is not null or c.bucket is not null) as shown
      from ranked_by_me b
      join public.nights c on c.tagged_from_night_id = b.id
      where c.user_id <> (select me.uid from me)
      order by b.id, c.user_id, c.created_at desc nulls last, c.id
    ) x
    where x.shown
      and x.at > x.since
      and lore_private.shared_night_role(x.id, x.who) = 'tagged'
      and public.friend_profiles_can_view(x.who)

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
$function$;

comment on function public.my_activity(integer, timestamptz) is
  'The Activity tab: likes, comments, tags, shared-night contributions, verdict nudges, followers, follow requests, people who joined from your invite, takes on your nights and rankings of friends'' nights you ranked too, for auth.uid(), newest first. Read-only. Respects blocks and night visibility. 20261229170000_activity_ranked.sql';

revoke all on function public.my_activity(integer, timestamptz) from public, anon;
grant execute on function public.my_activity(integer, timestamptz) to authenticated;

-- Self-test (a failure undoes the whole file).
do $$
declare
  v_fn oid := to_regprocedure('public.my_activity(integer, timestamptz)')::oid;
begin
  if not (select p.prosecdef and p.provolatile = 's' and p.proconfig @> array['search_path=""']
          from pg_proc p where p.oid = v_fn) then
    raise exception 'Self-test: my_activity should be STABLE, SECURITY DEFINER, with an empty search_path';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE')
     or not has_function_privilege('authenticated', v_fn, 'EXECUTE') then
    raise exception 'Self-test: my_activity grants are wrong (authenticated, never anon)';
  end if;
  if exists (select 1 from public.my_activity(1)) then
    raise exception 'Self-test: my_activity answered someone who is not signed in';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
