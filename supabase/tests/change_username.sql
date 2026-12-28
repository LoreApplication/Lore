-- supabase/tests/change_username.sql
--
-- pgTAP tests for supabase/migrations/20261229110000_change_username.sql. Never live: a local stack or
-- a branch DB, as postgres (`supabase test db`). One transaction, undone by the final ROLLBACK.
--
-- People: pg_temp.u(n) = 00000000-0000-4000-a000-000000e1XXXX.
--   1 A   the one who changes     2 B   someone else     3 C   blocked A
--   4 D   a login with no profile yet     5 E   an old name in capitals

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(50);

create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000e1' || lpad(n::text, 4, '0'))::uuid;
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
    if p_sql like 'insert %' then execute p_sql; else execute p_sql into v; end if;
  exception when others then
    v := 'ERROR ' || sqlstate;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;

create function pg_temp.change(p_caller integer, p_name text, p_role text default 'authenticated')
returns text language sql as $$
  select pg_temp.ask(p_caller, format('select public.change_username(%L)', p_name), p_role);
$$;
create function pg_temp.free(p_caller integer, p_name text) returns text language sql as $$
  select pg_temp.ask(p_caller, format('select public.username_is_available(%L)', p_name),
                     case when p_caller is null then 'anon' else 'authenticated' end);
$$;
create function pg_temp.old(p_caller integer, p_name text) returns text language sql as $$
  select pg_temp.ask(p_caller, format('select username from public.profile_for_old_username(%L)', p_name));
$$;
create function pg_temp.mine(p_caller integer, p_key text) returns text language sql as $$
  select pg_temp.ask(p_caller, format('select public.my_username() ->> %L', p_key));
$$;
create function pg_temp.stored(n integer) returns text language sql as $$
  select username from public.users where id = pg_temp.u(n);
$$;

insert into auth.users (id, email)
select pg_temp.u(n), 'chu-' || n || '@test.local' from generate_series(1, 5) n;
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, u.id, 'CHU-TEST' from auth.users u where u.email like 'chu-%@test.local';
insert into public.users (id, username, display_name) values
  (pg_temp.u(1), 'chu_a', 'Sam'), (pg_temp.u(2), 'chu_b', 'Ava'), (pg_temp.u(3), 'chu_c', 'Jo'), (pg_temp.u(5), 'CHU_E', null);
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(3), pg_temp.u(1));
insert into public.follows (follower_id, following_id) values (pg_temp.u(2), pg_temp.u(1));
insert into public.nights (id, user_id, title, person, date)
select gen_random_uuid(), pg_temp.u(p), t, '', '2026-12-11' from (values
  (1, 'Chu_a''s Friday night'), (1, 'Chu_a''s birthday'), (1, 'With Chu_a''s Friday night'), (1, 'chu_a''s night night'),
  (2, 'Chu_a''s Friday night')) v(p, t);
create temp table before as select invite_code from public.users where id = pg_temp.u(1);

-- Who may ask.
select is(pg_temp.change(null, 'chu_new', 'anon'), 'ERROR 42501', 'anon can''t change anything');
select is(pg_temp.change(null, 'chu_new'), 'ERROR 42501', 'nobody signed in: refused');
select is(pg_temp.change(4, 'chu_new'), 'ERROR 42501', 'a login with no profile: refused');
select is(pg_temp.ask(null, 'select public.my_username()::text', 'anon'), 'ERROR 42501', 'anon can''t read');
select is(pg_temp.ask(null, 'select username from public.profile_for_old_username(''chu_a'')', 'anon'), 'ERROR 42501', 'nor look one up');
select is(pg_temp.ask(1, format('update public.users set username = ''chu_x'' where id = %L returning username', pg_temp.u(1))),
          'ERROR 42501', 'the column itself is still closed to the app');
select is(pg_temp.ask(1, 'select count(*) from lore_private.old_usernames'), 'ERROR 42501', 'and so are the old names');

-- Sign-up's rules.
select is(pg_temp.change(1, 'ab') || pg_temp.change(1, repeat('a', 21)) || pg_temp.change(1, 'a b c')
          || pg_temp.change(1, 'sam!') || pg_temp.change(1, U&'l\043Ere') || pg_temp.change(1, ''),
          'invalidinvalidinvalidinvalidinvalidinvalid', 'too short, too long, or not letters, numbers, _ and .');
select is(pg_temp.change(1, null), 'invalid', 'nothing at all');
select is(pg_temp.change(1, 'chu_b'), 'taken', 'B''s');
select is(pg_temp.change(1, 'chu_e'), 'taken', 'E''s, whatever the capitals');
select is(pg_temp.change(1, 'chu_c'), 'taken', 'the same answer for someone who blocked A');
select is(pg_temp.change(1, 'chu_a'), 'saved', 'the one A has');
select is(pg_temp.stored(1), 'chu_a', 'nothing has changed');
select is(pg_temp.mine(1, 'username') || pg_temp.mine(1, 'changes_left'), 'chu_a2', 'and none of it counted');
select is(pg_temp.mine(1, 'next_change_at'), null, 'no date while there are some left');

