-- =============================================================================================
--  LORE PERF SEED  --  LOCAL / BRANCH DATABASE ONLY.  NEVER RUN THIS AGAINST PRODUCTION.
-- =============================================================================================
--
--  Creates fake test data for a performance pass: 5 test users who all follow each other,
--  261 nights (perf_seed_maya alone has 162), 930 stops (2-6 per night, Dinner/Drinks/Club/
--  Activity/Coffee/Other) with real NYC venue names, neighborhoods and approximate coordinates,
--  times that run past midnight, dates over the last ~2 years, loved/fine/meh buckets with
--  rank_index / score / category_rank consistent per user, night tags between the test users
--  (including linked tagged_from_night_id nights for compare-with-friends), likes, comments
--  and want-to-try rows.
--
--  * NOT a migration. Not applied anywhere. Nothing in the app, CI or an agent runs it.
--  * Target: a local Supabase stack (`supabase start`) or a Supabase branch. See README.md here.
--  * It writes auth.users rows. Test accounts use fixed, obviously fake UUIDs
--    (f0000000-5eed-4000-8000-00000000000N) and emails perf-seed-N@example.invalid. Their
--    password is a bcrypt hash of a random UUID that is thrown away, so nobody can sign in as
--    them until you set a password yourself on your local/branch database (README.md).
--  * Safety guard: the script refuses to run if auth.users holds ANY account other than the
--    seed accounts (production has real users; a fresh local stack or branch has none). To
--    seed a local/branch database that already has your own test accounts, run
--    `set perf_seed.force = 'on';` in the same session first.
--  * Idempotent: everything runs in one transaction. It first deletes only rows owned by the
--    five fixed seed UUIDs (their nights cascade to stops, tags, likes, comments, photos), then
--    inserts again. auth.users / public.users / invites rows are kept and reused
--    (ON CONFLICT DO NOTHING / NOT EXISTS). Deterministic: the same ids and values every run,
--    except dates, which are relative to current_date so recency looks realistic.
--  * Triggers: users_require_invite needs an invites row before each public.users insert, so
--    the script writes one. The push webhook triggers (push_nights, push_night_tags), if they
--    exist, are disabled for the length of this transaction so seeding never sends pushes; they
--    are switched back on before COMMIT. Badge triggers (PR #105), if present, simply run; the
--    script doesn't depend on them.
--  * Remove everything it made:
--      delete from auth.users where id::text like 'f0000000-5eed-4000-8000-%';
--    (cascades to public.users, nights, stops, follows, tags, likes, comments, want_to_do,
--    invites, badges).
--
--  Run:  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/seed/perf_seed.sql
-- =============================================================================================

begin;

-- pgcrypto (crypt, gen_salt) lives in the extensions schema on Supabase.
set local search_path = public, extensions;

-- ---------------------------------------------------------------------------------------------
-- 0. Helpers (temporary: gone at the end of the session)
-- ---------------------------------------------------------------------------------------------

-- Deterministic non-negative "random" integer from a text key.
create or replace function pg_temp.h(k text) returns int
language sql immutable as $$ select ('x' || substr(md5(k), 1, 7))::bit(28)::int $$;

-- Deterministic uuid from a text key.
create or replace function pg_temp.u(k text) returns uuid
language sql immutable as $$ select md5('lore-perf-seed:' || k)::uuid $$;

create temp table seed_users (
  n            int primary key,
  id           uuid not null unique,
  username     text not null,
  display_name text not null,
  first_name   text not null,
  night_count  int  not null,
  bio          text,
  taste_tags   text[]
) on commit drop;

insert into seed_users values
  (1, 'f0000000-5eed-4000-8000-000000000001', 'perf_seed_maya',   'Maya (perf seed)',   'Maya',   160,
      'Perf seed account. Out most weekends.', array['Speakeasies','Natural wine','Live music']),
  (2, 'f0000000-5eed-4000-8000-000000000002', 'perf_seed_jordan', 'Jordan (perf seed)', 'Jordan',  24,
      'Perf seed account.', array['Dive bars','Comedy']),
  (3, 'f0000000-5eed-4000-8000-000000000003', 'perf_seed_sam',    'Sam (perf seed)',    'Sam',     16,
      'Perf seed account.', array['Omakase','Rooftops']),
  (4, 'f0000000-5eed-4000-8000-000000000004', 'perf_seed_priya',  'Priya (perf seed)',  'Priya',   10,
      'Perf seed account.', array['Dancing','Street food']),
  (5, 'f0000000-5eed-4000-8000-000000000005', 'perf_seed_leo',    'Leo (perf seed)',    'Leo',      6,
      null, null);

-- ---------------------------------------------------------------------------------------------
-- 1. Safety guard
-- ---------------------------------------------------------------------------------------------
do $$
declare
  v_other int;
begin
  select count(*) into v_other
  from auth.users a
  where a.id not in (select id from seed_users);

  if v_other > 0 and coalesce(current_setting('perf_seed.force', true), '') <> 'on' then
    raise exception
      'perf_seed: auth.users has % account(s) that are not seed accounts. This script is for a '
      'LOCAL or BRANCH database only. If this really is one, run  set perf_seed.force = ''on'';  '
      'first in the same session. Nothing was changed.', v_other;
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------
-- 2. Cleanup: only rows owned by the fixed seed UUIDs
-- ---------------------------------------------------------------------------------------------
delete from public.night_likes    where user_id in (select id from seed_users);
delete from public.night_comments where user_id in (select id from seed_users);
delete from public.night_tags     where tagged_by in (select id from seed_users)
                                     or tagged_user_id in (select id from seed_users);
-- Linked copies first (their tagged_from_night_id points at another seed night), then the rest.
delete from public.nights where user_id in (select id from seed_users) and tagged_from_night_id is not null;
delete from public.nights where user_id in (select id from seed_users);
delete from public.follows where follower_id in (select id from seed_users)
                              or following_id in (select id from seed_users);
delete from public.want_to_do where user_id in (select id from seed_users);
do $$
begin
  -- Server badges (PR #105) are not on main; clear the seed users' rows if the table exists so
  -- the badge triggers can recompute them.
  if to_regclass('public.user_badges') is not null then
    execute 'delete from public.user_badges where user_id in (select id from seed_users)';
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------
-- 3. Accounts: auth.users (+ auth.identities if present), invites, public.users
-- ---------------------------------------------------------------------------------------------
insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  confirmation_token, recovery_token, email_change_token_new, email_change,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
)
select '00000000-0000-0000-0000-000000000000', s.id, 'authenticated', 'authenticated',
       'perf-seed-' || s.n || '@example.invalid',
       -- bcrypt of a random string nobody keeps: no usable password.
       crypt(gen_random_uuid()::text, gen_salt('bf')),
       now(), '', '', '', '',
       '{"provider":"email","providers":["email"]}'::jsonb,
       jsonb_build_object('perf_seed', true),
       now() - interval '760 days', now()
from seed_users s
on conflict (id) do nothing;

do $$
begin
  -- Hosted/local Supabase has auth.identities; email sign-in wants one row per user.
  if to_regclass('auth.identities') is not null then
    execute $q$
      insert into auth.identities (id, provider_id, user_id, identity_data, provider,
                                   last_sign_in_at, created_at, updated_at)
      select pg_temp.u('identity:' || s.n), s.id::text, s.id,
             jsonb_build_object('sub', s.id::text,
                                'email', 'perf-seed-' || s.n || '@example.invalid',
                                'email_verified', true),
             'email', null, now(), now()
      from seed_users s
      where not exists (select 1 from auth.identities i
                        where i.user_id = s.id and i.provider = 'email')
    $q$;
  end if;
end $$;

-- users_require_invite() refuses a public.users row without an invites row for it.
-- Maya is invited by nobody; everyone else by Maya (so she must exist first).
insert into public.invites (id, inviter_id, invitee_id, code_used, created_at)
select pg_temp.u('invite:1'), null, s.id, 'PERF-SEED', now() - interval '760 days'
from seed_users s
where s.n = 1
  and not exists (select 1 from public.invites i where i.invitee_id = s.id);

insert into public.users (id, username, display_name, bio, taste_tags, created_at)
select s.id, s.username, s.display_name, s.bio, s.taste_tags, now() - interval '760 days'
from seed_users s where s.n = 1
on conflict (id) do nothing;

insert into public.invites (id, inviter_id, invitee_id, code_used, created_at)
select pg_temp.u('invite:' || s.n), (select id from seed_users where n = 1), s.id, 'PERF-SEED',
       now() - interval '750 days'
from seed_users s
where s.n > 1
  and not exists (select 1 from public.invites i where i.invitee_id = s.id);

insert into public.users (id, username, display_name, bio, taste_tags, created_at)
select s.id, s.username, s.display_name, s.bio, s.taste_tags, now() - interval '750 days'
from seed_users s where s.n > 1
on conflict (id) do nothing;

-- Everyone follows everyone (20 rows).
insert into public.follows (follower_id, following_id, created_at)
select a.id, b.id, now() - interval '740 days' + (a.n * 7 + b.n) * interval '1 day'
from seed_users a cross join seed_users b
where a.n <> b.n
on conflict do nothing;

-- ---------------------------------------------------------------------------------------------
-- 4. Catalogs: NYC venues and night shapes
-- ---------------------------------------------------------------------------------------------
create temp table seed_venues (
  category text, idx int, name text, subtype text, area text, lat double precision, lng double precision
) on commit drop;

insert into seed_venues (category, idx, name, subtype, area, lat, lng)
select v.category, (row_number() over (partition by v.category order by v.ord) - 1)::int,
       v.name, v.subtype, v.area, v.lat, v.lng
from (values
  -- Dinner
  (1,  'Dinner', 'Lucali',                 'Pizza',          'Carroll Gardens, Brooklyn',    40.6818, -73.9998),
  (2,  'Dinner', 'Via Carota',             'Italian',        'West Village, Manhattan',      40.7334, -74.0036),
  (3,  'Dinner', 'Carbone',                'Italian',        'Greenwich Village, Manhattan', 40.7280, -74.0003),
  (4,  'Dinner', 'Lilia',                  'Italian',        'Williamsburg, Brooklyn',       40.7176, -73.9524),
  (5,  'Dinner', 'Raoul''s',               'French',         'SoHo, Manhattan',              40.7265, -74.0027),
  (6,  'Dinner', 'Katz''s Delicatessen',   'Deli',           'Lower East Side, Manhattan',   40.7223, -73.9874),
  (7,  'Dinner', 'Thai Diner',             'Thai',           'Nolita, Manhattan',            40.7224, -73.9963),
  (8,  'Dinner', 'Cote',                   'Korean BBQ',     'Flatiron, Manhattan',          40.7417, -73.9920),
  (9,  'Dinner', 'Los Tacos No. 1',        'Tacos',          'Chelsea, Manhattan',           40.7424, -74.0061),
  (10, 'Dinner', 'Superiority Burger',     'Burgers',        'East Village, Manhattan',      40.7266, -73.9831),
  (11, 'Dinner', 'Dhamaka',                'Indian',         'Lower East Side, Manhattan',   40.7186, -73.9883),
  (12, 'Dinner', 'Llama Inn',              'Peruvian',       'Williamsburg, Brooklyn',       40.7136, -73.9500),
  (13, 'Dinner', 'Roberta''s',             'Pizza',          'Bushwick, Brooklyn',           40.7051, -73.9336),
  (14, 'Dinner', 'Balthazar',              'French',         'SoHo, Manhattan',              40.7226, -73.9981),
  (15, 'Dinner', 'Cervo''s',               'Seafood',        'Lower East Side, Manhattan',   40.7141, -73.9895),
  (16, 'Dinner', 'Win Son',                'Taiwanese',      'East Williamsburg, Brooklyn',  40.7077, -73.9433),
  (17, 'Dinner', 'Joe''s Shanghai',        'Dumplings',      'Chinatown, Manhattan',         40.7155, -73.9973),
  -- Drinks
  (1,  'Drinks', 'Death & Co',             'Cocktail bar',   'East Village, Manhattan',      40.7259, -73.9843),
  (2,  'Drinks', 'Attaboy',                'Cocktail bar',   'Lower East Side, Manhattan',   40.7193, -73.9907),
  (3,  'Drinks', 'Please Don''t Tell',     'Speakeasy',      'East Village, Manhattan',      40.7270, -73.9838),
  (4,  'Drinks', 'Employees Only',         'Cocktail bar',   'West Village, Manhattan',      40.7337, -74.0063),
  (5,  'Drinks', 'Dante',                  'Cocktail bar',   'Greenwich Village, Manhattan', 40.7302, -74.0022),
  (6,  'Drinks', 'The Up & Up',            'Cocktail bar',   'Greenwich Village, Manhattan', 40.7302, -74.0008),
  (7,  'Drinks', 'Bar Goto',               'Cocktail bar',   'Lower East Side, Manhattan',   40.7225, -73.9896),
  (8,  'Drinks', 'Westlight',              'Rooftop bar',    'Williamsburg, Brooklyn',       40.7219, -73.9580),
  (9,  'Drinks', 'Sunny''s Bar',           'Dive bar',       'Red Hook, Brooklyn',           40.6789, -74.0155),
  (10, 'Drinks', 'Double Chicken Please',  'Cocktail bar',   'Lower East Side, Manhattan',   40.7193, -73.9920),
  (11, 'Drinks', 'The Long Island Bar',    'Cocktail bar',   'Cobble Hill, Brooklyn',        40.6907, -73.9958),
  (12, 'Drinks', 'Bemelmans Bar',          'Hotel bar',      'Upper East Side, Manhattan',   40.7744, -73.9632),
  (13, 'Drinks', 'Jimmy''s Corner',        'Dive bar',       'Midtown, Manhattan',           40.7569, -73.9852),
  (14, 'Drinks', 'Bar Pisellino',          'Wine bar',       'West Village, Manhattan',      40.7330, -74.0034),
  (15, 'Drinks', 'Ten Bells',              'Wine bar',       'Lower East Side, Manhattan',   40.7182, -73.9910),
  (16, 'Drinks', 'Mood Ring',              'Bar',            'Bushwick, Brooklyn',           40.7006, -73.9254),
  -- Club
  (1,  'Club',   'Elsewhere',              'Club',           'Bushwick, Brooklyn',           40.7092, -73.9230),
  (2,  'Club',   'Good Room',              'Club',           'Greenpoint, Brooklyn',         40.7268, -73.9528),
  (3,  'Club',   'Nowadays',               'Club',           'Ridgewood, Queens',            40.7053, -73.9123),
  (4,  'Club',   'Public Records',         'Club',           'Gowanus, Brooklyn',            40.6806, -73.9873),
  (5,  'Club',   'Le Bain',                'Rooftop club',   'Meatpacking District, Manhattan', 40.7408, -74.0079),
  (6,  'Club',   'Paragon',                'Club',           'Bushwick, Brooklyn',           40.6977, -73.9277),
  (7,  'Club',   'House of Yes',           'Club',           'Bushwick, Brooklyn',           40.7068, -73.9233),
  (8,  'Club',   'Silo',                   'Club',           'Ridgewood, Queens',            40.7091, -73.9204),
  -- Activity (subtypes from ACTIVITY_TYPES in LoreApp/FeedData.swift)
  (1,  'Activity', 'Comedy Cellar',        'Comedy',         'Greenwich Village, Manhattan', 40.7301, -74.0006),
  (2,  'Activity', 'Village Vanguard',     'Concert',        'West Village, Manhattan',      40.7360, -74.0017),
  (3,  'Activity', 'Smalls Jazz Club',     'Concert',        'West Village, Manhattan',      40.7345, -74.0027),
  (4,  'Activity', 'Metrograph',           'Movie',          'Lower East Side, Manhattan',   40.7149, -73.9902),
  (5,  'Activity', 'Angelika Film Center', 'Movie',          'Greenwich Village, Manhattan', 40.7256, -73.9975),
  (6,  'Activity', 'MoMA',                 'Museum',         'Midtown, Manhattan',           40.7614, -73.9776),
  (7,  'Activity', 'Brooklyn Museum',      'Museum',         'Prospect Heights, Brooklyn',   40.6712, -73.9636),
  (8,  'Activity', 'The High Line',        'Outdoors',       'Chelsea, Manhattan',           40.7480, -74.0048),
  (9,  'Activity', 'Domino Park',          'Outdoors',       'Williamsburg, Brooklyn',       40.7146, -73.9681),
  (10, 'Activity', 'Barcade',              'Arcade',         'Williamsburg, Brooklyn',       40.7125, -73.9506),
  (11, 'Activity', 'Madison Square Garden','Sporting event', 'Midtown, Manhattan',           40.7505, -73.9934),
  (12, 'Activity', 'Barclays Center',      'Sporting event', 'Prospect Heights, Brooklyn',   40.6826, -73.9754),
  (13, 'Activity', 'The Public Theater',   'Theater',        'NoHo, Manhattan',              40.7290, -73.9917),
  (14, 'Activity', 'Brooklyn Bowl',        'Concert',        'Williamsburg, Brooklyn',       40.7219, -73.9573),
  -- Coffee
  (1,  'Coffee', 'Abraço',                 'Cafe',           'East Village, Manhattan',      40.7265, -73.9866),
  (2,  'Coffee', 'Devoción',               'Cafe',           'Williamsburg, Brooklyn',       40.7162, -73.9644),
  (3,  'Coffee', 'La Cabra',               'Cafe',           'East Village, Manhattan',      40.7290, -73.9874),
  (4,  'Coffee', 'Sey Coffee',             'Cafe',           'Bushwick, Brooklyn',           40.7063, -73.9300),
  (5,  'Coffee', 'Felix Roasting Co.',     'Cafe',           'NoMad, Manhattan',             40.7457, -73.9832),
  (6,  'Coffee', 'Partners Coffee',        'Cafe',           'Williamsburg, Brooklyn',       40.7173, -73.9599),
  (7,  'Coffee', 'Café Integral',          'Cafe',           'Nolita, Manhattan',            40.7213, -73.9966),
  -- Other (late-night food, bakeries, parks)
  (1,  'Other',  'Joe''s Pizza',           'Late-night slice', 'Greenwich Village, Manhattan', 40.7306, -74.0021),
  (2,  'Other',  'Mamoun''s Falafel',      'Late-night food',  'Greenwich Village, Manhattan', 40.7302, -74.0003),
  (3,  'Other',  'Veselka',                'Diner',            'East Village, Manhattan',      40.7290, -73.9870),
  (4,  'Other',  'Russ & Daughters',       'Appetizing',       'Lower East Side, Manhattan',   40.7225, -73.9883),
  (5,  'Other',  'Levain Bakery',          'Bakery',           'Upper West Side, Manhattan',   40.7799, -73.9805),
  (6,  'Other',  'Washington Square Park', 'Park',             'Greenwich Village, Manhattan', 40.7308, -73.9973),
  (7,  'Other',  'Corner Bistro',          'Late-night food',  'West Village, Manhattan',      40.7380, -74.0034),
  (8,  'Other',  'Kellogg''s Diner',       'Diner',            'Williamsburg, Brooklyn',       40.7140, -73.9517)
) as v(ord, category, name, subtype, area, lat, lng);

-- Night shapes: stop categories in timeline order, and the first stop's time (minutes after
-- midnight). Lengths 2-6. Late shapes run past midnight (stored as 0-299, like the app does).
create temp table seed_shapes (shape int, cats text[], start_min int) on commit drop;
insert into seed_shapes values
  (0,  array['Dinner','Drinks'],                                       1170),
  (1,  array['Drinks','Dinner'],                                       1110),
  (2,  array['Coffee','Activity'],                                      840),
  (3,  array['Dinner','Drinks','Club'],                                1200),
  (4,  array['Activity','Dinner','Drinks'],                            1050),
  (5,  array['Dinner','Activity','Drinks'],                            1140),
  (6,  array['Drinks','Drinks','Club','Other'],                        1260),
  (7,  array['Coffee','Activity','Dinner','Drinks'],                    900),
  (8,  array['Drinks','Dinner','Drinks','Club'],                       1110),
  (9,  array['Activity','Dinner','Drinks','Drinks','Club'],            1020),
  (10, array['Dinner','Drinks','Drinks','Club','Other'],               1170),
  (11, array['Coffee','Activity','Other','Dinner','Drinks','Club'],     900),
  (12, array['Activity','Drinks','Dinner','Drinks','Club','Other'],    1000),
  (13, array['Dinner','Other'],                                        1230);

