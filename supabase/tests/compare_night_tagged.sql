-- supabase/tests/compare_night_tagged.sql
--
-- Tests for public.compare_night after
-- supabase/migrations/20261209194955_compare_night_tagged.sql.
--
-- LOCAL STACK OR BRANCH DB ONLY, never live: it inserts throwaway users, nights, tags and
-- blocks, then ROLLBACK undoes everything. Run as postgres (the SQL editor's default):
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/compare_night_tagged.sql
-- Any failure raises an exception; success ends with the notice
-- "compare_night_tagged: all checks passed".
--
-- People (fixed uuids so the script is repeatable):
--   a owner      tags b, c, d, e, f on night 1
--   b ranked     has a linked copy (night 2), tagged on the night and on a stop
--   c pending    tagged, no copy
--   d blocked    tagged, then blocked by the owner (a blocks d)
--   e cut-off    tagged, then blocked the owner (e blocks a); the tag is still in the table,
--                but RLS (blocks_hide_night_tags) hides it from everyone
--   f pending    tagged, no copy, name sorts before c's
--   g outsider   not tagged
--   h aardvark   ranked (night 3, saved after b's), name sorts before b's

begin;

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-00000000000a', 'owner@test.local'),
  ('00000000-0000-4000-a000-00000000000b', 'ranked@test.local'),
  ('00000000-0000-4000-a000-00000000000c', 'pending@test.local'),
  ('00000000-0000-4000-a000-00000000000d', 'blocked@test.local'),
  ('00000000-0000-4000-a000-00000000000e', 'cutoff@test.local'),
  ('00000000-0000-4000-a000-00000000000f', 'pending2@test.local'),
  ('00000000-0000-4000-a000-000000000010', 'outsider@test.local'),
  ('00000000-0000-4000-a000-000000000011', 'ranked2@test.local');
insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-00000000000a', 'test_owner', 'Owner'),
  ('00000000-0000-4000-a000-00000000000b', 'test_ranked', 'Ranked'),
  ('00000000-0000-4000-a000-00000000000c', 'test_pending', 'Pending'),
  ('00000000-0000-4000-a000-00000000000d', 'test_blocked', 'Blocked'),
  ('00000000-0000-4000-a000-00000000000e', 'test_cutoff', 'Cutoff'),
  ('00000000-0000-4000-a000-00000000000f', 'test_another', 'Another'),
  ('00000000-0000-4000-a000-000000000010', 'test_outsider', 'Outsider'),
  ('00000000-0000-4000-a000-000000000011', 'test_aardvark', 'Aardvark')
  on conflict (id) do nothing;   -- in case a trigger on auth.users already made them
insert into public.nights (id, user_id, title, person, date, bucket, rank_index, tagged_from_night_id) values
  ('00000000-0000-4000-b000-000000000001', '00000000-0000-4000-a000-00000000000a', 'Test night', '', now(), 'loved', 0, null),
  ('00000000-0000-4000-b000-000000000002', '00000000-0000-4000-a000-00000000000b', 'Test night', '', now(), 'fine', 2,
   '00000000-0000-4000-b000-000000000001'),
  ('00000000-0000-4000-b000-000000000003', '00000000-0000-4000-a000-000000000011', 'Test night', '', now(), 'meh', 5,
   '00000000-0000-4000-b000-000000000001');
insert into public.stops (id, night_id, name, category) values
  ('00000000-0000-4000-c000-000000000001', '00000000-0000-4000-b000-000000000001', 'Test stop', 'Drinks');
-- Tags go in before the blocks: the block guard trigger refuses a tag across a block.
insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id) values
  ('00000000-0000-4000-b000-000000000001', '00000000-0000-4000-a000-00000000000b', '00000000-0000-4000-a000-00000000000a', null),
  ('00000000-0000-4000-b000-000000000001', '00000000-0000-4000-a000-00000000000b', '00000000-0000-4000-a000-00000000000a',
   '00000000-0000-4000-c000-000000000001'),
  ('00000000-0000-4000-b000-000000000001', '00000000-0000-4000-a000-00000000000c', '00000000-0000-4000-a000-00000000000a', null),
  ('00000000-0000-4000-b000-000000000001', '00000000-0000-4000-a000-00000000000d', '00000000-0000-4000-a000-00000000000a', null),
  ('00000000-0000-4000-b000-000000000001', '00000000-0000-4000-a000-00000000000e', '00000000-0000-4000-a000-00000000000a', null),
  ('00000000-0000-4000-b000-000000000001', '00000000-0000-4000-a000-00000000000f', '00000000-0000-4000-a000-00000000000a', null),
  ('00000000-0000-4000-b000-000000000001', '00000000-0000-4000-a000-000000000011', '00000000-0000-4000-a000-00000000000a', null);
insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-a000-00000000000d'),
  ('00000000-0000-4000-a000-00000000000e', '00000000-0000-4000-a000-00000000000a');

create temp table got (caller text, pos int, user_id uuid, night_id uuid, bucket text,
                       rank_index int, is_owner boolean) on commit drop;
grant all on got to authenticated;

-- Each caller's rows, in the order the function returns them.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-00000000000a","role":"authenticated"}', true);
insert into got select 'owner', row_number() over (), user_id, night_id, bucket, rank_index, is_owner
  from public.compare_night('00000000-0000-4000-b000-000000000001');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-00000000000c","role":"authenticated"}', true);
