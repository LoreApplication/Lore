-- 20261215120000_leave_delete_night_fixes.sql
--
-- Follow-up to 20261214130000_leave_delete_night.sql (#243), from the review of
-- that file (findings 2 and 3). Replaces two of its functions with CREATE OR
-- REPLACE. Nothing else changes: no table, trigger, policy or row.
--
-- NOT APPLIED. Ben applies by hand in the Supabase SQL editor, as postgres, after
-- his OK, and only after 20261214130000 (the guard refuses to run without it). If
-- 20261214130000 is ever run again, run this file again after it, or the old
-- bodies come back.
--
-- 1. rejoin_night no longer puts a stop back in a link group with someone the
--    caller now has a block with, or whom privacy now hides.
--    Before: it wrote the saved group straight back. Example: Ana leaves; then Ana
--    and Gus (a third friend in the same stop group) block each other, or Gus
--    makes his account private, or makes his night private. Ana rejoins, and her
--    stop was put back in a group with Gus's, so each could be shown the other
--    wherever the group is read.
--    Now: a saved link is put back only when every other person with a stop in
--    that group passes the same two-way test link_my_night uses before it links
--    two people:
--      * their night is public,
--      * no block either way between them and the caller,
--      * the caller may see their account (friend_profiles_can_view), and
--      * they may see the caller's account (a private caller only with people who
--        follow them).
--    A link that fails is dropped, not kept for later: the stop stays unlinked,
--    and link_my_night, with all its checks, can link it again on a later save.
--    Tags, the copy pointer and automatic linking come back as before; those
--    concern only the caller and the night's owner, and rejoin_night already
--    requires the night to be open to the caller (night_open_to_caller).
--
-- 2. delete_night gives the people who had left the night their automatic
--    linking back.
--    Before: leave_night puts the leaver's own tied nights into
--    lore_private.left_shared_nights (so link_my_night skips them), and only
--    rejoin_night took them out again. Deleting the night cascaded away its
--    night_leaves rows, and with them the only way back: the leaver's nights
--    stayed out of automatic linking with everyone, for good.
--    Now: before the delete, the left_shared_nights rows that leaving this night
--    wrote (night_leaves.nights_left, same person, same left_at) are removed, as
--    rejoin_night removes them. A night the leaver has since taken out of its
--    links themselves (leave_shared_night moves left_at) stays out. Their stops
--    are not relinked here: link_my_night links them again on their next save
--    (or a friend's), with its usual checks. Leaves of other nights still hold,
--    through left_between and the stops_respect_night_leave trigger.
--    Deletes done between applying 20261214130000 and this file can't be fixed
--    afterwards (the night_leaves rows are gone), so apply the two together.
--
-- Both functions keep SECURITY DEFINER; their search_path is now empty (every
-- name below is schema-qualified, built-ins come from pg_catalog), and EXECUTE is
-- for authenticated only (not PUBLIC, anon or service_role). Same signatures and
-- return types as 20261214130000, so CREATE OR REPLACE works on top of it.
--
-- To undo: run sections 2 and 4 of 20261214130000_leave_delete_night.sql again
-- (delete_night and rejoin_night).
--
-- Tests: supabase/tests/leave_delete_night.sql (section 6) and
-- leave_rejoin_night.sql (section 9), pgTAP. Run them on a local stack or a
-- branch DB, never live.

begin;
set local lock_timeout = '5s';

-- 0. Guard ------------------------------------------------------------------------------
do $$
begin
  if to_regprocedure('public.delete_night(uuid)') is null
     or to_regprocedure('public.rejoin_night(uuid)') is null
     or to_regclass('lore_private.night_leaves') is null
     or to_regclass('lore_private.night_leave_links') is null
     or not exists (select 1 from pg_trigger
                    where tgname = 'stops_respect_night_leave'
                      and tgrelid = 'public.stops'::regclass and not tgisinternal) then
    raise exception 'Apply 20261214130000_leave_delete_night.sql first. Nothing was changed.';
  end if;
  if to_regclass('lore_private.left_shared_nights') is null
     or to_regprocedure('lore_private.block_between(uuid, uuid)') is null
     or to_regprocedure('public.friend_profiles_can_view(uuid)') is null then
    raise exception 'left_shared_nights, block_between or friend_profiles_can_view is missing. Nothing was changed.';
  end if;
  if not exists (select 1 from pg_roles
                 where rolname = current_user and (rolsuper or rolbypassrls)) then
    raise exception 'Run this as postgres (the SQL editor''s default), not %. Nothing was changed.', current_user;
  end if;
end $$;


-- 1. delete_night ---------------------------------------------------------------------------
-- 20261214130000's body, plus the left_shared_nights step marked "Leavers".
create or replace function public.delete_night(p_night_id uuid)
returns table (bucket_id text, name text)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid  uuid := auth.uid();
  v_date public.nights.date%type;
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;

  select n.date into v_date
  from public.nights n
  where n.id = p_night_id
    and n.user_id = v_uid;

  if found then
    -- link_my_night's lock for that date, so a friend saving the same night at
    -- this moment can't link a stop to one that is going.
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended('lore.link_night:' || v_date, 0));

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
$$;

