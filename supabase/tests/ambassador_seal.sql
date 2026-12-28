-- supabase/tests/ambassador_seal.sql
--
-- pgTAP tests for supabase/migrations/20261229120000_ambassador_seal.sql: only the service role gives
-- or takes the seal, nobody can give it to themselves, whoever can open the profile can read it, and
-- the welcome is due once. Never live: a local stack or a branch DB, as postgres (`supabase test db`).
-- One transaction, undone by the final ROLLBACK.
--
-- People: pg_temp.u(n). 1 Sam, 2 Ava, 3 Jo (private), 4 a stranger, 5 blocked Sam.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(47);

create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000a5' || lpad(n::text, 4, '0'))::uuid;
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

-- "ambassador/welcome_due" as this person reads it; 'none' when there's no row.
create function pg_temp.sees(p_caller integer, p_who integer) returns text language sql as $$
  select coalesce(pg_temp.ask(p_caller, format(
    'select ambassador::text || ''/'' || coalesce(welcome_due::text, ''-'') from public.ambassador_status(%L)', pg_temp.u(p_who))), 'none');
$$;

insert into auth.users (id, email)
select pg_temp.u(n), 'amb-' || n || '@test.local' from generate_series(1, 5) n;
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, u.id, 'AMB-TEST' from auth.users u where u.email like 'amb-%@test.local';
insert into public.users (id, username)
select pg_temp.u(n), 'test_amb_' || n from generate_series(1, 5) n;
update public.users set is_private = (id = pg_temp.u(3)) where id in (select pg_temp.u(n) from generate_series(1, 5) n);
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(5), pg_temp.u(1));

-- An ordinary account can't give itself the seal, by any route ------------------------------------
select is(pg_temp.ask(1, 'select result from public.give_ambassador_seal(''test_amb_1'')'), 'ERROR 42501', 'not by the function');
select is(pg_temp.ask(1, 'select result from public.take_ambassador_seal(''test_amb_1'')'), 'ERROR 42501', 'nor take it');
select is(pg_temp.ask(1, 'select result from lore_private.set_ambassador_seal(array[''test_amb_1''], true)'), 'ERROR 42501', 'nor the private one');
select is(pg_temp.ask(1, format('insert into lore_private.ambassadors (user_id) values (%L) returning active::text', pg_temp.u(1))),
          'ERROR 42501', 'not by writing the row');
select is(pg_temp.ask(1, 'select count(*)::text from lore_private.ambassadors'), 'ERROR 42501', 'nor read the list');
select is(pg_temp.ask(null, 'select result from public.give_ambassador_seal(''test_amb_1'')', 'anon'), 'ERROR 42501', 'nor signed out');
select is(pg_temp.ask(1, 'select public.ambassador_welcomed()::text'), '', 'saying the welcome was seen is allowed');
select is(pg_temp.sees(1, 1), 'false/false', 'and gives nobody the seal');
select is((select count(*)::int from lore_private.ambassadors), 0, 'nor makes a row');
-- Even if a grant were ever added by mistake, a signed-in person is refused inside.
grant execute on function public.give_ambassador_seal(text[]) to authenticated;
select is(pg_temp.ask(1, 'select result from public.give_ambassador_seal(''test_amb_1'')'), 'ERROR 42501', 'refused inside too');
revoke execute on function public.give_ambassador_seal(text[]) from authenticated;

-- Nothing about ambassadors is on the users table, so its column grants don't matter here.
select is((select count(*)::int from pg_attribute where attrelid = 'public.users'::regclass and attname like '%ambass%'),
          0, 'there is no such column on your own row');
select is(pg_temp.ask(1, format('update public.users set ambassador = true where id = %L returning username::text', pg_temp.u(1))),
          'ERROR 42703', 'so changing your row can''t set it');
select is(pg_temp.ask(1, 'select public.set_account_private(false)::text') || pg_temp.sees(1, 1), 'falsefalse/false',
          'nor can a function that writes your row');
-- Every function that writes the seal's own table.
select is((select string_agg(p.oid::regprocedure::text, ' ' order by p.oid::regprocedure::text) from pg_proc p
           join pg_namespace n on n.oid = p.pronamespace
           where n.nspname in ('public', 'lore_private')
             and p.prosrc ~* '(insert into|update|delete from)\s+(lore_private\.)?ambassadors\M'),
          'ambassador_welcomed() lore_private.set_ambassador_seal(text[],boolean)', 'only these two write it');

