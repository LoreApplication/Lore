-- supabase/tests/feed_owner_ranks.sql
--
-- pgTAP tests for supabase/migrations/20261220100000_feed_owner_ranks.sql:
-- public.feed_owner_ranks(p_night_ids) gives the owner's top 3 ranks for nights the caller may
-- read, counts past gaps in rank_index, and gives nothing when the owner hides their top night,
-- when a better night is one the caller can't read, to strangers, across a block, signed out,
-- or for an empty or oversized list.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there (20261217160000_profile_shelf.sql included):
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/feed_owner_ranks.sql
-- One transaction: everything it makes goes at ROLLBACK.
--
-- People
--   a   the owner: ranked nights a1 (#1) to a5, and an unranked a6
--   f   follows a
--   s   doesn't follow a
--   x   a blocked x (x follows a)
--   y   y blocked a (y follows a)

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';
set local client_min_messages = warning;

select plan(22);

-- Fixture ---------------------------------------------------------------------------------
create temp table person (who text primary key, id uuid) on commit drop;
insert into person values
  ('a', '00000000-0000-4000-a000-0000000061a1'),
  ('f', '00000000-0000-4000-a000-0000000061f1'),
  ('s', '00000000-0000-4000-a000-0000000061e1'),
  ('x', '00000000-0000-4000-a000-0000000061d1'),
  ('y', '00000000-0000-4000-a000-0000000061c1');

insert into auth.users (id, email)
select p.id, 'feedrank-' || p.who || '@test.local' from person p;
-- users_require_invite refuses a public.users row without an invites row for it.
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, p.id, 'FEEDRANK-TEST' from person p
where not exists (select 1 from public.invites i where i.invitee_id = p.id);
insert into public.users (id, username, display_name)
select p.id, 'test_feedrank_' || p.who, 'Feed rank ' || p.who from person p
on conflict (id) do nothing;
update public.users set is_private = false where id in (select id from person);

create temp table night (tag text primary key, id uuid) on commit drop;
insert into night
select 'a' || k, ('00000000-0000-4000-b000-0000000061' || lpad(k::text, 2, '0'))::uuid
from generate_series(1, 6) as k;

insert into public.nights (id, user_id, title, person, date, visibility, rank_index)
select n.id, (select id from person where who = 'a'), 'Night ' || n.tag, '',
       '2026-0' || substr(n.tag, 2) || '-15', 'public',
       case when n.tag = 'a6' then null else substr(n.tag, 2)::int - 1 end
from night n;

insert into public.follows (follower_id, following_id)
select p.id, (select id from person where who = 'a') from person p where p.who in ('f', 'x', 'y');
insert into public.blocks (blocker_id, blocked_id)
values ((select id from person where who = 'a'), (select id from person where who = 'x')),
       ((select id from person where who = 'y'), (select id from person where who = 'a'));

create function pg_temp.id_of(p_who text) returns uuid
language sql as $f$ select p.id from pg_temp.person p where p.who = p_who $f$;

create function pg_temp.night_of(p_tag text) returns uuid
language sql as $f$ select n.id from pg_temp.night n where n.tag = p_tag $f$;

-- Runs one statement as someone signed in. Returns the number of rows it touched, or
-- 'error <sqlstate>'.
create function pg_temp.as_user(p_who text, p_sql text) returns text
language plpgsql
as $f$
declare
  v_me text := current_user;
  v_n  bigint;
begin
  begin
    perform set_config('request.jwt.claims', jsonb_build_object(
      'sub', pg_temp.id_of(p_who), 'role', 'authenticated')::text, true);
    set local role authenticated;
    execute p_sql;
    get diagnostics v_n = row_count;
    execute format('set local role %I', v_me);
    perform set_config('request.jwt.claims', '', true);
    return v_n::text;
  exception when others then
    return 'error ' || sqlstate;
  end;
end $f$;

-- feed_owner_ranks(ids) as p_who (null: signed in with no user), one set of rows per step.
create temp table got (step text, night uuid, owner_rank integer) on commit drop;
grant all on got to authenticated;

create function pg_temp.ranks(p_step text, p_who text, p_ids uuid[]) returns void
language plpgsql
as $f$
declare
  v_me  text := current_user;
  -- Read before the role switch: authenticated can't read pg_temp.person.
  v_who uuid := pg_temp.id_of(p_who);
begin
  perform set_config('request.jwt.claims',
    case when v_who is null then '{"role":"authenticated"}'
         else jsonb_build_object('sub', v_who, 'role', 'authenticated')::text end, true);
  set local role authenticated;
  insert into got select p_step, r.night_id, r.owner_rank from public.feed_owner_ranks(p_ids) r;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
end $f$;

create function pg_temp.all_nights() returns uuid[]
language sql as $f$ select array_agg(n.id order by n.tag) from pg_temp.night n $f$;

create function pg_temp.rows_in(p_step text) returns integer
language sql as $f$ select count(*)::integer from pg_temp.got g where g.step = p_step $f$;

create function pg_temp.rank_of(p_step text, p_tag text) returns integer
language sql as $f$
  select g.owner_rank from pg_temp.got g where g.step = p_step and g.night = pg_temp.night_of(p_tag)
$f$;

-- 1. A follower gets the top 3, nothing for #4, #5 or the unranked night -----------------------
do $$ begin perform pg_temp.ranks('follower', 'f', pg_temp.all_nights()); end $$;
select is(pg_temp.rows_in('follower'), 3, 'a follower gets three ranks');
select is(pg_temp.rank_of('follower', 'a1'), 1, 'a1 is #1');
select is(pg_temp.rank_of('follower', 'a2'), 2, 'a2 is #2');
select is(pg_temp.rank_of('follower', 'a3'), 3, 'a3 is #3');

do $$ begin perform pg_temp.ranks('owner', 'a', pg_temp.all_nights()); end $$;
select is(pg_temp.rows_in('owner'), 3, 'the owner gets the same three');

-- 2. Who gets nothing --------------------------------------------------------------------------
do $$ begin perform pg_temp.ranks('stranger', 's', pg_temp.all_nights()); end $$;
select is(pg_temp.rows_in('stranger'), 0, 'someone who does not follow a: nothing');
do $$ begin perform pg_temp.ranks('blocked', 'x', pg_temp.all_nights()); end $$;
select is(pg_temp.rows_in('blocked'), 0, 'a blocked x: nothing');
do $$ begin perform pg_temp.ranks('blocked-by-viewer', 'y', pg_temp.all_nights()); end $$;
select is(pg_temp.rows_in('blocked-by-viewer'), 0, 'y blocked a: nothing');
do $$ begin perform pg_temp.ranks('signed-out', null, pg_temp.all_nights()); end $$;
select is(pg_temp.rows_in('signed-out'), 0, 'no signed-in user: nothing');

-- 3. Grants ----------------------------------------------------------------------------------
select is(has_function_privilege('anon', 'public.feed_owner_ranks(uuid[])', 'execute'), false, 'anon cannot call it');
select is(has_function_privilege('authenticated', 'public.feed_owner_ranks(uuid[])', 'execute'), true, 'authenticated can');
select is((select count(*)::integer from pg_proc p, aclexplode(p.proacl) g
           where p.oid = 'public.feed_owner_ranks(uuid[])'::regprocedure and g.grantee = 0),
          0, 'and PUBLIC has no grant');

-- 4. A hidden top night hides every rank ---------------------------------------------------------
select is(pg_temp.as_user('a', format('update public.users set show_top_night = false where id = %L',
                                      pg_temp.id_of('a'))),
          '1', 'a hides their #1');
do $$ begin perform pg_temp.ranks('hidden', 'f', pg_temp.all_nights()); end $$;
select is(pg_temp.rows_in('hidden'), 0, 'then a follower gets no ranks at all');
select is(pg_temp.as_user('a', format('update public.users set show_top_night = true where id = %L',
                                      pg_temp.id_of('a'))),
          '1', 'a shows it again');

-- 5. A better night the viewer can't read means no rank below it ----------------------------------
update public.nights set visibility = 'private' where id = pg_temp.night_of('a2');
do $$ begin perform pg_temp.ranks('private', 'f', pg_temp.all_nights()); end $$;
select is(pg_temp.rows_in('private'), 1, 'a2 private: a follower gets one rank');
select is(pg_temp.rank_of('private', 'a1'), 1, 'the #1, and never a "#3" with a #2 out of sight');
do $$ begin perform pg_temp.ranks('private-own', 'a', pg_temp.all_nights()); end $$;
select is(pg_temp.rows_in('private-own'), 3, 'the owner still gets all three');
update public.nights set visibility = 'public' where id = pg_temp.night_of('a2');

-- 6. Gaps in rank_index don't skip a number ------------------------------------------------------
update public.nights set rank_index = null where id in (pg_temp.night_of('a4'), pg_temp.night_of('a5'));
update public.nights set rank_index = 5 where id = pg_temp.night_of('a2');
update public.nights set rank_index = 9 where id = pg_temp.night_of('a3');
do $$ begin perform pg_temp.ranks('gaps', 'f', pg_temp.all_nights()); end $$;
select is(pg_temp.rank_of('gaps', 'a2'), 2, 'rank_index 5 after 0 is still #2');
select is(pg_temp.rank_of('gaps', 'a3'), 3, 'rank_index 9 is #3');

-- 7. Empty and oversized lists ------------------------------------------------------------------
do $$ begin perform pg_temp.ranks('empty', 'f', '{}'::uuid[]); end $$;
select is(pg_temp.rows_in('empty'), 0, 'an empty list: nothing');
do $$ begin
  perform pg_temp.ranks('too-many', 'f',
    pg_temp.all_nights() || array(select gen_random_uuid() from generate_series(1, 195)));
end $$;
select is(pg_temp.rows_in('too-many'), 0, 'more than 200 ids: nothing');

select * from finish();
rollback;
