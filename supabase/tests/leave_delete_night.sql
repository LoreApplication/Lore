-- supabase/tests/leave_delete_night.sql
--
-- pgTAP tests for supabase/migrations/20261215171341_leave_delete_night.sql:
-- the owner can delete a night, a tagged person can leave one, and nobody else
-- can do either or learn anything by trying. Rejoining, and staying off a night
-- you left, are in leave_rejoin_night.sql.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after
-- every file in supabase/migrations is applied there:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/leave_delete_night.sql
--     or  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/leave_delete_night.sql
-- It is one transaction: everything it inserts is undone by the final ROLLBACK.
--
-- People (fixed uuids so the script is repeatable), ...-a000-0000000ded0X
--   1 owner     owns the main night, the other night and the private night
--   2 tagged    tagged on the main night (whole night and one stop), has a copy
--   3 friend    tagged on the main night, has a copy, never leaves, adds to it
--   4 stranger  no connection
--   5 blocked   tagged on the private night, then blocked by the owner
--   6 mutual    tagged on the main night; the owner and they follow each other;
--               has a night of their own that day, not a copy
--   7 pal       not tagged; a stop on their own night is linked to the main night
-- Nights, ...-b000-0000000ded0X
--   1 main (deleted in 6)   2 other (a control)   3 private
--   4 tagged's copy of 1    5 friend's copy of 1
--   6 mutual's own night    7 pal's own night
-- Stops, ...-c000-0000000ded0X
--   1 and 2 on main         3 on other
--   4 tagged's copy of stop 1    5 friend's copy of stop 1    8 friend's copy of stop 2
--   6 mutual's, same place and time as stop 1, linked by link_my_night in 5
--   7 pal's, linked to stop 1
--
-- What it covers
--   1. Grants: authenticated can run both, anon and PUBLIC can't.
--   2. A stranger, and a tagged person, can't delete the night; a stranger's
--      leave does nothing; the answers match those for a night that isn't there.
--   3. anon and a session with no user id are refused.
--   4. A tagged person leaves: their tags go, their copy stays, unlinked and
--      recorded as leave_shared_night records it, and nothing of anyone else's
--      changes. Leaving twice is fine. The owner calling leave_night does nothing.
--   5. Leaving a night you have your own night for: it is not linked again, not
--      by your next save, the owner's, or a new tag. And leaving works on a
--      private night after a block.
--   6. The owner deletes: the night and everything on it go, contributions
--      included. Friends' nights stay, unlinked from it and still linked with
--      each other. Saved places and reports stay, other nights are untouched.
--      People who had left keep their nights, unlinked, and get automatic
--      linking back for them, except a night they tapped Leave on themselves
--      (20261215171347_leave_delete_night_fixes.sql).
--
-- Every insert and update here names this file's own ids, so it never writes to
-- or locks a real row. (The functions under test still take link_my_night's
-- advisory lock for the fixture dates while the transaction is open.)
--   7. The answer lists only the caller's own files for that night, and only once
--      the night is gone. Asking again gives the same list.
--   8. The plain table delete is still not possible from the app.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';

select plan(84);

-- Setup ------------------------------------------------------------------------------------
insert into auth.users (id, email)
select ('00000000-0000-4000-a000-0000000ded0' || i)::uuid, 'ded-' || i || '@test.local'
from generate_series(1, 7) as i;

-- Only this file's ids, never a real account that happens to match an email pattern.
insert into public.invites (inviter_id, invitee_id, code_used)
select null, ('00000000-0000-4000-a000-0000000ded0' || i)::uuid, 'DED-TEST'
from generate_series(1, 7) as i
where not exists (select 1 from public.invites v
                  where v.invitee_id = ('00000000-0000-4000-a000-0000000ded0' || i)::uuid);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-0000000ded01', 'test_ded_owner', 'Owner'),
  ('00000000-0000-4000-a000-0000000ded02', 'test_ded_tagged', 'Tagged'),
  ('00000000-0000-4000-a000-0000000ded03', 'test_ded_friend', 'Friend'),
  ('00000000-0000-4000-a000-0000000ded04', 'test_ded_stranger', 'Stranger'),
  ('00000000-0000-4000-a000-0000000ded05', 'test_ded_blocked', 'Blocked'),
  ('00000000-0000-4000-a000-0000000ded06', 'test_ded_mutual', 'Mutual'),
  ('00000000-0000-4000-a000-0000000ded07', 'test_ded_pal', 'Pal')
  on conflict (id) do nothing;   -- in case a trigger on auth.users already made them

