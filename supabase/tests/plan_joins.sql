-- supabase/tests/plan_joins.sql
--
-- pgTAP tests for supabase/migrations/20261220120100_plan_joins.sql ("Send the plan", the week's
-- rhythm): night_plans are owner-only and the server makes the share token; nobody can write a
-- plan join directly; join_plan lets in only friends the owner follows, never the owner, never
-- across a block and never after the plan expires; joins are seen only by the joiner and the
-- owner; the joiner can leave and the owner can remove; plan_by_token shows a plan only to people
-- who could join it; the client roles hold only the privileges they need.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/plan_joins.sql
-- One transaction with throwaway users; the final ROLLBACK undoes everything.
--
-- People: o makes plans. o follows f (a friend) and k. s follows o, but o doesn't follow s.
-- k has blocked o.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(51);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-000000000e61', 'plan-o@test.local'),
  ('00000000-0000-4000-a000-000000000e62', 'plan-f@test.local'),
  ('00000000-0000-4000-a000-000000000e63', 'plan-s@test.local'),
  ('00000000-0000-4000-a000-000000000e64', 'plan-k@test.local');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'PLAN-TEST'
from auth.users u
where u.email like 'plan-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-000000000e61', 'test_plan_o', 'Olive'),
  ('00000000-0000-4000-a000-000000000e62', 'test_plan_f', 'Finn'),
  ('00000000-0000-4000-a000-000000000e63', 'test_plan_s', 'Sol'),
  ('00000000-0000-4000-a000-000000000e64', 'test_plan_k', 'Kit')
  on conflict (id) do nothing;

insert into public.follows (follower_id, following_id) values
  ('00000000-0000-4000-a000-000000000e61', '00000000-0000-4000-a000-000000000e62'),
  ('00000000-0000-4000-a000-000000000e61', '00000000-0000-4000-a000-000000000e64'),
  ('00000000-0000-4000-a000-000000000e63', '00000000-0000-4000-a000-000000000e61');

insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-000000000e64', '00000000-0000-4000-a000-000000000e61');
-- The block drops o's follow of k (blocks_remove_follows), and following back is refused while
-- the block stands, so k is out on both counts; join_plan's own block check is defense in depth.

-- 0. Shape ----------------------------------------------------------------------------
select has_table('public', 'night_plans', '0: night_plans exists');
select has_table('public', 'plan_joins', '0: plan_joins exists');
select is((select relrowsecurity from pg_class where oid = 'public.night_plans'::regclass), true,
          '0: row level security is on for night_plans');
select is((select relrowsecurity from pg_class where oid = 'public.plan_joins'::regclass), true,
          '0: row level security is on for plan_joins');
select has_function('public', 'join_plan', array['text'], '0: join_plan(text) exists');
select has_function('public', 'plan_by_token', array['text'], '0: plan_by_token(text) exists');

-- An expired plan of o's, made as postgres.
insert into public.night_plans (id, user_id, title, stops, share_token, created_at, expires_at) values
  ('00000000-0000-4000-b000-000000000e69', '00000000-0000-4000-a000-000000000e61', 'Last week', '[{"name":"Dante"}]',
   'ffffffffffffffffffffffffffffffff', now() - interval '5 days', now() - interval '2 days');

-- 1. The owner makes a plan; the server makes the token ------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000e61","role":"authenticated"}', true);
set local role authenticated;

select lives_ok($$insert into public.night_plans (user_id, title, stops)
                  values ('00000000-0000-4000-a000-000000000e61', 'Saturday in the West Village',
                          '[{"name":"Bar Pisellino"},{"name":"Employees Only"},{"name":"Smalls"}]')$$,
                '1: o can make a plan');
-- The plan's id, kept in a setting so every role below can use it.
select set_config('test.plan_id',
                  (select id::text from public.night_plans where title = 'Saturday in the West Village'), true);
select throws_ok($$insert into public.night_plans (id, user_id, title, stops)
                   values (gen_random_uuid(), '00000000-0000-4000-a000-000000000e61', 'Own id', '[{"name":"X"}]')$$,
                 '42501', null, '1: the client cannot choose a plan''s id either');
select ok((select share_token ~ '^[0-9a-f]{32}$' from public.night_plans
           where id = current_setting('test.plan_id')::uuid),
          '1: the plan got a 32-character token from the server');
