-- supabase/tests/supabase_security_perf_audit.sql
--
-- pgTAP tests for supabase/migrations/20261222130000_supabase_security_perf_audit.sql. Run on a
-- local stack or in CI (db-tests.yml), never live. One transaction, rolled back at the end.
--
-- People (fixed uuids, ...-a000-00000000fa0N)
--   1 ana   logs nights, follows bo, cat and dee
--   2 bo    follows ana; has logged Trick Dog too
--   3 cat   follows ana; has never been to Trick Dog
--   4 dee   nobody ana's nights are open to; tagged on ana's night 1
--   5 eve   a stranger
--   6, 7    logins with no profile yet

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';
set local client_min_messages = warning;

select plan(49);

create function pg_temp.u(i int) returns uuid language sql immutable as
  $$select ('00000000-0000-4000-a000-00000000fa0' || i)::uuid$$;
create function pg_temp.n(i int) returns uuid language sql immutable as
  $$select ('00000000-0000-4000-b000-00000000fa0' || i)::uuid$$;
create function pg_temp.act(i int) returns void language sql as
  $$select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(i), 'role', 'authenticated')::text, true)$$;
grant execute on all functions in schema pg_temp to authenticated;

insert into auth.users (id, email) select pg_temp.u(i), 'audit-' || i || '@test.local' from generate_series(1, 7) i;
insert into public.invites (inviter_id, invitee_id, code_used)
select null, pg_temp.u(i), 'AUDIT-TEST' from generate_series(1, 6) i;
insert into public.users (id, username, phone)
select pg_temp.u(i), 'test_audit_' || i, '+1212555010' || i from generate_series(1, 5) i;
insert into public.follows (follower_id, following_id) values
  (pg_temp.u(2), pg_temp.u(1)), (pg_temp.u(3), pg_temp.u(1));
insert into public.nights (id, user_id, title, person, date) values
  (pg_temp.n(1), pg_temp.u(1), 'One', '', '2026-12-01'),
  (pg_temp.n(2), pg_temp.u(2), 'Two', '', '2026-12-01'),
  (pg_temp.n(3), pg_temp.u(3), 'Three', '', '2026-12-01');
insert into public.night_tags (night_id, tagged_user_id, tagged_by) values (pg_temp.n(1), pg_temp.u(4), pg_temp.u(1));

-- 1. Profile photos --------------------------------------------------------------------------
-- A row from before the check, with an address the check would refuse.
update public.users set avatar_url = 'https://old.example/a.jpg' where id = pg_temp.u(1);
select pg_temp.act(1);
set local role authenticated;
select throws_ok($$update public.users set avatar_url = 'https://evil.example/pixel.png' where id = auth.uid()$$,
                 '22023', 'avatar_not_in_storage', '1: another server''s address is refused');
select throws_ok($$update public.users set avatar_url = 'https://uuvmkntzriiwnrqbjdtg.supabase.co.evil.example/storage/v1/object/public/avatars/' || auth.uid() || '/a.jpg' where id = auth.uid()$$,
                 '22023', null, '1: a lookalike host is refused');
select throws_ok($$update public.users set avatar_url = 'https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/avatars/' || pg_temp.u(2) || '/a.jpg' where id = auth.uid()$$,
                 '22023', null, '1: someone else''s folder is refused');
select throws_ok($$update public.users set avatar_url = 'https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/avatars/' || auth.uid() || '/../x/a.jpg' where id = auth.uid()$$,
                 '22023', null, '1: a path that climbs out is refused');
select lives_ok($$update public.users set avatar_url = 'https://old.example/a.jpg', bio = 'hi' where id = auth.uid()$$,
                '1: saving the profile with the photo it already had works');
select lives_ok($$update public.users set avatar_url = 'https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/avatars/' || auth.uid() || '/avatar_1766400000.jpg' where id = auth.uid()$$,
                '1: what the app uploads is fine');
select lives_ok($$update public.users set avatar_url = 'https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/avatars/' || upper(auth.uid()::text) || '/a.jpg' where id = auth.uid()$$,
                '1: an uppercase id is the same folder');
select lives_ok($$update public.users set avatar_url = null where id = auth.uid()$$, '1: no photo is fine');

-- 2. created_at ------------------------------------------------------------------------------
insert into public.nights (id, user_id, title, person, date, created_at)
values (pg_temp.n(4), auth.uid(), 'Future', '', '2026-12-02', '2036-01-01');
select is((select created_at from public.nights where id = pg_temp.n(4)), now(), '2: a future created_at becomes now');
update public.nights set created_at = '2036-01-01', title = 'Moved' where id = pg_temp.n(4);
select is((select created_at::text || title from public.nights where id = pg_temp.n(4)), now()::text || 'Moved',
          '2: an update can''t move it, and the rest of the update is saved');
insert into public.nights (id, user_id, title, person, date) values (pg_temp.n(5), auth.uid(), 'Plain', '', '2026-12-03');
select is((select created_at from public.nights where id = pg_temp.n(5)), now(), '2: a normal insert is as before');

