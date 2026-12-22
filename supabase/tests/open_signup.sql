-- supabase/tests/open_signup.sql
--
-- pgTAP tests for supabase/migrations/20261220050000_open_signup.sql: anyone can sign up with
-- no invite code, a code still credits the friend who brought you (an invites row and a follow),
-- a code that doesn't work no longer blocks sign-up, and the app_config switch puts the old
-- invite-only gate back.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/open_signup.sql
-- One transaction: it inserts throwaway users, and the final ROLLBACK undoes all of it.
--
-- Each sign-up below is the app's own path: as `authenticated` with the new login's id in the
-- JWT, redeem_invite(code) first (only when there is a code), then the profile insert with
-- just the columns the app may write.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(20);

-- f501 Ana, already on Lore, whose code people use.
-- f502 cold: no code.        f503 Sam: Ana's code.        f504 typo: a code that isn't one.
-- f505 late: no code, switch on.  f506 linked: Ana's code, switch on.  f507 norow: no code, no row.
-- f508 off: no code, switch set to 'off'.
insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-0000000f5001', 'os-ana@test.local'),
  ('00000000-0000-4000-a000-0000000f5002', 'os-cold@test.local'),
  ('00000000-0000-4000-a000-0000000f5003', 'os-sam@test.local'),
  ('00000000-0000-4000-a000-0000000f5004', 'os-typo@test.local'),
  ('00000000-0000-4000-a000-0000000f5005', 'os-late@test.local'),
  ('00000000-0000-4000-a000-0000000f5006', 'os-linked@test.local'),
  ('00000000-0000-4000-a000-0000000f5007', 'os-norow@test.local'),
  ('00000000-0000-4000-a000-0000000f5008', 'os-off@test.local');

-- 1-4: the switch is seeded open, the trigger is still there, nobody can call or change it.
select is((select value from public.app_config where key = 'signup_requires_invite'), 'false',
          'signup_requires_invite is seeded as false: sign-up is open');
select ok(exists (select 1 from pg_trigger t
                  where t.tgrelid = 'public.users'::regclass
                    and t.tgfoid = 'public.users_require_invite()'::regprocedure
                    and not t.tgisinternal),
          'the users_require_invite trigger is still on public.users (it still makes invite codes)');
select ok(not has_function_privilege('authenticated', 'public.users_require_invite()', 'execute')
          and not has_function_privilege('anon', 'public.users_require_invite()', 'execute'),
          'anon and authenticated cannot call users_require_invite() directly');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000f5002","role":"authenticated"}';
select throws_ok($$update public.app_config set value = 'true' where key = 'signup_requires_invite'$$,
                 '42501', null, 'a signed-in user cannot flip the switch');
reset role;

-- Ana's profile, made with no invite at all, and a known code for the others to use.
insert into public.users (id, username, display_name)
values ('00000000-0000-4000-a000-0000000f5001', 'test_os_ana', 'Ana');
update public.users set invite_code = 'BCDFGHJLMNPQRSTVWXZ2'
where id = '00000000-0000-4000-a000-0000000f5001';

-- 5-8: someone with no code signs up.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000f5002","role":"authenticated"}';
select lives_ok($$insert into public.users (id, username, invite_code)
                  values ('00000000-0000-4000-a000-0000000f5002', 'test_os_cold', 'CLIENTPICKED')$$,
                'someone with no invite code can make a profile');
reset role;

select is((select count(*)::int from public.invites
           where invitee_id = '00000000-0000-4000-a000-0000000f5002'), 0,
          'a cold sign-up has no invites row: nobody is credited');
select ok((select invite_code from public.users where id = '00000000-0000-4000-a000-0000000f5002')
            ~ '^[BCDFGHJLMNPQRSTVWXZ26789]{20}$',
          'a cold sign-up still gets its own server-made invite code, to bring friends');
select is((select count(*)::int from public.follows
           where follower_id = '00000000-0000-4000-a000-0000000f5002'), 0,
          'a cold sign-up follows nobody');

-- 9-12: someone with a friend's code is credited to that friend.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000f5003","role":"authenticated"}';
select is(public.redeem_invite(' bcdfghjlmnpqrstvwxz2 '), true, 'Sam redeems Ana''s code');
select lives_ok($$insert into public.users (id, username, invite_code)
                  values ('00000000-0000-4000-a000-0000000f5003', 'test_os_sam', 'CLIENTPICKED')$$,
                'Sam makes a profile');
reset role;

select results_eq(
  $$select inviter_id, code_used from public.invites
    where invitee_id = '00000000-0000-4000-a000-0000000f5003'$$,
  $$values ('00000000-0000-4000-a000-0000000f5001'::uuid, 'BCDFGHJLMNPQRSTVWXZ2'::text)$$,
  'Sam is credited to Ana, with the code he used');
select ok(exists (select 1 from public.follows
                  where follower_id = '00000000-0000-4000-a000-0000000f5003'
                    and following_id = '00000000-0000-4000-a000-0000000f5001'),
          'Sam follows Ana, as an invite always did');

-- 13-15: a code that isn't one is no longer a gate.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000f5004","role":"authenticated"}';
select is(public.redeem_invite('NOTACODE'), false, 'a made-up code is not redeemed');
select lives_ok($$insert into public.users (id, username, invite_code)
                  values ('00000000-0000-4000-a000-0000000f5004', 'test_os_typo', 'CLIENTPICKED')$$,
                'the profile is made anyway');
reset role;

select is((select count(*)::int from public.invites
           where invitee_id = '00000000-0000-4000-a000-0000000f5004'), 0,
          'and nobody is credited for it');

-- 16-18: the switch on puts invite-only back, and codes still work then.
update public.app_config set value = 'true' where key = 'signup_requires_invite';

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000f5005","role":"authenticated"}';
select throws_ok($$insert into public.users (id, username, invite_code)
                   values ('00000000-0000-4000-a000-0000000f5005', 'test_os_late', 'CLIENTPICKED')$$,
                 '42501', null, 'switch on: a profile with no invite is refused, as before');

set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000f5006","role":"authenticated"}';
select is(public.redeem_invite('BCDFGHJLMNPQRSTVWXZ2'), true, 'switch on: Ana''s code still redeems');
select lives_ok($$insert into public.users (id, username, invite_code)
                  values ('00000000-0000-4000-a000-0000000f5006', 'test_os_linked', 'CLIENTPICKED')$$,
                'switch on: a profile with a redeemed invite is made');
reset role;

-- 19: anything but 'false' (any case, any spaces) counts as on.
update public.app_config set value = 'off' where key = 'signup_requires_invite';
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000f5008","role":"authenticated"}';
select throws_ok($$insert into public.users (id, username, invite_code)
                   values ('00000000-0000-4000-a000-0000000f5008', 'test_os_off', 'CLIENTPICKED')$$,
                 '42501', null, 'switch set to anything but false (here off): invite-only');
reset role;

-- 20: no row at all fails closed (invite-only).
delete from public.app_config where key = 'signup_requires_invite';
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000f5007","role":"authenticated"}';
select throws_ok($$insert into public.users (id, username, invite_code)
                   values ('00000000-0000-4000-a000-0000000f5007', 'test_os_norow', 'CLIENTPICKED')$$,
                 '42501', null, 'no switch row: invite-only, so a deleted row never opens sign-up');
reset role;

select * from finish();
rollback;
