-- supabase/tests/circle.sql
--
-- pgTAP tests for supabase/migrations/20261217140000_circle.sql: public.circle
-- (Profile v2's people web) and public.nights_together (the nights behind a line).
--
-- Both only count nights the CALLER can read, and only tags the caller can see,
-- so they must always agree with each other (section 8 checks that for every
-- member and line of every circle called here).
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after
-- every file in supabase/migrations is applied there:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/circle.sql
-- It is one transaction: everything it inserts is undone by the final ROLLBACK.
-- Night dates are relative to current_date, so the 90-day and 12-month windows
-- hold whatever day it runs.
--
-- People: pg_temp.u(n) = 00000000-0000-4000-a000-000000c1XXXX (n in hex order).
--   Scenario 1, weighting and what counts (p1 = 101 looks at their own circle)
--     102 w      p1's nights at 10 (a stop-level tag), 20, 200 and 500 days ago:
--                weight 2+2+1+0 = 5, nights_together 4, last 10 days ago
--     103 t      1 night in 12 months (15) + 2 older (400, 450): under the threshold
--     104 f      2 nights 150 and 250 days ago: weight 2, still in (threshold is 2)
--     105 k      p1's night (30) tagging k, k's Rank it too copy of it tagging p1,
--                and k's own night (40) tagging p1: 2 nights out, not 3
--     106 pend   two nights with a claimed pending_night_tags row and no tag, and
--                two nights k was tagged on and then left (leave_night): 0
--     107 priv   p1's private ("Only me") nights tagging priv, and priv's private
--                night tagging p1: 0
--     108 blk1   on h1's two nights with p1; p1 blocks blk1 afterwards
--     109 blk2   the same; blk2 blocks p1
--     110 h1     owns two nights (9, 11 days ago) tagging p1, blk1 and blk2:
--                weight 4, last 9 days ago
--     111 gone   two nights with p1, then the account is deleted
--     Expected (p1): w, h1, k, f.
--   Scenario 2, the top-8 cap and ties (p2 = 201, own circle)
--     211 c01 3 recent (1,2,3)           w6 last 1
--     212 c02 2 recent (5,6)             w4 last 5
--     213 c03 2 recent (4,7)             w4 last 4   -> before c02 (more recent)
--     214 c04 2 recent (8,9)             w4 last 8   -> ties c05 exactly: lower id first
--     215 c05 2 recent (8,9)             w4 last 8
--     216 c06 1 recent, 1 older (10,100) w3 last 10
--     217 c07 2 older (110,120)          w2 last 110
--     218 c08 2 older (130,140)          w2 last 130
--     219 c09 2 older (150,160)          w2 last 150 -> 9th, cut
--     220 c10 2 older (170,180)          w2 last 170 -> cut
--     Expected: c01, c03, c02, c04, c05, c06, c07, c08.
--   Scenario 3, visibility, mutual and lines (p3 = 301, public)
--     302 pubA public            303 pubB public
--     304 folC private, v follows it
--     305 hidD private, nobody follows   306 hidE private, nobody follows
--     307 blkV public; v blocks blkV, and blkV blocks pubB
--     308 v    the viewer. Follows p3 and folC. Owns two nights tagging pubA and
--              hidD, so v's own circle is {pubA, hidD}.
--     309 pp   private; pubA follows pp. Shares 2 nights with pubA.
--     p3's nights (2..6 days ago):
--       n1 (2)  pubA pubB hidD          n2 (3)  pubA pubB hidD
--       n3 (4)  folC hidD hidE blkV     n4 (5)  folC hidE blkV pubA
--       n5 (6)  pubB
--     p3 sees: pubA, pubB, hidD (w6; last 2, 2, 2 -> id order), folC, hidE, blkV
--     (w4, last 4). Lines with >= 2 shared nights: pubA-pubB, pubA-hidD,
--     pubB-hidD, folC-hidE, folC-blkV, hidE-blkV, each 2. A line counts only
--     nights the caller can read: pubA-hidD is 2 (n1, n2), not 4, because v's
--     v1 and v2 are not p3's to read (p3 doesn't follow v and isn't on them).
--     v (follows p3) sees: pubA, pubB, folC; private_count 2 (hidD, hidE); blkV
--     not at all; lines: pubA-pubB only. pubA is mutual (in v's circle).
--     pubA and pubB don't follow p3, so they only read the nights they are on:
--       pubA reads n1, n2, n4: pubA (3), pubB (2), hidD (2); folC, hidE and blkV
--         share only n4 there, so they drop out. private_count 1 (hidD).
--       pubB reads n1, n2, n5: pubB (3), pubA (2), hidD (2). private_count 1.
--   Scenario 4, only nights the caller can read count (P = 402 public)
--     401 c    the caller. Doesn't follow P.
--     403 M    public member         404 Q   private, nobody follows
--     405 O    public; blocks c (after tagging c)
--     406 T    public; wrote N's tags on r1 and r2 (tagged_by <> owner), blocks c
--     407 N    public; on r1, r2 only through T's tags
--     408 f    follows P
--     x1 (1)  P's night tagging M                   -> c can't read (not on it, not following)
--     r1 (2), r2 (3)  P's nights tagging M and c, plus N (tagged by T)
--     x2 (4)  P's night tagging M                   -> c can't read
--     q1 (5), q2 (6)  Q's nights tagging P, M, c    -> private owner: only Q reads them
--     o1 (7), o2 (8)  O's nights tagging P, M, c    -> O blocked c: c can't read them;
--                                                     c's tag on them is hidden from all
--     c sees: c, M (2 each, r1 r2; M's last night is r1, not x1); N's tags are
--       hidden (T blocked c), Q's and O's nights don't count. Line c-M:2.
--     f sees: M (4: x1 r1 r2 x2), c (2), N (2). Lines c-M, c-N, M-N: 2.
--     P sees: M (6: x1 r1 r2 x2 o1 o2; not Q's private-account nights), c, N, O.
--       Lines c-M, c-N, M-O, M-N: 2.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(115);

-- Helpers ------------------------------------------------------------------------------
create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000c1' || lpad(n::text, 4, '0'))::uuid;
$$;

create temp table circle_nights (name text primary key, id uuid not null) on commit drop;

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
          (select c.id from circle_nights c where c.name = p_copy_of),
          now() - make_interval(days => p_days));
  foreach t in array coalesce(p_tagged, '{}'::integer[]) loop
    insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id)
    values (v_id, pg_temp.u(t), pg_temp.u(p_owner), null);
  end loop;
  insert into circle_nights values (p_name, v_id);
  return v_id;
end $$;

create function pg_temp.nid(p_name text) returns uuid language sql stable as $$
  select c.id from circle_nights c where c.name = p_name;
$$;

-- Run p_sql as p_uid (authenticated), back to postgres after. Returns the text result.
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
create temp table nt (call text primary key, ids uuid[], raw text) on commit drop;

create function pg_temp.circle_as(p_call text, p_caller integer, p_user integer) returns void
language plpgsql as $$
declare v text;
begin
  v := pg_temp.act(case when p_caller is null then null else pg_temp.u(p_caller) end,
                   format('select public.circle(%L)::text',
                          case when p_user is null then null else pg_temp.u(p_user) end));
  insert into got values (p_call, case when v like 'ERROR%' then null else v::jsonb end, v);
end $$;

create function pg_temp.nt_as(p_call text, p_caller integer, p_a integer, p_b integer) returns void
language plpgsql as $$
declare v text;
begin
  v := pg_temp.act(pg_temp.u(p_caller),
                   format('select coalesce(array_agg(x.id order by x.o), ''{}'')::text
                           from public.nights_together(%L, %L) with ordinality as x(id, o)',
                          pg_temp.u(p_a), pg_temp.u(p_b)));
  insert into nt values (p_call, case when v like 'ERROR%' then null else v::uuid[] end, v);
end $$;

-- For each member and each line of a circle call, what circle says
-- (nights_together) next to how many nights nights_together returns for the same
-- caller. (Not for own-profile calls with private members the caller doesn't
-- follow: circle shows them there, nights_together refuses them by design.)
create temp table agree (call text, what text, circle_n integer, nt_n integer) on commit drop;

create function pg_temp.check_agree(p_call text, p_caller integer) returns void
language plpgsql as $$
declare
  r record;
  v text;
begin
  for r in
    select 'member ' || (m.value ->> 'user_id') as what,
           (g.j ->> 'user_id')::uuid as a, (m.value ->> 'user_id')::uuid as b,
           (m.value ->> 'nights_together')::integer as n
    from got g, jsonb_array_elements(g.j -> 'members') m(value)
    where g.call = p_call
    union all
    select 'edge ' || (e.value ->> 'a') || '-' || (e.value ->> 'b'),
           (e.value ->> 'a')::uuid, (e.value ->> 'b')::uuid,
           (e.value ->> 'nights_together')::integer
    from got g, jsonb_array_elements(g.j -> 'edges') e(value)
    where g.call = p_call
  loop
    v := pg_temp.act(pg_temp.u(p_caller),
                     format('select count(*)::text from public.nights_together(%L, %L)', r.a, r.b));
    insert into agree values (p_call, r.what, r.n, case when v like 'ERROR%' then -1 else v::integer end);
  end loop;
end $$;

-- Member user ids, in order.
create function pg_temp.ids(p_call text) returns uuid[] language sql stable as $$
  select coalesce(array_agg((m.value ->> 'user_id')::uuid order by m.ord), '{}')
  from got g, jsonb_array_elements(g.j -> 'members') with ordinality as m(value, ord)
  where g.call = p_call;
$$;

create function pg_temp.member(p_call text, p_user integer) returns jsonb language sql stable as $$
  select m.value
  from got g, jsonb_array_elements(g.j -> 'members') m(value)
  where g.call = p_call and (m.value ->> 'user_id')::uuid = pg_temp.u(p_user);
$$;

-- Edges as sorted text pairs "a-b" of the short numbers.
create function pg_temp.edges(p_call text) returns text[] language sql stable as $$
  select coalesce(array_agg(x.e order by x.e), '{}')
  from (
    select least(ua.n, ub.n) || '-' || greatest(ua.n, ub.n) || ':' || (e.value ->> 'nights_together') as e
    from got g
    cross join jsonb_array_elements(g.j -> 'edges') e(value)
    join generate_series(1, 500) ua(n) on pg_temp.u(ua.n) = (e.value ->> 'a')::uuid
    join generate_series(1, 500) ub(n) on pg_temp.u(ub.n) = (e.value ->> 'b')::uuid
    where g.call = p_call
  ) x;
$$;

-- People -------------------------------------------------------------------------------
insert into auth.users (id, email)
select pg_temp.u(n), 'circle-' || n || '@test.local'
from unnest(array[101,102,103,104,105,106,107,108,109,110,111,
                  201,211,212,213,214,215,216,217,218,219,220,
                  301,302,303,304,305,306,307,308,309,
                  401,402,403,404,405,406,407,408]) n;

-- users_require_invite refuses a public.users row without an invites row for it.
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, u.id, 'CIRCLE-TEST'
from auth.users u
where u.email like 'circle-%@test.local';

insert into public.users (id, username, display_name, avatar_url)
select u.id, 'test_circle_' || split_part(split_part(u.email, '@', 1), '-', 2),
       'Circle ' || split_part(split_part(u.email, '@', 1), '-', 2),
       'https://example.invalid/a/' || split_part(split_part(u.email, '@', 1), '-', 2) || '.jpg'
from auth.users u
where u.email like 'circle-%@test.local';

-- Follows while everyone is public, then some go private (as postgres).
insert into public.follows (follower_id, following_id) values
  (pg_temp.u(308), pg_temp.u(301)),
  (pg_temp.u(308), pg_temp.u(304)),
  (pg_temp.u(302), pg_temp.u(309)),
  (pg_temp.u(408), pg_temp.u(402));
update public.users set is_private = true
where id in (pg_temp.u(304), pg_temp.u(305), pg_temp.u(306), pg_temp.u(309), pg_temp.u(404));

do $$
begin
-- Scenario 1 nights ----------------------------------------------------------------------
perform pg_temp.night('w10',  101, 10,  '{}');   -- w is tagged on one stop only, below
perform pg_temp.night('w20',  101, 20,  '{102}');
perform pg_temp.night('w200', 101, 200, '{102}');
perform pg_temp.night('w500', 101, 500, '{102}');
insert into public.stops (id, night_id, name, category)
values ('00000000-0000-4000-c000-000000c10001', pg_temp.nid('w10'), 'Bar Pisellino', 'Drinks');
insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id)
values (pg_temp.nid('w10'), pg_temp.u(102), pg_temp.u(101), '00000000-0000-4000-c000-000000c10001');

perform pg_temp.night('t15',  101, 15,  '{103}');
perform pg_temp.night('t400', 101, 400, '{103}');
perform pg_temp.night('t450', 101, 450, '{103}');

perform pg_temp.night('f150', 101, 150, '{104}');
perform pg_temp.night('f250', 104, 250, '{101}');

perform pg_temp.night('k30',      101, 30, '{105}');
perform pg_temp.night('k30copy',  105, 30, '{101}', 'public', 'k30');
perform pg_temp.night('k40',      105, 40, '{101}');

perform pg_temp.night('pend5', 101, 5, '{}');
perform pg_temp.night('pend6', 101, 6, '{}');
insert into public.pending_night_tags (night_id, inviter_id, display_name, claimed_by, claimed_at)
values (pg_temp.nid('pend5'), pg_temp.u(101), 'Dante', pg_temp.u(106), now()),
       (pg_temp.nid('pend6'), pg_temp.u(101), 'Dante', pg_temp.u(106), now());
perform pg_temp.night('left7', 101, 7, '{106}');
perform pg_temp.night('left8', 101, 8, '{106}');

perform pg_temp.night('priv3', 101, 3, '{107}', 'private');
perform pg_temp.night('priv4', 101, 4, '{107}', 'private');
perform pg_temp.night('priv5', 107, 5, '{101}', 'private');

perform pg_temp.night('h9',  110, 9,  '{101,108,109}');
perform pg_temp.night('h11', 110, 11, '{101,108,109}');

perform pg_temp.night('gone1', 101, 12, '{111}');
perform pg_temp.night('gone2', 101, 13, '{111}');

-- Scenario 2 nights ----------------------------------------------------------------------
perform pg_temp.night('c' || c.n || '-' || d.days, 201, d.days, array[c.n])
from (values (211, array[1,2,3]), (212, array[5,6]), (213, array[4,7]), (214, array[8,9]),
             (215, array[8,9]), (216, array[10,100]), (217, array[110,120]), (218, array[130,140]),
             (219, array[150,160]), (220, array[170,180])) c(n, ds)
cross join lateral unnest(c.ds) d(days);

-- Scenario 3 nights ----------------------------------------------------------------------
perform pg_temp.night('n1', 301, 2, '{302,303,305}');
perform pg_temp.night('n2', 301, 3, '{302,303,305}');
perform pg_temp.night('n3', 301, 4, '{304,305,306,307}');
perform pg_temp.night('n4', 301, 5, '{304,306,307,302}');
perform pg_temp.night('n5', 301, 6, '{303}');
perform pg_temp.night('v1', 308, 7, '{302,305}');
perform pg_temp.night('v2', 308, 8, '{302,305}');
perform pg_temp.night('pp1', 309, 9,  '{302}');
perform pg_temp.night('pp2', 309, 10, '{302}');

-- Scenario 4 nights ----------------------------------------------------------------------
perform pg_temp.night('x1', 402, 1, '{403}');
perform pg_temp.night('r1', 402, 2, '{403,401}');
perform pg_temp.night('r2', 402, 3, '{403,401}');
perform pg_temp.night('x2', 402, 4, '{403}');
perform pg_temp.night('q1', 404, 5, '{402,403,401}');
perform pg_temp.night('q2', 404, 6, '{402,403,401}');
perform pg_temp.night('o1', 405, 7, '{402,403,401}');
perform pg_temp.night('o2', 405, 8, '{402,403,401}');
-- N's tags on r1 and r2 were written by T, not by the night's owner.
insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id)
values (pg_temp.nid('r1'), pg_temp.u(407), pg_temp.u(406), null),
       (pg_temp.nid('r2'), pg_temp.u(407), pg_temp.u(406), null);

