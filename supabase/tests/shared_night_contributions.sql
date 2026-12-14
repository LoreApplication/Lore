-- supabase/tests/shared_night_contributions.sql
--
-- pgTAP tests for supabase/migrations/20261213210000_shared_night_contributions.sql: what
-- people tagged on a night can add to it (photos, a missing stop, their line), who can remove
-- what, who can read it, the verdict nudge, and the push targets for the nudge and the digest.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there, with #201 (20261212200000_engagement_core.sql: its
-- caller_can_read_night) before the migration this file tests:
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
--   pip    ...-a000-00000005e008  a private account; maya follows pip, sam and zed don't
--   gus    ...-a000-00000005e009  follows the owner, but the owner has blocked gus
-- Nights  ...-b000-00000005e001 Halloween (owner), ...-b000-00000005e003 ben's copy,
--         ...-b000-00000005e009 a private night of the owner's, sam and maya tagged,
--         ...-b000-00000005e008 Pip's birthday (public night, private account), sam, maya and
--         zed tagged, ranked by pip; ...-b000-00000005e00a sam's ranked copy of it
--
-- Section 9 (Dec 13, Ben's review) tries the leaks: a tagged person on a private night or on a
-- private account's night they don't follow, a blocked follower, a blocked photo author, and
-- the nudge and digest push titles.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';

select plan(88);

insert into auth.users (id, email)
select ('00000000-0000-4000-a000-00000005e00' || i)::uuid, 'sn-' || i || '@test.local'
from generate_series(1, 9) i;

-- users_require_invite (live) refuses a public.users row without an invites row for it. An
-- invite chain, as on live: the owner's invite (from nobody: the first account), then the
-- owner's row, then everyone else invited by the owner.
insert into public.invites (id, inviter_id, invitee_id, code_used)
values ('00000000-0000-4000-e000-00000005e001', null, '00000000-0000-4000-a000-00000005e001', 'SN-TEST-ROOT');
insert into public.users (id, username, display_name)
values ('00000000-0000-4000-a000-00000005e001', 'test_sn_owner', 'Riley Owner')
on conflict (id) do nothing;
insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-00000005e00' || i)::uuid, '00000000-0000-4000-a000-00000005e001',
       ('00000000-0000-4000-a000-00000005e00' || i)::uuid, 'SN-TEST'
from generate_series(2, 9) i;

insert into public.users (id, username, display_name)
values ('00000000-0000-4000-a000-00000005e002', 'test_sn_sam', 'Sam Okafor'),
       ('00000000-0000-4000-a000-00000005e003', 'test_sn_ben', 'Ben Ito'),
       ('00000000-0000-4000-a000-00000005e004', 'test_sn_maya', ''),
       ('00000000-0000-4000-a000-00000005e005', 'test_sn_fay', 'Fay'),
       ('00000000-0000-4000-a000-00000005e006', 'test_sn_zed', 'Zed'),
       ('00000000-0000-4000-a000-00000005e007', 'test_sn_bo', 'Bo'),
       ('00000000-0000-4000-a000-00000005e008', 'test_sn_pip', 'Pip Lane'),
       ('00000000-0000-4000-a000-00000005e009', 'test_sn_gus', 'Gus')
on conflict (id) do nothing;
update public.users set is_private = true where id = '00000000-0000-4000-a000-00000005e008';

insert into public.nights (id, user_id, title, person, date, bucket, rank_index, visibility, tagged_from_night_id)
values ('00000000-0000-4000-b000-00000005e001', '00000000-0000-4000-a000-00000005e001', 'Halloween', '', '2026-10-31', 'loved', 0, 'public', null),
       ('00000000-0000-4000-b000-00000005e003', '00000000-0000-4000-a000-00000005e003', 'Halloween', '', '2026-10-31', 'loved', 2, 'public', '00000000-0000-4000-b000-00000005e001'),
       ('00000000-0000-4000-b000-00000005e009', '00000000-0000-4000-a000-00000005e001', 'Quiet one', '', '2026-11-02', 'fine', 1, 'private', null),
       ('00000000-0000-4000-b000-00000005e008', '00000000-0000-4000-a000-00000005e008', 'Pip''s birthday', '', '2026-11-07', 'loved', 0, 'public', null);
insert into public.nights (id, user_id, title, person, date, bucket, rank_index, visibility, tagged_from_night_id)
values ('00000000-0000-4000-b000-00000005e00a', '00000000-0000-4000-a000-00000005e002', 'Pip''s birthday', '', '2026-11-07', 'fine', 3, 'public', '00000000-0000-4000-b000-00000005e008');

insert into public.night_tags (night_id, tagged_user_id, tagged_by)
values ('00000000-0000-4000-b000-00000005e001', '00000000-0000-4000-a000-00000005e002', '00000000-0000-4000-a000-00000005e001'),
       ('00000000-0000-4000-b000-00000005e001', '00000000-0000-4000-a000-00000005e003', '00000000-0000-4000-a000-00000005e001'),
       ('00000000-0000-4000-b000-00000005e001', '00000000-0000-4000-a000-00000005e004', '00000000-0000-4000-a000-00000005e001'),
       ('00000000-0000-4000-b000-00000005e001', '00000000-0000-4000-a000-00000005e007', '00000000-0000-4000-a000-00000005e001'),
       ('00000000-0000-4000-b000-00000005e009', '00000000-0000-4000-a000-00000005e002', '00000000-0000-4000-a000-00000005e001'),
       ('00000000-0000-4000-b000-00000005e009', '00000000-0000-4000-a000-00000005e004', '00000000-0000-4000-a000-00000005e001'),
       ('00000000-0000-4000-b000-00000005e008', '00000000-0000-4000-a000-00000005e002', '00000000-0000-4000-a000-00000005e008'),
       ('00000000-0000-4000-b000-00000005e008', '00000000-0000-4000-a000-00000005e004', '00000000-0000-4000-a000-00000005e008'),
       ('00000000-0000-4000-b000-00000005e008', '00000000-0000-4000-a000-00000005e006', '00000000-0000-4000-a000-00000005e008');

insert into public.follows (follower_id, following_id)
values ('00000000-0000-4000-a000-00000005e005', '00000000-0000-4000-a000-00000005e001'),
       ('00000000-0000-4000-a000-00000005e004', '00000000-0000-4000-a000-00000005e008'),   -- maya follows pip
       ('00000000-0000-4000-a000-00000005e009', '00000000-0000-4000-a000-00000005e001');   -- gus follows the owner
insert into public.blocks (blocker_id, blocked_id)
values ('00000000-0000-4000-a000-00000005e001', '00000000-0000-4000-a000-00000005e007'),
       ('00000000-0000-4000-a000-00000005e001', '00000000-0000-4000-a000-00000005e009');   -- the owner blocks gus

insert into public.night_photos (id, night_id, user_id, url)
values ('00000000-0000-4000-d000-00000005e011', '00000000-0000-4000-b000-00000005e001',
        '00000000-0000-4000-a000-00000005e001', 'https://example.test/owner.jpg');

insert into public.device_tokens (token, user_id, environment)
values (repeat('a1', 32), '00000000-0000-4000-a000-00000005e001', 'sandbox'),
       (repeat('b2', 32), '00000000-0000-4000-a000-00000005e004', 'sandbox'),
       (repeat('c3', 32), '00000000-0000-4000-a000-00000005e002', 'sandbox'),
       (repeat('d4', 32), '00000000-0000-4000-a000-00000005e006', 'sandbox'),
       (repeat('e5', 32), '00000000-0000-4000-a000-00000005e008', 'sandbox');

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
select ok(pg_temp.val('sam private') is null,
          '5: someone tagged gets nothing on a private night (Dec 13: a tag alone is not enough)');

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

-- 9. Security fixes per Ben's review (Dec 13) ------------------------------------------------------
-- 9a. Reading: a tag alone is not enough.
select pg_temp.as_user('sam reads pip', '00000000-0000-4000-a000-00000005e002',
  $q$select public.shared_night_contributions('00000000-0000-4000-b000-00000005e008')::text$q$);
select ok(pg_temp.val('sam reads pip') is null,
          '9a: tagged on a private account''s night he doesn''t follow: nothing (no owner_line, photos, lines, stops)');
select pg_temp.as_user('maya reads pip', '00000000-0000-4000-a000-00000005e004',
  $q$select public.shared_night_contributions('00000000-0000-4000-b000-00000005e008')::text$q$);
select is(pg_temp.val('maya reads pip')::jsonb ->> 'role', 'tagged',
          '9a: tagged and following the private account: she reads it as tagged');
select pg_temp.as_user('gus reads', '00000000-0000-4000-a000-00000005e009',
  $q$select public.shared_night_contributions('00000000-0000-4000-b000-00000005e001')::text$q$);
select ok(pg_temp.val('gus reads') is null, '9a: a follower the owner blocked gets nothing');
-- The owner still sees contributions on their private night (shared_night_role is unchanged):
-- a line Sam added while the night was public.
insert into public.night_lines (night_id, user_id, body)
values ('00000000-0000-4000-b000-00000005e009', '00000000-0000-4000-a000-00000005e002', 'from before it went private');
select pg_temp.as_user('owner reads private', '00000000-0000-4000-a000-00000005e001',
  $q$select public.shared_night_contributions('00000000-0000-4000-b000-00000005e009')::text$q$);
select is(pg_temp.val('owner reads private')::jsonb -> 'lines' -> 0 ->> 'body', 'from before it went private',
          '9a: the owner still sees what tagged people added to their private night');

-- shared_night_can_read (for push targets, where auth.uid() is null) answers exactly as #201's
-- caller_can_read_night for every user and night here.
create temp table can_read_check (uid uuid, night uuid, by_uid boolean, by_caller boolean) on commit drop;
do $$
declare
  u uuid;
  n uuid;
begin
  for u in select id from public.users where username like 'test_sn_%' loop
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    for n in select id from public.nights where id::text like '00000000-0000-4000-b000-00000005e00%' loop
      insert into can_read_check values (u, n, lore_private.shared_night_can_read(n, u),
                                         lore_private.caller_can_read_night(n));
    end loop;
  end loop;
  perform set_config('request.jwt.claims', '', true);
end $$;
select is((select count(*)::int from can_read_check where by_uid is distinct from by_caller), 0,
          '9a: shared_night_can_read(night, user) = caller_can_read_night(night) as that user, for all 9 x 5');
select ok((select count(*) filter (where by_uid) > 0 and count(*) filter (where not by_uid) > 0 from can_read_check),
          '9a: ... and the fixture has both answers');

-- 9b. Writes need the read check too.
select pg_temp.as_user('sam photo private', '00000000-0000-4000-a000-00000005e002',
  format($q$select public.add_shared_night_photo('00000000-0000-4000-b000-00000005e009', %L)$q$,
         pg_temp.url('00000000-0000-4000-a000-00000005e002', '00000000-0000-4000-b000-00000005e009', 'p.jpg')));
select is(pg_temp.state('sam photo private'), '42501', '9b: tagged on a private night: no photo');
select pg_temp.as_user('sam line private', '00000000-0000-4000-a000-00000005e002',
  $q$select public.set_shared_night_line('00000000-0000-4000-b000-00000005e009', 'sneaky')$q$);
select is(pg_temp.state('sam line private'), '42501', '9b: tagged on a private night: no line');
select pg_temp.as_user('sam stop private', '00000000-0000-4000-a000-00000005e002',
  $q$select public.add_shared_night_stop('00000000-0000-4000-b000-00000005e009', 'Somewhere')$q$);
select is(pg_temp.state('sam stop private'), '42501', '9b: tagged on a private night: no stop');
select pg_temp.as_user('sam photo pip', '00000000-0000-4000-a000-00000005e002',
  format($q$select public.add_shared_night_photo('00000000-0000-4000-b000-00000005e008', %L)$q$,
         pg_temp.url('00000000-0000-4000-a000-00000005e002', '00000000-0000-4000-b000-00000005e008', 'p.jpg')));
select is(pg_temp.state('sam photo pip'), '42501', '9b: tagged on a private account''s night he doesn''t follow: no photo');
select pg_temp.as_user('sam line pip', '00000000-0000-4000-a000-00000005e002',
  $q$select public.set_shared_night_line('00000000-0000-4000-b000-00000005e008', 'sneaky')$q$);
select is(pg_temp.state('sam line pip'), '42501', '9b: ... no line');
select pg_temp.as_user('sam stop pip', '00000000-0000-4000-a000-00000005e002',
  $q$select public.add_shared_night_stop('00000000-0000-4000-b000-00000005e008', 'Somewhere')$q$);
select is(pg_temp.state('sam stop pip'), '42501', '9b: ... no stop');
select ok(not exists (select 1 from public.night_photos where user_id = '00000000-0000-4000-a000-00000005e002'
                        and night_id in ('00000000-0000-4000-b000-00000005e008', '00000000-0000-4000-b000-00000005e009'))
          and not exists (select 1 from public.night_lines where user_id = '00000000-0000-4000-a000-00000005e002'
                            and night_id = '00000000-0000-4000-b000-00000005e008' and body = 'sneaky')
          and not exists (select 1 from public.night_stop_additions where user_id = '00000000-0000-4000-a000-00000005e002'),
          '9b: nothing was written');
-- Sam ranked his own copy of Pip's night, so only the read check stops his nudge.
select pg_temp.as_user('sam nudges pip', '00000000-0000-4000-a000-00000005e002',
  $q$select public.send_verdict_nudge('00000000-0000-4000-b000-00000005e008')$q$);
select is(pg_temp.state('sam nudges pip'), '42501', '9b: a ranked, tagged person who can''t read the night can''t nudge');
select pg_temp.as_user('maya line pip', '00000000-0000-4000-a000-00000005e004',
  $q$select public.set_shared_night_line('00000000-0000-4000-b000-00000005e008', 'happy birthday Pip')$q$);
select ok(not (select refused from outcome where step = 'maya line pip'),
          '9b: tagged and following the private account: her line is saved');
-- Pip's nudge reaches Maya, not Zed (tagged, can't read it); Sam has ranked.
-- (Maya muted all nudges in section 7; she unmutes them first.)
select pg_temp.as_user('maya unmutes all', '00000000-0000-4000-a000-00000005e004',
  $q$select public.set_verdict_nudges_muted(null, false)$q$);
