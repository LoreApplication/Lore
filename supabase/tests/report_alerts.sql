-- supabase/tests/report_alerts.sql
--
-- pgTAP tests for supabase/migrations/20261229111000_report_alerts.sql. Never live: a local stack or a
-- branch DB, as postgres (`supabase test db`). One transaction, undone by the final ROLLBACK, with the
-- push trigger off, so nothing is ever sent.
--
-- People: pg_temp.u(n) = 00000000-0000-4000-a000-000000e2XXXX.
--   1 N   told, two phones     2 B   told, no phone     3 R   files reports     4 X   reported, one phone

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(35);

create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000e2' || lpad(n::text, 4, '0'))::uuid;
$$;

create function pg_temp.ask(p_caller integer, p_sql text, p_role text default 'authenticated')
returns text language plpgsql as $$
declare
  v_me text := current_user;
  v text;
begin
  perform set_config('request.jwt.claims',
                     json_strip_nulls(json_build_object('sub', case when p_caller is null then null else pg_temp.u(p_caller) end,
                                                        'role', p_role))::text, true);
  begin
    execute format('set local role %I', p_role);
    if p_sql like 'insert %' then execute p_sql; else execute p_sql into v; end if;
  exception when others then
    v := 'ERROR ' || sqlstate;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;

-- "new:2", or null when nothing is due.
create function pg_temp.due() returns text language sql as $$
  select min(alert) || ':' || count(*) from public.push_targets_for_report_alert();
$$;

select has_trigger('public', 'reports', 'push_reports', 'a new report calls push-notify');
alter table public.reports disable trigger push_reports;
update public.reports set status = 'reviewed' where status = 'open';
delete from lore_private.report_alert_accounts;

insert into auth.users (id, email)
select pg_temp.u(n), 'rpa-' || n || '@test.local' from generate_series(1, 4) n;
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, u.id, 'RPA-TEST' from auth.users u where u.email like 'rpa-%@test.local';
insert into public.users (id, username) select pg_temp.u(n), 'test_rpa_' || n from generate_series(1, 4) n;
insert into public.device_tokens (token, user_id, environment) values
  (repeat('a1', 32), pg_temp.u(1), 'production'), (repeat('a2', 32), pg_temp.u(1), 'sandbox'),
  (repeat('a4', 32), pg_temp.u(4), 'production');

-- Who can do what.
select is(pg_temp.ask(1, format('insert into lore_private.report_alert_accounts (user_id) values (%L)', pg_temp.u(1))),
          'ERROR 42501', 'the app can''t choose who is told');
select is(pg_temp.ask(1, 'select count(*) from lore_private.report_alert_accounts'), 'ERROR 42501', 'nor see who is');
select is(pg_temp.ask(1, 'select count(*) from lore_private.open_reports'), 'ERROR 42501', 'nor read the reports');
select is(pg_temp.ask(1, 'select count(*) from public.push_targets_for_report_alert()'), 'ERROR 42501', 'nor get the phones');
select is(pg_temp.ask(1, 'select public.report_alert_sent(''new'', now())'), 'ERROR 42501', 'nor say it was sent');
select is(pg_temp.ask(null, 'select count(*) from public.push_targets_for_report_alert()', 'anon'), 'ERROR 42501', 'nor can anon');
select is(pg_temp.ask(null, format('with x as (insert into lore_private.report_alert_accounts (user_id) values (%L), (%L) returning 1) select count(*) from x',
                                   pg_temp.u(1), pg_temp.u(2)), 'service_role'), '2', 'the service role can choose');
select is(pg_temp.ask(null, 'select count(*) from public.push_targets_for_report_alert()', 'service_role'), '0', 'and ask: nothing is due');

-- A report arrives.
select is(pg_temp.ask(3, format('insert into public.reports (target_type, target_user_id, reason, alerted_at) values (''user'', %L, ''spam'', now())', pg_temp.u(4))),
          'ERROR 42501', 'nobody can file one that is already marked as told');
select is(pg_temp.ask(3, format('insert into public.reports (target_type, target_user_id, reason, note) values (''user'', %L, ''spam'', ''secret note'')', pg_temp.u(4))),
          null, 'R files one');
