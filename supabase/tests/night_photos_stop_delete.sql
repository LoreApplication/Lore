-- supabase/tests/night_photos_stop_delete.sql
--
-- pgTAP tests for supabase/migrations/20261212170000_night_photos_stop_delete.sql
-- (BB-36): removing a stop removes its photo rows, and the night's owner (and
-- only the owner) can delete photo rows.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after
-- every file in supabase/migrations is applied there:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/night_photos_stop_delete.sql
--     or  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/night_photos_stop_delete.sql
-- It is one transaction: it inserts throwaway users, a night, stops and photo
-- rows, and the final ROLLBACK undoes all of it.
--
-- Deletes made as authenticated or anon run inside DO blocks, so a refusal is
-- caught and recorded instead of aborting the transaction. The checks then run
-- as postgres (which reads the tables without RLS), right after each step.
--
-- What it covers
--   1. Schema: stop_id is ON DELETE CASCADE; night_id still cascades; the
--      owner-only DELETE policy exists; authenticated has DELETE, anon has no
--      DELETE and nobody got UPDATE.
--   2. Another signed-in user can't delete the owner's photo rows (0 rows),
--      and can't delete the owner's stop either.
--   3. anon can't delete photo rows at all (permission denied).
--   4. The owner removes a stop (as Edit Night does): that stop's photo rows
--      are gone; the other stop's photos and the whole-night photo stay, and
--      nothing is left behind with stop_id null.
--   5. The owner can delete a whole-night photo row directly.
--   6. A signed-in session with no user id deletes nothing.
--
-- People (fixed uuids so the script is repeatable).
--   owner     00000000-0000-4000-a000-000000000b36
--   stranger  00000000-0000-4000-a000-000000000b37
-- Night  00000000-0000-4000-b000-000000000b36 (owner's)
-- Stops  ...-c000-000000000b36 (removed in 4), ...-c000-000000000b37 (kept)
-- Photos ...-d000-...b361/b362 on the removed stop, b363 on the kept stop,
--        b364 whole-night (stop_id null)

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';

select plan(24);

-- users_require_invite refuses a public.users row without an invites row for
-- it, so the invites go in first (as in supabase/seed/perf_seed.sql).
insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-000000000b36', 'bb36-owner@test.local'),
  ('00000000-0000-4000-a000-000000000b37', 'bb36-stranger@test.local');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'BB36-TEST'
from auth.users u
where u.email like 'bb36-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-000000000b36', 'test_bb36_owner', 'Owner'),
  ('00000000-0000-4000-a000-000000000b37', 'test_bb36_stranger', 'Stranger')
  on conflict (id) do nothing;   -- in case a trigger on auth.users already made them

insert into public.nights (id, user_id, title, person, date, bucket, rank_index) values
  ('00000000-0000-4000-b000-000000000b36', '00000000-0000-4000-a000-000000000b36',
   'BB-36 test night', '', '2026-12-01', 'loved', 0);

insert into public.stops (id, night_id, name, category, sort_order, bucket, category_rank) values
  ('00000000-0000-4000-c000-000000000b36', '00000000-0000-4000-b000-000000000b36',
   'BB-36 removed stop', 'Dinner', 0, 'loved', 0),
  ('00000000-0000-4000-c000-000000000b37', '00000000-0000-4000-b000-000000000b36',
   'BB-36 kept stop', 'Bar', 1, 'fine', 0);

insert into public.night_photos (id, night_id, user_id, stop_id, url) values
  ('00000000-0000-4000-d000-00000000b361', '00000000-0000-4000-b000-000000000b36',
   '00000000-0000-4000-a000-000000000b36', '00000000-0000-4000-c000-000000000b36',
   'https://example.test/storage/v1/object/public/night-photos/00000000-0000-4000-a000-000000000b36/00000000-0000-4000-b000-000000000b36/00000000-0000-4000-c000-000000000b36/p1.jpg'),
  ('00000000-0000-4000-d000-00000000b362', '00000000-0000-4000-b000-000000000b36',
   '00000000-0000-4000-a000-000000000b36', '00000000-0000-4000-c000-000000000b36',
   'https://example.test/storage/v1/object/public/night-photos/00000000-0000-4000-a000-000000000b36/00000000-0000-4000-b000-000000000b36/00000000-0000-4000-c000-000000000b36/p2.jpg'),
  ('00000000-0000-4000-d000-00000000b363', '00000000-0000-4000-b000-000000000b36',
   '00000000-0000-4000-a000-000000000b36', '00000000-0000-4000-c000-000000000b37',
   'https://example.test/storage/v1/object/public/night-photos/00000000-0000-4000-a000-000000000b36/00000000-0000-4000-b000-000000000b36/00000000-0000-4000-c000-000000000b37/p3.jpg'),
  ('00000000-0000-4000-d000-00000000b364', '00000000-0000-4000-b000-000000000b36',
   '00000000-0000-4000-a000-000000000b36', null,
   'https://example.test/storage/v1/object/public/night-photos/00000000-0000-4000-a000-000000000b36/00000000-0000-4000-b000-000000000b36/p4.jpg');