-- Leaving, blocks and a deleted account (after the tags: a block refuses new tags).
perform pg_temp.act(pg_temp.u(106), format('select public.leave_night(%L)::text', pg_temp.nid('left7')));
perform pg_temp.act(pg_temp.u(106), format('select public.leave_night(%L)::text', pg_temp.nid('left8')));
insert into public.blocks (blocker_id, blocked_id) values
  (pg_temp.u(101), pg_temp.u(108)),
  (pg_temp.u(109), pg_temp.u(101)),
  (pg_temp.u(308), pg_temp.u(307)),
  (pg_temp.u(307), pg_temp.u(303)),
  (pg_temp.u(405), pg_temp.u(401)),
  (pg_temp.u(406), pg_temp.u(401));
delete from auth.users where id = pg_temp.u(111);

-- Calls ----------------------------------------------------------------------------------
perform pg_temp.circle_as('p1',      101, 101);
perform pg_temp.circle_as('p2',      201, 201);
perform pg_temp.circle_as('p3/p3',   301, 301);
perform pg_temp.circle_as('v/p3',    308, 301);
perform pg_temp.circle_as('pubA/p3', 302, 301);
perform pg_temp.circle_as('pubB/p3', 303, 301);
perform pg_temp.circle_as('v/pp',    308, 309);
perform pg_temp.circle_as('pubA/pp', 302, 309);
perform pg_temp.circle_as('pp/pp',   309, 309);
perform pg_temp.circle_as('v/blkV',  308, 307);
perform pg_temp.circle_as('blkV/v',  307, 308);
perform pg_temp.circle_as('blk1/p1', 108, 101);
perform pg_temp.circle_as('v/none',  308, 999);
perform pg_temp.circle_as('v/null',  308, null);
perform pg_temp.circle_as('nobody',  null, 301);
perform pg_temp.circle_as('v/v',     308, 308);
perform pg_temp.circle_as('c/P',     401, 402);
perform pg_temp.circle_as('f/P',     408, 402);
perform pg_temp.circle_as('P/P',     402, 402);
perform pg_temp.circle_as('c/c',     401, 401);

