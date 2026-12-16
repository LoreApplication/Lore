-- supabase/tests/release_device_token.sql
--
-- pgTAP tests for public.release_device_token as defined by
-- supabase/migrations/20261216230000_release_device_token.sql (#298-10): a phone removes its own
-- push-token row by the token alone, with no session.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/release_device_token.sql
-- One transaction: it inserts two throwaway users and their token rows, and the final ROLLBACK
-- undoes all of it.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(5);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-00000000d0a1', 'rdt-a@test.local'),
  ('00000000-0000-4000-a000-00000000d0b1', 'rdt-b@test.local');

-- users_require_invite refuses a public.users row without an invites row for it.
insert into public.invites (id, inviter_id, invitee_id, code_used) values
  ('00000000-0000-4000-e000-00000000d0a1', null, '00000000-0000-4000-a000-00000000d0a1', 'RDT-TEST'),
  ('00000000-0000-4000-e000-00000000d0b1', null, '00000000-0000-4000-a000-00000000d0b1', 'RDT-TEST');

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-00000000d0a1', 'test_rdt_a', 'Release token a'),
  ('00000000-0000-4000-a000-00000000d0b1', 'test_rdt_b', 'Release token b')
on conflict (id) do nothing;

insert into public.device_tokens (token, user_id, environment) values
  (repeat('ab', 32), '00000000-0000-4000-a000-00000000d0a1', 'sandbox'),
  (repeat('cd', 32), '00000000-0000-4000-a000-00000000d0b1', 'sandbox');

select has_function('public', 'release_device_token', array['text'], 'the function exists');

select ok(has_function_privilege('anon', 'public.release_device_token(text)', 'execute'),
          'anon can call it: nobody is signed in when it is needed');
select ok(has_function_privilege('authenticated', 'public.release_device_token(text)', 'execute'),
          'authenticated can call it');

-- As anon: no session at all. In a DO block so the TAP helpers run as postgres. Any error here
-- aborts the file, which fails the run. The malformed and too-short tokens must do nothing.
do $$
begin
  set local role anon;
  perform public.release_device_token('not hex!');
  perform public.release_device_token(null);
  perform public.release_device_token(repeat('ab', 2));
  perform public.release_device_token(repeat('ab', 32));
  reset role;
end
$$;

select is((select count(*)::int from public.device_tokens where token = repeat('ab', 32)), 0,
          'the row for that token is gone');
select is((select count(*)::int from public.device_tokens where token = repeat('cd', 32)), 1,
          'another device''s row is untouched');

select * from finish();

rollback;
