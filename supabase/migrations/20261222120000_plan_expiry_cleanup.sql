-- Plans are really deleted after 3 days, and the plans you joined can be listed (so you can leave
-- one). Follows 20261220120100_plan_joins.sql, which only stopped an expired plan being opened or
-- joined: its row, and who joined it, stayed. docs/privacy-policy.md says plans are kept 3 days.
--
-- NOT APPLIED. Ben applies migrations by hand, after 20261220120100_plan_joins.sql;
-- supabase/tests/plan_expiry_cleanup.sql tests this file.
--
-- What it does:
--   1. lore_private.cleanup_expired_night_plans() deletes every plan with expires_at <= now().
--      Its joins go with it (plan_joins.plan_id is on delete cascade).
--   2. Runs it on normal traffic, so it works without pg_cron: whenever anyone makes a plan
--      (a trigger), opens a plan link (join_plan, which the app calls first) or lists the plans
--      they joined (my_joined_plans, which Explore calls).
--   3. Runs it every hour with pg_cron, where the server has it, for hours with no traffic.
--   4. public.my_joined_plans(): the plans the caller joined. night_plans is readable by its owner
--      only, so without this someone who joined couldn't see what they joined, or leave it.
--
-- Leaving, taking someone off and cancelling a plan need nothing here: plan_joins.sql already
-- grants DELETE with the policies plan_joins_delete_mine_or_my_plan and night_plans_delete_own.
--
-- Safe to run again.

begin;

-- 1. The cleanup ---------------------------------------------------------------------------------
create index if not exists night_plans_expires_at_idx on public.night_plans (expires_at);

-- SECURITY DEFINER: it deletes everyone's expired plans, so no client role may call it.
-- SKIP LOCKED: two calls at once never wait for (or deadlock with) each other; a plan one of them
-- skips is being deleted or changed by the other, and the next call gets it if it's still there.
create or replace function lore_private.cleanup_expired_night_plans()
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_gone integer;
begin
  delete from public.night_plans p
  where p.id in (select e.id from public.night_plans e
                 where e.expires_at <= now()
                 for update skip locked);
  get diagnostics v_gone = row_count;
  return v_gone;
end $$;

revoke all on function lore_private.cleanup_expired_night_plans() from public, anon, authenticated;

comment on function lore_private.cleanup_expired_night_plans() is
  'Deletes every night plan past its 3 days, with its joins, and returns how many plans. Run by the night_plans_cleanup trigger, join_plan, my_joined_plans and, hourly, pg_cron (night-plans-cleanup).';


-- 2. On normal traffic ---------------------------------------------------------------------------
-- Making a plan. Once per statement, before the insert.
create or replace function lore_private.night_plans_cleanup()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform lore_private.cleanup_expired_night_plans();
  return null;
end $$;

revoke all on function lore_private.night_plans_cleanup() from public, anon, authenticated;

drop trigger if exists night_plans_cleanup on public.night_plans;
create trigger night_plans_cleanup
  before insert on public.night_plans
  for each statement execute function lore_private.night_plans_cleanup();

-- Joining a plan: as in 20261220120100_plan_joins.sql, plus the cleanup first, and a plan cancelled
-- at that very moment answers 'unavailable'. CREATE OR REPLACE
-- keeps its grants; they are repeated so this file says who may call it.
create or replace function public.join_plan(p_token text)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_plan public.night_plans;
  v_rows integer;
begin
  if v_uid is null or p_token is null or p_token !~ '^[0-9a-f]{32}$' then
    return 'unavailable';
  end if;
  perform lore_private.cleanup_expired_night_plans();
  select * into v_plan from public.night_plans p where p.share_token = p_token;
  if not found or not lore_private.can_join_plan(v_plan, v_uid) then
    return 'unavailable';
  end if;
  insert into public.plan_joins (plan_id, user_id) values (v_plan.id, v_uid)
    on conflict (plan_id, user_id) do nothing;
  get diagnostics v_rows = row_count;
  return case when v_rows = 0 then 'already' else 'joined' end;
exception
  -- The owner cancelled the plan between the look and the insert: it's gone, not a server error.
  when foreign_key_violation then
    return 'unavailable';
end $$;

revoke all on function public.join_plan(text) from public, anon;
grant execute on function public.join_plan(text) to authenticated;


-- 3. public.my_joined_plans() --------------------------------------------------------------------
-- The open plans the caller joined, soonest first. It says nothing about who else joined. Across a
-- block (either way) the plan is still listed, so it can be left, but without its title, time,
-- stops or owner.
drop function if exists public.my_joined_plans();
create function public.my_joined_plans()
returns table (plan_id uuid, title text, starts_at timestamptz, expires_at timestamptz, stops jsonb,
               owner_name text, joined_at timestamptz)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    return;
  end if;
  perform lore_private.cleanup_expired_night_plans();
  return query
    select p.id,
           case when b.blocked then 'A plan' else p.title end,
           case when b.blocked then null else p.starts_at end,
           p.expires_at,
           case when b.blocked then '[]'::jsonb else p.stops end,
           case when b.blocked then null else u.display_name::text end,
           j.joined_at
    from public.plan_joins j
    join public.night_plans p on p.id = j.plan_id
    join public.users u on u.id = p.user_id
    cross join lateral (select lore_private.block_between(p.user_id, v_uid) as blocked) b
    where j.user_id = v_uid
      and p.expires_at > now()
    order by p.starts_at nulls last, p.created_at, p.id;
end $$;

revoke all on function public.my_joined_plans() from public, anon;
grant execute on function public.my_joined_plans() to authenticated;

commit;


-- 4. The hourly sweep ----------------------------------------------------------------------------
-- After the commit, so a pg_cron problem doesn't undo the rest. Minute 37, away from the other
-- hourly jobs. Scheduling it again replaces the job. To stop it:
--   select cron.unschedule('night-plans-cleanup');
do $$
begin
  if exists (select 1 from pg_available_extensions e where e.name = 'pg_cron') then
    create extension if not exists pg_cron;
    execute 'select cron.schedule($1, $2, $3)'
      using 'night-plans-cleanup', '37 * * * *', 'select lore_private.cleanup_expired_night_plans()';
  else
    raise notice 'pg_cron is not offered by this server; night-plans-cleanup is not scheduled. Expired plans are still deleted when anyone makes a plan, opens a plan link or opens Explore.';
  end if;
end $$;