-- 3. Length limits ---------------------------------------------------------------------------
select throws_ok($$insert into public.nights (user_id, title, person, date) values (auth.uid(), repeat('x', 2001), '', '2026-12-01')$$,
                 '23514', null, '3: a huge night title is refused');
select lives_ok($$insert into public.nights (user_id, title, person, date) values (auth.uid(), repeat('x', 2000), '', '2026-12-01')$$,
                '3: a long one isn''t');
select throws_ok($$insert into public.stops (night_id, name, category) values (pg_temp.n(1), repeat('x', 2001), 'drinks')$$,
                 '23514', null, '3: a huge stop name is refused');
select throws_ok($$update public.users set bio = repeat('x', 5001) where id = auth.uid()$$,
                 '23514', null, '3: a huge bio is refused');
select throws_ok($$insert into public.want_to_do (user_id, place_name, note) values (auth.uid(), 'Bar', repeat('x', 10001))$$,
                 '23514', null, '3: a huge note is refused');
select throws_ok($$insert into public.night_plans (user_id, title, stops) values (auth.uid(), 'Plan', jsonb_build_array(repeat('x', 100001)))$$,
                 '23514', null, '3: a huge plan is refused');

-- 4. app_errors ------------------------------------------------------------------------------
insert into public.app_errors (user_id, kind, source, message, occurred_at, payload)
select auth.uid(), 'api', 's', 'm', now(), '{"a":1}' from generate_series(1, 45);
select lives_ok($$insert into public.app_errors (user_id, kind, source, message, occurred_at)
                  select auth.uid(), 'api', 's', 'm', now() from generate_series(1, 600)$$,
                '4: past the cap nothing fails');
select throws_ok($$insert into public.app_errors (user_id, kind, source, message, occurred_at)
                   values (pg_temp.u(2), 'api', 's', 'm', now())$$, '42501', null,
                 '4: a report in someone else''s name is still refused') from (select pg_temp.act(3)) x;
reset role;
select is((select count(*)::int from public.app_errors where user_id = pg_temp.u(1)), 500, '4: 500 reports are kept');
select is((select count(*)::int from public.app_errors where user_id = pg_temp.u(1) and payload is not null), 40,
          '4: 40 of them with a payload');
select is((select count(*)::int from public.app_errors where user_id <> pg_temp.u(1) and user_id = pg_temp.u(2)), 0,
          '4: nobody else''s count is touched');

-- 5. Usernames -------------------------------------------------------------------------------
select ok(to_regclass('public.users_username_folded_key') is not null, '5: the unique index is there');
select pg_temp.act(6);
set local role authenticated;
select throws_ok($$insert into public.users (id, username) values (auth.uid(), ' TEST_Audit_1 ')$$, '23505', null,
                 '5: a username that differs only by case or spaces is taken');
-- 9c. The new indexes on users don't get in the way of whoever signs up.
select lives_ok($$insert into public.users (id, username, phone) values (auth.uid(), 'test_audit_6', '(212) 555-0106')$$,
                '9: signing up with a phone number still works');
select lives_ok($$update public.users set display_name = 'Six' where id = auth.uid()$$, '9: so does editing the profile');

-- 6. Limits ----------------------------------------------------------------------------------
select is(public.redeem_invite((select 'NOT-A-CODE')), true, '6: someone already invited can redeem again, as before');
select pg_temp.act(4);
select lives_ok($$select public.add_shared_night_stop(pg_temp.n(1), 'Stop ' || i) from generate_series(1, 10) i$$,
                '6: a tagged person can add 10 stops');
select throws_ok($$select public.add_shared_night_stop(pg_temp.n(1), 'Stop 11')$$, '54000', 'stop_limit', '6: and no more');
select lives_ok($$select public.add_shared_night_photo(pg_temp.n(1),
                    'https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/night-photos/' || auth.uid() || '/' || pg_temp.n(1) || '/' || i || '.jpg')
                  from generate_series(1, 30) i$$, '6: and 30 photos');
select throws_ok($$select public.add_shared_night_photo(pg_temp.n(1),
                    'https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/night-photos/' || auth.uid() || '/' || pg_temp.n(1) || '/31.jpg')$$,
                 '54000', 'photo_limit', '6: and no more');
reset role;
select is((select count(*)::int
           from unnest(array['public.add_shared_night_stop(uuid,text,text,integer)',
                             'public.add_shared_night_photo(uuid,text)', 'public.redeem_invite(text)']) f
           where pg_get_functiondef(f::regprocedure) like '%pg_advisory_xact_lock(hashtextextended(%'
             and has_function_privilege('authenticated', f::regprocedure, 'execute')
             and not has_function_privilege('anon', f::regprocedure, 'execute')), 3,
          '6: each takes its lock, and who may call it hasn''t changed');

