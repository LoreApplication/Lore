-- supabase/tests/add_stop_with_rank.sql
--
-- pgTAP tests for public.add_stop_with_rank
-- (supabase/migrations/20261209191500_add_stop_with_rank.sql).
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after
-- every file in supabase/migrations is applied there:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/add_stop_with_rank.sql
--     or  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/add_stop_with_rank.sql
-- It is one transaction: it inserts a throwaway user, invite and night, adds a
-- test trigger on public.stops, and the final ROLLBACK undoes all of it. Each
-- check is a pgTAP ok/is line; finish() reports any that failed.
--
-- Calls made as authenticated or anon run inside DO blocks, so a refusal is
-- caught and recorded instead of aborting the transaction. The checks then run
-- as postgres (which reads public.stops without RLS), right after each step.
--
-- What it covers
--   1. Grants: authenticated can execute; anon and PUBLIC can't; it is
--      SECURITY INVOKER with a pinned search_path.
--   2. The owner adds a stop: the stop and its rank (bucket, category_rank)
--      both exist afterwards, and the reply says the same.
--   3. Atomic: when the rank part fails (bucket missing or not
--      loved/fine/meh, category_rank missing or negative) no stop is left
--      behind; and when anything fails after the row is written (a test
--      trigger), the row is gone too.
--   4. Another signed-in user can't add a stop to that night, and nothing is
--      written.
--   5. A signed-in session with no user id is refused.
--   6. anon can't execute it at all.
--   7. Nothing above left an unranked stop on the night.
--
-- Fixed ids (so the script is repeatable):
--   owner  00000000-0000-4000-a000-000000000a51
--   night  00000000-0000-4000-b000-000000000a51  (owned by owner)
--   stop   00000000-0000-4000-c000-000000000a51  (the stop section 2 adds)

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';

select plan(28);

-- The night to work on, and its owner. users_require_invite refuses a
-- public.users row without an invites row for it, so the invite goes in first.
insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-000000000a51', 'addstop-owner@test.local');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select '00000000-0000-4000-e000-000000000a51', null, '00000000-0000-4000-a000-000000000a51', 'ADDSTOP-TEST'
where not exists (select 1 from public.invites i
                  where i.invitee_id = '00000000-0000-4000-a000-000000000a51');

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-000000000a51', 'test_addstop_owner', 'Addstop Owner')
  on conflict (id) do nothing;   -- in case a trigger on auth.users already made it

insert into public.nights (id, user_id, title, person, date, bucket, rank_index) values
  ('00000000-0000-4000-b000-000000000a51', '00000000-0000-4000-a000-000000000a51',
   'Add stop test night', '', '2026-12-01', 'loved', 0);

-- Section 3's trigger: fails any insert of a stop with this exact name, after
-- the row is written. Only this test uses that name.
create function public.lore_test_fail_after_stop_insert()
returns trigger
language plpgsql
as $f$
begin
  raise exception 'lore test: failing after the stop row was written' using errcode = 'P0001';
end $f$;

create trigger lore_test_fail_after_stop_insert
  after insert on public.stops
  for each row
  when (new.name = 'Lore test: fail after insert')
  execute function public.lore_test_fail_after_stop_insert();

-- What each call did. Written as postgres after switching back from the
-- caller's role.
create temp table outcome (step text primary key, refused boolean, state text, msg text,
                           stop_id uuid) on commit drop;
create temp table reply (step text primary key, id uuid, night_id uuid, bucket text,
                         category_rank int, sort_order int, max_sort_order int) on commit drop;

-- Unranked stops on the night before anything runs (section 7 compares with this).
create temp table baseline on commit drop as
select count(*) as unranked from public.stops as s
where s.night_id = '00000000-0000-4000-b000-000000000a51' and s.bucket is null;


-- 1. Grants ----------------------------------------------------------------------------
select ok(to_regproc('public.add_stop_with_rank') is not null,
          '1: public.add_stop_with_rank exists');
select ok(has_function_privilege('authenticated', to_regproc('public.add_stop_with_rank')::oid, 'EXECUTE'),
          '1: authenticated can execute add_stop_with_rank');
select ok(not has_function_privilege('anon', to_regproc('public.add_stop_with_rank')::oid, 'EXECUTE'),
          '1: anon can''t execute add_stop_with_rank');