insert into public.follows (follower_id, following_id) values
  ('00000000-0000-4000-a000-0000000ded01', '00000000-0000-4000-a000-0000000ded06'),
  ('00000000-0000-4000-a000-0000000ded06', '00000000-0000-4000-a000-0000000ded01');

insert into public.nights (id, user_id, title, person, date, bucket, rank_index, visibility) values
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded01', 'DED main', '', '2026-12-01', 'loved', 0, 'public'),
  ('00000000-0000-4000-b000-0000000ded02', '00000000-0000-4000-a000-0000000ded01', 'DED other', '', '2026-12-02', 'loved', 1, 'public'),
  ('00000000-0000-4000-b000-0000000ded03', '00000000-0000-4000-a000-0000000ded01', 'DED private', '', '2026-12-03', 'fine', 0, 'private'),
  ('00000000-0000-4000-b000-0000000ded06', '00000000-0000-4000-a000-0000000ded06', 'DED mutual night', '', '2026-12-01', 'loved', 0, 'public'),
  ('00000000-0000-4000-b000-0000000ded07', '00000000-0000-4000-a000-0000000ded07', 'DED pal night', '', '2026-12-01', 'loved', 0, 'public');

insert into public.nights (id, user_id, title, person, date, bucket, rank_index, visibility, tagged_from_night_id) values
  ('00000000-0000-4000-b000-0000000ded04', '00000000-0000-4000-a000-0000000ded02', 'DED tagged copy', '', '2026-12-01', 'fine', 0, 'public',
   '00000000-0000-4000-b000-0000000ded01'),
  ('00000000-0000-4000-b000-0000000ded05', '00000000-0000-4000-a000-0000000ded03', 'DED friend copy', '', '2026-12-01', 'loved', 0, 'public',
   '00000000-0000-4000-b000-0000000ded01');

insert into public.stops (id, night_id, name, category, sort_order, bucket, category_rank) values
  ('00000000-0000-4000-c000-0000000ded01', '00000000-0000-4000-b000-0000000ded01', 'DED stop one', 'Dinner', 0, 'loved', 0),
  ('00000000-0000-4000-c000-0000000ded02', '00000000-0000-4000-b000-0000000ded01', 'DED stop two', 'Bar', 1, 'fine', 0),
  ('00000000-0000-4000-c000-0000000ded03', '00000000-0000-4000-b000-0000000ded02', 'DED other stop', 'Bar', 0, 'loved', 0),
  ('00000000-0000-4000-c000-0000000ded04', '00000000-0000-4000-b000-0000000ded04', 'DED stop one', 'Dinner', 0, 'fine', 0),
  ('00000000-0000-4000-c000-0000000ded05', '00000000-0000-4000-b000-0000000ded05', 'DED stop one', 'Dinner', 0, 'loved', 0),
  ('00000000-0000-4000-c000-0000000ded08', '00000000-0000-4000-b000-0000000ded05', 'DED stop two', 'Bar', 1, 'loved', 0),
  ('00000000-0000-4000-c000-0000000ded06', '00000000-0000-4000-b000-0000000ded06', 'DED stop one', 'Dinner', 0, 'loved', 0),
  ('00000000-0000-4000-c000-0000000ded07', '00000000-0000-4000-b000-0000000ded07', 'DED stop one', 'Dinner', 0, 'loved', 0);

-- Groups are named after the stop they started from, as add_stop_to_my_night does.
update public.stops set linked_group_id = '00000000-0000-4000-c000-0000000ded01'
where id in ('00000000-0000-4000-c000-0000000ded01', '00000000-0000-4000-c000-0000000ded04',
             '00000000-0000-4000-c000-0000000ded05', '00000000-0000-4000-c000-0000000ded07');
update public.stops set linked_group_id = '00000000-0000-4000-c000-0000000ded02'
where id in ('00000000-0000-4000-c000-0000000ded02', '00000000-0000-4000-c000-0000000ded08');
-- Only the owner's and mutual's stops have a place and time, so link_my_night can match no others.
update public.stops set latitude = 40.71901, longitude = -73.99101, time_minutes = 1200
where id in ('00000000-0000-4000-c000-0000000ded01', '00000000-0000-4000-c000-0000000ded06');

insert into public.night_photos (id, night_id, user_id, stop_id, url) values
  ('00000000-0000-4000-d000-0000000ded01', '00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded01', null, 'https://example.test/ded-night.jpg'),
  ('00000000-0000-4000-d000-0000000ded02', '00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded01', '00000000-0000-4000-c000-0000000ded01', 'https://example.test/ded-stop.jpg'),
  ('00000000-0000-4000-d000-0000000ded03', '00000000-0000-4000-b000-0000000ded02', '00000000-0000-4000-a000-0000000ded01', null, 'https://example.test/ded-other.jpg');