revoke all on function public.delete_night(uuid) from public, anon, service_role;
grant execute on function public.delete_night(uuid) to authenticated;


-- 2. rejoin_night ---------------------------------------------------------------------------
-- 20261214130000's body, plus the check marked "Blocks and privacy" on the links.
create or replace function public.rejoin_night(p_night_id uuid)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid        uuid := auth.uid();
  v_date       public.nights.date%type;
  v_owner      uuid;
  v_me_private boolean;
  v_leave      lore_private.night_leaves%rowtype;
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;

  select n.date, n.user_id into v_date, v_owner
  from public.nights n
  where n.id = p_night_id
    and lore_private.night_open_to_caller(n.id);
  if not found then
    return false;
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('lore.link_night:' || v_date, 0));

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
$$;

revoke all on function public.rejoin_night(uuid) from public, anon, service_role;
grant execute on function public.rejoin_night(uuid) to authenticated;


-- 3. Self-test (a failure undoes the whole file) ---------------------------------------------
do $$
declare
  f        regprocedure;
  v_nobody uuid := gen_random_uuid();
begin
  foreach f in array array['public.delete_night(uuid)'::regprocedure,
                           'public.rejoin_night(uuid)'::regprocedure] loop
    if not (select p.prosecdef from pg_proc p where p.oid = f) then
      raise exception 'Self-test: % should be SECURITY DEFINER', f;
    end if;
    if not exists (select 1 from pg_proc p, unnest(p.proconfig) as cfg
                   where p.oid = f and cfg in ('search_path=""', 'search_path=')) then
      raise exception 'Self-test: % should have an empty search_path', f;
    end if;
    if not has_function_privilege('authenticated', f, 'EXECUTE') then
      raise exception 'Self-test: authenticated should be able to run %', f;
    end if;
    if has_function_privilege('anon', f, 'EXECUTE')
       or has_function_privilege('service_role', f, 'EXECUTE') then
      raise exception 'Self-test: only authenticated may run %', f;
    end if;
    if exists (select 1 from pg_proc p, aclexplode(p.proacl) a
               where p.oid = f and a.grantee = 0) then
      raise exception 'Self-test: PUBLIC must not be able to run %', f;
    end if;
  end loop;

  -- Run both as a user id nobody has, on a night id nobody has. Neither finds a
  -- row to change.
  perform set_config('request.jwt.claims',
                     json_build_object('sub', v_nobody, 'role', 'authenticated')::text, true);
  if auth.uid() is distinct from v_nobody then
    raise exception 'Self-test could not act as a test user (auth.uid() did not follow request.jwt.claims)';
  end if;
  if exists (select 1 from public.delete_night(gen_random_uuid())) then
    raise exception 'Self-test: delete_night listed files for a user id that does not exist';
  end if;
  if public.rejoin_night(gen_random_uuid()) then
    raise exception 'Self-test: rejoin_night said yes to a night that does not exist';
  end if;
  perform set_config('request.jwt.claims', '', true);
end $$;

-- Let PostgREST see the new bodies straight away.
notify pgrst, 'reload schema';

commit;
