-- 20261213210000_shared_night_contributions.sql
--
-- The shared night page: everyone tagged on a night adds their side of it.
--   * their photos (one grid on the night page, each labelled with who added it),
--   * a missing stop ("Added by Ben" on the route; nobody's own night or score changes),
--   * their lore line (one per person, shown as an attributed quote).
-- Plus the group verdict's one friendly nudge, and the daily digest that replaces a push per
-- contribution (Ben's pick, Dec 13).
--
-- NOT APPLIED. Ben's side applies it by hand, as postgres, after his OK. Nothing in the app or
-- CI runs this file. Safe to re-run: every object is created if missing or replaced. It drops
-- no table, column or existing policy, and changes no existing policy, grant or function. It adds
-- one policy on night_photos (blocks_hide_night_photo_authors, Dec 13 security fix).
--
-- Rules (the app's copy of them is LoreCore/SharedNightContributions.swift):
--   * Additive only. Nobody edits what someone else added. The night's owner can remove any
--     contribution on their night; an author can remove their own. Untagging someone hides what
--     they added (it isn't deleted, so tagging them again brings it back).
--   * Who can add: the night's owner and the people tagged on it (night_tags, any stop), minus
--     a block between the tagged person and whoever tagged them, or with the owner (the same
--     test compare_night uses). A missing stop and a contributed line are for tagged people;
--     the owner already edits their own night (and writes their own line on it, nights.lore_line,
--     claude/lore-line).
--   * Who can see: exactly who can read the night (lore_private.caller_can_read_night, #201):
--     the owner always; anyone else, tagged or a follower, only while the night is public, the
--     owner's account is visible to them and there is no block. Being tagged alone is not
--     enough. Contributions by someone blocked with the viewer are left out for that viewer,
--     and so are their photos in night_photos itself (blocks_hide_night_photo_authors).
--   * Adding needs that read check too: someone tagged who can't read the night adds nothing.
--   * Caps: 30 photos, 10 stops and one line per person per night.
--
-- Why functions and no new table policies: night_photos has a RESTRICTIVE insert guard on live
-- (night_photo_target_is_mine: the night must be the caller's), so no permissive policy can let
-- a tagged person add a photo row without loosening that guard for every client write. Each
-- function below checks the caller itself, runs as its owner, and does one narrow thing. The
-- three new tables get no grants to anon or authenticated at all: only these functions touch
-- them.
--
-- What it adds
--   1. Tables night_lines, night_stop_additions, verdict_nudges, verdict_nudge_mutes (RLS on, no
--      client grants) and lore_private.shared_night_digest_state.
--   2. Helpers in lore_private: shared_night_role, shared_night_name, shared_night_has_ranked.
--   3. Read:   shared_night_contributions(night)           -> jsonb
--   4. Writes: add_shared_night_photo(night, url)          -> photo id
--              set_shared_night_line(night, body)          -> line id (empty body removes yours)
--              add_shared_night_stop(night, name, area, time_minutes) -> id
--              remove_shared_night_contribution(kind, id)  -> removed?
--   5. Verdict nudge: send_verdict_nudge(night) -> how many were nudged; set_verdict_nudges_muted.
--      One nudge per person per night, ever (unique). Nobody else learns who was nudged.
--   6. Push: verdict_nudges inserts call push-notify (push_verdict_nudges trigger, the same
--      lore_private.push_notify_webhook as nights and night_tags); push_targets_for_verdict_nudge
--      and push_targets_for_shared_night_digest feed it (service_role only).
--   7. Daily digest: lore_private.send_shared_night_digest(), scheduled with pg_cron at 23:00 UTC
--      (6 PM ET) when pg_cron is enabled. It posts {"type":"DIGEST","since","until"} to
--      push-notify, which sends one push per person: "Sam and Ben added to Halloween · 4 photos
--      and a line". No push per contribution.
--
-- Storage: a contributor uploads to their own folder under the night's id,
-- night-photos/<their id>/<night id>/<file>, which the existing rules already allow (insert into
-- your own folder) and already show to whoever can see that night (lore_night_photos_select reads
-- folder[2]). add_shared_night_photo only accepts a URL in that folder.
--
-- SECURITY FIXES PER BEN'S REVIEW (Dec 13). No function signature or return shape changed.
--   1. shared_night_role still answers "may this person add?" (owner or tagged), so the owner
--      keeps seeing every contribution. A new read check sits beside it:
--      lore_private.caller_can_read_night (#201) for the signed-in caller, and
--      lore_private.shared_night_can_read(night, uid), the same rule for a given user id, where
--      auth.uid() is null (push targets, digest). shared_night_contributions returns null unless
--      the caller can read the night, tagged or not: a tagged person on a private night, or on a
--      private account's night they don't follow, or across a block, gets nothing (no
--      owner_line, photos, lines or stops).
--   2. add_shared_night_photo, set_shared_night_line, add_shared_night_stop and
--      send_verdict_nudge require the same read check before writing. verdict_nudge_candidates
--      (who a nudge reaches, and the nudgeable count) keeps only people who can read the night.
--   3. push_targets_for_verdict_nudge: only for a public night the recipient can read (as
--      push_targets_for_night / _for_tag: visibility = 'public', and a private account's night
--      only for its followers), never across a block with the sender, never from a private
--      sender the recipient doesn't follow; ranked_by names only people the recipient may see.
--   4. push_targets_for_shared_night_digest: a recipient gets a night (and its title) only when
--      shared_night_can_read(night, recipient): public, owner or a follower for a private
--      account, no block.
--   5. night_photos gets a restrictive SELECT policy, blocks_hide_night_photo_authors: a photo
--      whose author is blocked either way with the reader is hidden (live
--      blocks_hide_night_photos checks only the night's owner). Storage already hides the
--      author's folder (lore_blocks_hide_night_photos reads folder[1]).
--   Preconditions: lore_private.caller_can_read_night (#201) and public.friend_profiles_can_view.
--
-- ORDER FOR BEN
--   1. Apply this file (any time; the app works without it and hides the shared-night pieces).
--   2. Redeploy push-notify from this PR (it learns the verdict_nudge and night_digest kinds).
--      Until then the nudge trigger and the digest job post calls push-notify answers with
--      "ignored", so nothing breaks and nothing is sent.
--   3. Run supabase/tests/shared_night_contributions.sql on a branch or local stack (never live).

begin;

-- 0. Preconditions ------------------------------------------------------------------------------
do $$
declare
  t text;
begin
  foreach t in array array['users', 'nights', 'night_tags', 'night_photos', 'blocks', 'follows',
                           'device_tokens'] loop
    if to_regclass('public.' || t) is null then
      raise exception 'public.% is missing; apply the earlier migrations first', t;
    end if;
  end loop;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing (20261208091000_report_block.sql)';
  end if;
  if to_regprocedure('public.can_see_night(uuid)') is null then
    raise exception 'public.can_see_night is missing (20261208050000_rls_policies.sql)';
  end if;
  if to_regprocedure('lore_private.caller_can_read_night(uuid)') is null then
    raise exception 'lore_private.caller_can_read_night is missing: apply #201 (20261212200000_engagement_core.sql) first';
  end if;
  if to_regprocedure('public.friend_profiles_can_view(uuid)') is null then
    raise exception 'public.friend_profiles_can_view is missing (20261208120000_friend_profiles.sql)';
  end if;
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'nights'
                   and column_name = 'tagged_from_night_id') then
    raise exception 'nights.tagged_from_night_id is missing (20261209143834_compare_with_friends.sql)';
  end if;
end $$;

create schema if not exists lore_private;


-- 1. Tables -------------------------------------------------------------------------------------

-- One line per tagged person per night. The owner's own line is nights.lore_line.
create table if not exists public.night_lines (
  id uuid primary key default gen_random_uuid(),
  night_id uuid not null references public.nights (id) on delete cascade,
  user_id uuid not null references public.users (id) on delete cascade,
  -- The app keeps a line to 120 characters as the phone counts them (LoreLine.maxLength); 280
  -- here so an emoji the server counts as several code points never fails a save it allowed.
  body text not null
    constraint night_lines_body_check
    check (char_length(btrim(body)) between 1 and 280 and body !~ '[\r\n]'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint night_lines_one_per_person unique (night_id, user_id)
);
create index if not exists night_lines_user_id_idx on public.night_lines (user_id);

-- A stop someone tagged was at that the owner didn't log. Shown on the shared route only.
create table if not exists public.night_stop_additions (
  id uuid primary key default gen_random_uuid(),
  night_id uuid not null references public.nights (id) on delete cascade,
  user_id uuid not null references public.users (id) on delete cascade,
  name text not null
    constraint night_stop_additions_name_check check (char_length(btrim(name)) between 1 and 80),
  area text null
    constraint night_stop_additions_area_check check (area is null or char_length(area) <= 80),
  time_minutes integer null
    constraint night_stop_additions_time_check check (time_minutes is null or time_minutes between 0 and 1439),
  created_at timestamptz not null default now()
);
create index if not exists night_stop_additions_night_id_idx on public.night_stop_additions (night_id);
create index if not exists night_stop_additions_user_id_idx on public.night_stop_additions (user_id);

-- One friendly nudge per person per night, whoever sends it.
create table if not exists public.verdict_nudges (
  id uuid primary key default gen_random_uuid(),
  night_id uuid not null references public.nights (id) on delete cascade,
  to_user uuid not null references public.users (id) on delete cascade,
  from_user uuid not null references public.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  constraint verdict_nudges_one_per_person unique (night_id, to_user)
);
create index if not exists verdict_nudges_to_user_idx on public.verdict_nudges (to_user);
create index if not exists verdict_nudges_from_user_idx on public.verdict_nudges (from_user);

-- "Mute nudges for this night" (night_id set) and "Mute all nudges" (night_id null).
create table if not exists public.verdict_nudge_mutes (
  user_id uuid not null references public.users (id) on delete cascade,
  night_id uuid null references public.nights (id) on delete cascade,
  created_at timestamptz not null default now(),
  constraint verdict_nudge_mutes_one unique nulls not distinct (user_id, night_id)
);
create index if not exists verdict_nudge_mutes_night_id_idx on public.verdict_nudge_mutes (night_id);

-- Where the last digest window ended. One row.
create table if not exists lore_private.shared_night_digest_state (
  id smallint primary key default 1 check (id = 1),
  last_until timestamptz not null
);
insert into lore_private.shared_night_digest_state (id, last_until)
values (1, now()) on conflict (id) do nothing;

alter table public.night_lines enable row level security;
alter table public.night_stop_additions enable row level security;
alter table public.verdict_nudges enable row level security;
alter table public.verdict_nudge_mutes enable row level security;
alter table lore_private.shared_night_digest_state enable row level security;

-- Functions only. service_role keeps full access for the dashboard.
revoke all on public.night_lines, public.night_stop_additions, public.verdict_nudges,
              public.verdict_nudge_mutes from public, anon, authenticated;
revoke all on lore_private.shared_night_digest_state from public, anon, authenticated;
grant all on public.night_lines, public.night_stop_additions, public.verdict_nudges,
             public.verdict_nudge_mutes to service_role;

-- Contributed photos are sorted by night, newest last.
create index if not exists night_photos_night_id_created_at_idx
  on public.night_photos (night_id, created_at);

-- Dec 13 security fix: photos now have authors other than the night's owner, and live
-- blocks_hide_night_photos checks only the owner (night_blocked_for). This hides a photo from
-- anyone blocked either way with its author. Restrictive: it only narrows what the other
-- SELECT policies allow. Your own photos always pass.
drop policy if exists blocks_hide_night_photo_authors on public.night_photos;
create policy blocks_hide_night_photo_authors on public.night_photos
  as restrictive
  for select to authenticated
  using (user_id = (select auth.uid())
         or not lore_private.block_between((select auth.uid()), user_id));


-- 2. Helpers ------------------------------------------------------------------------------------

-- 'owner', 'tagged' or null: may p_uid add to night p_night_id? Tagged means a night_tags row on
-- the night (whole night or any stop) with no block between the tagged person and whoever tagged
-- them, and none between them and the night's owner.
create or replace function lore_private.shared_night_role(p_night_id uuid, p_uid uuid)
returns text
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select case
           when p_uid is null or n.id is null then null
           when n.user_id = p_uid then 'owner'
           when exists (select 1 from public.night_tags t
                        where t.night_id = n.id and t.tagged_user_id = p_uid
                          and not lore_private.block_between(t.tagged_user_id, t.tagged_by))
                and not lore_private.block_between(p_uid, n.user_id)
             then 'tagged'
         end
  from (select 1) one
  left join public.nights n on n.id = p_night_id
$$;

-- Can user p_uid read night p_night_id? The same rule as #201's caller_can_read_night (the four
-- live SELECT policies on nights and-ed), for a given user instead of auth.uid(), so the push
-- targets and the digest can ask it for each recipient (auth.uid() is null there):
--   the owner; or a public night, no block either way with the owner, the owner's account
--   visible (not private, or p_uid follows them), and p_uid follows the owner or is tagged on it.
-- The pgTAP file checks it against caller_can_read_night for every fixture user and night.
create or replace function lore_private.shared_night_can_read(p_night_id uuid, p_uid uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select exists (
    select 1
    from public.nights n
    join public.users o on o.id = n.user_id
    where n.id = p_night_id
      and p_uid is not null
      and (
        n.user_id = p_uid
        or (
          n.visibility = 'public'
          and not lore_private.block_between(p_uid, n.user_id)
          and (not o.is_private
               or exists (select 1 from public.follows f
                          where f.follower_id = p_uid and f.following_id = n.user_id))
          and (exists (select 1 from public.follows f
                       where f.follower_id = p_uid and f.following_id = n.user_id)
               or exists (select 1 from public.night_tags t
                          where t.night_id = n.id and t.tagged_user_id = p_uid))
        )
      )
  )
$$;

-- "Sam Okafor", else the username.
create or replace function lore_private.shared_night_name(p_uid uuid)
returns text
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(nullif(btrim(u.display_name), ''), u.username)::text
  from public.users u where u.id = p_uid
$$;

-- Has p_uid ranked night p_night_id? The owner on the night itself; anyone else on their own copy
-- of it (nights.tagged_from_night_id), as compare_night reads them.
create or replace function lore_private.shared_night_has_ranked(p_night_id uuid, p_uid uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select exists (select 1 from public.nights n
                 where n.id = p_night_id and n.user_id = p_uid
                   and (n.rank_index is not null or n.bucket is not null))
      or exists (select 1 from public.nights n
                 where n.tagged_from_night_id = p_night_id and n.user_id = p_uid
                   and (n.rank_index is not null or n.bucket is not null))
$$;

revoke all on function lore_private.shared_night_role(uuid, uuid) from public, anon, authenticated;
revoke all on function lore_private.shared_night_name(uuid) from public, anon, authenticated;
revoke all on function lore_private.shared_night_can_read(uuid, uuid) from public, anon, authenticated;
grant execute on function lore_private.shared_night_can_read(uuid, uuid) to service_role;
revoke all on function lore_private.shared_night_has_ranked(uuid, uuid) from public, anon, authenticated;
grant execute on function lore_private.shared_night_role(uuid, uuid) to service_role;
grant execute on function lore_private.shared_night_name(uuid) to service_role;
grant execute on function lore_private.shared_night_has_ranked(uuid, uuid) to service_role;


-- 3. Read ---------------------------------------------------------------------------------------

-- Everything added to a night, for the night page. Null when the caller can't see the night.
--   { night_id, owner_id, role: owner|tagged|viewer, owner_line,
--     photos: [{id, url, stop_id, user_id, name, mine, can_remove, created_at}],
--     lines:  [{id, user_id, name, body, mine, can_remove, created_at}],
--     stops:  [{id, user_id, name, place, area, time_minutes, mine, can_remove, created_at}],
--     nudgeable: how many people a nudge from the caller would reach now (0 unless the caller
--                has ranked; never says who) }
-- photos lists every photo on the night, the owner's too, so the page can label each one.
create or replace function public.shared_night_contributions(p_night_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_uid   uuid := auth.uid();
  v_night public.nights%rowtype;
  v_role  text;
begin
  if v_uid is null or p_night_id is null then
    return null;
  end if;
  select * into v_night from public.nights n where n.id = p_night_id;
  if v_night.id is null then
    return null;
  end if;

  -- Dec 13 security fix: everyone but the owner must be able to read the night, tagged or not
  -- (a tag alone used to be enough, so a tagged person saw a private night's or a private
  -- account's owner_line, photos, lines and stops). caller_can_read_night is #201's: the live
  -- nights SELECT policies and-ed (followed or tagged, no block, the owner's account visible,
  -- public). It is true for the owner.
  if not lore_private.caller_can_read_night(p_night_id) then
    return null;
  end if;
  v_role := coalesce(lore_private.shared_night_role(p_night_id, v_uid), 'viewer');

  return jsonb_build_object(
    'night_id', v_night.id,
    'owner_id', v_night.user_id,
    'role', v_role,
    -- claude/lore-line's column, read without naming it so this works before that migration too.
    'owner_line', to_jsonb(v_night) ->> 'lore_line',
    'photos', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', p.id, 'url', p.url, 'stop_id', p.stop_id, 'user_id', p.user_id,
               'name', lore_private.shared_night_name(p.user_id),
               'mine', p.user_id = v_uid,
               'can_remove', p.user_id = v_uid or v_night.user_id = v_uid,
               'created_at', p.created_at)
             order by p.created_at, p.id)
      from public.night_photos p
      where p.night_id = v_night.id
        and lore_private.shared_night_role(v_night.id, p.user_id) is not null
        and (p.user_id = v_uid or not lore_private.block_between(v_uid, p.user_id))
    ), '[]'::jsonb),
    'lines', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', l.id, 'user_id', l.user_id, 'name', lore_private.shared_night_name(l.user_id),
               'body', l.body, 'mine', l.user_id = v_uid,
               'can_remove', l.user_id = v_uid or v_night.user_id = v_uid,
               'created_at', l.created_at)
             order by l.created_at, l.id)
      from public.night_lines l
      where l.night_id = v_night.id
        and lore_private.shared_night_role(v_night.id, l.user_id) = 'tagged'
        and (l.user_id = v_uid or not lore_private.block_between(v_uid, l.user_id))
    ), '[]'::jsonb),
    'stops', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', s.id, 'user_id', s.user_id, 'name', lore_private.shared_night_name(s.user_id),
               'place', s.name, 'area', s.area, 'time_minutes', s.time_minutes,
               'mine', s.user_id = v_uid,
               'can_remove', s.user_id = v_uid or v_night.user_id = v_uid,
               'created_at', s.created_at)
             order by s.created_at, s.id)
      from public.night_stop_additions s
      where s.night_id = v_night.id
        and lore_private.shared_night_role(v_night.id, s.user_id) = 'tagged'
        and (s.user_id = v_uid or not lore_private.block_between(v_uid, s.user_id))
    ), '[]'::jsonb),
    'nudgeable', case
      when v_role in ('owner', 'tagged') and lore_private.shared_night_has_ranked(v_night.id, v_uid)
        then (select count(*) from lore_private.verdict_nudge_candidates(v_night.id, v_uid))
      else 0
    end
  );
