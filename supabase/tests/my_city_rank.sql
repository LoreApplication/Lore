-- supabase/tests/my_city_rank.sql
--
-- pgTAP tests for public.my_city_rank as defined by
-- supabase/migrations/20261215161856_my_city_rank.sql, with the ten tiers from
-- supabase/migrations/20261216053000_my_city_rank_tiers.sql (1, 2, 5, 10, 15, 20, 25, 30, 40,
-- 50): the caller's "Top x% in NYC" bucket by public NYC nights, every tier and its edge, the min-users floor, nothing below the top half, and the private-night,
-- private-account, block and outside-NYC rules.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/my_city_rank.sql
-- It is one transaction: it inserts throwaway users, nights, stops and blocks, and the final
-- ROLLBACK undoes all of it.
--
-- People (fixed uuids). a is the caller. f01..f29 are fillers: f<i> has i public NYC nights, so
-- with a, 30 people are counted. n has nights outside NYC only (Los Angeles). g01..g70 get one
-- public NYC night each only in step 6, so 100 are counted there (for the 1% and 2% tiers).
-- The caller's night count changes between steps (as postgres, inside the transaction).
-- Isolated from whatever the database already holds (a live copy, the perf seed): every account
-- that isn't one of these is made private for the transaction, so only these people are counted.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
-- pg_temp helpers are called from DO blocks, so nothing but TAP lines is printed.

select plan(32);

-- The floor starts high, so nothing is ranked yet. (The isolation update runs after the test
-- people exist; see below.)
update public.algo_params set value = 50 where key = 'city_rank_min_users';

create temp table people (tag text, id uuid) on commit drop;
insert into people values
  ('a', '00000000-0000-4000-a000-00000000c0a1'),
  ('n', '00000000-0000-4000-a000-00000000c0b1');
insert into people
select 'f' || lpad(i::text, 2, '0'), ('00000000-0000-4000-a000-00000000c1' || lpad(i::text, 2, '0'))::uuid
from generate_series(1, 29) as i;
insert into people
select 'g' || lpad(i::text, 2, '0'), ('00000000-0000-4000-a000-00000000c2' || lpad(i::text, 2, '0'))::uuid
from generate_series(1, 70) as i;

insert into auth.users (id, email)
select p.id, 'cr-' || p.tag || '@test.local' from people p;

-- users_require_invite refuses a public.users row without an invites row for it.
insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(p.id::text, 12))::uuid, null, p.id, 'CITY-RANK-TEST'
from people p
where not exists (select 1 from public.invites i where i.invitee_id = p.id);

insert into public.users (id, username, display_name)
select p.id, 'test_cr_' || p.tag, 'City rank ' || p.tag from people p
on conflict (id) do nothing;

-- Isolation: nobody else's nights are counted (private accounts are left out).
update public.users set is_private = true
where id not in (select id from people) and not coalesce(is_private, false);

-- f<i>: i public nights, each with one stop in the West Village.
create temp table filler_nights (night_id uuid, user_id uuid) on commit drop;
insert into filler_nights
select md5('cr-' || p.tag || '-' || j)::uuid, p.id
from people p
cross join lateral generate_series(1, substr(p.tag, 2)::int) as j
where p.tag like 'f%';

insert into public.nights (id, user_id, title, person, date, visibility)
select fn.night_id, fn.user_id, 'Night out', '', '2026-12-05', 'public' from filler_nights fn;
insert into public.stops (id, night_id, name, category, latitude, longitude)
select md5('cr-stop-' || fn.night_id::text)::uuid, fn.night_id, 'Dante', 'Dinner', 40.7303, -74.0021
from filler_nights fn;

-- a's nights: 30 public NYC nights to start, plus one private NYC night and one LA night that
-- never count.
create temp table a_nights (night_id uuid, k int) on commit drop;
insert into a_nights
select md5('cr-a-' || k)::uuid, k from generate_series(1, 30) as k;
insert into public.nights (id, user_id, title, person, date, visibility)
select an.night_id, (select id from people where tag = 'a'), 'Night ' || an.k, '', '2026-12-05', 'public'
from a_nights an;
insert into public.stops (id, night_id, name, category, latitude, longitude)
select md5('cr-stop-' || an.night_id::text)::uuid, an.night_id, 'Lucien', 'Dinner', 40.7240, -73.9890
from a_nights an;

insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-00000000c0f1', '00000000-0000-4000-a000-00000000c0a1', 'Private one', '', '2026-12-06', 'private'),
  ('00000000-0000-4000-b000-00000000c0f2', '00000000-0000-4000-a000-00000000c0a1', 'LA trip', '', '2026-12-07', 'public'),
  ('00000000-0000-4000-b000-00000000c0f3', '00000000-0000-4000-a000-00000000c0b1', 'Silver Lake', '', '2026-12-07', 'public');
insert into public.stops (id, night_id, name, category, latitude, longitude) values
  ('00000000-0000-4000-c000-00000000c0f1', '00000000-0000-4000-b000-00000000c0f1', 'Insa', 'Dinner', 40.6810, -73.9940),
  ('00000000-0000-4000-c000-00000000c0f2', '00000000-0000-4000-b000-00000000c0f2', 'Bestia', 'Dinner', 34.0336, -118.2290),
  ('00000000-0000-4000-c000-00000000c0f3', '00000000-0000-4000-b000-00000000c0f3', 'Bar Lubitsch', 'Drinks', 34.0900, -118.3600);

create temp table got (step text, bucket integer) on commit drop;
grant all on got to authenticated;

-- Runs my_city_rank as `who` (null: a signed-in session with no user) and records the rows.
create or replace function pg_temp.rank_as(p_step text, p_who uuid) returns void
language plpgsql as $$
declare
  v_me text := current_user;
begin
  perform set_config('request.jwt.claims',
    case when p_who is null then '{"role":"authenticated"}'
         else json_build_object('sub', p_who, 'role', 'authenticated')::text end, true);
  set local role authenticated;
  insert into got select p_step, r.bucket from public.my_city_rank() r;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
end $$;

-- Keeps a's first p_count public NYC nights public and makes the rest private.
create or replace function pg_temp.set_a_nights(p_count int) returns void
language sql as $$
  update public.nights n set visibility = case when an.k <= p_count then 'public' else 'private' end
  from a_nights an where n.id = an.night_id;
$$;

-- 1. The floor: 30 people counted, floor 50 -> nothing.
do $$ begin perform pg_temp.rank_as('floor50', '00000000-0000-4000-a000-00000000c0a1'); end $$;
update public.algo_params set value = 20 where key = 'city_rank_min_users';

-- 2. Buckets, floor 20. a's count changes; fillers have 1..29. Ties rank at the worse place:
-- top% = people with at least as many nights as a (a included) / 30.
do $$ begin perform pg_temp.rank_as('a30', '00000000-0000-4000-a000-00000000c0a1'); end $$;   -- 1/30 = 3.3% -> 5
do $$ begin perform pg_temp.set_a_nights(29); end $$;
do $$ begin perform pg_temp.rank_as('a29', '00000000-0000-4000-a000-00000000c0a1'); end $$;   -- tied with f29: 2/30 = 6.7% -> 10
do $$ begin perform pg_temp.set_a_nights(28); end $$;
do $$ begin perform pg_temp.rank_as('a28', '00000000-0000-4000-a000-00000000c0a1'); end $$;   -- 3/30 = 10% -> 10
do $$ begin perform pg_temp.set_a_nights(27); end $$;
do $$ begin perform pg_temp.rank_as('a27', '00000000-0000-4000-a000-00000000c0a1'); end $$;   -- 4/30 = 13.3% -> 15
do $$ begin perform pg_temp.set_a_nights(26); end $$;
do $$ begin perform pg_temp.rank_as('a26', '00000000-0000-4000-a000-00000000c0a1'); end $$;   -- 5/30 = 16.7% -> 20
do $$ begin perform pg_temp.set_a_nights(25); end $$;
do $$ begin perform pg_temp.rank_as('a25', '00000000-0000-4000-a000-00000000c0a1'); end $$;   -- 6/30 = 20% -> 20
do $$ begin perform pg_temp.set_a_nights(24); end $$;
do $$ begin perform pg_temp.rank_as('a24', '00000000-0000-4000-a000-00000000c0a1'); end $$;   -- 7/30 = 23.3% -> 25
do $$ begin perform pg_temp.set_a_nights(23); end $$;
do $$ begin perform pg_temp.rank_as('a23', '00000000-0000-4000-a000-00000000c0a1'); end $$;   -- 8/30 = 26.7% -> 30
do $$ begin perform pg_temp.set_a_nights(22); end $$;
do $$ begin perform pg_temp.rank_as('a22', '00000000-0000-4000-a000-00000000c0a1'); end $$;   -- 9/30 = 30% -> 30
do $$ begin perform pg_temp.set_a_nights(21); end $$;
do $$ begin perform pg_temp.rank_as('a21', '00000000-0000-4000-a000-00000000c0a1'); end $$;   -- 10/30 = 33.3% -> 40
do $$ begin perform pg_temp.set_a_nights(19); end $$;
do $$ begin perform pg_temp.rank_as('a19', '00000000-0000-4000-a000-00000000c0a1'); end $$;   -- 12/30 = 40% -> 40
do $$ begin perform pg_temp.set_a_nights(18); end $$;
do $$ begin perform pg_temp.rank_as('a18', '00000000-0000-4000-a000-00000000c0a1'); end $$;   -- 13/30 = 43.3% -> 50
do $$ begin perform pg_temp.set_a_nights(16); end $$;
do $$ begin perform pg_temp.rank_as('a16', '00000000-0000-4000-a000-00000000c0a1'); end $$;   -- 15/30 = 50% -> 50
do $$ begin perform pg_temp.set_a_nights(15); end $$;
do $$ begin perform pg_temp.rank_as('a15', '00000000-0000-4000-a000-00000000c0a1'); end $$;   -- 16/30 = 53% -> nothing

