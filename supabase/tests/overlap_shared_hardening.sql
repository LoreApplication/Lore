-- supabase/tests/overlap_shared_hardening.sql
--
-- pgTAP tests for supabase/migrations/20261214040000_overlap_shared_hardening.sql (#234) and
-- 20261214050000_digest_names_private_contributors.sql (Ben's digest call, Dec 13):
--   1. a tag links two people only when the tagged person let the tagger in;
--   2. Leave is durable (backfill, a #204 re-run, someone else's add);
--   3. contributed photo URLs must be on our Storage host, in the caller's folder;
--   4. the digest counts and names every contributor still on the night, a private account
--      included, for everyone on the night who can read it (Ben: "Yes, that's fine"). #234 had
--      left a private contributor out for non-followers; 20261214050000 puts #227's rule back.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there (#201 engagement_core, #204 overlapping_nights and #227
-- shared_night_contributions before the files this tests):
--     pg_prove -d "$DB_URL" supabase/tests/overlap_shared_hardening.sql
-- One transaction ending in ROLLBACK: nothing it inserts survives. Users go through the live
-- users_require_invite trigger via an invite chain (root invite for Ana, everyone else invited
-- by Ana).
--
-- People (...-a000-0000000009xx)
--   901 Ana  public; the caller in most checks
--   902 Vic  public stranger (no follow either way)
--   903 Tom  public; Ana follows Tom, Tom doesn't follow Ana
--   904 Fen  public; follows Ana
--   905 Pia  private; Ana follows Pia (approved), Pia doesn't follow Ana
--   906 Gil  public; tags Ana on his night; Ana follows Gil
--   907 Hal  public; tags Ana on his night; Ana doesn't follow Hal
--   908 Oli  public; Ana has Rank-it-too copies of two of his nights
--   909 Pri  private; tagged on Ana's night 9 and adds a line there
--   90a Kai  public; follows Ana and Pri, tagged on Ana's night 9

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(41);

-- People -----------------------------------------------------------------------------------------
insert into auth.users (id, email)
select ('00000000-0000-4000-a000-000000000' || x)::uuid, 'hard' || x || '@test.local'
from unnest(array['901','902','903','904','905','906','907','908','909','90a']) x;

insert into public.invites (id, inviter_id, invitee_id, code_used)
values ('00000000-0000-4000-e000-000000000901', null, '00000000-0000-4000-a000-000000000901', 'HARD-ROOT');
insert into public.users (id, username, display_name)
values ('00000000-0000-4000-a000-000000000901', 'hard_ana', 'Ana');
insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-000000000' || x)::uuid, '00000000-0000-4000-a000-000000000901',
       ('00000000-0000-4000-a000-000000000' || x)::uuid, 'HARD-TEST'
from unnest(array['902','903','904','905','906','907','908','909','90a']) x;
insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-000000000902', 'hard_vic', 'Vic'),
  ('00000000-0000-4000-a000-000000000903', 'hard_tom', 'Tom'),
  ('00000000-0000-4000-a000-000000000904', 'hard_fen', 'Fen'),
  ('00000000-0000-4000-a000-000000000905', 'hard_pia', 'Pia'),
  ('00000000-0000-4000-a000-000000000906', 'hard_gil', 'Gil'),
  ('00000000-0000-4000-a000-000000000907', 'hard_hal', 'Hal'),
  ('00000000-0000-4000-a000-000000000908', 'hard_oli', 'Oli'),
  ('00000000-0000-4000-a000-000000000909', 'hard_pri', 'Pri Vate'),
  ('00000000-0000-4000-a000-00000000090a', 'hard_kai', 'Kai');
update public.users set is_private = true
where id in ('00000000-0000-4000-a000-000000000905', '00000000-0000-4000-a000-000000000909');

insert into public.follows (follower_id, following_id)
select ('00000000-0000-4000-a000-000000000' || f)::uuid, ('00000000-0000-4000-a000-000000000' || t)::uuid
from (values ('901','903'),   -- Ana follows Tom (public: one-sided, no approval)
             ('904','901'),   -- Fen follows Ana
             ('901','905'),   -- Ana follows Pia (private: Pia approved it)
             ('901','906'),   -- Ana follows Gil
             ('90a','901'),   -- Kai follows Ana
             ('90a','909')    -- Kai follows Pri
     ) v(f, t);

-- Results recorded as the caller, read back as postgres.
create temp table outcome (step text primary key, refused boolean, state text, val text) on commit drop;
grant all on outcome to authenticated;
create function pg_temp.as_user(p_step text, p_uid text, p_sql text) returns void
language plpgsql as $$
declare
  v_me    text := current_user;
  v_ref   boolean := false;
  v_state text;
  v_val   text;
begin
  perform set_config('request.jwt.claims',
                     json_build_object('sub', ('00000000-0000-4000-a000-000000000' || p_uid)::uuid,
                                       'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    execute p_sql into v_val;
  exception when others then
    v_ref := true;
    v_state := sqlstate;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  insert into outcome values (p_step, v_ref, v_state, v_val);
end $$;
create function pg_temp.val(p_step text) returns text language sql as $$
  select val from outcome where step = p_step $$;
create function pg_temp.state(p_step text) returns text language sql as $$
  select state from outcome where step = p_step $$;
create function pg_temp.grp(p_stop text) returns uuid language sql as $$
  select linked_group_id from public.stops where id = ('00000000-0000-4000-c000-' || lpad(p_stop, 12, '0'))::uuid $$;


-- 1. A tag links only with a real relationship -----------------------------------------------------
-- Each pair logs Attaboy on its own date, 10 minutes apart: a venue and time anyone could guess.
insert into public.nights (id, user_id, title, person, date, visibility)
select ('00000000-0000-4000-b000-000000000' || n)::uuid, ('00000000-0000-4000-a000-000000000' || u)::uuid,
       'Night ' || n, '', d, 'public'
from (values ('911', '901', '2026-12-01'), ('912', '902', '2026-12-01'),   -- Ana / Vic
             ('921', '901', '2026-12-02'), ('922', '903', '2026-12-02'),   -- Ana / Tom
             ('931', '901', '2026-12-03'), ('932', '904', '2026-12-03'),   -- Ana / Fen
             ('941', '901', '2026-12-04'), ('942', '905', '2026-12-04'),   -- Ana / Pia
             ('951', '901', '2026-12-05'), ('952', '906', '2026-12-05'),   -- Ana / Gil
             ('961', '901', '2026-12-06'), ('962', '907', '2026-12-06')    -- Ana / Hal
     ) v(n, u, d);
insert into public.stops (id, night_id, name, category, area, sort_order, time_minutes, latitude, longitude)
select ('00000000-0000-4000-c000-000000000' || n)::uuid, ('00000000-0000-4000-b000-000000000' || n)::uuid,
       'Attaboy', 'Drinks', 'LES', 0, case when right(n, 1) = '1' then 1320 else 1330 end, 40.71901, -73.99101
from unnest(array['911','912','921','922','931','932','941','942','951','952','961','962']) n;
-- Gil and Hal each tag Ana on their own night (only a night's owner can tag on it).
insert into public.night_tags (night_id, tagged_user_id, tagged_by) values
  ('00000000-0000-4000-b000-000000000952', '00000000-0000-4000-a000-000000000901', '00000000-0000-4000-a000-000000000906'),
  ('00000000-0000-4000-b000-000000000962', '00000000-0000-4000-a000-000000000901', '00000000-0000-4000-a000-000000000907');

select ok(not has_function_privilege('authenticated', 'lore_private.tag_links_people(uuid, uuid)', 'EXECUTE')
          and not has_function_privilege('anon', 'lore_private.tag_links_people(uuid, uuid)', 'EXECUTE'),
          '1: tag_links_people is not callable by the app');

-- Ana tags Vic (a public stranger) at her Attaboy through "Who was here".
select pg_temp.as_user('ana tags vic', '901',
  $q$select public.set_stop_people('00000000-0000-4000-c000-000000000911',
                                   array['00000000-0000-4000-a000-000000000902']::uuid[])::text$q$);
select is(pg_temp.val('ana tags vic'), '{00000000-0000-4000-a000-000000000902}',
          '1: set_stop_people still tags a public stranger (tagging is unchanged)');
-- Vic saves first: Ana tagged him, but he never let her in.
select pg_temp.as_user('vic saves', '902', $q$select public.link_my_night('00000000-0000-4000-b000-000000000912')$q$);
select is(pg_temp.val('vic saves'), '0', '1: the stranger''s own save doesn''t link him to the person who tagged him');
select pg_temp.as_user('ana saves vic', '901', $q$select public.link_my_night('00000000-0000-4000-b000-000000000911')$q$);
select is(pg_temp.val('ana saves vic'), '0',
          '1: tagging a public stranger and saving at a guessed venue and time links nothing');
select ok(pg_temp.grp('911') is null and pg_temp.grp('912') is null,
          '1: ... and neither Attaboy stop has a linked_group_id');

-- Tom: Ana follows him (a public account: one-sided) and tags him.
insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id) values
  ('00000000-0000-4000-b000-000000000921', '00000000-0000-4000-a000-000000000903',
   '00000000-0000-4000-a000-000000000901', '00000000-0000-4000-c000-000000000921');
select pg_temp.as_user('ana saves tom', '901', $q$select public.link_my_night('00000000-0000-4000-b000-000000000921')$q$);
select is(pg_temp.val('ana saves tom'), '0',
          '1: following a public account and tagging it isn''t enough (they never let you in)');

-- Fen follows Ana: her tag links.
insert into public.night_tags (night_id, tagged_user_id, tagged_by) values
  ('00000000-0000-4000-b000-000000000931', '00000000-0000-4000-a000-000000000904', '00000000-0000-4000-a000-000000000901');
select pg_temp.as_user('ana saves fen', '901', $q$select public.link_my_night('00000000-0000-4000-b000-000000000931')$q$);
select is(pg_temp.val('ana saves fen'), '1', '1: the tagged person follows the tagger: linked (push_targets_for_tag''s rule)');
select ok(pg_temp.grp('931') is not null and pg_temp.grp('931') = pg_temp.grp('932'),
          '1: ... the two stops share a group');

-- Pia (private) approved Ana's follow: her tag links.
insert into public.night_tags (night_id, tagged_user_id, tagged_by) values
  ('00000000-0000-4000-b000-000000000941', '00000000-0000-4000-a000-000000000905', '00000000-0000-4000-a000-000000000901');
select pg_temp.as_user('ana saves pia', '901', $q$select public.link_my_night('00000000-0000-4000-b000-000000000941')$q$);
select is(pg_temp.val('ana saves pia'), '1', '1: a private account that approved the tagger''s follow: linked');

-- Tagged by someone else: Gil (Ana follows him) and Hal (she doesn't).
select pg_temp.as_user('ana saves gil', '901', $q$select public.link_my_night('00000000-0000-4000-b000-000000000951')$q$);
select is(pg_temp.val('ana saves gil'), '1', '1: Gil tagged Ana and she follows him: her save links');
select pg_temp.as_user('ana saves hal', '901', $q$select public.link_my_night('00000000-0000-4000-b000-000000000961')$q$);
select is(pg_temp.val('ana saves hal'), '0',
          '1: Hal (a stranger) tagged Ana: her automatic save doesn''t link her into his night');
select ok(pg_temp.grp('961') is null and pg_temp.grp('962') is null, '1: ... no linked_group_id on either side');


-- 2. Leave is durable ---------------------------------------------------------------------------------
-- Oli's nights 971 and 981, Ana's Rank-it-too copies 972 and 982 (Dante and Le Bain on each).
insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-000000000971', '00000000-0000-4000-a000-000000000908', 'Oli 20th', '', '2026-11-20', 'public'),
  ('00000000-0000-4000-b000-000000000972', '00000000-0000-4000-a000-000000000901', 'Oli 20th', '', '2026-11-20', 'public'),
  ('00000000-0000-4000-b000-000000000981', '00000000-0000-4000-a000-000000000908', 'Oli 21st', '', '2026-11-21', 'public'),
  ('00000000-0000-4000-b000-000000000982', '00000000-0000-4000-a000-000000000901', 'Oli 21st', '', '2026-11-21', 'public');
update public.nights set tagged_from_night_id = '00000000-0000-4000-b000-000000000971'
where id = '00000000-0000-4000-b000-000000000972';
update public.nights set tagged_from_night_id = '00000000-0000-4000-b000-000000000981'
where id = '00000000-0000-4000-b000-000000000982';
insert into public.stops (id, night_id, name, category, sort_order, time_minutes, latitude, longitude)
select ('00000000-0000-4000-c000-' || lpad(n || s, 12, '0'))::uuid, ('00000000-0000-4000-b000-000000000' || n)::uuid,
       case s when '1' then 'Dante' else 'Le Bain' end, 'Drinks', s::int - 1,
       case s when '1' then 1230 else 1400 end,
       case s when '1' then 40.73001 else 40.74101 end, case s when '1' then -74.00201 else -74.00801 end
from unnest(array['97', '98']) p, unnest(array[p || '1', p || '2']) n, unnest(array['1', '2']) s;
-- Oli tags Ana at every stop of both nights (so she may add them later).
insert into public.night_tags (night_id, tagged_user_id, tagged_by) values
  ('00000000-0000-4000-b000-000000000971', '00000000-0000-4000-a000-000000000901', '00000000-0000-4000-a000-000000000908'),
  ('00000000-0000-4000-b000-000000000981', '00000000-0000-4000-a000-000000000901', '00000000-0000-4000-a000-000000000908');

-- Oli taps Leave on 981 (the original side) before any linking.
select pg_temp.as_user('oli leaves 981', '908', $q$select public.leave_shared_night('00000000-0000-4000-b000-000000000981')$q$);
select ok(not (select refused from outcome where step = 'oli leaves 981'), '2: Oli leaves his night 981');
select ok(exists (select 1 from lore_private.left_shared_nights where night_id = '00000000-0000-4000-b000-000000000981'),
          '2: Leave is recorded (lore_private.left_shared_nights)');
select is(lore_private.backfill_rank_it_too_links(), 2,
          '2: the backfill links only the 972 copy (981 was left: neither 981 nor its copy 982 is touched)');
select ok(pg_temp.grp('9811') is null and pg_temp.grp('9812') is null
          and pg_temp.grp('9821') is null and pg_temp.grp('9822') is null,
          '2: ... 981 and 982 stops stay unlinked');

-- Ana taps Leave on her copy 972.
select pg_temp.as_user('ana leaves 972', '901', $q$select public.leave_shared_night('00000000-0000-4000-b000-000000000972')$q$);
select is(pg_temp.val('ana leaves 972'), '2', '2: Leave unlinks Ana''s two stops on 972');
select is(lore_private.backfill_rank_it_too_links(), 0, '2: the backfill run again (a re-run of #204) relinks nothing');
select ok(pg_temp.grp('9721') is null and pg_temp.grp('9722') is null, '2: ... 972 stays unlinked');

-- #204's own backfill on a re-run writes linked_group_id as postgres, with no signed-in user.
update public.stops set linked_group_id = '00000000-0000-4000-c000-000000009711'
where id = '00000000-0000-4000-c000-000000009721';
update public.stops set linked_group_id = id where id = '00000000-0000-4000-c000-000000009811';
select ok(pg_temp.grp('9721') is null and pg_temp.grp('9811') is null,
          '2: any write that would link a left night''s stop (as #204''s old backfill does) leaves it null');
select pg_temp.as_user('ana relinks 972', '901', $q$select public.link_my_night('00000000-0000-4000-b000-000000000972')$q$);
select is(pg_temp.val('ana relinks 972'), '0', '2: link_my_night still skips the left night');

-- Someone else's "+ Add to my night" from a stop on a night its owner left: Ana adds Oli's 981
-- Dante. Her copy 982 has an unlinked Dante, so that one is used; Oli's stop must stay out.
select pg_temp.as_user('ana adds from 981', '901',
  $q$select row(a.night_id, a.stop_created)::text from public.add_stop_to_my_night('00000000-0000-4000-c000-000000009811') a$q$);
select is(pg_temp.val('ana adds from 981'), '(00000000-0000-4000-b000-000000000982,f)',
          '2: Ana''s add still works (her own Dante on 982)');
select ok(pg_temp.grp('9811') is null, '2: ... but Oli''s Dante on the night he left is not put back in a group');
select ok(pg_temp.grp('9821') is not null, '2: ... Ana''s own stop carries the add (she did it)');

-- The owner's own explicit add onto her left night still links (Leave stops automatic links only).
select pg_temp.as_user('ana adds onto 972', '901',
  $q$select a.stop_id::text from public.add_stop_to_my_night('00000000-0000-4000-c000-000000009712',
                                                             '00000000-0000-4000-b000-000000000972') a$q$);
select is(pg_temp.val('ana adds onto 972'), '00000000-0000-4000-c000-000000009722',
          '2: Ana explicitly adds Oli''s Le Bain to her left night 972: her Le Bain is used');
select ok(pg_temp.grp('9722') is not null and pg_temp.grp('9722') = pg_temp.grp('9712'),
          '2: ... and it is linked (her own explicit add is allowed)');
-- 20261214050000 restates the trigger with CREATE OR REPLACE TRIGGER: still exactly one, same shape.
select is((select string_agg(pg_get_triggerdef(t.oid), ' | ') from pg_trigger t
           where t.tgname = 'stops_respect_leave' and t.tgrelid = 'public.stops'::regclass and not t.tgisinternal),
          'CREATE TRIGGER stops_respect_leave BEFORE UPDATE OF linked_group_id ON public.stops FOR EACH ROW '
          || 'WHEN (((old.linked_group_id IS NULL) AND (new.linked_group_id IS NOT NULL))) '
          || 'EXECUTE FUNCTION lore_private.stops_respect_leave()',
          '2: stops_respect_leave is one BEFORE UPDATE OF linked_group_id trigger, null-to-value only');


-- 3. Contributed photo URLs ------------------------------------------------------------------------
create function pg_temp.purl(p_prefix text, p_uid text, p_night text, p_file text) returns text language sql as $$
  select p_prefix || '/storage/v1/object/public/night-photos/00000000-0000-4000-a000-000000000' || p_uid
         || '/00000000-0000-4000-b000-000000000' || p_night || '/' || p_file $$;
create function pg_temp.url_ok(p_url text) returns boolean language sql as $$
  select lore_private.contributed_photo_url_ok(p_url, '00000000-0000-4000-a000-000000000904',
                                               '00000000-0000-4000-b000-000000000991') $$;

select ok(pg_temp.url_ok(pg_temp.purl('https://uuvmkntzriiwnrqbjdtg.supabase.co', '904', '991', '1765000000_1234.jpg')),
          '3: the URL the app builds is accepted');
select ok(not pg_temp.url_ok(pg_temp.purl('https://evil.example', '904', '991', 'x.jpg')),
          '3: another host with the same path is refused');
select ok(not pg_temp.url_ok(pg_temp.purl('https://otherproject.supabase.co', '904', '991', 'x.jpg')),
          '3: another Supabase project is refused');
select ok(not pg_temp.url_ok(pg_temp.purl('https://uuvmkntzriiwnrqbjdtg.supabase.co.evil.example', '904', '991', 'x.jpg'))
          and not pg_temp.url_ok(pg_temp.purl('https://uuvmkntzriiwnrqbjdtg.supabase.co:8443', '904', '991', 'x.jpg'))
          and not pg_temp.url_ok(pg_temp.purl('http://uuvmkntzriiwnrqbjdtg.supabase.co', '904', '991', 'x.jpg'))
          and not pg_temp.url_ok(pg_temp.purl('https://user@uuvmkntzriiwnrqbjdtg.supabase.co', '904', '991', 'x.jpg')),
          '3: a lookalike host, a port, plain http or userinfo is refused');
select ok(not pg_temp.url_ok(pg_temp.purl('https://uuvmkntzriiwnrqbjdtg.supabase.co', '904', '991', 'x.jpg?download=1'))
          and not pg_temp.url_ok(pg_temp.purl('https://uuvmkntzriiwnrqbjdtg.supabase.co', '904', '991', 'x.jpg#a'))
          and not pg_temp.url_ok(pg_temp.purl('https://uuvmkntzriiwnrqbjdtg.supabase.co', '904', '991', '..'))
          and not pg_temp.url_ok(pg_temp.purl('https://uuvmkntzriiwnrqbjdtg.supabase.co', '904', '991', 'a/b.jpg')),
          '3: a query, a fragment, ".." or a deeper path is refused');
select ok(not pg_temp.url_ok(pg_temp.purl('https://uuvmkntzriiwnrqbjdtg.supabase.co', '901', '991', 'x.jpg'))
          and not pg_temp.url_ok(pg_temp.purl('https://uuvmkntzriiwnrqbjdtg.supabase.co', '904', '911', 'x.jpg'))
          and not pg_temp.url_ok(replace(pg_temp.purl('https://uuvmkntzriiwnrqbjdtg.supabase.co', '904', '991', 'x.jpg'),
                                         '/public/', '/sign/'))
          and not pg_temp.url_ok(null),
          '3: someone else''s folder, another night''s folder, a signed URL or null is refused');

-- End to end on Ana's night 991, where Fen (follows Ana) is tagged.
insert into public.nights (id, user_id, title, person, date, visibility)
values ('00000000-0000-4000-b000-000000000991', '00000000-0000-4000-a000-000000000901', 'Ana''s 10th', '', '2026-12-10', 'public');
insert into public.night_tags (night_id, tagged_user_id, tagged_by)
select '00000000-0000-4000-b000-000000000991', ('00000000-0000-4000-a000-000000000' || x)::uuid,
       '00000000-0000-4000-a000-000000000901'
from unnest(array['904', '909', '90a']) x;
select pg_temp.as_user('fen photo evil', '904',
  format($q$select public.add_shared_night_photo('00000000-0000-4000-b000-000000000991', %L)$q$,
         pg_temp.purl('https://evil.example', '904', '991', 'x.jpg')));
select is(pg_temp.state('fen photo evil'), '22023', '3: add_shared_night_photo refuses a URL on another host');
select pg_temp.as_user('fen photo', '904',
  format($q$select public.add_shared_night_photo('00000000-0000-4000-b000-000000000991', %L)$q$,
         pg_temp.purl('https://uuvmkntzriiwnrqbjdtg.supabase.co', '904', '991', '1765000000_1234.jpg')));
select ok(not (select refused from outcome where step = 'fen photo'), '3: ... and accepts our Storage URL in her folder');
select is((select count(*)::int from public.night_photos where night_id = '00000000-0000-4000-b000-000000000991'), 1,
          '3: one photo row, the good one');


-- 4. Digest: every contributor on the night, a private one included ----------------------------------
-- Pri (private) adds a line on 991 twenty minutes ago; Fen's photo is from ten minutes ago.
select pg_temp.as_user('pri line', '909',
  $q$select public.set_shared_night_line('00000000-0000-4000-b000-000000000991', 'best night of the year')$q$);
select ok(not (select refused from outcome where step = 'pri line'), '4: Pri adds a line (tagged, can read the night)');
update public.night_lines set updated_at = now() - interval '20 minutes'
where night_id = '00000000-0000-4000-b000-000000000991';
update public.night_photos set created_at = now() - interval '10 minutes'
where night_id = '00000000-0000-4000-b000-000000000991';
insert into public.device_tokens (token, user_id, environment) values
  (repeat('9a', 32), '00000000-0000-4000-a000-000000000901', 'sandbox'),
  (repeat('9b', 32), '00000000-0000-4000-a000-000000000904', 'sandbox'),
  (repeat('9c', 32), '00000000-0000-4000-a000-00000000090a', 'sandbox'),
  (repeat('9d', 32), '00000000-0000-4000-a000-000000000909', 'sandbox');
create temp table digest on commit drop as
  select * from public.push_targets_for_shared_night_digest(now() - interval '1 hour', now() + interval '1 hour');

select is((select d.photos || '/' || d.lines || '/' || d.stops || ' ' || d.actor || ' +' || d.others
           from digest d where d.user_id = '00000000-0000-4000-a000-000000000901'),
          '1/1/0 Pri +1',
          '4: Ana (owner, doesn''t follow Pri): Pri''s line counts and Pri is named (she came first)');
select is((select d.photos || '/' || d.lines || '/' || d.stops || ' ' || d.actor || ' +' || d.others
           from digest d where d.user_id = '00000000-0000-4000-a000-000000000904'),
          '0/1/0 Pri +0',
          '4: Fen (tagged, doesn''t follow Pri): Pri''s line counts and Pri is named (Fen''s own photo never counts)');
select is((select d.photos || '/' || d.lines || '/' || d.stops || ' ' || d.actor || ' +' || d.others
           from digest d where d.user_id = '00000000-0000-4000-a000-00000000090a'),
          '1/1/0 Pri +1', '4: Kai (follows Pri): Pri''s line counts and Pri is named');
select is((select d.photos || '/' || d.lines || '/' || d.stops || ' ' || d.actor || ' +' || d.others
           from digest d where d.user_id = '00000000-0000-4000-a000-000000000909'),
          '1/0/0 Fen +0', '4: Pri: Fen''s photo only (her own line never counts for her)');

select * from finish();
rollback;
