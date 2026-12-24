-- supabase/tests/night_asks_only_me.sql
--
-- pgTAP tests for supabase/migrations/20261224130000_night_asks_only_me.sql: an ask on a night
-- switched to "Only me" (private) leaves Activity, and answering it is 'gone' and tags nobody.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there: `supabase test db`. One transaction, rolled back at the end.
--
-- People: o Noah owns night 1 (asks from j Jules and a Ava) and night 2 (ask from a Ava).

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(16);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-00000000de01', 'omo-o@test.local'),
  ('00000000-0000-4000-a000-00000000de02', 'omo-j@test.local'),
  ('00000000-0000-4000-a000-00000000de03', 'omo-a@test.local');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'OMO-TEST'
from auth.users u
where u.email like 'omo-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-00000000de01', 'test_omo_noah', 'Noah'),
  ('00000000-0000-4000-a000-00000000de02', 'test_omo_jules', 'Jules'),
  ('00000000-0000-4000-a000-00000000de03', 'test_omo_ava', 'Ava')
  on conflict (id) do nothing;

insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-00000000de01', '00000000-0000-4000-a000-00000000de01', 'Night one', '', '2026-12-20', 'public'),
  ('00000000-0000-4000-b000-00000000de02', '00000000-0000-4000-a000-00000000de01', 'Night two', '', '2026-12-21', 'public');

insert into public.night_asks (id, night_id, owner_id, asker_id, via) values
  ('00000000-0000-4000-c000-00000000de01', '00000000-0000-4000-b000-00000000de01',
   '00000000-0000-4000-a000-00000000de01', '00000000-0000-4000-a000-00000000de02', 'story'),
  ('00000000-0000-4000-c000-00000000de02', '00000000-0000-4000-b000-00000000de01',
   '00000000-0000-4000-a000-00000000de01', '00000000-0000-4000-a000-00000000de03', 'link'),
  ('00000000-0000-4000-c000-00000000de03', '00000000-0000-4000-b000-00000000de02',
   '00000000-0000-4000-a000-00000000de01', '00000000-0000-4000-a000-00000000de03', 'messages');

-- Shape and grants, as before ------------------------------------------------------------------
select ok((select p.prosecdef from pg_proc p where p.oid = 'public.my_night_asks()'::regprocedure)
          and (select p.prosecdef from pg_proc p where p.oid = 'public.answer_night_ask(uuid, boolean)'::regprocedure),
          'both are SECURITY DEFINER');
select ok(not has_function_privilege('anon', 'public.my_night_asks()', 'EXECUTE')
          and not has_function_privilege('anon', 'public.answer_night_ask(uuid, boolean)', 'EXECUTE')
          and has_function_privilege('authenticated', 'public.my_night_asks()', 'EXECUTE')
          and has_function_privilege('authenticated', 'public.answer_night_ask(uuid, boolean)', 'EXECUTE'),
          'authenticated only, never anon');

-- Both nights public: all three asks show ------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000de01","role":"authenticated"}';
select is((select count(*)::int from public.my_night_asks()), 3, 'the owner sees all three asks while both nights are public');
reset role;

-- Night one becomes "Only me" ------------------------------------------------------------------
update public.nights set visibility = 'private' where id = '00000000-0000-4000-b000-00000000de01';

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000de01","role":"authenticated"}';
select is((select count(*)::int from public.my_night_asks()), 1, 'asks on the "Only me" night leave Activity');
select is((select night_id from public.my_night_asks()), '00000000-0000-4000-b000-00000000de02'::uuid,
          'the ask on the other, public night still shows');
select is(public.answer_night_ask('00000000-0000-4000-c000-00000000de01', true), 'gone',
          'Add on an ask on the "Only me" night is gone');
select is(public.answer_night_ask('00000000-0000-4000-c000-00000000de02', false), 'gone',
          'Ignore on an ask on the "Only me" night is gone too');
reset role;

select is((select count(*)::int from public.night_tags
           where night_id = '00000000-0000-4000-b000-00000000de01'), 0,
          'nobody was tagged onto the "Only me" night');
select is((select string_agg(status, ',' order by id) from public.night_asks
           where night_id = '00000000-0000-4000-b000-00000000de01'), 'pending,pending',
          'both asks on it stay pending, nothing written');

-- Someone else still cannot answer it, and gets the same 'gone' -------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000de02","role":"authenticated"}';
select is(public.answer_night_ask('00000000-0000-4000-c000-00000000de01', true), 'gone', 'only the owner answers an ask');
reset role;

-- Night one is public again: its asks come back, and Add works as before -----------------------
update public.nights set visibility = 'public' where id = '00000000-0000-4000-b000-00000000de01';

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000de01","role":"authenticated"}';
select is((select count(*)::int from public.my_night_asks()), 3, 'made public again, the asks are back in Activity');
select is(public.answer_night_ask('00000000-0000-4000-c000-00000000de01', true), 'added', 'Add on a public night still adds');
select is(public.answer_night_ask('00000000-0000-4000-c000-00000000de02', false), 'ignored', 'Ignore on a public night still ignores');
reset role;

select is((select count(*)::int from public.night_tags
           where night_id = '00000000-0000-4000-b000-00000000de01'
             and tagged_user_id = '00000000-0000-4000-a000-00000000de02'), 1, 'Jules is tagged on night one');

-- The other night made "Only me" hides its ask, and Add there is gone -------------------------
update public.nights set visibility = 'private' where id = '00000000-0000-4000-b000-00000000de02';

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000de01","role":"authenticated"}';
select is((select count(*)::int from public.my_night_asks()), 0, 'night two made "Only me": its ask leaves Activity');
select is(public.answer_night_ask('00000000-0000-4000-c000-00000000de03', true), 'gone', 'and Add on it is gone');
reset role;

select is((select count(*)::int from public.night_tags
           where night_id = '00000000-0000-4000-b000-00000000de02'), 0, 'nobody was tagged onto night two');

select * from finish();
rollback;