-- A null ACL means the defaults, which include PUBLIC; grantee 0 is PUBLIC.
select ok((select p.proacl is not null from pg_proc p where p.oid = to_regproc('public.add_stop_with_rank')::oid)
          and not exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
                          where p.oid = to_regproc('public.add_stop_with_rank')::oid
                            and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
          '1: PUBLIC can''t execute add_stop_with_rank');
select ok(not (select p.prosecdef from pg_proc p where p.oid = to_regproc('public.add_stop_with_rank')::oid),
          '1: add_stop_with_rank is SECURITY INVOKER');
select ok(exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                  where p.oid = to_regproc('public.add_stop_with_rank')::oid and c.setting like 'search_path=%'),
          '1: add_stop_with_rank has a pinned search_path');

select ok(pg_has_role(current_user, 'authenticated', 'MEMBER')
          and pg_has_role(current_user, 'anon', 'MEMBER'),
          'setup: the runner can switch to authenticated and anon (run as postgres)');
select ok(exists (select 1 from public.nights as n
                  where n.id = '00000000-0000-4000-b000-000000000a51' and n.user_id is not null),
          'setup: there is a night with an owner to test with');


-- 2. The owner adds a stop: the stop and its rank both exist -------------------------
do $$
declare
  v_me  text := current_user;  -- switched back to this, not RESET ROLE
  v_ret record;
begin
  perform set_config('request.jwt.claims',
                     json_build_object('sub', '00000000-0000-4000-a000-000000000a51',
                                       'role', 'authenticated')::text, true);
  set local role authenticated;
  select * into v_ret
  from public.add_stop_with_rank(p_night_id => '00000000-0000-4000-b000-000000000a51',
                                 p_stop_id => '00000000-0000-4000-c000-000000000a51',
                                 p_name => 'Lore test: ranked stop', p_category => 'Dinner',
                                 p_bucket => 'loved', p_category_rank => 0,
                                 p_sort_order => 99, p_highlight => true,
                                 p_time_minutes => 1260, p_subtype => 'Ramen', p_area => 'Mission',
                                 p_latitude => 37.76, p_longitude => -122.42);
  execute format('set local role %I', v_me);
  insert into reply values ('ranked', v_ret.id, v_ret.night_id, v_ret.bucket::text,
                            v_ret.category_rank, v_ret.sort_order, null);
end $$;

-- "is not distinct from", so a column that came back NULL fails instead of slipping past.
select ok(exists (select 1 from reply as r where r.step = 'ranked'
                  and r.id is not distinct from '00000000-0000-4000-c000-000000000a51'
                  and r.night_id is not distinct from '00000000-0000-4000-b000-000000000a51'
                  and r.bucket is not distinct from 'loved'
                  and r.category_rank is not distinct from 0
                  and r.sort_order is not distinct from 99),
          '2: the reply has the stop id, night, bucket, category_rank and sort_order');
select ok(exists (select 1 from public.stops as s where s.id = '00000000-0000-4000-c000-000000000a51'),
          '2: the stop was saved');
select ok(exists (select 1 from public.stops as r where r.id = '00000000-0000-4000-c000-000000000a51'
                  and r.night_id is not distinct from '00000000-0000-4000-b000-000000000a51'
                  and r.bucket::text is not distinct from 'loved'
                  and r.category_rank is not distinct from 0
                  and r.sort_order is not distinct from 99
                  and r.name::text is not distinct from 'Lore test: ranked stop'
                  and r.category::text is not distinct from 'Dinner'
                  and r.highlight is not distinct from true
                  and r.time_minutes is not distinct from 1260
                  and r.subtype::text is not distinct from 'Ramen'
                  and r.area::text is not distinct from 'Mission'
                  and r.latitude is not distinct from 37.76
                  and r.longitude is not distinct from -122.42),
          '2: the saved row is what was sent: the stop and its rank saved together');

-- Default sort_order: after the night's last stop.
do $$
declare
  v_me  text := current_user;
  v_ret record;
begin
  set local role authenticated;
  select * into v_ret
  from public.add_stop_with_rank(p_night_id => '00000000-0000-4000-b000-000000000a51',
                                 p_name => 'Lore test: default order',
                                 p_category => 'Other', p_bucket => 'meh', p_category_rank => 0);
  execute format('set local role %I', v_me);
  insert into reply values ('default order', v_ret.id, v_ret.night_id, v_ret.bucket::text,
                            v_ret.category_rank, v_ret.sort_order,
                            (select max(s.sort_order) from public.stops as s
                             where s.night_id = '00000000-0000-4000-b000-000000000a51'));
