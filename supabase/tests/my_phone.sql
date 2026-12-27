-- supabase/tests/my_phone.sql
--
-- pgTAP tests for supabase/migrations/20261227200000_my_phone.sql: your own phone number, and adding,
-- changing or removing it. Never live: a local stack or a branch DB, as postgres (`supabase test db`).
-- One transaction, undone by the final ROLLBACK.
--
-- People: pg_temp.u(n) = 00000000-0000-4000-a000-000000d4XXXX.
--   1 M   the caller, no number         2 S   (212) 555-0142, typed at sign-up
--   3 B   blocked M, +12125550143       4 T   the caller for the limit
--   5 U   a login with no profile

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(33);

create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000d4' || lpad(n::text, 4, '0'))::uuid;
$$;

-- One value, asked as this person ('ERROR <code>' when refused).
create function pg_temp.ask(p_caller integer, p_sql text, p_role text default 'authenticated')
returns text language plpgsql as $$
declare
  v_me text := current_user;
  v text;
begin
  perform set_config('request.jwt.claims',
                     json_strip_nulls(json_build_object('sub', case when p_caller is null then null else pg_temp.u(p_caller) end,
                                                        'role', p_role))::text, true);
  begin
    execute format('set local role %I', p_role);
    execute p_sql into v;
  exception when others then
    v := 'ERROR ' || sqlstate;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;

create function pg_temp.save(p_caller integer, p_phone text, p_role text default 'authenticated')
returns text language sql as $$
  select pg_temp.ask(p_caller, format('select public.set_my_phone(%L)', p_phone), p_role);
$$;

create function pg_temp.stored(n integer) returns text language sql as $$
  select phone from public.users where id = pg_temp.u(n);
$$;

create function pg_temp.tries(n integer) returns integer language sql as $$
  select coalesce(sum(writes), 0)::int from lore_private.hourly_writes where user_id = pg_temp.u(n) and kind = 'phone';
$$;

insert into auth.users (id, email)
select pg_temp.u(n), 'myp-' || n || '@test.local' from generate_series(1, 5) n;
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, u.id, 'MYP-TEST' from auth.users u where u.email like 'myp-%@test.local';
insert into public.users (id, username, phone)
select pg_temp.u(n), 'test_myp_' || n, case n when 2 then '(212) 555-0142' when 3 then '+12125550143' end
from generate_series(1, 4) n;
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(3), pg_temp.u(1));

-- Who may ask.
select is(pg_temp.ask(null, 'select public.my_phone()', 'anon'), 'ERROR 42501', 'anon can''t read');
select is(pg_temp.save(null, '2125550101', 'anon'), 'ERROR 42501', 'anon can''t write');
select is(pg_temp.ask(null, 'select public.my_phone()'), null, 'nobody signed in: nothing');
select is(pg_temp.save(null, '2125550101'), 'ERROR 42501', 'nobody signed in: refused');
select is(pg_temp.save(5, '2125550101'), 'ERROR 42501', 'a login with no profile: refused');
select is(pg_temp.ask(1, format('update public.users set phone = ''+12125550199'' where id = %L returning phone', pg_temp.u(1))),
          'ERROR 42501', 'the column itself is still closed to the app');

-- Adding, changing.
select is(pg_temp.ask(1, 'select public.my_phone()'), null, 'M has none');
select is(pg_temp.ask(2, 'select public.my_phone()'), '(212) 555-0142', 'S gets S''s own, as typed at sign-up');
select is(pg_temp.save(1, '(212) 555-0101'), 'saved', 'M adds one');
select is(pg_temp.stored(1), '+12125550101', 'kept in E.164');
select is(pg_temp.ask(1, 'select public.my_phone()'), '+12125550101', 'and M reads it back');
select is((select phone_hash from lore_private.user_phone_hashes where user_id = pg_temp.u(1)),
          lore_private.phone_hash('2125550101'), 'the hash follows');
select is(pg_temp.ask(2, 'select username from public.match_contacts(array[''+12125550101''])'), 'test_myp_1',
          'S, with M''s number, finds M');
select is(pg_temp.save(1, '+44 7700 900123'), 'saved', 'M changes it, to one outside the US');
select is(pg_temp.stored(1), '+447700900123', 'kept with its country code');
select is(pg_temp.ask(2, 'select username from public.match_contacts(array[''+12125550101''])'), null,
          'the old number finds nobody');
select is(pg_temp.stored(2), '(212) 555-0142', 'nobody else''s row changed');

-- Not a number: nothing changes, and it isn't counted.
select is(pg_temp.save(1, 'call me') || pg_temp.save(1, '555') || pg_temp.save(1, '1125550101')
          || pg_temp.save(1, repeat('2', 101)), 'invalidinvalidinvalidinvalid', 'refused');
select is(pg_temp.stored(1), '+447700900123', 'and the old one stays');
select is(pg_temp.save(1, '+447700900123'), 'saved', 'the same number again');
select is(pg_temp.tries(1), 2, 'only the two new numbers counted');

-- Taken, however it was typed, by whoever.
select is(pg_temp.save(1, '+1 212 555 0142'), 'taken', 'S''s number');
select is(pg_temp.save(1, '2125550143'), 'taken', 'B''s number: the same answer from someone who blocked M');
select is(pg_temp.stored(1), '+447700900123', 'and M''s stays');
select is(pg_temp.tries(1), 4, 'refused tries count');

-- The limit.
select is(pg_temp.save(1, '2125550104'), 'saved', 'the fifth');
select is(pg_temp.save(1, '2125550105') || pg_temp.save(1, '2125550142'), 'limitlimit',
          'then no more, and nothing said about whether it''s taken');
select is(pg_temp.save(1, '  '), 'saved', 'removing still works');
select is(pg_temp.stored(1), null, 'and it''s gone');
select is((select count(*)::int from lore_private.user_phone_hashes where user_id = pg_temp.u(1)), 0, 'the hash too');
select is(pg_temp.save(4, '2125550104'), 'saved', 'someone else can have it now, and has tries of their own');
update lore_private.hourly_writes set minute = minute - interval '25 hours' where user_id = pg_temp.u(1);
select is(pg_temp.save(1, '2125550105'), 'saved', 'a day later M can again');
select is(pg_temp.save(4, null), 'saved', 'null removes it as well');

select * from finish();
rollback;
