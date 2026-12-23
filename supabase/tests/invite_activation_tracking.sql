-- supabase/tests/invite_activation_tracking.sql
--
-- pgTAP tests for public.invite_activation_stats() as defined by
-- supabase/migrations/20261223120000_invite_activation_tracking.sql (backlog #13): per inviter,
-- invites sent, accounts made and activated, for the founders only (service_role).
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/invite_activation_tracking.sql
-- One transaction: it inserts throwaway logins, profiles, invites, nights, tags, follows, a
-- follow request, a block and pending night tags, and the final ROLLBACK undoes all of it.
-- The last checks switch the transaction to read only, to show the function writes nothing.
--
-- Every invitee signs up at T = 2026-10-01 12:00:00+00. The window is T to T + 720 hours
-- (2026-10-31 12:00:00+00), inclusive.
--
-- People (fixed uuids, all 00000000-0000-4000-a000-0000000013xx)
--   inviters  A 13a0 (main inviter), B 13b0 (invited nobody), C 13c0 (one invitee is deleted),
--             D 13d0 (pending night tags only), X 13e0 (deletes their own account)
--   others    F 13f1 friend, S 13f2 stranger, R 13f3 has a follow request waiting from a4,
--             K 13f4 friend a9 later blocks
--   A's invitees (redeemed A's code)
--     a1 13a1  2 nights in window + tags F, F follows a1                 activated
--     a2 13a2  1 night in window (2nd on day 40) + tags F, F follows a2  not: nights alone fail
--     a3 13a3  2 nights, tags only themselves                            not: no friend tag
--     a4 13a4  2 nights, tags R (request waiting) and S (no follow)      not: no accepted friend
--     a5 13a5  2nd night at exactly T + 720h, tags F, a5 follows F       activated (boundary)
--     a6 13a6  2nd night at T + 720h + 1s, tags F, a6 follows F          not: 1 second late
--     a7 13a7  1 own night + tagged on F's night, tags F, F follows a7    not: others' nights
--     a8 13a8  2 nights, tags F (F follows a8) but the tag is on day 31   not: tag too late
--     a9 13a9  2 nights, tags K (K follows a9), then a9 blocks K          not: blocked
--     a10 13aa redeemed A's code but never made a profile                 sent only
--   A's pending night tags: hash H1 on two nights (one person), one with no hash, one with
--     hash H2 claimed by a1 (already counted through the code: one person).
--   => A: invites_sent 12 (a1-a10, H1, no-hash row), accounts_made 9, activated 2 {a1, a5}
--   C's invitees c1 13c1 and c2 13c2: both activated; then c2's login is deleted.
--   D's pending tags: H3, H4, and H5 claimed by c2 (then c2 is deleted).
--   X invites x1 13e1 (an account), then X's login is deleted.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(51);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-0000000013a0', 'it-a@test.local'),
  ('00000000-0000-4000-a000-0000000013b0', 'it-b@test.local'),
  ('00000000-0000-4000-a000-0000000013c0', 'it-c@test.local'),
  ('00000000-0000-4000-a000-0000000013d0', 'it-d@test.local'),
  ('00000000-0000-4000-a000-0000000013e0', 'it-x@test.local'),
  ('00000000-0000-4000-a000-0000000013f1', 'it-f@test.local'),
  ('00000000-0000-4000-a000-0000000013f2', 'it-s@test.local'),
  ('00000000-0000-4000-a000-0000000013f3', 'it-r@test.local'),
  ('00000000-0000-4000-a000-0000000013f4', 'it-k@test.local'),
  ('00000000-0000-4000-a000-0000000013a1', 'it-a1@test.local'),
  ('00000000-0000-4000-a000-0000000013a2', 'it-a2@test.local'),
  ('00000000-0000-4000-a000-0000000013a3', 'it-a3@test.local'),
  ('00000000-0000-4000-a000-0000000013a4', 'it-a4@test.local'),
  ('00000000-0000-4000-a000-0000000013a5', 'it-a5@test.local'),
  ('00000000-0000-4000-a000-0000000013a6', 'it-a6@test.local'),
  ('00000000-0000-4000-a000-0000000013a7', 'it-a7@test.local'),
  ('00000000-0000-4000-a000-0000000013a8', 'it-a8@test.local'),
  ('00000000-0000-4000-a000-0000000013a9', 'it-a9@test.local'),
  ('00000000-0000-4000-a000-0000000013aa', 'it-a10@test.local'),
  ('00000000-0000-4000-a000-0000000013c1', 'it-c1@test.local'),
  ('00000000-0000-4000-a000-0000000013c2', 'it-c2@test.local'),
  ('00000000-0000-4000-a000-0000000013e1', 'it-x1@test.local');

