-- 20261227230000_change_stop_place.sql
--
-- Change the place of a stop you already saved ("Change place" in Edit night).
--
-- NOT APPLIED. Creates one function; no table, row, policy, trigger, index or existing grant changes.
-- Safe to run again. Until it is applied the app shows no "Change place" on a saved stop, and Edit
-- night works as today.
--
-- Why a function: the app can already update a stop's name, category, subtype, area and place_kind,
-- but not latitude and longitude (20261208050100_stops_owner_update_delete.sql). Granting those two
-- would let any write move a pin on its own, away from its name, and the app couldn't tell whether
-- the grant is live. This sets the whole place in one write, on the caller's own night only.
--
-- public.set_stop_place(p_stop_id uuid, p_name text, p_category text, p_subtype text, p_area text,
--                       p_latitude double precision, p_longitude double precision) returns boolean
--   True when the stop is the caller's and now has this place; false for any other stop, or none
--   (p_stop_id null: how the app asks whether this is live). Sending the same place again is safe.
--   Someone's place (subtype 'Someone''s place') becomes place_kind 'private' and its map spot is
--   cleared, whatever was sent. Any other place is a 'venue'.
--   The stop keeps its id, so its photos, tags, time, star, bucket and category_rank stay as they are
--   (the app sends new ranks itself).
--
-- Friends' stops: a stop can be linked to friends' stops (stops.linked_group_id: the same stop, seen by
-- each of them). Moved to another place, the caller's stop leaves its group. Otherwise the shared
-- night would show it as the friend's place, and a private place's name would be readable by everyone
-- in the group (caller_at_stop). Only the caller's row changes:
--   * Friends' own stops and copies keep their place, and stay linked to each other. A group named
--     after the caller's stop gets a fresh name, as delete_night does, or the shared night would still
--     put them together (it reads coalesce(linked_group_id, id)).
--   * A link kept for rejoin_night goes too, or rejoining would put the old link back.
--   * Tags stay: whoever was there still was. Stops friends suggested (night_stop_additions) are
--     separate rows and aren't touched.
-- The same place again (the same name, and no spot or one within about 200 m) keeps its links.
--
-- Test: supabase/tests/change_stop_place.sql.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regprocedure('lore_private.lock_linked_nights(uuid[])') is null
     or to_regclass('lore_private.night_leave_links') is null
     or not exists (select 1 from pg_attribute a
                    where a.attrelid = 'public.stops'::regclass and a.attname = 'place_kind' and not a.attisdropped) then
    raise exception 'Apply 20261214015225_overlapping_nights.sql, 20261215171341_leave_delete_night.sql and 20261222150000_supabase_audit_low_fixes.sql first. Nothing was changed.';
  end if;
end $$;

create or replace function public.set_stop_place(
  p_stop_id   uuid,
  p_name      text,
  p_category  text,
  p_subtype   text,
  p_area      text,
  p_latitude  double precision,
  p_longitude double precision
)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_night   uuid;
  v_old     public.stops%rowtype;
  -- Someone's place (LoreCore's PrivatePlace.subtype), as add_stop_with_rank.
  v_private boolean := coalesce(p_subtype = 'Someone''s place', false);
  v_same    boolean;
  v_label   uuid;
begin
  if v_uid is null then
    raise exception 'set_stop_place: not signed in' using errcode = '42501';
  end if;

  select s.night_id into v_night
  from public.stops s
  join public.nights n on n.id = s.night_id
  where s.id = p_stop_id and n.user_id = v_uid;
  if not found then
    return false;
  end if;

  if p_name is null or pg_catalog.btrim(p_name) = '' then
    raise exception 'set_stop_place: p_name is required' using errcode = '22023';
  end if;
  if p_category is null or pg_catalog.btrim(p_category) = '' then
    raise exception 'set_stop_place: p_category is required' using errcode = '22023';
  end if;
  if (p_latitude is null) <> (p_longitude is null)
     or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then
    raise exception 'set_stop_place: a map spot needs a latitude and a longitude' using errcode = '22023';
  end if;

  -- link_my_night's lock, so a friend saving their night can't link the old place meanwhile.
  perform lore_private.lock_linked_nights(array[v_night]);
  select s.* into v_old from public.stops s where s.id = p_stop_id for update;
  if not found then
    return false;
  end if;

  v_same := pg_catalog.lower(pg_catalog.btrim(v_old.name)) = pg_catalog.lower(pg_catalog.btrim(p_name))
    and (v_old.place_kind = 'private') = v_private
    and (v_private or v_old.latitude is null or v_old.longitude is null or p_latitude is null
         or (abs(v_old.latitude - p_latitude) < 0.002 and abs(v_old.longitude - p_longitude) < 0.002));

  update public.stops s
  set name = p_name,
      category = p_category,
      subtype = p_subtype,
      area = p_area,
      latitude = case when v_private then null else p_latitude end,
      longitude = case when v_private then null else p_longitude end,
      place_kind = case when v_private then 'private' else 'venue' end,
      linked_group_id = case when v_same then s.linked_group_id end
  where s.id = p_stop_id;

  if not v_same then
    delete from lore_private.night_leave_links k where k.stop_id = p_stop_id;
    v_label := pg_catalog.gen_random_uuid();
    update lore_private.night_leave_links k set group_id = v_label where k.group_id = p_stop_id;
    update public.stops f set linked_group_id = v_label where f.linked_group_id = p_stop_id;
  end if;
  return true;
end
$$;

revoke all on function public.set_stop_place(uuid, text, text, text, text, double precision, double precision)
  from public, anon;
grant execute on function public.set_stop_place(uuid, text, text, text, text, double precision, double precision)
  to authenticated;

-- Self-test (writes nothing; a failure undoes the whole file).
do $$
declare
  v_fn oid := to_regprocedure('public.set_stop_place(uuid, text, text, text, text, double precision, double precision)')::oid;
begin
  if v_fn is null then
    raise exception 'Self-test: set_stop_place is missing';
  end if;
  if not (select p.prosecdef from pg_proc p where p.oid = v_fn) then
    raise exception 'Self-test: set_stop_place should be SECURITY DEFINER';
  end if;
  if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                 where p.oid = v_fn and c.setting in ('search_path=""', 'search_path=')) then
    raise exception 'Self-test: set_stop_place search_path should be empty';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE')
     or not has_function_privilege('authenticated', v_fn, 'EXECUTE')
     or exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
                where p.oid = v_fn and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
    raise exception 'Self-test: set_stop_place grants are wrong (authenticated only)';
  end if;
  if has_column_privilege('authenticated', 'public.stops', 'linked_group_id', 'UPDATE') then
    raise exception 'Self-test: authenticated must not update stops.linked_group_id';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
