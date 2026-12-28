-- supabase/tests/nights_people_can_join.sql
--
-- pgTAP tests for supabase/migrations/20261228123000_nights_people_can_join.sql: a plan anyone with its
-- link can join, how long it lives, what the invite shows to whom, being taken off, and a hosted plan's
-- privacy. Never live: a local stack or a branch DB, as postgres (`supabase test db`). One transaction,
-- undone by the final ROLLBACK.
--
-- People: 1 Olive makes plans. 2 Finn and she follow each other. 3 Sol is a stranger. 4 Kit has blocked
-- her. 5 Ava is another stranger, whom Finn follows and who follows him. 11-20 fill a hosted plan.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(80);

create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000f8' || lpad(n::text, 4, '0'))::uuid;
$$;

insert into auth.users (id, email)
select pg_temp.u(n), 'join-' || n || '@test.local' from generate_series(1, 20) n;
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, pg_temp.u(n), 'JOIN-TEST' from generate_series(1, 20) n
where not exists (select 1 from public.invites i where i.invitee_id = pg_temp.u(n));
insert into public.users (id, username, display_name)
select pg_temp.u(n), 'test_join_' || n,
       (array['Olive Example', 'Finn', 'Sol', 'Kit', 'Ava'])[n] from generate_series(1, 20) n
on conflict (id) do nothing;
insert into public.follows (follower_id, following_id) values
  (pg_temp.u(1), pg_temp.u(2)), (pg_temp.u(2), pg_temp.u(1)),
  (pg_temp.u(2), pg_temp.u(5)), (pg_temp.u(5), pg_temp.u(2));
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(4), pg_temp.u(1));

-- One value, asked as this person (null: signed out); 'ERROR <code>' when refused.
create function pg_temp.ask(p_caller integer, p_sql text, p_role text default null)
returns text language plpgsql as $$
declare
  v_me text := current_user;
  v_role text := coalesce(p_role, case when p_caller is null then 'anon' else 'authenticated' end);
  v text;
begin
  perform set_config('request.jwt.claims', json_strip_nulls(json_build_object(
    'sub', case when p_caller is null then null else pg_temp.u(p_caller) end, 'role', v_role))::text, true);
  begin
    execute format('set local role %I', v_role);
    execute p_sql into v;
  exception when others then
    v := 'ERROR ' || sqlstate;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;

create temp table t (k text primary key, v text);
create function pg_temp.tok(p text) returns text language sql stable as $$ select v from pg_temp.t where k = p $$;
-- One field of the invite, as this person.
create function pg_temp.inv(p_caller integer, p_plan text, p_field text) returns text language sql as $$
  select pg_temp.ask(p_caller, format('select public.plan_invite(%L) ->> %L', pg_temp.tok(p_plan), p_field));
$$;

-- 0. Is it live, and who may call what -----------------------------------------------------
select is(pg_temp.ask(1, 'select public.plan_invite()'), null, '0: asked with nothing it answers null');
select is(pg_temp.ask(null, 'select public.join_open_plan(''x'')'), 'ERROR 42501', '0: signed out cannot join');
select is(pg_temp.ask(1, 'select public.set_plan_host(gen_random_uuid(), ''Juniper Room'')'), 'ERROR 42501', '0: no person can set a host');
select is(pg_temp.ask(1, 'select public.plan_host_total(gen_random_uuid())'), 'ERROR 42501', '0: ... or read a total');
select is(pg_temp.ask(null, 'select public.plan_host_total(gen_random_uuid())'), 'ERROR 42501', '0: ... signed out either');
select is(pg_temp.ask(1, 'insert into public.night_plans (user_id, title, stops, link_joins, host_label) values (auth.uid(), ''x'', ''[]'', true, ''Juniper Room'') returning id'),
          'ERROR 42501', '0: a host cannot be claimed while making a plan');
select is(pg_temp.ask(1, 'insert into public.night_plans (user_id, title, stops, link_joins, expires_at) values (auth.uid(), ''x'', ''[]'', true, now() + interval ''1 year'') returning id'),
          'ERROR 42501', '0: nor an end date');

-- 1. Plans as 1.0.1 makes them -------------------------------------------------------------
insert into t select 'old', pg_temp.ask(1, $$insert into public.night_plans (user_id, title, starts_at, stops)
  values (auth.uid(), 'Old', now() + interval '6 hours', '[{"name":"Dante"}]') returning share_token$$);
select is((select expires_at - created_at from public.night_plans where share_token = pg_temp.tok('old')),
          interval '3 days', '1: tonight''s plan still lives 3 days');
select is(pg_temp.ask(1, 'insert into public.night_plans (user_id, title, stops) values (auth.uid(), ''x'', ''[]'') returning id'),
          'ERROR 23514', '1: ... and still needs a stop');
