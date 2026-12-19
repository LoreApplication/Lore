-- supabase/tests/compare_night_tagged.sql
--
-- pgTAP tests for public.compare_night as defined by
-- supabase/held/20261210150000_compare_night_private_anon.sql, which is
-- 20261210220651_compare_night_tagged.sql plus anonymous rows for private copies
-- (both need #132, 20261210205340_private_nights.sql, applied first).
-- That file is held (not live, not replayed by the CLI) until an app build with
-- #145 ships, so apply it by hand before running this suite.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after
-- every file in supabase/migrations is applied there, then
-- supabase/held/20261210150000_compare_night_private_anon.sql:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/compare_night_tagged.sql
--     or  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/compare_night_tagged.sql
-- It is one transaction: it inserts throwaway users, invites, nights, tags,
-- follows and blocks, and the final ROLLBACK undoes all of it. Each check is a
-- pgTAP ok/is line; finish() reports any that failed.
--
-- People (fixed uuids so the script is repeatable). a owns night 1 and tags
-- everyone in the first group except g.
--   a owner     owns night 1 (public), night 8 (private) and night 9 (no tags)
--   b ranked    copy: night 2. Tagged on the night and on a stop
--   c pending   no copy. The main "other tagged friend" caller. c blocks l
--   d blocked   copy: night 4. a blocks d, so d's tag is hidden by a block
--   e cutoff    no copy. e blocks a, so e's tag is hidden by a block
--   f another   no copy, name sorts before c's
--   g outsider  not tagged
--   h aardvark  copy: night 3, name sorts first
--   i twice     two copies: night 5 (older, rank 7) and night 6 (newer, rank 1)
--   j hidden    copy: night 7, private ("Only me")
--   k locked    private account, copy: night 10. a follows k; c and j don't
--   l muted     no copy. Blocked by c only (no block with the owner)
-- A private-account owner (section 10), separate from the people above:
--   m privowner private account, owns night 11 (public) and tags n and o
--   n fan       follows m. copy: night 12
--   o nonfan    doesn't follow m. No copy. Gets no rows for night 11 (privacy audit)
-- Private copies of night 1 (section 11, anonymous rows), all tagged by a:
--   p shy       copy: night 13, private. a blocks p, so p's tag is hidden by a block
--   q quiet     copy: night 14, private. q blocks c
--   r reserved  private account, copy: night 15, private. a follows r; c and j don't
--   s switched  two copies: night 16 (older, public, rank 8) and 17 (newer, private)

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(47);

-- users_require_invite refuses a public.users row without an invites row for
-- it, so the invites go in first (as in supabase/seed/perf_seed.sql).
insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-00000000000a', 'owner@test.local'),
  ('00000000-0000-4000-a000-00000000000b', 'ranked@test.local'),
  ('00000000-0000-4000-a000-00000000000c', 'pending@test.local'),
  ('00000000-0000-4000-a000-00000000000d', 'blocked@test.local'),
  ('00000000-0000-4000-a000-00000000000e', 'cutoff@test.local'),
  ('00000000-0000-4000-a000-00000000000f', 'another@test.local'),
  ('00000000-0000-4000-a000-000000000010', 'outsider@test.local'),
  ('00000000-0000-4000-a000-000000000011', 'aardvark@test.local'),
  ('00000000-0000-4000-a000-000000000012', 'twice@test.local'),
  ('00000000-0000-4000-a000-000000000013', 'hidden@test.local'),
  ('00000000-0000-4000-a000-000000000014', 'locked@test.local'),
  ('00000000-0000-4000-a000-000000000015', 'muted@test.local'),
  ('00000000-0000-4000-a000-000000000016', 'privowner@test.local'),
  ('00000000-0000-4000-a000-000000000017', 'fan@test.local'),
  ('00000000-0000-4000-a000-000000000018', 'nonfan@test.local'),
  ('00000000-0000-4000-a000-000000000019', 'shy@test.local'),
  ('00000000-0000-4000-a000-00000000001a', 'quiet@test.local'),
  ('00000000-0000-4000-a000-00000000001b', 'reserved@test.local'),
  ('00000000-0000-4000-a000-00000000001c', 'switched@test.local');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'COMPARE-TEST'
from auth.users u
where u.email like '%@test.local'
  and u.id::text like '00000000-0000-4000-a000-%'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-00000000000a', 'test_owner', 'Owner'),
  ('00000000-0000-4000-a000-00000000000b', 'test_ranked', 'Ranked'),
  ('00000000-0000-4000-a000-00000000000c', 'test_pending', 'Pending'),
  ('00000000-0000-4000-a000-00000000000d', 'test_blocked', 'Blocked'),
  ('00000000-0000-4000-a000-00000000000e', 'test_cutoff', 'Cutoff'),
  ('00000000-0000-4000-a000-00000000000f', 'test_another', 'Another'),
  ('00000000-0000-4000-a000-000000000010', 'test_outsider', 'Outsider'),
  ('00000000-0000-4000-a000-000000000011', 'test_aardvark', 'Aardvark'),
  ('00000000-0000-4000-a000-000000000012', 'test_twice', 'Twice'),
  ('00000000-0000-4000-a000-000000000013', 'test_hidden', 'Hidden'),
  ('00000000-0000-4000-a000-000000000014', 'test_locked', 'Locked'),
  ('00000000-0000-4000-a000-000000000015', 'test_muted', 'Muted'),
  ('00000000-0000-4000-a000-000000000016', 'test_privowner', 'Privowner'),
  ('00000000-0000-4000-a000-000000000017', 'test_fan', 'Fan'),
  ('00000000-0000-4000-a000-000000000018', 'test_nonfan', 'Nonfan'),
  ('00000000-0000-4000-a000-000000000019', 'test_shy', 'Shy'),
  ('00000000-0000-4000-a000-00000000001a', 'test_quiet', 'Quiet'),
  ('00000000-0000-4000-a000-00000000001b', 'test_reserved', 'Reserved'),
  ('00000000-0000-4000-a000-00000000001c', 'test_switched', 'Switched')
  on conflict (id) do nothing;   -- in case a trigger on auth.users already made them

-- a follows k and r, and n follows m, while k, r and m are still public; then
-- they go private (as postgres, which the is_private guard allows; the app uses
-- set_account_private).
insert into public.follows (follower_id, following_id) values
  ('00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-a000-000000000014'),
  ('00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-a000-00000000001b'),
  ('00000000-0000-4000-a000-000000000017', '00000000-0000-4000-a000-000000000016');
update public.users set is_private = true
where id in ('00000000-0000-4000-a000-000000000014', '00000000-0000-4000-a000-000000000016',
             '00000000-0000-4000-a000-00000000001b');

insert into public.nights (id, user_id, title, person, date, bucket, rank_index, tagged_from_night_id,
                           visibility, created_at) values
  -- a's nights
  ('00000000-0000-4000-b000-000000000001', '00000000-0000-4000-a000-00000000000a', 'Test night', '', '2026-12-01', 'loved', 0, null, 'public',  now() - interval '9 days'),
  ('00000000-0000-4000-b000-000000000008', '00000000-0000-4000-a000-00000000000a', 'Private', '', '2026-12-02', 'fine', 1, null, 'private', now() - interval '9 days'),
  ('00000000-0000-4000-b000-000000000009', '00000000-0000-4000-a000-00000000000a', 'Alone',   '', '2026-12-03', 'meh',  2, null, 'public',  now() - interval '9 days'),
  -- copies of night 1
  ('00000000-0000-4000-b000-000000000002', '00000000-0000-4000-a000-00000000000b', 'Test night', '', '2026-12-01', 'fine',  2, '00000000-0000-4000-b000-000000000001', 'public',  now() - interval '5 days'),
  ('00000000-0000-4000-b000-000000000003', '00000000-0000-4000-a000-000000000011', 'Test night', '', '2026-12-01', 'meh',   5, '00000000-0000-4000-b000-000000000001', 'public',  now() - interval '4 days'),
  ('00000000-0000-4000-b000-000000000004', '00000000-0000-4000-a000-00000000000d', 'Test night', '', '2026-12-01', 'loved', 3, '00000000-0000-4000-b000-000000000001', 'public',  now() - interval '4 days'),
  ('00000000-0000-4000-b000-000000000005', '00000000-0000-4000-a000-000000000012', 'Test night', '', '2026-12-01', 'meh',   7, '00000000-0000-4000-b000-000000000001', 'public',  now() - interval '3 days'),
  ('00000000-0000-4000-b000-000000000006', '00000000-0000-4000-a000-000000000012', 'Test night', '', '2026-12-01', 'loved', 1, '00000000-0000-4000-b000-000000000001', 'public',  now() - interval '1 day'),
  ('00000000-0000-4000-b000-000000000007', '00000000-0000-4000-a000-000000000013', 'Test night', '', '2026-12-01', 'fine',  4, '00000000-0000-4000-b000-000000000001', 'private', now() - interval '2 days'),
  ('00000000-0000-4000-b000-00000000000a', '00000000-0000-4000-a000-000000000014', 'Test night', '', '2026-12-01', 'fine',  6, '00000000-0000-4000-b000-000000000001', 'public',  now() - interval '2 days'),
  -- m's night (m is a private account; the night itself is public) and n's copy
  ('00000000-0000-4000-b000-00000000000b', '00000000-0000-4000-a000-000000000016', 'Private owner', '', '2026-12-04', 'loved', 0, null, 'public', now() - interval '6 days'),
  ('00000000-0000-4000-b000-00000000000c', '00000000-0000-4000-a000-000000000017', 'Private owner', '', '2026-12-04', 'meh',   3, '00000000-0000-4000-b000-00000000000b', 'public', now() - interval '2 days'),
  -- private copies of night 1 (section 11)
  ('00000000-0000-4000-b000-00000000000d', '00000000-0000-4000-a000-000000000019', 'Test night', '', '2026-12-01', 'loved', 2, '00000000-0000-4000-b000-000000000001', 'private', now() - interval '2 days'),
  ('00000000-0000-4000-b000-00000000000e', '00000000-0000-4000-a000-00000000001a', 'Test night', '', '2026-12-01', 'fine',  3, '00000000-0000-4000-b000-000000000001', 'private', now() - interval '2 days'),
  ('00000000-0000-4000-b000-00000000000f', '00000000-0000-4000-a000-00000000001b', 'Test night', '', '2026-12-01', 'meh',   4, '00000000-0000-4000-b000-000000000001', 'private', now() - interval '2 days'),
  ('00000000-0000-4000-b000-000000000010', '00000000-0000-4000-a000-00000000001c', 'Test night', '', '2026-12-01', 'loved', 8, '00000000-0000-4000-b000-000000000001', 'public',  now() - interval '3 days'),
  ('00000000-0000-4000-b000-000000000011', '00000000-0000-4000-a000-00000000001c', 'Test night', '', '2026-12-01', 'meh',   9, '00000000-0000-4000-b000-000000000001', 'private', now() - interval '1 day');

insert into public.stops (id, night_id, name, category) values
  ('00000000-0000-4000-c000-000000000001', '00000000-0000-4000-b000-000000000001', 'Test stop', 'Drinks');

-- Tags go in before the blocks: the block guard trigger refuses a tag across a block.
insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id)
select '00000000-0000-4000-b000-000000000001'::uuid, x.id::uuid, '00000000-0000-4000-a000-00000000000a'::uuid, null::uuid
from (values ('00000000-0000-4000-a000-00000000000b'), ('00000000-0000-4000-a000-00000000000c'),
             ('00000000-0000-4000-a000-00000000000d'), ('00000000-0000-4000-a000-00000000000e'),
             ('00000000-0000-4000-a000-00000000000f'), ('00000000-0000-4000-a000-000000000011'),
             ('00000000-0000-4000-a000-000000000012'), ('00000000-0000-4000-a000-000000000013'),
             ('00000000-0000-4000-a000-000000000014'), ('00000000-0000-4000-a000-000000000015'),
             ('00000000-0000-4000-a000-000000000019'), ('00000000-0000-4000-a000-00000000001a'),
             ('00000000-0000-4000-a000-00000000001b'), ('00000000-0000-4000-a000-00000000001c')) as x(id)