update public.nights set cover_photo_id = '00000000-0000-4000-d000-0000000ded01'
where id = '00000000-0000-4000-b000-0000000ded01';

insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id) values
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded02', '00000000-0000-4000-a000-0000000ded01', null),
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded02', '00000000-0000-4000-a000-0000000ded01', '00000000-0000-4000-c000-0000000ded01'),
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded03', '00000000-0000-4000-a000-0000000ded01', null),
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded06', '00000000-0000-4000-a000-0000000ded01', null),
  ('00000000-0000-4000-b000-0000000ded02', '00000000-0000-4000-a000-0000000ded02', '00000000-0000-4000-a000-0000000ded01', null),
  ('00000000-0000-4000-b000-0000000ded03', '00000000-0000-4000-a000-0000000ded05', '00000000-0000-4000-a000-0000000ded01', null);

insert into public.night_likes (night_id, user_id) values
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded03'),
  ('00000000-0000-4000-b000-0000000ded02', '00000000-0000-4000-a000-0000000ded03');
insert into public.night_comments (night_id, user_id, body) values
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded03', 'DED comment');

insert into public.want_to_do (user_id, place_name, source_night_id) values
  ('00000000-0000-4000-a000-0000000ded03', 'DED saved place', '00000000-0000-4000-b000-0000000ded01');

insert into public.reports (reporter_id, target_type, target_user_id, target_night_id, reason) values
  ('00000000-0000-4000-a000-0000000ded03', 'night', '00000000-0000-4000-a000-0000000ded01',
   '00000000-0000-4000-b000-0000000ded01', 'other');

-- Blocked after being tagged, so the tag is still there.
insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-0000000ded01', '00000000-0000-4000-a000-0000000ded05');

-- Only where a bucket is missing (a fresh local stack): a real bucket row is never written.
insert into storage.buckets (id, name, public)
select b.id, b.id, true
from (values ('night-photos'), ('night-cards')) as b(id)
where not exists (select 1 from storage.buckets x where x.id = b.id);
insert into storage.objects (bucket_id, name) values
  ('night-photos', '00000000-0000-4000-a000-0000000ded01/00000000-0000-4000-b000-0000000ded01/n.jpg'),
  -- The app has written night folders in upper case too.
  ('night-photos', '00000000-0000-4000-a000-0000000ded01/00000000-0000-4000-B000-0000000DED01/00000000-0000-4000-c000-0000000ded01/s.jpg'),
  ('night-cards',  '00000000-0000-4000-a000-0000000ded01/00000000-0000-4000-b000-0000000ded01/card_1.jpg'),
  ('night-photos', '00000000-0000-4000-a000-0000000ded01/00000000-0000-4000-b000-0000000ded02/o.jpg'),
  -- The friend's photo on the main night (a contribution), and one on their own copy.
  ('night-photos', '00000000-0000-4000-a000-0000000ded03/00000000-0000-4000-b000-0000000ded01/c.jpg'),
  ('night-photos', '00000000-0000-4000-a000-0000000ded03/00000000-0000-4000-b000-0000000ded05/f.jpg');

-- Runs one statement that returns one text value as a signed-in person (or as
-- p_role with no user id when p_uid is null), then switches back. Answers the
-- value, 'nothing' for null, or the SQLSTATE if it was refused.
create function pg_temp.act(p_uid uuid, p_sql text, p_role text default 'authenticated')
returns text
language plpgsql
as $$
declare
  v_me  text := current_user;
  v_out text;
begin
  perform set_config('request.jwt.claims',
                     json_strip_nulls(json_build_object('sub', p_uid, 'role', p_role))::text, true);
  begin
    execute format('set local role %I', p_role);
    execute p_sql into v_out;
    v_out := coalesce(v_out, 'nothing');
  exception when others then
    v_out := sqlstate;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  return v_out;
end $$;

-- delete_night as a person: the files it lists, or 'nothing'.
create function pg_temp.del(p_uid uuid, p_night uuid)
returns text language sql as $$
  select pg_temp.act(p_uid, format(
    'select string_agg(d.bucket_id || ''/'' || split_part(d.name, ''/'', -1), '','' order by d.bucket_id, split_part(d.name, ''/'', -1)) from public.delete_night(%L) d',
    p_night));
