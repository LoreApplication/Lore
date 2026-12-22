-- supabase/tests/supabase_audit_low_fixes.sql
--
-- pgTAP tests for supabase/migrations/20261222150000_supabase_audit_low_fixes.sql. Run on a local
-- stack or in CI (db-tests.yml), never live. One transaction, rolled back at the end.
--
-- People (fixed uuids, ...-a000-0000000ec3NN)
--   1 ana, 2 bo   follow each other; both were at one bar, bo is on ana's night 1
--   3 cat, 4 dee  follow each other; both were at another bar the same night
--   5 eve    a private account; 6 fay follows her
--   7 gus    has blocked ana; 8 hal is a stranger with a public account
--   9        a login with no profile yet
--  10 ivy    joins with a verified number
-- Nights ...-b000-...: 1 ana's, 2 bo's, 3 cat's, 4 dee's (one date), 5 eve's, 7 gus's, 8 hal's

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';
set local client_min_messages = error;

select plan(104);

create function pg_temp.u(i int) returns uuid language sql immutable as
  $$select ('00000000-0000-4000-a000-0000000ec3' || lpad(i::text, 2, '0'))::uuid$$;
create function pg_temp.n(i int) returns uuid language sql immutable as
  $$select ('00000000-0000-4000-b000-0000000ec3' || lpad(i::text, 2, '0'))::uuid$$;
create function pg_temp.s(i int) returns uuid language sql immutable as
  $$select ('00000000-0000-4000-c000-0000000ec3' || lpad(i::text, 2, '0'))::uuid$$;
create function pg_temp.act(i int) returns void language sql as
  $$select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(i), 'role', 'authenticated')::text, true)$$;
create function pg_temp.setup() returns void language sql as $$select set_config('request.jwt.claims', '', true)$$;
create function pg_temp.file(owner int, night int, f text) returns text language sql immutable as
  $$select pg_temp.u(owner) || '/' || pg_temp.n(night) || '/' || f$$;
create function pg_temp.url(owner int, night int, f text) returns text language sql immutable as
  $$select 'https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/night-photos/' || pg_temp.file(owner, night, f)$$;
-- Whether this transaction holds the lock with this name, and how ('ExclusiveLock' or 'ShareLock').
create function pg_temp.held(p_name text) returns text language sql volatile as
  $$select max(l.mode) from pg_locks l
    where l.locktype = 'advisory' and l.pid = pg_backend_pid() and l.granted and l.objsubid = 1
      and ((l.classid::bigint << 32) | l.objid::bigint) = hashtextextended(p_name, 0)$$;
create function pg_temp.holds_night(i int) returns boolean language sql volatile as
  $$select pg_temp.held('lore.night_links:' || pg_temp.n(i)) is not null$$;
grant execute on all functions in schema pg_temp to anon, authenticated, service_role;

insert into auth.users (id, email) select pg_temp.u(i), 'lows-' || i || '@test.local' from generate_series(1, 10) i;
insert into public.invites (inviter_id, invitee_id, code_used)
select null, pg_temp.u(i), 'LOWS-TEST' from generate_series(1, 10) i;
insert into public.users (id, username, display_name)
select pg_temp.u(i), 'test_lows_' || i, 'P' || i from generate_series(1, 10) i where i <> 9;
insert into public.follows (follower_id, following_id) values
  (pg_temp.u(1), pg_temp.u(2)), (pg_temp.u(2), pg_temp.u(1)), (pg_temp.u(3), pg_temp.u(4)), (pg_temp.u(4), pg_temp.u(3)),
  (pg_temp.u(6), pg_temp.u(5));
update public.users set is_private = true where id = pg_temp.u(5);
insert into public.nights (id, user_id, title, person, date)
select pg_temp.n(i), pg_temp.u(i), 'Night ' || i, '', '2026-12-05' from unnest(array[1, 2, 3, 4, 5, 7, 8]) i;
insert into public.stops (id, night_id, name, category, latitude, longitude, time_minutes, sort_order)
select pg_temp.s(i), pg_temp.n(i), case when i <= 2 then 'Lows Bar One' else 'Lows Bar Two' end, 'drinks',
       case when i <= 2 then 40.7301 else 40.7405 end, -74.0, 1200 + i, 0
