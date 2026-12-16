-- 20261211180000_match_contacts_matched_phone.sql
--
-- match_contacts also returns matched_phone: which of the caller's own numbers
-- matched. BB-16.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as
-- postgres, after his OK. Nothing in the app or CI runs this file.
--
-- Why: Find Friends hides contacts who are already on Lore from the "Invite to
-- Lore" list by comparing numbers. match_contacts never returned a number, so
-- every matched friend was also offered an invite.
--
-- What changes from 20261209050000_db_review_fixes.sql (section 1), which is
-- the live definition as of Dec 11 (checked with pg_get_functiondef):
--   * One more return column, matched_phone. It is the caller's own input
--     string that matched, exactly as the caller sent it (wanted.p). The
--     function compares with plain equality (u.phone = wanted.p), so no other
--     normalisation applies. The caller already holds this value: it is one of
--     the numbers in their own request. The matched user's stored phone is
--     never read into the result, so nothing new is revealed.
--   * Adding a column changes the return type, so the function is dropped and
--     created again inside the transaction (create or replace can't do it).
--     Nothing depends on it (no views or functions reference it).
-- Everything else is the same: argument (phones text[]), plpgsql, STABLE,
-- SECURITY DEFINER, search_path pg_catalog, public, the first 300 numbers only,
-- numbers with fewer than 7 digits ignored, exact matches only, the caller
-- never returned, accounts on either side of a block left out, at most 300
-- rows, and the same grants (authenticated and service_role only).
--
-- Safe with any app build: older builds ignore the extra column, and the new
-- build falls back to the old behaviour when the column is missing.
--
-- One transaction: if the guard, the create or the self-test fails, nothing
-- changes. Safe to re-run.
--
-- Tests: supabase/tests/match_contacts.sql, pgTAP. Run it with pg_prove or psql
-- on a local stack or a branch DB, never live.

begin;

-- 0. Guard ------------------------------------------------------------------------
do $$
begin
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing. Apply 20261208091000_report_block.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. match_contacts ---------------------------------------------------------------
drop function if exists public.match_contacts(text[]);

create function public.match_contacts(phones text[])
returns table(id uuid, username text, display_name text, avatar_url text, matched_phone text)
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $function$
#variable_conflict use_column
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or match_contacts.phones is null then
    return;
  end if;

  return query
    with wanted as (
      select distinct w.p
      from unnest((match_contacts.phones)[1:300]) as w(p)
      where w.p is not null
        and length(regexp_replace(w.p, '[^0-9]', '', 'g')) >= 7
    )
    -- matched_phone is wanted.p, the caller's own input, never u.phone.
    select u.id, u.username::text, u.display_name::text, u.avatar_url::text,
           wanted.p::text
    from public.users u
    join wanted on u.phone = wanted.p
    where u.id <> v_uid
      and not lore_private.block_between(v_uid, u.id)
    limit 300;
end $function$;

-- Same ACL as live: {postgres=X, service_role=X, authenticated=X}.
revoke all on function public.match_contacts(text[]) from public, anon;
grant execute on function public.match_contacts(text[]) to authenticated;
grant execute on function public.match_contacts(text[]) to service_role;


-- 2. Self-test (writes nothing; a failure undoes the whole file) ----------------------
do $$
declare
  v_fn oid := to_regprocedure('public.match_contacts(text[])')::oid;
begin
  if v_fn is null then
    raise exception 'Self-test: public.match_contacts(text[]) is missing';
  end if;
  if not (select p.prosecdef from pg_proc p where p.oid = v_fn) then
    raise exception 'Self-test: match_contacts should be SECURITY DEFINER';
  end if;
  if (select p.provolatile from pg_proc p where p.oid = v_fn) <> 's' then
    raise exception 'Self-test: match_contacts should be STABLE';
  end if;
  if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                 where p.oid = v_fn and c.setting = 'search_path=pg_catalog, public') then
    raise exception 'Self-test: match_contacts search_path should be pg_catalog, public';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE')
     or not has_function_privilege('authenticated', v_fn, 'EXECUTE')
     or not has_function_privilege('service_role', v_fn, 'EXECUTE') then
    raise exception 'Self-test: match_contacts grants are wrong (authenticated and service_role only)';
  end if;
  if (select p.proacl is null from pg_proc p where p.oid = v_fn)
     or exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
                where p.oid = v_fn and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
    raise exception 'Self-test: PUBLIC can execute match_contacts';
  end if;
  if (select p.proargnames from pg_proc p where p.oid = v_fn)
     <> array['phones', 'id', 'username', 'display_name', 'avatar_url', 'matched_phone'] then
    raise exception 'Self-test: match_contacts columns should be id, username, display_name, avatar_url, matched_phone';
  end if;
  -- The result column comes from the caller's input, not the stored phone.
  if (select p.prosrc !~ 'wanted\.p::text' or p.prosrc ~ 'u\.phone::' or p.prosrc ~ 'u\.phone\s*,'
      from pg_proc p where p.oid = v_fn) then
    raise exception 'Self-test: matched_phone must be the caller''s input (wanted.p), never u.phone';
  end if;
  -- No signed-in user here (no request.jwt.claims), so it must return nothing.
  if exists (select 1 from public.match_contacts(array['+15551234567'])) then
    raise exception 'Self-test: match_contacts returned rows without a signed-in user';
  end if;
end $$;

-- PostgREST picks up the new column on its next schema reload; ask for one now.
notify pgrst, 'reload schema';

commit;
