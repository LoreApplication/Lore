-- 20261209191500_add_stop_with_rank.sql
--
-- public.add_stop_with_rank(...): saves one stop together with its rank, in one
-- call. Either both are saved or nothing is.
--
-- NOT APPLIED. Ben/Noah applies this by hand in the Supabase SQL editor, as
-- postgres (the editor's default), after Ben's OK. Nothing in the app, CI or an
-- agent runs it. It is one transaction and safe to run again.
--
-- Why
--   Ben's rule: a stop is never saved without a rank. Until now the app could
--   insert a stop row and set its rank in a later request (Edit Night did), so
--   closing the app, losing the network or backing out in between left the stop
--   unranked. The app now keeps a new stop on the phone until it is ranked, then
--   sends it here once, with its rank.
--
-- Where a stop's rank lives
--   On the stop row itself. There is no separate rank table. Two columns, added
--   by 20261208043000_rank_bucket_and_order.sql:
--     stops.bucket         'loved' | 'fine' | 'meh'
--     stops.category_rank  0-based place among the owner's stops in the same
--                          category, best first
--   This function inserts the row with both already set: one INSERT inside one
--   function call (one transaction). Any error in the call, from the checks
--   below, the table's constraints or RLS, saves nothing.
--
-- Inputs (by name; the API is POST /rest/v1/rpc/add_stop_with_rank with a JSON
-- object of these names). Types are the matching stops columns'.
--   p_night_id       uuid     required  The night. Must exist and belong to the
--                                       caller (auth.uid()). Never a user id.
--   p_name           text     required  Not blank.
--   p_category       text     required  The app's category text: Dinner, Drinks,
--                                       Club, Activity, Coffee, Other.
--   p_bucket         text     required  'loved', 'fine' or 'meh'.
--   p_category_rank  integer  required  0 or more.
--   p_stop_id        uuid     optional  The stop's id. The app sends the id it
--                                       already uses on the phone. Default: a
--                                       new uuid. An id that is already a stop
--                                       fails with 23505: that stop was already
--                                       saved (e.g. a retry after a lost reply).
--   p_sort_order     integer  optional  Place on the night's timeline, 0 first.
--                                       Default: after the night's last stop.
--   p_subtype        text     optional
--   p_area           text     optional
--   p_highlight      boolean  optional  Default false.
--   p_time_minutes   integer  optional  Minutes since midnight.
--   p_latitude       double precision  optional
--   p_longitude      double precision  optional
--
-- Output: one row
--   id             uuid     the saved stop's id
--   night_id       uuid
--   bucket         text     as saved
--   category_rank  integer  as saved
--   sort_order     integer  as saved (the default filled in, if one was used;
--                           two calls at once with no p_sort_order can tie,
--                           which only affects display order)
--
-- Errors (nothing is saved for any of them)
--   42501  not signed in; the night doesn't exist or isn't the caller's; or
--          the caller is anon (no EXECUTE)
--   22023  a required input is missing, blank or out of range
--   23505  p_stop_id is already a stop
--   23xxx  anything the stops table itself refuses (its checks and keys)
--
-- What it does not do
--   * Move the caller's other stops. Ranking a stop shifts the category_rank of
--     the stops after it, and can change night scores; the app sends those
--     afterwards, as it does for every rank (SupabaseAPI.syncRankPositions). If
--     that later write fails, places are stale until the next rank write, but
--     no stop is ever unranked.
--   * Add any constraint, NOT NULL, check, trigger or index, or change any
--     existing row. Old rows are untouched. The rule is kept for new writes by
--     the app sending stops through this function.
--   * Change any policy or grant other than this function's own.
--
-- Security
--   SECURITY INVOKER: it runs as the caller, so the same table grants and RLS
--   policies apply as for the app's own inserts into stops
--   (stops_insert_own_night: the night must be yours). It also checks the
--   night's owner itself, for a clear error. search_path is ''.
--   Reading the new row back (RETURNING) runs the stops SELECT policies,
--   including blocks_hide_stops, which calls lore_private.night_blocked_for().
--   So authenticated needs USAGE on schema lore_private, which
--   20261208091000_report_block.sql grants. This file doesn't change that; it
--   only checks it is there.
--
-- Grants
--   EXECUTE to authenticated only. Revoked from PUBLIC and anon. service_role
--   is not touched (it keeps Supabase's default).
--
-- Needs, already live: 20261208043000_rank_bucket_and_order.sql,
-- 20261208050000_rls_policies.sql, 20261208070000_stop_coordinates.sql,
-- 20261208091000_report_block.sql.
--
-- Test: supabase/tests/add_stop_with_rank.sql (run by hand, ends in ROLLBACK).

begin;

-- Creating a function and changing its grants needs a brief lock. If the
-- database is busy, give up after five seconds; nothing is changed. Run again.
set local lock_timeout = '5s';


-- 0. Preconditions -----------------------------------------------------------------
do $$
declare
  v_cols int;
begin
  if to_regclass('public.stops') is null or to_regclass('public.nights') is null then
    raise exception 'public.stops or public.nights is missing. Nothing was changed.';
  end if;

  select count(*) into v_cols
  from information_schema.columns c
  where c.table_schema = 'public' and c.table_name = 'stops'
    and c.column_name in ('id', 'night_id', 'name', 'category', 'subtype', 'area',
                          'highlight', 'sort_order', 'time_minutes', 'latitude',
                          'longitude', 'bucket', 'category_rank');
  if v_cols <> 13 then
    raise exception 'public.stops is missing columns this function writes (bucket and category_rank come from 20261208043000_rank_bucket_and_order.sql, latitude and longitude from 20261208070000_stop_coordinates.sql). Nothing was changed.';
  end if;

  -- Two checks, not one OR: has_schema_privilege errors on a missing schema.
  if to_regnamespace('lore_private') is null then
    raise exception 'Schema lore_private is missing. Apply 20261208091000_report_block.sql first. Nothing was changed.';
  end if;
  if not has_schema_privilege('authenticated', 'lore_private', 'USAGE') then
    raise exception 'authenticated has no USAGE on schema lore_private. Apply 20261208091000_report_block.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. Older versions of this function -------------------------------------------------
-- Only this file creates add_stop_with_rank. Dropping any earlier version keeps
-- the name to one function, so the grants below (which name it without its
-- arguments) can't miss one.
do $$
declare
  r record;
begin
  for r in
    select p.oid::regprocedure as sig
    from pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.proname = 'add_stop_with_rank'
  loop
    execute format('drop function %s', r.sig);
  end loop;
end $$;


-- 2. The function -------------------------------------------------------------------
create function public.add_stop_with_rank(
  p_night_id      public.stops.night_id%type,
  p_name          public.stops.name%type,
  p_category      public.stops.category%type,
  p_bucket        public.stops.bucket%type,
  p_category_rank public.stops.category_rank%type,
  p_stop_id       public.stops.id%type           default null,
  p_sort_order    public.stops.sort_order%type   default null,
  p_subtype       public.stops.subtype%type      default null,
  p_area          public.stops.area%type         default null,
  p_highlight     public.stops.highlight%type    default false,
  p_time_minutes  public.stops.time_minutes%type default null,
  p_latitude      public.stops.latitude%type     default null,
  p_longitude     public.stops.longitude%type    default null
)
returns table (
  id            public.stops.id%type,
  night_id      public.stops.night_id%type,
  bucket        public.stops.bucket%type,
  category_rank public.stops.category_rank%type,
  sort_order    public.stops.sort_order%type
)
language plpgsql
volatile
security invoker
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid  uuid := auth.uid();
  v_sort public.stops.sort_order%type := p_sort_order;
begin
  if v_uid is null then
    raise exception 'add_stop_with_rank: not signed in' using errcode = '42501';
  end if;

  -- The stop. -----------------------------------------------------------------
  if p_night_id is null then
    raise exception 'add_stop_with_rank: p_night_id is required' using errcode = '22023';
  end if;
  if p_name is null or pg_catalog.btrim(p_name::text) = '' then
    raise exception 'add_stop_with_rank: p_name is required' using errcode = '22023';
  end if;
  if p_category is null or pg_catalog.btrim(p_category::text) = '' then
    raise exception 'add_stop_with_rank: p_category is required' using errcode = '22023';
  end if;

  -- Its rank. A stop is never saved without one. --------------------------------
  if p_bucket is null or p_bucket::text not in ('loved', 'fine', 'meh') then
    raise exception 'add_stop_with_rank: p_bucket must be loved, fine or meh; a stop is never saved without its rank'
      using errcode = '22023';
  end if;
  if p_category_rank is null or p_category_rank < 0 then
    raise exception 'add_stop_with_rank: p_category_rank must be 0 or more; a stop is never saved without its rank'
      using errcode = '22023';
  end if;

  -- Only on your own night. RLS (stops_insert_own_night) says the same; this
  -- gives a clear error first. The id compared is auth.uid(), never an input.
  if not exists (select 1 from public.nights as n
                 where n.id = p_night_id and n.user_id = v_uid) then
    raise exception 'add_stop_with_rank: night % not found, or not yours', p_night_id
      using errcode = '42501';
  end if;

  if v_sort is null then
    select coalesce(max(s.sort_order) + 1, 0) into v_sort
    from public.stops as s
    where s.night_id = p_night_id;
  end if;

  -- The stop and its rank, in one row, in one statement.
  insert into public.stops as s
    (id, night_id, name, category, subtype, area, highlight,
     sort_order, time_minutes, latitude, longitude, bucket, category_rank)
  values
    (coalesce(p_stop_id, pg_catalog.gen_random_uuid()), p_night_id, p_name, p_category,
     p_subtype, p_area, coalesce(p_highlight, false),
     v_sort, p_time_minutes, p_latitude, p_longitude, p_bucket, p_category_rank)
  returning s.id, s.night_id, s.bucket, s.category_rank, s.sort_order
  into id, night_id, bucket, category_rank, sort_order;

  return next;
end $$;

comment on function public.add_stop_with_rank is
  'Saves one stop together with its rank (bucket, category_rank) in one call: both or nothing. Caller must own the night. See supabase/migrations/20261209191500_add_stop_with_rank.sql.';


-- 3. Grants ------------------------------------------------------------------------
-- Signed-in users only. Not anon, not PUBLIC. service_role is left as it is.
revoke all on function public.add_stop_with_rank from public, anon;
grant execute on function public.add_stop_with_rank to authenticated;


-- 4. Self-test ---------------------------------------------------------------------
-- Saves nothing: every call here is one that must be refused. An error stops
-- the whole file and nothing is changed.
do $$
declare
  v_fn      oid := to_regproc('public.add_stop_with_rank')::oid;
  v_me      text := current_user;  -- switched back to this, not RESET ROLE
  v_refused boolean;
  v_state   text;
  v_msg     text;
begin
  if v_fn is null then
    raise exception 'Self-test: add_stop_with_rank was not created';
  end if;
  if (select p.prosecdef from pg_proc p where p.oid = v_fn) then
    raise exception 'Self-test: add_stop_with_rank is SECURITY DEFINER; it must run as the caller';
  end if;
  if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                 where p.oid = v_fn and c.setting like 'search_path=%') then
    raise exception 'Self-test: add_stop_with_rank has no search_path';
  end if;
  if not has_function_privilege('authenticated', v_fn, 'EXECUTE') then
    raise exception 'Self-test: authenticated can''t execute add_stop_with_rank';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE') then
    raise exception 'Self-test: anon can execute add_stop_with_rank';
  end if;
  -- A null ACL means the defaults, which include PUBLIC; grantee 0 is PUBLIC.
  if (select p.proacl is null from pg_proc p where p.oid = v_fn)
     or exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
                where p.oid = v_fn and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
    raise exception 'Self-test: PUBLIC can execute add_stop_with_rank';
  end if;
  if not has_schema_privilege('authenticated', 'lore_private', 'USAGE') then
    raise exception 'Self-test: authenticated lost USAGE on schema lore_private';
  end if;
  -- The stops SELECT policies that RETURNING runs call these. The made-up user
  -- below never gets that far, so check them here. (If either were missing, every
  -- read of stops would already be failing.)
  if to_regproc('lore_private.night_blocked_for') is not null
     and not has_function_privilege('authenticated', to_regproc('lore_private.night_blocked_for')::oid, 'EXECUTE') then
    raise exception 'Self-test: authenticated can''t execute lore_private.night_blocked_for';
  end if;
  if to_regproc('public.friend_profiles_can_view_night') is not null
     and not has_function_privilege('authenticated', to_regproc('public.friend_profiles_can_view_night')::oid, 'EXECUTE') then
    raise exception 'Self-test: authenticated can''t execute friend_profiles_can_view_night';
  end if;

  -- As the roles the API uses. postgres is a member of both on Supabase; if
  -- not, say so and skip this half.
  if not (pg_has_role(current_user, 'authenticated', 'MEMBER')
          and pg_has_role(current_user, 'anon', 'MEMBER')) then
    raise notice 'Self-test: % can''t switch to authenticated/anon; role checks skipped', current_user;
    return;
  end if;

  -- A made-up signed-in user owns no night, so this must be refused.
  perform set_config('request.jwt.claims',
                     json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true);
  v_refused := false;
  begin
    set local role authenticated;
    perform public.add_stop_with_rank(p_night_id => gen_random_uuid(), p_name => 'Self-test',
                                      p_category => 'Other', p_bucket => 'fine',
                                      p_category_rank => 0);
  exception when others then
    v_refused := true;
    v_state := sqlstate;
    v_msg := sqlerrm;
  end;
  execute format('set local role %I', v_me);
  if not v_refused or v_state <> '42501' or v_msg not like '%not found, or not yours%' then
    raise exception 'Self-test: a stop on a night that isn''t yours was not refused as expected (sqlstate %, %)',
      v_state, v_msg;
  end if;

  -- anon can't call it at all: refused before the body runs.
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  v_refused := false;
  v_msg := null;
  begin
    set local role anon;
    perform public.add_stop_with_rank(p_night_id => gen_random_uuid(), p_name => 'Self-test',
                                      p_category => 'Other', p_bucket => 'fine',
                                      p_category_rank => 0);
  exception when insufficient_privilege then
    v_refused := true;
    v_msg := sqlerrm;
  end;
  execute format('set local role %I', v_me);
  if not v_refused or v_msg not like 'permission denied%' then
    raise exception 'Self-test: anon was not refused EXECUTE on add_stop_with_rank (%)', v_msg;
  end if;

  perform set_config('request.jwt.claims', '', true);
end $$;


-- Let PostgREST see the new function straight away.
notify pgrst, 'reload schema';

commit;
