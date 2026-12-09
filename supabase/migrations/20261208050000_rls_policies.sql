-- 20261208050000_rls_policies.sql
--
-- Row level security for Lore.
--
-- Paste into the Supabase SQL editor and run as postgres. It is idempotent:
-- running it again gives the same end state. Read docs/security-rls.md first,
-- and take the snapshot it describes. Old function bodies and old policies
-- are dropped here and cannot be recovered without that snapshot.
--
-- FRIEND TAGGING: public.night_tags does not exist today. The friend-tagging
-- work may create it later. can_see_night() looks for it on every call, but
-- the night_tags INSERT policy (section 9) is only created when this file runs
-- while the table exists. Re-run this whole file after night_tags is created.
--
-- Deliberately NOT in this file:
--   * making the night-photos bucket private (manual step in the doc)
--   * changing the feed's user_id filter (another branch)

begin;

-- 0. Preconditions ---------------------------------------------------------
-- The SECURITY DEFINER functions below read users, invites, nights and follows
-- without RLS. That only holds when their owner (whoever runs this file) owns
-- those tables or has BYPASSRLS, and FORCE ROW LEVEL SECURITY is off.
do $$
declare
  t text;
begin
  foreach t in array array['users', 'invites', 'follows', 'nights', 'stops', 'night_photos'] loop
    if to_regclass('public.' || t) is null then
      raise exception 'public.% is missing; this migration expects it', t;
    end if;
  end loop;

  if not exists (select 1 from pg_roles where rolname = current_user and (rolsuper or rolbypassrls))
     and exists (select 1 from pg_tables
                 where schemaname = 'public'
                   and tablename in ('users', 'invites', 'follows', 'nights')
                   and tableowner <> current_user) then
    raise exception 'Run this as the owner of the public tables (postgres in the SQL editor), not %', current_user;
  end if;

  if exists (select 1 from pg_class c
             where c.oid in ('public.users'::regclass, 'public.invites'::regclass,
                             'public.follows'::regclass, 'public.nights'::regclass)
               and c.relforcerowsecurity) then
    raise exception 'FORCE ROW LEVEL SECURITY is on for users, invites, follows or nights; the definer functions would be filtered too';
  end if;
end $$;


-- 1. RLS on every public table ---------------------------------------------
-- Tables this file does not name get RLS and no policies from us, so clients
-- can't read or write them (fail closed).
do $$
declare
  r record;
begin
  for r in select tablename from pg_tables where schemaname = 'public' loop
    begin
      execute format('alter table public.%I enable row level security', r.tablename);
    exception when insufficient_privilege then
      raise warning 'Could not enable RLS on public.% (not owner): %', r.tablename, sqlerrm;
    end;
  end loop;

  -- Existing policies on tables this file does not manage are left alone,
  -- but they may still open those tables. Say so.
  for r in
    select distinct tablename from pg_policies
    where schemaname = 'public'
      and tablename not in ('users', 'invites', 'follows', 'nights', 'stops', 'night_photos', 'night_tags')
  loop
    raise warning 'public.% has policies this migration does not manage; review them', r.tablename;
  end loop;
end $$;


-- 2. Drop every existing policy on the six app tables ----------------------
-- A leftover USING (true) policy would be OR'd with ours and cancel them.
-- The block rules from 20261208091000_report_block.sql are kept: they are
-- RESTRICTIVE, so they are ANDed with ours and can only hide more, never less.
-- Dropping them would quietly let blocked people see each other's nights again.
do $$
declare
  r record;
begin
  for r in
    select tablename, policyname from pg_policies
    where schemaname = 'public'
      and tablename in ('users', 'invites', 'follows', 'nights', 'stops', 'night_photos')
      and not (permissive = 'RESTRICTIVE' and policyname like 'blocks\_%')
  loop
    execute format('drop policy %I on public.%I', r.policyname, r.tablename);
  end loop;
end $$;


-- 3. Table privileges --------------------------------------------------------
-- Start from nothing for the client roles, then grant back only what the app
-- uses. service_role and postgres are not touched.
-- (REVOKE on a table also removes column-level grants, so re-runs start clean.)
revoke all on table
  public.users, public.invites, public.follows, public.nights, public.stops, public.night_photos
from public, anon, authenticated;