perform pg_temp.nt_as('p3:p3,pubA',   301, 301, 302);
perform pg_temp.nt_as('v:p3,pubA',    308, 301, 302);
perform pg_temp.nt_as('v:pubA,pubB',  308, 302, 303);
perform pg_temp.nt_as('v:pubA,hidD',  308, 302, 305);
perform pg_temp.nt_as('v:p3,hidD',    308, 301, 305);
perform pg_temp.nt_as('v:p3,blkV',    308, 301, 307);
perform pg_temp.nt_as('pubB:p3,pubA', 303, 301, 302);
perform pg_temp.nt_as('p1:p1,k',      101, 101, 105);
perform pg_temp.nt_as('p1:p1,priv',   101, 101, 107);
perform pg_temp.nt_as('p1:p1,pend',   101, 101, 106);
perform pg_temp.nt_as('p1:p1,p1',     101, 101, 101);
perform pg_temp.nt_as('p1:p1,blk2',   101, 101, 109);
perform pg_temp.nt_as('pubA:pp,pubA', 302, 309, 302);
perform pg_temp.nt_as('v:pp,pubA',    308, 309, 302);
perform pg_temp.nt_as('c:P,M',        401, 402, 403);
perform pg_temp.nt_as('f:P,M',        408, 402, 403);
perform pg_temp.nt_as('P:P,M',        402, 402, 403);
perform pg_temp.nt_as('c:P,N',        401, 402, 407);
perform pg_temp.nt_as('f:P,N',        408, 402, 407);
perform pg_temp.nt_as('P:P,O',        402, 402, 405);

