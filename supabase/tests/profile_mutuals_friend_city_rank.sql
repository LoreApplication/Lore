-- supabase/tests/profile_mutuals_friend_city_rank.sql
--
-- pgTAP tests for supabase/migrations/20261217230000_profile_mutuals_friend_city_rank.sql:
-- public.profile_mutuals (the "You and Ben both go out with Jake" line) and
-- public.friend_city_rank (a friend's "Top x% in NYC"). Ported from 9427411d's
-- supabase/tests/profile_reads.sql, plus the privacy-audit cases (left nights and their copies,
-- pending invites, service_role, the readable-nights floor for the rank).
--
-- NOT APPLIED. Ben applies the migration after review; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/profile_mutuals_friend_city_rank.sql
-- It is one transaction: everything it inserts is undone by the final ROLLBACK.
--
-- People: pg_temp.u(n) = 00000000-0000-4000-a000-000000d1XXXX.
--   Mutuals (v = 401 looks at o = 402; v follows o; each night below tags one person unless said)
--     403 jake   public   v 2 nights, o 1                    -> in (sum 3)
--     404 dana   public   v 1, o 3 (+ dana's own night with o, which v can't open) -> in, first (sum 4)
--     405 eli    public   v 1, o 1                           -> in (sum 2)
--     406 priv   private, v doesn't follow; v 1, o 1         -> left out entirely, not in total
--     407 folp   private, v follows;         v 1, o 1        -> in (sum 2)
--     408 onlyv  public   v 2, o 0                           -> out
--     409 onlyo  public   o 2, v 0                           -> out
--     410 blkV   public   on o's night "ovb" with v; v blocks blkV afterwards -> out
--     411 blkO   public   on v's night "vob" with o; blkO blocks o afterwards -> out
--     412 privn  public   v 1; o's only night with privn is private ("Only me") -> out
--     413 zed    private, followed by zf only. Owns a night tagging o and kim.
--     414 kim    public   v 1; o and kim only share zed's night, which v can't open -> out for v
--     416 zf     follows o and zed; zf 1 night with kim     -> kim is in for zf
--     417 cp     public   v 1; o's night tagging cp + cp's "Rank it too" copy tagging o -> in, with_them 1
--     418 lft    public   v 1; o's night tagging lft, which lft left -> out
--     419 gone   public   v 1, o 1, then the account is deleted -> out
--     420 po     private, nobody follows (as a profile owner: null)
--     421 lft2   public, v follows. v 1; o's night tagging lft2 + lft2's "Rank it too" copy of it
--                tagging o; lft2 leaves o's night. The copy (unlinked by leave_night, still
--                naming o) must not count either -> in before the leave, out after
--     422 pend   public   v 1; o's night has an unclaimed invite named "Reads 422" -> out
--   Expected v/o: dana (1+3), jake (2+1), then eli, folp, cp (1+1, by id). total 5.
--
--   Friend rank (all NYC nights in the West Village)
--     501 me     follows fr, f03 (513) and f19 (529). 1 NYC night.
--     502 fr     15 public NYC nights, plus a private NYC night and a public LA night that never
--                count. f01..f19 (511..529) have i NYC nights each. Counted: 21; fr's top% =
--                6/21 = 28.6% -> 30.
--     503 other  doesn't follow fr: can open none of fr's nights, so no row (readable floor).
--     504 fol2   follows fr.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(64);

-- Helpers ----------------------------------------------------------------------------------
create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000d1' || lpad(n::text, 4, '0'))::uuid;
$$;

create temp table pr_nights (name text primary key, id uuid not null) on commit drop;

-- A posted (or private) night owned by p_owner, p_days ago, tagging p_tagged (whole night).
create function pg_temp.night(p_name text, p_owner integer, p_days integer, p_tagged integer[],
                              p_vis text default 'public', p_copy_of text default null)
returns uuid language plpgsql as $$
declare
  v_id uuid := gen_random_uuid();
  t integer;
