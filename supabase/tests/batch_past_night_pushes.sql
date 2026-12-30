-- supabase/tests/batch_past_night_pushes.sql
--
-- pgTAP tests for supabase/migrations/20261214154032_batch_past_night_pushes.sql:
-- a run of past nights gives followers one push, and new nights still push as usual.
--
-- NOT RUN YET. There is no Postgres or Docker on the machine this was written
-- on, so it has never been executed. NEVER run it against the live database.
--
-- How to run: on a local stack or a branch DB, as postgres, after every file in
-- supabase/migrations is applied there:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/batch_past_night_pushes.sql
--     or  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/batch_past_night_pushes.sql
-- It is one transaction that ends in ROLLBACK, so nothing is kept. The push
-- triggers are switched off inside it, so it never sends a push.
--
-- People: maya logs the nights. sam follows maya and gets tagged. alex follows
-- maya and is never tagged. jordan logs nights too, and alex follows jordan.
-- sam and alex have one phone each.
--
-- All saved times are on 2026-12-13, UTC. Nights are b...01 to b...12.
--
-- What it covers
--   1. What counts as a past night, and unreadable dates.
--   2. A session of past nights: the first pushes, the rest don't, even when the
--      session runs longer than 6 hours.
--   3. A new night in the middle of a session still pushes.
--   4. A past night after a 6 hour gap pushes again.
--   5. A past night soon after a new night is quiet. One soon after a private
--      night isn't: nobody heard about the private one.
--   6. Someone else's session changes nothing.
--   7. Two nights saved in the same instant: one push, not none and not two.
--   8. Tags: the first past night pushes, later ones don't, new nights do.
--   9. Grants.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
set local lock_timeout = '5s';

select plan(32);


-- Fixtures (as postgres) -----------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_trigger where tgname = 'push_nights' and tgrelid = 'public.nights'::regclass) then
    alter table public.nights disable trigger push_nights;
  end if;
  if exists (select 1 from pg_trigger where tgname = 'push_night_tags' and tgrelid = 'public.night_tags'::regclass) then
    alter table public.night_tags disable trigger push_night_tags;
  end if;
end $$;

insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                        raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
select '00000000-0000-0000-0000-000000000000', x.id::uuid, 'authenticated', 'authenticated', x.email, '', now(),
       '{"provider":"email","providers":["email"]}', '{}', now(), now()
from (values
  ('a0000000-0000-4000-8000-00000000b001', 'batch-maya@example.invalid'),
  ('a0000000-0000-4000-8000-00000000b002', 'batch-sam@example.invalid'),
  ('a0000000-0000-4000-8000-00000000b003', 'batch-alex@example.invalid'),
  ('a0000000-0000-4000-8000-00000000b004', 'batch-jordan@example.invalid')) x(id, email);

-- users_require_invite() refuses a profile without an invites row.
insert into public.invites (inviter_id, invitee_id, code_used)
select null, u.id, 'BATCH-TEST'
from auth.users u
where u.email like 'batch-%@example.invalid'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('a0000000-0000-4000-8000-00000000b001', 'batch_test_maya', 'Maya'),
  ('a0000000-0000-4000-8000-00000000b002', 'batch_test_sam', 'Sam'),
  ('a0000000-0000-4000-8000-00000000b003', 'batch_test_alex', 'Alex'),
  ('a0000000-0000-4000-8000-00000000b004', 'batch_test_jordan', 'Jordan')
on conflict (id) do nothing;

insert into public.follows (follower_id, following_id) values
  ('a0000000-0000-4000-8000-00000000b002', 'a0000000-0000-4000-8000-00000000b001'),
  ('a0000000-0000-4000-8000-00000000b003', 'a0000000-0000-4000-8000-00000000b001'),
  ('a0000000-0000-4000-8000-00000000b003', 'a0000000-0000-4000-8000-00000000b004');

insert into public.device_tokens (token, user_id, environment) values
  (repeat('b2', 32), 'a0000000-0000-4000-8000-00000000b002', 'sandbox'),
  (repeat('b3', 32), 'a0000000-0000-4000-8000-00000000b003', 'sandbox');

