-- supabase/tests/lists.sql
--
-- pgTAP tests for supabase/migrations/20261217150000_lists.sql (Lists v2): lists and list_items are
-- owner-only, a list can't be filled by someone else, names and places are unique per list, the
-- size limits hold, and deleting a list removes its items.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/lists.sql
-- One transaction with throwaway users; the final ROLLBACK undoes everything.
--
-- People: a owns lists, b is another signed-in person.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(22);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-000000000d41', 'lists-a@test.local'),
  ('00000000-0000-4000-a000-000000000d42', 'lists-b@test.local');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'LISTS-TEST'
from auth.users u
where u.email like 'lists-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-000000000d41', 'test_lists_a', 'A'),
  ('00000000-0000-4000-a000-000000000d42', 'test_lists_b', 'B')
  on conflict (id) do nothing;

-- 0. Shape ----------------------------------------------------------------------------
select has_table('public', 'lists', '0: lists exists');
select has_table('public', 'list_items', '0: list_items exists');
select is((select relrowsecurity from pg_class where oid = 'public.lists'::regclass), true,
          '0: row level security is on for lists');
select is((select relrowsecurity from pg_class where oid = 'public.list_items'::regclass), true,
          '0: row level security is on for list_items');

-- a's list, made as postgres so the scenarios below start from known rows.
insert into public.lists (id, user_id, name) values
  ('00000000-0000-4000-b000-000000000d41', '00000000-0000-4000-a000-000000000d41', 'Next bar crawl');

-- 1. Owner can read and write ------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000d41","role":"authenticated"}', true);
set local role authenticated;

select is((select count(*)::int from public.lists), 1, '1: a sees their own list');
select lives_ok($$insert into public.list_items (list_id, user_id, place_name)
                  values ('00000000-0000-4000-b000-000000000d41', '00000000-0000-4000-a000-000000000d41', 'Trick Dog')$$,
                '1: a can add a place to their list');
select lives_ok($$insert into public.lists (user_id, name)
                  values ('00000000-0000-4000-a000-000000000d41', 'Birthday ideas')$$,
                '1: a can make a second list');

-- 2. Uniqueness --------------------------------------------------------------------------
select throws_ok($$insert into public.lists (user_id, name)
                   values ('00000000-0000-4000-a000-000000000d41', '  next  BAR crawl ')$$,
                 '23505', null, '2: the same list name (case and spacing aside) is refused');
select throws_ok($$insert into public.list_items (list_id, user_id, place_name)
                   values ('00000000-0000-4000-b000-000000000d41', '00000000-0000-4000-a000-000000000d41', ' trick   dog')$$,
                 '23505', null, '2: the same place twice on a list is refused');
select lives_ok($$insert into public.list_items (list_id, user_id, place_name, source_night_id)
                  values ('00000000-0000-4000-b000-000000000d41', '00000000-0000-4000-a000-000000000d41', 'Date night', 'n1'),
                         ('00000000-0000-4000-b000-000000000d41', '00000000-0000-4000-a000-000000000d41', 'Date night', 'n2')$$,
                '2: two different nights with the same title can both be saved');
select throws_ok($$insert into public.list_items (list_id, user_id, place_name, source_night_id)
                   values ('00000000-0000-4000-b000-000000000d41', '00000000-0000-4000-a000-000000000d41', 'Date night', 'n1')$$,
                 '23505', null, '2: the same night twice on a list is refused');

-- 3. Names and places must be real ----------------------------------------------------
select throws_ok($$insert into public.lists (user_id, name)
                   values ('00000000-0000-4000-a000-000000000d41', '   ')$$,
                 '23514', null, '3: a blank list name is refused');
select throws_ok($$insert into public.lists (user_id, name)
                   values ('00000000-0000-4000-a000-000000000d41', repeat('x', 61))$$,
                 '23514', null, '3: a list name over 60 characters is refused');

-- 4. Nobody else can see or touch a's lists -------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000d42","role":"authenticated"}', true);

select is((select count(*)::int from public.lists), 0, '4: b sees none of a''s lists');
select is((select count(*)::int from public.list_items), 0, '4: b sees none of a''s items');
select throws_ok($$insert into public.lists (user_id, name)
                   values ('00000000-0000-4000-a000-000000000d41', 'Planted')$$,
                 '42501', null, '4: b cannot make a list as a');
select throws_ok($$insert into public.list_items (list_id, user_id, place_name)
                   values ('00000000-0000-4000-b000-000000000d41', '00000000-0000-4000-a000-000000000d42', 'Planted')$$,
                 '42501', null, '4: b cannot drop a row onto a''s list, even under their own id');
select lives_ok($$delete from public.lists$$, '4: b''s delete runs but reaches none of a''s lists');
select lives_ok($$update public.lists set name = 'Hijacked'$$, '4: b''s rename runs but reaches none of a''s lists');

-- 5. Signed out gets nothing ---------------------------------------------------------------
reset role;
set local role anon;
select throws_ok($$select count(*) from public.lists$$, '42501', null, '5: signed out cannot read lists');
reset role;

-- 6. Deleting a list removes its items -----------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000d41","role":"authenticated"}', true);
set local role authenticated;
select is((select name from public.lists where id = '00000000-0000-4000-b000-000000000d41'), 'Next bar crawl',
          '6: a''s list is still there and unrenamed after b tried to delete and rename it');
delete from public.lists where id = '00000000-0000-4000-b000-000000000d41';
select is((select count(*)::int from public.list_items), 0, '6: deleting a list deletes its items');
reset role;

select * from finish();
rollback;
