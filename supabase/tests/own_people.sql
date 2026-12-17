-- supabase/tests/own_people.sql
--
-- pgTAP tests for supabase/migrations/20261217151000_own_people.sql: public.own_people (your
-- own People tab: Lore accounts and not-on-Lore names from your own nights) and its helpers.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/own_people.sql
-- It is one transaction: everything it inserts is undone by the final ROLLBACK.
--
-- People: pg_temp.u(n) = 00000000-0000-4000-a000-000000d2XXXX. me = 601.
--   602 dante  display "Dante". Tagged on me's n1; owns a posted night tagging me (d1), and a
--              "Rank it too" copy of n1 tagging me: 2 nights out.
--   603 nia    display name blank, username "nia_b". Tagged on n4: 1 night (no threshold).
--   604 rae    display "Rachel". Joined through the invite "Rae" on n7 (a claimed invite).
--   605 hid    owns a private night tagging me: never counted.
--   606 zb     display "Zed Block". Tagged on n8, then me blocks zb.
--   607 bm     tagged on n8, then bm blocks me.
--   608 gone   tagged on n8, then the account is deleted.
--   609 pz     private, me doesn't follow. Owns a posted night (pz1, 4 days ago) tagging me and kim.
--   610 kim    only on pz1 with me: never counted (me can't read pz1), nor is pz.
--   611 pf     private, me follows. Owns a posted night (pf1, 7 days ago) tagging me and lu.
--   612 lu     only on pf1 with me: counted (me can read pf1), as is pf.
--   613 mx     private, me doesn't follow. Tagged on me's n9 (20 days ago, no title); owns a newer
--              posted night (mx1, 1 day ago) tagging me that me can't read: its title never shows.
--   me's nights (days ago) and typed "with" text:
--     n1 (5)  "Dante, Maya and Theo"   dante tagged; invite "Maya" (live)
--     n2 (2)  "Maya & theo"            private ("Only me")
--     n3 (8)  "the crew and 2 more"
--     n4 (9)  "nia_b and Anderson"     nia tagged
--     n5 (10) ""                       invite "Jo" (live)
--     n6 (11) ""                       invite "Kai" (expired)
--     n7 (12) "Rae"                    invite "Rae", claimed by rae
--     n8 (13) "Zed Block"              zb, bm, gone tagged
--     n9 (20) ""                       mx tagged; the night has no title
--   Expected lore, by nights desc then last night desc: dante (2), pf and lu (7 days ago, by id),
--   nia (9), rae (12), mx (20).
--   Expected not_on_lore: Maya 2 (n1, n2; spelled "Maya" as on n2), theo 2 ("theo", n2), then the
--   1-night names by last night: the crew (8), Anderson (9), Jo (10).

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(54);

-- Helpers ----------------------------------------------------------------------------------
create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000d2' || lpad(n::text, 4, '0'))::uuid;
$$;

create temp table op_nights (name text primary key, id uuid not null) on commit drop;

create function pg_temp.night(p_name text, p_owner integer, p_days integer, p_tagged integer[],
                              p_person text default '', p_vis text default 'public',
                              p_copy_of text default null)
returns uuid language plpgsql as $$
declare
  v_id uuid := gen_random_uuid();
  t integer;
begin
  insert into public.nights (id, user_id, title, person, date, visibility, tagged_from_night_id, created_at)
  values (v_id, pg_temp.u(p_owner), 'WV Holiday Bar Crawl ' || p_name, p_person,
          to_char(current_date - p_days, 'YYYY-MM-DD'), p_vis,
          (select c.id from op_nights c where c.name = p_copy_of),
          now() - make_interval(days => p_days));
  foreach t in array coalesce(p_tagged, '{}'::integer[]) loop
    insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id)
    values (v_id, pg_temp.u(t), pg_temp.u(p_owner), null);
  end loop;
  insert into op_nights values (p_name, v_id);
  return v_id;
end $$;

