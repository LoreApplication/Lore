-- match_contacts_count_numbers: the daily cap counts phone numbers, not the spellings of one.
--
-- NOT APPLIED. Ben applies it by hand, right after (or together with)
-- 20261217220100_match_contacts_daily_cap.sql. Bug bash (bb-newstuff), Dec 17 2026.
--
-- The bug: 20261217220100 counts every string sent. The app sends each contact number in up to
-- five spellings so it matches however users.phone was typed (ContactSync.normalizeVariants:
-- "5550170002", "15550170002", "+15550170002", and the digits / "+digits" as written), for every
-- number on every card, and it re-sends the whole address book from Feed, Find friends, People
-- search and every "Who was there?". A 1,000-contact book is ~4,500 strings a check, so two or
-- three checks used up the 10,000 a day and match_contacts then silently matched nobody: friends
-- already on Lore dropped out of suggestions and showed as "Invite".
--
-- The fix, and only this: a number is its last 10 digits. Its US spellings (the 10 digits, "1"
-- and "+1" in front) and one more spelling of its own digits ("44…" / "+44…") cost 1 together.
-- Each further distinct set of digits ending the same way costs 1 more, so a list of country
-- codes in front of one number can't stretch one count into many lookups. Past the allowance,
-- the numbers that don't fit match nothing, as before. Everything else is the 20261217220100
-- definition, unchanged: arguments, columns, first 300 strings, 7+ digits, exact match, never the
-- caller, blocks both ways, grants, VOLATILE, no phone number stored.
--
-- Tests: supabase/tests/match_contacts_count_numbers.sql (and the two match_contacts files).

do $$
begin
  if to_regclass('lore_private.match_contacts_usage') is null
     or to_regprocedure('lore_private.block_between(uuid, uuid)') is null
     or to_regprocedure('lore_private.param(text, numeric)') is null then
    raise exception 'Apply 20261217220100_match_contacts_daily_cap.sql first. Nothing was changed.';
  end if;
end $$;

create or replace function public.match_contacts(phones text[])
returns table(id uuid, username text, display_name text, avatar_url text, matched_phone text)
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $function$
#variable_conflict use_column
declare
  v_uid     uuid := auth.uid();
  v_cap     integer;
  v_used    integer;
  v_left    integer;
  v_numbers integer;
  v_wanted  text[];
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

  v_cap := greatest(lore_private.param('match_contacts_daily_cap', 10000), 0)::integer;
  insert into lore_private.match_contacts_usage (user_id, day, numbers)
  values (v_uid, current_date, 0)
  on conflict (user_id, day) do nothing;
  select m.numbers into v_used
  from lore_private.match_contacts_usage m
  where m.user_id = v_uid and m.day = current_date
  for update;
  v_left := greatest(v_cap - coalesce(v_used, 0), 0);

  -- Each number (last 10 digits) and what it costs; numbers in a fixed order, kept while the
  -- running cost fits what is left of today's allowance.
  with sent as (
    select w.p as sp, regexp_replace(w.p, '[^0-9]', '', 'g') as sd
    from unnest(v_wanted) as w(p)
  ), keyed as (
    select sp, sd, right(sd, 10) as num from sent
  ), cost as (
    select k.num,
           1 + greatest(count(distinct k.sd) filter (where k.sd <> k.num and k.sd <> '1' || k.num) - 1, 0)
             as c
    from keyed k
    group by k.num
  ), running as (
    select c2.num, sum(c2.c) over (order by c2.num rows between unbounded preceding and current row) as total
    from cost c2
  ), kept as (
    select r.num, r.total from running r where r.total <= v_left
  )
  select coalesce(array_agg(k.sp), '{}'::text[]),
         coalesce((select max(kp.total) from kept kp), 0)::integer
  into v_wanted, v_numbers
  from keyed k
  join kept on kept.num = k.num;

  if coalesce(cardinality(v_wanted), 0) = 0 then
    return;
  end if;
  update lore_private.match_contacts_usage m
  set numbers = m.numbers + v_numbers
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

-- Self-test: same shape and grants as 20261217220100.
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
end $$;

notify pgrst, 'reload schema';
