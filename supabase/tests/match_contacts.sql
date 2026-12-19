-- supabase/tests/match_contacts.sql
--
-- pgTAP tests for public.match_contacts as defined by
-- supabase/migrations/20261211180000_match_contacts_matched_phone.sql (BB-16):
-- the 20261209050000 rules plus a matched_phone column that is the caller's own
-- input number.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after
-- every file in supabase/migrations is applied there:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/match_contacts.sql
--     or  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/match_contacts.sql
-- It is one transaction: it inserts throwaway users, invites and blocks, and the
-- final ROLLBACK undoes all of it. Each check is a pgTAP ok/is line; finish()
-- reports any that failed.
--
-- People (fixed uuids so the script is repeatable). a is the caller.
--   a caller    phone +15550160001
--   b friend    phone +15550160002   a sends it exactly
--   c digits    phone 5550160003     stored without +1; a sends it exactly
--   d blocked   phone +15550160004   a blocks d; a sends it
--   e cutoff    phone +15550160005   e blocks a; a sends it
--   f format    phone +15550160006   a sends "(555) 016-0006" only (no exact match)
--   g unsent    phone +15550160007   a never sends it
--   h short     phone 016000         under 7 digits; a sends it
--   i late      phone +15550160009   a sends it only as number 301
--   j twin      phone +15550160002   same stored phone as b

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(27);

-- users_require_invite refuses a public.users row without an invites row for
-- it, so the invites go in first (as in supabase/seed/perf_seed.sql).
insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-000000000b1a', 'mc-caller@test.local'),
  ('00000000-0000-4000-a000-000000000b1b', 'mc-friend@test.local'),
  ('00000000-0000-4000-a000-000000000b1c', 'mc-digits@test.local'),
  ('00000000-0000-4000-a000-000000000b1d', 'mc-blocked@test.local'),
  ('00000000-0000-4000-a000-000000000b1e', 'mc-cutoff@test.local'),
  ('00000000-0000-4000-a000-000000000b1f', 'mc-format@test.local'),
  ('00000000-0000-4000-a000-000000000b20', 'mc-unsent@test.local'),
  ('00000000-0000-4000-a000-000000000b21', 'mc-short@test.local'),
  ('00000000-0000-4000-a000-000000000b22', 'mc-late@test.local'),
  ('00000000-0000-4000-a000-000000000b23', 'mc-twin@test.local');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'MATCH-TEST'
from auth.users u
where u.email like 'mc-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-000000000b1a', 'test_mc_caller', 'Caller'),
  ('00000000-0000-4000-a000-000000000b1b', 'test_mc_friend', 'Friend'),
  ('00000000-0000-4000-a000-000000000b1c', 'test_mc_digits', 'Digits'),
  ('00000000-0000-4000-a000-000000000b1d', 'test_mc_blocked', 'Blocked'),
  ('00000000-0000-4000-a000-000000000b1e', 'test_mc_cutoff', 'Cutoff'),
  ('00000000-0000-4000-a000-000000000b1f', 'test_mc_format', 'Format'),
  ('00000000-0000-4000-a000-000000000b20', 'test_mc_unsent', 'Unsent'),
  ('00000000-0000-4000-a000-000000000b21', 'test_mc_short', 'Short'),
  ('00000000-0000-4000-a000-000000000b22', 'test_mc_late', 'Late'),
  ('00000000-0000-4000-a000-000000000b23', 'test_mc_twin', 'Twin')
  on conflict (id) do nothing;   -- in case a trigger on auth.users already made them

