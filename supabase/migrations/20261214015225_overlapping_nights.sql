-- 20261212210000_overlapping_nights.sql
--
-- Overlapping nights, server side: people per stop, linked stops, "+ Add to my
-- night", private places and the shared night view. Spec: overlap-mockups
-- MODEL.md. Your night is always yours (your stops, times, rank, share card);
-- stops link across friends, and people are attached to stops.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as
-- postgres, after his OK. Nothing in the app or CI runs this file. Until it is
-- applied the app's wrappers (SupabaseAPI.addStopToMyNight, fetchSharedNight,
-- setStopPeople, linkMyNight) see Err.isMissingFunction and fall back; the app
-- keeps all of this behind a feature flag.
--
-- Apply order: after every file on main, then #189 (20261212180000), #197
-- (20261212190000) and #201 (20261212200000_engagement_core.sql). This file
-- reuses #201's lore_private.core_place_key and lore_private.caller_can_read_night
-- and refuses to run without them. One transaction: if the guard, any statement
-- or the self-test fails, nothing changes. Safe to re-run.
--
-- Tests: supabase/tests/overlapping_nights.sql, pgTAP. Run it with pg_prove or
-- psql on a local stack or a branch DB, never live.
--
-- ---------------------------------------------------------------------------
-- 1. People per stop: no new table
--    night_tags already has a nullable stop_id and
--    unique nulls not distinct (night_id, tagged_user_id, stop_id) (live, checked
--    with list_tables on Dec 12). A per-stop tag is a night_tags row with stop_id
--    set; the app already writes them. No stop_tags table, so there is one
--    source of truth and every existing night_tags policy, block guard, push and
--    badge trigger keeps applying unchanged. The rule, for person P on night N:
--      * P has any stop-level tag on N  -> P was at exactly those stops;
--      * otherwise a whole-night tag    -> P was at every stop of N.
--    Existing rows keep their meaning; nothing is rewritten. How the app reads
--    both: fetchNightTags returns every row with its stop_id, and LoreCore's
--    peopleAtStop(tags:stopId:) applies the rule above (the same rule this file
--    applies in SQL). The app writes per-stop people through set_stop_people.
--
-- 2. Linked stops: stops.linked_group_id uuid null (indexed)
--    Stops that share a linked_group_id are the same stop seen by different
--    people. A column, not a stop_links table: one row per stop, no join table,
--    no extra RLS, and deleting a stop takes it out of its group. The group id is
--    the id of the stop the group started from (a label, not a foreign key, so
--    the group survives that stop being deleted). Links are made only by
--      * "+ Add to my night" (add_stop_to_my_night), and
--      * link_my_night(night), which the app calls after a save: each of your
--        venue stops joins a friend's posted stop with the same LoreCore placeKey
--        and start times within 90 minutes on the same night date. Friends =
--        mutual follows, or tagged either way on either night. Never across a
--        block, never with private ("Only me") nights, never private places, and
--        only when each side can see the other's account (Dec 13 security fix).
--        It never merges two existing groups, so a stop someone was taken out of
--        (set_stop_people) is not linked back.
--    The app can't write linked_group_id itself: authenticated has no UPDATE on
--    the column, and a trigger refuses a non-null value on INSERT.
--
-- 3. Private places: stops.place_kind 'venue' (default) | 'private'
--    A private place keeps its name ("Kemi's place"), category and area (the
--    neighborhood) and never stores coordinates (check constraint), so it has no
--    place key and links only through "+ Add to my night". Its row is readable
--    only by the night's owner, people tagged at that stop, and people with a
--    stop of their own in its link group (restrictive policy
--    private_places_hide_stops). Everyone else gets it only through
--    shared_night, as "A private place" plus the area: name null.
--
-- 4. Rank it too: kept working, then replaced
--    nights.tagged_from_night_id, compare_night and together_stats are unchanged.
--    Section 4 backfills linked_group_id for existing Rank it too copies (each
--    copy stop and its original, matched on place key first, sort_order second),
--    only where linked_group_id is still null. add_stop_to_my_night sets
--    tagged_from_night_id on a night it creates, so compare_night, together_stats
--    and the app's RankedCopies cache keep working for new nights too.
--    Path: new builds stop the whole-night copy and show "+ Add to my night";
--    "Have I added this?" = a stop of yours in that linked_group_id;
--    CompareView moves to shared_night's people. Keep compare_night until old
--    builds age out; drop tagged_from_night_id after that. Nothing is deleted here.
--
-- 4b. Automatic linking: the setting and Leave (Ben's pick, Dec 13)
--    Overlapping nights link automatically, with no prompt. Two additions:
--      * users.auto_link_nights boolean, default true: Settings > Privacy >
--        "Link my nights with friends automatically". The owner writes it
--        (column UPDATE grant, own row through the existing users policy).
--        link_my_night links nothing for a caller who has it off, and never
--        links to a friend who has it off. Explicit adds (add_stop_to_my_night)
--        still link: that is the ask-first flow the app falls back to.
--      * leave_shared_night(p_night): one-tap Leave on the shared night page.
--        Unlinks every stop of the caller's night and records the night in
--        lore_private.left_shared_nights, so link_my_night never links it again
--        (from either side). The app holds the call for its Undo window.
--    Also: stops.created_at (live stops has no created_at; the ordering in
--    sections 4, 5 and 7 needs it). Metadata-only add; existing rows share the
--    migration time and fall back to id order.
--
-- 5. RPCs (all EXECUTE to authenticated only; anon and PUBLIC revoked)
--    add_stop_to_my_night(p_source_stop uuid, p_my_night uuid default null)
--      -> one object: (night_id, stop_id, date, night_created, stop_created)
--    link_my_night(p_night uuid) -> integer (stops linked)
--    leave_shared_night(p_night uuid) -> integer (stops unlinked)
--    set_stop_people(p_stop uuid, p_people uuid[]) -> uuid[] (people at the stop)
--    shared_night(p_night uuid) -> jsonb (null when the night is missing or the
--      caller can't read it; same answer for both). Shape in section 9.
--
-- Security fixes per Ben's review (Dec 13). No signature or return shape changed.
--    * link_my_night: the friends set includes anyone tagged on the caller's night,
--      and anyone can tag a private account they don't follow. The function reads
--      that person's stops as its owner, so a venue/time match linked them (count 1,
--      linked_group_id set) and told the caller where that private account was.
--      Now a friend's night is a candidate only when
--      public.friend_profiles_can_view(friend) (next to the block check), and, for a
--      private caller, only when the friend follows the caller (so a private
--      account's own save never links them into a stranger's group either).
--    * set_stop_people: the people it returns, and the linked stops it takes out
--      of the group, are limited to owners the caller can see (no block either way,
--      friend_profiles_can_view), as shared_night names people. It used to return
--      every linked stop's owner id.
--    * Audited, no change needed: add_stop_to_my_night and shared_night gate on
--      lore_private.caller_can_read_night (blocks, private nights, private accounts,
--      tagged callers included) and shared_night names people only through
--      friend_profiles_can_view; leave_shared_night touches only the caller's own
--      night and returns only its own count. The auto-link path is link_my_night
--      itself (the app calls it after a save; there is no trigger).
-- ---------------------------------------------------------------------------

begin;

set local lock_timeout = '5s';

-- 0. Guard ------------------------------------------------------------------------
do $$
declare
  c text[];
begin
  foreach c slice 1 in array array[
    ['nights', 'visibility'], ['nights', 'tagged_from_night_id'], ['nights', 'rank_index'],
    ['nights', 'bucket'], ['stops', 'latitude'], ['stops', 'longitude'], ['stops', 'time_minutes'],
    ['night_tags', 'stop_id'], ['night_tags', 'tagged_by'], ['follows', 'following_id']
  ] loop
    if not exists (select 1 from pg_attribute a
                   where a.attrelid = to_regclass('public.' || c[1])
                     and a.attname = c[2] and a.attnum > 0 and not a.attisdropped) then
      raise exception 'public.%.% is missing; apply every earlier file in supabase/migrations first. Nothing was changed.', c[1], c[2];
    end if;
  end loop;
  if not exists (select 1 from pg_constraint where conname = 'night_tags_one_per_person') then
    raise exception 'night_tags_one_per_person is missing (20261208060000_night_tags.sql). Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null
     or to_regprocedure('public.friend_profiles_can_view(uuid)') is null then
    raise exception 'block_between or friend_profiles_can_view is missing. Apply every earlier file first. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.core_place_key(text, double precision, double precision)') is null
     or to_regprocedure('lore_private.caller_can_read_night(uuid)') is null then
    raise exception 'Apply #201 (20261212200000_engagement_core.sql) first: core_place_key / caller_can_read_night are missing. Nothing was changed.';
  end if;