union all
-- b again, on a stop: still one row for b
select '00000000-0000-4000-b000-000000000001', '00000000-0000-4000-a000-00000000000b',
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-c000-000000000001'
union all
-- c on the private night 8
select '00000000-0000-4000-b000-000000000008', '00000000-0000-4000-a000-00000000000c',
       '00000000-0000-4000-a000-00000000000a', null
union all
-- m tags n and o on night 11
select '00000000-0000-4000-b000-00000000000b', '00000000-0000-4000-a000-000000000017',
       '00000000-0000-4000-a000-000000000016', null
union all
select '00000000-0000-4000-b000-00000000000b', '00000000-0000-4000-a000-000000000018',
       '00000000-0000-4000-a000-000000000016', null;

insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-a000-00000000000d'),  -- a blocks d
  ('00000000-0000-4000-a000-00000000000e', '00000000-0000-4000-a000-00000000000a'),  -- e blocks a
  ('00000000-0000-4000-a000-00000000000c', '00000000-0000-4000-a000-000000000015'),  -- c blocks l
  ('00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-a000-000000000019'),  -- a blocks p
  ('00000000-0000-4000-a000-00000000001a', '00000000-0000-4000-a000-00000000000c');  -- q blocks c

create temp table got (caller text, pos int, user_id uuid, night_id uuid, bucket text,
                       rank_index int, is_owner boolean, username text, display_name text,
                       avatar_url text, status text) on commit drop;