from generate_series(1, 4) i;

-- 1. O8: a lock per night -----------------------------------------------------------------------------
select pg_temp.act(3);
select is(public.link_my_night(pg_temp.n(3)), 1, 'O8: cat''s stop links with dee''s');
select ok(pg_temp.holds_night(3) and pg_temp.holds_night(4), 'O8: which locks their two nights');
select ok(not pg_temp.holds_night(1) and not pg_temp.holds_night(2), 'O8: and no other night of that date');
select is(pg_temp.held('lore.link_night:2026-12-05'), null, 'O8: the lock on the whole date is gone');
select pg_temp.act(8);
select is(public.link_my_night(pg_temp.n(8)), 0, 'O8: nobody to link with');
select ok(not pg_temp.holds_night(8), 'O8: locks nothing');
select pg_temp.act(1);
select is(public.link_my_night(pg_temp.n(1)), 1, 'O8: ana''s links with bo''s');
select is((select count(distinct linked_group_id)::int from public.stops where id in (pg_temp.s(1), pg_temp.s(2))), 1, 'O8: in one group');
select isnt((select linked_group_id from public.stops where id = pg_temp.s(1)),
            (select linked_group_id from public.stops where id = pg_temp.s(3)), 'O8: not the other bar''s');
select set_eq($$select unnest(lore_private.nights_linked_to(array[pg_temp.n(1)]))$$,
              $$values (pg_temp.n(1)), (pg_temp.n(2))$$, 'O8: a night''s links, from one end');
select set_eq($$select unnest(lore_private.nights_linked_to(array[pg_temp.n(2)]))$$,
              $$values (pg_temp.n(1)), (pg_temp.n(2))$$, 'O8: and the same from the other');
select is(lore_private.nights_linked_to(array[null::uuid]), '{}'::uuid[], 'O8: no night, no links');
select ok(bool_and(p.prosrc like '%lock_linked_nights%' and p.prosrc not like '%lore.link_night:%'), 'O8: all four functions use it')
from pg_proc p where p.oid in ('public.link_my_night(uuid)'::regprocedure, 'public.leave_night(uuid)'::regprocedure,
                               'public.rejoin_night(uuid)'::regprocedure, 'public.delete_night(uuid)'::regprocedure);
-- Left and put back: the kept link still ties the nights together in between.
insert into public.night_tags (night_id, tagged_user_id, tagged_by) values (pg_temp.n(1), pg_temp.u(2), pg_temp.u(1));
select pg_temp.act(2);
select lives_ok($$select public.leave_night(pg_temp.n(1))$$, 'O8: bo leaves');
select is((select linked_group_id from public.stops where id = pg_temp.s(2)), null, 'O8: and is unlinked');
select ok(pg_temp.n(2) = any (lore_private.nights_linked_to(array[pg_temp.n(1)])), 'O8: the kept link still counts');
select is(public.rejoin_night(pg_temp.n(1)), true, 'O8: bo comes back');
select isnt((select linked_group_id from public.stops where id = pg_temp.s(2)), null, 'O8: linked again');

-- 2. O9: follows, blocks and going private ----------------------------------------------------------------
select pg_temp.act(8);
set local role authenticated;
select is(public.request_follow(pg_temp.u(1)), 'following', 'O9: a follow');
reset role;
select is(pg_temp.held('lore.follow_target:' || pg_temp.u(1)), 'ShareLock', 'O9: shares the lock on who it follows');
select is(pg_temp.held('lore.follow_target:' || pg_temp.u(8)), null, 'O9: and not on who follows');
select pg_temp.act(7);
set local role authenticated;
insert into public.blocks (blocker_id, blocked_id) values (auth.uid(), pg_temp.u(1));
reset role;
select ok(pg_temp.held('lore.follow_target:' || pg_temp.u(7)) = 'ExclusiveLock'
          and pg_temp.held('lore.follow_target:' || pg_temp.u(1)) is not null, 'O9: a block takes both accounts'' alone');