end
$$;


-- 4. Writes -------------------------------------------------------------------------------------

-- A photo the caller already uploaded to night-photos/<caller>/<night>/<file>.
create or replace function public.add_shared_night_photo(p_night_id uuid, p_url text)
returns uuid
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $$
declare
  v_uid  uuid := auth.uid();
  v_role text := lore_private.shared_night_role(p_night_id, auth.uid());
  v_id   uuid;
begin
  -- Dec 13 security fix: on the night, and able to read it (caller_can_read_night).
  if v_role is null or not lore_private.caller_can_read_night(p_night_id) then
    raise exception 'not_on_this_night' using errcode = '42501';
  end if;
  if p_url is null or char_length(p_url) > 600
     or p_url !~* ('^https://[a-z0-9.-]+(:[0-9]+)?/storage/v1/object/public/night-photos/'
                   || v_uid::text || '/' || p_night_id::text || '/[a-z0-9_.-]{1,100}$') then
    raise exception 'photo_not_in_your_folder' using errcode = '22023';
  end if;
  if (select count(*) from public.night_photos p
      where p.night_id = p_night_id and p.user_id = v_uid) >= 30 then
    raise exception 'photo_limit' using errcode = '54000';
  end if;
  insert into public.night_photos (night_id, user_id, url)
  values (p_night_id, v_uid, p_url)
  returning id into v_id;
  return v_id;
