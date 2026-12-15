-- supabase/tests/night_cover_photo.sql
--
-- pgTAP tests for supabase/migrations/20261212220000_night_cover_photo.sql:
-- the night's owner (and only the owner) can set nights.cover_photo_id to one of
-- that night's photos, and deleting the photo sets it back to null.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after
-- every file in supabase/migrations is applied there:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/night_cover_photo.sql
--     or  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/night_cover_photo.sql
-- It is one transaction: it inserts throwaway users, nights, a stop and photo
-- rows, and the final ROLLBACK undoes all of it.
--
-- Writes made as authenticated run inside DO blocks, so a refusal is caught and
-- recorded instead of aborting the transaction. The checks then run as postgres.
--
-- What it covers
--   1. Schema: the column is a nullable uuid; no foreign key from nights to
--      night_photos (the feed's night_photos(...) embed stays unambiguous); the
--      two triggers exist.
--   2. The owner sets the cover to one of the night's photos (the app's PATCH).
--   3. The owner can't set it to a photo of another night (23503), nor to an id
--      that isn't a photo at all; the cover stays as it was.
--   4. Another signed-in user's PATCH changes no row.
--   5. The owner clears it (null) and sets it again.
--   6. Deleting the cover photo sets the cover back to null; deleting another
--      photo leaves it alone.
--   7. Removing a stop (its photos cascade) clears a cover that was on that stop.
--
-- People (fixed uuids so the script is repeatable).
--   owner     00000000-0000-4000-a000-0000000c0e01
--   stranger  00000000-0000-4000-a000-0000000c0e02
-- Nights  ...-b000-0000000c0e01 (owner's), ...-b000-0000000c0e02 (owner's other night)
-- Stop    ...-c000-0000000c0e01 on night 1
-- Photos  ...-d000-0000000c0e11/12 on night 1 (12 on the stop), ...-d000-0000000c0e21 on night 2

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';

select plan(17);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-0000000c0e01', 'cover-owner@test.local'),
  ('00000000-0000-4000-a000-0000000c0e02', 'cover-stranger@test.local');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'COVER-TEST'
from auth.users u
where u.email like 'cover-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-0000000c0e01', 'test_cover_owner', 'Owner'),
  ('00000000-0000-4000-a000-0000000c0e02', 'test_cover_stranger', 'Stranger')
  on conflict (id) do nothing;

insert into public.nights (id, user_id, title, person, date, bucket, rank_index) values
  ('00000000-0000-4000-b000-0000000c0e01', '00000000-0000-4000-a000-0000000c0e01', 'Cover night', '', '2026-12-06', 'loved', 0),
  ('00000000-0000-4000-b000-0000000c0e02', '00000000-0000-4000-a000-0000000c0e01', 'Other night', '', '2026-12-01', 'fine', 1);

insert into public.stops (id, night_id, name, category, sort_order, bucket, category_rank) values
  ('00000000-0000-4000-c000-0000000c0e01', '00000000-0000-4000-b000-0000000c0e01', 'Dante', 'Drinks', 0, 'loved', 0);

insert into public.night_photos (id, night_id, user_id, stop_id, url) values
  ('00000000-0000-4000-d000-0000000c0e11', '00000000-0000-4000-b000-0000000c0e01',
   '00000000-0000-4000-a000-0000000c0e01', null, 'https://example.test/cover/n1-a.jpg'),
  ('00000000-0000-4000-d000-0000000c0e12', '00000000-0000-4000-b000-0000000c0e01',
   '00000000-0000-4000-a000-0000000c0e01', '00000000-0000-4000-c000-0000000c0e01', 'https://example.test/cover/n1-b.jpg'),
  ('00000000-0000-4000-d000-0000000c0e21', '00000000-0000-4000-b000-0000000c0e02',
   '00000000-0000-4000-a000-0000000c0e01', null, 'https://example.test/cover/n2-a.jpg');

create temp table outcome (step text primary key, refused boolean, state text, n int) on commit drop;

-- Runs one statement as a signed-in user and records what happened.
create function pg_temp.as_user(p_step text, p_uid uuid, p_sql text) returns void
language plpgsql as $$
declare
  v_me    text := current_user;
  v_n     int := 0;
  v_ref   boolean := false;
  v_state text;
begin
  perform set_config('request.jwt.claims',
                     json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    execute p_sql;
    get diagnostics v_n = row_count;
  exception when others then
    v_ref := true;
    v_state := sqlstate;
  end;
  execute format('set local role %I', v_me);
  insert into outcome values (p_step, v_ref, v_state, v_n);
end $$;

create function pg_temp.cover() returns uuid language sql as $$
  select cover_photo_id from public.nights where id = '00000000-0000-4000-b000-0000000c0e01'
$$;


-- 1. Schema --------------------------------------------------------------------------------
select ok(exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'nights' and column_name = 'cover_photo_id'
                    and data_type = 'uuid' and is_nullable = 'YES'),
          '1: nights.cover_photo_id is a nullable uuid');
