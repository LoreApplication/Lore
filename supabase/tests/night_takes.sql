-- supabase/tests/night_takes.sql
--
-- pgTAP tests for supabase/migrations/20261224100000_night_takes.sql: who sees the takes on a night.
-- Run on a local stack or a branch DB, never live, as postgres. One transaction, rolled back.
--
-- a owns the night. b (loved) and d (meh) are tagged; c asked and isn't; e is tagged and blocked
-- with b; f only follows a.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(12);

create function pg_temp.u(p text) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-0000000074' || p)::uuid $$;
create function pg_temp.as_user(p text) returns void language sql as $$
  select set_config('request.jwt.claims',
                    json_build_object('role', 'authenticated', 'sub', pg_temp.u(p))::text, true) $$;
create function pg_temp.names() returns text language sql as $$
  select coalesce(string_agg(name || ':' || coalesce(gut, '-') || ':' || coalesce(favorite_stop, '-'), ' ' order by name), '')
  from public.night_takes('00000000-0000-4000-b000-000000007401') $$;

insert into auth.users (id, email)
select pg_temp.u(x), 'takes-' || x || '@test.local' from unnest(array['a0','b0','c0','d0','e0','f0']) x;
insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'TAKES-TEST'
from auth.users u
where u.email like 'takes-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);
insert into public.users (id, username, display_name)
select pg_temp.u(x), 'test_takes_' || x, n
from (values ('a0','Noah B'), ('b0','Sam Park'), ('c0','Jules M'), ('d0','Dana'), ('e0','Eve'), ('f0','Flo')) v(x, n)
on conflict (id) do nothing;
update public.users set is_private = false where username like 'test_takes_%';

insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-000000007401', pg_temp.u('a0'), 'Holiday Crawl', '', '2026-12-19', 'public');
insert into public.stops (night_id, name, category, sort_order, place_kind) values
  ('00000000-0000-4000-b000-000000007401', 'Smalls', 'bar', 0, 'venue'),
  ('00000000-0000-4000-b000-000000007401', 'Dante', 'bar', 1, 'venue');
insert into public.night_tags (night_id, tagged_user_id, tagged_by)
select '00000000-0000-4000-b000-000000007401', pg_temp.u(x), pg_temp.u('a0') from unnest(array['b0','d0','e0']) x;
insert into public.follows (follower_id, following_id) values (pg_temp.u('f0'), pg_temp.u('a0'));
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u('e0'), pg_temp.u('b0'));
insert into public.clip_takes (night_id, user_id, gut, favorite_stop) values
  ('00000000-0000-4000-b000-000000007401', pg_temp.u('b0'), 'loved', 'Smalls'),
  ('00000000-0000-4000-b000-000000007401', pg_temp.u('c0'), 'loved', 'Dante'),
  ('00000000-0000-4000-b000-000000007401', pg_temp.u('d0'), 'meh', 'Dante');

select ok(has_function_privilege('authenticated', 'public.night_takes(uuid)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.night_takes(uuid)', 'EXECUTE'), 'signed-in people only');

select pg_temp.as_user('a0');
select is(pg_temp.names(), 'Dana:-:Dante Sam:loved:Smalls', 'the owner: a Loved is named, a Meh only says a take is in');
select pg_temp.as_user('d0');
select is(pg_temp.names(), 'Dana:meh:Dante Sam:loved:Smalls', 'your own is whole');
select pg_temp.as_user('c0');
select is(pg_temp.names(), '', 'someone who only asked sees nothing');
select pg_temp.as_user('f0');
select is(pg_temp.names(), '', 'nor does a follower');
select pg_temp.as_user('e0');
select is(pg_temp.names(), 'Dana:-:Dante', 'never across a block');
select set_config('request.jwt.claims', '{"role":"anon"}', true);
select is(pg_temp.names(), '', 'nobody signed in, nothing');

-- The owner adds c: the take shows.
insert into public.night_tags (night_id, tagged_user_id, tagged_by)
values ('00000000-0000-4000-b000-000000007401', pg_temp.u('c0'), pg_temp.u('a0'));
select pg_temp.as_user('a0');
select is(pg_temp.names(), 'Dana:-:Dante Jules:loved:Dante Sam:loved:Smalls', 'added: the take is on the night');

-- A stop made private is never named again.
update public.stops set place_kind = 'private' where night_id = '00000000-0000-4000-b000-000000007401' and name = 'Dante';
select is(pg_temp.names(), 'Dana:-:- Jules:loved:- Sam:loved:Smalls', 'a private place is not named');

delete from public.night_tags where night_id = '00000000-0000-4000-b000-000000007401' and tagged_user_id = pg_temp.u('c0');
select is(pg_temp.names(), 'Dana:-:- Sam:loved:Smalls', 'an untag hides theirs');

update public.nights set visibility = 'private' where id = '00000000-0000-4000-b000-000000007401';
select pg_temp.as_user('b0');
select is(pg_temp.names(), '', 'a private night shows nothing, tagged or not');
select pg_temp.as_user('a0');
select is(pg_temp.names(), 'Dana:-:- Sam:loved:Smalls', 'its owner still sees them');

select * from finish();
rollback;