-- The change.
select is(pg_temp.change(1, '  Chu_Sam '), 'saved', 'A changes it');
select is(pg_temp.stored(1), 'chu_sam', 'kept in small letters, without the spaces');
select is(pg_temp.mine(1, 'username') || pg_temp.mine(1, 'changes_left'), 'chu_sam1', 'one left');
select is(pg_temp.stored(2), 'chu_b', 'nobody else''s changed');
select is((select count(*)::int from public.follows where following_id = pg_temp.u(1)), 1, 'followers stay');
select is((select invite_code from public.users where id = pg_temp.u(1)), (select invite_code from before), 'so does the invite code');

select set_eq($$select title from public.nights where user_id = pg_temp.u(1)$$,
              array['Chu_sam''s Friday night', 'Chu_a''s birthday', 'With Chu_a''s Friday night', 'Chu_sam''s night night'],
              'titles Lore wrote follow, typed ones stay');
select is((select title from public.nights where user_id = pg_temp.u(2)), 'Chu_a''s Friday night', 'B''s nights are B''s');

-- Old links.
select is(pg_temp.old(2, 'chu_a'), 'chu_sam', 'B opens A''s old link and gets A');
select is(pg_temp.old(2, 'CHU_A'), 'chu_sam', 'capitals or not');
select is(pg_temp.old(3, 'chu_a'), null, 'not across a block');
select is(pg_temp.old(2, 'chu_b'), null, 'a name somebody has is no old name');
select is(pg_temp.old(2, 'chu_nobody'), null, 'nor one nobody had');
select is(pg_temp.old(null, 'chu_a'), null, 'nothing with no session');

-- Nobody else can have it.
select is(pg_temp.free(null, 'chu_a'), 'false', 'sign-up hears it''s taken');
select is(pg_temp.free(2, 'chu_a'), 'false', 'so does B');
select is(pg_temp.free(1, 'chu_a'), 'true', 'A can go back to it');
select is(pg_temp.change(2, 'chu_a'), 'taken', 'B can''t change to it');
select is(pg_temp.ask(4, format('insert into public.users (id, username) values (%L, ''Chu_A'')', pg_temp.u(4))),
          'ERROR 23505', 'nor can a sign-up that didn''t ask');
select is(pg_temp.ask(4, format('insert into public.users (id, username) values (%L, ''chu_d'')', pg_temp.u(4))),
          null, 'a sign-up with another name goes on');
select is(pg_temp.free(null, 'chu_free') || pg_temp.free(null, 'a b'), 'truefalse', 'the rest of username_is_available is as it was');

-- The limit.
select is(pg_temp.change(1, 'chu_a'), 'saved', 'A goes back: the second change');
select is(pg_temp.old(2, 'chu_sam'), 'chu_a', 'links made in between work too');
select is(pg_temp.old(2, 'chu_a'), null, 'chu_a is A''s name again, not an old one');
select is(pg_temp.change(1, 'chu_third') || pg_temp.change(1, 'chu_b'), 'limitlimit', 'then no more, and nothing said about whether it''s taken');
select is(pg_temp.mine(1, 'changes_left'), '0', 'none left');
select is((pg_temp.mine(1, 'next_change_at'))::timestamptz, now() + interval '30 days', 'and when there will be');
update lore_private.old_usernames set changed_at = changed_at - interval '31 days' where user_id = pg_temp.u(1) and username = 'chu_a';
select is(pg_temp.mine(1, 'changes_left') || pg_temp.change(1, 'chu_third'), '1saved', '30 days after the first, one more');
select is(pg_temp.old(2, 'chu_a'), 'chu_third', 'old names don''t run out');

update lore_private.old_usernames set changed_at = changed_at - interval '31 days' where user_id = pg_temp.u(1);
select is(pg_temp.change(1, 'chu_jess'), 'saved', 'a name that ends in s');
select is((select count(*)::int from public.nights where user_id = pg_temp.u(1) and title = 'Chu_jess'' Friday night'), 1, 'as the app writes it');
select pg_temp.change(1, 'chu_a');
select is((select count(*)::int from public.nights where user_id = pg_temp.u(1) and title = 'Chu_a''s Friday night'), 1, 'and back');

-- With the account.
delete from public.users where id = pg_temp.u(1);
select is((select count(*)::int from lore_private.old_usernames where user_id = pg_temp.u(1)), 0, 'the old names go when the account does');
select is(pg_temp.free(null, 'chu_a'), 'true', 'and are free again');

select * from finish();
rollback;
