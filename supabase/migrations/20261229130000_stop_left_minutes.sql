-- 20261229130000_stop_left_minutes.sql
--
-- When a night's last place ended: stops.left_minutes, minutes since midnight as time_minutes is.
--
-- NOT APPLIED. Adds one nullable column with a check, and lets the app role update it. Nothing else:
-- no policy, function, trigger or existing row changes. Safe to run again. Until it is applied the app
-- saves and loads nights as before and doesn't offer the end.
--
-- Why on stops and not on nights: a friend's home is a stop only the people who were there can read
-- (private_places_hide_stops), while the night's own row is read by every follower. An end on the night
-- would tell all of them when someone left that home. On the stop it is hidden, blocked and deleted with
-- the stop, by the rules already there.
--
-- Every other stop ends when the next one starts, so the app only fills in the last one, and clears it
-- when another stop comes after it. Nothing here enforces that: the app shows an end only on the last stop.
--
-- Who sees it: whoever can read the stop row (stops_select and the restrictive policies). Who sets it:
-- the night's owner (stops_update_own_night). The night's public link, the App Clip and the public web
-- pages name the columns they return, and this isn't one of them. The feed returns whole stop rows as
-- the caller (security invoker), so followers get it there, except for homes.
--
-- 1.0 and 1.0.1 don't know the column and ignore it. add_stop_with_rank is unchanged: the app sets the
-- end right after, with an update of that one column.
--
-- Test: supabase/tests/stop_left_minutes.sql.

begin;
set local lock_timeout = '5s';

do $$
begin
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'stops' and column_name = 'time_minutes') then
    raise exception 'public.stops.time_minutes is missing. Nothing was changed.';
  end if;
  if not exists (select 1 from pg_policy where polname = 'private_places_hide_stops'
                 and polrelid = 'public.stops'::regclass and not polpermissive) then
    raise exception 'private_places_hide_stops is missing: apply 20261214015225_overlapping_nights.sql first. Nothing was changed.';
  end if;
end $$;

alter table public.stops add column if not exists left_minutes integer
  constraint stops_left_minutes_check check (left_minutes between 0 and 1439);

comment on column public.stops.left_minutes is
  'When the person left, minutes since midnight. Only on the night''s last stop; null when it isn''t known.';

-- stops has column-level update grants (20261208050100_stops_owner_update_delete.sql).
grant update (left_minutes) on public.stops to authenticated;

do $$
begin
  if not has_column_privilege('authenticated', 'public.stops', 'left_minutes', 'UPDATE')
     or not has_column_privilege('authenticated', 'public.stops', 'left_minutes', 'SELECT') then
    raise exception 'Self-test: the app should read and update stops.left_minutes';
  end if;
  if has_column_privilege('anon', 'public.stops', 'left_minutes', 'UPDATE') then
    raise exception 'Self-test: anon must not update stops.left_minutes';
  end if;
  if not (select relrowsecurity from pg_class where oid = 'public.stops'::regclass) then
    raise exception 'Self-test: row level security is off on public.stops';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
