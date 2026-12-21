-- supabase/tests/deepvision_place_cache.sql
--
-- pgTAP tests for supabase/migrations/20261220150000_deepvision_place_cache.sql: the shared
-- place cache (public.deepvision_place_cache), the two counters (public.deepvision_api_usage,
-- public.deepvision_user_daily_usage) and public.deepvision_consume_api_quota, which takes one
-- Google Places call out of the month's budget and an account's day, or says no. Section 6 is
-- Google Maps Platform's terms: the cache holds a place ID and hour windows only, no row can
-- be kept past 24 hours, and public.deepvision_purge_place_cache deletes the expired ones.
--
-- How to run: on a local stack or a branch DB, never live, as postgres, after every file in
-- supabase/migrations is applied there:
--     pg_prove -d "$DB_URL" supabase/tests/deepvision_place_cache.sql
-- One transaction ending in ROLLBACK: nothing it inserts or deletes survives. It empties the two
-- counters and the cache for itself first (inside that transaction), so it counts from zero
-- whatever was there.
--
-- Accounts (...-a000-000000000cXX), in auth.users only: the counters don't need a profile.
--   c01 Ana, c02 Mia, c03 Tom. c09 is nobody: never inserted.
-- No Google call is made anywhere here: the function only counts.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(108);

-- Accounts ---------------------------------------------------------------------------------------
create function pg_temp.u(p text) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000000' || p)::uuid $$;

insert into auth.users (id, email)
select pg_temp.u(x), 'dvpc' || x || '@test.local'
from unnest(array['c01','c02','c03']) x;

delete from public.deepvision_user_daily_usage;
delete from public.deepvision_api_usage;
delete from public.deepvision_place_cache;

-- The keys the function files a call under: Google's billing month (Pacific time), the UTC day.
create function pg_temp.month_key() returns text language sql stable as $$
  select to_char(now() at time zone 'America/Los_Angeles', 'YYYY-MM') $$;
create function pg_temp.day_key() returns text language sql stable as $$
  select to_char(now() at time zone 'UTC', 'YYYY-MM-DD') $$;

-- This month's count in a tier, and an account's count today. 0 when there is no row.
create function pg_temp.monthly(p_tier text default 'enterprise') returns integer language sql as $$
  select coalesce((select case p_tier when 'enterprise' then u.enterprise_calls else u.pro_calls end
                   from public.deepvision_api_usage u where u.month_key = pg_temp.month_key()), 0) $$;
create function pg_temp.daily(p_uid text) returns integer language sql as $$
  select coalesce((select d.call_count from public.deepvision_user_daily_usage d
                   where d.user_id = pg_temp.u(p_uid) and d.day_key = pg_temp.day_key()), 0) $$;

-- The function as the Edge Function calls it: as service_role.
create function pg_temp.consume(p_uid text, p_tier text default 'enterprise', p_max_monthly integer default 900,
                                p_max_user_daily integer default 10)
returns jsonb language plpgsql as $$
declare
  v_me  text := current_user;
  v_id  uuid := case when p_uid is null then null else pg_temp.u(p_uid) end;
  v_out jsonb;
begin
  set local role service_role;
  v_out := public.deepvision_consume_api_quota(v_id, p_tier, p_max_monthly, p_max_user_daily);
  execute format('set local role %I', v_me);
  return v_out;
end $$;

-- What an answer should be.
create function pg_temp.answer(p_allowed boolean, p_monthly integer, p_daily integer, p_reason text default null)
returns jsonb language sql immutable as $$
  select jsonb_build_object('allowed', p_allowed, 'monthly_used', p_monthly, 'user_daily_used', p_daily,
                            'reason', p_reason) $$;

-- Runs one statement as a role with nobody signed in. The error is caught here and read back as
-- postgres: pgTAP's own tables aren't writable by anon.
create function pg_temp.state_as(p_role text, p_sql text) returns text language plpgsql as $$
declare
  v_me    text := current_user;
  v_state text := 'no error';
begin
  execute format('set local role %I', p_role);
  begin
    execute p_sql;
  exception when others then
    v_state := sqlstate;
  end;
  execute format('set local role %I', v_me);
  return v_state;
end $$;


