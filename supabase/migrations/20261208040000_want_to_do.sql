-- want_to_do: the signed-in user's private list of places, or whole nights,
-- they want to try.
--
-- Noah applies this by hand in the Supabase SQL editor. It is not applied yet,
-- and nothing in the app or CI runs it.
--
-- One row is one saved place, or one saved whole night (not one row per stop).
-- A saved place uses the venue name as place_name. A saved whole night uses the
-- night title as place_name and sets source_night_id to that night's id.
--
-- source_night_id is text with no foreign key on purpose. Live nights.id is
-- uuid, but this column takes the id as text and must not fail if a non-uuid
-- id ever reaches it.
--
-- Owner-only RLS on every command: auth.uid() = user_id. Insert and update also
-- use with check, so nobody can write a row onto someone else's id.
-- This file grants select, insert, update, delete to authenticated only, not to
-- anon, and every policy is scoped to authenticated.
-- This file only creates its own objects. It drops nothing.

create table public.want_to_do (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.users (id) on delete cascade,
  place_name text not null,
  place_id text null,
  lat double precision null,
  lng double precision null,
  note text null,
  source_night_id text null,
  created_at timestamptz not null default now(),
  done_at timestamptz null
);

-- Every read and write is scoped to one user_id, by the app and by RLS.
create index want_to_do_user_id_idx on public.want_to_do (user_id);

-- At most one open row per name for each user, using the app's matching key:
-- whitespace collapsed, trimmed, lowercased. The app checks for an open row
-- before inserting, but two saves of the same name can both pass that check;
-- this index rejects the second insert and the app returns the existing row.
-- Done rows are outside the index, so a place that was done can be wanted again.
create unique index want_to_do_open_name_key
  on public.want_to_do (user_id, lower(btrim(regexp_replace(place_name, '\s+', ' ', 'g'))))
  where done_at is null;

alter table public.want_to_do enable row level security;

create policy want_to_do_select_own
  on public.want_to_do for select
  to authenticated
  using (auth.uid() = user_id);

create policy want_to_do_insert_own
  on public.want_to_do for insert
  to authenticated
  with check (auth.uid() = user_id);

create policy want_to_do_update_own
  on public.want_to_do for update
  to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

create policy want_to_do_delete_own
  on public.want_to_do for delete
  to authenticated
  using (auth.uid() = user_id);

-- The app's requests run as authenticated. A new table is not granted to it by
-- default, so without this every call fails with "permission denied" even
-- though the policies above allow it. Not granted to anon.
grant select, insert, update, delete on public.want_to_do to authenticated;
