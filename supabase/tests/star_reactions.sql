-- supabase/tests/star_reactions.sql
--
-- pgTAP tests for supabase/migrations/20261229170000_star_reactions.sql: the five stars save, the
-- kinds Lore 1.0 saves still do, and nothing else does.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db    or    pg_prove -d "$DB_URL" supabase/tests/star_reactions.sql
-- One transaction of throwaway rows; the final ROLLBACK undoes all of it.
--
-- People  owner ...-a000-0000000f1e01, friend ...-a000-0000000f1e02 (follows them, isn't on the night)
-- Night   ...-b000-0000000f1e01

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';

select plan(13);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-0000000f1e01', 'star-owner@test.local'),
  ('00000000-0000-4000-a000-0000000f1e02', 'star-friend@test.local');

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'STAR-TEST'
from auth.users u
where u.email like 'star-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-0000000f1e01', 'test_star_owner', 'Owner'),
  ('00000000-0000-4000-a000-0000000f1e02', 'test_star_friend', 'Friend')
  on conflict (id) do nothing;
update public.users set is_private = false where username like 'test_star_%';

insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-0000000f1e01', '00000000-0000-4000-a000-0000000f1e01', 'Star night', '', '2026-12-19', 'public');
insert into public.follows (follower_id, following_id) values
  ('00000000-0000-4000-a000-0000000f1e02', '00000000-0000-4000-a000-0000000f1e01');

-- Runs one query as the friend: its first column, or 'error <sqlstate>'.
create function pg_temp.ask(p_sql text) returns text language plpgsql as $f$
declare
  v_me text := current_user;
  v_out text;
begin
  perform set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-a000-0000000f1e02","role":"authenticated"}', true);
  set local role authenticated;
  execute p_sql into v_out;
  execute format('set local role %I', v_me);
  return coalesce(v_out, 'null');
exception when others then
  return 'error ' || sqlstate;
end $f$;

create function pg_temp.react(p_kind text) returns text language sql as $f$
  select pg_temp.ask(format('select public.set_reaction(%L, %L)', '00000000-0000-4000-b000-0000000f1e01', p_kind))
$f$;

create function pg_temp.saved() returns text language sql as $f$
  select coalesce(string_agg(l.kind, ','), 'none') from public.night_likes l
  where l.night_id = '00000000-0000-4000-b000-0000000f1e01'
$f$;

-- 1.1's stars
select is(pg_temp.react('shooting_star'), 'shooting_star', 'a shooting star');
select is(pg_temp.react('north_star'), 'north_star', 'the North Star');
select is(pg_temp.react('planet'), 'planet', 'a ringed planet');
select is(pg_temp.react('eclipse'), 'eclipse', 'an eclipse, from someone who isn''t on the night');
select is(pg_temp.react('supernova'), 'supernova', 'a supernova');
select is(pg_temp.saved(), 'supernova', 'one reaction a person');

-- 1.0.1's words
select is(pg_temp.react('legendary'), 'legendary', 'legendary still saves');
select is(pg_temp.react('next'), 'next', 'next still saves');
select is(pg_temp.react('there'), 'error 42501', '"I was there" is still only for people on the night');
select is(pg_temp.react('comet'), 'error 23514', 'a kind nobody knows is refused');
select is(pg_temp.saved(), 'next', '... and a refused change keeps the one you had');
select is(pg_temp.react(null), 'null', 'taken back');
select is(pg_temp.ask('insert into public.night_likes (night_id, user_id) values '
                      '(''00000000-0000-4000-b000-0000000f1e01'', auth.uid()) returning kind'),
          'legendary', 'a plain like is still a legendary');

select * from finish();
rollback;
