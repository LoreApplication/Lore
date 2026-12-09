grant update (name, category, subtype, area, highlight, sort_order, time_minutes, bucket, category_rank)
  on public.stops to authenticated;
grant delete on public.stops to authenticated;

drop policy if exists stops_update_own_night on public.stops;
create policy stops_update_own_night on public.stops
  for update to authenticated
  using (exists (select 1 from public.nights n
                 where n.id = stops.night_id and n.user_id = (select auth.uid())))
  with check (exists (select 1 from public.nights n
                      where n.id = stops.night_id and n.user_id = (select auth.uid())));

drop policy if exists stops_delete_own_night on public.stops;
create policy stops_delete_own_night on public.stops
  for delete to authenticated
  using (exists (select 1 from public.nights n
                 where n.id = stops.night_id and n.user_id = (select auth.uid())));

notify pgrst, 'reload schema';
