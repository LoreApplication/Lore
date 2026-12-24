-- supabase/tests/ask_on_friends_night.sql
--
-- pgTAP tests for supabase/migrations/20261223140000_ask_on_friends_night.sql: who may ask to be
-- added to a friend's night from Activity, and who may not.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there: `supabase test db`. One transaction, rolled back at the end.
--
-- People: s Sam owns the nights. n Noah: Sam follows him, he follows Sam. t Jess: tagged on night 1.
-- x follows Sam, but Sam doesn't know them. p Jake: Sam tagged him before, no follow back.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(18);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-0000000afa01', 'afn-s@test.local'),
  ('00000000-0000-4000-a000-0000000afa02', 'afn-n@test.local'),
  ('00000000-0000-4000-a000-0000000afa03', 'afn-t@test.local'),
  ('00000000-0000-4000-a000-0000000afa04', 'afn-x@test.local'),
  ('00000000-0000-4000-a000-0000000afa05', 'afn-p@test.local');
insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'AFN-TEST'
from auth.users u
where u.email like 'afn-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);
insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-0000000afa01', 'test_afn_sam', 'Sam'),
  ('00000000-0000-4000-a000-0000000afa02', 'test_afn_noah', 'Noah'),
  ('00000000-0000-4000-a000-0000000afa03', 'test_afn_jess', 'Jess'),
  ('00000000-0000-4000-a000-0000000afa04', 'test_afn_x', 'Nobody'),
  ('00000000-0000-4000-a000-0000000afa05', 'test_afn_jake', 'Jake')
  on conflict (id) do nothing;
insert into public.follows (follower_id, following_id) values
  ('00000000-0000-4000-a000-0000000afa02', '00000000-0000-4000-a000-0000000afa01'),
  ('00000000-0000-4000-a000-0000000afa01', '00000000-0000-4000-a000-0000000afa02'),
  ('00000000-0000-4000-a000-0000000afa03', '00000000-0000-4000-a000-0000000afa01'),
  ('00000000-0000-4000-a000-0000000afa04', '00000000-0000-4000-a000-0000000afa01'),
  ('00000000-0000-4000-a000-0000000afa05', '00000000-0000-4000-a000-0000000afa01');
insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-0000000afa01', '00000000-0000-4000-a000-0000000afa01', 'Dante', '', '2026-12-19', 'public'),
  ('00000000-0000-4000-b000-0000000afa02', '00000000-0000-4000-a000-0000000afa01', 'Quiet one', '', '2026-12-18', 'private'),
  ('00000000-0000-4000-b000-0000000afa03', '00000000-0000-4000-a000-0000000afa01', 'Smalls', '', '2026-12-17', 'public');
insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id) values
  ('00000000-0000-4000-b000-0000000afa01', '00000000-0000-4000-a000-0000000afa03', '00000000-0000-4000-a000-0000000afa01', null),
  ('00000000-0000-4000-b000-0000000afa03', '00000000-0000-4000-a000-0000000afa05', '00000000-0000-4000-a000-0000000afa01', null);

select ok(not has_function_privilege('anon', 'public.night_ask_openings(uuid[])', 'EXECUTE')
          and not has_function_privilege('anon', 'public.ask_on_friends_night(uuid)', 'EXECUTE')
          and not has_function_privilege('authenticated', 'lore_private.can_ask_on_night(uuid)', 'EXECUTE'),
          'signed-in callers only, and the rule itself isn''t callable');

-- Noah, whom Sam follows --------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000afa02","role":"authenticated"}';
select results_eq($$select x from public.night_ask_openings(array[
    '00000000-0000-4000-b000-0000000afa01', '00000000-0000-4000-b000-0000000afa02',
    '00000000-0000-4000-b000-0000000afaff']::uuid[]) x$$,
  $$values ('00000000-0000-4000-b000-0000000afa01'::uuid)$$, 'the public night only: not the private one, nor one that isn''t there');
select is(public.ask_on_friends_night('00000000-0000-4000-b000-0000000afa02'), 'invalid', 'a private night can''t be asked about');
select is(public.ask_on_friends_night('00000000-0000-4000-b000-0000000afaff'), 'invalid', 'and reads the same as no night at all');
select is(public.ask_on_friends_night('00000000-0000-4000-b000-0000000afa01'), 'asked', 'a friend asks');
select is(public.ask_on_friends_night('00000000-0000-4000-b000-0000000afa01'), 'asked', 'asking again says the same');
select is((select count(*)::int from public.night_ask_openings(array['00000000-0000-4000-b000-0000000afa01']::uuid[])), 0,
          'and the question is over');

-- Jess is tagged; x is a stranger to Sam; Jake was tagged by Sam before ------------------------
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000afa03","role":"authenticated"}';
select is(public.ask_on_friends_night('00000000-0000-4000-b000-0000000afa01'), 'on_night', 'someone tagged needn''t ask');
select is((select count(*)::int from public.night_ask_openings(array['00000000-0000-4000-b000-0000000afa01']::uuid[])), 0,
          'and isn''t offered it');
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000afa04","role":"authenticated"}';
select is(public.ask_on_friends_night('00000000-0000-4000-b000-0000000afa01'), 'invalid', 'following someone isn''t enough to ask');
select is((select count(*)::int from public.night_ask_openings(array['00000000-0000-4000-b000-0000000afa01']::uuid[])), 0,
          'and a stranger isn''t offered it');
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000afa05","role":"authenticated"}';
select is((select count(*)::int from public.night_ask_openings(array['00000000-0000-4000-b000-0000000afa01']::uuid[])), 1,
          'someone the owner has tagged before may ask');

-- Sam sees one ask, and an Ignore is never told -------------------------------------------------
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000afa01","role":"authenticated"}';
select is(public.ask_on_friends_night('00000000-0000-4000-b000-0000000afa01'), 'own', 'the owner can''t ask');
create temp table ask on commit drop as select * from public.my_night_asks();
select is((select string_agg(asker_username || '|' || coalesce(via, 'none'), ',') from ask), 'test_afn_noah|none',
          'the owner has the one ask, from no link');
select is(public.answer_night_ask((select id from ask), false), 'ignored', 'and ignores it');
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000afa02","role":"authenticated"}';
select is(public.ask_on_friends_night('00000000-0000-4000-b000-0000000afa01'), 'asked', 'the asker is told nothing of it');
reset role;

select is((select count(*)::int from public.night_tags where night_id = '00000000-0000-4000-b000-0000000afa01'), 1,
          'nobody was added to the night');

-- A block ends it.
insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-0000000afa01', '00000000-0000-4000-a000-0000000afa05');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000afa05","role":"authenticated"}';
select is(public.ask_on_friends_night('00000000-0000-4000-b000-0000000afa01'), 'invalid', 'a block reads like any other no');
reset role;

select * from finish();
rollback;
