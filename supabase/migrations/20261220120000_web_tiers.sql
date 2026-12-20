-- 20261220120000_web_tiers.sql
--
-- "Your web grows with you" (Ben and Noah's web tiers pick, Dec 19; LoreCore PeopleWebTiers.swift).
-- Your People web has four sizes by the people you've had 1+ nights with: Two of you, Your table,
-- Your orbit and Your sky. The app never shows a count or a level, and the web never steps back
-- down: the highest tier you've seen is kept here, so an unlock shows once, on any phone.
--
-- What it does
--   1. Three rows in public.algo_params, so the tier lines can be tuned without a release:
--        web_tier_2   2   Your table from this many people with 1+ nights together
--        web_tier_3   5   Your orbit (the first ring) from this many
--        web_tier_4  15   Your sky (all three rings) from this many
--      The app builds in the same values (WebTierThresholds.standard) and uses them until these
--      rows exist or when they can't be read. It keeps them in order (each after the one before).
--   2. public.users gets one column: web_tier_seen smallint, null until the first tier is kept,
--      1 to 4 otherwise. (The brief called it profiles.web_tier_seen; Lore's profile table is
--      public.users.) A trigger keeps it from ever going down: an update to a lower value (or to
--      null) keeps the old one.
--   3. Column grants: authenticated may select and update it. Row level security is not changed:
--      users_select_own and users_update_own already limit both to your own row (the guard below
--      stops the file if that is no longer true). Nobody else ever reads it.
--
-- Until this is applied the app keeps the mark on the phone only (UserDefaults) and treats the
-- missing column as "nothing kept yet". No new data type: it's a number the app works out from
-- nights you already logged.
--
-- NOT APPLIED. Needs Ben or Noah to apply it by hand in the Supabase SQL editor, as postgres,
-- after review. Nothing in the app or CI applies it to the live database. One transaction;
-- safe to re-run (insert ... on conflict do nothing keeps any value already tuned).
--
-- Tests: supabase/tests/web_tiers.sql, pgTAP. Run it on a local stack or a branch DB, never live.

begin;

set local lock_timeout = '5s';

-- 0. Guard ---------------------------------------------------------------------------------
do $$
begin
  if to_regclass('public.algo_params') is null then
    raise exception 'public.algo_params is missing. Apply 20261213235415_engagement_core.sql first. Nothing was changed.';
  end if;
  if to_regclass('public.users') is null then
    raise exception 'public.users is missing. Apply the earlier migrations first. Nothing was changed.';
  end if;

  if not (select c.relrowsecurity from pg_class c where c.oid = 'public.users'::regclass) then
    raise exception 'Row level security is off on public.users. Nothing was changed.';
  end if;

  if not exists (
    select 1 from pg_policies p
    where p.schemaname = 'public' and p.tablename = 'users' and p.policyname = 'users_update_own'
      and p.cmd = 'UPDATE' and p.permissive = 'PERMISSIVE'
      and replace(p.qual, ' ', '') in ('(id=(SELECTauth.uid()ASuid))', '(id=auth.uid())')
      and replace(p.with_check, ' ', '') in ('(id=(SELECTauth.uid()ASuid))', '(id=auth.uid())')
  ) then
    raise exception 'users_update_own on public.users is missing or no longer "id = auth.uid()". Nothing was changed.';
  end if;

  if exists (
    select 1 from pg_policies p
    where p.schemaname = 'public' and p.tablename = 'users'
      and p.cmd in ('UPDATE', 'SELECT', 'ALL') and p.permissive = 'PERMISSIVE'
      and p.policyname not in ('users_update_own', 'users_select_own')
  ) then
    raise exception 'public.users has another permissive SELECT, UPDATE or ALL policy. Check it before granting web_tier_seen. Nothing was changed.';
  end if;
end $$;


-- 1. Tier lines ------------------------------------------------------------------------------
insert into public.algo_params (key, value, later_value, note) values
  ('web_tier_2',  2,  2, 'People web: Your table from this many people with 1+ nights together'),
  ('web_tier_3',  5,  5, 'People web: Your orbit (the first ring) from this many people'),
  ('web_tier_4', 15, 15, 'People web: Your sky (all three rings) from this many people')
on conflict (key) do nothing;


-- 2. The highest tier seen ---------------------------------------------------------------------
alter table public.users
  add column if not exists web_tier_seen smallint;

do $$
begin
  if not exists (select 1 from pg_constraint
                 where conrelid = 'public.users'::regclass and conname = 'users_web_tier_seen_range') then
    alter table public.users
      add constraint users_web_tier_seen_range check (web_tier_seen is null or web_tier_seen between 1 and 4);
  end if;
end $$;

comment on column public.users.web_tier_seen is
  'People web: the highest tier (1 Two of you, 2 Your table, 3 Your orbit, 4 Your sky) this person has seen. Never goes down. Own row only.';

create or replace function public.users_web_tier_seen_keep_max()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.web_tier_seen is not null
     and (new.web_tier_seen is null or new.web_tier_seen < old.web_tier_seen) then
    new.web_tier_seen := old.web_tier_seen;
  end if;
  return new;
end $$;

revoke all on function public.users_web_tier_seen_keep_max() from public, anon, authenticated;

drop trigger if exists users_web_tier_seen_keep_max on public.users;
create trigger users_web_tier_seen_keep_max
  before update of web_tier_seen on public.users
  for each row execute function public.users_web_tier_seen_keep_max();


-- 3. Grants -----------------------------------------------------------------------------------
grant select (web_tier_seen) on public.users to authenticated;
grant update (web_tier_seen) on public.users to authenticated;

commit;
