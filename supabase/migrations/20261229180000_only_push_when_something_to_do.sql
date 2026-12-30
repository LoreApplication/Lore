-- Only push when there's something to do.
--
-- NOT APPLIED. Ben applies by hand. Safe to apply before push-notify is
-- redeployed: the live function asks these two target functions, and they
-- now return no devices. Safe to run again. 1.0 keeps working: no function
-- signature the app calls changes, and the nights webhook still answers.
--
-- A push goes out only when there's something for the person to do, plus
-- "followed you". This file stops two server pushes:
--   * A friend "logged a night" (push_targets_for_night).
--   * The nightly "added to" digest (push_targets_for_shared_night_digest).
--
-- Stopping the digest also ends two known digest bugs: it could skip a
-- night because its ranked-copy filter ran after the top night was picked,
-- and it could name a private contributor to people on the night who do
-- not follow them. With no digest rows, neither can happen.
--
-- Still pushing: tagged in a night, a rank ask, follow requests,
-- "followed you", a verdict nudge, and report alerts. The reminder to add
-- last night is local and unchanged.
--
-- Easy to undo: restore the two function bodies from
-- 20261229160000_follow_tag_notifications.sql. The cron jobs, triggers and
-- grants stay, so turning the pushes back on does not need a new schedule.
--
-- Tests: supabase/tests/only_push_when_something_to_do.sql,
-- supabase/functions/push-notify/lib_test.ts.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regprocedure('public.push_targets_for_night(uuid)') is null
     or to_regprocedure('public.push_targets_for_shared_night_digest(timestamptz, timestamptz)') is null then
    raise exception 'Apply 20261229160000_follow_tag_notifications.sql first. Nothing was changed.';
  end if;
end $$;

-- Friend-night push: keep the signature and grants, return no devices.
-- The nights trigger can keep calling push-notify; it finds nobody to tell.
create or replace function public.push_targets_for_night(p_night_id uuid)
returns table (user_id uuid, token text, environment text,
               actor text, night_id uuid, night_title text)
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select null::uuid, null::text, null::text, null::text, null::uuid, null::text
  where false
    and p_night_id is not null
$$;

revoke execute on function public.push_targets_for_night(uuid) from public, anon, authenticated;
grant execute on function public.push_targets_for_night(uuid) to service_role;

comment on function public.push_targets_for_night(uuid) is
  'Friend-night push is off. A logged night shows in the feed. Restore the body from 20261229160000_follow_tag_notifications.sql to turn it back on.';

-- Nightly digest: same idea. No rows, so no "added to" push, and neither
-- of the old digest bugs can name or skip anyone.
create or replace function public.push_targets_for_shared_night_digest(p_since timestamptz,
                                                                      p_until timestamptz)
returns table (user_id uuid, token text, environment text, actor text, night_id uuid,
               night_title text, photos integer, lines integer, stops integer, others integer,
               more_nights integer)
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select null::uuid, null::text, null::text, null::text, null::uuid, null::text,
         null::integer, null::integer, null::integer, null::integer, null::integer
  where false
    and p_since is not null
    and p_until is not null
$$;

revoke all on function public.push_targets_for_shared_night_digest(timestamptz, timestamptz)
  from public, anon, authenticated;
grant execute on function public.push_targets_for_shared_night_digest(timestamptz, timestamptz)
  to service_role;

comment on function public.push_targets_for_shared_night_digest(timestamptz, timestamptz) is
  'Nightly added-to digest is off. Contributions show in Activity. Restore the body from 20261229160000_follow_tag_notifications.sql to turn it back on.';

-- Self-test (writes nothing).
do $$
declare
  f text;
begin
  foreach f in array array[
    'public.push_targets_for_night(uuid)',
    'public.push_targets_for_shared_night_digest(timestamp with time zone, timestamp with time zone)',
    'public.push_targets_for_tag(uuid)',
    'public.push_targets_for_follow(uuid,uuid)',
    'public.push_targets_for_follow_request(uuid,uuid)',
    'public.push_targets_for_rank_take(uuid)'
  ] loop
    if has_function_privilege('anon', f, 'EXECUTE')
       or has_function_privilege('authenticated', f, 'EXECUTE') then
      raise exception 'Self-test: the app must not be able to call %', f;
    end if;
    if not has_function_privilege('service_role', f, 'EXECUTE') then
      raise exception 'Self-test: push-notify must be able to call %', f;
    end if;
  end loop;
  if exists (select 1 from public.push_targets_for_night('00000000-0000-4000-8000-000000000001')) then
    raise exception 'Self-test: friend-night targets must be empty';
  end if;
  if exists (
    select 1 from public.push_targets_for_shared_night_digest(now() - interval '1 hour', now())
  ) then
    raise exception 'Self-test: digest targets must be empty';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