create temp table seed_titles (i int, title text) on commit drop;
insert into seed_titles
select ord - 1, t from unnest(array[
  'Friday crawl', 'Birthday dinner', 'Date night', 'Catch-up drinks', 'Late one in Bushwick',
  'Sunday wander', 'Work drinks', 'Rooftop season', 'First warm night', 'Jazz & martinis',
  'Comedy, then cocktails', 'Dumplings and dancing', 'Big night out', 'Quiet dinner',
  'Gallery hop', 'Roommate reunion', 'Housewarming after-party', 'Pre-game and club',
  'Visiting friends tour', 'Anniversary', 'Snow day bar hop', 'Post-work wind down',
  'Dinner party overflow', 'Saturday stroll', 'Promotion celebration', 'Farewell drinks',
  'Game night out', 'Last-minute plans', 'Ramen & rooftops', 'Long Saturday'
]) with ordinality as x(t, ord);

-- ---------------------------------------------------------------------------------------------
-- 5. Nights. Disable push webhook triggers (if present) for this transaction only.
-- ---------------------------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_trigger where tgname = 'push_nights' and tgrelid = 'public.nights'::regclass) then
    alter table public.nights disable trigger push_nights;
  end if;
  if exists (select 1 from pg_trigger where tgname = 'push_night_tags' and tgrelid = 'public.night_tags'::regclass) then
    alter table public.night_tags disable trigger push_night_tags;
  end if;
