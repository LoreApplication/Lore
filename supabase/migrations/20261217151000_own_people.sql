-- 20261217151000_own_people.sql
--
-- Your own People tab: everyone from your own nights, on Lore or not. Read-only. Creates functions
-- only: no table, row, policy, index or existing grant changes.
--
-- Why: circle() (20261217140000_circle.sql) only counts tagged Lore accounts with 2+ posted
-- nights in 12 months, so an account whose nights name people by typing them in ("with Sam and
-- Maya") or through invite links that haven't been claimed yet sees an empty People tab. This is
-- the owner-only view; a friend's view of your profile still uses circle(), unchanged, and typed
-- names are never shown to anyone but you.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as postgres, after his
-- OK. It needs no other new migration (it doesn't use circle()'s helpers). Until it is applied
-- the app's wrapper gets an error and keeps what it shows today.
--
-- One transaction: if the guard, a create or the self-test fails, nothing changes. Safe to re-run
-- (create or replace, same signatures, same grants).
--
-- Tests: supabase/tests/own_people.sql, pgTAP (CI: .github/workflows/db-tests.yml).
--
-- ---------------------------------------------------------------------------------------------
-- public.own_people(p_user uuid) returns jsonb
--   null unless p_user is the signed-in caller (nobody signed in, null p_user, or anyone else's
--   id: null, and nothing is read). Otherwise:
--     {"user_id": p_user,
--      "lore":        [{"user_id", "username", "display_name", "avatar_url",
--                       "nights_together", "last_night_at",
--                       "is_private", "i_follow", "last_night_title"}],
--      "not_on_lore": [{"name", "nights_together", "last_night_at",
--                       "can_resend", "invite_token", "invite_night_id"}]}
--   Both lists: nights_together desc, then last_night_at desc, then user_id / name; at most 200
--   each; [] when empty. last_night_at is "yyyy-MM-dd" (null if no night has a parseable date).
--
--   "Your nights": every night you own, posted or private ("Only me": they are yours, and only
--   you see this list), plus nights you are tagged on that you can read
--   (lore_private.caller_can_read_night, the same test as RLS: posted, no block with the owner,
--   and not a private account's night you don't follow), not by a tag across a block. A night
--   and its "Rank it too" copies are one night out (keyed coalesce(tagged_from_night_id, id)).
--
--   lore: everyone else on those nights (the owner, or a night_tags row: whole night or a stop),
--     with no 2-night or 12-month threshold. Not across a block: a tag between two people with a
--     block between them doesn't count, and anyone with a block either way with you is left out.
--     Deleted accounts are gone. A claimed invite is a night_tags row (claim_pending_night_tag),
--     so the person shows here, not under not_on_lore.
--     is_private: their account is private (users.is_private). i_follow: you follow them.
--     last_night_title: the title of the newest of those nights that you can read
--     (lore_private.caller_can_read_night), null when it has none; an unreadable night's title
--     is never returned.
--
--   not_on_lore: names, from nights you own only:
--     * the names in the night's typed "with" text (nights.person), split exactly as the app's
--       personNames() splits it (LoreCore WhoWasThereContacts.swift): whitespace collapsed, then
--       " and ", " And ", " AND ", " & " and "," separate names, each trimmed, empties dropped;
--       and kept only if it reads as a person (LoreCore isPersonName: has a letter, at most 40
--       characters, not "2 more");
--     * the display_name of your pending_night_tags rows on the night that are unclaimed and not
--       expired.
--     On each night a name is dropped when it is a tagged account's name on that night (as
--     WhoPeople reads it: display name, else username; every tag on the night, a blocked one
--     included, so a blocked person never comes back as a typed name) or the name of an invite
--     on that night that was claimed (that person is now an account). Names compare
--     case-insensitively with spaces collapsed (LoreCore whoKey); each name once per night.
--     Across nights the same name is one entry, spelled as on its most recent night.
--     can_resend: there is a live (unclaimed, unexpired) invite for that name on one of your
--     nights; invite_token / invite_night_id are the newest such invite's (your own row, which
--     RLS already lets you read), else null.
--
-- SECURITY DEFINER, STABLE, search_path = public (every name schema-qualified), as circle().
-- EXECUTE on public.own_people for authenticated only; the lore_private helpers for nobody but
-- their owner.