select pg_temp.as_user('pip nudges', '00000000-0000-4000-a000-00000005e008',
  $q$select public.send_verdict_nudge('00000000-0000-4000-b000-00000005e008')$q$);
select is(pg_temp.val('pip nudges'), '1', '9b: a nudge reaches only people who can read the night (Maya, not Zed)');

-- 9c. Nudge push: never a title the recipient can't read, never across a block.
-- Rows written straight to the table (as before this fix, or before the night changed).
insert into public.verdict_nudges (night_id, to_user, from_user) values
  ('00000000-0000-4000-b000-00000005e009', '00000000-0000-4000-a000-00000005e002', '00000000-0000-4000-a000-00000005e001'),
  ('00000000-0000-4000-b000-00000005e008', '00000000-0000-4000-a000-00000005e006', '00000000-0000-4000-a000-00000005e008');
select is((select count(*)::int from public.push_targets_for_verdict_nudge(
             (select id from public.verdict_nudges where night_id = '00000000-0000-4000-b000-00000005e009'
                and to_user = '00000000-0000-4000-a000-00000005e002'))),
          0, '9c: no nudge push (no title) for a private night');
select is((select count(*)::int from public.push_targets_for_verdict_nudge(
             (select id from public.verdict_nudges where night_id = '00000000-0000-4000-b000-00000005e008'
                and to_user = '00000000-0000-4000-a000-00000005e006'))),
          0, '9c: no nudge push for a private account''s night the recipient doesn''t follow');
