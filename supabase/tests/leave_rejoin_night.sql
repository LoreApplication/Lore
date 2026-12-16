-- supabase/tests/leave_rejoin_night.sql
--
-- pgTAP tests for supabase/migrations/20261215171341_leave_delete_night.sql, the
-- part after someone leaves: they can rejoin on their own, nobody and nothing else
-- puts them back, and their likes and comments stay. leave_delete_night.sql tests
-- deleting and leaving themselves. Also tests the follow-up
-- 20261215171347_leave_delete_night_fixes.sql: rejoin_night doesn't link you with
-- someone you now have a block with or can't see (section 9), and a deleted night
-- gives its leavers their automatic linking back (end of section 8).
--
-- NOT APPLIED. Ben applies the migrations by hand; this file only tests them.
--
-- Every insert, update and delete here names this file's own ids, so it never writes
-- to or locks a real row. (The functions under test still take link_my_night's
-- advisory lock for the fixture dates while the transaction is open.)
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after
-- every file in supabase/migrations is applied there:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/leave_rejoin_night.sql
--     or  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/leave_rejoin_night.sql
-- It is one transaction: everything it inserts is undone by the final ROLLBACK.
--
-- People (pg_temp.u)
--   1 owner  owns night 1
--   2 ana    tagged on the whole night and on stop 1, has a copy; owner and ana follow each other
--   3 bea    tagged at stop 1 only, no night of her own until section 5; mutual with owner, fay, gus
--   4 fay    tagged, has a copy; also tagged ana and bea on that copy
--   5 cal    tagged, follows the owner, liked and commented
--   6 dan    tagged at stop 2 only, follows nobody
--   7 sid    no connection
--   8 gus    not on night 1; out with bea the day after
-- Nights (pg_temp.n)
--   1 the owner's   2 ana's copy of 1   4 fay's copy of 1
--   3 bea's, same day, logged after she left   9 bea's, the day after   8 gus's, the day after
-- Stops (pg_temp.s) and link groups
--   1 (night 1), 4 (ana), 5 (fay)   group named after stop 1
--   2 (night 1), 6 (ana), 7 (fay)   group named after stop 7, which is fay's
--   3 (bea)      same place and time as stops 1 and 5
--   8 (gus), 9 (bea)   same place and time as each other

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';

select plan(100);

