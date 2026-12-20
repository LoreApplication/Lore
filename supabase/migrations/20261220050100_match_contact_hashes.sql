-- match_contact_hashes: find friends from hashed phone numbers (first run, step 4 of 6).
--
-- NOT APPLIED. Ben applies it by hand, after 20261217220100_match_contacts_daily_cap.sql (and
-- 20261217233000_match_contacts_count_numbers.sql). Onboarding permissions, Dec 20 2026.
--
-- New data type: contacts (hashed phone numbers). The app's first-run "Your people" step sends
-- only SHA-256 hashes (lowercase hex) of contact numbers normalised to E.164 on the phone
-- (LoreCore ContactHashRequest, PhoneNumber.e164; the app's PhoneHash.sha256Hex). No raw number,
-- no name and no contact id leaves the phone. match_contacts (raw numbers) is unchanged and still
-- used by Find friends.
--
-- What this adds:
--   1. lore_private.phone_e164(text): users.phone (typed at sign-up, any spelling) in E.164, by
--      the app's own rule (PhoneNumber.e164): 10 digits, or 11 starting with 1, are US (area and
--      exchange codes can't start with 0 or 1); anything else needs a leading + and 8 to 15
--      digits; a letter means it isn't a number. Nil otherwise.
--   2. lore_private.phone_hash(text): lowercase hex SHA-256 of that, the same hash the app sends
--      (and the one pending_night_tags.phone_hash already uses).
--   3. public.match_contact_hashes(hashes text[]): the Lore accounts whose number hashes to one
--      of the first 300 well-formed hashes sent, with the hash that found each (matched_hash).
--      Never the caller, never across a block (either way), signed-in only.
--
-- Rate limit: the same per-account daily allowance as match_contacts
-- (lore_private.match_contacts_usage, algo_params match_contacts_daily_cap, default 10000). One
-- hash is one number, so each distinct hash costs 1. Past the allowance the rest match nobody;
-- the call doesn't fail. The two functions share one count, so neither stretches the other.
--
-- Nothing sent is stored. The hashes live only in this call's variables: the only write is the
-- usage counter (user id, day, how many), as before. Non-users' hashes are never kept anywhere.
--
-- An honest limit: a phone number has few enough digits that an unsalted hash can be reversed by
-- trying every number. Hashing keeps raw numbers out of requests and logs; the rate limit is what
-- stops anyone walking number ranges, as it does for match_contacts.
--
-- Matching hashes every users.phone in the call (no index). Fine at launch scale; an expression
-- index on lore_private.phone_hash(phone) can come later without changing the function.
--
-- One transaction with a self-test. Safe to re-run.
-- Tests: supabase/tests/match_contact_hashes.sql.

begin;

do $$
begin
  if to_regclass('lore_private.match_contacts_usage') is null
     or to_regprocedure('lore_private.block_between(uuid, uuid)') is null
     or to_regprocedure('lore_private.param(text, numeric)') is null then
    raise exception 'Apply 20261217220100_match_contacts_daily_cap.sql first. Nothing was changed.';
  end if;
end $$;

-- 1. E.164, the app's rule ------------------------------------------------------------------
create or replace function lore_private.phone_e164(p_raw text)
returns text
language plpgsql
immutable
set search_path = pg_catalog
as $function$
declare
  v_t      text := btrim(coalesce(p_raw, ''));
  v_digits text;
  v_plus   boolean;
  v_nat    text;
begin
  if v_t = '' or v_t ~ '[[:alpha:]]' then
    return null;
  end if;
  v_digits := regexp_replace(v_t, '[^0-9]', '', 'g');
  v_plus := left(v_t, 1) = '+';
  if v_plus and left(v_digits, 1) <> '1' then
    if length(v_digits) between 8 and 15 then
      return '+' || v_digits;
    end if;
    return null;
  end if;
  if length(v_digits) = 11 and left(v_digits, 1) = '1' then
    v_nat := substr(v_digits, 2);
  elsif length(v_digits) = 10 and not v_plus then
    v_nat := v_digits;
  else
    return null;
  end if;
  if substr(v_nat, 1, 1) < '2' or substr(v_nat, 4, 1) < '2' then
    return null;
  end if;
  return '+1' || v_nat;
end $function$;

-- 2. The hash the app sends -----------------------------------------------------------------
create or replace function lore_private.phone_hash(p_raw text)
returns text
language sql
immutable
set search_path = pg_catalog
as $function$
  select case when e.v is null then null
              else encode(sha256(convert_to(e.v, 'UTF8')), 'hex') end
  from (select lore_private.phone_e164(p_raw) as v) as e
$function$;

revoke all on function lore_private.phone_e164(text) from public, anon, authenticated;
revoke all on function lore_private.phone_hash(text) from public, anon, authenticated;

-- 3. match_contact_hashes -------------------------------------------------------------------
create or replace function public.match_contact_hashes(hashes text[])
returns table(id uuid, username text, display_name text, avatar_url text, matched_hash text)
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
  v_left   integer;
  v_wanted text[];
begin
  if v_uid is null or match_contact_hashes.hashes is null then
    return;
  end if;

  -- The first 300 strings, well-formed hashes only, each once, in a fixed order.
  v_wanted := array(
    select distinct lower(w.h)
    from unnest((match_contact_hashes.hashes)[1:300]) as w(h)
    where w.h is not null
      and lower(w.h) ~ '^[0-9a-f]{64}$'
    order by 1);
  if coalesce(cardinality(v_wanted), 0) = 0 then
    return;
  end if;

  v_cap := greatest(lore_private.param('match_contacts_daily_cap', 10000), 0)::integer;
  insert into lore_private.match_contacts_usage (user_id, day, numbers)
  values (v_uid, current_date, 0)
  on conflict (user_id, day) do nothing;
  select m.numbers into v_used
  from lore_private.match_contacts_usage m
  where m.user_id = v_uid and m.day = current_date
  for update;
  v_left := greatest(v_cap - coalesce(v_used, 0), 0);

  v_wanted := v_wanted[1:v_left];
  if coalesce(cardinality(v_wanted), 0) = 0 then
    return;
  end if;

  update lore_private.match_contacts_usage m
  set numbers = m.numbers + cardinality(v_wanted)
  where m.user_id = v_uid and m.day = current_date;
  delete from lore_private.match_contacts_usage m
  where m.user_id = v_uid and m.day < current_date;

  return query
    -- matched_hash is the caller's own input, never anything stored about u.
    select u.id, u.username::text, u.display_name::text, u.avatar_url::text, w.h::text
    from public.users u
    join unnest(v_wanted) as w(h) on lore_private.phone_hash(u.phone) = w.h
    where u.phone is not null
      and u.id <> v_uid
      and not lore_private.block_between(v_uid, u.id)
    limit 300;
end $function$;

revoke all on function public.match_contact_hashes(text[]) from public, anon;
grant execute on function public.match_contact_hashes(text[]) to authenticated;
grant execute on function public.match_contact_hashes(text[]) to service_role;

-- Self-test ---------------------------------------------------------------------------------
do $$
declare
  v_fn oid := to_regprocedure('public.match_contact_hashes(text[])')::oid;
begin
  if lore_private.phone_e164('(555) 201-0001') is distinct from '+15552010001'
     or lore_private.phone_hash('555-201-0001')
        is distinct from '74be353cde383ad65d836254153b9d25613fb7fbf989d172a643ce170e44791d' then
    raise exception 'Self-test: phone_e164 / phone_hash disagree with the app';
  end if;
  if v_fn is null
     or not (select p.prosecdef from pg_proc p where p.oid = v_fn)
     or (select p.provolatile from pg_proc p where p.oid = v_fn) <> 'v' then
    raise exception 'Self-test: match_contact_hashes should exist, be SECURITY DEFINER and VOLATILE';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE')
     or not has_function_privilege('authenticated', v_fn, 'EXECUTE')
     or exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
                where p.oid = v_fn and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
    raise exception 'Self-test: match_contact_hashes grants are wrong (authenticated and service_role only)';
  end if;
end $$;

commit;

notify pgrst, 'reload schema';