end $$;


-- 1. Columns, constraints, indexes ----------------------------------------------------
-- Both columns are metadata-only adds (null, or a constant default): no row rewrite.
alter table public.stops add column if not exists linked_group_id uuid;
-- Dec 13 fix: live stops has no created_at, and sections 4, 5 and 7 order by it.
-- now() is not volatile, so this is metadata-only too: existing rows read the
-- migration time, and their ties fall back to id order.
alter table public.stops add column if not exists created_at timestamptz not null default now();
alter table public.stops add column if not exists place_kind text not null default 'venue';

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'stops_place_kind_check') then
    alter table public.stops add constraint stops_place_kind_check
      check (place_kind in ('venue', 'private'));
  end if;
  -- A private place never stores coordinates (every existing row is 'venue').
  if not exists (select 1 from pg_constraint where conname = 'stops_private_place_no_coordinates') then
    alter table public.stops add constraint stops_private_place_no_coordinates
      check (place_kind <> 'private' or (latitude is null and longitude is null));
  end if;
end $$;

create index if not exists stops_linked_group_id_idx
  on public.stops (linked_group_id) where linked_group_id is not null;
-- Same name and definition as #201's, so whichever file runs first makes it.
create index if not exists nights_user_id_date_idx on public.nights (user_id, date);

