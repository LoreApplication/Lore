-- supabase/tests/together_stats.sql
--
-- pgTAP tests for public.together_stats as defined by
-- supabase/migrations/20261212180000_together_stats.sql: nights together, matched
-- spots, same-band spots and loved-together names for a friend profile, with
-- the private-night, private-account and block rules.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after
-- every file in supabase/migrations is applied there:
--     supabase test db                   (runs every file in supabase/tests)
--     or  pg_prove -d "$DB_URL" supabase/tests/together_stats.sql
--     or  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/together_stats.sql
-- It is one transaction: it inserts throwaway users, invites, follows, nights,
-- stops, tags and blocks, and the final ROLLBACK undoes all of it.
--
-- People (fixed uuids so the script is repeatable). a is the main caller.
--   a caller    public. Follows b and d
--   b friend    public, followed by a. Does not follow a
--   c stranger  public, not followed by a
--   d locked    private account, followed by a
--   e closed    private account, not followed by a
--   f blocked   a blocks f
--
-- Nights (date order matters only for "latest band"):
--   1  a  2026-11-01  tags b                          stops: Cafe Rose loved, Trick Dog loved,
--                                                      Zuni meh, Nopa loved, Secret Bar loved,
--                                                      Nowhere loved (no coordinates)
--   2  b  copy of 1 (Rank it too)
--   3  b  2026-11-02  tags a (on a stop)              stops: Zuni fine, Nopa meh
--   4  a  copy of 3
--   5  b  2026-11-03  no tags                         stops: CAFÉ  ROSÉ loved, Trick Dog loved,
--                                                      Nowhere loved (no coordinates)
--   6  a  copy of 5 (no tag)
--   7  b  2026-11-04  PRIVATE night, tags a           stops: Secret Bar loved
--   8  b  copy of 9
--   9  a  2026-11-20  no tags                         stops: Zuni fine (a's latest Zuni band)
--   17 a  2026-11-21  PRIVATE night, tags b
--   10 c  tags a                                      stops: Trick Dog loved
--   11 c  no tags                                     stops: Zuni fine
--   12 d  tags a                                      stops: Nopa meh
--   13 a  tags e
--   14 e  tags a                                      stops: Cafe Rose loved
--   15 a  copy of 14 (no tag)
--   16 a  tags f (tag made before the block)
--
-- Expected for a:
--   b  nights 5 = {1,2} {3,4} {5,6} {8,9} {17}; 7 is private. Spots: Cafe Rose
--      (accents, case, spacing and 4-dp rounding match), Trick Dog, Zuni (a's
--      latest is fine, b fine), Nopa (loved vs meh) = 4 matched, 3 same band.
--      Secret Bar is only on b's private night; Nowhere has no coordinates.
--      loved: Cafe Rose, Trick Dog.
--   c  public, not followed: only nights that tag a are readable. 1 night,
--      Trick Dog matched (11 unreadable), 1 same band, loved Trick Dog.
--   d  private, followed: 1 night, Nopa matched, 0 same band, nothing loved.
--   e  private, not followed: only side (a) = 1 night; no spots or names.
--   f  blocked: zeros. a itself, an unknown id, null: zeros.
-- Expected for b looking at a (b doesn't follow a; a is public): a's readable
--   nights are only those tagging b (1). Nights: 3 and 7 (b's own tags on a;
--   7 is b's own private night, which counts for b), 1 (a's tag on b) with 2
--   (b's copy of 1) = 3 keys. 8 copies 9, unreadable to b: no. 17 is
--   private. a's spots come from night 1 only, b's from all of b's own nights
--   (7 included): 5 matched; Zuni is meh for a there (9 is unreadable), so 3
--   same band.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(31);

insert into auth.users (id, email) values
  ('00000000-0000-4000-a000-0000000007a1', 'ts-caller@test.local'),
  ('00000000-0000-4000-a000-0000000007b1', 'ts-friend@test.local'),
  ('00000000-0000-4000-a000-0000000007c1', 'ts-stranger@test.local'),
  ('00000000-0000-4000-a000-0000000007d1', 'ts-locked@test.local'),
  ('00000000-0000-4000-a000-0000000007e1', 'ts-closed@test.local'),
  ('00000000-0000-4000-a000-0000000007f1', 'ts-blocked@test.local');

-- users_require_invite refuses a public.users row without an invites row for it.
insert into public.invites (id, inviter_id, invitee_id, code_used)
select ('00000000-0000-4000-e000-' || right(u.id::text, 12))::uuid, null, u.id, 'TOGETHER-TEST'
from auth.users u
where u.email like 'ts-%@test.local'
  and not exists (select 1 from public.invites i where i.invitee_id = u.id);

insert into public.users (id, username, display_name) values
  ('00000000-0000-4000-a000-0000000007a1', 'test_ts_caller', 'Caller'),
  ('00000000-0000-4000-a000-0000000007b1', 'test_ts_friend', 'Friend'),
  ('00000000-0000-4000-a000-0000000007c1', 'test_ts_stranger', 'Stranger'),
  ('00000000-0000-4000-a000-0000000007d1', 'test_ts_locked', 'Locked'),
  ('00000000-0000-4000-a000-0000000007e1', 'test_ts_closed', 'Closed'),
  ('00000000-0000-4000-a000-0000000007f1', 'test_ts_blocked', 'Blocked')
  on conflict (id) do nothing;

-- a follows b and d while both are public; then d and e go private (as
-- postgres, which the is_private guard allows).
insert into public.follows (follower_id, following_id) values
  ('00000000-0000-4000-a000-0000000007a1', '00000000-0000-4000-a000-0000000007b1'),
  ('00000000-0000-4000-a000-0000000007a1', '00000000-0000-4000-a000-0000000007d1');
update public.users set is_private = true
where id in ('00000000-0000-4000-a000-0000000007d1', '00000000-0000-4000-a000-0000000007e1');

insert into public.nights (id, user_id, title, person, date, tagged_from_night_id, visibility, created_at) values
  ('00000000-0000-4000-b000-000000000701', '00000000-0000-4000-a000-0000000007a1', 'N1',  '', '2026-11-01', null, 'public',  now() - interval '40 days'),
  ('00000000-0000-4000-b000-000000000702', '00000000-0000-4000-a000-0000000007b1', 'N2',  '', '2026-11-01', '00000000-0000-4000-b000-000000000701', 'public', now() - interval '39 days'),
  ('00000000-0000-4000-b000-000000000703', '00000000-0000-4000-a000-0000000007b1', 'N3',  '', '2026-11-02', null, 'public',  now() - interval '38 days'),
  ('00000000-0000-4000-b000-000000000704', '00000000-0000-4000-a000-0000000007a1', 'N4',  '', '2026-11-02', '00000000-0000-4000-b000-000000000703', 'public', now() - interval '37 days'),
  ('00000000-0000-4000-b000-000000000705', '00000000-0000-4000-a000-0000000007b1', 'N5',  '', '2026-11-03', null, 'public',  now() - interval '36 days'),
  ('00000000-0000-4000-b000-000000000706', '00000000-0000-4000-a000-0000000007a1', 'N6',  '', '2026-11-03', '00000000-0000-4000-b000-000000000705', 'public', now() - interval '35 days'),
  ('00000000-0000-4000-b000-000000000707', '00000000-0000-4000-a000-0000000007b1', 'N7',  '', '2026-11-04', null, 'private', now() - interval '34 days'),
  ('00000000-0000-4000-b000-000000000709', '00000000-0000-4000-a000-0000000007a1', 'N9',  '', '2026-11-20', null, 'public',  now() - interval '20 days'),
  ('00000000-0000-4000-b000-000000000708', '00000000-0000-4000-a000-0000000007b1', 'N8',  '', '2026-11-20', '00000000-0000-4000-b000-000000000709', 'public', now() - interval '19 days'),
  ('00000000-0000-4000-b000-000000000717', '00000000-0000-4000-a000-0000000007a1', 'N17', '', '2026-11-21', null, 'private', now() - interval '18 days'),
  ('00000000-0000-4000-b000-000000000710', '00000000-0000-4000-a000-0000000007c1', 'N10', '', '2026-11-05', null, 'public',  now() - interval '30 days'),
  ('00000000-0000-4000-b000-000000000711', '00000000-0000-4000-a000-0000000007c1', 'N11', '', '2026-11-06', null, 'public',  now() - interval '29 days'),
  ('00000000-0000-4000-b000-000000000712', '00000000-0000-4000-a000-0000000007d1', 'N12', '', '2026-11-07', null, 'public',  now() - interval '28 days'),
  ('00000000-0000-4000-b000-000000000713', '00000000-0000-4000-a000-0000000007a1', 'N13', '', '2026-11-08', null, 'public',  now() - interval '27 days'),
  ('00000000-0000-4000-b000-000000000714', '00000000-0000-4000-a000-0000000007e1', 'N14', '', '2026-11-09', null, 'public',  now() - interval '26 days'),
  ('00000000-0000-4000-b000-000000000715', '00000000-0000-4000-a000-0000000007a1', 'N15', '', '2026-11-09', '00000000-0000-4000-b000-000000000714', 'public', now() - interval '25 days'),
  ('00000000-0000-4000-b000-000000000716', '00000000-0000-4000-a000-0000000007a1', 'N16', '', '2026-11-10', null, 'public',  now() - interval '24 days');

insert into public.stops (id, night_id, name, category, bucket, latitude, longitude) values
  -- a, night 1
  ('00000000-0000-4000-c000-000000000701', '00000000-0000-4000-b000-000000000701', 'Cafe Rose',   'Drinks', 'loved', 37.77491, -122.41941),
  ('00000000-0000-4000-c000-000000000702', '00000000-0000-4000-b000-000000000701', 'Trick Dog',   'Drinks', 'loved', 37.7590,  -122.4110),
  ('00000000-0000-4000-c000-000000000703', '00000000-0000-4000-b000-000000000701', 'Zuni',        'Dinner', 'meh',   37.7735,  -122.4216),
  ('00000000-0000-4000-c000-000000000704', '00000000-0000-4000-b000-000000000701', 'Nopa',        'Dinner', 'loved', 37.7750,  -122.4375),
  ('00000000-0000-4000-c000-000000000705', '00000000-0000-4000-b000-000000000701', 'Secret Bar',  'Drinks', 'loved', 37.7800,  -122.4100),
  ('00000000-0000-4000-c000-000000000706', '00000000-0000-4000-b000-000000000701', 'Nowhere',     'Drinks', 'loved', null,     null),
  -- b, night 3
  ('00000000-0000-4000-c000-000000000731', '00000000-0000-4000-b000-000000000703', 'Zuni',        'Dinner', 'fine',  37.7735,  -122.4216),
  ('00000000-0000-4000-c000-000000000732', '00000000-0000-4000-b000-000000000703', 'Nopa',        'Dinner', 'meh',   37.7750,  -122.4375),
  -- b, night 5
  ('00000000-0000-4000-c000-000000000751', '00000000-0000-4000-b000-000000000705', E'CAFÉ  ROSÉ', 'Drinks', 'loved', 37.77494, -122.41938),
  ('00000000-0000-4000-c000-000000000752', '00000000-0000-4000-b000-000000000705', 'trick dog',   'Drinks', 'loved', 37.7590,  -122.4110),
  ('00000000-0000-4000-c000-000000000753', '00000000-0000-4000-b000-000000000705', 'Nowhere',     'Drinks', 'loved', null,     null),
  -- b, night 7 (private)
  ('00000000-0000-4000-c000-000000000771', '00000000-0000-4000-b000-000000000707', 'Secret Bar',  'Drinks', 'loved', 37.7800,  -122.4100),
  -- a, night 9: a's latest Zuni band is fine
  ('00000000-0000-4000-c000-000000000791', '00000000-0000-4000-b000-000000000709', 'Zuni',        'Dinner', 'fine',  37.7735,  -122.4216),
  -- c
  ('00000000-0000-4000-c000-000000000801', '00000000-0000-4000-b000-000000000710', 'Trick Dog',   'Drinks', 'loved', 37.7590,  -122.4110),
  ('00000000-0000-4000-c000-000000000811', '00000000-0000-4000-b000-000000000711', 'Zuni',        'Dinner', 'fine',  37.7735,  -122.4216),
  -- d
  ('00000000-0000-4000-c000-000000000821', '00000000-0000-4000-b000-000000000712', 'Nopa',        'Dinner', 'meh',   37.7750,  -122.4375),
  -- e
  ('00000000-0000-4000-c000-000000000841', '00000000-0000-4000-b000-000000000714', 'Cafe Rose',   'Drinks', 'loved', 37.77491, -122.41941);

-- Tags go in before the block: the block guard trigger refuses a tag across a block.
insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id) values
  ('00000000-0000-4000-b000-000000000701', '00000000-0000-4000-a000-0000000007b1', '00000000-0000-4000-a000-0000000007a1', null),
  ('00000000-0000-4000-b000-000000000703', '00000000-0000-4000-a000-0000000007a1', '00000000-0000-4000-a000-0000000007b1', '00000000-0000-4000-c000-000000000731'),
  ('00000000-0000-4000-b000-000000000707', '00000000-0000-4000-a000-0000000007a1', '00000000-0000-4000-a000-0000000007b1', null),
  ('00000000-0000-4000-b000-000000000717', '00000000-0000-4000-a000-0000000007b1', '00000000-0000-4000-a000-0000000007a1', null),
  ('00000000-0000-4000-b000-000000000710', '00000000-0000-4000-a000-0000000007a1', '00000000-0000-4000-a000-0000000007c1', null),
  ('00000000-0000-4000-b000-000000000712', '00000000-0000-4000-a000-0000000007a1', '00000000-0000-4000-a000-0000000007d1', null),
  ('00000000-0000-4000-b000-000000000713', '00000000-0000-4000-a000-0000000007e1', '00000000-0000-4000-a000-0000000007a1', null),
  ('00000000-0000-4000-b000-000000000714', '00000000-0000-4000-a000-0000000007a1', '00000000-0000-4000-a000-0000000007e1', null),
  ('00000000-0000-4000-b000-000000000716', '00000000-0000-4000-a000-0000000007f1', '00000000-0000-4000-a000-0000000007a1', null);

insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-4000-a000-0000000007a1', '00000000-0000-4000-a000-0000000007f1');

create temp table got (call text, nights_together int, matched_spots int, same_band_spots int,
                       loved_together text[]) on commit drop;
grant all on got to authenticated;

-- SET LOCAL (not set_config) so nothing but TAP lines is printed.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000007a1","role":"authenticated"}';
insert into got select 'a/b',    f.* from public.together_stats('00000000-0000-4000-a000-0000000007b1') f;
insert into got select 'a/c',    f.* from public.together_stats('00000000-0000-4000-a000-0000000007c1') f;
insert into got select 'a/d',    f.* from public.together_stats('00000000-0000-4000-a000-0000000007d1') f;
insert into got select 'a/e',    f.* from public.together_stats('00000000-0000-4000-a000-0000000007e1') f;
insert into got select 'a/f',    f.* from public.together_stats('00000000-0000-4000-a000-0000000007f1') f;
insert into got select 'a/a',    f.* from public.together_stats('00000000-0000-4000-a000-0000000007a1') f;
insert into got select 'a/none', f.* from public.together_stats('00000000-0000-4000-a000-0000000007ff') f;
insert into got select 'a/null', f.* from public.together_stats(null) f;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000007b1","role":"authenticated"}';
insert into got select 'b/a',    f.* from public.together_stats('00000000-0000-4000-a000-0000000007a1') f;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-a000-0000000007f1","role":"authenticated"}';
insert into got select 'f/a',    f.* from public.together_stats('00000000-0000-4000-a000-0000000007a1') f;
set local request.jwt.claims = '{"role":"authenticated"}';
insert into got select 'nobody', f.* from public.together_stats('00000000-0000-4000-a000-0000000007b1') f;
reset role;
set local request.jwt.claims = '';

-- anon is refused outright. Run in a block so the error is caught, not fatal.
create temp table anon_check (refused boolean) on commit drop;
do $$
declare
  v_me text := current_user;
  v_ok boolean := false;
begin
  begin
    perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
    set local role anon;
    perform * from public.together_stats('00000000-0000-4000-a000-0000000007b1') f;
  exception when insufficient_privilege then
    v_ok := true;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  insert into anon_check values (v_ok);
end $$;


-- 0. Shape, settings and grants ------------------------------------------------------
select ok((select p.prosecdef from pg_proc p where p.oid = 'public.together_stats(uuid)'::regprocedure),
          '0: together_stats is SECURITY DEFINER');
select ok(exists (select 1 from pg_proc p, unnest(p.proconfig) c(s)
                  where p.oid = 'public.together_stats(uuid)'::regprocedure
                    and c.s in ('search_path=""', 'search_path=')),
          '0: together_stats has search_path = ''''');
select ok(has_function_privilege('authenticated', 'public.together_stats(uuid)', 'EXECUTE'),
          '0: authenticated can execute together_stats');
select ok(not has_function_privilege('anon', 'public.together_stats(uuid)', 'EXECUTE'),
          '0: anon cannot execute together_stats');
select ok((select refused from anon_check), '0: an anon call is refused with permission denied');
select is((select count(*)::int from got where call = 'a/b'), 1, '0: always exactly one row');

-- 1. A public friend the caller follows ------------------------------------------------
select is((select nights_together from got where call = 'a/b'), 5,
          '1: a/b nights: a night and its Rank it too copies count once; own private night counts; b''s private night does not');
select is((select matched_spots from got where call = 'a/b'), 4,
          '1: a/b matched spots: name folded for case, accents and spaces, coordinates to 4 dp; no private-night or coordinate-less spots');
select is((select same_band_spots from got where call = 'a/b'), 3,
          '1: a/b same band uses each person''s latest band');
select is((select loved_together from got where call = 'a/b'), array['Cafe Rose', 'Trick Dog'],
          '1: a/b loved together, in the caller''s spelling');

-- 2. A public account the caller doesn't follow: only nights tagging the caller are readable
select is((select nights_together from got where call = 'a/c'), 1, '2: a/c one night (c tagged a)');
select is((select matched_spots from got where call = 'a/c'), 1, '2: a/c spots only from c''s nights a can read');
select is((select same_band_spots from got where call = 'a/c'), 1, '2: a/c same band');
select is((select loved_together from got where call = 'a/c'), array['Trick Dog'], '2: a/c loved together');

-- 3. A private account the caller follows ----------------------------------------------
select is((select nights_together from got where call = 'a/d'), 1, '3: a/d one night');
select is((select matched_spots from got where call = 'a/d'), 1, '3: a/d one matched spot');
select is((select same_band_spots from got where call = 'a/d'), 0, '3: a/d different bands');
select is((select cardinality(loved_together) from got where call = 'a/d'), 0, '3: a/d nothing loved together');

-- 4. A private account the caller doesn't follow: side (a) only ---------------------------
select is((select nights_together from got where call = 'a/e'), 1,
          '4: a/e only the caller''s own night tagging e (not e''s night, not a''s copy of it)');
select is((select matched_spots from got where call = 'a/e'), 0, '4: a/e no spots');
select is((select same_band_spots from got where call = 'a/e'), 0, '4: a/e no bands');
select is((select cardinality(loved_together) from got where call = 'a/e'), 0, '4: a/e no place names');

-- 5. Blocks, self, unknown, signed out ------------------------------------------------
select ok((select nights_together = 0 and matched_spots = 0 and same_band_spots = 0
                  and cardinality(loved_together) = 0 from got where call = 'a/f'),
          '5: a blocked f: zeros');
select ok((select nights_together = 0 and matched_spots = 0 from got where call = 'f/a'),
          '5: f, blocked by a, gets zeros too');
select ok((select nights_together = 0 and matched_spots = 0 from got where call = 'a/a'), '5: yourself: zeros');
select ok((select nights_together = 0 and matched_spots = 0 from got where call = 'a/none'), '5: unknown account: zeros');
select ok((select nights_together = 0 and matched_spots = 0 from got where call = 'a/null'), '5: null: zeros');
select ok((select nights_together = 0 and matched_spots = 0 and cardinality(loved_together) = 0
           from got where call = 'nobody'), '5: no signed-in user: zeros');

-- 6. The other direction: b doesn't follow a, so only a's nights tagging b are readable
select is((select nights_together from got where call = 'b/a'), 3,
          '6: b/a three nights (b''s own private 7 counts for b); a''s untagged and private nights stay hidden from b');
select is((select matched_spots from got where call = 'b/a'), 5,
          '6: b/a spots come only from a''s night 1 (the one tagging b); b''s own private night counts for b');
select is((select same_band_spots from got where call = 'b/a'), 3,
          '6: b/a a''s band for Zuni is meh from night 1; a''s later, unreadable fine does not leak');

select * from finish();

rollback;
