-- supabase/tests/activity_ranked.sql
--
-- pgTAP tests for supabase/migrations/20261229170000_activity_ranked.sql: "Sam ranked WV Holiday Bar
-- Crawl" in my_activity. The rest of my_activity is in my_activity.sql, activity_replies.sql,
-- numbers_and_homes.sql and activity_invites.sql. Never live: a local stack or a branch DB, as postgres
-- (`supabase test db`). One transaction, undone by the final ROLLBACK.
--
-- People: pg_temp.u(n) = 00000000-0000-4000-a000-000000e8XXXX.
--   1 Ava  her night, ranked       2 Sam  tagged, ranks it      3 Jo   tagged, ranked before Sam
--   4 Mia  tagged, never ranks it  5 Leo  follows Ava, not on it

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(20);

create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000e8' || lpad(n::text, 4, '0'))::uuid $$;
create function pg_temp.n(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-b000-000000e8' || lpad(n::text, 4, '0'))::uuid $$;
-- Who person n is told ranked something, newest first: "2 3", or "-".
create function pg_temp.told(n integer, p_kind text default 'ranked') returns text language plpgsql as $$
declare v text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(n), 'role', 'authenticated')::text, true);
  set local role authenticated;
  select coalesce(string_agg(right(a.actor_id::text, 1), ' ' order by a.created_at desc, a.id), '-') into v
  from public.my_activity() a where a.kind = p_kind;
  reset role;
  return v;
end $$;

insert into auth.users (id, email) select pg_temp.u(n), 'rkd-' || n || '@test.local' from generate_series(1, 5) n;
insert into public.users (id, username, display_name)
select pg_temp.u(n), 'test_rkd_' || n, (array['Ava', 'Sam', 'Jo', 'Mia', 'Leo'])[n] from generate_series(1, 5) n;
insert into public.follows (follower_id, following_id) values (pg_temp.u(5), pg_temp.u(1));

insert into public.nights (id, user_id, title, person, date, bucket, rank_index, visibility, created_at) values
  (pg_temp.n(1), pg_temp.u(1), 'WV Holiday Bar Crawl', '', '2026-12-19', 'loved', 0, 'public', now() - interval '5 days');
insert into public.night_tags (night_id, tagged_user_id, tagged_by)
select pg_temp.n(1), pg_temp.u(n), pg_temp.u(1) from generate_series(2, 4) n;

-- Jo ranks it, then Sam.
insert into public.nights (id, user_id, title, person, date, bucket, rank_index, visibility, tagged_from_night_id, created_at) values
  (pg_temp.n(3), pg_temp.u(3), 'WV Holiday Bar Crawl', '', '2026-12-19', 'fine', 0, 'public', pg_temp.n(1), now() - interval '4 days');
insert into public.nights (id, user_id, title, person, date, bucket, rank_index, visibility, tagged_from_night_id, created_at) values
  (pg_temp.n(2), pg_temp.u(2), 'WV Holiday Bar Crawl', '', '2026-12-19', 'meh', 3, 'public', pg_temp.n(1), now() - interval '3 days');

select is(pg_temp.told(1), '-', 'Ava, whose night it is, gets no row here: the app tells her already');
select is(pg_temp.told(3), '2', 'Jo, who had ranked it, is told Sam did');
select is(pg_temp.told(2), '-', 'Sam isn''t told about himself, nor about Jo, who ranked it before him');
select is(pg_temp.told(4), '-', 'Mia hasn''t ranked it: nothing says a friend has');
select is(pg_temp.told(5), '-', 'Leo wasn''t there: nothing');

select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(3), 'role', 'authenticated')::text, true);
set local role authenticated;
select results_eq(
  $$select id, actor_username, created_at, night_id, night_owner_id, night_title, detail from public.my_activity() where kind = 'ranked'$$,
  $$values ('ranked:' || pg_temp.n(1) || ':' || pg_temp.u(2), 'test_rkd_2', now() - interval '3 days',
            pg_temp.n(1), pg_temp.u(1), 'WV Holiday Bar Crawl', null::text)$$,
  'the row: Ava''s night, dated when Sam ranked it, and never where it landed');
reset role;

-- Ranking it again is the same row.
update public.nights set bucket = 'loved', rank_index = 0 where id = pg_temp.n(2);
select is(pg_temp.told(3), '2', 'a changed rank is still one row');

-- Only me, and not ranked yet.
update public.nights set visibility = 'private' where id = pg_temp.n(2);
select is(pg_temp.told(3), '-', 'Sam makes his Only me: nobody is told');
update public.nights set visibility = 'public', bucket = null, rank_index = null where id = pg_temp.n(2);
select is(pg_temp.told(3), '-', 'a copy with no rank says nothing');
update public.nights set bucket = 'loved', rank_index = 0 where id = pg_temp.n(2);
update public.nights set visibility = 'private' where id = pg_temp.n(3);
select is(pg_temp.told(3), '2', 'Jo''s own Only me ranking still counts as hers');
update public.nights set visibility = 'public' where id = pg_temp.n(3);

-- A private account.
update public.users set is_private = true where id = pg_temp.u(2);
select is(pg_temp.told(3), '-', 'Sam''s account is private and Jo doesn''t follow him: nothing');
insert into public.follows (follower_id, following_id) values (pg_temp.u(3), pg_temp.u(2));
select is(pg_temp.told(3), '2', 'she follows him: told');
update public.users set is_private = false where id = pg_temp.u(2);
update public.users set is_private = true where id = pg_temp.u(1);
select is(pg_temp.told(3), '-', 'Ava''s account is private and Jo doesn''t follow her: she can''t open the night');
update public.users set is_private = false where id = pg_temp.u(1);

-- Blocks, off the night, and a night made Only me.
savepoint blocks;
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(2), pg_temp.u(3));
select is(pg_temp.told(3), '-', 'never across a block');
rollback to savepoint blocks;
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(1), pg_temp.u(2));
select is(pg_temp.told(3), '-', 'Ava and Sam blocked: he isn''t on her night, so Jo isn''t told');
rollback to savepoint blocks;
savepoint untag;
delete from public.night_tags where night_id = pg_temp.n(1) and tagged_user_id = pg_temp.u(2);
select is(pg_temp.told(3), '-', 'Sam is taken off the night: his row goes');
rollback to savepoint untag;
update public.nights set visibility = 'private' where id = pg_temp.n(1);
select is(pg_temp.told(3), '-', 'the night is Only me now: gone for Jo');

-- A third person ranks it later: both who had are told.
update public.nights set visibility = 'public' where id = pg_temp.n(1);
insert into public.nights (id, user_id, title, person, date, bucket, rank_index, visibility, tagged_from_night_id) values
  (pg_temp.n(4), pg_temp.u(4), 'WV Holiday Bar Crawl', '', '2026-12-19', 'fine', 0, 'public', pg_temp.n(1));
select is(pg_temp.told(2) || ' / ' || pg_temp.told(3), '4 / 4 2', 'Mia ranks it too: Sam and Jo are told');
select is(pg_temp.told(4), '-', 'and Mia hears nothing about before hers');

select set_config('request.jwt.claims', '', true);
select is((select count(*)::int from public.my_activity()), 0, 'nobody signed in: nothing');

select * from finish();
rollback;