end $$;

create temp table seed_nights on commit drop as
with base as (
  select s.n, s.id as user_id, s.first_name, g.i, s.night_count,
         pg_temp.h('night:' || s.n || ':' || g.i) as hh
  from seed_users s
  cross join lateral generate_series(1, s.night_count) as g(i)
), dated as (
  select b.*,
         -- i = 1 is the newest. Spread evenly over ~2 years with a little jitter.
         current_date - (((b.i - 1) * 728) / b.night_count + (b.hh % 3))::int as d0
  from base b
)
select pg_temp.u('night:' || d.n || ':' || d.i) as id,
       d.n, d.user_id, d.i, d.hh,
       -- 60% of nights snap back to the Friday or Saturday before.
       case when d.hh % 10 < 6
            then d.d0 - ((extract(dow from d.d0)::int + 7 - (5 + (d.hh / 10) % 2)) % 7)
            else d.d0 end as night_date,
       (d.hh / 100) % 14 as shape,
       case when d.hh % 100 < 45 then 'loved' when d.hh % 100 < 80 then 'fine' else 'meh' end as bucket,
       (select title from seed_titles where i = (d.hh / 7) % 30) as title,
       -- "Who with?" is optional in the app: some nights leave it empty.
       case (d.hh / 13) % 10
         when 0 then '' when 1 then 'Solo' when 2 then 'Work crew' when 3 then 'College friends'
         else (select o.first_name from seed_users o
               where o.n <> d.n
               order by pg_temp.h(o.n || ':' || d.n || ':' || d.i) limit 1)
       end as person
