-- 20261215190000_share_in_trends_opt_out.sql
--
-- The Explore trends opt-out (Ben, Dec 15): trends stay on by default, and a person can turn
-- them off in Settings > Privacy > Data and privacy > Anonymous trends. The app writes
-- users.share_in_trends with PATCH /rest/v1/users?id=eq.<me>.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as postgres, after
-- his OK. Apply it after 20261214045056_explore_v2_data.sql, which adds the column.
--
-- What it does: one column grant, nothing else.
--   grant update (share_in_trends) on public.users to authenticated
-- RLS is not changed. users_update_own (20261208050000_rls_policies.sql) already limits an
-- update to the caller's own row (using and with check: id = auth.uid()). The guard below
-- stops the file if that is no longer true, so the grant never lands on a table where a
-- person could reach someone else's row.
--
-- The held migration 20261212200100 (origin/claude/engagement-hints-hold) grants the same
-- column. Grants are idempotent, so applying both, in either order, is fine.
--
-- Tests: supabase/tests/share_in_trends_opt_out.sql, pgTAP. Local stack or branch DB only.

begin;

set local lock_timeout = '5s';

-- 1. Guard ---------------------------------------------------------------------------
do $$
begin
  if not exists (select 1 from pg_attribute a
                 where a.attrelid = 'public.users'::regclass
                   and a.attname = 'share_in_trends' and a.attnum > 0 and not a.attisdropped) then
    raise exception 'public.users.share_in_trends is missing. Apply 20261214045056_explore_v2_data.sql first. Nothing was changed.';
  end if;

  if not (select c.relrowsecurity from pg_class c where c.oid = 'public.users'::regclass) then
    raise exception 'Row level security is off on public.users. Nothing was changed.';
  end if;

  -- The one update policy: your own row, both before and after the change.
  if not exists (
    select 1 from pg_policies p
    where p.schemaname = 'public' and p.tablename = 'users' and p.policyname = 'users_update_own'
      and p.cmd = 'UPDATE' and p.permissive = 'PERMISSIVE'
      and replace(p.qual, ' ', '') in ('(id=(SELECTauth.uid()ASuid))', '(id=auth.uid())')
      and replace(p.with_check, ' ', '') in ('(id=(SELECTauth.uid()ASuid))', '(id=auth.uid())')
  ) then
    raise exception 'users_update_own on public.users is missing or no longer "id = auth.uid()". Nothing was changed.';
  end if;

  -- No other permissive policy may open more rows to an update.
  if exists (
    select 1 from pg_policies p
    where p.schemaname = 'public' and p.tablename = 'users'
      and p.cmd in ('UPDATE', 'ALL') and p.permissive = 'PERMISSIVE'
      and p.policyname <> 'users_update_own'
  ) then
    raise exception 'public.users has another permissive UPDATE or ALL policy. Check it before granting share_in_trends. Nothing was changed.';
  end if;
end $$;


-- 2. The grant -------------------------------------------------------------------------
grant update (share_in_trends) on public.users to authenticated;


-- 3. Self-test (a failure undoes the whole file) ---------------------------------------
do $$
begin
  if not has_column_privilege('authenticated', 'public.users', 'share_in_trends', 'UPDATE') then
    raise exception 'Self-test: authenticated should be able to update share_in_trends';
  end if;
  if has_column_privilege('anon', 'public.users', 'share_in_trends', 'UPDATE') then
    raise exception 'Self-test: anon must not be able to update share_in_trends';
  end if;
  -- Only this column was added: still no update on the columns that decide who someone is.
  if has_column_privilege('authenticated', 'public.users', 'id', 'UPDATE')
     or has_column_privilege('authenticated', 'public.users', 'username', 'UPDATE') then
    raise exception 'Self-test: authenticated must not be able to update users.id or users.username';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