-- 1. The tables, and who can touch them ------------------------------------------------------------
select has_table('public', 'deepvision_place_cache', '1: the cache exists');
select has_table('public', 'deepvision_api_usage', '1: the month''s counter exists');
select has_table('public', 'deepvision_user_daily_usage', '1: the per-account daily counter exists');
select col_is_pk('public', 'deepvision_place_cache', array['provider', 'cache_key']::name[],
                 '1: a cached place is keyed by who was asked and the place''s key');
select col_is_pk('public', 'deepvision_api_usage', 'month_key'::name, '1: one counter row a month');
select col_is_pk('public', 'deepvision_user_daily_usage', array['user_id', 'day_key']::name[],
                 '1: one counter row an account a day');
select is((select jsonb_object_agg(a.attname, format_type(a.atttypid, a.atttypmod)
                                              || case when a.attnotnull then ' not null' else '' end)
           from pg_attribute a
           where a.attrelid = 'public.deepvision_place_cache'::regclass and a.attnum > 0 and not a.attisdropped),
          '{"provider": "text not null", "cache_key": "text not null", "place_id": "text",
            "open_hours": "jsonb",
            "fetched_at": "timestamp with time zone not null",
            "expires_at": "timestamp with time zone not null"}'::jsonb,
          '1: the cache has the place''s key and Google ID, its hours, and when it was fetched and expires: nothing else');
select is((select jsonb_object_agg(a.attname, format_type(a.atttypid, a.atttypmod)
                                              || case when a.attnotnull then ' not null' else '' end)
           from pg_attribute a
           where a.attrelid = 'public.deepvision_api_usage'::regclass and a.attnum > 0 and not a.attisdropped),
          '{"month_key": "text not null", "enterprise_calls": "integer not null", "pro_calls": "integer not null",
            "updated_at": "timestamp with time zone not null"}'::jsonb,
          '1: the month''s counter counts each price tier');
select is((select jsonb_object_agg(a.attname, format_type(a.atttypid, a.atttypmod)
                                              || case when a.attnotnull then ' not null' else '' end)
           from pg_attribute a
           where a.attrelid = 'public.deepvision_user_daily_usage'::regclass and a.attnum > 0 and not a.attisdropped),
          '{"user_id": "uuid not null", "day_key": "text not null", "call_count": "integer not null"}'::jsonb,
          '1: the daily counter is an account, a day and a count: nothing about which places');
select ok((select bool_and(c.relrowsecurity) from pg_class c
           where c.oid in ('public.deepvision_place_cache'::regclass, 'public.deepvision_api_usage'::regclass,
                           'public.deepvision_user_daily_usage'::regclass)),
          '1: row level security is on for all three');
select ok(not exists (select 1 from pg_policy p
                      where p.polrelid in ('public.deepvision_place_cache'::regclass,
                                           'public.deepvision_api_usage'::regclass,
                                           'public.deepvision_user_daily_usage'::regclass)),
          '1: ... with no policies: no client gets a row');
select ok(not exists (select 1
                      from unnest(array['anon', 'authenticated']::name[]) r(role_name),
                           unnest(array['public.deepvision_place_cache', 'public.deepvision_api_usage',
                                        'public.deepvision_user_daily_usage']::regclass[]) t(tbl),
                           unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER']) p(privilege)
                      where has_table_privilege(r.role_name, t.tbl, p.privilege)),
          '1: anon and authenticated have no privilege on any of them');
select ok(not exists (select 1
                      from unnest(array['public.deepvision_place_cache', 'public.deepvision_api_usage',
                                        'public.deepvision_user_daily_usage']::regclass[]) t(tbl),
                           unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p(privilege)
                      where not has_table_privilege('service_role', t.tbl, p.privilege)),
          '1: the service role (the Edge Function) can read and write all three');
select ok(exists (select 1 from pg_constraint k
                  where k.conrelid = 'public.deepvision_user_daily_usage'::regclass and k.contype = 'f'
                    and k.confrelid = 'auth.users'::regclass and k.confdeltype = 'c'),
          '1: deleting the account deletes its daily counts');

-- Reading.
select is(pg_temp.state_as('anon', 'select count(*) from public.deepvision_place_cache'), '42501',
          '1: anon cannot read the cache');
select is(pg_temp.state_as('authenticated', 'select count(*) from public.deepvision_place_cache'), '42501',
          '1: a signed-in person cannot read the cache');
select is(pg_temp.state_as('anon', 'select count(*) from public.deepvision_api_usage'), '42501',
          '1: anon cannot read the month''s counter');