begin
  insert into public.nights (id, user_id, title, person, date, visibility, tagged_from_night_id, created_at)
  values (v_id, pg_temp.u(p_owner), 'WV Holiday Bar Crawl ' || p_name, '',
          to_char(current_date - p_days, 'YYYY-MM-DD'), p_vis,
          (select c.id from pr_nights c where c.name = p_copy_of),
          now() - make_interval(days => p_days));
  foreach t in array coalesce(p_tagged, '{}'::integer[]) loop
    insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id)
    values (v_id, pg_temp.u(t), pg_temp.u(p_owner), null);
  end loop;
  insert into pr_nights values (p_name, v_id);
  return v_id;
end $$;

create function pg_temp.nid(p_name text) returns uuid language sql stable as $$
  select c.id from pr_nights c where c.name = p_name;
$$;

-- p_count NYC nights for p_owner (one West Village stop each), all p_vis.
create function pg_temp.nyc(p_owner integer, p_count integer, p_vis text default 'public') returns void
language plpgsql as $$
declare
  i integer;
  v_id uuid;
begin
  for i in 1 .. p_count loop
    v_id := gen_random_uuid();
    insert into public.nights (id, user_id, title, person, date, visibility)
    values (v_id, pg_temp.u(p_owner), 'Night out', '', '2026-12-05', p_vis);
    insert into public.stops (id, night_id, name, category, latitude, longitude)
    values (gen_random_uuid(), v_id, 'Dante', 'Dinner', 40.7303, -74.0021);
  end loop;
end $$;

-- Run p_sql as p_uid (p_role), back to postgres after. Returns the text result.
create function pg_temp.act(p_uid uuid, p_sql text, p_role text default 'authenticated')
returns text language plpgsql as $$
declare
  v_me  text := current_user;
  v_out text;
begin
  perform set_config('request.jwt.claims',
                     json_strip_nulls(json_build_object('sub', p_uid, 'role', p_role))::text, true);
  begin
    execute format('set local role %I', p_role);
    execute p_sql into v_out;
  exception when others then
    v_out := 'ERROR ' || sqlstate;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  return v_out;
end $$;

create temp table got (call text primary key, j jsonb, raw text) on commit drop;
create temp table rank_got (call text primary key, out text) on commit drop;

create function pg_temp.mutuals_as(p_call text, p_caller integer, p_user integer,
                                   p_limit text default 'default') returns void
language plpgsql as $$
declare v text;
begin
  v := pg_temp.act(case when p_caller is null then null else pg_temp.u(p_caller) end,
                   case when p_limit = 'default'
                        then format('select public.profile_mutuals(%L)::text',
                                    case when p_user is null then null else pg_temp.u(p_user) end)
                        else format('select public.profile_mutuals(%L, %s)::text',
                                    case when p_user is null then null else pg_temp.u(p_user) end, p_limit) end);
  insert into got values (p_call, case when v is null or v like 'ERROR%' then null else v::jsonb end, v);
end $$;

-- friend_city_rank as p_caller: the bucket as text, 'none' for no row (or an error code).
create function pg_temp.rank_as(p_call text, p_caller integer, p_user integer) returns void
language plpgsql as $$
begin
  insert into rank_got values (p_call, coalesce(pg_temp.act(
    case when p_caller is null then null else pg_temp.u(p_caller) end,
    format('select string_agg(r.bucket::text, '','') from public.friend_city_rank(%L) r',
           case when p_user is null then null else pg_temp.u(p_user) end)), 'none'));
end $$;

-- my_city_rank as p_caller, for comparison.
create function pg_temp.my_rank_as(p_call text, p_caller integer) returns void
language plpgsql as $$
begin
  insert into rank_got values (p_call, coalesce(pg_temp.act(pg_temp.u(p_caller),
    'select string_agg(r.bucket::text, '','') from public.my_city_rank() r'), 'none'));
end $$;