-- users_require_invite refuses a public.users row without an invites row for it. The
-- inviters and the others came in with no inviter (null), which the function ignores.
insert into public.invites (id, inviter_id, invitee_id, code_used, created_at)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'IT-TEST', now()
from auth.users u
where u.id in ('00000000-0000-4000-a000-0000000013a0', '00000000-0000-4000-a000-0000000013b0',
               '00000000-0000-4000-a000-0000000013c0', '00000000-0000-4000-a000-0000000013d0',
               '00000000-0000-4000-a000-0000000013e0', '00000000-0000-4000-a000-0000000013f1',
               '00000000-0000-4000-a000-0000000013f2', '00000000-0000-4000-a000-0000000013f3',
               '00000000-0000-4000-a000-0000000013f4')
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-0000000013a0', 'test_it_a', 'Inviter A'),
  ('00000000-0000-4000-a000-0000000013b0', 'test_it_b', 'Inviter B'),
  ('00000000-0000-4000-a000-0000000013c0', 'test_it_c', 'Inviter C'),
  ('00000000-0000-4000-a000-0000000013d0', 'test_it_d', 'Inviter D'),
  ('00000000-0000-4000-a000-0000000013e0', 'test_it_x', 'Inviter X'),
  ('00000000-0000-4000-a000-0000000013f1', 'test_it_f', 'Friend'),
  ('00000000-0000-4000-a000-0000000013f2', 'test_it_s', 'Stranger'),
  ('00000000-0000-4000-a000-0000000013f3', 'test_it_r', 'Requested'),
  ('00000000-0000-4000-a000-0000000013f4', 'test_it_k', 'Blocked later')
  on conflict (id) do nothing;

-- The invitees redeemed their inviter's code (what redeem_invite writes).
insert into public.invites (id, inviter_id, invitee_id, code_used, created_at) values
  ('00000000-0000-4000-e000-0000000013a1', '00000000-0000-4000-a000-0000000013a0', '00000000-0000-4000-a000-0000000013a1', 'ITCODEA', '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-e000-0000000013a2', '00000000-0000-4000-a000-0000000013a0', '00000000-0000-4000-a000-0000000013a2', 'ITCODEA', '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-e000-0000000013a3', '00000000-0000-4000-a000-0000000013a0', '00000000-0000-4000-a000-0000000013a3', 'ITCODEA', '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-e000-0000000013a4', '00000000-0000-4000-a000-0000000013a0', '00000000-0000-4000-a000-0000000013a4', 'ITCODEA', '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-e000-0000000013a5', '00000000-0000-4000-a000-0000000013a0', '00000000-0000-4000-a000-0000000013a5', 'ITCODEA', '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-e000-0000000013a6', '00000000-0000-4000-a000-0000000013a0', '00000000-0000-4000-a000-0000000013a6', 'ITCODEA', '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-e000-0000000013a7', '00000000-0000-4000-a000-0000000013a0', '00000000-0000-4000-a000-0000000013a7', 'ITCODEA', '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-e000-0000000013a8', '00000000-0000-4000-a000-0000000013a0', '00000000-0000-4000-a000-0000000013a8', 'ITCODEA', '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-e000-0000000013a9', '00000000-0000-4000-a000-0000000013a0', '00000000-0000-4000-a000-0000000013a9', 'ITCODEA', '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-e000-0000000013aa', '00000000-0000-4000-a000-0000000013a0', '00000000-0000-4000-a000-0000000013aa', 'ITCODEA', '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-e000-0000000013c1', '00000000-0000-4000-a000-0000000013c0', '00000000-0000-4000-a000-0000000013c1', 'ITCODEC', '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-e000-0000000013c2', '00000000-0000-4000-a000-0000000013c0', '00000000-0000-4000-a000-0000000013c2', 'ITCODEC', '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-e000-0000000013e1', '00000000-0000-4000-a000-0000000013e0', '00000000-0000-4000-a000-0000000013e1', 'ITCODEX', '2026-10-01 12:00:00+00');