end
$$;

-- The caller's line on a night they're tagged on. A new line replaces their old one (it is
-- theirs); an empty one removes it and returns null.
create or replace function public.set_shared_night_line(p_night_id uuid, p_body text)
returns uuid
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $$
declare
  v_uid  uuid := auth.uid();
  v_body text := btrim(regexp_replace(coalesce(p_body, ''), '[\r\n]+', ' ', 'g'));
  v_id   uuid;
begin
  -- Dec 13 security fix: tagged, and able to read the night (caller_can_read_night).
  if lore_private.shared_night_role(p_night_id, v_uid) is distinct from 'tagged'
     or not lore_private.caller_can_read_night(p_night_id) then
    raise exception 'not_tagged_on_this_night' using errcode = '42501';
  end if;
  if v_body = '' then
    delete from public.night_lines where night_id = p_night_id and user_id = v_uid;
    return null;
  end if;
  if char_length(v_body) > 280 then
    raise exception 'line_too_long' using errcode = '22001';
  end if;
  insert into public.night_lines (night_id, user_id, body)
  values (p_night_id, v_uid, v_body)
  on conflict (night_id, user_id)
    do update set body = excluded.body, updated_at = now()
  returning id into v_id;
  return v_id;
end
$$;

-- A stop the caller was at that the owner didn't log.
create or replace function public.add_shared_night_stop(p_night_id uuid, p_name text,
                                                        p_area text default null,
                                                        p_time_minutes integer default null)
