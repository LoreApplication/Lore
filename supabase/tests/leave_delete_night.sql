-- supabase/tests/leave_delete_night.sql
--
-- pgTAP tests for supabase/migrations/20261213210000_leave_delete_night.sql:
-- the owner can delete a night, a tagged person can leave one, and nobody else
-- can do either or learn anything by trying.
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
--   3 friend    tagged on the main night, has a copy, never leaves
--   4 stranger  no connection
--   5 blocked   tagged on the private night, then blocked by the owner
-- Nights, ...-b000-0000000ded0X
--   1 main (deleted in 6)   2 other (a control)   3 private
--   4 tagged's copy of 1    5 friend's copy of 1
--
-- What it covers
--   1. Grants: authenticated can run both, anon and PUBLIC can't.
--   2. A stranger, and a tagged person, can't delete the night; a stranger's
--      leave does nothing; the answers match those for a night that isn't there.
--   3. anon and a session with no user id are refused.
--   4. A tagged person leaves: their tags go, their copy stays and is unlinked,
--      and nothing of anyone else's changes. Leaving twice is fine. The owner
--      calling leave_night removes nobody.
--   5. Leaving works on a private night after a block.
--   6. The owner deletes: the night and everything on it go, friends' copies
--      stay unlinked, saved places and reports stay, other nights are untouched.
--   7. The answer lists only that night's files, only to their owner, and only
--      once the night is gone. Asking again gives the same list.
--   8. The plain table delete is still not possible from the app.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';

select plan(47);

-- Setup ------------------------------------------------------------------------------------
insert into auth.users (id, email)
select ('00000000-0000-4000-a000-0000000ded0' || i)::uuid, 'ded-' || i || '@test.local'
from generate_series(1, 5) as i;

insert into public.invites (inviter_id, invitee_id, code_used)
select null, u.id, 'DED-TEST'
from auth.users u
where u.email like 'ded-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-0000000ded01', 'test_ded_owner', 'Owner'),
  ('00000000-0000-4000-a000-0000000ded02', 'test_ded_tagged', 'Tagged'),
  ('00000000-0000-4000-a000-0000000ded03', 'test_ded_friend', 'Friend'),
  ('00000000-0000-4000-a000-0000000ded04', 'test_ded_stranger', 'Stranger'),
  ('00000000-0000-4000-a000-0000000ded05', 'test_ded_blocked', 'Blocked')
  on conflict (id) do nothing;   -- in case a trigger on auth.users already made them

insert into public.nights (id, user_id, title, person, date, bucket, rank_index, visibility) values
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded01', 'DED main', '', '2026-12-01', 'loved', 0, 'public'),
  ('00000000-0000-4000-b000-0000000ded02', '00000000-0000-4000-a000-0000000ded01', 'DED other', '', '2026-12-02', 'loved', 1, 'public'),
  ('00000000-0000-4000-b000-0000000ded03', '00000000-0000-4000-a000-0000000ded01', 'DED private', '', '2026-12-03', 'fine', 0, 'private');

insert into public.nights (id, user_id, title, person, date, bucket, rank_index, tagged_from_night_id) values
  ('00000000-0000-4000-b000-0000000ded04', '00000000-0000-4000-a000-0000000ded02', 'DED tagged copy', '', '2026-12-01', 'fine', 0,
   '00000000-0000-4000-b000-0000000ded01'),
  ('00000000-0000-4000-b000-0000000ded05', '00000000-0000-4000-a000-0000000ded03', 'DED friend copy', '', '2026-12-01', 'loved', 0,
   '00000000-0000-4000-b000-0000000ded01');

insert into public.stops (id, night_id, name, category, sort_order, bucket, category_rank) values
  ('00000000-0000-4000-c000-0000000ded01', '00000000-0000-4000-b000-0000000ded01', 'DED stop one', 'Dinner', 0, 'loved', 0),
  ('00000000-0000-4000-c000-0000000ded02', '00000000-0000-4000-b000-0000000ded01', 'DED stop two', 'Bar', 1, 'fine', 0),
  ('00000000-0000-4000-c000-0000000ded03', '00000000-0000-4000-b000-0000000ded02', 'DED other stop', 'Bar', 0, 'loved', 0),
  ('00000000-0000-4000-c000-0000000ded05', '00000000-0000-4000-b000-0000000ded05', 'DED copy stop', 'Dinner', 0, 'loved', 0);

