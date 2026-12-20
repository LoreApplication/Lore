-- supabase/tests/hall_of_fame.sql
--
-- pgTAP tests for supabase/migrations/20261219200000_hall_of_fame_reactions.sql:
--   * nights.hall_of_fame_at: owner-only, stamped by the server, at most hall_of_fame_per_year
--     new marks per calendar year of the night's date (a date edit never fails the save);
--   * who can see a mark: the night's readers only (a private night hides it);
--   * night_hall_of_fame: names the people whose side of the night is in their Hall of Fame
--     (the night and its Rank it too copies), only through nights the caller may read, and
--     never across a block;
--   * night_likes.kind: old likes are Legendary, unknown words are refused, and "I was there"
--     is only for people on the night;
--   * the tunables match LoreCore (HallOfFame.perYearLimit 5, FriendRank.showMax 10).
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/hall_of_fame.sql
-- One transaction: everything it makes goes at ROLLBACK.
--
-- People (all public accounts)
--   a   owns nights a1..a7 (a1..a6 in 2026, a7 in 2025; a6 is "Only me")
--   b   was on a1: b1 is b's Rank it too copy of it
--   f   follows a and b
--   t   follows a, tagged on a1 (no copy of their own)
--   x   a stranger (reads nothing private)

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';
set local client_min_messages = warning;

select plan(32);

-- Fixture ---------------------------------------------------------------------------------
create temp table person (who text primary key, id uuid) on commit drop;
insert into person values
  ('a', '00000000-0000-4000-a000-0000000071a1'),
  ('b', '00000000-0000-4000-a000-0000000071b1'),
  ('f', '00000000-0000-4000-a000-0000000071f1'),
  ('t', '00000000-0000-4000-a000-0000000071e1'),
  ('x', '00000000-0000-4000-a000-0000000071d1');

insert into auth.users (id, email)
select p.id, 'hof-' || p.who || '@test.local' from person p;
-- users_require_invite refuses a public.users row without an invites row for it.
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, p.id, 'HOF-TEST' from person p
where not exists (select 1 from public.invites i where i.invitee_id = p.id);
insert into public.users (id, username, display_name)
select p.id, 'test_hof_' || p.who, 'Hof ' || upper(p.who) from person p
on conflict (id) do nothing;
update public.users set is_private = false where id in (select id from person);

create temp table night (tag text primary key, id uuid, owner text, day text, vis text) on commit drop;
insert into night values
  ('a1', '00000000-0000-4000-b000-0000000071a1', 'a', '2026-12-18', 'public'),
  ('a2', '00000000-0000-4000-b000-0000000071a2', 'a', '2026-11-14', 'public'),
  ('a3', '00000000-0000-4000-b000-0000000071a3', 'a', '2026-10-31', 'public'),
  ('a4', '00000000-0000-4000-b000-0000000071a4', 'a', '2026-07-11', 'public'),
  ('a5', '00000000-0000-4000-b000-0000000071a5', 'a', '2026-05-16', 'public'),
  ('a6', '00000000-0000-4000-b000-0000000071a6', 'a', '2026-03-06', 'private'),
  ('a7', '00000000-0000-4000-b000-0000000071a7', 'a', '2025-12-31', 'public'),
  ('b1', '00000000-0000-4000-b000-0000000071b1', 'b', '2026-12-18', 'public');

insert into public.nights (id, user_id, title, person, date, visibility, rank_index)
select n.id, (select p.id from person p where p.who = n.owner), 'Night ' || n.tag, '', n.day, n.vis,
       row_number() over (partition by n.owner order by n.tag)::int - 1
from night n;
update public.nights set tagged_from_night_id = '00000000-0000-4000-b000-0000000071a1'
where id = '00000000-0000-4000-b000-0000000071b1';

-- t follows a too: reacting at all needs the night's owner followed (night_likes_insert,
-- 20261208080000_night_likes_comments.sql), tagged or not. Being tagged is what "I was there" adds.
insert into public.follows (follower_id, following_id) values
  ('00000000-0000-4000-a000-0000000071f1', '00000000-0000-4000-a000-0000000071a1'),
  ('00000000-0000-4000-a000-0000000071f1', '00000000-0000-4000-a000-0000000071b1'),
  ('00000000-0000-4000-a000-0000000071e1', '00000000-0000-4000-a000-0000000071a1');
insert into public.night_tags (night_id, tagged_user_id, tagged_by) values
  ('00000000-0000-4000-b000-0000000071a1', '00000000-0000-4000-a000-0000000071e1', '00000000-0000-4000-a000-0000000071a1'),
  ('00000000-0000-4000-b000-0000000071a1', '00000000-0000-4000-a000-0000000071b1', '00000000-0000-4000-a000-0000000071a1');

create function pg_temp.id_of(p_who text) returns uuid
language sql as $f$ select p.id from pg_temp.person p where p.who = p_who $f$;

