-- 20261229110000_change_username.sql
--
-- Change your username after sign-up (Edit profile). Until now it was fixed: the app roles have no
-- right to update users.username, and that stays so.
--
-- NOT APPLIED. Adds one table, three functions, one trigger and one row in algo_params, and replaces
-- username_is_available (same name, argument, answer and grants). Safe to run again. Until it is
-- applied Edit profile shows the username as it does today, with no way to change it.
--
-- Old names are kept for whoever had them (lore_private.old_usernames), for as long as they have an
-- account. An invite link says whose it is by username ("#user=noah"), so a name someone else could
-- take would open the wrong person. Nobody else can take one, here or at sign-up; its owner can go
-- back to it. The rows go with the account.
--
-- Everything else in the database points at the account's id: follows, tags, likes, comments, blocks,
-- reports, invite codes and night links don't change. The one place a username is copied is the title
-- Lore gives a night nobody named ("Noah's Friday night"). Those follow the change: a night's public
-- link leaves the owner's username off the front, and an old one would have stayed there, naming someone
-- with a private account. A title somebody typed is never touched.
--
-- public.my_username() returns jsonb
--   {"username", "changes_left", "next_change_at"} for the caller, or null. next_change_at is only
--   there when none are left. The app offers the change once this answers, and another phone of the same
--   person learns the new name from it.
--
-- public.change_username(p_username text) returns text
--   Changes the caller's own and nothing else.
--     'saved'    done, or it was that already
--     'invalid'  not 3 to 20 of a-z 0-9 _ and "." (sign-up's rules in the app)
--     'taken'    someone has it, or had it and changed. The same answer for both.
--     'limit'    'username_changes_per_30_days' in algo_params, 2, are used up
--
-- public.profile_for_old_username(p_username text)
--   Who a link with an old name belongs to now: the four columns public_profiles shows everyone who is
--   signed in. Nothing across a block, and nothing once somebody has that name.
--
-- 1.0 and 1.0.1: they call username_is_available with no session, which works as before. They don't
-- know profile_for_old_username, so an old link there says it couldn't find that name.
--
-- Test: supabase/tests/change_username.sql.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null
     or to_regprocedure('lore_private.param(text, numeric)') is null
     or to_regprocedure('lore_private.users_username_ascii()') is null
     or to_regclass('public.algo_params') is null then
    raise exception 'Apply 20261222150000_supabase_audit_low_fixes.sql first. Nothing was changed.';
  end if;
  if to_regclass('public.users_username_folded_key') is null then
    raise exception 'public.users_username_folded_key is missing: some usernames differ only by case (20261222130000_supabase_security_perf_audit.sql says how to fix them). Nothing was changed.';
  end if;
end $$;

insert into public.algo_params (key, value, later_value, note) values
  ('username_changes_per_30_days', 2, 2, 'Times one account can change its username in 30 days (change_username). The app says "twice"')
on conflict (key) do nothing;

-- One row per change: the name that was left, and when. It is the count for the limit too.
create table if not exists lore_private.old_usernames (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references public.users (id) on delete cascade,
  username   text not null,
  changed_at timestamptz not null default pg_catalog.now()
);
create index if not exists old_usernames_folded_idx on lore_private.old_usernames (lower(btrim(username)));
create index if not exists old_usernames_user_idx on lore_private.old_usernames (user_id, changed_at desc);
alter table lore_private.old_usernames enable row level security;
revoke all on table lore_private.old_usernames from public, anon, authenticated;

comment on table lore_private.old_usernames is
  'Usernames people changed from, kept for them so links they shared still open their profile and nobody else can take the name. No client role can read it.';

-- One at a time per name, whoever asks: a change and a sign-up can't both be told it's free.
create or replace function lore_private.lock_username(p_username text)
returns void
language sql
volatile
set search_path = ''
as $$
  select pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('lore.username:' || pg_catalog.lower(pg_catalog.btrim(p_username)), 0));
$$;
revoke all on function lore_private.lock_username(text) from public, anon, authenticated;

create or replace function lore_private.username_kept_for_another(p_username text, p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from lore_private.old_usernames o
                 where pg_catalog.lower(pg_catalog.btrim(o.username)) = pg_catalog.lower(pg_catalog.btrim(p_username))
                   and o.user_id is distinct from p_user);
$$;
revoke all on function lore_private.username_kept_for_another(text, uuid) from public, anon, authenticated;

-- Sign-up writes public.users itself, after asking username_is_available. The same refusal as a name
-- somebody has (23505), which every version of the app reads as "taken".
create or replace function lore_private.users_username_kept()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform lore_private.lock_username(new.username);
  if lore_private.username_kept_for_another(new.username, new.id) then
    raise exception 'That username is taken.' using errcode = '23505';
  end if;
  return new;
end $$;
revoke all on function lore_private.users_username_kept() from public, anon, authenticated;

create or replace trigger users_username_kept before insert on public.users
  for each row execute function lore_private.users_username_kept();

-- As 20261222150000 left it, and a name kept for someone isn't free. Asked with a session, your own
-- old names are free to you; at sign-up there is no session.
create or replace function public.username_is_available(name text)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(btrim($1) ~ '^[A-Za-z0-9_.]+$', false)
     and not exists (
       select 1
       from public.users as u
       where lower(btrim(u.username)) = lower(btrim($1))
     )
     and not lore_private.username_kept_for_another($1, auth.uid());
$$;