-- People's short numbers, in order.
create function pg_temp.ids(p_call text) returns integer[] language sql stable as $$
  select coalesce(array_agg(n.n order by m.ord), '{}')
  from got g
  cross join jsonb_array_elements(g.j -> 'people') with ordinality as m(value, ord)
  join generate_series(400, 530) n(n) on pg_temp.u(n.n) = (m.value ->> 'user_id')::uuid
  where g.call = p_call;
$$;

create function pg_temp.person(p_call text, p_user integer) returns jsonb language sql stable as $$
  select m.value
  from got g, jsonb_array_elements(g.j -> 'people') m(value)
  where g.call = p_call and (m.value ->> 'user_id')::uuid = pg_temp.u(p_user);
$$;

-- People ----------------------------------------------------------------------------------
insert into auth.users (id, email)
select pg_temp.u(n), 'reads-' || n || '@test.local'
from unnest(array[401,402,403,404,405,406,407,408,409,410,411,412,413,414,416,417,418,419,420,
                  421,422,501,502,503,504]
            || array(select generate_series(511, 529))) n;

-- users_require_invite refuses a public.users row without an invites row for it.
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, u.id, 'READS-TEST'
from auth.users u
where u.email like 'reads-%@test.local';

insert into public.users (id, username, display_name, avatar_url)
select u.id, 'test_reads_' || split_part(split_part(u.email, '@', 1), '-', 2),
       'Reads ' || split_part(split_part(u.email, '@', 1), '-', 2),
       'https://example.invalid/r/' || split_part(split_part(u.email, '@', 1), '-', 2) || '.jpg'
from auth.users u
where u.email like 'reads-%@test.local';

-- Isolation for the rank: nobody else's NYC nights are counted (private accounts are left out).
update public.users set is_private = true
where id not in (select id from auth.users where email like 'reads-%@test.local')
  and not coalesce(is_private, false);

-- Follows while everyone is public, then some go private (as postgres).
insert into public.follows (follower_id, following_id) values
  (pg_temp.u(401), pg_temp.u(402)),
  (pg_temp.u(401), pg_temp.u(407)),
  (pg_temp.u(416), pg_temp.u(402)),
  (pg_temp.u(416), pg_temp.u(413)),
  (pg_temp.u(401), pg_temp.u(421)),
  (pg_temp.u(501), pg_temp.u(502)),
  (pg_temp.u(501), pg_temp.u(513)),
  (pg_temp.u(501), pg_temp.u(529)),
  (pg_temp.u(504), pg_temp.u(502));
update public.users set is_private = true
where id in (pg_temp.u(406), pg_temp.u(407), pg_temp.u(413), pg_temp.u(420));

