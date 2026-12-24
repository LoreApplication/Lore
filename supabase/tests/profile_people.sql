-- supabase/tests/profile_people.sql
--
-- pgTAP tests for supabase/migrations/20261224180000_profile_people.sql: everyone on someone's
-- People tab. Never live: a local stack or a branch DB, as postgres (`supabase test db`). One
-- transaction, undone by the final ROLLBACK.
--
-- People: pg_temp.u(n) = 00000000-0000-4000-a000-000000d2XXXX.
--   1 P   the profile, public          2 V   the viewer, follows P and C
--   3 A   public                       4 B   private, V doesn't follow
--   5 C   private, V follows           6 D   blocks V after being tagged
--   7 E   only on P's "Only me" night  8 X   a stranger who follows nobody
--   9 PP  private, V doesn't follow
-- P's nights: n1 (10 days ago) A, B; n2 (20) A, C; n3 (500) A, D; only (5, private) E.
-- V's night: v1 (3) A, so A is mutual.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(18);

create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000d2' || lpad(n::text, 4, '0'))::uuid;
$$;

create function pg_temp.night(p_owner integer, p_days integer, p_tagged integer[], p_vis text default 'public')
returns void language plpgsql as $$
declare
  v_id uuid := gen_random_uuid();
  t integer;
begin
  insert into public.nights (id, user_id, title, person, date, visibility, created_at)
  values (v_id, pg_temp.u(p_owner), 'WV Holiday Bar Crawl', '',
          to_char(current_date - p_days, 'YYYY-MM-DD'), p_vis, now() - make_interval(days => p_days));
  foreach t in array p_tagged loop
    insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id)
    values (v_id, pg_temp.u(t), pg_temp.u(p_owner), null);
  end loop;
end $$;

create temp table got (call text primary key, j jsonb, raw text) on commit drop;

create function pg_temp.ask(p_call text, p_caller integer, p_user integer, p_role text default 'authenticated')
returns void language plpgsql as $$
declare
  v_me text := current_user;
  v text;
begin
  perform set_config('request.jwt.claims',
                     json_strip_nulls(json_build_object('sub', case when p_caller is null then null else pg_temp.u(p_caller) end,
                                                        'role', p_role))::text, true);
  begin
    execute format('set local role %I', p_role);
    execute format('select public.profile_people(%L)::text', pg_temp.u(p_user)) into v;
  exception when others then
    v := 'ERROR ' || sqlstate;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  insert into got values (p_call, case when v like 'ERROR%' then null else v::jsonb end, v);
end $$;

-- "3:3" is person 3 with 3 nights, in order.
create function pg_temp.people(p_call text) returns text[] language sql stable as $$
  select coalesce(array_agg(right(m.value ->> 'user_id', 4)::int || ':' || (m.value ->> 'nights_together') order by m.ord), '{}')
  from got g, jsonb_array_elements(g.j -> 'members') with ordinality as m(value, ord)
  where g.call = p_call;
$$;

create function pg_temp.mutual(p_call text, p_user integer) returns boolean language sql stable as $$
  select (m.value ->> 'is_mutual')::boolean
  from got g, jsonb_array_elements(g.j -> 'members') m(value)
  where g.call = p_call and (m.value ->> 'user_id')::uuid = pg_temp.u(p_user);
$$;

insert into auth.users (id, email)
select pg_temp.u(n), 'ppl-' || n || '@test.local' from generate_series(1, 9) n;
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, u.id, 'PPL-TEST' from auth.users u where u.email like 'ppl-%@test.local';
insert into public.users (id, username, display_name, avatar_url)
select pg_temp.u(n), 'test_ppl_' || n, 'Person ' || n, 'https://example.invalid/a/' || n || '.jpg'
from generate_series(1, 9) n;

insert into public.follows (follower_id, following_id) values
  (pg_temp.u(2), pg_temp.u(1)), (pg_temp.u(2), pg_temp.u(5));
update public.users set is_private = true where id in (pg_temp.u(4), pg_temp.u(5), pg_temp.u(9));

do $$
begin
  perform pg_temp.night(1, 10, array[3, 4]);
  perform pg_temp.night(1, 20, array[3, 5]);
  perform pg_temp.night(1, 500, array[3, 6]);
  perform pg_temp.night(1, 5, array[7], 'private');
  perform pg_temp.night(2, 3, array[3]);
  insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(6), pg_temp.u(2));

  perform pg_temp.ask('V/P', 2, 1);
  perform pg_temp.ask('P/P', 1, 1);
  perform pg_temp.ask('A/P', 3, 1);
  perform pg_temp.ask('X/P', 8, 1);
  perform pg_temp.ask('V/PP', 2, 9);
  perform pg_temp.ask('V/D', 2, 6);
  perform pg_temp.ask('nobody/P', null, 1);
  perform pg_temp.ask('anon/P', null, 1, 'anon');
end $$;

-- Someone else's people.
select is(pg_temp.people('V/P'), array['3:3', '5:1'],
          'V sees A (3 nights, one of them 500 days ago) then C (1 night), whom V follows');
select is((select (j ->> 'private_count')::int from got where call = 'V/P'), 1,
          'B, private and not followed, is only counted');
select ok((select position(pg_temp.u(4)::text in raw) = 0 from got where call = 'V/P'), 'B''s id is nowhere in the answer');
select ok((select position(pg_temp.u(6)::text in raw) = 0 from got where call = 'V/P'), 'D, who blocked V, is left out and not counted');
select ok((select position(pg_temp.u(7)::text in raw) = 0 from got where call = 'V/P'), 'E, only on an Only me night, is left out');
select ok(pg_temp.mutual('V/P', 3), 'A is mutual: V has a night with them');
select ok(not pg_temp.mutual('V/P', 5), 'C is not mutual: following isn''t a night');

-- Your own.
select is(pg_temp.people('P/P'), array['3:3', '4:1', '5:1', '6:1'], 'P sees everyone: most nights, then the latest');
select is((select (j ->> 'private_count')::int from got where call = 'P/P'), 0, 'nobody is hidden from P');
select ok(not pg_temp.mutual('P/P', 3), 'never mutual on your own profile');

-- Only nights the caller can read.
select is(pg_temp.people('A/P'), array['3:3', '6:1'], 'A reads the nights they are on: themselves and D');
select is((select (j ->> 'private_count')::int from got where call = 'A/P'), 2, 'A: B and C are private and not followed');
select is(pg_temp.people('X/P'), '{}'::text[], 'a stranger can read none of P''s nights, so sees nobody');
select is((select (j ->> 'private_count')::int from got where call = 'X/P'), 0, 'and is told nothing about how many');

-- Null, or refused.
select ok((select raw is null from got where call = 'V/PP'), 'a private account you don''t follow: null');
select ok((select raw is null from got where call = 'V/D'), 'someone who blocked you: null');
select ok((select raw is null from got where call = 'nobody/P'), 'nobody signed in: null');
select is((select raw from got where call = 'anon/P'), 'ERROR 42501', 'anon can''t call it');

select * from finish();
rollback;
