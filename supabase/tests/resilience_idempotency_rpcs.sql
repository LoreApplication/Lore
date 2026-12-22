-- supabase/tests/resilience_idempotency_rpcs.sql
--
-- pgTAP tests for supabase/migrations/20261222160000_resilience_idempotency_rpcs.sql:
--   * set_reaction: sets, changes and takes back in one go; a refused change keeps the old
--     reaction; the same one twice is one row; RLS still decides;
--   * night_comments.client_id: the same comment sent twice is one row; builds without it still
--     post, and two people's ids never clash;
--   * accept_follow: works, works again, and still says no when nobody asked or there's a block;
--   * save_ranked_copy: one copy per person and night, whoever asks twice; and the insert old
--     builds make keeps a second night, without the link;
--   * nobody signed out can call any of it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/resilience_idempotency_rpcs.sql
-- One transaction: everything it makes goes at ROLLBACK.
--
-- People (all public accounts)
--   a   owns a1 and a2; b and t are tagged on both
--   b, t   follow a
--   r   asked to follow a
--   x   a stranger

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';
set local client_min_messages = warning;

select plan(51);

-- Fixture ---------------------------------------------------------------------------------
create temp table person (who text primary key, id uuid) on commit drop;
insert into person values
  ('a', '00000000-0000-4000-a000-0000000082a1'),
  ('b', '00000000-0000-4000-a000-0000000082b1'),
  ('t', '00000000-0000-4000-a000-0000000082e1'),
  ('r', '00000000-0000-4000-a000-0000000082c1'),
  ('x', '00000000-0000-4000-a000-0000000082d1');

insert into auth.users (id, email)
select p.id, 'resil-' || p.who || '@test.local' from person p;
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, p.id, 'RESIL-TEST' from person p
where not exists (select 1 from public.invites i where i.invitee_id = p.id);
insert into public.users (id, username, display_name)
select p.id, 'test_resil_' || p.who, 'Resil ' || upper(p.who) from person p
on conflict (id) do nothing;
update public.users set is_private = false where id in (select id from person);

create function pg_temp.id_of(p_who text) returns uuid
language sql as $f$ select p.id from pg_temp.person p where p.who = p_who $f$;

insert into public.nights (id, user_id, title, person, date, visibility) values
  ('00000000-0000-4000-b000-0000000082a1', pg_temp.id_of('a'), 'Night a1', '', '2026-12-18', 'public'),
  ('00000000-0000-4000-b000-0000000082a2', pg_temp.id_of('a'), 'Night a2', '', '2026-12-19', 'public');
insert into public.follows (follower_id, following_id) values
  (pg_temp.id_of('b'), pg_temp.id_of('a')), (pg_temp.id_of('t'), pg_temp.id_of('a'));
insert into public.night_tags (night_id, tagged_user_id, tagged_by)
select n.id, pg_temp.id_of(w.who), pg_temp.id_of('a')
from public.nights n cross join (values ('b'), ('t')) w(who)
where n.user_id = pg_temp.id_of('a');
insert into public.follow_requests (requester_id, target_id) values (pg_temp.id_of('r'), pg_temp.id_of('a'));

-- Runs one query as someone signed in. Returns its first column as text ('null' for null, '-'
-- for no row), or 'error <sqlstate>'.
create function pg_temp.ask(p_who text, p_sql text) returns text
language plpgsql
as $f$
declare
  v_me text := current_user;
  v_out text;
  v_n bigint;
begin
  begin
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub', pg_temp.id_of(p_who), 'role', 'authenticated')::text, true);
    set local role authenticated;
    execute p_sql into v_out;
    get diagnostics v_n = row_count;
    execute format('set local role %I', v_me);
    perform set_config('request.jwt.claims', '', true);
    return case when v_n = 0 then '-' else coalesce(v_out, 'null') end;
  exception when others then
    execute format('set local role %I', v_me);
    perform set_config('request.jwt.claims', '', true);
    return 'error ' || sqlstate;
  end;
end $f$;

create function pg_temp.react(p_who text, p_kind text) returns text
language sql as $f$
  select pg_temp.ask(p_who, format('select public.set_reaction(%L, %L)', '00000000-0000-4000-b000-0000000082a1', p_kind))
$f$;

create function pg_temp.reaction_of(p_who text) returns text
language sql as $f$
  select coalesce(string_agg(l.kind, ',' order by l.kind), 'none') from public.night_likes l
  where l.user_id = pg_temp.id_of(p_who) and l.night_id = '00000000-0000-4000-b000-0000000082a1'
$f$;

-- 1. set_reaction --------------------------------------------------------------------------
select is(pg_temp.react('b', 'legendary'), 'legendary', 'a first reaction is set');
select is(pg_temp.reaction_of('b'), 'legendary', '... and stored');
select is(pg_temp.react('b', 'legendary'), 'legendary', 'the same one sent again is fine');
select is(pg_temp.reaction_of('b'), 'legendary', '... and still one row');
select is(pg_temp.react('b', 'next'), 'next', 'a change goes through');
select is(pg_temp.reaction_of('b'), 'next', '... replacing the old one');
select is(pg_temp.react('b', 'nonsense'), 'error 23514', 'an unknown reaction is refused');
select is(pg_temp.reaction_of('b'), 'next', '... and the old one is still there');
delete from public.night_tags where tagged_user_id = pg_temp.id_of('b')
  and night_id = '00000000-0000-4000-b000-0000000082a1';
