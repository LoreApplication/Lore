-- 20261227200000_my_phone.sql
--
-- Add, change or remove your own phone number after sign-up. Until now it could only be typed at
-- sign-up: the app roles have no right to update users.phone, and that stays so.
--
-- NOT APPLIED. Creates two functions and one row in algo_params; no table, policy, trigger, index or
-- existing grant changes. Safe to run again. Until it is applied Edit profile has no Phone field.
--
-- public.my_phone() returns text
--   The caller's own number as stored, or null. There is no argument to ask about anyone else. The
--   app shows the field only once this answers.
--
-- public.set_my_phone(p_phone text) returns text
--   Changes the caller's own number and nothing else. Null or blank removes it, always.
--     'saved'    done, or it was that number already
--     'invalid'  not a phone number (lore_private.phone_e164, the app's own rule)
--     'taken'    another account has it. The same answer whoever that is, blocked people included.
--     'limit'    too many tries in 24 hours
--   The number is kept in E.164 ("+12125550101"), one of the spellings match_contacts is sent, and
--   users_phone_hash_sync keeps the hash match_contact_hashes compares.
--
-- Abuse. Numbers are not verified, here or at sign-up.
--   * 'taken' tells the caller a number is on Lore, as match_contacts does, but never whose. Every
--     try with a new number counts, refused ones too, so it can't be used to go through numbers:
--     'phone_tries_per_day' in algo_params, 5. Tries are counted in lore_private.hourly_writes, which
--     keeps a time and a count, never a number.
--   * Someone can still type a number that isn't theirs, if no account has it yet, as at sign-up.
--     People with that number in their contacts are then offered that account. Nothing else trusts
--     it: claim_pending_night_tags_by_phone reads only a number proven by SMS (auth.users).
--   * Sign-up doesn't refuse a taken number, so two accounts can already share one. This file leaves
--     both as they are.
--
-- Test: supabase/tests/my_phone.sql.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regprocedure('lore_private.phone_e164(text)') is null
     or to_regprocedure('lore_private.phone_hash(text)') is null
     or to_regprocedure('lore_private.param(text, numeric)') is null
     or to_regclass('public.algo_params') is null
     or to_regclass('lore_private.user_phone_hashes') is null
     or to_regclass('lore_private.hourly_writes') is null
     or not exists (select 1 from pg_trigger t
                    where t.tgrelid = 'public.users'::regclass and t.tgname = 'users_phone_hash_sync') then
    raise exception 'Apply 20261220050100_match_contact_hashes.sql and 20261222140000_rate_limits_and_scaling.sql first. Nothing was changed.';
  end if;
end $$;

insert into public.algo_params (key, value, later_value, note) values
  ('phone_tries_per_day', 5, 5, 'New phone numbers one account can try in 24 hours, refused ones included (set_my_phone)')
on conflict (key) do nothing;

create or replace function public.my_phone()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select u.phone from public.users u where u.id = (select auth.uid());
$$;

create or replace function public.set_my_phone(p_phone text)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_old    text;
  v_new    text;
  v_hash   text;
  v_minute timestamptz := pg_catalog.date_trunc('minute', pg_catalog.now());
  v_used   bigint;
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;
  -- One change at a time per person, so tries at once can't all pass the count.
  select u.phone into v_old from public.users u where u.id = v_uid for update;
  if not found then
    raise exception 'No profile.' using errcode = '42501';
  end if;

  -- Removing is never refused or counted.
  if pg_catalog.btrim(coalesce(p_phone, '')) = '' then
    update public.users u set phone = null where u.id = v_uid and u.phone is not null;
    return 'saved';
  end if;

  v_new := case when pg_catalog.length(p_phone) <= 100 then lore_private.phone_e164(p_phone) end;
  if v_new is null then
    return 'invalid';
  end if;
  if v_new = lore_private.phone_e164(v_old) then
    return 'saved';
  end if;

  delete from lore_private.hourly_writes w
  where w.user_id = v_uid and w.kind = 'phone' and w.minute < v_minute - interval '24 hours';
  select coalesce(pg_catalog.sum(w.writes), 0) into v_used
  from lore_private.hourly_writes w
  where w.user_id = v_uid and w.kind = 'phone';
  if v_used >= lore_private.param('phone_tries_per_day', 5) then
    return 'limit';
  end if;
  insert into lore_private.hourly_writes as w (user_id, kind, minute, writes)
  values (v_uid, 'phone', v_minute, 1)
  on conflict (user_id, kind, minute) do update set writes = w.writes + 1;

  -- One at a time per number, so two people can't both be told it's free.
  v_hash := lore_private.phone_hash(v_new);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('lore.set_my_phone:' || v_hash, 0));
  if exists (select 1 from lore_private.user_phone_hashes h
             where h.phone_hash = v_hash and h.user_id <> v_uid) then
    return 'taken';
  end if;

  update public.users u set phone = v_new where u.id = v_uid;
  return 'saved';
end
$$;

revoke all on function public.my_phone() from public, anon;
revoke all on function public.set_my_phone(text) from public, anon;
grant execute on function public.my_phone() to authenticated;
grant execute on function public.set_my_phone(text) to authenticated;

-- Self-test (writes nothing; a failure undoes the whole file).
do $$
declare
  v_name text;
  v_fn oid;
begin
  foreach v_name in array array['public.my_phone()', 'public.set_my_phone(text)'] loop
    v_fn := to_regprocedure(v_name)::oid;
    if v_fn is null then
      raise exception 'Self-test: % is missing', v_name;
    end if;
    if not (select p.prosecdef from pg_proc p where p.oid = v_fn)
       or not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                      where p.oid = v_fn and c.setting in ('search_path=""', 'search_path=')) then
      raise exception 'Self-test: % should be SECURITY DEFINER with an empty search_path', v_name;
    end if;
    if has_function_privilege('anon', v_fn, 'EXECUTE')
       or not has_function_privilege('authenticated', v_fn, 'EXECUTE')
       or exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
                  where p.oid = v_fn and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
      raise exception 'Self-test: % grants are wrong (authenticated, never anon)', v_name;
    end if;
  end loop;
  if has_column_privilege('authenticated', 'public.users', 'phone', 'UPDATE') then
    raise exception 'Self-test: the app can update users.phone directly, past every rule in this file. Nothing was changed.';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