do $$
begin
-- Mutuals nights -------------------------------------------------------------------------
perform pg_temp.night('v-jake1', 401, 3, '{403}');
perform pg_temp.night('v-jake2', 401, 4, '{403}');
perform pg_temp.night('o-jake',  402, 5, '{403}');
perform pg_temp.night('v-dana',  401, 6, '{404}');
perform pg_temp.night('o-dana1', 402, 7, '{404}');
perform pg_temp.night('o-dana2', 402, 8, '{404}');
perform pg_temp.night('o-dana3', 402, 33, '{404}');
perform pg_temp.night('dana-o',  404, 9, '{402}');          -- dana's own night with o: v can't open it
perform pg_temp.night('v-eli',   401, 10, '{405}');
perform pg_temp.night('o-eli',   402, 11, '{405}');
perform pg_temp.night('v-priv',  401, 12, '{406}');
perform pg_temp.night('o-priv',  402, 13, '{406}');
perform pg_temp.night('v-folp',  401, 14, '{407}');
perform pg_temp.night('o-folp',  402, 15, '{407}');
perform pg_temp.night('v-onlyv1', 401, 16, '{408}');
perform pg_temp.night('v-onlyv2', 401, 17, '{408}');
perform pg_temp.night('o-onlyo1', 402, 18, '{409}');
perform pg_temp.night('o-onlyo2', 402, 19, '{409}');
perform pg_temp.night('ovb',     402, 20, '{401,410}');     -- o's night with v and blkV
perform pg_temp.night('vob',     401, 21, '{402,411}');     -- v's night with o and blkO
perform pg_temp.night('v-privn', 401, 22, '{412}');
perform pg_temp.night('o-privn', 402, 23, '{412}', 'private');
perform pg_temp.night('zed-ok',  413, 24, '{402,414}');     -- zed (private) with o and kim
perform pg_temp.night('v-kim',   401, 25, '{414}');
perform pg_temp.night('zf-kim',  416, 26, '{414}');
perform pg_temp.night('v-cp',    401, 27, '{417}');
perform pg_temp.night('o-cp',    402, 28, '{417}');
perform pg_temp.night('cp-copy', 417, 28, '{402}', 'public', 'o-cp');
perform pg_temp.night('v-lft',   401, 29, '{418}');
perform pg_temp.night('o-lft',   402, 30, '{418}');
perform pg_temp.night('v-gone',  401, 31, '{419}');
perform pg_temp.night('o-gone',  402, 32, '{419}');
perform pg_temp.night('v-lft2',  401, 34, '{421}');
perform pg_temp.night('o-lft2',  402, 35, '{421}');
perform pg_temp.night('lft2-copy', 421, 35, '{402}', 'public', 'o-lft2');
perform pg_temp.night('v-pend',  401, 36, '{422}');
perform pg_temp.night('o-pend',  402, 37, '{}');

-- Friend rank nights ----------------------------------------------------------------------
perform pg_temp.nyc(501, 1);
perform pg_temp.nyc(502, 15);
perform pg_temp.nyc(502, 1, 'private');
perform pg_temp.nyc(n, n - 510) from generate_series(511, 529) n;
end $$;

-- fr's LA night: public, never counted.
insert into public.nights (id, user_id, title, person, date, visibility)
values ('00000000-0000-4000-b000-000000d10001', pg_temp.u(502), 'LA trip', '', '2026-12-07', 'public');
insert into public.stops (id, night_id, name, category, latitude, longitude)
values ('00000000-0000-4000-c000-000000d10001', '00000000-0000-4000-b000-000000d10001', 'Bestia', 'Dinner', 34.0336, -118.2290);

-- An invite on o's night, not claimed, whose name is pend's: a pending tag never counts.
insert into public.pending_night_tags (night_id, inviter_id, display_name)
values (pg_temp.nid('o-pend'), pg_temp.u(402), 'Reads 422');

-- Before anyone leaves: lft2 is a mutual (the control for the left-night test).
do $$ begin perform pg_temp.mutuals_as('v/o:preleave', 401, 402, '10'); end $$;

-- Leaving, blocks and a deleted account (after the tags: a block refuses new tags).
do $$ begin
  perform pg_temp.act(pg_temp.u(418), format('select public.leave_night(%L)::text', pg_temp.nid('o-lft')));
  perform pg_temp.act(pg_temp.u(421), format('select public.leave_night(%L)::text', pg_temp.nid('o-lft2')));
end $$;
create temp table lft2_after (copy_unlinked boolean, copy_tags_o boolean) on commit drop;
insert into lft2_after
select n.tagged_from_night_id is null,
       exists (select 1 from public.night_tags t where t.night_id = n.id and t.tagged_user_id = pg_temp.u(402))
from public.nights n where n.id = pg_temp.nid('lft2-copy');
insert into public.blocks (blocker_id, blocked_id) values
  (pg_temp.u(401), pg_temp.u(410)),
  (pg_temp.u(411), pg_temp.u(402));
delete from auth.users where id = pg_temp.u(419);