-- The owner may switch a stop between venue and private (with coordinates
-- cleared in the same write). linked_group_id stays ungranted: RPCs only.
grant update (place_kind) on public.stops to authenticated;

comment on column public.stops.linked_group_id is
  'Stops with the same value are the same stop seen by different people. Set only by add_stop_to_my_night, link_my_night and set_stop_people. See 20261212210000_overlapping_nights.sql.';
comment on column public.stops.place_kind is
  'venue (default) or private (a house party: name and area only, never coordinates; name readable only by people at the stop).';


-- 2. Helpers ---------------------------------------------------------------------------

-- Refuses a non-null linked_group_id written by the app (INSERT is granted on
-- the whole table). SECURITY INVOKER on purpose: current_user is the writer.
-- Inside the SECURITY DEFINER RPCs below current_user is their owner, so they pass.
create or replace function lore_private.stops_linked_group_guard()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_user in ('authenticated', 'anon') then
    raise exception 'stops.linked_group_id is set by add_stop_to_my_night and link_my_night only'
      using errcode = '42501';
  end if;
  return new;
end $$;

drop trigger if exists stops_linked_group_guard on public.stops;
create trigger stops_linked_group_guard
  before insert on public.stops
  for each row when (new.linked_group_id is not null)
  execute function lore_private.stops_linked_group_guard();

-- Minutes into the night: after-midnight times (before 7:00) come after the rest,
-- as LoreCore's nightTimelineKey.
create or replace function lore_private.night_minutes(p_minutes integer)
returns integer
language sql
immutable
set search_path = ''
as $$
  select case when p_minutes is null then null
              when p_minutes < 7 * 60 then p_minutes + 24 * 60
              else p_minutes end;
$$;

-- The caller was at this stop: owns its night, is tagged at it (the per-stop
-- rule, tag not hidden by a block), or has a stop of their own in its link group.
create or replace function lore_private.caller_at_stop(p_stop uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.stops s
    join public.nights n on n.id = s.night_id
    where s.id = p_stop
      and auth.uid() is not null
      and (
        n.user_id = auth.uid()
        or exists (
          select 1 from public.night_tags t
          where t.night_id = n.id
            and t.tagged_user_id = auth.uid()
            and not lore_private.block_between(t.tagged_user_id, t.tagged_by)
            and (t.stop_id = s.id
                 or (t.stop_id is null
                     and not exists (select 1 from public.night_tags t2
                                     where t2.night_id = n.id
                                       and t2.tagged_user_id = t.tagged_user_id
                                       and t2.stop_id is not null))))
        or (s.linked_group_id is not null
            and exists (select 1
                        from public.stops s2
                        join public.nights n2 on n2.id = s2.night_id
                        where s2.linked_group_id = s.linked_group_id
                          and n2.user_id = auth.uid()))
      )
  );
$$;

revoke all on function lore_private.stops_linked_group_guard() from public, anon, authenticated;
revoke all on function lore_private.night_minutes(integer) from public, anon;
grant execute on function lore_private.night_minutes(integer) to authenticated;
revoke all on function lore_private.caller_at_stop(uuid) from public, anon;
grant execute on function lore_private.caller_at_stop(uuid) to authenticated;   -- the policy below

-- A private place's row: only people who were there.
drop policy if exists private_places_hide_stops on public.stops;
create policy private_places_hide_stops on public.stops
  as restrictive
  for select
  to authenticated
  using (place_kind = 'venue' or lore_private.caller_at_stop(id));


-- 3. Rank it too backfill ---------------------------------------------------------------
-- Each copy stop pairs with one original stop on the night it was copied from:
-- same place key first, else same sort_order. Only rows still null are set, so a
-- re-run changes nothing. A function so the pgTAP file can run it on fixtures;
-- postgres only. Returns how many copy stops it linked.
create or replace function lore_private.backfill_rank_it_too_links()
returns integer
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_count integer;
begin
  create temporary table if not exists overlap_backfill_pairs (copy_stop uuid, orig_stop uuid) on commit drop;
  truncate overlap_backfill_pairs;
  insert into overlap_backfill_pairs
  select distinct on (cs.id) cs.id, os.id
  from public.nights c
  join public.stops cs on cs.night_id = c.id
  join public.stops os on os.night_id = c.tagged_from_night_id
  where c.tagged_from_night_id is not null
    and cs.linked_group_id is null
    and (lore_private.core_place_key(cs.name, cs.latitude, cs.longitude)
           = lore_private.core_place_key(os.name, os.latitude, os.longitude)
         or cs.sort_order = os.sort_order)
  order by cs.id,
           coalesce(lore_private.core_place_key(cs.name, cs.latitude, cs.longitude)
                      = lore_private.core_place_key(os.name, os.latitude, os.longitude), false) desc,
           abs(coalesce(cs.sort_order, 0) - coalesce(os.sort_order, 0)),
           os.id;

  update public.stops s set linked_group_id = s.id
  where s.id in (select orig_stop from overlap_backfill_pairs) and s.linked_group_id is null;

  update public.stops s
  set linked_group_id = o.linked_group_id
  from overlap_backfill_pairs p
  join public.stops o on o.id = p.orig_stop
  where s.id = p.copy_stop and s.linked_group_id is null;
  get diagnostics v_count = row_count;
  return v_count;
