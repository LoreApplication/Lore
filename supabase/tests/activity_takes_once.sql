-- supabase/tests/activity_takes_once.sql
--
-- pgTAP tests for supabase/migrations/20261230121000_activity_takes_once.sql: a take is one row in
-- my_activity however many stops its author is tagged at. The rest of the 'take' row is in
-- activity_invites.sql. Never live: a local stack or a branch DB, as postgres (`supabase test db`). One
-- transaction, undone by the final ROLLBACK.
--
-- People: pg_temp.u(n) = 00000000-0000-4000-a000-000000eaXXXX. 1 Ava, whose night it is; 2 Sam, tagged
-- on the night and at two stops, who gave a take; 3 Jo, tagged only at a stop, who did too; 4 Mia, who
-- gave one and is on nothing.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(5);

create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000ea' || lpad(n::text, 4, '0'))::uuid $$;
create function pg_temp.n(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-b000-000000ea' || lpad(n::text, 4, '0'))::uuid $$;

insert into auth.users (id, email) select pg_temp.u(n), 'ato-' || n || '@test.local' from generate_series(1, 4) n;
insert into public.users (id, username, display_name)
select pg_temp.u(n), 'test_ato_' || n, (array['Ava', 'Sam', 'Jo', 'Mia'])[n] from generate_series(1, 4) n;
insert into public.nights (id, user_id, title, person, date, bucket, visibility) values
  (pg_temp.n(1), pg_temp.u(1), 'WV Holiday Bar Crawl', '', '2026-12-19', 'loved', 'public');
insert into public.stops (id, night_id, name, category, bucket) values
  (pg_temp.n(11), pg_temp.n(1), 'Dante', 'Bar', 'loved'),
  (pg_temp.n(12), pg_temp.n(1), 'Smalls', 'Bar', 'loved');
insert into public.night_tags (night_id, stop_id, tagged_user_id, tagged_by, created_at) values
  (pg_temp.n(1), null,           pg_temp.u(2), pg_temp.u(1), now() - interval '3 hours'),
  (pg_temp.n(1), pg_temp.n(11),  pg_temp.u(2), pg_temp.u(1), now() - interval '2 hours'),
  (pg_temp.n(1), pg_temp.n(12),  pg_temp.u(2), pg_temp.u(1), now() - interval '1 hour'),
  (pg_temp.n(1), pg_temp.n(11),  pg_temp.u(3), pg_temp.u(1), now() - interval '1 hour');
insert into public.clip_takes (night_id, user_id, gut, created_at) values
  (pg_temp.n(1), pg_temp.u(2), 'loved', now() - interval '4 hours'),
  (pg_temp.n(1), pg_temp.u(3), 'loved', now() - interval '30 minutes'),
  (pg_temp.n(1), pg_temp.u(4), 'loved', now() - interval '30 minutes');

select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(1), 'role', 'authenticated')::text, true);
set local role authenticated;
select is((select count(*)::int from public.my_activity() where kind = 'take' and actor_id = pg_temp.u(2)),
          1, 'Sam, on the night and at two stops: one row for his take');
select is((select max(created_at) from public.my_activity() where kind = 'take' and actor_id = pg_temp.u(2)),
          now() - interval '3 hours', 'dated at his first tag, when Ava could first see it');
select is((select max(created_at) from public.my_activity() where kind = 'take' and actor_id = pg_temp.u(3)),
          now() - interval '30 minutes', 'Jo, tagged at a stop only: hers shows, dated when she gave it');
select is((select count(*)::int from public.my_activity() where kind = 'take' and actor_id = pg_temp.u(4)),
          0, 'Mia is not on the night: nothing');
select is((select count(*)::int from public.my_activity()), (select count(distinct id)::int from public.my_activity()),
          'no two rows share an id');
reset role;

select * from finish();
rollback;