$$;

-- leave_night as a person: 'left' when it ran.
create function pg_temp.leave(p_uid uuid, p_night uuid)
returns text language sql as $$
  select pg_temp.act(p_uid, format('select ''left'' || public.leave_night(%L)::text', p_night));
$$;

-- link_my_night as a person: how many of their stops it linked.
create function pg_temp.link(p_uid uuid, p_night uuid)
returns text language sql as $$
  select pg_temp.act(p_uid, format('select public.link_my_night(%L)::text', p_night));
$$;

-- The link group of stop ...ded0X.
create function pg_temp.grp(p_stop integer)
returns uuid language sql as $$
  select linked_group_id from public.stops
  where id = ('00000000-0000-4000-c000-0000000ded0' || p_stop)::uuid;
$$;

-- How many of this file's nights are recorded as left.
create function pg_temp.left_nights()
returns integer language sql as $$
  select count(*)::int from lore_private.left_shared_nights
  where night_id::text like '00000000-0000-4000-b000-0000000ded0_';
$$;

-- How many people are recorded as having left one of this file's nights.
create function pg_temp.left_people()
returns integer language sql as $$
  select count(*)::int from lore_private.night_leaves
  where night_id::text like '00000000-0000-4000-b000-0000000ded0_';
$$;

-- Rows the newer tables hold for the main night.
create function pg_temp.extras()
returns integer language sql as $$
  select ((select count(*) from public.night_lines where night_id = '00000000-0000-4000-b000-0000000ded01')
        + (select count(*) from public.night_stop_additions where night_id = '00000000-0000-4000-b000-0000000ded01')
        + (select count(*) from public.verdict_nudges where night_id = '00000000-0000-4000-b000-0000000ded01')
        + (select count(*) from public.verdict_nudge_mutes where night_id = '00000000-0000-4000-b000-0000000ded01')
        + (select count(*) from public.pending_night_tags where night_id = '00000000-0000-4000-b000-0000000ded01')
        + (select count(*) from lore_private.left_shared_nights where night_id = '00000000-0000-4000-b000-0000000ded01')
        + (select count(*) from public.night_photos
           where night_id = '00000000-0000-4000-b000-0000000ded01'
             and user_id = '00000000-0000-4000-a000-0000000ded03'))::int;
$$;


-- 1. Grants ----------------------------------------------------------------------------------
select ok(has_function_privilege('authenticated', 'public.delete_night(uuid)', 'EXECUTE'),
          '1: authenticated can run delete_night');
select ok(has_function_privilege('authenticated', 'public.leave_night(uuid)', 'EXECUTE'),
          '1: authenticated can run leave_night');
select ok(not has_function_privilege('anon', 'public.delete_night(uuid)', 'EXECUTE'),
          '1: anon can''t run delete_night');
select ok(not has_function_privilege('anon', 'public.leave_night(uuid)', 'EXECUTE'),
          '1: anon can''t run leave_night');
select ok(not exists (select 1 from pg_proc p, aclexplode(p.proacl) a
                      where p.oid in ('public.delete_night(uuid)'::regprocedure, 'public.leave_night(uuid)'::regprocedure)
                        and a.grantee = 0),
          '1: PUBLIC can run neither');
-- 20261215120000 replaced delete_night with an empty search_path; leave_night keeps #243's.
select ok(exists (select 1 from pg_proc p, unnest(p.proconfig) as cfg
                  where p.oid = 'public.delete_night(uuid)'::regprocedure
                    and p.prosecdef and cfg in ('search_path=""', 'search_path=')),
          '1: delete_night is SECURITY DEFINER with an empty search_path');
select ok(exists (select 1 from pg_proc p, unnest(p.proconfig) as cfg
                  where p.oid = 'public.leave_night(uuid)'::regprocedure
                    and p.prosecdef and cfg = 'search_path=pg_catalog, public, pg_temp'),
          '1: leave_night is SECURITY DEFINER with a pinned search_path');
select ok(not has_function_privilege('service_role', 'public.delete_night(uuid)', 'EXECUTE'),
          '1: delete_night is for authenticated only, not service_role');


-- 2. Nobody but the owner can delete -----------------------------------------------------------
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded04', '00000000-0000-4000-b000-0000000ded01'), 'nothing',
          '2: a stranger''s delete answers nothing');
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded04', '00000000-0000-4000-b000-0000000dedff'), 'nothing',
          '2: the same answer as for a night that was never there');
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded02', '00000000-0000-4000-b000-0000000ded01'), 'nothing',
          '2: a tagged person''s delete answers nothing');
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded03', '00000000-0000-4000-b000-0000000ded01'), 'nothing',
          '2: a friend with a photo in the night''s folder is told nothing while it is there');
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded05', '00000000-0000-4000-b000-0000000ded03'), 'nothing',
          '2: a blocked person''s delete on a private night answers nothing');
