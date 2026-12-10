-- Push webhooks: call the push-notify Edge Function when a night or a friend tag is inserted.
--
-- NOT APPLIED. Ben owns migrations. Apply it after Noah has:
--   1. set the push-notify Edge Function secrets (PUSH_WEBHOOK_SECRET, APNS_KEY_ID, APNS_TEAM_ID,
--      APNS_PRIVATE_KEY), and
--   2. stored the SAME PUSH_WEBHOOK_SECRET value in Vault under the name 'push_webhook_secret':
--        select vault.create_secret('<the same long random string>', 'push_webhook_secret',
--                                   'x-push-secret header for push-notify');
--      (Dashboard → Project Settings → Vault works too. Never commit the value.)
-- Safe to apply before step 2: until that Vault secret exists, the triggers do nothing.
--
-- This replaces the dashboard "Database Webhooks" from docs/push-notifications.md step 5.
-- Don't create those as well, or every notification arrives twice.
--
-- Why triggers and not dashboard webhooks: dashboard webhooks store the secret header in plain
-- text inside the trigger definition. Here it's read from Vault at call time, so the secret never
-- appears in a migration, a trigger definition or the schema dump.
--
-- What the function gets: the same shape a Database Webhook sends, but with only the row id
-- ({"type":"INSERT","schema":"public","table":...,"record":{"id":...}}). push-notify reads
-- everything else from the database itself, so titles and usernames never travel through pg_net
-- logs (net._http_response).

-- pg_net isn't enabled on this project yet (checked 2026-12-09). It's the async HTTP client
-- Database Webhooks use; requests are queued and sent after the transaction commits.
create extension if not exists pg_net with schema extensions;

create schema if not exists lore_private;

create or replace function lore_private.push_notify_webhook()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_secret text;
begin
  select ds.decrypted_secret into v_secret
  from vault.decrypted_secrets ds
  where ds.name = 'push_webhook_secret'
  limit 1;

  -- Not configured yet: skip quietly rather than send a call push-notify would refuse.
  if v_secret is null or length(v_secret) < 16 then
    return null;
  end if;

  perform net.http_post(
    url := 'https://uuvmkntzriiwnrqbjdtg.supabase.co/functions/v1/push-notify',
    body := jsonb_build_object(
      'type', 'INSERT',
      'schema', tg_table_schema,
      'table', tg_table_name,
      'record', jsonb_build_object('id', new.id)
    ),
    headers := jsonb_build_object(
      'content-type', 'application/json',
      'x-push-secret', v_secret
    ),
    timeout_milliseconds := 5000
  );
  return null;
exception when others then
  -- A notification is never worth failing someone's save over.
  raise warning 'push_notify_webhook (%): %', tg_table_name, sqlerrm;
  return null;
end
$$;

-- Only the triggers below call it; nobody should be able to via the API.
revoke all on function lore_private.push_notify_webhook() from public, anon, authenticated;

drop trigger if exists push_nights on public.nights;
create trigger push_nights
  after insert on public.nights
  for each row execute function lore_private.push_notify_webhook();

drop trigger if exists push_night_tags on public.night_tags;
create trigger push_night_tags
  after insert on public.night_tags
  for each row execute function lore_private.push_notify_webhook();

-- Undo:
--   drop trigger if exists push_nights on public.nights;
--   drop trigger if exists push_night_tags on public.night_tags;
--   drop function if exists lore_private.push_notify_webhook();
