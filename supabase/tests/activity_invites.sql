-- supabase/tests/activity_invites.sql
--
-- pgTAP tests for supabase/migrations/20261229140000_activity_invites.sql: "Sam joined from your invite"
-- and "Sam gave their take on WV Holiday Bar Crawl" in my_activity. The rest of my_activity is in
-- my_activity.sql, activity_replies.sql and numbers_and_homes.sql. Never live: a local stack or a branch
-- DB, as postgres (`supabase test db`). One transaction, undone by the final ROLLBACK.
--
-- People: pg_temp.u(n) = 00000000-0000-4000-a000-000000e7XXXX.
--   1 Ava  the caller: her code, her night          2 Sam  signs up with Ava's code
--   3 Jo   claims the spot Ava saved, then joins    4 Kit  was on Lore already, claims a spot
--   5 Lou  joined with Ava's code, then blocked her 6 Mo   asked to be on Ava's night, not added yet
--   7 Ned  joined with Bea's code, claims Ava's spot 8 Bea  another inviter
--   9 Pip  used Ava's code and never made a profile

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(27);

create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000e7' || lpad(n::text, 4, '0'))::uuid $$;
create function pg_temp.be(n integer) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(n), 'role', 'authenticated')::text, true) $$;
-- "joined:2 take:6": the caller's rows of the two new kinds, by person, newest first.
create function pg_temp.rows(p_kind text) returns text language sql as $$
  select coalesce(string_agg(a.kind || ':' || right(a.actor_id::text, 1), ' ' order by a.created_at desc, a.id), '-')
  from public.my_activity() a where a.kind = any (string_to_array(p_kind, ',')) $$;

insert into auth.users (id, email) select pg_temp.u(n), 'inv-' || n || '@test.local' from generate_series(1, 9) n;
insert into public.users (id, username, display_name, created_at)
select pg_temp.u(n), 'test_inv_' || n, (array['Ava', null, null, 'Kit', null, 'Mo', null, 'Bea'])[n], now() - interval '40 days'
from unnest(array[1, 4, 6, 8]) n;
update public.users set invite_code = 'INVAVACODE' where id = pg_temp.u(1);
update public.users set invite_code = 'INVBEACODE' where id = pg_temp.u(8);

insert into public.nights (id, user_id, title, person, date, visibility, created_at) values
  ('00000000-0000-4000-b000-00000000e701', pg_temp.u(1), 'WV Holiday Bar Crawl', '', '2026-12-19', 'public', now() - interval '3 days');
insert into public.stops (night_id, name, category, sort_order, time_minutes, place_kind) values
  ('00000000-0000-4000-b000-00000000e701', 'Dante', 'drinks', 0, 1200, 'venue');
-- The spots Ava saved, two days ago, for Jo, Kit and Ned.
insert into public.pending_night_tags (id, night_id, inviter_id, display_name, token, created_at) values
  ('00000000-0000-4000-d000-00000000e703', '00000000-0000-4000-b000-00000000e701', pg_temp.u(1), 'Jo',  'abcd0000abcd0000abcd0000abcde703', now() - interval '2 days'),
  ('00000000-0000-4000-d000-00000000e704', '00000000-0000-4000-b000-00000000e701', pg_temp.u(1), 'Kit', 'abcd0000abcd0000abcd0000abcde704', now() - interval '2 days'),
  ('00000000-0000-4000-d000-00000000e707', '00000000-0000-4000-b000-00000000e701', pg_temp.u(1), 'Ned', 'abcd0000abcd0000abcd0000abcde707', now() - interval '2 days');

set local role authenticated;
select pg_temp.be(1);
select is(pg_temp.rows('joined,take'), '-', 'nothing yet');

