-- Follow and tag push notifications.
--
-- NOT APPLIED. Ben applies by hand. Safe to apply before push-notify is
-- redeployed: the live function ignores inserts into follows and
-- follow_requests. Safe to run again. 1.0 keeps working: no existing
-- function signature the app calls changes, and push_targets_for_night
-- is left as it is (a friend's new night is not a new notification here).
--
-- What it adds
--   * A push when someone follows you, and when someone asks to follow a
--     private account. Tapping it opens that person.
--   * Tag pushes stay: the tagged person, only if they follow whoever
--     tagged them, only on a public night, never for tagging yourself,
--     never for the night's owner (already on the night), and only for
--     the first tag of that person on that night. Tags added after the
--     night was saved still notify. A later tag of the same person on
--     the same night does not.
--   * Blocks: a follow or a tag across a block never happens, and the
--     target functions also refuse a pair that is blocked.
--
-- Who is decided in SQL, as with the other pushes. The webhook sends
-- only the follow pair; push-notify reads the rest from the database.
--
-- Tests: supabase/tests/follow_tag_notifications.sql,
-- supabase/functions/push-notify/lib_test.ts.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regclass('public.device_tokens') is null
     or to_regclass('public.follows') is null
     or to_regclass('public.night_tags') is null
     or to_regprocedure('public.push_targets_for_tag(uuid)') is null then
    raise exception 'Apply 20261208070100_device_tokens.sql and 20261208060000_night_tags.sql first. Nothing was changed.';
  end if;
end $$;

create schema if not exists lore_private;

-- One row per follow or request that already produced a push, so a
-- repeated webhook cannot notify twice. Rows go when either account does.
create table if not exists lore_private.follow_push_log (
  actor_id uuid not null,
  recipient_id uuid not null,
  kind text not null,
  pushed_at timestamptz not null default now(),
  constraint follow_push_log_pkey primary key (actor_id, recipient_id, kind),
  constraint follow_push_log_kind check (kind in ('follow', 'follow_request'))
);
alter table lore_private.follow_push_log enable row level security;
revoke all on table lore_private.follow_push_log from public, anon, authenticated;

-- One row per person per night that already produced a tag push, so
-- untagging and tagging again stays quiet. Rows go when the night or
-- the tagged account does.
create table if not exists lore_private.tag_push_log (
  night_id uuid not null,
  user_id uuid not null,
  pushed_at timestamptz not null default now(),
  constraint tag_push_log_pkey primary key (night_id, user_id)
);
alter table lore_private.tag_push_log enable row level security;
revoke all on table lore_private.tag_push_log from public, anon, authenticated;

-- Safe to run again: add the delete cascades if an earlier run of this
-- file made the tables without them.
do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'follow_push_log_actor_id_fkey') then
    alter table lore_private.follow_push_log
      add constraint follow_push_log_actor_id_fkey
      foreign key (actor_id) references public.users (id) on delete cascade;
  end if;
  if not exists (select 1 from pg_constraint where conname = 'follow_push_log_recipient_id_fkey') then
    alter table lore_private.follow_push_log
      add constraint follow_push_log_recipient_id_fkey
      foreign key (recipient_id) references public.users (id) on delete cascade;
  end if;
  if not exists (select 1 from pg_constraint where conname = 'tag_push_log_night_id_fkey') then
    alter table lore_private.tag_push_log
      add constraint tag_push_log_night_id_fkey
      foreign key (night_id) references public.nights (id) on delete cascade;
  end if;
  if not exists (select 1 from pg_constraint where conname = 'tag_push_log_user_id_fkey') then
    alter table lore_private.tag_push_log
      add constraint tag_push_log_user_id_fkey
      foreign key (user_id) references public.users (id) on delete cascade;
  end if;
end $$;