returns uuid
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $$
declare
  v_uid  uuid := auth.uid();
  v_name text := btrim(coalesce(p_name, ''));
  v_area text := nullif(btrim(coalesce(p_area, '')), '');
  v_id   uuid;
begin
  -- Dec 13 security fix: tagged, and able to read the night (caller_can_read_night).
  if lore_private.shared_night_role(p_night_id, v_uid) is distinct from 'tagged'
     or not lore_private.caller_can_read_night(p_night_id) then
    raise exception 'not_tagged_on_this_night' using errcode = '42501';
  end if;
  if v_name = '' or char_length(v_name) > 80 or char_length(coalesce(v_area, '')) > 80
     or (p_time_minutes is not null and p_time_minutes not between 0 and 1439) then
    raise exception 'bad_stop' using errcode = '22023';
  end if;
  if (select count(*) from public.night_stop_additions s
      where s.night_id = p_night_id and s.user_id = v_uid) >= 10 then
    raise exception 'stop_limit' using errcode = '54000';
  end if;
  insert into public.night_stop_additions (night_id, user_id, name, area, time_minutes)
  values (p_night_id, v_uid, v_name, v_area, p_time_minutes)
  returning id into v_id;
  return v_id;
end
$$;

-- Removes one contribution: kind 'photo', 'line' or 'stop'. Its author can remove it; so can the
-- owner of the night it is on. True when a row went.
create or replace function public.remove_shared_night_contribution(p_kind text, p_id uuid)
returns boolean
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $$
declare
  v_uid uuid := auth.uid();
  v_n   integer := 0;