begin;

-- 0. Guard -------------------------------------------------------------------------------------
do $$
declare
  c text[];
begin
  foreach c slice 1 in array array[
    ['nights', 'person'], ['nights', 'visibility'], ['nights', 'tagged_from_night_id'],
    ['pending_night_tags', 'display_name'], ['pending_night_tags', 'claimed_by'],
    ['pending_night_tags', 'expires_at'], ['pending_night_tags', 'token'],
    ['night_tags', 'tagged_by'], ['users', 'display_name'], ['users', 'is_private'],
    ['follows', 'follower_id'], ['follows', 'following_id'], ['nights', 'title']
  ] loop
    if not exists (select 1 from pg_attribute a
                   where a.attrelid = to_regclass('public.' || c[1])
                     and a.attname = c[2]
                     and a.attnum > 0
                     and not a.attisdropped) then
      raise exception 'public.%.% is missing; own_people expects every earlier file in supabase/migrations applied. Nothing was changed.', c[1], c[2];
    end if;
  end loop;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null
     or to_regprocedure('lore_private.safe_date(text)') is null
     or to_regprocedure('lore_private.caller_can_read_night(uuid)') is null then
    raise exception 'lore_private.block_between / safe_date / caller_can_read_night are missing. Apply the earlier migrations first. Nothing was changed.';
  end if;
end $$;


-- 1. lore_private.person_names(p_person) ------------------------------------------------------
-- LoreCore personNames(): the names in a typed "with" text, in order.
create or replace function lore_private.person_names(p_person text)
returns table (name text, ord integer)
language sql
immutable
set search_path = pg_catalog
as $$
  with spaced as (
    select ' ' || btrim(regexp_replace(coalesce(p_person, ''), '\s+', ' ', 'g'), ' ') || ' ' as t
  ),
  joined as (
    select replace(replace(replace(replace(s.t, ' and ', ','), ' And ', ','), ' AND ', ','), ' & ', ',') as t
    from spaced s
  )
  select btrim(x.part, ' '), x.ord::integer
  from joined j
  cross join lateral unnest(string_to_array(j.t, ',')) with ordinality as x(part, ord)
  where btrim(x.part, ' ') <> '';
$$;