create function pg_temp.night_of(p_tag text) returns uuid
language sql as $f$ select n.id from pg_temp.night n where n.tag = p_tag $f$;

-- Runs one statement as someone signed in. Returns the number of rows it touched, or
-- 'error <sqlstate>'.
create function pg_temp.as_user(p_who text, p_sql text) returns text
language plpgsql
as $f$
declare
  v_me text := current_user;
  v_id uuid := pg_temp.id_of(p_who);
  v_n  bigint;
begin
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', v_id, 'role', 'authenticated')::text, true);
    set local role authenticated;
    execute p_sql;
    get diagnostics v_n = row_count;
    execute format('set local role %I', v_me);
    perform set_config('request.jwt.claims', '', true);
    return v_n::text;
  exception when others then
    execute format('set local role %I', v_me);
    perform set_config('request.jwt.claims', '', true);
    return 'error ' || sqlstate;
  end;
end $f$;

-- Rows of one query run as someone, as jsonb, collected per step.
create temp table got (step text, r jsonb) on commit drop;
grant all on got to authenticated;

create function pg_temp.collect(p_step text, p_who text, p_sql text) returns void
language plpgsql
as $f$
declare
  v_me text := current_user;
  v_id uuid := pg_temp.id_of(p_who);
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_id, 'role', 'authenticated')::text, true);
  set local role authenticated;
  execute format('insert into pg_temp.got select %L, to_jsonb(q) from (%s) q', p_step, p_sql);
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
end $f$;

create function pg_temp.users_in(p_step text) returns text[]
language sql as $f$
  select coalesce(array_agg(g.r ->> 'username' order by g.r ->> 'username'), '{}')
  from pg_temp.got g where g.step = p_step
$f$;

create function pg_temp.mark_sql(p_tag text, p_on boolean) returns text
language sql as $f$
  select format('update public.nights set hall_of_fame_at = %s where id = %L',
                case when p_on then '''2020-01-01 00:00:00+00''' else 'null' end, pg_temp.night_of(p_tag))
$f$;

-- 1. Tunables match LoreCore ---------------------------------------------------------------------
select is((select a.value from public.algo_params a where a.key = 'hall_of_fame_per_year')::int, 5,
          'hall_of_fame_per_year is 5 (LoreCore HallOfFame.perYearLimit)');
select is((select a.value from public.algo_params a where a.key = 'friend_rank_show_max')::int, 10,
          'friend_rank_show_max is 10 (LoreCore FriendRank.showMax)');

-- 2. Owner-only, stamped by the server ----------------------------------------------------------
select is((select n.hall_of_fame_at from public.nights n where n.id = pg_temp.night_of('a1')), null,
          'no night is in a Hall of Fame by default');
select is(pg_temp.as_user('f', pg_temp.mark_sql('a1', true)), '0', 'a follower can''t mark someone else''s night');
select is(pg_temp.as_user('b', pg_temp.mark_sql('a1', true)), '0', 'nor can someone who was on it');
select is(pg_temp.as_user('a', pg_temp.mark_sql('a1', true)), '1', 'the owner can');
select ok((select n.hall_of_fame_at > now() - interval '1 minute' from public.nights n where n.id = pg_temp.night_of('a1')),
          'the server stamps it now: the client''s 2020 date is ignored');

-- 3. At most 5 a year ---------------------------------------------------------------------------
select is(pg_temp.as_user('a', pg_temp.mark_sql('a2', true)), '1', '2nd of 2026');
select is(pg_temp.as_user('a', pg_temp.mark_sql('a3', true)), '1', '3rd of 2026');
select is(pg_temp.as_user('a', pg_temp.mark_sql('a4', true)), '1', '4th of 2026');
select is(pg_temp.as_user('a', pg_temp.mark_sql('a5', true)), '1', '5th of 2026');
select is(pg_temp.as_user('a', pg_temp.mark_sql('a6', true)), 'error P0001', 'a 6th 2026 night is refused (hall_of_fame_full)');
select is(pg_temp.as_user('a', pg_temp.mark_sql('a7', true)), '1', 'a 2025 night counts for 2025');
select is(pg_temp.as_user('a', format('update public.nights set title = %L where id = %L', 'Renamed', pg_temp.night_of('a1'))),
          '1', 'editing a marked night in a full year still saves');
select is(pg_temp.as_user('a', format('update public.nights set date = %L where id = %L', '2025-12-30', pg_temp.night_of('a5'))),
          '1', 'moving a marked night into another year still saves');
select isnt((select n.hall_of_fame_at from public.nights n where n.id = pg_temp.night_of('a5')), null,
            '... and keeps its mark');