select is(pg_temp.inv(null, 'old', 'title'), null, '1: signed out, its link shows nothing');
select is(pg_temp.inv(3, 'old', 'title'), null, '1: nor to a stranger');
select is(pg_temp.ask(3, format('select public.join_open_plan(%L)', pg_temp.tok('old'))), 'unavailable', '1: who cannot join it');
select is(pg_temp.inv(2, 'old', 'title'), 'Old', '1: a friend she follows sees it');
select is(pg_temp.ask(2, format('select public.join_plan(%L)', pg_temp.tok('old'))), 'joined', '1: and joins as before');
insert into public.follows (follower_id, following_id) values (pg_temp.u(1), pg_temp.u(3));
select is(pg_temp.ask(3, format('select public.join_open_plan(%L)', pg_temp.tok('old'))), 'joined', '1: another friend says yes on the new invite');
select is(pg_temp.inv(2, 'old', 'people')::jsonb #>> '{0,display_name}' || ' ' || pg_temp.inv(2, 'old', 'stars'), 'Finn 1',
          '1: each sees only themselves, as those versions say');
select is(jsonb_array_length(pg_temp.inv(1, 'old', 'people')::jsonb), 2, '1: and she sees both');
delete from public.follows where follower_id = pg_temp.u(1) and following_id = pg_temp.u(3);
select is(pg_temp.ask(1, 'update public.night_plans set link_joins = true returning id'), 'ERROR 42501', '1: it cannot be opened up later');

-- 2. A plan for Saturday -------------------------------------------------------------------
insert into t select 'sat', pg_temp.ask(1, $$insert into public.night_plans (user_id, title, starts_at, stops, look, link_joins)
  values (auth.uid(), 'One before New Year''s', now() + interval '5 days',
          '[{"name":"Bar Pisellino","at":"2026-12-30T20:00:00-05:00","area":"West Village","lat":40.7,"lng":-74.0,"cat":"Drinks"}]',
          'dusk', true) returning share_token$$);
select ok(pg_temp.tok('sat') ~ '^[0-9a-f]{32}$', '2: she makes one 5 days ahead');
select is((select expires_at - starts_at from public.night_plans where share_token = pg_temp.tok('sat')),
          interval '2 days', '2: it lives until 2 days after it starts');
select is(pg_temp.ask(1, 'insert into public.night_plans (user_id, title, starts_at, stops, link_joins) values (auth.uid(), ''x'', now() + interval ''61 days'', ''[]'', true) returning id'),
          'ERROR 23514', '2: at most 60 days ahead');
select ok(pg_temp.ask(1, 'insert into public.night_plans (user_id, title, starts_at, stops, link_joins) values (auth.uid(), ''No stops'', now() + interval ''2 days'', ''[]'', true) returning id') !~ 'ERROR',
          '2: stops are optional');
select is(pg_temp.ask(1, 'insert into public.night_plans (user_id, title, stops, link_joins, look) values (auth.uid(), ''x'', ''[]'', true, ''neon'') returning id'),
          'ERROR 23514', '2: only the four skies');
select ok(pg_temp.ask(1, format('update public.night_plans set starts_at = now() + interval ''8 days'' where share_token = %L returning id', pg_temp.tok('sat'))) !~ 'ERROR', '2: she can move it');
select is((select expires_at - starts_at from public.night_plans where share_token = pg_temp.tok('sat')),
          interval '2 days', '2: and its end moves too');

-- 3. The invite ----------------------------------------------------------------------------
select is(pg_temp.inv(null, 'sat', 'title'), 'One before New Year''s', '3: signed out, the link shows the title');
select is(pg_temp.inv(null, 'sat', 'owner'), 'Olive', '3: the first name of whoever made it');
select is(pg_temp.inv(null, 'sat', 'stops'), '[{"at": "2026-12-30T20:00:00-05:00", "name": "Bar Pisellino"}]', '3: a stop''s name and time, not its spot');
select is(pg_temp.inv(null, 'sat', 'token'), null, '3: never the token back');
select is(pg_temp.inv(3, 'sat', 'open'), 'true', '3: someone she doesn''t follow can say yes');
select ok(pg_temp.inv(3, 'sat', 'stops') like '%West Village%', '3: signed in, a stop has its spot');
select is(pg_temp.inv(4, 'sat', 'title'), null, '3: across a block there is nothing');
select is(pg_temp.ask(4, format('select public.join_open_plan(%L)', pg_temp.tok('sat'))), 'unavailable', '3: ... to join either');
select is(pg_temp.inv(1, 'sat', 'mine'), 'true', '3: she sees that it''s hers');
select is(pg_temp.inv(1, 'sat', 'open'), 'false', '3: and can''t join her own');
select is(pg_temp.ask(3, format('select public.plan_invite(null, %L) ->> ''title''', (select id from public.night_plans where share_token = pg_temp.tok('sat')))),
          null, '3: its id opens nothing for a stranger');