-- 3. Private accounts and blocks are not counted. a at 28 (f28 tied, f29 above).
do $$ begin perform pg_temp.set_a_nights(28); end $$;
update public.users set is_private = true
where id in ('00000000-0000-4000-a000-00000000c128', '00000000-0000-4000-a000-00000000c129');
do $$ begin perform pg_temp.rank_as('private', '00000000-0000-4000-a000-00000000c0a1'); end $$; -- 28 counted, only a at 28+ -> 1/28 -> 5
update public.users set is_private = false
where id in ('00000000-0000-4000-a000-00000000c128', '00000000-0000-4000-a000-00000000c129');
insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-00000000c0a1', '00000000-0000-4000-a000-00000000c128'),
  ('00000000-0000-4000-a000-00000000c129', '00000000-0000-4000-a000-00000000c0a1');
do $$ begin perform pg_temp.rank_as('blocks', '00000000-0000-4000-a000-00000000c0a1'); end $$;  -- both ways -> 5
delete from public.blocks where blocker_id in ('00000000-0000-4000-a000-00000000c0a1',
                                               '00000000-0000-4000-a000-00000000c129');

-- 4. A private-account caller still gets their own rank.
update public.users set is_private = true where id = '00000000-0000-4000-a000-00000000c0a1';
do $$ begin perform pg_temp.rank_as('a-private', '00000000-0000-4000-a000-00000000c0a1'); end $$; -- 3/30 -> 10
update public.users set is_private = false where id = '00000000-0000-4000-a000-00000000c0a1';

-- 5. No NYC night (n), nobody signed in.
do $$ begin perform pg_temp.rank_as('n', '00000000-0000-4000-a000-00000000c0b1'); end $$;
do $$ begin perform pg_temp.rank_as('nobody', null); end $$;

-- 6. A crowd of 100: g01..g70 get one public NYC night each, so 100 are counted and the 1% and
-- 2% tiers can be reached. With a at c >= 2 nights, people at or above = 31 - c.
create temp table g_nights (night_id uuid, user_id uuid) on commit drop;
insert into g_nights
select md5('cr-' || p.tag || '-1')::uuid, p.id from people p where p.tag like 'g%';
insert into public.nights (id, user_id, title, person, date, visibility)
select gn.night_id, gn.user_id, 'Night out', '', '2026-12-05', 'public' from g_nights gn;
insert into public.stops (id, night_id, name, category, latitude, longitude)
select md5('cr-stop-' || gn.night_id::text)::uuid, gn.night_id, 'Dante', 'Dinner', 40.7303, -74.0021
from g_nights gn;
do $$ begin perform pg_temp.set_a_nights(30); end $$;
do $$ begin perform pg_temp.rank_as('c100-a30', '00000000-0000-4000-a000-00000000c0a1'); end $$; -- 1/100 = 1% -> 1
do $$ begin perform pg_temp.set_a_nights(29); end $$;
do $$ begin perform pg_temp.rank_as('c100-a29', '00000000-0000-4000-a000-00000000c0a1'); end $$; -- 2/100 = 2% -> 2
do $$ begin perform pg_temp.set_a_nights(28); end $$;
do $$ begin perform pg_temp.rank_as('c100-a28', '00000000-0000-4000-a000-00000000c0a1'); end $$; -- 3/100 = 3% -> 5
do $$ begin perform pg_temp.set_a_nights(16); end $$;
do $$ begin perform pg_temp.rank_as('c100-a16', '00000000-0000-4000-a000-00000000c0a1'); end $$; -- 15/100 = 15% -> 15
do $$ begin perform pg_temp.set_a_nights(6); end $$;
do $$ begin perform pg_temp.rank_as('c100-a6', '00000000-0000-4000-a000-00000000c0a1'); end $$;  -- 25/100 = 25% -> 25

