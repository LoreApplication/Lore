-- 20261223130000_bug_bash_dec23.sql
--
-- NOT APPLIED. Ben applies this by hand in the Supabase SQL editor, as postgres. One transaction,
-- safe to run again. The app works with or without it.
--
-- 1. add_stop_with_rank saves someone's place as private. It had no place_kind, so a stop added in
--    Edit Night with the subtype "Someone's place" was saved as a public venue: its name was shown to
--    everyone who can see the night. The app now sends those stops another way; this covers the
--    builds already on phones. Same inputs, output, errors and grants.
-- 2. Stops already saved that way become private and lose their coordinates.
--    To see them first: select id, night_id, name from public.stops
--                       where subtype = 'Someone''s place' and place_kind = 'venue';
-- 3. clip_night: the App Clip shows at most six "Which one's you?" names, oldest first, so on a big
--    night the person whose own link it was could be missing. Theirs now comes first.
-- 4. clip_add_take: a favorite stop with a name over 60 characters, or with doubled spaces, never
--    matched the name the Clip was shown, and was quietly dropped.
-- 5. my_activity: the next page starts before the last row's time, so a row with that same time that
--    didn't fit on the page was never shown. A page now goes on to the end of its last millisecond,
--    so it can be a few rows over p_limit. Same inputs, columns and grants; builds already on phones
--    get the fix too.
-- 6. public_night: a night link opens for anyone signed in, not only the owner's followers and the
--    people tagged (docs/night-link.md; Ben's call, Dec 23). New function. The app already asks for
--    it, and says "This night isn't available" until this is applied.
--
-- Test: supabase/tests/bug_bash_dec23.sql.

begin;
set local lock_timeout = '5s';


-- 1. Someone's place, saved with its rank ----------------------------------------------------
create or replace function public.add_stop_with_rank(
  p_night_id      public.stops.night_id%type,
  p_name          public.stops.name%type,
  p_category      public.stops.category%type,
  p_bucket        public.stops.bucket%type,
  p_category_rank public.stops.category_rank%type,
  p_stop_id       public.stops.id%type           default null,
  p_sort_order    public.stops.sort_order%type   default null,
  p_subtype       public.stops.subtype%type      default null,
  p_area          public.stops.area%type         default null,
  p_highlight     public.stops.highlight%type    default false,
  p_time_minutes  public.stops.time_minutes%type default null,
  p_latitude      public.stops.latitude%type     default null,
  p_longitude     public.stops.longitude%type    default null
)
returns table (
  id            public.stops.id%type,
  night_id      public.stops.night_id%type,
  bucket        public.stops.bucket%type,
  category_rank public.stops.category_rank%type,
  sort_order    public.stops.sort_order%type
)
language plpgsql
volatile
security invoker
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid  uuid := auth.uid();
  v_sort public.stops.sort_order%type := p_sort_order;
  v_id   public.stops.id%type := coalesce(p_stop_id, pg_catalog.gen_random_uuid());
  -- Someone's place (LoreCore's PrivatePlace.subtype): never a public venue, never coordinates.
  v_private boolean := coalesce(p_subtype = 'Someone''s place', false);
begin
  if v_uid is null then
    raise exception 'add_stop_with_rank: not signed in' using errcode = '42501';
  end if;

  -- The stop. -----------------------------------------------------------------
  if p_night_id is null then
    raise exception 'add_stop_with_rank: p_night_id is required' using errcode = '22023';
  end if;
  if p_name is null or pg_catalog.btrim(p_name::text) = '' then
    raise exception 'add_stop_with_rank: p_name is required' using errcode = '22023';
  end if;
  if p_category is null or pg_catalog.btrim(p_category::text) = '' then
    raise exception 'add_stop_with_rank: p_category is required' using errcode = '22023';
  end if;

  -- Its rank. A stop is never saved without one. --------------------------------
  if p_bucket is null or p_bucket::text not in ('loved', 'fine', 'meh') then
    raise exception 'add_stop_with_rank: p_bucket must be loved, fine or meh; a stop is never saved without its rank'
      using errcode = '22023';
  end if;
  if p_category_rank is null or p_category_rank < 0 then
    raise exception 'add_stop_with_rank: p_category_rank must be 0 or more; a stop is never saved without its rank'
      using errcode = '22023';
  end if;

  -- Only on your own night. RLS (stops_insert_own_night) says the same; this
  -- gives a clear error first. The id compared is auth.uid(), never an input.
  if not exists (select 1 from public.nights as n
                 where n.id = p_night_id and n.user_id = v_uid) then
    raise exception 'add_stop_with_rank: night % not found, or not yours', p_night_id
      using errcode = '42501';
  end if;

  if v_sort is null then
    select coalesce(max(s.sort_order) + 1, 0) into v_sort
    from public.stops as s
    where s.night_id = p_night_id;
  end if;

  -- The stop and its rank, in one row, in one statement. No RETURNING: it would run the SELECT
  -- policies on the new row, and private_places_hide_stops can't see a row still being inserted.
  insert into public.stops
    (id, night_id, name, category, subtype, area, highlight,
     sort_order, time_minutes, latitude, longitude, bucket, category_rank, place_kind)
  values
    (v_id, p_night_id, p_name, p_category,
     p_subtype, p_area, coalesce(p_highlight, false),
     v_sort, p_time_minutes,
     case when v_private then null else p_latitude end,
     case when v_private then null else p_longitude end,
     p_bucket, p_category_rank,
     case when v_private then 'private' else 'venue' end);

  id := v_id;
  night_id := p_night_id;
  bucket := p_bucket;
  category_rank := p_category_rank;
  sort_order := v_sort;
  return next;
