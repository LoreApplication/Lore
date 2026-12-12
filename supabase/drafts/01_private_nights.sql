-- DRAFT, not applied. Per-night privacy: "Just me" nights.
-- A private night stays in its owner's lists and rankings, but nobody else sees it:
-- not followers, not people tagged on it, not anonymous readers.
-- Mockup: Noah's canvas, "Private nights: just for me".

-- 1. The switch. Existing nights keep today's behavior ('friends').
alter table public.nights
  add column if not exists visibility text not null default 'friends'
  check (visibility in ('friends', 'private'));

-- 2. One helper for the child tables. SECURITY DEFINER so it can read the night row
--    whatever the caller's own access is; it only answers yes or no.
create or replace function lore_private.night_hidden_for(p_night_id uuid, p_uid uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.nights n
    where n.id = p_night_id
      and n.visibility = 'private'
      and n.user_id is distinct from p_uid
  )
$$;
revoke all on function lore_private.night_hidden_for(uuid, uuid) from public;
grant execute on function lore_private.night_hidden_for(uuid, uuid) to authenticated;
-- anon has no SELECT path to nights or their children today, so the child policies
-- below are for authenticated only.

-- 3. RESTRICTIVE policies: they narrow every existing SELECT policy, so a private night
--    disappears for others however they would have seen it (follow, tag, feed).
create policy private_nights_owner_only on public.nights
  as restrictive for select to anon, authenticated
  using (visibility <> 'private' or user_id = (select auth.uid()));

create policy private_nights_hide_stops on public.stops
  as restrictive for select to authenticated
  using (not lore_private.night_hidden_for(night_id, (select auth.uid())));

create policy private_nights_hide_tags on public.night_tags
  as restrictive for select to authenticated
  using (not lore_private.night_hidden_for(night_id, (select auth.uid())));

create policy private_nights_hide_photos on public.night_photos
  as restrictive for select to authenticated
  using (not lore_private.night_hidden_for(night_id, (select auth.uid())));

create policy private_nights_hide_likes on public.night_likes
  as restrictive for select to authenticated
  using (not lore_private.night_hidden_for(night_id, (select auth.uid())));

create policy private_nights_hide_comments on public.night_comments
  as restrictive for select to authenticated
  using (not lore_private.night_hidden_for(night_id, (select auth.uid())));

-- FOR BEN, before applying (things RLS above does not cover):
-- a) compare_night() is SECURITY DEFINER: add `and n.visibility <> 'private'` to the
--    non-owner rows, or a tagged friend's private night shows in the comparison.
-- b) push_webhooks: skip friend-post notifications when the new night is private.
-- c) Storage: night photo objects are read by path; confirm the bucket policy checks
--    night visibility too, or private-night photos stay readable by direct URL.