grant all on got to authenticated;

-- Each call's rows, in the order the function returns them. SET LOCAL (not
-- set_config) so nothing but TAP lines is printed.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000000a","role":"authenticated"}';
insert into got select 'owner', row_number() over (), f.user_id, f.night_id, f.bucket, f.rank_index, f.is_owner, f.username, f.display_name, f.avatar_url, f.status from public.compare_night('00000000-0000-4000-b000-000000000001') f;
insert into got select 'owner/again', row_number() over (), f.user_id, f.night_id, f.bucket, f.rank_index, f.is_owner, f.username, f.display_name, f.avatar_url, f.status from public.compare_night('00000000-0000-4000-b000-000000000001') f;
insert into got select 'owner/private', row_number() over (), f.user_id, f.night_id, f.bucket, f.rank_index, f.is_owner, f.username, f.display_name, f.avatar_url, f.status from public.compare_night('00000000-0000-4000-b000-000000000008') f;
insert into got select 'owner/untagged', row_number() over (), f.user_id, f.night_id, f.bucket, f.rank_index, f.is_owner, f.username, f.display_name, f.avatar_url, f.status from public.compare_night('00000000-0000-4000-b000-000000000009') f;
insert into got select 'owner/missing', row_number() over (), f.user_id, f.night_id, f.bucket, f.rank_index, f.is_owner, f.username, f.display_name, f.avatar_url, f.status from public.compare_night('00000000-0000-4000-b000-0000000000ff') f;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000000c","role":"authenticated"}';
insert into got select 'pending', row_number() over (), f.user_id, f.night_id, f.bucket, f.rank_index, f.is_owner, f.username, f.display_name, f.avatar_url, f.status from public.compare_night('00000000-0000-4000-b000-000000000001') f;
insert into got select 'pending/private', row_number() over (), f.user_id, f.night_id, f.bucket, f.rank_index, f.is_owner, f.username, f.display_name, f.avatar_url, f.status from public.compare_night('00000000-0000-4000-b000-000000000008') f;
insert into got select 'pending/untagged', row_number() over (), f.user_id, f.night_id, f.bucket, f.rank_index, f.is_owner, f.username, f.display_name, f.avatar_url, f.status from public.compare_night('00000000-0000-4000-b000-000000000009') f;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000013","role":"authenticated"}';
insert into got select 'hidden', row_number() over (), f.user_id, f.night_id, f.bucket, f.rank_index, f.is_owner, f.username, f.display_name, f.avatar_url, f.status from public.compare_night('00000000-0000-4000-b000-000000000001') f;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000000d","role":"authenticated"}';
insert into got select 'blocked', row_number() over (), f.user_id, f.night_id, f.bucket, f.rank_index, f.is_owner, f.username, f.display_name, f.avatar_url, f.status from public.compare_night('00000000-0000-4000-b000-000000000001') f;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000000e","role":"authenticated"}';
insert into got select 'cutoff', row_number() over (), f.user_id, f.night_id, f.bucket, f.rank_index, f.is_owner, f.username, f.display_name, f.avatar_url, f.status from public.compare_night('00000000-0000-4000-b000-000000000001') f;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000010","role":"authenticated"}';
insert into got select 'outsider', row_number() over (), f.user_id, f.night_id, f.bucket, f.rank_index, f.is_owner, f.username, f.display_name, f.avatar_url, f.status from public.compare_night('00000000-0000-4000-b000-000000000001') f;
set local request.jwt.claims = '{"role":"authenticated"}';
insert into got select 'nobody', row_number() over (), f.user_id, f.night_id, f.bucket, f.rank_index, f.is_owner, f.username, f.display_name, f.avatar_url, f.status from public.compare_night('00000000-0000-4000-b000-000000000001') f;
-- Section 10: the private-account owner m, a tagged friend who follows m (n),
-- and one who doesn't (o).
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000016","role":"authenticated"}';
insert into got select 'privowner', row_number() over (), f.user_id, f.night_id, f.bucket, f.rank_index, f.is_owner, f.username, f.display_name, f.avatar_url, f.status from public.compare_night('00000000-0000-4000-b000-00000000000b') f;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000017","role":"authenticated"}';
insert into got select 'fan', row_number() over (), f.user_id, f.night_id, f.bucket, f.rank_index, f.is_owner, f.username, f.display_name, f.avatar_url, f.status from public.compare_night('00000000-0000-4000-b000-00000000000b') f;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000018","role":"authenticated"}';
insert into got select 'nonfan', row_number() over (), f.user_id, f.night_id, f.bucket, f.rank_index, f.is_owner, f.username, f.display_name, f.avatar_url, f.status from public.compare_night('00000000-0000-4000-b000-00000000000b') f;
reset role;
set local request.jwt.claims = '';

