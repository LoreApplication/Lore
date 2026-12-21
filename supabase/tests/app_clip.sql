-- supabase/tests/app_clip.sql
--
-- pgTAP tests for supabase/migrations/20261220150000_app_clip.sql: clip_takes, clip_night and
-- clip_add_take (the App Clip, docs/app-clip.md). The claim rule: only the person a personal link
-- was made for claims at once; anyone else asks, and nothing about them shows until the owner adds
-- them.
--
-- The ask tests need PR #357's night_share_links, night_asks and ask_to_join_night. Until that
-- migration is applied they're skipped (the plan counts them as skips), and the rest still runs.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there: `supabase test db`, or
-- `pg_prove -d "$DB_URL" supabase/tests/app_clip.sql`. One transaction, rolled back at the end.
--
-- People (fixed uuids).
--   a  owner: night 1 (public, "test_clip_a's Holiday Crawl", 3 stops, one a private place),
--      night 2 (private)
--   b  Sam: claims the personal link a made for "Sam Park"
--   c  Jules: not tagged, asks
--   d  Ava: on Lore, tagged by a (public account)
--   e  blocked by a

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(48);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-00000000c1a0', 'clip-a@test.local'),
  ('00000000-0000-4000-a000-00000000c1b0', 'clip-b@test.local'),
  ('00000000-0000-4000-a000-00000000c1c0', 'clip-c@test.local'),
  ('00000000-0000-4000-a000-00000000c1d0', 'clip-d@test.local'),
  ('00000000-0000-4000-a000-00000000c1e0', 'clip-e@test.local');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'CLIP-TEST'
from auth.users u
where u.email like 'clip-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-00000000c1a0', 'test_clip_a', 'Noah Butler'),
  ('00000000-0000-4000-a000-00000000c1b0', 'test_clip_b', 'Sam Park'),
  ('00000000-0000-4000-a000-00000000c1c0', 'test_clip_c', 'Jules Mercer'),
  ('00000000-0000-4000-a000-00000000c1d0', 'test_clip_d', 'Ava Brooks'),
  ('00000000-0000-4000-a000-00000000c1e0', 'test_clip_e', 'Blocked')
  on conflict (id) do nothing;
update public.users set is_private = false where id = '00000000-0000-4000-a000-00000000c1d0';

insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-00000000c101', '00000000-0000-4000-a000-00000000c1a0', 'test_clip_a''s Holiday Crawl', '', '2026-12-19', 'public'),
  ('00000000-0000-4000-b000-00000000c102', '00000000-0000-4000-a000-00000000c1a0', 'Quiet one', '', '2026-12-18', 'private');

insert into public.stops (night_id, name, category, area, sort_order, time_minutes, place_kind, latitude, longitude) values
  ('00000000-0000-4000-b000-00000000c101', 'Bar Pisellino', 'bar', 'West Village', 0, 1270, 'venue', 40.733, -74.0033),
  ('00000000-0000-4000-b000-00000000c101', 'Dee''s flat', 'other', 'Chelsea', 1, 1330, 'private', null, null),
  ('00000000-0000-4000-b000-00000000c101', 'Smalls', 'bar', 'West Village', 2, 80, 'venue', 40.7344, -74.0027);

insert into public.night_photos (id, night_id, user_id, url) values
  ('00000000-0000-4000-c000-00000000c1f1', '00000000-0000-4000-b000-00000000c101',
   '00000000-0000-4000-a000-00000000c1a0', '00000000-0000-4000-a000-00000000c1a0/00000000-0000-4000-b000-00000000c101/cover.jpg');

insert into public.night_tags (night_id, tagged_user_id, tagged_by) values
  ('00000000-0000-4000-b000-00000000c101', '00000000-0000-4000-a000-00000000c1d0', '00000000-0000-4000-a000-00000000c1a0');

insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-00000000c1a0', '00000000-0000-4000-a000-00000000c1e0');

-- Personal links (pending tags), made as postgres with known tokens.
insert into public.pending_night_tags (id, night_id, inviter_id, display_name, token) values
  ('00000000-0000-4000-d000-00000000c1a1', '00000000-0000-4000-b000-00000000c101', '00000000-0000-4000-a000-00000000c1a0', 'Sam Park', 'aaaa0000aaaa0000aaaa0000aaaa0001'),
  ('00000000-0000-4000-d000-00000000c1a2', '00000000-0000-4000-b000-00000000c101', '00000000-0000-4000-a000-00000000c1a0', 'Dana', 'aaaa0000aaaa0000aaaa0000aaaa0002'),
  ('00000000-0000-4000-d000-00000000c1a3', '00000000-0000-4000-b000-00000000c102', '00000000-0000-4000-a000-00000000c1a0', 'Hana', 'aaaa0000aaaa0000aaaa0000aaaa0003');
insert into public.pending_night_tags (id, night_id, inviter_id, display_name, token, expires_at) values
  ('00000000-0000-4000-d000-00000000c1a4', '00000000-0000-4000-b000-00000000c101', '00000000-0000-4000-a000-00000000c1a0', 'Late', 'aaaa0000aaaa0000aaaa0000aaaa0004', now() - interval '1 minute');


