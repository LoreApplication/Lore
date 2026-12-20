-- app_clip: what the App Clip reads and writes (LoreClip/, docs/app-clip.md).
--
-- NOT APPLIED. Ben applies it by hand. Apply it AFTER 20261219200000_night_asks.sql (PR #357):
-- the ask path uses its night_share_links and night_asks. Without them this file still applies and
-- the claim path works; a share token then opens nothing and an ask answers 'invalid'.
--
-- Noah's claim rule (Dec 19): only someone the night's owner tagged claims a spot at once, by the
-- personal link made for that tag (its claim token). Anyone else asks, and nothing about them
-- shows on the night until the owner adds them.
--
-- 1. public.clip_takes: a take made in the clip (a gut, Loved / Fine / Meh, and a favorite stop),
--    one per person per night. RLS on; each person reads only their own. Nobody writes it but
--    clip_add_take. Whether anyone else may see a take follows night_tags: until the owner adds an
--    asker, there's no tag, so the take is theirs alone. (Showing takes to the owner, "Sam's take",
--    is a follow-up in the app; nothing reads them yet but their author.)
--
-- 2. public.clip_night(p_night, p_share, p_claim) returns jsonb: the night a link opens, for
--    service_role only. The clip-night Edge Function calls it and adds a signed link to the cover
--    photo, so nobody signed out can read night_photos or storage. It answers null unless the link
--    holds a live claim token for that night or a live share token for it, and the night is public
--    (and, for a signed-in caller, there's no block either way). What it returns: the title
--    (without the owner's username), date, the area most stops share, the owner's first name, the
--    stops (a private place has no name or coordinates), the first names of people tagged by name
--    who aren't on Lore yet (open pending tags, at most 6), the first names of public accounts
--    tagged on it, which pending tag the claim token is for (if it's still open), whether the link
--    may ask, and the cover photo's storage path. Never ratings, takes, other photos or who's private.
--
-- 3. public.clip_add_take(p_night, p_gut, p_favorite_stop, p_claim, p_share, p_ask) returns text,
--    for authenticated: the rule above, then the take.
--      claim (p_ask false, p_claim for this night): claim_pending_night_tag, the existing claim.
--      ask (p_ask true, or no claim token): ask_to_join_night(p_share) from #357, or with only a
--        personal link that isn't theirs, one night_asks row (via 'messages').
--      Answers claimed | on_night | asked | own | expired | invalid.
--
-- New data type: a clip take (gut and favorite stop) per person per night. docs/privacy-policy.md
-- and docs/app-store.md say so.
--
-- Safe to re-run.

begin;

set local lock_timeout = '5s';

do $$
begin
  if to_regclass('public.nights') is null or to_regclass('public.stops') is null
     or to_regclass('public.users') is null or to_regclass('public.night_photos') is null
     or to_regclass('public.night_tags') is null or to_regclass('public.pending_night_tags') is null then
    raise exception 'nights, stops, users, night_photos, night_tags or pending_night_tags is missing. Nothing was changed.';
  end if;
  if to_regprocedure('public.claim_pending_night_tag(text)') is null then
    raise exception 'claim_pending_night_tag is missing. Apply pending_night_tags (#197) first. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing. Apply 20261208091000_report_block.sql first. Nothing was changed.';
  end if;
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'nights' and column_name = 'cover_photo_id') then
    raise exception 'nights.cover_photo_id is missing. Apply 20261213225937_night_cover_photo.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. Takes made in the clip ---------------------------------------------------------
create table if not exists public.clip_takes (
  night_id uuid not null,
  user_id uuid not null,
  gut text not null,
  favorite_stop text null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint clip_takes_pkey primary key (night_id, user_id),
  constraint clip_takes_night_id_fkey
    foreign key (night_id) references public.nights (id) on delete cascade,
  constraint clip_takes_user_id_fkey
    foreign key (user_id) references public.users (id) on delete cascade,
  constraint clip_takes_gut check (gut in ('loved', 'fine', 'meh')),
  constraint clip_takes_favorite_stop_length
    check (favorite_stop is null or char_length(favorite_stop) between 1 and 80)
);

create index if not exists clip_takes_user_id_idx on public.clip_takes (user_id);

revoke all on table public.clip_takes from public, anon, authenticated;
grant select on table public.clip_takes to authenticated;
grant all on table public.clip_takes to service_role;
alter table public.clip_takes enable row level security;

drop policy if exists clip_takes_select_own on public.clip_takes;
create policy clip_takes_select_own on public.clip_takes
  for select to authenticated
  using (user_id = (select auth.uid()));


-- 2. The night a link opens -----------------------------------------------------------
create or replace function public.clip_night(p_night uuid, p_share text default null, p_claim text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_share text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_share, '')));
  v_claim text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_claim, '')));
  v_night uuid := p_night;
  v_tag public.pending_night_tags%rowtype;
  v_has_tag boolean := false;
  v_share_ok boolean := false;
  v_claim_tag uuid := null;
  v_owner uuid;
  v_title text;
  v_date text;
  v_visibility text;
  v_cover_id uuid;
  v_username text;
  v_display text;
  v_cover text;