begin
  if v_uid is null then
    raise exception 'not_signed_in' using errcode = '42501';
  end if;
  case p_kind
    when 'photo' then
      delete from public.night_photos p
      where p.id = p_id
        and (p.user_id = v_uid
             or exists (select 1 from public.nights n where n.id = p.night_id and n.user_id = v_uid));
    when 'line' then
      delete from public.night_lines l
      where l.id = p_id
        and (l.user_id = v_uid
             or exists (select 1 from public.nights n where n.id = l.night_id and n.user_id = v_uid));
    when 'stop' then
      delete from public.night_stop_additions s
      where s.id = p_id
        and (s.user_id = v_uid
             or exists (select 1 from public.nights n where n.id = s.night_id and n.user_id = v_uid));
    else
      raise exception 'unknown_kind' using errcode = '22023';
  end case;
  get diagnostics v_n = row_count;
  return v_n > 0;
end
$$;


-- 5. Verdict nudge ------------------------------------------------------------------------------

-- Who a nudge from p_from on night p_night_id would reach: the owner and tagged people (no
-- blocks, as shared_night_role) who can read the night (shared_night_can_read, Dec 13), minus p_from, who haven't ranked it, haven't had a nudge for it
-- from anyone, haven't muted nudges (this night or all), and have no block with p_from.
create or replace function lore_private.verdict_nudge_candidates(p_night_id uuid, p_from uuid)
returns table (user_id uuid)
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select distinct p.uid
  from (
    select n.user_id as uid from public.nights n where n.id = p_night_id
    union
    select t.tagged_user_id from public.night_tags t where t.night_id = p_night_id
  ) p
  where p.uid <> p_from
    and lore_private.shared_night_role(p_night_id, p.uid) is not null
    and lore_private.shared_night_can_read(p_night_id, p.uid)
    and not lore_private.block_between(p.uid, p_from)
    and not lore_private.shared_night_has_ranked(p_night_id, p.uid)
    and not exists (select 1 from public.verdict_nudges v
                    where v.night_id = p_night_id and v.to_user = p.uid)
    and not exists (select 1 from public.verdict_nudge_mutes m
                    where m.user_id = p.uid and (m.night_id is null or m.night_id = p_night_id))