-- 1. Shape and grants ------------------------------------------------------------------
select has_table('public', 'clip_takes', 'clip_takes exists');
select ok((select relrowsecurity from pg_class where oid = 'public.clip_takes'::regclass), 'RLS is on');
select ok(not has_table_privilege('anon', 'public.clip_takes', 'SELECT')
          and not has_table_privilege('authenticated', 'public.clip_takes', 'INSERT')
          and not has_table_privilege('authenticated', 'public.clip_takes', 'UPDATE')
          and not has_table_privilege('authenticated', 'public.clip_takes', 'DELETE'),
          'no anon reads and no direct writes');
select ok(has_function_privilege('service_role', 'public.clip_night(uuid, text, text)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.clip_night(uuid, text, text)', 'EXECUTE')
          and not has_function_privilege('authenticated', 'public.clip_night(uuid, text, text)', 'EXECUTE'),
          'clip_night: service_role only (the clip-night function)');
select ok(has_function_privilege('authenticated', 'public.clip_add_take(uuid, text, text, text, text, boolean)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.clip_add_take(uuid, text, text, text, text, boolean)', 'EXECUTE'),
          'clip_add_take: authenticated only');


-- 2. clip_night (as the service role: no caller) ----------------------------------------------
create temp table n1 as
  select public.clip_night(null, null, 'AAAA0000AAAA0000AAAA0000AAAA0001 ') as j;

select is((select j ->> 'id' from n1), '00000000-0000-4000-b000-00000000c101', 'a personal link opens its night, with no night id');
select is((select j ->> 'title' from n1), 'Holiday Crawl', 'the owner''s username comes out of the title');
select is((select j ->> 'date' from n1), '2026-12-19', 'the date');
select is((select j ->> 'area' from n1), 'West Village', 'the area most stops share, never a private place''s');
select is((select j ->> 'owner_name' from n1), 'Noah', 'the owner''s first name');
select is((select jsonb_array_length(j -> 'stops') from n1), 3, 'every stop');
select is((select j -> 'stops' -> 1 ->> 'name' from n1), '', 'a private place has no name');
select ok((select (j -> 'stops' -> 1 -> 'latitude') = 'null'::jsonb from n1), 'and no coordinates');
select is((select j -> 'stops' -> 2 ->> 'time_minutes' from n1), '80', 'stops in order, with times');
select is((select array(select x ->> 'name' from jsonb_array_elements(j -> 'tagged_new') x) from n1),
          array['Sam', 'Dana'], 'open, unexpired personal links by first name');
select is((select j ->> 'claim_tag_id' from n1), '00000000-0000-4000-d000-00000000c1a1', 'which name the link is for');
select is((select j -> 'on_lore' from n1), '["Ava"]'::jsonb, 'public accounts tagged on it, the owner left out');
select ok((select (j ->> 'can_ask')::boolean from n1), 'a personal link may ask');
select is((select j ->> 'cover_path' from n1),
          '00000000-0000-4000-a000-00000000c1a0/00000000-0000-4000-b000-00000000c101/cover.jpg', 'the owner''s photo as the cover');
select ok(not (select j ? 'score' or j ? 'person' from n1), 'no score, no "who with" text');

select is(public.clip_night('00000000-0000-4000-b000-00000000c101', null, null), null, 'no token opens nothing');
select is(public.clip_night('00000000-0000-4000-b000-00000000c101', null, 'bbbb0000bbbb0000bbbb0000bbbb0001'), null,
          'an unknown token opens nothing');
select is(public.clip_night('00000000-0000-4000-b000-00000000c102', null, 'aaaa0000aaaa0000aaaa0000aaaa0001'), null,
          'a token for another night opens nothing');
select is(public.clip_night(null, null, 'aaaa0000aaaa0000aaaa0000aaaa0003'), null, 'a private night opens nothing');
select is(public.clip_night(null, null, 'aaaa0000aaaa0000aaaa0000aaaa0004'), null, 'an expired link opens nothing');


-- 3. clip_add_take ------------------------------------------------------------------------
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.clip_add_take('00000000-0000-4000-b000-00000000c101', 'loved', null,
                                                'aaaa0000aaaa0000aaaa0000aaaa0001', null, false) $$,
                 '42501', null, 'anon cannot add a take');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000c1b0","role":"authenticated"}';
select throws_ok($$ select public.clip_add_take('00000000-0000-4000-b000-00000000c101', 'amazing', null,
                                                'aaaa0000aaaa0000aaaa0000aaaa0001', null, false) $$,
                 '22023', null, 'only loved, fine or meh');
select is(public.clip_add_take('00000000-0000-4000-b000-00000000c102', 'loved', null,
                               'aaaa0000aaaa0000aaaa0000aaaa0001', null, false), 'invalid',
          'a link for another night claims nothing');