select pg_temp.act(10);
set local role authenticated;
select is(public.set_account_private(true), true, 'O9: going private');
reset role;
select is(pg_temp.held('lore.follow_target:' || pg_temp.u(10)), 'ExclusiveLock', 'O9: takes the account''s alone');
select ok((select min(t.tgname) from pg_trigger t where t.tgrelid = 'public.follows'::regclass and not t.tgisinternal and t.tgtype & 2 = 2)
          = 'a_follow_target_lock', 'O9: the lock comes before the block and privacy checks');
select pg_temp.act(1);
set local role authenticated;
select throws_ok($$insert into public.follows (follower_id, following_id) values (auth.uid(), pg_temp.u(7))$$, '42501', null,
                 'O9: a follow across the block is refused');
select is(public.request_follow(pg_temp.u(10)), 'requested', 'O9: and following a private account asks');
select pg_temp.act(10);
select is(public.accept_follow_request(pg_temp.u(1)), true, 'O9: which can be accepted');
select is(public.set_account_private(false), false, 'O9: and the account can go public again');
reset role;

-- 3. O10: reset a night's share links -----------------------------------------------------------------------
create temp table tok (k text primary key, v text);
grant all on tok to authenticated;
select pg_temp.act(1);
set local role authenticated;
insert into tok select 'old', public.night_share_token(pg_temp.n(1), 'link');
insert into tok select 'story', public.night_share_token(pg_temp.n(1), 'story');
reset role;
select isnt(public.clip_night(pg_temp.n(1), (select v from tok where k = 'old'), null), null, 'O10: the link opens the night');
select pg_temp.act(8);
set local role authenticated;
select is((select status from public.ask_to_join_night((select v from tok where k = 'story'))), 'asked', 'O10: hal asks from one');
select is(public.reset_night_share(pg_temp.n(1)), 0, 'O10: someone else''s night: nothing is reset');
select pg_temp.act(1);
select is(public.reset_night_share(pg_temp.n(1)), 2, 'O10: the owner ends both links');
select is(public.reset_night_share(pg_temp.n(1)), 0, 'O10: twice is fine');
insert into tok select 'new', public.night_share_token(pg_temp.n(1), 'link');
select isnt((select v from tok where k = 'new'), (select v from tok where k = 'old'), 'O10: the next share is a new link');
reset role;
select pg_temp.setup();
select is(public.clip_night(pg_temp.n(1), (select v from tok where k = 'old'), null), null, 'O10: the old link opens nothing');
select isnt(public.clip_night(pg_temp.n(1), (select v from tok where k = 'new'), null), null, 'O10: the new one works');
select is((select count(*)::int from public.night_asks where night_id = pg_temp.n(1) and asker_id = pg_temp.u(8)), 1, 'O10: an ask already sent stays');
select throws_ok($$select public.reset_night_share(pg_temp.n(1))$$, '42501', null, 'O10: signed out is refused');
select ok(not has_function_privilege('anon', 'public.reset_night_share(uuid)', 'execute'), 'O10: and anon can''t call it');

-- 4. O12: the App Clip cover ---------------------------------------------------------------------------------
insert into public.night_photos (id, night_id, user_id, url, created_at) values
  (pg_temp.s(51), pg_temp.n(1), pg_temp.u(2), pg_temp.url(2, 1, 'bo.jpg'), now() - interval '2 hours');
update public.nights set cover_photo_id = pg_temp.s(51) where id = pg_temp.n(1);
create function pg_temp.cover() returns text language sql as
  $$select public.clip_night(pg_temp.n(1), (select v from tok where k = 'new'), null) ->> 'cover_path'$$;