-- 1. Signing up with your code -------------------------------------------------------------------
select pg_temp.be(2);
select is(public.redeem_invite('INVAVACODE'), true, 'join: Sam uses Ava''s code');
select pg_temp.be(1);
select is(pg_temp.rows('joined'), '-', 'join: not before Sam has a profile');
select pg_temp.be(2);
insert into public.users (id, username) values (pg_temp.u(2), 'test_inv_2');
select pg_temp.be(9);
select is(public.redeem_invite('INVAVACODE'), true, 'join: Pip uses it too and stops there');
select pg_temp.be(1);
select results_eq(
  $$select id, actor_username, night_id, night_owner_id, night_title, detail from public.my_activity() where kind = 'joined'$$,
  $$values ('joined:' || pg_temp.u(2), 'test_inv_2', null::uuid, null::uuid, null::text, null::text)$$,
  'join: one row, who and nothing else');
select is(pg_temp.rows('follower'), 'follower:2', 'join: the follow row 1.0 shows is still sent');
select pg_temp.be(2);
select is(pg_temp.rows('joined,take'), '-', 'join: Sam is told nothing about it');
select pg_temp.be(8);
select is(pg_temp.rows('joined'), '-', 'join: nor is anyone else');

-- 2. Claiming a spot you saved -------------------------------------------------------------------
reset role;
insert into public.users (id, username, display_name, created_at) values
  (pg_temp.u(3), 'test_inv_3', 'Jo', now() - interval '1 hour'),
  (pg_temp.u(5), 'test_inv_5', 'Lou', now() - interval '1 hour');
insert into public.invites (invitee_id, inviter_id, code_used) values
  (pg_temp.u(7), pg_temp.u(8), 'INVBEACODE'), (pg_temp.u(5), pg_temp.u(1), 'INVAVACODE');
insert into public.users (id, username, display_name, created_at) values (pg_temp.u(7), 'test_inv_7', 'Ned', now() - interval '1 hour');
set local role authenticated;
select pg_temp.be(3);
select is((select status from public.claim_pending_night_tag('abcd0000abcd0000abcd0000abcde703')), 'claimed', 'claim: Jo, new, takes the spot');
select pg_temp.be(4);
select is((select status from public.claim_pending_night_tag('abcd0000abcd0000abcd0000abcde704')), 'claimed', 'claim: Kit, here for a month, takes one');
select pg_temp.be(7);
select is((select status from public.claim_pending_night_tag('abcd0000abcd0000abcd0000abcde707')), 'claimed', 'claim: Ned, who came with Bea''s code, takes one');
select pg_temp.be(1);
select is(pg_temp.rows('joined'), 'joined:2 joined:3 joined:5', 'claim: Jo joined from it. Kit was here already; Ned is Bea''s');
select pg_temp.be(8);
select is(pg_temp.rows('joined'), 'joined:7', 'claim: Bea is told about Ned');
reset role;
update public.users set created_at = now() - interval '9 days' where id = pg_temp.u(3);
update public.pending_night_tags set created_at = now() - interval '10 days' where id = '00000000-0000-4000-d000-00000000e703';
set local role authenticated;
select pg_temp.be(1);
select is(pg_temp.rows('joined'), 'joined:2 joined:5', 'claim: an account more than a week old at the claim didn''t join from it');
reset role;
update public.users set created_at = now() - interval '1 hour' where id = pg_temp.u(3);
-- Both ways at once is one row.
insert into public.invites (invitee_id, inviter_id, code_used, created_at) values (pg_temp.u(3), pg_temp.u(1), 'INVAVACODE', now() - interval '1 hour');
set local role authenticated;
select pg_temp.be(1);
select is((select count(*)::int from public.my_activity() where kind = 'joined' and actor_id = pg_temp.u(3)), 1, 'claim: the code and a spot together are one row');

-- 3. Blocks ----------------------------------------------------------------------------------------
select pg_temp.be(5);
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(5), pg_temp.u(1));
select pg_temp.be(1);
select is(pg_temp.rows('joined'), 'joined:2 joined:3', 'block: Lou blocked Ava, and the row goes');
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(1), pg_temp.u(2));
select is(pg_temp.rows('joined'), 'joined:3', 'block: Ava blocks Sam, and his goes');
delete from public.blocks where blocker_id = pg_temp.u(1);