-- circle and nights_together must agree, for every member and every line.
perform pg_temp.check_agree(x.call, x.caller)
from (values ('p1', 101), ('p2', 201), ('v/p3', 308), ('pubA/p3', 302), ('pubB/p3', 303),
             ('pubA/pp', 302), ('c/P', 401), ('f/P', 408), ('P/P', 402),
             ('c/c', 401)) x(call, caller);
end $$;

-- anon and signed-out calls.
create temp table refused (fn text primary key, out text) on commit drop;
insert into refused values
  ('circle', pg_temp.act(null, format('select public.circle(%L)::text', pg_temp.u(301)), 'anon')),
  ('nights_together', pg_temp.act(null, format('select count(*)::text from public.nights_together(%L, %L)',
                                               pg_temp.u(301), pg_temp.u(302)), 'anon')),
  ('nt_signed_out', pg_temp.act(null, format('select count(*)::text from public.nights_together(%L, %L)',
                                             pg_temp.u(301), pg_temp.u(302)))),
  ('helper', pg_temp.act(pg_temp.u(301), format('select count(*)::text from lore_private.circle_shared(%L)',
                                                pg_temp.u(301))));


-- 0. Shape, settings and grants ------------------------------------------------------------
select ok((select bool_and(p.prosecdef) from pg_proc p
           where p.oid in ('public.circle(uuid)'::regprocedure, 'public.nights_together(uuid, uuid)'::regprocedure)),
          '0: both RPCs are SECURITY DEFINER');
