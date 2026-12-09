-- username_is_available: sign-up asks "is this username free?" before anyone is logged in.
--
-- The iOS app calls POST /rest/v1/rpc/username_is_available with the JSON body
-- {"name": "<username>"} and decodes the response as a JSON boolean. The argument
-- has to be named name, and the return type has to be boolean. Anything else and
-- sign-up fails for every new account.
--
-- There is no profiles table and no usernames table. A profile is a row in
-- public.users, and the username is public.users.username. public_profiles is only
-- a view of that column, and anon cannot read it. This function reads users itself.
--
-- It returns only true or false. It does not return an id, a row, or any other
-- column. Sign-up runs as anon, so anon and authenticated can both execute it.
--
-- The check trims spaces and ignores case, so "Ada" and " ada " are the same name.
-- Null or blank (after trim) is not available.
--
-- 20261208050000_rls_policies.sql also creates this function, as a case-sensitive
-- plpgsql function. This file replaces that body. If you run the RLS file after
-- this one, run this file again.
--
-- LOREDEV is a Debug-only invite code in the app. It is not in the database.
-- Do not special-case it here. Debug sign-up still calls this function.
--
-- Noah: paste this whole file into the Supabase SQL editor for project
-- uuvmkntzriiwnrqbjdtg and run it. Running it again is safe.

begin;

create or replace function public.username_is_available(name text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select case
    when $1 is null or btrim($1) = '' then false
    else not exists (
      select 1
      from public.users as u
      where lower(btrim(u.username)) = lower(btrim($1))
    )
  end;
$$;

revoke all on function public.username_is_available(text) from public, anon, authenticated;
grant execute on function public.username_is_available(text) to anon, authenticated;

notify pgrst, 'reload schema';

commit;
