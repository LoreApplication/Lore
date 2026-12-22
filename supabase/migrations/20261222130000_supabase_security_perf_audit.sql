-- 20261222130000_supabase_security_perf_audit.sql
--
-- Fixes from the Dec 22 2026 audit of the Supabase backend (security, reliability, performance).
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as postgres, after every
-- earlier file in this folder except 20261217220000_night_photos_bucket_private.sql, which stays
-- held and which this file neither needs nor touches. One transaction: if the guard or anything
-- else fails, nothing changes. Safe to re-run.
--
-- No RPC changes its name, arguments, grants or answer shape, so every app build keeps working.
--
-- What changes
--   1. Profile photos: the app's own writes to users.avatar_url must be a file in the person's own
--      avatars folder (or empty). Before, it could be any URL, so everyone who saw the profile
--      loaded a page of that person's choosing (their IP address, when they looked).
--   2. nights.created_at is the server's: a night can't be dated into the future to sit on top of
--      every follower's feed, or bumped later. The app never sends it.
--   3. Text columns the app writes straight to a table get generous length limits (a 20 MB title was
--      accepted, and is sent to every follower). NOT VALID: rows already there aren't checked now.
--   4. app_errors: at most 500 reports, 40 of them with a payload, per person in 24 hours. Past
--      that a report is dropped quietly, so an old phone's queue still empties.
--   5. Usernames are unique whatever the case or outer spaces, as username_is_available already
--      says. The sign-up form already reads the refusal (23505) as "taken". If two accounts
--      already differ only by case, a plain index is made instead and a warning names the fix.
--   6. Limits that two calls at once could pass: 30 photos and 10 stops on a shared night, and one
--      invites row per person.
--   7. profile_shelf: the area on the #1 night never comes from a private place.
--   8. Row level security on lore_private.left_shared_nights, the one table without it.
--   9. Speed: can_see_night no longer reads information_schema for each row of a policy; saving a
--      stop refreshes the badges of friends who logged that place, not of every friend; indexes
--      for matching by phone number, claiming by phone, the username check and deleting a night.
--
-- Locks: the indexes are built inside the transaction, so writes to users, pending_night_tags,
-- user_follow_suggestions and app_errors wait while it runs (moments at today's size).
--
-- Tests: supabase/tests/supabase_security_perf_audit.sql.

begin;

set local lock_timeout = '10s';

-- 0. Guard ------------------------------------------------------------------------------------
do $$
declare
  v_missing text;
begin
  select string_agg(x.what, ', ') into v_missing
  from (values
    ('public.app_errors',                       to_regclass('public.app_errors') is not null),
    ('public.pending_night_tags',               to_regclass('public.pending_night_tags') is not null),
    ('public.user_follow_suggestions',          to_regclass('public.user_follow_suggestions') is not null),
    ('public.night_stop_additions',             to_regclass('public.night_stop_additions') is not null),
    ('public.night_plans',                      to_regclass('public.night_plans') is not null),
    ('lore_private.left_shared_nights',         to_regclass('lore_private.left_shared_nights') is not null),
    ('public.profile_shelf(uuid)',              to_regprocedure('public.profile_shelf(uuid)') is not null),
    ('public.redeem_invite(text)',              to_regprocedure('public.redeem_invite(text)') is not null),
    ('lore_private.contributed_photo_url_ok(text, uuid, uuid)',
                                                to_regprocedure('lore_private.contributed_photo_url_ok(text, uuid, uuid)') is not null),
    ('lore_private.place_key(text, double precision, double precision)',
                                                to_regprocedure('lore_private.place_key(text, double precision, double precision)') is not null),
    ('lore_private.refresh_badges(uuid, text[])',
                                                to_regprocedure('lore_private.refresh_badges(uuid, text[])') is not null)
  ) as x(what, present)
  where not x.present;
  if v_missing is not null then
    raise exception 'Apply the earlier migrations first. Missing: %. Nothing was changed.', v_missing;
  end if;
  -- can_see_night below drops the old check of an optional night_tags.status column.
  if exists (select 1 from pg_attribute a
             where a.attrelid = 'public.night_tags'::regclass and a.attname = 'status'
               and a.attnum > 0 and not a.attisdropped) then
    raise exception 'public.night_tags has a status column this file does not know. Nothing was changed.';
  end if;
end $$;


-- 1. Profile photos stay in the person's own avatars folder --------------------------------------
-- Like night_photos_url_check (20261216210000): only what the app writes, only when it changes, so
-- a row already there keeps working. The app writes the bucket's public URL (uploadAvatar).
create or replace function lore_private.users_avatar_url_check()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_prefix constant text := 'https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/avatars/';
  v_path text;
begin
  if current_user not in ('anon', 'authenticated')
     or new.avatar_url is not distinct from old.avatar_url
     or coalesce(new.avatar_url, '') = '' then
    return new;
  end if;
  if pg_catalog.left(new.avatar_url, pg_catalog.length(v_prefix)) = v_prefix then
    v_path := pg_catalog.substr(new.avatar_url, pg_catalog.length(v_prefix) + 1);
  end if;
  if v_path is null
     or pg_catalog.lower(pg_catalog.split_part(v_path, '/', 1)) <> new.id::text
     or pg_catalog.substr(v_path, 38) !~ '^[A-Za-z0-9][A-Za-z0-9_.-]{0,99}$' then
    raise exception 'avatar_not_in_storage' using errcode = '22023',
      hint = 'users.avatar_url must be the public URL of a file in your own avatars folder.';
  end if;
  return new;
end $$;

revoke all on function lore_private.users_avatar_url_check() from public, anon, authenticated;

drop trigger if exists users_avatar_url_check on public.users;
create trigger users_avatar_url_check before update of avatar_url on public.users
  for each row execute function lore_private.users_avatar_url_check();


-- 2. nights.created_at is the server's -------------------------------------------------------------
create or replace function lore_private.nights_created_at_guard()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_user in ('anon', 'authenticated') then
    if tg_op = 'UPDATE' then
      new.created_at := old.created_at;
    elsif new.created_at is null or new.created_at > pg_catalog.now() then
      new.created_at := pg_catalog.now();
    end if;
  end if;
  return new;
end $$;

revoke all on function lore_private.nights_created_at_guard() from public, anon, authenticated;

drop trigger if exists nights_created_at_guard on public.nights;
create trigger nights_created_at_guard before insert or update of created_at on public.nights
  for each row execute function lore_private.nights_created_at_guard();


-- 3. Length limits ----------------------------------------------------------------------------------
-- Far above anything the app sends. octet_length for the two that aren't plain text.
do $$
declare
  r record;
begin
  for r in
    select * from (values
      ('users',       'users_text_lengths',
       'char_length(username) <= 200 and char_length(coalesce(display_name, '''')) <= 500
        and char_length(coalesce(bio, '''')) <= 5000 and char_length(coalesce(phone, '''')) <= 100
        and char_length(coalesce(avatar_url, '''')) <= 2000
        and octet_length(coalesce(taste_tags::text, '''')) <= 20000'),
      ('nights',      'nights_text_lengths',
       'char_length(title) <= 2000 and char_length(person) <= 5000 and char_length(date) <= 100'),
      ('stops',       'stops_text_lengths',
       'char_length(name) <= 2000 and char_length(category) <= 200
        and char_length(coalesce(subtype, '''')) <= 500 and char_length(coalesce(area, '''')) <= 1000'),
      ('want_to_do',  'want_to_do_text_lengths',
       'char_length(place_name) <= 2000 and char_length(coalesce(place_id, '''')) <= 2000
        and char_length(coalesce(note, '''')) <= 10000 and char_length(coalesce(source_night_id, '''')) <= 500'),
      ('night_plans', 'night_plans_stops_size',
       'octet_length(stops::text) <= 100000')
    ) as v(tbl, con, body)
  loop
    if not exists (select 1 from pg_constraint c
                   where c.conrelid = format('public.%I', r.tbl)::regclass and c.conname = r.con) then
      execute format('alter table public.%I add constraint %I check (%s) not valid', r.tbl, r.con, r.body);
    end if;
  end loop;
end $$;


-- 4. app_errors: a daily cap ------------------------------------------------------------------------
create index if not exists app_errors_user_id_created_at_idx
  on public.app_errors (user_id, created_at desc);

create or replace function lore_private.app_errors_daily_cap()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid  uuid := auth.uid();
  v_rows integer;
  v_big  integer;
begin
  if v_uid is null then
    return new;   -- not a call from the app
  end if;
  -- auth.uid(), not new.user_id: a row naming someone else goes on to the policy, which refuses it.
  select pg_catalog.count(*), pg_catalog.count(*) filter (where e.payload is not null)
  into v_rows, v_big
  from public.app_errors e
  where e.user_id = v_uid and e.created_at > pg_catalog.now() - interval '24 hours';
  if v_rows >= 500 then
    return null;
  end if;
  if v_big >= 40 then
    new.payload := null;
  end if;
  return new;
end $$;

revoke all on function lore_private.app_errors_daily_cap() from public, anon, authenticated;

drop trigger if exists app_errors_daily_cap on public.app_errors;
create trigger app_errors_daily_cap before insert on public.app_errors
  for each row execute function lore_private.app_errors_daily_cap();


-- 5. Usernames ------------------------------------------------------------------------------------------
-- The expression username_is_available compares, so that check uses the index too.
do $$
begin
  if to_regclass('public.users_username_folded_key') is null
     and to_regclass('public.users_username_folded_idx') is null then
    if exists (select 1 from public.users u group by lower(btrim(u.username)) having count(*) > 1) then
      create index users_username_folded_idx on public.users (lower(btrim(username)));
      raise warning 'Some usernames differ only by case or spaces, so they can''t be made unique yet. Find them: select lower(btrim(username)), array_agg(username) from public.users group by 1 having count(*) > 1; rename, drop index public.users_username_folded_idx, then run this file again.';
    else
      create unique index users_username_folded_key on public.users (lower(btrim(username)));
    end if;
  end if;
end $$;


-- 6. Limits two calls at once could pass ----------------------------------------------------------------
-- The same functions with one lock line added to each.
CREATE OR REPLACE FUNCTION public.add_shared_night_photo(p_night_id uuid, p_url text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_uid  uuid := auth.uid();
  v_role text := lore_private.shared_night_role(p_night_id, auth.uid());
  v_id   uuid;
begin
  -- Dec 13 security fix: on the night, and able to read it (caller_can_read_night).
  if v_role is null or not lore_private.caller_can_read_night(p_night_id) then
    raise exception 'not_on_this_night' using errcode = '42501';
  end if;
  -- Dec 14 hardening: our Storage host, the caller's folder under this night, nothing else.
  if not lore_private.contributed_photo_url_ok(p_url, v_uid, p_night_id) then
    raise exception 'photo_not_in_your_folder' using errcode = '22023';
  end if;
  -- One add per person and night at a time, so parallel calls can't all pass the count.
  perform pg_advisory_xact_lock(hashtextextended('lore.shared_photo:' || p_night_id::text || ':' || v_uid::text, 0));
  if (select count(*) from public.night_photos p
      where p.night_id = p_night_id and p.user_id = v_uid) >= 30 then
    raise exception 'photo_limit' using errcode = '54000';
  end if;
  insert into public.night_photos (night_id, user_id, url)
  values (p_night_id, v_uid, p_url)
  returning id into v_id;
  return v_id;
end
$function$;

CREATE OR REPLACE FUNCTION public.add_shared_night_stop(p_night_id uuid, p_name text, p_area text DEFAULT NULL::text, p_time_minutes integer DEFAULT NULL::integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_uid  uuid := auth.uid();
  v_name text := btrim(coalesce(p_name, ''));
  v_area text := nullif(btrim(coalesce(p_area, '')), '');
  v_id   uuid;
begin
  -- Dec 13 security fix: tagged, and able to read the night (caller_can_read_night).
  if lore_private.shared_night_role(p_night_id, v_uid) is distinct from 'tagged'
     or not lore_private.caller_can_read_night(p_night_id) then
    raise exception 'not_tagged_on_this_night' using errcode = '42501';
  end if;
  if v_name = '' or char_length(v_name) > 80 or char_length(coalesce(v_area, '')) > 80
     or (p_time_minutes is not null and p_time_minutes not between 0 and 1439) then
    raise exception 'bad_stop' using errcode = '22023';
  end if;
  -- One add per person and night at a time, so parallel calls can't all pass the count.
  perform pg_advisory_xact_lock(hashtextextended('lore.shared_stop:' || p_night_id::text || ':' || v_uid::text, 0));
  if (select count(*) from public.night_stop_additions s
      where s.night_id = p_night_id and s.user_id = v_uid) >= 10 then
    raise exception 'stop_limit' using errcode = '54000';
  end if;
  insert into public.night_stop_additions (night_id, user_id, name, area, time_minutes)
  values (p_night_id, v_uid, v_name, v_area, p_time_minutes)
  returning id into v_id;
  return v_id;
end
$function$;

CREATE OR REPLACE FUNCTION public.redeem_invite(code text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_uid     uuid := auth.uid();
  v_code    text := upper(btrim(coalesce(redeem_invite.code, '')));
  v_inviter uuid;
begin
  if v_uid is null or v_code = '' then
    return false;
  end if;

  -- One redemption per person at a time, so a double tap can't leave two invites rows.
  perform pg_advisory_xact_lock(hashtextextended('lore.redeem_invite:' || v_uid::text, 0));

  -- Already redeemed (a retried signup): nothing more to do.
  if exists (select 1 from public.invites i where i.invitee_id = v_uid) then
    return true;
  end if;

  select u.id into v_inviter
  from public.users u
  where u.invite_code = v_code and u.id <> v_uid
  limit 1;

  if v_inviter is null then
    return false;
  end if;

  insert into public.invites (invitee_id, inviter_id, code_used)
  values (v_uid, v_inviter, v_code);

  begin
    insert into public.follows (follower_id, following_id)
    select v_uid, v_inviter
    where not exists (select 1 from public.follows f
                      where f.follower_id = v_uid and f.following_id = v_inviter);
  exception
    when unique_violation then
      null;
    when foreign_key_violation then
      -- The profile row does not exist yet at this point in signup.
      raise warning 'redeem_invite: follow skipped (%); does follows.follower_id reference public.users?', sqlerrm;
  end;

  return true;
exception when others then
  raise warning 'redeem_invite failed: %', sqlerrm;
  return false;
end $function$;

-- 7. profile_shelf: no area from a private place ----------------------------------------------------------
CREATE OR REPLACE FUNCTION public.profile_shelf(p_user uuid)
 RETURNS TABLE(show_top_night boolean, top_night_id uuid, top_night_title text, top_night_date text, top_night_stops integer, top_night_area text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with me as (
    select auth.uid() as uid
  ),
  owner as (
    select u.id, u.show_top_night
    from public.users u
    cross join me
    where me.uid is not null
      and u.id = p_user
      and not lore_private.block_between(me.uid, u.id)
  ),
  best as (
    select n.id
    from public.nights n
    join owner o on o.id = n.user_id
    where o.show_top_night
      and n.rank_index is not null
    order by n.rank_index, n.created_at, n.id
    limit 1
  ),
  shown as (
    select b.id from best b where lore_private.caller_can_read_night(b.id)
  )
  -- The flag goes to the owner only; null for every visitor, so hiding stays silent.
  select case when o.id = (select me.uid from me) then o.show_top_night end,
         s.id,
         n.title::text,
         n.date::text,
         case when s.id is null then null
              else (select count(*)::integer from public.stops st where st.night_id = s.id) end,
         (select st.area::text
          from public.stops st
          where s.id is not null and st.night_id = s.id and nullif(btrim(st.area), '') is not null
            and st.place_kind = 'venue'   -- never where someone's home is
          order by st.sort_order nulls last, st.created_at, st.id
          limit 1)
  from owner o
  left join shown s on true
  left join public.nights n on n.id = s.id;
$function$;

-- 8. Row level security on the last table without it -------------------------------------------------------
-- Nobody but postgres has a grant on it; this keeps it closed if one is ever added.
alter table lore_private.left_shared_nights enable row level security;


-- 9. Speed ----------------------------------------------------------------------------------------------------
-- 9a. can_see_night runs once per row in the nights, stops, night_photos and Storage policies. For a
-- night by someone the caller doesn't follow it used to read information_schema.columns and build
-- its SQL as text each time, to cope with night_tags not existing yet. It has since Dec 8. Same answers.
create or replace function public.can_see_night(night_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_uid   uuid := auth.uid();
  v_owner uuid;
begin
  if v_uid is null or can_see_night.night_id is null then
    return false;
  end if;
  select n.user_id into v_owner
  from public.nights n
  where n.id = can_see_night.night_id;
  if v_owner is null then
    return false;
  end if;
  -- Your own night, one by someone you follow, or one you were tagged on.
  return v_owner = v_uid
      or exists (select 1 from public.follows f
                 where f.follower_id = v_uid and f.following_id = v_owner)
      or exists (select 1 from public.night_tags t
                 where t.night_id = can_see_night.night_id and t.tagged_user_id = v_uid);
end $$;

-- 9b. Saving a stop refreshed two badges for every friend, each a full badge count, inside the save.
-- Both badges only count places the friend has logged too, so only those friends can gain one. (A
-- stop renamed away from a place can still earn a friend one; refresh_my_badges, which the app
-- calls, finds it.)
create or replace function lore_private.badges_after_stops()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, lore_private
as $$
declare
  r record;
begin
  begin
    for r in select n.user_id as uid,
                    array_agg(distinct lore_private.place_key(s.name, s.latitude, s.longitude)) as places
             from new_rows s
             join public.nights n on n.id = s.night_id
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

-- 9c. match_contacts looks accounts up by phone number and had no index for it. (match_contact_hashes
-- still hashes every number on each call. An index on phone_hash(phone) runs it as whoever writes the
-- row, so sign-up would fail unless the app roles could call phone_hash, which they must not.)
create index if not exists users_phone_idx
  on public.users (phone) where phone is not null;

-- 9d. claim_pending_night_tags_by_phone: the open tags for one number.
create index if not exists pending_night_tags_open_phone_idx
  on public.pending_night_tags (phone_hash) where phone_hash is not null and claimed_at is null;

-- 9e. Deleting a night looks for suggestions that name it (delete_night, and the foreign key).
create index if not exists user_follow_suggestions_reason_night_idx
  on public.user_follow_suggestions (reason_night_id) where reason_night_id is not null;

commit;