select is(pg_temp.state_as('authenticated', 'select count(*) from public.deepvision_api_usage'), '42501',
          '1: a signed-in person cannot read the month''s counter');
select is(pg_temp.state_as('anon', 'select count(*) from public.deepvision_user_daily_usage'), '42501',
          '1: anon cannot read the daily counter');
select is(pg_temp.state_as('authenticated', 'select count(*) from public.deepvision_user_daily_usage'), '42501',
          '1: a signed-in person cannot read the daily counter, not even their own row');

-- Writing.
select is(pg_temp.state_as('anon', $q$insert into public.deepvision_place_cache (provider, cache_key, expires_at)
                                     values ('google', 'made up bar|40.733|-74.004', now() + interval '23 hours')$q$),
          '42501', '1: anon cannot write to the cache');
select is(pg_temp.state_as('authenticated', $q$insert into public.deepvision_place_cache (provider, cache_key, expires_at)
                                              values ('google', 'made up bar|40.733|-74.004', now() + interval '23 hours')$q$),
          '42501', '1: a signed-in person cannot write to the cache');
select is(pg_temp.state_as('authenticated', $q$update public.deepvision_place_cache set open_hours = null$q$), '42501',
          '1: ... or change it');
select is(pg_temp.state_as('authenticated', $q$delete from public.deepvision_place_cache$q$), '42501',
          '1: ... or empty it');
select is(pg_temp.state_as('anon', $q$insert into public.deepvision_api_usage (month_key) values ('2026-12')$q$), '42501',
          '1: anon cannot write to the month''s counter');
select is(pg_temp.state_as('authenticated', $q$insert into public.deepvision_api_usage (month_key) values ('2026-12')$q$),
          '42501', '1: a signed-in person cannot write to the month''s counter');
select is(pg_temp.state_as('authenticated', $q$update public.deepvision_api_usage set enterprise_calls = 0$q$), '42501',
          '1: ... or wind it back');
select is(pg_temp.state_as('anon', format($q$insert into public.deepvision_user_daily_usage (user_id, day_key)
                                             values (%L, '2026-12-20')$q$, pg_temp.u('c01'))),
          '42501', '1: anon cannot write to the daily counter');
select is(pg_temp.state_as('authenticated', format($q$insert into public.deepvision_user_daily_usage (user_id, day_key)
                                                      values (%L, '2026-12-20')$q$, pg_temp.u('c01'))),
          '42501', '1: a signed-in person cannot write to the daily counter');
select is(pg_temp.state_as('authenticated', $q$delete from public.deepvision_user_daily_usage$q$), '42501',
          '1: ... or clear their own count');


-- 2. The function, and who can call it -------------------------------------------------------------
select has_function('public', 'deepvision_consume_api_quota', array['uuid', 'text', 'integer', 'integer'],
                    '2: it exists');
select function_returns('public', 'deepvision_consume_api_quota', array['uuid', 'text', 'integer', 'integer'], 'jsonb',
                        '2: it answers with jsonb');
select is(pg_get_function_arguments('public.deepvision_consume_api_quota(uuid, text, integer, integer)'::regprocedure),
          'p_user_id uuid, p_tier text, p_max_monthly integer DEFAULT 900, p_max_user_daily integer DEFAULT 10',
          '2: left out, the limits are 900 a month and 10 an account a day');
select ok(has_function_privilege('service_role', 'public.deepvision_consume_api_quota(uuid, text, integer, integer)', 'EXECUTE'),
          '2: the service role can execute it');
select ok(not has_function_privilege('anon', 'public.deepvision_consume_api_quota(uuid, text, integer, integer)', 'EXECUTE')
          and not has_function_privilege('authenticated', 'public.deepvision_consume_api_quota(uuid, text, integer, integer)', 'EXECUTE'),
          '2: anon and authenticated cannot');
