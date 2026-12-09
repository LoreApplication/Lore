-- DB review fixes, Dec 9 2026. See docs/db-review-2026-12-09.md.
-- Draft for Ben to review and apply. Nothing here drops data or loosens any
-- RLS policy.

-- 1. match_contacts: leave out accounts on either side of a block --------------
-- Find Friends → contacts used to return accounts that had blocked the caller,
-- or that the caller had blocked, so a blocked person could still look up who
-- you are from your phone number. Same signature and grants. The only change
-- is the extra NOT block_between(...) filter.
create or replace function public.match_contacts(phones text[])
returns table(id uuid, username text, display_name text, avatar_url text)
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $function$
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
      and not lore_private.block_between(v_uid, u.id)
    limit 300;
end $function$;

-- 2. follows_block_guard: keep the block check, drop the "follower must be the
--    caller" check -------------------------------------------------------------
-- The identity check compares new.follower_id with auth.uid(). For writes
-- straight from the app, RLS already enforces exactly that
-- (follows_insert_own: follower_id = auth.uid()), and there is no UPDATE
-- policy. But it also fires inside SECURITY DEFINER functions that write a
-- follow on someone else's behalf, where auth.uid() is the *other* person:
--   * PR #43 accept_follow_request(p_requester): the private account (caller)
--     inserts (requester → caller). auth.uid() ≠ follower, so it raises
--     "You can't follow this account." Accepting a request always fails.
--   * PR #43 set_account_private(false): it turns pending requests into follows
--     and fails the same way if any request is pending.
-- Apply this before (or with) #43's migration. The block check is unchanged:
-- a follow between two accounts with a block in either direction is still
-- refused, including through accept_follow_request.
create or replace function lore_private.follows_block_guard()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
begin
  if lore_private.block_between(new.follower_id, new.following_id) then
    raise exception 'You can''t follow this account.' using errcode = '42501';
  end if;
  return new;
end $function$;

-- 3. Pin search_path on the two SECURITY DEFINER functions that only list
--    'public' -------------------------------------------------------------------
-- Hardening only. Both schema-qualify their tables, and PostgREST can't create
-- temp tables, so this isn't reachable today. It matches every other function.
alter function public.night_photo_target_is_mine(uuid, uuid) set search_path = pg_catalog, public;
alter function public.username_is_available(text) set search_path = pg_catalog, public;
