-- 20261208082000_app_errors.sql
--
-- Crash and error reports from the app (CB-26).
--
-- NOT APPLIED. Noah: nothing in the app or CI runs this file. Paste the whole
-- file into the Supabase SQL editor and run it as postgres (the editor's
-- default). It runs in one transaction, so a failure leaves nothing behind,
-- and it is safe to run again. Until it is applied the app still works: it
-- keeps up to 50 reports on the phone for up to 7 days and sends them once
-- the table exists.
--
-- It needs auth.users and nothing else. It does not depend on any other
-- pending migration and can go in before or after them.
--
-- What it creates
--   * public.app_errors   one row per report: a failed Supabase request, an
--                         unexpected error in the app, or a diagnostic from
--                         Apple's MetricKit (crash, hang, and so on).
--
-- Who can do what (RLS on; authenticated only, anon gets nothing)
--   insert    a logged-in person, for themselves (user_id = auth.uid())
--   read      nobody through the app. There is no SELECT grant and no SELECT
--             policy for authenticated, so one person can't read another's
--             reports, or their own. Read them as service_role (the
--             dashboard) or as postgres (the SQL editor).
--   edit      nobody. No UPDATE or DELETE grant, no policy for either.
--
-- What it does not do
--   * Touch any other table, policy, function or grant. The only policy this
--     file drops is its own, by name, on the table it creates.
--   * Revoke anything from service_role. The dashboard uses that role, and
--     this file grants it the new table explicitly.
--
-- Four choices worth knowing about
--   * id comes from the app, not the database. The app sends a report again
--     if it never heard back, and a second insert of the same id is refused
--     (409) instead of being stored twice.
--   * created_at is when the row arrived and is set here; the app can't write
--     it. occurred_at is the phone's clock, which can be wrong.
--   * user_id points at auth.users, not public.users, so a failure during
--     signup (after the account exists, before the profile row does) can
--     still be stored. Deleting an account deletes its reports.
--   * There is no server-side rate limit. The app sends at most one copy of
--     the same error every five minutes and the checks below cap a row's
--     size, but a modified client could still insert many rows as itself.
--
-- What the app sends, and what it leaves out
--   The method and path of a failed request (no query string), the HTTP
--   status, the server's error code and message, and the app, OS and device
--   versions. Emails, tokens, UUIDs and phone-length numbers are replaced
--   with placeholders on the phone before anything is sent. Request bodies,
--   query strings, and PostgREST's details and hint are never sent.
--
-- If 20261208050000_rls_policies.sql runs after this file, it warns that
-- app_errors has policies it does not manage. That is expected; it leaves
-- them alone.
--
-- To check afterwards:
--   select policyname, cmd from pg_policies
--   where schemaname = 'public' and tablename = 'app_errors';
--   -- expect 1 row: app_errors_insert_own, INSERT
--
-- To read the reports:
--   select created_at, kind, source, http_status, error_code, message,
--          app_version, build, build_type
--   from public.app_errors
--   where build_type = 'release'
--   order by created_at desc
--   limit 100;
--
-- To keep the table small (optional, run whenever):
--   delete from public.app_errors where created_at < now() - interval '90 days';
--
-- To undo (this deletes every report):
--   drop table if exists public.app_errors;

begin;

-- 1. The table ------------------------------------------------------------------
create table if not exists public.app_errors (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  created_at timestamptz not null default now(),
  occurred_at timestamptz not null,
  -- api      Supabase answered with an error, or the request got no answer
  -- client   something unexpected inside the app
  -- crash, hang, cpu, disk, launch
  --          a MetricKit diagnostic; the call stack is in payload
  -- exit     MetricKit's daily count of runs that ended abnormally
  -- Checked for shape only, so a later app version can add a kind without a
  -- migration.
  kind text not null,
  -- Where it happened: "POST /rest/v1/nights", "decode Array<SBNight>",
  -- "contacts.enumerate", "metrickit".
  source text not null,
  message text not null,
  http_status integer,
  -- A PostgREST or Postgres code ("42501", "PGRST301"), an Auth or Storage
  -- code, or an iOS error domain and number ("NSURLErrorDomain -1001").
  error_code text,
  app_version text,
  build text,
  os_version text,
  device_model text,
  -- 'debug' for a build run from Xcode, 'release' for TestFlight and the App Store.
  build_type text,
  -- The MetricKit diagnostic as Apple formats it, minus the region setting
  -- and Objective-C exception arguments. Frames are a binary UUID and an
  -- offset; turn them into function names with that build's dSYM.
  payload jsonb,
  constraint app_errors_user_id_fkey
    foreign key (user_id) references auth.users (id) on delete cascade,
  constraint app_errors_kind_check check (kind ~ '^[a-z_]{1,20}$'),
  constraint app_errors_http_status_check
    check (http_status is null or http_status between 100 and 599),
  -- The app caps every one of these well below the limit; the checks are for
  -- a client that doesn't.
  constraint app_errors_text_length_check check (
    char_length(source) <= 200
    and char_length(message) <= 1000
    and (error_code is null or char_length(error_code) <= 200)
    and (app_version is null or char_length(app_version) <= 100)
    and (build is null or char_length(build) <= 100)
    and (os_version is null or char_length(os_version) <= 100)
    and (device_model is null or char_length(device_model) <= 100)
    and (build_type is null or char_length(build_type) <= 20)
  ),
  -- The app keeps a diagnostic under 150 KB of JSON.
  constraint app_errors_payload_size_check
    check (payload is null or octet_length(payload::text) <= 400000)
);

-- Newest first is how the table is read; user_id is for the cascade.
create index if not exists app_errors_created_at_idx on public.app_errors (created_at desc);
create index if not exists app_errors_user_id_idx on public.app_errors (user_id);


-- 2. Table privileges -------------------------------------------------------------
-- New tables aren't granted to authenticated by default in this project, so
-- without the grant below every insert fails with "permission denied" even
-- though the policy allows it. Start the client roles from nothing so a re-run
-- ends in the same place, then grant back only what the app uses. Never anon.
revoke all on table public.app_errors from public, anon, authenticated;

-- INSERT only, and per column: everything except created_at. There is no
-- SELECT, so the app must send Prefer: return=minimal (it does).
grant insert (id, user_id, occurred_at, kind, source, message, http_status, error_code,
              app_version, build, os_version, device_model, build_type, payload)
  on public.app_errors to authenticated;

-- The dashboard connects as service_role, which also bypasses RLS. A no-op if
-- the project already grants new tables to it.
grant all on table public.app_errors to service_role;

alter table public.app_errors enable row level security;


-- 3. Policy -----------------------------------------------------------------------
-- Only this file's own policy, on this file's own table, is dropped, so that
-- running it again applies any edit made to it.
drop policy if exists app_errors_insert_own on public.app_errors;
create policy app_errors_insert_own on public.app_errors
  for insert to authenticated
  with check (user_id = (select auth.uid()));


-- Let PostgREST see the new table straight away.
notify pgrst, 'reload schema';

commit;