-- users: anon gets nothing. RLS limits authenticated to its own row.
grant select on public.users to authenticated;
grant insert (id, username, phone, invite_code) on public.users to authenticated;
grant update (display_name, bio, taste_tags, avatar_url) on public.users to authenticated;

grant select, insert, update on public.nights to authenticated;      -- no delete
grant select, insert on public.stops to authenticated;               -- no update/delete
grant select, insert on public.night_photos to authenticated;        -- no update/delete
grant select, insert, delete on public.follows to authenticated;
-- invites: no client privileges. redeem_invite() writes the row.


-- 4. can_see_night ------------------------------------------------------------
-- The one place that decides who may read a night. Policies on nights, stops,
-- night_photos and storage call it. It reads nights and follows itself (as the
-- table owner, so without RLS); no policy on nights subqueries nights.
create or replace function public.can_see_night(night_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_uid        uuid := auth.uid();
  v_owner      uuid;
  v_shape_ok   boolean;
  v_has_status boolean;
  v_tagged     boolean := false;
begin
  if v_uid is null or can_see_night.night_id is null then
    return false;
  end if;

  select n.user_id into v_owner
  from public.nights n
  where n.id = can_see_night.night_id;

  if v_owner is null then
    return false;
  end if;

  -- Your own night.
  if v_owner = v_uid then
    return true;
  end if;

  -- A night by someone you follow.
  if exists (select 1 from public.follows f
             where f.follower_id = v_uid and f.following_id = v_owner) then
    return true;
  end if;

  -- A night you were tagged on, if friend-tagging has created night_tags.
  if to_regclass('public.night_tags') is null then
    return false;
  end if;

  select count(*) filter (where c.column_name in ('night_id', 'tagged_user_id', 'tagged_by')) = 3,
         coalesce(bool_or(c.column_name = 'status'), false)
  into v_shape_ok, v_has_status
  from information_schema.columns c
  where c.table_schema = 'public' and c.table_name = 'night_tags';

  if not coalesce(v_shape_ok, false) then
    raise warning 'can_see_night: public.night_tags lacks night_id, tagged_user_id or tagged_by; tags ignored';
    return false;
  end if;

  -- Dynamic SQL inside an exception handler: a column of the wrong type or a
  -- status value that is not allowed must not break every read of nights.
  begin
    execute
      'select exists (select 1 from public.night_tags t where t.night_id = $1 and t.tagged_user_id = $2'
      || case when v_has_status then ' and t.status = ''accepted''' else '' end
      || ')'
    into v_tagged
    using can_see_night.night_id, v_uid;
  exception when others then
    raise warning 'can_see_night: night_tags check failed (%); tags ignored', sqlerrm;
    v_tagged := false;
  end;

  return coalesce(v_tagged, false);
end $$;

revoke all on function public.can_see_night(uuid) from public, anon, authenticated;
grant execute on function public.can_see_night(uuid) to authenticated;   -- policies run as the caller


-- 5. Policies on the six app tables -----------------------------------------
-- (All old policies were dropped in section 2.)

-- users: only your own row, which still includes phone and invite_code.
create policy users_select_own on public.users
  for select to authenticated
  using (id = (select auth.uid()));

create policy users_insert_own on public.users
  for insert to authenticated
  with check (id = (select auth.uid()));

create policy users_update_own on public.users
  for update to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

-- nights: read what can_see_night allows; write only your own; no delete.
create policy nights_select_visible on public.nights
  for select to authenticated
  using (user_id = (select auth.uid()) or public.can_see_night(id));

create policy nights_insert_own on public.nights
  for insert to authenticated
  with check (user_id = (select auth.uid()));

-- USING says the row was yours; WITH CHECK says it still is, so user_id
-- cannot be changed.
create policy nights_update_own on public.nights
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

-- stops: read with the night; insert only under your own night.
create policy stops_select_visible on public.stops
  for select to authenticated
  using (public.can_see_night(night_id));

create policy stops_insert_own_night on public.stops
  for insert to authenticated
  with check (exists (select 1 from public.nights n
                      where n.id = stops.night_id and n.user_id = (select auth.uid())));

-- night_photos: read with the night; insert only as yourself, on your night.
create policy night_photos_select_visible on public.night_photos
  for select to authenticated
  using (public.can_see_night(night_id));

create policy night_photos_insert_own_night on public.night_photos
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (select 1 from public.nights n
                where n.id = night_photos.night_id and n.user_id = (select auth.uid()))
  );