select is(pg_temp.ask(null, 'select public.plan_invite(''ffffffffffffffffffffffffffffffff'')'), null, '3: a wrong token shows nothing');

-- 4. I'm in --------------------------------------------------------------------------------
select is(pg_temp.ask(3, format('select public.join_open_plan(%L)', pg_temp.tok('sat'))), 'joined', '4: Sol is in');
select is(pg_temp.ask(3, format('select public.join_open_plan(%L)', pg_temp.tok('sat'))), 'joined', '4: twice is fine');
select is(pg_temp.ask(2, format('select public.join_plan(%L)', pg_temp.tok('sat'))), 'joined', '4: Finn joins from 1.0.1');
select is(pg_temp.inv(5, 'sat', 'people')::jsonb #>> '{0,display_name}', 'Sol', '4: Ava sees Sol');
select is(jsonb_array_length(pg_temp.inv(5, 'sat', 'people')::jsonb), 1, '4: but not Finn, whom 1.0.1 told that only Olive would');
select is(jsonb_array_length(pg_temp.inv(1, 'sat', 'people')::jsonb), 2, '4: Olive sees both');
select is(pg_temp.inv(null, 'sat', 'people'), '[]', '4: signed out, nobody');
select is(pg_temp.inv(null, 'sat', 'stars'), '2', '4: only two stars');
select is(pg_temp.ask(3, format('select public.plan_invite(null, %L) ->> ''joined''', (select id from public.night_plans where share_token = pg_temp.tok('sat')))),
          'true', '4: Sol can open it from Your plans');
select is(pg_temp.ask(3, 'insert into public.plan_joins (plan_id, user_id) select plan_id, pg_temp.u(5) from public.plan_joins limit 1 returning plan_id'),
          'ERROR 42501', '4: nobody can put anyone on a plan');

-- 5. Off again -----------------------------------------------------------------------------
select ok(pg_temp.ask(3, 'delete from public.plan_joins returning plan_id') !~ 'ERROR', '5: Sol can''t make it');
select is(pg_temp.ask(3, format('select public.join_open_plan(%L)', pg_temp.tok('sat'))), 'joined', '5: and can change their mind');
select ok(pg_temp.ask(1, format('delete from public.plan_joins where user_id = %L returning plan_id', pg_temp.u(3))) !~ 'ERROR', '5: Olive takes Sol off');
select is(pg_temp.ask(3, format('select public.join_open_plan(%L)', pg_temp.tok('sat'))), 'unavailable', '5: the link doesn''t let them back on');
select is(pg_temp.ask(3, format('select public.join_plan(%L)', pg_temp.tok('sat'))), 'unavailable', '5: nor from 1.0.1');
select is(pg_temp.inv(3, 'sat', 'title'), null, '5: or show them the plan');

-- 6. Once the night has been ----------------------------------------------------------------
update public.night_plans set created_at = now() - interval '3 days', starts_at = now() - interval '13 hours',
  expires_at = now() + interval '1 day' where share_token = pg_temp.tok('sat');
select is(pg_temp.inv(5, 'sat', 'open'), 'false', '6: the morning after it''s over');
select is(pg_temp.ask(5, format('select public.join_open_plan(%L)', pg_temp.tok('sat'))), 'unavailable', '6: nobody new can join');
select is(jsonb_array_length(pg_temp.inv(1, 'sat', 'people')::jsonb), 1, '6: Olive still has who was in, for her log');

-- 7. Hosted --------------------------------------------------------------------------------
insert into t select 'host', pg_temp.ask(1, $$insert into public.night_plans (user_id, title, starts_at, stops, look, link_joins)
  values (auth.uid(), 'Vinyl Thursday', now() + interval '4 days', '[]', 'ember', true) returning share_token$$);
insert into t select 'hostid', id::text from public.night_plans where share_token = pg_temp.tok('host');
select is(pg_temp.ask(null, format('select public.set_plan_host(%L, ''  Juniper Room '', gen_random_uuid())', pg_temp.tok('hostid')), 'service_role'),
          'true', '7: the service role sets the host');
select is(pg_temp.inv(null, 'host', 'host'), 'Juniper Room', '7: it is on the invite');
select is(pg_temp.ask(null, format('select public.set_plan_host(%L, ''Juniper Room'')', (select id from public.night_plans where share_token = pg_temp.tok('old'))), 'service_role'),
          'false', '7: never on a plan that isn''t open to its link');
select pg_temp.ask(n, format('select public.join_open_plan(%L)', pg_temp.tok('host'))) from generate_series(11, 17) n;
select pg_temp.ask(n, format('select public.join_open_plan(%L)', pg_temp.tok('host'))) from (values (2), (5)) v(n);
select is(pg_temp.ask(null, format('select public.plan_host_total(%L)', pg_temp.tok('hostid')), 'service_role'), null, '7: nine people: no total');
select is(pg_temp.inv(null, 'host', 'stars'), '0', '7: and no stars that would give it away');
select pg_temp.ask(18, format('select public.join_open_plan(%L)', pg_temp.tok('host')));
select is(pg_temp.ask(null, format('select public.plan_host_total(%L)', pg_temp.tok('hostid')), 'service_role'), '10', '7: ten: the total');
select is(pg_temp.ask(1, format('select count(*) from public.plan_joins where plan_id = %L', pg_temp.tok('hostid'))), '0', '7: its owner reads no joins');
select is(pg_temp.inv(1, 'host', 'people'), '[]', '7: and gets no names');
select is(jsonb_array_length(pg_temp.inv(5, 'host', 'people')::jsonb), 2, '7: Ava sees herself and Finn, her friend');
select is(pg_temp.ask(null, format('select public.set_plan_host(%L, null)', pg_temp.tok('hostid')), 'service_role'),
          'false', '7: the host can''t be taken off, or changed, once people are in');

-- 8. Someone's place -----------------------------------------------------------------------
insert into t select 'home', pg_temp.ask(1, $$insert into public.night_plans (user_id, title, starts_at, stops, link_joins)
  values (auth.uid(), 'Pregame', now() + interval '1 day',
          '[{"name":"Olive''s place","at":"8","area":"SECRET AREA","lat":40.71,"lng":-73.95,"home":true},
            {"name":"Smalls","at":"10","area":"West Village","lat":40.7,"lng":-74.0,"home":false}]', true) returning share_token$$);
select is(pg_temp.inv(3, 'home', 'stops')::jsonb -> 0, '{"at": "8", "home": true, "name": "Olive''s place"}'::jsonb, '8: someone''s place: its name and time only');
select is(pg_temp.inv(3, 'home', 'stops')::jsonb #>> '{1,area}', 'West Village', '8: a bar keeps its spot');
select ok(pg_temp.inv(null, 'home', 'stops') !~ 'SECRET|40\.71', '8: nor signed out');
select ok(pg_temp.inv(1, 'home', 'stops') !~ 'SECRET|40\.71', '8: nor to Olive, from the invite');
select ok(pg_temp.ask(3, format('select stops from public.plan_by_token(%L)', pg_temp.tok('home'))) ~ 'Smalls', '8: 1.0.1''s plan_by_token still opens it');
select ok(pg_temp.ask(3, format('select stops from public.plan_by_token(%L)', pg_temp.tok('home'))) !~ 'SECRET|40\.71', '8: without the home''s spot');
select is(pg_temp.ask(3, format('select public.join_open_plan(%L)', pg_temp.tok('home'))), 'joined', '8: Sol is in');
select ok(pg_temp.ask(3, 'select stops from public.my_joined_plans()') !~ 'SECRET|40\.71', '8: nor from the plans they joined');

-- 9. A block -------------------------------------------------------------------------------
insert into t select 'ava', pg_temp.ask(5, $$insert into public.night_plans (user_id, title, starts_at, stops, link_joins)
  values (auth.uid(), 'Ava''s', now() + interval '1 day', '[]', true) returning share_token$$);
select pg_temp.ask(n, format('select public.join_open_plan(%L)', pg_temp.tok('ava'))) from (values (1), (3)) v(n);
select pg_temp.ask(2, format('select public.join_open_plan(%L)', pg_temp.tok('home')));
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(3), pg_temp.u(1));
create function pg_temp.who(plan text) returns text language sql as $$
  select string_agg(right(j.user_id::text, 1), ',' order by j.user_id) from public.plan_joins j
  join public.night_plans p on p.id = j.plan_id where p.share_token = pg_temp.tok(plan) $$;
select is(pg_temp.who('home'), '2', '9: Sol blocks Olive: off her plan, and Finn stays');
select is(pg_temp.who('ava'), '1,3', '9: both stay on Ava''s');
select is(jsonb_array_length(pg_temp.inv(1, 'ava', 'people')::jsonb), 1, '9: where neither sees the other');
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(5), pg_temp.u(1));
select is(pg_temp.who('ava'), '3', '9: the owner blocking works the same');
delete from public.blocks where blocker_id = pg_temp.u(3);
select is(pg_temp.who('home'), '2', '9: undoing a block puts nobody back');
select is(pg_temp.ask(3, format('select public.join_open_plan(%L)', pg_temp.tok('home'))), 'joined', '9: but Sol can say yes again');

select * from finish();
rollback;
