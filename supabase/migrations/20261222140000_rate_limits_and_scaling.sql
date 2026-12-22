-- 20261222140000_rate_limits_and_scaling.sql
--
-- Second pass of the Dec 22 2026 audit of the Supabase backend: limits on how fast one account can
-- write, a cap on new-night pushes, and two reads that no longer grow with every account and night.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as postgres, after
-- 20261222130000_supabase_security_perf_audit.sql. It neither needs nor touches the held
-- 20261217220000_night_photos_bucket_private.sql. One transaction: if the guard, the self-test or
-- anything else fails, nothing changes. Safe to re-run (it rebuilds the two summary tables).
--
-- No RPC changes its name, arguments, grants or answer shape, so every app build keeps working.
--
-- What changes
--   1. Hourly caps on what one account writes (audit O4). Over the cap the insert fails with P0001;
--      the app keeps an unsent night in its outbox and sends it later. Set above the busiest real
--      use found in the app:
--        comments      120
--        likes         500
--        follows       400   follows and follow requests. "Select all" on the contacts screen can
--                            follow 300 people in one tap (match_contacts answers at most 300).
--        tags          600   night_tags and pending_night_tags. 30 imported nights with 10 friends
--                            on each is 300, and someone tagged stop by stop is one row per stop.
--        nights         60   nights dated within the last 2 days
--        past_nights   200   older ones, counted apart: "Add past nights" saves up to 30 a pass
--                            and "Look further back" starts another
--      Only the caller's own rows count. Accepting requests, going public, claiming an invite and
--      rejoining a night write rows in other people's names, and those don't. Calls with no
--      signed-in user (service_role, the SQL editor, jobs) aren't counted either.
--      The count is kept in lore_private.hourly_writes, not read from created_at: the app roles may
--      set created_at on nights, follows and night_tags, and may delete their rows, so counting the
--      rows themselves could be passed by backdating or by deleting and adding again.
--   2. At most 5 new-night pushes per author in an hour and 10 in 24 hours (audit O5). A night past
--      that still shows in every feed. Tags have their own push and aren't part of this.
--   3. match_contact_hashes looks numbers up in an index instead of hashing every account's (O6).
--   4. The city rank reads one small row per person instead of every public night (O7). Triggers
--      keep the rows exact as nights and stops change, so ranks are as live as before.
--   5. Four indexes a longer one already covers are dropped (O18); own_people's search_path is
--      empty, like the functions around it (O19).
--
-- Tune with, for example:
--   update public.algo_params set value = 800 where key = 'hourly_cap_tags';
--
-- Locks: writes to users, nights and stops wait while the two summary tables are filled (moments
-- at today's size); reads don't, except for the instant each old index is dropped.
--
-- Re-running an older file puts its version of a function back: 20261214154032 (pushes),
-- 20261216053000 and 20261217231500 (city rank), 20261217230000 (own_people), 20261220050100
-- (match_contact_hashes). Run this one again after any of them.
--
-- Tests: supabase/tests/rate_limits_and_scaling.sql.

begin;

set local lock_timeout = '10s';

-- 0. Guard ------------------------------------------------------------------------------------
do $$
declare
  v_missing text;
begin
  select string_agg(x.what, ', ') into v_missing
  from (values
    ('public.night_likes',          to_regclass('public.night_likes') is not null),
    ('public.night_comments',       to_regclass('public.night_comments') is not null),
    ('public.follow_requests',      to_regclass('public.follow_requests') is not null),
    ('public.night_tags',           to_regclass('public.night_tags') is not null),
    ('public.pending_night_tags',   to_regclass('public.pending_night_tags') is not null),
    ('public.blocks',               to_regclass('public.blocks') is not null),
    ('public.algo_params',          to_regclass('public.algo_params') is not null),
    ('lore_private.param(text, numeric)',
                                    to_regprocedure('lore_private.param(text, numeric)') is not null),
    ('lore_private.phone_hash(text) (20261220050100)',
                                    to_regprocedure('lore_private.phone_hash(text)') is not null),
    ('public.match_contact_hashes(text[]) (20261220050100)',
                                    to_regprocedure('public.match_contact_hashes(text[])') is not null),
    ('lore_private.push_night_is_quiet(uuid) (20261214154032)',
                                    to_regprocedure('lore_private.push_night_is_quiet(uuid)') is not null),
    ('public.my_city_rank() (20261216053000)',
                                    to_regprocedure('public.my_city_rank()') is not null),
    ('lore_private.city_rank_bucket_for(uuid) (20261217231500)',
                                    to_regprocedure('lore_private.city_rank_bucket_for(uuid)') is not null),
    ('public.own_people(uuid) (20261217230000)',
                                    to_regprocedure('public.own_people(uuid)') is not null),
    ('public.app_errors_user_id_created_at_idx (20261222130000)',
                                    to_regclass('public.app_errors_user_id_created_at_idx') is not null)
  ) as x(what, present)
  where not x.present;
  if v_missing is not null then
    raise exception 'Apply the earlier migrations first. Missing: %. Nothing was changed.', v_missing;
  end if;
end $$;


-- 1. Hourly caps ----------------------------------------------------------------------------------
insert into public.algo_params (key, value, later_value, note) values
  ('hourly_cap_comments',    120, 120, 'Comments one account can write in an hour (audit O4)'),
  ('hourly_cap_likes',       500, 500, 'Likes one account can add in an hour (audit O4)'),
  ('hourly_cap_follows',     400, 400, 'Follows and follow requests one account can make in an hour (audit O4); "Select all" can make 300 at once'),
  ('hourly_cap_tags',        600, 600, 'Night tags and pending invites one account can add in an hour (audit O4)'),
  ('hourly_cap_nights',       60,  60, 'Nights dated within the last 2 days one account can save in an hour (audit O4)'),
  ('hourly_cap_past_nights', 200, 200, 'Older nights one account can save in an hour, counted apart for "Add past nights" (audit O4)'),
  ('night_push_hourly_cap',    5,   5, 'New-night pushes one author can send in an hour (audit O5)'),
  ('night_push_daily_cap',    10,  10, 'New-night pushes one author can send in 24 hours (audit O5)')
on conflict (key) do nothing;

-- One row per person, kind of write and minute; at most 61 of each kind, the old ones deleted on
-- the next write. The primary key serves every lookup.
create table if not exists lore_private.hourly_writes (
  user_id uuid not null references auth.users (id) on delete cascade,
  kind    text not null,
  minute  timestamptz not null,
  writes  integer not null,
  primary key (user_id, kind, minute)
);
alter table lore_private.hourly_writes enable row level security;
revoke all on table lore_private.hourly_writes from public, anon, authenticated;

-- Trigger arguments: the column that says who is writing, and the kind of write.
create or replace function lore_private.hourly_write_cap()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_kind   text := tg_argv[1];
  v_minute timestamptz := pg_catalog.date_trunc('minute', pg_catalog.now());
  v_used   bigint;
begin
  -- Not a call from the app, or a row in someone else's name: a function that writes for them, or
  -- a forged one, which the policies refuse.
  if v_uid is null or (pg_catalog.to_jsonb(new) ->> tg_argv[0])::uuid is distinct from v_uid then
    return new;
  end if;
  if v_kind = 'nights' and lore_private.push_is_past_night(pg_catalog.to_jsonb(new) ->> 'date', pg_catalog.now()) then
    v_kind := 'past_nights';
  end if;

  -- One at a time per person and kind, so calls at once can't all pass the count.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('lore.hourly_writes:' || v_kind || ':' || v_uid::text, 0));

  delete from lore_private.hourly_writes w
  where w.user_id = v_uid and w.kind = v_kind and w.minute < v_minute - interval '1 hour';
  insert into lore_private.hourly_writes as w (user_id, kind, minute, writes)
  values (v_uid, v_kind, v_minute, 1)
  on conflict (user_id, kind, minute) do update set writes = w.writes + 1;

  select pg_catalog.sum(w.writes) into v_used
  from lore_private.hourly_writes w
  where w.user_id = v_uid and w.kind = v_kind;
  -- No setting, no cap. A refused insert rolls its own count back.
  if v_used > lore_private.param('hourly_cap_' || v_kind, 'Infinity') then
    raise exception 'Too many % in the last hour. Try again later.', pg_catalog.replace(v_kind, '_', ' ')
      using errcode = 'P0001', hint = 'hourly_cap_' || v_kind;
  end if;
  return new;
end $$;

revoke all on function lore_private.hourly_write_cap() from public, anon, authenticated;

create or replace trigger night_comments_hourly_cap before insert on public.night_comments
  for each row execute function lore_private.hourly_write_cap('user_id', 'comments');
create or replace trigger night_likes_hourly_cap before insert on public.night_likes
  for each row execute function lore_private.hourly_write_cap('user_id', 'likes');
create or replace trigger follows_hourly_cap before insert on public.follows
  for each row execute function lore_private.hourly_write_cap('follower_id', 'follows');
create or replace trigger follow_requests_hourly_cap before insert on public.follow_requests
  for each row execute function lore_private.hourly_write_cap('requester_id', 'follows');
create or replace trigger night_tags_hourly_cap before insert on public.night_tags
  for each row execute function lore_private.hourly_write_cap('tagged_by', 'tags');
create or replace trigger pending_night_tags_hourly_cap before insert on public.pending_night_tags
  for each row execute function lore_private.hourly_write_cap('inviter_id', 'tags');
create or replace trigger nights_hourly_cap before insert on public.nights
  for each row execute function lore_private.hourly_write_cap('user_id', 'nights');


-- 2. New-night pushes per author ----------------------------------------------------------------------
-- One row per night that was announced. Deleting the night empties night_id and keeps the row, so
-- its place stays used, and the same id added again needs a new one.
create table if not exists lore_private.night_push_log (
  id        bigint generated always as identity primary key,
  author_id uuid not null references public.users (id) on delete cascade,
  night_id  uuid unique references public.nights (id) on update cascade on delete set null,
  pushed_at timestamptz not null default now()
);
create index if not exists night_push_log_author_idx
  on lore_private.night_push_log (author_id, pushed_at desc);
alter table lore_private.night_push_log enable row level security;
revoke all on table lore_private.night_push_log from public, anon, authenticated;

-- The same devices as 20261214154032, for at most so many nights. VOLATILE now, because it records
-- the night it answers for. push-notify may ask several times about one night (a page of 1,000
-- devices each): once recorded, a night always gets its answer.
create or replace function public.push_targets_for_night(p_night_id uuid)
returns table (user_id uuid, token text, environment text,
               actor text, night_id uuid, night_title text)
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $body$
#variable_conflict use_column
declare
  v_author uuid;
  v_logged boolean;
  v_rows   bigint;
begin
  select n.user_id into v_author
  from public.nights n
  where n.id = p_night_id
    and n.visibility = 'public'
    and not lore_private.push_night_is_quiet(n.id);
  if v_author is null then
    return;
  end if;

  -- One night at a time per author, so nights saved together can't all pass the count.
  perform pg_advisory_xact_lock(hashtextextended('lore.night_push:' || v_author::text, 0));
  v_logged := exists (select 1 from lore_private.night_push_log l where l.night_id = p_night_id);
  if not v_logged and exists (
       select 1
       from lore_private.night_push_log l
       where l.author_id = v_author and l.pushed_at > now() - interval '24 hours'
       having count(*) >= lore_private.param('night_push_daily_cap', 10)
           or count(*) filter (where l.pushed_at > now() - interval '1 hour')
              >= lore_private.param('night_push_hourly_cap', 5)) then
    return;
  end if;

  return query
    select distinct d.user_id, d.token, d.environment,
           u.username::text, n.id, n.title::text
    from public.nights n
    join public.users u on u.id = n.user_id
    join public.follows f on f.following_id = n.user_id
                         and f.follower_id <> n.user_id
    cross join lateral (
      select t.user_id, t.token, t.environment
      from public.device_tokens t
      where t.user_id = f.follower_id
      order by t.updated_at desc
      limit 5
    ) d
    where n.id = p_night_id
      and n.visibility = 'public'
      and not exists (select 1
                      from public.night_tags g
                      where g.night_id = n.id
                        and g.tagged_user_id = f.follower_id);
  get diagnostics v_rows = row_count;

  -- A night nobody hears about uses no place.
  if v_rows > 0 and not v_logged then
    insert into lore_private.night_push_log (author_id, night_id) values (v_author, p_night_id);
    delete from lore_private.night_push_log l
    where l.author_id = v_author and l.pushed_at < now() - interval '2 days';
  end if;
end
$body$;

revoke execute on function public.push_targets_for_night(uuid) from public, anon, authenticated;
grant execute on function public.push_targets_for_night(uuid) to service_role;


-- 3. Phone hashes, kept ready ------------------------------------------------------------------------------
-- What match_contact_hashes compares. Only accounts whose number can be read have a row. The table
-- holds nothing public.users.phone doesn't already say. If phone_e164 or phone_hash ever changes,
-- run this file again to rebuild it.
create table if not exists lore_private.user_phone_hashes (
  user_id    uuid primary key references public.users (id) on delete cascade,
  phone_hash text not null
);
create index if not exists user_phone_hashes_phone_hash_idx
  on lore_private.user_phone_hashes (phone_hash);
alter table lore_private.user_phone_hashes enable row level security;
revoke all on table lore_private.user_phone_hashes from public, anon, authenticated;

-- SECURITY DEFINER, so whoever signs up needs no right to the table or to phone_hash. (An index on
-- phone_hash(phone) would run it as them, and sign-up would fail.) A deleted account's row goes with
-- the foreign key.
create or replace function lore_private.users_phone_hash_sync()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_hash text := lore_private.phone_hash(new.phone);
begin
  if v_hash is null then
    delete from lore_private.user_phone_hashes h where h.user_id = new.id;
  else
    insert into lore_private.user_phone_hashes as h (user_id, phone_hash)
    values (new.id, v_hash)
    on conflict (user_id) do update set phone_hash = excluded.phone_hash
      where h.phone_hash <> excluded.phone_hash;
  end if;
  return null;
end $$;

revoke all on function lore_private.users_phone_hash_sync() from public, anon, authenticated;

-- The trigger first: it holds off writes to users until this commits, so the fill below misses nobody.
create or replace trigger users_phone_hash_sync after insert or update of phone on public.users
  for each row execute function lore_private.users_phone_hash_sync();

delete from lore_private.user_phone_hashes;
insert into lore_private.user_phone_hashes (user_id, phone_hash)
select x.id, x.h
from (select u.id, lore_private.phone_hash(u.phone) as h from public.users u where u.phone is not null) x
where x.h is not null;

-- The same function as 20261220050100; only the final query differs.
create or replace function public.match_contact_hashes(hashes text[])
returns table(id uuid, username text, display_name text, avatar_url text, matched_hash text)
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $function$
#variable_conflict use_column
declare
  v_uid    uuid := auth.uid();
  v_cap    integer;
  v_used   integer;
  v_left   integer;
  v_wanted text[];
begin
  if v_uid is null or match_contact_hashes.hashes is null then
    return;
  end if;

  -- The first 300 strings, well-formed hashes only, each once, in a fixed order.
  v_wanted := array(
    select distinct lower(w.h)
    from unnest((match_contact_hashes.hashes)[1:300]) as w(h)
    where w.h is not null
      and lower(w.h) ~ '^[0-9a-f]{64}$'
    order by 1);
  if coalesce(cardinality(v_wanted), 0) = 0 then
    return;
  end if;

  v_cap := greatest(lore_private.param('match_contacts_daily_cap', 10000), 0)::integer;
  insert into lore_private.match_contacts_usage (user_id, day, numbers)
  values (v_uid, current_date, 0)
  on conflict (user_id, day) do nothing;
  select m.numbers into v_used
  from lore_private.match_contacts_usage m
  where m.user_id = v_uid and m.day = current_date
  for update;
  v_left := greatest(v_cap - coalesce(v_used, 0), 0);

  v_wanted := v_wanted[1:v_left];
  if coalesce(cardinality(v_wanted), 0) = 0 then
    return;
  end if;

  update lore_private.match_contacts_usage m
  set numbers = m.numbers + cardinality(v_wanted)
  where m.user_id = v_uid and m.day = current_date;
  delete from lore_private.match_contacts_usage m
  where m.user_id = v_uid and m.day < current_date;

  return query
    -- matched_hash is the caller's own input, never anything stored about u.
    select u.id, u.username::text, u.display_name::text, u.avatar_url::text, w.h::text
    from unnest(v_wanted) as w(h)
    join lore_private.user_phone_hashes p on p.phone_hash = w.h
    join public.users u on u.id = p.user_id
    where u.id <> v_uid
      and not lore_private.block_between(v_uid, u.id)
    limit 300;
end $function$;

revoke all on function public.match_contact_hashes(text[]) from public, anon;
grant execute on function public.match_contact_hashes(text[]) to authenticated, service_role;


-- 4. City ranks ---------------------------------------------------------------------------------------------
-- How many public nights each person has with a stop in a city. No row means none.
create table if not exists lore_private.city_night_counts (
  user_id uuid not null references public.users (id) on delete cascade,
  city    text not null,
  nights  integer not null check (nights > 0),
  primary key (user_id, city)
);
create index if not exists city_night_counts_city_idx
  on lore_private.city_night_counts (city, nights desc, user_id);
alter table lore_private.city_night_counts enable row level security;
revoke all on table lore_private.city_night_counts from public, anon, authenticated;

-- The city a stop counts for, or null. New York is the one city ranked today; the edges are
-- my_city_rank's, and friend_city_rank's own-nights check repeats them.
create or replace function lore_private.city_at(p_lat double precision, p_lng double precision)
returns text
language sql
immutable
set search_path = ''
as $$
  select case when p_lat between 40.4774 and 40.9176 and p_lng between -74.2591 and -73.7004 then 'nyc' end;
$$;

-- Counts these people again from their own nights, so a row can't drift however it got there.
create or replace function lore_private.refresh_city_night_counts(p_users uuid[])
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid;
begin
  -- In a fixed order, one at a time per person: the later of two saves counts the earlier one too.
  for v_user in select distinct x.id from pg_catalog.unnest(p_users) as x(id) where x.id is not null order by 1 loop
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended('lore.city_night_counts:' || v_user::text, 0));
    with fresh as (
      select lore_private.city_at(s.latitude, s.longitude) as city,
             pg_catalog.count(distinct n.id)::integer as nights
      from public.nights n
      join public.stops s on s.night_id = n.id
      where n.user_id = v_user and n.visibility = 'public'
        and lore_private.city_at(s.latitude, s.longitude) is not null
      group by 1
    ), gone as (
      delete from lore_private.city_night_counts c
      where c.user_id = v_user and c.city not in (select f.city from fresh f)
    )
    insert into lore_private.city_night_counts as c (user_id, city, nights)
    select v_user, f.city, f.nights from fresh f
    on conflict (user_id, city) do update set nights = excluded.nights
      where c.nights <> excluded.nights;
  end loop;