insert into got select 'pending', row_number() over (), user_id, night_id, bucket, rank_index, is_owner
  from public.compare_night('00000000-0000-4000-b000-000000000001');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-00000000000e","role":"authenticated"}', true);
insert into got select 'cutoff', row_number() over (), user_id, night_id, bucket, rank_index, is_owner
  from public.compare_night('00000000-0000-4000-b000-000000000001');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000010","role":"authenticated"}', true);
insert into got select 'outsider', row_number() over (), user_id, night_id, bucket, rank_index, is_owner
  from public.compare_night('00000000-0000-4000-b000-000000000001');
reset role;

do $$
declare
  v_order text;
begin
  -- 1. The owner sees: owner, ranked friends by name (Aardvark, Ranked; b once although
  --    tagged twice), then not-yet-ranked friends by name (Another, Pending). Not d (blocked by the owner), not e (blocked the owner).
  select string_agg(u.username, ',' order by g.pos) into v_order
  from got g join public.users u on u.id = g.user_id where g.caller = 'owner';
  if v_order is distinct from 'test_owner,test_aardvark,test_ranked,test_another,test_pending' then
    raise exception 'FAIL 1: owner sees %', v_order;
  end if;
  if exists (select 1 from got where caller = 'owner' and user_id = '00000000-0000-4000-a000-00000000000c'
             and (night_id is not null or bucket is not null or rank_index is not null or is_owner)) then
    raise exception 'FAIL 1: a not-yet-ranked row has a night, bucket, rank or owner flag';
  end if;
  if not exists (select 1 from got where caller = 'owner' and user_id = '00000000-0000-4000-a000-00000000000b'
                 and night_id = '00000000-0000-4000-b000-000000000002' and rank_index = 2) then
    raise exception 'FAIL 1: the ranked friend''s row is wrong';
  end if;
  raise notice 'ok 1: owner sees owner, ranked friends by name, then not-yet-ranked by name';

  -- 2. Another tagged friend (c) sees the same people minus themselves. Not d or e either,
  --    although c has no block with them: their tags cross a block with the owner (the
  --    tagger), so RLS (blocks_hide_night_tags) hides those tags from everyone, and this
  --    SECURITY DEFINER function must hide them too. Regression: c saw both as "hasn't ranked yet".
  select string_agg(u.username, ',' order by g.pos) into v_order
  from got g join public.users u on u.id = g.user_id where g.caller = 'pending';
  if v_order is distinct from 'test_owner,test_aardvark,test_ranked,test_another' then
    raise exception 'FAIL 2: a tagged friend sees %', v_order;
  end if;
  raise notice 'ok 2: a tagged friend never sees a tag hidden by a block between owner and tagged';

  -- 3. Someone not tagged gets nothing.
  if exists (select 1 from got where caller = 'outsider') then
    raise exception 'FAIL 3: an untagged user got rows';
  end if;
  raise notice 'ok 3: an untagged user gets no rows';

  -- 3b. Someone whose tag is hidden by a block with the owner (e blocked a) is no longer
  --     "tagged on the night" and gets nothing, as for anyone untagged.
  if exists (select 1 from got where caller = 'cutoff') then
    raise exception 'FAIL 3b: a person cut off by a block still got the night''s list';
  end if;
  raise notice 'ok 3b: a tag hidden by a block gives no access';

  -- 4. Nobody appears twice for any caller.
  if exists (select 1 from got group by caller, user_id having count(*) > 1) then
    raise exception 'FAIL 4: a person appears twice';
  end if;
  raise notice 'ok 4: no duplicates';

  raise notice 'compare_night_tagged: all checks passed';
end $$;

rollback;
