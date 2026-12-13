-- supabase/tests/shared_night_contributions.sql
--
-- pgTAP tests for supabase/migrations/20261213210000_shared_night_contributions.sql: what
-- people tagged on a night can add to it (photos, a missing stop, their line), who can remove
-- what, who can read it, the verdict nudge, and the push targets for the nudge and the digest.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/shared_night_contributions.sql
-- It is one transaction: it inserts throwaway users, nights, tags, photos and device tokens, and
-- the final ROLLBACK undoes all of it.
--
-- Writes made as authenticated run inside DO blocks, so a refusal is caught and recorded instead
-- of aborting the transaction. The checks then run as postgres.
--
-- People (fixed uuids so the script is repeatable)
--   owner  ...-a000-00000005e001  started the night ("Halloween"), ranked it
--   sam    ...-a000-00000005e002  tagged, hasn't ranked
--   ben    ...-a000-00000005e003  tagged, ranked it (his own public copy)
--   maya   ...-a000-00000005e004  tagged, hasn't ranked
--   fay    ...-a000-00000005e005  follows the owner, not tagged
--   zed    ...-a000-00000005e006  a stranger
--   bo     ...-a000-00000005e007  tagged, but the owner has blocked bo
-- Nights  ...-b000-00000005e001 Halloween (owner), ...-b000-00000005e003 ben's copy,
--         ...-b000-00000005e009 a private night of the owner's, sam tagged

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';

select plan(55);

insert into auth.users (id, email)
select ('00000000-0000-4000-a000-00000005e00' || i)::uuid, 'sn-' || i || '@test.local'
from generate_series(1, 7) i;

insert into public.users (id, username, display_name)
values ('00000000-0000-4000-a000-00000005e001', 'test_sn_owner', 'Riley Owner'),
       ('00000000-0000-4000-a000-00000005e002', 'test_sn_sam', 'Sam Okafor'),
       ('00000000-0000-4000-a000-00000005e003', 'test_sn_ben', 'Ben Ito'),
       ('00000000-0000-4000-a000-00000005e004', 'test_sn_maya', ''),
       ('00000000-0000-4000-a000-00000005e005', 'test_sn_fay', 'Fay'),
       ('00000000-0000-4000-a000-00000005e006', 'test_sn_zed', 'Zed'),
       ('00000000-0000-4000-a000-00000005e007', 'test_sn_bo', 'Bo')
on conflict (id) do nothing;

insert into public.nights (id, user_id, title, person, date, bucket, rank_index, visibility, tagged_from_night_id)
values ('00000000-0000-4000-b000-00000005e001', '00000000-0000-4000-a000-00000005e001', 'Halloween', '', '2026-10-31', 'loved', 0, 'public', null),
       ('00000000-0000-4000-b000-00000005e003', '00000000-0000-4000-a000-00000005e003', 'Halloween', '', '2026-10-31', 'loved', 2, 'public', '00000000-0000-4000-b000-00000005e001'),
       ('00000000-0000-4000-b000-00000005e009', '00000000-0000-4000-a000-00000005e001', 'Quiet one', '', '2026-11-02', 'fine', 1, 'private', null);

insert into public.night_tags (night_id, tagged_user_id, tagged_by)
values ('00000000-0000-4000-b000-00000005e001', '00000000-0000-4000-a000-00000005e002', '00000000-0000-4000-a000-00000005e001'),
       ('00000000-0000-4000-b000-00000005e001', '00000000-0000-4000-a000-00000005e003', '00000000-0000-4000-a000-00000005e001'),
       ('00000000-0000-4000-b000-00000005e001', '00000000-0000-4000-a000-00000005e004', '00000000-0000-4000-a000-00000005e001'),
       ('00000000-0000-4000-b000-00000005e001', '00000000-0000-4000-a000-00000005e007', '00000000-0000-4000-a000-00000005e001'),
       ('00000000-0000-4000-b000-00000005e009', '00000000-0000-4000-a000-00000005e002', '00000000-0000-4000-a000-00000005e001');

insert into public.follows (follower_id, following_id)
values ('00000000-0000-4000-a000-00000005e005', '00000000-0000-4000-a000-00000005e001');
insert into public.blocks (blocker_id, blocked_id)
values ('00000000-0000-4000-a000-00000005e001', '00000000-0000-4000-a000-00000005e007');

