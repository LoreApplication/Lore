-- device_tokens: where to send a person's push notifications (CB-20).
--
-- NOT APPLIED. Nothing in the app or CI runs this file; apply it by hand in the
-- Supabase SQL editor, as postgres (the editor's default). Every statement is
-- safe to re-run. It drops nothing, revokes nothing from service_role, and does
-- not touch nights, follows, users, night_tags or any of their policies.
-- The steps around it are in docs/push-notifications.md.
--
-- What it does
--   * Creates public.device_tokens: one row per device, holding the token iOS
--     gave the app and the user it belongs to. Granted to authenticated (never
--     anon) with owner-only RLS, and to service_role for the dashboard and the
--     push-notify Edge Function.
--   * register_device_token(): what the app calls once iOS hands it a token.
--     A function rather than a plain insert because a phone keeps its token
--     when a different person logs in on it, and RLS (rightly) stops the new
--     person overwriting the last person's row.
--   * push_targets_for_night() and push_targets_for_tag(): what the Edge
--     Function calls to learn which devices to notify. service_role only,
--     because they return device tokens.
--
-- night_tags does not have to exist. push_targets_for_tag() returns nothing
-- until it does, and both functions look for the table every time they run,
-- so nothing here needs re-running after the night_tags migration is applied.
--
-- Who gets notified (the two push_targets functions are the only place this
-- is decided)
--   * A new night: everyone who follows its owner.
--   * A new tag: the tagged person, if they follow whoever tagged them, and
--     only for their first tag on that night.
--   * Someone who follows the owner and is tagged gets the tag notification
--     only, not both.
--   So a push is only ever about someone the recipient chose to follow.

begin;

-- 1. The table ---------------------------------------------------------------

create table if not exists public.device_tokens (
  -- The APNs device token as lowercase hex. One device, one row: logging in as
  -- someone else on the same phone moves the row (see register_device_token).
  token text primary key,
  user_id uuid not null,
  -- Which APNs host can reach the token. A development build's token only
  -- works on the sandbox host; a TestFlight or App Store build's only on
  -- production. The app reports which kind of build it is.
  environment text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint device_tokens_user_id_fkey
    foreign key (user_id) references public.users (id) on delete cascade,
  -- The token goes into a URL on the way to Apple, so nothing but hex. The
  -- length is checked separately: a Postgres regex can't count past 255.
  constraint device_tokens_token_is_hex
    check (token ~ '^[0-9a-f]+$' and length(token) between 32 and 512),
  constraint device_tokens_environment_known check (environment in ('sandbox', 'production'))
);

create index if not exists device_tokens_user_id_idx on public.device_tokens (user_id);

-- New tables aren't granted to authenticated by default in this project, so
-- without this the app's calls fail with "permission denied" even though the
-- policies below allow them. Never anon. service_role is granted by name too,
-- in case it is in the same position: the Edge Function and Noah's dashboard
-- both use it.
grant select, insert, update, delete on public.device_tokens to authenticated;
grant select, insert, update, delete on public.device_tokens to service_role;
revoke all on public.device_tokens from anon;

alter table public.device_tokens enable row level security;

-- Owner-only, all four ways. Created only if missing, so re-running drops nothing.
do $$
begin
  if not exists (select 1 from pg_policies
                 where schemaname = 'public' and tablename = 'device_tokens'
                   and policyname = 'device_tokens_select_own') then
    create policy device_tokens_select_own on public.device_tokens
      for select to authenticated
      using (user_id = (select auth.uid()));
  end if;

  if not exists (select 1 from pg_policies
                 where schemaname = 'public' and tablename = 'device_tokens'
                   and policyname = 'device_tokens_insert_own') then
    create policy device_tokens_insert_own on public.device_tokens
      for insert to authenticated
      with check (user_id = (select auth.uid()));
  end if;

  -- USING says the row was yours; WITH CHECK says it still is, so a token
  -- can't be handed to another user.
  if not exists (select 1 from pg_policies
                 where schemaname = 'public' and tablename = 'device_tokens'
                   and policyname = 'device_tokens_update_own') then
    create policy device_tokens_update_own on public.device_tokens
      for update to authenticated
      using (user_id = (select auth.uid()))
      with check (user_id = (select auth.uid()));
  end if;

  -- The app deletes its own row at log out.
  if not exists (select 1 from pg_policies
                 where schemaname = 'public' and tablename = 'device_tokens'
                   and policyname = 'device_tokens_delete_own') then
    create policy device_tokens_delete_own on public.device_tokens
      for delete to authenticated
      using (user_id = (select auth.uid()));
  end if;
end
$$;


-- 2. register_device_token ----------------------------------------------------
-- Stores the caller's device token, or moves it to the caller if the row
-- belongs to whoever used this phone before. SECURITY DEFINER for that move
-- only; it writes no row for anyone but auth.uid(). Taking over a row needs the
-- token itself, which only the device and this table know (nobody can select
-- another person's rows).
create or replace function public.register_device_token(p_token text, p_environment text)
returns void
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;

  -- The table's constraints reject a token that isn't hex and an environment
  -- that isn't sandbox or production.
  insert into public.device_tokens (token, user_id, environment)
  values (lower(btrim(p_token)), v_uid, p_environment)
  on conflict (token) do update
    set user_id = excluded.user_id,
        environment = excluded.environment,
        updated_at = now();
end
$$;

-- service_role keeps execute: Noah's dashboard uses that role.
revoke execute on function public.register_device_token(text, text) from public, anon;
grant execute on function public.register_device_token(text, text) to authenticated, service_role;


-- 3. Who to notify ------------------------------------------------------------
-- Both functions return one row per device to notify, with what the message
-- needs: who did it (actor, a username) and which night. SECURITY DEFINER so
-- they read nights, follows, users and night_tags whatever RLS and grants
-- those tables have. At most five devices per person, newest first, so a pile
-- of stale or junk tokens can't turn one night into thousands of sends.
--
-- The SQL is built as text and run with EXECUTE because night_tags may not
-- exist when this file is applied; a plain query naming it would stop the
-- function being created.

-- A new night: the devices of everyone who follows its owner, except people
-- tagged on it (they get the tag notification instead).
create or replace function public.push_targets_for_night(p_night_id uuid)
returns table (user_id uuid, token text, environment text,
               actor text, night_id uuid, night_title text)
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_sql text;
begin
  v_sql := $q$
    select distinct d.user_id, d.token, d.environment,
           u.username::text, n.id, n.title::text
    from public.nights n
    join public.users u on u.id = n.user_id
    join public.follows f on f.following_id = n.user_id
                         and f.follower_id <> n.user_id
    cross join lateral (
      select t.user_id, t.token, t.environment
      from public.device_tokens t
      where t.user_id = f.follower_id
      order by t.updated_at desc
      limit 5
    ) d
    where n.id = $1
  $q$;

  if to_regclass('public.night_tags') is not null then
    v_sql := v_sql || $q$
      and not exists (select 1
                      from public.night_tags g
                      where g.night_id = n.id
                        and g.tagged_user_id = f.follower_id)
    $q$;
  end if;

  return query execute v_sql using p_night_id;
end
$$;

-- A new tag: the tagged person's devices, if
--   * they didn't tag themselves,
--   * they follow the person who tagged them (delete that clause to notify on
--     any tag; today it is what stops a stranger pushing text to someone by
--     tagging them), and
--   * this is their first tag on the night. Tagging one person on the night
--     and on three of its stops is four rows and one notification.
create or replace function public.push_targets_for_tag(p_tag_id uuid)
returns table (user_id uuid, token text, environment text,
               actor text, night_id uuid, night_title text)
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  if to_regclass('public.night_tags') is null then
    return;
  end if;

  return query execute $q$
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
    where g.id = $1
      and g.tagged_user_id <> g.tagged_by
      and exists (select 1
                  from public.follows f
                  where f.follower_id = g.tagged_user_id
                    and f.following_id = g.tagged_by)
      and not exists (select 1
                      from public.night_tags e
                      where e.night_id = g.night_id
                        and e.tagged_user_id = g.tagged_user_id
                        and (e.created_at, e.id) < (g.created_at, g.id))
  $q$ using p_tag_id;
end
$$;

-- These return device tokens, so the app's roles must not be able to call
-- them. service_role only (the Edge Function, and the dashboard).
revoke execute on function public.push_targets_for_night(uuid) from public, anon, authenticated;
revoke execute on function public.push_targets_for_tag(uuid) from public, anon, authenticated;
grant execute on function public.push_targets_for_night(uuid) to service_role;
grant execute on function public.push_targets_for_tag(uuid) to service_role;

-- Let PostgREST see the new table and functions straight away.
notify pgrst, 'reload schema';

commit;