select ok((select bool_and(p.provolatile = 's') from pg_proc p
           where p.oid in ('public.circle(uuid)'::regprocedure, 'public.nights_together(uuid, uuid)'::regprocedure)),
          '0: both RPCs are STABLE');
select is((select count(*)::integer from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) c(setting)
           where p.oid in ('public.circle(uuid)'::regprocedure, 'public.nights_together(uuid, uuid)'::regprocedure,
                           'lore_private.circle_shared(uuid)'::regprocedure,
                           'lore_private.circle_ranked(uuid, uuid)'::regprocedure,
                           'lore_private.circle_pair_nights(uuid, uuid)'::regprocedure)
             and p.prosecdef
             and c.setting in ('search_path=""', 'search_path=')),
          5, '0: both RPCs and the three helpers are SECURITY DEFINER with search_path = ''''');
select ok(not exists (select 1 from pg_proc p, aclexplode(p.proacl) a
                      where p.oid in ('public.circle(uuid)'::regprocedure, 'public.nights_together(uuid, uuid)'::regprocedure,
                                      'lore_private.circle_shared(uuid)'::regprocedure,
                                      'lore_private.circle_ranked(uuid, uuid)'::regprocedure,
                                      'lore_private.circle_pair_nights(uuid, uuid)'::regprocedure)
                        and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
          '0: PUBLIC has no EXECUTE on any of the five (not re-granted by create or replace)');
select ok(not has_function_privilege('service_role', 'lore_private.circle_shared(uuid)', 'EXECUTE')
          and not has_function_privilege('service_role', 'lore_private.circle_ranked(uuid, uuid)', 'EXECUTE')
          and not has_function_privilege('service_role', 'lore_private.circle_pair_nights(uuid, uuid)', 'EXECUTE'),
          '0: service_role cannot execute the lore_private helpers either');
select ok(has_function_privilege('authenticated', 'public.circle(uuid)', 'EXECUTE')
          and has_function_privilege('authenticated', 'public.nights_together(uuid, uuid)', 'EXECUTE'),
          '0: authenticated can execute both');
select ok(not has_function_privilege('anon', 'public.circle(uuid)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.nights_together(uuid, uuid)', 'EXECUTE'),
          '0: anon cannot execute either');
select is((select out from refused where fn = 'circle'), 'ERROR 42501', '0: an anon circle call is refused');
select is((select out from refused where fn = 'nights_together'), 'ERROR 42501', '0: an anon nights_together call is refused');
select is((select out from refused where fn = 'helper'), 'ERROR 42501', '0: the lore_private helpers are not callable by authenticated');
select is((select array(select jsonb_object_keys(j) order by 1) from got where call = 'p3/p3'),
          array['edges', 'members', 'private_count', 'user_id'], '0: top-level keys');
select is((select array(select jsonb_object_keys(pg_temp.member('p3/p3', 302)) order by 1)),
          array['avatar_url', 'display_name', 'is_mutual', 'last_night_at', 'nights_together', 'user_id', 'username', 'weight'],
          '0: member keys');
select is((select array(select jsonb_object_keys(j -> 'edges' -> 0) order by 1) from got where call = 'p3/p3'),
          array['a', 'b', 'nights_together'], '0: edge keys');
select is((select j ->> 'user_id' from got where call = 'p3/p3'), pg_temp.u(301)::text, '0: user_id is p_user');

-- 1. Weighting and what counts -----------------------------------------------------------------
select is(pg_temp.ids('p1'), array[pg_temp.u(102), pg_temp.u(110), pg_temp.u(105), pg_temp.u(104)],
          '1: p1''s circle is w, h1, k, f in that order');
select is((pg_temp.member('p1', 102) ->> 'weight')::int, 5, '1: w weight: 2 recent (2 each) + 1 within 12 months (1) + 1 older (0)');
select is((pg_temp.member('p1', 102) ->> 'nights_together')::int, 4, '1: w nights_together counts every shared night, any age');
select is(pg_temp.member('p1', 102) ->> 'last_night_at', to_char(current_date - 10, 'YYYY-MM-DD'),
          '1: w last_night_at is the latest shared night (a stop-level tag counts), yyyy-MM-dd');
select is((pg_temp.member('p1', 104) ->> 'weight')::int, 2, '1: f: two nights 90 days-12 months old weigh 1 each');
select ok(pg_temp.member('p1', 104) is not null, '1: exactly 2 shared nights within 12 months is enough (f)');
select ok(pg_temp.member('p1', 103) is null, '1: 1 night within 12 months plus older ones is under the threshold (t)');
select is((pg_temp.member('p1', 105) ->> 'nights_together')::int, 2,
          '1: a night and its Rank it too copy count once (k: 2, not 3)');
select is((pg_temp.member('p1', 105) ->> 'weight')::int, 4, '1: k weight 4');
select is((pg_temp.member('p1', 110) ->> 'weight')::int, 4, '1: h1 weight 4 (owner of two recent nights tagging p1)');
select ok(pg_temp.member('p1', 106) is null,
          '1: pending tags (claimed, no tag) and left (declined) tags do not count');
select ok(pg_temp.member('p1', 107) is null, '1: private (unposted) nights do not count, either owner');
select ok(pg_temp.member('p1', 108) is null, '1: someone p_user blocked is excluded');
select ok(pg_temp.member('p1', 109) is null, '1: someone who blocked p_user is excluded');
select ok(pg_temp.member('p1', 111) is null, '1: a deleted account is excluded');
select ok(pg_temp.member('p1', 101) is null, '1: p_user is never in their own circle');
select ok(pg_temp.member('p2', 201) is null and pg_temp.member('p3/p3', 301) is null,
          '1: p_user is never in their own circle (other scenarios)');
select is((select (j ->> 'private_count')::int from got where call = 'p1'), 0, '1: own circle: private_count 0');
select ok((select bool_and(not (m.value ->> 'is_mutual')::boolean)
           from got g, jsonb_array_elements(g.j -> 'members') m(value) where g.call = 'p1'),
          '1: own circle: nobody is marked mutual');

-- 2. Top 8 and ties ------------------------------------------------------------------------
select is(pg_temp.ids('p2'),
          array[pg_temp.u(211), pg_temp.u(213), pg_temp.u(212), pg_temp.u(214), pg_temp.u(215),
                pg_temp.u(216), pg_temp.u(217), pg_temp.u(218)],
          '2: top 8 by weight; ties by latest shared night, then user id');
select is((select jsonb_array_length(j -> 'members') from got where call = 'p2'), 8, '2: at most 8 members');
select ok(pg_temp.member('p2', 219) is null and pg_temp.member('p2', 220) is null, '2: the 9th and 10th are cut');
select is((pg_temp.member('p2', 211) ->> 'weight')::int, 6, '2: c01 weight 6');
select is((pg_temp.member('p2', 216) ->> 'weight')::int, 3, '2: c06 weight 3 (one recent, one older)');
select is((select j -> 'edges' from got where call = 'p2'), '[]'::jsonb, '2: no friend-to-friend lines: edges is []');
select is((select (j ->> 'private_count')::int from got where call = 'p2'), 0, '2: private_count 0');

-- 3. Your own circle: everyone, all lines --------------------------------------------------
select is(pg_temp.ids('p3/p3'),
          array[pg_temp.u(302), pg_temp.u(303), pg_temp.u(305), pg_temp.u(304), pg_temp.u(306), pg_temp.u(307)],
          '3: p3 sees all six, private accounts and blkV included');
select is((select (j ->> 'private_count')::int from got where call = 'p3/p3'), 0, '3: p3 private_count 0');
select is(pg_temp.edges('p3/p3'),
          array['302-303:2', '302-305:2', '303-305:2', '304-306:2', '304-307:2', '306-307:2'],
          '3: p3 sees every line with >= 2 shared nights, none with 1 (pubA-folC); pubA-hidD is 2: v''s v1, v2 are not p3''s to read');
select is(pg_temp.member('p3/p3', 302) ->> 'username', 'test_circle_302', '3: username');
select is(pg_temp.member('p3/p3', 302) ->> 'display_name', 'Circle 302', '3: display_name');
select is(pg_temp.member('p3/p3', 302) ->> 'avatar_url', 'https://example.invalid/a/302.jpg', '3: avatar_url');

-- 4. Someone else's circle: visibility, private_count, no hidden ids -------------------------
select is(pg_temp.ids('v/p3'), array[pg_temp.u(302), pg_temp.u(303), pg_temp.u(304)],
          '4: v sees the public members and the private one v follows');
select is((select (j ->> 'private_count')::int from got where call = 'v/p3'), 2,
          '4: v: the two private members v doesn''t follow are counted');
select ok((select position(pg_temp.u(305)::text in raw) = 0 and position(pg_temp.u(306)::text in raw) = 0
           from got where call = 'v/p3'),
          '4: no hidden member''s id appears anywhere in the JSON');
select ok((select position(pg_temp.u(307)::text in raw) = 0 from got where call = 'v/p3'),
          '4: a member blocked with the caller is excluded entirely (not shown, not counted)');
select is(pg_temp.edges('v/p3'), array['302-303:2'], '4: v: only lines between shown members');
select ok((pg_temp.member('v/p3', 302) ->> 'is_mutual')::boolean, '4: pubA is in v''s own circle: mutual');
select ok(not (pg_temp.member('v/p3', 303) ->> 'is_mutual')::boolean, '4: pubB is not in v''s circle: not mutual');
select ok(not (pg_temp.member('v/p3', 304) ->> 'is_mutual')::boolean, '4: folC is not in v''s circle: not mutual');
select is((pg_temp.member('v/p3', 302) ->> 'weight')::int, 6, '4: weights are p3''s, not v''s');
select is(pg_temp.ids('pubA/p3'), array[pg_temp.u(302), pg_temp.u(303)],
          '4: pubA (not following p3) reads only n1, n2, n4: sees themselves and pubB; folC, hidE, blkV share only n4 and drop out');
select is((select (j ->> 'private_count')::int from got where call = 'pubA/p3'), 1,
          '4: pubA: only hidD (2 readable nights, private, not followed) is counted');
select is((pg_temp.member('pubA/p3', 302) ->> 'nights_together')::int, 3, '4: pubA: their own count is n1, n2, n4');
select is(pg_temp.ids('pubB/p3'), array[pg_temp.u(303), pg_temp.u(302)],
          '4: pubB (not following p3) reads only n1, n2, n5: pubB (w6) then pubA (w4)');
select is((pg_temp.member('pubB/p3', 302) ->> 'nights_together')::int, 2,
          '4: pubB: pubA''s count is n1, n2 only (n4 is not pubB''s to read), as nights_together says');
select is((pg_temp.member('pubB/p3', 302) ->> 'weight')::int, 4, '4: pubB: pubA''s weight counts readable nights only');
select ok((select position(pg_temp.u(307)::text in raw) = 0 and (j ->> 'private_count')::int = 1
           from got where call = 'pubB/p3'),
          '4: pubB: blkV (who blocked pubB) is nowhere in the JSON; only hidD is counted');
select is(pg_temp.edges('pubA/p3'), array['302-303:2'], '4: pubA: lines between shown members only');
select ok(not (pg_temp.member('pubA/p3', 302) ->> 'is_mutual')::boolean, '4: the caller is never mutual with themselves');
select is(pg_temp.ids('v/v'), array[pg_temp.u(302), pg_temp.u(305)], '4: v''s own circle is pubA and hidD');

-- 5. Who gets null -------------------------------------------------------------------------
select ok((select j is null and raw is null from got where call = 'v/pp'),
          '5: a private p_user the caller doesn''t follow: null');
select ok((select j is not null from got where call = 'pubA/pp'), '5: a follower of a private p_user gets the circle');
select is(pg_temp.ids('pubA/pp'), array[pg_temp.u(302)], '5: pubA in pp''s circle, seen by pubA');
select ok((select j is not null from got where call = 'pp/pp'), '5: a private account sees its own circle');
select ok((select j is null from got where call = 'v/blkV'), '5: blocked (caller blocked p_user): null');
select ok((select j is null from got where call = 'blkV/v'), '5: blocked (p_user blocked caller): null');
select ok((select j is null from got where call = 'blk1/p1'), '5: blocked the other way round (p1 blocked blk1): null');
select ok((select j is null and raw is null from got where call = 'v/none'), '5: unknown account: null');
select ok((select j is null and raw is null from got where call = 'v/null'), '5: null p_user: null');
select ok((select j is null and raw is null from got where call = 'nobody'), '5: no signed-in user: null');

-- 6. nights_together ---------------------------------------------------------------------
select is((select ids from nt where call = 'p3:p3,pubA'), array[pg_temp.nid('n1'), pg_temp.nid('n2'), pg_temp.nid('n4')],
          '6: p3 and pubA: their nights, newest first');
select is((select ids from nt where call = 'v:p3,pubA'), array[pg_temp.nid('n1'), pg_temp.nid('n2'), pg_temp.nid('n4')],
          '6: v follows p3: the same nights');
select is((select ids from nt where call = 'v:pubA,pubB'), array[pg_temp.nid('n1'), pg_temp.nid('n2')],
          '6: a line between two members: the nights both were on');
select is((select ids from nt where call = 'pubB:p3,pubA'), array[pg_temp.nid('n1'), pg_temp.nid('n2')],
          '6: pubB doesn''t follow p3: only the nights pubB can read (tagged on), n4 stays hidden');
select is((select ids from nt where call = 'v:pubA,hidD'), '{}'::uuid[],
          '6: a private member the caller doesn''t follow: nothing');
select is((select ids from nt where call = 'v:p3,hidD'), '{}'::uuid[], '6: the same with p_user on one end');
select is((select ids from nt where call = 'v:p3,blkV'), '{}'::uuid[], '6: someone the caller blocked: nothing');
select is((select ids from nt where call = 'p1:p1,k'), array[pg_temp.nid('k30'), pg_temp.nid('k40')],
          '6: a night and its copy come back once, as the original');
select is((select ids from nt where call = 'p1:p1,priv'), '{}'::uuid[], '6: private nights never come back');
select is((select ids from nt where call = 'p1:p1,pend'), '{}'::uuid[], '6: pending and left tags never come back');
select is((select ids from nt where call = 'p1:p1,p1'), '{}'::uuid[], '6: the same person twice: nothing');
select is((select ids from nt where call = 'p1:p1,blk2'), '{}'::uuid[], '6: across a block: nothing');
select is((select ids from nt where call = 'pubA:pp,pubA'), array[pg_temp.nid('pp1'), pg_temp.nid('pp2')],
          '6: a follower sees a private account''s nights with them');
select is((select ids from nt where call = 'v:pp,pubA'), '{}'::uuid[], '6: a private account the caller doesn''t follow: nothing');
select is((select out from refused where fn = 'nt_signed_out'), '0', '6: no signed-in user: nothing');

-- 7. Only nights the caller can read count ---------------------------------------------------
-- c, who doesn't follow P, looking at P's circle.
select is(pg_temp.ids('c/P'), array[pg_temp.u(401), pg_temp.u(403)],
          '7: a non-follower sees only what the nights they can read show: c and M');
select is((pg_temp.member('c/P', 403) ->> 'nights_together')::int, 2,
          '7: M: 2 (r1, r2); P''s nights c isn''t on, Q''s private-account nights and O''s (O blocked c) do not count');
select is((pg_temp.member('c/P', 403) ->> 'weight')::int, 4, '7: M: weight from readable nights only');
select is(pg_temp.member('c/P', 403) ->> 'last_night_at', to_char(current_date - 2, 'YYYY-MM-DD'),
          '7: M: last_night_at is r1, not the newer x1 c can''t read');
select is((select (j ->> 'private_count')::int from got where call = 'c/P'), 0,
          '7: c: nothing from unreadable nights is counted in private_count');
select ok((select position(pg_temp.u(404)::text in raw) = 0
              and position(pg_temp.u(405)::text in raw) = 0
              and position(pg_temp.u(406)::text in raw) = 0
              and position(pg_temp.u(407)::text in raw) = 0
           from got where call = 'c/P'),
          '7: c: no id of Q (private owner), O (owner who blocked c), T or N (tags hidden by T''s block) in the JSON');
select is(pg_temp.edges('c/P'), array['401-403:2'], '7: c: lines from readable nights only');
select ok((pg_temp.member('c/P', 403) ->> 'is_mutual')::boolean,
          '7: c: M is mutual (c''s own circle, from c''s readable nights, has M)');
select is(pg_temp.ids('c/c'), array[pg_temp.u(402), pg_temp.u(403)],
          '7: c''s own circle: P and M from r1, r2; not N (tag by T, who blocked c), not Q or O');
-- f, who follows P.
select is(pg_temp.ids('f/P'), array[pg_temp.u(403), pg_temp.u(401), pg_temp.u(407)],
          '7: a follower reads all of P''s nights: M, c, and N (T''s tags are visible to f)');
select is((pg_temp.member('f/P', 403) ->> 'nights_together')::int, 4,
          '7: f: M is 4 (x1, r1, r2, x2); Q''s and O''s nights are still not f''s to read');
select is(pg_temp.edges('f/P'), array['401-403:2', '401-407:2', '403-407:2'], '7: f: lines');
-- P on their own profile.
select is(pg_temp.ids('P/P'), array[pg_temp.u(403), pg_temp.u(401), pg_temp.u(407), pg_temp.u(405)],
          '7: P''s own circle: M, c, N, O; not Q (Q''s private-account nights tag P but P can''t read them)');
select is((pg_temp.member('P/P', 403) ->> 'nights_together')::int, 6,
          '7: P: M is 6 (x1 r1 r2 x2 o1 o2), not 8 (q1 q2 are a private account''s P doesn''t follow)');
select is(pg_temp.member('P/P', 403) ->> 'last_night_at', to_char(current_date - 1, 'YYYY-MM-DD'), '7: P: M last night x1');
select is((pg_temp.member('P/P', 401) ->> 'nights_together')::int, 2,
          '7: P: c is 2: c''s tags on O''s nights are hidden (O blocked c)');
select is(pg_temp.edges('P/P'), array['401-403:2', '401-407:2', '403-405:2', '403-407:2'], '7: P: lines');
-- nights_together for the same callers.
select is((select ids from nt where call = 'c:P,M'), array[pg_temp.nid('r1'), pg_temp.nid('r2')],
          '7: nights_together, c: only r1, r2 (no private-account nights, none from O who blocked c)');
select is((select ids from nt where call = 'f:P,M'),
          array[pg_temp.nid('x1'), pg_temp.nid('r1'), pg_temp.nid('r2'), pg_temp.nid('x2')],
          '7: nights_together, f: P''s four nights with M');
select is((select ids from nt where call = 'P:P,M'),
          array[pg_temp.nid('x1'), pg_temp.nid('r1'), pg_temp.nid('r2'), pg_temp.nid('x2'), pg_temp.nid('o1'), pg_temp.nid('o2')],
          '7: nights_together, P: no q1, q2 (private account P doesn''t follow)');
select is((select ids from nt where call = 'c:P,N'), '{}'::uuid[],
          '7: nights_together, c: N''s tags were written by T, who blocked c: nothing');
select is((select ids from nt where call = 'f:P,N'), array[pg_temp.nid('r1'), pg_temp.nid('r2')],
          '7: nights_together, f: the same tags are visible to f');
select is((select ids from nt where call = 'P:P,O'), array[pg_temp.nid('o1'), pg_temp.nid('o2')],
          '7: nights_together, P: O''s nights tagging P');

-- 8. circle and nights_together agree ---------------------------------------------------
select ok((select count(*) from agree) >= 30, '8: the agreement check ran over the members and lines of every call');
select is((select coalesce(array_agg(a.call || ' ' || a.what || ': circle ' || a.circle_n || ', nights_together ' || a.nt_n
                                     order by a.call, a.what), '{}')
           from agree a where a.circle_n is distinct from a.nt_n),
          '{}'::text[],
          '8: every member''s and line''s nights_together equals what nights_together() returns to the same caller');

select * from finish();

rollback;