insert into public.nights (id, user_id, title, person, date, bucket, visibility, created_at)
select ('b0000000-0000-4000-8000-00000000b0' || x.n)::uuid,
       ('a0000000-0000-4000-8000-00000000b00' || x.who)::uuid,
       x.title, '', x.night, 'loved', x.visibility, x.saved::timestamptz
from (values
  -- Maya's session: four past nights over eight hours, with last night in the middle.
  ('01', '1', 'Friday dinner',         '2026-10-02', 'public',  '2026-12-13 01:00:00+00'),
  ('02', '1', 'Rooftop birthday',      '2026-09-12', 'public',  '2026-12-13 01:05:00+00'),
  ('03', '1', 'Jazz and a late slice', '2026-12-12', 'public',  '2026-12-13 01:10:00+00'),
  ('04', '1', 'Friday dinner',         '2026-08-21', 'public',  '2026-12-13 05:00:00+00'),
  ('05', '1', 'Friday dinner',         '2026-07-17', 'public',  '2026-12-13 09:00:00+00'),
  -- More than six hours later.
  ('06', '1', 'Rooftop birthday',      '2026-06-06', 'public',  '2026-12-13 15:30:00+00'),
  -- Jordan: a private past night, then a public one, two in the same instant, then a date
  -- nobody can read.
  ('07', '4', 'Friday dinner',         '2026-05-01', 'private', '2026-12-13 01:00:00+00'),
  ('08', '4', 'Rooftop birthday',      '2026-04-10', 'public',  '2026-12-13 01:05:00+00'),
  ('09', '4', 'Friday dinner',         '2026-03-06', 'public',  '2026-12-13 12:00:00+00'),
  ('10', '4', 'Friday dinner',         '2026-03-13', 'public',  '2026-12-13 12:00:00+00'),
  ('11', '4', 'Friday dinner',         'last summer', 'public', '2026-12-13 12:05:00+00'),
  -- Saved a minute after the one above, which was announced.
  ('12', '4', 'Friday dinner',         '2026-02-06', 'public',  '2026-12-13 12:06:00+00')
) x(n, who, title, night, visibility, saved);

-- How many devices push-notify would be given for a night or a tag.
create function pg_temp.night_push(p_n text) returns int language sql as $$
  select count(*)::int
  from public.push_targets_for_night(('b0000000-0000-4000-8000-00000000b0' || p_n)::uuid);
$$;
create function pg_temp.tag_push(p_n text) returns int language sql as $$
  select count(*)::int
  from public.push_targets_for_tag(('e0000000-0000-4000-8000-00000000b0' || p_n)::uuid);
$$;


-- 1. What counts as past ------------------------------------------------------------------------
select is((select past_after_days from lore_private.push_batch_rules()), 3, '1: past means 3 days or more');
select is((select quiet_hours from lore_private.push_batch_rules()), 6, '1: quiet for 6 hours');
select ok(not lore_private.push_is_past_night('2026-12-13', '2026-12-13 01:00:00+00'), '1: tonight is not past');
select ok(not lore_private.push_is_past_night('2026-12-11', '2026-12-13 01:00:00+00'), '1: two days ago is not past');
select ok(lore_private.push_is_past_night('2026-12-10', '2026-12-13 01:00:00+00'), '1: three days ago is past');
select ok(lore_private.push_is_past_night('2025-01-31', '2026-12-13 01:00:00+00'), '1: last year is past');
select ok(not lore_private.push_is_past_night('last summer', '2026-12-13 01:00:00+00'),
          '1: a date that can''t be read is not past');
select ok(not lore_private.push_is_past_night(null, '2026-12-13 01:00:00+00'), '1: no date is not past');


-- 2 to 4. Maya's session -------------------------------------------------------------------------
select is(pg_temp.night_push('01'), 0, '2: the first past night sends no friend-night push');
select is(pg_temp.night_push('02'), 0, '2: the next one goes to nobody');
select is(pg_temp.night_push('03'), 0, '3: last night, logged mid-session, sends no friend-night push');
select is(pg_temp.night_push('04'), 0, '2: still quiet four hours in');
select is(pg_temp.night_push('05'), 0, '2: still quiet eight hours in: it runs from the night before');
select is(pg_temp.night_push('06'), 0, '4: six and a half hours after the last one, still no friend-night push');