select is(pg_temp.due(), 'new:2', 'N''s two phones');
select is((select count(*)::int from public.push_targets_for_report_alert() where user_id <> pg_temp.u(1)), 0, 'and nobody else''s');
select is((select string_agg(distinct actor || night_id || night_title, '') from public.push_targets_for_report_alert()), '',
          'with nothing about who or what');
select is(pg_temp.due(), 'new:2', 'asking doesn''t count as telling: a push that failed is tried again');

-- One filed after the phones were read isn't covered by that push.
update public.reports set created_at = now() + interval '1 second' where reporter_id = pg_temp.u(3);
select public.report_alert_sent('new', now());
select is((select count(*)::int from public.reports where reporter_id = pg_temp.u(3) and alerted_at is null), 1, 'filed since: still to tell');
update public.reports set created_at = now() - interval '1 minute' where reporter_id = pg_temp.u(3);
select public.report_alert_sent('new', now());
select is(pg_temp.due(), null, 'told: nothing more');

-- Ten quiet minutes.
insert into public.reports (reporter_id, target_type, target_user_id, reason) values (pg_temp.u(2), 'user', pg_temp.u(4), 'other');
select is(pg_temp.due(), null, 'another one right after waits');
update public.reports set alerted_at = alerted_at - interval '11 minutes' where alerted_at is not null;
select is(pg_temp.due(), 'new:2', 'and is told after ten minutes');
select public.report_alert_sent('new', now());

-- The reminder.
update public.reports set created_at = now() - interval '19 hours 59 minutes' where reporter_id = pg_temp.u(3);
select is(pg_temp.due(), null, 'not yet 20 hours');
update public.reports set created_at = now() - interval '20 hours' where reporter_id = pg_temp.u(3);
select is(pg_temp.due(), 'reminder:2', '20 hours: one reminder');
select public.report_alert_sent('reminder', now());
select is(pg_temp.due(), null, 'and only one');
select is((select count(*)::int from public.reports where status = 'open' and reminded_at is null), 1, 'the newer report still has its own to come');

-- The list.
update public.reports set created_at = now() - interval '11 days 3 hours' where reporter_id = pg_temp.u(3);
select is((select age || ' ' || late || ' ' || reason || ' ' || reported_account || ' ' || reported_by
           from lore_private.open_reports where note = 'secret note'), '11d 3h true spam test_rpa_4 test_rpa_3', 'its age, and that it is late');
select is((select late from lore_private.open_reports where reported_by = 'test_rpa_2'), false, 'the new one isn''t');
select is(pg_temp.ask(null, 'select count(*) from lore_private.open_reports', 'service_role'), '2', 'the service role can read it');

-- Handled.
update public.reports set status = 'reviewed', alerted_at = null, reminded_at = null;
select is(pg_temp.due(), null, 'a report that was dealt with never sends anything');
select is((select count(*)::int from lore_private.open_reports), 0, 'and leaves the list');

-- One nobody was told about, from before this was on.
insert into public.reports (reporter_id, target_type, target_user_id, reason, created_at)
values (pg_temp.u(3), 'user', pg_temp.u(4), 'other', now() - interval '11 days');
select is(pg_temp.due(), 'reminder:2', 'an old one goes straight to the reminder');
select public.report_alert_sent('reminder', now());
select is((select alerted_at is not null from public.reports where status = 'open'), true, 'and isn''t told again as new');
select throws_ok($$select public.report_alert_sent('other', now())$$, '22023', null, 'only the two kinds');

-- With nothing set up.
select is(lore_private.send_report_alerts(), false, 'nothing due: no call');
update public.reports set reminded_at = null;
delete from lore_private.report_alert_accounts;
select is(pg_temp.due(), null, 'nobody chosen: no phones');
select is(lore_private.send_report_alerts(), false, 'and no call');

-- Told no more once the account is gone.
insert into lore_private.report_alert_accounts (user_id) values (pg_temp.u(2));
delete from public.users where id = pg_temp.u(2);
select is((select count(*)::int from lore_private.report_alert_accounts), 0, 'a deleted account leaves the list');

select * from finish();
rollback;