begin
  -- A personal link: its pending tag, for this night (or the night it names), not expired. A
  -- claimed tag still opens the night (to ask from, or for its claimer), but has nothing to claim.
  if v_claim ~ '^[0-9a-f]{32}$' then
    select p.* into v_tag from public.pending_night_tags p where p.token = v_claim;
    if found and (v_night is null or v_tag.night_id = v_night) and v_tag.expires_at > pg_catalog.now()
       and (v_uid is null or not lore_private.block_between(v_tag.inviter_id, v_uid)) then
      v_night := v_tag.night_id;
      v_has_tag := true;
      if v_tag.claimed_at is null then
        v_claim_tag := v_tag.id;
      end if;
    end if;
  end if;

  -- The owner's share (#357). Without its table, a share token opens nothing.
  if v_night is not null and v_share ~ '^[0-9a-f]{32}$' and to_regclass('public.night_share_links') is not null then
    select exists (select 1 from public.night_share_links l
                   where l.token = v_share and l.night_id = v_night and l.expires_at > pg_catalog.now())
    into v_share_ok;
  end if;

  if not (v_has_tag or v_share_ok) then
    return null;
  end if;

  select n.user_id, n.title, n.date, n.visibility, n.cover_photo_id, u.username, u.display_name
  into v_owner, v_title, v_date, v_visibility, v_cover_id, v_username, v_display
  from public.nights n
  join public.users u on u.id = n.user_id
  where n.id = v_night;

  if not found or v_visibility is distinct from 'public' then
    return null;
  end if;
  if v_uid is not null and lore_private.block_between(v_owner, v_uid) then
    return null;
  end if;

  -- Lore's own titles start with the owner's username ("maya_b's Friday night").
  if v_username is not null and v_username <> ''
     and pg_catalog.lower(pg_catalog.left(v_title, pg_catalog.length(v_username) + 3))
         in (pg_catalog.lower(v_username) || '''s ', pg_catalog.lower(v_username) || '’s ') then
    v_title := pg_catalog.substr(v_title, pg_catalog.length(v_username) + 4);
  end if;

  -- The cover the owner picked, else the owner's first photo of the night.
  select p.url into v_cover from public.night_photos p where p.id = v_cover_id and p.night_id = v_night;
  if v_cover is null then
    select p.url into v_cover from public.night_photos p
    where p.night_id = v_night and p.user_id = v_owner
    order by p.created_at, p.id
    limit 1;
  end if;

  return pg_catalog.jsonb_build_object(
    'id', v_night,
    'title', pg_catalog.left(pg_catalog.btrim(v_title), 60),
    'date', pg_catalog.left(v_date, 10),
    'area', (select s.area from public.stops s
             where s.night_id = v_night and pg_catalog.btrim(coalesce(s.area, '')) <> ''
               and s.place_kind is distinct from 'private'
             group by s.area
             order by pg_catalog.count(*) desc, pg_catalog.min(s.sort_order)
             limit 1),
    'owner_name', coalesce(nullif(pg_catalog.split_part(pg_catalog.btrim(coalesce(v_display, '')), ' ', 1), ''),
                           v_username),
    'stops', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
               'name', case when s.place_kind = 'private' then '' else pg_catalog.left(s.name, 60) end,
               'time_minutes', s.time_minutes,
               'place_kind', s.place_kind,
               'latitude', case when s.place_kind = 'private' then null else s.latitude end,
               'longitude', case when s.place_kind = 'private' then null else s.longitude end)
             order by s.sort_order, s.time_minutes nulls last, s.id)
      from (select st.* from public.stops st
            where st.night_id = v_night
            order by st.sort_order, st.time_minutes nulls last, st.id
            limit 12) s), '[]'::jsonb),
    'tagged_new', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
               'id', p.id,
               'name', pg_catalog.split_part(pg_catalog.btrim(p.display_name), ' ', 1))
             order by p.created_at, p.id)
      from (select pt.* from public.pending_night_tags pt
            where pt.night_id = v_night and pt.claimed_at is null and pt.expires_at > pg_catalog.now()
            order by pt.created_at, pt.id
            limit 6) p), '[]'::jsonb),
    'on_lore', coalesce((
      select pg_catalog.jsonb_agg(x.name order by x.first_at)
      from (select coalesce(nullif(pg_catalog.split_part(pg_catalog.btrim(coalesce(u.display_name, '')), ' ', 1), ''),
                            u.username) as name,
                   pg_catalog.min(t.created_at) as first_at
            from public.night_tags t
            join public.users u on u.id = t.tagged_user_id
            where t.night_id = v_night and t.tagged_user_id <> v_owner
              and not coalesce(u.is_private, true)
              and (v_uid is null or (t.tagged_user_id <> v_uid
                                     and not lore_private.block_between(t.tagged_user_id, v_uid)))
            group by u.id, u.display_name, u.username
            order by pg_catalog.min(t.created_at)
            limit 8) x), '[]'::jsonb),
    'claim_tag_id', v_claim_tag,
    'can_ask', v_share_ok or v_has_tag,
    'cover_path', v_cover
  );
end
$function$;

revoke all on function public.clip_night(uuid, text, text) from public, anon, authenticated;
grant execute on function public.clip_night(uuid, text, text) to service_role;


-- 3. Claim or ask, then the take -----------------------------------------------------
create or replace function public.clip_add_take(p_night uuid, p_gut text, p_favorite_stop text,
                                                p_claim text, p_share text, p_ask boolean)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_gut text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_gut, '')));
  v_claim text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_claim, '')));
  v_share text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_share, '')));
  v_fav text := nullif(pg_catalog.left(pg_catalog.btrim(coalesce(p_favorite_stop, '')), 80), '');
  v_owner uuid;
  v_visibility text;
  v_tag public.pending_night_tags%rowtype;
  v_status text;
begin
  if v_uid is null then
    raise exception 'Sign in to add your take.' using errcode = '42501';
  end if;
  if v_gut not in ('loved', 'fine', 'meh') then
    raise exception 'Unknown take.' using errcode = '22023';
  end if;
  if not exists (select 1 from public.users u where u.id = v_uid) then
    raise exception 'Finish making your account first.' using errcode = '42501';
  end if;

  select n.user_id, n.visibility into v_owner, v_visibility from public.nights n where n.id = p_night;
  if not found or v_visibility is distinct from 'public' or lore_private.block_between(v_owner, v_uid) then
    return 'invalid';
  end if;
  if v_owner = v_uid then
    return 'own';
  end if;

  -- The favorite has to be one of the night's named stops; anything else is left out.
  if v_fav is not null and not exists (
       select 1 from public.stops s
       where s.night_id = p_night and pg_catalog.btrim(s.name) = v_fav and s.place_kind is distinct from 'private') then
    v_fav := null;
  end if;

  if exists (select 1 from public.night_tags t where t.night_id = p_night and t.tagged_user_id = v_uid) then
    -- On the night already (tagged on Lore, or claimed before).
    v_status := 'on_night';

  elsif not coalesce(p_ask, false) and v_claim ~ '^[0-9a-f]{32}$' then
    -- Claim: only the personal link, and only for this night.
    if not exists (select 1 from public.pending_night_tags p where p.token = v_claim and p.night_id = p_night) then
      return 'invalid';
    end if;
    select c.status into v_status from public.claim_pending_night_tag(v_claim) c;
    if v_status is distinct from 'claimed' then
      return case when v_status in ('expired', 'own') then v_status else 'invalid' end;
    end if;

  elsif v_share ~ '^[0-9a-f]{32}$' then
    -- Ask from the owner's share (#357): one ask per person per night.
    if to_regclass('public.night_share_links') is null or to_regprocedure('public.ask_to_join_night(text)') is null then
      return 'invalid';
    end if;
    if not exists (select 1 from public.night_share_links l where l.token = v_share and l.night_id = p_night) then
      return 'invalid';
    end if;
    select a.status into v_status from public.ask_to_join_night(v_share) a;
    if v_status is distinct from 'asked' and v_status is distinct from 'on_night' then
      return coalesce(v_status, 'invalid');
    end if;

  elsif v_claim ~ '^[0-9a-f]{32}$' then
    -- Ask with a personal link that isn't theirs (someone else's spot): the same one quiet ask.
    if to_regclass('public.night_asks') is null then
      return 'invalid';
    end if;
    select p.* into v_tag from public.pending_night_tags p where p.token = v_claim and p.night_id = p_night;
    if not found or lore_private.block_between(v_tag.inviter_id, v_uid) then
      return 'invalid';
    end if;
    if v_tag.expires_at <= pg_catalog.now() then
      return 'expired';
    end if;
    insert into public.night_asks (night_id, owner_id, asker_id, share_link_id, via)
    values (p_night, v_owner, v_uid, null, 'messages')
    on conflict on constraint night_asks_once_per_night do nothing;
    v_status := 'asked';

  else
    return 'invalid';
  end if;

  insert into public.clip_takes as k (night_id, user_id, gut, favorite_stop)
  values (p_night, v_uid, v_gut, v_fav)
  on conflict on constraint clip_takes_pkey
  do update set gut = excluded.gut, favorite_stop = excluded.favorite_stop, updated_at = pg_catalog.now();

  return v_status;
end
$function$;

revoke all on function public.clip_add_take(uuid, text, text, text, text, boolean) from public, anon;
grant execute on function public.clip_add_take(uuid, text, text, text, text, boolean) to authenticated;


-- 4. Self-test (a failure undoes the whole file) ---------------------------------------
do $$
begin
  if not (select relrowsecurity from pg_class where oid = 'public.clip_takes'::regclass) then
    raise exception 'Self-test: RLS is off on clip_takes';
  end if;
  if has_table_privilege('anon', 'public.clip_takes', 'SELECT')
     or has_table_privilege('authenticated', 'public.clip_takes', 'INSERT')
     or has_table_privilege('authenticated', 'public.clip_takes', 'UPDATE') then
    raise exception 'Self-test: clip_takes is open to direct writes or anon reads';
  end if;
  if has_function_privilege('anon', 'public.clip_night(uuid, text, text)', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.clip_night(uuid, text, text)', 'EXECUTE') then
    raise exception 'Self-test: clip_night is callable without the service role';
  end if;
  if has_function_privilege('anon', 'public.clip_add_take(uuid, text, text, text, text, boolean)', 'EXECUTE') then
    raise exception 'Self-test: anon can call clip_add_take';
  end if;
  if public.clip_night(gen_random_uuid(), null, null) is not null then
    raise exception 'Self-test: clip_night opened a night with no token';
  end if;
end $$;

commit;