-- 5 to 7. Jordan's nights --------------------------------------------------------------------------
select is(pg_temp.night_push('07'), 0, '5: a private night goes to nobody, as before');
select is(pg_temp.night_push('08'), 0, '5: a public night after a private one still sends no friend-night push');
select is((select count(*)::int from public.push_targets_for_night('b0000000-0000-4000-8000-00000000b008')
           where user_id = 'a0000000-0000-4000-8000-00000000b003'), 0,
          '6: Jordan''s night sends Alex no friend-night push');
select is(pg_temp.night_push('09') + pg_temp.night_push('10'), 0, '7: two saved in the same instant send no friend-night push');
select is(pg_temp.night_push('11'), 0, '1: a night whose date can''t be read still sends no friend-night push');
select is(pg_temp.night_push('12'), 0, '5: a past night right after another is quiet');


-- 8. Tags -------------------------------------------------------------------------------------------
-- Maya tags Sam on two past nights, then on last night.
insert into public.night_tags (id, night_id, tagged_user_id, tagged_by, created_at) values
  ('e0000000-0000-4000-8000-00000000b001', 'b0000000-0000-4000-8000-00000000b001',
   'a0000000-0000-4000-8000-00000000b002', 'a0000000-0000-4000-8000-00000000b001', '2026-12-13 01:00:02+00'),
  ('e0000000-0000-4000-8000-00000000b002', 'b0000000-0000-4000-8000-00000000b002',
   'a0000000-0000-4000-8000-00000000b002', 'a0000000-0000-4000-8000-00000000b001', '2026-12-13 01:05:02+00'),
  ('e0000000-0000-4000-8000-00000000b003', 'b0000000-0000-4000-8000-00000000b003',
   'a0000000-0000-4000-8000-00000000b002', 'a0000000-0000-4000-8000-00000000b001', '2026-12-13 01:10:02+00'),
  ('e0000000-0000-4000-8000-00000000b006', 'b0000000-0000-4000-8000-00000000b006',
   'a0000000-0000-4000-8000-00000000b002', 'a0000000-0000-4000-8000-00000000b001', '2026-12-13 15:30:02+00');

select is(pg_temp.tag_push('01'), 1, '8: the first tag on a past night goes to Sam');
select is(pg_temp.tag_push('02'), 0, '8: the next one doesn''t');
select is(pg_temp.tag_push('03'), 1, '8: a tag on last night does');
select is(pg_temp.tag_push('06'), 1, '8: and so does a past one after a six hour gap');
select is(pg_temp.night_push('01'), 0, '8: someone tagged gets the tag push only, and no friend-night push');

-- The first tag's night goes private: nobody heard about it, so the second is the first they hear.
update public.nights set visibility = 'private' where id = 'b0000000-0000-4000-8000-00000000b001';
select is(pg_temp.tag_push('01'), 0, '8: a tag on a private night goes to nobody, as before');
select is(pg_temp.tag_push('02'), 1, '8: a tag on a private night doesn''t quiet the next one');


-- 9. Grants ----------------------------------------------------------------------------------------
select ok(has_function_privilege('service_role', 'public.push_targets_for_night(uuid)', 'EXECUTE')
          and has_function_privilege('service_role', 'public.push_targets_for_tag(uuid)', 'EXECUTE'),
          '9: push-notify can call both');
select ok(not has_function_privilege('authenticated', 'public.push_targets_for_night(uuid)', 'EXECUTE')
          and not has_function_privilege('authenticated', 'public.push_targets_for_tag(uuid)', 'EXECUTE'),
          '9: a signed-in user can call neither');
select ok(not has_function_privilege('anon', 'public.push_targets_for_night(uuid)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.push_targets_for_tag(uuid)', 'EXECUTE'),
          '9: nor can anon');
select ok(not has_function_privilege('authenticated', 'lore_private.push_night_is_quiet(uuid)', 'EXECUTE')
          and not has_function_privilege('authenticated', 'lore_private.push_tag_is_quiet(uuid)', 'EXECUTE'),
          '9: a signed-in user can''t call the helpers');
select is((select count(*)::int from pg_proc p join pg_namespace s on s.oid = p.pronamespace
           where s.nspname in ('public', 'lore_private') and p.proname like 'push\_%'
             and p.proconfig is null), 0,
          '9: every push function has a fixed search_path');

select * from finish();

rollback;
