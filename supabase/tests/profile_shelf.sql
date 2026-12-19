-- supabase/tests/profile_shelf.sql
--
-- pgTAP tests for supabase/migrations/20261217160000_profile_shelf.sql: users.show_top_night
-- (on by default, only your own row can change it) and public.profile_shelf(p_user): the owner's
-- real #1 by rank_index, hidden means no night, and a #1 the caller can't read (private night,
-- private account, not following, block either way) is no card rather than another night. Only
-- the owner gets the show_top_night flag: a visitor can't tell that a #1 is hidden.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/profile_shelf.sql
-- One transaction: everything it makes goes at ROLLBACK.
--
-- People
--   a   the profile's owner: ranked nights a1 (#1) to a3, and an unranked a4 dated latest
--   f   follows a
--   s   doesn't follow a (a is a public account until section 5 makes it private)
--   x   a blocked x
--   y   y blocked a
--   b   someone else

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';
set local client_min_messages = warning;

select plan(35);

-- Fixture ---------------------------------------------------------------------------------
create temp table person (who text primary key, id uuid) on commit drop;
insert into person values
  ('a', '00000000-0000-4000-a000-0000000051a1'),
  ('f', '00000000-0000-4000-a000-0000000051f1'),
  ('s', '00000000-0000-4000-a000-0000000051e1'),
  ('x', '00000000-0000-4000-a000-0000000051d1'),
  ('y', '00000000-0000-4000-a000-0000000051c1'),
  ('b', '00000000-0000-4000-a000-0000000051b1');

insert into auth.users (id, email)
select p.id, 'shelf-' || p.who || '@test.local' from person p;
-- users_require_invite refuses a public.users row without an invites row for it.
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, p.id, 'SHELF-TEST' from person p
where not exists (select 1 from public.invites i where i.invitee_id = p.id);
insert into public.users (id, username, display_name)
select p.id, 'test_shelf_' || p.who, 'Shelf ' || p.who from person p
on conflict (id) do nothing;
update public.users set is_private = false where id in (select id from person);

create temp table night (tag text primary key, id uuid) on commit drop;
insert into night
select 'a' || k, ('00000000-0000-4000-b000-0000000051' || lpad(k::text, 2, '0'))::uuid
from generate_series(1, 4) as k;

insert into public.nights (id, user_id, title, person, date, visibility, rank_index)
select n.id, (select id from person where who = 'a'),
       case n.tag when 'a1' then 'Dante, then Employees Only' else 'Night ' || n.tag end, '',
       '2026-0' || substr(n.tag, 2) || '-15', 'public',
       case when n.tag = 'a4' then null else substr(n.tag, 2)::int - 1 end
from night n;

-- a1: two stops, the first with no area.
insert into public.stops (id, night_id, name, category, area, sort_order) values
  (gen_random_uuid(), (select id from night where tag = 'a1'), 'Dante', 'Drinks', '', 0),
  (gen_random_uuid(), (select id from night where tag = 'a1'), 'Employees Only', 'Drinks', 'West Village', 1);

insert into public.follows (follower_id, following_id)
values ((select id from person where who = 'f'), (select id from person where who = 'a'));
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

-- profile_shelf(a) as p_who (null: signed in with no user), one set of rows per step.
create temp table got (step text, r jsonb) on commit drop;
grant all on got to authenticated;

create function pg_temp.shelf(p_step text, p_who text, p_owner text default 'a') returns void
language plpgsql
as $f$
declare
  v_me    text := current_user;
  -- Read before the role switch: authenticated can't read pg_temp.person.
  v_owner uuid := pg_temp.id_of(p_owner);
  v_who   uuid := pg_temp.id_of(p_who);
begin
  perform set_config('request.jwt.claims',
    case when v_who is null then '{"role":"authenticated"}'
         else jsonb_build_object('sub', v_who, 'role', 'authenticated')::text end, true);
  set local role authenticated;
  insert into got select p_step, to_jsonb(s) from public.profile_shelf(v_owner) s;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
end $f$;

create function pg_temp.rows_in(p_step text) returns integer
language sql as $f$ select count(*)::integer from pg_temp.got g where g.step = p_step $f$;

create function pg_temp.field(p_step text, p_key text) returns text
language sql as $f$ select g.r ->> p_key from pg_temp.got g where g.step = p_step limit 1 $f$;

-- 1. Default: f follows a and sees a's real #1 (a4 is newer but unranked) ------------------------------------------------
select is((select u.show_top_night from public.users u where u.id = pg_temp.id_of('a')),
          true, 'the #1 shows by default');

do $$ begin perform pg_temp.shelf('default', 'f'); end $$;
select is(pg_temp.rows_in('default'), 1, 'a follower gets one row');
select is(pg_temp.field('default', 'top_night_id'), pg_temp.night_of('a1')::text, 'the top night is the real #1');
select is(pg_temp.field('default', 'top_night_title'), 'Dante, then Employees Only', 'with its title');
select is(pg_temp.field('default', 'top_night_date'), '2026-01-15', 'and its date');
select is(pg_temp.field('default', 'top_night_stops'), '2', 'and its stop count');
select is(pg_temp.field('default', 'top_night_area'), 'West Village', 'and the first area that is filled in');
select is(pg_temp.field('default', 'show_top_night'), null, 'but not the owner''s show_top_night setting');

