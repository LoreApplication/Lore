-- supabase/tests/add_shared_night_photo_once.sql
--
-- pgTAP tests for supabase/migrations/20261229171000_add_shared_night_photo_once.sql. Run on a local
-- stack or in CI (db-tests.yml), never live. One transaction, rolled back at the end.
--
-- People: 1 ana logs the night, 2 bo and 3 cat are tagged on it.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';
set local client_min_messages = warning;

select plan(11);

create function pg_temp.u(i int) returns uuid language sql immutable as
  $$select ('00000000-0000-4000-a000-00000000fb0' || i)::uuid$$;
create function pg_temp.n() returns uuid language sql immutable as
  $$select '00000000-0000-4000-b000-00000000fb01'::uuid$$;
create function pg_temp.act(i int) returns void language sql as
  $$select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(i), 'role', 'authenticated')::text, true)$$;
create function pg_temp.add(p_file text) returns uuid language sql as
  $$select public.add_shared_night_photo(pg_temp.n(),
      'https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/night-photos/' || auth.uid() || '/' || pg_temp.n() || '/' || p_file)$$;
create function pg_temp.photos(i int) returns int language sql security definer as
  $$select count(*)::int from public.night_photos where night_id = pg_temp.n() and user_id = pg_temp.u(i)$$;
grant execute on all functions in schema pg_temp to authenticated;

insert into auth.users (id, email) select pg_temp.u(i), 'once-' || i || '@test.local' from generate_series(1, 3) i;
insert into public.invites (inviter_id, invitee_id, code_used)
select null, pg_temp.u(i), 'ONCE-TEST' from generate_series(1, 3) i;
insert into public.users (id, username) select pg_temp.u(i), 'test_once_' || i from generate_series(1, 3) i;
insert into public.nights (id, user_id, title, person, date) values (pg_temp.n(), pg_temp.u(1), 'One', '', '2026-12-12');
insert into public.night_tags (night_id, tagged_user_id, tagged_by)
select pg_temp.n(), pg_temp.u(i), pg_temp.u(1) from generate_series(2, 3) i;

create temp table got (step text primary key, id uuid) on commit drop;
grant all on got to authenticated;

select pg_temp.act(2);
set local role authenticated;
insert into got values ('first', pg_temp.add('a.jpg'));
insert into got values ('again', pg_temp.add('a.jpg'));
insert into got values ('other', pg_temp.add('b.jpg'));
select isnt((select id from got where step = 'first'), null, 'a tagged person adds a photo');
select is((select id from got where step = 'again'), (select id from got where step = 'first'),
          'sent again, it gives back the same photo');
select is(pg_temp.photos(2), 2, 'and it is on the night once');
select isnt((select id from got where step = 'other'), (select id from got where step = 'first'), 'another photo is its own');

-- Someone else's photo with the same file name is theirs.
select pg_temp.act(3);
insert into got values ('cat', pg_temp.add('a.jpg'));
select isnt((select id from got where step = 'cat'), (select id from got where step = 'first'), 'each person''s photo is their own');
select is(pg_temp.photos(3), 1, 'on the night too');

-- At the limit, one that's there already is still fine, and a new one still isn't.
select pg_temp.act(2);
select lives_ok($$select pg_temp.add(i || '.jpg') from generate_series(3, 30) i$$, 'up to 30');
select is(pg_temp.add('a.jpg'), (select id from got where step = 'first'), 'sent again at the limit, still the same photo');
select throws_ok($$select pg_temp.add('31.jpg')$$, '54000', 'photo_limit', 'no more than 30');

-- Off the night, sending one again is refused like any other.
reset role;
delete from public.night_tags where night_id = pg_temp.n() and tagged_user_id = pg_temp.u(3);
select pg_temp.act(3);
set local role authenticated;
select throws_ok($$select pg_temp.add('a.jpg')$$, '42501', 'not_on_this_night', 'someone untagged can''t');
reset role;
select is(pg_temp.photos(3), 1, 'and nothing was added');

select * from finish();
rollback;