end $$;

select ok(exists (select 1 from reply as r where r.step = 'default order'
                  and r.id is not null
                  and r.sort_order is not distinct from r.max_sort_order),
          '2: no p_sort_order puts the stop last; no p_stop_id makes a new id');

-- Sending an id that is already a stop is refused (23505), and nothing changes.
-- Only unique_violation is caught: any other error fails the whole file.
do $$
declare
  v_me      text := current_user;
  v_refused boolean := false;
begin
  begin
    set local role authenticated;
    perform public.add_stop_with_rank(p_night_id => '00000000-0000-4000-b000-000000000a51',
                                      p_stop_id => '00000000-0000-4000-c000-000000000a51',
                                      p_name => 'Lore test: duplicate', p_category => 'Dinner',
                                      p_bucket => 'meh', p_category_rank => 3);
  exception when unique_violation then
    v_refused := true;
  end;
  execute format('set local role %I', v_me);
  insert into outcome values ('duplicate', v_refused, null, null,
                              '00000000-0000-4000-c000-000000000a51');
end $$;

select ok((select o.refused from outcome as o where o.step = 'duplicate')
          and (select s.bucket::text from public.stops as s
               where s.id = '00000000-0000-4000-c000-000000000a51') is not distinct from 'loved',
          '2: a stop id that is already saved is refused with 23505 and the stop is unchanged');


-- 3. Atomic: the rank part fails -> no stop left behind -------------------------------
do $$
declare
  v_me      text := current_user;
  v_bad     uuid;
  v_refused boolean;
  v_state   text;
  r         record;
begin
  for r in
    select * from (values
      ('no bucket',             null::text, 0),
      ('bucket not a bucket',   'great',    0),
      ('no category_rank',      'fine',     null::int),
      ('negative category_rank','fine',     -1)
    ) as t(label, bucket, category_rank)
  loop
    v_bad := gen_random_uuid();
    v_refused := false;
    v_state := null;
    begin
      set local role authenticated;
      perform public.add_stop_with_rank(p_night_id => '00000000-0000-4000-b000-000000000a51',
                                        p_stop_id => v_bad,
                                        p_name => 'Lore test: bad rank', p_category => 'Dinner',
                                        p_bucket => r.bucket, p_category_rank => r.category_rank);
    exception when others then
      v_refused := true;
      v_state := sqlstate;
    end;
    execute format('set local role %I', v_me);
    insert into outcome values (r.label, v_refused, v_state, null, v_bad);
  end loop;
end $$;

select is((select case when o.refused then o.state end from outcome as o where o.step = 'no bucket'),
          '22023', '3: no bucket -> refused (22023)');
select ok(not exists (select 1 from public.stops as s
                      where s.id = (select o.stop_id from outcome as o where o.step = 'no bucket')),
          '3: no bucket -> no stop saved');
select is((select case when o.refused then o.state end from outcome as o where o.step = 'bucket not a bucket'),
          '22023', '3: bucket not a bucket -> refused (22023)');
select ok(not exists (select 1 from public.stops as s
                      where s.id = (select o.stop_id from outcome as o where o.step = 'bucket not a bucket')),
          '3: bucket not a bucket -> no stop saved');
select is((select case when o.refused then o.state end from outcome as o where o.step = 'no category_rank'),
          '22023', '3: no category_rank -> refused (22023)');
select ok(not exists (select 1 from public.stops as s
                      where s.id = (select o.stop_id from outcome as o where o.step = 'no category_rank')),
          '3: no category_rank -> no stop saved');
select is((select case when o.refused then o.state end from outcome as o where o.step = 'negative category_rank'),
          '22023', '3: negative category_rank -> refused (22023)');
select ok(not exists (select 1 from public.stops as s
                      where s.id = (select o.stop_id from outcome as o where o.step = 'negative category_rank')),
          '3: negative category_rank -> no stop saved');

-- A failure after the row is written (the test trigger above) undoes the row too.
do $$
declare
  v_me      text := current_user;
  v_bad     uuid := gen_random_uuid();
  v_refused boolean := false;
  v_msg     text;
