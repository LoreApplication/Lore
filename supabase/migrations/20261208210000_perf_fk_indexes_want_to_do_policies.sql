-- APPLIED to uuvmkntzriiwnrqbjdtg on 2026-12-08.
-- Supabase performance advisor, Dec 8: index the foreign keys every feed,
-- night and delete-account query joins on, and evaluate auth.uid() once per
-- statement (not per row) in the want_to_do policies. No behavior change.
create index if not exists follows_following_id_idx on public.follows (following_id);
create index if not exists invites_invitee_id_idx on public.invites (invitee_id);
create index if not exists invites_inviter_id_idx on public.invites (inviter_id);
create index if not exists night_photos_night_id_idx on public.night_photos (night_id);
create index if not exists night_photos_user_id_idx on public.night_photos (user_id);
create index if not exists nights_user_id_idx on public.nights (user_id);
create index if not exists stops_night_id_idx on public.stops (night_id);

alter policy want_to_do_select_own on public.want_to_do
  using ((select auth.uid()) = user_id);
alter policy want_to_do_insert_own on public.want_to_do
  with check ((select auth.uid()) = user_id);
alter policy want_to_do_update_own on public.want_to_do
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);
alter policy want_to_do_delete_own on public.want_to_do
  using ((select auth.uid()) = user_id);