update public.users u set phone = v.phone
from (values
  ('00000000-0000-4000-a000-000000000b1a'::uuid, '+15550160001'),
  ('00000000-0000-4000-a000-000000000b1b'::uuid, '+15550160002'),
  ('00000000-0000-4000-a000-000000000b1c'::uuid, '5550160003'),
  ('00000000-0000-4000-a000-000000000b1d'::uuid, '+15550160004'),
  ('00000000-0000-4000-a000-000000000b1e'::uuid, '+15550160005'),
  ('00000000-0000-4000-a000-000000000b1f'::uuid, '+15550160006'),
  ('00000000-0000-4000-a000-000000000b20'::uuid, '+15550160007'),
  ('00000000-0000-4000-a000-000000000b21'::uuid, '016000'),
  ('00000000-0000-4000-a000-000000000b22'::uuid, '+15550160009'),
  ('00000000-0000-4000-a000-000000000b23'::uuid, '+15550160002')
) as v(id, phone)
where u.id = v.id;

insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-000000000b1a', '00000000-0000-4000-a000-000000000b1d'),
  ('00000000-0000-4000-a000-000000000b1e', '00000000-0000-4000-a000-000000000b1a');

-- What a sends. b's number twice, nulls and junk included. "late" is 300
-- filler numbers then i's number as number 301.
create temp table sent (call text, phones text[]) on commit drop;
insert into sent values
  ('main', array['+15550160002', '+15550160002', '5550160003', '+15550160004', '+15550160005',
                 '(555) 016-0006', '016000', '+15550160001', null, 'call me']),
  ('late', array(select '+1555099' || lpad(g::text, 4, '0') from generate_series(1, 300) g)
           || array['+15550160009']),
  ('null', null);
grant select on sent to authenticated;

create temp table got (call text, id uuid, username text, display_name text, avatar_url text,
                       matched_phone text) on commit drop;
grant all on got to authenticated;

-- SET LOCAL (not set_config) so nothing but TAP lines is printed.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000b1a","role":"authenticated"}';
insert into got select 'main', f.* from public.match_contacts((select phones from sent where call = 'main')) f;
insert into got select 'late', f.* from public.match_contacts((select phones from sent where call = 'late')) f;
insert into got select 'null', f.* from public.match_contacts((select phones from sent where call = 'null')) f;
set local request.jwt.claims = '{"role":"authenticated"}';
insert into got select 'nobody', f.* from public.match_contacts((select phones from sent where call = 'main')) f;
reset role;
set local request.jwt.claims = '';

-- anon is refused outright. Run in a block so the error is caught, not fatal.
create temp table anon_check (refused boolean, msg text) on commit drop;
do $$
declare
  v_me  text := current_user;  -- switched back to this, not RESET ROLE
  v_ok  boolean := false;
  v_msg text;
begin
  begin
    perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
    set local role anon;
    perform * from public.match_contacts(array['+15550160002']) f;
  exception when insufficient_privilege then
    v_ok := true;
    v_msg := sqlerrm;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  insert into anon_check values (v_ok, v_msg);
end $$;


-- 0. Grants and settings (unchanged from 20261209050000) ---------------------------
select ok(to_regprocedure('public.match_contacts(text[])') is not null,
          '0: public.match_contacts(text[]) exists');
select ok(has_function_privilege('authenticated', 'public.match_contacts(text[])', 'EXECUTE'),
          '0: authenticated can execute match_contacts');
select ok(not has_function_privilege('anon', 'public.match_contacts(text[])', 'EXECUTE'),
          '0: anon can''t execute match_contacts');
-- A null ACL means the defaults, which include PUBLIC; grantee 0 is PUBLIC.
select ok((select p.proacl is not null from pg_proc p where p.oid = 'public.match_contacts(text[])'::regprocedure)
          and not exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
                          where p.oid = 'public.match_contacts(text[])'::regprocedure
                            and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
          '0: PUBLIC can''t execute match_contacts');
select is((select string_agg(a.grantee::regrole::text, ',' order by a.grantee::regrole::text)
           from pg_proc p, aclexplode(p.proacl) as a
           where p.oid = 'public.match_contacts(text[])'::regprocedure
             and a.privilege_type = 'EXECUTE'
             and a.grantee <> p.proowner),
          'authenticated,service_role',
          '0: only authenticated and service_role (besides the owner) can execute it, as on live');