select is(pg_temp.react('b', 'there'), 'error 42501', '"I was there" from someone not on the night is refused');
select is(pg_temp.reaction_of('b'), 'next', '... and the old one is still there');
insert into public.night_tags (night_id, tagged_user_id, tagged_by)
values ('00000000-0000-4000-b000-0000000082a1', pg_temp.id_of('b'), pg_temp.id_of('a'));
select is(pg_temp.react('b', 'there'), 'there', 'on the night, it is allowed');
select is(pg_temp.react('t', 'legendary'), 'legendary', 'someone else reacts too');
select is(pg_temp.react('b', null), 'null', 'taking it back');
select is(pg_temp.reaction_of('b'), 'none', '... removes it');
select is(pg_temp.reaction_of('t'), 'legendary', '... and only yours');
select is(pg_temp.react('b', null), 'null', 'taking it back again is fine');
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.id_of('a'), pg_temp.id_of('x'));
select is(pg_temp.react('x', 'legendary'), 'error 42501', 'someone who can''t see the night can''t react to it');
delete from public.blocks where blocker_id = pg_temp.id_of('a');

-- Builds already out: DELETE then INSERT.
select is(pg_temp.ask('b', format('insert into public.night_likes (night_id, user_id, kind) values (%L, %L, ''next'') returning kind',
                                  '00000000-0000-4000-b000-0000000082a1', pg_temp.id_of('b'))),
          'next', 'an old build''s own insert still works');

-- 2. night_comments.client_id ----------------------------------------------------------------
create function pg_temp.comment(p_who text, p_body text, p_client text) returns text
language sql as $f$
  select pg_temp.ask(p_who, format(
    'insert into public.night_comments (night_id, user_id, body, client_id) values (%L, %L, %L, %L)
     on conflict (user_id, client_id) do nothing returning body',
    '00000000-0000-4000-b000-0000000082a1', pg_temp.id_of(p_who), p_body, p_client))
$f$;
create function pg_temp.comments(p_who text) returns int
language sql as $f$
  select count(*)::int from public.night_comments c where c.user_id = pg_temp.id_of(p_who)
$f$;

select is(pg_temp.comment('b', 'great night', '00000000-0000-4000-c000-000000008201'), 'great night', 'a comment posts with its id');
select is(pg_temp.comment('b', 'great night', '00000000-0000-4000-c000-000000008201'), '-', 'sent again: nothing new');
select is(pg_temp.comments('b'), 1, '... one comment');
select is(pg_temp.ask('b', format('select c.body from public.night_comments c where c.user_id = %L and c.client_id = %L',
                                  pg_temp.id_of('b'), '00000000-0000-4000-c000-000000008201')),
          'great night', '... and the app can find it by its id');
select is(pg_temp.comment('b', 'great night', '00000000-0000-4000-c000-000000008202'), 'great night', 'the same words meant twice post twice');
select is(pg_temp.comment('t', 'same id', '00000000-0000-4000-c000-000000008201'), 'same id', 'another person''s id never clashes');
select is(pg_temp.ask('t', format('insert into public.night_comments (night_id, user_id, body) values (%L, %L, ''old build'') returning body',
                                  '00000000-0000-4000-b000-0000000082a1', pg_temp.id_of('t'))),
          'old build', 'an old build posts without an id');
select is(pg_temp.ask('t', format('insert into public.night_comments (night_id, user_id, body) values (%L, %L, ''old build'') returning body',
                                  '00000000-0000-4000-b000-0000000082a1', pg_temp.id_of('t'))),
          'old build', '... as often as it likes');
select is(pg_temp.comments('t'), 3, '... every one kept');
select is(pg_temp.ask('x', format('insert into public.night_comments (night_id, user_id, body, client_id) values (%L, %L, ''as b'', %L) returning body',
                                  '00000000-0000-4000-b000-0000000082a1', pg_temp.id_of('b'), '00000000-0000-4000-c000-000000008209')),
          'error 42501', 'nobody comments as someone else');

-- 3. accept_follow ---------------------------------------------------------------------------
create function pg_temp.accept(p_who text) returns text
language sql as $f$ select pg_temp.ask('a', format('select public.accept_follow(%L)', pg_temp.id_of(p_who))) $f$;
create function pg_temp.follows_a(p_who text) returns int
language sql as $f$
  select count(*)::int from public.follows f
  where f.follower_id = pg_temp.id_of(p_who) and f.following_id = pg_temp.id_of('a')
$f$;