select ok(not exists (select 1 from pg_constraint c
                      where c.conrelid = 'public.nights'::regclass and c.contype = 'f'
                        and c.confrelid = 'public.night_photos'::regclass),
          '1: no foreign key from nights to night_photos (night_photos(...) embeds stay unambiguous)');
select ok(exists (select 1 from pg_trigger where tgrelid = 'public.nights'::regclass
                    and tgname = 'nights_cover_photo_check' and not tgisinternal),
          '1: nights_cover_photo_check is on nights');
select ok(exists (select 1 from pg_trigger where tgrelid = 'public.night_photos'::regclass
                    and tgname = 'night_photos_clear_cover' and not tgisinternal),
          '1: night_photos_clear_cover is on night_photos');


-- 2. The owner sets the cover (the app's PATCH nights?id=eq. {"cover_photo_id": ...}) ------
select pg_temp.as_user('owner sets', '00000000-0000-4000-a000-0000000c0e01',
  $q$update public.nights set cover_photo_id = '00000000-0000-4000-d000-0000000c0e12'
     where id = '00000000-0000-4000-b000-0000000c0e01'$q$);
select is((select n from outcome where step = 'owner sets'), 1, '2: the owner''s update changes the night');
select is(pg_temp.cover(), '00000000-0000-4000-d000-0000000c0e12'::uuid, '2: the cover is the chosen photo');


-- 3. Only this night's photos ----------------------------------------------------------------
select pg_temp.as_user('other night photo', '00000000-0000-4000-a000-0000000c0e01',
  $q$update public.nights set cover_photo_id = '00000000-0000-4000-d000-0000000c0e21'
     where id = '00000000-0000-4000-b000-0000000c0e01'$q$);
select is((select state from outcome where step = 'other night photo'), '23503',
          '3: a photo of another night is refused (23503)');
select pg_temp.as_user('not a photo', '00000000-0000-4000-a000-0000000c0e01',
  $q$update public.nights set cover_photo_id = '00000000-0000-4000-d000-0000000c0eff'
     where id = '00000000-0000-4000-b000-0000000c0e01'$q$);
select is((select state from outcome where step = 'not a photo'), '23503',
          '3: an id that is no photo is refused (23503)');
select is(pg_temp.cover(), '00000000-0000-4000-d000-0000000c0e12'::uuid, '3: the cover is unchanged');


-- 4. Another user changes nothing -------------------------------------------------------------
select pg_temp.as_user('stranger sets', '00000000-0000-4000-a000-0000000c0e02',
  $q$update public.nights set cover_photo_id = '00000000-0000-4000-d000-0000000c0e11'
     where id = '00000000-0000-4000-b000-0000000c0e01'$q$);
select is((select n from outcome where step = 'stranger sets'), 0, '4: another user''s update matches no row');
select is(pg_temp.cover(), '00000000-0000-4000-d000-0000000c0e12'::uuid, '4: the cover is unchanged');


-- 5. Clear and set again ---------------------------------------------------------------------
select pg_temp.as_user('owner clears', '00000000-0000-4000-a000-0000000c0e01',
  $q$update public.nights set cover_photo_id = null where id = '00000000-0000-4000-b000-0000000c0e01'$q$);
select ok(pg_temp.cover() is null, '5: the owner can clear the cover');
select pg_temp.as_user('owner sets again', '00000000-0000-4000-a000-0000000c0e01',
  $q$update public.nights set cover_photo_id = '00000000-0000-4000-d000-0000000c0e11'
     where id = '00000000-0000-4000-b000-0000000c0e01'$q$);
select is(pg_temp.cover(), '00000000-0000-4000-d000-0000000c0e11'::uuid, '5: and set it again');


-- 6. Deleting photos -------------------------------------------------------------------------
select pg_temp.as_user('delete other photo', '00000000-0000-4000-a000-0000000c0e01',
  $q$delete from public.night_photos where id = '00000000-0000-4000-d000-0000000c0e21'$q$);
select is(pg_temp.cover(), '00000000-0000-4000-d000-0000000c0e11'::uuid,
          '6: deleting a photo that isn''t the cover leaves the cover');
select pg_temp.as_user('delete cover photo', '00000000-0000-4000-a000-0000000c0e01',
  $q$delete from public.night_photos where id = '00000000-0000-4000-d000-0000000c0e11'$q$);
select ok(pg_temp.cover() is null, '6: deleting the cover photo sets the cover back to null');


-- 7. Removing a stop clears a cover on that stop ---------------------------------------------
select pg_temp.as_user('owner sets stop photo', '00000000-0000-4000-a000-0000000c0e01',
  $q$update public.nights set cover_photo_id = '00000000-0000-4000-d000-0000000c0e12'
     where id = '00000000-0000-4000-b000-0000000c0e01'$q$);
select pg_temp.as_user('remove stop', '00000000-0000-4000-a000-0000000c0e01',
  $q$delete from public.stops where night_id = '00000000-0000-4000-b000-0000000c0e01'
     and id in ('00000000-0000-4000-c000-0000000c0e01')$q$);
select is((select n from outcome where step = 'remove stop'), 1, '7: the owner removes the stop');
select ok(pg_temp.cover() is null, '7: its photos go with it, and the cover is back to null');

select * from finish();
rollback;
