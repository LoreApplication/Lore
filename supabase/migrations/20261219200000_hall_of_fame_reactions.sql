-- 20261219200000_hall_of_fame_reactions.sql
--
-- Hall of Fame (the orb), reactions as faces and words, and the friend-rank rule at top 10
-- (Noah and Ben's picks, Dec 19 2026). Spec: core-memory v1/v2 mockups, renamed "Hall of Fame".
--
-- NOT APPLIED. Needs Ben or Noah to apply it by hand in the Supabase SQL editor, as postgres,
-- after review. Nothing in the app or CI applies it to live (CI's DB tests run it on a throwaway
-- local Postgres only). Until it is applied the app keeps your Hall of Fame on your phone, names
-- nobody else's, saves reactions as plain likes, and the shared night keeps its old top 5 on the
-- server side (the app already shows a friend's place only inside their top 10).
--
-- New data types (privacy policy and App Store labels updated in the same PR):
--   * nights.hall_of_fame_at: when you put your own night in your Hall of Fame.
--   * night_likes.kind: which word you reacted with (legendary, there, next).
--
-- What it does
--   1. algo_params: 'hall_of_fame_per_year' = 5 (LoreCore HallOfFame.perYearLimit) and
--      'friend_rank_show_max' = 10 (LoreCore FriendRank.showMax). Tests check they match.
--   2. nights.hall_of_fame_at timestamptz null. Owner-only, like every nights column
--      (nights_update_own). Column grants for insert and update. Readable by anyone who may
--      read the night (row level security on nights is unchanged), so a friend's orb shows only
--      where their night already does.
--   3. lore_private.hall_of_fame_guard(), BEFORE INSERT OR UPDATE on nights:
--      - setting it stamps now() (the client can't backdate a mark); keeping it keeps the time;
--      - at most hall_of_fame_per_year marked nights per owner per calendar year of the night's
--        own date: one more raises 'hall_of_fame_full' (errcode P0001). The app swaps first.
--        Only a new mark is counted: editing a marked night's date never fails its save.
--        A per-owner advisory lock makes two marks at once count right.
--   4. public.night_hall_of_fame(p_night_ids uuid[]): for each asked night (at most 60), who put
--      their side of it in their Hall of Fame: the night itself, its Rank it too copies, the
--      night it was copied from and that night's other copies, and nights linked to it through
--      overlapping stops (stops.linked_group_id). SECURITY INVOKER: row level security on nights
--      and stops decides what the caller sees, so a private copy, a private account or a block
--      hides that person's mark. Blocks either way are also filtered explicitly. Names come
--      from public_profiles.
--   5. night_likes.kind text not null default 'legendary', checked against
--      ('legendary', 'there', 'next'). Every like from before becomes a Legendary. INSERT (kind)
--      granted; there is still no UPDATE (the app deletes and inserts to change a word).
--      lore_private.night_likes_kind_guard(): 'there' ("I was there") only from the night's
--      owner or someone tagged on it.
--   6. public.shared_night: the body of 20261214015225_overlapping_nights.sql section 7,
--      unchanged except the rank rule, which reads 'friend_rank_show_max' (10) instead of 5.
--
-- One transaction: if the guard or anything after it fails, nothing changes. Safe to re-run.
--
-- Tests: supabase/tests/hall_of_fame.sql and supabase/tests/overlapping_nights.sql (pgTAP), on
-- a local stack or a branch DB, never live.

begin;

set local lock_timeout = '5s';

-- 0. Guard ---------------------------------------------------------------------------------
do $$
declare
  t text;
begin
  foreach t in array array['nights', 'stops', 'night_likes', 'night_tags', 'algo_params', 'users'] loop
    if to_regclass('public.' || t) is null then
      raise exception 'public.% is missing. Apply the earlier migrations first. Nothing was changed.', t;
    end if;
  end loop;
  if to_regprocedure('lore_private.param(text, numeric)') is null then
    raise exception 'lore_private.param is missing (20261213235415_engagement_core.sql). Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing (20261208091000_report_block.sql). Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.caller_can_read_night(uuid)') is null then
    raise exception 'lore_private.caller_can_read_night is missing (20261213235415_engagement_core.sql). Nothing was changed.';
  end if;
  if to_regprocedure('public.night_tags_caller_is_tagged(uuid)') is null then
    raise exception 'public.night_tags_caller_is_tagged is missing (20261208060000_night_tags.sql). Nothing was changed.';
  end if;
  if to_regprocedure('public.shared_night(uuid)') is null then
    raise exception 'public.shared_night is missing (20261214015225_overlapping_nights.sql). Nothing was changed.';
  end if;
  if not exists (select 1 from pg_attribute a
                 where a.attrelid = 'public.stops'::regclass
                   and a.attname = 'linked_group_id' and a.attnum > 0 and not a.attisdropped) then
    raise exception 'public.stops.linked_group_id is missing (20261214015225_overlapping_nights.sql). Nothing was changed.';
  end if;
  if not exists (select 1 from pg_attribute a
                 where a.attrelid = 'public.nights'::regclass
                   and a.attname = 'tagged_from_night_id' and a.attnum > 0 and not a.attisdropped) then
    raise exception 'public.nights.tagged_from_night_id is missing (20261209143834_compare_with_friends.sql). Nothing was changed.';
  end if;
  -- Only the owner may update a night: the one update policy must still say so.
  if not exists (
    select 1 from pg_policies p
    where p.schemaname = 'public' and p.tablename = 'nights' and p.policyname = 'nights_update_own'
      and p.cmd = 'UPDATE' and replace(p.qual, ' ', '') like '%user_id=%auth.uid()%'
  ) then
    raise exception 'nights_update_own is missing or no longer owner-only. Nothing was changed.';
  end if;
  if exists (
    select 1 from pg_policies p
    where p.schemaname = 'public' and p.tablename = 'nights' and p.cmd in ('UPDATE', 'ALL')
      and p.permissive = 'PERMISSIVE' and p.policyname <> 'nights_update_own'
  ) then
    raise exception 'public.nights has another permissive UPDATE policy. Check it before granting hall_of_fame_at. Nothing was changed.';
  end if;
end $$;


-- 1. Tunables --------------------------------------------------------------------------------
insert into public.algo_params (key, value, later_value, note) values
  ('hall_of_fame_per_year', 5, 5, 'Hall of Fame: most nights an owner can mark per calendar year of the night''s date (LoreCore HallOfFame.perYearLimit)'),
  ('friend_rank_show_max', 10, 10, 'A friend''s place among their own nights shows only inside this top N: feed chip, shared night, Our NYE (LoreCore FriendRank.showMax)')
on conflict (key) do nothing;


-- 2. nights.hall_of_fame_at ------------------------------------------------------------------
alter table public.nights add column if not exists hall_of_fame_at timestamptz null;

comment on column public.nights.hall_of_fame_at is
  'Hall of Fame: when the owner put this night in their Hall of Fame (the orb). Null when it isn''t. '
  'Owner-only; at most algo_params.hall_of_fame_per_year a year (lore_private.hall_of_fame_guard).';

grant insert (hall_of_fame_at), update (hall_of_fame_at) on public.nights to authenticated;

create index if not exists nights_hall_of_fame_idx
  on public.nights (user_id, hall_of_fame_at) where hall_of_fame_at is not null;


-- 3. The yearly limit ------------------------------------------------------------------------
create or replace function lore_private.hall_of_fame_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_limit integer := greatest(lore_private.param('hall_of_fame_per_year', 5)::integer, 1);
  v_year  text := substr(new.date::text, 1, 4);
  v_count integer;
begin
  if new.hall_of_fame_at is null then
    return new;
  end if;
  if tg_op = 'UPDATE' and old.hall_of_fame_at is not null then
    -- Already in: the time never moves. Only a new mark is counted, so editing a marked
    -- night's date never fails the night's save.
    new.hall_of_fame_at := old.hall_of_fame_at;
    return new;
  end if;
  new.hall_of_fame_at := now();                               -- set now: never backdated
  perform pg_advisory_xact_lock(hashtextextended('hall_of_fame:' || new.user_id::text, 0));
  select count(*) into v_count
  from public.nights n
  where n.user_id = new.user_id
    and n.id <> new.id
    and n.hall_of_fame_at is not null
    and substr(n.date::text, 1, 4) = v_year;
  if v_count >= v_limit then
    raise exception 'hall_of_fame_full: % already holds % nights', v_year, v_limit
      using errcode = 'P0001', hint = 'Take one out first.';
  end if;
  return new;
end $$;

revoke all on function lore_private.hall_of_fame_guard() from public, anon, authenticated;

drop trigger if exists nights_hall_of_fame_guard on public.nights;
create trigger nights_hall_of_fame_guard
  before insert or update of hall_of_fame_at on public.nights
  for each row execute function lore_private.hall_of_fame_guard();


-- 4. night_hall_of_fame ----------------------------------------------------------------------
create or replace function public.night_hall_of_fame(p_night_ids uuid[])
returns table (
  night_id uuid,
  user_id uuid,
  username text,
  display_name text,
  avatar_url text,
  marked_at timestamptz
)
language sql
stable
security invoker
set search_path = ''
as $$
  with asked as (
    select distinct a.id
    from unnest(coalesce(p_night_ids, '{}'::uuid[])) with ordinality as a(id, i)
    where a.i <= 60 and auth.uid() is not null
  ),
  linked as (
    select a.id as night_id, a.id as other from asked a
    union
    select a.id, c.id                                       -- Rank it too copies of it
    from asked a join public.nights c on c.tagged_from_night_id = a.id
    union
    select a.id, n.tagged_from_night_id                     -- the night it was copied from
    from asked a join public.nights n on n.id = a.id
    where n.tagged_from_night_id is not null
    union
    select a.id, s.id                                       -- that night's other copies
    from asked a
    join public.nights n on n.id = a.id
    join public.nights s on s.tagged_from_night_id = n.tagged_from_night_id
    where n.tagged_from_night_id is not null
    union
    select a.id, s2.night_id                                -- overlapping nights (linked stops)
    from asked a
    join public.stops s1 on s1.night_id = a.id and s1.linked_group_id is not null
    join public.stops s2 on s2.linked_group_id = s1.linked_group_id
  )
  select distinct on (l.night_id, n.user_id)
         l.night_id, n.user_id, p.username::text, p.display_name::text, p.avatar_url::text,
         n.hall_of_fame_at
  from linked l
  join public.nights n on n.id = l.other
  left join public.public_profiles p on p.id = n.user_id
  where n.hall_of_fame_at is not null
    and exists (select 1 from asked a where a.id = l.night_id
                and exists (select 1 from public.nights x where x.id = a.id))   -- you can read it
    and not lore_private.block_between(auth.uid(), n.user_id)
  order by l.night_id, n.user_id, n.hall_of_fame_at;
$$;

comment on function public.night_hall_of_fame(uuid[]) is
  'Hall of Fame: for each night (at most 60), who put their side of it in their Hall of Fame (the night, its '
  'Rank it too copies and linked overlapping nights). Security invoker: only marks on nights the caller may '
  'read. See 20261219200000_hall_of_fame_reactions.sql.';

revoke all on function public.night_hall_of_fame(uuid[]) from public, anon, authenticated;
grant execute on function public.night_hall_of_fame(uuid[]) to authenticated, service_role;


-- 5. Reactions: night_likes.kind -------------------------------------------------------------
alter table public.night_likes add column if not exists kind text not null default 'legendary';

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'night_likes_kind_check') then
    alter table public.night_likes
      add constraint night_likes_kind_check check (kind in ('legendary', 'there', 'next'));
  end if;
end $$;

comment on column public.night_likes.kind is
  'The reaction''s word: legendary ("Legendary", every like from before), there ("I was there", tagged '
  'people only), next ("Take me next time"). One per person per night.';

grant insert (kind) on public.night_likes to authenticated;

create or replace function lore_private.night_likes_kind_guard()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if new.kind = 'there'
     and not exists (select 1 from public.nights n where n.id = new.night_id and n.user_id = new.user_id)
     and not public.night_tags_caller_is_tagged(new.night_id) then
    raise exception 'night_likes: "I was there" is for people on the night' using errcode = '42501';
  end if;
  return new;
end $$;

revoke all on function lore_private.night_likes_kind_guard() from public, anon, authenticated;

drop trigger if exists night_likes_kind_guard on public.night_likes;
create trigger night_likes_kind_guard
  before insert or update of kind on public.night_likes
  for each row execute function lore_private.night_likes_kind_guard();


-- 6. shared_night: a friend's place inside their top 10 ---------------------------------------
-- The body of 20261214015225_overlapping_nights.sql section 7, unchanged except the rank rule:
--   'rank_position' shows when the night is the caller's, or rank_index < friend_rank_show_max
--   (10; it was 5). Privileges are kept by CREATE OR REPLACE.
create or replace function public.shared_night(p_night uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_anchor public.nights%rowtype;
  v_nights uuid[];
begin
  if v_uid is null then
    raise exception 'shared_night: not signed in' using errcode = '42501';
  end if;
  select * into v_anchor from public.nights n where n.id = p_night;
  if v_anchor.id is null or not lore_private.caller_can_read_night(p_night) then
    return null;
  end if;

  v_nights := array(
    select x.id from (
      select p_night as id, 0 as pri, now() as at
      union
      select n.id, 1, n.created_at
      from public.stops s
      join public.stops o on o.linked_group_id = s.linked_group_id and o.night_id <> s.night_id
      join public.nights n on n.id = o.night_id
      where s.night_id = p_night and s.linked_group_id is not null
    ) x
    order by x.pri, (select n.user_id = v_uid from public.nights n where n.id = x.id) desc, x.at, x.id
    limit 40);

  return (
    with
    nn as (
      select n.id, n.user_id, n.title, n.date, n.rank_index, n.bucket, n.created_at,
             (n.user_id = v_uid
              or (n.visibility = 'public'
                  and not lore_private.block_between(v_uid, n.user_id)
                  and public.friend_profiles_can_view(n.user_id))) as named,
             (n.user_id <> v_uid and n.visibility <> 'public'
              and not lore_private.block_between(v_uid, n.user_id)
              and public.friend_profiles_can_view(n.user_id)) as anon
      from public.nights n
      where n.id = any(v_nights)
    ),
    st as (
      select s.id, s.night_id, n.user_id as owner, coalesce(s.linked_group_id, s.id) as g,
             s.name, s.area, s.category, s.subtype, s.time_minutes, s.latitude, s.longitude,
             s.place_kind, s.created_at, lore_private.night_minutes(s.time_minutes) as m
      from public.stops s
      join nn n on n.id = s.night_id
    ),
    -- Stops of other nights in the same groups: only to know who was there
    -- (companions, for runs). Never shown.
    ext as (
      select s.id, s.night_id, n.user_id as owner, s.linked_group_id as g
      from public.stops s
      join public.nights n on n.id = s.night_id
      where s.linked_group_id = any(array(select distinct st.g from st))
        and not (s.night_id = any(v_nights))
    ),
    allst as (
      select id, night_id, owner, g from st
      union all
      select id, night_id, owner, g from ext
    ),
    tags as (
      select t.night_id, t.tagged_user_id as uid, t.stop_id
      from public.night_tags t
      join public.nights n on n.id = t.night_id
      where t.night_id = any(array(select distinct a.night_id from allst a))
        and t.tagged_user_id <> n.user_id
        and not lore_private.block_between(t.tagged_user_id, t.tagged_by)
    ),
    -- Everyone at each stop, with where it came from.
    at_stop as (
      select a.id, a.g, a.night_id, a.owner as uid, true as own from allst a
      union
      select a.id, a.g, a.night_id, t.uid, false
      from allst a
      join tags t on t.night_id = a.night_id
      where t.stop_id = a.id
         or (t.stop_id is null
             and not exists (select 1 from tags t2
                             where t2.night_id = t.night_id and t2.uid = t.uid and t2.stop_id is not null))
    ),
    at_g as (select distinct g, uid from at_stop),
    -- Runs of each loaded night.
    comp as (
      select s.id, s.night_id, s.owner, s.g, s.m, s.created_at,
             array(select x.uid from at_g x where x.g = s.g and x.uid <> s.owner) as cs
      from st s
    ),
    brk as (
      select c.id,
             case when lag(c.cs) over w is not null and not (c.cs && lag(c.cs) over w) then 1 else 0 end as b
      from comp c
      where cardinality(c.cs) > 0
      window w as (partition by c.night_id order by c.m nulls last, c.created_at, c.id)
    ),
    runs as (
      select c.*, sum(coalesce(b.b, 0)) over (partition by c.night_id
                                              order by c.m nulls last, c.created_at, c.id) as run
      from comp c
      left join brk b on b.id = c.id
    ),
    -- The caller at none of p_night's stops: a follower, sees it whole.
    guest as (
      select not exists (select 1 from runs r where r.night_id = p_night and v_uid = any(r.cs))
             and v_anchor.user_id <> v_uid as yes
    ),
    seen as (
      select r.* from runs r
      join nn n on n.id = r.night_id
      cross join guest
      where r.owner = v_uid
         or (n.named
             and (exists (select 1 from runs r2
                          where r2.night_id = r.night_id and r2.run = r.run and v_uid = any(r2.cs))
                  or (r.night_id = p_night and guest.yes)))
    ),
    vg as (select distinct g from seen),
    -- Who may be named: the caller, or no block either way and not a private
    -- account the caller doesn't follow.
    nameable as (
      select distinct a.uid
      from at_stop a
      where a.g in (select g from vg)
        and (a.uid = v_uid
             or (not lore_private.block_between(v_uid, a.uid) and public.friend_profiles_can_view(a.uid)))
    ),
    -- Named presence: from public (or the caller's own) loaded nights only.
    present as (
      select distinct a.g, a.uid
      from at_stop a
      join nn n on n.id = a.night_id and n.named
      where a.g in (select g from vg) and a.uid in (select uid from nameable)
    ),
    anon_people as (
      select distinct a.uid
      from at_stop a
      join nn n on n.id = a.night_id and n.anon and a.own
      where a.g in (select g from vg)
        and a.uid not in (select uid from present)
    ),
    -- One stop shows each row: the caller's own, else p_night's, else the oldest
    -- on a named night.
    rep as (
      select distinct on (s.g) s.*
      from st s
      join nn n on n.id = s.night_id and n.named
      where s.g in (select g from vg)
      order by s.g, (s.owner = v_uid) desc, (s.night_id = p_night) desc, s.created_at, s.id
    ),
    rows_all as (
      select r.*,
             row_number() over (order by r.m nulls last, r.created_at, r.g) as ord,
             exists (select 1 from at_g x where x.g = r.g and x.uid = v_uid) as caller_here
      from rep r
    ),
    grp_rows as (select * from rows_all where ord <= 20),
    my_night as (
      -- each named person's own night here: most rows shown, then newest
      select distinct on (s.owner) s.owner as uid, n.id, n.rank_index, n.bucket
      from st s
      join nn n on n.id = s.night_id and n.named
      where s.owner in (select uid from present)
      group by s.owner, n.id, n.rank_index, n.bucket, n.created_at
      order by s.owner, count(*) filter (where s.g in (select g from grp_rows)) desc, n.created_at desc, n.id
    ),
    people_all as (
      select p.uid, false as anonymous,
             (select count(*) from present x where x.uid = p.uid
                and x.g in (select y.g from present y where y.uid = v_uid)) as shared
      from (select distinct uid from present where g in (select g from grp_rows)) p
      union all
      select null::uuid, true, 0 from anon_people
    ),
    people_ord as (
      select pa.*, u.username, u.display_name, u.avatar_url,
             row_number() over (order by pa.anonymous, (pa.uid = v_uid) desc,
                                (pa.uid = v_anchor.user_id) desc, pa.shared desc,
                                lower(coalesce(nullif(u.display_name, ''), u.username)), pa.uid) as ord
      from people_all pa
      left join public.users u on u.id = pa.uid and not pa.anonymous
    ),
    people as (select * from people_ord where ord <= 12),
    anchor_seen as (
      select count(*) filter (where s.id in (select id from seen)) as shown, count(*) as total
      from st s where s.night_id = p_night
    ),
    auto_title as (
      select case when count(*) = 0 then null
                  when count(*) = 1 then min(t.nm)
                  else (array_agg(t.nm order by t.m nulls last, t.created_at))[1] || ', then '
                       || (array_agg(t.nm order by t.m desc nulls last, t.created_at desc))[1]
             end as title
      from (
        select s.m, s.created_at,
               case when s.place_kind = 'private'
                         and not exists (select 1 from at_g x where x.g = s.g and x.uid = v_uid)
                    then 'A private place' else s.name end as nm
        from st s where s.night_id = p_night and s.id in (select id from seen)
      ) t
    )
    select jsonb_build_object(
      'night_id', p_night,
      'date', v_anchor.date,
      'owner_id', v_anchor.user_id,
      'partial', (v_anchor.user_id <> v_uid and (select shown < total from anchor_seen)),
      'title', case when v_anchor.user_id <> v_uid and (select shown < total from anchor_seen)
                    then (select title from auto_title) else v_anchor.title end,
      'people', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'user_id', p.uid,
                 'name', case when p.anonymous then null
                              else coalesce(nullif(btrim(p.display_name), ''), p.username) end,
                 'username', p.username,
                 'avatar_url', p.avatar_url,
                 'is_me', coalesce(p.uid = v_uid, false),
                 'night_id', mn.id,
                 'has_own_night', mn.id is not null,
                 'rank_position', case when mn.rank_index is not null
                                        and (p.uid = v_uid or mn.rank_index < lore_private.param('friend_rank_show_max', 10))
                                       then mn.rank_index + 1 end,
                 'ranked', (mn.rank_index is not null or mn.bucket is not null),
                 -- "of 24": the caller's own count only (someone else's would count their
                 -- private nights too).
                 'ranked_count', case when p.uid = v_uid
                                      then (select count(*) from public.nights x
                                            where x.user_id = v_uid and x.rank_index is not null) end,
                 'is_private', p.anonymous) order by p.ord)
        from people p
        left join my_night mn on mn.uid = p.uid and not p.anonymous), '[]'::jsonb),
      'stops', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'id', r.g,
                 'stop_id', r.id,
                 'name', case when r.place_kind = 'private' and not r.caller_here then null else r.name end,
                 'area', r.area,
                 'category', r.category,
                 'subtype', r.subtype,
                 'time_minutes', r.time_minutes,
                 'latitude', r.latitude,
                 'longitude', r.longitude,
                 'place_kind', r.place_kind,
                 'people', coalesce((select jsonb_agg(p.uid order by p.ord)
                                     from people p
                                     where not p.anonymous
                                       and exists (select 1 from present x where x.g = r.g and x.uid = p.uid)),
                                    '[]'::jsonb),
                 'mine', exists (select 1 from st s where s.g = r.g and s.owner = v_uid),
                 'add_source_stop_id', case
                    when exists (select 1 from st s where s.g = r.g and s.owner = v_uid) then null
                    else (select a.id from at_stop a
                          join nn n on n.id = a.night_id and n.named
                          where a.g = r.g and a.uid = v_uid and not a.own
                          order by (a.night_id = p_night) desc, a.id limit 1) end,
                 'added_by', (select s.owner from st s
                                    join nn n on n.id = s.night_id and n.named
                                    where s.g = r.g and s.owner in (select uid from nameable)
                                    order by s.created_at, s.id limit 1)) order by r.ord)
        from grp_rows r), '[]'::jsonb),
      'lanes', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'user_id', p.uid,
                 'stops', (select coalesce(jsonb_agg(r.g order by r.ord), '[]'::jsonb)
                           from grp_rows r
                           where exists (select 1 from present x where x.g = r.g and x.uid = p.uid)))
               order by p.ord)
        from people p where not p.anonymous), '[]'::jsonb),
      'more_people', greatest((select count(*) from people_all) - 12, 0),
      'more_stops', greatest((select count(*) from rows_all) - 20, 0)
    )
  );
end $$;


commit;