-- Mutuals calls -------------------------------------------------------------------------------
do $$ begin
  perform pg_temp.mutuals_as('v/o',       401, 402, '10');
  perform pg_temp.mutuals_as('v/o:def',   401, 402);
  perform pg_temp.mutuals_as('v/o:2',     401, 402, '2');
  perform pg_temp.mutuals_as('v/o:0',     401, 402, '0');
  perform pg_temp.mutuals_as('v/o:null',  401, 402, 'null');
  perform pg_temp.mutuals_as('v/o:100',   401, 402, '100');
  perform pg_temp.mutuals_as('zf/o',      416, 402, '10');
  perform pg_temp.mutuals_as('v/v',       401, 401);
  perform pg_temp.mutuals_as('v/po',      401, 420);
  perform pg_temp.mutuals_as('v/folp',    401, 407);
  perform pg_temp.mutuals_as('v/blkV',    401, 410);
  perform pg_temp.mutuals_as('blkV/v',    410, 401);
  perform pg_temp.mutuals_as('blkO/o',    411, 402);
  perform pg_temp.mutuals_as('v/none',    401, 999);
  perform pg_temp.mutuals_as('v/null',    401, null);
  perform pg_temp.mutuals_as('nobody',    null, 402);
end $$;

-- Friend rank calls (each change is undone before the next) -----------------------------------
do $$ begin
  perform pg_temp.rank_as('me/fr', 501, 502);
  perform pg_temp.rank_as('other/fr', 503, 502);
  perform pg_temp.rank_as('fol2/fr', 504, 502);
  perform pg_temp.rank_as('fr/fr', 502, 502);
  perform pg_temp.my_rank_as('fr:my', 502);
  perform pg_temp.rank_as('me/me', 501, 501);
  perform pg_temp.my_rank_as('me:my', 501);
  perform pg_temp.rank_as('me/f19', 501, 529);
  perform pg_temp.my_rank_as('f19:my', 529);
  perform pg_temp.rank_as('me/f03', 501, 513);         -- 3 nights: under the 5-night floor
  perform pg_temp.rank_as('me/none', 501, 999);
  perform pg_temp.rank_as('me/null', 501, null);
  perform pg_temp.rank_as('nobody/fr', null, 502);
end $$;

-- The minimum-nights floor: fr has exactly 15 counted nights (the private and LA ones don't count).
update public.algo_params set value = 15 where key = 'friend_city_rank_min_nights';
do $$ begin perform pg_temp.rank_as('me/fr:min15', 501, 502); end $$;
update public.algo_params set value = 16 where key = 'friend_city_rank_min_nights';
do $$ begin
  perform pg_temp.rank_as('me/fr:min16', 501, 502);
  perform pg_temp.rank_as('fr/fr:min16', 502, 502);
end $$;
update public.algo_params set value = 5 where key = 'friend_city_rank_min_nights';

-- The opt-out.
update public.users set share_in_trends = false where id = pg_temp.u(502);
do $$ begin
  perform pg_temp.rank_as('me/fr:optout', 501, 502);
  perform pg_temp.rank_as('fr/fr:optout', 502, 502);
end $$;
update public.users set share_in_trends = true where id = pg_temp.u(502);

-- A private account: followers see the tier, others don't.
update public.users set is_private = true where id = pg_temp.u(502);
do $$ begin
  perform pg_temp.rank_as('me/fr:private', 501, 502);
  perform pg_temp.rank_as('other/fr:private', 503, 502);
  perform pg_temp.rank_as('fr/fr:private', 502, 502);
end $$;
update public.users set is_private = false where id = pg_temp.u(502);

-- Blocks, either way.
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(501), pg_temp.u(502));
do $$ begin perform pg_temp.rank_as('me/fr:iblocked', 501, 502); end $$;
delete from public.blocks where blocker_id = pg_temp.u(501) and blocked_id = pg_temp.u(502);
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(502), pg_temp.u(501));
do $$ begin perform pg_temp.rank_as('me/fr:theyblocked', 501, 502); end $$;
delete from public.blocks where blocker_id = pg_temp.u(502) and blocked_id = pg_temp.u(501);

