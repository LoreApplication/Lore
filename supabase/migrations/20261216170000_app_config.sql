-- 20261216170000_app_config.sql
--
-- app_config: small public settings the app reads at launch. One row for now:
--   min_ios_version  The oldest iOS app version still allowed. A phone below it shows a
--                    blocking "Update Lore" screen (LoreCore AppVersionGate). Seeded as '0',
--                    which never blocks.
--
-- To force an update after a bad release, as postgres in the SQL editor:
--     update public.app_config set value = '1.0.1', updated_at = now() where key = 'min_ios_version';
-- To undo it, set it back to '0'.
--
-- Anyone (anon and authenticated) can read; nobody but postgres / service_role can write. No
-- user data. The app fails open: if this table isn't there yet, the request fails and nobody is
-- blocked, so the app can ship before this is applied.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as postgres, after
-- his OK. One transaction; safe to re-run.
--
-- Tests: supabase/tests/app_config.sql, pgTAP. Run it on a local stack or a branch DB, never live.

begin;

create table if not exists public.app_config (
  key        text primary key check (key ~ '^[a-z0-9_]{1,64}$'),
  value      text not null check (length(value) <= 200),
  updated_at timestamptz not null default now()
);

comment on table public.app_config is
  'Public app settings read at launch (min_ios_version: oldest allowed iOS app version). Read by anyone, written only by postgres/service_role.';

alter table public.app_config enable row level security;

drop policy if exists app_config_read on public.app_config;
create policy app_config_read on public.app_config
  for select to anon, authenticated
  using (true);

-- Supabase's default privileges grant everything on new public tables to anon and
-- authenticated. Take that back and allow reading only.
revoke all on table public.app_config from anon, authenticated;
grant select on table public.app_config to anon, authenticated;

insert into public.app_config (key, value)
values ('min_ios_version', '0')
on conflict (key) do nothing;

commit;