end $$;

revoke all on function lore_private.backfill_rank_it_too_links() from public, anon, authenticated;

select lore_private.backfill_rank_it_too_links();


-- 4. add_stop_to_my_night ------------------------------------------------------------
-- Copies a friend's stop (place, area, category, time, coordinates, place kind)
-- into the caller's night for that date and links the two.
--   * Allowed only when the caller can read the source night
--     (caller_can_read_night: blocks either way, private nights, private
--     accounts) and was at the source stop by a tag (per-stop, or whole-night
--     with no per-stop tags), and the stop isn't the caller's own. Every refusal
--     is the same 42501, so it reveals nothing about the stop.
--   * Target: p_my_night (must be the caller's), else the caller's night on the
--     source night's date (one already linked to the source night first, then
--     the newest), else a new night: the source's date and title,
--     tagged_from_night_id = the source night, public, unranked.
--   * Idempotent: if a stop of the caller's is already in the source's group,
--     that stop comes back and nothing is written. A stop in the target night at
--     the same place key (or, for a private place, the same name) that isn't
--     linked yet joins the group instead of a second copy.
--   * The copy has no rank (bucket, category_rank null): the app ranks it next,
--     as for any stop added in Edit Night.
-- One object back (PostgREST sends a non-set record as a JSON object).
drop function if exists public.add_stop_to_my_night(uuid, uuid);
create function public.add_stop_to_my_night(
  p_source_stop uuid,
  p_my_night uuid default null,
  out night_id uuid,
  out stop_id uuid,
  out date text,
  out night_created boolean,
  out stop_created boolean)
language plpgsql
volatile
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid     uuid := auth.uid();
  v_src     public.stops%rowtype;
  v_srcn    public.nights%rowtype;
  v_group   uuid;
  v_night   uuid;
  v_created boolean := false;
  v_stop    uuid;
  v_key     text;