create function pg_temp.nid(p_name text) returns uuid language sql stable as $$
  select c.id from op_nights c where c.name = p_name;
$$;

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

create function pg_temp.own_as(p_call text, p_caller integer, p_user integer) returns void
language plpgsql as $$
declare v text;
begin
  v := pg_temp.act(case when p_caller is null then null else pg_temp.u(p_caller) end,
                   format('select public.own_people(%L)::text',
                          case when p_user is null then null else pg_temp.u(p_user) end));
  insert into got values (p_call, case when v is null or v like 'ERROR%' then null else v::jsonb end, v);
end $$;

create function pg_temp.lore_ids(p_call text) returns integer[] language sql stable as $$
  select coalesce(array_agg(n.n order by m.ord), '{}')
  from got g
  cross join jsonb_array_elements(g.j -> 'lore') with ordinality as m(value, ord)
  join generate_series(600, 620) n(n) on pg_temp.u(n.n) = (m.value ->> 'user_id')::uuid
  where g.call = p_call;
$$;

create function pg_temp.lore(p_call text, p_user integer) returns jsonb language sql stable as $$
  select m.value from got g, jsonb_array_elements(g.j -> 'lore') m(value)
  where g.call = p_call and (m.value ->> 'user_id')::uuid = pg_temp.u(p_user);
$$;

create function pg_temp.names(p_call text) returns text[] language sql stable as $$
  select coalesce(array_agg(m.value ->> 'name' order by m.ord), '{}')
  from got g cross join jsonb_array_elements(g.j -> 'not_on_lore') with ordinality as m(value, ord)
  where g.call = p_call;
$$;

create function pg_temp.named(p_call text, p_name text) returns jsonb language sql stable as $$
  select m.value from got g, jsonb_array_elements(g.j -> 'not_on_lore') m(value)
  where g.call = p_call and lower(m.value ->> 'name') = lower(p_name);
$$;

create function pg_temp.split(p text) returns text[] language sql stable as $$
  select coalesce(array_agg(name order by ord), '{}') from lore_private.person_names(p);
$$;

-- People ----------------------------------------------------------------------------------
insert into auth.users (id, email)
select pg_temp.u(n), 'own-' || n || '@test.local'
from unnest(array[601,602,603,604,605,606,607,608,609,610,611,612,613]) n;

insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, u.id, 'OWN-TEST'
from auth.users u where u.email like 'own-%@test.local';

insert into public.users (id, username, display_name)
select u.id, 'test_own_' || split_part(split_part(u.email, '@', 1), '-', 2), null
from auth.users u where u.email like 'own-%@test.local';
update public.users set display_name = 'Dante' where id = pg_temp.u(602);
update public.users set display_name = '  ', username = 'nia_b' where id = pg_temp.u(603);
update public.users set display_name = 'Rachel' where id = pg_temp.u(604);
update public.users set display_name = 'Zed Block' where id = pg_temp.u(606);

-- me follows pf while pf is public; then pz and pf go private (as postgres).
insert into public.follows (follower_id, following_id) values (pg_temp.u(601), pg_temp.u(611));
update public.users set is_private = true where id in (pg_temp.u(609), pg_temp.u(611), pg_temp.u(613));

create temp table tokens (name text primary key, token text) on commit drop;

do $$
begin
  perform pg_temp.night('n1', 601, 5,  '{602}', 'Dante, Maya and Theo');
  perform pg_temp.night('n2', 601, 2,  '{}',    'Maya & theo', 'private');
  perform pg_temp.night('n3', 601, 8,  '{}',    'the crew and 2 more');
  perform pg_temp.night('n4', 601, 9,  '{603}', 'nia_b and Anderson');
  perform pg_temp.night('n5', 601, 10, '{}');
  perform pg_temp.night('n6', 601, 11, '{}');
  perform pg_temp.night('n7', 601, 12, '{}',    'Rae');
  perform pg_temp.night('n8', 601, 13, '{606,607,608}', 'Zed Block');
  perform pg_temp.night('d1', 602, 6,  '{601}');
  perform pg_temp.night('d1copy', 602, 5, '{601}', '', 'public', 'n1');
  perform pg_temp.night('hid', 605, 3, '{601}', '', 'private');
  perform pg_temp.night('pz1', 609, 4, '{601,610}');
  perform pg_temp.night('pf1', 611, 7, '{601,612}');
  perform pg_temp.night('n9', 601, 20, '{613}');
  perform pg_temp.night('mx1', 613, 1, '{601}');