begin
  begin
    set local role authenticated;
    perform public.add_stop_with_rank(p_night_id => '00000000-0000-4000-b000-000000000a51',
                                      p_stop_id => v_bad,
                                      p_name => 'Lore test: fail after insert', p_category => 'Dinner',
                                      p_bucket => 'fine', p_category_rank => 0);
  exception when others then
    v_refused := true;
    v_msg := sqlerrm;
  end;
  execute format('set local role %I', v_me);
  insert into outcome values ('fail after insert', v_refused, null, v_msg, v_bad);
end $$;

select ok((select o.refused and o.msg like 'lore test: failing after the stop row was written%'
           from outcome as o where o.step = 'fail after insert'),
          '3: the test trigger fired after the row was written');
select ok(not exists (select 1 from public.stops as s
                      where s.id = (select o.stop_id from outcome as o where o.step = 'fail after insert')),
          '3: a failure after the row is written leaves no stop');


-- 4. Another user can't add a stop to this night --------------------------------------
do $$
declare
  v_me      text := current_user;
  v_bad     uuid := gen_random_uuid();
  v_refused boolean := false;
  v_state   text;
  v_msg     text;
begin
  perform set_config('request.jwt.claims',
                     json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true);
  begin
    set local role authenticated;
    perform public.add_stop_with_rank(p_night_id => '00000000-0000-4000-b000-000000000a51',
                                      p_stop_id => v_bad,
                                      p_name => 'Lore test: not my night', p_category => 'Dinner',
                                      p_bucket => 'loved', p_category_rank => 0);
  exception when others then
    v_refused := true;
    v_state := sqlstate;
    v_msg := sqlerrm;
  end;
  execute format('set local role %I', v_me);
  insert into outcome values ('other user', v_refused, v_state, v_msg, v_bad);
end $$;

select ok((select o.refused and o.state = '42501' and o.msg like '%not found, or not yours%'
           from outcome as o where o.step = 'other user'),
          '4: another user is refused by the ownership check (42501)');
select ok(not exists (select 1 from public.stops as s
                      where s.id = (select o.stop_id from outcome as o where o.step = 'other user')),
          '4: another user''s call leaves no stop behind');


-- 5. Signed in, but no user id: refused ------------------------------------------------
do $$
declare
  v_me      text := current_user;
  v_refused boolean := false;
  v_state   text;
  v_msg     text;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated')::text, true);
  begin
    set local role authenticated;
    perform public.add_stop_with_rank(p_night_id => '00000000-0000-4000-b000-000000000a51',
                                      p_name => 'Lore test: no user',
                                      p_category => 'Dinner', p_bucket => 'loved',
                                      p_category_rank => 0);
  exception when others then
    v_refused := true;
    v_state := sqlstate;
    v_msg := sqlerrm;
  end;
  execute format('set local role %I', v_me);
  insert into outcome values ('no user id', v_refused, v_state, v_msg, null);
end $$;

select ok((select o.refused and o.state = '42501' and o.msg like '%not signed in%'
           from outcome as o where o.step = 'no user id'),
          '5: a session with no user id is refused (42501, not signed in)');


-- 6. anon can't execute it -------------------------------------------------------------
-- Only insufficient_privilege is caught: any other error fails the whole file.
do $$
declare
  v_me      text := current_user;
  v_refused boolean := false;
  v_msg     text;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  begin
    set local role anon;
    perform public.add_stop_with_rank(p_night_id => '00000000-0000-4000-b000-000000000a51',
                                      p_name => 'Lore test: anon',
                                      p_category => 'Dinner', p_bucket => 'loved',
                                      p_category_rank => 0);
  exception when insufficient_privilege then
    v_refused := true;
    v_msg := sqlerrm;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  insert into outcome values ('anon', v_refused, null, v_msg, null);
end $$;

select ok((select o.refused and o.msg like 'permission denied%' from outcome as o where o.step = 'anon'),
          '6: anon can''t execute add_stop_with_rank (permission denied)');


-- 7. No unranked stop was added --------------------------------------------------------
select is((select count(*) from public.stops as s
           where s.night_id = '00000000-0000-4000-b000-000000000a51' and s.bucket is null),
          (select b.unranked from baseline as b),
          '7: no unranked stop was added');

select * from finish();

-- Nothing is kept: not the test user, night or stops, not the trigger, not its function.
rollback;
