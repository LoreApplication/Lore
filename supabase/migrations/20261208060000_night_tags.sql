-- night_tags: Lore accounts tagged on a night, or on one stop of it.
--
-- NOT APPLIED. Nothing in the app or CI runs this file; apply it by hand in the
-- Supabase SQL editor. Every statement is safe to re-run, and it drops nothing.
--
-- What it does
--   * Creates public.night_tags, granted to authenticated only (never anon),
--     with RLS: only the night's owner inserts, updates and deletes tags, as
--     themselves; the owner, the tagged person, and people who follow the
--     owner can read them.
--   * Adds SELECT policies, under new names, on nights, stops and night_photos so
--     a tagged user can read the night they're tagged on, its stops and photos.
--
-- What it doesn't do
--   * Enable RLS on nights, stops or night_photos, drop or change any existing
--     policy, or revoke any existing grant. ben/rls-policies is the full security
--     migration for those tables.
--   * The tagged-user policies only take effect on a table once RLS is on for it.
--     Until then anyone with the table grant can already read it, so a tagged
--     user's read succeeds either way; once ben/rls-policies turns RLS on, these
--     policies keep it working. A tagged user still won't see the night in the
--     feed until fetchFeed asks for it (the feed branch owns that query).
--
-- night_id, tagged_user_id and tagged_by are a contract with ben/rls-policies.
-- Don't rename them. There is no status column: a tag exists or it doesn't.

create table if not exists public.night_tags (
  id uuid primary key default gen_random_uuid(),
  night_id uuid not null,
  tagged_user_id uuid not null,
  tagged_by uuid not null,
  stop_id uuid null,  -- null tags the whole night
  created_at timestamptz not null default now(),
  constraint night_tags_night_id_fkey
    foreign key (night_id) references public.nights (id) on delete cascade,
  -- The app embeds the tagged account through this constraint's name
  -- (users!night_tags_tagged_user_id_fkey), so keep it.
  constraint night_tags_tagged_user_id_fkey
    foreign key (tagged_user_id) references public.users (id) on delete cascade,
  constraint night_tags_tagged_by_fkey
    foreign key (tagged_by) references public.users (id) on delete cascade,
  constraint night_tags_stop_id_fkey
    foreign key (stop_id) references public.stops (id) on delete cascade,
  -- One tag per person per night per stop; the whole-night tag (null stop)
  -- counts once too. Needs Postgres 15+.
  constraint night_tags_one_per_person
    unique nulls not distinct (night_id, tagged_user_id, stop_id)
);

-- Lookups by night use the unique constraint's index (night_id first).
create index if not exists night_tags_tagged_user_id_idx on public.night_tags (tagged_user_id);
create index if not exists night_tags_tagged_by_idx on public.night_tags (tagged_by);
create index if not exists night_tags_stop_id_idx on public.night_tags (stop_id);

-- New tables aren't granted to authenticated by default in this project, so
-- without this every call fails with "permission denied" even though the
-- policies below allow it. The app only inserts and deletes tags; UPDATE is
-- granted like on every other table and is owner-only (night_tags_update).
-- Never anon.
grant select, insert, update, delete on public.night_tags to authenticated;
revoke all on public.night_tags from anon;

alter table public.night_tags enable row level security;

-- Policy helpers. SECURITY DEFINER so they read nights, stops, follows and
-- night_tags without going through those tables' own RLS, so no policy
-- recurses into another. Each answers yes or no about the caller only.