select is(pg_temp.cover(), null, 'O12: a friend''s photo picked as the cover isn''t shown signed out');
insert into public.night_photos (id, night_id, user_id, url, created_at) values
  (pg_temp.s(52), pg_temp.n(1), pg_temp.u(1), pg_temp.url(1, 1, 'a.jpg'), now() - interval '1 hour'),
  (pg_temp.s(53), pg_temp.n(1), pg_temp.u(1), pg_temp.url(1, 1, 'b.jpg'), now());
select is(pg_temp.cover(), pg_temp.url(1, 1, 'a.jpg'), 'O12: the owner''s first photo is, instead');
update public.nights set cover_photo_id = pg_temp.s(53) where id = pg_temp.n(1);
select is(pg_temp.cover(), pg_temp.url(1, 1, 'b.jpg'), 'O12: and the owner''s own pick still wins');

-- 5. O13, O22: what a deleted night leaves behind ----------------------------------------------------------------
insert into storage.objects (bucket_id, name) values
  ('night-photos', pg_temp.file(1, 1, 'a.jpg')), ('night-photos', pg_temp.file(2, 1, 'bo.jpg')),
  ('night-cards', pg_temp.file(2, 1, 'card.jpg')), ('night-photos', pg_temp.file(2, 2, 'own.jpg'));
insert into lore_private.explore_visits (night_id, pos, place_id, spot_name, spot_category, lat, lng, cell_lat, cell_lng, happened_at, settled_at)
select pg_temp.n(i), 1, 'x', 'Lows Bar', 'drinks', 40.73, -74, 40.73, -74, now(), now() from generate_series(1, 2) i;
insert into lore_private.explore_routes (night_id, pos, stop_count, place_ids, start_lat, start_lng, starts_at, ends_at, settled_at)
select pg_temp.n(i), 1, 2, array['x', 'y'], 40.73, -74, now(), now(), now() from generate_series(1, 2) i;
select pg_temp.act(1);
set local role authenticated;
select results_eq($$select bucket_id, name from public.delete_night(pg_temp.n(1))$$,
  $$values ('night-photos', pg_temp.file(1, 1, 'a.jpg'))$$, 'O13: the owner is still handed only their own files');
select throws_ok($$select * from lore_private.storage_cleanup_queue$$, '42501', null, 'O13: the app can''t read the queue');
select throws_ok($$select * from public.take_storage_cleanup(10)$$, '42501', null, 'O13: or take from it');
reset role;
select ok(pg_temp.holds_night(2), 'O8: deleting locked the friend''s linked night too');
select set_eq($$select bucket_id, name from lore_private.storage_cleanup_queue where night_id = pg_temp.n(1)$$,
  $$values ('night-photos', pg_temp.file(2, 1, 'bo.jpg')), ('night-cards', pg_temp.file(2, 1, 'card.jpg'))$$,
  'O13: the friend''s files on it are queued, and nothing else');
select is((select array_agg(night_id) from lore_private.explore_visits where night_id in (pg_temp.n(1), pg_temp.n(2))), array[pg_temp.n(2)],
          'O22: the night is out of explore_visits at once, the other night stays');
select is((select array_agg(night_id) from lore_private.explore_routes where night_id in (pg_temp.n(1), pg_temp.n(2))), array[pg_temp.n(2)],
          'O22: and out of explore_routes');