-- Their profiles, made at T. a10 never got this far.
insert into public.users (id, username, display_name, created_at) values
  ('00000000-0000-4000-a000-0000000013a1', 'test_it_a1', 'Invitee one',   '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-a000-0000000013a2', 'test_it_a2', 'Invitee two',   '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-a000-0000000013a3', 'test_it_a3', 'Invitee three', '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-a000-0000000013a4', 'test_it_a4', 'Invitee four',  '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-a000-0000000013a5', 'test_it_a5', 'Invitee five',  '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-a000-0000000013a6', 'test_it_a6', 'Invitee six',   '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-a000-0000000013a7', 'test_it_a7', 'Invitee seven', '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-a000-0000000013a8', 'test_it_a8', 'Invitee eight', '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-a000-0000000013a9', 'test_it_a9', 'Invitee nine',  '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-a000-0000000013c1', 'test_it_c1', 'C invitee one', '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-a000-0000000013c2', 'test_it_c2', 'C invitee two', '2026-10-01 12:00:00+00'),
  ('00000000-0000-4000-a000-0000000013e1', 'test_it_x1', 'X invitee',     '2026-10-01 12:00:00+00')
  on conflict (id) do nothing;

insert into public.nights (id, user_id, title, person, date, visibility, created_at) values
  -- inviters' own nights (pending tags hang off these)
  ('00000000-0000-4000-b000-000000001301', '00000000-0000-4000-a000-0000000013a0', 'A night one', '', '2026-09-20', 'public', '2026-09-20 22:00:00+00'),
  ('00000000-0000-4000-b000-000000001302', '00000000-0000-4000-a000-0000000013a0', 'A night two', '', '2026-09-21', 'public', '2026-09-21 22:00:00+00'),
  ('00000000-0000-4000-b000-000000001303', '00000000-0000-4000-a000-0000000013d0', 'D night',     '', '2026-09-22', 'public', '2026-09-22 22:00:00+00'),
  -- a1: two in the window
  ('00000000-0000-4000-b000-000000001311', '00000000-0000-4000-a000-0000000013a1', 'a1 one', '', '2026-10-03', 'public',  '2026-10-03 12:00:00+00'),
  ('00000000-0000-4000-b000-000000001312', '00000000-0000-4000-a000-0000000013a1', 'a1 two', '', '2026-10-11', 'private', '2026-10-11 12:00:00+00'),
  -- a2: one in the window, one on day 40
  ('00000000-0000-4000-b000-000000001321', '00000000-0000-4000-a000-0000000013a2', 'a2 one', '', '2026-10-04', 'public', '2026-10-04 12:00:00+00'),
  ('00000000-0000-4000-b000-000000001322', '00000000-0000-4000-a000-0000000013a2', 'a2 two', '', '2026-11-10', 'public', '2026-11-10 12:00:00+00'),
  -- a3
  ('00000000-0000-4000-b000-000000001331', '00000000-0000-4000-a000-0000000013a3', 'a3 one', '', '2026-10-02', 'public', '2026-10-02 12:00:00+00'),
  ('00000000-0000-4000-b000-000000001332', '00000000-0000-4000-a000-0000000013a3', 'a3 two', '', '2026-10-06', 'public', '2026-10-06 12:00:00+00'),
  -- a4
  ('00000000-0000-4000-b000-000000001341', '00000000-0000-4000-a000-0000000013a4', 'a4 one', '', '2026-10-02', 'public', '2026-10-02 12:00:00+00'),
  ('00000000-0000-4000-b000-000000001342', '00000000-0000-4000-a000-0000000013a4', 'a4 two', '', '2026-10-03', 'public', '2026-10-03 12:00:00+00'),
  -- a5: second night at exactly T + 720 hours
  ('00000000-0000-4000-b000-000000001351', '00000000-0000-4000-a000-0000000013a5', 'a5 one', '', '2026-10-02', 'public', '2026-10-02 12:00:00+00'),
  ('00000000-0000-4000-b000-000000001352', '00000000-0000-4000-a000-0000000013a5', 'a5 two', '', '2026-10-31', 'public', '2026-10-31 12:00:00+00'),
  -- a6: second night one second after the window
  ('00000000-0000-4000-b000-000000001361', '00000000-0000-4000-a000-0000000013a6', 'a6 one', '', '2026-10-02', 'public', '2026-10-02 12:00:00+00'),
  ('00000000-0000-4000-b000-000000001362', '00000000-0000-4000-a000-0000000013a6', 'a6 two', '', '2026-10-31', 'public', '2026-10-31 12:00:01+00'),
  -- a7: one own night; F's night tags a7
  ('00000000-0000-4000-b000-000000001371', '00000000-0000-4000-a000-0000000013a7', 'a7 one',   '', '2026-10-02', 'public', '2026-10-02 12:00:00+00'),
  ('00000000-0000-4000-b000-000000001372', '00000000-0000-4000-a000-0000000013f1', 'F with a7', '', '2026-10-03', 'public', '2026-10-03 12:00:00+00'),
  -- a8
  ('00000000-0000-4000-b000-000000001381', '00000000-0000-4000-a000-0000000013a8', 'a8 one', '', '2026-10-02', 'public', '2026-10-02 12:00:00+00'),
  ('00000000-0000-4000-b000-000000001382', '00000000-0000-4000-a000-0000000013a8', 'a8 two', '', '2026-10-03', 'public', '2026-10-03 12:00:00+00'),
  -- a9
  ('00000000-0000-4000-b000-000000001391', '00000000-0000-4000-a000-0000000013a9', 'a9 one', '', '2026-10-02', 'public', '2026-10-02 12:00:00+00'),
  ('00000000-0000-4000-b000-000000001392', '00000000-0000-4000-a000-0000000013a9', 'a9 two', '', '2026-10-03', 'public', '2026-10-03 12:00:00+00'),
  -- c1, c2
  ('00000000-0000-4000-b000-0000000013c1', '00000000-0000-4000-a000-0000000013c1', 'c1 one', '', '2026-10-02', 'public', '2026-10-02 12:00:00+00'),
  ('00000000-0000-4000-b000-0000000013c2', '00000000-0000-4000-a000-0000000013c1', 'c1 two', '', '2026-10-03', 'public', '2026-10-03 12:00:00+00'),
  ('00000000-0000-4000-b000-0000000013c3', '00000000-0000-4000-a000-0000000013c2', 'c2 one', '', '2026-10-02', 'public', '2026-10-02 12:00:00+00'),
  ('00000000-0000-4000-b000-0000000013c4', '00000000-0000-4000-a000-0000000013c2', 'c2 two', '', '2026-10-03', 'public', '2026-10-03 12:00:00+00');