from dated d;

insert into public.nights (id, user_id, title, person, date, bucket, created_at)
select sn.id, sn.user_id, sn.title, sn.person, to_char(sn.night_date, 'YYYY-MM-DD'), sn.bucket,
       least(now(), sn.night_date + interval '1 day 11 hours' + (sn.hh % 600) * interval '1 minute')
from seed_nights sn;

-- ---------------------------------------------------------------------------------------------
-- 6. Stops
-- ---------------------------------------------------------------------------------------------
create temp table seed_stops on commit drop as
with expanded as (
  select sn.id as night_id, sn.user_id, sn.bucket as night_bucket, sn.hh, sh.start_min,
         array_length(sh.cats, 1) as k, c.cat, c.pos::int as pos
  from seed_nights sn
  join seed_shapes sh on sh.shape = sn.shape
  cross join lateral unnest(sh.cats) with ordinality as c(cat, pos)
), timed as (
  select e.*,
         pg_temp.h('stop:' || e.night_id || ':' || e.pos) as sh,
         -- ~100 minutes apart with +-10 minutes of jitter; capped before 5 AM.
         least(e.start_min + (e.hh % 7) * 10 - 30 + (e.pos - 1) * 100
               + (pg_temp.h('t:' || e.night_id || ':' || e.pos) % 21) - 10,
               24 * 60 + 290 - (e.k - e.pos) * 5) as t_abs
  from expanded e
)
select pg_temp.u('stop:' || t.night_id || ':' || t.pos) as id,
       t.night_id, t.user_id, t.cat as category, t.pos - 1 as sort_order,
       (t.t_abs % 1440) as time_minutes,
       v.name, v.subtype, v.area, v.lat, v.lng,
       -- The stop's bucket mostly follows the night's.
       case
         when t.sh % 10 < 7 then t.night_bucket
         when t.sh % 10 < 9 then case t.night_bucket when 'meh' then 'fine' else 'loved' end
         else case t.night_bucket when 'loved' then 'fine' else 'meh' end
       end as bucket,
       (t.pos - 1) = (t.hh % t.k) as highlight
