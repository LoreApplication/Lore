-- supabase/tests/people_web_density.sql
--
-- pgTAP tests for supabase/migrations/20261219120000_people_web_density.sql: the four People web
-- density rows are there with the values the app builds in (PeopleWebDensity.standard), signed-in
-- people can read them, and nobody but postgres can change them.
--
-- NOT APPLIED. Ben or Noah applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/people_web_density.sql
-- One transaction; the final ROLLBACK undoes everything.

begin;
select plan(8);

select is((select value from public.algo_params where key = 'people_web_max_faces'), 15::numeric,
          'people_web_max_faces is 15, as the app builds in');
select is((select value from public.algo_params where key = 'people_web_fade_start_nights'), 10::numeric,
          'people_web_fade_start_nights is 10');
select is((select value from public.algo_params where key = 'people_web_fade_end_nights'), 30::numeric,
          'people_web_fade_end_nights is 30');
select is((select value from public.algo_params where key = 'people_web_faded_opacity'), 0.4::numeric,
          'people_web_faded_opacity is 0.4');

set local role authenticated;
select is((select count(*)::int from public.algo_params where key like 'people\_web\_%'), 4,
          'signed in (authenticated) can read the four rows');
select throws_ok($$update public.algo_params set value = 99 where key = 'people_web_max_faces'$$, '42501', null,
                 'authenticated cannot change them');
reset role;

set local role anon;
select throws_ok($$select value from public.algo_params where key = 'people_web_max_faces'$$, '42501', null,
                 'signed out (anon) cannot read algo_params');
reset role;

-- Re-running the insert keeps a value already tuned.
update public.algo_params set value = 18 where key = 'people_web_max_faces';
insert into public.algo_params (key, value, later_value, note)
  values ('people_web_max_faces', 15, 15, 'again') on conflict (key) do nothing;
select is((select value from public.algo_params where key = 'people_web_max_faces'), 18::numeric,
          'a second run keeps a tuned value');

select * from finish();
rollback;
