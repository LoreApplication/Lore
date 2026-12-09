-- Server-side badges: 16 kinds x 5 tiers (Bronze, Silver, Gold, Platinum, Diamond).
-- NOT applied. Ben reviews and applies (Ben OK'd server-side badges in #tasklist, Dec 9).
-- Design and thresholds: docs/server-badges.md. Nothing here changes an existing table.
--
-- The server decides when a badge is earned and saves it. Phones only read.
--   * badge_tiers      thresholds per kind (data, so tuning is an UPDATE, not a deploy)
--   * user_badges      one row per (user, kind, tier) earned, with earned_at. Earned badges
--                      are never removed, so deleting a night does not take one back.
--   * my_badge_progress()   live progress for the caller (value, tier, next threshold)
--   * refresh_my_badges()   recompute the caller's badges (backfill / pull to refresh)
--   * statement-level triggers on nights, stops, night_tags, night_photos, follows
--     award badges after a save. A failure in awarding only raises a warning: it must
--     never make a night fail to save.
--
-- Kinds (value counted): regular nights | critic ranked stops | explorer neighborhoods
-- (distinct stops.area) | on_a_roll longest run of weeks with a night | night_owl stops
-- between midnight and 5 AM | crew distinct friends you tagged | loyal most distinct months
-- one spot was logged | big_night nights with 5+ stops | storyteller nights with a photo |
-- weekend_warrior Fri/Sat nights | weeknight_hero Mon-Thu nights | early_bird stops from
-- 5 AM to before noon | plus_one nights a friend tagged you in | day_tripper stops outside NYC |
-- trailblazer spots you logged before a friend did | tastemaker friends who logged a spot
-- after you did.

create schema if not exists lore_private;
-- authenticated keeps USAGE on purpose: existing RLS policies call lore_private.block_between etc.
revoke all on schema lore_private from public, anon;

-- 1. Thresholds ---------------------------------------------------------------------
create table if not exists public.badge_tiers (
  kind      text     not null,
  tier      smallint not null check (tier between 1 and 5),
  threshold integer  not null check (threshold > 0),
  primary key (kind, tier)
);

insert into public.badge_tiers (kind, tier, threshold) values
  ('regular',        1, 5),  ('regular',        2, 15), ('regular',        3, 40), ('regular',        4, 100), ('regular',        5, 400),
  ('critic',         1, 10), ('critic',         2, 30), ('critic',         3, 75), ('critic',         4, 150), ('critic',         5, 500),
  ('explorer',       1, 3),  ('explorer',       2, 8),  ('explorer',       3, 20), ('explorer',       4, 40),  ('explorer',       5, 120),
  ('on_a_roll',      1, 2),  ('on_a_roll',      2, 5),  ('on_a_roll',      3, 10),  ('on_a_roll',      4, 26),  ('on_a_roll',      5, 104),
  ('night_owl',      1, 1),  ('night_owl',      2, 5),  ('night_owl',      3, 15), ('night_owl',      4, 40),  ('night_owl',      5, 150),
  ('crew',           1, 1),  ('crew',           2, 4),  ('crew',           3, 10),  ('crew',           4, 25),  ('crew',           5, 75),
  ('loyal',          1, 3),  ('loyal',          2, 6),  ('loyal',          3, 12), ('loyal',          4, 24),  ('loyal',          5, 48),
  ('big_night',      1, 1),  ('big_night',      2, 4),  ('big_night',      3, 10), ('big_night',      4, 25),  ('big_night',      5, 75),
  ('storyteller',    1, 3),  ('storyteller',    2, 10), ('storyteller',    3, 30), ('storyteller',    4, 75),  ('storyteller',    5, 250),
  ('weekend_warrior',1, 3),  ('weekend_warrior',2, 10), ('weekend_warrior',3, 25), ('weekend_warrior',4, 60),  ('weekend_warrior',5, 250),
  ('weeknight_hero', 1, 3),  ('weeknight_hero', 2, 10), ('weeknight_hero', 3, 25), ('weeknight_hero', 4, 60),  ('weeknight_hero', 5, 250),
  ('early_bird',     1, 3),  ('early_bird',     2, 10), ('early_bird',     3, 25), ('early_bird',     4, 60),  ('early_bird',     5, 250),
  ('plus_one',       1, 1),  ('plus_one',       2, 4),  ('plus_one',       3, 10),  ('plus_one',       4, 25),  ('plus_one',       5, 75),
  ('day_tripper',    1, 1),  ('day_tripper',    2, 4),  ('day_tripper',    3, 10), ('day_tripper',    4, 25),  ('day_tripper',    5, 75),
  ('trailblazer',    1, 1),  ('trailblazer',    2, 5),  ('trailblazer',    3, 15), ('trailblazer',    4, 40),  ('trailblazer',    5, 150),
  ('tastemaker',     1, 1),  ('tastemaker',     2, 5),  ('tastemaker',     3, 15), ('tastemaker',     4, 40),  ('tastemaker',     5, 150)
on conflict (kind, tier) do nothing;

alter table public.badge_tiers enable row level security;
drop policy if exists badge_tiers_read on public.badge_tiers;
create policy badge_tiers_read on public.badge_tiers for select to authenticated using (true);
revoke all on public.badge_tiers from public, anon, authenticated;
grant select on public.badge_tiers to authenticated;

-- 2. Earned badges ------------------------------------------------------------------
create table if not exists public.user_badges (
  user_id   uuid        not null references public.users (id) on delete cascade,
  kind      text        not null,
  tier      smallint    not null check (tier between 1 and 5),
  earned_at timestamptz not null default now(),
  primary key (user_id, kind, tier),
  foreign key (kind, tier) references public.badge_tiers (kind, tier)
);
create index if not exists user_badges_user_idx on public.user_badges (user_id);

-- Who may read someone's badges: the owner, or anyone who may view the profile
-- (private accounts stay private), unless either side has blocked the other.
create or replace function public.badges_can_view(p_owner uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select auth.uid() is not null
     and (
       p_owner = auth.uid()
       or (
         public.friend_profiles_can_view(p_owner)
         and not exists (
           select 1 from public.blocks b
           where (b.blocker_id = auth.uid() and b.blocked_id = p_owner)
              or (b.blocked_id = auth.uid() and b.blocker_id = p_owner)
         )
       )
     );
$$;
revoke all on function public.badges_can_view(uuid) from public, anon;
grant execute on function public.badges_can_view(uuid) to authenticated;

alter table public.user_badges enable row level security;
drop policy if exists user_badges_read on public.user_badges;
create policy user_badges_read on public.user_badges for select to authenticated
  using (public.badges_can_view(user_id));
-- No insert, update or delete policy, and no write grants: only the functions below write.
revoke all on public.user_badges from public, anon, authenticated;
grant select on public.user_badges to authenticated;

-- 3. Helpers --------------------------------------------------------------------------
-- nights.date is free text; only a leading yyyy-MM-dd counts. Never raises.
create or replace function lore_private.safe_date(p_text text)
returns date
language plpgsql
immutable
set search_path = pg_catalog
as $$
begin
  if p_text ~ '^\d{4}-\d{2}-\d{2}' then
    return left(p_text, 10)::date;
  end if;
  return null;
exception when others then
  return null;
end;
$$;

-- Friends = anyone linked by a follow in either direction, minus blocks either way.
create or replace function lore_private.friends_of(p_uid uuid)
returns table (friend_id uuid)
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select distinct x.other
  from (
    select f.following_id as other from public.follows f where f.follower_id = p_uid
    union
    select f.follower_id as other from public.follows f where f.following_id = p_uid
  ) x
  where x.other <> p_uid
    and not exists (
      select 1 from public.blocks b
      where (b.blocker_id = p_uid and b.blocked_id = x.other)
         or (b.blocked_id = p_uid and b.blocker_id = x.other)
    );
$$;

-- A spot is its lower-cased, space-collapsed name plus coordinates rounded to 4 places
-- (same idea as placeKey in LoreCore). No coordinates: the name alone.
create or replace function lore_private.place_key(p_name text, p_lat double precision, p_lng double precision)
returns text
language sql
immutable
set search_path = pg_catalog
as $$
  select regexp_replace(lower(btrim(coalesce(p_name, ''))), '\s+', ' ', 'g')
         || '|' || coalesce(round(p_lat::numeric, 4)::text, '')
         || '|' || coalesce(round(p_lng::numeric, 4)::text, '');
$$;

-- 4. The numbers ----------------------------------------------------------------------
-- One row per kind with the user's current value. Computed from the live tables.
create or replace function lore_private.badge_metrics(p_uid uuid)
returns table (kind text, value integer)
language sql
stable
security definer
set search_path = pg_catalog, public, lore_private
as $$
  with my_nights as (
    select n.id, n.created_at, lore_private.safe_date(n.date) as d
    from public.nights n where n.user_id = p_uid
  ),
  my_stops as (
    select s.*, mn.d as night_date, mn.created_at as night_created
    from public.stops s join my_nights mn on mn.id = s.night_id
  ),
  weeks as (
    select distinct ((d - date '2001-01-01') / 7) as w from my_nights where d is not null
  ),
  runs as (
    select w, w - row_number() over (order by w) as grp from weeks
  ),
  my_places as (
    select lore_private.place_key(name, latitude, longitude) as pk,
           min(night_created) as first_at
    from my_stops
    group by 1
  ),
  friends as (select friend_id from lore_private.friends_of(p_uid)),
  friend_places as (
    select fs.fid, lore_private.place_key(fs.name, fs.latitude, fs.longitude) as pk,
           min(fs.night_created) as first_at
    from (
      select n.user_id as fid, s.name, s.latitude, s.longitude, n.created_at as night_created
      from public.nights n
      join friends f on f.friend_id = n.user_id
      join public.stops s on s.night_id = n.id
    ) fs
    group by 1, 2
  ),
  spot_months as (
    select lore_private.place_key(name, latitude, longitude) as pk,
           count(distinct date_trunc('month', coalesce(night_date, night_created::date))) as months
    from my_stops
    group by 1
  )
  select 'regular', (select count(*) from my_nights)::int
  union all select 'critic', (select count(*) from my_stops where bucket is not null)::int
  union all select 'explorer', (select count(distinct lower(btrim(area))) from my_stops
                                where area is not null and btrim(area) <> '')::int
  union all select 'on_a_roll', coalesce((select max(c) from (select count(*) c from runs group by grp) r), 0)::int
  union all select 'night_owl', (select count(*) from my_stops
                                 where time_minutes is not null and time_minutes < 300)::int
  union all select 'crew', (select count(distinct t.tagged_user_id) from public.night_tags t
                            where t.tagged_by = p_uid and t.tagged_user_id <> p_uid)::int
  union all select 'loyal', coalesce((select max(months) from spot_months), 0)::int
  union all select 'big_night', (select count(*) from (
                                   select night_id from my_stops group by night_id having count(*) >= 5) b)::int
  union all select 'storyteller', (select count(distinct p.night_id) from public.night_photos p
                                   join my_nights mn on mn.id = p.night_id)::int
  union all select 'weekend_warrior', (select count(*) from my_nights
                                       where d is not null and extract(isodow from d) in (5, 6))::int
  union all select 'weeknight_hero', (select count(*) from my_nights
                                      where d is not null and extract(isodow from d) between 1 and 4)::int
  union all select 'early_bird', (select count(*) from my_stops
                                  where time_minutes is not null and time_minutes >= 300 and time_minutes < 720)::int
  union all select 'plus_one', (select count(distinct t.night_id) from public.night_tags t
                                where t.tagged_user_id = p_uid and t.tagged_by <> p_uid)::int
  -- Rough NYC box. A stop with coordinates outside it counts as a day trip.
  union all select 'day_tripper', (select count(*) from my_stops
                                   where latitude is not null and longitude is not null
                                     and not (latitude between 40.49 and 40.92
                                              and longitude between -74.27 and -73.68))::int
  -- Spots you logged first: a friend logged the same spot later, and none logged it before.
  union all select 'trailblazer', (select count(*) from my_places mp
                                   where exists (select 1 from friend_places fp
                                                 where fp.pk = mp.pk and fp.first_at > mp.first_at)
                                     and not exists (select 1 from friend_places fp
                                                     where fp.pk = mp.pk and fp.first_at <= mp.first_at))::int
  -- Friends who logged a spot after you did, one per friend and spot.
  union all select 'tastemaker', (select count(*) from friend_places fp
                                  join my_places mp on mp.pk = fp.pk
                                  where fp.first_at > mp.first_at)::int;
$$;

-- 5. Awarding -------------------------------------------------------------------------
-- Inserts every tier the user now qualifies for that they do not yet hold. Never revokes.
create or replace function lore_private.refresh_badges(p_uid uuid, p_kinds text[] default null)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, lore_private
as $$
declare
  v_new integer;
begin
  if p_uid is null or not exists (select 1 from public.users u where u.id = p_uid) then
    return 0;
  end if;
  with m as (
    select * from lore_private.badge_metrics(p_uid)
    where p_kinds is null or kind = any (p_kinds)
  ),
  ins as (
    insert into public.user_badges (user_id, kind, tier)
    select p_uid, t.kind, t.tier
    from public.badge_tiers t
    join m on m.kind = t.kind and m.value >= t.threshold
    on conflict do nothing
    returning 1
  )
  select count(*) into v_new from ins;
  return v_new;
end;
$$;
revoke all on function lore_private.refresh_badges(uuid, text[]) from public, anon, authenticated;

-- The caller's own backfill / refresh.
create or replace function public.refresh_my_badges()
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, lore_private
as $$
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  return lore_private.refresh_badges(auth.uid());
end;
$$;
revoke all on function public.refresh_my_badges() from public, anon;
grant execute on function public.refresh_my_badges() to authenticated;

-- Live progress: current value, tier held, and the next threshold (null at Diamond).
create or replace function public.my_badge_progress()
returns table (kind text, value integer, tier smallint, next_threshold integer)
language sql
stable
security definer
set search_path = pg_catalog, public, lore_private
as $$
  select m.kind, m.value,
         coalesce((select max(t.tier) from public.badge_tiers t
                   where t.kind = m.kind and m.value >= t.threshold), 0)::smallint,
         (select min(t.threshold) from public.badge_tiers t
          where t.kind = m.kind and m.value < t.threshold)
  from lore_private.badge_metrics(auth.uid()) m
  where auth.uid() is not null
  order by m.kind;
$$;
revoke all on function public.my_badge_progress() from public, anon;
grant execute on function public.my_badge_progress() to authenticated;

-- 6. Triggers -------------------------------------------------------------------------
-- Statement level with transition tables, so a night saved with 6 stops is one pass,
-- not six. A friend's new stop can earn YOU Tastemaker, so friends get that kind checked.
create or replace function lore_private.badges_after_nights()
returns trigger language plpgsql security definer
set search_path = pg_catalog, public, lore_private
as $$
declare r record;
begin
  begin
    for r in select distinct user_id as uid from new_rows loop
      perform lore_private.refresh_badges(r.uid);
    end loop;
  exception when others then
    raise warning 'badges: nights refresh failed: %', sqlerrm;
  end;
  return null;
end;
$$;

create or replace function lore_private.badges_after_stops()
returns trigger language plpgsql security definer
set search_path = pg_catalog, public, lore_private
as $$
declare r record;
begin
  begin
    for r in select distinct n.user_id as uid
             from new_rows s join public.nights n on n.id = s.night_id loop
      perform lore_private.refresh_badges(r.uid);
      perform lore_private.refresh_badges(f.friend_id, array['trailblazer', 'tastemaker'])
        from lore_private.friends_of(r.uid) f;
    end loop;
  exception when others then
    raise warning 'badges: stops refresh failed: %', sqlerrm;
  end;
  return null;
end;
$$;

create or replace function lore_private.badges_after_tags()
returns trigger language plpgsql security definer
set search_path = pg_catalog, public, lore_private
as $$
declare r record;
begin
  begin
    for r in select tagged_by as uid from new_rows
             union select tagged_user_id from new_rows loop
      perform lore_private.refresh_badges(r.uid, array['crew', 'plus_one']);
    end loop;
  exception when others then
    raise warning 'badges: tags refresh failed: %', sqlerrm;
  end;
  return null;
end;
$$;

create or replace function lore_private.badges_after_photos()
returns trigger language plpgsql security definer
set search_path = pg_catalog, public, lore_private
as $$
declare r record;
begin
  begin
    for r in select distinct user_id as uid from new_rows loop
      perform lore_private.refresh_badges(r.uid, array['storyteller']);
    end loop;
  exception when others then
    raise warning 'badges: photos refresh failed: %', sqlerrm;
  end;
  return null;
end;
$$;

create or replace function lore_private.badges_after_follows()
returns trigger language plpgsql security definer
set search_path = pg_catalog, public, lore_private
as $$
declare r record;
begin
  begin
    for r in select follower_id as uid from new_rows
             union select following_id from new_rows loop
      perform lore_private.refresh_badges(r.uid, array['trailblazer', 'tastemaker']);
    end loop;
  exception when others then
    raise warning 'badges: follows refresh failed: %', sqlerrm;
  end;
  return null;
end;
$$;

revoke all on function lore_private.badges_after_nights(), lore_private.badges_after_stops(),
  lore_private.badges_after_tags(), lore_private.badges_after_photos(),
  lore_private.badges_after_follows() from public, anon, authenticated;

drop trigger if exists badges_nights_ins on public.nights;
create trigger badges_nights_ins after insert on public.nights
  referencing new table as new_rows for each statement execute function lore_private.badges_after_nights();
drop trigger if exists badges_nights_upd on public.nights;
create trigger badges_nights_upd after update on public.nights
  referencing new table as new_rows for each statement execute function lore_private.badges_after_nights();

drop trigger if exists badges_stops_ins on public.stops;
create trigger badges_stops_ins after insert on public.stops
  referencing new table as new_rows for each statement execute function lore_private.badges_after_stops();
drop trigger if exists badges_stops_upd on public.stops;
create trigger badges_stops_upd after update on public.stops
  referencing new table as new_rows for each statement execute function lore_private.badges_after_stops();

drop trigger if exists badges_tags_ins on public.night_tags;
create trigger badges_tags_ins after insert on public.night_tags
  referencing new table as new_rows for each statement execute function lore_private.badges_after_tags();

drop trigger if exists badges_photos_ins on public.night_photos;
create trigger badges_photos_ins after insert on public.night_photos
  referencing new table as new_rows for each statement execute function lore_private.badges_after_photos();

drop trigger if exists badges_follows_ins on public.follows;
create trigger badges_follows_ins after insert on public.follows
  referencing new table as new_rows for each statement execute function lore_private.badges_after_follows();

-- 7. Backfill for everyone who already has data ---------------------------------------
select lore_private.refresh_badges(u.id) from public.users u;

-- Checks Ben can run after applying (read-only):
--   select kind, count(*) from public.badge_tiers group by kind;          -- 16 kinds x 5 rows
--   select * from public.user_badges order by user_id, kind, tier;
--   -- as a signed-in user: select * from public.my_badge_progress();
--   -- as anon: permission denied on user_badges, my_badge_progress, refresh_my_badges
--   -- a signed-in user cannot insert into user_badges (no grant, no policy)