-- Section 11: the same two calls with the blocks on p and q lifted, to show it is
-- the block that keeps them out (p: a blocks p; q: q blocks c).
delete from public.blocks
where (blocker_id, blocked_id) in (('00000000-0000-4000-a000-00000000000a'::uuid, '00000000-0000-4000-a000-000000000019'::uuid),
                                   ('00000000-0000-4000-a000-00000000001a'::uuid, '00000000-0000-4000-a000-00000000000c'::uuid));
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000000a","role":"authenticated"}';
insert into got select 'owner/unblocked', row_number() over (), f.user_id, f.night_id, f.bucket, f.rank_index, f.is_owner, f.username, f.display_name, f.avatar_url, f.status from public.compare_night('00000000-0000-4000-b000-000000000001') f;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000000c","role":"authenticated"}';
insert into got select 'pending/unblocked', row_number() over (), f.user_id, f.night_id, f.bucket, f.rank_index, f.is_owner, f.username, f.display_name, f.avatar_url, f.status from public.compare_night('00000000-0000-4000-b000-000000000001') f;
reset role;
set local request.jwt.claims = '';

-- Usernames per call, in the order returned.
create temp view seen as
select g.caller, string_agg(u.username, ',' order by g.pos) as who
from got g join public.users u on u.id = g.user_id
group by g.caller;