-- Accepted follows (public.follows rows). a4 only has a request waiting on R.
insert into public.follows (follower_id, following_id) values
  ('00000000-0000-4000-a000-0000000013f1', '00000000-0000-4000-a000-0000000013a1'),  -- F follows a1
  ('00000000-0000-4000-a000-0000000013f1', '00000000-0000-4000-a000-0000000013a2'),  -- F follows a2
  ('00000000-0000-4000-a000-0000000013a5', '00000000-0000-4000-a000-0000000013f1'),  -- a5 follows F
  ('00000000-0000-4000-a000-0000000013a6', '00000000-0000-4000-a000-0000000013f1'),  -- a6 follows F
  ('00000000-0000-4000-a000-0000000013f1', '00000000-0000-4000-a000-0000000013a7'),  -- F follows a7
  ('00000000-0000-4000-a000-0000000013f1', '00000000-0000-4000-a000-0000000013a8'),  -- F follows a8
  ('00000000-0000-4000-a000-0000000013f4', '00000000-0000-4000-a000-0000000013a9'),  -- K follows a9
  ('00000000-0000-4000-a000-0000000013f1', '00000000-0000-4000-a000-0000000013c1'),  -- F follows c1
  ('00000000-0000-4000-a000-0000000013f1', '00000000-0000-4000-a000-0000000013c2')   -- F follows c2
  on conflict do nothing;

insert into public.follow_requests (requester_id, target_id) values
  ('00000000-0000-4000-a000-0000000013a4', '00000000-0000-4000-a000-0000000013f3');  -- waiting, not accepted

