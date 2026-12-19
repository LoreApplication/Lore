-- lists and list_items: the signed-in user's own named lists of places ("Next bar crawl"),
-- for Lists v2 (behind LaunchFlags.listsV2, off by default).
--
-- DRAFT FOR BEN'S REVIEW. NOT APPLIED. Nothing in the app or CI runs this against a live database.
-- Ben applies migrations by hand; supabase/tests/lists.sql tests this file.
--
-- Private to the owner: every command is owner-only (auth.uid() = user_id). There is no sharing,
-- no friends' lists and no sponsored lists in this file. A list_items row says "this place is on
-- that list"; it is not a night and never shows on a feed, a profile or Explore.
--
-- A list item is a place (place_name, optional place_id and coordinates) or a whole night
-- (source_night_id, kept as text with no foreign key, like want_to_do, so a non-uuid id can never
-- make a save fail). The app only ever sends the signed-in user's id; the policies enforce it.
-- source_night_id is only a stored id and nothing here reads the night behind it. Any later
-- feature that resolves it must go through the nights policies or caller_can_read_night, because
-- a person can save the id of a night they cannot read.
--
-- Limits, so one account can't grow a table without end: 50 lists per user, 500 items per list,
-- list names 1-60 characters, place names 1-200. The app checks the same numbers first
-- (LoreCore UserLists). The item limit holds on UPDATE too: moving an item into a full list is
-- refused, so a list can't be grown past 500 by filling another list and moving the rows over.
--
-- This file only creates its own objects. The only drops are its own triggers and policies,
-- dropped just before they are created again, so a re-run ends in the same place.

create table if not exists public.lists (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.users (id) on delete cascade,
  name text not null,
  created_at timestamptz not null default now(),
  constraint lists_name_length check (char_length(btrim(name)) between 1 and 60)
);

-- One list per name for each user, using the app's matching key: whitespace collapsed, trimmed,
-- lowercased ("Next  bar crawl" and "next bar crawl" are the same list). Its leading column also
-- serves lookups by user_id, so there is no separate user_id index.
create unique index if not exists lists_user_name_key
  on public.lists (user_id, lower(btrim(regexp_replace(name, '\s+', ' ', 'g'))));

create table if not exists public.list_items (
  id uuid primary key default gen_random_uuid(),
  list_id uuid not null references public.lists (id) on delete cascade,
  user_id uuid not null references public.users (id) on delete cascade,
  place_name text not null,
  place_id text null,
  lat double precision null,
  lng double precision null,
  source_night_id text null,
  created_at timestamptz not null default now(),
  constraint list_items_place_name_length check (char_length(btrim(place_name)) between 1 and 200),
  constraint list_items_place_id_length check (place_id is null or char_length(place_id) <= 300),
  constraint list_items_source_night_id_length
    check (source_night_id is null or char_length(source_night_id) <= 100),
  constraint list_items_lat_range check (lat is null or lat between -90 and 90),
  constraint list_items_lng_range check (lng is null or lng between -180 and 180)
);

create index if not exists list_items_list_id_idx on public.list_items (list_id);
create index if not exists list_items_user_id_idx on public.list_items (user_id);

-- A place is on a list once, by normalized name; a whole night is on a list once, by night id.
-- Same shape as want_to_do_dedupe.
create unique index if not exists list_items_list_place_key
  on public.list_items (list_id, lower(btrim(regexp_replace(place_name, '\s+', ' ', 'g'))))
  where source_night_id is null;
create unique index if not exists list_items_list_night_key
  on public.list_items (list_id, source_night_id)
  where source_night_id is not null;


