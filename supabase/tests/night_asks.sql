-- supabase/tests/night_asks.sql
--
-- pgTAP tests for the invite loop's claim rules: public.night_share_links, public.night_asks,
-- night_share_token, ask_to_join_night, my_night_asks and answer_night_ask, as defined by
-- supabase/migrations/20261219200100_night_asks.sql.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/night_asks.sql
-- One transaction: throwaway users, nights and rows, undone by the final ROLLBACK.
--
-- People (fixed uuids, so the script is repeatable)
--   o  Noah, owns night 1 (public, "WV Holiday Bar Crawl") and night 2 (private)
--   s  Sam, tagged on night 1
--   j  Jules, opens the story link and asks
--   a  Ava, asks, then is ignored
--   b  someone o blocked
--   k  Jake, opens an expired link
--   x  someone with no link

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(48);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-0000000a5a01', 'na-o@test.local'),
  ('00000000-0000-4000-a000-0000000a5a02', 'na-s@test.local'),
  ('00000000-0000-4000-a000-0000000a5a03', 'na-j@test.local'),
  ('00000000-0000-4000-a000-0000000a5a04', 'na-a@test.local'),
  ('00000000-0000-4000-a000-0000000a5a05', 'na-b@test.local'),
  ('00000000-0000-4000-a000-0000000a5a06', 'na-k@test.local'),
  ('00000000-0000-4000-a000-0000000a5a07', 'na-x@test.local');

-- users_require_invite refuses a public.users row without an invites row.
insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'ASKS-TEST'
from auth.users u
where u.email like 'na-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-0000000a5a01', 'test_na_noah', 'Noah'),
  ('00000000-0000-4000-a000-0000000a5a02', 'test_na_sam', 'Sam'),
  ('00000000-0000-4000-a000-0000000a5a03', 'test_na_jules', 'Jules Mercer'),
  ('00000000-0000-4000-a000-0000000a5a04', 'test_na_ava', 'Ava'),
  ('00000000-0000-4000-a000-0000000a5a05', 'test_na_blocked', 'Blocked'),
  ('00000000-0000-4000-a000-0000000a5a06', 'test_na_jake', 'Jake'),
  ('00000000-0000-4000-a000-0000000a5a07', 'test_na_x', 'Nobody')
  on conflict (id) do nothing;

insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-0000000a5a01', '00000000-0000-4000-a000-0000000a5a01', 'WV Holiday Bar Crawl', '', '2026-12-19', 'public'),
  ('00000000-0000-4000-b000-0000000a5a02', '00000000-0000-4000-a000-0000000a5a01', 'Quiet one', '', '2026-12-18', 'private'),
  ('00000000-0000-4000-b000-0000000a5a03', '00000000-0000-4000-a000-0000000a5a02', 'Sam''s own', '', '2026-12-17', 'public');

insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id) values
  ('00000000-0000-4000-b000-0000000a5a01', '00000000-0000-4000-a000-0000000a5a02', '00000000-0000-4000-a000-0000000a5a01', null);

insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-0000000a5a01', '00000000-0000-4000-a000-0000000a5a05');

create temp table tok (k text primary key, token text) on commit drop;
grant all on tok to authenticated;
create temp table got (k text primary key, status text, night_id uuid) on commit drop;
grant all on got to authenticated;
create temp table seen (k text, id uuid, night_id uuid, night_title text, asker_id uuid, asker_display_name text, via text) on commit drop;
grant all on seen to authenticated;


-- 1. Shape and grants --------------------------------------------------------------
select has_table('public', 'night_share_links', 'night_share_links exists');
select has_table('public', 'night_asks', 'night_asks exists');
select ok((select relrowsecurity from pg_class where oid = 'public.night_asks'::regclass)
          and (select relrowsecurity from pg_class where oid = 'public.night_share_links'::regclass),
          'RLS is on for both');
select ok(not has_table_privilege('authenticated', 'public.night_asks', 'SELECT')
          and not has_table_privilege('authenticated', 'public.night_asks', 'INSERT')
          and not has_table_privilege('anon', 'public.night_asks', 'SELECT'),
          'nobody reads or writes asks directly: nothing about an asker can show anywhere');
select ok(not has_table_privilege('authenticated', 'public.night_share_links', 'SELECT')
          and not has_table_privilege('anon', 'public.night_share_links', 'SELECT'),
          'nobody reads share tokens directly');
select ok((select bool_and(prosecdef) from pg_proc
           where oid in ('public.night_share_token(uuid, text)'::regprocedure, 'public.ask_to_join_night(text)'::regprocedure,
                         'public.my_night_asks()'::regprocedure, 'public.answer_night_ask(uuid, boolean)'::regprocedure)),
          'all four functions are SECURITY DEFINER');
select ok(has_function_privilege('authenticated', 'public.ask_to_join_night(text)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.ask_to_join_night(text)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.my_night_asks()', 'EXECUTE')
          and not has_function_privilege('anon', 'public.night_share_token(uuid, text)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.answer_night_ask(uuid, boolean)', 'EXECUTE'),
          'authenticated only, never anon');