-- anon is refused outright. Run in a block so the error is caught, not fatal.
create temp table anon_check (refused boolean, msg text) on commit drop;
do $$
declare
  v_me  text := current_user;  -- switched back to this, not RESET ROLE
  v_ok  boolean := false;
  v_msg text;
begin
  begin
    perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
    set local role anon;
    perform * from public.compare_night('00000000-0000-4000-b000-000000000001') f;
  exception when insufficient_privilege then
    v_ok := true;
    v_msg := sqlerrm;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  insert into anon_check values (v_ok, v_msg);
end $$;


-- 0. Grants and settings ---------------------------------------------------------------
select ok(to_regprocedure('public.compare_night(uuid)') is not null,
          '0: public.compare_night(uuid) exists');
select ok(has_function_privilege('authenticated', 'public.compare_night(uuid)', 'EXECUTE'),
          '0: authenticated can execute compare_night');
select ok(not has_function_privilege('anon', 'public.compare_night(uuid)', 'EXECUTE'),
          '0: anon can''t execute compare_night');
select ok((select p.proacl is not null from pg_proc p where p.oid = 'public.compare_night(uuid)'::regprocedure)
          and not exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
                          where p.oid = 'public.compare_night(uuid)'::regprocedure
                            and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
          '0: PUBLIC can''t execute compare_night');
