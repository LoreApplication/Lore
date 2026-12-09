-- supabase/tests/add_stop_with_rank.sql
--
-- Tests for public.add_stop_with_rank
-- (supabase/migrations/20261209191500_add_stop_with_rank.sql).
--
-- NOT RUN by the app, CI or any agent. Nothing in the repo runs SQL tests yet;
-- this is a script to paste and run by hand.
--
-- How to run
--   * On a local Supabase database or a branch, as postgres, AFTER the
--     migration is applied there. Use the live database only with Ben's OK.
--   * It needs at least one night in public.nights (any account's). It uses
--     the newest one and its owner; it never reads or prints anything else.
--   * Everything runs in one transaction that ends in ROLLBACK, so nothing it
--     writes is kept. If a check fails it raises "FAIL: ..." and the
--     transaction is aborted; run `rollback;` on its own before trying again.
--   * Section 3 adds a trigger on public.stops inside this transaction (gone at
--     ROLLBACK). Until then it holds a lock that makes other writes to stops
--     wait, so keep the run short; on live, use a quiet moment.
--   * Every check prints "ok: ..." as a NOTICE. All passing ends with
--     "add_stop_with_rank: all checks passed".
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

begin;

set local lock_timeout = '5s';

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

do $$
declare
  v_me        text := current_user;  -- switched back to this, not RESET ROLE
  v_fn        oid  := to_regproc('public.add_stop_with_rank')::oid;
  v_night     uuid;
  v_owner     uuid;
  v_unranked  bigint;
  v_stop      uuid := gen_random_uuid();
  v_bad       uuid;
  v_ret       record;
  v_refused   boolean;
  v_state     text;
  v_msg       text;
  r           record;
begin
  if v_fn is null then
    raise exception 'FAIL: public.add_stop_with_rank does not exist; apply the migration first';
  end if;

  -- 1. Grants ----------------------------------------------------------------------
  if not has_function_privilege('authenticated', v_fn, 'EXECUTE') then
    raise exception 'FAIL 1: authenticated can''t execute add_stop_with_rank';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE') then
    raise exception 'FAIL 1: anon can execute add_stop_with_rank';
  end if;
  if (select p.proacl is null from pg_proc p where p.oid = v_fn)
     or exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
                where p.oid = v_fn and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
    raise exception 'FAIL 1: PUBLIC can execute add_stop_with_rank';
  end if;
  if (select p.prosecdef from pg_proc p where p.oid = v_fn) then
    raise exception 'FAIL 1: add_stop_with_rank is SECURITY DEFINER';
  end if;
  if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                 where p.oid = v_fn and c.setting like 'search_path=%') then
    raise exception 'FAIL 1: add_stop_with_rank has no pinned search_path';
  end if;
  raise notice 'ok 1: authenticated only; security invoker; search_path pinned';

  if not (pg_has_role(current_user, 'authenticated', 'MEMBER')
          and pg_has_role(current_user, 'anon', 'MEMBER')) then
    raise exception 'FAIL: run this as postgres; % can''t switch to authenticated/anon', current_user;
  end if;

  -- A night to work on, and its owner. Read as postgres.
  select n.id, n.user_id into v_night, v_owner
  from public.nights as n
  where n.user_id is not null
  order by n.created_at desc nulls last
  limit 1;
  if v_night is null then
    raise exception 'FAIL: no night to test with; log one in the app first';
  end if;
  select count(*) into v_unranked from public.stops as s
  where s.night_id = v_night and s.bucket is null;

  -- 2. The owner adds a stop: the stop and its rank both exist ---------------------
  perform set_config('request.jwt.claims',
                     json_build_object('sub', v_owner, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select * into v_ret
  from public.add_stop_with_rank(p_night_id => v_night, p_stop_id => v_stop,
                                 p_name => 'Lore test: ranked stop', p_category => 'Dinner',
                                 p_bucket => 'loved', p_category_rank => 0,
                                 p_sort_order => 99, p_highlight => true,
                                 p_time_minutes => 1260, p_subtype => 'Ramen', p_area => 'Mission',
                                 p_latitude => 37.76, p_longitude => -122.42);
  execute format('set local role %I', v_me);

  if v_ret.id is distinct from v_stop or v_ret.night_id is distinct from v_night
     or v_ret.bucket::text is distinct from 'loved' or v_ret.category_rank is distinct from 0
     or v_ret.sort_order is distinct from 99 then
    raise exception 'FAIL 2: unexpected reply %', row_to_json(v_ret);
  end if;
  select * into r from public.stops as s where s.id = v_stop;
  if not found then
    raise exception 'FAIL 2: the stop was not saved';
  end if;
  -- "is distinct from", so a column that came back NULL fails instead of slipping past.
  if r.night_id is distinct from v_night or r.bucket::text is distinct from 'loved'
     or r.category_rank is distinct from 0 or r.sort_order is distinct from 99
     or r.name::text is distinct from 'Lore test: ranked stop'
     or r.category::text is distinct from 'Dinner' or r.highlight is distinct from true
     or r.time_minutes is distinct from 1260 or r.subtype::text is distinct from 'Ramen'
     or r.area::text is distinct from 'Mission' or r.latitude is distinct from 37.76
     or r.longitude is distinct from -122.42 then
    raise exception 'FAIL 2: the saved row is not what was sent';
  end if;
  raise notice 'ok 2: the stop and its rank were saved together';

  -- Default sort_order: after the night's last stop.
  set local role authenticated;
  select * into v_ret
  from public.add_stop_with_rank(p_night_id => v_night, p_name => 'Lore test: default order',
                                 p_category => 'Other', p_bucket => 'meh', p_category_rank => 0);
  execute format('set local role %I', v_me);
  if v_ret.id is null or v_ret.sort_order is distinct from
       (select max(s.sort_order) from public.stops as s where s.night_id = v_night) then
    raise exception 'FAIL 2: with no p_sort_order the stop should go last (got %)', row_to_json(v_ret);
  end if;
  raise notice 'ok 2: no p_sort_order puts the stop last; no p_stop_id makes a new id';

  -- Sending an id that is already a stop is refused (23505), and nothing changes.
  v_refused := false;
  begin
    set local role authenticated;
    perform public.add_stop_with_rank(p_night_id => v_night, p_stop_id => v_stop,
                                      p_name => 'Lore test: duplicate', p_category => 'Dinner',
                                      p_bucket => 'meh', p_category_rank => 3);
  exception when unique_violation then
    v_refused := true;
  end;
  execute format('set local role %I', v_me);
  if not v_refused
     or (select s.bucket::text from public.stops as s where s.id = v_stop) is distinct from 'loved' then
    raise exception 'FAIL 2: re-sending a saved stop id was not refused, or changed the stop';
  end if;
  raise notice 'ok 2: a stop id that is already saved is refused with 23505';

  -- 3. Atomic: the rank part fails -> no stop left behind ---------------------------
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
      perform public.add_stop_with_rank(p_night_id => v_night, p_stop_id => v_bad,
                                        p_name => 'Lore test: bad rank', p_category => 'Dinner',
                                        p_bucket => r.bucket, p_category_rank => r.category_rank);
    exception when others then
      v_refused := true;
      v_state := sqlstate;
    end;
    execute format('set local role %I', v_me);
    if not v_refused or v_state <> '22023' then
      raise exception 'FAIL 3 (%): not refused with 22023 (sqlstate %)', r.label, v_state;
    end if;
    if exists (select 1 from public.stops as s where s.id = v_bad) then
      raise exception 'FAIL 3 (%): a stop was left behind', r.label;
    end if;
    raise notice 'ok 3: % -> refused (22023), no stop saved', r.label;
  end loop;

  -- A failure after the row is written (the test trigger above) undoes the row too.
  v_bad := gen_random_uuid();
  v_refused := false;
  v_msg := null;
  begin
    set local role authenticated;
    perform public.add_stop_with_rank(p_night_id => v_night, p_stop_id => v_bad,
                                      p_name => 'Lore test: fail after insert', p_category => 'Dinner',
                                      p_bucket => 'fine', p_category_rank => 0);
  exception when others then
    v_refused := true;
    v_msg := sqlerrm;
  end;
  execute format('set local role %I', v_me);
  if not v_refused or v_msg not like 'lore test: failing after the stop row was written%' then
    raise exception 'FAIL 3: the test trigger did not fire (%)', v_msg;
  end if;
  if exists (select 1 from public.stops as s where s.id = v_bad) then
    raise exception 'FAIL 3: a failure after the insert left the stop behind';
  end if;
  raise notice 'ok 3: a failure after the row is written leaves no stop';

  -- 4. Another user can't add a stop to this night ----------------------------------
  v_bad := gen_random_uuid();
  perform set_config('request.jwt.claims',
                     json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true);
  v_refused := false;
  v_state := null;
  v_msg := null;
  begin
    set local role authenticated;
    perform public.add_stop_with_rank(p_night_id => v_night, p_stop_id => v_bad,
                                      p_name => 'Lore test: not my night', p_category => 'Dinner',
                                      p_bucket => 'loved', p_category_rank => 0);
  exception when others then
    v_refused := true;
    v_state := sqlstate;
    v_msg := sqlerrm;
  end;
  execute format('set local role %I', v_me);
  if not v_refused or v_state <> '42501' or v_msg not like '%not found, or not yours%' then
    raise exception 'FAIL 4: another user was not refused by the ownership check (sqlstate %, %)',
      v_state, v_msg;
  end if;
  if exists (select 1 from public.stops as s where s.id = v_bad) then
    raise exception 'FAIL 4: another user''s call left a stop behind';
  end if;
  raise notice 'ok 4: another user can''t add a stop to someone else''s night';

  -- 5. Signed in, but no user id: refused --------------------------------------------
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated')::text, true);
  v_refused := false;
  v_state := null;
  v_msg := null;
  begin
    set local role authenticated;
    perform public.add_stop_with_rank(p_night_id => v_night, p_name => 'Lore test: no user',
                                      p_category => 'Dinner', p_bucket => 'loved',
                                      p_category_rank => 0);
  exception when others then
    v_refused := true;
    v_state := sqlstate;
    v_msg := sqlerrm;
  end;
  execute format('set local role %I', v_me);
  if not v_refused or v_state <> '42501' or v_msg not like '%not signed in%' then
    raise exception 'FAIL 5: a session with no user id was not refused (sqlstate %, %)', v_state, v_msg;
  end if;
  raise notice 'ok 5: no user id -> refused';

  -- 6. anon can't execute it ---------------------------------------------------------
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  v_refused := false;
  v_msg := null;
  begin
    set local role anon;
    perform public.add_stop_with_rank(p_night_id => v_night, p_name => 'Lore test: anon',
                                      p_category => 'Dinner', p_bucket => 'loved',
                                      p_category_rank => 0);
  exception when insufficient_privilege then
    v_refused := true;
    v_msg := sqlerrm;
  end;
  execute format('set local role %I', v_me);
  if not v_refused or v_msg not like 'permission denied%' then
    raise exception 'FAIL 6: anon was not refused EXECUTE (%)', v_msg;
  end if;
  raise notice 'ok 6: anon can''t execute add_stop_with_rank';

  -- 7. No unranked stop was added ----------------------------------------------------
  if (select count(*) from public.stops as s where s.night_id = v_night and s.bucket is null)
     <> v_unranked then
    raise exception 'FAIL 7: the night has a new unranked stop';
  end if;
  raise notice 'ok 7: no unranked stop was added';

  perform set_config('request.jwt.claims', '', true);
  raise notice 'add_stop_with_rank: all checks passed';
end $$;

-- Nothing is kept: not the test stops, not the trigger, not its function.
rollback;
