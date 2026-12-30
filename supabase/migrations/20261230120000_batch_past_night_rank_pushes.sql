-- 20261230120000_batch_past_night_rank_pushes.sql
--
-- Friends ranking a run of past nights sends each person one rank push, not one per night.
--
-- NOT APPLIED. Ben applies by hand, as postgres, AFTER 20261229160000_follow_tag_notifications.sql.
-- push-notify doesn't change for this: it calls the same function, with the same arguments, columns and
-- grants. Safe to run again. Stores nothing new. Running 20261229160000 again puts the old function
-- back; run this one again after it.
--
-- What changes: push_targets_for_rank_take() leaves out a person who got a rank push in the last
-- 6 hours when the night is a past one. Both numbers come from lore_private.push_batch_rules()
-- (20261214154032): "past" is a date at least 3 days before, here, the day it was ranked. So a night
-- from the last couple of days always pushes, and so does one whose date can't be read.
--
-- Someone left out is not logged, as for a private ranker: the nudge by hand can still ask them, and
-- so can the next person who ranks that night.
--
-- Undo: run the push_targets_for_rank_take statement, its revoke and its grant in
-- 20261229160000_follow_tag_notifications.sql again, then
--   drop function lore_private.push_rank_take_is_quiet(uuid, uuid);
--
-- Test: supabase/tests/batch_past_night_rank_pushes.sql.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regprocedure('public.push_targets_for_rank_take(uuid)') is null
     or to_regclass('lore_private.rank_take_push_log') is null then
    raise exception 'Apply 20261229160000_follow_tag_notifications.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.push_is_past_night(text, timestamptz)') is null
     or to_regprocedure('lore_private.push_batch_rules()') is null then
    raise exception 'Apply 20261214154032_batch_past_night_pushes.sql first. Nothing was changed.';
  end if;
end $$;