-- The viewer's own blocks don't change someone else's tier (it is their tier, as they see it).
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(504), pg_temp.u(529));
do $$ begin perform pg_temp.rank_as('fol2/fr:viewerblocks', 504, 502); end $$;
delete from public.blocks where blocker_id = pg_temp.u(504);

-- anon and helper calls.
create temp table refused (fn text primary key, out text) on commit drop;
insert into refused values
  ('mutuals', pg_temp.act(null, format('select public.profile_mutuals(%L)::text', pg_temp.u(402)), 'anon')),
  ('rank', pg_temp.act(null, format('select count(*)::text from public.friend_city_rank(%L)', pg_temp.u(502)), 'anon')),
  ('helper_rank', pg_temp.act(pg_temp.u(501), format('select lore_private.city_rank_bucket_for(%L)::text', pg_temp.u(502)))),
  ('helper_nights', pg_temp.act(pg_temp.u(401), format('select lore_private.readable_nights_with(%L, %L)::text',
                                                       pg_temp.u(402), pg_temp.u(403)))),
  ('svc_rank', pg_temp.act(null, format('select lore_private.city_rank_bucket_for(%L)::text', pg_temp.u(502)), 'service_role')),
  ('svc_nights', pg_temp.act(null, format('select lore_private.readable_nights_with(%L, %L)::text',
                                          pg_temp.u(402), pg_temp.u(403)), 'service_role'));


