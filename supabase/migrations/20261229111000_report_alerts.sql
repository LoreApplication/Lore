-- 20261229111000_report_alerts.sql
--
-- A push when someone files a report, and one reminder if it is still open after 20 hours. The Terms
-- and App Review were told reports are handled within 24 hours, and nobody was told when one arrived.
--
-- NOT APPLIED. How to turn it on, choose who is told and read the reports: docs/report-block.md,
-- "Get told when a report arrives". Safe to apply before push-notify is redeployed (the old one ignores
-- these calls) and before anyone is chosen: reports wait, and go out once both are there. Safe to run
-- again. Nothing the app reads or writes changes, and 1.0 and 1.0.1 need no update.
--
-- How it works
--   1. A trigger on public.reports calls push-notify, as the ones on nights and night_tags do. If that
--      call fails, the report is still saved.
--   2. pg_cron asks every 30 minutes if anything is due, so one lost call isn't a lost report.
--   3. push-notify asks push_targets_for_report_alert() what to send and to which phones, and
--      report_alert_sent() writes it down only once Apple has taken it for at least one phone. Until
--      then the next half hour tries again.
--   At most one "a report is waiting" every 10 minutes: one that arrives in between is covered by the
--   next check. Each report gets one reminder.
--
-- The push says a report is waiting, never who, what or how many. The accounts it goes to are in
-- lore_private.report_alert_accounts. No role the app uses can read or write that table.
--
-- Test: supabase/tests/report_alerts.sql, supabase/functions/push-notify/lib_test.ts.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regclass('public.reports') is null
     or to_regprocedure('lore_private.push_notify_webhook()') is null
     or to_regclass('public.device_tokens') is null then
    raise exception 'Apply 20261208091000_report_block.sql, 20261208070100_device_tokens.sql and 20261210210002_push_webhooks.sql first. Nothing was changed.';
  end if;
end $$;

-- Written by report_alert_sent only. The app may insert a report's own columns and nothing else
-- (column grants in 20261208091000), so nobody can mark a report as already told.
alter table public.reports add column if not exists alerted_at timestamptz;
alter table public.reports add column if not exists reminded_at timestamptz;

create table if not exists lore_private.report_alert_accounts (
  user_id  uuid primary key references public.users (id) on delete cascade,
  added_at timestamptz not null default pg_catalog.now()
);
alter table lore_private.report_alert_accounts enable row level security;
revoke all on table lore_private.report_alert_accounts from public, anon, authenticated;
grant select, insert, delete on table lore_private.report_alert_accounts to service_role;

comment on table lore_private.report_alert_accounts is
  'The accounts whose phones are told that a report is waiting. Chosen by hand: docs/report-block.md.';

-- 'reminder', 'new' or null. A report nobody was told about for 20 hours goes straight to the reminder.
create or replace function lore_private.report_alert_due()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when exists (select 1 from public.reports r
                 where r.status = 'open' and r.reminded_at is null
                   and r.created_at <= pg_catalog.now() - interval '20 hours') then 'reminder'
    when exists (select 1 from public.reports r
                 where r.status = 'open' and r.alerted_at is null)
         and not exists (select 1 from public.reports r
                         where r.alerted_at > pg_catalog.now() - interval '10 minutes') then 'new'
  end;
$$;
revoke all on function lore_private.report_alert_due() from public, anon, authenticated;

