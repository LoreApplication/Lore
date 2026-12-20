-- supabase/tests/web_tiers.sql
--
-- pgTAP tests for supabase/migrations/20261220120000_web_tiers.sql: the three tier lines are in
-- algo_params with the values the app builds in (WebTierThresholds.standard), and
-- users.web_tier_seen starts empty, only your own row can change it, it stays between 1 and 4,
-- and it never goes down.
--
-- NOT APPLIED. Ben or Noah applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/web_tiers.sql
-- One transaction; the final ROLLBACK undoes everything.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';
set local client_min_messages = warning;

select plan(14);

-- 1. The tier lines --------------------------------------------------------------------------
select is((select value from public.algo_params where key = 'web_tier_2'), 2::numeric, 'web_tier_2 is 2');
select is((select value from public.algo_params where key = 'web_tier_3'), 5::numeric, 'web_tier_3 is 5');
select is((select value from public.algo_params where key = 'web_tier_4'), 15::numeric, 'web_tier_4 is 15');

-- Fixture ---------------------------------------------------------------------------------
create temp table person (who text primary key, id uuid) on commit drop;
insert into person values
  ('a', '00000000-0000-4000-a000-0000000071a1'),
  ('b', '00000000-0000-4000-a000-0000000071b1');

insert into auth.users (id, email)
select p.id, 'tiers-' || p.who || '@test.local' from person p;
-- users_require_invite refuses a public.users row without an invites row for it.
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, p.id, 'TIERS-TEST' from person p
where not exists (select 1 from public.invites i where i.invitee_id = p.id);
insert into public.users (id, username, display_name)
select p.id, 'test_tiers_' || p.who, 'Tiers ' || p.who from person p
on conflict (id) do nothing;

create function pg_temp.id_of(p_who text) returns uuid
language sql as $f$ select p.id from pg_temp.person p where p.who = p_who $f$;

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

create function pg_temp.seen(p_who text) returns smallint
language sql as $f$ select u.web_tier_seen from public.users u where u.id = pg_temp.id_of(p_who) $f$;

-- 2. The mark ----------------------------------------------------------------------------------
select is(pg_temp.seen('a'), null::smallint, 'nothing is kept until the app keeps a tier');

select is(pg_temp.as_user('a', format('update public.users set web_tier_seen = 2 where id = %L', pg_temp.id_of('a'))),
          '1', 'a keeps Your table');
select is(pg_temp.seen('a'), 2::smallint, 'and it is 2');

select is(pg_temp.as_user('a', format('update public.users set web_tier_seen = 1 where id = %L', pg_temp.id_of('a'))),
          '1', 'a lower value is accepted');
select is(pg_temp.seen('a'), 2::smallint, 'but the mark never steps back down');

select is(pg_temp.as_user('a', format('update public.users set web_tier_seen = null where id = %L', pg_temp.id_of('a'))),
          '1', 'null is accepted');
select is(pg_temp.seen('a'), 2::smallint, 'and keeps the mark too');

select is(pg_temp.as_user('a', format('update public.users set web_tier_seen = 4 where id = %L', pg_temp.id_of('a'))),
          '1', 'a reaches Your sky');
select is(pg_temp.as_user('a', format('update public.users set web_tier_seen = 5 where id = %L', pg_temp.id_of('a'))),
          'error 23514', 'nothing past 4');

select is(pg_temp.as_user('a', format('update public.users set web_tier_seen = 3 where id = %L', pg_temp.id_of('b'))),
          '0', 'a cannot change b''s');
select is(pg_temp.seen('b'), null::smallint, 'and b''s is untouched');

select * from finish();
rollback;