-- Tags go in before the block: the block guard trigger refuses a tag across a block.
insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id, created_at) values
  ('00000000-0000-4000-b000-000000001311', '00000000-0000-4000-a000-0000000013f1', '00000000-0000-4000-a000-0000000013a1', null, '2026-10-03 12:00:00+00'),
  ('00000000-0000-4000-b000-000000001321', '00000000-0000-4000-a000-0000000013f1', '00000000-0000-4000-a000-0000000013a2', null, '2026-10-04 12:00:00+00'),
  ('00000000-0000-4000-b000-000000001331', '00000000-0000-4000-a000-0000000013a3', '00000000-0000-4000-a000-0000000013a3', null, '2026-10-02 12:00:00+00'),
  ('00000000-0000-4000-b000-000000001341', '00000000-0000-4000-a000-0000000013f3', '00000000-0000-4000-a000-0000000013a4', null, '2026-10-02 12:00:00+00'),
  ('00000000-0000-4000-b000-000000001342', '00000000-0000-4000-a000-0000000013f2', '00000000-0000-4000-a000-0000000013a4', null, '2026-10-03 12:00:00+00'),
  ('00000000-0000-4000-b000-000000001351', '00000000-0000-4000-a000-0000000013f1', '00000000-0000-4000-a000-0000000013a5', null, '2026-10-02 12:00:00+00'),
  ('00000000-0000-4000-b000-000000001361', '00000000-0000-4000-a000-0000000013f1', '00000000-0000-4000-a000-0000000013a6', null, '2026-10-02 12:00:00+00'),
  ('00000000-0000-4000-b000-000000001371', '00000000-0000-4000-a000-0000000013f1', '00000000-0000-4000-a000-0000000013a7', null, '2026-10-02 12:00:00+00'),
  ('00000000-0000-4000-b000-000000001372', '00000000-0000-4000-a000-0000000013a7', '00000000-0000-4000-a000-0000000013f1', null, '2026-10-03 12:00:00+00'),
  ('00000000-0000-4000-b000-000000001381', '00000000-0000-4000-a000-0000000013f1', '00000000-0000-4000-a000-0000000013a8', null, '2026-11-01 12:00:00+00'),
  ('00000000-0000-4000-b000-000000001391', '00000000-0000-4000-a000-0000000013f4', '00000000-0000-4000-a000-0000000013a9', null, '2026-10-02 12:00:00+00'),
  ('00000000-0000-4000-b000-0000000013c1', '00000000-0000-4000-a000-0000000013f1', '00000000-0000-4000-a000-0000000013c1', null, '2026-10-02 12:00:00+00'),
  ('00000000-0000-4000-b000-0000000013c3', '00000000-0000-4000-a000-0000000013f1', '00000000-0000-4000-a000-0000000013c2', null, '2026-10-02 12:00:00+00');

insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-0000000013a9', '00000000-0000-4000-a000-0000000013f4');  -- a9 blocks K

-- Pending night tags (people not on Lore, added to a night). Written as postgres, so the
-- inviter and the claim are set directly.
insert into public.pending_night_tags (night_id, inviter_id, display_name, phone_hash, claimed_by, claimed_at) values
  ('00000000-0000-4000-b000-000000001301', '00000000-0000-4000-a000-0000000013a0', 'Pending hash one',   repeat('a1', 32), null, null),
  ('00000000-0000-4000-b000-000000001302', '00000000-0000-4000-a000-0000000013a0', 'Pending hash one',   repeat('a1', 32), null, null),
  ('00000000-0000-4000-b000-000000001301', '00000000-0000-4000-a000-0000000013a0', 'Pending no hash',    null,              null, null),
  ('00000000-0000-4000-b000-000000001301', '00000000-0000-4000-a000-0000000013a0', 'Pending claimed a1', repeat('a2', 32),
   '00000000-0000-4000-a000-0000000013a1', '2026-10-01 12:05:00+00'),
  ('00000000-0000-4000-b000-000000001303', '00000000-0000-4000-a000-0000000013d0', 'Pending hash three', repeat('d3', 32), null, null),
  ('00000000-0000-4000-b000-000000001303', '00000000-0000-4000-a000-0000000013d0', 'Pending hash four',  repeat('d4', 32), null, null),
  ('00000000-0000-4000-b000-000000001303', '00000000-0000-4000-a000-0000000013d0', 'Pending claimed c2', repeat('d5', 32),
   '00000000-0000-4000-a000-0000000013c2', '2026-10-01 12:05:00+00');

-- Results, read as postgres (the function runs as its owner whoever calls it). "before" is
-- every row before any account is deleted, "after" every row after.
create temp table got_before on commit drop as
  select * from public.invite_activation_stats() with ordinality
    as s(inviter_id, username, invites_sent, accounts_made, activated_count, activated_invitee_ids, ord);


-- 1. Shape --------------------------------------------------------------------------------------
select has_function('public', 'invite_activation_stats', array[]::text[],
                    '1: public.invite_activation_stats() exists');
select is((select pg_get_function_identity_arguments(p.oid) from pg_proc p
           where p.oid = 'public.invite_activation_stats()'::regprocedure), '',
          '1: it takes no arguments');
select is((select pg_get_function_result(p.oid) from pg_proc p
           where p.oid = 'public.invite_activation_stats()'::regprocedure),
          'TABLE(inviter_id uuid, username text, invites_sent bigint, accounts_made bigint, activated_count bigint, activated_invitee_ids uuid[])',
          '1: it returns exactly the documented columns, in order, with their types');
select ok(not exists (select 1
                      from pg_proc p, unnest(p.proargnames) as a(name)
                      where p.oid = 'public.invite_activation_stats()'::regprocedure
                        and a.name ~* '(phone|email|code|token|hash|display|title|name)'
                        and a.name <> 'username'),
          '1: no phone, email, invite code, token, hash, display name, title or other name column');