-- 7. profile_shelf -----------------------------------------------------------------------------
update public.nights set rank_index = 0 where id = pg_temp.n(1);
insert into public.stops (night_id, name, category, area, sort_order, place_kind)
values (pg_temp.n(1), 'Kim''s place', 'other', 'Bushwick', 0, 'private');
select pg_temp.act(2);
set local role authenticated;
select results_eq($$select top_night_id, top_night_stops, top_night_area from public.profile_shelf(pg_temp.u(1))$$,
                  $$values (pg_temp.n(1), 1, null::text)$$, '7: a private place''s area isn''t the night''s area');
reset role;
insert into public.stops (night_id, name, category, area, sort_order) values (pg_temp.n(1), 'Bar', 'drinks', 'SoHo', 1);
set local role authenticated;
select is((select top_night_area from public.profile_shelf(pg_temp.u(1))), 'SoHo', '7: the first venue''s area is');
reset role;

-- 8. Row level security --------------------------------------------------------------------------
select is((select count(*)::int from pg_class c
           where c.relnamespace::regnamespace::text in ('public', 'lore_private')
             and c.relkind in ('r', 'p') and not c.relrowsecurity), 0,
          '8: every table in public and lore_private has row level security');
select is((select count(*)::int from pg_proc p
           where p.pronamespace::regnamespace::text in ('public', 'lore_private') and p.prosecdef
             and not exists (select 1 from unnest(coalesce(p.proconfig, '{}'::text[])) c where c like 'search_path=%')), 0,
          '8: every SECURITY DEFINER function pins its search_path');

-- 9a. can_see_night: the same answers ---------------------------------------------------------------
create temp table sees (who int primary key, ok boolean) on commit drop;
grant insert on sees to authenticated;
do $$
begin
  for i in 1..5 loop
    perform pg_temp.act(i);
    set local role authenticated;
    insert into sees values (i, public.can_see_night(pg_temp.n(1)));
    reset role;
  end loop;
end $$;
select results_eq('select who, ok from sees order by who',
                  $$values (1, true), (2, true), (3, true), (4, true), (5, false)$$,
                  '9: the owner, followers and a tagged person see the night; a stranger doesn''t');
select is(public.can_see_night(null), false, '9: no night, no');
select is(public.can_see_night(gen_random_uuid()), false, '9: a night that isn''t there, no');
select set_config('request.jwt.claims', '', true);
select is(public.can_see_night(pg_temp.n(1)), false, '9: signed out, no');
select ok(has_function_privilege('authenticated', 'public.can_see_night(uuid)', 'execute')
          and not has_function_privilege('anon', 'public.can_see_night(uuid)', 'execute')
          and pg_get_functiondef('public.can_see_night(uuid)'::regprocedure) !~ 'information_schema|execute',
          '9: same grants, and no catalog lookup left');

-- 9b. Badges after a stop ------------------------------------------------------------------------------
update public.badge_tiers set threshold = 1 where kind in ('trailblazer', 'tastemaker') and tier = 1;
update public.nights set created_at = now() - interval '2 days' where id = pg_temp.n(2);
insert into public.stops (night_id, name, category, latitude, longitude) values
  (pg_temp.n(2), 'Trick Dog', 'drinks', 40.7201, -73.9901), (pg_temp.n(3), 'Elsewhere', 'club', 40.71, -73.92);
delete from public.user_badges where user_id in (pg_temp.u(1), pg_temp.u(2), pg_temp.u(3));
insert into public.stops (night_id, name, category, latitude, longitude)
values (pg_temp.n(5), ' trick  DOG', 'drinks', 40.7201, -73.9901);
select is((select array_agg(kind order by kind) from public.user_badges
           where user_id = pg_temp.u(2) and kind in ('trailblazer', 'tastemaker')),
          array['tastemaker', 'trailblazer'], '9: a friend who logged the place first gets both badges at once');
select is((select count(*)::int from public.user_badges
           where user_id = pg_temp.u(3) and kind in ('trailblazer', 'tastemaker')), 0,
          '9: a friend who never went there doesn''t');
select ok(exists (select 1 from public.user_badges where user_id = pg_temp.u(1) and kind = 'explorer') = false
          and exists (select 1 from lore_private.badge_metrics(pg_temp.u(1)) m where m.kind = 'regular' and m.value > 0),
          '9: the person''s own badges are still worked out');

-- 9c-e. Indexes --------------------------------------------------------------------------------------------
select has_index('public', 'users', 'users_phone_idx', '9: phone numbers have one');
select has_index('public', 'pending_night_tags', 'pending_night_tags_open_phone_idx', '9: open tags by number have one');
select has_index('public', 'user_follow_suggestions', 'user_follow_suggestions_reason_night_idx', '9: suggestions by night have one');
select pg_temp.act(5);
set local role authenticated;
select results_eq($$select username, matched_hash from public.match_contact_hashes(array[encode(sha256('+12125550106'::bytea), 'hex')])$$,
                  $$values ('test_audit_6', encode(sha256('+12125550106'::bytea), 'hex'))$$,
                  '9: matching by hash finds the same person as before');
select is((select count(*)::int from public.match_contacts(array['+12125550101'])), 1, '9: and by number');
reset role;

select * from finish();
rollback;
