-- supabase/tests/storage_refs_l4_private_cards.sql
--
-- pgTAP tests for supabase/migrations/20261216210000_storage_refs_l4_private_cards.sql:
-- photo rows and share cards may only name our own Storage (security audit L4), a night that
-- isn't public holds no share card, and the app can find its private nights' card files.
--
-- NOT APPLIED. Ben applies the migration by hand; this file only tests it.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db
--     or  pg_prove -d "$DB_URL" supabase/tests/storage_refs_l4_private_cards.sql
-- It is one transaction: everything it inserts is undone by the final ROLLBACK.
--
-- People ...-a000-00000000510X: 1 owner, 2 someone else.
-- Nights ...-b000-00000000510X: 1 owner's public night, 2 owner's private night,
--                               3 someone else's private night.
--
-- What it covers
--   1. storage_ref_ok: what the app writes passes; other hosts, other folders, other nights,
--      odd names and the wrong bucket don't.
--   2. night_photos.url from the app: our paths and our public URLs go in; anything else is
--      refused with 22023 and nothing is written. Server code (postgres) isn't checked.
--   3. nights.card_url from the app: the same rule; an old row with a bad value can still have
--      its other columns edited.
--   4. A night that isn't public holds no card: making it private clears card_url, and saving a
--      card on a private night stores none.
--   5. my_private_night_card_files: only the caller's own files, only on their nights that
--      aren't public; anon can't call it.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';

select plan(30);

-- Setup ------------------------------------------------------------------------------------
insert into auth.users (id, email)
select ('00000000-0000-4000-a000-00000000510' || i)::uuid, 'l4-' || i || '@test.local'
from generate_series(1, 2) as i;

insert into public.invites (inviter_id, invitee_id, code_used)
select null, ('00000000-0000-4000-a000-00000000510' || i)::uuid, 'L4-TEST'
from generate_series(1, 2) as i
where not exists (select 1 from public.invites v
                  where v.invitee_id = ('00000000-0000-4000-a000-00000000510' || i)::uuid);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-000000005101', 'test_l4_owner', 'Owner'),
  ('00000000-0000-4000-a000-000000005102', 'test_l4_other', 'Other')
  on conflict (id) do nothing;

insert into public.nights (id, user_id, title, person, date, bucket, rank_index, visibility) values
  ('00000000-0000-4000-b000-000000005101', '00000000-0000-4000-a000-000000005101', 'L4 public', '', '2026-12-01', 'loved', 0, 'public'),
  ('00000000-0000-4000-b000-000000005102', '00000000-0000-4000-a000-000000005101', 'L4 private', '', '2026-12-02', 'fine', 1, 'private'),
  ('00000000-0000-4000-b000-000000005103', '00000000-0000-4000-a000-000000005102', 'L4 other private', '', '2026-12-02', 'fine', 0, 'private');

-- Only where a bucket is missing (a fresh local stack): a real bucket row is never written.
insert into storage.buckets (id, name, public)
select b.id, b.id, false
from (values ('night-photos'), ('night-cards')) as b(id)
where not exists (select 1 from storage.buckets x where x.id = b.id);

-- Runs one statement that returns one text value as a signed-in person (or as p_role with no
-- user id when p_uid is null), then switches back. Answers the value, 'nothing' for null, or
-- the SQLSTATE if it was refused.
create function pg_temp.act(p_uid uuid, p_sql text, p_role text default 'authenticated')
returns text
language plpgsql
as $$
declare
  v_me  text := current_user;
  v_out text;
begin
  perform set_config('request.jwt.claims',
                     json_strip_nulls(json_build_object('sub', p_uid, 'role', p_role))::text, true);
  begin
    execute format('set local role %I', p_role);
    execute p_sql into v_out;
    v_out := coalesce(v_out, 'nothing');
  exception when others then
    v_out := sqlstate;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  return v_out;
end $$;

-- The owner adds a photo row to their public night with this url.
create function pg_temp.add_photo(p_url text)
returns text language sql as $$
  select pg_temp.act('00000000-0000-4000-a000-000000005101', format(
    'insert into public.night_photos (night_id, user_id, url) values (%L, %L, %L) returning ''ok''',
    '00000000-0000-4000-b000-000000005101', '00000000-0000-4000-a000-000000005101', p_url));
$$;

-- The owner sets the card of one of their nights.
create function pg_temp.set_card(p_night uuid, p_url text)
returns text language sql as $$
  select pg_temp.act('00000000-0000-4000-a000-000000005101', format(
    'update public.nights set card_url = %L where id = %L returning coalesce(card_url, ''null'')',
    p_url, p_night));
$$;