select is((select count(*)::int from pg_proc p
           where p.pronamespace = 'public'::regnamespace and p.proname = 'invite_activation_stats'), 1,
          '1: exactly one invite_activation_stats (no stray overloads)');

-- 2. Read only, SECURITY DEFINER, pinned search_path ------------------------------------------
select is((select p.provolatile::text from pg_proc p
           where p.oid = 'public.invite_activation_stats()'::regprocedure), 's',
          '2: it is STABLE (Postgres refuses writes inside a non-volatile SQL function)');
select is((select l.lanname::text from pg_proc p join pg_language l on l.oid = p.prolang
           where p.oid = 'public.invite_activation_stats()'::regprocedure), 'sql',
          '2: it is LANGUAGE sql');
select ok((select p.prosecdef from pg_proc p
           where p.oid = 'public.invite_activation_stats()'::regprocedure),
          '2: it is SECURITY DEFINER');
select ok(exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                  where p.oid = 'public.invite_activation_stats()'::regprocedure
                    and c.setting = 'search_path=pg_catalog, public'),
          '2: it pins search_path to pg_catalog, public');

-- 3. Grants: service_role only ------------------------------------------------------------------
select ok((select p.proacl is not null from pg_proc p where p.oid = 'public.invite_activation_stats()'::regprocedure)
          and not exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
                          where p.oid = 'public.invite_activation_stats()'::regprocedure
                            and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
          '3: PUBLIC can''t execute it');
select ok(not has_function_privilege('anon', 'public.invite_activation_stats()', 'EXECUTE'),
          '3: anon has no EXECUTE');
select ok(not has_function_privilege('authenticated', 'public.invite_activation_stats()', 'EXECUTE'),
          '3: authenticated has no EXECUTE');
select ok(has_function_privilege('service_role', 'public.invite_activation_stats()', 'EXECUTE'),
          '3: service_role has EXECUTE');

-- The same, tried for real. Each try is caught, and what happened is noted in a
-- transaction-local setting that the checks below read as postgres.
do $$
begin
  set local role anon;
  begin
    perform count(*) from public.invite_activation_stats();
    perform set_config('it_test.anon', 'allowed', true);
  exception when insufficient_privilege then
    perform set_config('it_test.anon', 'refused', true);
  end;
  reset role;
end
$$;

do $$
begin
  -- Signed in as inviter A, who should still not see even their own numbers.
  perform set_config('request.jwt.claims',
                     '{"sub":"00000000-0000-4000-a000-0000000013a0","role":"authenticated"}', true);
  set local role authenticated;
  begin
    perform count(*) from public.invite_activation_stats();
    perform set_config('it_test.authenticated', 'allowed', true);
  exception when insufficient_privilege then
    perform set_config('it_test.authenticated', 'refused', true);
  end;
  reset role;
  perform set_config('request.jwt.claims', '', true);
end
$$;

do $$
declare
  v_rows int;
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;
  begin
    select count(*) into v_rows
    from public.invite_activation_stats() s
    where s.inviter_id = '00000000-0000-4000-a000-0000000013a0' and s.activated_count = 2;
    perform set_config('it_test.service_role', 'read:' || v_rows, true);
  exception when insufficient_privilege then
    perform set_config('it_test.service_role', 'refused', true);
  end;
  reset role;
  perform set_config('request.jwt.claims', '', true);
end
$$;

select is(current_setting('it_test.anon', true), 'refused',
          '3: calling it as anon fails with permission denied');
select is(current_setting('it_test.authenticated', true), 'refused',
          '3: calling it as a signed-in user (even the inviter) fails with permission denied');
select is(current_setting('it_test.service_role', true), 'read:1',
          '3: service_role can call it and reads inviter A''s row');

-- 4. Inviter A: invites sent, accounts made, activated ----------------------------------------
select is((select username from got_before where inviter_id = '00000000-0000-4000-a000-0000000013a0'),
          'test_it_a', '4: A''s row carries A''s username');
select is((select invites_sent from got_before where inviter_id = '00000000-0000-4000-a000-0000000013a0'), 12::bigint,
          '4: A invites_sent = 10 code redemptions + 2 pending people (one hash on two nights, one with no hash; the claimed tag is a1, counted once)');
select is((select accounts_made from got_before where inviter_id = '00000000-0000-4000-a000-0000000013a0'), 9::bigint,
          '4: A accounts_made = 9 (a10 redeemed the code but never made a profile)');