end $$;
update public.nights set title = '' where id = pg_temp.nid('n9');

insert into public.pending_night_tags (night_id, inviter_id, display_name) values
  (pg_temp.nid('n1'), pg_temp.u(601), 'Maya'),
  (pg_temp.nid('n5'), pg_temp.u(601), 'Jo'),
  (pg_temp.nid('n7'), pg_temp.u(601), 'Rae');
insert into public.pending_night_tags (night_id, inviter_id, display_name, created_at, expires_at) values
  (pg_temp.nid('n6'), pg_temp.u(601), 'Kai', now() - interval '40 days', now() - interval '10 days');
insert into tokens select display_name, token from public.pending_night_tags
where inviter_id = pg_temp.u(601);

-- rae claims the "Rae" invite (a night_tags row on n7, tagged_by me).
create temp table claimed (out text) on commit drop;
insert into claimed select pg_temp.act(pg_temp.u(604),
  format('select status from public.claim_pending_night_tag(%L)', (select token from tokens where name = 'Rae')));

-- Blocks and a deleted account (after the tags).
insert into public.blocks (blocker_id, blocked_id) values
  (pg_temp.u(601), pg_temp.u(606)),
  (pg_temp.u(607), pg_temp.u(601));
delete from auth.users where id = pg_temp.u(608);

do $$ begin
  perform pg_temp.own_as('me',       601, 601);
  perform pg_temp.own_as('dante/me', 602, 601);
  perform pg_temp.own_as('me/dante', 601, 602);
  perform pg_temp.own_as('me/null',  601, null);
  perform pg_temp.own_as('nobody',   null, 601);
end $$;

create temp table refused (fn text primary key, out text) on commit drop;
insert into refused values
  ('anon', pg_temp.act(null, format('select public.own_people(%L)::text', pg_temp.u(601)), 'anon')),
  ('helper', pg_temp.act(pg_temp.u(601), 'select count(*)::text from lore_private.person_names(''Sam'')')),
  ('circle', pg_temp.act(pg_temp.u(602), format('select public.circle(%L)::text', pg_temp.u(601))));


-- 0. Shape and grants -------------------------------------------------------------------------
select ok((select p.prosecdef and p.provolatile = 's' and 'search_path=public' = any(p.proconfig)
           from pg_proc p where p.oid = 'public.own_people(uuid)'::regprocedure),
          '0: own_people is SECURITY DEFINER, STABLE, search_path = public');
select ok(has_function_privilege('authenticated', 'public.own_people(uuid)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.own_people(uuid)', 'EXECUTE'),
          '0: authenticated can execute it, anon cannot');
select is((select out from refused where fn = 'anon'), 'ERROR 42501', '0: an anon call is refused');
select is((select out from refused where fn = 'helper'), 'ERROR 42501', '0: the lore_private helpers are not callable');
select is((select array(select jsonb_object_keys(j) order by 1) from got where call = 'me'),
          array['lore', 'not_on_lore', 'user_id'], '0: top-level keys');
select is((select array(select jsonb_object_keys(pg_temp.lore('me', 602)) order by 1)),
          array['avatar_url', 'display_name', 'i_follow', 'is_private', 'last_night_at', 'last_night_title',
                'nights_together', 'user_id', 'username'],
          '0: lore keys');
