-- supabase/tests/my_activity.sql
--
-- pgTAP tests for public.my_activity as defined by
-- supabase/migrations/20261214154247_my_activity.sql: the Activity tab's events for the caller,
-- with the block, night-visibility, private-account and mute rules, and paging.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there (#201 and #227 before this one):
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/my_activity.sql
-- It is one transaction: it inserts throwaway users, follows, nights, tags, likes, comments,
-- photos, lines, stops, nudges and blocks, and the final ROLLBACK undoes all of it.
--
-- People (fixed uuids so the script is repeatable). a is the caller.
--   a  riley   public. Follows b
--   b  sam     public, follows a
--   c  nia     public, a doesn't follow; asks to follow a
--   d  jordan  private account, a doesn't follow
--   e  kemi    public, a follows; tags a on a private night
--   f  dev     a blocks f (f liked, commented and followed before the block)
--   g  maya    blocks a
--
-- Nights
--   1  a  'Wrong bar, best night'          public    (likes, comments, contributions)
--   2  b  'Karaoke for Kemi'               public    tags a twice (whole night and a stop);
--                                                     b adds a photo, a line and a stop to it
--   3  d  'Jazz at midnight, pizza at 3'   public    d (private, not followed) tags a
--   4  e  'WV Holiday Bar Crawl'           private   e tags a
--   5  a  'Oysters, then a secret disco'   private   a's own private night: b likes it
--   6  b  'Birthday that ended on a ferry' public    tags a; b nudges a; a muted nudges here
--
-- Contributors are tagged as the night page requires: b on night 1, e and d on night 2. c is not
-- tagged, and b (night 2's owner) blocks d, so neither shows in a's Activity. d, a private
-- account a doesn't follow, also nudges a: hidden, as the push refuses it.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(38);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-0000000009a1', 'ma-a@test.local'),
  ('00000000-0000-4000-a000-0000000009b1', 'ma-b@test.local'),
  ('00000000-0000-4000-a000-0000000009c1', 'ma-c@test.local'),
  ('00000000-0000-4000-a000-0000000009d1', 'ma-d@test.local'),
  ('00000000-0000-4000-a000-0000000009e1', 'ma-e@test.local'),
  ('00000000-0000-4000-a000-0000000009f1', 'ma-f@test.local'),
  ('00000000-0000-4000-a000-000000000991', 'ma-g@test.local');

-- users_require_invite refuses a public.users row without an invites row for it.
insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'MY-ACTIVITY-TEST'
from auth.users u
where u.email like 'ma-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name, avatar_url) values
  ('00000000-0000-4000-a000-0000000009a1', 'test_ma_riley',  'Riley Park',   null),
  ('00000000-0000-4000-a000-0000000009b1', 'test_ma_sam',    'Sam Okafor',   'https://example.test/sam.jpg'),
  ('00000000-0000-4000-a000-0000000009c1', 'test_ma_nia',    'Nia Brooks',   null),
  ('00000000-0000-4000-a000-0000000009d1', 'test_ma_jordan', 'Jordan Reyes-Castillo', null),
  ('00000000-0000-4000-a000-0000000009e1', 'test_ma_kemi',   'Kemi Adeyemi', null),
  ('00000000-0000-4000-a000-0000000009f1', 'test_ma_dev',    'Dev Patel',    null),
  ('00000000-0000-4000-a000-000000000991', 'test_ma_maya',   'Maya Chen',    null)
  on conflict (id) do nothing;

-- Follows while everyone is public; then d goes private (as postgres, which the guard allows).
insert into public.follows (follower_id, following_id, created_at) values
  ('00000000-0000-4000-a000-0000000009a1', '00000000-0000-4000-a000-0000000009b1', now() - interval '9 days'),
  ('00000000-0000-4000-a000-0000000009b1', '00000000-0000-4000-a000-0000000009a1', now() - interval '3 days'),
  ('00000000-0000-4000-a000-0000000009a1', '00000000-0000-4000-a000-0000000009e1', now() - interval '9 days'),
  ('00000000-0000-4000-a000-0000000009f1', '00000000-0000-4000-a000-0000000009a1', now() - interval '3 days'),
  ('00000000-0000-4000-a000-000000000991', '00000000-0000-4000-a000-0000000009a1', now() - interval '3 days');
update public.users set is_private = true where id = '00000000-0000-4000-a000-0000000009d1';

insert into public.follow_requests (requester_id, target_id, created_at) values
  ('00000000-0000-4000-a000-0000000009c1', '00000000-0000-4000-a000-0000000009a1', now() - interval '2 hours');

insert into public.nights (id, user_id, title, person, date, visibility, created_at) values
  ('00000000-0000-4000-b000-000000000901', '00000000-0000-4000-a000-0000000009a1', 'Wrong bar, best night',          '', '2026-12-05', 'public',  now() - interval '8 days'),
  ('00000000-0000-4000-b000-000000000902', '00000000-0000-4000-a000-0000000009b1', 'Karaoke for Kemi',               '', '2026-12-06', 'public',  now() - interval '7 days'),
  ('00000000-0000-4000-b000-000000000903', '00000000-0000-4000-a000-0000000009d1', 'Jazz at midnight, pizza at 3',   '', '2026-12-06', 'public',  now() - interval '7 days'),
  ('00000000-0000-4000-b000-000000000904', '00000000-0000-4000-a000-0000000009e1', 'WV Holiday Bar Crawl',           '', '2026-12-07', 'private', now() - interval '6 days'),
  ('00000000-0000-4000-b000-000000000905', '00000000-0000-4000-a000-0000000009a1', 'Oysters, then a secret disco',   '', '2026-12-08', 'private', now() - interval '5 days'),
  ('00000000-0000-4000-b000-000000000906', '00000000-0000-4000-a000-0000000009b1', 'Birthday that ended on a ferry', '', '2026-12-09', 'public',  now() - interval '4 days');

insert into public.stops (id, night_id, name, category) values
  ('00000000-0000-4000-c000-000000000921', '00000000-0000-4000-b000-000000000902', 'Song Room', 'Activity');

-- Tags go in before the blocks: the block guard trigger refuses a tag across a block.
insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id, created_at) values
  ('00000000-0000-4000-b000-000000000902', '00000000-0000-4000-a000-0000000009a1', '00000000-0000-4000-a000-0000000009b1', null,                                   now() - interval '7 days'),
  ('00000000-0000-4000-b000-000000000902', '00000000-0000-4000-a000-0000000009a1', '00000000-0000-4000-a000-0000000009b1', '00000000-0000-4000-c000-000000000921', now() - interval '6 days'),
  ('00000000-0000-4000-b000-000000000903', '00000000-0000-4000-a000-0000000009a1', '00000000-0000-4000-a000-0000000009d1', null,                                   now() - interval '7 days'),
  ('00000000-0000-4000-b000-000000000904', '00000000-0000-4000-a000-0000000009a1', '00000000-0000-4000-a000-0000000009e1', null,                                   now() - interval '6 days'),
  ('00000000-0000-4000-b000-000000000906', '00000000-0000-4000-a000-0000000009a1', '00000000-0000-4000-a000-0000000009b1', null,                                   now() - interval '4 days'),
  -- Contributors must still be on the night (lore_private.shared_night_role): b is tagged on a's
  -- night 1; e and d are tagged on b's night 2. c is deliberately NOT tagged anywhere.
  ('00000000-0000-4000-b000-000000000901', '00000000-0000-4000-a000-0000000009b1', '00000000-0000-4000-a000-0000000009a1', null,                                   now() - interval '8 days'),
  ('00000000-0000-4000-b000-000000000902', '00000000-0000-4000-a000-0000000009e1', '00000000-0000-4000-a000-0000000009b1', null,                                   now() - interval '6 days'),
  ('00000000-0000-4000-b000-000000000902', '00000000-0000-4000-a000-0000000009d1', '00000000-0000-4000-a000-0000000009b1', null,                                   now() - interval '6 days');