-- Giving it to a list ------------------------------------------------------------------------------
select is(pg_temp.ask(null, 'select string_agg(username || '': '' || result, '' | '') from public.give_ambassador_seal('
                            '''@Test_Amb_1'', '' test_amb_3 '', ''nobody_here'', ''TEST_AMB_1'', '''')', 'service_role'),
          'test_amb_1: Seal given. | test_amb_3: Seal given. | nobody_here: No account with that username. Nothing changed.',
          'the service role gives it: @, spaces and capitals don''t matter, each name once, in order');
select is((select count(*)::int from lore_private.ambassadors), 2, 'to those two');
select is((select string_agg(result, ' ') from public.give_ambassador_seal('test_amb_1')), 'Already has the seal.',
          'the SQL editor works as well, and twice changes nothing');
select is((select count(*)::int from public.give_ambassador_seal('')), 0, 'no name, nothing');
select is((select count(*)::int from public.give_ambassador_seal(null::text)), 0, 'nor a null one');

-- Reading it ---------------------------------------------------------------------------------------
select is(pg_temp.sees(1, 1), 'true/true', 'Sam sees the seal, and the welcome is due');
select is(pg_temp.sees(2, 1), 'true/-', 'Ava sees the seal, and nothing about the welcome');
select is(pg_temp.sees(1, 2), 'false/-', 'Ava has none');
select is(pg_temp.sees(4, 3), 'true/-', 'a private account''s shows with its name and photo, to people who don''t follow it');
select is(pg_temp.sees(5, 1), 'none', 'not to someone who blocked Sam');
select is(pg_temp.sees(1, 5), 'none', 'nor from the other side');
select is(pg_temp.sees(null, 1), 'none', 'nobody signed in: nothing');
select is(pg_temp.ask(null, format('select ambassador::text from public.ambassador_status(%L)', pg_temp.u(1)), 'anon'),
          'ERROR 42501', 'anon can''t ask');

-- The welcome, once --------------------------------------------------------------------------------
select is(pg_temp.ask(2, 'select public.ambassador_welcomed()::text'), '', 'Ava saying so');
select is(pg_temp.sees(1, 1), 'true/true', 'changes nothing for Sam');
select is(pg_temp.ask(null, 'select public.ambassador_welcomed()::text'), 'ERROR 42501', 'nobody signed in: refused');
select is(pg_temp.ask(null, 'select public.ambassador_welcomed()::text', 'anon'), 'ERROR 42501', 'nor anon');
select is(pg_temp.ask(1, 'select public.ambassador_welcomed()::text'), '', 'Sam saw it');
select is(pg_temp.sees(1, 1), 'true/false', 'and it isn''t due again');
update lore_private.ambassadors set welcomed_at = '2026-12-29 12:00+00' where user_id = pg_temp.u(1);
select is(pg_temp.ask(1, 'select public.ambassador_welcomed()::text'), '', 'saying so again');
select is((select welcomed_at from lore_private.ambassadors where user_id = pg_temp.u(1)), '2026-12-29 12:00+00'::timestamptz,
          'keeps the first time');

-- Taking it away -----------------------------------------------------------------------------------
select is(pg_temp.ask(null, 'select string_agg(username || '': '' || result, '' | '') from public.take_ambassador_seal('
                            '''test_amb_1'', ''@test_amb_2'', ''nobody_here'')', 'service_role'),
          'test_amb_1: Seal taken away. | test_amb_2: Didn''t have the seal. | nobody_here: No account with that username. Nothing changed.',
          'taken, with a line for each');
select is(pg_temp.sees(1, 1), 'false/false', 'Sam''s is gone');
select is(pg_temp.sees(2, 1), 'false/-', 'for everyone');
select is(pg_temp.sees(4, 3), 'true/-', 'Jo keeps theirs');
select is(pg_temp.ask(1, 'select public.ambassador_welcomed()::text') || pg_temp.sees(1, 1), 'false/false',
          'and Sam can''t bring it back');
select is((select result from public.give_ambassador_seal('test_amb_1')), 'Seal given.', 'given again');
select is(pg_temp.sees(1, 1), 'true/false', 'the seal is back, the welcome isn''t: once per account');
select is((select string_agg(result, ' ') from public.take_ambassador_seal('test_amb_3')), 'Seal taken away.', 'Jo''s, before Jo opened Lore');
select is(pg_temp.sees(3, 3), 'false/false', 'no welcome');
select is((select result from public.give_ambassador_seal('test_amb_3')) || pg_temp.sees(3, 3), 'Seal given.true/true',
          'and back, with the welcome still to come');

-- Nothing left behind --------------------------------------------------------------------------------
delete from public.users where id = pg_temp.u(3);
select is((select count(*)::int from lore_private.ambassadors where user_id = pg_temp.u(3)), 0, 'the row goes with the account');
select is((select relrowsecurity from pg_class where oid = 'lore_private.ambassadors'::regclass), true, 'row level security is on');

select * from finish();
rollback;