from timed t
join lateral (
  select sv.* from seed_venues sv
  where sv.category = t.cat
    and sv.idx = ((t.hh / 3) + t.pos * 7) % (select count(*) from seed_venues x where x.category = t.cat)
) v on true;

insert into public.stops (id, night_id, name, category, subtype, area, highlight, sort_order,
                          time_minutes, bucket, latitude, longitude)
select id, night_id, name, category, subtype, area, highlight, sort_order,
       time_minutes, bucket, lat, lng
from seed_stops;

-- ---------------------------------------------------------------------------------------------
-- 7. Night tags between seed users, plus linked "tagged_from" nights for compare-with-friends
-- ---------------------------------------------------------------------------------------------
-- Whole-night tag for the friend named in "Who with?".
insert into public.night_tags (id, night_id, tagged_user_id, tagged_by, stop_id, created_at)
select pg_temp.u('tag:' || sn.id), sn.id, o.id, sn.user_id, null,
       least(now(), sn.night_date + interval '1 day 12 hours')
from seed_nights sn
join seed_users o on o.first_name = sn.person and o.id <> sn.user_id;

-- On a quarter of those, the friend is also tagged on the night's first stop.
insert into public.night_tags (id, night_id, tagged_user_id, tagged_by, stop_id, created_at)
select pg_temp.u('stoptag:' || sn.id), sn.id, o.id, sn.user_id, st.id,
       least(now(), sn.night_date + interval '1 day 12 hours')