select is((select count(*)::int from public.nights where id::text like '00000000-0000-4000-b000-0000000ded0_'), 7,
          '2: all seven nights are still there');
select ok(pg_temp.grp(1) = '00000000-0000-4000-c000-0000000ded01' and pg_temp.grp(5) = pg_temp.grp(1)
          and pg_temp.grp(8) = '00000000-0000-4000-c000-0000000ded02',
          '2: a refused delete changes no links');
select is(pg_temp.leave('00000000-0000-4000-a000-0000000ded04', '00000000-0000-4000-b000-0000000ded01'), 'left',
          '2: a stranger''s leave answers like anyone''s');
select is(pg_temp.leave('00000000-0000-4000-a000-0000000ded04', '00000000-0000-4000-b000-0000000dedff'), 'left',
          '2: and the same for a night that was never there');
select is((select count(*)::int from public.night_tags where night_id::text like '00000000-0000-4000-b000-0000000ded0_'), 6,
          '2: no tag was removed');
select is((select count(*)::int from public.nights where tagged_from_night_id = '00000000-0000-4000-b000-0000000ded01'), 2,
          '2: both copies are still linked');
select ok(pg_temp.left_nights() = 0 and pg_temp.left_people() = 0, '2: nothing was recorded as left');


-- 3. anon and no user id are refused -----------------------------------------------------------
select is(pg_temp.act(null, 'select count(*)::text from public.delete_night(''00000000-0000-4000-b000-0000000ded01'')', 'anon'),
          '42501', '3: anon is refused delete_night');
select is(pg_temp.act(null, 'select public.leave_night(''00000000-0000-4000-b000-0000000ded01'')::text', 'anon'),
          '42501', '3: anon is refused leave_night');
select is(pg_temp.del(null, '00000000-0000-4000-b000-0000000ded01'), '42501',
          '3: a session with no user id is refused delete_night');
select is(pg_temp.leave(null, '00000000-0000-4000-b000-0000000ded01'), '42501',
          '3: a session with no user id is refused leave_night');


-- 4. A tagged person leaves ----------------------------------------------------------------------
select is(pg_temp.leave('00000000-0000-4000-a000-0000000ded01', '00000000-0000-4000-b000-0000000ded01'), 'left',
          '4: the owner calling leave_night is harmless');
select is((select count(*)::int from public.night_tags where night_id = '00000000-0000-4000-b000-0000000ded01'), 4,
          '4: it removes nobody''s tag');
select ok(pg_temp.left_nights() = 0 and pg_temp.grp(1) is not null,
          '4: and doesn''t take the owner''s night out of its links');

select is(pg_temp.leave('00000000-0000-4000-a000-0000000ded02', '00000000-0000-4000-b000-0000000ded01'), 'left',
          '4: the tagged person leaves');
select is((select count(*)::int from public.night_tags
           where night_id = '00000000-0000-4000-b000-0000000ded01'
             and tagged_user_id = '00000000-0000-4000-a000-0000000ded02'), 0,
          '4: their whole-night tag and their stop tag are gone');
select ok(exists (select 1 from public.nights
                  where id = '00000000-0000-4000-b000-0000000ded04' and tagged_from_night_id is null)
          and exists (select 1 from public.stops
                      where id = '00000000-0000-4000-c000-0000000ded04' and linked_group_id is null),
          '4: their copy is kept with its stop, both unlinked');
select ok(pg_temp.left_nights() = 1
          and exists (select 1 from lore_private.left_shared_nights
                      where night_id = '00000000-0000-4000-b000-0000000ded04'
                        and user_id = '00000000-0000-4000-a000-0000000ded02'),
          '4: their copy, and only that, is recorded as leave_shared_night records it');
select is(pg_temp.act('00000000-0000-4000-a000-0000000ded02',
                      'select count(*)::text from public.nights where id = ''00000000-0000-4000-b000-0000000ded01'''), '0',
          '4: not following the owner, they no longer see the night');
select is((select count(*)::int from public.night_tags
           where night_id = '00000000-0000-4000-b000-0000000ded01'
             and tagged_user_id = '00000000-0000-4000-a000-0000000ded03'), 1,
          '4: the other friend''s tag stays');