select ok((select p.prosecdef from pg_proc p where p.oid = 'public.match_contacts(text[])'::regprocedure),
          '0: match_contacts is SECURITY DEFINER');
select is((select p.provolatile::text from pg_proc p where p.oid = 'public.match_contacts(text[])'::regprocedure),
          'v', '0: match_contacts is VOLATILE (it counts numbers checked per day, 20261217220100)');
select ok(exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                  where p.oid = 'public.match_contacts(text[])'::regprocedure
                    and c.setting = 'search_path=pg_catalog, public'),
          '0: match_contacts search_path is pg_catalog, public');
select is((select p.proargnames from pg_proc p where p.oid = 'public.match_contacts(text[])'::regprocedure),
          array['phones', 'id', 'username', 'display_name', 'avatar_url', 'matched_phone'],
          '0: one argument, and the columns are id, username, display_name, avatar_url, matched_phone');
select ok((select refused and msg like 'permission denied%' from anon_check),
          '0: anon gets permission denied');


-- 1. matched_phone is the caller's own input ---------------------------------------
select is((select matched_phone from got where call = 'main' and id = '00000000-0000-4000-a000-000000000b1b'),
          '+15550160002', '1: b''s matched_phone is the number a sent for b');
select is((select matched_phone from got where call = 'main' and id = '00000000-0000-4000-a000-000000000b1c'),
          '5550160003', '1: c''s matched_phone is the number a sent for c, as sent');
select is((select count(*)::int from got g join sent s on s.call = g.call
           where not (g.matched_phone = any (s.phones))), 0,
          '1: every matched_phone is one of the numbers in the caller''s own request');
select is((select count(*)::int from got where matched_phone is null), 0,
          '1: every row has a matched_phone');


-- 2. A phone the caller didn't send is never returned -----------------------------
select is((select count(*)::int from got g, public.users u
           where u.id in ('00000000-0000-4000-a000-000000000b20', '00000000-0000-4000-a000-000000000b1f')
             and row(g.*)::text like '%' || u.phone || '%'), 0,
          '2: g''s and f''s stored phones appear nowhere in any result');
select is((select count(*)::int from got where call = 'main' and id = '00000000-0000-4000-a000-000000000b1f'), 0,
          '2: a differently formatted number is not an exact match, so f is not returned');
select is((select count(*)::int from got where call = 'main' and id = '00000000-0000-4000-a000-000000000b20'), 0,
          '2: g, whose number a never sent, is not returned');


-- 3. The existing rules still hold --------------------------------------------------
select is((select string_agg(u.username, ',' order by u.username) from got g join public.users u on u.id = g.id
           where g.call = 'main'),
          'test_mc_digits,test_mc_friend,test_mc_twin',
          '3: a gets b, c and j (j shares b''s number), and nobody else');
select is((select count(*)::int from got where call = 'main' and id = '00000000-0000-4000-a000-000000000b1b'), 1,
          '3: a number sent twice still gives one row');
select is((select matched_phone from got where call = 'main' and id = '00000000-0000-4000-a000-000000000b23'),
          '+15550160002', '3: two accounts with the same number each carry the number a sent');
select is((select count(*)::int from got where id = '00000000-0000-4000-a000-000000000b1a'), 0,
          '3: the caller is never returned');
select is((select count(*)::int from got where id = '00000000-0000-4000-a000-000000000b1d'), 0,
          '3: someone the caller blocked is left out');
select is((select count(*)::int from got where id = '00000000-0000-4000-a000-000000000b1e'), 0,
          '3: someone who blocked the caller is left out');
select is((select count(*)::int from got where id = '00000000-0000-4000-a000-000000000b21'), 0,
          '3: a number with fewer than 7 digits is ignored');
select is((select count(*)::int from got where call = 'late'), 0,
          '3: only the first 300 numbers are read');
select is((select count(*)::int from got where call = 'null'), 0, '3: null phones gives no rows');
select is((select count(*)::int from got where call = 'nobody'), 0, '3: a session with no user id gets no rows');

select * from finish();

rollback;