-- Whether this take is one too many for this person: a past night, and they were asked about a night
-- in the hours before. Their first asked row for a night is the push; a later one, for someone else
-- ranking the same night, sent nothing.
create or replace function lore_private.push_rank_take_is_quiet(p_take_id uuid, p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select exists (
    select 1
    from public.rank_takes r
    join public.nights n on n.id = r.night_id
    cross join lore_private.push_batch_rules() b
    where r.id = p_take_id
      and lore_private.push_is_past_night(n.date::text, r.created_at)
      and exists (select 1
                  from lore_private.rank_take_push_log l
                  where l.recipient_id = p_user_id
                    and l.asked
                  group by l.night_id
                  having min(l.pushed_at) >= now() - make_interval(hours => b.quiet_hours))
  );
$$;
-- Only the function below calls it, and that runs as its owner.
revoke all on function lore_private.push_rank_take_is_quiet(uuid, uuid) from public, anon, authenticated;

-- As in 20261229160000_follow_tag_notifications.sql, with the lock and the two "is_quiet" lines added.
create or replace function public.push_targets_for_rank_take(p_take_id uuid)
returns table (user_id uuid, token text, environment text,
               actor text, night_id uuid, night_title text, has_ranked boolean)
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $body$
#variable_conflict use_column
declare
  v_night uuid;
  v_ranker uuid;
begin
  -- One at a time: takes sent together otherwise can't see each other's log.
  perform pg_advisory_xact_lock(hashtextextended('push_targets_for_rank_take', 0));

  select r.night_id, r.ranker_id into v_night, v_ranker
  from public.rank_takes r
  join public.nights n on n.id = r.night_id
  where r.id = p_take_id
    and n.visibility = 'public';
  if v_night is null then
    return;
  end if;

  -- The original night being public is not enough. The ranker's own copy
  -- has to be public and still ranked when the push is sent. Return
  -- before the log so an Only me ranking does not block a later send.
  if not exists (
    select 1 from public.nights c
    where c.user_id = v_ranker
      and c.tagged_from_night_id = v_night
      and c.visibility = 'public'
      and (c.rank_index is not null or c.bucket is not null)
  ) then
    return;
  end if;

  -- A recipient already logged for this take is left out below. A
  -- recipient skipped because the ranker is private is not logged, so a
  -- later send can still reach them. One night stays well under one page
  -- of phones, as a tag does.

  return query
    select d.user_id, d.token, d.environment,
           u.username::text, n.id,
           case
             when p.uid = n.user_id
               or exists (select 1 from public.follows f
                          where f.follower_id = p.uid
                            and f.following_id = n.user_id)
             then n.title::text
             else ''::text
           end,
           lore_private.shared_night_has_ranked(n.id, p.uid)
    from (
      select n0.user_id as uid from public.nights n0 where n0.id = v_night
      union
      select t.tagged_user_id from public.night_tags t where t.night_id = v_night
    ) p
    join public.nights n on n.id = v_night
    join public.users u on u.id = v_ranker
    cross join lateral (
      select tok.user_id, tok.token, tok.environment
      from public.device_tokens tok
      where tok.user_id = p.uid
      order by tok.updated_at desc
      limit 5
    ) d
    where p.uid <> v_ranker
      and lore_private.shared_night_role(n.id, p.uid) is not null
      and lore_private.shared_night_can_read(n.id, p.uid)
      and not lore_private.push_blocked(p.uid, v_ranker)
      and not lore_private.push_blocked(p.uid, n.user_id)
      and not lore_private.shared_night_has_ranked(n.id, p.uid)
      and not exists (select 1 from public.verdict_nudges v
                      where v.night_id = n.id and v.to_user = p.uid)
      and not exists (select 1 from public.verdict_nudge_mutes m
                      where m.user_id = p.uid
                        and (m.night_id is null or m.night_id = n.id))
      and not exists (select 1 from lore_private.rank_take_push_log a
                      where a.night_id = n.id and a.recipient_id = p.uid and a.asked)
      and not exists (select 1 from lore_private.rank_take_push_log l
                      where l.night_id = n.id and l.ranker_id = v_ranker
                        and l.recipient_id = p.uid)
      and (not coalesce(u.is_private, false)
           or exists (select 1 from public.follows f
                      where f.follower_id = p.uid
                        and f.following_id = v_ranker))
      and not lore_private.push_rank_take_is_quiet(p_take_id, p.uid);

  insert into lore_private.rank_take_push_log (night_id, ranker_id, recipient_id, asked)
  select v_night, v_ranker, p.uid,
         not lore_private.shared_night_has_ranked(v_night, p.uid)
         and not exists (select 1 from public.verdict_nudges v
                         where v.night_id = v_night and v.to_user = p.uid)
         and not exists (select 1 from public.verdict_nudge_mutes m
                         where m.user_id = p.uid
                           and (m.night_id is null or m.night_id = v_night))
  from (
    select n.user_id as uid from public.nights n where n.id = v_night
    union
    select t.tagged_user_id from public.night_tags t where t.night_id = v_night
  ) p
  where p.uid <> v_ranker
    and lore_private.shared_night_role(v_night, p.uid) is not null
    and lore_private.shared_night_can_read(v_night, p.uid)
    and not lore_private.push_blocked(p.uid, v_ranker)
    and (not exists (select 1 from public.users ru
                     where ru.id = v_ranker and coalesce(ru.is_private, false))
         or exists (select 1 from public.follows f
                    where f.follower_id = p.uid and f.following_id = v_ranker))
    -- Not logged, so a nudge by hand can still ask them.
    and not lore_private.push_rank_take_is_quiet(p_take_id, p.uid)
  on conflict do nothing;
end
$body$;

revoke execute on function public.push_targets_for_rank_take(uuid) from public, anon, authenticated;
grant execute on function public.push_targets_for_rank_take(uuid) to service_role;

-- Self-test (writes nothing; a failure undoes the whole file).
do $$
declare
  f text := 'public.push_targets_for_rank_take(uuid)';
begin
  if has_function_privilege('anon', f, 'EXECUTE') or has_function_privilege('authenticated', f, 'EXECUTE')
     or not has_function_privilege('service_role', f, 'EXECUTE') then
    raise exception 'Self-test: only push-notify may call %', f;
  end if;
  if has_function_privilege('authenticated', 'lore_private.push_rank_take_is_quiet(uuid, uuid)', 'EXECUTE') then
    raise exception 'Self-test: the app must not be able to call push_rank_take_is_quiet';
  end if;
  if exists (select 1 from public.push_targets_for_rank_take('00000000-0000-4000-8000-000000000001'))
     or lore_private.push_rank_take_is_quiet('00000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000002') then
    raise exception 'Self-test: an unknown take should give no devices';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