select is((select activated_count from got_before where inviter_id = '00000000-0000-4000-a000-0000000013a0'), 2::bigint,
          '4: A activated_count = 2');
select is((select activated_invitee_ids from got_before where inviter_id = '00000000-0000-4000-a000-0000000013a0'),
          array['00000000-0000-4000-a000-0000000013a1', '00000000-0000-4000-a000-0000000013a5']::uuid[],
          '4: A''s activated invitees are a1 and a5, sorted');

-- 5. Activation needs BOTH conditions, each checked failing alone ---------------------------------
select ok('00000000-0000-4000-a000-0000000013a1'::uuid = any (select unnest(activated_invitee_ids) from got_before),
          '5: a1 (2 nights in the window and a tagged friend who follows them) is activated');
select ok(not ('00000000-0000-4000-a000-0000000013a2'::uuid = any (select unnest(activated_invitee_ids) from got_before)),
          '5: a2 (accepted friend tag, but only 1 night in the window; the day-40 night does not count) is not');
select ok(not ('00000000-0000-4000-a000-0000000013a3'::uuid = any (select unnest(activated_invitee_ids) from got_before)),
          '5: a3 (2 nights, tagged only themselves) is not');
select ok(not ('00000000-0000-4000-a000-0000000013a4'::uuid = any (select unnest(activated_invitee_ids) from got_before)),
          '5: a4 (2 nights, tagged someone whose follow request is still waiting and a stranger) is not: neither accepted');
select ok('00000000-0000-4000-a000-0000000013a5'::uuid = any (select unnest(activated_invitee_ids) from got_before),
          '5: a5 (second night at exactly 30 days, invitee follows the friend) is activated: the boundary is inclusive');
select ok(not ('00000000-0000-4000-a000-0000000013a6'::uuid = any (select unnest(activated_invitee_ids) from got_before)),
          '5: a6 (second night 30 days and 1 second after signup) is not');
select ok(not ('00000000-0000-4000-a000-0000000013a7'::uuid = any (select unnest(activated_invitee_ids) from got_before)),
          '5: a7 (1 own night; a night someone else posted and tagged them on does not count) is not');
select ok(not ('00000000-0000-4000-a000-0000000013a8'::uuid = any (select unnest(activated_invitee_ids) from got_before)),
          '5: a8 (2 nights, but the friend tag was made on day 31) is not');
select ok(not ('00000000-0000-4000-a000-0000000013a9'::uuid = any (select unnest(activated_invitee_ids) from got_before)),
          '5: a9 (2 nights and a friend tag, but they blocked that friend) is not');
-- Why a9 fails: blocking removes follows both ways (lore_private.blocks_remove_follows), and
-- blocks_no_follow stops a new one, so the friend is no longer an accepted follow. The
-- function's own block check is a second line behind that.
select is((select count(*)::int from public.follows
           where (follower_id = '00000000-0000-4000-a000-0000000013f4' and following_id = '00000000-0000-4000-a000-0000000013a9')
              or (follower_id = '00000000-0000-4000-a000-0000000013a9' and following_id = '00000000-0000-4000-a000-0000000013f4')), 0,
          '5: the block removed the follow between a9 and the friend, so the tag is no longer to an accepted friend');

-- 6. Other inviters --------------------------------------------------------------------------------
select is((select count(*)::int from got_before where inviter_id = '00000000-0000-4000-a000-0000000013b0'), 0,
          '6: B, who invited nobody, has no row');
select ok((select invites_sent = 2 and accounts_made = 2 and activated_count = 2 from got_before
           where inviter_id = '00000000-0000-4000-a000-0000000013c0'),
          '6: C before any deletion: 2 sent, 2 accounts, 2 activated');
select ok((select invites_sent = 3 and accounts_made = 0 and activated_count = 0
                  and activated_invitee_ids = '{}'::uuid[] from got_before
           where inviter_id = '00000000-0000-4000-a000-0000000013d0'),
          '6: D (pending night tags only): 3 sent, 0 accounts, 0 activated, an empty id list');
select ok((select invites_sent = 1 and accounts_made = 1 and activated_count = 0 from got_before
           where inviter_id = '00000000-0000-4000-a000-0000000013e0'),
          '6: X before deleting their account: 1 sent, 1 account, 0 activated');
select is((select count(*)::int from got_before where inviter_id is null), 0,
          '6: invites with no inviter make no row');
select is((select count(*)::int from got_before
           where inviter_id in ('00000000-0000-4000-a000-0000000013f1', '00000000-0000-4000-a000-0000000013f2',
                                '00000000-0000-4000-a000-0000000013f3', '00000000-0000-4000-a000-0000000013f4')),
          0, '6: tagging, following or being tagged is not inviting: F, S, R and K have no row');