insert into public.night_photos (id, night_id, user_id, url)
values ('00000000-0000-4000-d000-00000005e011', '00000000-0000-4000-b000-00000005e001',
        '00000000-0000-4000-a000-00000005e001', 'https://example.test/owner.jpg');

insert into public.device_tokens (token, user_id, environment)
values (repeat('a1', 32), '00000000-0000-4000-a000-00000005e001', 'sandbox'),
       (repeat('b2', 32), '00000000-0000-4000-a000-00000005e004', 'sandbox'),
       (repeat('c3', 32), '00000000-0000-4000-a000-00000005e002', 'sandbox');

create temp table outcome (step text primary key, refused boolean, state text, n int, val text) on commit drop;
grant all on outcome to authenticated;

-- Runs one statement as a signed-in user and records what happened (and the first column of
-- its first row, as text).
create function pg_temp.as_user(p_step text, p_uid uuid, p_sql text) returns void
language plpgsql as $$
declare
  v_me    text := current_user;
  v_n     int := 0;
  v_ref   boolean := false;
  v_state text;
  v_val   text;
begin
  perform set_config('request.jwt.claims',
                     json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    execute p_sql into v_val;
    get diagnostics v_n = row_count;
  exception when others then
    v_ref := true;
    v_state := sqlstate;
  end;
  execute format('set local role %I', v_me);
  insert into outcome values (p_step, v_ref, v_state, v_n, v_val);
end $$;

create function pg_temp.val(p_step text) returns text language sql as $$
  select val from outcome where step = p_step $$;
create function pg_temp.state(p_step text) returns text language sql as $$
  select state from outcome where step = p_step $$;

-- Sam's photo URL in his own folder under the night.
create function pg_temp.url(p_uid text, p_night text, p_file text) returns text language sql as $$
  select 'https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/night-photos/'
         || p_uid || '/' || p_night || '/' || p_file $$;


-- 1. Schema and grants ------------------------------------------------------------------------
select has_table('public', 'night_lines', '1: night_lines exists');
select has_table('public', 'night_stop_additions', '1: night_stop_additions exists');
select has_table('public', 'verdict_nudges', '1: verdict_nudges exists');
select ok(not has_table_privilege('authenticated', 'public.night_lines', 'SELECT')
          and not has_table_privilege('authenticated', 'public.night_stop_additions', 'INSERT')
          and not has_table_privilege('authenticated', 'public.verdict_nudges', 'SELECT')
          and not has_table_privilege('authenticated', 'public.verdict_nudge_mutes', 'INSERT'),
          '1: the new tables have no client grants (functions only)');
select ok((select bool_and(c.relrowsecurity) from pg_class c
           where c.oid in ('public.night_lines'::regclass, 'public.night_stop_additions'::regclass,
                           'public.verdict_nudges'::regclass, 'public.verdict_nudge_mutes'::regclass)),
          '1: RLS is on for every new table');
select ok(not has_function_privilege('authenticated', 'public.push_targets_for_verdict_nudge(uuid)', 'EXECUTE')
          and not has_function_privilege('authenticated',
                    'public.push_targets_for_shared_night_digest(timestamptz, timestamptz)', 'EXECUTE'),
          '1: the app can''t read push targets (device tokens)');
select ok(not has_function_privilege('anon', 'public.shared_night_contributions(uuid)', 'EXECUTE')
          and has_function_privilege('authenticated', 'public.shared_night_contributions(uuid)', 'EXECUTE'),
          '1: shared_night_contributions is for signed-in people only');


-- 2. Photos -------------------------------------------------------------------------------------
select pg_temp.as_user('sam photo', '00000000-0000-4000-a000-00000005e002',
  format($q$select public.add_shared_night_photo('00000000-0000-4000-b000-00000005e001', %L)$q$,
         pg_temp.url('00000000-0000-4000-a000-00000005e002', '00000000-0000-4000-b000-00000005e001', '1765000000_1234.jpg')));
select ok(not (select refused from outcome where step = 'sam photo'), '2: a tagged person adds a photo');
select is((select user_id from public.night_photos where id = pg_temp.val('sam photo')::uuid),
          '00000000-0000-4000-a000-00000005e002'::uuid, '2: the photo row is his, on the owner''s night');

select pg_temp.as_user('photo other folder', '00000000-0000-4000-a000-00000005e002',
  format($q$select public.add_shared_night_photo('00000000-0000-4000-b000-00000005e001', %L)$q$,
         pg_temp.url('00000000-0000-4000-a000-00000005e001', '00000000-0000-4000-b000-00000005e001', 'x.jpg')));
select is(pg_temp.state('photo other folder'), '22023', '2: a URL in someone else''s folder is refused');

select pg_temp.as_user('photo other night folder', '00000000-0000-4000-a000-00000005e002',
  format($q$select public.add_shared_night_photo('00000000-0000-4000-b000-00000005e001', %L)$q$,
         pg_temp.url('00000000-0000-4000-a000-00000005e002', '00000000-0000-4000-b000-00000005e009', 'x.jpg')));
select is(pg_temp.state('photo other night folder'), '22023', '2: a URL under another night is refused');

select pg_temp.as_user('stranger photo', '00000000-0000-4000-a000-00000005e006',
  format($q$select public.add_shared_night_photo('00000000-0000-4000-b000-00000005e001', %L)$q$,
         pg_temp.url('00000000-0000-4000-a000-00000005e006', '00000000-0000-4000-b000-00000005e001', 'x.jpg')));
select is(pg_temp.state('stranger photo'), '42501', '2: someone not on the night can''t add a photo');

select pg_temp.as_user('follower photo', '00000000-0000-4000-a000-00000005e005',
  format($q$select public.add_shared_night_photo('00000000-0000-4000-b000-00000005e001', %L)$q$,
         pg_temp.url('00000000-0000-4000-a000-00000005e005', '00000000-0000-4000-b000-00000005e001', 'x.jpg')));
select is(pg_temp.state('follower photo'), '42501', '2: a follower who wasn''t there can''t add a photo');

select pg_temp.as_user('blocked photo', '00000000-0000-4000-a000-00000005e007',
  format($q$select public.add_shared_night_photo('00000000-0000-4000-b000-00000005e001', %L)$q$,
         pg_temp.url('00000000-0000-4000-a000-00000005e007', '00000000-0000-4000-b000-00000005e001', 'x.jpg')));
select is(pg_temp.state('blocked photo'), '42501', '2: someone tagged but blocked by the owner can''t add');

select pg_temp.as_user('sam direct insert', '00000000-0000-4000-a000-00000005e002',
  $q$insert into public.night_photos (night_id, user_id, url)
     values ('00000000-0000-4000-b000-00000005e001', '00000000-0000-4000-a000-00000005e002', 'https://x.test/y.jpg')$q$);
select ok((select refused from outcome where step = 'sam direct insert'),
          '2: the table itself still refuses a tagged person''s insert (the function is the only way)');


-- 3. Lines ------------------------------------------------------------------------------------
select pg_temp.as_user('sam line', '00000000-0000-4000-a000-00000005e002',
  $q$select public.set_shared_night_line('00000000-0000-4000-b000-00000005e001', E'  the cab driver\nwho sang ABBA ')$q$);
select is((select body from public.night_lines where id = pg_temp.val('sam line')::uuid),
          'the cab driver who sang ABBA', '3: a tagged person''s line is saved on one line, trimmed');
select pg_temp.as_user('sam line again', '00000000-0000-4000-a000-00000005e002',
  $q$select public.set_shared_night_line('00000000-0000-4000-b000-00000005e001', 'we closed Insa')$q$);
select is((select count(*)::int from public.night_lines where night_id = '00000000-0000-4000-b000-00000005e001'
             and user_id = '00000000-0000-4000-a000-00000005e002'), 1, '3: one line per person: a new one replaces his old one');
select is(pg_temp.val('sam line again'), pg_temp.val('sam line'), '3: and keeps its id');
select pg_temp.as_user('owner line', '00000000-0000-4000-a000-00000005e001',
  $q$select public.set_shared_night_line('00000000-0000-4000-b000-00000005e001', 'mine')$q$);
select is(pg_temp.state('owner line'), '42501', '3: the owner writes theirs on the night (nights.lore_line), not here');
select pg_temp.as_user('long line', '00000000-0000-4000-a000-00000005e004',
  format($q$select public.set_shared_night_line('00000000-0000-4000-b000-00000005e001', %L)$q$, repeat('x', 281)));
select is(pg_temp.state('long line'), '22001', '3: a line over 280 characters is refused');
select pg_temp.as_user('maya line', '00000000-0000-4000-a000-00000005e004',
  $q$select public.set_shared_night_line('00000000-0000-4000-b000-00000005e001', 'Maya''s cone costume got us in free')$q$);
select pg_temp.as_user('maya clears', '00000000-0000-4000-a000-00000005e004',
  $q$select public.set_shared_night_line('00000000-0000-4000-b000-00000005e001', '   ')$q$);
select ok(not exists (select 1 from public.night_lines where user_id = '00000000-0000-4000-a000-00000005e004'),
          '3: an empty line removes yours');


-- 4. Missing stops ----------------------------------------------------------------------------
select pg_temp.as_user('sam stop', '00000000-0000-4000-a000-00000005e002',
  $q$select public.add_shared_night_stop('00000000-0000-4000-b000-00000005e001', ' Joe''s Pizza ', 'Greenwich Village', 150)$q$);
select is((select name from public.night_stop_additions where id = pg_temp.val('sam stop')::uuid),
          'Joe''s Pizza', '4: a tagged person adds a missing stop');
select pg_temp.as_user('bad time', '00000000-0000-4000-a000-00000005e002',
  $q$select public.add_shared_night_stop('00000000-0000-4000-b000-00000005e001', 'Nowhere', null, 1440)$q$);
select is(pg_temp.state('bad time'), '22023', '4: a time outside the day is refused');
select pg_temp.as_user('stranger stop', '00000000-0000-4000-a000-00000005e006',
  $q$select public.add_shared_night_stop('00000000-0000-4000-b000-00000005e001', 'Nowhere')$q$);
select is(pg_temp.state('stranger stop'), '42501', '4: someone not tagged can''t add a stop');


-- 5. Reading it ---------------------------------------------------------------------------------
select pg_temp.as_user('owner reads', '00000000-0000-4000-a000-00000005e001',
  $q$select public.shared_night_contributions('00000000-0000-4000-b000-00000005e001')::text$q$);
select is(pg_temp.val('owner reads')::jsonb ->> 'role', 'owner', '5: the owner reads it as owner');
select is(jsonb_array_length(pg_temp.val('owner reads')::jsonb -> 'photos'), 2, '5: every photo, the owner''s and Sam''s');
select is((select p ->> 'name' from jsonb_array_elements(pg_temp.val('owner reads')::jsonb -> 'photos') p
           where p ->> 'user_id' = '00000000-0000-4000-a000-00000005e002'), 'Sam Okafor', '5: each photo says who added it');
select ok((select bool_and((p ->> 'can_remove')::boolean) from jsonb_array_elements(pg_temp.val('owner reads')::jsonb -> 'photos') p),
          '5: the owner can remove every photo');
select is(pg_temp.val('owner reads')::jsonb -> 'lines' -> 0 ->> 'body', 'we closed Insa', '5: the lines');
select is(pg_temp.val('owner reads')::jsonb -> 'stops' -> 0 ->> 'place', 'Joe''s Pizza', '5: the added stops');

select pg_temp.as_user('maya reads', '00000000-0000-4000-a000-00000005e004',
  $q$select public.shared_night_contributions('00000000-0000-4000-b000-00000005e001')::text$q$);
select is(pg_temp.val('maya reads')::jsonb ->> 'role', 'tagged', '5: a tagged person reads it as tagged');
select ok(not (select bool_or((p ->> 'can_remove')::boolean) from jsonb_array_elements(pg_temp.val('maya reads')::jsonb -> 'photos') p),
          '5: and can''t remove what others added');

select pg_temp.as_user('fay reads', '00000000-0000-4000-a000-00000005e005',
  $q$select public.shared_night_contributions('00000000-0000-4000-b000-00000005e001')::text$q$);
select is(pg_temp.val('fay reads')::jsonb ->> 'role', 'viewer', '5: a follower sees a public night''s contributions');
select pg_temp.as_user('zed reads', '00000000-0000-4000-a000-00000005e006',
  $q$select public.shared_night_contributions('00000000-0000-4000-b000-00000005e001')::text$q$);
select ok(pg_temp.val('zed reads') is null, '5: a stranger gets nothing');
select pg_temp.as_user('bo reads', '00000000-0000-4000-a000-00000005e007',
  $q$select public.shared_night_contributions('00000000-0000-4000-b000-00000005e001')::text$q$);
select ok(pg_temp.val('bo reads') is null, '5: someone blocked by the owner gets nothing');
select pg_temp.as_user('fay private', '00000000-0000-4000-a000-00000005e005',
  $q$select public.shared_night_contributions('00000000-0000-4000-b000-00000005e009')::text$q$);
select ok(pg_temp.val('fay private') is null, '5: a follower gets nothing on a private night');
select pg_temp.as_user('sam private', '00000000-0000-4000-a000-00000005e002',
  $q$select public.shared_night_contributions('00000000-0000-4000-b000-00000005e009')::text$q$);
select is(pg_temp.val('sam private')::jsonb ->> 'role', 'tagged', '5: someone tagged still sees a private night''s page');

-- Maya blocks Sam: she no longer sees what he added; the owner still does.
insert into public.blocks (blocker_id, blocked_id)
values ('00000000-0000-4000-a000-00000005e004', '00000000-0000-4000-a000-00000005e002');
select pg_temp.as_user('maya after block', '00000000-0000-4000-a000-00000005e004',
  $q$select public.shared_night_contributions('00000000-0000-4000-b000-00000005e001')::text$q$);
select is(jsonb_array_length(pg_temp.val('maya after block')::jsonb -> 'photos'), 1, '5: a block hides that person''s photos');
select is(jsonb_array_length(pg_temp.val('maya after block')::jsonb -> 'lines'), 0, '5: and their line');
delete from public.blocks where blocker_id = '00000000-0000-4000-a000-00000005e004';


-- 6. Removing -----------------------------------------------------------------------------------
select pg_temp.as_user('maya removes sam photo', '00000000-0000-4000-a000-00000005e004',
  format($q$select public.remove_shared_night_contribution('photo', %L)::text$q$, pg_temp.val('sam photo')));
select is(pg_temp.val('maya removes sam photo'), 'false', '6: someone else tagged can''t remove Sam''s photo');
select pg_temp.as_user('sam removes own line', '00000000-0000-4000-a000-00000005e002',
  format($q$select public.remove_shared_night_contribution('line', %L)::text$q$, pg_temp.val('sam line')));
select is(pg_temp.val('sam removes own line'), 'true', '6: an author removes their own line');
select pg_temp.as_user('owner removes stop', '00000000-0000-4000-a000-00000005e001',
  format($q$select public.remove_shared_night_contribution('stop', %L)::text$q$, pg_temp.val('sam stop')));
select is(pg_temp.val('owner removes stop'), 'true', '6: the owner removes anyone''s stop');
select pg_temp.as_user('unknown kind', '00000000-0000-4000-a000-00000005e001',
  format($q$select public.remove_shared_night_contribution('comment', %L)::text$q$, pg_temp.val('sam stop')));
select is(pg_temp.state('unknown kind'), '22023', '6: an unknown kind is refused');

-- Untagging Sam hides his photo; tagging him again brings it back.
delete from public.night_tags where night_id = '00000000-0000-4000-b000-00000005e001'
  and tagged_user_id = '00000000-0000-4000-a000-00000005e002';
select pg_temp.as_user('owner after untag', '00000000-0000-4000-a000-00000005e001',
  $q$select public.shared_night_contributions('00000000-0000-4000-b000-00000005e001')::text$q$);
select is(jsonb_array_length(pg_temp.val('owner after untag')::jsonb -> 'photos'), 1, '6: untagging someone hides what they added');
insert into public.night_tags (night_id, tagged_user_id, tagged_by)
values ('00000000-0000-4000-b000-00000005e001', '00000000-0000-4000-a000-00000005e002', '00000000-0000-4000-a000-00000005e001');


-- 7. Verdict nudge ------------------------------------------------------------------------------
select pg_temp.as_user('sam nudges', '00000000-0000-4000-a000-00000005e002',
  $q$select public.send_verdict_nudge('00000000-0000-4000-b000-00000005e001')$q$);
select is(pg_temp.state('sam nudges'), '42501', '7: someone who hasn''t ranked it can''t nudge');
select pg_temp.as_user('ben reads', '00000000-0000-4000-a000-00000005e003',
  $q$select public.shared_night_contributions('00000000-0000-4000-b000-00000005e001')::text$q$);
select is((pg_temp.val('ben reads')::jsonb ->> 'nudgeable')::int, 2, '7: Ben ranked it: a nudge would reach Sam and Maya');
select pg_temp.as_user('ben nudges', '00000000-0000-4000-a000-00000005e003',
  $q$select public.send_verdict_nudge('00000000-0000-4000-b000-00000005e001')$q$);
select is(pg_temp.val('ben nudges'), '2', '7: his nudge reaches the two who haven''t ranked (not the owner, who has)');
select pg_temp.as_user('owner nudges', '00000000-0000-4000-a000-00000005e001',
  $q$select public.send_verdict_nudge('00000000-0000-4000-b000-00000005e001')$q$);
select is(pg_temp.val('owner nudges'), '0', '7: one nudge per person per night, whoever sends it');

select is((select array_agg(t.token order by t.token) from public.push_targets_for_verdict_nudge(
             (select id from public.verdict_nudges where to_user = '00000000-0000-4000-a000-00000005e004')) t),
          array[repeat('b2', 32)], '7: the nudge''s push goes to Maya''s phone');
select is((select t.ranked_by from public.push_targets_for_verdict_nudge(
             (select id from public.verdict_nudges where to_user = '00000000-0000-4000-a000-00000005e004')) t limit 1),
          array['Riley', 'Ben'], '7: it names who ranked it, by first name');
select pg_temp.as_user('maya mutes', '00000000-0000-4000-a000-00000005e004',
  $q$select public.set_verdict_nudges_muted('00000000-0000-4000-b000-00000005e001', true)$q$);
select is((select count(*)::int from public.push_targets_for_verdict_nudge(
             (select id from public.verdict_nudges where to_user = '00000000-0000-4000-a000-00000005e004'))),
          0, '7: muted: no push');
select pg_temp.as_user('maya mutes all', '00000000-0000-4000-a000-00000005e004',
  $q$select public.set_verdict_nudges_muted(null, true)$q$);
select pg_temp.as_user('maya mutes all again', '00000000-0000-4000-a000-00000005e004',
  $q$select public.set_verdict_nudges_muted(null, true)$q$);
select is((select count(*)::int from public.verdict_nudge_mutes where user_id = '00000000-0000-4000-a000-00000005e004'),
          2, '7: mute this night and mute all are kept once each');


-- 8. The daily digest ---------------------------------------------------------------------------
-- In the window: Sam's photo (still there, ten minutes ago) and Ben's new line (now). now() is
-- the same all through one transaction, so the photo is moved back to make the order clear.
update public.night_photos set created_at = now() - interval '10 minutes'
where id = pg_temp.val('sam photo')::uuid;
select pg_temp.as_user('ben line', '00000000-0000-4000-a000-00000005e003',
  $q$select public.set_shared_night_line('00000000-0000-4000-b000-00000005e001', 'pizza was the best stop')$q$);
select is((select d.photos || '/' || d.lines || '/' || d.stops || ' ' || d.actor || ' +' || d.others
           from public.push_targets_for_shared_night_digest(now() - interval '1 hour', now() + interval '1 hour') d
           where d.user_id = '00000000-0000-4000-a000-00000005e001'),
          '1/1/0 Sam +1', '8: the owner''s digest: 1 photo and 1 line, from Sam and one other');
select is((select d.photos || '/' || d.lines
           from public.push_targets_for_shared_night_digest(now() - interval '1 hour', now() + interval '1 hour') d
           where d.user_id = '00000000-0000-4000-a000-00000005e002'),
          '0/1', '8: Sam''s digest has Ben''s line, not his own photo');
select is((select count(*)::int
           from public.push_targets_for_shared_night_digest(now() + interval '1 hour', now() + interval '2 hours')),
          0, '8: nothing outside the window');

select * from finish();
rollback;
