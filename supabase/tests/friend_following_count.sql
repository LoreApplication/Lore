-- supabase/tests/friend_following_count.sql
--
-- pgTAP tests for supabase/migrations/20261219190000_friend_following_count.sql: how many people
-- p_user follows, only for someone who follows them.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/friend_following_count.sql
-- One transaction: everything it makes goes at ROLLBACK.
--
-- People
--   a   the profile's owner: follows b and c. f follows a.
--   f   follows a
--   s   doesn't follow a
--   p   a private account: follows b. f follows p (accepted), s doesn't.
--   b, c  followed by a; nobody else of note

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';
set local client_min_messages = warning;

select plan(10);

-- Fixture ---------------------------------------------------------------------------------
create temp table person (who text primary key, id uuid) on commit drop;
insert into person values
  ('a', '00000000-0000-4000-a000-0000000061a1'),
  ('b', '00000000-0000-4000-a000-0000000061b1'),
  ('c', '00000000-0000-4000-a000-0000000061c1'),
  ('f', '00000000-0000-4000-a000-0000000061f1'),
  ('s', '00000000-0000-4000-a000-0000000061e1'),
  ('p', '00000000-0000-4000-a000-0000000061d1');

insert into auth.users (id, email)
select p.id, 'following-' || p.who || '@test.local' from person p;
-- users_require_invite refuses a public.users row without an invites row for it.
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, p.id, 'FOLLOWING-TEST' from person p
where not exists (select 1 from public.invites i where i.invitee_id = p.id);
insert into public.users (id, username, display_name)
select p.id, 'test_following_' || p.who, 'Following ' || p.who from person p
on conflict (id) do nothing;
update public.users set is_private = false where id in (select id from person);

insert into public.follows (follower_id, following_id)
select x.id, y.id
from (values ('a', 'b'), ('a', 'c'), ('f', 'a'), ('p', 'b'), ('f', 'p')) as v (who, whom)
join person x on x.who = v.who
join person y on y.who = v.whom;
-- Private only now: following a private account directly is refused.
update public.users set is_private = true where id = (select id from person where who = 'p');

create function pg_temp.id_of(p_who text) returns uuid
language sql as $f$ select p.id from pg_temp.person p where p.who = p_who $f$;

-- friend_following_count(p_owner) as p_who (null: signed in with no user).
create function pg_temp.seen_by(p_who text, p_owner text) returns integer
language plpgsql
as $f$
declare
  v_me    text := current_user;
  -- Read before the role switch: authenticated can't read pg_temp.person.
  v_owner uuid := pg_temp.id_of(p_owner);
  v_who   uuid := pg_temp.id_of(p_who);
  v_n     integer;
begin
  perform set_config('request.jwt.claims',
    case when v_who is null then '{"role":"authenticated"}'
         else jsonb_build_object('sub', v_who, 'role', 'authenticated')::text end, true);
  set local role authenticated;
  v_n := public.friend_following_count(v_owner);
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  return v_n;
end $f$;

-- 1. Who gets a number --------------------------------------------------------------------------
select is(pg_temp.seen_by('f', 'a'), 2, 'a follower sees how many people a follows');
select is(pg_temp.seen_by('f', 'p'), 1, 'an accepted follower of a private account sees it too');
select is(pg_temp.seen_by('a', 'b'), 0, 'someone who follows nobody: 0');

-- 2. Who gets nothing ---------------------------------------------------------------------------
select is(pg_temp.seen_by('s', 'a'), null, 'someone who does not follow a: null');
select is(pg_temp.seen_by('s', 'p'), null, 'a private account, to someone not accepted: null');
select is(pg_temp.seen_by('b', 'a'), null, 'being followed by a is not enough');
select is(pg_temp.seen_by(null, 'a'), null, 'no signed-in user: null');
select is(pg_temp.seen_by('f', 'nobody'), null, 'no such person: null');
select is(has_function_privilege('anon', 'public.friend_following_count(uuid)', 'execute'), false,
          'anon cannot call it');

-- 3. A block -----------------------------------------------------------------------------------
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.id_of('a'), pg_temp.id_of('f'));
select is(pg_temp.seen_by('f', 'a'), null, 'a block: null');

select * from finish();
rollback;
