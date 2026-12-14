-- 20261214040000_overlap_shared_hardening.sql
--
-- Follow-ups from Ben's SQL review of #204 (overlapping nights, live as 20261214015225) and #227
-- (shared night contributions, live as 20261214015244). Non-blocking hardening; no table, column,
-- policy or grant is dropped, and no function signature or return shape changes.
--
-- NOT APPLIED. Ben's side applies it by hand, as postgres, after review. Apply it after #204 and
-- #227 (both live). One transaction; safe to re-run. Every function below was copied from its
-- live definition (pg_get_functiondef, Dec 13, read-only) and changed only where marked
-- "Dec 14 hardening". If #204's file is ever re-run, run this file again after it: #204 would put
-- back its own link_my_night and backfill (the Leave trigger in section 2 is not touched by #204
-- and keeps working either way).
--
-- 1. A tag links two people only when the tagged person let the tagger in.
--    Before: link_my_night treated anyone the caller tagged (and anyone who tagged the caller)
--    as a friend, and anyone can tag a public account, so tagging a public stranger and saving a
--    stop at a guessed venue and time linked their night (count 1, linked_group_id set), and put
--    the caller into their shared night. Rule now, for a tag from T (the night's owner) on P:
--      P follows T                         (the live push_targets_for_tag rule), or
--      P is a private account T follows    (a follow of a private account needs P's approval).
--    Both of link_my_night's tag paths use it: people the caller tagged on this night (tagger =
--    caller), and owners who tagged the caller on this date (tagger = that owner; the caller's
--    auto-run after a save is not consent to a stranger who tagged them). Mutual follows link as
--    before. Helper: lore_private.tag_links_people(tagger, tagged).
--    Audited, no change: set_stop_people writes tags but never sets linked_group_id from a tag
--    (its only group write moves a stop out), so its tags reach linking only through
--    link_my_night. add_stop_to_my_night links only the tagged person's own explicit add of a stop
--    the night's owner tagged them at (both sides acted). shared_night and caller_at_stop read
--    tags but never link.
--
-- 2. Leave is durable.
--    Leave is already recorded (lore_private.left_shared_nights, written by leave_shared_night,
--    #204 section 4b) and link_my_night already skips it. What relinked a left night was the
--    Rank it too backfill: re-running #204 calls lore_private.backfill_rank_it_too_links(), which
--    filled every null linked_group_id, including the ones Leave had just cleared. Now:
--      * backfill_rank_it_too_links skips a pair when either night is in left_shared_nights;
--      * a BEFORE UPDATE trigger on stops (stops_respect_leave) keeps linked_group_id null on a
--        left night unless the change is made by that night's owner (an explicit "+ Add to my
--        night"). It catches any path, including #204's old backfill on a re-run (no signed-in
--        user there) and another person's add_stop_to_my_night, which would otherwise start a
--        group on the left night's stop. The adder still gets their copy; it just isn't joined
--        to the stop on the night that was left.
--    To relink a left night on purpose: delete its row from lore_private.left_shared_nights.
--
-- 3. Contributed photo URLs: our Storage only.
--    add_shared_night_photo accepted any https host with the right path. It now accepts exactly
--    the URL the app builds (LoreApp/SupabaseAPI.swift: base + "/storage/v1/object/public/
--    night-photos/" + <uid>/<night>/<file>, uid and night lowercased):
--      https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/night-photos/<caller>/<night>/<file>
--    <file> is 1-100 of [A-Za-z0-9_.-], starting with a letter or digit (no "." or ".."), and
--    nothing after it (no query or fragment). Helper: lore_private.contributed_photo_url_ok.
--    Live has 13 night_photos rows, all already on this prefix (checked read-only).
--
-- 4. Digest: no private contributor named to someone who can't see them.
--    push_targets_for_shared_night_digest named the first contributor (actor) and counted
--    everyone. The nudge already leaves out a private account the recipient doesn't follow; the
--    digest now does the same: a contribution by a private account counts for a recipient only if
--    the recipient follows that account. Stricter default: QUESTION FOR BEN (PR body) whether the
--    digest should instead name them.
--
-- Not in this file (from the same reviews, flagged in the PR): the nudge reaching a tagged
-- stranger (needs a product call: the #227 suite expects co-tagged people to nudge each other
-- without following), and untagging hiding a photo only in shared_night_contributions.

begin;

set local lock_timeout = '5s';

-- 0. Guard: #204 and #227 are applied ---------------------------------------------------------------
do $$
begin
  if to_regclass('lore_private.left_shared_nights') is null
     or to_regprocedure('public.link_my_night(uuid)') is null
     or to_regprocedure('public.leave_shared_night(uuid)') is null
     or to_regprocedure('lore_private.backfill_rank_it_too_links()') is null
     or to_regprocedure('lore_private.core_place_key(text, double precision, double precision)') is null
     or to_regprocedure('lore_private.night_minutes(integer)') is null then
    raise exception 'Apply #204 (overlapping_nights) first. Nothing was changed.';
  end if;
  if to_regprocedure('public.add_shared_night_photo(uuid, text)') is null
     or to_regprocedure('public.push_targets_for_shared_night_digest(timestamptz, timestamptz)') is null
     or to_regprocedure('lore_private.shared_night_role(uuid, uuid)') is null
     or to_regprocedure('lore_private.shared_night_can_read(uuid, uuid)') is null then
    raise exception 'Apply #227 (shared_night_contributions) first. Nothing was changed.';
  end if;
end $$;


-- 1. Tags need a real relationship to link ---------------------------------------------------------

-- Does a tag from p_tagger on p_tagged count as a relationship? Yes when p_tagged follows
-- p_tagger (as live push_targets_for_tag), or p_tagged is a private account p_tagger follows
-- (that follow needed p_tagged's approval). No block check here: callers check blocks themselves.
create or replace function lore_private.tag_links_people(p_tagger uuid, p_tagged uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_tagger is not null and p_tagged is not null and p_tagger <> p_tagged
     and (exists (select 1 from public.follows f
                  where f.follower_id = p_tagged and f.following_id = p_tagger)
          or exists (select 1 from public.users u
                     join public.follows f on f.follower_id = p_tagger and f.following_id = u.id
                     where u.id = p_tagged and u.is_private));
$$;
revoke all on function lore_private.tag_links_people(uuid, uuid) from public, anon, authenticated;

-- Live body (#204 head 4f3b4c0) with the friends CTE's two tag paths gated (Dec 14 hardening).
create or replace function public.link_my_night(p_night uuid)
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid   uuid := auth.uid();
  v_night public.nights%rowtype;
  v_me_private boolean;
  r       record;
  v_mine  uuid;
  v_their uuid;
  v_done  uuid[] := '{}';
begin
  if v_uid is null then
    raise exception 'link_my_night: not signed in' using errcode = '42501';
  end if;
  select * into v_night from public.nights n where n.id = p_night;
  if v_night.id is null or v_night.user_id <> v_uid then
    raise exception 'link_my_night: not your night' using errcode = '42501';
  end if;
  if v_night.visibility <> 'public' or v_night.date is null then
    return 0;
  end if;
  -- Section 4b: the caller's setting is off, or they left this night's links.
  if not coalesce((select u.auto_link_nights from public.users u where u.id = v_uid), true)
     or exists (select 1 from lore_private.left_shared_nights l where l.night_id = p_night) then
    return 0;
  end if;

  -- Dec 13 security fix (Ben's review): see the theirs CTE below.
  v_me_private := coalesce((select u.is_private from public.users u where u.id = v_uid), false);

  -- Two friends saving the same night at once don't race.
  perform pg_advisory_xact_lock(hashtextextended('lore.link_night:' || v_night.date, 0));

  for r in
    with friends as (
      select f.following_id as uid
      from public.follows f
      join public.follows b on b.follower_id = f.following_id and b.following_id = v_uid
      where f.follower_id = v_uid
      union
      -- Dec 14 hardening: someone the caller tagged on this night, only if they let the caller
      -- in (follow the caller, or are a private account the caller follows). A tag alone is not
      -- a relationship: anyone can tag a public account.
      select t.tagged_user_id from public.night_tags t
      where t.night_id = p_night
        and lore_private.tag_links_people(v_uid, t.tagged_user_id)
      union
      -- Dec 14 hardening: an owner who tagged the caller on their night this date, only if the
      -- caller let them in (the caller's automatic run after a save is not consent to a stranger
      -- who tagged them).
      select n.user_id from public.night_tags t join public.nights n on n.id = t.night_id
      where t.tagged_user_id = v_uid and n.date = v_night.date
        and t.tagged_by = n.user_id
        and lore_private.tag_links_people(n.user_id, v_uid)
    ),
    mine as (
      select s.id, lore_private.core_place_key(s.name, s.latitude, s.longitude) as k,
             lore_private.night_minutes(s.time_minutes) as m
      from public.stops s
      where s.night_id = p_night and s.place_kind = 'venue' and s.time_minutes is not null
    ),
    theirs as (
      select s.id, s.created_at, lore_private.core_place_key(s.name, s.latitude, s.longitude) as k,
             lore_private.night_minutes(s.time_minutes) as m
      from public.nights n
      join friends fr on fr.uid = n.user_id
      join public.stops s on s.night_id = n.id
      where n.date = v_night.date
        and n.user_id <> v_uid
        and n.visibility = 'public'
        and not lore_private.block_between(v_uid, n.user_id)
        -- Dec 13 security fix (Ben's review). The friends set includes anyone the caller
        -- tagged, and anyone can tag a private account they don't follow; this function
        -- reads that person's stops as its owner, so a venue/time match used to link them
        -- (count 1, linked_group_id set) and tell the caller where a private account was.
        -- Both sides must be able to see each other's account:
        --   * the caller may see the friend (not a private account they don't follow), and
        --   * the friend may see the caller (a private caller is linked only with their
        --     followers), so a private account's own save never links them into the group
        --     of someone who can't see them (set_stop_people would hand that person its id).
        and public.friend_profiles_can_view(n.user_id)
        and (not v_me_private
             or exists (select 1 from public.follows f
                        where f.follower_id = n.user_id and f.following_id = v_uid))
        -- Section 4b: never auto-link to a friend with the setting off, or to a night they left.
        and coalesce((select u.auto_link_nights from public.users u where u.id = n.user_id), true)
        and not exists (select 1 from lore_private.left_shared_nights l where l.night_id = n.id)
        and s.place_kind = 'venue'
        and s.time_minutes is not null
    )
    select m.id as mine, t.id as theirs
    from mine m
    join theirs t on t.k = m.k
    where m.k is not null and abs(m.m - t.m) <= 90
    order by abs(m.m - t.m), t.created_at, t.id
  loop
    select s.linked_group_id into v_mine from public.stops s where s.id = r.mine;
    select s.linked_group_id into v_their from public.stops s where s.id = r.theirs;
    -- Never merge two groups (a stop someone was taken out of stays out).
    continue when v_mine is not null and v_their is not null;
    update public.stops s
    set linked_group_id = coalesce(v_mine, v_their, r.theirs)
    where s.id in (r.mine, r.theirs) and s.linked_group_id is null;
    v_done := v_done || r.mine;
  end loop;

  return (select count(distinct x)::integer from unnest(v_done) x);
end $$;


-- 2. Leave is durable ----------------------------------------------------------------------------

-- A left night's stop stays unlinked unless its owner links it (an explicit add). SECURITY
-- DEFINER to read lore_private.left_shared_nights; auth.uid() is still the signed-in user (it
-- reads the request's JWT claims), and null in a migration, so a backfill is always skipped.
create or replace function lore_private.stops_respect_leave()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (select 1
             from lore_private.left_shared_nights l
             join public.nights n on n.id = l.night_id
             where l.night_id = new.night_id
               and n.user_id is distinct from auth.uid()) then
    new.linked_group_id := null;
  end if;
  return new;
end $$;
revoke all on function lore_private.stops_respect_leave() from public, anon, authenticated;

drop trigger if exists stops_respect_leave on public.stops;
create trigger stops_respect_leave
  before update of linked_group_id on public.stops
  for each row
  when (old.linked_group_id is null and new.linked_group_id is not null)
  execute function lore_private.stops_respect_leave();

-- Live body (#204) with left nights skipped on both sides (Dec 14 hardening).
create or replace function lore_private.backfill_rank_it_too_links()
returns integer
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_count integer;
begin
  create temporary table if not exists overlap_backfill_pairs (copy_stop uuid, orig_stop uuid) on commit drop;
  truncate overlap_backfill_pairs;
  insert into overlap_backfill_pairs
  select distinct on (cs.id) cs.id, os.id
  from public.nights c
  join public.stops cs on cs.night_id = c.id
  join public.stops os on os.night_id = c.tagged_from_night_id
  where c.tagged_from_night_id is not null
    and cs.linked_group_id is null
    -- Dec 14 hardening: never relink a night whose owner tapped Leave, on either side.
    and not exists (select 1 from lore_private.left_shared_nights l
                    where l.night_id in (c.id, c.tagged_from_night_id))
    and (lore_private.core_place_key(cs.name, cs.latitude, cs.longitude)
           = lore_private.core_place_key(os.name, os.latitude, os.longitude)
         or cs.sort_order = os.sort_order)
  order by cs.id,
           coalesce(lore_private.core_place_key(cs.name, cs.latitude, cs.longitude)
                      = lore_private.core_place_key(os.name, os.latitude, os.longitude), false) desc,
           abs(coalesce(cs.sort_order, 0) - coalesce(os.sort_order, 0)),
           os.id;

  update public.stops s set linked_group_id = s.id
  where s.id in (select orig_stop from overlap_backfill_pairs) and s.linked_group_id is null;

  update public.stops s
  set linked_group_id = o.linked_group_id
  from overlap_backfill_pairs p
  join public.stops o on o.id = p.orig_stop
  where s.id = p.copy_stop and s.linked_group_id is null and o.linked_group_id is not null;
  get diagnostics v_count = row_count;
  return v_count;
end $$;
revoke all on function lore_private.backfill_rank_it_too_links() from public, anon, authenticated;


-- 3. Contributed photo URLs: our Storage host and the caller's own folder only ---------------------

-- The public URL the app builds for night-photos/<uid>/<night>/<file> (LoreApp/SupabaseAPI.swift,
-- addNightContributionPhoto), and nothing else. Case-sensitive: the app lowercases both ids and
-- Storage's folder policy compares them as text.
create or replace function lore_private.contributed_photo_url_ok(p_url text, p_uid uuid, p_night uuid)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(
    p_url is not null and p_uid is not null and p_night is not null
    and char_length(p_url) <= 600
    and p_url ~ ('^https://uuvmkntzriiwnrqbjdtg\.supabase\.co/storage/v1/object/public/night-photos/'
                 || p_uid::text || '/' || p_night::text || '/[A-Za-z0-9][A-Za-z0-9_.-]{0,99}$'),
    false);
$$;
revoke all on function lore_private.contributed_photo_url_ok(text, uuid, uuid) from public, anon, authenticated;

-- Live body (#227 head 1fe5d79) with the URL check replaced (Dec 14 hardening).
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
  -- Dec 14 hardening: our Storage host, the caller's folder under this night, nothing else.
  if not lore_private.contributed_photo_url_ok(p_url, v_uid, p_night_id) then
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


-- 4. Digest: a private contributor only for their followers -----------------------------------------

-- Live body (#227 head 1fe5d79) with the per-recipient author check (Dec 14 hardening).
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
                -- Dec 14 hardening, as the nudge's ranked_by: a private account's contribution
                -- counts (and can be named) only for someone who follows them.
                and (not coalesce((select au.is_private from public.users au where au.id = a.author), false)
                     or exists (select 1 from public.follows f
                                where f.follower_id = r.uid and f.following_id = a.author))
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


-- 5. Grants (create or replace keeps them; restated so a re-run can't drift) --------------------------
revoke all on function public.link_my_night(uuid) from public, anon;
grant execute on function public.link_my_night(uuid) to authenticated;
revoke all on function public.add_shared_night_photo(uuid, text) from public, anon;
grant execute on function public.add_shared_night_photo(uuid, text) to authenticated, service_role;
revoke all on function public.push_targets_for_shared_night_digest(timestamptz, timestamptz)
  from public, anon, authenticated;
grant execute on function public.push_targets_for_shared_night_digest(timestamptz, timestamptz)
  to service_role;


-- 6. Self-test (writes nothing; a failure undoes the whole file) -------------------------------------
do $$
declare
  f text;
  v_fn oid;
  v_uid constant uuid := '00000000-0000-4000-a000-000000000001';
  v_night constant uuid := '00000000-0000-4000-b000-000000000001';
  v_ok constant text := 'https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/night-photos/';
begin
  foreach f in array array[
    'public.link_my_night(uuid)', 'public.add_shared_night_photo(uuid, text)',
    'public.push_targets_for_shared_night_digest(timestamp with time zone, timestamp with time zone)',
    'lore_private.tag_links_people(uuid, uuid)', 'lore_private.stops_respect_leave()'
  ] loop
    v_fn := to_regprocedure(f)::oid;
    if v_fn is null then raise exception 'Self-test: % is missing', f; end if;
    if not (select p.prosecdef from pg_proc p where p.oid = v_fn) then
      raise exception 'Self-test: % should be SECURITY DEFINER', f;
    end if;
    if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) c(setting)
                   where p.oid = v_fn and c.setting like 'search_path=%') then
      raise exception 'Self-test: % has no pinned search_path', f;
    end if;
    if has_function_privilege('anon', v_fn, 'EXECUTE') then
      raise exception 'Self-test: anon can execute %', f;
    end if;
  end loop;
  if has_function_privilege('authenticated', 'lore_private.tag_links_people(uuid, uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'lore_private.stops_respect_leave()', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.push_targets_for_shared_night_digest(timestamptz, timestamptz)', 'EXECUTE')
     or not has_function_privilege('authenticated', 'public.link_my_night(uuid)', 'EXECUTE')
     or not has_function_privilege('authenticated', 'public.add_shared_night_photo(uuid, text)', 'EXECUTE') then
    raise exception 'Self-test: grants are wrong';
  end if;
  if not exists (select 1 from pg_trigger
                 where tgname = 'stops_respect_leave' and tgrelid = 'public.stops'::regclass
                   and not tgisinternal) then
    raise exception 'Self-test: stops_respect_leave trigger is missing';
  end if;
  if not lore_private.contributed_photo_url_ok(v_ok || v_uid || '/' || v_night || '/1765000000_1234.jpg', v_uid, v_night)
     or lore_private.contributed_photo_url_ok('https://evil.example/storage/v1/object/public/night-photos/'
                                              || v_uid || '/' || v_night || '/x.jpg', v_uid, v_night)
     or lore_private.contributed_photo_url_ok(v_ok || v_uid || '/' || v_night || '/..', v_uid, v_night)
     or lore_private.contributed_photo_url_ok(null, v_uid, v_night) then
    raise exception 'Self-test: contributed_photo_url_ok answers wrong';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
