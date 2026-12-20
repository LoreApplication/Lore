-- 20261220150000_deepvision_place_cache.sql
--
-- Deepvision's place lookup: what the deepvision-place-enrich Edge Function
-- (supabase/functions/deepvision-place-enrich) needs on the database. When Deepvision can't
-- tell which of a stop's top places it was, the app asks that function for their listed opening
-- hours, and the function asks Google Places API (New). This file is the three tables and the
-- one function that keep that cheap and inside Google's free monthly count:
--
--   public.deepvision_place_cache        what was learned about a place, shared by everyone, so
--                                        a place is asked about once a month at most
--   public.deepvision_api_usage          how many Google calls were made this month, in all
--   public.deepvision_user_daily_usage   how many one account caused today
--   public.deepvision_consume_api_quota  takes one call out of both budgets, or says no
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as postgres, after his
-- OK. Nothing in the app or CI sends this file to the live project. One transaction, safe to
-- re-run. It adds three tables and one function and changes no existing table, column, policy
-- or function, and depends on no earlier file here (only on Supabase's own auth.users and
-- roles, which the guard checks).
--
-- Until it is applied (and the function deployed with GOOGLE_PLACES_API_KEY set), the app's call
-- fails or answers "fallback", and the guess goes on with the hours a kind of place usually
-- keeps, worked out on the phone, as before.
--
--   public.deepvision_consume_api_quota(p_user_id uuid, p_tier text,
--                                       p_max_monthly integer default 900,
--                                       p_max_user_daily integer default 10) -> jsonb
--     p_user_id         the signed-in account the call is for (the function reads it from the
--                       verified JWT, never from the request body)
--     p_tier            'enterprise' or 'pro': which of Google's price tiers the call counts in.
--                       The function's field mask asks for opening hours and ratings, which is
--                       Text Search Enterprise.
--     p_max_monthly     calls allowed in a month, everyone together, in that tier. 900 leaves
--                       room under Google's 1,000 free Enterprise calls a month.
--     p_max_user_daily  calls one account may cause in a day
--     returns  { "allowed": boolean, "monthly_used": integer, "user_daily_used": integer,
--                "reason": text or null }
--              allowed true: both counters went up by one, and the caller may make ONE Google
--              call. allowed false: neither counter changed, and the caller must not call Google.
--              reason is 'monthly_cap_reached', 'user_daily_cap_reached', 'invalid_tier' or
--              'invalid_user' when it's false, null when it's true. The two counts are as they
--              stand after the call.
--     It never raises for odd input.
--
-- The cap can't be passed, however many calls arrive at once. The month's row is locked (SELECT
-- ... FOR UPDATE) before anything is read, so two calls can never both see "899" and both go
-- ahead: the second waits for the first to finish and then sees 900. The account's row for the
-- day is locked the same way, always after the month's, so two calls can't deadlock.
--
-- A ceiling the caller can't raise. Whatever p_max_monthly says, a month never gets more than
-- Google's own free count for the tier (1,000 Enterprise, 5,000 Pro): a typo in the function
-- can't turn into a bill.
--
-- The month is Google's billing month: the calendar month in Pacific time
-- (America/Los_Angeles), which is the clock Google's free count resets on. The day is the UTC
-- day.
--
-- A call is counted before it is made, and stays counted if Google then fails: the counters can
-- say more than Google billed, never less.
--
-- Privacy.
--   * The cache is about places, not people: a place's name (lowercased) with its pin rounded to
--     a ~100 m grid, and what Google lists for it (its id, type, opening hours, rating). No
--     account, no night, no time anyone was there. It is shared: one person's lookup answers the
--     next person's.
--   * deepvision_user_daily_usage is the one table here about an account: its id, a day and a
--     count. Nothing about which places. An account's older days are deleted on its next call,
--     and deleting the account deletes its rows (foreign key to auth.users, on delete cascade).
--   * No client access to any of the three. Row level security is on with no policies, and every
--     privilege is revoked from PUBLIC, anon and authenticated: only the Edge Function, with the
--     service role, reads or writes them. The function is EXECUTE for service_role only.
--
-- Cost: one primary-key upsert and one locked primary-key read on each of two tiny tables, one
-- delete of the account's older days, two primary-key updates. A few a night at most.
--
-- Tests: supabase/tests/deepvision_place_cache.sql (pgTAP). CI: db-tests.yml. Never live.