select ok(exists (select 1 from public.nights
                  where id = '00000000-0000-4000-b000-0000000ded05'
                    and tagged_from_night_id = '00000000-0000-4000-b000-0000000ded01')
          and pg_temp.grp(5) = pg_temp.grp(1) and pg_temp.grp(7) = pg_temp.grp(1),
          '4: the other friends'' nights stay linked');
select is((select count(*)::int from public.night_tags
           where night_id = '00000000-0000-4000-b000-0000000ded02'
             and tagged_user_id = '00000000-0000-4000-a000-0000000ded02'), 1,
          '4: their tag on another night stays');
select is((select count(*)::int from public.stops where night_id = '00000000-0000-4000-b000-0000000ded01'), 2,
          '4: the owner''s night keeps its stops');
select is(pg_temp.leave('00000000-0000-4000-a000-0000000ded02', '00000000-0000-4000-b000-0000000ded01'), 'left',
          '4: leaving again is fine');


-- 5. Not linked again after leaving, and leaving a private night after a block -------------------------
select is(pg_temp.link('00000000-0000-4000-a000-0000000ded01', '00000000-0000-4000-b000-0000000ded01'), '1',
          '5: the owner''s save links mutual''s night (they follow each other, same place and time)');
select ok(pg_temp.grp(6) = pg_temp.grp(1), '5: their stops share a group');
select is(pg_temp.leave('00000000-0000-4000-a000-0000000ded06', '00000000-0000-4000-b000-0000000ded01'), 'left',
          '5: mutual leaves');
select is((select count(*)::int from public.night_tags
           where night_id = '00000000-0000-4000-b000-0000000ded01'
             and tagged_user_id = '00000000-0000-4000-a000-0000000ded06'), 0,
          '5: their tag is gone');
select ok(exists (select 1 from public.stops where id = '00000000-0000-4000-c000-0000000ded06' and linked_group_id is null),
          '5: their own night, linked but never a copy, is unlinked and kept');
select ok(exists (select 1 from lore_private.left_shared_nights
                  where night_id = '00000000-0000-4000-b000-0000000ded06'
                    and user_id = '00000000-0000-4000-a000-0000000ded06'),
          '5: and recorded as left');
select is(pg_temp.link('00000000-0000-4000-a000-0000000ded06', '00000000-0000-4000-b000-0000000ded06'), '0',
          '5: their own next save links nothing');
select is(pg_temp.link('00000000-0000-4000-a000-0000000ded01', '00000000-0000-4000-b000-0000000ded01'), '0',
          '5: nor does the owner''s');
insert into public.night_tags (night_id, tagged_user_id, tagged_by) values
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded06', '00000000-0000-4000-a000-0000000ded01');
select ok(not exists (select 1 from public.night_tags
                      where night_id = '00000000-0000-4000-b000-0000000ded01'
                        and tagged_user_id = '00000000-0000-4000-a000-0000000ded06'),
          '5: tagging them again does nothing (leave_rejoin_night.sql has the rest)');
select is(pg_temp.link('00000000-0000-4000-a000-0000000ded01', '00000000-0000-4000-b000-0000000ded01'), '0',
          '5: nor the owner''s after tagging them again');
select ok(pg_temp.grp(6) is null, '5: their stop is still unlinked');

select is(pg_temp.leave('00000000-0000-4000-a000-0000000ded05', '00000000-0000-4000-b000-0000000ded03'), 'left',
          '5: a blocked person leaves a private night');
select is((select count(*)::int from public.night_tags where night_id = '00000000-0000-4000-b000-0000000ded03'), 0,
          '5: their tag is gone');


-- 6. The owner deletes -----------------------------------------------------------------------------
-- One row in each of the newer tables, and a suggestion that names the night.
insert into public.night_photos (night_id, user_id, url) values
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded03', 'https://example.test/ded-contributed.jpg');
insert into public.night_lines (night_id, user_id, body) values
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded03', 'DED line');
insert into public.night_stop_additions (night_id, user_id, name) values
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded03', 'DED added stop');
insert into public.verdict_nudges (night_id, to_user, from_user) values
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded06', '00000000-0000-4000-a000-0000000ded03');
insert into public.verdict_nudge_mutes (user_id, night_id) values
  ('00000000-0000-4000-a000-0000000ded06', '00000000-0000-4000-b000-0000000ded01');