-- Helpers ----------------------------------------------------------------------------------
create function pg_temp.u(i integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-0000000eef0' || i)::uuid $$;
create function pg_temp.n(i integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-b000-0000000eef0' || i)::uuid $$;
create function pg_temp.s(i integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-c000-0000000eef0' || i)::uuid $$;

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

create function pg_temp.leave(p_person integer, p_night uuid) returns text language sql as $$
  select pg_temp.act(pg_temp.u(p_person), format('select ''left'' || public.leave_night(%L)::text', p_night)) $$;
create function pg_temp.rejoin(p_person integer, p_night uuid) returns text language sql as $$
  select pg_temp.act(pg_temp.u(p_person), format('select public.rejoin_night(%L)::text', p_night)) $$;
create function pg_temp.link(p_person integer, p_night uuid) returns text language sql as $$
  select pg_temp.act(pg_temp.u(p_person), format('select public.link_my_night(%L)::text', p_night)) $$;

-- my_left_nights as a person: "1:2" is night 1 with their copy 2, "1:-" is night 1 with none.
create function pg_temp.mine(p_person integer) returns text language sql as $$
  select pg_temp.act(pg_temp.u(p_person),
    'select string_agg(right(night_id::text, 1) || '':'' || coalesce(right(copy_id::text, 1), ''-''), '','' order by night_id, copy_id) from public.my_left_nights()') $$;

-- Someone's tags on night 1: "night,1" is the whole night and stop 1.
create function pg_temp.tags(p_person integer) returns text language sql as $$
  select coalesce(string_agg(coalesce(right(stop_id::text, 1), 'night'), ',' order by stop_id nulls first), 'none')
  from public.night_tags
  where night_id = pg_temp.n(1) and tagged_user_id = pg_temp.u(p_person) $$;

create function pg_temp.grp(p_stop integer) returns uuid language sql as $$
  select linked_group_id from public.stops where id = pg_temp.s(p_stop) $$;
create function pg_temp.copy_of(p_night integer) returns uuid language sql as $$
  select tagged_from_night_id from public.nights where id = pg_temp.n(p_night) $$;

-- Is this person recorded as having left night 1?
create function pg_temp.has_left(p_person integer) returns boolean language sql as $$
  select exists (select 1 from lore_private.night_leaves
                 where night_id = pg_temp.n(1) and user_id = pg_temp.u(p_person)) $$;

-- How many tagged people's lines the owner sees on night 1.
create function pg_temp.lines() returns text language sql as $$
  select pg_temp.act(pg_temp.u(1), format(
    'select jsonb_array_length(public.shared_night_contributions(%L) -> ''lines'')::text', pg_temp.n(1))) $$;

-- Setup ------------------------------------------------------------------------------------
insert into auth.users (id, email)
select pg_temp.u(i), 'rej-' || i || '@test.local' from generate_series(1, 8) as i;

-- Only this file's ids, never a real account that happens to match an email pattern.
insert into public.invites (inviter_id, invitee_id, code_used)
select null, pg_temp.u(i), 'REJ-TEST'
from generate_series(1, 8) as i
where not exists (select 1 from public.invites v where v.invitee_id = pg_temp.u(i));

insert into public.users (id, username, display_name) values
  (pg_temp.u(1), 'test_rej_owner', 'Owner'),
  (pg_temp.u(2), 'test_rej_ana', 'Ana'),
  (pg_temp.u(3), 'test_rej_bea', 'Bea'),
  (pg_temp.u(4), 'test_rej_fay', 'Fay'),
  (pg_temp.u(5), 'test_rej_cal', 'Cal'),
  (pg_temp.u(6), 'test_rej_dan', 'Dan'),
  (pg_temp.u(7), 'test_rej_sid', 'Sid'),
  (pg_temp.u(8), 'test_rej_gus', 'Gus')
  on conflict (id) do nothing;   -- in case a trigger on auth.users already made them

insert into public.follows (follower_id, following_id)
select pg_temp.u(a), pg_temp.u(b)
from (values (1, 2), (2, 1), (1, 3), (3, 1), (3, 4), (4, 3), (3, 8), (8, 3), (5, 1)) as f(a, b);

insert into public.nights (id, user_id, title, person, date, bucket, rank_index, visibility, tagged_from_night_id) values
  (pg_temp.n(1), pg_temp.u(1), 'REJ main', 'Ana and Cal', '2026-12-01', 'loved', 0, 'public', null),
  (pg_temp.n(2), pg_temp.u(2), 'REJ ana copy', '', '2026-12-01', 'fine', 0, 'public', pg_temp.n(1)),
  (pg_temp.n(4), pg_temp.u(4), 'REJ fay copy', '', '2026-12-01', 'loved', 0, 'public', pg_temp.n(1));

insert into public.stops (id, night_id, name, category, sort_order, bucket, category_rank) values
  (pg_temp.s(1), pg_temp.n(1), 'REJ dinner', 'Dinner', 0, 'loved', 0),
  (pg_temp.s(2), pg_temp.n(1), 'REJ bar', 'Bar', 1, 'fine', 0),
  (pg_temp.s(4), pg_temp.n(2), 'REJ dinner', 'Dinner', 0, 'fine', 0),
  (pg_temp.s(6), pg_temp.n(2), 'REJ bar', 'Bar', 1, 'fine', 0),
  (pg_temp.s(5), pg_temp.n(4), 'REJ dinner', 'Dinner', 0, 'loved', 0),
  (pg_temp.s(7), pg_temp.n(4), 'REJ bar', 'Bar', 1, 'loved', 0);
update public.stops set linked_group_id = pg_temp.s(1) where id in (pg_temp.s(1), pg_temp.s(4), pg_temp.s(5));
update public.stops set linked_group_id = pg_temp.s(7) where id in (pg_temp.s(2), pg_temp.s(6), pg_temp.s(7));
-- Only the owner's and fay's dinner have a place and time, so link_my_night can match no others.
update public.stops set latitude = 40.72101, longitude = -73.98101, time_minutes = 1200
where id in (pg_temp.s(1), pg_temp.s(5));

insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id, created_at) values
  (pg_temp.n(1), pg_temp.u(2), pg_temp.u(1), null, '2026-12-02 10:00:00.123456+00'),
  (pg_temp.n(1), pg_temp.u(2), pg_temp.u(1), pg_temp.s(1), '2026-12-02 11:00+00'),
  (pg_temp.n(1), pg_temp.u(3), pg_temp.u(1), pg_temp.s(1), now()),
  (pg_temp.n(1), pg_temp.u(4), pg_temp.u(1), null, now()),
  (pg_temp.n(1), pg_temp.u(5), pg_temp.u(1), null, now()),
  (pg_temp.n(1), pg_temp.u(6), pg_temp.u(1), pg_temp.s(2), now()),
  (pg_temp.n(4), pg_temp.u(2), pg_temp.u(4), null, now()),
  (pg_temp.n(4), pg_temp.u(3), pg_temp.u(4), pg_temp.s(5), now());

insert into public.night_photos (night_id, user_id, url) values
  (pg_temp.n(1), pg_temp.u(1), 'https://example.test/rej-night.jpg');
insert into public.night_likes (night_id, user_id) values (pg_temp.n(1), pg_temp.u(5));
insert into public.night_comments (night_id, user_id, body) values
  (pg_temp.n(1), pg_temp.u(5), 'REJ from cal'),
  (pg_temp.n(1), pg_temp.u(4), 'REJ from fay');
insert into public.night_lines (night_id, user_id, body) values
  (pg_temp.n(1), pg_temp.u(5), 'REJ line from cal');


-- 1. Grants ----------------------------------------------------------------------------------
select ok(has_function_privilege('authenticated', 'public.rejoin_night(uuid)', 'EXECUTE')
          and has_function_privilege('authenticated', 'public.my_left_nights()', 'EXECUTE'),
          '1: authenticated can run rejoin_night and my_left_nights');
select ok(not has_function_privilege('anon', 'public.rejoin_night(uuid)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.my_left_nights()', 'EXECUTE'),
          '1: anon can run neither');
select ok(not exists (select 1 from pg_proc p, aclexplode(p.proacl) a
                      where p.oid in ('public.rejoin_night(uuid)'::regprocedure, 'public.my_left_nights()'::regprocedure)
                        and a.grantee = 0),
          '1: nor can PUBLIC');
-- 20261215120000 replaced rejoin_night with an empty search_path; my_left_nights keeps #243's.
select ok(exists (select 1 from pg_proc p, unnest(p.proconfig) as cfg
                  where p.oid = 'public.rejoin_night(uuid)'::regprocedure
                    and p.prosecdef and cfg in ('search_path=""', 'search_path=')),
          '1: rejoin_night is SECURITY DEFINER with an empty search_path');
select ok(exists (select 1 from pg_proc p, unnest(p.proconfig) as cfg
                  where p.oid = 'public.my_left_nights()'::regprocedure
                    and p.prosecdef and cfg = 'search_path=pg_catalog, public, pg_temp'),
          '1: my_left_nights is SECURITY DEFINER with a pinned search_path');
select ok(not has_function_privilege('service_role', 'public.rejoin_night(uuid)', 'EXECUTE'),
          '1: rejoin_night is for authenticated only, not service_role');
select ok(not has_table_privilege('authenticated', 'lore_private.night_leaves', 'SELECT')
          and not has_table_privilege('authenticated', 'lore_private.night_leave_links', 'SELECT')
          and not has_table_privilege('anon', 'lore_private.night_leaves', 'SELECT'),
          '1: the app can''t read who has left a night');


-- 2. Rejoining says nothing about a night you weren't on ---------------------------------------
select is(pg_temp.rejoin(7, pg_temp.n(1)), 'false', '2: a stranger''s rejoin is false');
select is(pg_temp.rejoin(7, '00000000-0000-4000-b000-0000000eefff'), 'false',
          '2: the same answer as for a night that was never there');
select is(pg_temp.rejoin(1, pg_temp.n(1)), 'false', '2: an owner can''t rejoin their own night');
select is(pg_temp.rejoin(2, pg_temp.n(1)), 'true', '2: someone who is on it and never left is told so');
select ok(pg_temp.tags(7) = 'none' and pg_temp.tags(1) = 'none' and pg_temp.tags(2) = 'night,1'
          and not exists (select 1 from lore_private.night_leaves where night_id = pg_temp.n(1)),
          '2: none of that changed a tag or recorded anything');
select is(pg_temp.act(null, format('select public.rejoin_night(%L)::text', pg_temp.n(1)), 'anon'), '42501',
          '2: anon is refused rejoin_night');
select is(pg_temp.act(null, 'select count(*)::text from public.my_left_nights()', 'anon'), '42501',
          '2: anon is refused my_left_nights');
select is(pg_temp.act(null, format('select public.rejoin_night(%L)::text', pg_temp.n(1))), '42501',
          '2: a session with no user id is refused rejoin_night');
select is(pg_temp.act(null, 'select count(*)::text from public.my_left_nights()'), '0',
          '2: and has no left nights');


-- 3. Ana leaves, and nothing puts her back ---------------------------------------------------------
select is(pg_temp.leave(2, pg_temp.n(1)), 'left', '3: ana leaves');
select is(pg_temp.tags(2), 'none', '3: her tags are gone');
select is(pg_temp.mine(2), '1:2', '3: she can see that she left it, and which night of hers was the copy');
select is(pg_temp.mine(7), 'nothing', '3: nobody else can');
select ok(pg_temp.copy_of(2) is null and pg_temp.grp(4) is null and pg_temp.grp(6) is null,
          '3: her copy is on its own');

select is(pg_temp.act(pg_temp.u(1), format(
            'with i as (insert into public.night_tags (night_id, tagged_user_id, tagged_by) values (%1$L, %2$L, %4$L), (%1$L, %3$L, %4$L) returning tagged_user_id) select string_agg(right(tagged_user_id::text, 1), '','') from i',
            pg_temp.n(1), pg_temp.u(2), pg_temp.u(7), pg_temp.u(1))), '7',
          '3: the owner tags ana and sid in one request: only sid is tagged, and nothing fails');
select is(pg_temp.tags(2), 'none', '3: ana is still off the night');
select is(pg_temp.act(pg_temp.u(1), format(
            'with p as (update public.night_tags set tagged_user_id = %L where night_id = %L and tagged_user_id = %L returning 1) select count(*)::text from p',
            pg_temp.u(2), pg_temp.n(1), pg_temp.u(7))), '0',
          '3: nor can the owner turn sid''s tag into hers');
select is(pg_temp.act(pg_temp.u(8), format(
            'with i as (insert into public.night_tags (night_id, tagged_user_id, tagged_by) values (%L, %L, %L) returning 1) select count(*)::text from i',
            pg_temp.n(1), pg_temp.u(2), pg_temp.u(8))), '42501',
          '3: someone else trying to tag ana there is refused');
select is(pg_temp.act(pg_temp.u(8), format(
            'with i as (insert into public.night_tags (night_id, tagged_user_id, tagged_by) values (%L, %L, %L) returning 1) select count(*)::text from i',
            pg_temp.n(1), pg_temp.u(3), pg_temp.u(8))), '42501',
          '3: exactly as for bea, who hasn''t left, so it doesn''t show that ana has');
select is(pg_temp.act(pg_temp.u(1), format(
            'select (%L::uuid = any(public.set_stop_people(%L, array[%L, %L, %L, %L, %L]::uuid[])))::text',
            pg_temp.u(2), pg_temp.s(1), pg_temp.u(2), pg_temp.u(3), pg_temp.u(4), pg_temp.u(5), pg_temp.u(7))), 'false',
          '3: set_stop_people with ana in the list leaves her out');
select is(pg_temp.tags(2), 'none', '3: and writes no tag for her');

insert into public.pending_night_tags (night_id, inviter_id, display_name, token) values
  (pg_temp.n(1), pg_temp.u(1), 'REJ invited', repeat('ab', 16));
select is(pg_temp.act(pg_temp.u(2), format('select c.status from public.claim_pending_night_tag(%L) c', repeat('ab', 16))),
          'invalid', '3: an invite link for the night doesn''t put her back');
select ok(pg_temp.tags(2) = 'none'
          and exists (select 1 from public.pending_night_tags where token = repeat('ab', 16) and claimed_at is null),
          '3: no tag, and the link is still unused');
select is(pg_temp.act(pg_temp.u(8), format('select c.status from public.claim_pending_night_tag(%L) c', repeat('ab', 16))),
          'claimed', '3: the link works for someone who hasn''t left');

update public.nights set tagged_from_night_id = pg_temp.n(1) where id = pg_temp.n(2);
select ok(pg_temp.copy_of(2) is null, '3: her night can''t be made a copy of it again');
-- The two writes lore_private.backfill_rank_it_too_links() makes, limited to this file's
-- stops. The function itself is not called: it scans every real Rank it too copy and can
-- update (and lock) real users' stops until the ROLLBACK.
update public.stops s set linked_group_id = s.id
where s.id in (pg_temp.s(1), pg_temp.s(2)) and s.linked_group_id is null;
update public.stops s
set linked_group_id = o.linked_group_id
from (values (pg_temp.s(4), pg_temp.s(1)), (pg_temp.s(6), pg_temp.s(2))) as p(copy_stop, orig_stop)
join public.stops o on o.id = p.orig_stop
where s.id = p.copy_stop
  and s.id in (pg_temp.s(4), pg_temp.s(6))
  and s.linked_group_id is null and o.linked_group_id is not null;
select ok(pg_temp.grp(4) is null and pg_temp.grp(6) is null, '3: the Rank it too backfill''s writes don''t link it');
select is(pg_temp.link(2, pg_temp.n(2)), '0', '3: nor does her next save');
select is(pg_temp.link(1, pg_temp.n(1)), '0', '3: nor the owner''s');


-- 4. Ana puts herself back ---------------------------------------------------------------------------
select is(pg_temp.rejoin(2, pg_temp.n(1)), 'true', '4: ana rejoins, with nothing asked of the owner');
select is(pg_temp.tags(2), 'night,1', '4: both her tags are back');
select is((select count(*)::int from public.night_tags
           where night_id = pg_temp.n(1) and tagged_user_id = pg_temp.u(2) and tagged_by = pg_temp.u(1)
             and created_at in ('2026-12-02 10:00:00.123456+00', '2026-12-02 11:00+00')), 2,
          '4: from the owner, with their old dates');
select is(pg_temp.copy_of(2), pg_temp.n(1), '4: her night is a copy of it again');
select ok(pg_temp.grp(4) = pg_temp.s(1) and pg_temp.grp(6) = pg_temp.s(7)
          and pg_temp.grp(1) = pg_temp.s(1) and pg_temp.grp(2) = pg_temp.s(7),
          '4: and its stops are linked as before');
select ok(not pg_temp.has_left(2)
          and not exists (select 1 from lore_private.night_leave_links where night_id = pg_temp.n(1))
          and not exists (select 1 from lore_private.left_shared_nights where night_id = pg_temp.n(2)),
          '4: nothing is left recorded, so her night links automatically again');
select is(pg_temp.mine(2), 'nothing', '4: it is off her list');
select ok(pg_temp.rejoin(2, pg_temp.n(1)) = 'true' and pg_temp.tags(2) = 'night,1',
          '4: rejoining twice is fine');
select ok(coalesce(current_setting('lore.rejoining', true), '') = ''
          and not exists (select 1 from pg_trigger t
                          where t.tgrelid = 'public.night_tags'::regclass and t.tgname = 'push_night_tags'
                            and pg_get_triggerdef(t.oid) not like '%lore.rejoining%'),
          '4: her own tap sends her no "tagged you" push, and later tags still do');
delete from public.night_tags
where night_id = pg_temp.n(1) and tagged_user_id = pg_temp.u(2) and stop_id = pg_temp.s(1);
select is(pg_temp.act(pg_temp.u(1), format(
            'with i as (insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id) values (%L, %L, %L, %L) returning 1) select count(*)::text from i',
            pg_temp.n(1), pg_temp.u(2), pg_temp.u(1), pg_temp.s(1))), '1',
          '4: the owner can tag her again now that she has rejoined');


-- 5. Bea leaves before she has a night there, then logs one ----------------------------------------------
select is(pg_temp.leave(3, pg_temp.n(1)), 'left', '5: bea leaves');
select is(pg_temp.mine(3), '1:-', '5: it is on her list, with no copy');
insert into public.nights (id, user_id, title, person, date, bucket, rank_index, visibility, tagged_from_night_id) values
  (pg_temp.n(3), pg_temp.u(3), 'REJ bea night', '', '2026-12-01', 'loved', 0, 'public', null),
  (pg_temp.n(9), pg_temp.u(3), 'REJ bea next day', '', '2026-12-02', 'loved', 1, 'public', pg_temp.n(1)),
  (pg_temp.n(8), pg_temp.u(8), 'REJ gus night', '', '2026-12-02', 'loved', 0, 'public', null);
insert into public.stops (id, night_id, name, category, sort_order, bucket, category_rank,
                          latitude, longitude, time_minutes) values
  (pg_temp.s(3), pg_temp.n(3), 'REJ dinner', 'Dinner', 0, 'loved', 0, 40.72101, -73.98101, 1200),
  (pg_temp.s(9), pg_temp.n(9), 'REJ club', 'Bar', 0, 'loved', 0, 40.73101, -73.97101, 1320),
  (pg_temp.s(8), pg_temp.n(8), 'REJ club', 'Bar', 0, 'loved', 0, 40.73101, -73.97101, 1320);
select ok(pg_temp.copy_of(9) is null, '5: a night saved as a copy of the one she left is saved on its own');
select is(pg_temp.link(3, pg_temp.n(3)), '0',
          '5: saving her own night links it neither to the owner''s nor to fay''s, which is linked to the owner''s');
select is(pg_temp.link(1, pg_temp.n(1)), '0', '5: nor does the owner''s save');
select is(pg_temp.link(4, pg_temp.n(4)), '0', '5: nor fay''s');
update public.stops set linked_group_id = pg_temp.s(1) where id = pg_temp.s(3);
select ok(pg_temp.grp(3) is null, '5: nor anything else that writes the link');
select is(pg_temp.act(pg_temp.u(3), format(
            'select right(a.stop_id::text, 1) from public.add_stop_to_my_night(%L, %L) a', pg_temp.s(5), pg_temp.n(3))), '3',
          '5: "+ Add to my night" on fay''s stop still finds bea''s');
select ok(pg_temp.grp(3) is null, '5: without putting her back beside the owner');
select ok(pg_temp.grp(1) = pg_temp.s(1) and pg_temp.grp(5) = pg_temp.s(1), '5: the owner and fay stay linked');
select is(pg_temp.link(3, pg_temp.n(9)), '1', '5: her other night links with gus''s as usual');
select is(pg_temp.grp(9), pg_temp.grp(8), '5: at the stop they share');
select is(pg_temp.rejoin(3, pg_temp.n(1)), 'true', '5: bea rejoins');
select is(pg_temp.tags(3), '1', '5: at the one stop she was tagged at, not the whole night');
select ok(pg_temp.link(3, pg_temp.n(3)) = '1' and pg_temp.grp(3) = pg_temp.s(1),
          '5: and her next save links the night she logged meanwhile');


-- 6. Two nights left, one rejoined; and an earlier Leave ----------------------------------------------------
select ok(pg_temp.leave(2, pg_temp.n(1)) = 'left' and pg_temp.leave(2, pg_temp.n(4)) = 'left',
          '6: ana leaves the owner''s night and fay''s');
select is(pg_temp.mine(2), '1:2,4:-', '6: both are on her list');
select is(pg_temp.rejoin(2, pg_temp.n(1)), 'true', '6: she rejoins the owner''s');
select ok(pg_temp.tags(2) = 'night,1' and pg_temp.copy_of(2) = pg_temp.n(1)
          and pg_temp.grp(4) is null and pg_temp.grp(6) is null,
          '6: her tags and copy are back, but not links that fay''s night is part of');
select is(pg_temp.mine(2), '4:-', '6: she is still off fay''s');
select is(pg_temp.rejoin(2, pg_temp.n(4)), 'true', '6: until she rejoins that too');
update public.stops set linked_group_id = pg_temp.s(1) where id = pg_temp.s(4);
update public.stops set linked_group_id = pg_temp.s(7) where id = pg_temp.s(6);

select is(pg_temp.act(pg_temp.u(4), format('select public.leave_shared_night(%L)::text', pg_temp.n(4))), '2',
          '6: fay takes her own night out of its links');
select ok(pg_temp.leave(4, pg_temp.n(1)) = 'left' and pg_temp.rejoin(4, pg_temp.n(1)) = 'true',
          '6: then she leaves the owner''s night and rejoins it');
select ok(pg_temp.tags(4) = 'night' and pg_temp.copy_of(4) = pg_temp.n(1)
          and pg_temp.grp(5) is null
          and exists (select 1 from lore_private.left_shared_nights where night_id = pg_temp.n(4)),
          '6: which puts her back, but leaves her own night out of its links');

-- The kept link is named after a stop on fay's night. She deletes it while ana is away.
select ok(pg_temp.leave(2, pg_temp.n(1)) = 'left'
          and pg_temp.act(pg_temp.u(4), format('select count(*)::text from public.delete_night(%L)', pg_temp.n(4))) = '0',
          '6: ana leaves, and fay deletes her night');
select ok(pg_temp.rejoin(2, pg_temp.n(1)) = 'true'
          and pg_temp.grp(6) is not null and pg_temp.grp(6) = pg_temp.grp(2) and pg_temp.grp(6) <> pg_temp.s(7)
          and pg_temp.grp(4) = pg_temp.s(1),
          '6: ana rejoins and is linked with the owner at both stops');


-- 7. Likes, comments and the typed names stay ------------------------------------------------------------------
select is(pg_temp.lines(), '1', '7: fixture: the owner sees cal''s line');
select is(pg_temp.leave(5, pg_temp.n(1)), 'left', '7: cal leaves');
select ok((select count(*) from public.night_likes where night_id = pg_temp.n(1) and user_id = pg_temp.u(5)) = 1
          and (select count(*) from public.night_comments where night_id = pg_temp.n(1) and user_id = pg_temp.u(5)) = 1
          and (select person from public.nights where id = pg_temp.n(1)) = 'Ana and Cal',
          '7: his like and comment stay, and so does his name in the owner''s "with" text');
select is(pg_temp.act(pg_temp.u(1), format(
            'select like_count || ''/'' || comment_count from public.night_social_summary(array[%L]::uuid[])', pg_temp.n(1))),
          '1/2', '7: the owner still sees them counted');
select ok(pg_temp.lines() = '0'
          and exists (select 1 from public.night_lines where night_id = pg_temp.n(1) and user_id = pg_temp.u(5)),
          '7: the line he added is hidden, not deleted');

-- What cal can read: night, stops, photos, comments, likes.
create function pg_temp.cal_reads() returns text language sql as $$
  select pg_temp.act(pg_temp.u(5), format(
    'select (select count(*) from public.nights where id = %1$L) || ''/'' || (select count(*) from public.stops where night_id = %1$L) || ''/'' || (select count(*) from public.night_photos where night_id = %1$L) || ''/'' || (select count(*) from public.night_comments where night_id = %1$L) || ''/'' || (select count(*) from public.night_likes where night_id = %1$L)',
    pg_temp.n(1))) $$;
select is(pg_temp.cal_reads(), '1/2/1/2/1', '7: following the owner, he still sees the night as any follower does');
delete from public.follows where follower_id = pg_temp.u(5) and following_id = pg_temp.u(1);
select is(pg_temp.cal_reads(), '0/0/0/1/1',
          '7: not following, he sees only his own comment and like, and nothing fails');
select ok(pg_temp.act(pg_temp.u(5), format(
            'select like_count || ''/'' || comment_count || ''/'' || liked_by_me from public.night_social_summary(array[%L]::uuid[])',
            pg_temp.n(1))) = '1/1/true'
          and pg_temp.act(pg_temp.u(5), format('select public.shared_night(%L)::text', pg_temp.n(1))) = 'nothing'
          and pg_temp.act(pg_temp.u(5), format('select public.shared_night_contributions(%L)::text', pg_temp.n(1))) = 'nothing',
          '7: the counts and the shared night page answer without an error');
select ok(pg_temp.rejoin(5, pg_temp.n(1)) = 'true' and pg_temp.cal_reads() like '1/2/1/%' and pg_temp.lines() = '1',
          '7: he can rejoin without following: the night is back for him, and his line for everyone');


-- 8. A night that isn't open to them, and one that is gone ---------------------------------------------------------
select is(pg_temp.leave(6, pg_temp.n(1)), 'left', '8: dan leaves');
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(1), pg_temp.u(6));
select ok(pg_temp.rejoin(6, pg_temp.n(1)) = 'false' and pg_temp.mine(6) = 'nothing' and pg_temp.tags(6) = 'none',
          '8: blocked, he can''t rejoin and isn''t offered it');
delete from public.blocks where blocker_id = pg_temp.u(1) and blocked_id = pg_temp.u(6);
update public.nights set visibility = 'private' where id = pg_temp.n(1);
select ok(pg_temp.rejoin(6, pg_temp.n(1)) = 'false' and pg_temp.mine(6) = 'nothing' and pg_temp.tags(6) = 'none',
          '8: the same while the night is private');
update public.nights set visibility = 'public' where id = pg_temp.n(1);
update public.users set is_private = true where id = pg_temp.u(1);
select ok(pg_temp.rejoin(6, pg_temp.n(1)) = 'false' and pg_temp.mine(6) = 'nothing' and pg_temp.tags(6) = 'none',
          '8: and while the owner''s account is private and he doesn''t follow them');
update public.users set is_private = false where id = pg_temp.u(1);
delete from public.stops where id = pg_temp.s(2);
select ok(pg_temp.rejoin(6, pg_temp.n(1)) = 'true' and pg_temp.tags(6) = 'night',
          '8: after that he can, on the whole night because his one stop is gone');

select ok(pg_temp.leave(3, pg_temp.n(1)) = 'left'
          and pg_temp.act(pg_temp.u(1), format('select count(*)::text from public.delete_night(%L)', pg_temp.n(1))) = '0',
          '8: bea leaves, and the owner deletes the night');
select ok(pg_temp.rejoin(3, pg_temp.n(1)) = 'false' and pg_temp.mine(3) = 'nothing'
          and not exists (select 1 from lore_private.night_leaves where night_id = pg_temp.n(1))
          and not exists (select 1 from lore_private.night_leave_links where night_id = pg_temp.n(1))
          and exists (select 1 from public.nights where id = pg_temp.n(3)),
          '8: there is nothing to rejoin, nothing recorded, and her own night is kept');
select ok(not exists (select 1 from lore_private.left_shared_nights where night_id = pg_temp.n(3)),
          '8: and her night, which leaving took out of automatic linking, is back in it (20261215120000)');


-- 9. Rejoining doesn't link you with someone you now have a block with or can't see (20261215120000) ------
-- A second night of the owner's. Ana has a night that day with a stop linked to each of its
-- five stops; at four of them one more friend is linked too. Two-digit ids, 10 to 99, so
-- nothing clashes with the ids above.
create function pg_temp.n2(i integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-b000-0000000eef' || i)::uuid $$;
create function pg_temp.s2(i integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-c000-0000000eef' || i)::uuid $$;
create function pg_temp.grp2(i integer) returns uuid language sql as $$
  select linked_group_id from public.stops where id = pg_temp.s2(i) $$;

--   night 10 owner's   20 ana's   30 gus's   31 dan's   32 sid's   33 cal's
--   group A: stops 11 (owner), 21 (ana), 31 (gus)     B: 12, 22, 32 (dan)
--         C: 13, 23, 33 (sid)                         D: 14, 24, 34 (cal)
--         E: 15, 25 (the owner's and ana's only)
insert into public.nights (id, user_id, title, person, date, bucket, rank_index, visibility) values
  (pg_temp.n2(10), pg_temp.u(1), 'REJ second', '', '2026-12-05', 'loved', 0, 'public'),
  (pg_temp.n2(20), pg_temp.u(2), 'REJ ana second', '', '2026-12-05', 'loved', 0, 'public'),
  (pg_temp.n2(30), pg_temp.u(8), 'REJ gus second', '', '2026-12-05', 'loved', 1, 'public'),
  (pg_temp.n2(31), pg_temp.u(6), 'REJ dan second', '', '2026-12-05', 'loved', 0, 'public'),
  (pg_temp.n2(32), pg_temp.u(7), 'REJ sid second', '', '2026-12-05', 'loved', 0, 'public'),
  (pg_temp.n2(33), pg_temp.u(5), 'REJ cal second', '', '2026-12-05', 'loved', 0, 'public');
insert into public.stops (id, night_id, name, category, sort_order, bucket, category_rank)
select pg_temp.s2(x.stop), pg_temp.n2(x.night), 'REJ second ' || x.stop, 'Bar', x.pos, 'loved', x.pos
from (values (11, 10, 0), (12, 10, 1), (13, 10, 2), (14, 10, 3), (15, 10, 4),
             (21, 20, 0), (22, 20, 1), (23, 20, 2), (24, 20, 3), (25, 20, 4),
             (31, 30, 0), (32, 31, 0), (33, 32, 0), (34, 33, 0)) as x(stop, night, pos);
update public.stops s set linked_group_id = pg_temp.s2(10 + (right(s.id::text, 1))::int)
where s.id in (pg_temp.s2(11), pg_temp.s2(12), pg_temp.s2(13), pg_temp.s2(14), pg_temp.s2(15),
               pg_temp.s2(21), pg_temp.s2(22), pg_temp.s2(23), pg_temp.s2(24), pg_temp.s2(25),
               pg_temp.s2(31), pg_temp.s2(32), pg_temp.s2(33), pg_temp.s2(34));
insert into public.night_tags (night_id, tagged_user_id, tagged_by) values
  (pg_temp.n2(10), pg_temp.u(2), pg_temp.u(1));

select is(pg_temp.leave(2, pg_temp.n2(10)), 'left', '9: ana leaves the owner''s second night');
select ok(pg_temp.grp2(21) is null and pg_temp.grp2(22) is null and pg_temp.grp2(23) is null
          and pg_temp.grp2(24) is null and pg_temp.grp2(25) is null
          and pg_temp.grp2(31) = pg_temp.s2(11) and pg_temp.grp2(34) = pg_temp.s2(14),
          '9: all five of her stops are unlinked, and the others stay linked');

-- While she is away: gus blocks her, dan makes his account private (she doesn't follow him),
-- and sid makes his night private.
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(8), pg_temp.u(2));
update public.users set is_private = true where id = pg_temp.u(6);
update public.nights set visibility = 'private' where id = pg_temp.n2(32);

select is(pg_temp.rejoin(2, pg_temp.n2(10)), 'true', '9: ana rejoins');
select ok(pg_temp.grp2(21) is null and pg_temp.grp2(31) = pg_temp.s2(11),
          '9: she is not put back in a group with gus, who blocked her');
select ok(pg_temp.grp2(22) is null and pg_temp.grp2(32) = pg_temp.s2(12),
          '9: nor with dan, now a private account she doesn''t follow');
select ok(pg_temp.grp2(23) is null and pg_temp.grp2(33) = pg_temp.s2(13),
          '9: nor with sid, whose night is now private');
select ok(pg_temp.grp2(24) = pg_temp.s2(14) and pg_temp.grp2(25) = pg_temp.s2(15),
          '9: but she is back with cal, and at the stop only the owner shares');
select ok(exists (select 1 from public.night_tags
                      where night_id = pg_temp.n2(10) and tagged_user_id = pg_temp.u(2) and stop_id is null)
          and not exists (select 1 from lore_private.night_leave_links where night_id = pg_temp.n2(10)),
          '9: her tag is back, and no saved link is kept for later');

-- The other side: a private account is put back only beside people who follow them.
delete from public.blocks where blocker_id = pg_temp.u(8) and blocked_id = pg_temp.u(2);
update public.users set is_private = false where id = pg_temp.u(6);
update public.nights set visibility = 'public' where id = pg_temp.n2(32);
select is(pg_temp.leave(2, pg_temp.n2(10)), 'left', '9: ana leaves again');
update public.users set is_private = true where id = pg_temp.u(2);
select is(pg_temp.rejoin(2, pg_temp.n2(10)), 'true', '9: and rejoins as a private account');
select ok(pg_temp.grp2(24) is null and pg_temp.grp2(34) = pg_temp.s2(14),
          '9: not back beside cal, who doesn''t follow her and so can''t see her account');
select is(pg_temp.grp2(25), pg_temp.s2(15), '9: but back beside the owner, who follows her');
update public.users set is_private = false where id = pg_temp.u(2);

select * from finish();

rollback;