end $$;

revoke all on function public.add_stop_with_rank from public, anon;
grant execute on function public.add_stop_with_rank to authenticated;


-- 2. The ones already saved as venues ---------------------------------------------------------
update public.stops
set place_kind = 'private', latitude = null, longitude = null
where place_kind = 'venue'
  and subtype = 'Someone''s place';


-- 3. The Clip's own name first ----------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.clip_night(p_night uuid, p_share text DEFAULT NULL::text, p_claim text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_share text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_share, '')));
  v_claim text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_claim, '')));
  v_night uuid := p_night;
  v_tag public.pending_night_tags%rowtype;
  v_has_tag boolean := false;
  v_share_ok boolean := false;
  v_claim_tag uuid := null;
  v_owner uuid;
  v_title text;
  v_date text;
  v_visibility text;
  v_cover_id uuid;
  v_username text;
  v_display text;
  v_cover text;
begin
  -- A personal link: its pending tag, for this night (or the night it names), not expired. A
  -- claimed tag still opens the night (to ask from, or for its claimer), but has nothing to claim.
  if v_claim ~ '^[0-9a-f]{32}$' then
    select p.* into v_tag from public.pending_night_tags p where p.token = v_claim;
    if found and (v_night is null or v_tag.night_id = v_night) and v_tag.expires_at > pg_catalog.now()
       and (v_uid is null or not lore_private.block_between(v_tag.inviter_id, v_uid)) then
      v_night := v_tag.night_id;
      v_has_tag := true;
      if v_tag.claimed_at is null then
        v_claim_tag := v_tag.id;
      end if;
    end if;
  end if;

  -- The owner's share (#357). Without its table, a share token opens nothing.
  if v_night is not null and v_share ~ '^[0-9a-f]{32}$' and to_regclass('public.night_share_links') is not null then
    select exists (select 1 from public.night_share_links l
                   where l.token = v_share and l.night_id = v_night and l.expires_at > pg_catalog.now())
    into v_share_ok;
  end if;

  if not (v_has_tag or v_share_ok) then
    return null;
  end if;

  select n.user_id, n.title, n.date, n.visibility, n.cover_photo_id, u.username, u.display_name
  into v_owner, v_title, v_date, v_visibility, v_cover_id, v_username, v_display
  from public.nights n
  join public.users u on u.id = n.user_id
  where n.id = v_night;

  if not found or v_visibility is distinct from 'public' then
    return null;
  end if;
  if v_uid is not null and lore_private.block_between(v_owner, v_uid) then
    return null;
  end if;

  -- Lore's own titles start with the owner's username ("maya_b's Friday night").
  if v_username is not null and v_username <> ''
     and pg_catalog.lower(pg_catalog.left(v_title, pg_catalog.length(v_username) + 3))
         in (pg_catalog.lower(v_username) || '''s ', pg_catalog.lower(v_username) || '’s ') then
    v_title := pg_catalog.substr(v_title, pg_catalog.length(v_username) + 4);
  end if;

  -- The cover the owner picked, if it's their own photo, else their first of the night. Never one
  -- a friend added: they shared it with the night, not with anyone holding a link.
  select p.url into v_cover from public.night_photos p
  where p.id = v_cover_id and p.night_id = v_night and p.user_id = v_owner;
  if v_cover is null then
    select p.url into v_cover from public.night_photos p
    where p.night_id = v_night and p.user_id = v_owner
    order by p.created_at, p.id
    limit 1;
  end if;

  return pg_catalog.jsonb_build_object(
    'id', v_night,
    'title', pg_catalog.left(pg_catalog.btrim(v_title), 60),
    'date', pg_catalog.left(v_date, 10),
    'area', (select s.area from public.stops s
             where s.night_id = v_night and pg_catalog.btrim(coalesce(s.area, '')) <> ''
               and s.place_kind is distinct from 'private'
             group by s.area
             order by pg_catalog.count(*) desc, pg_catalog.min(s.sort_order)
             limit 1),
    'owner_name', coalesce(nullif(pg_catalog.split_part(pg_catalog.btrim(coalesce(v_display, '')), ' ', 1), ''),
                           v_username),
    'stops', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
               'name', case when s.place_kind = 'private' then '' else pg_catalog.left(s.name, 60) end,
               'time_minutes', s.time_minutes,
               'place_kind', s.place_kind,
               'latitude', case when s.place_kind = 'private' then null else s.latitude end,
               'longitude', case when s.place_kind = 'private' then null else s.longitude end)
             order by s.sort_order, s.time_minutes nulls last, s.id)
      from (select st.* from public.stops st
            where st.night_id = v_night
            order by st.sort_order, st.time_minutes nulls last, st.id
            limit 12) s), '[]'::jsonb),
    'tagged_new', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
               'id', p.id,
               'name', pg_catalog.split_part(pg_catalog.btrim(p.display_name), ' ', 1))
             order by p.created_at, p.id)
      from (select pt.* from public.pending_night_tags pt
            where pt.night_id = v_night and pt.claimed_at is null and pt.expires_at > pg_catalog.now()
            -- The caller's own link first, so its name is always in the six.
            order by (pt.id = v_claim_tag) desc nulls last, pt.created_at, pt.id
            limit 6) p), '[]'::jsonb),
    'on_lore', coalesce((
      select pg_catalog.jsonb_agg(x.name order by x.first_at)
      from (select coalesce(nullif(pg_catalog.split_part(pg_catalog.btrim(coalesce(u.display_name, '')), ' ', 1), ''),
                            u.username) as name,
                   pg_catalog.min(t.created_at) as first_at
            from public.night_tags t
            join public.users u on u.id = t.tagged_user_id
            where t.night_id = v_night and t.tagged_user_id <> v_owner
              and not coalesce(u.is_private, true)
              and (v_uid is null or (t.tagged_user_id <> v_uid
                                     and not lore_private.block_between(t.tagged_user_id, v_uid)))
            group by u.id, u.display_name, u.username
            order by pg_catalog.min(t.created_at)
            limit 8) x), '[]'::jsonb),
    'claim_tag_id', v_claim_tag,
    'can_ask', v_share_ok or v_has_tag,
    'cover_path', v_cover
  );
end
$function$;

revoke all on function public.clip_night(uuid, text, text) from public, anon, authenticated;
grant execute on function public.clip_night(uuid, text, text) to service_role;


-- 4. The Clip's favorite stop -----------------------------------------------------------------
-- A stop's name as the Clip has it: spaces tidied, at most 60 characters.
create or replace function lore_private.clip_stop_key(p_name text)
returns text
language sql
immutable
set search_path = ''
as $$
  select pg_catalog.btrim(pg_catalog.regexp_replace(
           pg_catalog.left(coalesce(p_name, ''), 60), '\s+', ' ', 'g'));
$$;
revoke all on function lore_private.clip_stop_key(text) from public, anon, authenticated;

create or replace function public.clip_add_take(p_night uuid, p_gut text, p_favorite_stop text,
                                                p_claim text, p_share text, p_ask boolean)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_gut text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_gut, '')));
  v_claim text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_claim, '')));
  v_share text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_share, '')));
  v_fav text := lore_private.clip_stop_key(p_favorite_stop);
  v_owner uuid;
  v_visibility text;
  v_tag public.pending_night_tags%rowtype;
  v_status text;
begin
  if v_uid is null then
    raise exception 'Sign in to add your take.' using errcode = '42501';
  end if;
  if v_gut not in ('loved', 'fine', 'meh') then
    raise exception 'Unknown take.' using errcode = '22023';
  end if;
  if not exists (select 1 from public.users u where u.id = v_uid) then
    raise exception 'Finish making your account first.' using errcode = '42501';
  end if;

  select n.user_id, n.visibility into v_owner, v_visibility from public.nights n where n.id = p_night;
  if not found or v_visibility is distinct from 'public' or lore_private.block_between(v_owner, v_uid) then
    return 'invalid';
  end if;
  if v_owner = v_uid then
    return 'own';
  end if;

  -- The favorite has to be one of the night's named stops; anything else is left out. The Clip sends
  -- the name as clip_night showed it (cut to 60, spaces tidied), so both are compared that way, and
  -- the stop's own name is what is kept.
  if v_fav <> '' then
    select pg_catalog.left(pg_catalog.btrim(s.name), 80) into v_fav
    from public.stops s
    where s.night_id = p_night and s.place_kind is distinct from 'private'
      and lore_private.clip_stop_key(s.name) = v_fav
    order by s.sort_order, s.id
    limit 1;
  else
    v_fav := null;
  end if;

  if exists (select 1 from public.night_tags t where t.night_id = p_night and t.tagged_user_id = v_uid) then
    -- On the night already (tagged on Lore, or claimed before).
    v_status := 'on_night';

  elsif not coalesce(p_ask, false) and v_claim ~ '^[0-9a-f]{32}$' then
    -- Claim: only the personal link, and only for this night.
    if not exists (select 1 from public.pending_night_tags p where p.token = v_claim and p.night_id = p_night) then
      return 'invalid';
    end if;
    select c.status into v_status from public.claim_pending_night_tag(v_claim) c;
    if v_status is distinct from 'claimed' then
      return case when v_status in ('expired', 'own') then v_status else 'invalid' end;
    end if;

  elsif v_share ~ '^[0-9a-f]{32}$' then
    -- Ask from the owner's share (#357): one ask per person per night.
    if to_regclass('public.night_share_links') is null or to_regprocedure('public.ask_to_join_night(text)') is null then
      return 'invalid';
    end if;
    if not exists (select 1 from public.night_share_links l where l.token = v_share and l.night_id = p_night) then
      return 'invalid';
    end if;
    select a.status into v_status from public.ask_to_join_night(v_share) a;
    if v_status is distinct from 'asked' and v_status is distinct from 'on_night' then
      return coalesce(v_status, 'invalid');
    end if;

  elsif v_claim ~ '^[0-9a-f]{32}$' then
    -- Ask with a personal link that isn't theirs (someone else's spot): the same one quiet ask.
    if to_regclass('public.night_asks') is null then
      return 'invalid';
    end if;
    select p.* into v_tag from public.pending_night_tags p where p.token = v_claim and p.night_id = p_night;
    if not found or lore_private.block_between(v_tag.inviter_id, v_uid) then
      return 'invalid';
    end if;
    if v_tag.expires_at <= pg_catalog.now() then
      return 'expired';
    end if;
    insert into public.night_asks (night_id, owner_id, asker_id, share_link_id, via)
    values (p_night, v_owner, v_uid, null, 'messages')
    on conflict on constraint night_asks_once_per_night do nothing;
    v_status := 'asked';

  else
    return 'invalid';
  end if;

  insert into public.clip_takes as k (night_id, user_id, gut, favorite_stop)
  values (p_night, v_uid, v_gut, v_fav)
  on conflict on constraint clip_takes_pkey
  do update set gut = excluded.gut, favorite_stop = excluded.favorite_stop, updated_at = pg_catalog.now();

  return v_status;
end
$function$;

revoke all on function public.clip_add_take(uuid, text, text, text, text, boolean) from public, anon;
grant execute on function public.clip_add_take(uuid, text, text, text, text, boolean) to authenticated;


-- 5. Activity's pages -------------------------------------------------------------------------
-- As in 20261214154247_my_activity.sql, but for the end: the page's order and where it stops.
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


-- 6. A night link, for someone who doesn't follow the owner ------------------------------------
-- What the link's web page shows, and nothing more: the title, the date, the stops with their times,
-- and who was there. Never areas, coordinates, highlights, ratings, takes, photos or the typed "Who
-- with?". The app reads it as SBPublicNight (SupabaseAPI.fetchLinkedNight).
--
-- Null, always the same, for a night that never existed, was deleted or is private, for a block
-- either way with the owner, and for an owner whose account is private.
--
-- SECURITY DEFINER because the row level security on nights, stops, night_tags and users hides these
-- rows from the people a link is for. Every rule is therefore here.
create or replace function public.public_night(p_night uuid)
returns jsonb
language plpgsql
volatile  -- a private person's id is a new random one each time
security definer
set search_path = public, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_night public.nights%rowtype;
begin
  if v_uid is null or p_night is null then
    return null;
  end if;

  select n.* into v_night
  from public.nights n
  join public.users o on o.id = n.user_id
  where n.id = p_night
    and n.visibility = 'public'
    and not o.is_private
    and not lore_private.block_between(n.user_id, v_uid);
  if not found then
    return null;
  end if;

  return pg_catalog.jsonb_build_object(
    'id', v_night.id,
    'user_id', v_night.user_id,
    -- As saved. The app takes the owner's username off the front (NightLink.publicTitle).
    'title', v_night.title,
    'date', pg_catalog.left(v_night.date, 10),
    -- Someone's place has no name here. The subtype catches one saved as a venue by an old build.
    'stops', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
               'name', case when s.is_home then '' else s.name end,
               'category', s.category,
               'sort_order', s.sort_order,
               'time_minutes', s.time_minutes,
               'place_kind', case when s.is_home then 'private' else 'venue' end)
             order by s.sort_order, s.time_minutes nulls last, s.id)
      from (select st.id, st.name, st.category, st.sort_order, st.time_minutes,
                   (st.place_kind <> 'venue' or coalesce(st.subtype = 'Someone''s place', false)) as is_home
            from public.stops st
            where st.night_id = v_night.id) s), '[]'::jsonb),
    -- The owner, then everyone tagged in the order they were, less anyone with a block with the owner
    -- (shared_night_role) or with the caller. Someone with a private account is only there to be
    -- counted: no name, and not their real id, which would lead to their name in public_profiles.
    'people', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
               'id', case when u.is_private then pg_catalog.gen_random_uuid() else u.id end,
               'username', case when u.is_private then null else u.username end,
               'display_name', case when u.is_private then null else u.display_name end,
               'is_private', u.is_private)
             order by w.first_at nulls first, u.id)
      from (select v_night.user_id as id, null::timestamptz as first_at
            union all
            select t.tagged_user_id, pg_catalog.min(t.created_at)
            from public.night_tags t
            where t.night_id = v_night.id
              and lore_private.shared_night_role(v_night.id, t.tagged_user_id) = 'tagged'
            group by t.tagged_user_id) w
      join public.users u on u.id = w.id
      where not lore_private.block_between(u.id, v_uid)), '[]'::jsonb)
  );
end
$function$;

comment on function public.public_night(uuid) is
  'The public version of a night, for anyone signed in who has its link: title, date, stops and who was there. Null for a private, deleted or blocked night, and for a private account''s. See docs/night-link.md.';

-- Signed-in people only: signed out, the link's web page shows the night and the app holds the link.
revoke all on function public.public_night(uuid) from public, anon;
grant execute on function public.public_night(uuid) to authenticated;


-- 7. Self-test (a failure undoes the whole file) ----------------------------------------------
do $$
begin
  if has_function_privilege('anon', 'public.clip_night(uuid, text, text)', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.clip_night(uuid, text, text)', 'EXECUTE')
     or has_function_privilege('anon', 'public.clip_add_take(uuid, text, text, text, text, boolean)', 'EXECUTE')
     or has_function_privilege('anon', to_regproc('public.add_stop_with_rank')::oid, 'EXECUTE')
     or has_function_privilege('anon', 'public.my_activity(integer, timestamptz)', 'EXECUTE')
     or has_function_privilege('anon', 'public.public_night(uuid)', 'EXECUTE') then
    raise exception 'Self-test: a function is open to a role it should be closed to';
  end if;
  if (select p.prosecdef from pg_proc p where p.oid = to_regproc('public.add_stop_with_rank')::oid) then
    raise exception 'Self-test: add_stop_with_rank must run as the caller';
  end if;
  if not has_function_privilege('authenticated', 'public.public_night(uuid)', 'EXECUTE') then
    raise exception 'Self-test: public_night can''t be called by someone signed in';
  end if;
  if exists (select 1 from public.stops where subtype = 'Someone''s place' and place_kind = 'venue') then
    raise exception 'Self-test: someone''s place is still saved as a venue';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
