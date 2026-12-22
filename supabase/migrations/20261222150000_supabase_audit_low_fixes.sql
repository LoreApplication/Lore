-- 20261222150000_supabase_audit_low_fixes.sql
--
-- Third pass of the Dec 22 2026 audit of the Supabase backend: the Low findings that need no app
-- change.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as postgres, after
-- 20261222140000_rate_limits_and_scaling.sql. It neither needs nor touches the held
-- 20261217220000_night_photos_bucket_private.sql. If the guard, the self-test or anything else
-- fails, nothing changes; only the three scheduled jobs come after the commit. Safe to re-run.
--
-- No RPC changes its name, arguments, grants or answer shape, so every app build keeps working.
-- Two answers change: username_is_available says false for a name outside A-Z a-z 0-9 _ and "."
-- and clip_night never offers a friend's photo as the cover.
--
-- What changes (audit ids)
--   1. O8   Linking, leaving, rejoining and deleting lock the nights involved, not the whole date.
--   2. O9   A follow and a block, or a follow and "make private", take turns per account.
--   3. O10  reset_night_share(p_night_id): the owner ends every share link of a night. New RPC.
--   4. O12  The App Clip cover is the owner's own photo.
--   5. O13  Deleting a night (or an account) queues the files friends added to it. The
--           storage-cleanup Edge Function removes them through the Storage API.
--      O22  The night leaves the private Explore tables in the same moment.
--   6. O14  The nightly digest's window moves on once push-notify has answered 2xx.
--   7. O17  Phone hashes on pending tags are keyed (HMAC) with a secret from Vault, made here.
--   8. O23  Renaming a stop refreshes friends who logged its old place too.
--   9. O24  Reading nights looks up who you follow, have blocked and were tagged by once per query,
--           not once per night. Same rows.
--  10. O25  New and changed usernames are A-Z a-z 0-9 _ and "." only. Existing names stay.
--  11. O26  Pass 1's length limits are checked against existing rows, wherever none break them.
--  12. O27  Hourly caps on places saved (1,000) and files uploaded (2,000).
--  13. O15  app_errors older than 90 days are deleted daily. THIS DELETES DATA on its first run.
--
-- Deploy storage-cleanup with JWT verification off (docs/push-notifications.md). Until then the
-- queue just grows. It uses the webhook secret push-notify already has.
--
-- Locks: writes to pending_night_tags, users, nights, follows, blocks, stops and want_to_do wait
-- while this runs (moments at today's size).
--
-- Re-running an older file puts its version of a function back: 20261214031345 (link_my_night),
-- 20261215171341 and 20261215171347 (leave, rejoin, delete), 20261208120000 and 20261209050000
-- (follows), 20261214015244 (digest), 20261214045056 (refresh_explore), 20261217210000 (claim by
-- phone), 20261220150001 (clip_night), 20261209070000 (nights_select), 20261222130000 (badges).
-- Run this one again after any of them.
--
-- Tests: supabase/tests/supabase_audit_low_fixes.sql.

begin;

set local lock_timeout = '10s';

-- 0. Guard ------------------------------------------------------------------------------------
do $$
declare
  v_missing text;
begin
  select string_agg(x.what, ', ') into v_missing
  from (values
    ('lore_private.hourly_write_cap() (20261222140000)',
                                    to_regprocedure('lore_private.hourly_write_cap()') is not null),
    ('public.users_username_folded_key or _idx (20261222130000)',
                                    to_regclass('public.users_username_folded_key') is not null
                                    or to_regclass('public.users_username_folded_idx') is not null),
    ('public.link_my_night(uuid)',  to_regprocedure('public.link_my_night(uuid)') is not null),
    ('public.delete_night(uuid)',   to_regprocedure('public.delete_night(uuid)') is not null),
    ('public.rejoin_night(uuid)',   to_regprocedure('public.rejoin_night(uuid)') is not null),
    ('lore_private.night_leave_links', to_regclass('lore_private.night_leave_links') is not null),
    ('public.request_follow(uuid)', to_regprocedure('public.request_follow(uuid)') is not null),
    ('public.blocks',               to_regclass('public.blocks') is not null),
    ('public.night_share_links (20261219200100)',
                                    to_regclass('public.night_share_links') is not null),
    ('public.clip_night(uuid, text, text) (20261220150001)',
                                    to_regprocedure('public.clip_night(uuid, text, text)') is not null),
    ('public.claim_pending_night_tags_by_phone() (20261217210000)',
                                    to_regprocedure('public.claim_pending_night_tags_by_phone()') is not null),
    ('lore_private.shared_night_digest_state (20261214015244)',
                                    to_regclass('lore_private.shared_night_digest_state') is not null),
    ('lore_private.refresh_explore() (20261214045056)',
                                    to_regprocedure('lore_private.refresh_explore()') is not null),
    ('extensions.hmac (pgcrypto)',  to_regprocedure('extensions.hmac(text, text, text)') is not null)
  ) as x(what, present)
  where not x.present;
  if v_missing is not null then
    raise exception 'Apply the earlier migrations first. Missing: %. Nothing was changed.', v_missing;
  end if;
end $$;


-- 1. Shared nights: a lock per night (O8) ---------------------------------------------------------
-- One lock per date made everyone who was out that day wait in one line. What these functions must
-- not do at once is touch the same links, so each locks the nights those links run between: any two
-- that share a link share a night, and wait for each other; the rest don't.
--
-- Every night linked to these: through a group of stops, a link kept from when someone left, or a
-- "Rank it too" copy. A group is named after a stop, whose night counts too.
create or replace function lore_private.nights_linked_to(p_nights uuid[])
returns uuid[]
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_all  uuid[] := p_nights;
  v_next uuid[];
begin
  loop
    with groups as (
      select s.linked_group_id as g from public.stops s where s.night_id = any (v_all) and s.linked_group_id is not null
      union
      select s.id from public.stops s where s.night_id = any (v_all)
      union
      select k.group_id from lore_private.night_leave_links k where k.night_id = any (v_all)
      union
      select k.group_id from public.stops s join lore_private.night_leave_links k on k.stop_id = s.id
      where s.night_id = any (v_all)
    )
    select array(
      select x.id from pg_catalog.unnest(v_all) as x(id) where x.id is not null
      union
      select s.night_id from groups join public.stops s on s.linked_group_id = groups.g
      union
      select s.night_id from groups join public.stops s on s.id = groups.g
      union
      select k.night_id from groups join lore_private.night_leave_links k on k.group_id = groups.g
      union
      select s.night_id from groups join lore_private.night_leave_links k on k.group_id = groups.g
                                    join public.stops s on s.id = k.stop_id
      union
      select n.id from public.nights n where n.tagged_from_night_id = any (v_all)
      union
      select n.tagged_from_night_id from public.nights n
      where n.id = any (v_all) and n.tagged_from_night_id is not null
      union
      select u.id from lore_private.night_leaves l cross join pg_catalog.unnest(l.nights_left) as u(id)
      where l.night_id = any (v_all)
    ) into v_next;
    exit when v_next <@ v_all;
    v_all := v_next;
  end loop;
  return v_next;
end $$;

-- Locks these nights and every night linked to them until the transaction ends, and returns them.
-- Always lowest key first, so two callers can't hold what the other wants. If a link was added
-- while this waited, taking the extra lock now could break that order: it lets go of everything
-- (leaving the inner block with an error does that) and starts again with the longer list.
create or replace function lore_private.lock_linked_nights(p_nights uuid[])
returns uuid[]
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_nights uuid[] := lore_private.nights_linked_to(p_nights);
  v_now    uuid[];
  v_key    bigint;
begin
  for i in 1..20 loop
    begin
      for v_key in
        select distinct pg_catalog.hashtextextended('lore.night_links:' || x.id::text, 0)
        from pg_catalog.unnest(v_nights) as x(id) order by 1
      loop
        perform pg_catalog.pg_advisory_xact_lock(v_key);
      end loop;
      v_now := lore_private.nights_linked_to(p_nights);
      if v_now <@ v_nights then
        return v_nights;
      end if;
      raise exception using errcode = 'LORE8';
    exception when sqlstate 'LORE8' then
      v_nights := v_now;
    end;
  end loop;
  raise exception 'These nights are changing too fast. Try again.' using errcode = '40001';
end $$;

-- The stops link_my_night may link: 20261214031345's rules, moved here because it now asks twice.
create or replace function lore_private.link_candidates(p_night uuid, p_uid uuid, p_date text, p_me_private boolean)
returns table (mine uuid, theirs uuid, their_night uuid, pos bigint)
language sql
stable
security definer
set search_path = ''
as $$
  with friends as (
    select f.following_id as uid
    from public.follows f
    join public.follows b on b.follower_id = f.following_id and b.following_id = p_uid
    where f.follower_id = p_uid
    union
    -- Dec 14 hardening: someone the caller tagged on this night, only if they let the caller
    -- in (follow the caller, or are a private account the caller follows). A tag alone is not
    -- a relationship: anyone can tag a public account.
    select t.tagged_user_id from public.night_tags t
    where t.night_id = p_night
      and lore_private.tag_links_people(p_uid, t.tagged_user_id)
    union
    -- Dec 14 hardening: an owner who tagged the caller on their night this date, only if the
    -- caller let them in (the caller's automatic run after a save is not consent to a stranger
    -- who tagged them).
    select n.user_id from public.night_tags t join public.nights n on n.id = t.night_id
    where t.tagged_user_id = p_uid and n.date = p_date
      and t.tagged_by = n.user_id
      and lore_private.tag_links_people(n.user_id, p_uid)
  ),
  mine as (
    select s.id, lore_private.core_place_key(s.name, s.latitude, s.longitude) as k,
           lore_private.night_minutes(s.time_minutes) as m
    from public.stops s
    where s.night_id = p_night and s.place_kind = 'venue' and s.time_minutes is not null
  ),
  theirs as (
    select s.id, s.night_id, s.created_at, lore_private.core_place_key(s.name, s.latitude, s.longitude) as k,
           lore_private.night_minutes(s.time_minutes) as m
    from public.nights n
    join friends fr on fr.uid = n.user_id
    join public.stops s on s.night_id = n.id
    where n.date = p_date
      and n.user_id <> p_uid
      and n.visibility = 'public'
      and not lore_private.block_between(p_uid, n.user_id)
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
      and (not p_me_private
           or exists (select 1 from public.follows f
                      where f.follower_id = n.user_id and f.following_id = p_uid))
      -- Section 4b: never auto-link to a friend with the setting off, or to a night they left.
      and coalesce((select u.auto_link_nights from public.users u where u.id = n.user_id), true)
      and not exists (select 1 from lore_private.left_shared_nights l where l.night_id = n.id)
      and s.place_kind = 'venue'
      and s.time_minutes is not null
  )
  select m.id, t.id, t.night_id, row_number() over (order by abs(m.m - t.m), t.created_at, t.id)
  from mine m
  join theirs t on t.k = m.k
  where m.k is not null and abs(m.m - t.m) <= 90;
$$;

revoke all on function lore_private.nights_linked_to(uuid[]) from public, anon, authenticated, service_role;
revoke all on function lore_private.lock_linked_nights(uuid[]) from public, anon, authenticated, service_role;
revoke all on function lore_private.link_candidates(uuid, uuid, text, boolean) from public, anon, authenticated, service_role;

-- The same four functions; only the lock differs.
CREATE OR REPLACE FUNCTION public.link_my_night(p_night uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid   uuid := auth.uid();
  v_night public.nights%rowtype;
  v_me_private boolean;
  r       record;
  v_mine  uuid;
  v_their uuid;
  v_done  uuid[] := '{}';
  v_locked uuid[];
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

  -- Dec 13 security fix (Ben's review): see link_candidates.
  v_me_private := coalesce((select u.is_private from public.users u where u.id = v_uid), false);

  -- Two friends saving the same night at once don't race. Nobody to link with: nothing to lock.
  v_locked := array(select distinct c.their_night
                    from lore_private.link_candidates(p_night, v_uid, v_night.date, v_me_private) c);
  if cardinality(v_locked) = 0 then
    return 0;
  end if;
  v_locked := lore_private.lock_linked_nights(v_locked || p_night);

  for r in
    select c.mine, c.theirs
    from lore_private.link_candidates(p_night, v_uid, v_night.date, v_me_private) c
    -- One saved while this waited: that friend's own save links it, and sees this night.
    where c.their_night = any (v_locked)
    order by c.pos
  loop
    select s.linked_group_id into v_mine from public.stops s where s.id = r.mine;
    select s.linked_group_id into v_their from public.stops s where s.id = r.theirs;
    -- Never merge two groups (a stop someone was taken out of stays out).
    continue when v_mine is not null and v_their is not null;
    -- leave_night: nor join two sides where one person has left another's night,
    -- counting everyone already in either stop's group.
    continue when exists (
      select 1
      from public.stops a, public.stops b
      where (a.id = r.mine or a.linked_group_id = v_mine)
        and (b.id = r.theirs or b.linked_group_id = v_their)
        and lore_private.left_between(a.night_id, b.night_id));
    update public.stops s
    set linked_group_id = coalesce(v_mine, v_their, r.theirs)
    where s.id in (r.mine, r.theirs) and s.linked_group_id is null;
    v_done := v_done || r.mine;
  end loop;

  return (select count(distinct x)::integer from unnest(v_done) x);
end $function$;

CREATE OR REPLACE FUNCTION public.leave_night(p_night_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
declare
  v_uid    uuid := auth.uid();
  v_tags   jsonb;
  v_copies uuid[];
  v_tied   uuid[];
  v_mine   uuid;
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;

  if not exists (select 1 from public.nights n where n.id = p_night_id and n.user_id <> v_uid) then
    return;
  end if;
  -- link_my_night's lock, so a save can't link the two meanwhile. A double tap waits
  -- here too, and then finds nothing left to do.
  perform lore_private.lock_linked_nights(array[p_night_id]);

  -- What there is to leave, read before any of it goes.
  select jsonb_agg(jsonb_build_object('stop_id', t.stop_id, 'tagged_by', t.tagged_by,
                                      'created_at', t.created_at))
  into v_tags
  from public.night_tags t
  where t.night_id = p_night_id
    and t.tagged_user_id = v_uid;
  v_copies := array(select n.id from public.nights n
                    where n.tagged_from_night_id = p_night_id and n.user_id = v_uid);
  v_tied := array(select t.id from lore_private.nights_tied_to(p_night_id, v_uid) as t(id));
  if v_tags is null and cardinality(v_tied) = 0 then
    return;
  end if;

  insert into lore_private.night_leaves (night_id, user_id, tags, copies, nights_left)
  values (p_night_id, v_uid, coalesce(v_tags, '[]'::jsonb), v_copies,
          array(select t.id from unnest(v_tied) as t(id)
                where not exists (select 1 from lore_private.left_shared_nights l
                                  where l.night_id = t.id)))
  on conflict (night_id, user_id) do nothing;
  insert into lore_private.night_leave_links (night_id, stop_id, group_id)
  select p_night_id, s.id, s.linked_group_id
  from public.stops s
  where s.night_id = any(v_tied)
    and s.linked_group_id is not null
  on conflict (night_id, stop_id) do nothing;

  delete from public.night_tags t
  where t.night_id = p_night_id
    and t.tagged_user_id = v_uid;

  -- A night already left, with nothing linked since, is as it should be.
  for v_mine in
    select t.id from unnest(v_tied) as t(id)
    where not exists (select 1 from lore_private.left_shared_nights l where l.night_id = t.id)
       or exists (select 1 from public.stops s
                  where s.night_id = t.id and s.linked_group_id is not null)
  loop
    perform public.leave_shared_night(v_mine);
  end loop;

  update public.nights n
  set tagged_from_night_id = null
  where n.tagged_from_night_id = p_night_id
    and n.user_id = v_uid;
end
$function$;

CREATE OR REPLACE FUNCTION public.rejoin_night(p_night_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid        uuid := auth.uid();
  v_owner      uuid;
  v_me_private boolean;
  v_leave      lore_private.night_leaves%rowtype;
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;

  select n.user_id into v_owner
  from public.nights n
  where n.id = p_night_id
    and lore_private.night_open_to_caller(n.id);
  if not found then
    return false;
  end if;
  perform lore_private.lock_linked_nights(array[p_night_id]);

  -- First, or the triggers below would undo the rest.
  delete from lore_private.night_leaves l
  where l.night_id = p_night_id
    and l.user_id = v_uid
  returning l.* into v_leave;

  if found then
    -- The push_night_tags trigger reads this: their own tap shouldn't send them
    -- "tagged you on a night".
    perform pg_catalog.set_config('lore.rejoining', 'on', true);
    insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id, created_at)
    select p_night_id, v_uid, t.tagged_by, t.stop_id, t.created_at
    from pg_catalog.jsonb_to_recordset(v_leave.tags)
           as t(stop_id uuid, tagged_by uuid, created_at timestamptz)
    where t.stop_id is null
       or exists (select 1 from public.stops s where s.id = t.stop_id and s.night_id = p_night_id)
    on conflict on constraint night_tags_one_per_person do nothing;
    -- Every stop they were tagged at is gone: the night itself, then.
    if pg_catalog.jsonb_array_length(v_leave.tags) > 0
       and not exists (select 1 from public.night_tags t
                       where t.night_id = p_night_id and t.tagged_user_id = v_uid) then
      insert into public.night_tags (night_id, tagged_user_id, tagged_by)
      values (p_night_id, v_uid, v_owner);
    end if;
    perform pg_catalog.set_config('lore.rejoining', '', true);

    -- Automatic linking again, unless they have tapped Leave on that night since
    -- (leave_shared_night moves left_at).
    delete from lore_private.left_shared_nights l
    where l.night_id = any (v_leave.nights_left)
      and l.user_id = v_uid
      and l.left_at = v_leave.left_at;

    update public.nights n
    set tagged_from_night_id = p_night_id
    where n.id = any (v_leave.copies)
      and n.user_id = v_uid
      and n.tagged_from_night_id is null;

    v_me_private := coalesce((select u.is_private from public.users u where u.id = v_uid), false);

    -- stops_respect_night_leave still keeps a stop out of a group that holds
    -- another night they have left.
    update public.stops s
    set linked_group_id = k.group_id
    from lore_private.night_leave_links k, public.nights n
    where k.night_id = p_night_id
      and s.id = k.stop_id
      and n.id = s.night_id
      and n.user_id = v_uid
      and s.linked_group_id is null
      -- Blocks and privacy (review of #243, finding 2): not back into a group with
      -- anyone link_my_night wouldn't link them with now, on either side.
      and not exists (
        select 1
        from public.stops o
        join public.nights onight on onight.id = o.night_id
        where o.linked_group_id = k.group_id
          and onight.user_id <> v_uid
          and (onight.visibility <> 'public'
               or lore_private.block_between(v_uid, onight.user_id)
               or not public.friend_profiles_can_view(onight.user_id)
               or (v_me_private
                   and not exists (select 1 from public.follows f
                                   where f.follower_id = onight.user_id
                                     and f.following_id = v_uid))));
    -- Every saved link goes, put back or not.
    delete from lore_private.night_leave_links k
    using public.stops s, public.nights n
    where k.night_id = p_night_id
      and s.id = k.stop_id
      and n.id = s.night_id
      and n.user_id = v_uid;
  end if;

  return exists (select 1 from public.night_tags t
                 where t.night_id = p_night_id and t.tagged_user_id = v_uid)
      or exists (select 1 from lore_private.nights_tied_to(p_night_id, v_uid));
end
$function$;

CREATE OR REPLACE FUNCTION public.delete_night(p_night_id uuid)
 RETURNS TABLE(bucket_id text, name text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;

  if exists (select 1 from public.nights n where n.id = p_night_id and n.user_id = v_uid) then
    -- link_my_night's lock, so a friend saving the same night at this moment can't
    -- link a stop to one that is going.
    perform lore_private.lock_linked_nights(array[p_night_id]);

    -- Friends' stops whose group is named after a stop on this night: a fresh
    -- name per group (see 20261214130000's header).
    with labels as materialized (
      select s.id as old_label, pg_catalog.gen_random_uuid() as new_label
      from public.stops s
      where s.night_id = p_night_id
    ), kept as (
      update lore_private.night_leave_links k
      set group_id = l.new_label
      from labels l
      where k.group_id = l.old_label
        and k.night_id <> p_night_id
    )
    update public.stops f
    set linked_group_id = l.new_label
    from labels l
    where f.linked_group_id = l.old_label
      and f.night_id <> p_night_id;

    -- Leavers: the nights that leaving this night took out of automatic linking
    -- go back in, as rejoin_night would put them back. The night_leaves rows that
    -- say which ones cascade away with the night below. Not a night its owner has
    -- tapped Leave on since (leave_shared_night moves left_at).
    delete from lore_private.left_shared_nights x
    using lore_private.night_leaves l
    where l.night_id = p_night_id
      and x.night_id = any (l.nights_left)
      and x.user_id = l.user_id
      and x.left_at = l.left_at;

    -- The line suggested_follows shows when the night can't be read.
    update public.user_follow_suggestions g
    set reason = 'You were out together', reason_night_id = null
    where g.reason_night_id = p_night_id;

    delete from public.nights n
    where n.id = p_night_id
      and n.user_id = v_uid;
  end if;

  -- Only the caller's folder, and only for a night that is gone: the files of a
  -- night that still exists are never offered up for deletion.
  return query
    select o.bucket_id::text, o.name::text
    from storage.objects o
    where o.bucket_id in ('night-photos', 'night-cards')
      and (storage.foldername(o.name))[1] = v_uid::text
      and pg_catalog.lower((storage.foldername(o.name))[2]) = p_night_id::text
      and not exists (select 1 from public.nights n where n.id = p_night_id)
    order by 1, 2;
end
$function$;


-- 2. Follows, blocks and going private take turns (O9) ----------------------------------------------
-- One lock per account being followed. A follow shares it, so follows never wait for each other; a
-- block and a change of is_private take it alone. Whatever comes second sees what the first did.
create or replace function lore_private.lock_follow_targets(p_users uuid[], p_shared boolean)
returns void
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_key bigint;
begin
  for v_key in
    select distinct pg_catalog.hashtextextended('lore.follow_target:' || x.id::text, 0)
    from pg_catalog.unnest(p_users) as x(id) where x.id is not null order by 1
  loop
    if p_shared then
      perform pg_catalog.pg_advisory_xact_lock_shared(v_key);
    else
      perform pg_catalog.pg_advisory_xact_lock(v_key);
    end if;
  end loop;
end $$;

create or replace function lore_private.follow_target_lock()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_table_name = 'blocks' then
    -- Both ways round: a block ends follows in both directions.
    perform lore_private.lock_follow_targets(array[new.blocker_id, new.blocked_id], false);
  else
    perform lore_private.lock_follow_targets(array[new.following_id], true);
  end if;
  return new;
end $$;

revoke all on function lore_private.lock_follow_targets(uuid[], boolean) from public, anon, authenticated, service_role;
revoke all on function lore_private.follow_target_lock() from public, anon, authenticated;

-- "a_" so it runs before the triggers that read the block and is_private (they run by name).
create or replace trigger a_follow_target_lock before insert or update on public.follows
  for each row execute function lore_private.follow_target_lock();
create or replace trigger a_follow_target_lock before insert on public.blocks
  for each row execute function lore_private.follow_target_lock();

-- The same three functions with one lock line added to each.
CREATE OR REPLACE FUNCTION public.request_follow(p_target uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_uid     uuid := auth.uid();
  v_private boolean;
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;

  if p_target is null or p_target = v_uid then
    raise exception 'You can''t follow this account.' using errcode = '22023';
  end if;

  -- Before is_private and the block are read: either change waits for this, or is done.
  perform lore_private.lock_follow_targets(array[p_target], true);

  select u.is_private into v_private
  from public.users u
  where u.id = p_target;

  if not found then
    raise exception 'That account is no longer there.' using errcode = 'P0002';
  end if;

  -- Either of you has blocked the other: no follow, no request.
  if lore_private.block_between(v_uid, p_target) then
    raise exception 'You can''t follow this account.' using errcode = '42501';
  end if;

  -- Already following: nothing to do, and no request should be left behind.
  if exists (select 1 from public.follows f
             where f.follower_id = v_uid and f.following_id = p_target) then
    delete from public.follow_requests r
    where r.requester_id = v_uid and r.target_id = p_target;
    return 'following';
  end if;

  if v_private then
    insert into public.follow_requests (requester_id, target_id)
    values (v_uid, p_target)
    on conflict (requester_id, target_id) do nothing;
    return 'requested';
  end if;

  -- A public account: the same follow the app has always written.
  insert into public.follows (follower_id, following_id)
  select v_uid, p_target
  where not exists (select 1 from public.follows f
                    where f.follower_id = v_uid and f.following_id = p_target)
  on conflict do nothing;

  delete from public.follow_requests r
  where r.requester_id = v_uid and r.target_id = p_target;

  return 'following';
end $function$;

CREATE OR REPLACE FUNCTION public.accept_follow_request(p_requester uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;

  -- Before the block check, so a block at this moment is either done or waits.
  perform lore_private.lock_follow_targets(array[v_uid], true);

  delete from public.follow_requests r
  where r.requester_id = p_requester and r.target_id = v_uid;

  if not found then
    return false;
  end if;

  -- Blocked since they asked: the request is gone (deleted above), no follow.
  if lore_private.block_between(p_requester, v_uid) then
    return false;
  end if;

  insert into public.follows (follower_id, following_id)
  select p_requester, v_uid
  where not exists (select 1 from public.follows f
                    where f.follower_id = p_requester and f.following_id = v_uid)
  on conflict do nothing;

  return true;
end $function$;

CREATE OR REPLACE FUNCTION public.set_account_private(p_private boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;

  if p_private is null then
    raise exception 'p_private must be true or false.' using errcode = '22004';
  end if;

  if p_private and not public.friend_profiles_enforced() then
    raise exception 'Private accounts aren''t switched on yet.' using errcode = 'LORE2';
  end if;

  -- Waits for follows of this account on their way in; later ones see the new setting.
  perform lore_private.lock_follow_targets(array[v_uid], false);

  update public.users u
  set is_private = p_private
  where u.id = v_uid;

  if not found then
    raise exception 'That account is no longer there.' using errcode = 'P0002';
  end if;

  if not p_private then
    insert into public.follows (follower_id, following_id)
    select r.requester_id, r.target_id
    from public.follow_requests r
    where r.target_id = v_uid
      and exists (select 1 from public.users u where u.id = r.requester_id)
      and not lore_private.block_between(r.requester_id, r.target_id)
      and not exists (select 1 from public.follows f
                      where f.follower_id = r.requester_id
                        and f.following_id = r.target_id)
    on conflict do nothing;

    delete from public.follow_requests r
    where r.target_id = v_uid;
  end if;

  return p_private;
end $function$;


-- 3. Reset a night's share links (O10) ---------------------------------------------------------------
-- Every link the owner has shared for this night stops working at once, in the app and in the App
-- Clip. The next share makes a new one (night_share_token). Asks already sent stay. Returns how
-- many links were ended: 0 for none, or for a night that isn't the caller's.
create or replace function public.reset_night_share(p_night_id uuid)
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
    raise exception 'Sign in to reset this link.' using errcode = '42501';
  end if;
  delete from public.night_share_links l
  using public.nights n
  where l.night_id = p_night_id and n.id = l.night_id and n.user_id = v_uid;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

revoke all on function public.reset_night_share(uuid) from public, anon;
grant execute on function public.reset_night_share(uuid) to authenticated;


-- 4. The App Clip cover (O12) --------------------------------------------------------------------------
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
            order by pt.created_at, pt.id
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


-- 5. What a deleted night leaves behind (O13, O22) -------------------------------------------------------
-- Files friends added to a night that is gone. delete_night hands the owner their own files to
-- delete; nobody was handed these. SQL can't delete a Storage file, only its row, so the
-- storage-cleanup Edge Function does it.
create table if not exists lore_private.storage_cleanup_queue (
  id          bigint generated always as identity primary key,
  bucket_id   text not null,
  name        text not null,
  night_id    uuid not null,
  queued_at   timestamptz not null default now(),
  attempts    integer not null default 0,
  next_try_at timestamptz not null default now(),
  constraint storage_cleanup_queue_file unique (bucket_id, name)
);
create index if not exists storage_cleanup_queue_due_idx on lore_private.storage_cleanup_queue (next_try_at);
alter table lore_private.storage_cleanup_queue enable row level security;
revoke all on table lore_private.storage_cleanup_queue from public, anon, authenticated;

-- On nights, so it covers delete_night and account deletion alike.
create or replace function lore_private.nights_deleted_cleanup()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from old_rows) then
    return null;
  end if;
  -- Explore. Shared with other deletes; refresh_explore takes it alone for its last moment. Rows a
  -- refresh is replacing right now are skipped: it drops this night itself before it commits.
  perform pg_catalog.pg_advisory_xact_lock_shared(pg_catalog.hashtext('lore_private.explore_deletes'));
  delete from lore_private.explore_routes r
  where r.ctid = any (array(select x.ctid from lore_private.explore_routes x
                            where x.night_id in (select o.id from old_rows o) for update skip locked));
  delete from lore_private.explore_visits v
  where v.ctid = any (array(select x.ctid from lore_private.explore_visits x
                            where x.night_id in (select o.id from old_rows o) for update skip locked));

  -- A leftover file is never worth failing a delete over.
  begin
    insert into lore_private.storage_cleanup_queue (bucket_id, name, night_id)
    select f.bucket_id, f.name, o.id
    from storage.objects f
    join old_rows o on o.id::text = pg_catalog.lower((storage.foldername(f.name))[2])
    where f.bucket_id in ('night-photos', 'night-cards')
      and pg_catalog.lower((storage.foldername(f.name))[1]) <> o.user_id::text
    on conflict (bucket_id, name) do nothing;
  exception when others then
    raise warning 'nights_deleted_cleanup: %', sqlerrm;
  end;
  return null;
end $$;

revoke all on function lore_private.nights_deleted_cleanup() from public, anon, authenticated;

create or replace trigger nights_deleted_cleanup after delete on public.nights
  referencing old table as old_rows
  for each statement execute function lore_private.nights_deleted_cleanup();

-- The next files to remove. Taking one sets its next try an hour or more away, so two runs don't
-- share files and a run that dies is made up for. After 10 tries a row stays, for a person to look at.
create or replace function public.take_storage_cleanup(p_limit integer default 100)
returns table (id bigint, bucket_id text, name text)
language plpgsql
volatile
security definer
set search_path = ''
as $$
#variable_conflict use_column
begin
  -- Gone already (the friend deleted it, or their account), or its night is back.
  delete from lore_private.storage_cleanup_queue q
  where not exists (select 1 from storage.objects f where f.bucket_id = q.bucket_id and f.name = q.name)
     or exists (select 1 from public.nights n where n.id = q.night_id);

  return query
    update lore_private.storage_cleanup_queue q
    set attempts = q.attempts + 1,
        next_try_at = pg_catalog.now() + (q.attempts + 1) * interval '1 hour'
    where q.id = any (array(
      select w.id from lore_private.storage_cleanup_queue w
      where w.next_try_at <= pg_catalog.now() and w.attempts < 10
      order by w.next_try_at, w.id
      limit least(greatest(coalesce(p_limit, 100), 1), 1000)
      for update skip locked))
    returning q.id, q.bucket_id, q.name;
end $$;

-- Crosses off the ones that really are gone from Storage, and returns how many.
create or replace function public.finish_storage_cleanup(p_ids bigint[])
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_n integer;
begin
  delete from lore_private.storage_cleanup_queue q
  where q.id = any (p_ids)
    and not exists (select 1 from storage.objects f where f.bucket_id = q.bucket_id and f.name = q.name);
  get diagnostics v_n = row_count;
  return v_n;
end $$;

revoke all on function public.take_storage_cleanup(integer) from public, anon, authenticated;
revoke all on function public.finish_storage_cleanup(bigint[]) from public, anon, authenticated;
grant execute on function public.take_storage_cleanup(integer) to service_role;
grant execute on function public.finish_storage_cleanup(bigint[]) to service_role;

-- Calls the Edge Function when there is something to do. Like send_shared_night_digest: quiet until
-- pg_net and the webhook secret are there.
create or replace function lore_private.send_storage_cleanup()
returns void
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $$
declare
  v_secret text;
begin
  if not exists (select 1 from lore_private.storage_cleanup_queue q where q.next_try_at <= now() and q.attempts < 10)
     or to_regclass('vault.decrypted_secrets') is null
     or to_regprocedure('net.http_post(text, jsonb, jsonb, jsonb, integer)') is null then
    return;
  end if;
  execute $q$select ds.decrypted_secret from vault.decrypted_secrets ds
             where ds.name = 'push_webhook_secret' limit 1$q$ into v_secret;
  if v_secret is null or length(v_secret) < 16 then
    return;
  end if;
  execute $q$select net.http_post(
              url := 'https://uuvmkntzriiwnrqbjdtg.supabase.co/functions/v1/storage-cleanup',
              body := '{}'::jsonb, params := '{}'::jsonb, headers := $1, timeout_milliseconds := 5000)$q$
  using jsonb_build_object('content-type', 'application/json', 'x-push-secret', v_secret);
exception when others then
  raise warning 'send_storage_cleanup: %', sqlerrm;
end $$;

revoke all on function lore_private.send_storage_cleanup() from public, anon, authenticated;

-- The same refresh; only the step before the last query is new.
CREATE OR REPLACE FUNCTION lore_private.refresh_explore()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_visits integer;
begin
  -- One run at a time.
  if not pg_try_advisory_xact_lock(hashtext('lore_private.refresh_explore')) then
    return 0;
  end if;

  delete from lore_private.explore_routes;
  delete from lore_private.explore_visits;

  with night_info as (
    select n.id as night_id, n.user_id as person, n.created_at as logged_at,
           n.visibility = 'public'
             and exists (select 1 from lore_private.explore_people(null) pe where pe.person = n.user_id) as countable,
           -- Logged before 7 AM under that day's date: it is about the night before
           -- (LoreCore nightOfDate). A "Rank it too" copy keeps its original's date, so it
           -- goes by when the original was logged. By its own, one night could be two dates.
           case when l.logged_local::date = d.day and extract(hour from l.logged_local) < 7
                then d.day - 1 else d.day end as night_day
    from public.nights n
    left join public.nights src on src.id = n.tagged_from_night_id and src.date = n.date
    cross join lateral (select lore_private.safe_date(n.date::text) as day) d
    cross join lateral (
      select coalesce(src.created_at, n.created_at) at time zone 'America/New_York' as logged_local
    ) l
  ),
  timed as (
    select s.id as stop_id, ni.night_id, ni.person, ni.countable, ni.logged_at,
           s.name::text as spot_name, nullif(btrim(s.area::text), '') as spot_area,
           btrim(s.category::text) as spot_category, s.place_kind,
           s.latitude as raw_lat, s.longitude as raw_lng, s.sort_order, s.created_at as stop_added_at,
           md5(lore_private.core_place_key(s.name::text, s.latitude, s.longitude)) as place_id,
           (ni.night_day + make_interval(mins => m.minutes)) at time zone 'America/New_York' as happened_at
    from public.stops s
    join night_info ni on ni.night_id = s.night_id
    cross join lateral (
      select case when s.time_minutes between 0 and 419 then s.time_minutes + 1440
                  when s.time_minutes between 420 and 1439 then s.time_minutes
                  else 1200 end::integer as minutes
    ) m
  ),
  placed as (
    select t.*,
           (row_number() over (partition by t.night_id
                               order by t.sort_order nulls last, t.happened_at, t.stop_id))::integer as pos,
           count(*) over (partition by t.night_id) as stops_in_night,
           greatest(t.logged_at,
                    max(t.happened_at) over (partition by t.night_id),
                    max(t.stop_added_at) over (partition by t.night_id)) as settled_at
    from timed t
  ),
  -- Someone ended 3 or more nights here. Every night is read for this one step, private
  -- ones, private accounts and opted-out people too: it can only hide a place.
  last_stops as (
    select p.place_id
    from placed p
    where p.place_id is not null and p.pos = p.stops_in_night
    group by p.place_id, p.person
    having count(distinct p.night_id) >= 3
  ),
  -- ... unless 10 different people have logged it publicly: a venue, not a home.
  known_venues as (
    select p.place_id
    from placed p
    where p.place_id is not null and p.countable
    group by p.place_id
    having count(distinct p.person) >= 10
  ),
  clean as (
    select p.night_id, p.pos, p.place_id,
           btrim(regexp_replace(p.spot_name, '\s+', ' ', 'g')) as spot_name,
           p.spot_area, p.spot_category, p.raw_lat, p.raw_lng,
           round(p.raw_lat::numeric, 3)::double precision as lat,
           round(p.raw_lng::numeric, 3)::double precision as lng,
           p.happened_at, p.settled_at
    from placed p
    where p.countable
      and p.place_id is not null
      and p.happened_at is not null
      and p.place_kind = 'venue'
      and lower(p.spot_category) in ('dinner', 'drinks', 'club', 'activity', 'coffee')
      and not lore_private.explore_homelike(p.spot_name)
      and (not exists (select 1 from last_stops ls where ls.place_id = p.place_id)
           or exists (select 1 from known_venues kv where kv.place_id = p.place_id))
  ),
  stored as (
    insert into lore_private.explore_visits
      (night_id, pos, place_id, spot_name, spot_area, spot_category, lat, lng,
       cell_lat, cell_lng, happened_at, settled_at, refreshed_at)
    select c.night_id, c.pos, c.place_id, c.spot_name, c.spot_area, c.spot_category, c.lat, c.lng,
           g.cell_lat, g.cell_lng, c.happened_at, c.settled_at, now()
    from clean c
    cross join lateral lore_private.explore_cell(c.raw_lat, c.raw_lng) g
  )
  -- pos counts left-out stops too, so a route never jumps over one.
  insert into lore_private.explore_routes
    (night_id, pos, stop_count, place_ids, start_lat, start_lng, starts_at, ends_at, settled_at, refreshed_at)
  select a.night_id, a.pos, len.stops, array_agg(b.place_id order by b.pos), a.lat, a.lng,
         min(b.happened_at), max(b.happened_at), max(b.settled_at), now()
  from clean a
  cross join (values (2), (3), (4)) as len(stops)
  join clean b on b.night_id = a.night_id and b.pos between a.pos and a.pos + len.stops - 1
  where a.happened_at > now() - interval '40 days'
  group by a.night_id, a.pos, len.stops, a.lat, a.lng
  having count(*) = len.stops and count(distinct b.place_id) = len.stops;

  -- A night deleted while this ran. Any delete still going finishes first, and a later one waits
  -- for this to commit, so it finds the new rows.
  perform pg_advisory_xact_lock(hashtext('lore_private.explore_deletes'));
  delete from lore_private.explore_routes r where not exists (select 1 from public.nights n where n.id = r.night_id);
  delete from lore_private.explore_visits v where not exists (select 1 from public.nights n where n.id = v.night_id);

  select count(*)::integer into v_visits from lore_private.explore_visits;
  return v_visits;
end $function$;

revoke all on function lore_private.refresh_explore() from public, anon, authenticated;


-- 6. The digest's window moves on when it is sent (O14) ---------------------------------------------------
-- net.http_post only queues the call: it goes out after this commits, and the answer lands in
-- net._http_response (kept about 6 hours). So the window is held as pending with the call's id, and
-- settle_shared_night_digest, a job from 23:05 to 23:55, moves last_until on once the answer is 2xx.
-- Any other answer, or none, leaves it: the next night's digest starts where the last good one ended.
-- (2xx means push-notify took the job. What happens to each push after that is in its own log.)
alter table lore_private.shared_night_digest_state
  add column if not exists pending_until timestamptz,
  add column if not exists request_id bigint;

create or replace function lore_private.settle_shared_night_digest()
returns text
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $$
declare
  v_id     bigint;
  v_status integer;
  v_found  bigint;
begin
  select s.request_id into v_id
  from lore_private.shared_night_digest_state s where s.id = 1 for update;
  if v_id is null then
    return 'idle';
  end if;
  if to_regclass('net._http_response') is null then
    return 'waiting';
  end if;
  -- No status is a timeout or a connection that failed.
  execute 'select r.status_code from net._http_response r where r.id = $1' into v_status using v_id;
  get diagnostics v_found = row_count;
  if v_found = 0 then
    return 'waiting';
  end if;
  if v_status between 200 and 299 then
    update lore_private.shared_night_digest_state
    set last_until = pending_until, pending_until = null, request_id = null where id = 1;
    return 'sent';
  end if;
  update lore_private.shared_night_digest_state set pending_until = null, request_id = null where id = 1;
  raise warning 'The shared-night digest was not accepted (%). The next one covers it.',
    coalesce(v_status::text, 'no answer');
  return 'failed';
end $$;

revoke all on function lore_private.settle_shared_night_digest() from public, anon, authenticated;

create or replace function lore_private.send_shared_night_digest()
returns void
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $$
declare
  v_secret text;
  v_since  timestamptz;
  v_until  timestamptz := now();
  v_id     bigint;
begin
  if to_regclass('vault.decrypted_secrets') is null
     or to_regprocedure('net.http_post(text, jsonb, jsonb, jsonb, integer)') is null then
    return;
  end if;
  execute $q$select ds.decrypted_secret from vault.decrypted_secrets ds
             where ds.name = 'push_webhook_secret' limit 1$q$ into v_secret;
  if v_secret is null or length(v_secret) < 16 then
    return;
  end if;

  -- The last one, if its answer hasn't been read yet.
  perform lore_private.settle_shared_night_digest();

  select greatest(s.last_until, v_until - interval '48 hours') into v_since
  from lore_private.shared_night_digest_state s where s.id = 1 for update;
  v_since := coalesce(v_since, v_until - interval '24 hours');

  -- 15 seconds: a cold start can take longer than the 5 this had, and a late 202 is a success.
  execute $q$select net.http_post(
              url := 'https://uuvmkntzriiwnrqbjdtg.supabase.co/functions/v1/push-notify',
              body := $1, params := '{}'::jsonb, headers := $2, timeout_milliseconds := 15000)$q$
  into v_id
  using jsonb_build_object('type', 'DIGEST',
                           'since', to_char(v_since at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                           'until', to_char(v_until at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')),
        jsonb_build_object('content-type', 'application/json', 'x-push-secret', v_secret);

  update lore_private.shared_night_digest_state set pending_until = v_until, request_id = v_id where id = 1;
exception when others then
  -- A digest is never worth an error in the cron log loop; the window stays for the next run.
  raise warning 'send_shared_night_digest: %', sqlerrm;
end
$$;

revoke all on function lore_private.send_shared_night_digest() from public, anon, authenticated;


-- 7. Phone hashes on pending tags, keyed (O17) ---------------------------------------------------------------
-- The app sends a plain SHA-256. There are few enough phone numbers to hash them all, so a copy of
-- the table gave the numbers away. What is stored now is "h1:" and an HMAC of it, with a random key
-- that only Vault holds (encrypted, and not in a table dump).
--
-- Losing or changing the key makes the open tags claimable by their link only, not by number.
do $$
begin
  if to_regclass('vault.decrypted_secrets') is null then
    raise warning 'No Vault here, so pending tags use a fixed, public key. Fine for a local test database, never for a live one.';
  elsif not exists (select 1 from vault.decrypted_secrets ds where ds.name = 'pending_tag_phone_key') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'pending_tag_phone_key',
                                'Keys pending_night_tags.phone_hash. Do not change or delete.');
  end if;
end $$;

-- Null when Vault is there and the key isn't: then nothing is stored and nothing matches, rather
-- than falling back to something weaker.
create or replace function lore_private.pending_tag_phone_hmac(p_hash text)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_key text := 'local-test-key-no-vault';
begin
  if to_regclass('vault.decrypted_secrets') is not null then
    execute $q$select ds.decrypted_secret from vault.decrypted_secrets ds
               where ds.name = 'pending_tag_phone_key' limit 1$q$ into v_key;
  end if;
  return case when pg_catalog.length(v_key) >= 16
              then 'h1:' || pg_catalog.encode(extensions.hmac(p_hash, v_key, 'sha256'), 'hex') end;
end $$;

create or replace function lore_private.pending_night_tags_phone_key()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- Anything but the app's 64 hex digits goes on as it is, and the check below refuses it.
  if new.phone_hash ~ '^[0-9a-f]{64}$' then
    new.phone_hash := lore_private.pending_tag_phone_hmac(new.phone_hash);
  elsif new.phone_hash like 'h1:%' then
    raise exception 'phone_hash must be the SHA-256 of a phone number.' using errcode = '23514';
  end if;
  return new;
end $$;

revoke all on function lore_private.pending_tag_phone_hmac(text) from public, anon, authenticated, service_role;
revoke all on function lore_private.pending_night_tags_phone_key() from public, anon, authenticated;

-- The trigger first: it holds off inserts until this commits, so the backfill misses none.
create or replace trigger pending_night_tags_phone_key before insert on public.pending_night_tags
  for each row execute function lore_private.pending_night_tags_phone_key();
alter table public.pending_night_tags drop constraint if exists pending_night_tags_phone_hash_format;
-- Only plain ones, so running this file again never keys a hash twice.
update public.pending_night_tags p
set phone_hash = lore_private.pending_tag_phone_hmac(p.phone_hash)
where p.phone_hash ~ '^[0-9a-f]{64}$';
alter table public.pending_night_tags add constraint pending_night_tags_phone_hash_format
  check (phone_hash is null or phone_hash ~ '^h1:[0-9a-f]{64}$');

CREATE OR REPLACE FUNCTION public.claim_pending_night_tags_by_phone()
 RETURNS TABLE(night_id uuid, night_title text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
declare
  v_uid uuid := auth.uid();
  v_phone text;
  v_digits text;
  v_hash text;
  v_row record;
  v_title text;
  v_owner uuid;
  v_public boolean;
  v_done uuid[] := '{}';
begin
  if v_uid is null then
    raise exception 'Sign in to claim nights.' using errcode = '42501';
  end if;

  -- Only a number this account proved it owns. The profile's phone column is never read:
  -- it is typed at sign-up and never checked.
  select u.phone into v_phone
  from auth.users u
  where u.id = v_uid
    and u.phone_confirmed_at is not null;

  v_digits := pg_catalog.regexp_replace(coalesce(v_phone, ''), '[^0-9]', '', 'g');
  -- E.164: at most 15 digits; under 8 is too short to be real (PhoneNumber.e164 in the app).
  if pg_catalog.length(v_digits) not between 8 and 15 then
    return;
  end if;

  -- The app's PhoneHash (lowercase hex SHA-256 of "+" and the digits), then keyed the way
  -- pending_night_tags_phone_key stored it. No key: nothing matches.
  v_hash := lore_private.pending_tag_phone_hmac(
    pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to('+' || v_digits, 'UTF8')), 'hex'));

  for v_row in
    select p.id, p.night_id, p.inviter_id
    from public.pending_night_tags p
    where p.phone_hash = v_hash
      and p.claimed_at is null
      and p.expires_at > pg_catalog.now()
      and p.inviter_id <> v_uid
    order by p.created_at, p.id
    limit 200
    -- A row a link claim (or another call) holds right now is left to it.
    for update of p skip locked
  loop
    -- A block either way, or a night they left: passed over, and the row stays as it was.
    continue when lore_private.block_between(v_row.inviter_id, v_uid);
    continue when exists (select 1 from lore_private.night_leaves l
                          where l.night_id = v_row.night_id and l.user_id = v_uid);

    -- The same tag the night's owner would have made: the whole night, tagged by them.
    insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id)
    values (v_row.night_id, v_uid, v_row.inviter_id, null)
    on conflict on constraint night_tags_one_per_person do nothing;

    update public.pending_night_tags p
    set claimed_by = v_uid, claimed_at = pg_catalog.now()
    where p.id = v_row.id;

    -- One answer per night, even if the inviter added this number to it twice.
    continue when v_row.night_id = any (v_done);
    v_done := v_done || v_row.night_id;

    select n.title, n.user_id, (n.visibility = 'public') into v_title, v_owner, v_public
    from public.nights n
    where n.id = v_row.night_id;

    night_id := v_row.night_id;
    -- The title only if this caller may read the night now (claim_pending_night_tag's test).
    night_title := case when v_public and public.friend_profiles_can_view(v_owner)
                             and public.can_see_night(v_row.night_id)
                        then v_title else null end;
    return next;
  end loop;
end
$function$;

revoke all on function public.claim_pending_night_tags_by_phone() from public, anon;
grant execute on function public.claim_pending_night_tags_by_phone() to authenticated;


-- 8. Badges after a rename (O23) --------------------------------------------------------------------------------
-- 20261222130000's version refreshed friends who logged the stop's new place. A stop that moves away
-- from a place can make a friend the first there, so the old place counts too.
create or replace function lore_private.badges_after_stops()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, lore_private
as $$
declare
  r      record;
  v_rows jsonb;
begin
  begin
    select jsonb_agg(jsonb_build_object('night', s.night_id,
                                        'place', lore_private.place_key(s.name, s.latitude, s.longitude)))
    into v_rows from new_rows s;
    if tg_op = 'UPDATE' then
      select v_rows || coalesce(jsonb_agg(jsonb_build_object('night', s.night_id,
                                                             'place', lore_private.place_key(s.name, s.latitude, s.longitude))), '[]')
      into v_rows from old_rows s;
    end if;
    for r in select n.user_id as uid, array_agg(distinct x.place) as places
             from jsonb_to_recordset(v_rows) as x(night uuid, place text)
             join public.nights n on n.id = x.night
             group by n.user_id loop
      perform lore_private.refresh_badges(r.uid);
      perform lore_private.refresh_badges(f.friend_id, array['trailblazer', 'tastemaker'])
      from lore_private.friends_of(r.uid) f
      where exists (select 1
                    from public.nights fn
                    join public.stops fs on fs.night_id = fn.id
                    where fn.user_id = f.friend_id
                      and lore_private.place_key(fs.name, fs.latitude, fs.longitude) = any (r.places));
    end loop;
  exception when others then
    raise warning 'badges: stops refresh failed: %', sqlerrm;
  end;
  return null;
end $$;

create or replace trigger badges_stops_upd after update on public.stops
  referencing old table as old_rows new table as new_rows
  for each statement execute function lore_private.badges_after_stops();


-- 9. Reading nights (O24) ------------------------------------------------------------------------------------------
-- The policies on nights called four functions for each night. Three of the four answers depend only
-- on who is reading, so they are looked up once per query and each night is compared with the list.
-- The same rows come back. stops, night_photos and night_tags keep their checks: the app reads those
-- a page of nights at a time.
create or replace function lore_private.my_follows()
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select f.following_id from public.follows f where f.follower_id = auth.uid();
$$;

create or replace function lore_private.my_tagged_nights()
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select t.night_id from public.night_tags t where t.tagged_user_id = auth.uid();
$$;

-- Both ways round, like block_between.
create or replace function lore_private.my_blocks()
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select b.blocked_id from public.blocks b where b.blocker_id = auth.uid()
  union
  select b.blocker_id from public.blocks b where b.blocked_id = auth.uid();
$$;

revoke all on function lore_private.my_follows() from public, anon;
revoke all on function lore_private.my_tagged_nights() from public, anon;
revoke all on function lore_private.my_blocks() from public, anon;
grant execute on function lore_private.my_follows() to authenticated;
grant execute on function lore_private.my_tagged_nights() to authenticated;
grant execute on function lore_private.my_blocks() to authenticated;

alter policy nights_select on public.nights using (
  user_id = (select auth.uid())
  or user_id in (select lore_private.my_follows())
  or id in (select lore_private.my_tagged_nights())
);
alter policy blocks_hide_nights on public.nights using (
  user_id = (select auth.uid())
  or user_id not in (select lore_private.my_blocks())
);
-- Someone you follow is always one you may see, so only a stranger who tagged you is looked up.
alter policy private_accounts_hide_nights on public.nights using (
  user_id = (select auth.uid())
  or user_id in (select lore_private.my_follows())
  or public.friend_profiles_can_view(user_id)
);


-- 10. Usernames (O25) ------------------------------------------------------------------------------------------------
-- A trigger, not a check constraint: a constraint would refuse every later edit of an account whose
-- old name doesn't fit, its bio included. Only the app's own writes, so a name can be fixed by hand.
create or replace function lore_private.users_username_ascii()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_user not in ('anon', 'authenticated')
     or (tg_op = 'UPDATE' and new.username is not distinct from old.username) then
    return new;
  end if;
  -- Outer spaces go first, so "ben " is still refused as taken when there is a "ben".
  new.username := pg_catalog.btrim(new.username);
  if new.username !~ '^[A-Za-z0-9_.]+$' then
    raise exception 'Usernames can use letters A to Z, numbers, "_" and ".".' using errcode = '23514';
  end if;
  return new;
end $$;

revoke all on function lore_private.users_username_ascii() from public, anon, authenticated;

create or replace trigger users_username_ascii before insert or update of username on public.users
  for each row execute function lore_private.users_username_ascii();

-- Sign-up asks this before it makes the login, so a name that won't fit stops there and leaves
-- nothing half made. Today's app then says the name is taken.
create or replace function public.username_is_available(name text)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(btrim($1) ~ '^[A-Za-z0-9_.]+$', false)
     and not exists (
       select 1
       from public.users as u
       where lower(btrim(u.username)) = lower(btrim($1))
     );
$$;


-- 11. Rows from before the length limits (O26) ---------------------------------------------------------------------------
-- 20261222130000 added five checks NOT VALID: new and changed rows only. VALIDATE fails on the first
-- row that breaks one, and only live knows if there is such a row. So this counts them first, and
-- validates only the checks with none. It can't fail on the data. Run it again after fixing rows:
--   select * from lore_private.validate_text_limits();
create or replace function lore_private.validate_text_limits()
returns table (table_name text, check_name text, rows_over bigint, valid boolean)
language plpgsql
volatile
set search_path = pg_catalog, public
as $$
declare
  c record;
begin
  for c in
    select k.oid, k.conname, k.conrelid::regclass as tbl, k.convalidated, pg_get_expr(k.conbin, k.conrelid) as expr
    from pg_constraint k
    where k.contype = 'c' and k.connamespace = 'public'::regnamespace
      and k.conname in ('users_text_lengths', 'nights_text_lengths', 'stops_text_lengths',
                        'want_to_do_text_lengths', 'night_plans_stops_size')
    order by k.conname
  loop
    table_name := c.tbl::text; check_name := c.conname; rows_over := 0; valid := c.convalidated;
    if not valid then
      execute format('select count(*) from %s where not (%s)', c.tbl, c.expr) into rows_over;
      if rows_over = 0 then
        execute format('alter table %s validate constraint %I', c.tbl, c.conname);
        valid := true;
      end if;
    end if;
    return next;
  end loop;
end $$;

revoke all on function lore_private.validate_text_limits() from public, anon, authenticated, service_role;

do $$
declare
  r record;
begin
  for r in select * from lore_private.validate_text_limits() v where not v.valid loop
    raise warning '% row(s) in % are over the limit in %. They stay as they are, but can''t be edited until shortened. Then run: select * from lore_private.validate_text_limits();',
      r.rows_over, r.table_name, r.check_name;
  end loop;
end $$;


-- 12. Places and files (O27) -----------------------------------------------------------------------------------------------
insert into public.algo_params (key, value, later_value, note) values
  ('hourly_cap_places',  1000, 1000, 'Want-to-try places one account can save in an hour (audit O27); a Google Maps import saves one row per place'),
  ('hourly_cap_uploads', 2000, 2000, 'Files one account can upload in an hour (audit O27); an import of 30 nights can bring several hundred photos')
on conflict (key) do nothing;

create or replace trigger want_to_do_hourly_cap before insert on public.want_to_do
  for each row execute function lore_private.hourly_write_cap('user_id', 'places');

-- Files. Supabase owns storage.objects, so this is a policy, as elsewhere in this folder, not a
-- trigger. It can't keep a count of its own: Storage tries the insert as the user, undoes it, and
-- writes the real row as its own role. It counts the files that are there instead, so deleted ones
-- make room, and a burst sent all at once can go a little over. Only the caller's own folders are
-- read; the literal pattern lets Storage's own index on name serve it.
create or replace function lore_private.uploads_left()
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_cap  numeric := lore_private.param('hourly_cap_uploads', 'Infinity');
  v_used bigint;
begin
  if auth.uid() is null or v_cap = 'Infinity' then
    return true;   -- the other policies decide
  end if;
  execute pg_catalog.format(
    'select pg_catalog.count(*) from storage.objects o
     where o.name like %L and o.bucket_id in (''avatars'', ''night-photos'', ''night-cards'')
       and o.created_at > pg_catalog.now() - interval ''1 hour''', auth.uid()::text || '/%') into v_used;
  return v_used < v_cap;
end $$;

revoke all on function lore_private.uploads_left() from public, anon;
grant execute on function lore_private.uploads_left() to authenticated;

do $$
begin
  drop policy if exists lore_uploads_hourly_cap on storage.objects;
  create policy lore_uploads_hourly_cap on storage.objects
    as restrictive
    for insert to authenticated
    with check ((select lore_private.uploads_left()));
exception when insufficient_privilege then
  raise warning 'Could not add the upload cap on Storage (%). Everything else applied; add that policy as the Storage table owner.', sqlerrm;
end $$;


-- Self-test (a failure undoes the whole file) ------------------------------------------------------------------------------
do $$
declare
  v_plain constant text := encode(sha256('+15555550100'::bytea), 'hex');
begin
  if exists (select 1 from public.pending_night_tags p where p.phone_hash ~ '^[0-9a-f]{64}$') then
    raise exception 'Self-test: a plain phone hash is left';
  end if;
  if lore_private.pending_tag_phone_hmac(v_plain) is null
     or lore_private.pending_tag_phone_hmac(v_plain) <> lore_private.pending_tag_phone_hmac(v_plain) then
    raise exception 'Self-test: no key for pending tags';
  end if;
  if has_table_privilege('authenticated', 'lore_private.storage_cleanup_queue', 'select, insert, update, delete')
     or has_function_privilege('authenticated', 'public.take_storage_cleanup(integer)', 'execute')
     or has_function_privilege('authenticated', 'public.finish_storage_cleanup(bigint[])', 'execute')
     or has_function_privilege('authenticated', 'public.clip_night(uuid, text, text)', 'execute')
     or has_function_privilege('anon', 'public.reset_night_share(uuid)', 'execute') then
    raise exception 'Self-test: an app role can reach something it should not';
  end if;
  if not has_function_privilege('anon', 'public.username_is_available(text)', 'execute')
     or public.username_is_available(U&'m\0430ya_not_a_real_name') then
    raise exception 'Self-test: username_is_available';
  end if;
  if not public.friend_profiles_enforced() then
    raise exception 'Self-test: the private-account policies are not in place';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;


-- 13. Scheduled jobs (O13, O14, O15) -------------------------------------------------------------------------------------------
-- After the commit, so a pg_cron problem doesn't undo the rest. Scheduling a name again replaces it.
--   storage-cleanup              hourly, when there are files to remove
--   shared-night-digest-settle   every 10 minutes from 23:05 to 23:55 UTC, after the 23:00 digest
--   app-errors-cleanup           09:15 UTC, deletes error reports older than 90 days
-- To stop one: select cron.unschedule('app-errors-cleanup');
do $$
begin
  if to_regclass('cron.job') is null then
    raise notice 'pg_cron is not enabled: storage-cleanup, shared-night-digest-settle and app-errors-cleanup are not scheduled. Enable pg_cron and run this file again.';
    return;
  end if;
  execute 'select cron.schedule($1, $2, $3)'
    using 'storage-cleanup', '37 * * * *', 'select lore_private.send_storage_cleanup()';
  execute 'select cron.schedule($1, $2, $3)'
    using 'shared-night-digest-settle', '5-59/10 23 * * *', 'select lore_private.settle_shared_night_digest()';
  execute 'select cron.schedule($1, $2, $3)'
    using 'app-errors-cleanup', '15 9 * * *',
          'delete from public.app_errors where created_at < now() - interval ''90 days''';
end $$;