-- 0. Shape, settings and grants ------------------------------------------------------------
select ok((select count(*) = 4
                  and bool_and(p.prosecdef and p.provolatile = 's'
                               and (p.proconfig && array['search_path=""', 'search_path=']))
           from pg_proc p
           where p.oid in ('public.profile_mutuals(uuid, integer)'::regprocedure,
                           'public.friend_city_rank(uuid)'::regprocedure,
                           'lore_private.city_rank_bucket_for(uuid)'::regprocedure,
                           'lore_private.readable_nights_with(uuid, uuid)'::regprocedure)),
          '0: both RPCs and both helpers are SECURITY DEFINER, STABLE, search_path = ''''');
select ok(has_function_privilege('authenticated', 'public.profile_mutuals(uuid, integer)', 'EXECUTE')
          and has_function_privilege('authenticated', 'public.friend_city_rank(uuid)', 'EXECUTE'),
          '0: authenticated can execute both');
select ok(not has_function_privilege('anon', 'public.profile_mutuals(uuid, integer)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.friend_city_rank(uuid)', 'EXECUTE'),
          '0: anon cannot execute either');
select is((select out from refused where fn = 'mutuals'), 'ERROR 42501', '0: an anon profile_mutuals call is refused');
select is((select out from refused where fn = 'rank'), 'ERROR 42501', '0: an anon friend_city_rank call is refused');
select is((select out from refused where fn = 'helper_rank'), 'ERROR 42501',
          '0: lore_private.city_rank_bucket_for is not callable by authenticated');
select is((select out from refused where fn = 'helper_nights'), 'ERROR 42501',
          '0: lore_private.readable_nights_with is not callable by authenticated');
select is((select out from refused where fn = 'svc_rank') || '|' || (select out from refused where fn = 'svc_nights'),
          'ERROR 42501|ERROR 42501', '0: neither helper is callable by service_role');
select is((select array(select jsonb_object_keys(j) order by 1) from got where call = 'v/o'),
          array['people', 'total', 'user_id'], '0: top-level keys');
select is((select array(select jsonb_object_keys(pg_temp.person('v/o', 403)) order by 1)),
          array['avatar_url', 'display_name', 'nights_with_them', 'nights_with_you', 'user_id', 'username'],
          '0: person keys');
select is((select j ->> 'user_id' from got where call = 'v/o'), pg_temp.u(402)::text, '0: user_id is p_user');

-- 1. Mutuals: who is in, in what order -------------------------------------------------------
select is(pg_temp.ids('v/o'), array[404, 403, 405, 407, 417],
          '1: dana (1+3), jake (2+1), then eli, folp, cp (1+1) by id');
select is((select (j ->> 'total')::int from got where call = 'v/o'), 5, '1: total counts everyone who qualifies');
select is((pg_temp.person('v/o', 403) ->> 'nights_with_you')::int, 2, '1: jake: 2 nights with you');
select is((pg_temp.person('v/o', 403) ->> 'nights_with_them')::int, 1, '1: jake: 1 night with them');
select is((pg_temp.person('v/o', 404) ->> 'nights_with_them')::int, 3,
          '1: dana: 3 nights with them (o''s three); dana''s own night with o, which v can''t open, doesn''t count');
select is((pg_temp.person('v/o', 417) ->> 'nights_with_them')::int, 1,
          '1: cp: a night and its Rank it too copy count once');
select is(pg_temp.person('v/o', 403) ->> 'username', 'test_reads_403', '1: username');
select is(pg_temp.person('v/o', 403) ->> 'display_name', 'Reads 403', '1: display_name');
select is(pg_temp.person('v/o', 403) ->> 'avatar_url', 'https://example.invalid/r/403.jpg', '1: avatar_url');
select ok(pg_temp.person('v/o', 407) is not null, '1: a private account the viewer follows is named');
select ok(pg_temp.person('v/o', 408) is null and pg_temp.person('v/o', 409) is null,
          '1: someone only one of the two goes out with is not a mutual');
select ok(pg_temp.person('v/o', 412) is null, '1: a private ("Only me") night never makes a mutual');
select ok(pg_temp.person('v/o', 418) is null, '1: a night the person left never makes a mutual');
select is((pg_temp.person('v/o:preleave', 421) ->> 'nights_with_them')::int, 1,
          '1: control: before leaving, lft2 is a mutual (o''s night and lft2''s copy of it: one night out)');
select ok(pg_temp.person('v/o', 421) is null
          and (select copy_unlinked and copy_tags_o from lft2_after),
          '1: after lft2 leaves o''s night, their unlinked "Rank it too" copy (still naming o) does not count either');
select ok(pg_temp.person('v/o', 422) is null,
          '1: an unclaimed invite (pending tag) never makes a mutual, even under the account''s own name');
select ok(pg_temp.person('v/o', 419) is null, '1: a deleted account is not a mutual');
select ok(pg_temp.person('v/o', 401) is null and pg_temp.person('v/o', 402) is null,
          '1: neither the viewer nor the profile owner is ever a mutual');

-- 2. Mutuals: privacy -------------------------------------------------------------------------
select ok((select position(pg_temp.u(406)::text in raw) = 0 from got where call = 'v/o'),
          '2: a private account the viewer doesn''t follow: no id anywhere in the JSON (and not in total)');
select ok((select position(pg_temp.u(410)::text in raw) = 0 from got where call = 'v/o'),
          '2: someone the viewer blocked is left out, even when they share nights with both');
select ok((select position(pg_temp.u(411)::text in raw) = 0 from got where call = 'v/o'),
          '2: someone who blocked the profile owner is left out, even on the viewer''s own night with both');
select ok((select position(pg_temp.u(414)::text in raw) = 0 from got where call = 'v/o'),
          '2: a mutual only through a night the viewer can''t open (a private account''s) is left out');
select ok((select position(pg_temp.u(413)::text in raw) = 0 from got where call = 'v/o'),
          '2: the private night owner is never named');
select is(pg_temp.ids('zf/o'), array[414],
          '2: a viewer who can open that night (follows its private owner) sees the mutual');
select is((pg_temp.person('zf/o', 414) ->> 'nights_with_them')::int, 1, '2: zf: kim 1 night with o');

-- 3. Mutuals: limit --------------------------------------------------------------------------
select is(pg_temp.ids('v/o:def'), array[404, 403, 405], '3: default limit is 3');
select is(pg_temp.ids('v/o:2'), array[404, 403], '3: limit 2: the top two');
select is((select (j ->> 'total')::int from got where call = 'v/o:2'), 5, '3: total is not cut by the limit');
select is(pg_temp.ids('v/o:0'), array[404], '3: limit 0 is clamped to 1');
select is(pg_temp.ids('v/o:null'), array[404, 403, 405], '3: limit null means 3');
select is(pg_temp.ids('v/o:100'), array[404, 403, 405, 407, 417], '3: limit 100 is clamped (to 10)');

-- 4. Mutuals: who gets null ------------------------------------------------------------------
select ok((select j is null and raw is null from got where call = 'v/v'), '4: your own profile: null');
select ok((select j is null and raw is null from got where call = 'v/po'),
          '4: a private profile the viewer doesn''t follow: null');
select ok((select j is not null from got where call = 'v/folp'), '4: a private profile the viewer follows: an answer');
select ok((select j is null from got where call = 'v/blkV') and (select j is null from got where call = 'blkV/v'),
          '4: a block either way between viewer and owner: null');
select ok((select j is null from got where call = 'blkO/o'), '4: someone who blocked the owner, looking at the owner: null');
select ok((select j is null and raw is null from got where call = 'v/none'), '4: unknown account: null');
select ok((select j is null and raw is null from got where call = 'v/null'), '4: null p_user: null');
select ok((select j is null and raw is null from got where call = 'nobody'), '4: no signed-in user: null');

-- 5. Friend rank -----------------------------------------------------------------------------
select is((select out from rank_got where call = 'me/fr'), '30', '5: a friend''s tier: 6/21 -> Top 30%');
select is((select out from rank_got where call = 'fol2/fr'), '30',
          '5: another follower gets the same tier');
select is((select out from rank_got where call = 'other/fr'), 'none',
          '5: a public profile whose nights the viewer can''t open (doesn''t follow, not tagged): no row');
select is((select out from rank_got where call = 'fr/fr'), (select out from rank_got where call = 'fr:my'),
          '5: it is the tier my_city_rank() gives the friend themselves');
select is((select out from rank_got where call = 'me/f19'), (select out from rank_got where call = 'f19:my'),
          '5: the same for another person (f19)');
select is((select out from rank_got where call = 'me/me'), (select out from rank_got where call = 'me:my'),
          '5: your own: exactly my_city_rank() (none here: 21/21)');
select is((select out from rank_got where call = 'me/f03'), 'none', '5: under the 5-night floor: no row');
select is((select out from rank_got where call = 'me/fr:min15'), '30',
          '5: exactly at the floor: a row (the private NYC night and the LA night don''t count)');
select is((select out from rank_got where call = 'me/fr:min16') || '|' || (select out from rank_got where call = 'fr/fr:min16'),
          'none|30', '5: one under the floor: no row for others; the friend still sees their own');
select is((select out from rank_got where call = 'me/fr:optout') || '|' || (select out from rank_got where call = 'fr/fr:optout'),
          'none|30', '5: Anonymous trends off: no row for others; the friend still sees their own');
select is((select out from rank_got where call = 'me/fr:private') || '|' || (select out from rank_got where call = 'other/fr:private')
          || '|' || (select out from rank_got where call = 'fr/fr:private'),
          '30|none|30', '5: a private account: a follower sees the tier, nobody else does, and they still see their own');
select is((select out from rank_got where call = 'me/fr:iblocked') || '|' || (select out from rank_got where call = 'me/fr:theyblocked'),
          'none|none', '5: a block either way: no row');
select is((select out from rank_got where call = 'fol2/fr:viewerblocks'), '30',
          '5: the viewer''s own blocks don''t change someone else''s tier');
select is((select out from rank_got where call = 'me/none') || '|' || (select out from rank_got where call = 'me/null')
          || '|' || (select out from rank_got where call = 'nobody/fr'),
          'none|none|none', '5: unknown account, null p_user, nobody signed in: no row');

select * from finish();

rollback;