-- 1. storage_ref_ok ----------------------------------------------------------------------------
select ok(lore_private.storage_ref_ok('night-photos',
            '00000000-0000-4000-a000-000000005101/00000000-0000-4000-b000-000000005101/0d9c5e1a-1111-4aaa-8bbb-123456789abc.jpg',
            '00000000-0000-4000-a000-000000005101', '00000000-0000-4000-b000-000000005101'),
          '1: a new night photo path passes');
select ok(lore_private.storage_ref_ok('night-photos',
            '00000000-0000-4000-a000-000000005101/00000000-0000-4000-B000-000000005101/00000000-0000-4000-c000-000000005101/AB12-CD.jpg',
            '00000000-0000-4000-a000-000000005101', '00000000-0000-4000-b000-000000005101'),
          '1: a stop photo path passes, upper case night folder too');
select ok(lore_private.storage_ref_ok('night-photos',
            'https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/night-photos/00000000-0000-4000-a000-000000005101/00000000-0000-4000-b000-000000005101/1700000000_1234.jpg',
            '00000000-0000-4000-a000-000000005101', '00000000-0000-4000-b000-000000005101'),
          '1: an older build''s public URL passes');
select ok(lore_private.storage_ref_ok('night-cards',
            '00000000-0000-4000-a000-000000005101/00000000-0000-4000-b000-000000005101/card_0d9c5e1a-1111-4aaa-8bbb-123456789abc.jpg',
            '00000000-0000-4000-a000-000000005101', '00000000-0000-4000-b000-000000005101'),
          '1: a share card path passes');
select ok(not lore_private.storage_ref_ok('night-photos',
            'https://evil.example/storage/v1/object/public/night-photos/00000000-0000-4000-a000-000000005101/00000000-0000-4000-b000-000000005101/x.jpg',
            '00000000-0000-4000-a000-000000005101', '00000000-0000-4000-b000-000000005101'),
          '1: another host fails');
select ok(not lore_private.storage_ref_ok('night-photos',
            '00000000-0000-4000-a000-000000005102/00000000-0000-4000-b000-000000005101/x.jpg',
            '00000000-0000-4000-a000-000000005101', '00000000-0000-4000-b000-000000005101'),
          '1: someone else''s folder fails');
select ok(not lore_private.storage_ref_ok('night-photos',
            '00000000-0000-4000-a000-000000005101/00000000-0000-4000-b000-000000005102/x.jpg',
            '00000000-0000-4000-a000-000000005101', '00000000-0000-4000-b000-000000005101'),
          '1: another night''s folder fails');
select ok(not lore_private.storage_ref_ok('night-photos',
            '00000000-0000-4000-a000-000000005101/00000000-0000-4000-b000-000000005101/../x.jpg',
            '00000000-0000-4000-a000-000000005101', '00000000-0000-4000-b000-000000005101'),
          '1: a .. folder fails');
select ok(not lore_private.storage_ref_ok('night-cards',
            '00000000-0000-4000-a000-000000005101/00000000-0000-4000-b000-000000005101/00000000-0000-4000-c000-000000005101/card_1.jpg',
            '00000000-0000-4000-a000-000000005101', '00000000-0000-4000-b000-000000005101'),
          '1: a card has no stop folder');
select ok(not lore_private.storage_ref_ok('night-photos',
            'https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/sign/night-photos/00000000-0000-4000-a000-000000005101/00000000-0000-4000-b000-000000005101/x.jpg?token=t',
            '00000000-0000-4000-a000-000000005101', '00000000-0000-4000-b000-000000005101'),
          '1: a signed link (it runs out) fails');

-- 2. night_photos.url ----------------------------------------------------------------------------
select is(pg_temp.add_photo('00000000-0000-4000-a000-000000005101/00000000-0000-4000-b000-000000005101/new-1.jpg'),
          'ok', '2: the app''s path goes in');
select is(pg_temp.add_photo('https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/night-photos/00000000-0000-4000-a000-000000005101/00000000-0000-4000-b000-000000005101/old-1.jpg'),
          'ok', '2: an older build''s public URL goes in');
select is(pg_temp.add_photo('https://tracker.example/pixel.gif'), '22023', '2: any other URL is refused');
select is(pg_temp.add_photo('00000000-0000-4000-a000-000000005102/00000000-0000-4000-b000-000000005101/x.jpg'),
          '22023', '2: a path in someone else''s folder is refused');
select is((select count(*)::int from public.night_photos where night_id = '00000000-0000-4000-b000-000000005101'),
          2, '2: only the two good rows were written');
insert into public.night_photos (night_id, user_id, url)
values ('00000000-0000-4000-b000-000000005101', '00000000-0000-4000-a000-000000005101', 'test/server/1.jpg');
select is((select count(*)::int from public.night_photos where url = 'test/server/1.jpg'),
          1, '2: server code (postgres) isn''t checked');

