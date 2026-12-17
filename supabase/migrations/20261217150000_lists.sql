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
--
-- Limits, so one account can't grow a table without end: 50 lists per user, 500 items per list,
-- list names 1-60 characters. The app checks the same numbers first (LoreCore UserLists).
-- This file only creates its own objects. It drops nothing.

create table public.lists (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.users (id) on delete cascade,
  name text not null,
  created_at timestamptz not null default now(),
  constraint lists_name_length check (char_length(btrim(name)) between 1 and 60)
);

create index lists_user_id_idx on public.lists (user_id);

-- One list per name for each user, using the app's matching key: whitespace collapsed, trimmed,
-- lowercased ("Next  bar crawl" and "next bar crawl" are the same list).
create unique index lists_user_name_key
  on public.lists (user_id, lower(btrim(regexp_replace(name, '\s+', ' ', 'g'))));

create table public.list_items (
  id uuid primary key default gen_random_uuid(),
  list_id uuid not null references public.lists (id) on delete cascade,
  user_id uuid not null references public.users (id) on delete cascade,
  place_name text not null,
  place_id text null,
  lat double precision null,
  lng double precision null,
  source_night_id text null,
  created_at timestamptz not null default now(),
  constraint list_items_place_name_length check (char_length(btrim(place_name)) between 1 and 200)
);

create index list_items_list_id_idx on public.list_items (list_id);
create index list_items_user_id_idx on public.list_items (user_id);

-- A place is on a list once, by normalized name; a whole night is on a list once, by night id.
-- Same shape as want_to_do_dedupe.
create unique index list_items_list_place_key
  on public.list_items (list_id, lower(btrim(regexp_replace(place_name, '\s+', ' ', 'g'))))
  where source_night_id is null;
create unique index list_items_list_night_key
  on public.list_items (list_id, source_night_id)
  where source_night_id is not null;

-- The size limits. security invoker (the default), so they count only rows the caller can see,
-- which for an owner-only table is the caller's own.
create function public.lists_enforce_limits() returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if tg_table_name = 'lists' then
    if (select count(*) from public.lists where user_id = new.user_id) >= 50 then
      raise exception 'You can keep up to 50 lists.' using errcode = '23514';
    end if;
  else
    if (select count(*) from public.list_items where list_id = new.list_id) >= 500 then
      raise exception 'A list can hold up to 500 places.' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;

create trigger lists_limit before insert on public.lists
  for each row execute function public.lists_enforce_limits();
create trigger list_items_limit before insert on public.list_items
  for each row execute function public.lists_enforce_limits();

alter table public.lists enable row level security;
alter table public.list_items enable row level security;

create policy lists_select_own on public.lists for select to authenticated
  using (auth.uid() = user_id);
create policy lists_insert_own on public.lists for insert to authenticated
  with check (auth.uid() = user_id);
create policy lists_update_own on public.lists for update to authenticated
  using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy lists_delete_own on public.lists for delete to authenticated
  using (auth.uid() = user_id);

-- An item must belong to the caller AND sit on one of the caller's own lists, so nobody can drop a
-- row onto someone else's list by guessing its id.
create policy list_items_select_own on public.list_items for select to authenticated
  using (auth.uid() = user_id);
create policy list_items_insert_own on public.list_items for insert to authenticated
  with check (auth.uid() = user_id
              and exists (select 1 from public.lists l where l.id = list_id and l.user_id = auth.uid()));
create policy list_items_update_own on public.list_items for update to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id
              and exists (select 1 from public.lists l where l.id = list_id and l.user_id = auth.uid()));
create policy list_items_delete_own on public.list_items for delete to authenticated
  using (auth.uid() = user_id);

-- A new table is not granted to authenticated by default. Supabase's default privileges can hand
-- every new table to anon, so take that back: RLS would already show anon nothing, this makes it
-- a permission error.
revoke all on public.lists from anon;
revoke all on public.list_items from anon;
grant select, insert, update, delete on public.lists to authenticated;
grant select, insert, update, delete on public.list_items to authenticated;
