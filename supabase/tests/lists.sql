-- supabase/tests/lists.sql
--
-- pgTAP tests for supabase/migrations/20261217150000_lists.sql (Lists v2): lists and list_items are
-- owner-only, a list can't be filled by someone else, names and places are unique per list, the
-- size limits hold (50 lists, 500 items, including moving an item into a full list), the client
-- roles hold only the privileges they need, and deleting a list removes its items.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/lists.sql
-- One transaction with throwaway users; the final ROLLBACK undoes everything.
--
-- People: a owns lists, b is another signed-in person, c fills lists up to the limits.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(57);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-000000000d41', 'lists-a@test.local'),
  ('00000000-0000-4000-a000-000000000d42', 'lists-b@test.local'),
  ('00000000-0000-4000-a000-000000000d43', 'lists-c@test.local');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'LISTS-TEST'
from auth.users u
where u.email like 'lists-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-000000000d41', 'test_lists_a', 'A'),
  ('00000000-0000-4000-a000-000000000d42', 'test_lists_b', 'B'),
  ('00000000-0000-4000-a000-000000000d43', 'test_lists_c', 'C')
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

-- 7. Privileges: only the four commands, only for signed-in people ----------------------------
-- TRUNCATE ignores RLS and would wipe every user's rows (see 20261209080000_live_security_fixes.sql).
select ok(not has_table_privilege('authenticated', 'public.lists', 'TRUNCATE'),
          '7: authenticated cannot TRUNCATE lists');
select ok(not has_table_privilege('authenticated', 'public.lists', 'TRIGGER'),
          '7: authenticated cannot add triggers to lists');
select ok(not has_table_privilege('authenticated', 'public.lists', 'REFERENCES'),
          '7: authenticated has no REFERENCES on lists');
select ok(not has_table_privilege('authenticated', 'public.list_items', 'TRUNCATE'),
          '7: authenticated cannot TRUNCATE list_items');
select ok(not has_table_privilege('authenticated', 'public.list_items', 'TRIGGER'),
          '7: authenticated cannot add triggers to list_items');
select ok(not has_table_privilege('authenticated', 'public.list_items', 'REFERENCES'),
          '7: authenticated has no REFERENCES on list_items');
select ok(has_table_privilege('authenticated', 'public.lists', 'SELECT')
          and has_table_privilege('authenticated', 'public.lists', 'INSERT')
          and has_table_privilege('authenticated', 'public.lists', 'UPDATE')
          and has_table_privilege('authenticated', 'public.lists', 'DELETE'),
          '7: authenticated can select, insert, update and delete lists (RLS decides which rows)');
select ok(has_table_privilege('authenticated', 'public.list_items', 'SELECT')
          and has_table_privilege('authenticated', 'public.list_items', 'INSERT')
          and has_table_privilege('authenticated', 'public.list_items', 'UPDATE')
          and has_table_privilege('authenticated', 'public.list_items', 'DELETE'),
          '7: authenticated can select, insert, update and delete list_items (RLS decides which rows)');
-- With a comma list has_table_privilege is true when ANY of them is held, so "not" means none.
select ok(not has_table_privilege('anon', 'public.lists',
                                  'SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER'),
          '7: anon has no privilege at all on lists');
select ok(not has_table_privilege('anon', 'public.list_items',
                                  'SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER'),
          '7: anon has no privilege at all on list_items');
select ok(not has_function_privilege('authenticated', 'lore_private.lists_enforce_limits()', 'EXECUTE')
          and not has_function_privilege('anon', 'lore_private.lists_enforce_limits()', 'EXECUTE'),
          '7: the limits trigger function cannot be called by the client roles');
select is((select count(*)::int from pg_constraint
           where contype = 'f' and confrelid = 'public.users'::regclass and confdeltype = 'c'
             and conrelid in ('public.lists'::regclass, 'public.list_items'::regclass)),
          2, '7: deleting a user deletes their lists and their items');

-- c's lists: one that will be full ("Full list"), one to move items from, and 48 more, made as
-- postgres. b gets one list so c can try to move an item onto it.
insert into public.lists (id, user_id, name) values
  ('00000000-0000-4000-b000-000000000d43', '00000000-0000-4000-a000-000000000d43', 'Full list'),
  ('00000000-0000-4000-b000-000000000d44', '00000000-0000-4000-a000-000000000d43', 'Second list'),
  ('00000000-0000-4000-b000-000000000d45', '00000000-0000-4000-a000-000000000d42', 'B list');
insert into public.lists (user_id, name)
select '00000000-0000-4000-a000-000000000d43', 'List ' || g from generate_series(1, 48) g;

-- 8. 50 lists per person ---------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000d43","role":"authenticated"}', true);
set local role authenticated;

select is((select count(*)::int from public.lists), 50, '8: c has 50 lists');
select throws_ok($$insert into public.lists (user_id, name)
                   values ('00000000-0000-4000-a000-000000000d43', 'One too many')$$,
                 '23514', 'You can keep up to 50 lists.', '8: a 51st list is refused');
delete from public.lists where user_id = '00000000-0000-4000-a000-000000000d43' and name = 'List 48';
select lives_ok($$insert into public.lists (user_id, name)
                  values ('00000000-0000-4000-a000-000000000d43', 'One more')$$,
                '8: after deleting a list, c can make another');
reset role;