create temp table took as select * from public.take_storage_cleanup(100);
select is((select count(*)::int from took), 2, 'O13: the function takes both');
select is((select count(*)::int from public.take_storage_cleanup(100)), 0, 'O13: a second run at that moment gets neither');
-- Newer Storage versions refuse a direct delete without this.
select set_config('storage.allow_delete_query', 'true', true);
delete from storage.objects where name = pg_temp.file(2, 1, 'bo.jpg');
select is(public.finish_storage_cleanup(array(select id from took)), 1, 'O13: only the file that is really gone is crossed off');
select is((select count(*)::int from public.take_storage_cleanup(100)), 0, 'O13: the other waits');
update lore_private.storage_cleanup_queue set next_try_at = now() where night_id = pg_temp.n(1);
select results_eq($$select name from public.take_storage_cleanup(100)$$, $$select pg_temp.file(2, 1, 'card.jpg')$$, 'O13: and is tried again');
update lore_private.storage_cleanup_queue set next_try_at = now(), attempts = 10 where night_id = pg_temp.n(1);
select is((select count(*)::int from public.take_storage_cleanup(100)), 0, 'O13: ten times at most');
insert into public.nights (id, user_id, title, person, date) values (pg_temp.n(1), pg_temp.u(1), 'Back', '', '2026-12-05');
update lore_private.storage_cleanup_queue set attempts = 0 where night_id = pg_temp.n(1);
select is((select count(*)::int from public.take_storage_cleanup(100)), 0, 'O13: a night that is back keeps its files');
select is((select count(*)::int from lore_private.storage_cleanup_queue where night_id = pg_temp.n(1)), 0, 'O13: and they leave the queue');
-- The refresh drops a night deleted while it ran.
select ok((select p.prosrc like '%not exists (select 1 from public.nights n where n.id = v.night_id)%' from pg_proc p
           where p.oid = 'lore_private.refresh_explore()'::regprocedure), 'O22: a refresh checks for nights deleted meanwhile');

-- 6. O14: the digest's window -----------------------------------------------------------------------------------
select pg_temp.setup();
do $$
begin
  if not exists (select 1 from vault.decrypted_secrets where name = 'push_webhook_secret') then
    perform vault.create_secret('made-up-secret-for-tests', 'push_webhook_secret', '');
  end if;
end $$;
create function pg_temp.answer(p_status int) returns void language sql as
  $$insert into net._http_response (id, status_code)
    select request_id, p_status from lore_private.shared_night_digest_state where id = 1$$;
create function pg_temp.last() returns timestamptz language sql volatile as
  $$select last_until from lore_private.shared_night_digest_state where id = 1$$;
insert into lore_private.shared_night_digest_state (id, last_until) values (1, now() - interval '24 hours')
on conflict (id) do update set last_until = excluded.last_until, pending_until = null, request_id = null;
create function pg_temp.digest_checks() returns setof text language plpgsql as $f$
begin
  if not has_table_privilege('net._http_response', 'insert') then
    return query select skip('this pg_net doesn''t let the test write an answer', 9);
    return;
  end if;
  return next is(lore_private.settle_shared_night_digest(), 'idle', 'O14: nothing sent, nothing to settle');
  perform lore_private.send_shared_night_digest();
  return next is(pg_temp.last(), now() - interval '24 hours', 'O14: queueing the call doesn''t move the window');
  return next is(lore_private.settle_shared_night_digest(), 'waiting', 'O14: nor does having no answer yet');
  perform pg_temp.answer(503);
  return next is(lore_private.settle_shared_night_digest(), 'failed', 'O14: a 503 is a failure');
  return next is(pg_temp.last(), now() - interval '24 hours', 'O14: which leaves the window for the next night');
  perform lore_private.send_shared_night_digest();
  perform pg_temp.answer(null);
  return next is(lore_private.settle_shared_night_digest(), 'failed', 'O14: and so is a timeout');
  perform lore_private.send_shared_night_digest();
  perform pg_temp.answer(202);
  return next is(lore_private.settle_shared_night_digest(), 'sent', 'O14: a 202 is a success');
  return next is(pg_temp.last(), now(), 'O14: and moves the window on');
  return next is(lore_private.settle_shared_night_digest(), 'idle', 'O14: once');
end $f$;
select * from pg_temp.digest_checks();

-- 7. O17: phone hashes on pending tags ---------------------------------------------------------------------------
create function pg_temp.h(p text) returns text language sql immutable as $$select encode(sha256(convert_to(p, 'UTF8')), 'hex')$$;
grant execute on function pg_temp.h(text) to authenticated;
update auth.users set phone = '15555550177', phone_confirmed_at = now() where id = pg_temp.u(10);
select pg_temp.act(2);
set local role authenticated;
select lives_ok($$insert into public.pending_night_tags (night_id, display_name, phone_hash) values (pg_temp.n(2), 'Ivy', pg_temp.h('+15555550177'))$$,
                'O17: the app sends the plain hash as before');
