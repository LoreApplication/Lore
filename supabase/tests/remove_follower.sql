-- supabase/tests/remove_follower.sql
--
-- pgTAP tests for supabase/migrations/20261224190000_remove_follower.sql: your own followers, and
-- removing one without blocking them. Never live: a local stack or a branch DB, as postgres
-- (`supabase test db`). One transaction, undone by the final ROLLBACK.
--
-- People: pg_temp.u(n) = 00000000-0000-4000-a000-000000d3XXXX.
--   1 M   the caller, public           2 S   follows M (3 days ago), and M follows S back
--   3 J   follows M (1 day ago)        4 B   follows M, but blocked M (see below)
--   5 R   asked to follow M            6 X   follows S, not M
-- Blocking removes follows, so B's follow is written after the block with the triggers off.
-- M's nights: n1 with S and J tagged, n2 with nobody.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(27);

create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000d3' || lpad(n::text, 4, '0'))::uuid;
$$;

create function pg_temp.n(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-b000-000000d3' || lpad(n::text, 4, '0'))::uuid;
$$;

-- One value, asked as this person ('ERROR <code>' when refused).
create function pg_temp.ask(p_caller integer, p_sql text, p_role text default 'authenticated')
returns text language plpgsql as $$
declare
  v_me text := current_user;
  v text;
begin
  perform set_config('request.jwt.claims',
                     json_strip_nulls(json_build_object('sub', case when p_caller is null then null else pg_temp.u(p_caller) end,
                                                        'role', p_role))::text, true);
  begin
    execute format('set local role %I', p_role);
    execute p_sql into v;
  exception when others then
    v := 'ERROR ' || sqlstate;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;

-- "3,2": the caller's followers by number, in the order given.
create function pg_temp.followers(p_caller integer) returns text language sql as $$
  select pg_temp.ask(p_caller,
    'select coalesce(string_agg(right(id::text, 4)::int::text, '','' order by ord), '''')
     from public.my_followers() with ordinality as f(id, username, display_name, avatar_url, followed_at, i_follow_back, ord)');
$$;

create function pg_temp.remove(p_caller integer, p_follower integer, p_role text default 'authenticated')
returns text language sql as $$
  select pg_temp.ask(p_caller, format('select public.remove_follower(%L)::text', pg_temp.u(p_follower)), p_role);
$$;

create function pg_temp.sees(p_caller integer, p_night integer) returns text language sql as $$
  select pg_temp.ask(p_caller, format('select count(*)::text from public.nights where id = %L', pg_temp.n(p_night)));
$$;

create function pg_temp.follows(a integer, b integer) returns boolean language sql as $$
  select exists (select 1 from public.follows where follower_id = pg_temp.u(a) and following_id = pg_temp.u(b));
$$;

create function pg_temp.activity(p_caller integer) returns text language sql as $$
  select pg_temp.ask(p_caller, 'select string_agg(a.id, '','' order by a.id) from public.my_activity() a');
$$;

insert into auth.users (id, email)
select pg_temp.u(n), 'rmf-' || n || '@test.local' from generate_series(1, 6) n;
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, u.id, 'RMF-TEST' from auth.users u where u.email like 'rmf-%@test.local';
insert into public.users (id, username, display_name, avatar_url)
select pg_temp.u(n), 'test_rmf_' || n, 'Person ' || n, 'https://example.invalid/a/' || n || '.jpg'
from generate_series(1, 6) n;

insert into public.follows (follower_id, following_id, created_at) values
  (pg_temp.u(2), pg_temp.u(1), now() - interval '3 days'),
  (pg_temp.u(3), pg_temp.u(1), now() - interval '1 day'),
  (pg_temp.u(1), pg_temp.u(2), now() - interval '2 days'),
  (pg_temp.u(6), pg_temp.u(2), now() - interval '1 day');
insert into public.follow_requests (requester_id, target_id) values
  (pg_temp.u(5), pg_temp.u(1)), (pg_temp.u(5), pg_temp.u(2));
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(4), pg_temp.u(1));
alter table public.follows disable trigger user;
insert into public.follows (follower_id, following_id) values (pg_temp.u(4), pg_temp.u(1));
alter table public.follows enable trigger user;

insert into public.nights (id, user_id, title, person, date, visibility)
values (pg_temp.n(1), pg_temp.u(1), 'WV Holiday Bar Crawl', '', to_char(current_date - 5, 'YYYY-MM-DD'), 'public'),
       (pg_temp.n(2), pg_temp.u(1), 'Dante', '', to_char(current_date - 4, 'YYYY-MM-DD'), 'public');
insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id)
values (pg_temp.n(1), pg_temp.u(2), pg_temp.u(1), null), (pg_temp.n(1), pg_temp.u(3), pg_temp.u(1), null);

-- Who follows you.
select is(pg_temp.followers(1), '3,2', 'M: J then S, newest first; B, who blocked M, and R, who only asked, are left out');
select is(pg_temp.followers(2), '6,1', 'S sees S''s own followers');
select is(pg_temp.followers(6), '', 'nobody follows X');
select is(pg_temp.ask(1, 'select string_agg(username || '' '' || i_follow_back::text, '','' order by username) from public.my_followers()'),
          'test_rmf_2 true,test_rmf_3 false', 'M follows S back, not J');
select is(pg_temp.ask(1, 'select count(*)::text from public.follows where following_id = auth.uid()'), '0',
          'the table itself still hides who follows you');

-- Refused, or nothing to do.
select is(pg_temp.ask(null, 'select count(*)::text from public.my_followers()', 'anon'), 'ERROR 42501', 'anon can''t list');
select is(pg_temp.remove(null, 2, 'anon'), 'ERROR 42501', 'anon can''t remove');
select is(pg_temp.ask(null, 'select count(*)::text from public.my_followers()'), '0', 'nobody signed in: no rows');
select is(pg_temp.remove(null, 2), 'ERROR 42501', 'nobody signed in: refused');
select is(pg_temp.remove(1, 1), 'false', 'yourself: nothing');
select is(pg_temp.remove(1, 6), 'false', 'X doesn''t follow M: nothing');
select ok(pg_temp.follows(6, 2), 'and X still follows S');

-- Removing S.
select is(pg_temp.sees(2, 2), '1', 'before: S sees M''s night');
create temp table before_s on commit drop as select pg_temp.activity(2) as ids;
select ok((select ids like '%follower:%' from before_s), 'S''s Activity has rows to compare');
select is(pg_temp.remove(1, 2), 'true', 'M removes S');
select ok(not pg_temp.follows(2, 1), 'S no longer follows M');
select ok(pg_temp.follows(1, 2), 'M still follows S');
select is(pg_temp.followers(1), '3', 'only J is left');
select is(pg_temp.remove(1, 2), 'false', 'again: nothing more, and no error');
select is(pg_temp.sees(2, 2) || pg_temp.sees(2, 1), '01', 'S sees only the night S is on');
select is((select count(*)::int from public.night_tags where night_id = pg_temp.n(1)), 2, 'the tags stay');
select is(pg_temp.activity(2), (select ids from before_s), 'S''s Activity reads the same as before: nothing about being removed');
select is(pg_temp.ask(2, format('select public.request_follow(%L)', pg_temp.u(1))), 'following', 'public: S can follow again');

-- A request still waiting goes too; one they sent to someone else doesn't.
select is(pg_temp.remove(1, 5), 'false', 'R never followed M');
select is((select string_agg(right(target_id::text, 1), ',') from public.follow_requests where requester_id = pg_temp.u(5)), '2',
          'R''s request to M is gone, the one to S stays');

-- A private account: even the night they're on goes, and they have to ask.
update public.users set is_private = true where id = pg_temp.u(1);
select is(pg_temp.remove(1, 3) || pg_temp.sees(3, 1), 'true0', 'private: J no longer sees the night J is on');
select is(pg_temp.ask(3, format('select public.request_follow(%L)', pg_temp.u(1))), 'requested', 'private: J has to ask');

select * from finish();
rollback;
