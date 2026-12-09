-- 20261208120000_friend_profiles.sql
--
-- Friend profiles, follow requests and private accounts (CB-36).
--
-- NOAH: NOT APPLIED. Nothing in the app or CI runs this file. The exact SQL to
-- paste is this whole file, top to bottom: paste it into the Supabase SQL
-- editor for project uuvmkntzriiwnrqbjdtg and run it as postgres (the
-- editor's default). The steps, the checks and a two-account test are in
-- docs/friend-profiles.md.
--
-- It is one transaction: if any statement fails, nothing changes. It is safe
-- to run again. The last thing it does is print a checklist; read every line
-- (see "Reading the checklist" in the doc). If it stops with "canceling
-- statement due to lock timeout", the database was busy for a moment: nothing
-- changed, run it again.
--
-- Apply order: PR #62 (db-review fixes) FIRST. This file stops with a clear
-- message if it has not been applied. Why: the follow check that came with
-- blocking refuses any follow written while someone else is signed in, which is
-- exactly what accepting a request does, so without #62 "Accept" and
-- "switch back to public" always fail. #62 keeps the block check and drops
-- only that identity check.
--
-- Block handling in this file (added in the "friend profiles fixes" PR):
--   * request_follow refuses when either person has blocked the other.
--   * friend_profile returns nothing when either person has blocked the other.
--   * Blocking someone also deletes any waiting follow request between the two.
--   * Accepting, or switching to public, skips anyone who is blocked either way
--     instead of failing the whole call.
--
-- Until this is applied the app still works: following is immediate for
-- everyone, as it is today, a friend's profile shows their name and photo
-- only, and the Private account switch says "Private accounts aren't switched
-- on yet."
--
-- What it creates
--   * users.is_private        false for everyone until they switch it on.
--   * public.follow_requests  one row per request that is still waiting. You
--                             can read the requests you sent and the ones sent
--                             to you, and delete either (cancel / decline).
--                             Nobody can insert one directly.
--   * request_follow(uuid)    what the Follow button calls. A public account is
--                             followed straight away, exactly as today. A
--                             private account gets a request instead.
--   * accept_follow_request(uuid)
--                             the private account says yes: the request turns
--                             into a real follow.
--   * set_account_private(boolean)
--                             the Private account switch. Switching back to
--                             public accepts every request still waiting.
--   * friend_profile(uuid)    name, photo, bio, taste tags and whether the
--                             account is private, for the profile page. Never
--                             phone, invite code or email.
--
-- How a private account is kept private
--   * A private account cannot be followed directly. A trigger on follows
--     refuses it; the only ways in are an accepted request, a request that was
--     waiting when the account went public again, and signing up with that
--     person's own invite code.                        (trigger on follows)
--   * RESTRICTIVE policies on nights, stops and night_photos hide a private
--     account's rows from everyone except the owner and the people who follow
--     them. Postgres ANDs a restrictive policy with every other policy on the
--     table, so these only narrow what the existing rules allow and can never
--     widen them. A public account's rows pass them untouched, so every read
--     that works today for a public account keeps working.
--   * Someone with a request still waiting has no follow, so they are in the
--     "everyone else" group: no nights, no stops, no photos.
--   * Being tagged on a private account's night does not open it. The tagged
--     person has to follow the account like anyone else.
--   * People who already follow an account when it goes private keep their
--     follow. There is no "remove a follower" yet.
--
-- What it does not do
--   * Drop or change any existing policy, revoke any existing grant, or switch
--     row level security on or off for a table this file did not create. The
--     only policies and triggers it drops are its own, by exact name, so a
--     re-run applies any edit made to them.
--   * Revoke anything from service_role. The dashboard uses that role, and
--     this file grants it the new table and functions explicitly.
--   * Grant the new table to anon.
--
-- Three things to know
--   * A policy only works on a table that has row level security ON. This file
--     does not switch it on for nights, stops or night_photos; that is
--     20261208050000_rls_policies.sql. While it is off on any of the three, the
--     checklist says "NOT ENFORCED" and set_account_private refuses to switch
--     an account to private, so the app never promises privacy the database
--     is not giving.
--   * 20261208050000_rls_policies.sql drops every policy on nights, stops and
--     night_photos when it runs, including the three from this file. If you
--     ever run that file after this one, run this file again straight after.
--     (The follows trigger is not a policy and survives either way.)
--   * While the night-photos bucket is public, anyone holding a photo's link
--     can open it, private account or not. That is the manual step in
--     docs/security-rls.md, not something this file changes.

begin;

-- Adding a column, a trigger or a rule needs a brief exclusive lock on the
-- table. If something else is holding it, give up after five seconds instead
-- of making the app wait behind this file. Nothing is changed; run it again.
set local lock_timeout = '5s';

-- 0. Preconditions ------------------------------------------------------------
do $$
declare
  t text;
  c text[];
begin
  foreach t in array array['users', 'follows', 'nights', 'stops', 'night_photos'] loop
    if to_regclass('public.' || t) is null then
      raise exception 'public.% is missing; this migration expects it', t;
    end if;
  end loop;

  foreach c slice 1 in array array[
    ['users', 'id'], ['nights', 'id'], ['nights', 'user_id'], ['stops', 'night_id'],
    ['night_photos', 'night_id'], ['follows', 'follower_id'], ['follows', 'following_id']
  ] loop
    if not exists (select 1 from pg_attribute a
                   where a.attrelid = to_regclass('public.' || c[1])
                     and a.attname = c[2]
                     and a.attnum > 0
                     and not a.attisdropped
                     and a.atttypid = 'uuid'::regtype) then
      raise exception 'public.%.% is missing or is not a uuid; the private-account rules expect a uuid', c[1], c[2];
    end if;
  end loop;

  -- The helpers below are SECURITY DEFINER: they read users, nights and
  -- follows as whoever runs this file, so that role must get past RLS.
  if not exists (select 1 from pg_roles where rolname = current_user and (rolsuper or rolbypassrls))
     and exists (select 1 from pg_tables
                 where schemaname = 'public'
                   and tablename in ('users', 'follows', 'nights')
                   and tableowner <> current_user) then
    raise exception 'Run this as postgres (the SQL editor''s default), not %', current_user;
  end if;

  -- Blocks (20261208091000_report_block.sql) must be live: this file calls
  -- lore_private.block_between and extends lore_private.blocks_remove_follows.
  if to_regprocedure('lore_private.block_between(uuid,uuid)') is null
     or to_regprocedure('lore_private.blocks_remove_follows()') is null then
    raise exception 'Apply 20261208091000_report_block.sql first (lore_private.block_between / blocks_remove_follows are missing)';
  end if;

  -- PR #62 must be applied first. Without it the follows block trigger refuses
  -- any follow written while another account is signed in, so
  -- accept_follow_request and set_account_private(false) would always fail.
  if exists (select 1
             from pg_proc p
             where p.oid = to_regprocedure('lore_private.follows_block_guard()')
               and pg_get_functiondef(p.oid) ~* 'follower_id\s+is\s+distinct\s+from') then
    raise exception 'Apply PR #62 (20261209050000_db_review_fixes.sql) first: lore_private.follows_block_guard still refuses follows written for someone else, which would make Accept fail. Nothing was changed.';
  end if;
end $$;


-- 1. users.is_private ----------------------------------------------------------
-- Everyone starts public, so nothing changes for anyone until they choose to.
alter table public.users
  add column if not exists is_private boolean not null default false;


-- 2. follow_requests -----------------------------------------------------------
-- A row is a request that is still waiting. Accepting it deletes the row and
-- writes the follow; declining or cancelling just deletes the row. The foreign
-- keys point at auth.users, not public.users, so the API sees no relationship
-- through this table, and the rows go when either account is deleted.
create table if not exists public.follow_requests (
  requester_id uuid not null,
  target_id uuid not null,
  created_at timestamptz not null default now(),
  constraint follow_requests_pkey primary key (requester_id, target_id),
  constraint follow_requests_requester_id_fkey
    foreign key (requester_id) references auth.users (id) on delete cascade,
  constraint follow_requests_target_id_fkey
    foreign key (target_id) references auth.users (id) on delete cascade,
  constraint follow_requests_not_self check (requester_id <> target_id)
);

-- "Who is asking to follow me", newest first. The primary key covers "who
-- have I asked".
create index if not exists follow_requests_target_id_idx
  on public.follow_requests (target_id, created_at desc);

-- New tables aren't granted to authenticated by default in this project, so
-- without these the app gets "permission denied" even though the policies
-- allow the call. Start the client roles from nothing so a re-run ends in the
-- same place, then grant back only what the app uses: read and delete. There
-- is no INSERT or UPDATE grant; request_follow writes the row. Never anon.
revoke all on table public.follow_requests from public, anon, authenticated;
grant select, delete on public.follow_requests to authenticated;

-- The dashboard connects as service_role.
grant all on table public.follow_requests to service_role;

alter table public.follow_requests enable row level security;

-- You see a request if you sent it or it was sent to you. Nobody else does.
drop policy if exists follow_requests_select_own on public.follow_requests;
create policy follow_requests_select_own on public.follow_requests
  for select to authenticated
  using (requester_id = (select auth.uid()) or target_id = (select auth.uid()));

-- Cancel one you sent, or decline one sent to you.
drop policy if exists follow_requests_delete_own on public.follow_requests;
create policy follow_requests_delete_own on public.follow_requests
  for delete to authenticated
  using (requester_id = (select auth.uid()) or target_id = (select auth.uid()));


-- 3. Yes/no helpers ------------------------------------------------------------
-- SECURITY DEFINER so they read users, nights and follows as the table owner,
-- whatever RLS those tables have now or get later, and so no policy here
-- depends on another table's policies. Each returns yes or no and nothing else.

-- Is this account private?
create or replace function public.friend_profiles_is_private(p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select exists (
    select 1
    from public.users u
    where u.id = p_user
      and u.is_private
  );
$$;

-- May the caller see this account's nights? No only when the account is
-- private, the caller is not its owner, and the caller does not follow it.
-- A public account, or an id that is not an account, is always yes: these
-- helpers only ever narrow what a private account shows.
create or replace function public.friend_profiles_can_view(p_owner uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select not exists (
    select 1
    from public.users u
    where u.id = p_owner
      and u.is_private
      and u.id is distinct from auth.uid()
      and not exists (select 1
                      from public.follows f
                      where f.follower_id = auth.uid()
                        and f.following_id = u.id)
  );
$$;

-- The same question for one night, for stops and photos, which carry a night
-- id and no owner.
create or replace function public.friend_profiles_can_view_night(p_night_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select not exists (
    select 1
    from public.nights n
    join public.users u on u.id = n.user_id
    where n.id = p_night_id
      and u.is_private
      and u.id is distinct from auth.uid()
      and not exists (select 1
                      from public.follows f
                      where f.follower_id = auth.uid()
                        and f.following_id = u.id)
  );
$$;

-- Is everything that keeps a private account private actually in place? Row
-- level security on for the three tables, this file's three rules on them,
-- and the follows trigger. set_account_private asks this before it lets
-- anyone switch to private.
create or replace function public.friend_profiles_enforced()
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce((select c.relrowsecurity from pg_class c where c.oid = 'public.nights'::regclass), false)
     and coalesce((select c.relrowsecurity from pg_class c where c.oid = 'public.stops'::regclass), false)
     and coalesce((select c.relrowsecurity from pg_class c where c.oid = 'public.night_photos'::regclass), false)
     and exists (select 1 from pg_policies p
                 where p.schemaname = 'public' and p.tablename = 'nights'
                   and p.policyname = 'private_accounts_hide_nights'
                   and p.permissive = 'RESTRICTIVE')
     and exists (select 1 from pg_policies p
                 where p.schemaname = 'public' and p.tablename = 'stops'
                   and p.policyname = 'private_accounts_hide_stops'
                   and p.permissive = 'RESTRICTIVE')
     and exists (select 1 from pg_policies p
                 where p.schemaname = 'public' and p.tablename = 'night_photos'
                   and p.policyname = 'private_accounts_hide_night_photos'
                   and p.permissive = 'RESTRICTIVE')
     and exists (select 1 from pg_trigger g
                 where g.tgrelid = 'public.follows'::regclass
                   and g.tgname = 'private_accounts_follow_gate'
                   and not g.tgisinternal
                   and g.tgenabled <> 'D');
$$;

-- Policies and the follows trigger run as the caller, so the caller needs
-- EXECUTE. can_view and can_view_night are granted to anon as well: the rules
-- in section 6 cover anon (the app's key works without signing in), and for
-- anon they answer "is this account public?" and nothing more. service_role
-- keeps EXECUTE on all of them for the dashboard.
revoke all on function public.friend_profiles_is_private(uuid) from public, anon;
revoke all on function public.friend_profiles_can_view(uuid) from public;
revoke all on function public.friend_profiles_can_view_night(uuid) from public;
revoke all on function public.friend_profiles_enforced() from public, anon;
grant execute on function public.friend_profiles_is_private(uuid) to authenticated, service_role;
grant execute on function public.friend_profiles_can_view(uuid) to anon, authenticated, service_role;
grant execute on function public.friend_profiles_can_view_night(uuid) to anon, authenticated, service_role;
grant execute on function public.friend_profiles_enforced() to authenticated, service_role;


-- 4. A private account cannot be followed directly --------------------------------
-- A trigger, not a policy, so it holds whether or not RLS is on for follows,
-- and so nothing that rebuilds the follows policies can drop it. 42501 is the
-- same code an RLS refusal uses.
--
-- SECURITY INVOKER on purpose: current_user is then the role that is writing
-- the follow. A write that comes straight from the app is "authenticated" (or
-- "anon"), and is refused for a private account. The functions in section 7,
-- and redeem_invite, are SECURITY DEFINER and write as the table owner, so
-- they pass; so do the dashboard and the SQL editor. That is how an accepted
-- request becomes a follow while a direct insert cannot.
--
-- It covers UPDATE too, so an existing follow cannot be repointed at a
-- private account. An update that leaves both ids alone passes.
create or replace function public.friend_profiles_follows_gate()
returns trigger
language plpgsql
security invoker
set search_path = pg_catalog, public
as $$
begin
  if current_user not in ('anon', 'authenticated') then
    return new;
  end if;

  if tg_op = 'UPDATE' then
    if new.follower_id is not distinct from old.follower_id
       and new.following_id is not distinct from old.following_id then
      return new;
    end if;
  end if;

  if public.friend_profiles_is_private(new.following_id) then
    raise exception 'This account is private. Send a follow request instead.'
      using errcode = '42501';
  end if;

  return new;
end $$;

revoke all on function public.friend_profiles_follows_gate() from public, anon, authenticated;

drop trigger if exists private_accounts_follow_gate on public.follows;
create trigger private_accounts_follow_gate
  before insert or update on public.follows
  for each row execute function public.friend_profiles_follows_gate();


-- 5. Only set_account_private changes is_private ---------------------------------
-- The switch has to go through set_account_private, which checks the rules
-- are in place and settles waiting requests. This refuses a direct write to
-- the column from the app's roles, whatever the users policies and grants
-- allow. It only fires when is_private is in the update, so saving a profile
-- (name, bio, taste tags, photo) never reaches it.
create or replace function public.friend_profiles_is_private_guard()
returns trigger
language plpgsql
security invoker
set search_path = pg_catalog, public
as $$
begin
  if current_user in ('anon', 'authenticated')
     and new.is_private is distinct from old.is_private then
    raise exception 'Use the Private account switch in the app to change this.'
      using errcode = '42501';
  end if;
  return new;
end $$;

revoke all on function public.friend_profiles_is_private_guard() from public, anon, authenticated;

drop trigger if exists private_accounts_is_private_guard on public.users;
create trigger private_accounts_is_private_guard
  before update of is_private on public.users
  for each row execute function public.friend_profiles_is_private_guard();


-- 6. A private account's nights, stops and photos are hidden ---------------------
-- RESTRICTIVE: ANDed with whatever else is on the table. Your own rows always
-- pass. A public account's rows always pass, so these change nothing for
-- anyone who has not switched to private. A private account's rows pass only
-- for the people who follow it.
--
-- They cover anon as well as authenticated, so a private account stays hidden
-- from the app's key used without signing in, should any older rule still let
-- that key read these tables.
drop policy if exists private_accounts_hide_nights on public.nights;
create policy private_accounts_hide_nights on public.nights
  as restrictive
  for select to anon, authenticated
  using (
    user_id = (select auth.uid())
    or public.friend_profiles_can_view(user_id)
  );

drop policy if exists private_accounts_hide_stops on public.stops;
create policy private_accounts_hide_stops on public.stops
  as restrictive
  for select to anon, authenticated
  using (public.friend_profiles_can_view_night(night_id));

drop policy if exists private_accounts_hide_night_photos on public.night_photos;
create policy private_accounts_hide_night_photos on public.night_photos
  as restrictive
  for select to anon, authenticated
  using (public.friend_profiles_can_view_night(night_id));

-- Photo files. Night photos live in Storage under <owner id>/<night id>/... .
-- This stops someone who is not a follower asking Storage for a signed link
-- to a private account's files. It narrows reads of the night-photos bucket
-- only; every other bucket, and your own folder, pass unchanged. Like every
-- Storage read rule, it does nothing while the bucket is public.
do $$
begin
  drop policy if exists lore_private_accounts_hide_night_photos on storage.objects;
  create policy lore_private_accounts_hide_night_photos on storage.objects
    as restrictive
    for select to anon, authenticated
    using (
      bucket_id <> 'night-photos'
      or (storage.foldername(name))[1] = (select auth.uid())::text
      or case
           when (storage.foldername(name))[1]
                ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
             then public.friend_profiles_can_view(((storage.foldername(name))[1])::uuid)
           else true
         end
    );
exception when insufficient_privilege then
  raise warning 'Could not add the Storage rule (%). The checklist will say so.', sqlerrm;
end $$;


-- 7. What the app calls -----------------------------------------------------------
-- SECURITY DEFINER, each one only ever acting for auth.uid().

-- The Follow button. Returns 'following' or 'requested'.
create or replace function public.request_follow(p_target uuid)
returns text
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $$
declare
  v_uid     uuid := auth.uid();
  v_private boolean;
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;

  if p_target is null or p_target = v_uid then
    raise exception 'You can''t follow this account.' using errcode = '22023';
  end if;

  select u.is_private into v_private
  from public.users u
  where u.id = p_target;

  if not found then
    raise exception 'That account is no longer there.' using errcode = 'P0002';
  end if;

  -- Either of you has blocked the other: no follow, no request.
  if lore_private.block_between(v_uid, p_target) then
    raise exception 'You can''t follow this account.' using errcode = '42501';
  end if;

  -- Already following: nothing to do, and no request should be left behind.
  if exists (select 1 from public.follows f
             where f.follower_id = v_uid and f.following_id = p_target) then
    delete from public.follow_requests r
    where r.requester_id = v_uid and r.target_id = p_target;
    return 'following';
  end if;

  if v_private then
    insert into public.follow_requests (requester_id, target_id)
    values (v_uid, p_target)
    on conflict (requester_id, target_id) do nothing;
    return 'requested';
  end if;

  -- A public account: the same follow the app has always written.
  insert into public.follows (follower_id, following_id)
  select v_uid, p_target
  where not exists (select 1 from public.follows f
                    where f.follower_id = v_uid and f.following_id = p_target)
  on conflict do nothing;

  delete from public.follow_requests r
  where r.requester_id = v_uid and r.target_id = p_target;

  return 'following';
end $$;

-- The private account says yes. True when there was a request to accept.
create or replace function public.accept_follow_request(p_requester uuid)
returns boolean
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

  delete from public.follow_requests r
  where r.requester_id = p_requester and r.target_id = v_uid;

  if not found then
    return false;
  end if;

  -- Blocked since they asked: the request is gone (deleted above), no follow.
  if lore_private.block_between(p_requester, v_uid) then
    return false;
  end if;

  insert into public.follows (follower_id, following_id)
  select p_requester, v_uid
  where not exists (select 1 from public.follows f
                    where f.follower_id = p_requester and f.following_id = v_uid)
  on conflict do nothing;

  return true;
end $$;

-- The Private account switch. Returns the new setting.
--   on   refused (SQLSTATE LORE2) unless the rules above are really in place.
--        People who already follow the account keep their follow.
--   off  every request still waiting becomes a follow, then the requests go.
create or replace function public.set_account_private(p_private boolean)
returns boolean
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

  if p_private is null then
    raise exception 'p_private must be true or false.' using errcode = '22004';
  end if;

  if p_private and not public.friend_profiles_enforced() then
    raise exception 'Private accounts aren''t switched on yet.' using errcode = 'LORE2';
  end if;

  update public.users u
  set is_private = p_private
  where u.id = v_uid;

  if not found then
    raise exception 'That account is no longer there.' using errcode = 'P0002';
  end if;

  if not p_private then
    insert into public.follows (follower_id, following_id)
    select r.requester_id, r.target_id
    from public.follow_requests r
    where r.target_id = v_uid
      and exists (select 1 from public.users u where u.id = r.requester_id)
      and not lore_private.block_between(r.requester_id, r.target_id)
      and not exists (select 1 from public.follows f
                      where f.follower_id = r.requester_id
                        and f.following_id = r.target_id)
    on conflict do nothing;

    delete from public.follow_requests r
    where r.target_id = v_uid;
  end if;

  return p_private;
end $$;

-- Blocking someone also removes any follow request waiting between the two of
-- you. Same function the blocks trigger already uses (20261208091000_report_block),
-- with the follow_requests delete added; owner and grants are kept by
-- create or replace.
create or replace function lore_private.blocks_remove_follows()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  delete from public.follows f
  where (f.follower_id = new.blocker_id and f.following_id = new.blocked_id)
     or (f.follower_id = new.blocked_id and f.following_id = new.blocker_id);

  delete from public.follow_requests r
  where (r.requester_id = new.blocker_id and r.target_id = new.blocked_id)
     or (r.requester_id = new.blocked_id and r.target_id = new.blocker_id);

  return null;
end $$;

-- One account, for the profile page: the same four public fields the
-- public_profiles view shows, plus bio, taste tags, whether the account is
-- private, and how the caller stands with it. Never phone, invite code or
-- email. A private account's name, photo, bio and taste tags are visible to
-- every signed-in person; its nights are not (section 6).
create or replace function public.friend_profile(p_user_id uuid)
returns table (
  id uuid,
  username text,
  display_name text,
  avatar_url text,
  bio text,
  taste_tags jsonb,
  is_private boolean,
  i_follow boolean,
  i_requested boolean,
  requested_me boolean
)
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select u.id,
         u.username::text,
         u.display_name::text,
         u.avatar_url::text,
         u.bio::text,
         coalesce(to_jsonb(u.taste_tags), '[]'::jsonb),
         u.is_private,
         exists (select 1 from public.follows f
                 where f.follower_id = auth.uid() and f.following_id = u.id),
         exists (select 1 from public.follow_requests r
                 where r.requester_id = auth.uid() and r.target_id = u.id),
         exists (select 1 from public.follow_requests r
                 where r.requester_id = u.id and r.target_id = auth.uid())
  from public.users u
  where auth.uid() is not null
    and u.id = p_user_id
    and not lore_private.block_between(auth.uid(), u.id);
$$;

-- Signed-in people only. service_role gets EXECUTE too, for the dashboard; it
-- has no auth.uid(), so each of these refuses it or returns nothing.
revoke all on function public.request_follow(uuid) from public, anon;
revoke all on function public.accept_follow_request(uuid) from public, anon;
revoke all on function public.set_account_private(boolean) from public, anon;
revoke all on function public.friend_profile(uuid) from public, anon;
grant execute on function public.request_follow(uuid) to authenticated, service_role;
grant execute on function public.accept_follow_request(uuid) to authenticated, service_role;
grant execute on function public.set_account_private(boolean) to authenticated, service_role;
grant execute on function public.friend_profile(uuid) to authenticated, service_role;


-- 8. Self-test ---------------------------------------------------------------------
-- Runs the new functions as a user id nobody has. Every statement in them runs
-- against the real tables and matches no rows, so nothing is written. An error
-- here stops the whole file and nothing is installed.
do $$
declare
  v_nobody uuid := gen_random_uuid();
  v_answer text;
begin
  perform set_config('request.jwt.claims',
                     json_build_object('sub', v_nobody, 'role', 'authenticated')::text, true);

  if auth.uid() is distinct from v_nobody then
    raise exception 'Self-test could not act as a test user (auth.uid() did not follow request.jwt.claims)';
  end if;

  if exists (select 1 from public.friend_profile(v_nobody)) then
    raise exception 'Self-test found a profile for a user id that does not exist';
  end if;

  if not public.friend_profiles_can_view(v_nobody)
     or not public.friend_profiles_can_view_night(v_nobody) then
    raise exception 'Self-test: an id that is not a private account was hidden';
  end if;

  if public.friend_profiles_is_private(v_nobody) then
    raise exception 'Self-test: an id that is not an account came back private';
  end if;

  if public.accept_follow_request(v_nobody) then
    raise exception 'Self-test accepted a request that does not exist';
  end if;

  begin
    v_answer := public.request_follow(gen_random_uuid());
    raise exception 'Self-test: request_follow answered "%" for an account that does not exist', v_answer;
  exception when no_data_found then
    null;  -- "That account is no longer there." is the right answer.
  end;

  begin
    v_answer := public.set_account_private(false)::text;
    raise exception 'Self-test: set_account_private answered "%" for an account that does not exist', v_answer;
  exception when no_data_found then
    null;
  end;

  perform set_config('request.jwt.claims', '', true);
end $$;


-- Let PostgREST see the new table, column and functions straight away.
notify pgrst, 'reload schema';

commit;


-- 9. The checklist -----------------------------------------------------------------
-- The SQL editor shows this as the result of the run. The same query is in
-- docs/friend-profiles.md to run on its own any time.
with rules(ord, tbl, pol, what) as (
  values
    (3, 'nights',       'private_accounts_hide_nights',       'A private account''s nights are hidden from non-followers'),
    (4, 'stops',        'private_accounts_hide_stops',        'A private account''s stops are hidden from non-followers'),
    (5, 'night_photos', 'private_accounts_hide_night_photos', 'A private account''s photos are hidden from non-followers')
)
select x."check", x.result
from (
  select 1 as ord, 'Private account setting (users.is_private)' as "check",
         case when exists (select 1 from information_schema.columns c
                           where c.table_schema = 'public' and c.table_name = 'users'
                             and c.column_name = 'is_private')
              then 'ok' else 'MISSING: run this file again' end as result
  union all
  select 2, 'Follow requests table',
         case when (select c.relrowsecurity from pg_class c where c.oid = to_regclass('public.follow_requests'))
              then 'ok' else 'MISSING: run this file again' end
  union all
  select r.ord, r.what,
         case
           when not exists (select 1 from pg_policies p
                            where p.schemaname = 'public' and p.tablename = r.tbl
                              and p.policyname = r.pol)
             then 'MISSING: run this file again'
           when not (select c.relrowsecurity from pg_class c where c.oid = to_regclass('public.' || r.tbl))
             then 'NOT ENFORCED: row level security is off on public.' || r.tbl
                  || '. Apply 20261208050000_rls_policies.sql, then run this file again.'
           else 'ok'
         end
  from rules r
  union all
  select 6, 'A private account can''t be followed without a request',
         case when exists (select 1 from pg_trigger g
                           where g.tgrelid = to_regclass('public.follows')
                             and g.tgname = 'private_accounts_follow_gate' and not g.tgisinternal)
              then 'ok' else 'MISSING: run this file again' end
  union all
  select 7, 'Only the Private account switch changes the setting',
         case when exists (select 1 from pg_trigger g
                           where g.tgrelid = to_regclass('public.users')
                             and g.tgname = 'private_accounts_is_private_guard' and not g.tgisinternal)
              then 'ok' else 'MISSING: run this file again' end
  union all
  select 8, 'A private account''s photo files can''t be signed by non-followers',
         case when exists (select 1 from pg_policies p
                           where p.schemaname = 'storage' and p.tablename = 'objects'
                             and p.policyname = 'lore_private_accounts_hide_night_photos')
              then 'ok' else 'MISSING: the Storage rule was not added. Tell Ben.' end
  union all
  select 9, 'People can switch their account to private',
         case when public.friend_profiles_enforced()
              then 'ok'
              else 'NOT YET: the switch answers "Private accounts aren''t switched on yet." until lines 3 to 6 all say ok.' end
  union all
  select 11, 'Blocking someone also cancels waiting follow requests',
         case when exists (select 1 from pg_proc p
                           where p.oid = to_regprocedure('lore_private.blocks_remove_follows()')
                             and pg_get_functiondef(p.oid) ilike '%follow_requests%')
              then 'ok' else 'MISSING: run this file again' end
  union all
  select 10, 'Night photo links',
         case when coalesce((select b.public from storage.buckets b where b.id = 'night-photos'), false)
              then 'NOTE: the night-photos bucket is public, so anyone holding a photo''s link can open it, private account or not. See "make night photos private" in docs/security-rls.md.'
              else 'ok' end
) x
order by x.ord;