from seed_nights sn
join seed_users o on o.first_name = sn.person and o.id <> sn.user_id
join seed_stops st on st.night_id = sn.id and st.sort_order = 0
where sn.hh % 4 = 0;

-- On a third of the whole-night tags, the tagged friend logged the same night themselves
-- (nights.tagged_from_night_id), with the same stops ranked their own way.
create temp table seed_linked on commit drop as
select pg_temp.u('linked:' || sn.id) as id, o.id as user_id, o.n, sn.id as from_night_id,
       sn.title, owner.first_name as person, sn.night_date,
       pg_temp.h('linked:' || sn.id) as hh
from seed_nights sn
join seed_users o on o.first_name = sn.person and o.id <> sn.user_id
join seed_users owner on owner.id = sn.user_id
where sn.hh % 3 = 0;

insert into public.nights (id, user_id, title, person, date, bucket, created_at, tagged_from_night_id)
select l.id, l.user_id, l.title, l.person, to_char(l.night_date, 'YYYY-MM-DD'),
       case when l.hh % 100 < 45 then 'loved' when l.hh % 100 < 80 then 'fine' else 'meh' end,
       least(now(), l.night_date + interval '1 day 15 hours'),
       l.from_night_id
from seed_linked l;

insert into public.stops (id, night_id, name, category, subtype, area, highlight, sort_order,
                          time_minutes, bucket, latitude, longitude)