insert into public.night_likes (id, night_id, user_id, created_at) values
  ('00000000-0000-4000-d000-000000000901', '00000000-0000-4000-b000-000000000901', '00000000-0000-4000-a000-0000000009b1', now() - interval '5 hours'),
  ('00000000-0000-4000-d000-000000000902', '00000000-0000-4000-b000-000000000901', '00000000-0000-4000-a000-0000000009c1', now() - interval '4 hours'),
  ('00000000-0000-4000-d000-000000000903', '00000000-0000-4000-b000-000000000901', '00000000-0000-4000-a000-0000000009a1', now() - interval '4 hours'),
  ('00000000-0000-4000-d000-000000000904', '00000000-0000-4000-b000-000000000901', '00000000-0000-4000-a000-0000000009f1', now() - interval '3 hours'),
  ('00000000-0000-4000-d000-000000000905', '00000000-0000-4000-b000-000000000905', '00000000-0000-4000-a000-0000000009b1', now() - interval '1 day');

insert into public.night_comments (id, night_id, user_id, body, created_at) values
  ('00000000-0000-4000-d000-000000000911', '00000000-0000-4000-b000-000000000901', '00000000-0000-4000-a000-0000000009b1',
   'the ferry was the move ' || repeat('x', 200), now() - interval '6 hours'),
  ('00000000-0000-4000-d000-000000000912', '00000000-0000-4000-b000-000000000901', '00000000-0000-4000-a000-0000000009a1', 'thanks!', now() - interval '5 hours'),
  ('00000000-0000-4000-d000-000000000913', '00000000-0000-4000-b000-000000000901', '00000000-0000-4000-a000-0000000009f1', 'hi', now() - interval '2 hours');

