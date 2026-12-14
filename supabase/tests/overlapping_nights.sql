-- supabase/tests/overlapping_nights.sql
--
-- pgTAP tests for supabase/migrations/20261212210000_overlapping_nights.sql:
-- shared_night, add_stop_to_my_night, link_my_night, set_stop_people, private
-- places, the linked_group_id guard, the Rank it too backfill, and (Dec 13) the
-- auto_link_nights setting and leave_shared_night, and (Dec 13, Ben's review) section 15:
-- link_my_night never links a private account the caller doesn't follow, or anyone across
-- a block, and set_stop_people never names a linked owner the caller can't see.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after
-- every file in supabase/migrations is applied there (with #201's
-- 20261212200000_engagement_core.sql before this one):
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/overlapping_nights.sql
--     or  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/overlapping_nights.sql
-- One transaction ending in ROLLBACK: nothing it inserts survives.
--
-- The night (Sat 2026-12-12), as in the mockups:
--   Sam's night  SN (public, Sam's #1): Dante 8:30 PM, Bar Pisellino 10:15 PM,
--                Le Bain 11:20 PM, Joe's Pizza 12:50 AM.
--                Tags by Sam: Ben at Dante and Pisellino; Rae at Pisellino and
--                Le Bain; Xan at Dante; Quinn (private account) at Pisellino;
--                Mo on the whole night.
--   Rae's night  RN (public, Rae's #2): Lucien 7 PM with Dana (Rae's other
--                group), Pisellino 10:40 PM and Le Bain 11:20 PM (linked to
--                Sam's), Pacha 1:15 AM with Maya.
--   Ben's night  BN (public, rank 8: outside his top 5): Dante and Pisellino
--                (linked to Sam's), then Bar Nine 1 AM with Nia.
--   Pia's night  PN (private): Pisellino, linked. Pia shows only as anonymous.
--   Kemi's night KN (public): "Kemi's place", a private place in Bed-Stuy;
--                Rae tagged there. Finn follows Kemi and Sam, tagged nowhere.
--   Lou (Rae's mutual follow) and Nia (stranger to Rae) each log Pacha; only
--   Lou's links. Xan blocks Rae.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(102);

-- People ---------------------------------------------------------------------------------
insert into auth.users (id, email)
select ('00000000-0000-4000-a000-000000000' || x)::uuid, 'ovl' || x || '@test.local'
from unnest(array['701','702','703','704','705','706','707','708','709','70a','70b','70c','70d']) x
on conflict (id) do nothing;

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'OVERLAP-TEST'
from auth.users u
where u.email like 'ovl%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-000000000701', 'ovl_rae',   'Rae'),
  ('00000000-0000-4000-a000-000000000702', 'ovl_sam',   'Sam'),
  ('00000000-0000-4000-a000-000000000703', 'ovl_ben',   'Ben'),
  ('00000000-0000-4000-a000-000000000704', 'ovl_maya',  'Maya'),
  ('00000000-0000-4000-a000-000000000705', 'ovl_dana',  'Dana'),
  ('00000000-0000-4000-a000-000000000706', 'ovl_pia',   'Pia'),
  ('00000000-0000-4000-a000-000000000707', 'ovl_kemi',  'Kemi'),
  ('00000000-0000-4000-a000-000000000708', 'ovl_finn',  'Finn'),
  ('00000000-0000-4000-a000-000000000709', 'ovl_xan',   'Xan'),
  ('00000000-0000-4000-a000-00000000070a', 'ovl_quinn', 'Quinn'),
  ('00000000-0000-4000-a000-00000000070b', 'ovl_lou',   'Lou'),
  ('00000000-0000-4000-a000-00000000070c', 'ovl_nia',   'Nia'),
  ('00000000-0000-4000-a000-00000000070d', 'ovl_mo',    'Mo')
  on conflict (id) do nothing;

-- Who follows whom (follower, following).
insert into public.follows (follower_id, following_id)
select ('00000000-0000-4000-a000-000000000' || f)::uuid, ('00000000-0000-4000-a000-000000000' || t)::uuid
from (values ('701','702'), ('702','701'), ('701','703'), ('703','702'), ('702','703'),
             ('701','704'), ('705','701'), ('708','702'), ('708','707'), ('701','707'),
             ('701','70b'), ('70b','701'), ('70d','702'), ('709','702')) v(f, t)
on conflict do nothing;
update public.users set is_private = true where id = '00000000-0000-4000-a000-00000000070a';

-- Nights ---------------------------------------------------------------------------------
insert into public.nights (id, user_id, title, person, date, bucket, rank_index, visibility, created_at) values
  ('00000000-0000-4000-b000-000000000701', '00000000-0000-4000-a000-000000000702', 'Saturday, again', '', '2026-12-12', 'loved', 0, 'public',  now() - interval '9 hours'),
  ('00000000-0000-4000-b000-000000000702', '00000000-0000-4000-a000-000000000701', 'Mom, then Pacha',  '', '2026-12-12', 'loved', 1, 'public',  now() - interval '8 hours'),
  ('00000000-0000-4000-b000-000000000703', '00000000-0000-4000-a000-000000000703', 'Ben night',       '', '2026-12-12', 'fine',  7, 'public',  now() - interval '7 hours'),
  ('00000000-0000-4000-b000-000000000704', '00000000-0000-4000-a000-000000000706', 'Pia night',       '', '2026-12-12', 'fine',  0, 'private', now() - interval '6 hours'),
  ('00000000-0000-4000-b000-000000000705', '00000000-0000-4000-a000-000000000707', 'Kemi''s 30th',    '', '2026-11-28', 'loved', 0, 'public',  now() - interval '5 hours'),
  ('00000000-0000-4000-b000-000000000706', '00000000-0000-4000-a000-00000000070b', 'Lou night',       '', '2026-12-12', null,   null, 'public', now() - interval '4 hours'),
  ('00000000-0000-4000-b000-000000000707', '00000000-0000-4000-a000-00000000070c', 'Nia night',       '', '2026-12-12', null,   null, 'public', now() - interval '4 hours');

-- Stops. Coordinates are made up; linked stops share name and coordinates.
insert into public.stops (id, night_id, name, category, area, sort_order, time_minutes, latitude, longitude, place_kind, linked_group_id) values
  -- Sam
  ('00000000-0000-4000-c000-000000000701', '00000000-0000-4000-b000-000000000701', 'Dante',         'Drinks', 'West Village', 0, 1230, 40.73001, -74.00201, 'venue', '00000000-0000-4000-c000-000000000701'),
  ('00000000-0000-4000-c000-000000000702', '00000000-0000-4000-b000-000000000701', 'Bar Pisellino', 'Drinks', 'West Village', 1, 1335, 40.73101, -74.00301, 'venue', '00000000-0000-4000-c000-000000000702'),
  ('00000000-0000-4000-c000-000000000703', '00000000-0000-4000-b000-000000000701', 'Le Bain',       'Drinks', 'Meatpacking',  2, 1400, 40.74101, -74.00801, 'venue', '00000000-0000-4000-c000-000000000703'),
  ('00000000-0000-4000-c000-000000000704', '00000000-0000-4000-b000-000000000701', 'Joe''s Pizza',  'Dinner', 'West Village', 3,   50, 40.73051, -74.00251, 'venue', null),
  -- Rae
  ('00000000-0000-4000-c000-000000000711', '00000000-0000-4000-b000-000000000702', 'Lucien',        'Dinner', 'East Village', 0, 1140, 40.72301, -73.98801, 'venue', null),
  ('00000000-0000-4000-c000-000000000712', '00000000-0000-4000-b000-000000000702', 'Bar Pisellino', 'Drinks', 'West Village', 1, 1360, 40.73101, -74.00301, 'venue', '00000000-0000-4000-c000-000000000702'),
  ('00000000-0000-4000-c000-000000000713', '00000000-0000-4000-b000-000000000702', 'Le Bain',       'Drinks', 'Meatpacking',  2, 1400, 40.74101, -74.00801, 'venue', '00000000-0000-4000-c000-000000000703'),
  ('00000000-0000-4000-c000-000000000714', '00000000-0000-4000-b000-000000000702', 'Pacha',         'Club',   'Hell''s Kitchen', 3, 75, 40.76901, -73.99601, 'venue', null),
  -- Ben
  ('00000000-0000-4000-c000-000000000721', '00000000-0000-4000-b000-000000000703', 'Dante',         'Drinks', 'West Village', 0, 1230, 40.73001, -74.00201, 'venue', '00000000-0000-4000-c000-000000000701'),
  ('00000000-0000-4000-c000-000000000722', '00000000-0000-4000-b000-000000000703', 'Bar Pisellino', 'Drinks', 'West Village', 1, 1335, 40.73101, -74.00301, 'venue', '00000000-0000-4000-c000-000000000702'),
  ('00000000-0000-4000-c000-000000000723', '00000000-0000-4000-b000-000000000703', 'Bar Nine',      'Drinks', 'Hell''s Kitchen', 2, 60, 40.76001, -73.99001, 'venue', null),
  -- Pia (private night)
  ('00000000-0000-4000-c000-000000000731', '00000000-0000-4000-b000-000000000704', 'Bar Pisellino', 'Drinks', 'West Village', 0, 1335, 40.73101, -74.00301, 'venue', '00000000-0000-4000-c000-000000000702'),
  -- Kemi (private place: no coordinates)
  ('00000000-0000-4000-c000-000000000741', '00000000-0000-4000-b000-000000000705', 'Kemi''s place', 'Other',  'Bed-Stuy',     0, 1260, null, null, 'private', null),
  -- Lou and Nia: Pacha at about the same time as Rae; Lou's Le Bain is 190 minutes off
  ('00000000-0000-4000-c000-000000000751', '00000000-0000-4000-b000-000000000706', 'Pacha',         'Club',   'Hell''s Kitchen', 0, 100, 40.76901, -73.99601, 'venue', null),
  ('00000000-0000-4000-c000-000000000752', '00000000-0000-4000-b000-000000000706', 'Le Bain',       'Drinks', 'Meatpacking',  1,  150, 40.74101, -74.00801, 'venue', null),
  ('00000000-0000-4000-c000-000000000761', '00000000-0000-4000-b000-000000000707', 'Pacha',         'Club',   'Hell''s Kitchen', 0,  80, 40.76901, -73.99601, 'venue', null);

-- Tags (before the blocks: the block guard refuses a tag across a block).
insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id)
select ('00000000-0000-4000-b000-000000000' || n)::uuid, ('00000000-0000-4000-a000-000000000' || u)::uuid,
       ('00000000-0000-4000-a000-000000000' || b)::uuid,
       case when s is null then null else ('00000000-0000-4000-c000-000000000' || s)::uuid end
from (values
  ('701', '703', '702', '701'), ('701', '703', '702', '702'),            -- Ben: Dante, Pisellino
  ('701', '701', '702', '702'), ('701', '701', '702', '703'),            -- Rae: Pisellino, Le Bain
  ('701', '709', '702', '701'),                                          -- Xan: Dante
  ('701', '70a', '702', '702'),                                          -- Quinn: Pisellino
  ('701', '70d', '702', null),                                           -- Mo: whole night
  ('702', '705', '701', '711'),                                          -- Dana: Lucien
  ('702', '704', '701', '714'),                                          -- Maya: Pacha
  ('703', '70c', '703', '723'),                                          -- Nia: Bar Nine (Ben's night)
  ('705', '701', '707', '741'),                                         -- Rae: Kemi's place
  ('704', '701', '706', '731')                                           -- Rae: Pia's (private) Pisellino
) v(n, u, b, s);

insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-000000000709', '00000000-0000-4000-a000-000000000701');  -- Xan blocks Rae

-- Results of each call, read back as postgres.
create temp table sn (who text primary key, j jsonb) on commit drop;
grant all on sn to authenticated;

-- 1. Grants and shape -------------------------------------------------------------------------
select ok(not has_function_privilege('anon', 'public.shared_night(uuid)', 'EXECUTE')
          and has_function_privilege('authenticated', 'public.shared_night(uuid)', 'EXECUTE'),
          'shared_night: authenticated only');
select ok(not has_function_privilege('anon', 'public.add_stop_to_my_night(uuid, uuid)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.link_my_night(uuid)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.set_stop_people(uuid, uuid[])', 'EXECUTE'),
          'write RPCs: anon can''t execute');
select ok(not has_column_privilege('authenticated', 'public.stops', 'linked_group_id', 'UPDATE'),
          'authenticated can''t update stops.linked_group_id');
select is((select count(*)::int from public.stops where id::text like '00000000-0000-4000-c000-000000000%' and place_kind = 'venue'), 15,
          'place_kind defaults to venue');

-- 2. The calls ----------------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000701","role":"authenticated"}';
insert into sn values ('rae/rn', public.shared_night('00000000-0000-4000-b000-000000000702'));
insert into sn values ('rae/kn', public.shared_night('00000000-0000-4000-b000-000000000705'));
insert into sn values ('rae/nia', public.shared_night('00000000-0000-4000-b000-000000000707'));
insert into sn values ('rae/missing', public.shared_night('00000000-0000-4000-b000-0000000007ff'));
insert into sn values ('rae/kemi-stop-rows', to_jsonb((select count(*) from public.stops where id = '00000000-0000-4000-c000-000000000741')));
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000702","role":"authenticated"}';
insert into sn values ('sam/rn', public.shared_night('00000000-0000-4000-b000-000000000702'));
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000705","role":"authenticated"}';
insert into sn values ('dana/rn', public.shared_night('00000000-0000-4000-b000-000000000702'));
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000708","role":"authenticated"}';
insert into sn values ('finn/sn', public.shared_night('00000000-0000-4000-b000-000000000701'));
insert into sn values ('finn/kn', public.shared_night('00000000-0000-4000-b000-000000000705'));
insert into sn values ('finn/kemi-stop-rows', to_jsonb((select count(*) from public.stops where id = '00000000-0000-4000-c000-000000000741')));
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000709","role":"authenticated"}';
insert into sn values ('xan/sn', public.shared_night('00000000-0000-4000-b000-000000000701'));
insert into sn values ('xan/rn', public.shared_night('00000000-0000-4000-b000-000000000702'));
reset role;

create function pg_temp.names(p_who text) returns text[] language sql as $$
  select coalesce(array_agg(coalesce(e->>'name', '(hidden) ' || (e->>'area')) order by o), '{}')
  from sn, jsonb_array_elements(sn.j->'stops') with ordinality x(e, o) where sn.who = p_who $$;
create function pg_temp.people(p_who text) returns text[] language sql as $$
  select coalesce(array_agg(coalesce(u.display_name, 'anonymous') order by o), '{}')
  from sn cross join jsonb_array_elements(sn.j->'people') with ordinality x(e, o)
  left join public.users u on u.id = (e->>'user_id')::uuid
  where sn.who = p_who $$;
create function pg_temp.person(p_who text, p_name text) returns jsonb language sql as $$
  select e from sn, jsonb_array_elements(sn.j->'people') e
  join public.users u on u.id = (e->>'user_id')::uuid
  where sn.who = p_who and u.display_name = p_name $$;
create function pg_temp.lane(p_who text, p_name text) returns text[] language sql as $$
  select array_agg(st->>'name' order by o)
  from sn, jsonb_array_elements(sn.j->'lanes') l, jsonb_array_elements_text(l->'stops') with ordinality k(key, o),
       jsonb_array_elements(sn.j->'stops') st
  where sn.who = p_who and st->>'id' = k.key
    and (l->>'user_id')::uuid = (select id from public.users where display_name = p_name and username like 'ovl_%') $$;

-- 3. The owner sees their whole night and their friends' runs with them -----------------------
select is(pg_temp.names('rae/rn'),
          array['Lucien', 'Dante', 'Bar Pisellino', 'Le Bain', 'Joe''s Pizza', 'Pacha'],
          'Rae''s view: her four stops plus Sam''s Dante and Joe''s Pizza, in time order');
select ok(not ('Bar Nine' = any(pg_temp.names('rae/rn'))),
          'two groups: Ben''s later stop with Nia (who shares nothing with Rae) is not shown');
select is(pg_temp.people('rae/rn'),
          array['Rae', 'Mo', 'Sam', 'Ben', 'Dana', 'Maya', 'anonymous'],
          'people: Rae first, then by stops shared with her; Pia only as anonymous');
select ok(not (pg_temp.people('rae/rn') && array['Xan', 'Quinn', 'Nia', 'Pia']),
          'no Xan (blocked Rae), Quinn (private account Rae doesn''t follow), Nia (other group) or Pia (private night)');
select ok(position('00000000-0000-4000-a000-000000000706' in (select j::text from sn where who = 'rae/rn')) = 0
          and position('ovl_pia' in (select j::text from sn where who = 'rae/rn')) = 0
          and position('00000000-0000-4000-b000-000000000704' in (select j::text from sn where who = 'rae/rn')) = 0
          and position('00000000-0000-4000-c000-000000000731' in (select j::text from sn where who = 'rae/rn')) = 0,
          'private copy: no id, username, night or stop of Pia''s anywhere in the result');
select is((select e from sn, jsonb_array_elements(j->'people') e where who = 'rae/rn' and (e->>'is_private')::boolean),
          '{"user_id": null, "name": null, "username": null, "avatar_url": null, "is_me": false, "night_id": null, "has_own_night": false, "rank_position": null, "ranked": false, "ranked_count": null, "is_private": true}'::jsonb,
          'the anonymous entry carries nothing but the flag');
select ok(not exists (select 1 from sn, jsonb_array_elements(j->'lanes') l where who = 'rae/rn' and l->>'user_id' is null),
          'the anonymous person has no lane');
select is(pg_temp.lane('rae/rn', 'Rae'), array['Lucien', 'Bar Pisellino', 'Le Bain', 'Pacha'], 'Rae''s lane');
select is(pg_temp.lane('rae/rn', 'Sam'), array['Dante', 'Bar Pisellino', 'Le Bain', 'Joe''s Pizza'], 'Sam''s lane');
select is(pg_temp.lane('rae/rn', 'Ben'), array['Dante', 'Bar Pisellino'], 'Ben''s lane stops before his other group');
select is((select j->>'title' from sn where who = 'rae/rn'), 'Mom, then Pacha', 'the owner gets her own title');
select is((select (j->>'partial')::boolean from sn where who = 'rae/rn'), false, 'the owner is not partial');
select is((select e->'people' from sn, jsonb_array_elements(j->'stops') e where who = 'rae/rn' and e->>'name' = 'Bar Pisellino'),
          (select jsonb_agg(id order by array_position(array['Rae','Mo','Sam','Ben'], display_name))
           from public.users where display_name in ('Rae','Ben','Sam','Mo') and username like 'ovl_%'),
          'people at Pisellino (people order): Rae, Mo by his whole-night tag, Sam, Ben by his whole-night tag (no Quinn, no Pia)');
select is((select e->'people' from sn, jsonb_array_elements(j->'stops') e where who = 'rae/rn' and e->>'name' = 'Lucien'),
          (select jsonb_agg(id order by display_name desc) from public.users where display_name in ('Rae','Dana') and username like 'ovl_%'),
          'per-stop people: only Rae and Dana at Lucien');

-- 4. Top-5 rule ------------------------------------------------------------------------------------
select is((pg_temp.person('rae/rn', 'Sam')->>'rank_position')::int, 1, 'Sam''s #1 shows');
select is(pg_temp.person('rae/rn', 'Ben')->'rank_position', 'null'::jsonb, 'Ben''s rank 8 is outside his top 5: no position');
select is((pg_temp.person('rae/rn', 'Ben')->>'ranked')::boolean, true, '... but ranked = true');
select is((pg_temp.person('rae/rn', 'Maya')->>'ranked')::boolean, false, 'Maya has no night: ranked = false');
select is((pg_temp.person('rae/rn', 'Rae')->>'rank_position')::int, 2, 'the caller''s own position');
select is((pg_temp.person('rae/rn', 'Rae')->>'is_me')::boolean, true, 'is_me on the caller');
select is((pg_temp.person('rae/rn', 'Rae')->>'ranked_count')::int, 1, 'ranked_count: the caller''s own');
select is(pg_temp.person('rae/rn', 'Sam')->'ranked_count', 'null'::jsonb, '... never someone else''s');
select is(pg_temp.person('rae/rn', 'Maya')->>'name', 'Maya', 'name: display name');
select is((pg_temp.person('rae/rn', 'Maya')->>'has_own_night')::boolean, false, 'has_own_night: Maya was only tagged');

-- 5. Two groups: Sam and Dana see only their part of Rae's night ------------------------------------
select is(pg_temp.names('sam/rn'), array['Dante', 'Bar Pisellino', 'Le Bain', 'Joe''s Pizza'],
          'Sam sees his own night and the Rae stops he shared: no Lucien, no Pacha');
select ok(not (pg_temp.people('sam/rn') && array['Dana', 'Maya']), 'Sam never sees Dana or Maya');
select is((select (j->>'partial')::boolean from sn where who = 'sam/rn'), true, 'Sam is a partial viewer');
select is((select j->>'title' from sn where who = 'sam/rn'), 'Bar Pisellino, then Le Bain',
          'partial viewer gets an auto title from the stops they see, not Rae''s title');
select is(pg_temp.names('dana/rn'), array['Lucien'], 'Dana sees only Lucien');
select is(pg_temp.people('dana/rn'), array['Dana', 'Rae'], 'Dana sees only Rae (no Sam, Ben, Maya)');
select is((select j->>'title' from sn where who = 'dana/rn'), 'Lucien', 'Dana''s auto title');

-- 6. A follower who wasn't there sees the night whole -------------------------------------------------
select is(pg_temp.names('finn/sn'), array['Dante', 'Bar Pisellino', 'Le Bain', 'Joe''s Pizza'],
          'Finn (follows Sam, tagged nowhere) sees Sam''s night whole');
select is((select j->>'title' from sn where who = 'finn/sn'), 'Saturday, again', '... with Sam''s title');

-- 7. Blocks ----------------------------------------------------------------------------------------
select is((select j from sn where who = 'xan/rn'), null::jsonb, 'Xan blocked Rae: Rae''s night is null for Xan');
select ok(position('00000000-0000-4000-a000-000000000701' in (select j::text from sn where who = 'xan/sn')) = 0,
          'Xan''s view of Sam''s night never names Rae');
select ok('Dante' = any(pg_temp.names('xan/sn')), 'Xan still sees the stop he was tagged at');
select is((select j from sn where who = 'rae/nia'), null::jsonb, 'a night Rae can''t read is null');
select is((select j from sn where who = 'rae/missing'), null::jsonb, 'a missing night is null (same answer)');

-- 8. Private places ---------------------------------------------------------------------------------
select is((select j::int from sn where who = 'finn/kemi-stop-rows'), 0, 'Finn (not there) can''t read the private place row');
select is((select j::int from sn where who = 'rae/kemi-stop-rows'), 1, 'Rae (tagged there) can');
select is((select e from sn, jsonb_array_elements(j->'stops') e where who = 'finn/kn') - 'id' - 'stop_id' - 'people' - 'added_by' - 'add_source_stop_id' - 'mine' - 'category' - 'subtype' - 'time_minutes',
          '{"name": null, "area": "Bed-Stuy", "latitude": null, "longitude": null, "place_kind": "private"}'::jsonb,
          'shared_night for Finn: no name, no coordinates, the neighborhood only');
select is((select e->>'name' from sn, jsonb_array_elements(j->'stops') e where who = 'rae/kn'), 'Kemi''s place',
          'shared_night for Rae: the name');
select throws_ok($$insert into public.stops (night_id, name, category, place_kind, latitude, longitude)
                   values ('00000000-0000-4000-b000-000000000705', 'Home', 'Other', 'private', 40.7, -73.9)$$,
                 '23514', null, 'a private place can''t store coordinates');

-- 9. linked_group_id can't be written by the app -------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000701","role":"authenticated"}';
select throws_ok($$insert into public.stops (night_id, name, category, linked_group_id)
                   values ('00000000-0000-4000-b000-000000000702', 'Sneaky', 'Drinks', '00000000-0000-4000-c000-000000000702')$$,
                 '42501', null, 'the app can''t insert a stop into someone''s link group');
select lives_ok($$insert into public.stops (night_id, name, category)
                  values ('00000000-0000-4000-b000-000000000702', 'Plain', 'Drinks')$$,
                'a normal insert still works');
-- The app role can't delete stops: clean up as postgres (Dec 13 fix: the cleanup ran as
-- authenticated, deleted nothing, and the extra stop leaked into section 12).
reset role;
delete from public.stops where night_id = '00000000-0000-4000-b000-000000000702' and name = 'Plain';
set local role authenticated;

-- 10. add_stop_to_my_night ------------------------------------------------------------------------------
select throws_ok($$select * from public.add_stop_to_my_night('00000000-0000-4000-c000-000000000704')$$,
                 '42501', null, 'Rae wasn''t at Joe''s Pizza: refused');
select throws_ok($$select * from public.add_stop_to_my_night('00000000-0000-4000-c000-000000000731')$$,
                 '42501', null, 'a stop on someone''s private night, even tagged there: refused');
select throws_ok($$select * from public.add_stop_to_my_night('00000000-0000-4000-c000-000000000712')$$,
                 '42501', null, 'your own stop: refused');
select is((select row(a.night_id, a.stop_id, a.date, a.night_created, a.stop_created)::text
           from public.add_stop_to_my_night('00000000-0000-4000-c000-000000000702') a),
          row('00000000-0000-4000-b000-000000000702'::uuid, '00000000-0000-4000-c000-000000000712'::uuid, '2026-12-12', false, false)::text,
          'already linked: Rae''s own Pisellino comes back, nothing written');
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000070d","role":"authenticated"}';
create temp table mo_add on commit drop as
  select 1 as n, a.* from public.add_stop_to_my_night('00000000-0000-4000-c000-000000000702') a;
insert into mo_add select 2, a.* from public.add_stop_to_my_night('00000000-0000-4000-c000-000000000702') a;
insert into mo_add select 3, a.* from public.add_stop_to_my_night('00000000-0000-4000-c000-000000000703') a;
reset role;
select is((select row(night_created, stop_created)::text from mo_add where n = 1), '(t,t)',
          'Mo (whole-night tag, no night) adds Pisellino: night and stop created');
select is((select row(night_id, stop_id, date, night_created, stop_created)::text from mo_add where n = 2),
          (select row(night_id, stop_id, date, false, false)::text from mo_add where n = 1),
          'idempotent: the same call again returns the same night and stop, nothing created');
select is((select row(night_id = (select night_id from mo_add where n = 1), night_created, stop_created)::text from mo_add where n = 3),
          '(t,f,t)', 'a second stop goes on the same night');
select is((select count(*)::int from public.nights where user_id = '00000000-0000-4000-a000-00000000070d'), 1, 'Mo has one night');
select is((select row(n.date, n.tagged_from_night_id, n.visibility, n.rank_index is null)::text
           from public.nights n where n.user_id = '00000000-0000-4000-a000-00000000070d'),
          row('2026-12-12', '00000000-0000-4000-b000-000000000701'::uuid, 'public', true)::text,
          'the new night: same date, tagged_from_night_id = Sam''s night (compare_night keeps working), unranked');
select is((select row(s.name, s.time_minutes, s.latitude, s.linked_group_id, s.bucket)::text
           from public.stops s where s.id = (select stop_id from mo_add where n = 1)),
          row('Bar Pisellino', 1335, 40.73101::double precision, '00000000-0000-4000-c000-000000000702'::uuid, null::text)::text,
          'the copy: place, time and coordinates, in Sam''s group, no rank');
insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-000000000702', '00000000-0000-4000-a000-00000000070d');  -- Sam blocks Mo
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000070d","role":"authenticated"}';
select throws_ok($$select * from public.add_stop_to_my_night('00000000-0000-4000-c000-000000000701')$$,
                 '42501', null, 'after a block: refused');
reset role;

-- 11a. The automatic-linking setting (migration section 4b, Ben's pick Dec 13) ---------------------------------
-- Lou turns it off: Rae's save links nothing with him. Then Rae turns hers off: nothing either.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000070b","role":"authenticated"}';
update public.users set auto_link_nights = false where id = '00000000-0000-4000-a000-00000000070b';
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000701","role":"authenticated"}';
select is(public.link_my_night('00000000-0000-4000-b000-000000000702'), 0,
          'auto_link_nights off for Lou: Rae''s save doesn''t link her Pacha with his');
update public.users set auto_link_nights = false where id = '00000000-0000-4000-a000-000000000701';
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000070b","role":"authenticated"}';
update public.users set auto_link_nights = true where id = '00000000-0000-4000-a000-00000000070b';
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000701","role":"authenticated"}';
select is(public.link_my_night('00000000-0000-4000-b000-000000000702'), 0,
          'auto_link_nights off for Rae: her own save links nothing');
update public.users set auto_link_nights = true where id = '00000000-0000-4000-a000-000000000701';
-- Rae can't switch Lou's setting (RLS: own row only, so this updates nothing).
update public.users set auto_link_nights = false where id = '00000000-0000-4000-a000-00000000070b';
reset role;
select is((select auto_link_nights from public.users where id = '00000000-0000-4000-a000-00000000070b'), true,
          'auto_link_nights: only the owner can change it');
select is((select linked_group_id from public.stops where id = '00000000-0000-4000-c000-000000000714'), null,
          'auto_link_nights: nothing was linked while either side had it off');

-- 11. link_my_night ---------------------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000701","role":"authenticated"}';
select is(public.link_my_night('00000000-0000-4000-b000-000000000702'), 1,
          'link_my_night: one of Rae''s stops linked (Pacha, with Lou)');
select throws_ok($$select public.link_my_night('00000000-0000-4000-b000-000000000706')$$,
                 '42501', null, 'link_my_night on someone else''s night: refused');
reset role;
select is((select linked_group_id from public.stops where id = '00000000-0000-4000-c000-000000000714'),
          (select linked_group_id from public.stops where id = '00000000-0000-4000-c000-000000000751'),
          'Rae''s Pacha and Lou''s (mutual follows, 25 minutes apart) share a group');
select is((select linked_group_id from public.stops where id = '00000000-0000-4000-c000-000000000761'), null,
          'Nia''s Pacha (not a friend) is not linked');
select is((select linked_group_id from public.stops where id = '00000000-0000-4000-c000-000000000752'), null,
          'Lou''s Le Bain, 190 minutes off, is not linked');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-00000000070b","role":"authenticated"}';
select is(public.link_my_night('00000000-0000-4000-b000-000000000706'), 0, 'Lou''s run afterwards links nothing new');
reset role;

-- 12. set_stop_people -----------------------------------------------------------------------------------------
-- Lou also gets a whole-night tag on Rae's night (so he is at every stop).
insert into public.night_tags (night_id, tagged_user_id, tagged_by)
values ('00000000-0000-4000-b000-000000000702', '00000000-0000-4000-a000-00000000070b', '00000000-0000-4000-a000-000000000701');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000701","role":"authenticated"}';
select is(public.set_stop_people('00000000-0000-4000-c000-000000000711',
                                 array['00000000-0000-4000-a000-000000000705', '00000000-0000-4000-a000-000000000704']::uuid[]),
          array['00000000-0000-4000-a000-000000000704', '00000000-0000-4000-a000-000000000705']::uuid[],
          'Lucien: Dana stays, Maya added, Lou (whole night) taken off');
reset role;
select is((select array_agg(stop_id order by stop_id) from public.night_tags
           where night_id = '00000000-0000-4000-b000-000000000702' and tagged_user_id = '00000000-0000-4000-a000-00000000070b' and stop_id is not null),
          array['00000000-0000-4000-c000-000000000712', '00000000-0000-4000-c000-000000000713', '00000000-0000-4000-c000-000000000714']::uuid[],
          'Lou is now tagged at every other stop instead');
select is((select array_agg(stop_id order by stop_id) from public.night_tags
           where night_id = '00000000-0000-4000-b000-000000000702' and tagged_user_id = '00000000-0000-4000-a000-000000000704'),
          array['00000000-0000-4000-c000-000000000711', '00000000-0000-4000-c000-000000000714']::uuid[],
          'Maya: Lucien and Pacha');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000701","role":"authenticated"}';
select is(public.set_stop_people('00000000-0000-4000-c000-000000000714', array['00000000-0000-4000-a000-000000000704']::uuid[]),
          array['00000000-0000-4000-a000-000000000704']::uuid[],
          'Pacha: only Maya (Lou''s tag and Lou''s linked stop both go)');
reset role;
select ok((select linked_group_id from public.stops where id = '00000000-0000-4000-c000-000000000751')
            is distinct from (select linked_group_id from public.stops where id = '00000000-0000-4000-c000-000000000714')
          and (select linked_group_id from public.stops where id = '00000000-0000-4000-c000-000000000751') is not null,
          'Lou''s Pacha left the group and has one of its own (so link_my_night won''t relink it)');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000702","role":"authenticated"}';
select throws_ok($$select public.set_stop_people('00000000-0000-4000-c000-000000000711', '{}')$$,
                 '42501', null, 'set_stop_people on someone else''s stop: refused');
reset role;

-- 13. Rank it too backfill -------------------------------------------------------------------------------------
insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-000000000791', '00000000-0000-4000-a000-000000000702', 'Old', '', '2026-11-01', 'public'),
  ('00000000-0000-4000-b000-000000000792', '00000000-0000-4000-a000-000000000708', 'Old', '', '2026-11-01', 'public');
update public.nights set tagged_from_night_id = '00000000-0000-4000-b000-000000000791'
where id = '00000000-0000-4000-b000-000000000792';
insert into public.stops (id, night_id, name, category, sort_order, latitude, longitude) values
  ('00000000-0000-4000-c000-000000000791', '00000000-0000-4000-b000-000000000791', 'Dante',   'Drinks', 0, 40.73001, -74.00201),
  ('00000000-0000-4000-c000-000000000792', '00000000-0000-4000-b000-000000000791', 'Le Bain', 'Drinks', 1, 40.74101, -74.00801),
  ('00000000-0000-4000-c000-000000000793', '00000000-0000-4000-b000-000000000792', 'dante ',  'Drinks', 1, 40.73001, -74.00201),
  ('00000000-0000-4000-c000-000000000794', '00000000-0000-4000-b000-000000000792', 'Le Bain (rooftop)', 'Drinks', 1, null, null);
select is(lore_private.backfill_rank_it_too_links(), 2, 'backfill links both copy stops');
select is((select linked_group_id from public.stops where id = '00000000-0000-4000-c000-000000000793'),
          '00000000-0000-4000-c000-000000000791'::uuid, 'matched on place key first (even out of order)');
select is((select linked_group_id from public.stops where id = '00000000-0000-4000-c000-000000000794'),
          '00000000-0000-4000-c000-000000000792'::uuid, 'else on sort_order');
select is(lore_private.backfill_rank_it_too_links(), 0, 'backfill again changes nothing');

-- 13b. Leave (migration section 4b) --------------------------------------------------------------------------------
-- Rae's Pisellino and Le Bain are linked with Sam's (fixture). One tap on Leave unlinks her night.
select ok((select count(*) from public.stops where night_id = '00000000-0000-4000-b000-000000000702'
           and linked_group_id is not null) >= 2, 'leave fixture: Rae''s night has linked stops');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000701","role":"authenticated"}';
select throws_ok($$select public.leave_shared_night('00000000-0000-4000-b000-000000000701')$$,
                 '42501', null, 'leave_shared_night on someone else''s night: refused');
select cmp_ok(public.leave_shared_night('00000000-0000-4000-b000-000000000702'), '>=', 2,
              'leave_shared_night: returns how many of Rae''s stops it unlinked');
select throws_ok($$select * from lore_private.left_shared_nights$$, '42501', null,
                 'the app can''t read lore_private.left_shared_nights');
reset role;
select is((select count(*)::int from public.stops where night_id = '00000000-0000-4000-b000-000000000702'
           and linked_group_id is not null), 0, 'leave_shared_night: none of Rae''s stops is linked now');
select ok((select count(*) from public.stops where night_id = '00000000-0000-4000-b000-000000000701'
           and linked_group_id is not null) >= 1, 'leave_shared_night: Sam''s night keeps its own links');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000701","role":"authenticated"}';
select is(public.link_my_night('00000000-0000-4000-b000-000000000702'), 0,
          'after Leave, Rae''s next save links nothing');
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-000000000702","role":"authenticated"}';
select lives_ok($$select public.link_my_night('00000000-0000-4000-b000-000000000701')$$, 'Sam saves again');
reset role;
select is((select count(*)::int from public.stops where night_id = '00000000-0000-4000-b000-000000000702'
           and linked_group_id is not null), 0, 'after Leave, Sam''s save doesn''t link Rae''s night back');

-- 15. Security fixes (Ben's review, Dec 13) -------------------------------------------------------------------------
-- Before the fix, link_my_night read the stops of anyone tagged on the caller's night as its
-- owner, so tagging a private account you don't follow and saving told you (count 1,
-- linked_group_id set) whether they were at the same place at the same time.
--   Ava (7e1, public). Pri (7e2, private; Ava doesn't follow her). Pal (7e3, private; Ava
--   follows her). Bo (7e4, public; mutual follows with Ava, then blocks her).
--   Each pair logs the same bar within 10 minutes on its own date, and Ava tags the other.
insert into auth.users (id, email)
select ('00000000-0000-4000-a000-000000000' || x)::uuid, 'ovlsec' || x || '@test.local'
from unnest(array['7e1', '7e2', '7e3', '7e4']) x
on conflict (id) do nothing;
-- users_require_invite refuses a public.users row without an invites row for it.
insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'OVERLAP-TEST'
from auth.users u
where u.email like 'ovlsec%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);
insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-0000000007e1', 'ovl_ava', 'Ava'),
  ('00000000-0000-4000-a000-0000000007e2', 'ovl_pri', 'Pri'),
  ('00000000-0000-4000-a000-0000000007e3', 'ovl_pal', 'Pal'),
  ('00000000-0000-4000-a000-0000000007e4', 'ovl_bo',  'Bo')
  on conflict (id) do nothing;
update public.users set is_private = true
where id in ('00000000-0000-4000-a000-0000000007e2', '00000000-0000-4000-a000-0000000007e3');
insert into public.follows (follower_id, following_id) values
  ('00000000-0000-4000-a000-0000000007e1', '00000000-0000-4000-a000-0000000007e3'),   -- Ava follows Pal
  ('00000000-0000-4000-a000-0000000007e1', '00000000-0000-4000-a000-0000000007e4'),   -- Ava and Bo: mutual
  ('00000000-0000-4000-a000-0000000007e4', '00000000-0000-4000-a000-0000000007e1')
  on conflict do nothing;
insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-0000000007e1', '00000000-0000-4000-a000-0000000007e1', 'Ava 5th', '', '2026-12-05', 'public'),
  ('00000000-0000-4000-b000-0000000007e2', '00000000-0000-4000-a000-0000000007e2', 'Pri 5th', '', '2026-12-05', 'public'),
  ('00000000-0000-4000-b000-0000000007e3', '00000000-0000-4000-a000-0000000007e1', 'Ava 6th', '', '2026-12-06', 'public'),
  ('00000000-0000-4000-b000-0000000007e4', '00000000-0000-4000-a000-0000000007e3', 'Pal 6th', '', '2026-12-06', 'public'),
  ('00000000-0000-4000-b000-0000000007e5', '00000000-0000-4000-a000-0000000007e1', 'Ava 7th', '', '2026-12-07', 'public'),
  ('00000000-0000-4000-b000-0000000007e6', '00000000-0000-4000-a000-0000000007e4', 'Bo 7th',  '', '2026-12-07', 'public');
insert into public.stops (id, night_id, name, category, area, sort_order, time_minutes, latitude, longitude) values
  ('00000000-0000-4000-c000-0000000007e1', '00000000-0000-4000-b000-0000000007e1', 'Attaboy',     'Drinks', 'LES',      0, 1320, 40.71901, -73.99101),
  ('00000000-0000-4000-c000-0000000007e2', '00000000-0000-4000-b000-0000000007e2', 'Attaboy',     'Drinks', 'LES',      0, 1330, 40.71901, -73.99101),
  ('00000000-0000-4000-c000-0000000007e3', '00000000-0000-4000-b000-0000000007e3', 'Bemelmans',   'Drinks', 'UES',      0, 1320, 40.77401, -73.96301),
  ('00000000-0000-4000-c000-0000000007e4', '00000000-0000-4000-b000-0000000007e4', 'Bemelmans',   'Drinks', 'UES',      0, 1325, 40.77401, -73.96301),
  ('00000000-0000-4000-c000-0000000007e5', '00000000-0000-4000-b000-0000000007e5', 'Clandestino', 'Drinks', 'LES',      0, 1320, 40.71401, -73.98901),
  ('00000000-0000-4000-c000-0000000007e6', '00000000-0000-4000-b000-0000000007e6', 'Clandestino', 'Drinks', 'LES',      0, 1325, 40.71401, -73.98901);
-- Ava tags each of them on her own night (tags before the block: the live guard refuses a
-- tag across a block). Bo also tags Ava on his.
insert into public.night_tags (night_id, tagged_user_id, tagged_by) values
  ('00000000-0000-4000-b000-0000000007e1', '00000000-0000-4000-a000-0000000007e2', '00000000-0000-4000-a000-0000000007e1'),
  ('00000000-0000-4000-b000-0000000007e3', '00000000-0000-4000-a000-0000000007e3', '00000000-0000-4000-a000-0000000007e1'),
  ('00000000-0000-4000-b000-0000000007e5', '00000000-0000-4000-a000-0000000007e4', '00000000-0000-4000-a000-0000000007e1'),
  ('00000000-0000-4000-b000-0000000007e6', '00000000-0000-4000-a000-0000000007e1', '00000000-0000-4000-a000-0000000007e4');
insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-0000000007e4', '00000000-0000-4000-a000-0000000007e1');  -- Bo blocks Ava

-- A private account the caller tagged but doesn't follow: no link, no linked_group_id.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000007e1","role":"authenticated"}';
select is(public.link_my_night('00000000-0000-4000-b000-0000000007e1'), 0,
          '15: Ava tagged Pri (a private account she doesn''t follow): her save links nothing');
reset role;
select ok((select bool_and(linked_group_id is null) from public.stops
           where id in ('00000000-0000-4000-c000-0000000007e1', '00000000-0000-4000-c000-0000000007e2')),
          '15: ... and neither Attaboy stop has a linked_group_id (nothing tells Ava where Pri was)');
-- The other side: Pri's own save must not link her into the group of Ava, who can't see her.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000007e2","role":"authenticated"}';
select is(public.link_my_night('00000000-0000-4000-b000-0000000007e2'), 0,
          '15: Pri''s own save doesn''t link her with Ava, who doesn''t follow her');
reset role;
select ok((select bool_and(linked_group_id is null) from public.stops
           where id in ('00000000-0000-4000-c000-0000000007e1', '00000000-0000-4000-c000-0000000007e2')),
          '15: ... still no linked_group_id on either side');

-- A private account the caller does follow still links.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000007e1","role":"authenticated"}';
select is(public.link_my_night('00000000-0000-4000-b000-0000000007e3'), 1,
          '15: Ava follows Pal (private): her save links her Bemelmans with Pal''s');
reset role;
select ok((select linked_group_id from public.stops where id = '00000000-0000-4000-c000-0000000007e3') is not null
          and (select linked_group_id from public.stops where id = '00000000-0000-4000-c000-0000000007e3')
              = (select linked_group_id from public.stops where id = '00000000-0000-4000-c000-0000000007e4'),
          '15: ... and the two stops share a group');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000007e1","role":"authenticated"}';
select is(public.set_stop_people('00000000-0000-4000-c000-0000000007e3', array['00000000-0000-4000-a000-0000000007e3']::uuid[]),
          array['00000000-0000-4000-a000-0000000007e3']::uuid[],
          '15: set_stop_people still names Pal (Ava can see her)');

-- A blocked person never gets linked, from either side.
select is(public.link_my_night('00000000-0000-4000-b000-0000000007e5'), 0,
          '15: Bo blocked Ava (mutual follows, tagged both ways): Ava''s save links nothing');
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000007e4","role":"authenticated"}';
select is(public.link_my_night('00000000-0000-4000-b000-0000000007e6'), 0,
          '15: ... and neither does Bo''s');
reset role;
select ok((select bool_and(linked_group_id is null) from public.stops
           where id in ('00000000-0000-4000-c000-0000000007e5', '00000000-0000-4000-c000-0000000007e6')),
          '15: ... no linked_group_id on either Clandestino stop');

-- set_stop_people never names a linked owner the caller can't see. A link that already
-- exists (made before this fix) between Ava's Attaboy and Pri's:
update public.stops set linked_group_id = '00000000-0000-4000-c000-0000000007e2'
where id in ('00000000-0000-4000-c000-0000000007e1', '00000000-0000-4000-c000-0000000007e2');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000007e1","role":"authenticated"}';
select is(public.set_stop_people('00000000-0000-4000-c000-0000000007e1', '{}'::uuid[]), '{}'::uuid[],
          '15: set_stop_people doesn''t return Pri''s id (a private account Ava doesn''t follow)');
reset role;
select is((select linked_group_id from public.stops where id = '00000000-0000-4000-c000-0000000007e2'),
          '00000000-0000-4000-c000-0000000007e2'::uuid,
          '15: ... and leaving out someone she can''t see doesn''t take them out of the group');

-- 14. Signed out -------------------------------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated"}';
select throws_ok($$select public.shared_night('00000000-0000-4000-b000-000000000701')$$,
                 '42501', null, 'shared_night needs a signed-in user');
reset role;

select * from finish();
rollback;