-- 3. nights.card_url ------------------------------------------------------------------------------
select is(pg_temp.set_card('00000000-0000-4000-b000-000000005101',
            '00000000-0000-4000-a000-000000005101/00000000-0000-4000-b000-000000005101/card_new.jpg'),
          '00000000-0000-4000-a000-000000005101/00000000-0000-4000-b000-000000005101/card_new.jpg',
          '3: the app''s card path goes in');
select is(pg_temp.set_card('00000000-0000-4000-b000-000000005101', 'https://evil.example/card.jpg'),
          '22023', '3: any other URL is refused');
select is((select card_url from public.nights where id = '00000000-0000-4000-b000-000000005101'),
          '00000000-0000-4000-a000-000000005101/00000000-0000-4000-b000-000000005101/card_new.jpg',
          '3: the refused write changed nothing');
-- An old row written before the check: its other columns can still be edited.
update public.nights set card_url = 'https://old.example/card.jpg' where id = '00000000-0000-4000-b000-000000005101';
select is(pg_temp.act('00000000-0000-4000-a000-000000005101',
            $q$update public.nights set title = 'L4 renamed' where id = '00000000-0000-4000-b000-000000005101' returning title$q$),
          'L4 renamed', '3: an old row''s title can still change');
select is(pg_temp.set_card('00000000-0000-4000-b000-000000005101', null), 'null', '3: clearing the card is fine');

-- 4. Private nights hold no card -------------------------------------------------------------------
select is(pg_temp.set_card('00000000-0000-4000-b000-000000005102',
            '00000000-0000-4000-a000-000000005101/00000000-0000-4000-b000-000000005102/card_x.jpg'),
          'null', '4: a card saved on a private night stores no link');
select is(pg_temp.set_card('00000000-0000-4000-b000-000000005101',
            '00000000-0000-4000-a000-000000005101/00000000-0000-4000-b000-000000005101/card_2.jpg'),
          '00000000-0000-4000-a000-000000005101/00000000-0000-4000-b000-000000005101/card_2.jpg',
          '4: the public night has a card');
select is(pg_temp.act('00000000-0000-4000-a000-000000005101',
            $q$update public.nights set visibility = 'private' where id = '00000000-0000-4000-b000-000000005101' returning coalesce(card_url, 'null')$q$),
          'null', '4: making the night private drops its card link');
update public.nights set visibility = 'public' where id = '00000000-0000-4000-b000-000000005101';
update public.nights set card_url = 'anything' where id = '00000000-0000-4000-b000-000000005103';
select is((select card_url from public.nights where id = '00000000-0000-4000-b000-000000005103'),
          null, '4: even server code can''t give a private night a card link');

-- 5. my_private_night_card_files ----------------------------------------------------------------------
insert into storage.objects (bucket_id, name) values
  ('night-cards', '00000000-0000-4000-a000-000000005101/00000000-0000-4000-b000-000000005101/card_public.jpg'),
  ('night-cards', '00000000-0000-4000-a000-000000005101/00000000-0000-4000-b000-000000005102/card_a.jpg'),
  -- Upper case night folder: still the private night.
  ('night-cards', '00000000-0000-4000-a000-000000005101/00000000-0000-4000-B000-000000005102/card_b.jpg'),
  ('night-cards', '00000000-0000-4000-a000-000000005102/00000000-0000-4000-b000-000000005103/card_other.jpg'),
  -- Someone else's file in a folder named after the owner's private night.
  ('night-cards', '00000000-0000-4000-a000-000000005102/00000000-0000-4000-b000-000000005102/card_c.jpg'),
  ('night-photos', '00000000-0000-4000-a000-000000005101/00000000-0000-4000-b000-000000005102/photo.jpg');

select is(pg_temp.act('00000000-0000-4000-a000-000000005101',
            $q$select string_agg(split_part(name, '/', 3), ',' order by split_part(name, '/', 3)) from public.my_private_night_card_files()$q$),
          'card_a.jpg,card_b.jpg', '5: the owner gets their own private night''s cards, nothing else');
select is(pg_temp.act('00000000-0000-4000-a000-000000005102',
            $q$select string_agg(split_part(name, '/', 3), ',' order by split_part(name, '/', 3)) from public.my_private_night_card_files()$q$),
          'card_other.jpg', '5: the other person gets only theirs');
select is(pg_temp.act(null, $q$select count(*)::text from public.my_private_night_card_files()$q$, 'anon'),
          '42501', '5: anon can''t call it');
select is(pg_temp.act(null, $q$select count(*)::text from public.my_private_night_card_files()$q$),
          '0', '5: a session with no user id gets nothing');
select ok(has_function_privilege('authenticated', 'public.my_private_night_card_files()', 'EXECUTE'),
          '5: authenticated can call it');

select * from finish();

rollback;