insert into public.night_photos (night_id, user_id, stop_id, url) values
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded01', null, 'https://example.test/ded-night.jpg'),
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded01', '00000000-0000-4000-c000-0000000ded01', 'https://example.test/ded-stop.jpg'),
  ('00000000-0000-4000-b000-0000000ded02', '00000000-0000-4000-a000-0000000ded01', null, 'https://example.test/ded-other.jpg');

insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id) values
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded02', '00000000-0000-4000-a000-0000000ded01', null),
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded02', '00000000-0000-4000-a000-0000000ded01', '00000000-0000-4000-c000-0000000ded01'),
  ('00000000-0000-4000-b000-0000000ded01', '00000000-0000-4000-a000-0000000ded03', '00000000-0000-4000-a000-0000000ded01', null),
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

insert into storage.buckets (id, name, public)
values ('night-photos', 'night-photos', true), ('night-cards', 'night-cards', true)
on conflict (id) do nothing;
insert into storage.objects (bucket_id, name) values
  ('night-photos', '00000000-0000-4000-a000-0000000ded01/00000000-0000-4000-b000-0000000ded01/n.jpg'),
  -- The app has written night folders in upper case too.
  ('night-photos', '00000000-0000-4000-a000-0000000ded01/00000000-0000-4000-B000-0000000DED01/00000000-0000-4000-c000-0000000ded01/s.jpg'),
  ('night-cards',  '00000000-0000-4000-a000-0000000ded01/00000000-0000-4000-b000-0000000ded01/card_1.jpg'),
  ('night-photos', '00000000-0000-4000-a000-0000000ded01/00000000-0000-4000-b000-0000000ded02/o.jpg'),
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
select is((select count(*)::int from pg_proc p, unnest(p.proconfig) as cfg
           where p.oid in ('public.delete_night(uuid)'::regprocedure, 'public.leave_night(uuid)'::regprocedure)
             and p.prosecdef and cfg = 'search_path=pg_catalog, public, pg_temp'), 2,
          '1: both are SECURITY DEFINER with a pinned search_path');


-- 2. Nobody but the owner can delete -----------------------------------------------------------
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded04', '00000000-0000-4000-b000-0000000ded01'), 'nothing',
          '2: a stranger''s delete answers nothing');
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded04', '00000000-0000-4000-b000-0000000dedff'), 'nothing',
          '2: the same answer as for a night that was never there');
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded02', '00000000-0000-4000-b000-0000000ded01'), 'nothing',
          '2: a tagged person''s delete answers nothing');
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded05', '00000000-0000-4000-b000-0000000ded03'), 'nothing',
          '2: a blocked person''s delete on a private night answers nothing');
select is((select count(*)::int from public.nights where id::text like '00000000-0000-4000-b000-0000000ded0_'), 5,
          '2: all five nights are still there');
select is(pg_temp.leave('00000000-0000-4000-a000-0000000ded04', '00000000-0000-4000-b000-0000000ded01'), 'left',
          '2: a stranger''s leave answers like anyone''s');
select is(pg_temp.leave('00000000-0000-4000-a000-0000000ded04', '00000000-0000-4000-b000-0000000dedff'), 'left',
          '2: and the same for a night that was never there');
select is((select count(*)::int from public.night_tags where night_id::text like '00000000-0000-4000-b000-0000000ded0_'), 5,
          '2: no tag was removed');
select is((select count(*)::int from public.nights where tagged_from_night_id = '00000000-0000-4000-b000-0000000ded01'), 2,
          '2: both copies are still linked');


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
select is((select count(*)::int from public.night_tags where night_id = '00000000-0000-4000-b000-0000000ded01'), 3,
          '4: it removes nobody''s tag');

select is(pg_temp.leave('00000000-0000-4000-a000-0000000ded02', '00000000-0000-4000-b000-0000000ded01'), 'left',
          '4: the tagged person leaves');
select is((select count(*)::int from public.night_tags
           where night_id = '00000000-0000-4000-b000-0000000ded01'
             and tagged_user_id = '00000000-0000-4000-a000-0000000ded02'), 0,
          '4: their whole-night tag and their stop tag are gone');
select ok(exists (select 1 from public.nights
                  where id = '00000000-0000-4000-b000-0000000ded04' and tagged_from_night_id is null),
          '4: their copy is kept, unlinked');
select is(pg_temp.act('00000000-0000-4000-a000-0000000ded02',
                      'select count(*)::text from public.nights where id = ''00000000-0000-4000-b000-0000000ded01'''), '0',
          '4: not following the owner, they no longer see the night');