select pg_temp.u('linked-stop:' || st.id), l.id, st.name, st.category, st.subtype, st.area,
       st.highlight, st.sort_order, st.time_minutes,
       (array['loved','fine','meh'])[1 + pg_temp.h('lb:' || st.id) % 3],
       st.lat, st.lng
from seed_linked l
join seed_stops st on st.night_id = l.from_night_id;

-- ---------------------------------------------------------------------------------------------
-- 8. Ranks: rank_index per user (0 = best, loved then fine then meh), score from the
--    RankingConfig.standard bands (loved 6.8-10, fine 3.4-6.7, meh 0-3.3, linear in rank,
--    one decimal), category_rank per user per category (0 = best).
-- ---------------------------------------------------------------------------------------------
with ranked as (
  select n.id,
         row_number() over (partition by n.user_id
                            order by array_position(array['loved','fine','meh'], n.bucket),
                                     pg_temp.h('rank:' || n.id)) - 1 as rank_index,
         row_number() over (partition by n.user_id, n.bucket
                            order by pg_temp.h('rank:' || n.id)) - 1 as k,
         count(*) over (partition by n.user_id, n.bucket) as c,
         n.bucket
  from public.nights n
  where n.user_id in (select id from seed_users)
), scored as (
  select r.id, r.rank_index,
         case r.bucket when 'loved' then 10.0 when 'fine' then 6.7 else 3.3 end as hi,
         case r.bucket when 'loved' then 6.8  when 'fine' then 3.4 else 0.0 end as lo,
         r.k, r.c
  from ranked r
)
update public.nights n
set rank_index = s.rank_index,
    score = round((case when s.c <= 1 then s.hi
                        else s.hi - (s.hi - s.lo) * s.k::numeric / (s.c - 1) end)::numeric, 1)::float8
from scored s
where n.id = s.id;

with ranked as (
  select st.id,
         row_number() over (partition by n.user_id, st.category
                            order by array_position(array['loved','fine','meh'], st.bucket),
                                     pg_temp.h('crank:' || st.id)) - 1 as category_rank
  from public.stops st
  join public.nights n on n.id = st.night_id
  where n.user_id in (select id from seed_users)
)
update public.stops st
set category_rank = r.category_rank
from ranked r
where st.id = r.id;

