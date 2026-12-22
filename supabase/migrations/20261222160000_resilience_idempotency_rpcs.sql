-- resilience_idempotency_rpcs: four writes that are safe to send twice.
--
-- NOT APPLIED. Ben applies it by hand, after every earlier file in supabase/migrations. The app
-- works without it (each call falls back to the old one), and builds already out keep working
-- with it.
--
-- On a bad connection a write can land while its reply is lost, so the app sends it again.
--
-- 1. public.set_reaction(p_night_id, p_kind) returns text: your reaction on a night, null to take
--    it back. A change used to be a DELETE then an INSERT from the app; a drop between the two
--    lost the old reaction. Here both happen or neither does. SECURITY INVOKER: every
--    night_likes policy, grant and trigger decides, as for the two calls. The same reaction again
--    writes nothing. Returns the reaction you have now.
--
-- 2. night_comments.client_id: an id the app makes for each comment, kept over retries.
--    unique (user_id, client_id), so the same comment sent twice is one row (the app posts with
--    on_conflict=user_id,client_id and ignore-duplicates). Null for old builds, and nulls never
--    clash. It's a random id: it says nothing about anyone.
--
-- 3. public.accept_follow(p_requester) returns boolean: accept_follow_request, but true when they
--    already follow you, so an accept whose reply was lost doesn't come back as "They took back
--    their request". It calls accept_follow_request (not replaced here), and never follows anyone itself.
--
-- 4. One Rank it too copy of a night per person.
--      public.save_ranked_copy(...) returns (night_id, created): saves your copy of a night you
--        were tagged on, or, if you already have one, hands that one back and writes nothing.
--        SECURITY INVOKER.
--      trigger nights_tagged_from_once: for builds that insert the copy themselves, a second copy
--        is kept but not linked (tagged_from_night_id null), as nights_tagged_from_guard does.
--        A signed-in insert that waits on the same lock, so two at once can't both link.
--    No unique index: copies made before this file may be doubled, and those stay as they are.
--
-- Additive: one nullable column and its unique constraint, three functions, one trigger. No row is
-- changed. Safe to re-run.
--
-- Rollback:
--   drop trigger if exists nights_tagged_from_once on public.nights;
--   drop function if exists lore_private.nights_tagged_from_once();
--   drop function if exists public.save_ranked_copy(uuid, uuid, text, text, text, double precision, text, integer);
--   drop function if exists public.accept_follow(uuid);
--   drop function if exists public.set_reaction(uuid, text);
--   (night_comments.client_id can stay; it's nullable.)

begin;

set local lock_timeout = '5s';

do $$
begin
  if to_regclass('public.night_likes') is null or to_regclass('public.night_comments') is null
     or to_regclass('public.nights') is null or to_regclass('public.follows') is null then
    raise exception 'night_likes, night_comments, nights or follows is missing. Nothing was changed.';
  end if;
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'night_likes' and column_name = 'kind') then
    raise exception 'night_likes.kind is missing. Apply 20261219200000_hall_of_fame_reactions.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('public.accept_follow_request(uuid)') is null then
    raise exception 'accept_follow_request is missing. Apply 20261208120000_friend_profiles.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing. Apply 20261208091000_report_block.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.nights_tagged_from_guard()') is null then
    raise exception 'nights_tagged_from_guard is missing. Apply 20261217230000_privacy_audit_fixes.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. A reaction, changed in one go --------------------------------------------------------
create or replace function public.set_reaction(p_night_id uuid, p_kind text)
returns text
language plpgsql
volatile
security invoker
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;

  -- One change per person and night at a time (a double tap, or a retry beside the first try).
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('lore.reaction:' || v_uid::text || ':' || p_night_id::text, 0));

  if p_kind is null then
    delete from public.night_likes l where l.night_id = p_night_id and l.user_id = v_uid;
    return null;
  end if;

  if exists (select 1 from public.night_likes l
             where l.night_id = p_night_id and l.user_id = v_uid and l.kind = p_kind) then
    return p_kind;   -- sent again after a reply that never arrived
  end if;

  -- If the insert is refused, the delete goes back too: the old reaction stays.
  delete from public.night_likes l where l.night_id = p_night_id and l.user_id = v_uid;
  insert into public.night_likes (night_id, user_id, kind) values (p_night_id, v_uid, p_kind);
  return p_kind;
end $$;

revoke all on function public.set_reaction(uuid, text) from public, anon;
grant execute on function public.set_reaction(uuid, text) to authenticated, service_role;


-- 2. A comment's own id, made by the app --------------------------------------------------
alter table public.night_comments add column if not exists client_id uuid null;

do $$
begin
  if not exists (select 1 from pg_catalog.pg_constraint c
                 where c.conrelid = 'public.night_comments'::regclass
                   and c.conname = 'night_comments_client_id_once') then
    alter table public.night_comments
      add constraint night_comments_client_id_once unique (user_id, client_id);
  end if;