select ok((select expires_at > now() + interval '2 days' and expires_at <= now() + interval '3 days'
           from public.night_plans where id = current_setting('test.plan_id')::uuid),
          '1: the plan lasts three days');
select throws_ok($$insert into public.night_plans (user_id, title, stops, share_token)
                   values ('00000000-0000-4000-a000-000000000e61', 'Chosen', '[{"name":"X"}]',
                           '0123456789abcdef0123456789abcdef')$$,
                 '42501', null, '1: the client cannot choose a token');
select throws_ok($$update public.night_plans set expires_at = now() + interval '1 year'$$,
                 '42501', null, '1: the client cannot extend a plan');
select lives_ok($$update public.night_plans set title = 'Saturday, West Village'
                  where id = current_setting('test.plan_id')::uuid$$,
                '1: o can rename the plan');
select throws_ok($$insert into public.night_plans (user_id, title, stops)
                   values ('00000000-0000-4000-a000-000000000e61', '   ', '[{"name":"X"}]')$$,
                 '23514', null, '1: a blank title is refused');
select throws_ok($$insert into public.night_plans (user_id, title, stops)
                   values ('00000000-0000-4000-a000-000000000e61', 'No stops', '[]')$$,
                 '23514', null, '1: a plan needs a stop');
select throws_ok($$insert into public.night_plans (user_id, title, stops)
                   values ('00000000-0000-4000-a000-000000000e61', 'Not a list', '{"name":"X"}')$$,
                 '23514', null, '1: stops must be a list');
select throws_ok($$insert into public.night_plans (user_id, title, stops)
                   values ('00000000-0000-4000-a000-000000000e62', 'As Finn', '[{"name":"X"}]')$$,
                 '42501', null, '1: o cannot make a plan as someone else');
-- One, not two: making the plan above swept last week's expired one
-- (20261222120000_plan_expiry_cleanup.sql, tested in plan_expiry_cleanup.sql).
select is((select count(*)::int from public.night_plans), 1, '1: o sees their own open plan');
select is(public.join_plan((select share_token from public.night_plans
                            where id = current_setting('test.plan_id')::uuid)),
          'unavailable', '1: the owner cannot join their own plan');
reset role;

-- 2. Nobody else sees o's plans or can write a join ------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000e62","role":"authenticated"}', true);
set local role authenticated;

select is((select count(*)::int from public.night_plans), 0, '2: f sees none of o''s plans directly');
select throws_ok($$insert into public.plan_joins (plan_id, user_id)
                   values ('00000000-0000-4000-b000-000000000e61', '00000000-0000-4000-a000-000000000e62')$$,
                 '42501', null, '2: nobody can write a join directly');
select lives_ok($$delete from public.night_plans$$, '2: f''s delete runs but reaches none of o''s plans');
select lives_ok($$update public.night_plans set title = 'Hijacked'$$, '2: f''s rename runs but reaches nothing');
reset role;
select is((select title from public.night_plans where id = current_setting('test.plan_id')::uuid),
          'Saturday, West Village', '2: o''s plan is untouched');

-- The token, for the people o sent it to (and the ones who only found it), kept in a setting so
-- every role below can read it.
select set_config('test.plan_token',
                  (select share_token from public.night_plans where id = current_setting('test.plan_id')::uuid),
                  true);

-- 3. A friend o follows can join, once -------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000e62","role":"authenticated"}', true);
set local role authenticated;

select is((select count(*)::int from public.plan_by_token(current_setting('test.plan_token'))), 1,
          '3: f can open the plan from the link');
select is((select owner_name from public.plan_by_token(current_setting('test.plan_token'))), 'Olive',
          '3: the plan shows whose it is');
select is(public.join_plan(current_setting('test.plan_token')), 'joined', '3: f joins');
select is(public.join_plan(current_setting('test.plan_token')), 'already', '3: joining twice changes nothing');
select is((select joined from public.plan_by_token(current_setting('test.plan_token'))), true,
          '3: the plan says f has joined');
select is((select count(*)::int from public.plan_joins), 1, '3: f sees their own join');
select is(public.join_plan('ffffffffffffffffffffffffffffffff'), 'unavailable', '3: an expired plan cannot be joined');
select is((select count(*)::int from public.plan_by_token('ffffffffffffffffffffffffffffffff')), 0,
          '3: an expired plan does not open');