select is((select array(select jsonb_object_keys(pg_temp.named('me', 'Jo')) order by 1)),
          array['can_resend', 'invite_night_id', 'invite_token', 'last_night_at', 'name', 'nights_together'],
          '0: not_on_lore keys');

-- 1. The split matches LoreCore personNames() ------------------------------------------------
select is(pg_temp.split('Sam, Nia and Maya'), array['Sam', 'Nia', 'Maya'], '1: "Sam, Nia and Maya"');
select is(pg_temp.split('Mom & Dad'), array['Mom', 'Dad'], '1: "Mom & Dad"');
select is(pg_temp.split('the crew'), array['the crew'], '1: "the crew" stays whole');
select is(pg_temp.split('Anderson'), array['Anderson'], '1: "and" inside a name is not a join');
select is(pg_temp.split('  '), '{}'::text[], '1: blank: no names');
select is(pg_temp.split('Sam AND Nia And Jo'), array['Sam', 'Nia', 'Jo'], '1: AND and And join too');
select is(pg_temp.split(E'  Sam   and\tNia  '), array['Sam', 'Nia'], '1: whitespace collapses before the split');
select is(pg_temp.split('Sam and'), array['Sam'], '1: a trailing "and" leaves one name');
select is(pg_temp.split('Sam,,Nia , '), array['Sam', 'Nia'], '1: empty pieces are dropped');
select ok(not lore_private.is_person_name('2 more') and not lore_private.is_person_name('42')
          and not lore_private.is_person_name(repeat('x', 41)) and lore_private.is_person_name('Dante'),
          '1: "2 more", no letters and over 40 characters are not names');

-- 2. Lore accounts --------------------------------------------------------------------------------
select is((select out from claimed), 'claimed', '2: setup: rae claimed the "Rae" invite');
select is(pg_temp.lore_ids('me'), array[602, 611, 612, 603, 604, 613],
          '2: dante (2), then pf and lu, nia, rae, mx (1 each, newest first)');
select is((pg_temp.lore('me', 602) ->> 'nights_together')::int, 2,
          '2: dante: n1, his own night with me; his Rank it too copy of n1 is the same night out');
select is(pg_temp.lore('me', 602) ->> 'last_night_at', to_char(current_date - 5, 'YYYY-MM-DD'), '2: last_night_at');
select is((pg_temp.lore('me', 603) ->> 'nights_together')::int, 1, '2: one night is enough on your own view');
select ok(pg_temp.lore('me', 604) is not null, '2: a claimed invite is an account under lore');
select ok(pg_temp.lore('me', 605) is null, '2: someone else''s private night tagging me doesn''t count');
select ok(pg_temp.lore('me', 609) is null,
          '2: a private account I don''t follow, whose night tags me, is left out');
select ok(pg_temp.lore('me', 610) is null,
          '2: someone only on a private account''s night I can''t read is left out');
select ok((select position(pg_temp.u(609)::text in raw) = 0 and position(pg_temp.u(610)::text in raw) = 0
           from got where call = 'me'),
          '2: neither id appears anywhere in the JSON');
select ok(pg_temp.lore('me', 611) is not null and pg_temp.lore('me', 612) is not null,
          '2: a private account I follow: its night counts, and so do the others on it');
select ok(pg_temp.lore('me', 606) is null, '2: someone I blocked is left out');
select ok(pg_temp.lore('me', 607) is null, '2: someone who blocked me is left out');
select ok(pg_temp.lore('me', 608) is null, '2: a deleted account is left out');
select ok(pg_temp.lore('me', 601) is null, '2: never me');

-- 2b. The lock and the card's last night ---------------------------------------------------------
select ok((pg_temp.lore('me', 611) ->> 'is_private')::boolean and (pg_temp.lore('me', 613) ->> 'is_private')::boolean,
          '2b: is_private: pf and mx are private accounts');
select ok(not (pg_temp.lore('me', 603) ->> 'is_private')::boolean,
          '2b: is_private: nia is not');