begin
  if v_uid is null then
    raise exception 'add_stop_to_my_night: not signed in' using errcode = '42501';
  end if;

  select * into v_src from public.stops s where s.id = p_source_stop;
  select * into v_srcn from public.nights n where n.id = v_src.night_id;
  if v_src.id is null
     or v_srcn.user_id = v_uid
     or not lore_private.caller_can_read_night(v_srcn.id)
     or not exists (
       select 1 from public.night_tags t
       where t.night_id = v_srcn.id
         and t.tagged_user_id = v_uid
         and not lore_private.block_between(t.tagged_user_id, t.tagged_by)
         and (t.stop_id = v_src.id
              or (t.stop_id is null
                  and not exists (select 1 from public.night_tags t2
                                  where t2.night_id = v_srcn.id and t2.tagged_user_id = v_uid
                                    and t2.stop_id is not null)))) then
    raise exception 'add_stop_to_my_night: you can''t add this stop' using errcode = '42501';
  end if;

  if p_my_night is not null
     and not exists (select 1 from public.nights n where n.id = p_my_night and n.user_id = v_uid) then
    raise exception 'add_stop_to_my_night: not your night' using errcode = '42501';
  end if;

  -- One add per caller and source group at a time (a double tap).
  v_group := coalesce(v_src.linked_group_id, v_src.id);
  perform pg_advisory_xact_lock(hashtextextended('lore.add_stop:' || v_uid::text || ':' || v_group::text, 0));

  -- Already added: return it, write nothing.
  select s.night_id, s.id into v_night, v_stop
  from public.stops s
  join public.nights n on n.id = s.night_id
  where n.user_id = v_uid and s.linked_group_id = v_group
  order by s.created_at, s.id
  limit 1;
  if v_stop is not null then
    night_id := v_night; stop_id := v_stop; night_created := false; stop_created := false;
    date := (select n.date from public.nights n where n.id = v_night);
    return;
  end if;

  -- The night it goes on.
  v_night := p_my_night;
  if v_night is null then
    select n.id into v_night
    from public.nights n
    where n.user_id = v_uid and n.date = v_srcn.date
    order by exists (select 1 from public.stops s
                     join public.stops o on o.linked_group_id = s.linked_group_id
                     where s.night_id = n.id and o.night_id = v_srcn.id) desc,
             n.created_at desc, n.id
    limit 1;
  end if;
  if v_night is null then
    insert into public.nights (user_id, title, person, date, tagged_from_night_id, visibility)
    values (v_uid, coalesce(v_srcn.title, ''), '', v_srcn.date, v_srcn.id, 'public')
    returning id into v_night;
    v_created := true;
  end if;

  -- Start the group on the source stop (only its linked_group_id changes).
  update public.stops s set linked_group_id = s.id
  where s.id = v_src.id and s.linked_group_id is null;

  -- The same place already on that night, not linked yet: link it instead.
  v_key := lore_private.core_place_key(v_src.name, v_src.latitude, v_src.longitude);
  if not v_created then
    select s.id into v_stop
    from public.stops s
    where s.night_id = v_night
      and s.linked_group_id is null
      and s.place_kind = v_src.place_kind
      and ((v_key is not null and lore_private.core_place_key(s.name, s.latitude, s.longitude) = v_key)
           or (v_src.place_kind = 'private'
               and lower(btrim(s.name)) = lower(btrim(v_src.name))))
    order by s.created_at, s.id
    limit 1;
    if v_stop is not null then
      update public.stops s set linked_group_id = v_group where s.id = v_stop;
      night_id := v_night; stop_id := v_stop; night_created := v_created; stop_created := false;
      date := (select n.date from public.nights n where n.id = v_night);
      return;
    end if;
  end if;

  insert into public.stops (night_id, name, category, subtype, area, highlight, sort_order,
                            time_minutes, latitude, longitude, place_kind, linked_group_id)
  values (v_night, v_src.name, v_src.category, v_src.subtype, v_src.area, false,
          coalesce((select max(s.sort_order) + 1 from public.stops s where s.night_id = v_night), 0),
          v_src.time_minutes, v_src.latitude, v_src.longitude, v_src.place_kind, v_group)
  returning id into v_stop;

  night_id := v_night; stop_id := v_stop; night_created := v_created; stop_created := true;
  date := (select n.date from public.nights n where n.id = v_night);
end $$;


