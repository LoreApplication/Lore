-- supabase/tests/privacy_audit_fixes.sql
--
-- pgTAP tests for supabase/migrations/20261217230000_privacy_audit_fixes.sql (privacy audit,
-- Dec 17 2026). One section per audit item; each has the case the fix closes (fails before the
-- fix) and controls that must keep working.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations (and supabase/held, as CI does) is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/privacy_audit_fixes.sql
-- One transaction: the final ROLLBACK undoes everything it inserts.
--
-- People: pg_temp.u('xx') = 00000000-0000-4000-a000-00000000adxx
--   01 owner    public. Owns night N1 (public), tags 02 03 04 05 08 09 0b on it
--   02 contrib  public. Tagged on N1 and N2; has a photo in its own folder under each
--   03 blocked  tagged on N1, then the owner blocks them (the tag stays)
--   04 blocker  tagged on N1, then they block the owner (the tag stays)
--   05 friend   public. The main caller. Tagged on N1 and N2. Owns N3, tagging 08
--   06 privown  PRIVATE. Owns night N2 (public), tags 02 05 07
--   07 fan      public, follows 06
--   08 quiet    PRIVATE, 05 doesn't follow. On N1 (not 05's) and on N3 (05's own)
--   09 pal      PRIVATE, 05 follows. On N1
--   0a outsider not tagged anywhere
--   0b hush     PRIVATE, 05 doesn't follow. On N1 only

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(37);

-- Helpers ----------------------------------------------------------------------------------
create function pg_temp.u(p text) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-00000000ad' || p)::uuid;
$$;
create function pg_temp.n(p text) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-b000-00000000ad' || p)::uuid;
$$;

-- Run p_sql as p_uid (p_role), back to postgres after. Returns the first column of the first row
-- as text, or 'ERROR <sqlstate>'.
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

-- The same for a write with no result: 'ok' or 'ERROR <sqlstate>'.
create function pg_temp.run(p_uid uuid, p_sql text)
returns text language plpgsql as $$
declare
  v_me  text := current_user;
  v_out text := 'ok';
begin
  perform set_config('request.jwt.claims',
                     json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  begin
    set local role authenticated;
    execute p_sql;
  exception when others then
    v_out := 'ERROR ' || sqlstate;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  return v_out;
end $$;

-- Fixtures (as postgres) ---------------------------------------------------------------------
insert into auth.users (id, email)
select pg_temp.u(x), 'audit-' || x || '@test.local'
from unnest(array['01','02','03','04','05','06','07','08','09','0a','0b']) as x;

insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'AUDIT-TEST'
from auth.users u
where u.email like 'audit-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name)
select pg_temp.u(x), 'test_audit_' || x, 'Audit ' || x
from unnest(array['01','02','03','04','05','06','07','08','09','0a','0b']) as x
on conflict (id) do nothing;

-- Follows before the accounts go private (the follow gate refuses a direct follow of a private
-- account; as postgres, is_private can be set directly).
insert into public.follows (follower_id, following_id) values
  (pg_temp.u('07'), pg_temp.u('06')),
  (pg_temp.u('05'), pg_temp.u('09'));
update public.users set is_private = true
where id in (pg_temp.u('06'), pg_temp.u('08'), pg_temp.u('09'), pg_temp.u('0b'));

insert into public.nights (id, user_id, title, person, date, visibility) values
  (pg_temp.n('01'), pg_temp.u('01'), 'Audit night N1', '', '2026-12-10', 'public'),
  (pg_temp.n('02'), pg_temp.u('06'), 'Audit night N2', '', '2026-12-11', 'public'),
  (pg_temp.n('03'), pg_temp.u('05'), 'Audit night N3', '', '2026-12-01', 'public'),
  (pg_temp.n('09'), pg_temp.u('0a'), 'Outsider plain', '', '2026-12-10', 'public');

-- Tags go in before the blocks: the block guard trigger refuses a tag across a block.
insert into public.night_tags (night_id, tagged_user_id, tagged_by)
select pg_temp.n('01'), pg_temp.u(x), pg_temp.u('01')
from unnest(array['02','03','04','05','08','09','0b']) as x
union all
select pg_temp.n('02'), pg_temp.u(x), pg_temp.u('06')
from unnest(array['02','05','07']) as x
union all
select pg_temp.n('03'), pg_temp.u('08'), pg_temp.u('05');

insert into public.blocks (blocker_id, blocked_id) values
  (pg_temp.u('01'), pg_temp.u('03')),   -- the owner blocks 03
  (pg_temp.u('04'), pg_temp.u('01'));   -- 04 blocks the owner

insert into storage.objects (bucket_id, name) values
  ('night-photos', pg_temp.u('02')::text || '/' || pg_temp.n('01')::text || '/audit-contrib-n1.jpg'),
  ('night-photos', pg_temp.u('02')::text || '/' || pg_temp.n('02')::text || '/audit-contrib-n2.jpg'),
  ('avatars',      pg_temp.u('01')::text || '/audit-avatar.jpg');

-- The live avatars bucket has a read policy made in the dashboard that lets anyone list it.
-- Stand one in for it here (undone by the ROLLBACK), so the anon check below fails without the
-- fix. Skipped, with a note, if this role can't add policies on storage.objects.
do $$
begin
  create policy audit_test_dashboard_avatars_read on storage.objects
    for select to anon, authenticated
    using (bucket_id = 'avatars');
exception when others then
  raise notice 'Could not add the stand-in dashboard avatars policy (%); the anon check still runs.', sqlerrm;
end $$;


-- 1. Storage, night-photos: blocks and private accounts against the night's owner --------------
create function pg_temp.photo_count(p_uid uuid, p_file text) returns text language sql as $$
  select pg_temp.act(p_uid, format(
    'select count(*)::text from storage.objects where bucket_id = %L and name like %L',
    'night-photos', '%/' || p_file));
$$;

select is(pg_temp.photo_count(pg_temp.u('03'), 'audit-contrib-n1.jpg'), '0',
  '1: blocked by the night''s owner, still tagged: can''t read or sign a co-contributor''s photo');
select is(pg_temp.photo_count(pg_temp.u('04'), 'audit-contrib-n1.jpg'), '0',
  '1: blocked the night''s owner (other direction), still tagged: can''t read it either');
select is(pg_temp.photo_count(pg_temp.u('05'), 'audit-contrib-n1.jpg'), '1',
  '1: control: a tagged friend with no block still reads it');
select is(pg_temp.photo_count(pg_temp.u('01'), 'audit-contrib-n1.jpg'), '1',
  '1: control: the night''s owner still reads a contributor''s photo on their night');
select is(pg_temp.photo_count(pg_temp.u('02'), 'audit-contrib-n1.jpg'), '1',
  '1: control: the contributor still reads their own photo');
select is(pg_temp.photo_count(pg_temp.u('05'), 'audit-contrib-n2.jpg'), '0',
  '1: tagged on a private account''s night they don''t follow: can''t read a co-contributor''s photo');
select is(pg_temp.photo_count(pg_temp.u('07'), 'audit-contrib-n2.jpg'), '1',
  '1: control: a follower of the private owner still reads it');


-- 2. nights.tagged_from_night_id guard -------------------------------------------------------
create function pg_temp.copy_of(p_night text) returns uuid language sql as $$
  select n.tagged_from_night_id from public.nights n where n.id = pg_temp.n(p_night);
$$;
create function pg_temp.insert_copy(p_user text, p_night text, p_source text) returns text
language sql as $$
  select pg_temp.run(pg_temp.u(p_user), format(
    'insert into public.nights (id, user_id, title, person, date, visibility, tagged_from_night_id) '
    'values (%L, %L, %L, '''', ''2026-12-10'', ''public'', %L)',
    pg_temp.n(p_night), pg_temp.u(p_user), 'Copy ' || p_night, pg_temp.n(p_source)));
$$;

create temp table writes (k text primary key, out text) on commit drop;
insert into writes values
  ('friend',   pg_temp.insert_copy('05', '04', '01')),
  ('outsider', pg_temp.insert_copy('0a', '05', '01')),
  ('blocked',  pg_temp.insert_copy('03', '06', '01')),
  ('blocker',  pg_temp.insert_copy('04', '07', '01')),
  ('own',      pg_temp.insert_copy('01', '08', '01'));

select ok((select bool_and(out = 'ok') from writes),
  '2: every night is still saved (a bad link is dropped, not the night)');
select is(pg_temp.copy_of('04'), pg_temp.n('01'),
  '2: control: a tagged friend''s Rank it too copy keeps its link');
select is(pg_temp.copy_of('05'), null::uuid,
  '2: someone not tagged on the night can''t link to it (no spoofed "ranked by")');
select is(pg_temp.copy_of('06'), null::uuid,
  '2: tagged, but blocked by the night''s owner: no link');
select is(pg_temp.copy_of('07'), null::uuid,
  '2: tagged, but has blocked the night''s owner: no link');
select is(pg_temp.copy_of('08'), null::uuid,
  '2: the owner can''t make their own night a copy of itself');

select is(pg_temp.run(pg_temp.u('0a'), format(
            'update public.nights set tagged_from_night_id = %L where id = %L', pg_temp.n('01'), pg_temp.n('09'))),
          'ok', '2: an update setting the link is not an error');
select is(pg_temp.copy_of('09'), null::uuid,
  '2: ... but an outsider can''t add the link by updating their night either');

select is(pg_temp.run(pg_temp.u('05'), format(
            'update public.nights set title = %L where id = %L', 'Copy renamed', pg_temp.n('04'))),
          'ok', '2: control: editing a linked copy works');
select is(pg_temp.copy_of('04'), pg_temp.n('01'), '2: control: and keeps its link');

insert into public.nights (id, user_id, title, person, date, visibility, tagged_from_night_id)
values (pg_temp.n('0a'), pg_temp.u('0a'), 'Fixture copy', '', '2026-12-10', 'public', pg_temp.n('01'));
select is(pg_temp.copy_of('0a'), pg_temp.n('01'),
  '2: control: postgres (dashboard, fixtures) is not checked');


-- 3. compare_night: the private-account check on the owner -----------------------------------
select is(pg_temp.act(pg_temp.u('05'), format('select count(*)::text from public.compare_night(%L)', pg_temp.n('02'))),
  '0', '3: tagged, but doesn''t follow the private owner: no rows at all');
select is(pg_temp.act(pg_temp.u('07'), format('select bool_or(is_owner)::text from public.compare_night(%L)', pg_temp.n('02'))),
  'true', '3: control: a follower of the private owner gets the comparison, owner row included');
select is(pg_temp.act(pg_temp.u('06'), format('select bool_or(is_owner)::text from public.compare_night(%L)', pg_temp.n('02'))),
  'true', '3: control: the private owner gets their own comparison');
select ok(pg_temp.act(pg_temp.u('05'), format('select count(*)::text from public.compare_night(%L)', pg_temp.n('01')))::int > 0,
  '3: control: the same friend still compares a public account''s night they''re tagged on');


-- 4. own_people: private accounts the caller doesn't follow ------------------------------------
create temp table op (j jsonb) on commit drop;
insert into op select pg_temp.act(pg_temp.u('05'), format('select public.own_people(%L)::text', pg_temp.u('05')))::jsonb;
create function pg_temp.person(p text) returns jsonb language sql as $$
  select e from op, jsonb_array_elements(op.j -> 'lore') e where e ->> 'user_id' = pg_temp.u(p)::text;
$$;

select ok(pg_temp.person('0b') is null,
  '4: a private account I don''t follow, only on someone else''s night with me, is left out');
select ok((select position(pg_temp.u('0b')::text in j::text) = 0 from op),
  '4: ... and its id appears nowhere in the answer');
select is((pg_temp.person('08') ->> 'nights_together')::int, 1,
  '4: a private account I don''t follow counts only my own night with them (N3), not N1');
select is(pg_temp.person('08') ->> 'last_night_at', '2026-12-01',
  '4: ... its last night is my own N3, not the newer N1');
select is(pg_temp.person('08') ->> 'last_night_title', 'Audit night N3',
  '4: ... and the title shown is my own night''s');
select ok(pg_temp.person('09') is not null and (pg_temp.person('09') ->> 'i_follow')::boolean,
  '4: control: a private account I follow still counts from a friend''s night');
select ok(pg_temp.person('01') is not null and pg_temp.person('02') is not null,
  '4: control: public accounts on a friend''s night still count');


-- 5. PUBLIC EXECUTE on lore_private.friends_of and badge_metrics -------------------------------
select ok(not exists (select 1 from pg_proc p, aclexplode(p.proacl) a
                      where p.oid in ('lore_private.friends_of(uuid)'::regprocedure,
                                      'lore_private.badge_metrics(uuid)'::regprocedure)
                        and a.grantee = 0 and a.privilege_type = 'EXECUTE')
          and (select bool_and(p.proacl is not null) from pg_proc p
               where p.oid in ('lore_private.friends_of(uuid)'::regprocedure,
                               'lore_private.badge_metrics(uuid)'::regprocedure)),
  '5: PUBLIC can''t execute friends_of or badge_metrics');
select ok(not has_function_privilege('anon', 'lore_private.friends_of(uuid)', 'EXECUTE')
          and not has_function_privilege('authenticated', 'lore_private.friends_of(uuid)', 'EXECUTE')
          and not has_function_privilege('anon', 'lore_private.badge_metrics(uuid)', 'EXECUTE')
          and not has_function_privilege('authenticated', 'lore_private.badge_metrics(uuid)', 'EXECUTE')
          and has_function_privilege('service_role', 'lore_private.friends_of(uuid)', 'EXECUTE')
          and has_function_privilege('service_role', 'lore_private.badge_metrics(uuid)', 'EXECUTE'),
  '5: only service_role (and the owner) may run them');
select is(pg_temp.act(pg_temp.u('05'), format('select count(*)::text from lore_private.friends_of(%L)', pg_temp.u('09'))),
  'ERROR 42501', '5: a signed-in user can''t read someone else''s follow graph through friends_of');
select ok(pg_temp.act(pg_temp.u('05'), 'select count(*)::text from public.my_badge_progress()') !~ '^ERROR',
  '5: control: my_badge_progress (SECURITY DEFINER, calls badge_metrics) still works');


-- 6. Storage, avatars: no listing for anon ---------------------------------------------------
-- Two restrictive night-photos / night-cards rules apply to anon and call
-- friend_profiles_can_view, which 20261209160000 took away from anon; with that, every anon
-- Storage read errors before the avatars rule is even reached, and this check would pass with or
-- without the fix. Give anon EXECUTE back for this transaction (the ROLLBACK undoes it), the
-- state in which the audit saw anon list avatars, so the result is the avatars rule's alone.
grant execute on function public.friend_profiles_can_view(uuid) to anon;
grant execute on function public.friend_profiles_can_view_night(uuid) to anon;
select ok(exists (select 1 from pg_policies p
                  where p.schemaname = 'storage' and p.tablename = 'objects'
                    and p.policyname = 'lore_avatars_hide_from_anon'
                    and p.permissive = 'RESTRICTIVE' and p.cmd = 'SELECT'
                    and p.roles = array['anon']::name[]),
  '6: a restrictive read rule for anon on storage.objects covers avatars');
select is(pg_temp.act(null, 'select count(*)::text from storage.objects where bucket_id = ''avatars''', 'anon'),
  '0', '6: signed out: the avatars bucket can''t be listed');
select is(pg_temp.act(pg_temp.u('01'),
            format('select count(*)::text from storage.objects where bucket_id = ''avatars'' and name = %L',
                   pg_temp.u('01')::text || '/audit-avatar.jpg')),
  '1', '6: control: a signed-in user still reads their own avatar row (the upload upsert needs it)');
select is((select b.public from storage.buckets b where b.id = 'avatars'), true,
  '6: control: avatars stay a public bucket, so avatar links still show to everyone');

select * from finish();

rollback;
