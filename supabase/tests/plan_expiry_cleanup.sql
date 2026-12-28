-- supabase/tests/plan_expiry_cleanup.sql
--
-- pgTAP tests for supabase/migrations/20261222120000_plan_expiry_cleanup.sql: plans past their 3
-- days are really deleted, with their joins, by the cleanup itself, when anyone makes a plan, opens
-- a plan link or lists the plans they joined, and hourly where the server has pg_cron; open plans
-- and their joins stay; my_joined_plans shows only the caller's own joins and hides the plan's
-- details across a block, where it can still be left; no client role can call the cleanup.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: as supabase/tests/plan_joins.sql (local stack or branch DB, never live):
--     supabase test db
-- One transaction with throwaway users; the final ROLLBACK undoes everything.
--
-- People: o makes plans and follows f. s is a stranger. Expired plans are seeded as postgres: the
-- cleanup trigger runs before the insert, so a seeded row stays until the next call.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(35);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-000000000e71', 'planexp-o@test.local'),
  ('00000000-0000-4000-a000-000000000e72', 'planexp-f@test.local'),
  ('00000000-0000-4000-a000-000000000e73', 'planexp-s@test.local');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'PLANEXP-TEST'
from auth.users u
where u.email like 'planexp-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-000000000e71', 'test_planexp_o', 'Olive'),
  ('00000000-0000-4000-a000-000000000e72', 'test_planexp_f', 'Finn'),
  ('00000000-0000-4000-a000-000000000e73', 'test_planexp_s', 'Sol')
  on conflict (id) do nothing;

insert into public.follows (follower_id, following_id) values
  ('00000000-0000-4000-a000-000000000e71', '00000000-0000-4000-a000-000000000e72');

-- An expired plan of o's (number p_n, token of that digit) that f had joined.
create function pg_temp.seed_expired(p_n integer) returns void language sql as $$
  insert into public.night_plans (id, user_id, title, stops, share_token, created_at, expires_at) values
    (('00000000-0000-4000-b000-000000000e7' || p_n)::uuid, '00000000-0000-4000-a000-000000000e71',
     'Expired ' || p_n, '[{"name":"Dante"}]', repeat(p_n::text, 32), now() - interval '4 days', now() - interval '1 day');
  insert into public.plan_joins (plan_id, user_id) values
    (('00000000-0000-4000-b000-000000000e7' || p_n)::uuid, '00000000-0000-4000-a000-000000000e72');
$$;
create function pg_temp.plans_left(p_n integer) returns integer language sql as $$
  select count(*)::int from public.night_plans where id = ('00000000-0000-4000-b000-000000000e7' || p_n)::uuid;
$$;
create function pg_temp.joins_left(p_n integer) returns integer language sql as $$
  select count(*)::int from public.plan_joins where plan_id = ('00000000-0000-4000-b000-000000000e7' || p_n)::uuid;
$$;

-- 0. Shape ----------------------------------------------------------------------------------------
select ok(to_regprocedure('lore_private.cleanup_expired_night_plans()') is not null, '0: the cleanup exists');
select ok(to_regprocedure('public.my_joined_plans()') is not null, '0: my_joined_plans exists');
select has_trigger('public', 'night_plans', 'night_plans_cleanup', '0: making a plan runs the cleanup');

-- 1. The cleanup deletes expired plans and their joins, and nothing else ---------------------------
-- Plan 0 is open. Plan 1 expires this very moment, which counts as over (can_join_plan wants later).
insert into public.night_plans (id, user_id, title, starts_at, stops, share_token, created_at, expires_at) values
  ('00000000-0000-4000-b000-000000000e70', '00000000-0000-4000-a000-000000000e71', 'Open plan', now() + interval '1 hour',
   '[{"name":"Smalls"}]', repeat('0', 32), now() - interval '1 day', now() + interval '2 days');
insert into public.plan_joins (plan_id, user_id) values
  ('00000000-0000-4000-b000-000000000e70', '00000000-0000-4000-a000-000000000e72');
select pg_temp.seed_expired(1);
update public.night_plans set expires_at = now() where id = '00000000-0000-4000-b000-000000000e71';

select is(pg_temp.plans_left(1) + pg_temp.joins_left(1), 2, '1: the expired plan and its join are there to start with');
select is(lore_private.cleanup_expired_night_plans(), 1, '1: the cleanup deletes the plan that expired');
select is(pg_temp.plans_left(1), 0, '1: the expired plan is gone');
select is(pg_temp.joins_left(1), 0, '1: ... and who joined it');
select is(pg_temp.plans_left(0), 1, '1: the open plan stays');
select is(pg_temp.joins_left(0), 1, '1: ... with its join');
select is(lore_private.cleanup_expired_night_plans(), 0, '1: a second cleanup finds nothing');

-- 2. Making a plan sweeps everyone's expired plans -------------------------------------------------
select pg_temp.seed_expired(3);
select is(pg_temp.plans_left(3), 1, '2: an expired plan is waiting');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000e73","role":"authenticated"}', true);
set local role authenticated;
select lives_ok($$insert into public.night_plans (user_id, title, stops)
                  values ('00000000-0000-4000-a000-000000000e73', 'Sol''s plan', '[{"name":"X"}]')$$,
                '2: s makes a plan of their own');
