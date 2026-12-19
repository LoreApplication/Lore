-- 20261217230000_privacy_audit_fixes.sql
--
-- Privacy audit, Dec 17 2026 (Noah): the code and SQL items that were still open on
-- claude/launch-1.0. Each section below is one audit item.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as postgres, after his
-- OK. Nothing in the app or CI sends this file to the live project.
--
-- It does NOT touch the night-photos bucket flag (20261217220000_night_photos_bucket_private.sql,
-- #328), which Ben applies only once testers are on the launch build. Section 1 is a read rule
-- on Storage; like every Storage read rule it only matters for signed links while the bucket is
-- still public, and it is safe to apply before or after #328.
--
-- One transaction: if the guard, any section or the self-test fails, nothing changes. Safe to
-- re-run (drop/create policy, create or replace, same signatures, same grants).
--
--   1. Storage, night-photos: a photo in someone else's folder under a night (a co-contributor's
--      photo, <contributor>/<night>/<file>) can't be read or signed by anyone with a block either
--      way with the NIGHT'S OWNER, or by a non-follower of a private owner. Before, the Storage
--      rules checked blocks and private accounts against the folder owner (the contributor) only,
--      and can_see_night lets anyone still tagged on the night through, so a blocked person whose
--      tag was left on the night could sign a co-contributor's photo.
--   2. nights.tagged_from_night_id: a server-side guard (BEFORE trigger). A signed-in client can
--      only link a night to a source night it is allowed to "Rank it too" from: not its own
--      night, the writer has a tag on the source that isn't hidden by a block, and there is no
--      block either way between the writer and the source's owner. Anything else is saved with
--      tagged_from_night_id = null (the night is kept, the link isn't), the same way
--      nights_respect_leave (20261215171341) treats a link to a night the person left. Before,
--      the app could write any night id there and appear in that night's "ranked by" lists.
--   3. compare_night: a tagged person who doesn't follow a private night owner gets no rows at
--      all (the night is unreadable to them under private_accounts_hide_nights). Before, they
--      got every other row (who else was there and how they ranked it), only the owner's row was
--      dropped. The held version (supabase/held/20261210150000_compare_night_private_anon.sql)
--      gets the same fix in the same commit, so applying it later doesn't bring the gap back.
--   4. own_people: a private account the caller doesn't follow is only counted from the caller's
--      OWN nights (where the caller put them on the night). Before, a private account the caller
--      merely shared someone else's night with was listed, with nights_together, last_night_at and
--      a title, which says where that private account has been. Private accounts on your own
--      nights still show (with the lock), as the People tab and its tests expect.
--   5. lore_private.friends_of(uuid) and lore_private.badge_metrics(uuid) still had PUBLIC
--      EXECUTE (Postgres's default; server_badges never revoked it). Both are SECURITY DEFINER
--      and take any user id: friends_of returns that user's follow graph. They are only called
--      from other SECURITY DEFINER functions (badge_metrics, refresh_badges, badges_after_stops,
--      my_badge_progress, refresh_follow_suggestions), which run as the owner, so PUBLIC, anon and
--      authenticated lose EXECUTE and service_role keeps it for the dashboard.
--   6. Storage, avatars: anon (the app's key with nobody signed in) can no longer list, sign or
--      read the row of any avatars file through row level security. Public avatar links
--      (/storage/v1/object/public/avatars/...) don't use row level security, so profile pictures
--      still show everywhere, signed in or not. Signed-in people are unchanged (their own-folder
--      upsert still works). The avatars read policy that let anon list was made in the dashboard
--      (it is not in the repo), so this adds a RESTRICTIVE rule for anon rather than guessing its
--      name to drop it.
--
-- Not changed: public.friend_profile still returns bio and taste tags for a private account to
-- every signed-in person. That is the written product rule (docs/privacy-policy.md: "Any signed-in
-- Lore user can see your name, @username, profile photo, bio and taste tags, and whether your
-- account is private"; docs/support-faq.md; docs/friend-profiles.md). Changing it is Ben's call
-- and needs the privacy policy and FAQ changed with it.
--
-- Rows already written: section 2 only guards new writes. To see existing links that would not
-- pass it now (read only; decide with Ben before changing any):
--   select c.id, c.user_id, c.tagged_from_night_id
--   from public.nights c join public.nights s on s.id = c.tagged_from_night_id
--   where s.user_id = c.user_id
--      or lore_private.block_between(c.user_id, s.user_id)
--      or not exists (select 1 from public.night_tags t
--                     where t.night_id = s.id and t.tagged_user_id = c.user_id
--                       and not lore_private.block_between(t.tagged_user_id, t.tagged_by));
--
-- Tests: supabase/tests/privacy_audit_fixes.sql (pgTAP), plus the updated section 10 of
-- supabase/tests/compare_night_tagged.sql. CI: .github/workflows/db-tests.yml. Never live.

begin;

-- 0. Guard ------------------------------------------------------------------------------------
do $$
declare
  f text;
begin
  foreach f in array array[
    'lore_private.block_between(uuid, uuid)', 'lore_private.night_blocked_for(uuid, uuid)',
    'public.friend_profiles_can_view(uuid)', 'public.friend_profiles_can_view_night(uuid)',
    'lore_private.caller_can_read_night(uuid)', 'lore_private.safe_date(text)',
    'public.compare_night(uuid)', 'public.own_people(uuid)',
    'lore_private.friends_of(uuid)', 'lore_private.badge_metrics(uuid)'
  ] loop
    if to_regprocedure(f) is null then
      raise exception '% is missing; this file expects every earlier file in supabase/migrations applied. Nothing was changed.', f;
    end if;
  end loop;
  if not exists (select 1 from pg_attribute a
                 where a.attrelid = 'public.nights'::regclass and a.attname = 'tagged_from_night_id'
                   and a.attnum > 0 and not a.attisdropped) then
    raise exception 'public.nights.tagged_from_night_id is missing. Nothing was changed.';
  end if;
end $$;


-- 1. Storage, night-photos: blocks and private accounts against the night's owner -------------
-- Restrictive: it only narrows what lore_night_photos_select allows. Your own folder always
-- passes (your own photo, even on a night whose owner later blocked you). A path whose second
-- folder isn't a night id passes unchanged; lore_night_photos_select already gives those to the
-- folder owner only. The night's owner passes both checks for their own night.
-- authenticated only: anon already gets no night-photos rows (lore_private_nights_hide_files_anon).
do $$
begin
  drop policy if exists lore_night_owner_hides_night_photos on storage.objects;
  create policy lore_night_owner_hides_night_photos on storage.objects
    as restrictive
    for select to authenticated
    using (
      bucket_id <> 'night-photos'
      or (storage.foldername(name))[1] = (select auth.uid())::text
      or case
           when (storage.foldername(name))[2]
                ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
             then not lore_private.night_blocked_for(((storage.foldername(name))[2])::uuid,
                                                     (select auth.uid()))
                  and public.friend_profiles_can_view_night(((storage.foldername(name))[2])::uuid)
           else true
         end
    );
exception when insufficient_privilege then
  raise warning 'Could not add the night-photos owner rule on Storage (%). The self-test below says so.', sqlerrm;
end $$;


-- 2. nights.tagged_from_night_id guard -------------------------------------------------------
-- Only for the app's roles. current_setting('role') is the role PostgREST switched to
-- (authenticated or anon); it stays the same inside SECURITY DEFINER functions, so the RPCs that
-- write the column for the caller (add_stop_to_my_night, rejoin_night) are checked too. Both
-- already require a tag and no block with the owner, so they pass. postgres and service_role
-- (the dashboard, migrations, test fixtures) are not checked.
create or replace function lore_private.nights_tagged_from_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_src_owner uuid;
begin
  if new.tagged_from_night_id is null then
    return new;
  end if;
  if tg_op = 'UPDATE' and new.tagged_from_night_id is not distinct from old.tagged_from_night_id then
    return new;   -- an edit of a night that is already linked: nothing new to check
  end if;
  if coalesce(pg_catalog.current_setting('role', true), 'none') not in ('authenticated', 'anon') then
    return new;
  end if;

  select n.user_id into v_src_owner
  from public.nights n
  where n.id = new.tagged_from_night_id;

  if v_src_owner is null
     or v_src_owner = new.user_id
     or new.tagged_from_night_id = new.id
     or lore_private.block_between(new.user_id, v_src_owner)
     or not exists (select 1 from public.night_tags t
                    where t.night_id = new.tagged_from_night_id
                      and t.tagged_user_id = new.user_id
                      and not lore_private.block_between(t.tagged_user_id, t.tagged_by)) then
    new.tagged_from_night_id := null;
  end if;
  return new;
end $$;

revoke all on function lore_private.nights_tagged_from_guard() from public, anon, authenticated;

-- Named to sort after nights_respect_leave (BEFORE triggers fire in name order), so a link that
-- one already cleared isn't checked again.
drop trigger if exists nights_tagged_from_guard on public.nights;
create trigger nights_tagged_from_guard
  before insert or update of tagged_from_night_id on public.nights
  for each row
  when (new.tagged_from_night_id is not null)
  execute function lore_private.nights_tagged_from_guard();


-- 3. compare_night: the private-account check on the night's owner ----------------------------
-- 20261210220651_compare_night_tagged.sql's body with one change, marked "Privacy audit": a
-- caller who isn't the owner also needs public.friend_profiles_can_view(owner). Same signature,
-- same eight columns, same grants. If the held nine-column version (status column) is already
-- live, this section changes nothing and says so: re-run the held file, which has the same fix.
do $do$
begin
  if exists (select 1 from pg_proc p
             where p.oid = to_regprocedure('public.compare_night(uuid)')
               and 'status' = any (coalesce(p.proargnames, '{}'::text[]))) then
    raise notice 'compare_night already has the status column (held 20261210150000 is live): not replaced here. Re-run supabase/held/20261210150000_compare_night_private_anon.sql, which has the same private-account fix.';
    return;
  end if;

  execute $fn$
    create or replace function public.compare_night(p_night_id uuid)
    returns table (
      user_id uuid,
      username text,
      display_name text,
      avatar_url text,
      night_id uuid,
      bucket text,
      rank_index integer,
      is_owner boolean
    )
    language sql
    stable
    security definer
    set search_path = pg_catalog, public, pg_temp
    as $$
      with caller as (select auth.uid() as uid),
      -- The night being compared: public, or the caller's own (#132).
      base as (
        select n.id, n.user_id
        from public.nights n
        cross join caller
        where n.id = p_night_id
          and (n.visibility = 'public' or n.user_id = caller.uid)
      ),
      -- The owner, or someone with a tag that isn't hidden by a block.
      allowed as (
        select 1
        from base, caller
        where caller.uid is not null
          and (
            base.user_id = caller.uid
            or (
              exists (
                select 1 from public.night_tags t
                where t.night_id = base.id and t.tagged_user_id = caller.uid
                  and not lore_private.block_between(t.tagged_user_id, t.tagged_by)
              )
              -- Privacy audit (Dec 17): a private account's night is unreadable to a
              -- non-follower (private_accounts_hide_nights), tagged or not, so they get no rows.
              and public.friend_profiles_can_view(base.user_id)
            )
          )
      ),
      -- Each tagged person's newest copy linked to this night (one per person).
      newest_copy as (
        select distinct on (n.user_id) n.user_id, n.id, n.bucket, n.rank_index, n.visibility
        from public.nights n
        join base on n.tagged_from_night_id = base.id
        where n.user_id <> base.user_id
          and exists (
            select 1 from public.night_tags t
            where t.night_id = base.id and t.tagged_user_id = n.user_id
              and not lore_private.block_between(t.tagged_user_id, t.tagged_by)
          )
        order by n.user_id, n.created_at desc nulls last, n.id
      ),
      ranked as (
        select n.user_id, n.id as night_id, n.bucket, n.rank_index, true as is_owner
        from public.nights n join base on base.id = n.id
        union all
        select n.user_id, n.id, n.bucket, n.rank_index, false
        from newest_copy n
        cross join caller
        where n.visibility = 'public' or n.user_id = caller.uid
      ),
      -- Tagged, no linked copy yet. Never the owner. The caller is included.
      not_ranked as (
        select distinct t.tagged_user_id as user_id
        from public.night_tags t
        join base on t.night_id = base.id
        where t.tagged_user_id <> base.user_id
          and not lore_private.block_between(t.tagged_user_id, t.tagged_by)
          and not exists (
            select 1 from public.nights n
            where n.tagged_from_night_id = base.id and n.user_id = t.tagged_user_id
          )
      ),
      mine as (
        select r.user_id, r.night_id, r.bucket, r.rank_index, r.is_owner, 0 as grp
        from ranked r
        union all
        select p.user_id, null::uuid, null::text, null::integer, false, 1 as grp
        from not_ranked p
      )
      select u.id, u.username, u.display_name, u.avatar_url,
             m.night_id, m.bucket, m.rank_index, m.is_owner
      from mine m
      join public.users u on u.id = m.user_id
      cross join caller
      where exists (select 1 from allowed)
        and not exists (
          select 1 from public.blocks b
          where (b.blocker_id = caller.uid and b.blocked_id = m.user_id)
             or (b.blocked_id = caller.uid and b.blocker_id = m.user_id)
        )
        and (m.user_id = caller.uid or public.friend_profiles_can_view(m.user_id))
      order by m.grp, m.is_owner desc,
               lower(coalesce(nullif(u.display_name, ''), u.username)), u.id;
    $$
  $fn$;

  revoke all on function public.compare_night(uuid) from public, anon;
  grant execute on function public.compare_night(uuid) to authenticated;
end
$do$;


-- 4. own_people: private accounts the caller doesn't follow, from the caller's own nights only --
-- 20261217151000_own_people.sql's body. Changes, marked "Privacy audit": `mine` and `others`
-- carry whether the caller owns the night, and `seen` keeps a row about a private account the
-- caller doesn't follow (friend_profiles_can_view) only when it comes from the caller's own
-- night. `lore` and `last_titles` read `seen`. The not_on_lore half is unchanged.
create or replace function public.own_people(p_user uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_result jsonb;
begin
  if v_uid is null or p_user is null or p_user <> v_uid then
    return null;
  end if;

  with
  -- Your nights: every night you own (any visibility), and posted nights you're tagged on.
  mine as (
    select n.id, coalesce(n.tagged_from_night_id, n.id) as k, lore_private.safe_date(n.date) as d,
           true as own
    from public.nights n
    where n.user_id = v_uid
    union
    select n.id, coalesce(n.tagged_from_night_id, n.id), lore_private.safe_date(n.date), false
    from public.night_tags t
    join public.nights n on n.id = t.night_id
    where t.tagged_user_id = v_uid
      and n.user_id <> v_uid
      and not lore_private.block_between(t.tagged_user_id, t.tagged_by)
      and lore_private.caller_can_read_night(n.id)
  ),
  others as (
    select n.user_id as other_id, m.id as night_id, m.k, m.d, m.own
    from mine m
    join public.nights n on n.id = m.id
    union all
    select t.tagged_user_id, m.id, m.k, m.d, m.own
    from mine m
    join public.night_tags t on t.night_id = m.id
    where not lore_private.block_between(t.tagged_user_id, t.tagged_by)
  ),
  -- Privacy audit (Dec 17): a private account you don't follow counts only from nights you own
  -- (you put them there). Nothing about them comes from anyone else's night.
  seen as (
    select o.*
    from others o
    where o.own
       or public.friend_profiles_can_view(o.other_id)
  ),
  lore as (
    select o.other_id as user_id, u.username, u.display_name, u.avatar_url,
           coalesce(u.is_private, false) as is_private,
           exists (select 1 from public.follows f
                   where f.follower_id = v_uid and f.following_id = o.other_id) as i_follow,
           count(distinct o.k)::integer as nights_together,
           max(o.d) as last_night_at
    from seen o
    join public.users u on u.id = o.other_id
    where o.other_id <> v_uid
      and not lore_private.block_between(v_uid, o.other_id)
    group by o.other_id, u.username, u.display_name, u.avatar_url, u.is_private
  ),
  last_titles as (
    select distinct on (o.other_id) o.other_id, nullif(btrim(n.title), '') as title
    from seen o
    join public.nights n on n.id = o.night_id
    where lore_private.caller_can_read_night(n.id)
    order by o.other_id, o.d desc nulls last, n.created_at desc nulls last, n.id
  ),
  -- Names, per night you own.
  own_nights as (
    select n.id, coalesce(n.tagged_from_night_id, n.id) as k, lore_private.safe_date(n.date) as d,
           n.person, n.created_at
    from public.nights n
    where n.user_id = v_uid
  ),
  typed as (
    select o.id as night_id, pn.name, 1 as src
    from own_nights o
    cross join lateral lore_private.person_names(o.person) pn
    where lore_private.is_person_name(pn.name)
  ),
  invited as (
    select p.night_id, btrim(regexp_replace(p.display_name, '\s+', ' ', 'g'), ' ') as name, 2 as src
    from public.pending_night_tags p
    join own_nights o on o.id = p.night_id
    where p.inviter_id = v_uid
      and p.claimed_by is null
      and p.expires_at > now()
  ),
  taken as (
    select t.night_id,
           lore_private.who_key(case when coalesce(btrim(u.display_name), '') <> '' then u.display_name
                                     else u.username end) as key
    from public.night_tags t
    join own_nights o on o.id = t.night_id
    join public.users u on u.id = t.tagged_user_id
    union
    select p.night_id, lore_private.who_key(p.display_name)
    from public.pending_night_tags p
    join own_nights o on o.id = p.night_id
    where p.claimed_by is not null
  ),
  named as (
    select distinct on (x.night_id, lore_private.who_key(x.name))
           x.night_id, x.name, lore_private.who_key(x.name) as key
    from (select * from typed union all select * from invited) x
    where lore_private.who_key(x.name) <> ''
      and not exists (select 1 from taken tk
                      where tk.night_id = x.night_id and tk.key = lore_private.who_key(x.name))
    order by x.night_id, lore_private.who_key(x.name), x.src
  ),
  named_nights as (
    select nm.key, nm.name, o.k, o.d, o.created_at, o.id as night_id
    from named nm
    join own_nights o on o.id = nm.night_id
  ),
  live_invites as (
    select distinct on (lore_private.who_key(p.display_name))
           lore_private.who_key(p.display_name) as key, p.token, p.night_id
    from public.pending_night_tags p
    join own_nights o on o.id = p.night_id
    where p.inviter_id = v_uid
      and p.claimed_by is null
      and p.expires_at > now()
    order by lore_private.who_key(p.display_name), p.created_at desc, p.id
  ),
  not_on_lore as (
    select g.key,
           (select nn.name from named_nights nn where nn.key = g.key
            order by nn.d desc nulls last, nn.created_at desc nulls last, nn.night_id limit 1) as name,
           g.nights_together, g.last_night_at,
           li.token, li.night_id as invite_night_id
    from (select nn.key, count(distinct nn.k)::integer as nights_together, max(nn.d) as last_night_at
          from named_nights nn group by nn.key) g
    left join live_invites li on li.key = g.key
  )
  select jsonb_build_object(
    'user_id', p_user,
    'lore', coalesce((
      select jsonb_agg(jsonb_build_object(
               'user_id', l.user_id,
               'username', l.username,
               'display_name', l.display_name,
               'avatar_url', l.avatar_url,
               'nights_together', l.nights_together,
               'last_night_at', to_char(l.last_night_at, 'YYYY-MM-DD'),
               'is_private', l.is_private,
               'i_follow', l.i_follow,
               'last_night_title', l.last_night_title)
             order by l.nights_together desc, l.last_night_at desc nulls last, l.user_id)
      from (select lo.*, lt.title as last_night_title
            from lore lo
            left join last_titles lt on lt.other_id = lo.user_id
            order by lo.nights_together desc, lo.last_night_at desc nulls last, lo.user_id
            limit 200) l), '[]'::jsonb),
    'not_on_lore', coalesce((
      select jsonb_agg(jsonb_build_object(
               'name', x.name,
               'nights_together', x.nights_together,
               'last_night_at', to_char(x.last_night_at, 'YYYY-MM-DD'),
               'can_resend', x.token is not null,
               'invite_token', x.token,
               'invite_night_id', x.invite_night_id)
             order by x.nights_together desc, x.last_night_at desc nulls last, x.key)
      from (select * from not_on_lore
            order by nights_together desc, last_night_at desc nulls last, key
            limit 200) x), '[]'::jsonb)
  )
  into v_result;

  return v_result;
end
$$;

revoke all on function public.own_people(uuid) from public, anon;
grant execute on function public.own_people(uuid) to authenticated;


-- 5. PUBLIC EXECUTE on two private functions -------------------------------------------------
revoke all on function lore_private.friends_of(uuid) from public, anon, authenticated;
revoke all on function lore_private.badge_metrics(uuid) from public, anon, authenticated;
grant execute on function lore_private.friends_of(uuid) to service_role;
grant execute on function lore_private.badge_metrics(uuid) to service_role;


-- 6. Storage, avatars: no listing for anon ------------------------------------------------------
-- RESTRICTIVE for anon on the whole table: whatever permissive read policy the dashboard made,
-- anon gets no avatars rows through row level security (list, sign, object info). No function
-- call, so it can't make anon Storage calls fail on a missing EXECUTE. Public links
-- (/object/public/avatars/...) skip row level security and keep working.
do $$
begin
  drop policy if exists lore_avatars_hide_from_anon on storage.objects;
  create policy lore_avatars_hide_from_anon on storage.objects
    as restrictive
    for select to anon
    using (bucket_id <> 'avatars');
exception when insufficient_privilege then
  raise warning 'Could not add the avatars anon rule on Storage (%). The self-test below says so.', sqlerrm;
end $$;


-- 7. Self-test (writes nothing; a failure undoes the whole file) -----------------------------
do $$
declare
  f text;
begin
  -- 1 and 6: the Storage rules, when this role could create them.
  if not exists (select 1 from pg_policies p
                 where p.schemaname = 'storage' and p.tablename = 'objects'
                   and p.policyname = 'lore_night_owner_hides_night_photos'
                   and p.permissive = 'RESTRICTIVE') then
    raise warning 'Self-test: lore_night_owner_hides_night_photos is not on storage.objects. Apply section 1 as the Storage table owner.';
  end if;
  if not exists (select 1 from pg_policies p
                 where p.schemaname = 'storage' and p.tablename = 'objects'
                   and p.policyname = 'lore_avatars_hide_from_anon'
                   and p.permissive = 'RESTRICTIVE') then
    raise warning 'Self-test: lore_avatars_hide_from_anon is not on storage.objects. Apply section 6 as the Storage table owner.';
  end if;

  -- 2: the trigger, enabled, on the trigger function.
  if not exists (select 1 from pg_trigger g
                 where g.tgrelid = 'public.nights'::regclass
                   and g.tgname = 'nights_tagged_from_guard'
                   and not g.tgisinternal and g.tgenabled <> 'D'
                   and g.tgfoid = 'lore_private.nights_tagged_from_guard()'::regprocedure) then
    raise exception 'Self-test: the nights_tagged_from_guard trigger is missing or disabled';
  end if;

  -- 3: compare_night still has the words #132's section 5 looks for, and authenticated-only grants.
  if not exists (select 1 from pg_proc p
                 where p.oid = 'public.compare_night(uuid)'::regprocedure
                   and p.prosrc ~ 'not_ranked' and p.prosrc ~ 'visibility'
                   and p.prosrc ~ 'friend_profiles_can_view\(base\.user_id\)') then
    if exists (select 1 from pg_proc p
               where p.oid = 'public.compare_night(uuid)'::regprocedure
                 and 'status' = any (coalesce(p.proargnames, '{}'::text[]))) then
      -- Section 3 left the live held version alone; the rest of this file still applies.
      raise warning 'Self-test: the live compare_night (held version) lacks the private-account check. Re-run supabase/held/20261210150000_compare_night_private_anon.sql from this commit.';
    else
      raise exception 'Self-test: compare_night is missing the private-account check on the owner';
    end if;
  end if;

  -- 3, 4 and 5: grants.
  foreach f in array array['public.compare_night(uuid)', 'public.own_people(uuid)'] loop
    if has_function_privilege('anon', to_regprocedure(f), 'EXECUTE')
       or not has_function_privilege('authenticated', to_regprocedure(f), 'EXECUTE')
       or exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
                  where p.oid = to_regprocedure(f) and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
      raise exception 'Self-test: % grants are wrong (authenticated only)', f;
    end if;
  end loop;
  foreach f in array array['lore_private.friends_of(uuid)', 'lore_private.badge_metrics(uuid)',
                           'lore_private.nights_tagged_from_guard()'] loop
    if has_function_privilege('anon', to_regprocedure(f), 'EXECUTE')
       or has_function_privilege('authenticated', to_regprocedure(f), 'EXECUTE')
       or exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
                  where p.oid = to_regprocedure(f) and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
      raise exception 'Self-test: % is still callable by PUBLIC, anon or authenticated', f;
    end if;
  end loop;

  if public.own_people(gen_random_uuid()) is not null then
    raise exception 'Self-test: own_people returned data without a signed-in user';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