select is((select array_agg(t.night_title) from public.push_targets_for_verdict_nudge(
             (select id from public.verdict_nudges where night_id = '00000000-0000-4000-b000-00000005e008'
                and to_user = '00000000-0000-4000-a000-00000005e004')) t),
          array['Pip''s birthday'], '9c: a follower of the private account gets it');
select is((select count(*)::int from public.push_targets_for_verdict_nudge(
             (select id from public.verdict_nudges where night_id = '00000000-0000-4000-b000-00000005e001'
                and to_user = '00000000-0000-4000-a000-00000005e002'))),
          1, '9c: Sam''s Halloween nudge from Ben goes out');
insert into public.blocks (blocker_id, blocked_id)
values ('00000000-0000-4000-a000-00000005e002', '00000000-0000-4000-a000-00000005e003');
select is((select count(*)::int from public.push_targets_for_verdict_nudge(
             (select id from public.verdict_nudges where night_id = '00000000-0000-4000-b000-00000005e001'
                and to_user = '00000000-0000-4000-a000-00000005e002'))),
          0, '9c: ... not after Sam blocks Ben, the sender');
delete from public.blocks where blocker_id = '00000000-0000-4000-a000-00000005e002';
update public.users set is_private = true where id = '00000000-0000-4000-a000-00000005e003';
select is((select count(*)::int from public.push_targets_for_verdict_nudge(
             (select id from public.verdict_nudges where night_id = '00000000-0000-4000-b000-00000005e001'
                and to_user = '00000000-0000-4000-a000-00000005e002'))),
          0, '9c: ... nor when Ben is a private account Sam doesn''t follow');
