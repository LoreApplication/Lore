-- supabase/tests/activity_replies.sql
--
-- pgTAP tests for supabase/migrations/20261227210000_activity_replies.sql: comments on someone else's
-- night in your Activity, once you commented on it or are tagged on it. The rest of my_activity is in
-- my_activity.sql. Never live: a local stack or a branch DB, as postgres (`supabase test db`). One
-- transaction, undone by the final ROLLBACK.
--
-- People: pg_temp.u(n) = 00000000-0000-4000-a000-000000d5XXXX.
--   1 M   the caller, follows O and P      2 O   the owner
--   3 S   follows O too                    4 X   M blocked X
--   5 Y   Y blocked M                      6 Z   O blocked Z
--   7 P   a private account          8 T   tagged on O's night 8, doesn't follow O
--   9 F   tagged on O's night 8, follows O
-- Nights (O's, public, unless said): 1 M commented   2 M tagged   3 neither   4 Only me, M tagged
--   5 P's, M commented   6 M's own   7 M commented, then took it back
--   8 T and F both tagged

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(28);

create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000d5' || lpad(n::text, 4, '0'))::uuid;
$$;
create function pg_temp.n(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-b000-000000d5' || lpad(n::text, 4, '0'))::uuid;
$$;
create function pg_temp.c(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-d000-000000d5' || lpad(n::text, 4, '0'))::uuid;
$$;

create function pg_temp.ask(p_caller integer, p_sql text) returns text language plpgsql as $$
declare
  v_me text := current_user;
  v text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(p_caller), 'role', 'authenticated')::text, true);
  begin
    set local role authenticated;
    execute p_sql into v;
  exception when others then
    v := 'ERROR ' || sqlstate;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;

-- "21,11": the comments in this person's Activity, by number, newest first.
create function pg_temp.comments(p_caller integer) returns text language sql as $$
  select pg_temp.ask(p_caller,
    'select coalesce(string_agg(right(a.id, 4)::int::text, '','' order by a.created_at desc), '''')
     from public.my_activity() a where a.kind = ''comment''');
$$;

insert into auth.users (id, email)
select pg_temp.u(n), 'rep-' || n || '@test.local' from generate_series(1, 9) n;
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, u.id, 'REP-TEST' from auth.users u where u.email like 'rep-%@test.local';
insert into public.users (id, username, display_name)
select pg_temp.u(n), 'test_rep_' || n, 'Person ' || n from generate_series(1, 9) n;
insert into public.follows (follower_id, following_id) values
  (pg_temp.u(1), pg_temp.u(2)), (pg_temp.u(1), pg_temp.u(7)), (pg_temp.u(3), pg_temp.u(2)),
  (pg_temp.u(9), pg_temp.u(2));
update public.users set is_private = true where id = pg_temp.u(7);

insert into public.nights (id, user_id, title, person, date, visibility)
select pg_temp.n(n), pg_temp.u(case n when 5 then 7 when 6 then 1 else 2 end), 'Night ' || n, '',
       to_char(current_date - 5, 'YYYY-MM-DD'), case n when 4 then 'private' else 'public' end
from generate_series(1, 7) n;
insert into public.nights (id, user_id, title, person, date, visibility)
values (pg_temp.n(8), pg_temp.u(2), 'Night 8', '', to_char(current_date - 5, 'YYYY-MM-DD'), 'public');
insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id, created_at) values
  (pg_temp.n(2), pg_temp.u(1), pg_temp.u(2), null, now() - interval '20 hours'),
  (pg_temp.n(4), pg_temp.u(1), pg_temp.u(2), null, now() - interval '20 hours'),
  (pg_temp.n(8), pg_temp.u(8), pg_temp.u(2), null, now() - interval '20 hours'),
  (pg_temp.n(8), pg_temp.u(9), pg_temp.u(2), null, now() - interval '20 hours');

-- (number, night, by, hours ago)
insert into public.night_comments (id, night_id, user_id, body, created_at)
select pg_temp.c(x.id), pg_temp.n(x.night), pg_temp.u(x.by), 'comment ' || x.id, now() - make_interval(hours => x.ago)
from (values
  (10, 1, 3, 12),   -- before M's
  (11, 1, 1, 10),   -- M's
  (12, 1, 2, 9),    -- O answers
  (13, 1, 3, 8),
  (14, 1, 1, 7),    -- M's again
  (15, 1, 4, 6),    -- X
  (16, 1, 5, 6),    -- Y
  (17, 1, 6, 6),    -- Z
  (21, 2, 3, 30),   -- before M was tagged
  (22, 2, 3, 5),
  (31, 3, 3, 5),
  (41, 4, 3, 5),
  (51, 5, 1, 10),   -- M's
  (52, 5, 7, 4),
  (61, 6, 3, 3),
  (62, 6, 1, 2),    -- M's, on M's own night
  (63, 6, 2, 1),
  (71, 7, 1, 10),   -- M's
  (72, 7, 3, 6),
  (81, 8, 3, 5),    -- S, after T and F were tagged
  (82, 8, 2, 4)     -- O
) as x(id, night, by, ago);
insert into public.blocks (blocker_id, blocked_id) values
  (pg_temp.u(1), pg_temp.u(4)), (pg_temp.u(5), pg_temp.u(1)), (pg_temp.u(2), pg_temp.u(6));

select is(pg_temp.comments(1), '63,61,52,22,72,13,12',
          'M: on M''s own night, and after M''s first comment or tag; never M''s, X''s, Y''s or Z''s, nor on 3 or 4');