-- 4b. Automatic linking: the setting and Leave (Ben's pick, Dec 13) -------------------
-- See the header, section 4b. Kept apart from the rest of the file on purpose.
alter table public.users add column if not exists auto_link_nights boolean not null default true;
comment on column public.users.auto_link_nights is
  'Settings > Privacy > "Link my nights with friends automatically" (default on). Off: link_my_night links nothing for this person, from either side; explicit adds still link. See 20261212210000_overlapping_nights.sql, section 4b.';
grant update (auto_link_nights) on public.users to authenticated;

-- Nights whose owner tapped Leave. link_my_night skips them on both sides.
create table if not exists lore_private.left_shared_nights (
  night_id uuid primary key references public.nights (id) on delete cascade,
  user_id  uuid not null,
  left_at  timestamptz not null default now()
);
revoke all on lore_private.left_shared_nights from public, anon, authenticated;

create or replace function public.leave_shared_night(p_night uuid)
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_n   integer;
begin
  if v_uid is null then
    raise exception 'leave_shared_night: not signed in' using errcode = '42501';
  end if;
  if not exists (select 1 from public.nights n where n.id = p_night and n.user_id = v_uid) then
    raise exception 'leave_shared_night: not your night' using errcode = '42501';
  end if;
  insert into lore_private.left_shared_nights (night_id, user_id)
  values (p_night, v_uid)
  on conflict (night_id) do update set left_at = now();
  update public.stops s set linked_group_id = null
  where s.night_id = p_night and s.linked_group_id is not null;
  get diagnostics v_n = row_count;
  return v_n;
end $$;


-- 5. link_my_night ---------------------------------------------------------------------
-- Auto-links the caller's night after a save (see the header, section 2).
-- Returns how many of the caller's stops joined a group. Writes only
-- linked_group_id, and only from null.
create or replace function public.link_my_night(p_night uuid)
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid   uuid := auth.uid();
  v_night public.nights%rowtype;
  v_me_private boolean;
  r       record;
  v_mine  uuid;
  v_their uuid;
  v_done  uuid[] := '{}';
begin
  if v_uid is null then
    raise exception 'link_my_night: not signed in' using errcode = '42501';
  end if;
  select * into v_night from public.nights n where n.id = p_night;
  if v_night.id is null or v_night.user_id <> v_uid then
    raise exception 'link_my_night: not your night' using errcode = '42501';
  end if;
  if v_night.visibility <> 'public' or v_night.date is null then
    return 0;
  end if;
  -- Section 4b: the caller's setting is off, or they left this night's links.
  if not coalesce((select u.auto_link_nights from public.users u where u.id = v_uid), true)
     or exists (select 1 from lore_private.left_shared_nights l where l.night_id = p_night) then
    return 0;
  end if;

  -- Dec 13 security fix (Ben's review): see the theirs CTE below.
  v_me_private := coalesce((select u.is_private from public.users u where u.id = v_uid), false);

  -- Two friends saving the same night at once don't race.
  perform pg_advisory_xact_lock(hashtextextended('lore.link_night:' || v_night.date, 0));

  for r in
    with friends as (
      select f.following_id as uid
      from public.follows f
      join public.follows b on b.follower_id = f.following_id and b.following_id = v_uid
      where f.follower_id = v_uid
      union
      select t.tagged_user_id from public.night_tags t where t.night_id = p_night
      union
      select n.user_id from public.night_tags t join public.nights n on n.id = t.night_id
      where t.tagged_user_id = v_uid and n.date = v_night.date
    ),
    mine as (
      select s.id, lore_private.core_place_key(s.name, s.latitude, s.longitude) as k,
             lore_private.night_minutes(s.time_minutes) as m
      from public.stops s
      where s.night_id = p_night and s.place_kind = 'venue' and s.time_minutes is not null
    ),
    theirs as (
      select s.id, s.created_at, lore_private.core_place_key(s.name, s.latitude, s.longitude) as k,
             lore_private.night_minutes(s.time_minutes) as m
      from public.nights n
      join friends fr on fr.uid = n.user_id
      join public.stops s on s.night_id = n.id
      where n.date = v_night.date
        and n.user_id <> v_uid
        and n.visibility = 'public'
        and not lore_private.block_between(v_uid, n.user_id)
        -- Dec 13 security fix (Ben's review). The friends set includes anyone the caller
        -- tagged, and anyone can tag a private account they don't follow; this function
        -- reads that person's stops as its owner, so a venue/time match used to link them
        -- (count 1, linked_group_id set) and tell the caller where a private account was.
        -- Both sides must be able to see each other's account:
        --   * the caller may see the friend (not a private account they don't follow), and
        --   * the friend may see the caller (a private caller is linked only with their
        --     followers), so a private account's own save never links them into the group
        --     of someone who can't see them (set_stop_people would hand that person its id).
        and public.friend_profiles_can_view(n.user_id)
        and (not v_me_private
             or exists (select 1 from public.follows f
                        where f.follower_id = n.user_id and f.following_id = v_uid))
        -- Section 4b: never auto-link to a friend with the setting off, or to a night they left.
        and coalesce((select u.auto_link_nights from public.users u where u.id = n.user_id), true)
        and not exists (select 1 from lore_private.left_shared_nights l where l.night_id = n.id)
        and s.place_kind = 'venue'
        and s.time_minutes is not null
    )
    select m.id as mine, t.id as theirs
    from mine m
    join theirs t on t.k = m.k
    where m.k is not null and abs(m.m - t.m) <= 90
    order by abs(m.m - t.m), t.created_at, t.id
  loop
    select s.linked_group_id into v_mine from public.stops s where s.id = r.mine;
    select s.linked_group_id into v_their from public.stops s where s.id = r.theirs;
    -- Never merge two groups (a stop someone was taken out of stays out).
    continue when v_mine is not null and v_their is not null;
    update public.stops s
    set linked_group_id = coalesce(v_mine, v_their, r.theirs)
    where s.id in (r.mine, r.theirs) and s.linked_group_id is null;
    v_done := v_done || r.mine;
  end loop;

  return (select count(distinct x)::integer from unnest(v_done) x);
end $$;


-- 6. set_stop_people ---------------------------------------------------------------------
-- "Who was here" for one stop of the caller's own night. p_people is the whole
-- list the caller wants at that stop (themselves and anyone blocked either way
-- are ignored; at most 50). Writes night_tags with tagged_by = the caller, so the
-- usual block guard, push (once per person per night) and badge triggers run.
--   * Added: a per-stop tag. Someone with no tag on the night is then at this
--     stop only.
--   * Removed, tagged at it: their per-stop tag goes. Removed while at it through
--     a whole-night tag: they get per-stop tags for every other stop instead.
--     Taken off their last stop: their whole-night tag goes too.
--   * Removed, at it through a linked stop of their own: their stop leaves the
--     group (gets a group of its own, so link_my_night won't put it back).
-- Returns everyone at the stop afterwards, not the caller.
create or replace function public.set_stop_people(p_stop uuid, p_people uuid[])
returns uuid[]
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_stop   public.stops%rowtype;
  v_night  uuid;
  v_want   uuid[];
  v_tagged uuid[];
  p        uuid;
begin
  if v_uid is null then
    raise exception 'set_stop_people: not signed in' using errcode = '42501';
  end if;
  select s.* into v_stop
  from public.stops s join public.nights n on n.id = s.night_id
  where s.id = p_stop and n.user_id = v_uid;
  if v_stop.id is null then
    raise exception 'set_stop_people: not your stop' using errcode = '42501';
  end if;
  v_night := v_stop.night_id;
  perform pg_advisory_xact_lock(hashtextextended('lore.stop_people:' || v_night::text, 0));

  v_want := array(
    select distinct u.id
    from unnest(coalesce(p_people, '{}'::uuid[])) as x(id)
    join public.users u on u.id = x.id
    where u.id <> v_uid and not lore_private.block_between(v_uid, u.id)
    limit 50);

  -- Tagged at this stop now, by the rule.
  v_tagged := array(
    select distinct t.tagged_user_id
    from public.night_tags t
    where t.night_id = v_night
      and (t.stop_id = p_stop
           or (t.stop_id is null
               and not exists (select 1 from public.night_tags t2
                               where t2.night_id = v_night and t2.tagged_user_id = t.tagged_user_id
                                 and t2.stop_id is not null))));

  -- Removed people who were tagged.
  foreach p in array v_tagged loop
    continue when p = any(v_want);
    if exists (select 1 from public.night_tags t where t.night_id = v_night and t.tagged_user_id = p and t.stop_id = p_stop) then
      delete from public.night_tags t where t.night_id = v_night and t.tagged_user_id = p and t.stop_id = p_stop;
    else
      -- At every stop through the whole-night tag: every other stop instead.
      insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id)
      select v_night, p, v_uid, s.id from public.stops s
      where s.night_id = v_night and s.id <> p_stop
      on conflict on constraint night_tags_one_per_person do nothing;
    end if;
    if not exists (select 1 from public.night_tags t where t.night_id = v_night and t.tagged_user_id = p and t.stop_id is not null) then
      delete from public.night_tags t where t.night_id = v_night and t.tagged_user_id = p;
    end if;
  end loop;

  -- Added people.
  insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id)
  select v_night, w, v_uid, p_stop
  from unnest(v_want) as w
  where not (w = any(v_tagged))
  on conflict on constraint night_tags_one_per_person do nothing;

  -- Removed people who were here through a linked stop of their own. Only people the
  -- caller can see (no block either way, not a private account they don't follow): the
  -- app never shows the others, so it can't list them, and leaving them out must not
  -- take them out of the group (Dec 13 security fix).
  if v_stop.linked_group_id is not null then
    update public.stops s
    set linked_group_id = gen_random_uuid()
    from public.nights n
    where n.id = s.night_id
      and s.linked_group_id = v_stop.linked_group_id
      and s.id <> p_stop
      and n.user_id <> v_uid
      and not (n.user_id = any(v_want))
      and not lore_private.block_between(v_uid, n.user_id)
      and public.friend_profiles_can_view(n.user_id);
  end if;

  return array(
    select x.uid from (
      select t.tagged_user_id as uid
      from public.night_tags t
      where t.night_id = v_night
        and (t.stop_id = p_stop
             or (t.stop_id is null
                 and not exists (select 1 from public.night_tags t2
                                 where t2.night_id = v_night and t2.tagged_user_id = t.tagged_user_id
                                   and t2.stop_id is not null)))
      union
      -- Dec 13 security fix: a linked stop's owner is named only when the caller can see
      -- them (as shared_night names people), never across a block or a private account.
      select n.user_id
      from public.stops s join public.nights n on n.id = s.night_id
      where v_stop.linked_group_id is not null
        and s.linked_group_id = v_stop.linked_group_id and n.user_id <> v_uid
        and not lore_private.block_between(v_uid, n.user_id)
        and public.friend_profiles_can_view(n.user_id)
    ) x
    order by x.uid);
end $$;


-- 7. shared_night ---------------------------------------------------------------------------
-- The shared view of one night, for the caller. Computed on read.
--
-- Which nights: p_night (the caller must be able to read it:
-- caller_can_read_night) and every night with a stop in a link group of one of
-- its stops (one indexed hop), at most 40. Rows ("stops") are link groups; a
-- stop with no group is its own row.
--
-- People at a stop: each linked stop's owner, plus the people tagged at it by the
-- per-stop rule (tags hidden by a block between tagger and tagged don't count).
--
-- What the caller sees (MODEL.md "Visibility"):
--   * Their own night, whole.
--   * Someone else's night is split into runs: walk its stops in time order and
--     start a new run where a stop's companions (the people there other than
--     the owner) share nobody with the last stop that had companions. Stops with
--     no companions stay in the current run. The caller sees the runs of that
--     night that contain a stop they were at. So someone at your dinner never
--     sees your later party, its place or its people.
--   * A follower who was at none of p_night's stops sees p_night whole (as on
--     the night page today; MODEL.md open question 3).
--   * A row is shown when the caller sees at least one of its stops. People are
--     named only from public nights (or the caller's own), never across a block
--     either way, and never a private account the caller doesn't follow
--     (friend_profiles_can_view). Someone whose only stop in a shown row is on a
--     private night is one anonymous entry ("someone else who was there"): no
--     id, name, night, rank, lane or stops.
--   * A private place's name is shown only to people at that row; others get
--     name null and the area. It has no coordinates to hide.
--   * Partial viewer (sees some, not all, of p_night's stops): title is built
--     from the stops they see ("Pisellino, then Pacha"), never the owner's title.
--
-- Rank (top-5 rule): each named person's rank_position is rank_index + 1 of
-- their own night here, only when it's in their top 5 (always for the caller);
-- otherwise null, with ranked = true when that night is ranked.
--
-- Bounded: 40 nights, 20 rows, 12 people (more_stops / more_people say how many
-- were left out).
--
-- Shape:
-- { "night_id", "date", "title", "partial": bool, "owner_id",
--   "people": [{ "user_id", "name", "username", "avatar_url", "is_me", "night_id",
--                "has_own_night", "rank_position", "ranked", "ranked_count" (yours only),
--                "is_private" (the anonymous entry: every other field null/false) }],
--   "stops":  [{ "id" (the link group; lanes refer to it), "stop_id" (the stop the row
--                shows), "name" (null for a private place you weren't at), "area",
--                "category", "subtype", "time_minutes", "latitude", "longitude",
--                "place_kind", "people": [user_id], "added_by" (who logged it first),
--                "mine", "add_source_stop_id" }],
--   "lanes":  [{ "user_id", "stops": [id] }],
--   "more_people", "more_stops" }
-- Keys match the app branch's SBSharedNight decoder (claude/overlap-app) where they mean
-- the same thing.
-- add_source_stop_id: a stop the caller can pass to add_stop_to_my_night for this
-- row (null when the row is already theirs or they weren't tagged there).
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
                                        and (p.uid = v_uid or mn.rank_index < 5)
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


-- 8. Grants -----------------------------------------------------------------------------------
do $$
declare
  f text;
begin
  foreach f in array array[
    'public.add_stop_to_my_night(uuid, uuid)',
    'public.link_my_night(uuid)',
    'public.leave_shared_night(uuid)',
    'public.set_stop_people(uuid, uuid[])',
    'public.shared_night(uuid)'
  ] loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;


-- 9. Self-test (writes nothing; a failure undoes the whole file) ------------------------------
do $$
declare
  f text;
  v_fn oid;
begin
  foreach f in array array[
    'public.add_stop_to_my_night(uuid, uuid)', 'public.link_my_night(uuid)',
    'public.leave_shared_night(uuid)',
    'public.set_stop_people(uuid, uuid[])', 'public.shared_night(uuid)',
    'lore_private.caller_at_stop(uuid)'
  ] loop
    v_fn := to_regprocedure(f)::oid;
    if v_fn is null then raise exception 'Self-test: % is missing', f; end if;
    if not (select p.prosecdef from pg_proc p where p.oid = v_fn) then
      raise exception 'Self-test: % should be SECURITY DEFINER', f;
    end if;
    if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) c(setting)
                   where p.oid = v_fn and c.setting like 'search_path=%') then
      raise exception 'Self-test: % has no pinned search_path', f;
    end if;
    if has_function_privilege('anon', v_fn, 'EXECUTE')
       or not has_function_privilege('authenticated', v_fn, 'EXECUTE') then
      raise exception 'Self-test: % grants are wrong (authenticated only)', f;
    end if;
    if exists (select 1 from pg_proc p, aclexplode(p.proacl) a
               where p.oid = v_fn and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
      raise exception 'Self-test: PUBLIC can execute %', f;
    end if;
  end loop;
  if has_column_privilege('authenticated', 'public.stops', 'linked_group_id', 'UPDATE') then
    raise exception 'Self-test: authenticated must not update stops.linked_group_id';
  end if;
  if not exists (select 1 from pg_trigger where tgname = 'stops_linked_group_guard' and not tgisinternal) then
    raise exception 'Self-test: stops_linked_group_guard trigger is missing';
  end if;
  if not exists (select 1 from pg_policy where polname = 'private_places_hide_stops'
                 and polrelid = 'public.stops'::regclass and not polpermissive) then
    raise exception 'Self-test: private_places_hide_stops is missing or not restrictive';
  end if;
  if not has_column_privilege('authenticated', 'public.users', 'auto_link_nights', 'UPDATE')
     or has_column_privilege('anon', 'public.users', 'auto_link_nights', 'UPDATE')
     or has_table_privilege('authenticated', 'lore_private.left_shared_nights', 'SELECT') then
    raise exception 'Self-test: auto_link_nights / left_shared_nights grants are wrong';
  end if;
  if exists (select 1 from public.stops where place_kind <> 'venue') then
    raise exception 'Self-test: existing stops should all be venues';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