-- What each delete did. Written as postgres after switching back from the caller's role.
create temp table outcome (step text primary key, refused boolean, state text, n int) on commit drop;


-- 1. Schema --------------------------------------------------------------------------------
select ok(exists (select 1 from pg_constraint c
                  where c.conrelid = 'public.night_photos'::regclass and c.contype = 'f'
                    and c.confrelid = 'public.stops'::regclass and c.confdeltype = 'c'),
          '1: night_photos.stop_id references stops ON DELETE CASCADE');
select is((select count(*)::int from pg_constraint c
           where c.conrelid = 'public.night_photos'::regclass and c.contype = 'f'
             and c.confrelid = 'public.stops'::regclass), 1,
          '1: exactly one foreign key from night_photos to stops');
select ok(exists (select 1 from pg_constraint c
                  where c.conrelid = 'public.night_photos'::regclass and c.contype = 'f'
                    and c.confrelid = 'public.nights'::regclass and c.confdeltype = 'c'),
          '1: night_photos.night_id still cascades from nights');
select ok(exists (select 1 from pg_policies p
                  where p.schemaname = 'public' and p.tablename = 'night_photos'
                    and p.policyname = 'night_photos_delete_own_night'
                    and p.cmd = 'DELETE' and p.roles = array['authenticated']::name[]),
          '1: night_photos_delete_own_night is a DELETE policy for authenticated');
select ok(has_table_privilege('authenticated', 'public.night_photos', 'DELETE'),
          '1: authenticated can delete from night_photos');
select ok(not has_table_privilege('anon', 'public.night_photos', 'DELETE'),
          '1: anon can''t delete from night_photos');
select ok(not has_table_privilege('authenticated', 'public.night_photos', 'UPDATE'),
          '1: authenticated still can''t update night_photos');
select ok(pg_has_role(current_user, 'authenticated', 'MEMBER')
          and pg_has_role(current_user, 'anon', 'MEMBER'),
          'setup: the runner can switch to authenticated and anon (run as postgres)');


-- 2. Another signed-in user deletes nothing ------------------------------------------------
do $$
declare
  v_me text := current_user;
  v_n  int;
  v_m  int;
begin
  perform set_config('request.jwt.claims',
                     json_build_object('sub', '00000000-0000-4000-a000-000000000b37',
                                       'role', 'authenticated')::text, true);
  set local role authenticated;
  -- Before the migration authenticated has no DELETE at all: refused, which also deletes 0 rows.
  begin
    delete from public.night_photos where night_id = '00000000-0000-4000-b000-000000000b36';
    get diagnostics v_n = row_count;
  exception when insufficient_privilege then
    v_n := 0;
  end;
  delete from public.stops where id = '00000000-0000-4000-c000-000000000b36';
  get diagnostics v_m = row_count;
  execute format('set local role %I', v_me);
  insert into outcome values ('stranger photos', false, null, v_n), ('stranger stop', false, null, v_m);
end $$;

select is((select n from outcome where step = 'stranger photos'), 0,
          '2: another user''s delete on the owner''s photo rows deletes 0 rows');
select is((select n from outcome where step = 'stranger stop'), 0,
          '2: another user can''t delete the owner''s stop');
select is((select count(*)::int from public.night_photos
           where night_id = '00000000-0000-4000-b000-000000000b36'), 4,
          '2: all four photo rows are still there');


-- 3. anon is refused ------------------------------------------------------------------------
do $$
declare
  v_me      text := current_user;
  v_refused boolean := false;
  v_state   text;