$$;

revoke all on function lore_private.verdict_nudge_candidates(uuid, uuid) from public, anon, authenticated;
grant execute on function lore_private.verdict_nudge_candidates(uuid, uuid) to service_role;

-- "Nudge Sam and Maya": one friendly push to everyone on the night who hasn't ranked it yet.
-- Only someone who has ranked it can send one. Returns how many it reached (0 is fine: everyone
-- already had theirs, or muted them).
create or replace function public.send_verdict_nudge(p_night_id uuid)
returns integer
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $$
declare
  v_uid uuid := auth.uid();
  v_n   integer := 0;
begin
  -- Dec 13 security fix: on the night, and able to read it (caller_can_read_night).
  if lore_private.shared_night_role(p_night_id, v_uid) is null
     or not lore_private.caller_can_read_night(p_night_id) then
    raise exception 'not_on_this_night' using errcode = '42501';
  end if;
  if not lore_private.shared_night_has_ranked(p_night_id, v_uid) then
    raise exception 'rank_it_first' using errcode = '42501';
  end if;
  insert into public.verdict_nudges (night_id, to_user, from_user)
  select p_night_id, c.user_id, v_uid
  from lore_private.verdict_nudge_candidates(p_night_id, v_uid) c
  on conflict (night_id, to_user) do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end
$$;

-- Mute (or unmute) nudges for one night, or for every night when p_night_id is null.
create or replace function public.set_verdict_nudges_muted(p_night_id uuid, p_muted boolean)
returns void
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'not_signed_in' using errcode = '42501';
  end if;
  if coalesce(p_muted, true) then
    insert into public.verdict_nudge_mutes (user_id, night_id)
    values (v_uid, p_night_id)
    on conflict on constraint verdict_nudge_mutes_one do nothing;
  else
    delete from public.verdict_nudge_mutes
    where user_id = v_uid and night_id is not distinct from p_night_id;
  end if;
end
$$;


-- Grants for the app's functions: signed-in people only.
do $$
declare
  f text;
begin
  foreach f in array array[
    'public.shared_night_contributions(uuid)',
    'public.add_shared_night_photo(uuid, text)',
    'public.set_shared_night_line(uuid, text)',
    'public.add_shared_night_stop(uuid, text, text, integer)',
    'public.remove_shared_night_contribution(text, uuid)',
    'public.send_verdict_nudge(uuid)',
    'public.set_verdict_nudges_muted(uuid, boolean)'] loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated, service_role', f);
  end loop;
end $$;


-- 6. Push targets (service_role only: they return device tokens) --------------------------------

