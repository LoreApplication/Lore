-- Bucket and rank order for nights and stops.
-- Apply in the Supabase SQL editor. The iOS app does not run this file.
-- rank_index and category_rank are 0-based, best first, for the night's owner.
-- category_rank is the stop's place among that user's stops in the same category.
-- sort_order remains the order of stops inside one night.

alter table public.nights add column if not exists bucket text;
alter table public.nights add column if not exists rank_index integer;
alter table public.stops add column if not exists bucket text;
alter table public.stops add column if not exists category_rank integer;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'nights_bucket_check') then
    alter table public.nights
      add constraint nights_bucket_check
      check (bucket is null or bucket in ('loved', 'fine', 'meh'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'stops_bucket_check') then
    alter table public.stops
      add constraint stops_bucket_check
      check (bucket is null or bucket in ('loved', 'fine', 'meh'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'nights_rank_index_check') then
    alter table public.nights
      add constraint nights_rank_index_check
      check (rank_index is null or rank_index >= 0);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'stops_category_rank_check') then
    alter table public.stops
      add constraint stops_category_rank_check
      check (category_rank is null or category_rank >= 0);
  end if;
end $$;

alter table public.nights enable row level security;
alter table public.stops enable row level security;

-- Writes are limited to the owner. Reads cover your nights and nights of
-- people you follow, which is what the feed requests. Each policy is
-- permissive, so it ORs with any policy that already exists. Re-running
-- this file only replaces policies with these names.

drop policy if exists nights_select_own_or_followed on public.nights;
create policy nights_select_own_or_followed on public.nights
  for select using (
    auth.uid() = user_id
    or exists (
      select 1 from public.follows f
      where f.follower_id = auth.uid()
        and f.following_id = nights.user_id
    )
  );

drop policy if exists nights_insert_own on public.nights;
create policy nights_insert_own on public.nights
  for insert with check (auth.uid() = user_id);

drop policy if exists nights_update_own on public.nights;
create policy nights_update_own on public.nights
  for update using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

drop policy if exists nights_delete_own on public.nights;
create policy nights_delete_own on public.nights
  for delete using (auth.uid() = user_id);

drop policy if exists stops_select_via_night on public.stops;
create policy stops_select_via_night on public.stops
  for select using (
    exists (
      select 1 from public.nights n
      where n.id = stops.night_id
        and (
          n.user_id = auth.uid()
          or exists (
            select 1 from public.follows f
            where f.follower_id = auth.uid()
              and f.following_id = n.user_id
          )
        )
    )
  );

drop policy if exists stops_insert_via_night on public.stops;
create policy stops_insert_via_night on public.stops
  for insert with check (
    exists (
      select 1 from public.nights n
      where n.id = night_id and n.user_id = auth.uid()
    )
  );

drop policy if exists stops_update_via_night on public.stops;
create policy stops_update_via_night on public.stops
  for update using (
    exists (
      select 1 from public.nights n
      where n.id = night_id and n.user_id = auth.uid()
    )
  ) with check (
    exists (
      select 1 from public.nights n
      where n.id = night_id and n.user_id = auth.uid()
    )
  );

drop policy if exists stops_delete_via_night on public.stops;
create policy stops_delete_via_night on public.stops
  for delete using (
    exists (
      select 1 from public.nights n
      where n.id = night_id and n.user_id = auth.uid()
    )
  );