insert into public.pending_night_tags (night_id, inviter_id, display_name) values
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded01', 'DED invited');
insert into lore_private.left_shared_nights (night_id, user_id) values
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded01');
insert into public.user_follow_suggestions (user_id, candidate_id, tier, reason, score, reason_night_id) values
  ('00000000-0000-4000-a000-0000000ded02', '00000000-0000-4000-a000-0000000ded01', 1, 'Tagged you on DED main', 300,
   '00000000-0000-4000-b000-0000000ded01');
select is(pg_temp.extras(), 7, '6: fixture: one row in each of the newer tables');
select is(pg_temp.left_people(), 3, '6: three people have left one of the owner''s nights, two of them this one');
-- Tagged has since tapped Leave on their copy themselves. leave_shared_night would move
-- left_at to now(), which is the same instant inside this one transaction, so move it by hand.
update lore_private.left_shared_nights
set left_at = left_at + interval '1 minute'
where night_id = '00000000-0000-4000-b000-0000000ded04'
  and user_id = '00000000-0000-4000-a000-0000000ded02';

select is(pg_temp.del('00000000-0000-4000-a000-0000000ded01', '00000000-0000-4000-b000-0000000ded01'),
          'night-cards/card_1.jpg,night-photos/n.jpg,night-photos/s.jpg',
          '6: the owner''s delete lists their files for that night, share card included, and nobody else''s');
select ok(not exists (select 1 from public.nights where id = '00000000-0000-4000-b000-0000000ded01'),
          '6: the night is gone, its chosen cover with it');
select is((select (select count(*) from public.stops where night_id = '00000000-0000-4000-b000-0000000ded01')
                + (select count(*) from public.night_photos where night_id = '00000000-0000-4000-b000-0000000ded01')
                + (select count(*) from public.night_tags where night_id = '00000000-0000-4000-b000-0000000ded01')
                + (select count(*) from public.night_likes where night_id = '00000000-0000-4000-b000-0000000ded01')
                + (select count(*) from public.night_comments where night_id = '00000000-0000-4000-b000-0000000ded01'))::int, 0,
          '6: its stops, photos, tags, likes and comments are gone');
select is(pg_temp.extras(), 0,
          '6: so are the contributions, the nudge and its mute, the pending tag and the owner''s Leave');
select ok(pg_temp.left_people() = 1
          and not exists (select 1 from lore_private.night_leave_links
                          where night_id = '00000000-0000-4000-b000-0000000ded01'),
          '6: and the record of who had left it');
select ok(exists (select 1 from public.user_follow_suggestions
                  where user_id = '00000000-0000-4000-a000-0000000ded02'
                    and candidate_id = '00000000-0000-4000-a000-0000000ded01'
                    and reason = 'You were out together' and reason_night_id is null),
          '6: a follow suggestion no longer names the night');
select ok(exists (select 1 from public.nights
                  where id = '00000000-0000-4000-b000-0000000ded05'
                    and user_id = '00000000-0000-4000-a000-0000000ded03'
                    and bucket = 'loved' and tagged_from_night_id is null),
          '6: the friend''s copy is kept with its ranking, unlinked');
select is((select count(*)::int from public.stops where night_id = '00000000-0000-4000-b000-0000000ded05'), 2,
          '6: the friend''s copy keeps its stops');
select is((select count(*)::int from public.stops
           where linked_group_id in ('00000000-0000-4000-c000-0000000ded01', '00000000-0000-4000-c000-0000000ded02')), 0,
          '6: no stop points at a deleted one');
select ok(pg_temp.grp(5) is not null and pg_temp.grp(5) = pg_temp.grp(7),
          '6: two friends linked at the same stop stay linked with each other');
select ok(pg_temp.grp(8) is not null
          and (select count(*) from public.stops where linked_group_id = pg_temp.grp(8)) = 1,
          '6: a stop linked only to the deleted night has a group of its own, so it is linked to nobody');
select ok(exists (select 1 from public.want_to_do
                  where user_id = '00000000-0000-4000-a000-0000000ded03'
                    and source_night_id = '00000000-0000-4000-b000-0000000ded01'),
          '6: a place the friend saved from it stays on their list');
select ok(exists (select 1 from public.reports where target_night_id = '00000000-0000-4000-b000-0000000ded01'),
          '6: a report about it stays for moderation');
select is((select (select count(*) from public.nights where id = '00000000-0000-4000-b000-0000000ded02')
                + (select count(*) from public.stops where night_id = '00000000-0000-4000-b000-0000000ded02')
                + (select count(*) from public.night_photos where night_id = '00000000-0000-4000-b000-0000000ded02')
                + (select count(*) from public.night_tags where night_id = '00000000-0000-4000-b000-0000000ded02')
                + (select count(*) from public.night_likes where night_id = '00000000-0000-4000-b000-0000000ded02'))::int, 5,
          '6: the owner''s other night is untouched');