-- anon is refused outright. Run in a block so the error is caught, not fatal.
create temp table anon_check (refused boolean) on commit drop;
do $$
declare
  v_me text := current_user;
  v_ok boolean := false;
begin
  begin
    perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
    set local role anon;
    perform * from public.my_city_rank();
  exception when insufficient_privilege then
    v_ok := true;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  insert into anon_check values (v_ok);
end $$;


-- 0. Shape, settings and grants ------------------------------------------------------
select ok((select p.prosecdef from pg_proc p where p.oid = 'public.my_city_rank()'::regprocedure),
          '0: my_city_rank is SECURITY DEFINER');
select ok((select p.proconfig @> array['search_path=""'] from pg_proc p
           where p.oid = 'public.my_city_rank()'::regprocedure),
          '0: search_path is pinned to empty');
select ok(has_function_privilege('authenticated', 'public.my_city_rank()', 'execute'),
          '0: authenticated can execute');
select ok(not has_function_privilege('anon', 'public.my_city_rank()', 'execute'),
          '0: anon cannot execute');
select ok((select refused from anon_check), '0: anon calling it is refused');
select is((select value from public.algo_params where key = 'city_rank_min_users'), 20::numeric,
          '0: the floor row exists (set to 20 here)');

-- 1. Floor ---------------------------------------------------------------------------
select is((select count(*)::int from got where step = 'floor50'), 0, '1: under the floor: no row');

-- 2. Buckets -------------------------------------------------------------------------
select is((select bucket from got where step = 'a30'), 5, '2: nobody at or above, 30 counted: Top 5%');
select is((select bucket from got where step = 'a29'), 10, '2: tied with one person: the worse place, Top 10% (not 5%)');
select is((select bucket from got where step = 'a28'), 10, '2: 3 of 30 at or above: Top 10%');
select is((select bucket from got where step = 'a27'), 15, '2: 4 of 30 (13.3%): Top 15%');
select is((select bucket from got where step = 'a26'), 20, '2: 5 of 30 (16.7%): Top 20%');
select is((select bucket from got where step = 'a25'), 20, '2: exactly 20%: Top 20%');
select is((select bucket from got where step = 'a24'), 25, '2: 7 of 30: Top 25%');
select is((select bucket from got where step = 'a23'), 30, '2: 8 of 30 (26.7%): Top 30%');
select is((select bucket from got where step = 'a22'), 30, '2: exactly 30%: Top 30%');
select is((select bucket from got where step = 'a21'), 40, '2: 10 of 30 (33.3%): Top 40%');
select is((select bucket from got where step = 'a19'), 40, '2: exactly 40%: Top 40%');
select is((select bucket from got where step = 'a18'), 50, '2: 13 of 30 (43.3%): Top 50%');
select is((select bucket from got where step = 'a16'), 50, '2: exactly 50%: Top 50%');
select is((select count(*)::int from got where step = 'a15'), 0, '2: below the top half: no row, never "bottom"');
select ok((select bool_and(bucket in (1, 2, 5, 10, 15, 20, 25, 30, 40, 50)) from got),
          '2: only the ten bucket values ever come back');

-- 3. Private accounts and blocks -------------------------------------------------------
select is((select bucket from got where step = 'private'), 5, '3: private accounts are not counted');
select is((select bucket from got where step = 'blocks'), 5, '3: blocked either way: not counted');

-- 4. A private caller --------------------------------------------------------------------
select is((select bucket from got where step = 'a-private'), 10, '4: a private account still sees its own rank');

-- 5. No NYC night, nobody signed in -------------------------------------------------------
select is((select count(*)::int from got where step = 'n'), 0, '5: nights outside NYC only: no row');
select is((select count(*)::int from got where step = 'nobody'), 0, '5: no signed-in user: no row');

-- 6. A crowd of 100 ------------------------------------------------------------------------
select is((select bucket from got where step = 'c100-a30'), 1, '6: 1 of 100: Top 1%');
select is((select bucket from got where step = 'c100-a29'), 2, '6: 2 of 100: Top 2%');
select is((select bucket from got where step = 'c100-a28'), 5, '6: 3 of 100: Top 5% (just past 2%)');
select is((select bucket from got where step = 'c100-a16'), 15, '6: exactly 15%: Top 15%');
select is((select bucket from got where step = 'c100-a6'), 25, '6: exactly 25%: Top 25%');

select * from finish();

rollback;
