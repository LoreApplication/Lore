-- supabase/tests/private_nights_audit.sql
--
-- pgTAP privacy audit for private ("Only me") nights
-- (supabase/migrations/20261209214700_private_nights.sql, docs/private-nights.md).
--
-- NOT RUN YET. There is no Postgres or Docker on the machine this was written
-- on, so it has never been executed. NEVER run it against the live database.
--
-- How to run
--   * On a Supabase branch, or a local copy of the live schema, after every file
--     in supabase/migrations is applied there (this one included). The repo has
--     no baseline schema migration (the first files ALTER tables that already
--     existed live), so `supabase db reset` on an empty local stack can't build
--     the schema by itself; restore a schema dump first, then apply the
--     migrations, then:
--         supabase test db              (runs every file in supabase/tests)
--     or  pg_prove -d "$BRANCH_DB_URL" supabase/tests/private_nights_audit.sql
--   * Runs as postgres. Everything is one transaction that ends in ROLLBACK:
--     the three test accounts, their nights and files are never kept.
--   * The push webhook triggers are switched off inside the transaction (back
--     on at ROLLBACK), so it never sends a push.
--
-- The cast
--   owner     owns a private night (2 stops, 2 photo rows, 2 tags, a like, a
--             comment, 3 Storage files) and a public night (1 of each).
--   follower  follows the owner, is tagged on both nights, liked and commented
--             on both, and logged their own copy of each (compare-with-friends).
--   stranger  follows nobody.
--   anon      the app's key with nobody signed in.
--
-- What it checks
--   1. The column, the helper, the rules and the views are in place.
--   2. Follower and stranger: the private night gives 0 rows through every
--      table, RPC, view and Storage object, including a sweep over every table
--      and view in public and storage they can read. Neither can like or
--      comment on it, or switch it back to public.
--   3. anon: 0 rows everywhere.
--   4. Owner: still sees everything, and can switch a night private and back.
--   5. No regression: the follower still sees the public night exactly as before.
--   6. compare_night, push targets and badge progress leave the private night out
--      (push and badges are skipped if their migrations aren't applied).

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(73);


-- Helpers (rolled back with everything else) -----------------------------------------
create schema private_nights_test;
grant usage on schema private_nights_test to anon, authenticated;

-- Row count of any query, run as whoever calls it. "Permission denied" counts as
-- 0 rows: a role that can't read a table can't read the private night from it.
create function private_nights_test.count_of(p_sql text)
returns bigint
language plpgsql
security invoker
set search_path = pg_catalog, public
as $$
declare
  v bigint;
begin
  execute format('select count(*) from (%s) as q', p_sql) into v;
  return v;
exception when insufficient_privilege then
  return 0;
end $$;

-- Every table and view in public and storage the caller can read, with how many
-- of its rows mention anything from the private night: a marker string in its
-- title, stop names, photo URLs, comment and file names, and the ids of its
-- stops, tags, like and comment. (The private night's own id is left out on
-- purpose: the follower's own night links to it through tagged_from_night_id,
-- and that row is the follower's.)
create function private_nights_test.leaks()
returns table (relation text, hits bigint)
language plpgsql
security invoker
set search_path = pg_catalog
as $$
declare
  r        record;
  v        bigint;
  v_needles text[] := array[
    'pn-test-private-marker',
    'c0000000-0000-4000-8000-000000000001',  -- private night, stop 1
    'c0000000-0000-4000-8000-000000000002',  -- private night, stop 2
    'e0000000-0000-4000-8000-000000000001',  -- tag on the private night
    'e0000000-0000-4000-8000-000000000002',  -- tag on a private night's stop
    'f1000000-0000-4000-8000-000000000001',  -- like on the private night
    'f2000000-0000-4000-8000-000000000001'   -- comment on the private night
  ];
begin
  for r in
    select n.nspname, c.relname
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname in ('public', 'storage')
      and c.relkind in ('r', 'p', 'v', 'm', 'f')
      and has_table_privilege(c.oid, 'SELECT')
    order by 1, 2
  loop
    begin
      execute format(
        'select count(*) from %I.%I as t
          where exists (select 1 from unnest($1) as x(needle)
                        where strpos(to_jsonb(t)::text, x.needle) > 0)',
        r.nspname, r.relname)
        into v using v_needles;
    exception when insufficient_privilege then
      continue;
    end;
    if v > 0 then
      relation := r.nspname || '.' || r.relname;
      hits := v;
      return next;
    end if;
  end loop;
end $$;

grant execute on all functions in schema private_nights_test to anon, authenticated;


-- 1. What the migration put in place -------------------------------------------------------
select has_column('public', 'nights', 'visibility', 'nights.visibility exists');
select col_not_null('public', 'nights', 'visibility', 'nights.visibility is NOT NULL');

select ok(
  exists (select 1 from pg_proc p
          where p.oid = to_regprocedure('lore_private.night_hidden_from_caller(uuid)')
            and p.prosecdef
            and exists (select 1 from unnest(coalesce(p.proconfig, '{}'::text[])) as c(s)
                        where c.s like 'search_path=%')),
  'night_hidden_from_caller is SECURITY DEFINER with a pinned search_path');

select ok(
  has_function_privilege('authenticated', 'lore_private.night_hidden_from_caller(uuid)', 'EXECUTE')
  and not has_function_privilege('anon', 'lore_private.night_hidden_from_caller(uuid)', 'EXECUTE'),
  'night_hidden_from_caller: authenticated can execute it, anon can''t');

select ok(has_schema_privilege('authenticated', 'lore_private', 'USAGE'),
  'authenticated still has USAGE on schema lore_private');

select is(
  (select count(*) from pg_policies p
   where p.schemaname = 'public'
     and p.policyname in ('private_nights_hide_nights', 'private_nights_hide_stops',
                          'private_nights_hide_night_photos', 'private_nights_hide_night_tags',
                          'private_nights_hide_night_likes', 'private_nights_no_write_night_likes',
                          'private_nights_hide_night_comments', 'private_nights_no_write_night_comments')
     and p.permissive = 'RESTRICTIVE'),
  8::bigint,
  'all eight private-night table rules exist and are RESTRICTIVE');

select is(
  (select count(*) from pg_policies p
   where p.schemaname = 'storage' and p.tablename = 'objects'
     and p.policyname in ('lore_private_nights_hide_files', 'lore_private_nights_hide_files_anon')
     and p.permissive = 'RESTRICTIVE'),
  2::bigint,
  'both Storage rules (signed in, and anon) exist and are RESTRICTIVE');

-- A view that runs as its owner, or a materialized view, would read past every
-- rule above. There must be none over the night tables.
select is_empty(
  $$ select v.oid::regclass::text
     from pg_depend d
     join pg_rewrite rw on rw.oid = d.objid
     join pg_class v on v.oid = rw.ev_class
     where d.classid = 'pg_rewrite'::regclass
       and d.refclassid = 'pg_class'::regclass
       and d.refobjid in ('public.nights'::regclass, 'public.stops'::regclass,
                          'public.night_photos'::regclass, 'public.night_tags'::regclass,
                          'public.night_likes'::regclass, 'public.night_comments'::regclass)
       and v.oid <> d.refobjid
       and v.relkind in ('v', 'm')
       and (v.relkind = 'm'
            or not coalesce((select lower(o.option_value) in ('true', 'on', '1', 'yes')
                             from pg_options_to_table(v.reloptions) o
                             where o.option_name = 'security_invoker'), false)) $$,
  'no view or materialized view reads the night tables past row level security');


-- Fixtures (as postgres) -----------------------------------------------------------------------
-- No pushes from this test, whatever is configured.
do $$
begin
  if exists (select 1 from pg_trigger where tgname = 'push_nights' and tgrelid = 'public.nights'::regclass) then
    alter table public.nights disable trigger push_nights;
  end if;
  if exists (select 1 from pg_trigger where tgname = 'push_night_tags' and tgrelid = 'public.night_tags'::regclass) then
    alter table public.night_tags disable trigger push_night_tags;
  end if;
end $$;

insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                        raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', 'a0000000-0000-4000-8000-000000000001', 'authenticated',
   'authenticated', 'pn-test-owner@example.invalid', '', now(),
   '{"provider":"email","providers":["email"]}', '{}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'a0000000-0000-4000-8000-000000000002', 'authenticated',
   'authenticated', 'pn-test-follower@example.invalid', '', now(),
   '{"provider":"email","providers":["email"]}', '{}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'a0000000-0000-4000-8000-000000000003', 'authenticated',
   'authenticated', 'pn-test-stranger@example.invalid', '', now(),
   '{"provider":"email","providers":["email"]}', '{}', now(), now());

-- users_require_invite() refuses a profile without an invites row.
-- The same three columns redeem_invite() writes. Nothing in the repo shows an
-- id column on invites, so the test doesn't name one.
insert into public.invites (inviter_id, invitee_id, code_used)
values
  (null, 'a0000000-0000-4000-8000-000000000001', 'PN-TEST'),
  (null, 'a0000000-0000-4000-8000-000000000002', 'PN-TEST'),
  (null, 'a0000000-0000-4000-8000-000000000003', 'PN-TEST');

insert into public.users (id, username, display_name)
values
  ('a0000000-0000-4000-8000-000000000001', 'pn_test_owner', 'PN Owner'),
  ('a0000000-0000-4000-8000-000000000002', 'pn_test_follower', 'PN Follower'),
  ('a0000000-0000-4000-8000-000000000003', 'pn_test_stranger', 'PN Stranger')
on conflict (id) do nothing;

insert into public.follows (follower_id, following_id)
values ('a0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000001');

-- Both nights saved the way the app saves them: no visibility sent.
insert into public.nights (id, user_id, title, person, date, bucket)
values
  ('b0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001',
   'pn-test-private-marker night', '', '2026-12-05', 'loved'),
  ('b0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000001',
   'pn-test-public night', '', '2026-12-06', 'fine');

insert into public.stops (id, night_id, name, category, highlight, sort_order, bucket, category_rank)
values
  ('c0000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000001',
   'pn-test-private-marker stop 1', 'Dinner', false, 0, 'loved', 0),
  ('c0000000-0000-4000-8000-000000000002', 'b0000000-0000-4000-8000-000000000001',
   'pn-test-private-marker stop 2', 'Drinks', false, 1, 'fine', 0),
  ('c0000000-0000-4000-8000-000000000003', 'b0000000-0000-4000-8000-000000000002',
   'pn-test-public stop', 'Dinner', false, 0, 'fine', 1);

select is(
  (select count(*) from public.nights
   where id in ('b0000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000002')
     and visibility = 'public'),
  2::bigint,
  'a night saved without a visibility is public');


-- 2. The owner switches one night to "Only me" -----------------------------------------------
-- Exactly what the app's switch sends: PATCH nights?id=eq.<id> {"visibility":"private"}.
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated"}';
set local role authenticated;

update public.nights set visibility = 'private'
where id = 'b0000000-0000-4000-8000-000000000001';

select throws_ok(
  $$ update public.nights set visibility = 'friends'
     where id = 'b0000000-0000-4000-8000-000000000002' $$,
  '23514', null,
  'visibility only takes public or private');

reset role;

select is(
  (select visibility from public.nights where id = 'b0000000-0000-4000-8000-000000000001'),
  'private',
  'the owner switched the night to private');


-- 3. Push: nothing about a private night ------------------------------------------------------
-- Before any tags, so the follower is a plain follower of both nights.
insert into public.device_tokens (token, user_id, environment)
values (repeat('ab', 32), 'a0000000-0000-4000-8000-000000000002', 'sandbox');

select case
  when to_regprocedure('public.push_targets_for_night(uuid)') is null
    then skip('push_targets_for_night is not installed (20261208070100_device_tokens.sql)', 1)
  else is(private_nights_test.count_of(
            $$ select * from public.push_targets_for_night('b0000000-0000-4000-8000-000000000001') $$),
          0::bigint, 'push: a new private night notifies nobody')
end;

select case
  when to_regprocedure('public.push_targets_for_night(uuid)') is null
    then skip('push_targets_for_night is not installed (20261208070100_device_tokens.sql)', 1)
  else is(private_nights_test.count_of(
            $$ select * from public.push_targets_for_night('b0000000-0000-4000-8000-000000000002') $$),
          1::bigint, 'push: a new public night still notifies the follower (control)')
end;


-- The rest of the fixtures ----------------------------------------------------------------------
insert into public.night_photos (night_id, user_id, url, stop_id)
values
  ('b0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001',
   'https://example.invalid/storage/v1/object/public/night-photos/a0000000-0000-4000-8000-000000000001/b0000000-0000-4000-8000-000000000001/pn-test-private-marker-night.jpg',
   null),
  ('b0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001',
   'https://example.invalid/storage/v1/object/public/night-photos/a0000000-0000-4000-8000-000000000001/b0000000-0000-4000-8000-000000000001/c0000000-0000-4000-8000-000000000001/pn-test-private-marker-stop.jpg',
   'c0000000-0000-4000-8000-000000000001'),
  ('b0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000001',
   'https://example.invalid/storage/v1/object/public/night-photos/a0000000-0000-4000-8000-000000000001/b0000000-0000-4000-8000-000000000002/c0000000-0000-4000-8000-000000000003/pn-test-public.jpg',
   'c0000000-0000-4000-8000-000000000003');

insert into public.night_tags (id, night_id, tagged_user_id, tagged_by, stop_id)
values
  ('e0000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000001',
   'a0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000001', null),
  ('e0000000-0000-4000-8000-000000000002', 'b0000000-0000-4000-8000-000000000001',
   'a0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000001',
   'c0000000-0000-4000-8000-000000000002'),
  ('e0000000-0000-4000-8000-000000000003', 'b0000000-0000-4000-8000-000000000002',
   'a0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000001', null);

-- The follower's own log of each night (compare-with-friends).
insert into public.nights (id, user_id, title, person, date, bucket, tagged_from_night_id)
values
  ('b0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000002',
   'pn-test follower copy A', '', '2026-12-05', 'fine', 'b0000000-0000-4000-8000-000000000001'),
  ('b0000000-0000-4000-8000-000000000004', 'a0000000-0000-4000-8000-000000000002',
   'pn-test follower copy B', '', '2026-12-06', 'loved', 'b0000000-0000-4000-8000-000000000002');

-- Liked and commented on both (the private one while it was still public).
insert into public.night_likes (id, night_id, user_id)
values
  ('f1000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000001',
   'a0000000-0000-4000-8000-000000000002'),
  ('f1000000-0000-4000-8000-000000000002', 'b0000000-0000-4000-8000-000000000002',
   'a0000000-0000-4000-8000-000000000002');

insert into public.night_comments (id, night_id, user_id, body)
values
  ('f2000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000001',
   'a0000000-0000-4000-8000-000000000002', 'pn-test-private-marker comment'),
  ('f2000000-0000-4000-8000-000000000002', 'b0000000-0000-4000-8000-000000000002',
   'a0000000-0000-4000-8000-000000000002', 'pn-test-public comment');

-- Storage: <owner>/<night>/... in night-photos (night and stop photos) and
-- night-cards (share cards).
insert into storage.buckets (id, name, public)
values ('night-photos', 'night-photos', true), ('night-cards', 'night-cards', true)
on conflict (id) do nothing;

insert into storage.objects (bucket_id, name)
values
  ('night-photos', 'a0000000-0000-4000-8000-000000000001/b0000000-0000-4000-8000-000000000001/pn-test-private-marker-night.jpg'),
  ('night-photos', 'a0000000-0000-4000-8000-000000000001/b0000000-0000-4000-8000-000000000001/c0000000-0000-4000-8000-000000000001/pn-test-private-marker-stop.jpg'),
  ('night-cards',  'a0000000-0000-4000-8000-000000000001/b0000000-0000-4000-8000-000000000001/card_pn-test-private-marker.jpg'),
  ('night-photos', 'a0000000-0000-4000-8000-000000000001/b0000000-0000-4000-8000-000000000002/c0000000-0000-4000-8000-000000000003/pn-test-public.jpg');

select case
  when to_regprocedure('public.push_targets_for_tag(uuid)') is null
    then skip('push_targets_for_tag is not installed (20261208070100_device_tokens.sql)', 1)
  else is(private_nights_test.count_of(
            $$ select * from public.push_targets_for_tag('e0000000-0000-4000-8000-000000000001') $$),
          0::bigint, 'push: tagging someone on a private night notifies nobody')
end;

select case
  when to_regprocedure('public.push_targets_for_tag(uuid)') is null
    then skip('push_targets_for_tag is not installed (20261208070100_device_tokens.sql)', 1)
  else is(private_nights_test.count_of(
            $$ select * from public.push_targets_for_tag('e0000000-0000-4000-8000-000000000003') $$),
          1::bigint, 'push: tagging someone on a public night still notifies them (control)')
end;


-- 4. Follower: nothing from the private night, everything from the public one -----------------
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated"}';
set local role authenticated;

-- The feed's query: the owner's nights.
select results_eq(
  $$ select id from public.nights where user_id = 'a0000000-0000-4000-8000-000000000001' order by id $$,
  $$ values ('b0000000-0000-4000-8000-000000000002'::uuid) $$,
  'follower: the owner''s nights in the feed are the public one only');

select is((select count(*) from public.nights where id = 'b0000000-0000-4000-8000-000000000001'),
  0::bigint, 'follower: nights hides the private night');
select is((select count(*) from public.stops where night_id = 'b0000000-0000-4000-8000-000000000001'),
  0::bigint, 'follower: stops hides the private night''s stops');
select is((select count(*) from public.stops
           where id in ('c0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000002')),
  0::bigint, 'follower: the private night''s stops can''t be read by id either');
select is((select count(*) from public.night_photos where night_id = 'b0000000-0000-4000-8000-000000000001'),
  0::bigint, 'follower: night_photos hides the private night''s photos');
select is((select count(*) from public.night_tags where night_id = 'b0000000-0000-4000-8000-000000000001'),
  0::bigint, 'follower: night_tags hides the private night''s tags, even the follower''s own');
select is((select count(*) from public.night_likes where night_id = 'b0000000-0000-4000-8000-000000000001'),
  0::bigint, 'follower: night_likes hides the private night''s likes, even the follower''s own');
select is((select count(*) from public.night_comments where night_id = 'b0000000-0000-4000-8000-000000000001'),
  0::bigint, 'follower: night_comments hides the private night''s comments, even the follower''s own');
select is((select count(*) from storage.objects where name like '%b0000000-0000-4000-8000-000000000001%'),
  0::bigint, 'follower: Storage lists none of the private night''s files');
select results_eq(
  $$ select like_count, comment_count, liked_by_me
     from public.night_social_summary(array['b0000000-0000-4000-8000-000000000001'::uuid]) $$,
  $$ values (0, 0, false) $$,
  'follower: night_social_summary counts nothing on the private night');
select is_empty(
  $$ select * from public.compare_night('b0000000-0000-4000-8000-000000000001') $$,
  'follower: compare_night on the private night returns nothing, though they are tagged on it');
select is_empty(
  $$ select * from private_nights_test.leaks() $$,
  'follower: no table, view or Storage object they can read holds anything from the private night');

select case
  when to_regprocedure('public.my_badge_progress()') is null
    then skip('my_badge_progress is not installed (20261209180000_server_badges.sql)', 1)
  else is(private_nights_test.count_of(
            $$ select 1 from public.my_badge_progress() where kind = 'plus_one' and value = 1 $$),
          1::bigint, 'follower: Plus One counts the public night they were tagged on, not the private one')
end;

-- Can't write to it either.
select throws_ok(
  $$ insert into public.night_comments (night_id, user_id, body)
     values ('b0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002', 'hi') $$,
  '42501', null,
  'follower: can''t comment on a private night');
select throws_ok(
  $$ insert into public.night_likes (night_id, user_id)
     values ('b0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002') $$,
  '42501', null,
  'follower: can''t like a private night');

-- An attempt to switch it back to public changes nothing (checked as postgres below).
update public.nights set visibility = 'public'
where id = 'b0000000-0000-4000-8000-000000000001';

-- The public night, exactly as before.
select is((select count(*) from public.nights where id = 'b0000000-0000-4000-8000-000000000002'),
  1::bigint, 'follower: still sees the public night');
select is((select count(*) from public.stops where night_id = 'b0000000-0000-4000-8000-000000000002'),
  1::bigint, 'follower: still sees the public night''s stop');
select is((select count(*) from public.night_photos where night_id = 'b0000000-0000-4000-8000-000000000002'),
  1::bigint, 'follower: still sees the public night''s photo');
select is((select count(*) from public.night_tags where night_id = 'b0000000-0000-4000-8000-000000000002'),
  1::bigint, 'follower: still sees the public night''s tag');
select is((select count(*) from public.night_likes where night_id = 'b0000000-0000-4000-8000-000000000002'),
  1::bigint, 'follower: still sees the public night''s like');
select is((select count(*) from public.night_comments where night_id = 'b0000000-0000-4000-8000-000000000002'),
  1::bigint, 'follower: still sees the public night''s comment');
select is((select count(*) from storage.objects where name like '%b0000000-0000-4000-8000-000000000002%'),
  1::bigint, 'follower: Storage still lists the public night''s photo file');
select results_eq(
  $$ select like_count, comment_count, liked_by_me
     from public.night_social_summary(array['b0000000-0000-4000-8000-000000000002'::uuid]) $$,
  $$ values (1, 1, true) $$,
  'follower: night_social_summary on the public night is unchanged');
select is(private_nights_test.count_of(
            $$ select distinct night_id from public.compare_night('b0000000-0000-4000-8000-000000000002') $$),
  2::bigint, 'follower: compare_night on the public night still shows both rankings');
select lives_ok(
  $$ insert into public.night_comments (night_id, user_id, body)
     values ('b0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000002', 'pn-test-public reply') $$,
  'follower: can still comment on the public night');

reset role;

select is(
  (select visibility from public.nights where id = 'b0000000-0000-4000-8000-000000000001'),
  'private',
  'the follower could not switch the owner''s night back to public');


-- 5. Stranger: nothing from the private night (and, as before, not the public one) ---------------
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000003","role":"authenticated"}';
set local role authenticated;

select is((select count(*) from public.nights where user_id = 'a0000000-0000-4000-8000-000000000001'),
  0::bigint, 'stranger: sees none of the owner''s nights (unchanged rule for non-followers)');
select is((select count(*) from public.nights where id = 'b0000000-0000-4000-8000-000000000001'),
  0::bigint, 'stranger: nights hides the private night');
select is((select count(*) from public.stops where night_id = 'b0000000-0000-4000-8000-000000000001'),
  0::bigint, 'stranger: stops hides the private night''s stops');
select is((select count(*) from public.night_photos where night_id = 'b0000000-0000-4000-8000-000000000001'),
  0::bigint, 'stranger: night_photos hides the private night''s photos');
select is((select count(*) from public.night_tags where night_id = 'b0000000-0000-4000-8000-000000000001'),
  0::bigint, 'stranger: night_tags hides the private night''s tags');
select is((select count(*) from public.night_likes where night_id = 'b0000000-0000-4000-8000-000000000001'),
  0::bigint, 'stranger: night_likes hides the private night''s likes');
select is((select count(*) from public.night_comments where night_id = 'b0000000-0000-4000-8000-000000000001'),
  0::bigint, 'stranger: night_comments hides the private night''s comments');
select is((select count(*) from storage.objects where name like '%b0000000-0000-4000-8000-000000000001%'),
  0::bigint, 'stranger: Storage lists none of the private night''s files');
select results_eq(
  $$ select like_count, comment_count, liked_by_me
     from public.night_social_summary(array['b0000000-0000-4000-8000-000000000001'::uuid]) $$,
  $$ values (0, 0, false) $$,
  'stranger: night_social_summary counts nothing on the private night');
select is_empty(
  $$ select * from public.compare_night('b0000000-0000-4000-8000-000000000001') $$,
  'stranger: compare_night on the private night returns nothing');
select is_empty(
  $$ select * from private_nights_test.leaks() $$,
  'stranger: no table, view or Storage object they can read holds anything from the private night');
select throws_ok(
  $$ insert into public.night_comments (night_id, user_id, body)
     values ('b0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000003', 'hi') $$,
  '42501', null,
  'stranger: can''t comment on a private night');

reset role;


-- 6. anon (the app's key, nobody signed in) ---------------------------------------------------------
set local request.jwt.claims = '{"role":"anon"}';
set local role anon;

select is(private_nights_test.count_of(
            $$ select 1 from public.nights where id = 'b0000000-0000-4000-8000-000000000001' $$),
  0::bigint, 'anon: reads 0 rows of the private night (or is refused outright)');
select is_empty(
  $$ select * from private_nights_test.leaks() $$,
  'anon: no table, view or Storage object it can read holds anything from the private night');

reset role;


-- 7. Owner: everything is still there ---------------------------------------------------------------
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated"}';
set local role authenticated;

select is((select count(*) from public.nights where id = 'b0000000-0000-4000-8000-000000000001'),
  1::bigint, 'owner: sees the private night');
select is((select count(*) from public.nights where user_id = 'a0000000-0000-4000-8000-000000000001'),
  2::bigint, 'owner: sees both of their nights in their own list');
select is((select count(*) from public.stops where night_id = 'b0000000-0000-4000-8000-000000000001'),
  2::bigint, 'owner: sees the private night''s two stops');
select is((select count(*) from public.night_photos where night_id = 'b0000000-0000-4000-8000-000000000001'),
  2::bigint, 'owner: sees the private night''s two photos');
select is((select count(*) from public.night_tags where night_id = 'b0000000-0000-4000-8000-000000000001'),
  2::bigint, 'owner: sees the private night''s two tags');
select is((select count(*) from public.night_likes where night_id = 'b0000000-0000-4000-8000-000000000001'),
  1::bigint, 'owner: sees the like on the private night');
select is((select count(*) from public.night_comments where night_id = 'b0000000-0000-4000-8000-000000000001'),
  1::bigint, 'owner: sees the comment on the private night');
select is((select count(*) from storage.objects where name like '%b0000000-0000-4000-8000-000000000001%'),
  3::bigint, 'owner: Storage lists all three of the private night''s files');
select results_eq(
  $$ select like_count, comment_count, liked_by_me
     from public.night_social_summary(array['b0000000-0000-4000-8000-000000000001'::uuid]) $$,
  $$ values (1, 1, false) $$,
  'owner: night_social_summary on the private night counts the like and the comment');
-- distinct: compare_night returns one row per tag, and the follower has two
-- tags on this night (whole night and one stop). That duplication predates
-- this change.
select is(private_nights_test.count_of(
            $$ select distinct night_id from public.compare_night('b0000000-0000-4000-8000-000000000001') $$),
  2::bigint, 'owner: compare_night on the private night still shows both rankings');
select set_has(
  $$ select relation from private_nights_test.leaks() $$,
  $$ values ('public.nights'), ('public.stops'), ('public.night_photos'), ('public.night_tags'),
            ('public.night_likes'), ('public.night_comments'), ('storage.objects') $$,
  'owner: the sweep finds the private night in nights, stops, photos, tags, likes, comments and Storage');
select lives_ok(
  $$ insert into public.night_comments (night_id, user_id, body)
     values ('b0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001', 'pn-test-private-marker note to self') $$,
  'owner: can still comment on their own private night');

-- The switch both ways, on the public night.
update public.nights set visibility = 'private'
where id = 'b0000000-0000-4000-8000-000000000002';

reset role;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated"}';
set local role authenticated;

select is((select count(*) from public.nights where id = 'b0000000-0000-4000-8000-000000000002'),
  0::bigint, 'after the owner switches it to private, the follower no longer sees it');
select is((select count(*) from public.stops where night_id = 'b0000000-0000-4000-8000-000000000002'),
  0::bigint, '... nor its stop');

reset role;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated"}';
set local role authenticated;

update public.nights set visibility = 'public'
where id = 'b0000000-0000-4000-8000-000000000002';

reset role;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated"}';
set local role authenticated;

select is((select count(*) from public.nights where id = 'b0000000-0000-4000-8000-000000000002'),
  1::bigint, 'after the owner switches it back to public, the follower sees it again');
select is((select count(*) from public.stops where night_id = 'b0000000-0000-4000-8000-000000000002'),
  1::bigint, '... and its stop');

reset role;


-- 8. compare_night: a participant's private copy is theirs alone ------------------------------------
-- The follower makes their own log of the public night private.
update public.nights set visibility = 'private'
where id = 'b0000000-0000-4000-8000-000000000004';

set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated"}';
set local role authenticated;

-- night_id is not null: since 20261210150000 (#145) the follower still comes
-- back, as one anonymous row with every identifying and score column null
-- (night_id included), so the private copy's id is still never returned.
select results_eq(
  $$ select distinct night_id from public.compare_night('b0000000-0000-4000-8000-000000000002') where night_id is not null $$,
  $$ values ('b0000000-0000-4000-8000-000000000002'::uuid) $$,
  'owner: compare_night leaves out the follower''s private copy');

reset role;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated"}';
set local role authenticated;

select is(private_nights_test.count_of(
            $$ select distinct night_id from public.compare_night('b0000000-0000-4000-8000-000000000002') $$),
  2::bigint, 'follower: compare_night still shows the follower their own private copy');

reset role;

select * from finish();

rollback;