-- follows: you see and manage only the follows you made.
create policy follows_select_own on public.follows
  for select to authenticated
  using (follower_id = (select auth.uid()));

create policy follows_insert_own on public.follows
  for insert to authenticated
  with check (follower_id = (select auth.uid()) and follower_id <> following_id);

create policy follows_delete_own on public.follows
  for delete to authenticated
  using (follower_id = (select auth.uid()));

-- invites: no client policies.


-- 6. public_profiles view ----------------------------------------------------
-- The only way to see other users. Runs as the view owner (security_invoker
-- off) so it can read past users RLS, and exposes four harmless columns.
create or replace view public.public_profiles
  with (security_invoker = false, security_barrier = true)
as
  select u.id, u.username, u.display_name, u.avatar_url
  from public.users u;

alter view public.public_profiles set (security_invoker = false, security_barrier = true);

revoke all on public.public_profiles from public, anon, authenticated;
grant select on public.public_profiles to authenticated;


-- 7. RPC functions -------------------------------------------------------------
-- Remove every overload of the old and new names first. inviter_for_code is
-- revoked and dropped and not recreated: it handed anyone a user id.
do $$
declare
  r record;
begin
  for r in
    select p.proname, pg_get_function_identity_arguments(p.oid) as args
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in ('code_is_valid', 'inviter_for_code', 'redeem_invite',
                        'username_is_available', 'match_contacts')
  loop
    execute format('revoke all on function public.%I(%s) from public, anon, authenticated', r.proname, r.args);
    begin
      execute format('drop function public.%I(%s)', r.proname, r.args);
    exception when dependent_objects_still_exist then
      raise warning 'public.%(%) has dependents and was not dropped; it is revoked from public, anon and authenticated', r.proname, r.args;
    end;
  end loop;
end $$;

-- code_is_valid: yes/no only. Never returns who owns the code.
create or replace function public.code_is_valid(code text)
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  if code_is_valid.code is null or btrim(code_is_valid.code) = '' then
    return false;
  end if;
  return exists (select 1 from public.users u
                 where u.invite_code = upper(btrim(code_is_valid.code)));
exception when others then
  return false;
end $$;

revoke all on function public.code_is_valid(text) from public, anon, authenticated;
grant execute on function public.code_is_valid(text) to anon, authenticated;

-- username_is_available: replaces the anonymous read of users at signup.
create or replace function public.username_is_available(name text)
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  if username_is_available.name is null or btrim(username_is_available.name) = '' then
    return false;
  end if;
  return not exists (select 1 from public.users u
                     where u.username = username_is_available.name);
exception when others then
  return false;
end $$;

revoke all on function public.username_is_available(text) from public, anon, authenticated;
grant execute on function public.username_is_available(text) to anon, authenticated;

-- redeem_invite: called right after auth signup, before the profile insert.
-- Finds the inviter itself, records the invite, and makes the new user follow
-- the inviter (one direction). Returns false for a bad code or any error.
create or replace function public.redeem_invite(code text)
returns boolean
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $$
declare
  v_uid     uuid := auth.uid();
  v_code    text := upper(btrim(coalesce(redeem_invite.code, '')));
  v_inviter uuid;
begin
  if v_uid is null or v_code = '' then
    return false;
  end if;

  -- Already redeemed (a retried signup): nothing more to do.
  if exists (select 1 from public.invites i where i.invitee_id = v_uid) then
    return true;
  end if;

  select u.id into v_inviter
  from public.users u
  where u.invite_code = v_code and u.id <> v_uid
  limit 1;

  if v_inviter is null then
    return false;
  end if;

  insert into public.invites (invitee_id, inviter_id, code_used)
  values (v_uid, v_inviter, v_code);

  begin
    insert into public.follows (follower_id, following_id)
    select v_uid, v_inviter
    where not exists (select 1 from public.follows f
                      where f.follower_id = v_uid and f.following_id = v_inviter);
  exception
    when unique_violation then
      null;
    when foreign_key_violation then
      -- The profile row does not exist yet at this point in signup.
      raise warning 'redeem_invite: follow skipped (%); does follows.follower_id reference public.users?', sqlerrm;
  end;

  return true;