select is(pg_temp.as_user('a', pg_temp.mark_sql('a6', true)), '1', 'that made room in 2026: the 6th goes in now');
select is(pg_temp.as_user('a', pg_temp.mark_sql('a2', false)), '1', 'taking one out works');
select is((select count(*)::int from public.nights n where n.user_id = pg_temp.id_of('a')
           and n.hall_of_fame_at is not null and n.date like '2026-%'), 4, '2026 now holds 4');

-- 4. Who can see a mark -------------------------------------------------------------------------
do $$ begin perform pg_temp.collect('f-reads-a1', 'f',
  format('select n.hall_of_fame_at is not null as marked from public.nights n where n.id = %L', pg_temp.night_of('a1'))); end $$;
select is((select (g.r ->> 'marked')::boolean from got g where g.step = 'f-reads-a1'), true,
          'a follower sees the owner''s mark on a night they can read');
do $$ begin perform pg_temp.collect('f-reads-a6', 'f',
  format('select n.id from public.nights n where n.id = %L', pg_temp.night_of('a6'))); end $$;
select is((select count(*)::int from got g where g.step = 'f-reads-a6'), 0,
          'an "Only me" night (and its mark) stays the owner''s');

-- 5. night_hall_of_fame --------------------------------------------------------------------------
update public.nights set hall_of_fame_at = now() where id = pg_temp.night_of('b1');   -- b's side of a1

do $$ begin perform pg_temp.collect('f-a1', 'f',
  format('select * from public.night_hall_of_fame(array[%L]::uuid[])', pg_temp.night_of('a1'))); end $$;
select is(pg_temp.users_in('f-a1'), array['test_hof_a', 'test_hof_b'],
          'on a1: the owner, and b through b''s Rank it too copy');
do $$ begin perform pg_temp.collect('b-b1', 'b',
  format('select * from public.night_hall_of_fame(array[%L]::uuid[])', pg_temp.night_of('b1'))); end $$;
select is(pg_temp.users_in('b-b1'), array['test_hof_a', 'test_hof_b'],
          'on b''s copy: b, and the night it came from');
do $$ begin perform pg_temp.collect('f-a3', 'f',
  format('select * from public.night_hall_of_fame(array[%L]::uuid[])', pg_temp.night_of('a3'))); end $$;
select is(pg_temp.users_in('f-a3'), array['test_hof_a'], 'a night with no copies: just its owner');

update public.nights set visibility = 'private' where id = pg_temp.night_of('b1');
do $$ begin perform pg_temp.collect('f-a1-private', 'f',
  format('select * from public.night_hall_of_fame(array[%L]::uuid[])', pg_temp.night_of('a1'))); end $$;
select is(pg_temp.users_in('f-a1-private'), array['test_hof_a'], 'b''s copy goes "Only me": b''s mark goes with it');
update public.nights set visibility = 'public' where id = pg_temp.night_of('b1');

insert into public.blocks (blocker_id, blocked_id) values (pg_temp.id_of('b'), pg_temp.id_of('f'));
do $$ begin perform pg_temp.collect('f-a1-blocked', 'f',
  format('select * from public.night_hall_of_fame(array[%L]::uuid[])', pg_temp.night_of('a1'))); end $$;
select is(pg_temp.users_in('f-a1-blocked'), array['test_hof_a'], 'b blocked f: f never sees b''s mark');
delete from public.blocks where blocker_id = pg_temp.id_of('b');

do $$ begin perform pg_temp.collect('x-a6', 'x',
  format('select * from public.night_hall_of_fame(array[%L]::uuid[])', pg_temp.night_of('a6'))); end $$;
select is(pg_temp.users_in('x-a6'), '{}'::text[], 'a night you can''t read: nobody');

-- 6. Reactions: night_likes.kind --------------------------------------------------------------
select is(pg_temp.as_user('f', format('insert into public.night_likes (night_id, user_id) values (%L, %L)',
                                      pg_temp.night_of('a1'), pg_temp.id_of('f'))), '1', 'a like with no word');
select is((select l.kind from public.night_likes l where l.night_id = pg_temp.night_of('a1') and l.user_id = pg_temp.id_of('f')),
          'legendary', '... is a Legendary');
select is(pg_temp.as_user('f', format('insert into public.night_likes (night_id, user_id, kind) values (%L, %L, %L)',
                                      pg_temp.night_of('a2'), pg_temp.id_of('f'), 'bogus')), 'error 23514', 'an unknown word is refused');
select is(pg_temp.as_user('f', format('insert into public.night_likes (night_id, user_id, kind) values (%L, %L, %L)',
                                      pg_temp.night_of('a3'), pg_temp.id_of('f'), 'there')), 'error 42501',
          '"I was there" from someone who wasn''t tagged is refused');
select is(pg_temp.as_user('t', format('insert into public.night_likes (night_id, user_id, kind) values (%L, %L, %L)',
                                      pg_temp.night_of('a1'), pg_temp.id_of('t'), 'there')), '1',
          '"I was there" from someone tagged on the night');

select * from finish();
rollback;