-- The nudge's push: "Halloween's verdict is waiting on you" / "Sam and Ben ranked it. Where does
-- it land for you?" ranked_by is the first names of people who ranked it, the recipient excluded,
-- named only when their own copy is public (a private copy is never named).
create or replace function public.push_targets_for_verdict_nudge(p_nudge_id uuid)
returns table (user_id uuid, token text, environment text, actor text, night_id uuid,
               night_title text, ranked_by text[])
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select d.user_id, d.token, d.environment,
         u.username::text, n.id, n.title::text,
         array(
           select split_part(lore_private.shared_night_name(r.uid), ' ', 1)
           from (
             select n.user_id as uid, 0 as ord, n.created_at as at
             where n.rank_index is not null or n.bucket is not null
             union all
             select c.user_id, 1, c.created_at
             from public.nights c
             where c.tagged_from_night_id = n.id and c.user_id <> n.user_id
               and c.visibility = 'public'
               and (c.rank_index is not null or c.bucket is not null)
           ) r
           where r.uid <> v.to_user
             and not lore_private.block_between(r.uid, v.to_user)
             -- Dec 13: never a private account the recipient doesn't follow.
             and (not coalesce((select ru.is_private from public.users ru where ru.id = r.uid), false)
                  or exists (select 1 from public.follows f
                             where f.follower_id = v.to_user and f.following_id = r.uid))
           order by r.ord, r.at
           limit 3
         )
  from public.verdict_nudges v
  join public.nights n on n.id = v.night_id
  join public.users u on u.id = v.from_user
  cross join lateral (
    select t.user_id, t.token, t.environment
    from public.device_tokens t
    where t.user_id = v.to_user
    order by t.updated_at desc
    limit 5
  ) d
  where v.id = p_nudge_id
    -- Dec 13 security fix, as push_targets_for_night / _for_tag: a public night only, one the
    -- recipient can read (a private account's night only for its followers, no block with its
    -- owner), no block with the sender, and never a private sender the recipient doesn't follow.
    and n.visibility = 'public'
    and lore_private.shared_night_can_read(n.id, v.to_user)
    and not lore_private.block_between(v.from_user, v.to_user)
    and (not u.is_private
         or exists (select 1 from public.follows f
                    where f.follower_id = v.to_user and f.following_id = v.from_user))
    -- Muted, or ranked, since it was sent: say nothing.
    and not exists (select 1 from public.verdict_nudge_mutes m
                    where m.user_id = v.to_user and (m.night_id is null or m.night_id = v.night_id))
    and not lore_private.shared_night_has_ranked(v.night_id, v.to_user)
$$;

-- The daily digest: one row per person and device, for contributions others added in
-- [p_since, p_until) to nights that person is on (owner or tagged). The night with the most new
-- things leads; more_nights counts the others. actor is the first contributor's first name;
-- others is how many more people added something to that night.
create or replace function public.push_targets_for_shared_night_digest(p_since timestamptz,
                                                                      p_until timestamptz)
returns table (user_id uuid, token text, environment text, actor text, night_id uuid,
               night_title text, photos integer, lines integer, stops integer, others integer,
               more_nights integer)
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  with added as (
    select p.night_id, p.user_id as author, p.created_at, 'photo'::text as kind
    from public.night_photos p
    join public.nights n on n.id = p.night_id
    where p.created_at >= p_since and p.created_at < p_until and p.user_id <> n.user_id
    union all
    select l.night_id, l.user_id, l.updated_at, 'line' from public.night_lines l
    where l.updated_at >= p_since and l.updated_at < p_until
    union all
    select s.night_id, s.user_id, s.created_at, 'stop' from public.night_stop_additions s
    where s.created_at >= p_since and s.created_at < p_until
  ),
  -- Only from people still on the night.
  valid as (
    select a.* from added a
    where lore_private.shared_night_role(a.night_id, a.author) is not null
  ),
  recipients as (
    select distinct v.night_id, r.uid
    from (select distinct night_id from valid) v
    cross join lateral (
      select n.user_id as uid from public.nights n where n.id = v.night_id
      union
      select t.tagged_user_id from public.night_tags t where t.night_id = v.night_id
    ) r
    where lore_private.shared_night_role(v.night_id, r.uid) is not null
      -- Dec 13 security fix: the title goes only to someone who can read the night: public,
      -- and for a private account the owner or a follower, no block. auth.uid() is null here,
      -- so the recipient's own id is checked.
      and lore_private.shared_night_can_read(v.night_id, r.uid)
  ),
  per_night as (
    select r.uid, r.night_id,
           count(*) filter (where a.kind = 'photo')::int as photos,
           count(*) filter (where a.kind = 'line')::int as lines,
           count(*) filter (where a.kind = 'stop')::int as stops,
           count(*)::int as total,
           (array_agg(a.author order by a.created_at))[1] as first_author,
           count(distinct a.author)::int as authors
    from recipients r
    join valid a on a.night_id = r.night_id
                and a.author <> r.uid
                and not lore_private.block_between(a.author, r.uid)
    group by r.uid, r.night_id
  ),
  ranked as (
    select pn.*,
           row_number() over (partition by pn.uid order by pn.total desc, pn.night_id) as pos,
           count(*) over (partition by pn.uid) as nights
    from per_night pn
  )
  select d.user_id, d.token, d.environment,
         split_part(lore_private.shared_night_name(k.first_author), ' ', 1),
         k.night_id, n.title::text, k.photos, k.lines, k.stops,
         k.authors - 1, (k.nights - 1)::int
  from ranked k
  join public.nights n on n.id = k.night_id
  cross join lateral (
    select t.user_id, t.token, t.environment
    from public.device_tokens t
    where t.user_id = k.uid
    order by t.updated_at desc
    limit 5
  ) d
  where k.pos = 1
$$;

revoke all on function public.push_targets_for_verdict_nudge(uuid) from public, anon, authenticated;
revoke all on function public.push_targets_for_shared_night_digest(timestamptz, timestamptz)
  from public, anon, authenticated;
grant execute on function public.push_targets_for_verdict_nudge(uuid) to service_role;
grant execute on function public.push_targets_for_shared_night_digest(timestamptz, timestamptz)
  to service_role;