select ok((select p.prosecdef from pg_proc p where p.oid = 'public.compare_night(uuid)'::regprocedure),
          '0: compare_night is SECURITY DEFINER');
select ok(exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                  where p.oid = 'public.compare_night(uuid)'::regprocedure and c.setting like 'search_path=%'),
          '0: compare_night has a pinned search_path');
select ok((select refused and msg like 'permission denied%' from anon_check),
          '0: anon gets permission denied');

-- 1. The owner: owner; ranked by name (Aardvark, Locked, Ranked, Twice); then
--    not yet ranked by name (Another, Muted, Pending). Not d (a blocked d), not e
--    (e blocked a), not j (only copy is private). k is a private account a follows.
select is((select who from seen where caller = 'owner'),
          'test_owner,test_aardvark,test_locked,test_ranked,test_twice,test_another,test_muted,test_pending',
          '1: owner sees owner, ranked friends by name, then not-yet-ranked by name');
select ok(exists (select 1 from got where caller = 'owner' and pos = 1 and is_owner
                  and night_id = '00000000-0000-4000-b000-000000000001' and bucket = 'loved' and rank_index = 0),
          '1: the owner''s row has the night, bucket and rank');
select ok(exists (select 1 from got where caller = 'owner' and user_id = '00000000-0000-4000-a000-00000000000b'
                  and night_id = '00000000-0000-4000-b000-000000000002' and bucket = 'fine' and rank_index = 2
                  and not is_owner),
          '1: the ranked friend''s row has their copy, bucket and rank');
select ok(not exists (select 1 from got where caller = 'owner'
                      and user_id in ('00000000-0000-4000-a000-00000000000c',
                                      '00000000-0000-4000-a000-00000000000f',
                                      '00000000-0000-4000-a000-000000000015')
                      and (night_id is not null or bucket is not null or rank_index is not null or is_owner)),
          '1: not-yet-ranked rows have no night, bucket, rank or owner flag');

-- 2. Another tagged friend (c), who blocked l. Same people, except:
--    * d: a blocked d, so d's tag is hidden by a block. d HAS a ranked copy, so only
--      the tag check on the ranked copies hides d here (c has no block with d).
--    * l: hidden only by the caller's own block (c blocks l), the final filter.
--    * k: a private account c doesn't follow.
--    * c is listed as not yet ranked (their own "You haven't ranked yet." row).
select is((select who from seen where caller = 'pending'),
          'test_owner,test_aardvark,test_ranked,test_twice,test_another,test_pending',
          '2: blocked friend with a ranked copy, caller''s own block and private account are all hidden');

-- 3. The caller's own not-yet-ranked row (c, tagged, no copy): null night, bucket and
--    rank, not owner, in the not-yet-ranked group.
select is((select count(*)::int from got where caller = 'pending' and user_id = '00000000-0000-4000-a000-00000000000c'
             and night_id is null and bucket is null and rank_index is null and not is_owner
             and pos > (select max(pos) from got where caller = 'pending' and night_id is not null)),
          1,
          '3: a tagged caller who hasn''t ranked gets their own row with the not-yet-ranked group');

-- 4. Two copies by one friend (i): one row, the newer copy (night 6, rank 1).
select ok((select count(*) from got where caller = 'owner' and user_id = '00000000-0000-4000-a000-000000000012') = 1
          and exists (select 1 from got where caller = 'owner' and user_id = '00000000-0000-4000-a000-000000000012'
                      and night_id = '00000000-0000-4000-b000-000000000006' and rank_index = 1),
          '4: two copies by one friend -> one row, the newest copy');

-- 5. Private copy (j): hidden from others (checks 1 and 2), shown to j as ranked.
select is((select who from seen where caller = 'hidden'),
          'test_owner,test_aardvark,test_hidden,test_ranked,test_twice,test_another,test_muted,test_pending',
          '5: the friend with a private copy sees themselves as ranked');
