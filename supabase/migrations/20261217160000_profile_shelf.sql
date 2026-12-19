-- 20261217160000_profile_shelf.sql
--
-- Profile v2's shelf (Noah's mockups 4A, 4B, 4E and 5A, Dec 17, kept simple): your #1 night as a
-- small dated card ("#1 all time · Aug 2026") next to Lately. Its menu can hide it from your
-- profile; hidden means hidden for everyone who visits, and nothing says so.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as postgres, after his
-- OK. Until it is applied the app keeps "hide" on your phone only and shows no #1 card on anyone
-- else's profile (it treats the missing column and function as "nothing to show"). Lately needs
-- nothing from this file: it is built from nights the viewer can already read.
--
-- What it does
--   1. public.users gets one column: show_top_night boolean not null default true. The default
--      keeps every existing profile as it is.
--   2. Column grants: authenticated may select and update it. Row level security is not
--      changed: users_select_own and users_update_own already limit both to your own row (the
--      guard below stops the file if that is no longer true).
--   3. public.profile_shelf(p_user uuid): p_user's #1 night (id, title, date, stop count, first
--      area) when they show it and the caller may read it. SECURITY DEFINER (other people's
--      users rows are not readable directly), STABLE, search_path ''.
--      - No row when the caller isn't signed in, or either has blocked the other.
--      - The show_top_night column is the owner's own setting, so only the owner gets it. For
--        everyone else it is null, always: a visitor can't tell a hidden #1 from one they can't
--        read or from no ranked night at all.
--      - The #1 is the owner's best night by rank_index (ties by created_at, then id).
--      - It comes back only if show_top_night is on AND the caller may read that night
--        (lore_private.caller_can_read_night: the same rules as row level security on nights,
--        so private nights, private accounts and blocks all hide it). Otherwise its columns are
--        null: no card, no placeholder, and never a different night in its place.
--      EXECUTE for authenticated and service_role only.
--
-- One transaction: if the guard or anything after it fails, nothing changes. Safe to re-run.
--
-- Tests: supabase/tests/profile_shelf.sql, pgTAP. Run it on a local stack or a branch DB, never
-- live.

begin;

set local lock_timeout = '5s';

-- 0. Guard ---------------------------------------------------------------------------------
do $$
declare
  t text;
begin
  foreach t in array array['users', 'nights', 'stops'] loop
    if to_regclass('public.' || t) is null then
      raise exception 'public.% is missing. Apply the earlier migrations first. Nothing was changed.', t;
    end if;
  end loop;

  if not exists (select 1 from pg_attribute a
                 where a.attrelid = 'public.nights'::regclass
                   and a.attname = 'rank_index' and a.attnum > 0 and not a.attisdropped) then
    raise exception 'public.nights.rank_index is missing (20261208043000_rank_bucket_and_order.sql). Nothing was changed.';
  end if;

  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing (20261208091000_report_block.sql). Nothing was changed.';
  end if;

  if to_regprocedure('lore_private.caller_can_read_night(uuid)') is null then
    raise exception 'lore_private.caller_can_read_night is missing (20261213235415_engagement_core.sql). Nothing was changed.';
  end if;

  if not (select c.relrowsecurity from pg_class c where c.oid = 'public.users'::regclass) then
    raise exception 'Row level security is off on public.users. Nothing was changed.';
  end if;

  -- The one update policy: your own row, both before and after the change.
  if not exists (
    select 1 from pg_policies p
    where p.schemaname = 'public' and p.tablename = 'users' and p.policyname = 'users_update_own'
      and p.cmd = 'UPDATE' and p.permissive = 'PERMISSIVE'
      and replace(p.qual, ' ', '') in ('(id=(SELECTauth.uid()ASuid))', '(id=auth.uid())')
      and replace(p.with_check, ' ', '') in ('(id=(SELECTauth.uid()ASuid))', '(id=auth.uid())')
  ) then
    raise exception 'users_update_own on public.users is missing or no longer "id = auth.uid()". Nothing was changed.';
  end if;

  -- No other permissive policy may open more rows to an update or a select.
  if exists (
    select 1 from pg_policies p
    where p.schemaname = 'public' and p.tablename = 'users'
      and p.cmd in ('UPDATE', 'SELECT', 'ALL') and p.permissive = 'PERMISSIVE'
      and p.policyname not in ('users_update_own', 'users_select_own')
  ) then
    raise exception 'public.users has another permissive SELECT, UPDATE or ALL policy. Check it before granting show_top_night. Nothing was changed.';
  end if;
end $$;


-- 1. Column ---------------------------------------------------------------------------------
alter table public.users
  add column if not exists show_top_night boolean not null default true;

comment on column public.users.show_top_night is
  'Profile v2: show your #1 night on your profile. Off hides it from everyone who visits, silently.';


-- 2. Grants -----------------------------------------------------------------------------------
grant select (show_top_night) on public.users to authenticated;
grant update (show_top_night) on public.users to authenticated;


-- 3. profile_shelf ----------------------------------------------------------------------------
create or replace function public.profile_shelf(p_user uuid)
returns table (
  show_top_night boolean,
  top_night_id uuid,
  top_night_title text,
  top_night_date text,
  top_night_stops integer,
  top_night_area text
)
language sql
stable
security definer
set search_path = ''
as $$
  with me as (
    select auth.uid() as uid
  ),
  owner as (
    select u.id, u.show_top_night
    from public.users u
    cross join me
    where me.uid is not null
      and u.id = p_user
      and not lore_private.block_between(me.uid, u.id)
  ),
  best as (
    select n.id
    from public.nights n
    join owner o on o.id = n.user_id
    where o.show_top_night
      and n.rank_index is not null
    order by n.rank_index, n.created_at, n.id
    limit 1
  ),
  shown as (
    select b.id from best b where lore_private.caller_can_read_night(b.id)
  )
  -- The flag goes to the owner only; null for every visitor, so hiding stays silent.
  select case when o.id = (select me.uid from me) then o.show_top_night end,
         s.id,
         n.title::text,
         n.date::text,
         case when s.id is null then null
              else (select count(*)::integer from public.stops st where st.night_id = s.id) end,
         (select st.area::text
          from public.stops st
          where s.id is not null and st.night_id = s.id and nullif(btrim(st.area), '') is not null
          order by st.sort_order nulls last, st.created_at, st.id
          limit 1)
  from owner o
  left join shown s on true
  left join public.nights n on n.id = s.id;
$$;

comment on function public.profile_shelf(uuid) is
  'Profile v2 shelf: p_user''s #1 night when they show it and the caller may read it. show_top_night is '
  'null for everyone but p_user. No row when signed out or blocked either way. '
  'See 20261217160000_profile_shelf.sql.';

revoke all on function public.profile_shelf(uuid) from public, anon, authenticated;
grant execute on function public.profile_shelf(uuid) to authenticated, service_role;

commit;