-- 2. The owner shares (as o) -----------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000a5a01","role":"authenticated"}';

insert into tok select 'story', public.night_share_token('00000000-0000-4000-b000-0000000a5a01', 'story');
insert into tok select 'story2', public.night_share_token('00000000-0000-4000-b000-0000000a5a01', ' STORY ');
insert into tok select 'messages', public.night_share_token('00000000-0000-4000-b000-0000000a5a01', 'messages');
insert into tok select 'link', public.night_share_token('00000000-0000-4000-b000-0000000a5a01', 'link');
insert into tok select 'private', public.night_share_token('00000000-0000-4000-b000-0000000a5a02', 'story');
insert into tok select 'notmine', public.night_share_token('00000000-0000-4000-b000-0000000a5a03', 'story');

select ok((select token ~ '^[0-9a-f]{32}$' from tok where k = 'story'), 'a share token is 32 hex characters');
select is((select token from tok where k = 'story2'), (select token from tok where k = 'story'),
          'sharing again to the story gives the same token');
select isnt((select token from tok where k = 'messages'), (select token from tok where k = 'story'),
            'Messages gets its own token, so Activity can say where an ask came from');
select is((select token from tok where k = 'private'), null, 'a private night has no share token');
select is((select token from tok where k = 'notmine'), null, 'nobody gets a token for someone else''s night');
select throws_ok($$ select public.night_share_token('00000000-0000-4000-b000-0000000a5a01', 'carrier pigeon') $$,
                 '22023', null, 'an unknown share kind is refused');

-- The owner opening their own link.
insert into got select 'own', * from public.ask_to_join_night((select token from tok where k = 'story'));
reset role;
set local request.jwt.claims = '';

select is((select status from got where k = 'own'), 'own', 'the owner can''t ask to join their own night');

-- Expire the link-kind token (as postgres), for Jake below.
update public.night_share_links set expires_at = now() - interval '1 minute'
where token = (select token from tok where k = 'link');


-- 3. Asking --------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated"}';
select throws_ok($$ select * from public.ask_to_join_night('00000000000000000000000000000000') $$,
                 '42501', null, 'a caller with no user id is refused');

-- Jules asks from the story link, twice (once uppercased with spaces): one ask.
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000a5a03","role":"authenticated"}';
insert into got select 'j1', * from public.ask_to_join_night((select token from tok where k = 'story'));
insert into got select 'j2', * from public.ask_to_join_night(upper(' ' || (select token from tok where k = 'story') || ' '));
-- And from the Messages link: still once per night.
insert into got select 'j3', * from public.ask_to_join_night((select token from tok where k = 'messages'));
insert into got select 'jbad', * from public.ask_to_join_night('not a token');
insert into got select 'jnone', * from public.ask_to_join_night('ffffffffffffffffffffffffffffffff');
select throws_ok($$ select * from public.night_asks $$, '42501', null, 'the asker can''t read the asks table');
select is((select count(*)::int from public.my_night_asks()), 0, 'the asker sees no asks (they''re the owner''s)');

-- Sam, tagged already, opens the story link: their spot is theirs.
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000a5a02","role":"authenticated"}';
insert into got select 's1', * from public.ask_to_join_night((select token from tok where k = 'story'));

-- Ava asks.
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000a5a04","role":"authenticated"}';
insert into got select 'a1', * from public.ask_to_join_night((select token from tok where k = 'messages'));

-- Someone the owner blocked.
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000a5a05","role":"authenticated"}';
insert into got select 'b1', * from public.ask_to_join_night((select token from tok where k = 'story'));

-- Jake, from the expired link.
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000a5a06","role":"authenticated"}';
insert into got select 'k1', * from public.ask_to_join_night((select token from tok where k = 'link'));
reset role;
set local request.jwt.claims = '';

select is((select status from got where k = 'j1'), 'asked', 'Jules asks from the story link');
select is((select status from got where k = 'j2'), 'asked', 'asking again reads the same');
select is((select status from got where k = 'j3'), 'asked', 'and from another of the owner''s links too');
select is((select count(*)::int from public.night_asks
           where asker_id = '00000000-0000-4000-a000-0000000a5a03'), 1, 'only once per night');
select is((select via from public.night_asks where asker_id = '00000000-0000-4000-a000-0000000a5a03'), 'story',
          'the ask remembers where it came from');
select is((select status from got where k = 'jbad'), 'invalid', 'a malformed token is invalid');
select is((select status from got where k = 'jnone'), 'invalid', 'an unknown token is invalid');
select is((select status from got where k = 's1'), 'on_night', 'someone tagged claims their spot at once');
select is((select night_id from got where k = 's1'), '00000000-0000-4000-b000-0000000a5a01'::uuid, 'and is told which night');
select is((select count(*)::int from public.night_asks where asker_id = '00000000-0000-4000-a000-0000000a5a02'), 0,
          'and no ask is made for them');