select lives_ok($$insert into public.pending_night_tags (night_id, display_name) values (pg_temp.n(2), 'No number')$$, 'O17: or none');
select throws_ok($$insert into public.pending_night_tags (night_id, display_name, phone_hash) values (pg_temp.n(2), 'X', 'not a hash')$$, '23514', null,
                 'O17: anything else is refused as before');
select throws_ok($$insert into public.pending_night_tags (night_id, display_name, phone_hash) values (pg_temp.n(2), 'X', 'h1:' || pg_temp.h('x'))$$, '23514', null,
                 'O17: a ready-made keyed one too');
reset role;
select ok((select phone_hash ~ '^h1:[0-9a-f]{64}$' and phone_hash <> 'h1:' || pg_temp.h('+15555550177')
                  and phone_hash = lore_private.pending_tag_phone_hmac(pg_temp.h('+15555550177'))
           from public.pending_night_tags where night_id = pg_temp.n(2) and display_name = 'Ivy'), 'O17: what is stored is keyed');
select ok(not has_function_privilege('authenticated', 'lore_private.pending_tag_phone_hmac(text)', 'execute'), 'O17: the app can''t ask for keyed hashes');
select pg_temp.act(10);
set local role authenticated;
select results_eq($$select night_id from public.claim_pending_night_tags_by_phone()$$, $$select pg_temp.n(2)$$, 'O17: joining with that number still claims the night');
reset role;

-- 8. O23: badges after a rename ------------------------------------------------------------------------------------
select pg_temp.setup();
insert into public.stops (id, night_id, name, category, latitude, longitude, sort_order, created_at) values
  (pg_temp.s(21), pg_temp.n(3), 'Lows Corner', 'drinks', 40.7501, -74.0, 1, now() - interval '3 days'),
  (pg_temp.s(22), pg_temp.n(4), 'Lows Corner', 'drinks', 40.7501, -74.0, 1, now() - interval '2 days');
create temp table refreshed (uid uuid, badges text[]);
alter function lore_private.refresh_badges(uuid, text[]) rename to refresh_badges_real;
create function lore_private.refresh_badges(p_user uuid, p_only text[] default null) returns void language sql as
  $$insert into pg_temp.refreshed values (p_user, p_only)$$;
update public.stops set name = 'Lows Elsewhere', latitude = 40.7601 where id = pg_temp.s(21);
select ok(exists (select 1 from refreshed where uid = pg_temp.u(4)), 'O23: renaming a stop away refreshes the friend who logged the old place');
delete from refreshed;
update public.stops set name = 'Lows Corner', latitude = 40.7501 where id = pg_temp.s(21);
select ok(exists (select 1 from refreshed where uid = pg_temp.u(4)), 'O23: and renaming it back, for the new place');
delete from refreshed;
insert into public.stops (night_id, name, category, latitude, longitude, sort_order) values (pg_temp.n(3), 'Lows Nowhere', 'drinks', 40.77, -74, 2);
select results_eq($$select distinct uid from refreshed$$, $$select pg_temp.u(3)$$, 'O23: a place no friend logged refreshes only the person');
drop function lore_private.refresh_badges(uuid, text[]);
alter function lore_private.refresh_badges_real(uuid, text[]) rename to refresh_badges;

-- 9. O24: the same nights as before -----------------------------------------------------------------------------------
-- eve (private) and hal (public stranger) have tagged ana; gus has blocked her; bo has a private night.
insert into public.nights (id, user_id, title, person, date, visibility) values
  (pg_temp.n(12), pg_temp.u(2), 'Only me', '', '2026-12-06', 'private'), (pg_temp.n(11), pg_temp.u(1), 'Mine', '', '2026-12-06', 'private');