select is((select count(*)::int from got_before where inviter_id = '00000000-0000-4000-a000-0000000013a1'), 0,
          '6: claiming someone''s pending tag does not make the claimer an inviter');

-- 7. Order: activated_count never goes up down the list -------------------------------------------
select ok(not exists (select 1 from got_before x join got_before y on y.ord > x.ord
                      where y.activated_count > x.activated_count),
          '7: rows are ordered by activated_count, highest first');
select ok((select x.ord < y.ord from got_before x, got_before y
           where x.inviter_id = '00000000-0000-4000-a000-0000000013c0'
             and y.inviter_id = '00000000-0000-4000-a000-0000000013d0'),
          '7: C (2 activated) comes before D (0 activated)');

-- 8. Deleted accounts ---------------------------------------------------------------------------------
-- c2 (C's invitee, who also claimed D's pending tag) and inviter X delete their logins.
delete from auth.users
where id in ('00000000-0000-4000-a000-0000000013c2', '00000000-0000-4000-a000-0000000013e0');

create temp table got_after on commit drop as
  select * from public.invite_activation_stats();

select ok((select invites_sent = 1 and accounts_made = 1 and activated_count = 1 from got_after
           where inviter_id = '00000000-0000-4000-a000-0000000013c0'),
          '8: C after c2 is deleted: c2 drops out of all three counts (1, 1, 1)');
select is((select activated_invitee_ids from got_after where inviter_id = '00000000-0000-4000-a000-0000000013c0'),
          array['00000000-0000-4000-a000-0000000013c1']::uuid[],
          '8: C''s activated ids no longer include the deleted account');
select ok((select invites_sent = 3 and accounts_made = 0 and activated_count = 0 from got_after
           where inviter_id = '00000000-0000-4000-a000-0000000013d0'),
          '8: D after c2 is deleted: the pending tag c2 claimed still counts once as sent (3, 0, 0)');
select is((select count(*)::int from got_after where inviter_id = '00000000-0000-4000-a000-0000000013e0'), 0,
          '8: deleted inviter X has no row');
select is((select count(*)::int from got_after where inviter_id is null), 0,
          '8: X''s orphaned invite (inviter now null) is credited to nobody');
select ok((select invites_sent = 12 and accounts_made = 9 and activated_count = 2 from got_after
           where inviter_id = '00000000-0000-4000-a000-0000000013a0'),
          '8: A is unchanged by other people''s deletions');

-- 9. Activation follows today''s state: a friend leaving the night undoes it ---------------------------
-- leave_night deletes the tag; the effect on the table is the same.
delete from public.night_tags
where night_id = '00000000-0000-4000-b000-000000001311'
  and tagged_user_id = '00000000-0000-4000-a000-0000000013f1';

select is((select activated_invitee_ids from public.invite_activation_stats()
           where inviter_id = '00000000-0000-4000-a000-0000000013a0'),
          array['00000000-0000-4000-a000-0000000013a5']::uuid[],
          '9: once a1''s only friend tag is gone (the friend left the night), a1 is no longer activated');

-- 10. It writes nothing -------------------------------------------------------------------------------
create temp table row_counts on commit drop as
  select (select count(*) from public.invites) as invites,
         (select count(*) from public.users) as users,
         (select count(*) from public.nights) as nights,
         (select count(*) from public.night_tags) as night_tags,
         (select count(*) from public.pending_night_tags) as pending,
         (select count(*) from public.follows) as follows,
         (select count(*) from public.blocks) as blocks;

select ok((select count(*) >= 0 from public.invite_activation_stats()), '10: it runs again');

select ok((select r.invites = (select count(*) from public.invites)
                  and r.users = (select count(*) from public.users)
                  and r.nights = (select count(*) from public.nights)
                  and r.night_tags = (select count(*) from public.night_tags)
                  and r.pending = (select count(*) from public.pending_night_tags)
                  and r.follows = (select count(*) from public.follows)
                  and r.blocks = (select count(*) from public.blocks)
           from row_counts r),
          '10: calling it changes no row count in any table it reads');

-- From here on the transaction is read only (pgTAP's own bookkeeping is in temp tables, which
-- a read-only transaction may still write). A write anywhere in the function would fail here.
set transaction read only;

select lives_ok($$ select count(*) from public.invite_activation_stats() $$,
                '10: it runs in a read-only transaction');
select is(current_setting('transaction_read_only'), 'on', '10: the transaction really is read only');

select * from finish();

rollback;