exception when others then
  raise warning 'redeem_invite failed: %', sqlerrm;
  return false;
end $$;

revoke all on function public.redeem_invite(text) from public, anon, authenticated;
grant execute on function public.redeem_invite(text) to authenticated;

-- match_contacts: exact phone matches, never returns the phone itself.
create or replace function public.match_contacts(phones text[])
returns table (id uuid, username text, display_name text, avatar_url text)
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
#variable_conflict use_column
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or match_contacts.phones is null then
    return;
  end if;

  return query
    with wanted as (
      select distinct w.p
      from unnest((match_contacts.phones)[1:300]) as w(p)
      where w.p is not null
        and length(regexp_replace(w.p, '[^0-9]', '', 'g')) >= 7
    )
    select u.id, u.username::text, u.display_name::text, u.avatar_url::text
    from public.users u
    join wanted on u.phone = wanted.p
    where u.id <> v_uid
    limit 300;
end $$;

revoke all on function public.match_contacts(text[]) from public, anon, authenticated;
grant execute on function public.match_contacts(text[]) to authenticated;


-- 8. Profile insert trigger ------------------------------------------------------
-- No profile without an invite row (redeem_invite must have run). The client's
-- invite_code is thrown away and replaced with a random 20-character code.
-- There is no LOREDEV exception: Debug dev-code signups fail from here on.
create or replace function public.users_require_invite()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_alphabet constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';  -- 32 symbols, no 0/O/1/I
  v_bytes bytea;
  v_code  text;
  v_i     int;
begin
  if not exists (select 1 from public.invites i where i.invitee_id = new.id) then
    raise exception 'No invite found for this account. Sign up again with a friend''s invite code.'
      using errcode = '42501';
  end if;

  loop
    -- 32 bytes from two v4 UUIDs (strong random). Bytes 6, 8, 22 and 24 carry
    -- the UUID version/variant bits, so skip them. 20 x 5 bits = 100 bits.
    v_bytes := decode(replace(gen_random_uuid()::text, '-', '')
                      || replace(gen_random_uuid()::text, '-', ''), 'hex');
    v_code := '';
    v_i := 0;
    while length(v_code) < 20 loop
      if v_i not in (6, 8, 22, 24) then
        v_code := v_code || substr(v_alphabet, (get_byte(v_bytes, v_i) % 32) + 1, 1);
      end if;
      v_i := v_i + 1;
    end loop;
    exit when not exists (select 1 from public.users u where u.invite_code = v_code);
  end loop;

  new.invite_code := v_code;
  return new;
end $$;

revoke all on function public.users_require_invite() from public, anon, authenticated;

drop trigger if exists users_require_invite on public.users;
create trigger users_require_invite
  before insert on public.users
  for each row execute function public.users_require_invite();


-- 9. night_tags (only if friend-tagging has created it) --------------------------
-- Re-run this file after night_tags exists. Adds one policy: only the night's
-- owner may tag, and only as themselves. Other night_tags policies are left
-- alone; RLS (section 1) keeps everything else closed.
do $$
declare
  v_shape_ok boolean;
begin
  if to_regclass('public.night_tags') is null then
    raise notice 'public.night_tags does not exist; skipping its policy. Re-run this file after it is created.';
    return;
  end if;

  select count(*) filter (where c.column_name in ('night_id', 'tagged_user_id', 'tagged_by')) = 3
  into v_shape_ok
  from information_schema.columns c
  where c.table_schema = 'public' and c.table_name = 'night_tags';

  if not coalesce(v_shape_ok, false) then
    raise warning 'public.night_tags lacks night_id, tagged_user_id or tagged_by; no tag policy created';
    return;
  end if;

  execute 'alter table public.night_tags enable row level security';
  execute 'drop policy if exists night_tags_insert_owner on public.night_tags';
  execute $p$
    create policy night_tags_insert_owner on public.night_tags
      for insert to authenticated
      with check (
        tagged_by = (select auth.uid())
        and exists (select 1 from public.nights n
                    where n.id = night_tags.night_id and n.user_id = (select auth.uid()))
      )
  $p$;
  execute 'grant insert on public.night_tags to authenticated';