end $$;

grant insert (client_id) on public.night_comments to authenticated;

comment on column public.night_comments.client_id is
  'Random id the app made for this comment, the same on every retry. Null from builds before it.';


-- 3. Accepting a follow request, twice ----------------------------------------------------
create or replace function public.accept_follow(p_requester uuid)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;
  if public.accept_follow_request(p_requester) then
    return true;
  end if;
  -- No request waiting. Fine if they follow you already: an accept that landed before.
  return exists (select 1 from public.follows f
                 where f.follower_id = p_requester and f.following_id = v_uid)
     and not lore_private.block_between(p_requester, v_uid);
end $$;

revoke all on function public.accept_follow(uuid) from public, anon;
grant execute on function public.accept_follow(uuid) to authenticated, service_role;


-- 4. One Rank it too copy per night -------------------------------------------------------
create or replace function public.save_ranked_copy(
  p_id uuid,
  p_source uuid,
  p_title text,
  p_person text,
  p_date text,
  p_score double precision default null,
  p_bucket text default null,
  p_rank_index integer default null)
returns table (night_id uuid, created boolean)
language plpgsql
volatile
security invoker
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_id uuid;
begin
  if v_uid is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;
  if p_id is null or p_source is null then
    raise exception 'save_ranked_copy: a night id and the night it copies are needed' using errcode = '22023';
  end if;

  -- The same lock as nights_tagged_from_once.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('lore.ranked_copy:' || v_uid::text || ':' || p_source::text, 0));

  -- This very save, landed before. Its row stays as it is; the app brings it up to date.
  if exists (select 1 from public.nights n where n.id = p_id and n.user_id = v_uid) then
    return query select p_id, false;
    return;
  end if;

  select n.id into v_id
  from public.nights n
  where n.user_id = v_uid and n.tagged_from_night_id = p_source
  order by n.created_at, n.id
  limit 1;
  if v_id is not null then
    return query select v_id, false;
    return;
  end if;

  insert into public.nights (id, user_id, title, person, date, score, bucket, rank_index, tagged_from_night_id)
  values (p_id, v_uid, p_title, p_person, p_date, p_score, p_bucket, p_rank_index, p_source);
  return query select p_id, true;
end $$;

revoke all on function public.save_ranked_copy(uuid, uuid, text, text, text, double precision, text, integer) from public, anon;
grant execute on function public.save_ranked_copy(uuid, uuid, text, text, text, double precision, text, integer) to authenticated, service_role;

create or replace function lore_private.nights_tagged_from_once()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- As in nights_tagged_from_guard: only the app's roles. It ran first, and may have cleared the link.
  if new.tagged_from_night_id is null
     or coalesce(pg_catalog.current_setting('role', true), 'none') not in ('authenticated', 'anon') then
    return new;
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('lore.ranked_copy:' || new.user_id::text || ':' || new.tagged_from_night_id::text, 0));

  if exists (select 1 from public.nights n
             where n.user_id = new.user_id
               and n.tagged_from_night_id = new.tagged_from_night_id
               and n.id <> new.id) then
    new.tagged_from_night_id := null;   -- the night is kept, the second link isn't
  end if;
  return new;
end $$;

revoke all on function lore_private.nights_tagged_from_once() from public, anon, authenticated;

-- Named to sort after nights_tagged_from_guard (BEFORE triggers fire in name order). Inserts
-- only: rejoin_night links an existing night with an UPDATE, and that is one night, not a new copy.
drop trigger if exists nights_tagged_from_once on public.nights;
create trigger nights_tagged_from_once
  before insert on public.nights
  for each row
  when (new.tagged_from_night_id is not null)
  execute function lore_private.nights_tagged_from_once();


-- Self-tests ------------------------------------------------------------------------------
do $$
begin
  if has_function_privilege('anon', 'public.set_reaction(uuid, text)', 'execute')
     or has_function_privilege('anon', 'public.accept_follow(uuid)', 'execute')
     or has_function_privilege('anon', 'public.save_ranked_copy(uuid, uuid, text, text, text, double precision, text, integer)', 'execute') then
    raise exception 'Self-test: a signed-out caller can run one of the new functions';
  end if;
  if not has_column_privilege('authenticated', 'public.night_comments', 'client_id', 'insert') then
    raise exception 'Self-test: the app can''t write night_comments.client_id';
  end if;
  if not exists (select 1 from pg_catalog.pg_trigger t
                 where t.tgrelid = 'public.nights'::regclass and t.tgname = 'nights_tagged_from_once'
                   and t.tgenabled <> 'D') then
    raise exception 'Self-test: the nights_tagged_from_once trigger is missing or disabled';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