-- ---------------------------------------------------------------------------------------------
-- 9. Likes and comments (seed users on each other's nights; all follow each other)
-- ---------------------------------------------------------------------------------------------
insert into public.night_likes (id, night_id, user_id, created_at)
select pg_temp.u('like:' || n.id || ':' || s.n), n.id, s.id,
       least(now(), n.created_at + (pg_temp.h('lt:' || n.id || s.n) % 2880) * interval '1 minute')
from public.nights n
join seed_users s on s.id <> n.user_id
where n.user_id in (select id from seed_users)
  and pg_temp.h('like:' || n.id || ':' || s.n) % 100 < 30;

create temp table seed_comment_bodies (i int, body text) on commit drop;
insert into seed_comment_bodies
select ord - 1, b from unnest(array[
  'Need to go here', 'The second stop was elite', 'How was the wait?', 'Still thinking about this one',
  'Why was I not invited', 'Saving this for next weekend', 'Underrated spot', 'That ranking is criminal',
  'Order the spicy one next time', 'We closed the place down', 'Best night of the summer',
  'Ok this ranking is correct', 'Bring me next time!', 'Did you get in without a reservation?',
  'The late slice is mandatory'
]) with ordinality as x(b, ord);

insert into public.night_comments (id, night_id, user_id, body, created_at)
select pg_temp.u('comment:' || n.id || ':' || s.n), n.id, s.id,
       (select body from seed_comment_bodies where i = pg_temp.h('cb:' || n.id || s.n) % 15),
       least(now(), n.created_at + (30 + pg_temp.h('ct:' || n.id || s.n) % 4320) * interval '1 minute')
from public.nights n
join seed_users s on s.id <> n.user_id
where n.user_id in (select id from seed_users)
  and pg_temp.h('comment:' || n.id || ':' || s.n) % 100 < 9;

-- ---------------------------------------------------------------------------------------------
-- 10. Want to try (a few open, a couple done)
-- ---------------------------------------------------------------------------------------------
insert into public.want_to_do (id, user_id, place_name, place_id, lat, lng, note, source_night_id,
                               created_at, done_at)
select pg_temp.u('wtd:' || w.u || ':' || w.place), s.id, w.place, null, w.lat, w.lng, w.note,
       case when w.from_user is null then null
            else (select sn.id::text from seed_nights sn where sn.n = w.from_user and sn.i = w.from_i) end,
       now() - w.age_days * interval '1 day',
       case when w.done_days is null then null else now() - w.done_days * interval '1 day' end
from (values
  (1, 'Le Bernardin',          40.7615, -73.9818, 'Lunch prix fixe',        null::int, null::int, 40, null::int),
  (1, 'Rolo''s',               40.7064, -73.9225, null,                     2, 3,     12, null),
  (1, 'Nowadays',              40.7053, -73.9123, 'Sunday daytime party',   4, 1,     60, 20),
  (2, 'Lucali',                40.6818, -73.9998, 'Get there at 4:30',      1, 2,     30, null),
  (2, 'Bemelmans Bar',         40.7744, -73.9632, null,                     1, 5,      9, null),
  (2, 'Comedy Cellar',         40.7301, -74.0006, 'Late show',              null, null, 90, 45),
  (3, 'Death & Co',            40.7259, -73.9843, null,                     1, 1,      3, null),
  (3, 'Brooklyn Bowl',         40.7219, -73.9573, 'Check the lineup',       null, null, 21, null),
  (4, 'Good Room',             40.7268, -73.9528, null,                     1, 4,     15, null),
  (4, 'Via Carota',            40.7334, -74.0036, 'Walk-in only',           3, 2,      7, null),
  (5, 'Double Chicken Please', 40.7193, -73.9920, null,                     1, 6,      2, null),
  (5, 'The High Line',         40.7480, -74.0048, 'Sunset walk',            null, null, 50, null)
) as w(u, place, lat, lng, note, from_user, from_i, age_days, done_days)
join seed_users s on s.n = w.u;

-- ---------------------------------------------------------------------------------------------
-- 11. Switch the push webhook triggers back on.
-- ---------------------------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_trigger where tgname = 'push_nights' and tgrelid = 'public.nights'::regclass) then
    alter table public.nights enable trigger push_nights;
  end if;
  if exists (select 1 from pg_trigger where tgname = 'push_night_tags' and tgrelid = 'public.night_tags'::regclass) then
    alter table public.night_tags enable trigger push_night_tags;
  end if;
end $$;

-- Summary
select 'users' as what, count(*) as n from public.users where id in (select id from seed_users)
union all select 'follows', count(*) from public.follows where follower_id in (select id from seed_users)
union all select 'nights', count(*) from public.nights where user_id in (select id from seed_users)
union all select 'stops', count(*) from public.stops st join public.nights n on n.id = st.night_id
                          where n.user_id in (select id from seed_users)
union all select 'night_tags', count(*) from public.night_tags where tagged_by in (select id from seed_users)
union all select 'night_likes', count(*) from public.night_likes where user_id in (select id from seed_users)
union all select 'night_comments', count(*) from public.night_comments where user_id in (select id from seed_users)
union all select 'want_to_do', count(*) from public.want_to_do where user_id in (select id from seed_users);

commit;