reset role;
select is(pg_temp.plans_left(3), 0, '2: o''s expired plan is gone');
select is(pg_temp.joins_left(3), 0, '2: ... and who joined it');

-- 3. Opening a plan link sweeps too ----------------------------------------------------------------
select pg_temp.seed_expired(4);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000e72","role":"authenticated"}', true);
set local role authenticated;
select is((select count(*)::int from public.plan_by_token(repeat('4', 32))), 0,
          '3: an expired plan not swept yet does not open');
reset role;
select is(pg_temp.plans_left(4), 1, '3: ... though its row is still there');
set local role authenticated;
select is(public.join_plan(repeat('4', 32)), 'unavailable', '3: ... and cannot be joined');
reset role;
select is(pg_temp.plans_left(4), 0, '3: trying to join swept it');
select is(pg_temp.joins_left(4), 0, '3: ... and who joined it');

-- The owner cancels between join_plan's look and its insert: the insert then finds no plan. A
-- trigger raises the same error here, since one transaction can't race itself.
create function pg_temp.plan_just_cancelled() returns trigger language plpgsql as $$
begin
  raise exception 'the plan is gone' using errcode = '23503';
end $$;
create trigger test_plan_just_cancelled before insert on public.plan_joins
  for each row execute function pg_temp.plan_just_cancelled();
set local role authenticated;
select is(public.join_plan(repeat('0', 32)), 'unavailable', '3: a plan cancelled mid-join is unavailable, not an error');
reset role;
drop trigger test_plan_just_cancelled on public.plan_joins;

-- 4. The plans you joined --------------------------------------------------------------------------
select pg_temp.seed_expired(5);
set local role authenticated;
select is((select array_agg(title || ' from ' || owner_name) from public.my_joined_plans()),
          array['Open plan from Olive'], '4: f sees the open plan they joined, and whose it is');
select is((select stops from public.my_joined_plans()), '[{"name":"Smalls"}]'::jsonb, '4: ... with its stops');
reset role;
select is(pg_temp.plans_left(5), 0, '4: listing them swept the expired one');
select is(pg_temp.joins_left(5), 0, '4: ... and who joined it');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000e73","role":"authenticated"}', true);
set local role authenticated;
select is((select count(*)::int from public.my_joined_plans()), 0, '4: s joined nothing and sees nothing');
reset role;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000e71","role":"authenticated"}', true);
set local role authenticated;
select is((select count(*)::int from public.my_joined_plans()), 0, '4: o''s own plan is not one they joined');
reset role;

-- 5. Across a block: no details, but it can be left -------------------------------------------------
insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-000000000e71', '00000000-0000-4000-a000-000000000e72');
select is(pg_temp.joins_left(0), 0, '5: the block took f off the plan (20261228123000_nights_people_can_join.sql)');
-- A join that is there across a block all the same still tells f nothing, and can be left.
insert into public.plan_joins (plan_id, user_id)
select p.id, '00000000-0000-4000-a000-000000000e72' from public.night_plans p where p.user_id = '00000000-0000-4000-a000-000000000e71' and p.expires_at > now();
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000e72","role":"authenticated"}', true);
set local role authenticated;
select is((select title from public.my_joined_plans()), 'A plan', '5: the title is hidden across a block');
select ok((select owner_name is null and starts_at is null and stops = '[]'::jsonb from public.my_joined_plans()),
          '5: ... and so are the owner, the time and the stops');
delete from public.plan_joins where user_id = '00000000-0000-4000-a000-000000000e72';
select is((select count(*)::int from public.my_joined_plans()), 0, '5: f can still leave');
reset role;
select is(pg_temp.joins_left(0), 0, '5: f''s join is gone');

-- 6. Privileges ------------------------------------------------------------------------------------
select ok(not has_function_privilege('authenticated', 'lore_private.cleanup_expired_night_plans()', 'EXECUTE')
          and not has_function_privilege('anon', 'lore_private.cleanup_expired_night_plans()', 'EXECUTE'),
          '6: no client role can call the cleanup');
select ok(not has_function_privilege('anon', 'public.my_joined_plans()', 'EXECUTE'), '6: signed out cannot list plans');
select ok(has_function_privilege('authenticated', 'public.join_plan(text)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.join_plan(text)', 'EXECUTE'),
          '6: join_plan is still for signed-in people only');

-- 7. The hourly sweep, where the server has pg_cron: ended plans, and unclaimed invites 30 days after
-- they expire (20261228201000_numbers_and_homes.sql) -------------------------------------------------
create function pg_temp.sweep_scheduled() returns boolean language plpgsql as $$
declare
  v_found boolean;
begin
  if to_regclass('cron.job') is null then
    return true;
  end if;
  execute $q$select exists (select 1 from cron.job j
                            where j.jobname = 'night-plans-cleanup' and j.schedule = '37 * * * *'
                              and j.command = 'select lore_private.cleanup_expired_night_plans(); select lore_private.cleanup_expired_pending_tags()')$q$
    into v_found;
  return v_found;
end $$;
select ok(pg_temp.sweep_scheduled(), '7: with pg_cron, the cleanup is scheduled hourly');

select * from finish();
rollback;