select ok(exists (select 1 from got where caller = 'hidden' and user_id = '00000000-0000-4000-a000-000000000013'
                  and night_id = '00000000-0000-4000-b000-000000000007' and rank_index = 4),
          '5: a private copy is shown to its owner');

-- 6. Private night (8): the owner gets their row and c as not yet ranked; c gets nothing.
select is((select who from seen where caller = 'owner/private'), 'test_owner,test_pending',
          '6: the owner of a private night sees their row and the tagged friend');
select is((select count(*)::int from got where caller = 'pending/private'), 0,
          '6: a tagged friend gets no rows for a private night');

-- 7. A night with no tags: the owner gets only their own row; anyone else nothing.
select is((select who from seen where caller = 'owner/untagged'), 'test_owner',
          '7: a night with no tags -> only the owner''s row, for the owner');
select is((select count(*)::int from got where caller = 'pending/untagged'), 0,
          '7: a night with no tags -> nothing for anyone else');

-- 8. No rows: a missing night id, an untagged user, a tag hidden by a block either way
--    (d was blocked by a, e blocked a), and a session with no user id.
select is((select count(*)::int from got where caller = 'owner/missing'), 0, '8: a missing night id gets no rows');
select is((select count(*)::int from got where caller = 'outsider'), 0, '8: an untagged user gets no rows');
select is((select count(*)::int from got where caller = 'blocked'), 0, '8: a tag hidden by the owner''s block gets no rows');
select is((select count(*)::int from got where caller = 'cutoff'), 0, '8: a tag hidden by the friend''s block gets no rows');
select is((select count(*)::int from got where caller = 'nobody'), 0, '8: a session with no user id gets no rows');

-- 9. Nobody appears twice for any call.
select ok(not exists (select 1 from got where status <> 'private' group by caller, user_id having count(*) > 1),
          '9: nobody appears twice in any call');

-- 10. A private-account owner (m), the nights rule (private_accounts_hide_nights):
--     a tagged friend who follows m gets every row; one who doesn't (o) gets none,
--     because the night is unreadable to them (privacy audit, Dec 17,
--     20261217230000_privacy_audit_fixes.sql). Before that fix o got every row but
--     m's, which told o who else was there and how they ranked a night o can't see.
--     m looking at their own night is unaffected.
select is((select count(*)::int from got where caller = 'nonfan'), 0,
          '10: a tagged friend who doesn''t follow a private owner gets no rows at all');
select ok(not exists (select 1 from got where caller = 'nonfan'
                      and (is_owner or user_id = '00000000-0000-4000-a000-000000000016')),
          '10: no owner row (no bucket or rank) for a non-follower of a private owner');
select is((select who from seen where caller = 'fan'), 'test_privowner,test_fan,test_nonfan',
          '10: a tagged friend who follows a private owner sees the owner first');
select ok(exists (select 1 from got where caller = 'fan' and pos = 1 and is_owner
                  and user_id = '00000000-0000-4000-a000-000000000016'
                  and night_id = '00000000-0000-4000-b000-00000000000b' and bucket = 'loved' and rank_index = 0),
          '10: the follower gets the private owner''s bucket and rank');
select is((select who from seen where caller = 'privowner'), 'test_privowner,test_fan,test_nonfan',
          '10: a private owner still sees their own row and every tagged friend');
select ok(exists (select 1 from got where caller = 'fan' and user_id = '00000000-0000-4000-a000-000000000018'
                  and night_id is null and not is_owner),
          '10: the follower still sees the non-follower as not yet ranked');