begin;

set local lock_timeout = '5s';

-- 0. Guard ------------------------------------------------------------------------------------
do $$
begin
  if to_regclass('auth.users') is null then
    raise exception 'auth.users is missing; this file expects a Supabase database. Nothing was changed.';
  end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role')
     or not exists (select 1 from pg_roles where rolname = 'authenticated')
     or not exists (select 1 from pg_roles where rolname = 'anon') then
    raise exception 'The anon, authenticated or service_role role is missing; this file expects a Supabase database. Nothing was changed.';
  end if;
end $$;


-- 1. The cache --------------------------------------------------------------------------------
-- One row per place asked about, by who was asked (provider, 'google') and the place's key: its
-- name lowercased and trimmed, with its pin rounded to 3 decimals (about 100 m), as the Edge
-- Function builds it. A row with no place_id means "asked, and nothing by that name is there":
-- that is remembered too, so it isn't asked again every night.
create table if not exists public.deepvision_place_cache (
  provider          text not null check (char_length(provider) between 1 and 40),
  cache_key         text not null check (char_length(cache_key) between 1 and 500),
  place_id          text,
  name              text,
  lat               double precision,
  lng               double precision,
  primary_type      text,
  types             text[],
  open_hours        jsonb,
  rating            double precision,
  user_rating_count integer,
  fetched_at        timestamptz not null default now(),
  expires_at        timestamptz not null,
  primary key (provider, cache_key)
);

alter table public.deepvision_place_cache enable row level security;
revoke all on table public.deepvision_place_cache from public, anon, authenticated;
grant select, insert, update, delete on table public.deepvision_place_cache to service_role;

comment on table public.deepvision_place_cache is
  'Deepvision: what a place provider (Google Places) listed for a place, shared by everyone, kept until expires_at. Edge Function (service role) only: row level security on, no policies, no client privileges.';


-- 2. The month's count --------------------------------------------------------------------------
-- One row a month for everyone together. month_key is "YYYY-MM" in Pacific time (Google's
-- billing month).
create table if not exists public.deepvision_api_usage (
  month_key        text primary key check (month_key ~ '^[0-9]{4}-[0-9]{2}$'),
  enterprise_calls integer not null default 0 check (enterprise_calls >= 0),
  pro_calls        integer not null default 0 check (pro_calls >= 0),
  updated_at       timestamptz not null default now()
);

alter table public.deepvision_api_usage enable row level security;
revoke all on table public.deepvision_api_usage from public, anon, authenticated;
grant select, insert, update, delete on table public.deepvision_api_usage to service_role;

comment on table public.deepvision_api_usage is
  'Deepvision: how many place-provider calls were made each month (Pacific time), by price tier. Written only by deepvision_consume_api_quota. No client privileges.';