select is(pg_temp.accept('r'), 'true', 'a waiting request is accepted');
select is(pg_temp.follows_a('r'), 1, '... and they follow');
select is(pg_temp.accept('r'), 'true', 'accepting again is fine');
select is(pg_temp.follows_a('r'), 1, '... and still one follow');
select is(pg_temp.ask('a', format('select public.accept_follow_request(%L)', pg_temp.id_of('r'))), 'false',
          'the function old builds call answers as it did');
select is(pg_temp.accept('x'), 'false', 'nobody asked: no');
select is(pg_temp.follows_a('x'), 0, '... and no follow was made');
insert into public.follow_requests (requester_id, target_id) values (pg_temp.id_of('x'), pg_temp.id_of('a'));
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.id_of('a'), pg_temp.id_of('x'));
select is(pg_temp.accept('x'), 'false', 'someone blocked since: no');
select is(pg_temp.follows_a('x'), 0, '... and no follow');

-- 4. One copy of a night -----------------------------------------------------------------------
create function pg_temp.copy(p_who text, p_id text, p_source text) returns text
language sql as $f$
  select pg_temp.ask(p_who, format(
    'select c.night_id || '' '' || c.created from public.save_ranked_copy(%L, %L, ''Mine'', '''', ''2026-12-18'', 8.5, ''loved'', 0) c',
    p_id, p_source))
$f$;
create function pg_temp.copies(p_who text, p_source text) returns int
language sql as $f$
  select count(*)::int from public.nights n
  where n.user_id = pg_temp.id_of(p_who) and n.tagged_from_night_id = p_source::uuid
$f$;

select is(pg_temp.copy('b', '00000000-0000-4000-b000-0000000082b1', '00000000-0000-4000-b000-0000000082a1'),
          '00000000-0000-4000-b000-0000000082b1 true', 'a first copy is made');
select is((select n.title || ' ' || n.bucket || ' ' || n.rank_index || ' ' || n.score from public.nights n
           where n.id = '00000000-0000-4000-b000-0000000082b1'), 'Mine loved 0 8.5', '... as it was sent');
select is(pg_temp.copy('b', '00000000-0000-4000-b000-0000000082b1', '00000000-0000-4000-b000-0000000082a1'),
          '00000000-0000-4000-b000-0000000082b1 false', 'the same save again: the same night');
select is(pg_temp.copy('b', '00000000-0000-4000-b000-0000000082b2', '00000000-0000-4000-b000-0000000082a1'),
          '00000000-0000-4000-b000-0000000082b1 false', 'a second copy: the first one is handed back');
select is((select count(*)::int from public.nights n where n.id = '00000000-0000-4000-b000-0000000082b2'), 0, '... and nothing is written');
select is(pg_temp.copy('b', '00000000-0000-4000-b000-0000000082b3', '00000000-0000-4000-b000-0000000082a2'),
          '00000000-0000-4000-b000-0000000082b3 true', 'another night is another copy');
select is(pg_temp.copy('t', '00000000-0000-4000-b000-0000000082e1', '00000000-0000-4000-b000-0000000082a1'),
          '00000000-0000-4000-b000-0000000082e1 true', 'another person has their own');
select is(pg_temp.copy('x', '00000000-0000-4000-b000-0000000082b1', '00000000-0000-4000-b000-0000000082a1'),
          'error 23505', 'someone else''s night id is never handed over');

-- Builds already out insert the copy themselves.
select is(pg_temp.ask('b', format('insert into public.nights (id, user_id, title, person, date, tagged_from_night_id)
                                   values (%L, %L, ''Again'', '''', ''2026-12-18'', %L) returning coalesce(tagged_from_night_id::text, ''no link'')',
                                  '00000000-0000-4000-b000-0000000082b4', pg_temp.id_of('b'), '00000000-0000-4000-b000-0000000082a1')),
          'no link', 'an old build''s second copy is saved without the link');
select is(pg_temp.copies('b', '00000000-0000-4000-b000-0000000082a1'), 1, '... so there is one copy');
delete from public.nights where id = '00000000-0000-4000-b000-0000000082b1';
select is(pg_temp.ask('b', format('insert into public.nights (id, user_id, title, person, date, tagged_from_night_id)
                                   values (%L, %L, ''After'', '''', ''2026-12-18'', %L) returning coalesce(tagged_from_night_id::text, ''no link'')',
                                  '00000000-0000-4000-b000-0000000082b5', pg_temp.id_of('b'), '00000000-0000-4000-b000-0000000082a1')),
          '00000000-0000-4000-b000-0000000082a1', 'with the copy deleted, an old build''s new one links');

-- 5. Signed out --------------------------------------------------------------------------------
select ok(not has_function_privilege('anon', 'public.set_reaction(uuid, text)', 'execute'), 'signed out: no set_reaction');
select ok(not has_function_privilege('anon', 'public.accept_follow(uuid)', 'execute'), 'signed out: no accept_follow');
select ok(not has_function_privilege('anon', 'public.save_ranked_copy(uuid, uuid, text, text, text, double precision, text, integer)', 'execute'),
          'signed out: no save_ranked_copy');

select * from finish();
rollback;