update public.users set is_private = false where id = '00000000-0000-4000-a000-00000005e003';
update public.nights set visibility = 'private' where id = '00000000-0000-4000-b000-00000005e001';
select is((select count(*)::int from public.push_targets_for_verdict_nudge(
             (select id from public.verdict_nudges where night_id = '00000000-0000-4000-b000-00000005e001'
                and to_user = '00000000-0000-4000-a000-00000005e002'))),
          0, '9c: ... nor once the night is private');
update public.nights set visibility = 'public' where id = '00000000-0000-4000-b000-00000005e001';

-- 9d. Digest: a title only to people who can read the night. In the window: Maya's line on
-- Pip's night (9b) and Sam's line on the owner's private night (9a).
select ok(not exists (select 1 from public.push_targets_for_shared_night_digest(now() - interval '1 hour', now() + interval '1 hour') d
                      where d.user_id = '00000000-0000-4000-a000-00000005e006'),
          '9d: Zed (tagged on Pip''s night, doesn''t follow Pip) gets no digest at all');
select ok(not exists (select 1 from public.push_targets_for_shared_night_digest(now() - interval '1 hour', now() + interval '1 hour') d
                      where d.night_title in ('Quiet one', 'Pip''s birthday')
                        and d.user_id not in ('00000000-0000-4000-a000-00000005e001', '00000000-0000-4000-a000-00000005e008')),
          '9d: no one but the owners gets the private night''s or the private account''s title');