-- Table privileges --------------------------------------------------------------------------
-- Supabase's default privileges hand every new table in public to anon and authenticated with
-- ALL, which includes TRUNCATE (ignores RLS and wipes every user's rows), TRIGGER and REFERENCES.
-- Start the client roles from nothing so a re-run ends in the same place, then grant back only
-- the four commands the policies below govern. Never anon. Same pattern as report_block.sql and
-- friend_profiles.sql.
revoke all on table public.lists, public.list_items from public, anon, authenticated;
grant select, insert, update, delete on table public.lists, public.list_items to authenticated;

-- The dashboard connects as service_role.
grant all on table public.lists, public.list_items to service_role;

-- Both tables use uuid keys (gen_random_uuid), so there is no sequence to grant.


-- The size limits ---------------------------------------------------------------------------
-- SECURITY INVOKER on purpose (main's other trigger functions are DEFINER because they must reach
-- rows the caller can't see; this one must not). It counts only rows the caller can see, which
-- for an owner is every row on their own list: an item's user_id must be the caller and the list
-- must be the caller's (list_items_insert_own / _update_own). A list id that isn't the caller's
-- counts as empty, so the limit error can never tell anyone how full someone else's list is; RLS
-- then refuses that row anyway.
--
-- lists: fires on insert, and on an update that changes user_id (RLS already stops the app
-- doing that; this keeps service_role edits inside the limit too).
-- list_items: fires on insert, and on an update that changes list_id, so moving an item into a
-- full list fails the same way adding one does.
--
-- Concurrency: each check first takes a lock that every other check for the same user (lists) or
-- the same list (items) also takes, so two saves at once can't both see 49 or 499 and overshoot.
-- Rows changed earlier in the same statement are visible to the count, so a multi-row insert or
-- move is checked row by row.
create or replace function lore_private.lists_enforce_limits()
returns trigger
language plpgsql
security invoker
set search_path = pg_catalog, public
as $$
begin
  if tg_table_name = 'lists' then
    if tg_op = 'UPDATE' and new.user_id is not distinct from old.user_id then
      return new;
    end if;
    perform pg_advisory_xact_lock(hashtext('lore_private.lists_enforce_limits'),
                                  hashtext(new.user_id::text));
    if (select count(*) from public.lists l where l.user_id = new.user_id) >= 50 then
      raise exception 'You can keep up to 50 lists.' using errcode = '23514';
    end if;
  else
    if tg_op = 'UPDATE' and new.list_id is not distinct from old.list_id then
      return new;
    end if;
    -- NO KEY UPDATE serializes the checks on this list without blocking the FK checks
    -- (KEY SHARE) of other saves.
    perform 1 from public.lists l where l.id = new.list_id for no key update;
    if (select count(*) from public.list_items i where i.list_id = new.list_id) >= 500 then
      raise exception 'A list can hold up to 500 places.' using errcode = '23514';
    end if;
  end if;
  return new;
end $$;

-- Only ever run as a trigger. Firing a trigger doesn't check EXECUTE, so no client role needs it.
revoke all on function lore_private.lists_enforce_limits() from public, anon, authenticated;

drop trigger if exists lists_limit on public.lists;
create trigger lists_limit
  before insert or update of user_id on public.lists
  for each row execute function lore_private.lists_enforce_limits();

drop trigger if exists list_items_limit on public.list_items;
create trigger list_items_limit
  before insert or update of list_id on public.list_items
  for each row execute function lore_private.lists_enforce_limits();


-- Row level security ------------------------------------------------------------------------
alter table public.lists enable row level security;
alter table public.list_items enable row level security;

drop policy if exists lists_select_own on public.lists;
create policy lists_select_own on public.lists for select to authenticated
  using (user_id = (select auth.uid()));
drop policy if exists lists_insert_own on public.lists;
create policy lists_insert_own on public.lists for insert to authenticated
  with check (user_id = (select auth.uid()));
drop policy if exists lists_update_own on public.lists;
create policy lists_update_own on public.lists for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
drop policy if exists lists_delete_own on public.lists;
create policy lists_delete_own on public.lists for delete to authenticated
  using (user_id = (select auth.uid()));

-- An item must belong to the caller AND sit on one of the caller's own lists, so nobody can drop a
-- row onto someone else's list by guessing its id, or move one there.
drop policy if exists list_items_select_own on public.list_items;
create policy list_items_select_own on public.list_items for select to authenticated
  using (user_id = (select auth.uid()));
drop policy if exists list_items_insert_own on public.list_items;
create policy list_items_insert_own on public.list_items for insert to authenticated
  with check (user_id = (select auth.uid())
              and exists (select 1 from public.lists l
                          where l.id = list_id and l.user_id = (select auth.uid())));
drop policy if exists list_items_update_own on public.list_items;
create policy list_items_update_own on public.list_items for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid())
              and exists (select 1 from public.lists l
                          where l.id = list_id and l.user_id = (select auth.uid())));
drop policy if exists list_items_delete_own on public.list_items;
create policy list_items_delete_own on public.list_items for delete to authenticated
  using (user_id = (select auth.uid()));

notify pgrst, 'reload schema';