begin
  begin
    perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
    set local role anon;
    delete from public.night_photos where night_id = '00000000-0000-4000-b000-000000000b36';
  exception when insufficient_privilege then
    v_refused := true;
    v_state := sqlstate;
  end;
  execute format('set local role %I', v_me);
  insert into outcome values ('anon', v_refused, v_state, null);
end $$;

select ok((select refused from outcome where step = 'anon'),
          '3: anon''s delete is refused (42501)');
select is((select count(*)::int from public.night_photos
           where night_id = '00000000-0000-4000-b000-000000000b36'), 4,
          '3: all four photo rows are still there');


-- 4. The owner removes a stop, as Edit Night does ------------------------------------------
do $$
declare
  v_me text := current_user;
  v_n  int;
begin
  perform set_config('request.jwt.claims',
                     json_build_object('sub', '00000000-0000-4000-a000-000000000b36',
                                       'role', 'authenticated')::text, true);
  set local role authenticated;
  -- The same request SupabaseAPI.saveEditedStops sends: DELETE /rest/v1/stops?night_id=eq.&id=in.()
  delete from public.stops
  where night_id = '00000000-0000-4000-b000-000000000b36'
    and id in ('00000000-0000-4000-c000-000000000b36');
  get diagnostics v_n = row_count;
  execute format('set local role %I', v_me);
  insert into outcome values ('owner stop', false, null, v_n);
end $$;

select is((select n from outcome where step = 'owner stop'), 1,
          '4: the owner deletes the stop');
select is((select count(*)::int from public.night_photos
           where id in ('00000000-0000-4000-d000-00000000b361', '00000000-0000-4000-d000-00000000b362')), 0,
          '4: the removed stop''s two photo rows are gone (the regression: they stayed with stop_id null)');
select is((select count(*)::int from public.night_photos
           where night_id = '00000000-0000-4000-b000-000000000b36' and stop_id is null
             and id <> '00000000-0000-4000-d000-00000000b364'), 0,
          '4: no photo of the removed stop is left behind as a whole-night photo');
select ok(exists (select 1 from public.night_photos
                  where id = '00000000-0000-4000-d000-00000000b363'
                    and stop_id = '00000000-0000-4000-c000-000000000b37'),
          '4: the kept stop''s photo is still there, still on its stop');
select ok(exists (select 1 from public.night_photos
                  where id = '00000000-0000-4000-d000-00000000b364' and stop_id is null),
          '4: the whole-night photo is still there');
select ok(exists (select 1 from public.stops where id = '00000000-0000-4000-c000-000000000b37'),
          '4: the kept stop is still there');


-- 5. The owner deletes a whole-night photo row directly -------------------------------------
do $$
declare
  v_me text := current_user;
  v_n  int;
begin
  perform set_config('request.jwt.claims',
                     json_build_object('sub', '00000000-0000-4000-a000-000000000b36',
                                       'role', 'authenticated')::text, true);
  set local role authenticated;
  -- A refusal (before the migration) is recorded as no count, so the check below fails.
  begin
    delete from public.night_photos where id = '00000000-0000-4000-d000-00000000b364';
    get diagnostics v_n = row_count;
  exception when insufficient_privilege then
    v_n := null;
  end;
  execute format('set local role %I', v_me);
  insert into outcome values ('owner photo', v_n is null, null, v_n);
end $$;

select is((select n from outcome where step = 'owner photo'), 1,
          '5: the owner deletes a whole-night photo row');
select ok(not exists (select 1 from public.night_photos where id = '00000000-0000-4000-d000-00000000b364'),
          '5: that row is gone');


-- 6. A session with no user id deletes nothing ---------------------------------------------
do $$
declare
  v_me text := current_user;
  v_n  int;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    delete from public.night_photos where night_id = '00000000-0000-4000-b000-000000000b36';
    get diagnostics v_n = row_count;
  exception when insufficient_privilege then
    v_n := 0;
  end;
  execute format('set local role %I', v_me);
  insert into outcome values ('no uid', false, null, v_n);
end $$;

select is((select n from outcome where step = 'no uid'), 0,
          '6: a signed-in session with no user id deletes 0 rows');
select ok(exists (select 1 from public.night_photos where id = '00000000-0000-4000-d000-00000000b363'),
          '6: the kept stop''s photo is still there');
select is((select count(*)::int from public.night_photos
           where night_id = '00000000-0000-4000-b000-000000000b36'), 1,
          '6: one photo row is left on the night: the kept stop''s');

select * from finish();

rollback;
