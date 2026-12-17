-- match_contacts_daily_cap: limit how many phone numbers one account can check per day.
--
-- NOT APPLIED. Ben applies it by hand. Privacy audit, Dec 17 2026: MUST FIX P2.
--
-- The leak: users.phone is stored as the plain number, and match_contacts answers "which of
-- these numbers has a Lore account, and who is it" for up to 300 numbers a call, with no limit on
-- calls. One signed-in account can walk a whole range of numbers (an area code is about 10
-- million numbers, so about 33,000 calls) and get back username, display name and avatar for
-- every number that is on Lore, private accounts included. That ties phone numbers to people who
-- never shared their number with the caller.
--
-- The fix, and only this: a per-account daily count of numbers checked. Once an account has
-- checked match_contacts_daily_cap numbers today (algo_params, default 10000; a whole address
-- book is a few thousand at most, and the app checks it in batches of 300), further numbers that
-- day match nothing. The call does not fail: the app shows those contacts in the invite list, as
-- it does for any contact not on Lore. Everything else is the definition from
-- 20261212052412_match_contacts_matched_phone.sql, unchanged: same arguments, columns, rules
-- (first 300 numbers, 7+ digits, exact match, never the caller, blocks both ways) and grants.
--
-- It now writes (the counter), so it is VOLATILE instead of STABLE. The app calls it with POST,
-- which PostgREST allows for volatile functions; nothing calls it with GET.
--
-- lore_private.match_contacts_usage holds one row per account per day (user id, day, count). No
-- phone number is stored. Only this function reads or writes it; the app roles have no access.
-- An account's older rows are deleted on its next call; account deletion removes them too
-- (foreign key to auth.users, on delete cascade).
--
-- Tune with: update public.algo_params set value = 20000 where key = 'match_contacts_daily_cap';
--
-- One transaction with a self-test. Safe to re-run.
-- Tests: supabase/tests/match_contacts_daily_cap.sql (and supabase/tests/match_contacts.sql).

begin;

do $$
begin
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null
     or to_regprocedure('lore_private.param(text, numeric)') is null then
    raise exception 'lore_private.block_between / param are missing. Apply the earlier migrations first. Nothing was changed.';
  end if;
end $$;

-- 1. The counter ----------------------------------------------------------------------------
create table if not exists lore_private.match_contacts_usage (
  user_id uuid not null references auth.users (id) on delete cascade,
  day     date not null,
  numbers integer not null default 0 check (numbers >= 0),
  primary key (user_id, day)
);
alter table lore_private.match_contacts_usage enable row level security;
revoke all on table lore_private.match_contacts_usage from public, anon, authenticated;

insert into public.algo_params (key, value, later_value, note)
values ('match_contacts_daily_cap', 10000, 10000,
        'Phone numbers one account can check with match_contacts per day (privacy audit P2).')
on conflict (key) do nothing;

-- 2. match_contacts -------------------------------------------------------------------------
create or replace function public.match_contacts(phones text[])
returns table(id uuid, username text, display_name text, avatar_url text, matched_phone text)
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $function$
#variable_conflict use_column
declare
  v_uid    uuid := auth.uid();
  v_cap    integer;
  v_used   integer;
  v_wanted text[];
begin
  if v_uid is null or match_contacts.phones is null then
    return;
  end if;

  v_wanted := array(
    select distinct w.p
    from unnest((match_contacts.phones)[1:300]) as w(p)
    where w.p is not null
      and length(regexp_replace(w.p, '[^0-9]', '', 'g')) >= 7);
  if cardinality(v_wanted) = 0 then
    return;
  end if;

  -- The daily count: what is left of today's allowance is checked, the rest matches nothing.
  v_cap := greatest(lore_private.param('match_contacts_daily_cap', 10000), 0)::integer;
  insert into lore_private.match_contacts_usage (user_id, day, numbers)
  values (v_uid, current_date, 0)
  on conflict (user_id, day) do nothing;
  select m.numbers into v_used
  from lore_private.match_contacts_usage m
  where m.user_id = v_uid and m.day = current_date
  for update;
  v_wanted := v_wanted[1:greatest(v_cap - coalesce(v_used, 0), 0)];
  if coalesce(cardinality(v_wanted), 0) = 0 then
    return;
  end if;
  update lore_private.match_contacts_usage m
  set numbers = m.numbers + cardinality(v_wanted)
  where m.user_id = v_uid and m.day = current_date;
  delete from lore_private.match_contacts_usage m
  where m.user_id = v_uid and m.day < current_date;

  return query
    -- matched_phone is the caller's own input, never u.phone.
    select u.id, u.username::text, u.display_name::text, u.avatar_url::text,
           wanted.p::text
    from public.users u
    join unnest(v_wanted) as wanted(p) on u.phone = wanted.p
    where u.id <> v_uid
      and not lore_private.block_between(v_uid, u.id)
    limit 300;
end $function$;

revoke all on function public.match_contacts(text[]) from public, anon;
grant execute on function public.match_contacts(text[]) to authenticated;
grant execute on function public.match_contacts(text[]) to service_role;

-- 3. Self-test ------------------------------------------------------------------------------
do $$
declare
  v_fn oid := to_regprocedure('public.match_contacts(text[])')::oid;
begin
  if v_fn is null
     or not (select p.prosecdef from pg_proc p where p.oid = v_fn)
     or (select p.provolatile from pg_proc p where p.oid = v_fn) <> 'v' then
    raise exception 'Self-test: match_contacts should exist, be SECURITY DEFINER and VOLATILE';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE')
     or not has_function_privilege('authenticated', v_fn, 'EXECUTE')
     or exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
                where p.oid = v_fn and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
    raise exception 'Self-test: match_contacts grants are wrong (authenticated and service_role only)';
  end if;
  if has_table_privilege('authenticated', 'lore_private.match_contacts_usage', 'SELECT')
     or has_table_privilege('anon', 'lore_private.match_contacts_usage', 'SELECT')
     or has_table_privilege('authenticated', 'lore_private.match_contacts_usage', 'INSERT') then
    raise exception 'Self-test: the app roles should have no access to match_contacts_usage';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