end $$;

-- A night counts for someone else, or stopped or started counting. The usual update (a new rank,
-- a title) changes none of that and ends at the first query. A new night has no stops yet.
create or replace function lore_private.city_counts_after_nights()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_users uuid[];
begin
  if tg_op = 'DELETE' then
    select pg_catalog.array_agg(distinct o.user_id) into v_users
    from old_rows o where o.visibility = 'public';
  else
    select pg_catalog.array_agg(distinct x.user_id) into v_users
    from ((select o.id, o.user_id from old_rows o where o.visibility = 'public'
           except select n.id, n.user_id from new_rows n where n.visibility = 'public')
          union all
          (select n.id, n.user_id from new_rows n where n.visibility = 'public'
           except select o.id, o.user_id from old_rows o where o.visibility = 'public')) x;
  end if;
  if v_users is not null then
    perform lore_private.refresh_city_night_counts(v_users);
  end if;
  return null;
end $$;

-- A stop in the city came, went or moved. Stops deleted along with their night find no night here;
-- the trigger on nights has counted them out.
create or replace function lore_private.city_counts_after_stops()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_nights uuid[];
  v_users  uuid[];
begin
  if tg_op = 'INSERT' then
    select pg_catalog.array_agg(distinct s.night_id) into v_nights
    from new_rows s where lore_private.city_at(s.latitude, s.longitude) is not null;
  elsif tg_op = 'DELETE' then
    select pg_catalog.array_agg(distinct s.night_id) into v_nights
    from old_rows s where lore_private.city_at(s.latitude, s.longitude) is not null;
  else
    select pg_catalog.array_agg(distinct x.night_id) into v_nights
    from ((select o.id, o.night_id, lore_private.city_at(o.latitude, o.longitude) as city from old_rows o
           except select n.id, n.night_id, lore_private.city_at(n.latitude, n.longitude) from new_rows n)
          union all
          (select n.id, n.night_id, lore_private.city_at(n.latitude, n.longitude) from new_rows n
           except select o.id, o.night_id, lore_private.city_at(o.latitude, o.longitude) from old_rows o)) x
    where x.city is not null;
  end if;
  if v_nights is not null then
    select pg_catalog.array_agg(distinct n.user_id) into v_users
    from public.nights n where n.id = any (v_nights) and n.visibility = 'public';
    if v_users is not null then
      perform lore_private.refresh_city_night_counts(v_users);
    end if;
  end if;
  return null;