select ok(not exists (select 1 from pg_proc p, aclexplode(p.proacl) a
                      where p.oid = 'public.deepvision_consume_api_quota(uuid, text, integer, integer)'::regprocedure
                        and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
          '2: PUBLIC cannot execute it');
select ok((select p.prosecdef and p.provolatile = 'v'
                  and exists (select 1 from unnest(coalesce(p.proconfig, '{}'::text[])) c(setting)
                              where replace(c.setting, ' ', '') in ('search_path=public,pg_temp', 'search_path="public","pg_temp"'))
           from pg_proc p where p.oid = 'public.deepvision_consume_api_quota(uuid, text, integer, integer)'::regprocedure),
          '2: it is SECURITY DEFINER with search_path pinned to public, pg_temp');
select is(pg_temp.state_as('anon', format('select public.deepvision_consume_api_quota(%L, %L)', pg_temp.u('c01'), 'enterprise')),
          '42501', '2: a call as anon is refused');
select is(pg_temp.state_as('authenticated', format('select public.deepvision_consume_api_quota(%L, %L)', pg_temp.u('c01'), 'enterprise')),
          '42501', '2: a call as a signed-in person is refused: nobody can spend the budget from the app');
select is(pg_temp.monthly(), 0, '2: ... and neither call counted');

-- Odd input is an answer, not an error, and counts nothing.
select is(pg_temp.consume('c01', 'premium'), pg_temp.answer(false, 0, 0, 'invalid_tier'),
          '2: a tier that isn''t one is refused');
select is(pg_temp.consume('c01', null), pg_temp.answer(false, 0, 0, 'invalid_tier'), '2: ... and so is no tier');
select is(pg_temp.consume('c09'), pg_temp.answer(false, 0, 0, 'invalid_user'),
          '2: an account that doesn''t exist is refused');
select is(pg_temp.consume(null), pg_temp.answer(false, 0, 0, 'invalid_user'), '2: ... and so is no account');
select ok((select count(*) = 0 from public.deepvision_api_usage)
          and (select count(*) = 0 from public.deepvision_user_daily_usage),
          '2: none of those wrote a row');


-- 3. One account's day: 10 calls ---------------------------------------------------------------------
select is(pg_temp.consume('c01'), pg_temp.answer(true, 1, 1),
          '3: the first call is allowed, and counted once in each budget');
select is((select count(*) filter (where (x.r ->> 'allowed')::boolean)::integer
           from (select pg_temp.consume('c01') as r from generate_series(2, 9)) x), 8,
          '3: calls 2 to 9 are allowed');
select is(pg_temp.consume('c01'), pg_temp.answer(true, 10, 10), '3: the 10th call is allowed');
select is(pg_temp.consume('c01'), pg_temp.answer(false, 10, 10, 'user_daily_cap_reached'),
          '3: the 11th call is denied, and says why');
select is(pg_temp.daily('c01'), 10, '3: the account''s count stays 10');
select is(pg_temp.monthly(), 10, '3: the month''s count does not go up for a denied call');
select is(pg_temp.consume('c01'), pg_temp.answer(false, 10, 10, 'user_daily_cap_reached'),
          '3: asking again changes nothing');
select is(pg_temp.consume('c01', 'pro'), pg_temp.answer(false, 0, 10, 'user_daily_cap_reached'),
          '3: the day''s limit is across tiers: a Pro call is denied too');

-- Someone else's day is their own. Mia has a count left over from an older day.
insert into public.deepvision_user_daily_usage (user_id, day_key, call_count)
values (pg_temp.u('c02'), '2000-01-01', 7);
select is(pg_temp.consume('c02'), pg_temp.answer(true, 11, 1), '3: another account still has its own 10');
select ok(not exists (select 1 from public.deepvision_user_daily_usage d
                      where d.user_id = pg_temp.u('c02') and d.day_key = '2000-01-01'),
          '3: an account''s older days are deleted on its next call');

-- The next day Ana starts again.
update public.deepvision_user_daily_usage set day_key = '2000-01-02' where user_id = pg_temp.u('c01');
select is(pg_temp.consume('c01'), pg_temp.answer(true, 12, 1), '3: a new day starts from zero');

-- A limit of none.
select is(pg_temp.consume('c03', 'enterprise', 900, 0), pg_temp.answer(false, 12, 0, 'user_daily_cap_reached'),
          '3: a daily limit of 0 allows nothing');


-- 4. Everyone's month: 900 calls ---------------------------------------------------------------------
delete from public.deepvision_user_daily_usage;
delete from public.deepvision_api_usage;

-- 899 calls. Ana's own limit is lifted for this, so only the month's can stop her.
select is((select count(*) filter (where (x.r ->> 'allowed')::boolean)::integer
           from (select pg_temp.consume('c01', 'enterprise', 900, 100000) as r from generate_series(1, 899)) x), 899,
          '4: the first 899 calls of the month are allowed');
select is(pg_temp.monthly(), 899, '4: ... and counted');
select is(pg_temp.consume('c02'), pg_temp.answer(true, 900, 1), '4: the 900th call is allowed');
select is(pg_temp.consume('c02'), pg_temp.answer(false, 900, 1, 'monthly_cap_reached'),
          '4: the 901st call is denied, and says why');
select is(pg_temp.monthly(), 900, '4: the month''s count stays 900');
select is(pg_temp.daily('c02'), 1, '4: the account''s count does not go up for a denied call');
select is(pg_temp.consume('c03'), pg_temp.answer(false, 900, 0, 'monthly_cap_reached'),
          '4: an account that never called is denied too');
select is(pg_temp.daily('c03'), 0, '4: ... and nothing is counted against it');
select is(pg_temp.consume('c01', 'enterprise', 900, 100000), pg_temp.answer(false, 900, 899, 'monthly_cap_reached'),
          '4: lifting your own daily limit doesn''t get you past the month''s');

-- Pro has its own count.
select is(pg_temp.consume('c02', 'pro'), pg_temp.answer(true, 1, 2), '4: the Pro tier has its own count for the month');
select is(pg_temp.monthly(), 900, '4: ... which leaves Enterprise at 900');

-- A caller can't raise the limit past Google's free count.
select is(pg_temp.consume('c03', 'enterprise', 5000, 100000) ->> 'allowed', 'true',
          '4: asked for a limit of 5,000, call 901 goes through');
update public.deepvision_api_usage set enterprise_calls = 999 where month_key = pg_temp.month_key();
select is(pg_temp.consume('c03', 'enterprise', 5000, 100000), pg_temp.answer(true, 1000, 2),
          '4: ... and so does call 1,000, the last one Google gives free');
select is(pg_temp.consume('c03', 'enterprise', 5000, 100000), pg_temp.answer(false, 1000, 2, 'monthly_cap_reached'),
          '4: ... but never call 1,001, whatever limit the caller asks for');
select is(pg_temp.monthly(), 1000, '4: the month''s count stays 1,000');

-- A new month starts again.
update public.deepvision_api_usage set month_key = '2000-01' where month_key = pg_temp.month_key();
select is(pg_temp.consume('c03'), pg_temp.answer(true, 1, 3), '4: a new month starts from zero');


-- 5. The account is deleted ---------------------------------------------------------------------------
delete from auth.users where id = pg_temp.u('c03');
select ok(not exists (select 1 from public.deepvision_user_daily_usage d where d.user_id = pg_temp.u('c03')),
          '5: deleting an account deletes its daily counts');



-- 6. Google's terms: a place ID and hours, for a day at most ------------------------------------------
-- The purge as the Edge Function calls it: as service_role.
create function pg_temp.purge() returns integer language plpgsql as $$
declare
  v_me  text := current_user;
  v_out integer;
begin
  set local role service_role;
  v_out := public.deepvision_purge_place_cache();
  execute format('set local role %I', v_me);
  return v_out;
end $$;

-- Nothing of Google's but the ID and the hours has anywhere to go.
select ok(not exists (select 1 from pg_attribute a
                      where a.attrelid = 'public.deepvision_place_cache'::regclass and a.attnum > 0 and not a.attisdropped
                        and a.attname in ('name', 'display_name', 'lat', 'lng', 'latitude', 'longitude', 'primary_type',
                                          'types', 'rating', 'user_rating_count', 'address', 'formatted_address',
                                          'phone', 'website', 'photos', 'reviews', 'raw', 'payload')),
          '6: the cache has no column for a place''s name, pin, type, rating or address as Google lists them');
select ok(exists (select 1 from pg_constraint k
                  where k.conrelid = 'public.deepvision_place_cache'::regclass and k.contype = 'c'
                    and k.conname = 'deepvision_place_cache_short_lived'),
          '6: a check on the table keeps every row short-lived');
select ok(exists (select 1 from pg_constraint k
                  where k.conrelid = 'public.deepvision_place_cache'::regclass and k.contype = 'c'
                    and k.conname = 'deepvision_place_cache_hours_have_a_place'),
          '6: ... and another keeps hours with the place they belong to');
select has_index('public', 'deepvision_place_cache', 'deepvision_place_cache_expires_at_idx',
                 '6: the sweep finds expired rows by an index');

-- What the Edge Function writes: 23 hours. As the service role, the only role that can write.
select is(pg_temp.state_as('service_role', $q$
            insert into public.deepvision_place_cache (provider, cache_key, place_id, open_hours, fetched_at, expires_at)
            values ('google', 'made up bar|40.733|-74.004', 'made-up-place-id',
                    '{"spans": [{"weekday": 6, "opens": 1020, "closes": 1560}]}'::jsonb, now(), now() + interval '23 hours')$q$),
          'no error', '6: the service role can cache a place for 23 hours');
select is(pg_temp.state_as('service_role', $q$
            insert into public.deepvision_place_cache (provider, cache_key, fetched_at, expires_at)
            values ('google', 'nothing there|40.733|-74.004', now(), now() + interval '23 hours')$q$),
          'no error', '6: ... and that nothing by a name is there');
select is(pg_temp.state_as('service_role', $q$
            insert into public.deepvision_place_cache (provider, cache_key, place_id, fetched_at, expires_at)
            values ('google', 'a whole day|40.733|-74.004', 'made-up-place-id-2', now(), now() + interval '24 hours')$q$),
          'no error', '6: 24 hours on the dot is the most a row can ask for');

-- Anything longer is refused, whoever asks and however.
select is(pg_temp.state_as('service_role', $q$
            insert into public.deepvision_place_cache (provider, cache_key, place_id, fetched_at, expires_at)
            values ('google', 'too long|40.733|-74.004', 'made-up-place-id-3', now(), now() + interval '24 hours 1 second')$q$),
          '23514', '6: a second past 24 hours is refused');
select is(pg_temp.state_as('service_role', $q$
            insert into public.deepvision_place_cache (provider, cache_key, place_id, fetched_at, expires_at)
            values ('google', 'a month|40.733|-74.004', 'made-up-place-id-4', now(), now() + interval '30 days')$q$),
          '23514', '6: 30 days is refused: raw Google data is never kept for a month');
select is(pg_temp.state_as('service_role', $q$
            insert into public.deepvision_place_cache (provider, cache_key, place_id, expires_at)
            values ('google', 'a week|40.733|-74.004', 'made-up-place-id-5', now() + interval '7 days')$q$),
          '23514', '6: ... and so is a week, with fetched_at left to its default');
select is(pg_temp.state_as(current_user::text, $q$
            insert into public.deepvision_place_cache (provider, cache_key, place_id, fetched_at, expires_at)
            values ('google', 'by hand|40.733|-74.004', 'made-up-place-id-6', now(), now() + interval '2 days')$q$),
          '23514', '6: ... even by hand, as the role running these tests');
select is(pg_temp.state_as('service_role', $q$
            update public.deepvision_place_cache set expires_at = now() + interval '30 days'
            where cache_key = 'made up bar|40.733|-74.004'$q$),
          '23514', '6: a cached row''s life cannot be stretched afterwards');
select is(pg_temp.state_as('service_role', $q$
            update public.deepvision_place_cache set fetched_at = now() - interval '30 days'
            where cache_key = 'made up bar|40.733|-74.004'$q$),
          '23514', '6: ... nor by winding back when it was fetched');
select is(pg_temp.state_as('service_role', $q$
            insert into public.deepvision_place_cache (provider, cache_key, place_id, fetched_at, expires_at)
            values ('google', 'backwards|40.733|-74.004', 'made-up-place-id-7', now(), now())$q$),
          '23514', '6: a row must expire after it was fetched');
select is(pg_temp.state_as('service_role', $q$
            insert into public.deepvision_place_cache (provider, cache_key, open_hours, fetched_at, expires_at)
            values ('google', 'hours of nowhere|40.733|-74.004', '{"spans": []}'::jsonb, now(), now() + interval '23 hours')$q$),
          '23514', '6: hours with no place are refused');
select is((select count(*)::integer from public.deepvision_place_cache), 3,
          '6: only the three short-lived rows went in');

-- The Edge Function's upsert: asked again, the row starts a new 23 hours. Never two rows.
select is(pg_temp.state_as('service_role', $q$
            insert into public.deepvision_place_cache (provider, cache_key, place_id, open_hours, fetched_at, expires_at)
            values ('google', 'made up bar|40.733|-74.004', 'made-up-place-id', null, now(), now() + interval '23 hours')
            on conflict (provider, cache_key) do update
              set place_id = excluded.place_id, open_hours = excluded.open_hours,
                  fetched_at = excluded.fetched_at, expires_at = excluded.expires_at$q$),
          'no error', '6: asking about a cached place again replaces its row');
select is((select count(*)::integer from public.deepvision_place_cache
           where cache_key = 'made up bar|40.733|-74.004' and open_hours is null), 1,
          '6: ... with what was just learned');

-- The purge: who can call it.
select has_function('public', 'deepvision_purge_place_cache', array[]::name[], '6: the purge exists');
select function_returns('public', 'deepvision_purge_place_cache', array[]::name[], 'integer',
                        '6: it answers with how many rows went');
select ok(has_function_privilege('service_role', 'public.deepvision_purge_place_cache()', 'EXECUTE'),
          '6: the service role can execute it');
select ok(not has_function_privilege('anon', 'public.deepvision_purge_place_cache()', 'EXECUTE')
          and not has_function_privilege('authenticated', 'public.deepvision_purge_place_cache()', 'EXECUTE'),
          '6: anon and authenticated cannot');
select ok(not exists (select 1 from pg_proc p, aclexplode(p.proacl) a
                      where p.oid = 'public.deepvision_purge_place_cache()'::regprocedure
                        and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
          '6: PUBLIC cannot execute it');
select ok((select p.prosecdef and p.provolatile = 'v'
                  and exists (select 1 from unnest(coalesce(p.proconfig, '{}'::text[])) c(setting)
                              where replace(c.setting, ' ', '') in ('search_path=public,pg_temp', 'search_path="public","pg_temp"'))
           from pg_proc p where p.oid = 'public.deepvision_purge_place_cache()'::regprocedure),
          '6: it is SECURITY DEFINER with search_path pinned to public, pg_temp');
select is(pg_temp.state_as('anon', 'select public.deepvision_purge_place_cache()'), '42501',
          '6: a call as anon is refused');
select is(pg_temp.state_as('authenticated', 'select public.deepvision_purge_place_cache()'), '42501',
          '6: a call as a signed-in person is refused');

-- The purge: what it deletes. Nothing above has expired yet.
select is(pg_temp.purge(), 0, '6: with nothing expired, nothing is deleted');
select is((select count(*)::integer from public.deepvision_place_cache), 3, '6: ... and every row is still there');
-- Two rows whose 23 hours are up: one half an hour ago, one this instant. (fetched_at is in the
-- past here, which is how a row gets old; the check still holds for each.)
insert into public.deepvision_place_cache (provider, cache_key, place_id, open_hours, fetched_at, expires_at)
values ('google', 'old bar|40.733|-74.004', 'made-up-old-place', '{"spans": [{"weekday": null, "opens": 0, "closes": 1440}]}'::jsonb,
        now() - interval '23 hours 30 minutes', now() - interval '30 minutes'),
       ('google', 'just now|40.733|-74.004', null, null, now() - interval '23 hours', now()),
       ('google', 'an hour left|40.733|-74.004', 'made-up-fresh-place', null, now() - interval '22 hours', now() + interval '1 hour');
select is(pg_temp.purge(), 2, '6: the two expired rows are deleted');
select is((select array_agg(c.cache_key order by c.cache_key collate "C") from public.deepvision_place_cache c),
          array['a whole day|40.733|-74.004', 'an hour left|40.733|-74.004', 'made up bar|40.733|-74.004',
                'nothing there|40.733|-74.004'],
          '6: ... and only they: a row with time left stays, found or not');
select ok(not exists (select 1 from public.deepvision_place_cache c
                      where c.expires_at <= now() or c.fetched_at <= now() - interval '24 hours'),
          '6: nothing older than a day is left in the cache');
select is(pg_temp.purge(), 0, '6: purging again deletes nothing more');
select is(pg_temp.monthly(), 1, '6: the purge never touches the month''s count');

-- The hourly sweep, where the server has pg_cron (the migration schedules it only there).
create function pg_temp.sweep_scheduled() returns boolean language plpgsql as $$
declare
  v_found boolean;
begin
  if to_regclass('cron.job') is null then
    return true;
  end if;
  execute $q$select exists (select 1 from cron.job j
                            where j.jobname = 'deepvision-place-cache-purge' and j.schedule = '17 * * * *'
                              and j.command = 'select public.deepvision_purge_place_cache()')$q$
    into v_found;
  return v_found;
end $$;
select ok(pg_temp.sweep_scheduled(), '6: with pg_cron, the purge is scheduled hourly');

select * from finish();
rollback;
