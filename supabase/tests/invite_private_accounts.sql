-- supabase/tests/invite_private_accounts.sql
--
-- pgTAP tests for public.redeem_invite as 20261228200000_invite_private_accounts.sql leaves it: a
-- private inviter gets a follow request, a public one is followed, a block means neither, and
-- sign-up, credit and invite_activation_stats work the same in every case.
--
-- How to run: local stack or branch DB only, after every migration:
--     supabase test db
-- One transaction, undone by the final ROLLBACK.
--
-- Ava (3a01) is private, Jo (3a02) is public. New: Sam (3a11) with Ava's code, Dev (3a12) with
-- Jo's, Kit (3a13) Ava blocked, Lou (3a14) blocked Jo. Max (3a15) already follows Ava.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(29);

insert into auth.users (id, email)
select ('00000000-0000-4000-a000-00000000' || s)::uuid, 'ipa-' || s || '@test.local'
from unnest(array['3a01','3a02','3a11','3a12','3a13','3a14','3a15']) s;
update public.app_config set value = 'true' where key = 'signup_requires_invite';
insert into public.invites (invitee_id, inviter_id, code_used) values
  ('00000000-0000-4000-a000-000000003a01', null, 'IPA'), ('00000000-0000-4000-a000-000000003a02', null, 'IPA');
insert into public.users (id, username, is_private) values
  ('00000000-0000-4000-a000-000000003a01', 'test_ipa_ava', true),
  ('00000000-0000-4000-a000-000000003a02', 'test_ipa_jo', false);
update public.users set invite_code = 'IPAAVACODE' where id = '00000000-0000-4000-a000-000000003a01';
update public.users set invite_code = 'IPAJOCODE' where id = '00000000-0000-4000-a000-000000003a02';
insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-000000003a01', '00000000-0000-4000-a000-000000003a13'),
  ('00000000-0000-4000-a000-000000003a14', '00000000-0000-4000-a000-000000003a02');
insert into public.follows (follower_id, following_id) values
  ('00000000-0000-4000-a000-000000003a15', '00000000-0000-4000-a000-000000003a01');

create function pg_temp.links(p_from text, p_to text) returns text language sql as $$
  select (select count(*) from public.follows f where f.follower_id = ('00000000-0000-4000-a000-00000000' || p_from)::uuid
            and f.following_id = ('00000000-0000-4000-a000-00000000' || p_to)::uuid) || ' follow, '
      || (select count(*) from public.follow_requests r where r.requester_id = ('00000000-0000-4000-a000-00000000' || p_from)::uuid
            and r.target_id = ('00000000-0000-4000-a000-00000000' || p_to)::uuid) || ' request' $$;
create function pg_temp.credited(p_who text) returns uuid language sql as $$
  select i.inviter_id from public.invites i where i.invitee_id = ('00000000-0000-4000-a000-00000000' || p_who)::uuid $$;

-- A private inviter. The switch is on, so making the profile also proves the invite was recorded.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000003a11","role":"authenticated"}';
select is(public.redeem_invite(' ipaavacode '), true, 'private: the code redeems');
select lives_ok($$insert into public.users (id, username) values ('00000000-0000-4000-a000-000000003a11', 'test_ipa_sam')$$,
                'private: sign-up goes on');
select is(public.redeem_invite('IPAAVACODE'), true, 'private: a retried sign-up still answers true');
select is((select count(*)::int from public.follow_requests), 1, 'Sam can see the request waiting');
select is((select count(*)::int from public.follows), 0, 'Sam follows nobody');
select is(public.friend_profiles_can_view('00000000-0000-4000-a000-000000003a01'), false, 'Ava''s nights stay closed to Sam');
reset role;
select is(pg_temp.links('3a11', '3a01'), '0 follow, 1 request', 'private: a request, not a follow');
select is(pg_temp.credited('3a11'), '00000000-0000-4000-a000-000000003a01'::uuid, 'private: Ava is credited');