end $$;

revoke all on function lore_private.city_at(double precision, double precision) from public, anon, authenticated, service_role;
revoke all on function lore_private.refresh_city_night_counts(uuid[]) from public, anon, authenticated, service_role;
revoke all on function lore_private.city_counts_after_nights() from public, anon, authenticated;
revoke all on function lore_private.city_counts_after_stops() from public, anon, authenticated;

create or replace trigger city_counts_nights_upd after update on public.nights
  referencing old table as old_rows new table as new_rows
  for each statement execute function lore_private.city_counts_after_nights();
create or replace trigger city_counts_nights_del after delete on public.nights
  referencing old table as old_rows
  for each statement execute function lore_private.city_counts_after_nights();
create or replace trigger city_counts_stops_ins after insert on public.stops
  referencing new table as new_rows
  for each statement execute function lore_private.city_counts_after_stops();
create or replace trigger city_counts_stops_upd after update on public.stops
  referencing old table as old_rows new table as new_rows
  for each statement execute function lore_private.city_counts_after_stops();
create or replace trigger city_counts_stops_del after delete on public.stops
  referencing old table as old_rows
  for each statement execute function lore_private.city_counts_after_stops();

-- The triggers above hold off writes until this commits, so nothing is missed.
delete from lore_private.city_night_counts;
insert into lore_private.city_night_counts (user_id, city, nights)
select n.user_id, lore_private.city_at(s.latitude, s.longitude), count(distinct n.id)::integer
from public.nights n
join public.stops s on s.night_id = n.id
where n.visibility = 'public' and lore_private.city_at(s.latitude, s.longitude) is not null
group by 1, 2;

