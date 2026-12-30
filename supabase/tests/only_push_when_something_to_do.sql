-- supabase/tests/only_push_when_something_to_do.sql
--
-- pgTAP tests for supabase/migrations/20261229180000_only_push_when_something_to_do.sql.
-- Friend-night and the nightly digest send nothing. Tag, follow, follow
-- request, rank ask and verdict nudge still go out. Never live.
--
-- People: pg_temp.u(n) = 00000000-0000-4000-a000-000000f2XXXX.
--   1 Maya  public, one phone     2 Sam   follows Maya, one phone
--   3 Alex  tagged on Maya's night, one phone
--   4 Kai   private, one phone     5 Bea   follows Sam, one phone

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';

select plan(21);

create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000f2' || lpad(n::text, 4, '0'))::uuid;
$$;

create function pg_temp.n(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000f3' || lpad(n::text, 4, '0'))::uuid;
$$;

create function pg_temp.t(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000f4' || lpad(n::text, 4, '0'))::uuid;
$$;

do $$
begin
  if exists (select 1 from pg_trigger where tgname = 'push_nights' and tgrelid = 'public.nights'::regclass) then
    alter table public.nights disable trigger push_nights;
  end if;
  if exists (select 1 from pg_trigger where tgname = 'push_night_tags' and tgrelid = 'public.night_tags'::regclass) then
    alter table public.night_tags disable trigger push_night_tags;
  end if;
  if exists (select 1 from pg_trigger where tgname = 'push_follows' and tgrelid = 'public.follows'::regclass) then
    alter table public.follows disable trigger push_follows;
  end if;
  if exists (select 1 from pg_trigger where tgname = 'push_follow_requests' and tgrelid = 'public.follow_requests'::regclass) then
    alter table public.follow_requests disable trigger push_follow_requests;
  end if;
  if exists (select 1 from pg_trigger where tgname = 'push_rank_takes' and tgrelid = 'public.rank_takes'::regclass) then
    alter table public.rank_takes disable trigger push_rank_takes;
  end if;
end $$;

insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                        raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
select '00000000-0000-0000-0000-000000000000', pg_temp.u(n), 'authenticated', 'authenticated',
       'opd-' || n || '@example.invalid', '', now(),
       '{"provider":"email","providers":["email"]}', '{}', now(), now()
from generate_series(1, 5) n;

insert into public.invites (inviter_id, invitee_id, code_used)
select null, pg_temp.u(n), 'OPD-TEST' from generate_series(1, 5) n;

insert into public.users (id, username, display_name, is_private) values
  (pg_temp.u(1), 'opd_maya', 'Maya', false),
  (pg_temp.u(2), 'opd_sam', 'Sam', false),
  (pg_temp.u(3), 'opd_alex', 'Alex', false),
  (pg_temp.u(4), 'opd_kai', 'Kai', true),
  (pg_temp.u(5), 'opd_bea', 'Bea', false);

insert into public.device_tokens (token, user_id, environment) values
  (repeat('a1', 32), pg_temp.u(1), 'sandbox'),
  (repeat('a2', 32), pg_temp.u(2), 'sandbox'),
  (repeat('a3', 32), pg_temp.u(3), 'sandbox'),
  (repeat('a4', 32), pg_temp.u(4), 'sandbox'),
  (repeat('a5', 32), pg_temp.u(5), 'sandbox');

insert into public.follows (follower_id, following_id) values
  (pg_temp.u(2), pg_temp.u(1)),
  (pg_temp.u(5), pg_temp.u(2));

-- Grants stay: 1.0 and push-notify still call the same functions.
select ok(has_function_privilege('service_role', 'public.push_targets_for_night(uuid)', 'EXECUTE')
          and has_function_privilege('service_role',
                'public.push_targets_for_shared_night_digest(timestamptz, timestamptz)', 'EXECUTE'),
          'push-notify can still ask the quiet functions');
select ok(not has_function_privilege('authenticated', 'public.push_targets_for_night(uuid)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.push_targets_for_night(uuid)', 'EXECUTE')
          and not has_function_privilege('authenticated',
                'public.push_targets_for_shared_night_digest(timestamptz, timestamptz)', 'EXECUTE')
          and not has_function_privilege('anon',
                'public.push_targets_for_shared_night_digest(timestamptz, timestamptz)', 'EXECUTE'),
          'the app cannot read the quiet functions');

-- 1. A friend logs a night: no friend-night push.
insert into public.nights (id, user_id, title, person, date, bucket, visibility)
values (pg_temp.n(1), pg_temp.u(1), 'Friday dinner', '', '2026-12-20', 'loved', 'public');
select is((select count(*)::int from public.push_targets_for_night(pg_temp.n(1))),
          0, 'a follower gets no friend-night push when Maya logs a night');
select is((select count(*)::int from lore_private.night_push_log where night_id = pg_temp.n(1)),
          0, 'a quiet friend-night ask writes no night push log');

-- 2. Tag, follow, follow request, rank ask and verdict nudge still go out.
insert into public.night_tags (id, night_id, tagged_user_id, tagged_by) values
  (pg_temp.t(1), pg_temp.n(1), pg_temp.u(3), pg_temp.u(1)),
  (pg_temp.t(2), pg_temp.n(1), pg_temp.u(2), pg_temp.u(1));
-- Kai is on the night before the rank ask, so a later digest check does not
-- add a new person the second rank ask would still notify.
insert into public.night_tags (night_id, tagged_user_id, tagged_by)
values (pg_temp.n(1), pg_temp.u(4), pg_temp.u(1));
insert into public.follows (follower_id, following_id) values (pg_temp.u(1), pg_temp.u(4));
select is((select count(*)::int from public.push_targets_for_tag(pg_temp.t(1))
           where user_id = pg_temp.u(3)),
          1, 'Alex still gets the tag push');

select is((select count(*)::int from public.push_targets_for_follow(pg_temp.u(2), pg_temp.u(1))),
          1, 'Sam following Maya still notifies Maya');

insert into public.follow_requests (requester_id, target_id) values (pg_temp.u(2), pg_temp.u(4));
select is((select count(*)::int from public.push_targets_for_follow_request(pg_temp.u(2), pg_temp.u(4))),
          1, 'asking to follow Kai still notifies Kai');

insert into public.nights (id, user_id, title, person, date, visibility, tagged_from_night_id)
values (pg_temp.n(2), pg_temp.u(2), 'Friday dinner', '', '2026-12-20', 'public', pg_temp.n(1));
update public.nights set bucket = 'fine', rank_index = 1 where id = pg_temp.n(2);
select is((select count(*)::int from public.push_targets_for_rank_take(
             (select id from public.rank_takes
              where night_id = pg_temp.n(1) and ranker_id = pg_temp.u(2)))
           where user_id = pg_temp.u(3)),
          1, 'Alex, who has not ranked it, still gets the rank ask');
select is((select count(*)::int from public.push_targets_for_night(pg_temp.n(2))),
          0, 'Sam ranking a copy still sends no friend-night push');

-- A second night, so the nudge is not skipped by the rank ask above.
insert into public.nights (id, user_id, title, person, date, bucket, visibility)
values (pg_temp.n(4), pg_temp.u(1), 'Saturday dinner', '', '2026-12-21', 'loved', 'public');
insert into public.night_tags (night_id, tagged_user_id, tagged_by)
values (pg_temp.n(4), pg_temp.u(3), pg_temp.u(1));
insert into public.verdict_nudges (night_id, from_user, to_user)
values (pg_temp.n(4), pg_temp.u(1), pg_temp.u(3));
select is((select count(*)::int from public.push_targets_for_verdict_nudge(
             (select id from public.verdict_nudges
              where night_id = pg_temp.n(4) and to_user = pg_temp.u(3)))),
          1, 'a verdict nudge still goes to the person waiting');

-- 3. The nightly digest sends nothing, including the two old bugs.
-- A private contributor on a night someone else can read used to be named.
insert into public.night_photos (night_id, user_id, url)
values (pg_temp.n(1), pg_temp.u(4), 'https://example.invalid/kai.jpg');
select is((select count(*)::int from public.push_targets_for_shared_night_digest(
             now() - interval '1 hour', now() + interval '1 hour')),
          0, 'the digest names nobody, including a private contributor');
select ok(not exists (
            select 1 from public.push_targets_for_shared_night_digest(
              now() - interval '1 hour', now() + interval '1 hour') d
            where d.actor ilike '%kai%' or d.actor ilike '%opd_kai%'),
          'a private contributor is not named to anyone on the night');

-- The old skip: pick the top night, then drop it when it is a ranked copy,
-- so a later night that should have led was left out. With no digest, that
-- later night is not skipped into a push either: nothing is sent.
insert into public.nights (id, user_id, title, person, date, visibility)
values (pg_temp.n(3), pg_temp.u(1), 'Second night', '', '2026-12-21', 'public');
insert into public.night_tags (night_id, tagged_user_id, tagged_by)
values (pg_temp.n(3), pg_temp.u(3), pg_temp.u(1));
insert into public.night_photos (night_id, user_id, url)
values
  (pg_temp.n(2), pg_temp.u(3), 'https://example.invalid/copy-a.jpg'),
  (pg_temp.n(2), pg_temp.u(1), 'https://example.invalid/copy-b.jpg'),
  (pg_temp.n(3), pg_temp.u(3), 'https://example.invalid/second.jpg');
select is((select count(*)::int from public.push_targets_for_shared_night_digest(
             now() - interval '1 hour', now() + interval '1 hour')
           where user_id = pg_temp.u(1)),
          0, 'the digest does not skip into naming another night: it sends nothing');

-- A ranked copy still sends no friend-night push to a follower outside the night.
select is((select count(*)::int from public.push_targets_for_night(pg_temp.n(2))
           where user_id = pg_temp.u(5)),
          0, 'a follower outside the night gets no friend-night push for the copy');

-- Kept functions are still there.
select ok(to_regprocedure('public.push_targets_for_tag(uuid)') is not null
          and to_regprocedure('public.push_targets_for_follow(uuid,uuid)') is not null
          and to_regprocedure('public.push_targets_for_follow_request(uuid,uuid)') is not null
          and to_regprocedure('public.push_targets_for_rank_take(uuid)') is not null
          and to_regprocedure('public.push_targets_for_verdict_nudge(uuid)') is not null,
          'the kept push target functions are still there');
select ok(to_regprocedure('public.push_targets_for_night(uuid)') is not null
          and to_regprocedure('public.push_targets_for_shared_night_digest(timestamptz, timestamptz)') is not null,
          'the quiet functions keep their signatures');

select is((select count(*)::int from public.push_targets_for_tag(pg_temp.t(1))),
          0, 'asking again for the same tag sends nothing');
select is((select count(*)::int from public.push_targets_for_follow(pg_temp.u(2), pg_temp.u(1))),
          0, 'asking again for the same follow sends nothing');
select is((select count(*)::int from public.push_targets_for_rank_take(
             (select id from public.rank_takes
              where night_id = pg_temp.n(1) and ranker_id = pg_temp.u(2)))),
          0, 'asking again for the same take sends nothing');

select is((select count(*)::int from public.push_targets_for_night(pg_temp.n(1))
           where user_id = pg_temp.u(2)),
          0, 'Sam, who follows Maya, still gets no friend-night push');
select is((select count(*)::int from public.push_targets_for_shared_night_digest(
             now() - interval '1 hour', now() + interval '1 hour')
           where night_id = pg_temp.n(3)),
          0, 'the later night is not digested either');

select * from finish();
rollback;