select is(public.clip_add_take('00000000-0000-4000-b000-00000000c101', 'Loved', 'Smalls',
                               'aaaa0000aaaa0000aaaa0000aaaa0001', null, false), 'claimed',
          'Sam claims his spot with his own link');
select is((select gut || '|' || favorite_stop from public.clip_takes), 'loved|Smalls', 'and his take is saved');
select is(public.clip_add_take('00000000-0000-4000-b000-00000000c101', 'fine', 'Nowhere', null, null, false), 'on_night',
          'again, once on the night: on_night');
select is((select coalesce(favorite_stop, '(none)') || '|' || gut from public.clip_takes), '(none)|fine',
          'the take is updated, and a favorite that isn''t a stop is left out');
reset role;
select ok(exists (select 1 from public.night_tags where night_id = '00000000-0000-4000-b000-00000000c101'
                    and tagged_user_id = '00000000-0000-4000-a000-00000000c1b0'), 'Sam is tagged on the night');
select ok((select claimed_by = '00000000-0000-4000-a000-00000000c1b0' from public.pending_night_tags
           where id = '00000000-0000-4000-d000-00000000c1a1'), 'the personal link is used up');
select is((select public.clip_night(null, null, 'aaaa0000aaaa0000aaaa0000aaaa0001') ->> 'claim_tag_id'), null,
          'a used link has nothing left to claim');

-- Jules picks "Sam" with Sam's (now used) link and no ask: nothing to claim.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000c1c0","role":"authenticated"}';
select is(public.clip_add_take('00000000-0000-4000-b000-00000000c101', 'loved', null,
                               'aaaa0000aaaa0000aaaa0000aaaa0001', null, false), 'invalid',
          'someone else can''t claim a used link');
select is((select count(*)::int from public.clip_takes), 0, 'Jules sees no takes but his own, and has none');
-- The owner can't add a take to their own night.
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000c1a0","role":"authenticated"}';
select is(public.clip_add_take('00000000-0000-4000-b000-00000000c101', 'loved', null,
                               'aaaa0000aaaa0000aaaa0000aaaa0002', null, false), 'own', 'the owner''s own night');
-- Someone the owner blocked.
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000c1e0","role":"authenticated"}';
select is(public.clip_add_take('00000000-0000-4000-b000-00000000c101', 'loved', null,
                               'aaaa0000aaaa0000aaaa0000aaaa0002', null, false), 'invalid', 'a block reads as invalid');
reset role;
set local request.jwt.claims = '';


-- 4. Asking (needs #357; skipped without it) --------------------------------------------------
create function pg_temp.ask_tests() returns setof text language plpgsql as $f$
declare
  v_share text := 'cccc0000cccc0000cccc0000cccc0001';
begin
  if to_regclass('public.night_asks') is null or to_regclass('public.night_share_links') is null then
    return next skip('needs 20261219200100_night_asks.sql (PR #357)', 9);
    return;
  end if;
  insert into public.night_share_links (night_id, owner_id, via, token)
  values ('00000000-0000-4000-b000-00000000c101', '00000000-0000-4000-a000-00000000c1a0', 'story', v_share);

  return next ok(public.clip_night('00000000-0000-4000-b000-00000000c101', v_share, null) is not null,
                 'the owner''s share opens the night');
  return next ok((public.clip_night('00000000-0000-4000-b000-00000000c101', v_share, null) ->> 'can_ask')::boolean,
                 'and may ask');
  return next is(public.clip_night('00000000-0000-4000-b000-00000000c102', v_share, null), null,
                 'a share token opens only its own night');

  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-00000000c1c0","role":"authenticated"}', true);
  return next is(public.clip_add_take('00000000-0000-4000-b000-00000000c101', 'loved', 'Smalls', null, v_share, true),
                 'asked', 'Jules asks from the share');
  return next is((select count(*)::int from public.clip_takes), 1, 'his take is saved, for him');
  return next is(public.clip_add_take('00000000-0000-4000-b000-00000000c101', 'meh', null, null, v_share, true),
                 'asked', 'asking again changes nothing but his take');
  -- Picking a tagged name with only a share link is an ask, never a claim.
  return next is(public.clip_add_take('00000000-0000-4000-b000-00000000c101', 'loved', null,
                                      'aaaa0000aaaa0000aaaa0000aaaa0002', v_share, true), 'asked',
                 'an ask with someone else''s personal link claims nothing');
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);

  return next is((select count(*)::int from public.night_asks where night_id = '00000000-0000-4000-b000-00000000c101'
                    and asker_id = '00000000-0000-4000-a000-00000000c1c0'), 1, 'one ask per person per night');
  return next ok(not exists (select 1 from public.night_tags where night_id = '00000000-0000-4000-b000-00000000c101'
                               and tagged_user_id = '00000000-0000-4000-a000-00000000c1c0')
                 and (select claimed_at is null from public.pending_night_tags where id = '00000000-0000-4000-d000-00000000c1a2'),
                 'Jules is not on the night, and Dana''s spot is still open, until the owner adds him');
end
$f$;
select * from pg_temp.ask_tests();

select * from finish();
rollback;