-- 4. Takes -------------------------------------------------------------------------------------------
reset role;
insert into public.night_tags (night_id, tagged_user_id, tagged_by, created_at) values
  ('00000000-0000-4000-b000-00000000e701', pg_temp.u(2), pg_temp.u(1), now() - interval '50 minutes');
-- Mo asked to be on the night and gave a take while waiting. Sam's is a Meh; Ava's own is hers.
insert into public.night_asks (night_id, owner_id, asker_id) values ('00000000-0000-4000-b000-00000000e701', pg_temp.u(1), pg_temp.u(6));
insert into public.clip_takes (night_id, user_id, gut, favorite_stop, created_at) values
  ('00000000-0000-4000-b000-00000000e701', pg_temp.u(2), 'meh', 'Dante', now() - interval '20 minutes'),
  ('00000000-0000-4000-b000-00000000e701', pg_temp.u(6), 'fine', 'Dante', now() - interval '30 minutes'),
  ('00000000-0000-4000-b000-00000000e701', pg_temp.u(1), 'loved', 'Dante', now() - interval '10 minutes');
set local role authenticated;
select pg_temp.be(1);
select results_eq(
  $$select id, actor_username, night_id, night_owner_id, night_title, detail from public.my_activity() where kind = 'take'$$,
  $$values ('take:00000000-0000-4000-b000-00000000e701:' || pg_temp.u(2), 'test_inv_2',
            '00000000-0000-4000-b000-00000000e701'::uuid, pg_temp.u(1), 'WV Holiday Bar Crawl', null::text)$$,
  'take: Sam''s, on Ava''s night. Not her own, not Mo''s while Mo waits');
select ok((select string_agg(a::text, '') from public.my_activity() a where a.kind = 'take') !~* 'meh|fine|loved|dante',
  'take: never which take, nor the favorite stop');
select is((select created_at from public.my_activity() where kind = 'take'), now() - interval '20 minutes', 'take: dated when it was given');
select pg_temp.be(2);
select is(pg_temp.rows('take'), '-', 'take: only the night''s owner is told');
reset role;
update public.clip_takes set gut = 'loved', updated_at = now() where user_id = pg_temp.u(2);
set local role authenticated;
select pg_temp.be(1);
select is((select id || ' ' || created_at from public.my_activity() where kind = 'take'),
  'take:00000000-0000-4000-b000-00000000e701:' || pg_temp.u(2) || ' ' || (now() - interval '20 minutes'),
  'take: a changed one is the same row at the same time');
reset role;
insert into public.night_tags (night_id, tagged_user_id, tagged_by) values ('00000000-0000-4000-b000-00000000e701', pg_temp.u(6), pg_temp.u(1));
set local role authenticated;
select is(pg_temp.rows('take'), 'take:6 take:2', 'take: Ava adds Mo, and Mo''s shows from then');
select is((select created_at from public.my_activity() where kind = 'take' and actor_id = pg_temp.u(6)), now(), 'take: dated when Ava could first see it');
select pg_temp.be(6);
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(6), pg_temp.u(1));
select pg_temp.be(1);
select is(pg_temp.rows('take'), 'take:2', 'take: never across a block');
reset role;
delete from public.night_tags where night_id = '00000000-0000-4000-b000-00000000e701' and tagged_user_id = pg_temp.u(2);
set local role authenticated;
select is(pg_temp.rows('take'), '-', 'take: taken off the night, the row goes');

-- 5. Signed out --------------------------------------------------------------------------------------
reset role;
select set_config('request.jwt.claims', '', true);
select is((select count(*)::int from public.my_activity()), 0, 'nobody signed in: nothing');

select * from finish();
rollback;