-- One row per phone, and none when nothing is due. actor, night_id and night_title are empty: they
-- are there because push-notify reads the same shape from every push_targets function.
create or replace function public.push_targets_for_report_alert()
returns table (user_id uuid, token text, environment text,
               actor text, night_id text, night_title text, alert text, read_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select d.user_id, d.token, d.environment, ''::text, ''::text, ''::text, due.alert, pg_catalog.now()
  from (select lore_private.report_alert_due() as alert) due
  cross join lore_private.report_alert_accounts a
  cross join lateral (
    select t.user_id, t.token, t.environment
    from public.device_tokens t
    where t.user_id = a.user_id
    order by t.updated_at desc
    limit 5
  ) d
  where due.alert is not null;
$$;

-- Apple took it. p_read_at is when the phones were read: a report filed since then still gets its own.
create or replace function public.report_alert_sent(p_alert text, p_read_at timestamptz)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if p_alert = 'reminder' then
    update public.reports r
    set reminded_at = pg_catalog.now(), alerted_at = coalesce(r.alerted_at, pg_catalog.now())
    where r.status = 'open' and r.reminded_at is null and r.created_at <= p_read_at - interval '20 hours';
  elsif p_alert = 'new' then
    update public.reports r set alerted_at = pg_catalog.now()
    where r.status = 'open' and r.alerted_at is null and r.created_at <= p_read_at;
  else
    raise exception 'p_alert is new or reminder.' using errcode = '22023';
  end if;
end
$$;

revoke all on function public.push_targets_for_report_alert() from public, anon, authenticated;
revoke all on function public.report_alert_sent(text, timestamptz) from public, anon, authenticated;
grant execute on function public.push_targets_for_report_alert() to service_role;
grant execute on function public.report_alert_sent(text, timestamptz) to service_role;

create or replace trigger push_reports
  after insert on public.reports
  for each row execute function lore_private.push_notify_webhook();

-- Every half hour: calls push-notify only when something is due and there is a phone to tell.
create or replace function lore_private.send_report_alerts()
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_secret text;
begin
  if not exists (select 1 from public.push_targets_for_report_alert()) then
    return false;
  end if;
  select ds.decrypted_secret into v_secret
  from vault.decrypted_secrets ds where ds.name = 'push_webhook_secret' limit 1;
  if v_secret is null or pg_catalog.length(v_secret) < 16 then
    return false;
  end if;
  perform net.http_post(
    url := 'https://uuvmkntzriiwnrqbjdtg.supabase.co/functions/v1/push-notify',
    body := pg_catalog.jsonb_build_object('type', 'REPORTS'),
    headers := pg_catalog.jsonb_build_object('content-type', 'application/json', 'x-push-secret', v_secret),
    timeout_milliseconds := 5000
  );
  return true;
end
$$;
revoke all on function lore_private.send_report_alerts() from public, anon, authenticated;

-- What is waiting, oldest first. In the SQL editor: select * from lore_private.open_reports;
create or replace view lore_private.open_reports as
select pg_catalog.floor(extract(epoch from pg_catalog.now() - r.created_at) / 86400)::integer || 'd '
         || pg_catalog.floor(extract(epoch from pg_catalog.now() - r.created_at)::bigint % 86400 / 3600)::integer || 'h' as age,
       r.created_at <= pg_catalog.now() - interval '24 hours' as late,
       r.target_type as what,
       r.reason,
       r.note,
       r.snapshot as title_or_comment,
       reported.username as reported_account,
       reporter.username as reported_by,
       (select pg_catalog.count(*) from public.reports o where o.target_user_id = r.target_user_id) as reports_on_this_account,
       r.alerted_at,
       r.reminded_at,
       r.created_at,
       r.target_night_id,
       r.target_comment_id,
       r.target_user_id,
       r.id as report_id
from public.reports r
left join public.users reported on reported.id = r.target_user_id
left join public.users reporter on reporter.id = r.reporter_id
where r.status = 'open'
order by r.created_at;
revoke all on table lore_private.open_reports from public, anon, authenticated;
grant select on table lore_private.open_reports to service_role;

-- Self-test (writes nothing; a failure undoes the whole file).
do $$
declare
  f text;
  t text;
begin
  foreach f in array array['public.push_targets_for_report_alert()', 'public.report_alert_sent(text,timestamptz)',
                           'lore_private.report_alert_due()', 'lore_private.send_report_alerts()'] loop
    if has_function_privilege('anon', f, 'EXECUTE') or has_function_privilege('authenticated', f, 'EXECUTE') then
      raise exception 'Self-test: the app must not be able to call %', f;
    end if;
  end loop;
  foreach t in array array['lore_private.report_alert_accounts', 'lore_private.open_reports'] loop
    if has_table_privilege('anon', t, 'SELECT, INSERT, UPDATE, DELETE')
       or has_table_privilege('authenticated', t, 'SELECT, INSERT, UPDATE, DELETE') then
      raise exception 'Self-test: the app must not be able to read or write %', t;
    end if;
  end loop;
  if has_column_privilege('authenticated', 'public.reports', 'alerted_at', 'INSERT')
     or has_column_privilege('authenticated', 'public.reports', 'reminded_at', 'INSERT') then
    raise exception 'Self-test: the app could mark its own report as already told';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;

-- After the commit, so a pg_cron problem doesn't undo the rest. Scheduling it again replaces the job.
-- To stop it: select cron.unschedule('report-alerts');
do $$
begin
  if exists (select 1 from pg_available_extensions e where e.name = 'pg_cron') then
    create extension if not exists pg_cron;
    execute 'select cron.schedule($1, $2, $3)'
      using 'report-alerts', '13,43 * * * *', 'select lore_private.send_report_alerts()';
  else
    raise notice 'pg_cron is not offered by this server: a new report still sends its push, but there is no second try and no reminder.';
  end if;
end $$;