insert into public.night_tags (night_id, tagged_user_id, tagged_by) values
  (pg_temp.n(5), pg_temp.u(1), pg_temp.u(5)), (pg_temp.n(8), pg_temp.u(1), pg_temp.u(8));
create function pg_temp.seen(p_old boolean) returns uuid[] language plpgsql as $$
begin
  -- The old rule, function by function, for every night; then what the policies give.
  if p_old then
    return array(select n.id from public.nights n
                 where (n.user_id = auth.uid() or public.can_see_night(n.id) or public.night_tags_caller_is_tagged(n.id))
                   and (n.user_id = auth.uid() or not lore_private.block_between(auth.uid(), n.user_id))
                   and (n.user_id = auth.uid() or public.friend_profiles_can_view(n.user_id))
                   and (n.visibility = 'public' or n.user_id = auth.uid()) order by 1);
  end if;
  set local role authenticated;
  return array(select n.id from public.nights n order by 1);
end $$;
create temp table seen (i int, old uuid[], new uuid[]);
do $$
declare
  v_old uuid[];
  v_new uuid[];
begin
  for i in 1..10 loop
    perform pg_temp.act(i);
    v_old := pg_temp.seen(true);
    v_new := pg_temp.seen(false);
    reset role;
    insert into seen values (i, v_old, v_new);
  end loop;
end $$;
select is((select count(*)::int from seen where old is distinct from new), 0, 'O24: everyone sees exactly the nights they did');
select ok((select new @> array[pg_temp.n(2), pg_temp.n(8), pg_temp.n(11)] and not new && array[pg_temp.n(3), pg_temp.n(5), pg_temp.n(7), pg_temp.n(12)]
           from seen where i = 1), 'O24: ana: hers, bo''s and hal''s, not a stranger''s, eve''s, gus''s or bo''s private one');
select ok((select new @> array[pg_temp.n(5)] from seen where i = 6), 'O24: a follower sees a private account''s night');
select ok(not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'nights' and cmd = 'SELECT'
                      and qual ~ 'can_see_night|block_between|caller_is_tagged'), 'O24: no lookup for each night');

-- 10. O25: usernames ------------------------------------------------------------------------------------------------------
select pg_temp.act(9);
set local role authenticated;
select throws_ok(format('insert into public.users (id, username) values (auth.uid(), %L)', x), '23514', null, 'O25: refused: ' || k)
from (values (U&'n\043Eah', 'a Cyrillic o'), (U&'jos\00E9', 'an accent'), ('two words', 'a space'), ('', 'nothing'), (E'ab\ncd', 'a line break')) v(x, k);
select lives_ok($$insert into public.users (id, username) values (auth.uid(), ' Low_s.9 ')$$, 'O25: letters, numbers, _ and . are fine');
select is((select username from public.users where id = auth.uid()), 'Low_s.9', 'O25: without the outer spaces');
reset role;
update public.users set username = 'old name' where id = pg_temp.u(8);
-- The app can't change a username today. If it ever may, the rule is there.
grant update (username) on public.users to authenticated;
select pg_temp.act(8);
set local role authenticated;
select lives_ok($$update public.users set bio = 'hi', username = 'old name' where id = auth.uid()$$, 'O25: someone whose old name doesn''t fit can still edit their profile');
select throws_ok($$update public.users set username = 'new name' where id = auth.uid()$$, '23514', null, 'O25: but not to another that doesn''t');
set local role anon;
select is(array[public.username_is_available('lows_free.1'), public.username_is_available('test_LOWS_1'),
                public.username_is_available(U&'l\043Ews_free'), public.username_is_available('a b'), public.username_is_available(null)],
          array[true, false, false, false, false], 'O25: sign-up hears no before it makes an account');
reset role;