-- Ava says yes, in the app's own way.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000003a01","role":"authenticated"}';
select is((select count(*)::int from public.follow_requests), 1, 'Ava sees Sam''s request');
select is(public.accept_follow_request('00000000-0000-4000-a000-000000003a11'), true, 'Ava accepts it');
reset role;
select is(pg_temp.links('3a11', '3a01'), '1 follow, 0 request', 'then Sam follows Ava');

-- A public inviter.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000003a12","role":"authenticated"}';
select is(public.redeem_invite('IPAJOCODE'), true, 'public: the code redeems');
select lives_ok($$insert into public.users (id, username) values ('00000000-0000-4000-a000-000000003a12', 'test_ipa_dev')$$,
                'public: sign-up goes on');
reset role;
select is(pg_temp.links('3a12', '3a02'), '1 follow, 0 request', 'public: followed at once, as before');
select is(pg_temp.credited('3a12'), '00000000-0000-4000-a000-000000003a02'::uuid, 'public: Jo is credited');

-- Blocks, both ways round.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000003a13","role":"authenticated"}';
select is(public.redeem_invite('IPAAVACODE'), true, 'blocked by a private inviter: same answer');
select lives_ok($$insert into public.users (id, username) values ('00000000-0000-4000-a000-000000003a13', 'test_ipa_kit')$$,
                'blocked: sign-up goes on');
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000003a14","role":"authenticated"}';
select is(public.redeem_invite('IPAJOCODE'), true, 'blocked a public inviter: same answer');
reset role;
select is(pg_temp.links('3a13', '3a01'), '0 follow, 0 request', 'blocked by them: neither');
select is(pg_temp.links('3a14', '3a02'), '0 follow, 0 request', 'blocked them: neither');
select is(pg_temp.credited('3a13'), '00000000-0000-4000-a000-000000003a01'::uuid, 'blocked: the invite is still recorded');

-- Someone who follows a private inviter already.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000003a15","role":"authenticated"}';
select is(public.redeem_invite('IPAAVACODE'), true, 'already following: the code redeems');
reset role;
select is(pg_temp.links('3a15', '3a01'), '1 follow, 0 request', 'already following: no request is left behind');

-- Nobody signed in, no code, a wrong code: as before.
set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated"}';
select is(public.redeem_invite('IPAJOCODE'), false, 'no one signed in: false');
reset role;
select ok(not has_function_privilege('anon', 'public.redeem_invite(text)', 'EXECUTE'), 'anon still can''t call it');
select ok(has_function_privilege('authenticated', 'public.redeem_invite(text)', 'EXECUTE'), 'authenticated still can');

-- The founders' count: everyone who redeemed, whatever became of the follow.
select results_eq(
  $$select invites_sent::int, accounts_made::int from public.invite_activation_stats()
    where inviter_id = '00000000-0000-4000-a000-000000003a01'$$,
  $$values (3, 2)$$, 'activation: Ava''s three invites and two accounts count');
-- Sam posts two nights and tags Ava, whose OK came through: activated.
insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-000000003a01', '00000000-0000-4000-a000-000000003a11', 'Smalls', '', '2026-12-18', 'public'),
  ('00000000-0000-4000-b000-000000003a02', '00000000-0000-4000-a000-000000003a11', 'Dante', '', '2026-12-19', 'public');
insert into public.night_tags (night_id, tagged_user_id, tagged_by) values
  ('00000000-0000-4000-b000-000000003a01', '00000000-0000-4000-a000-000000003a01', '00000000-0000-4000-a000-000000003a11');
select is((select activated_invitee_ids from public.invite_activation_stats()
           where inviter_id = '00000000-0000-4000-a000-000000003a01'),
          array['00000000-0000-4000-a000-000000003a11'::uuid], 'activation: Sam counts once Ava said yes');

-- Only these write a follow; each looks at is_private, or is the owner's own answer.
select is((select string_agg(p.proname, ',' order by p.proname) from pg_proc p
           where p.pronamespace in ('public'::regnamespace, 'lore_private'::regnamespace)
             and p.prosrc ~* 'insert\s+into\s+(public\.)?follows\y'),
          'accept_follow_request,redeem_invite,request_follow,set_account_private',
          'no other function writes a follow');

select * from finish();
rollback;
