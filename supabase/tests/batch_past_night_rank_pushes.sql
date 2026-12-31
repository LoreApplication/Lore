-- supabase/tests/batch_past_night_rank_pushes.sql
--
-- pgTAP tests for supabase/migrations/20261230120000_batch_past_night_rank_pushes.sql: a run of past
-- nights ranked by friends gives each person one rank push. The rest of the rank push is in
-- follow_tag_notifications.sql. Never live: a local stack or a branch DB, as postgres
-- (`supabase test db`). One transaction, undone by the final ROLLBACK. The push triggers are off.
--
-- People: pg_temp.u(n) = 00000000-0000-4000-a000-000000e9XXXX.
--   1 Ava  logs every night     2 Sam  tagged, ranks them     3 Jo  tagged, ranks none, one phone
-- Nights: 1, 2 and 5 long ago, 3 last night, 4 a date nobody can read, 6 and 7 long ago.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(12);

create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000e9' || lpad(n::text, 4, '0'))::uuid $$;
create function pg_temp.n(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-b000-000000e9' || lpad(n::text, 4, '0'))::uuid $$;
-- Sam ranks night n; how many of Jo's phones are told.
create function pg_temp.sam_ranks(n integer) returns integer language plpgsql as $$
begin
  insert into public.nights (id, user_id, title, person, date, bucket, rank_index, visibility, tagged_from_night_id)
  select pg_temp.n(100 + n), pg_temp.u(2), o.title, '', o.date, 'loved', n, 'public', o.id
  from public.nights o where o.id = pg_temp.n(n);
  return (select count(*) from public.rank_takes r
          cross join lateral public.push_targets_for_rank_take(r.id) p
          where r.night_id = pg_temp.n(n) and r.ranker_id = pg_temp.u(2) and p.user_id = pg_temp.u(3));
end $$;
-- As if everything so far happened that long ago.
create function pg_temp.wait(p interval) returns void language sql as $$
  update lore_private.rank_take_push_log set pushed_at = pushed_at - p $$;

do $$
declare t record;
begin
  for t in select tgrelid::regclass as tbl, tgname from pg_trigger
           where tgname in ('push_nights', 'push_night_tags', 'push_rank_takes', 'push_follows') loop
    execute format('alter table %s disable trigger %I', t.tbl, t.tgname);
  end loop;
end $$;

insert into auth.users (id, email) select pg_temp.u(n), 'brp-' || n || '@test.local' from generate_series(1, 3) n;
insert into public.users (id, username, display_name)
select pg_temp.u(n), 'test_brp_' || n, (array['Ava', 'Sam', 'Jo'])[n] from generate_series(1, 3) n;
insert into public.device_tokens (token, user_id, environment) values (repeat('e9', 32), pg_temp.u(3), 'sandbox');

insert into public.nights (id, user_id, title, person, date, bucket, rank_index, visibility)
select pg_temp.n(n), pg_temp.u(1), 'Night ' || n, '',
       case n when 3 then to_char((now() at time zone 'UTC')::date - 1, 'YYYY-MM-DD')
              when 4 then 'last summer'
              else '2025-07-0' || n end,
       'loved', n, 'public'
from generate_series(1, 7) n;
insert into public.night_tags (night_id, tagged_user_id, tagged_by)
select pg_temp.n(n), pg_temp.u(p), pg_temp.u(1) from generate_series(1, 7) n, generate_series(2, 3) p;

select is(pg_temp.sam_ranks(1), 1, 'the first past night Sam ranks: Jo is asked');
select is(pg_temp.sam_ranks(2), 0, 'the next one: quiet');
select is((select count(*)::int from lore_private.rank_take_push_log
           where night_id = pg_temp.n(2) and recipient_id = pg_temp.u(3)),
          0, 'and not written down as asked');
select ok(exists (select 1 from lore_private.verdict_nudge_candidates(pg_temp.n(2), pg_temp.u(2)) where user_id = pg_temp.u(3)),
          'so a nudge by hand can still ask her');
select is(pg_temp.sam_ranks(3), 1, 'last night, in the middle of it: still asked');
select is(pg_temp.sam_ranks(4), 1, 'a date that can''t be read counts as recent');

select pg_temp.wait(interval '5 hours 59 minutes');
select is(pg_temp.sam_ranks(5), 0, 'just under 6 hours after the last push: quiet');
-- Someone else ranked a night Jo was already asked about: written down, but it sent her nothing.
insert into lore_private.rank_take_push_log (night_id, ranker_id, recipient_id, asked)
values (pg_temp.n(4), pg_temp.u(1), pg_temp.u(3), true);
select pg_temp.wait(interval '2 minutes');
select is(pg_temp.sam_ranks(6), 1, 'after 6 hours: asked again');
select is(pg_temp.sam_ranks(7), 0, 'and quiet again from there');

-- Being told about a rank is what quiets the next, not already having ranked.
delete from lore_private.rank_take_push_log where recipient_id = pg_temp.u(3);
insert into lore_private.rank_take_push_log (night_id, ranker_id, recipient_id, asked)
values (pg_temp.n(1), pg_temp.u(2), pg_temp.u(3), false);
select ok(not lore_private.push_rank_take_is_quiet(
            (select id from public.rank_takes where night_id = pg_temp.n(7)), pg_temp.u(3)),
          'a row that asked nothing quiets nothing');

select ok(has_function_privilege('service_role', 'public.push_targets_for_rank_take(uuid)', 'EXECUTE')
          and not has_function_privilege('authenticated', 'public.push_targets_for_rank_take(uuid)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.push_targets_for_rank_take(uuid)', 'EXECUTE'),
          'only push-notify can ask who to tell');
select ok(not has_function_privilege('authenticated', 'lore_private.push_rank_take_is_quiet(uuid, uuid)', 'EXECUTE')
          and not has_function_privilege('anon', 'lore_private.push_rank_take_is_quiet(uuid, uuid)', 'EXECUTE'),
          'the app can''t call the helper');

select * from finish();
rollback;