-- 9. 500 items per list, on insert and on move ---------------------------------------------------
insert into public.list_items (list_id, user_id, place_name)
select '00000000-0000-4000-b000-000000000d43', '00000000-0000-4000-a000-000000000d43', 'Place ' || g
from generate_series(1, 500) g;
insert into public.list_items (id, list_id, user_id, place_name) values
  ('00000000-0000-4000-c000-000000000d41', '00000000-0000-4000-b000-000000000d44',
   '00000000-0000-4000-a000-000000000d43', 'Mover one'),
  ('00000000-0000-4000-c000-000000000d42', '00000000-0000-4000-b000-000000000d44',
   '00000000-0000-4000-a000-000000000d43', 'Mover two');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000d43","role":"authenticated"}', true);
set local role authenticated;

select is((select count(*)::int from public.list_items where list_id = '00000000-0000-4000-b000-000000000d43'),
          500, '9: the full list holds 500 places');
select throws_ok($$insert into public.list_items (list_id, user_id, place_name)
                   values ('00000000-0000-4000-b000-000000000d43', '00000000-0000-4000-a000-000000000d43', 'Place 501')$$,
                 '23514', 'A list can hold up to 500 places.', '9: a 501st place is refused');
select throws_ok($$update public.list_items set list_id = '00000000-0000-4000-b000-000000000d43'
                   where id = '00000000-0000-4000-c000-000000000d41'$$,
                 '23514', 'A list can hold up to 500 places.',
                 '9: moving an item into a full list is refused');
select is((select list_id::text from public.list_items where id = '00000000-0000-4000-c000-000000000d41'),
          '00000000-0000-4000-b000-000000000d44', '9: the refused item is still on its old list');
select lives_ok($$update public.list_items set place_name = 'Place 1 renamed'
                  where list_id = '00000000-0000-4000-b000-000000000d43' and place_name = 'Place 1'$$,
                '9: items on a full list can still be edited');
select lives_ok($$update public.list_items set list_id = '00000000-0000-4000-b000-000000000d43'
                  where list_id = '00000000-0000-4000-b000-000000000d43' and place_name = 'Place 2'$$,
                '9: setting list_id to the list it is already on is not a move');
delete from public.list_items
where list_id = '00000000-0000-4000-b000-000000000d43' and place_name = 'Place 500';
select throws_ok($$update public.list_items set list_id = '00000000-0000-4000-b000-000000000d43'
                   where list_id = '00000000-0000-4000-b000-000000000d44'$$,
                 '23514', 'A list can hold up to 500 places.',
                 '9: moving two items into a list with room for one is refused');
select lives_ok($$update public.list_items set list_id = '00000000-0000-4000-b000-000000000d43'
                  where id = '00000000-0000-4000-c000-000000000d41'$$,
                '9: moving one item into a list with room for one works');
select is((select count(*)::int from public.list_items where list_id = '00000000-0000-4000-b000-000000000d43'),
          500, '9: the list is back at exactly 500 places');

-- 10. The owner can't hand rows to someone else, and places must be real -----------------------
select throws_ok($$update public.list_items set list_id = '00000000-0000-4000-b000-000000000d45'
                   where id = '00000000-0000-4000-c000-000000000d42'$$,
                 '42501', null, '10: c cannot move an item onto b''s list');
select throws_ok($$update public.list_items set user_id = '00000000-0000-4000-a000-000000000d42'
                   where id = '00000000-0000-4000-c000-000000000d42'$$,
                 '42501', null, '10: c cannot give an item to b');
select throws_ok($$update public.lists set user_id = '00000000-0000-4000-a000-000000000d42'
                   where id = '00000000-0000-4000-b000-000000000d44'$$,
                 '42501', null, '10: c cannot give a list to b');
select throws_ok($$insert into public.list_items (list_id, user_id, place_name)
                   values ('00000000-0000-4000-b000-000000000d44', '00000000-0000-4000-a000-000000000d43', '   ')$$,
                 '23514', null, '10: a blank place name is refused');
select throws_ok($$insert into public.list_items (list_id, user_id, place_name)
                   values ('00000000-0000-4000-b000-000000000d44', '00000000-0000-4000-a000-000000000d43', repeat('x', 201))$$,
                 '23514', null, '10: a place name over 200 characters is refused');
select throws_ok($$insert into public.list_items (list_id, user_id, place_name, lat, lng)
                   values ('00000000-0000-4000-b000-000000000d44', '00000000-0000-4000-a000-000000000d43', 'Far north', 91, 0)$$,
                 '23514', null, '10: a latitude past 90 is refused');
select throws_ok($$insert into public.list_items (list_id, user_id, place_name, place_id)
                   values ('00000000-0000-4000-b000-000000000d44', '00000000-0000-4000-a000-000000000d43', 'Long id', repeat('x', 301))$$,
                 '23514', null, '10: a place id over 300 characters is refused');

-- 11. Nobody else can change or remove c's items ------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000d42","role":"authenticated"}', true);
select lives_ok($$update public.list_items set place_name = 'Hijacked'$$,
                '11: b''s edit runs but reaches none of c''s items');
select lives_ok($$delete from public.list_items$$, '11: b''s delete runs but reaches none of c''s items');
reset role;
select is((select count(*)::int from public.list_items
           where user_id = '00000000-0000-4000-a000-000000000d43' and place_name <> 'Hijacked'),
          501, '11: all 501 of c''s items are still there, unedited');

-- 12. Signed out gets no items either -------------------------------------------------------------
set local role anon;
select throws_ok($$select count(*) from public.list_items$$, '42501', null, '12: signed out cannot read list items');
reset role;

select * from finish();
rollback;
