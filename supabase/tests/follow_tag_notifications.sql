-- supabase/tests/follow_tag_notifications.sql
--
-- pgTAP tests for supabase/migrations/20261229130000_follow_tag_notifications.sql.
-- Never live: a local stack or a branch DB, as postgres (`supabase test db`).
-- One transaction, undone by the final ROLLBACK. Push triggers are switched
-- off so nothing is sent.
--
-- People: pg_temp.u(n) = 00000000-0000-4000-a000-000000f1XXXX.
--   1 Maya  public, one phone     2 Sam   follows Maya, one phone
--   3 Alex  follows nobody        4 Kai   private, one phone
--   5 Bea   blocked by Maya

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';

select plan(30);

create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000f1' || lpad(n::text, 4, '0'))::uuid;
$$;

create function pg_temp.n(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000f2' || lpad(n::text, 4, '0'))::uuid;
$$;

create function pg_temp.t(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000f3' || lpad(n::text, 4, '0'))::uuid;
$$;

create function pg_temp.s(n integer) returns uuid language sql immutable as $$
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
end $$;

insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                        raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
select '00000000-0000-0000-0000-000000000000', pg_temp.u(n), 'authenticated', 'authenticated',
       'ftn-' || n || '@example.invalid', '', now(),
       '{"provider":"email","providers":["email"]}', '{}', now(), now()
from generate_series(1, 5) n;

insert into public.invites (inviter_id, invitee_id, code_used)
select null, pg_temp.u(n), 'FTN-TEST' from generate_series(1, 5) n;

insert into public.users (id, username, display_name, is_private) values
  (pg_temp.u(1), 'ftn_maya', 'Maya', false),
  (pg_temp.u(2), 'ftn_sam', 'Sam', false),
  (pg_temp.u(3), 'ftn_alex', 'Alex', false),
  (pg_temp.u(4), 'ftn_kai', 'Kai', true),
  (pg_temp.u(5), 'ftn_bea', 'Bea', false);

insert into public.device_tokens (token, user_id, environment) values
  (repeat('f1', 32), pg_temp.u(1), 'sandbox'),
  (repeat('f2', 32), pg_temp.u(2), 'sandbox'),
  (repeat('f3', 32), pg_temp.u(3), 'sandbox'),
  (repeat('f4', 32), pg_temp.u(4), 'sandbox');

-- Grants
select ok(has_function_privilege('service_role', 'public.push_targets_for_follow(uuid,uuid)', 'EXECUTE')
          and has_function_privilege('service_role', 'public.push_targets_for_follow_request(uuid,uuid)', 'EXECUTE')
          and has_function_privilege('service_role', 'public.push_targets_for_tag(uuid)', 'EXECUTE'),
          'push-notify can ask who to tell');
select ok(not has_function_privilege('authenticated', 'public.push_targets_for_follow(uuid,uuid)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.push_targets_for_follow(uuid,uuid)', 'EXECUTE'),
          'the app cannot read follow push targets');
select ok(not has_table_privilege('authenticated', 'lore_private.follow_push_log', 'SELECT')
          and not has_table_privilege('authenticated', 'lore_private.tag_push_log', 'SELECT'),
          'the app cannot read the push logs');
select has_trigger('public', 'follows', 'push_follows', 'a new follow calls push-notify');
select has_trigger('public', 'follow_requests', 'push_follow_requests', 'a follow request calls push-notify');

-- Follows
insert into public.follows (follower_id, following_id) values (pg_temp.u(2), pg_temp.u(1));

select is((select count(*)::int from public.push_targets_for_follow(pg_temp.u(2), pg_temp.u(1))),
          1, 'Sam following Maya notifies Maya');
select is((select actor from public.push_targets_for_follow(pg_temp.u(2), pg_temp.u(1)) limit 1),
          null, 'a second ask for the same follow sends nothing');
select is((select count(*)::int from public.push_targets_for_follow(pg_temp.u(1), pg_temp.u(1))),
          0, 'nobody is told they followed themselves');
select is((select count(*)::int from public.push_targets_for_follow(pg_temp.u(3), pg_temp.u(1))),
          0, 'no follow row, no push');

-- Keep the follow row so the target function's own block check is what refuses it.
alter table public.follows disable trigger blocks_no_follow;
alter table public.blocks disable trigger blocks_remove_follows;
insert into public.follows (follower_id, following_id) values (pg_temp.u(5), pg_temp.u(1));
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.u(1), pg_temp.u(5));
select is((select count(*)::int from public.push_targets_for_follow(pg_temp.u(5), pg_temp.u(1))),
          0, 'a follow across a block notifies nobody');

-- Private account: the request notifies; accepting it does not notify again.
insert into public.follow_requests (requester_id, target_id) values (pg_temp.u(2), pg_temp.u(4));
select is((select count(*)::int from public.push_targets_for_follow_request(pg_temp.u(2), pg_temp.u(4))),
          1, 'asking to follow Kai notifies Kai');
select is((select actor from public.push_targets_for_follow_request(pg_temp.u(2), pg_temp.u(4)) limit 1),
          null, 'a second ask for the same request sends nothing');
select is((select actor_id from public.push_targets_for_follow_request(pg_temp.u(3), pg_temp.u(4)) limit 1),
          null, 'no request row, no push');

delete from public.follow_requests where requester_id = pg_temp.u(2) and target_id = pg_temp.u(4);
insert into public.follows (follower_id, following_id) values (pg_temp.u(2), pg_temp.u(4));
select is((select count(*)::int from public.push_targets_for_follow(pg_temp.u(2), pg_temp.u(4))),
          0, 'accepting a private follow does not send a second push');

-- Going public turns every waiting request into a follow, then deletes the
-- requests. The request push already went out, so the follow stays quiet.
insert into public.follow_requests (requester_id, target_id) values (pg_temp.u(3), pg_temp.u(4));
select is((select count(*)::int from public.push_targets_for_follow_request(pg_temp.u(3), pg_temp.u(4))),
          1, 'asking to follow Kai notifies Kai');
update public.users set is_private = false where id = pg_temp.u(4);
insert into public.follows (follower_id, following_id) values (pg_temp.u(3), pg_temp.u(4));
delete from public.follow_requests where target_id = pg_temp.u(4);
select is((select count(*)::int from public.push_targets_for_follow(pg_temp.u(3), pg_temp.u(4))),
          0, 'going public does not re-notify a request that was already pushed');

-- Tags
insert into public.follows (follower_id, following_id) values
  (pg_temp.u(2), pg_temp.u(1)),
  (pg_temp.u(3), pg_temp.u(1))
on conflict do nothing;

insert into public.nights (id, user_id, title, person, date, bucket, visibility) values
  (pg_temp.n(1), pg_temp.u(1), 'Friday dinner', '', '2026-12-20', 'loved', 'public'),
  (pg_temp.n(2), pg_temp.u(1), 'Only me night', '', '2026-12-21', 'loved', 'private');

insert into public.night_tags (id, night_id, tagged_user_id, tagged_by) values
  (pg_temp.t(1), pg_temp.n(1), pg_temp.u(2), pg_temp.u(1));
select is((select count(*)::int from public.push_targets_for_tag(pg_temp.t(1))),
          1, 'Sam is told when Maya tags him');
select is((select count(*)::int from public.push_targets_for_tag(pg_temp.t(1))),
          0, 'asking again for the same tag sends nothing');

-- A later stop tag of the same person on the same night. Whole-night tags
-- are unique per person, so the second row has to name a stop.
insert into public.stops (id, night_id, name, category) values
  (pg_temp.s(1), pg_temp.n(1), 'The bar', 'drinks');
insert into public.night_tags (id, night_id, tagged_user_id, tagged_by, stop_id, created_at) values
  (pg_temp.t(2), pg_temp.n(1), pg_temp.u(2), pg_temp.u(1), pg_temp.s(1), now() + interval '1 minute');
select is((select count(*)::int from public.push_targets_for_tag(pg_temp.t(2))),
          0, 'a second tag of Sam on the same night is quiet');

-- Tag added after the night was created: Alex was not on it yet.
insert into public.night_tags (id, night_id, tagged_user_id, tagged_by) values
  (pg_temp.t(3), pg_temp.n(1), pg_temp.u(3), pg_temp.u(1));
select is((select count(*)::int from public.push_targets_for_tag(pg_temp.t(3))),
          1, 'a tag added after the night still notifies');

-- Alex does not follow Maya: no tag push. Need a fresh night so the log is empty.
insert into public.nights (id, user_id, title, person, date, bucket, visibility) values
  (pg_temp.n(3), pg_temp.u(1), 'Sunday walk', '', '2026-12-22', 'fine', 'public');
delete from public.follows where follower_id = pg_temp.u(3) and following_id = pg_temp.u(1);
insert into public.night_tags (id, night_id, tagged_user_id, tagged_by) values
  (pg_temp.t(4), pg_temp.n(3), pg_temp.u(3), pg_temp.u(1));
select is((select count(*)::int from public.push_targets_for_tag(pg_temp.t(4))),
          0, 'a tag push only goes to someone who follows the tagger');

insert into public.night_tags (id, night_id, tagged_user_id, tagged_by) values
  (pg_temp.t(5), pg_temp.n(2), pg_temp.u(2), pg_temp.u(1));
select is((select count(*)::int from public.push_targets_for_tag(pg_temp.t(5))),
          0, 'a tag on a private night notifies nobody');

-- The night's owner is already on the night. Maya follows Sam so the follow
-- rule is not what keeps this quiet.
insert into public.follows (follower_id, following_id) values (pg_temp.u(1), pg_temp.u(2));
insert into public.night_tags (id, night_id, tagged_user_id, tagged_by) values
  (pg_temp.t(6), pg_temp.n(3), pg_temp.u(1), pg_temp.u(2));
select is((select count(*)::int from public.push_targets_for_tag(pg_temp.t(6))),
          0, 'the night''s owner is not told they were tagged');

-- Friend-night targets are unchanged: this migration does not add that push.
select ok(to_regprocedure('public.push_targets_for_night(uuid)') is not null,
          'push_targets_for_night is still there');

-- Untag and tag again: still one notification for that person and night.
delete from public.night_tags
 where night_id = pg_temp.n(1) and tagged_user_id = pg_temp.u(2);
insert into public.night_tags (id, night_id, tagged_user_id, tagged_by) values
  (pg_temp.t(7), pg_temp.n(1), pg_temp.u(2), pg_temp.u(1));
select is((select count(*)::int from public.push_targets_for_tag(pg_temp.t(7))),
          0, 'tagging Sam again on the same night stays quiet');

select is((select count(*)::int from public.push_targets_for_follow(pg_temp.u(2), pg_temp.u(1))
           where night_id <> ''),
          0, 'a follow push carries no night');

-- Account deletion clears the push history, as night_push_log does.
select ok((select count(*) from lore_private.follow_push_log
           where actor_id = pg_temp.u(2) or recipient_id = pg_temp.u(2)) > 0,
          'Sam has follow push history');
select ok((select count(*) from lore_private.tag_push_log where user_id = pg_temp.u(2)) > 0,
          'Sam has tag push history');
delete from public.users where id = pg_temp.u(2);
select is((select count(*)::int from lore_private.follow_push_log
           where actor_id = pg_temp.u(2) or recipient_id = pg_temp.u(2)),
          0, 'deleting Sam clears follow push history');
select is((select count(*)::int from lore_private.tag_push_log where user_id = pg_temp.u(2)),
          0, 'deleting Sam clears tag push history');

select * from finish();
rollback;