select ok((select count(*) from public.nights
           where id in ('00000000-0000-4000-b000-0000000ded04', '00000000-0000-4000-b000-0000000ded06')) = 2
          and (select count(*) from public.stops
               where id in ('00000000-0000-4000-c000-0000000ded04', '00000000-0000-4000-c000-0000000ded06')
                 and linked_group_id is null) = 2,
          '6: the nights of the two who had left are kept, their stops unlinked');
-- 20261215120000: the delete gives them their automatic linking back.
select ok(not exists (select 1 from lore_private.left_shared_nights
                      where night_id = '00000000-0000-4000-b000-0000000ded06'),
          '6: mutual''s night, which leaving took out of automatic linking, is back in it');
select ok(exists (select 1 from lore_private.left_shared_nights
                  where night_id = '00000000-0000-4000-b000-0000000ded04'
                    and user_id = '00000000-0000-4000-a000-0000000ded02'),
          '6: tagged''s copy stays out, because they tapped Leave on it themselves since');
select is(pg_temp.left_nights(), 1, '6: nothing else is recorded as left');
-- A new night of the owner's that day, with a stop at the same place and time as mutual's.
insert into public.nights (id, user_id, title, person, date, bucket, rank_index, visibility) values
  ('00000000-0000-4000-b000-0000000ded08', '00000000-0000-4000-a000-0000000ded01', 'DED new night', '', '2026-12-01', 'loved', 2, 'public');
insert into public.stops (id, night_id, name, category, sort_order, bucket, category_rank,
                          latitude, longitude, time_minutes) values
  ('00000000-0000-4000-c000-0000000ded09', '00000000-0000-4000-b000-0000000ded08', 'DED stop one', 'Dinner', 0, 'loved', 0,
   40.71901, -73.99101, 1200);
select is(pg_temp.link('00000000-0000-4000-a000-0000000ded06', '00000000-0000-4000-b000-0000000ded06'), '1',
          '6: mutual''s next save links their night automatically again');
select ok(pg_temp.grp(6) is not null and pg_temp.grp(6) = pg_temp.grp(9),
          '6: with the owner''s new night, at the stop they share');
select is(pg_temp.leave('00000000-0000-4000-a000-0000000ded03', '00000000-0000-4000-b000-0000000ded01'), 'left',
          '6: leaving a night that has been deleted is fine');
select is(pg_temp.left_nights(), 1, '6: and records nothing');


-- 7. The list of files ---------------------------------------------------------------------------------
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded01', '00000000-0000-4000-b000-0000000ded01'),
          'night-cards/card_1.jpg,night-photos/n.jpg,night-photos/s.jpg',
          '7: asking again lists the files still in Storage, so a failed cleanup can be retried');
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded02', '00000000-0000-4000-b000-0000000ded01'), 'nothing',
          '7: someone else asking about the deleted night is told nothing');
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded03', '00000000-0000-4000-b000-0000000ded01'),
          'night-photos/c.jpg', '7: a friend who added a photo to it is told only of their own file');
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded01', '00000000-0000-4000-b000-0000000ded05'), 'nothing',
          '7: the old owner can''t delete or list a friend''s copy');
select ok(exists (select 1 from public.nights where id = '00000000-0000-4000-b000-0000000ded05'),
          '7: the friend''s copy is still there');
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded03', '00000000-0000-4000-b000-0000000ded05'),
          'night-photos/f.jpg', '7: the friend can delete their own copy');
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded02', '00000000-0000-4000-b000-0000000ded04'), 'nothing',
          '7: so can the person who left (no files)');
select ok(not exists (select 1 from public.nights where id = '00000000-0000-4000-b000-0000000ded04')
          and pg_temp.left_nights() = 0,
          '7: it is gone, and its Leave with it');


-- 8. The plain table delete is still closed --------------------------------------------------------------
select isnt(pg_temp.act('00000000-0000-4000-a000-0000000ded01',
                        'with d as (delete from public.nights where id = ''00000000-0000-4000-b000-0000000ded02'' returning 1) select count(*)::text from d'),
            '1', '8: deleting from the table directly removes nothing, even for the owner');
select ok(exists (select 1 from public.nights where id = '00000000-0000-4000-b000-0000000ded02'),
          '8: that night is still there');

select * from finish();

rollback;