-- 11. Private copies (20261210150000): a tagged friend whose newest copy is private
--     and not the caller's comes back as one anonymous row, after everyone else.
--     Owner a: j, q, r (a follows r) and s (newest copy private) -> 4. Not p: a blocks p.
--     c: j and s -> 2. Not p (tag hidden by a's block), q (q blocks c), r (private
--     account c doesn't follow). j: q and s -> 2; j's own private copy is ranked.
select is((select count(*)::int from got where caller = 'owner' and status = 'private'), 4,
          '11: the owner gets one anonymous row per friend with a private copy');
select is((select count(*)::int from got where caller = 'pending' and status = 'private'), 2,
          '11: another tagged friend gets anonymous rows only for people they could see');
select is((select count(*)::int from got where caller = 'hidden' and status = 'private'), 2,
          '11: a friend with a private copy sees other private copies as anonymous rows');
select ok(not exists (select 1 from got where caller = 'hidden' and status = 'private'
                      and (user_id is not null or night_id is not null))
          and exists (select 1 from got where caller = 'hidden' and status = 'ranked'
                      and user_id = '00000000-0000-4000-a000-000000000013'),
          '11: the caller''s own private copy is ranked for them, not anonymous');
select ok(not exists (select 1 from got where status = 'private'
                      and (user_id is not null or username is not null or display_name is not null
                           or avatar_url is not null or night_id is not null or bucket is not null
                           or rank_index is not null or is_owner)),
          '11: anonymous rows carry no user id, name, avatar, night, bucket, rank or owner flag');
select ok(not exists (select 1 from got
                      where user_id in ('00000000-0000-4000-a000-000000000019', '00000000-0000-4000-a000-00000000001a',
                                        '00000000-0000-4000-a000-00000000001b', '00000000-0000-4000-a000-00000000001c')
                         or night_id in ('00000000-0000-4000-b000-00000000000d', '00000000-0000-4000-b000-00000000000e',
                                         '00000000-0000-4000-b000-00000000000f', '00000000-0000-4000-b000-000000000010',
                                         '00000000-0000-4000-b000-000000000011')),
          '11: no call returns a private-copy friend''s id or any of their copies');
select ok(not exists (select 1 from got where caller = 'owner' and status = 'ranked'
                      and (night_id = '00000000-0000-4000-b000-000000000010' or rank_index = 8)),
          '11: a newest private copy hides an older public copy too (no fallback to it)');
select ok((select count(*) from got where caller = 'owner/unblocked' and status = 'private') = 5
          -- c: j and s as before, plus q (q's block on c is gone) and p (a's block on p
          -- no longer hides p's tag)
          and (select count(*) from got where caller = 'pending/unblocked' and status = 'private') = 4,
          '11: a blocked friend (either way) with a private copy gets no row, not even an anonymous one');
select ok(not exists (select 1 from got where caller in ('blocked', 'cutoff', 'outsider', 'nobody', 'pending/private')),
          '11: callers who get no rows still get no anonymous rows');
select ok((select min(pos) from got where caller = 'owner' and status = 'private')
          > (select max(pos) from got where caller = 'owner' and status <> 'private')
          and (select min(pos) from got where caller = 'pending' and status = 'private')
          > (select max(pos) from got where caller = 'pending' and status <> 'private'),
          '11: anonymous rows come after the not-yet-ranked group');
select is((select string_agg(status, ',' order by pos) from got where caller = 'owner'),
          'owner,ranked,ranked,ranked,ranked,not_ranked,not_ranked,not_ranked,private,private,private,private',
          '11: the owner''s rows in order of status');
select ok((select array_agg(row(user_id, night_id, bucket, rank_index, is_owner, status)::text order by pos)
           from got where caller = 'owner')
          = (select array_agg(row(user_id, night_id, bucket, rank_index, is_owner, status)::text order by pos)
             from got where caller = 'owner/again'),
          '11: the same call twice returns the same rows in the same order');
select ok(not exists (select 1 from got where status not in ('owner', 'ranked', 'not_ranked', 'private'))
          and not exists (select 1 from got where status = 'owner' and not is_owner)
          and not exists (select 1 from got where status = 'ranked' and (night_id is null or is_owner))
          and not exists (select 1 from got where status = 'not_ranked' and (night_id is not null or user_id is null)),
          '11: status matches each row''s kind');
select ok((select 'status' = any (p.proargnames) from pg_proc p where p.oid = 'public.compare_night(uuid)'::regprocedure),
          '11: compare_night returns a status column');
select ok((select p.prosrc ~ 'not_ranked' and p.prosrc ~ 'visibility' from pg_proc p
           where p.oid = 'public.compare_night(uuid)'::regprocedure),
          '11: the body still has the words #132''s section 5 looks for to keep it');

select * from finish();

rollback;
