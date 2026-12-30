-- supabase/tests/night_top_photos.sql
--
-- pgTAP tests for supabase/migrations/20261229150000_night_top_photos.sql: the night's owner (and only
-- the owner) picks up to three of that night's photos, and a deleted photo leaves the picks.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db    or    pg_prove -d "$DB_URL" supabase/tests/night_top_photos.sql
-- One transaction of throwaway rows; the final ROLLBACK undoes all of it.
--
-- People  owner ...-a000-0000000f0e01, stranger ...-a000-0000000f0e02
-- Nights  ...-b000-0000000f0e01, and the owner's other night ...-b000-0000000f0e02
-- Stop    ...-c000-0000000f0e01 on night 1
-- Photos  ...-d000-0000000f0e11 to 14 on night 1 (13 and 14 on the stop), ...21 on night 2

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';

select plan(15);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-0000000f0e01', 'top-owner@test.local'),
  ('00000000-0000-4000-a000-0000000f0e02', 'top-stranger@test.local');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'TOP-TEST'
from auth.users u
where u.email like 'top-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-0000000f0e01', 'test_top_owner', 'Owner'),
  ('00000000-0000-4000-a000-0000000f0e02', 'test_top_stranger', 'Stranger')
  on conflict (id) do nothing;

insert into public.nights (id, user_id, title, person, date, bucket, rank_index) values
  ('00000000-0000-4000-b000-0000000f0e01', '00000000-0000-4000-a000-0000000f0e01', 'Top night', '', '2026-12-06', 'loved', 0),
  ('00000000-0000-4000-b000-0000000f0e02', '00000000-0000-4000-a000-0000000f0e01', 'Other night', '', '2026-12-01', 'fine', 1);

insert into public.stops (id, night_id, name, category, sort_order, bucket, category_rank) values
  ('00000000-0000-4000-c000-0000000f0e01', '00000000-0000-4000-b000-0000000f0e01', 'Dante', 'Drinks', 0, 'loved', 0);

insert into public.night_photos (id, night_id, user_id, stop_id, url)
select ('00000000-0000-4000-d000-0000000f0e' || p.n)::uuid, ('00000000-0000-4000-b000-0000000f0e0' || p.night)::uuid,
       '00000000-0000-4000-a000-0000000f0e01', p.stop, 'https://example.test/top/' || p.n || '.jpg'
from (values ('11', '1', null::uuid), ('12', '1', null),
             ('13', '1', '00000000-0000-4000-c000-0000000f0e01'), ('14', '1', '00000000-0000-4000-c000-0000000f0e01'),
             ('21', '2', null)) as p(n, night, stop);

create temp table outcome (step text primary key, state text, n int) on commit drop;

-- A list of photo numbers as ids: '{12,11}' is photos ...12 and ...11.
create function pg_temp.ids(p text[]) returns uuid[] language sql as $$
  select array_agg(('00000000-0000-4000-d000-0000000f0e' || t.n)::uuid order by t.at)
  from unnest(p) with ordinality as t(n, at)
$$;

create function pg_temp.as_user(p_step text, p_who text, p_sql text) returns void
language plpgsql as $$
declare
  v_me    text := current_user;
  v_n     int := 0;
  v_state text;
begin
  perform set_config('request.jwt.claims',
                     json_build_object('sub', '00000000-0000-4000-a000-0000000f0e' || p_who, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    execute p_sql;
    get diagnostics v_n = row_count;
  exception when others then
    v_state := sqlstate;
  end;
  execute format('set local role %I', v_me);
  insert into outcome values (p_step, v_state, v_n);
end $$;

-- The app's PATCH: the picks, with the first as the cover.
create function pg_temp.pick(p_step text, p_who text, p text[]) returns void language sql as $$
  select pg_temp.as_user(p_step, p_who, format(
    'update public.nights set cover_photo_id = %L, top_photo_ids = %L where id = ''00000000-0000-4000-b000-0000000f0e01''',
    (pg_temp.ids(p))[1], pg_temp.ids(p)))
$$;

create function pg_temp.top() returns uuid[] language sql as $$
  select top_photo_ids from public.nights where id = '00000000-0000-4000-b000-0000000f0e01'
$$;
create function pg_temp.cover() returns uuid language sql as $$
  select cover_photo_id from public.nights where id = '00000000-0000-4000-b000-0000000f0e01'
$$;


-- 1. The owner picks three, in order -------------------------------------------------------
select pg_temp.pick('owner', '01', '{12,13,11}');
select is((select n from outcome where step = 'owner'), 1, '1: the owner''s update changes the night');
select is(pg_temp.top(), pg_temp.ids('{12,13,11}'), '1: the picks keep their order');
select is(pg_temp.cover(), (pg_temp.ids('{12}'))[1], '1: the first is the cover');

-- 2. What is refused, leaving the picks as they were ------------------------------------------
select pg_temp.pick('other night', '01', '{12,21}');
select is((select state from outcome where step = 'other night'), '23503', '2: a photo of another night');
select pg_temp.pick('no photo', '01', '{12,99}');
select is((select state from outcome where step = 'no photo'), '23503', '2: an id that is no photo');
select pg_temp.pick('twice', '01', '{12,12}');
select is((select state from outcome where step = 'twice'), '22023', '2: one photo twice');
select pg_temp.pick('four', '01', '{11,12,13,14}');
select is((select state from outcome where step = 'four'), '23514', '2: more than three');
select pg_temp.as_user('null inside', '01',
  $q$update public.nights set top_photo_ids = array[null]::uuid[] where id = '00000000-0000-4000-b000-0000000f0e01'$q$);
select isnt((select state from outcome where step = 'null inside'), null, '2: a null in the list');
select pg_temp.pick('stranger', '02', '{11}');
select is((select n from outcome where step = 'stranger'), 0, '2: someone else''s update matches no row');
select is(pg_temp.top(), pg_temp.ids('{12,13,11}'), '2: the picks are unchanged');

-- 3. A deleted photo leaves the picks ---------------------------------------------------------
select pg_temp.as_user('delete cover', '01',
  $q$delete from public.night_photos where id = '00000000-0000-4000-d000-0000000f0e12'$q$);
select is(pg_temp.top(), pg_temp.ids('{13,11}'), '3: it is taken out');
select is(pg_temp.cover(), (pg_temp.ids('{13}'))[1], '3: and the next pick is the cover');

-- 4. A stop goes with all its photos in one statement -------------------------------------------
select pg_temp.pick('stop first', '01', '{13,14,11}');
select pg_temp.as_user('remove stop', '01',
  $q$delete from public.stops where id = '00000000-0000-4000-c000-0000000f0e01'$q$);
select is((select n from outcome where step = 'remove stop'), 1, '4: the stop can be removed');
select is(pg_temp.top() || pg_temp.cover(), pg_temp.ids('{11,11}'), '4: only the photo left is picked, and the cover');

-- 5. The night itself, picks and all -------------------------------------------------------------
delete from public.nights where id = '00000000-0000-4000-b000-0000000f0e01';
select ok(not exists (select 1 from public.night_photos where night_id = '00000000-0000-4000-b000-0000000f0e01'),
          '5: a night with picks can be deleted');

select * from finish();
rollback;