-- LoreCore whoKey(): single-spaced, lowercased.
create or replace function lore_private.who_key(p_name text)
returns text
language sql
immutable
set search_path = pg_catalog
as $$
  select lower(btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'), ' '));
$$;

-- LoreCore isPersonName(): has a letter, at most 40 characters, and not "2 more".
create or replace function lore_private.is_person_name(p_name text)
returns boolean
language sql
immutable
set search_path = pg_catalog
as $$
  select p_name ~ '[[:alpha:]]'
     and char_length(p_name) <= 40
     and lower(p_name) !~ '^[+-]?[0-9]+ more$';
$$;

revoke all on function lore_private.person_names(text) from public, anon, authenticated;
revoke all on function lore_private.who_key(text) from public, anon, authenticated;
revoke all on function lore_private.is_person_name(text) from public, anon, authenticated;


-- 2. public.own_people(p_user) ---------------------------------------------------------------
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
    select n.id, coalesce(n.tagged_from_night_id, n.id) as k, lore_private.safe_date(n.date) as d
    from public.nights n
    where n.user_id = v_uid
    union
    select n.id, coalesce(n.tagged_from_night_id, n.id), lore_private.safe_date(n.date)
    from public.night_tags t
    join public.nights n on n.id = t.night_id
    where t.tagged_user_id = v_uid
      and n.user_id <> v_uid
      and not lore_private.block_between(t.tagged_user_id, t.tagged_by)
      -- The same test as RLS: posted, no block with its owner, and not a private account's
      -- night the caller doesn't follow.
      and lore_private.caller_can_read_night(n.id)
  ),
  others as (
    select n.user_id as other_id, m.id as night_id, m.k, m.d
    from mine m
    join public.nights n on n.id = m.id
    union all
    select t.tagged_user_id, m.id, m.k, m.d
    from mine m
    join public.night_tags t on t.night_id = m.id
    where not lore_private.block_between(t.tagged_user_id, t.tagged_by)
  ),
  lore as (
    select o.other_id as user_id, u.username, u.display_name, u.avatar_url,
           coalesce(u.is_private, false) as is_private,
           exists (select 1 from public.follows f
                   where f.follower_id = v_uid and f.following_id = o.other_id) as i_follow,
           count(distinct o.k)::integer as nights_together,
           max(o.d) as last_night_at
    from others o
    join public.users u on u.id = o.other_id
    where o.other_id <> v_uid
      and not lore_private.block_between(v_uid, o.other_id)
    group by o.other_id, u.username, u.display_name, u.avatar_url, u.is_private
  ),
  -- "last: <night>" on the People card: the title of the newest night you share that you can
  -- read (lore_private.caller_can_read_night, the same test as RLS). Null when that night has no
  -- title; an unreadable night's title never shows.
  last_titles as (
    select distinct on (o.other_id) o.other_id, nullif(btrim(n.title), '') as title
    from others o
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
    -- Tagged accounts' names on the night (WhoPeople: display name, else username), all tags.
    select t.night_id,
           lore_private.who_key(case when coalesce(btrim(u.display_name), '') <> '' then u.display_name
                                     else u.username end) as key
    from public.night_tags t
    join own_nights o on o.id = t.night_id
    join public.users u on u.id = t.tagged_user_id
    union
    -- Invites on the night that were claimed: that person is an account now.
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


-- 3. Self-test (writes nothing; a failure undoes the whole file) -------------------------------
do $$
declare
  v_oid oid := to_regprocedure('public.own_people(uuid)')::oid;
  f text;
begin
  if v_oid is null then
    raise exception 'Self-test: public.own_people is missing';
  end if;
  if not (select p.prosecdef from pg_proc p where p.oid = v_oid)
     or (select p.provolatile from pg_proc p where p.oid = v_oid) <> 's' then
    raise exception 'Self-test: public.own_people should be SECURITY DEFINER and STABLE';
  end if;
  if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                 where p.oid = v_oid and c.setting = 'search_path=public') then
    raise exception 'Self-test: public.own_people search_path should be public';
  end if;
  if has_function_privilege('anon', v_oid, 'EXECUTE')
     or not has_function_privilege('authenticated', v_oid, 'EXECUTE') then
    raise exception 'Self-test: public.own_people grants are wrong (authenticated, never anon)';
  end if;
  if exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
             where p.oid = v_oid and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
    raise exception 'Self-test: PUBLIC can execute public.own_people';
  end if;
  foreach f in array array['lore_private.person_names(text)', 'lore_private.who_key(text)',
                           'lore_private.is_person_name(text)'] loop
    if has_function_privilege('anon', to_regprocedure(f), 'EXECUTE')
       or has_function_privilege('authenticated', to_regprocedure(f), 'EXECUTE') then
      raise exception 'Self-test: % should not be callable by the app roles', f;
    end if;
  end loop;
  if (select array_agg(name order by ord) from lore_private.person_names('Sam, Nia and Maya'))
     is distinct from array['Sam', 'Nia', 'Maya'] then
    raise exception 'Self-test: person_names does not split like personNames()';
  end if;
  if public.own_people(gen_random_uuid()) is not null then
    raise exception 'Self-test: own_people returned data without a signed-in user';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