select is(public.join_plan('not-a-token'), 'unavailable', '3: a malformed token is refused');
select is(public.join_plan('0000000000000000000000000000abcd'), 'unavailable', '3: a wrong token is refused');
reset role;

-- 4. Someone o doesn't follow cannot join, even with the link ---------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000e63","role":"authenticated"}', true);
set local role authenticated;

select is(public.join_plan(current_setting('test.plan_token')), 'unavailable', '4: s (not followed by o) cannot join');
select is((select count(*)::int from public.plan_by_token(current_setting('test.plan_token'))), 0,
          '4: s cannot open the plan');
select is((select count(*)::int from public.plan_joins), 0, '4: s sees nobody''s joins');
reset role;

-- 5. Never across a block ----------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000e64","role":"authenticated"}', true);
set local role authenticated;

select is(public.join_plan(current_setting('test.plan_token')), 'unavailable', '5: k blocked o (which dropped o''s follow), so k cannot join');
select is((select count(*)::int from public.plan_by_token(current_setting('test.plan_token'))), 0,
          '5: k cannot open the plan');
reset role;

-- 6. The owner sees who joined and can take someone off ---------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000e61","role":"authenticated"}', true);
set local role authenticated;

select is((select array_agg(user_id::text) from public.plan_joins),
          array['00000000-0000-4000-a000-000000000e62'], '6: o sees that f joined');
delete from public.plan_joins where user_id = '00000000-0000-4000-a000-000000000e62';
select is((select count(*)::int from public.plan_joins), 0, '6: o can take f off the plan');
reset role;

-- 7. A friend can leave --------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000e62","role":"authenticated"}', true);
set local role authenticated;
select is(public.join_plan(current_setting('test.plan_token')), 'joined', '7: f joins again');
delete from public.plan_joins;
select is((select count(*)::int from public.plan_joins), 0, '7: f can leave');
reset role;

-- 8. Signed out gets nothing -------------------------------------------------------------------
set local role anon;
select throws_ok($$select count(*) from public.night_plans$$, '42501', null, '8: signed out cannot read plans');
select throws_ok($$select public.join_plan('ffffffffffffffffffffffffffffffff')$$, '42501', null,
                 '8: signed out cannot join');
reset role;

-- 9. Privileges ---------------------------------------------------------------------------------
select ok(not has_table_privilege('authenticated', 'public.night_plans', 'TRUNCATE, TRIGGER, REFERENCES'),
          '9: authenticated cannot TRUNCATE, add triggers to or reference night_plans');
select ok(not has_table_privilege('authenticated', 'public.plan_joins', 'INSERT, UPDATE, TRUNCATE, TRIGGER, REFERENCES'),
          '9: authenticated can only read and delete plan_joins');
select ok(not has_table_privilege('anon', 'public.plan_joins', 'SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER')
          and not has_table_privilege('anon', 'public.night_plans', 'SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER'),
          '9: anon has no privilege at all on either table');
select ok(not has_function_privilege('authenticated', 'lore_private.can_join_plan(public.night_plans, uuid)', 'EXECUTE'),
          '9: the join check cannot be called by the client');

-- 10. 30 open plans each, and deleting a user deletes their plans and joins ----------------------
insert into public.night_plans (user_id, title, stops)
select '00000000-0000-4000-a000-000000000e63', 'Plan ' || g, '[{"name":"X"}]' from generate_series(1, 30) g;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000e63","role":"authenticated"}', true);
set local role authenticated;
select throws_ok($$insert into public.night_plans (user_id, title, stops)
                   values ('00000000-0000-4000-a000-000000000e63', 'One too many', '[{"name":"X"}]')$$,
                 '23514', 'You can keep up to 30 plans at once.', '10: a 31st open plan is refused');
reset role;
select is((select count(*)::int from pg_constraint
           where contype = 'f' and confrelid = 'public.users'::regclass and confdeltype = 'c'
             and conrelid in ('public.night_plans'::regclass, 'public.plan_joins'::regclass)),
          2, '10: deleting a user deletes their plans and their joins');

select * from finish();
rollback;