select is((select count(*)::int from public.night_tags
           where night_id = '00000000-0000-4000-b000-0000000ded01'
             and tagged_user_id = '00000000-0000-4000-a000-0000000ded03'), 1,
          '4: the other friend''s tag stays');
select ok(exists (select 1 from public.nights
                  where id = '00000000-0000-4000-b000-0000000ded05'
                    and tagged_from_night_id = '00000000-0000-4000-b000-0000000ded01'),
          '4: the other friend''s copy stays linked');
select is((select count(*)::int from public.night_tags
           where night_id = '00000000-0000-4000-b000-0000000ded02'
             and tagged_user_id = '00000000-0000-4000-a000-0000000ded02'), 1,
          '4: their tag on another night stays');
select is((select count(*)::int from public.stops where night_id = '00000000-0000-4000-b000-0000000ded01'), 2,
          '4: the owner''s night keeps its stops');
select is(pg_temp.leave('00000000-0000-4000-a000-0000000ded02', '00000000-0000-4000-b000-0000000ded01'), 'left',
          '4: leaving again is fine');


-- 5. Leaving a private night after a block ---------------------------------------------------------
select is(pg_temp.leave('00000000-0000-4000-a000-0000000ded05', '00000000-0000-4000-b000-0000000ded03'), 'left',
          '5: a blocked person leaves a private night');
select is((select count(*)::int from public.night_tags where night_id = '00000000-0000-4000-b000-0000000ded03'), 0,
          '5: their tag is gone');


-- 6. The owner deletes -----------------------------------------------------------------------------
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded01', '00000000-0000-4000-b000-0000000ded01'),
          'night-cards/card_1.jpg,night-photos/n.jpg,night-photos/s.jpg',
          '6: the owner''s delete lists that night''s files, share card included, and no other night''s');
select ok(not exists (select 1 from public.nights where id = '00000000-0000-4000-b000-0000000ded01'),
          '6: the night is gone');
select is((select (select count(*) from public.stops where night_id = '00000000-0000-4000-b000-0000000ded01')
                + (select count(*) from public.night_photos where night_id = '00000000-0000-4000-b000-0000000ded01')
                + (select count(*) from public.night_tags where night_id = '00000000-0000-4000-b000-0000000ded01')
                + (select count(*) from public.night_likes where night_id = '00000000-0000-4000-b000-0000000ded01')
                + (select count(*) from public.night_comments where night_id = '00000000-0000-4000-b000-0000000ded01'))::int, 0,
          '6: its stops, photos, tags, likes and comments are gone');
select ok(exists (select 1 from public.nights
                  where id = '00000000-0000-4000-b000-0000000ded05'
                    and user_id = '00000000-0000-4000-a000-0000000ded03'
                    and bucket = 'loved' and tagged_from_night_id is null),
          '6: the friend''s copy is kept with its ranking, unlinked');
select is((select count(*)::int from public.stops where night_id = '00000000-0000-4000-b000-0000000ded05'), 1,
          '6: the friend''s copy keeps its stops');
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


-- 7. The list of files ---------------------------------------------------------------------------------
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded01', '00000000-0000-4000-b000-0000000ded01'),
          'night-cards/card_1.jpg,night-photos/n.jpg,night-photos/s.jpg',
          '7: asking again lists the files still in Storage, so a failed cleanup can be retried');
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded03', '00000000-0000-4000-b000-0000000ded01'), 'nothing',
          '7: a friend asking about the deleted night is told nothing');
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded01', '00000000-0000-4000-b000-0000000ded05'), 'nothing',
          '7: the old owner can''t delete or list a friend''s copy');
select ok(exists (select 1 from public.nights where id = '00000000-0000-4000-b000-0000000ded05'),
          '7: the friend''s copy is still there');
select is(pg_temp.del('00000000-0000-4000-a000-0000000ded03', '00000000-0000-4000-b000-0000000ded05'),
          'night-photos/f.jpg', '7: the friend can delete their own copy');


-- 8. The plain table delete is still closed --------------------------------------------------------------
select isnt(pg_temp.act('00000000-0000-4000-a000-0000000ded01',
                        'with d as (delete from public.nights where id = ''00000000-0000-4000-b000-0000000ded02'' returning 1) select count(*)::text from d'),
            '1', '8: deleting from the table directly removes nothing, even for the owner');
select ok(exists (select 1 from public.nights where id = '00000000-0000-4000-b000-0000000ded02'),
          '8: that night is still there');

select * from finish();

rollback;