select ok((pg_temp.lore('me', 611) ->> 'i_follow')::boolean,
          '2b: i_follow: me follows pf (so pf is not locked)');
select ok(not (pg_temp.lore('me', 613) ->> 'i_follow')::boolean and not (pg_temp.lore('me', 603) ->> 'i_follow')::boolean,
          '2b: i_follow: me doesn''t follow mx or nia');
select is(pg_temp.lore('me', 603) ->> 'last_night_title', 'WV Holiday Bar Crawl n4',
          '2b: last_night_title: nia''s newest night with me, which me can read');
select ok(pg_temp.lore('me', 613) -> 'last_night_title' = 'null'::jsonb
          and pg_temp.lore('me', 613) ->> 'last_night_at' = to_char(current_date - 20, 'YYYY-MM-DD'),
          '2b: last_night_title: null for mx: the night me can read has no title, and mx1 (newer) is unreadable');
select ok((select position('WV Holiday Bar Crawl mx1' in raw) = 0 and position('WV Holiday Bar Crawl pz1' in raw) = 0
           from got where call = 'me'),
          '2b: an unreadable night''s title appears nowhere in the JSON');

-- 3. Not on Lore ----------------------------------------------------------------------------------
select is(pg_temp.names('me'), array['Maya', 'theo', 'the crew', 'Anderson', 'Jo'],
          '3: typed and invited names, deduped, most nights first, then newest');
select is((pg_temp.named('me', 'Maya') ->> 'nights_together')::int, 2,
          '3: Maya: typed on n1 (and invited there) and on the private n2: 2 nights');
select is((pg_temp.named('me', 'theo') ->> 'nights_together')::int, 2,
          '3: Theo and theo are one person, spelled as on the newest night');
select ok(pg_temp.named('me', 'Dante') is null, '3: a typed name that is a tagged account''s name on that night is the account');
select ok(pg_temp.named('me', 'nia_b') is null, '3: the same with a blank display name (the username)');
select ok(pg_temp.named('me', '2 more') is null, '3: "2 more" is not a person');
select ok(pg_temp.named('me', 'Rae') is null, '3: a claimed invite''s name is not a not-on-Lore person any more');
select ok(pg_temp.named('me', 'Kai') is null, '3: an expired invite with no typed name is gone');
select ok(pg_temp.named('me', 'Zed Block') is null,
          '3: a blocked person''s name never comes back as a typed name');
select is(pg_temp.named('me', 'Jo') - 'invite_token',
          jsonb_build_object('name', 'Jo', 'nights_together', 1,
                             'last_night_at', to_char(current_date - 10, 'YYYY-MM-DD'),
                             'can_resend', true, 'invite_night_id', pg_temp.nid('n5')),
          '3: an invite-only name: 1 night, can be re-sent from its night');
select is(pg_temp.named('me', 'Jo') ->> 'invite_token', (select token from tokens where name = 'Jo'),
          '3: invite_token is the live invite''s token');
select ok((pg_temp.named('me', 'Maya') ->> 'can_resend')::boolean
          and not (pg_temp.named('me', 'theo') ->> 'can_resend')::boolean
          and pg_temp.named('me', 'theo') -> 'invite_token' = 'null'::jsonb,
          '3: typed with a live invite can be re-sent; typed only can''t');

-- 4. Only the owner ------------------------------------------------------------------------------
select ok((select j is null and raw is null from got where call = 'dante/me'),
          '4: someone else asking for my people gets null');
select ok((select j is null and raw is null from got where call = 'me/dante')
          and (select j is null and raw is null from got where call = 'me/null')
          and (select j is null and raw is null from got where call = 'nobody'),
          '4: my own call for someone else, a null id, and nobody signed in: null');
select ok((select position('Maya' in out) = 0 and position('Anderson' in out) = 0 and position('Jo"' in out) = 0
           from refused where fn = 'circle'),
          '4: a friend''s circle() of me never carries typed or invited names');

select * from finish();

rollback;