select is((select d.more_nights from public.push_targets_for_shared_night_digest(now() - interval '1 hour', now() + interval '1 hour') d
           where d.user_id = '00000000-0000-4000-a000-00000005e002'),
          0, '9d: Sam''s digest doesn''t count Pip''s night either (more_nights 0)');
select is((select d.night_title from public.push_targets_for_shared_night_digest(now() - interval '1 hour', now() + interval '1 hour') d
           where d.user_id = '00000000-0000-4000-a000-00000005e008'),
          'Pip''s birthday', '9d: Pip, the owner, gets Maya''s line');
select is((select d.more_nights from public.push_targets_for_shared_night_digest(now() - interval '1 hour', now() + interval '1 hour') d
           where d.user_id = '00000000-0000-4000-a000-00000005e004'),
          0, '9d: Maya (tagged on the private night) isn''t told about it');

-- 9e. night_photos itself hides a blocked author's photos (blocks_hide_night_photo_authors).
select pg_temp.as_user('fay photos', '00000000-0000-4000-a000-00000005e005',
  $q$select count(*) from public.night_photos where night_id = '00000000-0000-4000-b000-00000005e001'$q$);
select is(pg_temp.val('fay photos'), '2', '9e: a follower reads both Halloween photos from the table');
insert into public.blocks (blocker_id, blocked_id)
values ('00000000-0000-4000-a000-00000005e005', '00000000-0000-4000-a000-00000005e002');
select pg_temp.as_user('fay photos blocked', '00000000-0000-4000-a000-00000005e005',
  $q$select count(*) from public.night_photos where night_id = '00000000-0000-4000-b000-00000005e001'$q$);
select is(pg_temp.val('fay photos blocked'), '1', '9e: after she blocks Sam, his photo row is hidden from her');
select pg_temp.as_user('sam own photos', '00000000-0000-4000-a000-00000005e002',
  $q$select count(*) from public.night_photos where user_id = '00000000-0000-4000-a000-00000005e002'$q$);
select is(pg_temp.val('sam own photos'), '1', '9e: Sam still reads his own');
delete from public.blocks where blocker_id = '00000000-0000-4000-a000-00000005e005';
insert into public.blocks (blocker_id, blocked_id)
values ('00000000-0000-4000-a000-00000005e002', '00000000-0000-4000-a000-00000005e005');
select pg_temp.as_user('fay photos blocked by author', '00000000-0000-4000-a000-00000005e005',
  $q$select count(*) from public.night_photos where night_id = '00000000-0000-4000-b000-00000005e001'$q$);
select is(pg_temp.val('fay photos blocked by author'), '1', '9e: and when Sam blocks her, the other way');
delete from public.blocks where blocker_id = '00000000-0000-4000-a000-00000005e002';
select ok(exists (select 1 from pg_policy where polname = 'blocks_hide_night_photo_authors'
                  and polrelid = 'public.night_photos'::regclass and not polpermissive),
          '9e: blocks_hide_night_photo_authors is restrictive');

select * from finish();
rollback;