exception when others then
  raise warning 'night_tags policy skipped: %', sqlerrm;
end $$;


-- 10. Storage -------------------------------------------------------------------
-- Uploads go to <user id>/... in both buckets. Clients may only write inside
-- their own first folder. Policies for other buckets are not dropped.
do $$
declare
  r         record;
  v_text    text;
  v_ours    boolean;  -- names avatars or night-photos
  v_blanket boolean;  -- no bucket_id test at all, so it covers every bucket
  v_open    boolean;  -- USING (true) or WITH CHECK (true)
  v_anon    boolean;  -- granted to anon/public with no auth.* test
begin
  for r in
    select policyname, cmd, roles, qual, with_check
    from pg_policies
    where schemaname = 'storage' and tablename = 'objects'
      and policyname not like 'lore\_%'
  loop
    v_text    := coalesce(r.qual, '') || ' ' || coalesce(r.with_check, '');
    v_ours    := v_text like '%''avatars''%' or v_text like '%''night-photos''%';
    v_blanket := v_text not like '%bucket_id%';
    v_open    := btrim(coalesce(r.qual, '')) = 'true' or btrim(coalesce(r.with_check, '')) = 'true';
    v_anon    := r.roles && array['anon', 'public']::name[]
                 and v_text !~ 'auth\.(uid|jwt|role)\(';

    if r.cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL') and (v_ours or v_blanket) and (v_open or v_anon) then
      execute format('drop policy %I on storage.objects', r.policyname);
      raise notice 'Dropped open storage write policy "%"', r.policyname;
    elsif r.cmd = 'SELECT' and v_text like '%''night-photos''%' and (v_open or v_anon) then
      -- An open read policy on night-photos would cancel the read rule below.
      execute format('drop policy %I on storage.objects', r.policyname);
      raise notice 'Dropped open night-photos read policy "%"', r.policyname;
    elsif r.cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL') and v_ours then
      raise warning 'Kept storage policy "%" on avatars/night-photos; check it does not allow writes outside the owner''s folder', r.policyname;
    elsif r.cmd = 'SELECT' and (v_text like '%''night-photos''%' or (v_blanket and v_open)) then
      raise warning 'Kept storage read policy "%"; it may let people read night-photos the rule below would hide', r.policyname;
    end if;
  end loop;
end $$;

drop policy if exists lore_avatars_insert_own on storage.objects;
create policy lore_avatars_insert_own on storage.objects
  for insert to authenticated
  with check (bucket_id = 'avatars'
              and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists lore_avatars_update_own on storage.objects;
create policy lore_avatars_update_own on storage.objects
  for update to authenticated
  using (bucket_id = 'avatars'
         and (storage.foldername(name))[1] = (select auth.uid())::text)
  with check (bucket_id = 'avatars'
              and (storage.foldername(name))[1] = (select auth.uid())::text);

-- Avatar uploads send x-upsert, and Storage needs SELECT on the object for an
-- upsert. Own folder only. Public avatar URLs do not use this policy.
drop policy if exists lore_avatars_select_own on storage.objects;
create policy lore_avatars_select_own on storage.objects
  for select to authenticated
  using (bucket_id = 'avatars'
         and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists lore_night_photos_insert_own on storage.objects;
create policy lore_night_photos_insert_own on storage.objects
  for insert to authenticated
  with check (bucket_id = 'night-photos'
              and (storage.foldername(name))[1] = (select auth.uid())::text);

-- Read: your own folder, or a night you can see when the second folder is a
-- night id. CASE keeps a non-uuid folder from ever reaching the ::uuid cast;
-- such files are readable only by the folder owner.
-- Has no effect while the bucket is public (see the doc's manual step).
drop policy if exists lore_night_photos_select on storage.objects;
create policy lore_night_photos_select on storage.objects
  for select to authenticated
  using (
    bucket_id = 'night-photos'
    and (
      (storage.foldername(name))[1] = (select auth.uid())::text
      or case
           when (storage.foldername(name))[2]
                ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
             then public.can_see_night(((storage.foldername(name))[2])::uuid)
           else false
         end
    )
  );


-- Tell PostgREST about the new view and functions.
notify pgrst, 'reload schema';

commit;
