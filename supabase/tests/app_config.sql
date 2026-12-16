-- supabase/tests/app_config.sql
--
-- pgTAP tests for supabase/migrations/20261216170000_app_config.sql: anyone can read
-- min_ios_version, nobody but postgres can change it, and the seeded value never blocks.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/app_config.sql
-- One transaction; the final ROLLBACK undoes everything.

begin;
select plan(9);

select has_table('public', 'app_config', 'app_config exists');
select is((select relrowsecurity from pg_class where oid = 'public.app_config'::regclass), true,
          'row level security is on');
select is((select value from public.app_config where key = 'min_ios_version'), '0',
          'min_ios_version is seeded as 0, which never blocks');

set local role anon;
select is((select value from public.app_config where key = 'min_ios_version'), '0',
          'signed out (anon) can read min_ios_version');
select throws_ok($$insert into public.app_config (key, value) values ('x', 'y')$$, '42501', null,
                 'anon cannot add a row');
select throws_ok($$update public.app_config set value = '9' where key = 'min_ios_version'$$, '42501', null,
                 'anon cannot change min_ios_version');
reset role;

set local role authenticated;
select is((select count(*)::int from public.app_config where key = 'min_ios_version'), 1,
          'signed in (authenticated) can read min_ios_version');
select throws_ok($$update public.app_config set value = '9' where key = 'min_ios_version'$$, '42501', null,
                 'authenticated cannot change min_ios_version');
select throws_ok($$delete from public.app_config$$, '42501', null,
                 'authenticated cannot delete rows');
reset role;

select * from finish();
rollback;