do $$ begin perform pg_temp.shelf('default-own', 'a'); end $$;
select is(pg_temp.field('default-own', 'show_top_night'), 'true', 'the owner gets their own setting');

-- 2. Who gets nothing --------------------------------------------------------------------------
do $$ begin perform pg_temp.shelf('stranger', 's'); end $$;
select is(pg_temp.rows_in('stranger'), 1, 'someone who does not follow a gets a row');
select is(pg_temp.field('stranger', 'top_night_id'), null, 'but no night they cannot read');
select is(pg_temp.field('stranger', 'show_top_night'), null, 'and not the setting');

do $$ begin perform pg_temp.shelf('blocked', 'x'); end $$;
select is(pg_temp.rows_in('blocked'), 0, 'a blocked x: no row at all');

do $$ begin perform pg_temp.shelf('blocked-by-visitor', 'y'); end $$;
select is(pg_temp.rows_in('blocked-by-visitor'), 0, 'y blocked a: no row either');

do $$ begin perform pg_temp.shelf('signed-out', null); end $$;
select is(pg_temp.rows_in('signed-out'), 0, 'no signed-in user: no row');

select is(has_function_privilege('anon', 'public.profile_shelf(uuid)', 'execute'), false, 'anon cannot call it');
select is(has_function_privilege('authenticated', 'public.profile_shelf(uuid)', 'execute'), true, 'authenticated can');
select is((select count(*)::integer from pg_proc p, aclexplode(p.proacl) g
           where p.oid = 'public.profile_shelf(uuid)'::regprocedure and g.grantee = 0),
          0, 'and PUBLIC has no grant');

-- 3. Hide and show again ---------------------------------------------------------------------
select is(pg_temp.as_user('a', format('update public.users set show_top_night = false where id = %L',
                                      pg_temp.id_of('a'))),
          '1', 'a hides their #1');
do $$ begin perform pg_temp.shelf('off', 'f'); end $$;
select is(pg_temp.rows_in('off'), 1, 'a follower still gets a row');
select is(pg_temp.field('off', 'show_top_night'), null, 'which does not say the #1 is hidden');
select is(pg_temp.field('off', 'top_night_id'), null, 'and has no night');

do $$ begin perform pg_temp.shelf('off-own', 'a'); end $$;
select is(pg_temp.field('off-own', 'show_top_night'), 'false', 'the owner still sees that it is hidden');

select is(pg_temp.as_user('a', format('update public.users set show_top_night = false where id = %L',
                                      pg_temp.id_of('b'))),
          '0', 'a cannot hide b''s');

select is(pg_temp.as_user('a', format('update public.users set show_top_night = true where id = %L',
                                      pg_temp.id_of('a'))),
          '1', 'a shows it again');
do $$ begin perform pg_temp.shelf('on-again', 'f'); end $$;
select is(pg_temp.field('on-again', 'top_night_id'), pg_temp.night_of('a1')::text, 'and it is back');

-- 4. A private #1 is no card, never the next night ---------------------------------------------
update public.nights set visibility = 'private' where id = pg_temp.night_of('a1');
do $$ begin perform pg_temp.shelf('private', 'f'); end $$;
select is(pg_temp.field('private', 'top_night_id'), null, 'a private #1: no card for a follower, not the #2');
select is((select g.r from got g where g.step = 'private'), (select g.r from got g where g.step = 'off'),
          'and the whole row is the same as when the #1 is hidden');

do $$ begin perform pg_temp.shelf('own', 'a'); end $$;
select is(pg_temp.field('own', 'top_night_id'), pg_temp.night_of('a1')::text, 'the owner still gets their #1');

-- 5. A private account: followers only, and the setting stays the owner's ------------------------
update public.nights set visibility = 'public' where id = pg_temp.night_of('a1');
update public.users set is_private = true where id = pg_temp.id_of('a');

do $$ begin perform pg_temp.shelf('acct-follower', 'f'); end $$;
select is(pg_temp.field('acct-follower', 'top_night_id'), pg_temp.night_of('a1')::text,
          'a private account: a follower gets the #1');
select is(pg_temp.field('acct-follower', 'show_top_night'), null, 'but not the setting');

do $$ begin perform pg_temp.shelf('acct-stranger', 's'); end $$;
select is(pg_temp.field('acct-stranger', 'top_night_id'), null, 'a non-follower gets no night');
select is(pg_temp.field('acct-stranger', 'show_top_night'), null, 'and not the setting');

update public.users set show_top_night = false where id = pg_temp.id_of('a');
do $$ begin perform pg_temp.shelf('acct-stranger-off', 's'); end $$;
select is(pg_temp.rows_in('acct-stranger-off'), pg_temp.rows_in('acct-stranger'),
          'hiding the #1 does not change how many rows a non-follower gets');
select is((select g.r from got g where g.step = 'acct-stranger-off'),
          (select g.r from got g where g.step = 'acct-stranger'),
          'or anything in them');

select * from finish();
rollback;