-- 11. O26: rows from before the limits ----------------------------------------------------------------------------------------
select is((select count(*)::int from lore_private.validate_text_limits() where valid), 5, 'O26: all five limits are validated here');
alter table public.want_to_do drop constraint want_to_do_text_lengths;
insert into public.want_to_do (user_id, place_name) values (pg_temp.u(1), repeat('x', 2001));
alter table public.want_to_do add constraint want_to_do_text_lengths check (char_length(place_name) <= 2000) not valid;
select results_eq($$select rows_over, valid from lore_private.validate_text_limits() where check_name = 'want_to_do_text_lengths'$$,
  $$values (1::bigint, false)$$, 'O26: an over-long row is counted, not tripped over');
update public.want_to_do set place_name = 'short' where user_id = pg_temp.u(1);
select results_eq($$select rows_over, valid from lore_private.validate_text_limits() where check_name = 'want_to_do_text_lengths'$$,
  $$values (0::bigint, true)$$, 'O26: and once shortened, the limit is validated');

-- 12. O27: places and files -----------------------------------------------------------------------------------------------------
update public.algo_params set value = 3 where key in ('hourly_cap_places', 'hourly_cap_uploads');
select pg_temp.act(6);
set local role authenticated;
select lives_ok($$insert into public.want_to_do (user_id, place_name) select auth.uid(), 'Place ' || i from generate_series(1, 3) i$$, 'O27: places up to the cap');
delete from public.want_to_do where user_id = auth.uid();
select throws_ok($$insert into public.want_to_do (user_id, place_name) values (auth.uid(), 'More')$$, 'P0001',
                 'Too many places in the last hour. Try again later.', 'O27: deleting them doesn''t make room');
select lives_ok($$insert into storage.objects (bucket_id, name) values ('night-photos', auth.uid() || '/n/1.jpg')$$, 'O27: a first file');
insert into storage.objects (bucket_id, name) values ('avatars', auth.uid() || '/2.jpg');
insert into storage.objects (bucket_id, name) values ('night-cards', auth.uid() || '/n/3.jpg');
select throws_ok($$insert into storage.objects (bucket_id, name) values ('night-photos', auth.uid() || '/n/4.jpg')$$, '42501', null,
                 'O27: the cap counts all three buckets');
select pg_temp.act(4);
select lives_ok($$insert into storage.objects (bucket_id, name) values ('night-photos', auth.uid() || '/n/1.jpg')$$, 'O27: someone else isn''t held up');
select throws_ok($$insert into storage.objects (bucket_id, name) values ('night-photos', pg_temp.u(3) || '/n/1.jpg')$$, '42501', null,
                 'O27: and another person''s folder is still refused');
reset role;
update storage.objects set created_at = now() - interval '61 minutes' where name like pg_temp.u(6) || '/%';
select pg_temp.act(6);
set local role authenticated;
select lives_ok($$insert into storage.objects (bucket_id, name) values ('night-photos', auth.uid() || '/n/4.jpg')$$, 'O27: an hour later there is room');
reset role;

-- 13. The jobs -------------------------------------------------------------------------------------------------------------------
create function pg_temp.job_checks() returns setof text language plpgsql as $f$
begin
  if to_regclass('cron.job') is null then
    return query select skip('pg_cron is not here', 1);
    return;
  end if;
  return query execute $q$select set_eq(
    'select jobname::text, schedule::text from cron.job where jobname in (''storage-cleanup'', ''shared-night-digest-settle'', ''app-errors-cleanup'')',
    $$values ('storage-cleanup', '37 * * * *'), ('shared-night-digest-settle', '5-59/10 23 * * *'), ('app-errors-cleanup', '15 9 * * *')$$,
    'O13, O14, O15: the three jobs are scheduled')$q$;
end $f$;
select * from pg_temp.job_checks();
insert into public.app_errors (user_id, created_at, occurred_at, kind, source, message)
select pg_temp.u(1), now() - d * interval '1 day', now(), 'api', 'lows', d::text from unnest(array[89, 91]) d;
delete from public.app_errors where created_at < now() - interval '90 days';
select is((select array_agg(message) from public.app_errors where source = 'lows'), array['89'], 'O15: 90 days are kept');

select * from finish();
rollback;
