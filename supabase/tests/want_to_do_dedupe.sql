-- supabase/tests/want_to_do_dedupe.sql
--
-- pgTAP tests for the want_to_do unique indexes as defined by
-- supabase/migrations/20261211210000_want_to_do_dedupe.sql (BB-31): open place
-- rows are unique by normalized name, open night rows are unique by
-- source_night_id, and a place and a night never block each other.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after
-- every file in supabase/migrations is applied there:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/want_to_do_dedupe.sql
--     or  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/want_to_do_dedupe.sql
-- It is one transaction: it inserts throwaway users and want_to_do rows, and the
-- final ROLLBACK undoes all of it. Inserts run as postgres: unique indexes apply
-- to every role, so RLS is not what is being tested here.
--
-- People (fixed uuids so the script is repeatable).
--   a  saves nights and places
--   b  saves one of the same nights as a
--
-- Nights (source_night_id is text, as in the table)
--   n1  a friend's night titled "Date night"
--   n2  another friend's night, also titled "Date night"

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(22);

-- users_require_invite refuses a public.users row without an invites row for
-- it, so the invites go in first (as in supabase/seed/perf_seed.sql).
insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-000000000c31', 'wtd-a@test.local'),
  ('00000000-0000-4000-a000-000000000c32', 'wtd-b@test.local');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'WTD-TEST'
from auth.users u
where u.email like 'wtd-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-000000000c31', 'test_wtd_a', 'A'),
  ('00000000-0000-4000-a000-000000000c32', 'test_wtd_b', 'B')
  on conflict (id) do nothing;   -- in case a trigger on auth.users already made them


-- 0. The indexes ----------------------------------------------------------------------
select ok(to_regclass('public.want_to_do_open_name_key') is not null,
          '0: want_to_do_open_name_key exists');
select ok(to_regclass('public.want_to_do_open_source_night_key') is not null,
          '0: want_to_do_open_source_night_key exists');
select ok((select indisunique from pg_index where indexrelid = 'public.want_to_do_open_name_key'::regclass),
          '0: want_to_do_open_name_key is unique');
select ok((select indisunique from pg_index where indexrelid = 'public.want_to_do_open_source_night_key'::regclass),
          '0: want_to_do_open_source_night_key is unique');
select matches((select lower(pg_get_expr(indpred, indrelid)) from pg_index
                where indexrelid = 'public.want_to_do_open_name_key'::regclass),
               'done_at is null.*source_night_id is null',
               '0: the name index covers open place rows only');
select matches((select lower(pg_get_expr(indpred, indrelid)) from pg_index
                where indexrelid = 'public.want_to_do_open_source_night_key'::regclass),
               'done_at is null.*source_night_id is not null',
               '0: the night index covers open night rows only');
select matches((select lower(pg_get_indexdef(indexrelid)) from pg_index
                where indexrelid = 'public.want_to_do_open_source_night_key'::regclass),
               '\(user_id, source_night_id\)',
               '0: the night index keys on (user_id, source_night_id)');


-- 1. Scenario 1: two different nights with the same title ------------------------------
select lives_ok($$insert into public.want_to_do (user_id, place_name, source_night_id)
                  values ('00000000-0000-4000-a000-000000000c31', 'Date night', 'n1')$$,
                '1: a saves night n1 "Date night"');
select lives_ok($$insert into public.want_to_do (user_id, place_name, source_night_id)
                  values ('00000000-0000-4000-a000-000000000c31', 'Date night', 'n2')$$,
                '1: a saves a different night n2 also titled "Date night"');
select is((select count(*)::int from public.want_to_do
           where user_id = '00000000-0000-4000-a000-000000000c31' and done_at is null
             and place_name = 'Date night'), 2,
          '1: both nights are open on a''s list');


-- 2. The same night twice is one row ------------------------------------------------------
select throws_ok($$insert into public.want_to_do (user_id, place_name, source_night_id)
                   values ('00000000-0000-4000-a000-000000000c31', 'Date night', 'n1')$$,
                 '23505', null,
                 '2: saving n1 again is refused');
select throws_ok($$insert into public.want_to_do (user_id, place_name, source_night_id)
                   values ('00000000-0000-4000-a000-000000000c31', 'Renamed night', 'n1')$$,
                 '23505', null,
                 '2: saving n1 again under a new title is still refused (matched by night, not title)');
select lives_ok($$insert into public.want_to_do (user_id, place_name, source_night_id)
                  values ('00000000-0000-4000-a000-000000000c32', 'Date night', 'n1')$$,
                '2: another user can save the same night');


-- 3. A place and a night with the same name don't block each other ------------------------
select lives_ok($$insert into public.want_to_do (user_id, place_name)
                  values ('00000000-0000-4000-a000-000000000c31', 'Date night')$$,
                '3: a saves a place named "Date night" next to the two nights');
select is((select count(*)::int from public.want_to_do
           where user_id = '00000000-0000-4000-a000-000000000c31' and done_at is null), 3,
          '3: a has three open rows: two nights and one place');


-- 4. Places are still unique by normalized name ------------------------------------------
select throws_ok($$insert into public.want_to_do (user_id, place_name)
                   values ('00000000-0000-4000-a000-000000000c31', '  DATE   night ')$$,
                 '23505', null,
                 '4: the same place name with other case and spacing is refused');
select lives_ok($$insert into public.want_to_do (user_id, place_name)
                  values ('00000000-0000-4000-a000-000000000c32', 'Date night')$$,
                '4: another user can save a place with the same name');


-- 5. Done rows are outside both indexes ----------------------------------------------------
update public.want_to_do set done_at = now()
where user_id = '00000000-0000-4000-a000-000000000c31' and source_night_id is null and place_name = 'Date night';
update public.want_to_do set done_at = now()
where user_id = '00000000-0000-4000-a000-000000000c31' and source_night_id = 'n1';

select lives_ok($$insert into public.want_to_do (user_id, place_name)
                  values ('00000000-0000-4000-a000-000000000c31', 'date night')$$,
                '5: a place that was done can be saved again');
select lives_ok($$insert into public.want_to_do (user_id, place_name, source_night_id)
                  values ('00000000-0000-4000-a000-000000000c31', 'Date night', 'n1')$$,
                '5: a night that was done can be saved again');
select throws_ok($$update public.want_to_do set done_at = null
                   where user_id = '00000000-0000-4000-a000-000000000c31' and source_night_id = 'n1'
                     and done_at is not null$$,
                 '23505', null,
                 '5: reopening a done night that is open again is refused');


-- 6. Nothing else about the table changed --------------------------------------------------
select is((select count(*)::int from pg_index
           where indrelid = 'public.want_to_do'::regclass and indisunique and not indisprimary), 2,
          '6: exactly two unique indexes besides the primary key');
select ok((select relrowsecurity from pg_class where oid = 'public.want_to_do'::regclass),
          '6: row level security is still on');

select * from finish();

rollback;