-- Shared-night contributions (written as postgres: the app goes through #227's functions).
-- On a's night 1: b adds two photos and a line. a's own photo there is not a contribution.
insert into public.night_photos (night_id, user_id, url, created_at) values
  ('00000000-0000-4000-b000-000000000901', '00000000-0000-4000-a000-0000000009b1', 'test/b/1.jpg', now() - interval '90 minutes'),
  ('00000000-0000-4000-b000-000000000901', '00000000-0000-4000-a000-0000000009b1', 'test/b/2.jpg', now() - interval '80 minutes'),
  ('00000000-0000-4000-b000-000000000901', '00000000-0000-4000-a000-0000000009a1', 'test/a/1.jpg', now() - interval '70 minutes');
insert into public.night_lines (id, night_id, user_id, body, created_at) values
  ('00000000-0000-4000-d000-000000000921', '00000000-0000-4000-b000-000000000901', '00000000-0000-4000-a000-0000000009b1', 'Best wrong turn ever', now() - interval '60 minutes');
-- On b's night 2 (a is tagged): b's own photo and stop are the owner's, not contributions;
-- e's stop is a contribution a can see.
insert into public.night_photos (night_id, user_id, url, created_at) values
  ('00000000-0000-4000-b000-000000000902', '00000000-0000-4000-a000-0000000009b1', 'test/b/3.jpg', now() - interval '50 minutes');
insert into public.night_stop_additions (id, night_id, user_id, name, created_at) values
  ('00000000-0000-4000-d000-000000000931', '00000000-0000-4000-b000-000000000902', '00000000-0000-4000-a000-0000000009b1', 'Owner stop', now() - interval '45 minutes'),
  ('00000000-0000-4000-d000-000000000932', '00000000-0000-4000-b000-000000000902', '00000000-0000-4000-a000-0000000009e1', 'Insa', now() - interval '40 minutes');
-- c is not tagged on a's night 1 (untagging or never tagged; contributions stay in the tables):
-- c's photo, line and stop there must not show in a's Activity.
insert into public.night_photos (night_id, user_id, url, created_at) values
  ('00000000-0000-4000-b000-000000000901', '00000000-0000-4000-a000-0000000009c1', 'test/c/1.jpg', now() - interval '55 minutes');
insert into public.night_lines (id, night_id, user_id, body, created_at) values
  ('00000000-0000-4000-d000-000000000923', '00000000-0000-4000-b000-000000000901', '00000000-0000-4000-a000-0000000009c1', 'Untagged line', now() - interval '54 minutes');
insert into public.night_stop_additions (id, night_id, user_id, name, created_at) values
  ('00000000-0000-4000-d000-000000000933', '00000000-0000-4000-b000-000000000901', '00000000-0000-4000-a000-0000000009c1', 'Untagged stop', now() - interval '53 minutes');
-- d is tagged on b's night 2 and contributes there; b (the owner) blocks d below. a is not
-- blocked by or blocking d, but the night page hides d's contributions, so Activity must too.
insert into public.night_photos (night_id, user_id, url, created_at) values
  ('00000000-0000-4000-b000-000000000902', '00000000-0000-4000-a000-0000000009d1', 'test/d/1.jpg', now() - interval '52 minutes');
insert into public.night_lines (id, night_id, user_id, body, created_at) values
  ('00000000-0000-4000-d000-000000000924', '00000000-0000-4000-b000-000000000902', '00000000-0000-4000-a000-0000000009d1', 'Blocked-by-owner line', now() - interval '51 minutes');
insert into public.night_stop_additions (id, night_id, user_id, name, created_at) values
  ('00000000-0000-4000-d000-000000000934', '00000000-0000-4000-b000-000000000902', '00000000-0000-4000-a000-0000000009d1', 'Blocked-by-owner stop', now() - interval '50 minutes');

-- A line on e's private night 4 (a is tagged but can't read it): not shown.
insert into public.night_lines (id, night_id, user_id, body, created_at) values
  ('00000000-0000-4000-d000-000000000922', '00000000-0000-4000-b000-000000000904', '00000000-0000-4000-a000-0000000009b1', 'hidden', now() - interval '30 minutes');