-- The caller owns the night, and the stop, if given, is one of its stops.
create or replace function public.night_tags_caller_owns_night(p_night_id uuid, p_stop_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select exists (
    select 1
    from public.nights n
    where n.id = p_night_id
      and n.user_id = auth.uid()
      and (p_stop_id is null
           or exists (select 1
                      from public.stops s
                      where s.id = p_stop_id
                        and s.night_id = n.id))
  );
$$;

-- The caller owns the night or follows its owner.
create or replace function public.night_tags_caller_can_view_night(p_night_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select exists (
    select 1
    from public.nights n
    where n.id = p_night_id
      and (n.user_id = auth.uid()
           or exists (select 1
                      from public.follows f
                      where f.follower_id = auth.uid()
                        and f.following_id = n.user_id))
  );
$$;

-- The caller is tagged on the night, on the whole night or on any stop.
create or replace function public.night_tags_caller_is_tagged(p_night_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select exists (
    select 1
    from public.night_tags t
    where t.night_id = p_night_id
      and t.tagged_user_id = auth.uid()
  );
$$;

-- service_role keeps execute: Noah's dashboard uses that role. Granting it here
-- also restores it if an earlier run revoked it (create or replace keeps grants).
revoke execute on function public.night_tags_caller_owns_night(uuid, uuid) from public, anon;
revoke execute on function public.night_tags_caller_can_view_night(uuid) from public, anon;
revoke execute on function public.night_tags_caller_is_tagged(uuid) from public, anon;
grant execute on function public.night_tags_caller_owns_night(uuid, uuid) to authenticated, service_role;
grant execute on function public.night_tags_caller_can_view_night(uuid) to authenticated, service_role;
grant execute on function public.night_tags_caller_is_tagged(uuid) to authenticated, service_role;

-- night_tags policies. Created only if missing, so re-running drops nothing.
do $$
begin
  -- Read: the night's owner, the tagged person, or anyone who follows the owner.
  if not exists (select 1 from pg_policies
                 where schemaname = 'public' and tablename = 'night_tags'
                   and policyname = 'night_tags_select') then
    create policy night_tags_select on public.night_tags
      for select to authenticated
      using (
        tagged_user_id = (select auth.uid())
        or public.night_tags_caller_can_view_night(night_id)
      );
  end if;

  -- Insert: only the night's owner, only as themselves. Nobody can tag
  -- themselves, or anyone else, onto someone else's night.
  if not exists (select 1 from pg_policies
                 where schemaname = 'public' and tablename = 'night_tags'
                   and policyname = 'night_tags_insert') then
    create policy night_tags_insert on public.night_tags
      for insert to authenticated
      with check (
        tagged_by = (select auth.uid())
        and public.night_tags_caller_owns_night(night_id, stop_id)
      );
  end if;

  -- Update: the same rule as insert, on the row before and after, so a tag
  -- can't be moved onto a night or a stop the caller doesn't own.
  if not exists (select 1 from pg_policies
                 where schemaname = 'public' and tablename = 'night_tags'
                   and policyname = 'night_tags_update') then
    create policy night_tags_update on public.night_tags
      for update to authenticated
      using (
        tagged_by = (select auth.uid())
        and public.night_tags_caller_owns_night(night_id, null)
      )
      with check (
        tagged_by = (select auth.uid())
        and public.night_tags_caller_owns_night(night_id, stop_id)
      );
  end if;

  -- Delete: the same rule as insert.
  if not exists (select 1 from pg_policies
                 where schemaname = 'public' and tablename = 'night_tags'
                   and policyname = 'night_tags_delete') then
    create policy night_tags_delete on public.night_tags
      for delete to authenticated
      using (
        tagged_by = (select auth.uid())
        and public.night_tags_caller_owns_night(night_id, null)
      );
  end if;
end
$$;

-- A tagged user can read the night, its stops and its photos. New policy names
-- only; no existing policy is dropped or changed, and RLS is not enabled here.
do $$
begin
  if not exists (select 1 from pg_policies
                 where schemaname = 'public' and tablename = 'nights'
                   and policyname = 'night_tags_select_nights') then
    create policy night_tags_select_nights on public.nights
      for select to authenticated
      using (public.night_tags_caller_is_tagged(id));
  end if;

  if not exists (select 1 from pg_policies
                 where schemaname = 'public' and tablename = 'stops'
                   and policyname = 'night_tags_select_stops') then
    create policy night_tags_select_stops on public.stops
      for select to authenticated
      using (public.night_tags_caller_is_tagged(night_id));
  end if;

  if not exists (select 1 from pg_policies
                 where schemaname = 'public' and tablename = 'night_photos'
                   and policyname = 'night_tags_select_night_photos') then
    create policy night_tags_select_night_photos on public.night_photos
      for select to authenticated
      using (public.night_tags_caller_is_tagged(night_id));
  end if;
end
$$;

-- Let PostgREST see the new table and its foreign keys straight away.
notify pgrst, 'reload schema';