select is((select status from got where k = 'b1'), 'invalid', 'a blocked person reads as an unknown link');
select is((select count(*)::int from public.night_asks where asker_id = '00000000-0000-4000-a000-0000000a5a05'), 0,
          'and nothing is written');
select is((select status from got where k = 'k1'), 'expired', 'an expired link can''t be asked from');
select is((select count(*)::int from public.night_tags
           where night_id = '00000000-0000-4000-b000-0000000a5a01'
             and tagged_user_id in ('00000000-0000-4000-a000-0000000a5a03', '00000000-0000-4000-a000-0000000a5a04')), 0,
          'nothing about an asker is on the night before the owner adds them');


-- 4. The owner's Activity (as o) -------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000a5a01","role":"authenticated"}';
insert into seen select 'before', id, night_id, night_title, asker_id, asker_display_name, via from public.my_night_asks();
reset role;
set local request.jwt.claims = '';

select is((select count(*)::int from seen where k = 'before'), 2, 'the owner sees both asks');
select is((select night_title from seen where k = 'before' and asker_id = '00000000-0000-4000-a000-0000000a5a03'),
          'WV Holiday Bar Crawl', 'with the night''s title');
select is((select asker_display_name from seen where k = 'before' and asker_id = '00000000-0000-4000-a000-0000000a5a03'),
          'Jules Mercer', 'and the asker''s name');

-- Someone else can't answer Jules's ask.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000a5a03","role":"authenticated"}';
select is(public.answer_night_ask((select id from seen where k = 'before' and asker_id = '00000000-0000-4000-a000-0000000a5a03'), true),
          'gone', 'only the owner answers an ask');

-- The owner ignores Ava and adds Jules.
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000a5a01","role":"authenticated"}';
select is(public.answer_night_ask((select id from seen where k = 'before' and asker_id = '00000000-0000-4000-a000-0000000a5a04'), false),
          'ignored', 'Ignore');
select is(public.answer_night_ask((select id from seen where k = 'before' and asker_id = '00000000-0000-4000-a000-0000000a5a03'), true),
          'added', 'Add');
select is(public.answer_night_ask((select id from seen where k = 'before' and asker_id = '00000000-0000-4000-a000-0000000a5a03'), true),
          'gone', 'answering twice does nothing');
select is((select count(*)::int from public.my_night_asks()), 0, 'answered asks leave Activity');

-- Ava asks again after being ignored: the same answer, nothing new.
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000a5a04","role":"authenticated"}';
insert into got select 'a2', * from public.ask_to_join_night((select token from tok where k = 'story'));
reset role;
set local request.jwt.claims = '';

select is((select status from got where k = 'a2'), 'asked', 'an ignored asker is never told');
select is((select status from public.night_asks where asker_id = '00000000-0000-4000-a000-0000000a5a04'), 'ignored',
          'and their ask stays answered (once per night)');
select is((select count(*)::int from public.night_tags
           where night_id = '00000000-0000-4000-b000-0000000a5a01'
             and tagged_user_id = '00000000-0000-4000-a000-0000000a5a03'
             and tagged_by = '00000000-0000-4000-a000-0000000a5a01'
             and stop_id is null), 1, 'Add tags Jules on the whole night, by the owner');
select is((select count(*)::int from public.night_tags
           where tagged_user_id = '00000000-0000-4000-a000-0000000a5a04'), 0, 'Ignore tags nobody');


-- 5. Expiry and privacy ---------------------------------------------------------------------
-- An ask from 8 days ago (as postgres): out of Activity, and Add no longer works.
insert into public.night_asks (id, night_id, owner_id, asker_id, via, created_at) values
  ('00000000-0000-4000-c000-0000000a5a01', '00000000-0000-4000-b000-0000000a5a01',
   '00000000-0000-4000-a000-0000000a5a01', '00000000-0000-4000-a000-0000000a5a07', 'story', now() - interval '8 days');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000a5a01","role":"authenticated"}';
select is((select count(*)::int from public.my_night_asks()), 0, 'an ask older than 7 days isn''t shown');
select is(public.answer_night_ask('00000000-0000-4000-c000-0000000a5a01', true), 'gone', 'and can''t be added');
reset role;
set local request.jwt.claims = '';

select is((select count(*)::int from public.night_tags where tagged_user_id = '00000000-0000-4000-a000-0000000a5a07'), 0,
          'the expired asker isn''t tagged');

-- The night goes private: its links stop working.
update public.nights set visibility = 'private' where id = '00000000-0000-4000-b000-0000000a5a01';
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000a5a06","role":"authenticated"}';
insert into got select 'k2', * from public.ask_to_join_night((select token from tok where k = 'story'));
reset role;
set local request.jwt.claims = '';
select is((select status from got where k = 'k2'), 'invalid', 'a night made private refuses asks');

-- Anon can't ask at all.
set local role anon;
select throws_ok($$ select * from public.ask_to_join_night('00000000000000000000000000000000') $$,
                 '42501', null, 'anon cannot ask');
reset role;

select * from finish();
rollback;