-- True when either person has blocked the other. Uses lore_private.block_between
-- when that function is there (report_block); otherwise reads public.blocks.
create or replace function lore_private.push_blocked(p_a uuid, p_b uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  if p_a is null or p_b is null or p_a = p_b then
    return false;
  end if;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is not null then
    return lore_private.block_between(p_a, p_b);
  end if;
  if to_regclass('public.blocks') is null then
    return false;
  end if;
  return exists (
    select 1 from public.blocks b
    where (b.blocker_id = p_a and b.blocked_id = p_b)
       or (b.blocker_id = p_b and b.blocked_id = p_a)
  );
end
$$;
revoke all on function lore_private.push_blocked(uuid, uuid) from public, anon, authenticated;

-- A new tag: same devices as before, plus "already on the night" and a
-- durable one-push-per-person-per-night log. Signature unchanged so the
-- deployed push-notify keeps working.
create or replace function public.push_targets_for_tag(p_tag_id uuid)
returns table (user_id uuid, token text, environment text,
               actor text, night_id uuid, night_title text)
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $body$
#variable_conflict use_column
declare
  v_night uuid;
  v_tagged uuid;
  v_logged boolean;
  v_quiet boolean := false;
begin
  if to_regclass('public.night_tags') is null then
    return;
  end if;

  select g.night_id, g.tagged_user_id
    into v_night, v_tagged
  from public.night_tags g
  join public.nights n on n.id = g.night_id
  where g.id = p_tag_id
    and n.visibility = 'public'
    and g.tagged_user_id <> g.tagged_by
    and g.tagged_user_id <> n.user_id
    and exists (select 1
                from public.follows f
                where f.follower_id = g.tagged_user_id
                  and f.following_id = g.tagged_by)
    and not lore_private.push_blocked(g.tagged_user_id, g.tagged_by)
    and not exists (select 1
                    from public.night_tags e
                    where e.night_id = g.night_id
                      and e.tagged_user_id = g.tagged_user_id
                      and (e.created_at, e.id) < (g.created_at, g.id));

  if v_night is null then
    return;
  end if;

  if to_regprocedure('lore_private.push_tag_is_quiet(uuid)') is not null then
    execute 'select lore_private.push_tag_is_quiet($1)' into v_quiet using p_tag_id;
    if v_quiet then
      return;
    end if;
  end if;

  v_logged := exists (
    select 1 from lore_private.tag_push_log l
    where l.night_id = v_night and l.user_id = v_tagged
  );
  -- Already told about this person and night. A tag has at most five
  -- phones, so paging cannot need a second answer.
  if v_logged then
    return;
  end if;

  return query
    select d.user_id, d.token, d.environment,
           u.username::text, n.id, n.title::text
    from public.night_tags g
    join public.nights n on n.id = g.night_id
    join public.users u on u.id = g.tagged_by
    cross join lateral (
      select t.user_id, t.token, t.environment
      from public.device_tokens t
      where t.user_id = g.tagged_user_id
      order by t.updated_at desc
      limit 5
    ) d
    where g.id = p_tag_id;

  -- Record even when they have no phone: a later tag of the same person
  -- on this night must stay quiet. Untag-and-retag does not start a
  -- second push.
  insert into lore_private.tag_push_log (night_id, user_id)
  values (v_night, v_tagged)
  on conflict do nothing;
end
$body$;

revoke execute on function public.push_targets_for_tag(uuid) from public, anon, authenticated;
grant execute on function public.push_targets_for_tag(uuid) to service_role;

-- Someone followed you. actor_id is the follower, so a tap can open them.
-- night_id is empty: this push is not about a night.
create or replace function public.push_targets_for_follow(p_follower_id uuid, p_following_id uuid)
returns table (user_id uuid, token text, environment text,
               actor text, night_id text, night_title text, actor_id text)
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $body$
#variable_conflict use_column
declare
  v_logged boolean;
  v_private boolean := false;
begin
  if p_follower_id is null or p_following_id is null or p_follower_id = p_following_id then
    return;
  end if;

  if not exists (select 1 from public.follows f
                 where f.follower_id = p_follower_id and f.following_id = p_following_id) then
    return;
  end if;

  if lore_private.push_blocked(p_follower_id, p_following_id) then
    return;
  end if;

  -- A private account already heard about the request. Accepting it deletes
  -- the request before the follow is pushed, and going public turns every
  -- waiting request into a follow and then deletes the requests. Either way
  -- the request push is already in the log, so the follow stays quiet.
  if exists (select 1 from lore_private.follow_push_log l
             where l.actor_id = p_follower_id
               and l.recipient_id = p_following_id
               and l.kind = 'follow_request') then
    return;
  end if;
  if to_regclass('public.follow_requests') is not null
     and exists (select 1 from public.follow_requests r
                 where r.requester_id = p_follower_id and r.target_id = p_following_id) then
    return;
  end if;
  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'users' and column_name = 'is_private') then
    select coalesce(u.is_private, false) into v_private
    from public.users u where u.id = p_following_id;
    if v_private then
      return;
    end if;
  end if;

  v_logged := exists (
    select 1 from lore_private.follow_push_log l
    where l.actor_id = p_follower_id and l.recipient_id = p_following_id and l.kind = 'follow'
  );
  if v_logged then
    return;
  end if;

  return query
    select d.user_id, d.token, d.environment,
           u.username::text, ''::text, ''::text, p_follower_id::text
    from public.users u
    cross join lateral (
      select t.user_id, t.token, t.environment
      from public.device_tokens t
      where t.user_id = p_following_id
      order by t.updated_at desc
      limit 5
    ) d
    where u.id = p_follower_id;

  insert into lore_private.follow_push_log (actor_id, recipient_id, kind)
  values (p_follower_id, p_following_id, 'follow')
  on conflict do nothing;
end
$body$;

revoke execute on function public.push_targets_for_follow(uuid, uuid) from public, anon, authenticated;
grant execute on function public.push_targets_for_follow(uuid, uuid) to service_role;

