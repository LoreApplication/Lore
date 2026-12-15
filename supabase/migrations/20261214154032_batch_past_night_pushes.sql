-- 20261214154032_batch_past_night_pushes.sql
--
-- Adding a run of past nights sends followers one push, not one per night.
--
-- NOT APPLIED. Ben applies by hand in the Supabase SQL editor, as postgres,
-- after his OK. Nothing in the app or CI runs this file.
--
-- Why: "Add past nights" can save up to 30 nights in one sitting. Each one is a
-- normal night, and the push_nights trigger calls push-notify for every new
-- night, so every follower would get up to 30 pushes in a row. Who gets a push
-- is decided in SQL (push_targets_for_night and push_targets_for_tag), so the
-- fix has to be here. The app can't do it, and push-notify doesn't change.
--
-- What changes
--   1. New lore_private.push_batch_rules(): the two numbers, in one place.
--        past_after_days  3   a night is "past" when its date is at least this
--                             many days before the day it was saved (UTC)
--        quiet_hours      6   how long after one night the next past night from
--                             the same person stays quiet
--   2. push_targets_for_night(): a past night gives no devices when the same
--      person saved another public night in the 6 hours before it. So the first
--      night of a session is announced and the rest are quiet.
--   3. push_targets_for_tag(): a tag on a past night gives no devices when the
--      same person tagged the same friend on another public night in the 6 hours
--      before it. So a friend tagged on ten past nights hears about the first.
--
-- What stays the same
--   * A night from last night, or from the last couple of days, always pushes,
--     even in the middle of a session.
--   * A single past night logged by hand still pushes.
--   * A date that can't be read counts as recent, so it still pushes.
--   * Who gets a push, the wording, private nights and the grants.
--   * Feeds. Every night still shows in friends' feeds.
--
-- The 6 hours run from the night before, not from the start of the session, so
-- one long sitting stays one push.
--
-- One transaction: if the guard, a step or the self-test fails, nothing
-- changes. Safe to re-run. Reads and writes no rows.
--
-- Run it after 20261209214700_private_nights.sql. Running that file again later
-- would put the old functions back; run this one again after it.
--
-- To undo: run section 6 of 20261209214700_private_nights.sql again, which puts
-- both functions back, then drop the three lore_private.push_* functions below.
--
-- Tests: supabase/tests/batch_past_night_pushes.sql, pgTAP. Run it with pg_prove
-- or psql on a local stack or a branch DB, never live.

begin;

-- 0. Guard ------------------------------------------------------------------------
do $$
begin
  if to_regprocedure('public.push_targets_for_night(uuid)') is null
     or to_regprocedure('public.push_targets_for_tag(uuid)') is null then
    raise exception 'push_targets_for_night or push_targets_for_tag is missing. Apply 20261208070100_device_tokens.sql first. Nothing was changed.';
  end if;
  if to_regclass('public.night_tags') is null then
    raise exception 'public.night_tags is missing. Apply 20261208060000_night_tags.sql first. Nothing was changed.';
  end if;
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'nights'
                   and column_name = 'visibility') then
    raise exception 'public.nights.visibility is missing. Apply 20261209214700_private_nights.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.safe_date(text)') is null then
    raise exception 'lore_private.safe_date(text) is missing. Apply 20261209180000_server_badges.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. The numbers ----------------------------------------------------------------------
create or replace function lore_private.push_batch_rules()
returns table (past_after_days int, quiet_hours int)
language sql
immutable
set search_path = pg_catalog
as $$
  select 3, 6;
$$;

-- Whether a night happened well before it was saved. nights.date is free text and
-- the day where the person was; created_at is compared as a UTC day. The two can
-- be a day apart, which is why past_after_days should stay at 2 or more.
create or replace function lore_private.push_is_past_night(p_date text, p_created_at timestamptz)
returns boolean
language sql
stable
set search_path = pg_catalog
as $$
  select coalesce(
    lore_private.safe_date(p_date)
      <= (p_created_at at time zone 'UTC')::date - r.past_after_days,
    false)
  from lore_private.push_batch_rules() r;
$$;