-- The same rules as 20261217231500: p_subject among everyone with a public NYC night whose account
-- is public and not blocked with them, p_subject always counted; the floor; the ten tiers.
create or replace function lore_private.city_rank_bucket_for(p_subject uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  with mine as (
    select c.nights
    from lore_private.city_night_counts c
    where c.user_id = p_subject and c.city = 'nyc'
  ),
  others as (
    select c.nights
    from lore_private.city_night_counts c
    join public.users u on u.id = c.user_id
    where c.city = 'nyc'
      and c.user_id <> p_subject
      and not coalesce(u.is_private, false)
      and not exists (select 1 from public.blocks b where b.blocker_id = p_subject and b.blocked_id = c.user_id)
      and not exists (select 1 from public.blocks b where b.blocked_id = p_subject and b.blocker_id = c.user_id)
  ),
  ranked as (
    select 100.0 * (1 + (select count(*) from others o where o.nights >= mine.nights))
                 / (1 + (select count(*) from others)) as top_percent
    from mine
    where 1 + (select count(*) from others) >= lore_private.param('city_rank_min_users', 20)
  )
  select (select min(v) from unnest(array[1, 2, 5, 10, 15, 20, 25, 30, 40, 50]) as v where r.top_percent <= v)
  from ranked r;
$$;

revoke all on function lore_private.city_rank_bucket_for(uuid) from public, anon, authenticated, service_role;

-- It was a second copy of the function above.
create or replace function public.my_city_rank()
returns table (bucket integer)
language sql
stable
security definer
set search_path = ''
as $$
  select r.bucket
  from (select lore_private.city_rank_bucket_for(auth.uid()) as bucket) r
  where r.bucket is not null;
$$;

revoke all on function public.my_city_rank() from public, anon;
grant execute on function public.my_city_rank() to authenticated, service_role;


-- 5. Small fixes ----------------------------------------------------------------------------------------------
-- Each is the leading column of another index on the same table:
--   night_photos_night_id_created_at_idx, nights_user_id_created_at_idx, user_badges_pkey,
--   app_errors_user_id_created_at_idx.
do $$
declare
  r record;
begin
  for r in
    select * from (values
      ('night_photos_night_id_idx', 'night_photos_night_id_created_at_idx'),
      ('nights_user_id_idx',        'nights_user_id_created_at_idx'),
      ('user_badges_user_idx',      'user_badges_pkey'),
      ('app_errors_user_id_idx',    'app_errors_user_id_created_at_idx')
    ) as v(old_index, longer)
  loop
    if to_regclass('public.' || r.old_index) is null then
      continue;
    end if;
    -- Same table, same first column, whole table, valid.
    if exists (select 1
               from pg_index o
               join pg_index l on l.indrelid = o.indrelid and l.indkey[0] = o.indkey[0]
               where o.indexrelid = to_regclass('public.' || r.old_index) and o.indnkeyatts = 1
                 and l.indexrelid = to_regclass('public.' || r.longer)
                 and l.indisvalid and l.indpred is null) then
      execute format('drop index public.%I', r.old_index);
    else
      raise warning 'Kept %: % doesn''t cover it here.', r.old_index, r.longer;
    end if;
  end loop;
end $$;

-- Every name in it is schema-qualified.
alter function public.own_people(uuid) set search_path = '';


-- 6. Self-test (writes nothing; a failure undoes the whole file) ------------------------------------------------
do $$
declare
  t text;
begin
  foreach t in array array['lore_private.hourly_writes', 'lore_private.night_push_log',
                           'lore_private.user_phone_hashes', 'lore_private.city_night_counts'] loop
    if has_table_privilege('anon', t, 'select, insert, update, delete')
       or has_table_privilege('authenticated', t, 'select, insert, update, delete') then
      raise exception 'Self-test: the app roles can reach %', t;
    end if;
  end loop;
  if (select count(*) from lore_private.user_phone_hashes)
     <> (select count(*) from public.users u where lore_private.phone_hash(u.phone) is not null) then
    raise exception 'Self-test: user_phone_hashes is missing someone';
  end if;
  if exists (select 1 from public.push_targets_for_night('00000000-0000-0000-0000-000000000000'))
     or exists (select 1 from public.my_city_rank())
     or public.own_people(gen_random_uuid()) is not null then
    raise exception 'Self-test: an answer without a night or a signed-in user';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