select is(pg_temp.ask(1, format('select count(*)::text || '' '' || count(distinct id)::text from public.my_activity()
                                 where kind = ''comment'' and night_id = %L', pg_temp.n(6))), '2 2',
          'a comment on M''s own night is there once, though M wrote there too');
select is(pg_temp.ask(1, format('select actor_username || '' '' || night_owner_id::text || '' '' || night_title || '' '' || detail
                                 from public.my_activity() where id = %L', 'comment:' || pg_temp.c(12))),
          'test_rep_2 ' || pg_temp.u(2) || ' Night 1 comment 12', 'with who, whose night, its title and the words');

-- Each is a comment M can read on the night's page: the table's own policies say so.
select is(pg_temp.ask(1, 'select count(*)::text from public.my_activity() a where a.kind = ''comment''
                          and not exists (select 1 from public.night_comments c where ''comment:'' || c.id::text = a.id)'),
          '0', 'nothing the page itself wouldn''t show');

-- The others.
select ok(pg_temp.comments(6) = '', 'Z, blocked by O: nothing from O''s night');
select ok(pg_temp.comments(4) not like '%11%' and pg_temp.comments(4) not like '%14%', 'X hears nothing from M');
select ok(pg_temp.comments(5) not like '%11%' and pg_temp.comments(5) not like '%14%', 'Y hears nothing from M');
select ok(',' || pg_temp.comments(3) || ',' like '%,11,%', 'S does');

-- Tagged on O's night 8, but T doesn't follow O: T can read the night, not its comments.
select ok(exists (select 1 from public.night_tags where night_id = pg_temp.n(8) and tagged_user_id = pg_temp.u(8)),
          'T is tagged on 8');
select is(pg_temp.ask(8, format('select count(*)::text from public.nights where id = %L', pg_temp.n(8))),
          '1', 'T can read night 8 itself');
select is(pg_temp.ask(8, format('select count(*)::text from public.night_comments where night_id = %L', pg_temp.n(8))),
          '0', 'but the night page shows T none of its comments');
select is(pg_temp.comments(8), '', 'so T gets no replies from 8 in Activity');
select is(pg_temp.ask(8, 'select count(*)::text from public.my_activity() a where a.kind = ''tag'''),
          '1', 'while T still hears about being added to 8');

-- F is tagged on the same night and follows O, so F may read its comments.
select is(pg_temp.ask(9, format('select count(*)::text from public.night_comments where night_id = %L', pg_temp.n(8))),
          '2', 'F sees both comments on the night page');
select is(pg_temp.comments(9), '82,81', 'and gets both as replies in Activity');

-- T starts following O: now the page shows the comments, and so does Activity.
insert into public.follows (follower_id, following_id) values (pg_temp.u(8), pg_temp.u(2));
select is(pg_temp.comments(8), '82,81', 'T follows O: the replies from 8 arrive');
delete from public.follows where follower_id = pg_temp.u(8) and following_id = pg_temp.u(2);
select is(pg_temp.comments(8), '', 'T unfollows O: they go again');

-- M takes the comment on 7 back.
delete from public.night_comments where id = pg_temp.c(71);
select is(pg_temp.comments(1), '63,61,52,22,13,12', 'without a comment of M''s there, no more from it');

-- M stops following O but is still tagged on 2 and commented on 1: the night page hides O's
-- comments from someone who doesn't follow O, so Activity does too.
delete from public.follows where follower_id = pg_temp.u(1) and following_id = pg_temp.u(2);
select is(pg_temp.comments(1), '63,61,52', 'M stops following O: O''s nights'' replies go, M''s own night and P''s stay');
insert into public.follows (follower_id, following_id) values (pg_temp.u(1), pg_temp.u(2));
select is(pg_temp.comments(1), '63,61,52,22,13,12', 'M follows O again: they come back');

-- Untagged from 2.
delete from public.night_tags where night_id = pg_temp.n(2) and tagged_user_id = pg_temp.u(1);
select is(pg_temp.comments(1), '63,61,52,13,12', 'nor once M isn''t on it');

-- Nights M can't see any more.
update public.nights set visibility = 'private' where id = pg_temp.n(1);
select is(pg_temp.comments(1), '63,61,52', 'O makes the night Only me: its comments go, though M wrote there');
update public.nights set visibility = 'public' where id = pg_temp.n(1);
delete from public.follows where follower_id = pg_temp.u(1) and following_id = pg_temp.u(7);
select is(pg_temp.comments(1), '63,61,13,12', 'M stops following P, a private account: P''s night goes');
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(2), pg_temp.u(1));
select is(pg_temp.comments(1), '61', 'O blocks M: O''s nights and O''s words go');
delete from public.blocks where blocker_id = pg_temp.u(2) and blocked_id = pg_temp.u(1);

-- Deleting the night takes them with it.
insert into public.follows (follower_id, following_id) values (pg_temp.u(1), pg_temp.u(2)) on conflict do nothing;
select is(pg_temp.comments(1), '63,61,13,12', 'back once the block is gone');
delete from public.nights where id = pg_temp.n(1);
select is(pg_temp.comments(1), '63,61', 'a deleted night''s are gone');

-- A page is still a page.
select is(pg_temp.ask(1, 'select string_agg(right(id, 4)::int::text, '','') from public.my_activity(1)'), '63', 'p_limit still counts them');
select is(pg_temp.ask(1, 'select coalesce(string_agg(right(id, 4)::int::text, '',''), '''') from public.my_activity(50, now() - interval ''2 hours'') where kind = ''comment'''),
          '61', 'and p_before still cuts');

select * from finish();
rollback;