-- A nudge row calls push-notify like nights and night_tags do. Only if push webhooks are set up.
do $$
begin
  if to_regprocedure('lore_private.push_notify_webhook()') is not null then
    drop trigger if exists push_verdict_nudges on public.verdict_nudges;
    create trigger push_verdict_nudges
      after insert on public.verdict_nudges
      for each row execute function lore_private.push_notify_webhook();
  else
    raise notice 'lore_private.push_notify_webhook is missing (20261209060000_push_webhooks.sql): no nudge pushes until it is applied and this file is run again';
  end if;
end $$;


-- 7. Daily digest -------------------------------------------------------------------------------

-- Posts the next window to push-notify and moves the window on. Does nothing (and keeps the
-- window) until the push webhook secret is in Vault and pg_net is there. A window is at most 48
-- hours, so a long pause never sends a pile of old news.
create or replace function lore_private.send_shared_night_digest()
returns void
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $$
declare
  v_secret text;
  v_since  timestamptz;
  v_until  timestamptz := now();
begin
  if to_regclass('vault.decrypted_secrets') is null
     or to_regprocedure('net.http_post(text, jsonb, jsonb, jsonb, integer)') is null then
    return;
  end if;
  execute $q$select ds.decrypted_secret from vault.decrypted_secrets ds
             where ds.name = 'push_webhook_secret' limit 1$q$ into v_secret;
  if v_secret is null or length(v_secret) < 16 then
    return;
  end if;

  select greatest(s.last_until, v_until - interval '48 hours') into v_since
  from lore_private.shared_night_digest_state s where s.id = 1 for update;
  v_since := coalesce(v_since, v_until - interval '24 hours');

  execute $q$select net.http_post(
              url := 'https://uuvmkntzriiwnrqbjdtg.supabase.co/functions/v1/push-notify',
              body := $1, params := '{}'::jsonb, headers := $2, timeout_milliseconds := 5000)$q$
  using jsonb_build_object('type', 'DIGEST',
                           'since', to_char(v_since at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                           'until', to_char(v_until at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')),
        jsonb_build_object('content-type', 'application/json', 'x-push-secret', v_secret);

  update lore_private.shared_night_digest_state set last_until = v_until where id = 1;
exception when others then
  -- A digest is never worth an error in the cron log loop; the window stays for the next run.
  raise warning 'send_shared_night_digest: %', sqlerrm;
end
$$;

revoke all on function lore_private.send_shared_night_digest() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(j.jobid) from cron.job j where j.jobname = 'shared-night-digest';
    perform cron.schedule('shared-night-digest', '0 23 * * *',
                          'select lore_private.send_shared_night_digest()');
  else
    raise notice 'pg_cron is not enabled: the shared-night digest is not scheduled. Enable pg_cron and run this file again.';
  end if;
end $$;


-- 8. Self-test (writes nothing; a failure undoes the whole file) --------------------------------
do $$
declare
  f text;
  v_oid oid;
begin
  foreach f in array array[
    'public.shared_night_contributions(uuid)', 'public.add_shared_night_photo(uuid, text)',
    'public.set_shared_night_line(uuid, text)', 'public.add_shared_night_stop(uuid, text, text, integer)',
    'public.remove_shared_night_contribution(text, uuid)', 'public.send_verdict_nudge(uuid)',
    'public.set_verdict_nudges_muted(uuid, boolean)',
    'public.push_targets_for_verdict_nudge(uuid)',
    'public.push_targets_for_shared_night_digest(timestamp with time zone, timestamp with time zone)'] loop
    v_oid := to_regprocedure(f)::oid;
    if v_oid is null then
      raise exception 'Self-test: % is missing', f;
    end if;
    if not (select p.prosecdef from pg_proc p where p.oid = v_oid) then
      raise exception 'Self-test: % should be SECURITY DEFINER', f;
    end if;
    if has_function_privilege('anon', v_oid, 'EXECUTE') then
      raise exception 'Self-test: anon can execute %', f;
    end if;
  end loop;
  if has_function_privilege('authenticated', 'public.push_targets_for_verdict_nudge(uuid)', 'EXECUTE') then
    raise exception 'Self-test: the app can read nudge push targets (device tokens)';
  end if;
  if has_table_privilege('authenticated', 'public.night_lines', 'SELECT')
     or has_table_privilege('authenticated', 'public.verdict_nudges', 'SELECT') then
    raise exception 'Self-test: the new tables must have no client grants';
  end if;
  if not exists (select 1 from pg_policy where polname = 'blocks_hide_night_photo_authors'
                 and polrelid = 'public.night_photos'::regclass and not polpermissive) then
    raise exception 'Self-test: blocks_hide_night_photo_authors is missing or not restrictive';
  end if;
  if has_function_privilege('authenticated', 'lore_private.shared_night_can_read(uuid, uuid)', 'EXECUTE') then
    raise exception 'Self-test: the app must not call shared_night_can_read for another user';
  end if;
  if public.shared_night_contributions(gen_random_uuid()) is not null then
    raise exception 'Self-test: shared_night_contributions answered for nobody';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