-- Nudges: b nudges a on night 2 (shown) and on night 6 (muted for that night).
insert into public.verdict_nudges (id, night_id, to_user, from_user, created_at) values
  ('00000000-0000-4000-d000-000000000941', '00000000-0000-4000-b000-000000000902', '00000000-0000-4000-a000-0000000009a1', '00000000-0000-4000-a000-0000000009b1', now() - interval '20 minutes'),
  ('00000000-0000-4000-d000-000000000942', '00000000-0000-4000-b000-000000000906', '00000000-0000-4000-a000-0000000009a1', '00000000-0000-4000-a000-0000000009b1', now() - interval '10 minutes');
-- d (a private account a doesn't follow) nudges a on a's night 1: the push refuses it, so Activity hides it.
insert into public.verdict_nudges (id, night_id, to_user, from_user, created_at) values
  ('00000000-0000-4000-d000-000000000943', '00000000-0000-4000-b000-000000000901', '00000000-0000-4000-a000-0000000009a1', '00000000-0000-4000-a000-0000000009d1', now() - interval '15 minutes');
insert into public.verdict_nudge_mutes (user_id, night_id) values
  ('00000000-0000-4000-a000-0000000009a1', '00000000-0000-4000-b000-000000000906');

-- Blocks last: a blocks f; g blocks a; b blocks d. (The block trigger drops their follows of a.)
insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-0000000009b1', '00000000-0000-4000-a000-0000000009d1'),
  ('00000000-0000-4000-a000-0000000009a1', '00000000-0000-4000-a000-0000000009f1'),
  ('00000000-0000-4000-a000-000000000991', '00000000-0000-4000-a000-0000000009a1');
-- f's like, comment and follow were made before the block. g (who blocked a) likes a's night
-- afterwards (as postgres): the function filters blocks itself.
insert into public.night_likes (night_id, user_id, created_at) values
  ('00000000-0000-4000-b000-000000000901', '00000000-0000-4000-a000-000000000991', now() - interval '1 hour');

create temp table got (call text, id text, kind text, created_at timestamptz, actor_id uuid,
                       actor_username text, actor_display_name text, actor_avatar_url text,
                       night_id uuid, night_owner_id uuid, night_title text, detail text) on commit drop;
grant all on got to authenticated;

-- SET LOCAL (not set_config) so nothing but TAP lines is printed.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000009a1","role":"authenticated"}';
insert into got select 'a', f.* from public.my_activity(50, null) f;
insert into got select 'a/limit2', f.* from public.my_activity(2, null) f;
insert into got select 'a/before', f.* from public.my_activity(50, now() - interval '3 hours') f;
insert into got select 'a/limit0', f.* from public.my_activity(0, null) f;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000009c1","role":"authenticated"}';
insert into got select 'c', f.* from public.my_activity(50, null) f;
set local request.jwt.claims = '{"role":"authenticated"}';
insert into got select 'nobody', f.* from public.my_activity(50, null) f;
reset role;
set local request.jwt.claims = '';

-- anon is refused outright. Run in a block so the error is caught, not fatal.
create temp table anon_check (refused boolean) on commit drop;
do $$
declare
  v_me text := current_user;
  v_ok boolean := false;
begin
  begin
    perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
    set local role anon;
    perform * from public.my_activity(50, null) f;
  exception when insufficient_privilege then
    v_ok := true;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  insert into anon_check values (v_ok);
end $$;


-- 0. Shape, settings and grants ------------------------------------------------------
select ok((select p.prosecdef from pg_proc p where p.oid = 'public.my_activity(integer, timestamptz)'::regprocedure),
          '0: my_activity is SECURITY DEFINER');
select ok(exists (select 1 from pg_proc p, unnest(p.proconfig) c(s)
                  where p.oid = 'public.my_activity(integer, timestamptz)'::regprocedure
                    and c.s in ('search_path=""', 'search_path=')),
          '0: my_activity has search_path = ''''');
select ok(has_function_privilege('authenticated', 'public.my_activity(integer, timestamptz)', 'EXECUTE'),
          '0: authenticated can execute my_activity');
select ok(not has_function_privilege('anon', 'public.my_activity(integer, timestamptz)', 'EXECUTE'),
          '0: anon cannot execute my_activity');
select ok((select refused from anon_check), '0: an anon call is refused with permission denied');
select is((select count(*)::int from got where call = 'nobody'), 0, '0: no signed-in user: no rows');

-- 1. Likes and comments on the caller's nights ------------------------------------------
select is((select count(*)::int from got where call = 'a' and kind = 'like'), 3,
          '1: likes by b and c on night 1 and by b on a''s own private night 5; not a''s own, not blocked f or g');
select ok(exists (select 1 from got where call = 'a' and kind = 'like'
                  and night_id = '00000000-0000-4000-b000-000000000905'),
          '1: a''s own private night still counts for a');
select ok(not exists (select 1 from got where call = 'a' and actor_id in
                      ('00000000-0000-4000-a000-0000000009f1', '00000000-0000-4000-a000-000000000991')),
          '1: nothing from someone a blocked (f) or who blocked a (g)');
select is((select count(*)::int from got where call = 'a' and kind = 'comment'), 1,
          '1: one comment (b''s); not a''s own, not blocked f''s');
select is((select length(detail) from got where call = 'a' and kind = 'comment'), 140,
          '1: a comment''s detail is its first 140 characters');
select ok((select actor_username = 'test_ma_sam' and actor_display_name = 'Sam Okafor'
                  and actor_avatar_url = 'https://example.test/sam.jpg'
           from got where call = 'a' and kind = 'comment'),
          '1: the actor''s username, display name and avatar come back');

-- 2. Tags -------------------------------------------------------------------------------
select is((select count(*)::int from got where call = 'a' and kind = 'tag' and night_id is not null), 2,
          '2: tags on nights 2 and 6 only');
select results_eq($$select actor_username, night_owner_id, night_title from got where call = 'a' and kind = 'tag' and night_id is null$$,
                  $$select username, null::uuid, null::text from public.users where id = '00000000-0000-4000-a000-0000000009d1'$$,
          '2: a is told that d added them, and nothing of the night (20261228201000_numbers_and_homes.sql)');
select is((select count(*)::int from got where call = 'a' and kind = 'tag'
           and night_id = '00000000-0000-4000-b000-000000000902'), 1,
          '2: a night tagged twice (whole night and a stop) is one row');
select is((select night_title from got where call = 'a' and kind = 'tag'
           and night_id = '00000000-0000-4000-b000-000000000902'), 'Karaoke for Kemi',
          '2: the tag carries the night''s title');
select ok(not exists (select 1 from got where call = 'a'
                      and night_id = '00000000-0000-4000-b000-000000000903'),
          '2: a private account a doesn''t follow (d): its night never shows');
select ok(not exists (select 1 from got where call = 'a'
                      and night_id = '00000000-0000-4000-b000-000000000904'),
          '2: a private night (e''s) never shows, tag or line');

-- 3. Shared-night contributions ---------------------------------------------------------
select is((select detail from got where call = 'a' and kind = 'photos'), '2',
          '3: b''s two photos on a''s night are one row with the count; a''s own photo is not a contribution');
select is((select count(*)::int from got where call = 'a' and kind = 'photos'), 1,
          '3: the owner''s own photo on their night is not a contribution');
select is((select detail from got where call = 'a' and kind = 'line'), 'Best wrong turn ever',
          '3: b''s line on a''s night');
select is((select array_agg(detail order by detail) from got where call = 'a' and kind = 'stop'), array['Insa'],
          '3: e''s added stop on b''s night a is tagged on; b''s own stop on b''s night is not a contribution');

select is((select count(*)::int from got where call = 'a' and actor_id = '00000000-0000-4000-a000-0000000009c1'
           and kind in ('photos', 'line', 'stop')), 0,
          '3: an untagged contributor (c) shows no photos, line or stop on a''s night');
select is((select count(*)::int from got where call = 'a' and actor_id = '00000000-0000-4000-a000-0000000009d1'
           and kind in ('photos', 'line', 'stop')), 0,
          '3: a contributor the night''s owner blocked (d) shows no photos, line or stop');

-- 4. Nudges, followers and requests -------------------------------------------------------
select is((select count(*)::int from got where call = 'a' and kind = 'nudge'), 1,
          '4: one nudge; the one on a night a muted is left out');
select is((select count(*)::int from got where call = 'a' and kind = 'nudge'
           and actor_id = '00000000-0000-4000-a000-0000000009d1'), 0,
          '4: a nudge from a private account a doesn''t follow is left out, as the push is');
select is((select night_id from got where call = 'a' and kind = 'nudge'),
          '00000000-0000-4000-b000-000000000902'::uuid, '4: the nudge is for night 2');
select is((select array_agg(actor_username order by actor_username) from got where call = 'a' and kind = 'follower'),
          array['test_ma_sam'], '4: followers: b only (f and g are blocked)');
select is((select array_agg(actor_username) from got where call = 'a' and kind = 'follow_request'),
          array['test_ma_nia'], '4: c''s follow request');
select ok((select bool_and(night_id is null and night_title is null) from got
           where call = 'a' and kind in ('follower', 'follow_request')),
          '4: followers and requests carry no night');

-- night_owner_id: who owns the night, so the app can open comments with the right owner.
select is((select night_owner_id from got where call = 'a' and kind = 'tag'
           and night_id = '00000000-0000-4000-b000-000000000902'),
          '00000000-0000-4000-a000-0000000009b1'::uuid, '4: a tag on b''s night carries b as the night''s owner');
select is((select night_owner_id from got where call = 'a' and kind = 'like'
           and night_id = '00000000-0000-4000-b000-000000000901' limit 1),
          '00000000-0000-4000-a000-0000000009a1'::uuid, '4: a like on a''s own night carries a as the owner');
select ok((select bool_and(night_owner_id is null) from got where call = 'a' and kind in ('follower', 'follow_request')),
          '4: followers and requests carry no owner');

-- 5. Order and paging ------------------------------------------------------------------------
select ok((select bool_and(prev is null or prev >= created_at)
           from (select created_at, lag(created_at) over (order by ord) as prev
                 from (select created_at, row_number() over () as ord from got where call = 'a') x) y),
          '5: newest first');
select is((select array_agg(kind order by created_at desc) from got where call = 'a/limit2'),
          array['nudge', 'stop'], '5: p_limit 2 returns the two newest');
select ok((select bool_and(created_at < now() - interval '3 hours') and count(*) > 0
           from got where call = 'a/before'),
          '5: p_before returns only older rows');
select is((select count(*)::int from got where call = 'a/limit0'), 1, '5: p_limit is clamped to at least 1');

-- 6. Someone else sees their own inbox only ----------------------------------------------------
select is((select count(*)::int from got where call = 'c'), 0,
          '6: c gets nothing of a''s (c''s request to a is a''s activity, not c''s)');

select * from finish();

rollback;