create or replace function public.my_username()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with recent as (
    select o.changed_at from lore_private.old_usernames o
    where o.user_id = (select auth.uid()) and o.changed_at > pg_catalog.now() - interval '30 days'
  ), used as (
    select pg_catalog.count(*)::integer as n,
           lore_private.param('username_changes_per_30_days', 2)::integer as cap
    from recent
  )
  select pg_catalog.jsonb_build_object(
    'username', u.username,
    'changes_left', greatest(used.cap - used.n, 0),
    -- When enough of them are 30 days old for one to be left.
    'next_change_at', case when used.n >= used.cap and used.cap > 0 then
      (select r.changed_at + interval '30 days' from recent r
       order by r.changed_at desc offset used.cap - 1 limit 1) end)
  from public.users u cross join used
  where u.id = (select auth.uid());
$$;

create or replace function public.change_username(p_username text)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_old text;
  v_new text := pg_catalog.lower(pg_catalog.btrim(p_username));
  v_auto text;
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;
  -- One change at a time per person, so two at once can't both pass the count.
  select u.username into v_old from public.users u where u.id = v_uid for update;
  if not found then
    raise exception 'No profile.' using errcode = '42501';
  end if;

  if v_new is null or v_new !~ '^[a-z0-9_.]{3,20}$' then
    return 'invalid';
  end if;
  if v_new = v_old then
    return 'saved';
  end if;
  v_auto := v_old || case when pg_catalog.right(v_old, 1) in ('s', 'S') then '''' else '''s' end;
  if (select pg_catalog.count(*) from lore_private.old_usernames o
      where o.user_id = v_uid and o.changed_at > pg_catalog.now() - interval '30 days')
     >= lore_private.param('username_changes_per_30_days', 2) then
    return 'limit';
  end if;

  -- Both names, always in the same order, so two people swapping can't wait on each other.
  perform lore_private.lock_username(least(v_new, pg_catalog.lower(v_old)));
  perform lore_private.lock_username(greatest(v_new, pg_catalog.lower(v_old)));
  if exists (select 1 from public.users u
             where pg_catalog.lower(pg_catalog.btrim(u.username)) = v_new and u.id <> v_uid)
     or lore_private.username_kept_for_another(v_new, v_uid) then
    return 'taken';
  end if;

  begin
    update public.users u set username = v_new where u.id = v_uid;
  exception when unique_violation then
    return 'taken';
  end;
  insert into lore_private.old_usernames (user_id, username) values (v_uid, v_old);

  -- The titles Lore wrote (`autoTitle` in the app), and only those: "Noah's Friday night", "Jess' night night".
  update public.nights n
  set title = pg_catalog.upper(pg_catalog.left(v_new, 1)) || pg_catalog.substr(v_new, 2)
              || case when pg_catalog.right(v_new, 1) = 's' then '''' else '''s' end
              || pg_catalog.substr(n.title, pg_catalog.length(v_auto) + 1)
  where n.user_id = v_uid
    and pg_catalog.lower(n.title) in (
      select pg_catalog.lower(v_auto) || ' ' || d.day || ' night'
      from pg_catalog.unnest(array['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday',
                                   'sunday', 'night']) as d(day));
  return 'saved';
end
$$;

create or replace function public.profile_for_old_username(p_username text)
returns table (id uuid, username text, display_name text, avatar_url text)
language sql
stable
security definer
set search_path = ''
as $$
  select u.id, u.username, u.display_name, u.avatar_url
  from lore_private.old_usernames o
  join public.users u on u.id = o.user_id
  where (select auth.uid()) is not null
    and pg_catalog.lower(pg_catalog.btrim(o.username)) = pg_catalog.lower(pg_catalog.btrim(p_username))
    and not exists (select 1 from public.users now
                    where pg_catalog.lower(pg_catalog.btrim(now.username)) = pg_catalog.lower(pg_catalog.btrim(p_username)))
    and not lore_private.block_between(u.id, (select auth.uid()))
  limit 1;
$$;

revoke all on function public.my_username() from public, anon;
revoke all on function public.change_username(text) from public, anon;
revoke all on function public.profile_for_old_username(text) from public, anon;
grant execute on function public.my_username() to authenticated;
grant execute on function public.change_username(text) to authenticated;
grant execute on function public.profile_for_old_username(text) to authenticated;

-- Self-test (writes nothing; a failure undoes the whole file).
do $$
declare
  v_name text;
  v_fn oid;
begin
  foreach v_name in array array['public.my_username()', 'public.change_username(text)',
                                'public.profile_for_old_username(text)'] loop
    v_fn := to_regprocedure(v_name)::oid;
    if v_fn is null
       or not (select p.prosecdef from pg_proc p where p.oid = v_fn)
       or not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                      where p.oid = v_fn and c.setting in ('search_path=""', 'search_path=')) then
      raise exception 'Self-test: % should be there, SECURITY DEFINER, with an empty search_path', v_name;
    end if;
    if has_function_privilege('anon', v_fn, 'EXECUTE')
       or not has_function_privilege('authenticated', v_fn, 'EXECUTE') then
      raise exception 'Self-test: % grants are wrong (authenticated, never anon)', v_name;
    end if;
  end loop;
  if not has_function_privilege('anon', 'public.username_is_available(text)', 'EXECUTE') then
    raise exception 'Self-test: sign-up can''t ask username_is_available';
  end if;
  if has_column_privilege('authenticated', 'public.users', 'username', 'UPDATE') then
    raise exception 'Self-test: the app can update users.username directly, past every rule in this file. Nothing was changed.';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
