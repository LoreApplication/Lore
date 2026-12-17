-- supabase/tests/release_device_token.sql
--
-- pgTAP tests for public.release_device_token as defined by
-- supabase/migrations/20261217001156_release_device_token.sql (#298-10): a phone removes its own
-- push-token row by the token alone, with no session. Applied live under version 20261217001156.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/release_device_token.sql
-- One transaction: it inserts three throwaway users and their token rows, and the final ROLLBACK
-- undoes all of it.
--
-- Checks 1-5 are the original ones. T-DB1 to T-DB6 were added for Ben's second review of #298.
-- They cover all five gaps review298b listed, under different numbers:
--   review T-DB1 (PUBLIC can't execute; SECURITY DEFINER; search_path) -> T-DB2, T-DB3 here
--   review T-DB2 (an unknown well-formed token is a quiet no-op)       -> T-DB5 here
--   review T-DB3 (an upper-case token deletes nothing)                 -> T-DB1 here
--   review T-DB4 (anon can't select or delete device_tokens directly)  -> T-DB6 here
--   review T-DB5 (an authenticated user can release another's token)   -> T-DB5 here
-- T-DB4 here (it returns void) is extra.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(18);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-00000000d0a1', 'rdt-a@test.local'),
  ('00000000-0000-4000-a000-00000000d0b1', 'rdt-b@test.local'),
  ('00000000-0000-4000-a000-00000000d0c1', 'rdt-c@test.local');

-- users_require_invite refuses a public.users row without an invites row for it.
insert into public.invites (id, inviter_id, invitee_id, code_used) values
  ('00000000-0000-4000-e000-00000000d0a1', null, '00000000-0000-4000-a000-00000000d0a1', 'RDT-TEST'),
  ('00000000-0000-4000-e000-00000000d0b1', null, '00000000-0000-4000-a000-00000000d0b1', 'RDT-TEST'),
  ('00000000-0000-4000-e000-00000000d0c1', null, '00000000-0000-4000-a000-00000000d0c1', 'RDT-TEST');

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-00000000d0a1', 'test_rdt_a', 'Release token a'),
  ('00000000-0000-4000-a000-00000000d0b1', 'test_rdt_b', 'Release token b'),
  ('00000000-0000-4000-a000-00000000d0c1', 'test_rdt_c', 'Release token c')
on conflict (id) do nothing;

insert into public.device_tokens (token, user_id, environment) values
  (repeat('ab', 32), '00000000-0000-4000-a000-00000000d0a1', 'sandbox'),
  (repeat('cd', 32), '00000000-0000-4000-a000-00000000d0b1', 'sandbox'),
  (repeat('ef', 32), '00000000-0000-4000-a000-00000000d0c1', 'production');

select has_function('public', 'release_device_token', array['text'], 'the function exists');

select ok(has_function_privilege('anon', 'public.release_device_token(text)', 'execute'),
          'anon can call it: nobody is signed in when it is needed');
select ok(has_function_privilege('authenticated', 'public.release_device_token(text)', 'execute'),
          'authenticated can call it');

-- T-DB1: input that isn't a stored token's exact shape deletes nothing. As anon, in a DO block so
-- the TAP helpers run as postgres; any error aborts the file, which fails the run. Each of these
-- is close to the stored repeat('ab', 32): null, not hex, a prefix, upper case, a trailing space,
-- a LIKE wildcard, and too long.
do $$
begin
  set local role anon;
  perform public.release_device_token('not hex!');
  perform public.release_device_token(null);
  perform public.release_device_token(repeat('ab', 2));
  perform public.release_device_token(upper(repeat('ab', 32)));
  perform public.release_device_token(repeat('ab', 32) || ' ');
  perform public.release_device_token(repeat('ab', 31) || '%');
  perform public.release_device_token(repeat('ab', 257));
  reset role;
end
$$;

select is((select count(*)::int from public.device_tokens
           where token in (repeat('ab', 32), repeat('cd', 32), repeat('ef', 32))), 3,
          'T-DB1: malformed, near-miss and oversized tokens delete nothing');

-- The real call, as anon.
do $$
begin
  set local role anon;
  perform public.release_device_token(repeat('ab', 32));
  reset role;
end
$$;

select is((select count(*)::int from public.device_tokens where token = repeat('ab', 32)), 0,
          'the row for that token is gone');
select is((select count(*)::int from public.device_tokens where token in (repeat('cd', 32), repeat('ef', 32))), 2,
          'other devices'' rows are untouched');

-- T-DB2: it runs as its owner (row level security only lets a row's owner delete it, and anon
-- owns nothing), with a pinned search_path so a caller's objects can't stand in for public ones.
select ok((select p.prosecdef from pg_proc p where p.oid = 'public.release_device_token(text)'::regprocedure),
          'T-DB2: release_device_token is SECURITY DEFINER');
select ok(exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                  where p.oid = 'public.release_device_token(text)'::regprocedure
                    and c.setting = 'search_path=pg_catalog, public'),
          'T-DB2: release_device_token pins search_path to pg_catalog, public');

-- T-DB3: only the roles granted can call it. A null ACL means the defaults, which include PUBLIC;
-- grantee 0 is PUBLIC.
select ok((select p.proacl is not null from pg_proc p where p.oid = 'public.release_device_token(text)'::regprocedure)
          and not exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
                          where p.oid = 'public.release_device_token(text)'::regprocedure
                            and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
          'T-DB3: PUBLIC can''t execute release_device_token');

-- T-DB4: it answers nothing, so a caller can't learn whether a token was stored.
select function_returns('public', 'release_device_token', array['text'], 'void',
                        'T-DB4: release_device_token returns void');

-- T-DB5: as authenticated (another account's session), a well-formed token that isn't stored is a
-- quiet no-op, and the token alone is what deletes a row, whoever's session sends it.
do $$
begin
  perform set_config('request.jwt.claims',
                     '{"sub":"00000000-0000-4000-a000-00000000d0c1","role":"authenticated"}', true);
  set local role authenticated;
  perform public.release_device_token(repeat('01', 32));
  reset role;
end
$$;

select is((select count(*)::int from public.device_tokens where token in (repeat('cd', 32), repeat('ef', 32))), 2,
          'T-DB5: an unknown well-formed token deletes nothing and raises nothing');

do $$
begin
  perform set_config('request.jwt.claims',
                     '{"sub":"00000000-0000-4000-a000-00000000d0c1","role":"authenticated"}', true);
  set local role authenticated;
  perform public.release_device_token(repeat('cd', 32));
  reset role;
end
$$;

select is((select array_agg(token order by token) from public.device_tokens
           where token in (repeat('cd', 32), repeat('ef', 32))), array[repeat('ef', 32)],
          'T-DB5: an authenticated caller deletes exactly that token''s row, and its own stays');

-- T-DB6 (review298b's T-DB4): the function is anon's only way in. anon has no privilege on the
-- table itself, so it can't read anyone's tokens or delete rows directly, and row level security
-- stays on behind that.
select ok(not has_table_privilege('anon', 'public.device_tokens', 'select'),
          'T-DB6: anon can''t select from device_tokens');
select ok(not has_table_privilege('anon', 'public.device_tokens', 'delete'),
          'T-DB6: anon can''t delete from device_tokens directly');
select ok(not has_table_privilege('anon', 'public.device_tokens', 'insert')
          and not has_table_privilege('anon', 'public.device_tokens', 'update')
          and not has_table_privilege('anon', 'public.device_tokens', 'truncate'),
          'T-DB6: anon can''t insert, update or truncate device_tokens');
select ok((select c.relrowsecurity from pg_class c where c.oid = 'public.device_tokens'::regclass),
          'T-DB6: row level security is on for device_tokens');

-- The same, tried for real as anon. Each try is caught, and what happened is noted in a
-- transaction-local setting that the checks below read as postgres.
do $$
begin
  set local role anon;
  begin
    perform 1 from public.device_tokens limit 1;
    perform set_config('rdt_test.anon_select', 'allowed', true);
  exception when insufficient_privilege then
    perform set_config('rdt_test.anon_select', 'refused', true);
  end;
  begin
    delete from public.device_tokens where token = repeat('ef', 32);
    perform set_config('rdt_test.anon_delete', 'allowed', true);
  exception when insufficient_privilege then
    perform set_config('rdt_test.anon_delete', 'refused', true);
  end;
  reset role;
end
$$;

select is(current_setting('rdt_test.anon_select', true), 'refused',
          'T-DB6: a select on device_tokens as anon is refused');
select is(current_setting('rdt_test.anon_delete', true), 'refused',
          'T-DB6: a direct delete on device_tokens as anon is refused');

select * from finish();

rollback;