-- 2. Which nights and tags stay quiet ------------------------------------------------------
-- "Before" is (created_at, id), so of two nights saved in the same instant exactly
-- one is first. push-notify asks 8 seconds after the save; only the saved times are
-- compared, so a late or repeated call gets the same answer.
create or replace function lore_private.push_night_is_quiet(p_night_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select exists (
    select 1
    from public.nights n
    cross join lore_private.push_batch_rules() r
    join public.nights e on e.user_id = n.user_id
                        and e.visibility = 'public'
                        and e.created_at >= n.created_at - make_interval(hours => r.quiet_hours)
                        and (e.created_at, e.id) < (n.created_at, n.id)
    where n.id = p_night_id
      and lore_private.push_is_past_night(n.date::text, n.created_at)
  );
$$;

create or replace function lore_private.push_tag_is_quiet(p_tag_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select exists (
    select 1
    from public.night_tags g
    join public.nights n on n.id = g.night_id
    cross join lore_private.push_batch_rules() r
    join public.night_tags e on e.tagged_by = g.tagged_by
                            and e.tagged_user_id = g.tagged_user_id
                            and e.night_id <> g.night_id
                            and e.created_at >= g.created_at - make_interval(hours => r.quiet_hours)
                            and (e.created_at, e.id) < (g.created_at, g.id)
    join public.nights en on en.id = e.night_id
                         and en.visibility = 'public'
    where g.id = p_tag_id
      and lore_private.push_is_past_night(n.date::text, n.created_at)
  );
$$;

-- Only the two functions below call these, and they run as their owner.
revoke all on function lore_private.push_batch_rules() from public, anon, authenticated;
revoke all on function lore_private.push_is_past_night(text, timestamptz) from public, anon, authenticated;
revoke all on function lore_private.push_night_is_quiet(uuid) from public, anon, authenticated;
revoke all on function lore_private.push_tag_is_quiet(uuid) from public, anon, authenticated;


-- 3. The two functions push-notify calls ------------------------------------------------------
-- Same as 20261209214700_private_nights.sql, plus one line each: "not ... is_quiet".
create or replace function public.push_targets_for_night(p_night_id uuid)
returns table (user_id uuid, token text, environment text,
               actor text, night_id uuid, night_title text)
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $body$
begin
  return query
    select distinct d.user_id, d.token, d.environment,
           u.username::text, n.id, n.title::text
    from public.nights n
    join public.users u on u.id = n.user_id
    join public.follows f on f.following_id = n.user_id
                         and f.follower_id <> n.user_id
    cross join lateral (
      select t.user_id, t.token, t.environment
      from public.device_tokens t
      where t.user_id = f.follower_id
      order by t.updated_at desc
      limit 5
    ) d
    where n.id = p_night_id
      and n.visibility = 'public'
      and not lore_private.push_night_is_quiet(n.id)
      and not exists (select 1
                      from public.night_tags g
                      where g.night_id = n.id
                        and g.tagged_user_id = f.follower_id);
end
$body$;

create or replace function public.push_targets_for_tag(p_tag_id uuid)
returns table (user_id uuid, token text, environment text,
               actor text, night_id uuid, night_title text)
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $body$
begin
  return query
    select d.user_id, d.token, d.environment,
           u.username::text, n.id, n.title::text
    from public.night_tags g
    join public.nights n on n.id = g.night_id
    join public.users u on u.id = g.tagged_by
    cross join lateral (
      select t.user_id, t.token, t.environment
      from public.device_tokens t
      where t.user_id = g.tagged_user_id
      order by t.updated_at desc
      limit 5
    ) d
    where g.id = p_tag_id
      and n.visibility = 'public'
      and not lore_private.push_tag_is_quiet(g.id)
      and g.tagged_user_id <> g.tagged_by
      and exists (select 1
                  from public.follows f
                  where f.follower_id = g.tagged_user_id
                    and f.following_id = g.tagged_by)
      and not exists (select 1
                      from public.night_tags e
                      where e.night_id = g.night_id
                        and e.tagged_user_id = g.tagged_user_id
                        and (e.created_at, e.id) < (g.created_at, g.id));
end
$body$;

-- These return device tokens: service_role only, exactly as before.
revoke execute on function public.push_targets_for_night(uuid) from public, anon, authenticated;
revoke execute on function public.push_targets_for_tag(uuid) from public, anon, authenticated;
grant execute on function public.push_targets_for_night(uuid) to service_role;
grant execute on function public.push_targets_for_tag(uuid) to service_role;


-- 4. Self-test (writes nothing; a failure undoes the whole file) ---------------------------
do $$
declare
  f        text;
  v_saved  timestamptz := '2026-12-13 20:00:00+00';
begin
  foreach f in array array['public.push_targets_for_night(uuid)', 'public.push_targets_for_tag(uuid)']
  loop
    if has_function_privilege('anon', f, 'EXECUTE') or has_function_privilege('authenticated', f, 'EXECUTE') then
      raise exception 'Self-test: anon and authenticated must not be able to call %', f;
    end if;
    if not has_function_privilege('service_role', f, 'EXECUTE') then
      raise exception 'Self-test: service_role should be able to call %', f;
    end if;
    if pg_get_functiondef(to_regprocedure(f)) !~ 'visibility' then
      raise exception 'Self-test: % should still leave private nights out', f;
    end if;
    if pg_get_functiondef(to_regprocedure(f)) !~ 'is_quiet' then
      raise exception 'Self-test: % should leave quiet past nights out', f;
    end if;
  end loop;

  if lore_private.push_is_past_night('2026-12-12', v_saved)
     or lore_private.push_is_past_night('2026-12-11', v_saved)
     or not lore_private.push_is_past_night('2026-12-10', v_saved)
     or not lore_private.push_is_past_night('2025-07-04', v_saved) then
    raise exception 'Self-test: a night should count as past from 3 days before it was saved';
  end if;
  if lore_private.push_is_past_night('last summer', v_saved)
     or lore_private.push_is_past_night(null, v_saved)
     or lore_private.push_is_past_night('2025-07-04', null) then
    raise exception 'Self-test: a night with no readable date should count as recent';
  end if;

  -- Both run on an id that isn't there, so a wrong column name fails now, not on the first push.
  if exists (select 1 from public.push_targets_for_night('00000000-0000-0000-0000-000000000000'))
     or exists (select 1 from public.push_targets_for_tag('00000000-0000-0000-0000-000000000000')) then
    raise exception 'Self-test: an unknown night or tag should give no devices';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
