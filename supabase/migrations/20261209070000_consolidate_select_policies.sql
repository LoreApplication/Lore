-- Merge duplicate permissive SELECT policies (Supabase performance advisor:
-- "multiple_permissive_policies"). Postgres evaluates every permissive policy for the
-- same role + command and ORs them, so one policy with USING ((A) OR (B)) grants exactly
-- the same rows as the two separate policies, evaluated once per row instead of twice.
--
-- Who can see what does NOT change:
--   * The permissive pairs were all `to authenticated` / `for select`; the merged ones are too.
--   * The RESTRICTIVE block-hiding policies from 20261208091000_report_block
--     (blocks_hide_nights, blocks_hide_stops, blocks_hide_night_photos) are untouched and
--     still AND on top.
--   * Verified read-only on Dec 9 2026 for all 12 auth users: the rows each user sees under
--     the current policies equal the rows matched by the merged expressions (+ the
--     restrictive ones). See the PR for the check.
--
-- Order: run AFTER 20261208091000_report_block. Safe to re-run (drop policy if exists).
-- Note: 20261208050000_rls_policies.sql and 20261208060000_night_tags.sql still create the
-- old split policies; if either is ever re-run, re-run this file after them.

-- nights: own night, or can_see_night (owner / follower / tagged), or tagged on it.
drop policy if exists nights_select_visible on public.nights;
drop policy if exists night_tags_select_nights on public.nights;
drop policy if exists nights_select on public.nights;
create policy nights_select on public.nights
  for select to authenticated
  using (
    (user_id = (select auth.uid()))
    or public.can_see_night(id)
    or public.night_tags_caller_is_tagged(id)
  );

-- stops: visible when their night is.
drop policy if exists stops_select_visible on public.stops;
drop policy if exists night_tags_select_stops on public.stops;
drop policy if exists stops_select on public.stops;
create policy stops_select on public.stops
  for select to authenticated
  using (
    public.can_see_night(night_id)
    or public.night_tags_caller_is_tagged(night_id)
  );

-- night_photos: visible when their night is.
drop policy if exists night_photos_select_visible on public.night_photos;
drop policy if exists night_tags_select_night_photos on public.night_photos;
drop policy if exists night_photos_select on public.night_photos;
create policy night_photos_select on public.night_photos
  for select to authenticated
  using (
    public.can_see_night(night_id)
    or public.night_tags_caller_is_tagged(night_id)
  );