-- 3. One account's count for the day ------------------------------------------------------------
-- day_key is "YYYY-MM-DD", the UTC day. The foreign key takes a short lock on auth.users;
-- lock_timeout above gives up after 5 s rather than queue behind a long write. Just run the file
-- again.
create table if not exists public.deepvision_user_daily_usage (
  user_id    uuid not null references auth.users (id) on delete cascade,
  day_key    text not null check (day_key ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'),
  call_count integer not null default 0 check (call_count >= 0),
  primary key (user_id, day_key)
);

alter table public.deepvision_user_daily_usage enable row level security;
revoke all on table public.deepvision_user_daily_usage from public, anon, authenticated;
grant select, insert, update, delete on table public.deepvision_user_daily_usage to service_role;

comment on table public.deepvision_user_daily_usage is
  'Deepvision: how many place-provider calls one account caused each UTC day. Written only by deepvision_consume_api_quota. No client privileges.';


-- 4. Taking one call out of both budgets --------------------------------------------------------
create or replace function public.deepvision_consume_api_quota(
  p_user_id        uuid,
  p_tier           text,
  p_max_monthly    integer default 900,
  p_max_user_daily integer default 10
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $function$
declare
  v_month   text := to_char(now() at time zone 'America/Los_Angeles', 'YYYY-MM');
  v_day     text := to_char(now() at time zone 'UTC', 'YYYY-MM-DD');
  v_tier    text := lower(btrim(coalesce(p_tier, '')));
  v_ceiling integer;
  v_max     integer;
  v_daily   integer := greatest(coalesce(p_max_user_daily, 10), 0);
  v_usage   public.deepvision_api_usage%rowtype;
  v_monthly integer;
  v_mine    integer;
begin
  -- Google's own free count for the tier: the most a month can ever be given.
  v_ceiling := case v_tier when 'enterprise' then 1000 when 'pro' then 5000 end;
  if v_ceiling is null then
    return jsonb_build_object('allowed', false, 'monthly_used', 0, 'user_daily_used', 0, 'reason', 'invalid_tier');
  end if;
  v_max := least(greatest(coalesce(p_max_monthly, 900), 0), v_ceiling);

  if p_user_id is null or not exists (select 1 from auth.users u where u.id = p_user_id) then
    return jsonb_build_object('allowed', false, 'monthly_used', 0, 'user_daily_used', 0, 'reason', 'invalid_user');
  end if;

  -- The month's row first, locked: every caller queues here, so two can't both read the same
  -- count and both go ahead.
  insert into public.deepvision_api_usage as u (month_key) values (v_month)
  on conflict (month_key) do nothing;
  select * into v_usage from public.deepvision_api_usage u where u.month_key = v_month for update;
  v_monthly := case v_tier when 'enterprise' then v_usage.enterprise_calls else v_usage.pro_calls end;

  -- Then the account's row for today, locked too (always in this order: no deadlock). Its older
  -- days go: nothing reads them.
  delete from public.deepvision_user_daily_usage d where d.user_id = p_user_id and d.day_key < v_day;
  insert into public.deepvision_user_daily_usage as d (user_id, day_key) values (p_user_id, v_day)
  on conflict (user_id, day_key) do nothing;
  select d.call_count into v_mine from public.deepvision_user_daily_usage d
  where d.user_id = p_user_id and d.day_key = v_day for update;

  -- Either budget spent: nothing is counted.
  if v_monthly >= v_max then
    return jsonb_build_object('allowed', false, 'monthly_used', v_monthly, 'user_daily_used', v_mine,
                              'reason', 'monthly_cap_reached');
  end if;
  if v_mine >= v_daily then
    return jsonb_build_object('allowed', false, 'monthly_used', v_monthly, 'user_daily_used', v_mine,
                              'reason', 'user_daily_cap_reached');
  end if;

  update public.deepvision_api_usage u
  set enterprise_calls = u.enterprise_calls + (case when v_tier = 'enterprise' then 1 else 0 end),
      pro_calls        = u.pro_calls + (case when v_tier = 'pro' then 1 else 0 end),
      updated_at       = now()
  where u.month_key = v_month;
  update public.deepvision_user_daily_usage d
  set call_count = d.call_count + 1
  where d.user_id = p_user_id and d.day_key = v_day;

  return jsonb_build_object('allowed', true, 'monthly_used', v_monthly + 1, 'user_daily_used', v_mine + 1,
                            'reason', null);
end
$function$;

revoke all on function public.deepvision_consume_api_quota(uuid, text, integer, integer) from public, anon, authenticated;
grant execute on function public.deepvision_consume_api_quota(uuid, text, integer, integer) to service_role;

comment on function public.deepvision_consume_api_quota(uuid, text, integer, integer) is
  'Deepvision: takes one place-provider call out of the month''s budget and the account''s day, atomically, or answers allowed false and counts nothing. service_role only (the deepvision-place-enrich Edge Function).';

commit;