-- Someone asked to follow a private account.
create or replace function public.push_targets_for_follow_request(p_requester_id uuid, p_target_id uuid)
returns table (user_id uuid, token text, environment text,
               actor text, night_id text, night_title text, actor_id text)
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $body$
#variable_conflict use_column
declare
  v_logged boolean;
begin
  if to_regclass('public.follow_requests') is null then
    return;
  end if;
  if p_requester_id is null or p_target_id is null or p_requester_id = p_target_id then
    return;
  end if;
  if not exists (select 1 from public.follow_requests r
                 where r.requester_id = p_requester_id and r.target_id = p_target_id) then
    return;
  end if;
  if lore_private.push_blocked(p_requester_id, p_target_id) then
    return;
  end if;
  if exists (select 1 from public.follows f
             where f.follower_id = p_requester_id and f.following_id = p_target_id) then
    return;
  end if;

  v_logged := exists (
    select 1 from lore_private.follow_push_log l
    where l.actor_id = p_requester_id and l.recipient_id = p_target_id and l.kind = 'follow_request'
  );
  if v_logged then
    return;
  end if;

  return query
    select d.user_id, d.token, d.environment,
           u.username::text, ''::text, ''::text, p_requester_id::text
    from public.users u
    cross join lateral (
      select t.user_id, t.token, t.environment
      from public.device_tokens t
      where t.user_id = p_target_id
      order by t.updated_at desc
      limit 5
    ) d
    where u.id = p_requester_id;

  insert into lore_private.follow_push_log (actor_id, recipient_id, kind)
  values (p_requester_id, p_target_id, 'follow_request')
  on conflict do nothing;
end
$body$;

revoke execute on function public.push_targets_for_follow_request(uuid, uuid) from public, anon, authenticated;
grant execute on function public.push_targets_for_follow_request(uuid, uuid) to service_role;

-- follows and follow_requests have no id column, so they cannot use
-- push_notify_webhook(), which sends new.id. Same Vault secret, same
-- function URL, same failure rule: a push never fails the follow.
create or replace function lore_private.push_follow_webhook()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_secret text;
  v_record jsonb;
begin
  if to_regclass('vault.decrypted_secrets') is null then
    return null;
  end if;

  select ds.decrypted_secret into v_secret
  from vault.decrypted_secrets ds
  where ds.name = 'push_webhook_secret'
  limit 1;

  if v_secret is null or length(v_secret) < 16 then
    return null;
  end if;

  if tg_table_name = 'follows' then
    v_record := jsonb_build_object('follower_id', new.follower_id, 'following_id', new.following_id);
  elsif tg_table_name = 'follow_requests' then
    v_record := jsonb_build_object('requester_id', new.requester_id, 'target_id', new.target_id);
  else
    return null;
  end if;

  perform net.http_post(
    url := 'https://uuvmkntzriiwnrqbjdtg.supabase.co/functions/v1/push-notify',
    body := jsonb_build_object(
      'type', 'INSERT',
      'schema', tg_table_schema,
      'table', tg_table_name,
      'record', v_record
    ),
    headers := jsonb_build_object(
      'content-type', 'application/json',
      'x-push-secret', v_secret
    ),
    timeout_milliseconds := 5000
  );
  return null;
exception when others then
  raise warning 'push_follow_webhook (%): %', tg_table_name, sqlerrm;
  return null;
end
$$;
revoke all on function lore_private.push_follow_webhook() from public, anon, authenticated;

do $$
begin
  if to_regclass('public.follows') is not null then
    drop trigger if exists push_follows on public.follows;
    create trigger push_follows
      after insert on public.follows
      for each row execute function lore_private.push_follow_webhook();
  end if;
  if to_regclass('public.follow_requests') is not null then
    drop trigger if exists push_follow_requests on public.follow_requests;
    create trigger push_follow_requests
      after insert on public.follow_requests
      for each row execute function lore_private.push_follow_webhook();
  end if;
end $$;

-- Self-test (writes nothing).
do $$
declare
  f text;
begin
  foreach f in array array[
    'public.push_targets_for_tag(uuid)',
    'public.push_targets_for_follow(uuid,uuid)',
    'public.push_targets_for_follow_request(uuid,uuid)'
  ] loop
    if has_function_privilege('anon', f, 'EXECUTE')
       or has_function_privilege('authenticated', f, 'EXECUTE') then
      raise exception 'Self-test: the app must not be able to call %', f;
    end if;
    if not has_function_privilege('service_role', f, 'EXECUTE') then
      raise exception 'Self-test: push-notify must be able to call %', f;
    end if;
  end loop;
  if has_table_privilege('authenticated', 'lore_private.follow_push_log', 'SELECT')
     or has_table_privilege('authenticated', 'lore_private.tag_push_log', 'SELECT') then
    raise exception 'Self-test: the app must not read the push logs';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
