-- 0004_crawl_recap.sql
--
-- DRAFT. NEVER APPLIED. Not a migration: never copy this into supabase/migrations/, never run it
-- against Supabase, and CI doesn't read it. Written by Part 5 of docs/universe/bar-crawls.md
-- (universe/bar-crawls), as the server twin of LoreCore's CrawlConversion.swift, CrawlRecap.swift,
-- LocalCrawlStore+Recap.swift and the recap's use of CrawlVisibility.swift. It has not been parsed
-- by Postgres.
--
-- The morning after: the log that opens filled in, everyone's take, the photo roll. Would build on
-- 0001_crawls.sql, 0002_crawl_rsvps.sql and 0003_crawl_live.sql.
--
-- What it adds
--   public.crawl_takes       one row per person per crawl: Loved, Fine or Meh, and a favorite stop.
--   public.crawl_nights      one row per person per crawl: the night of their own they saved from
--                            it. The night is theirs and is written by the log, as any night is.
--                            This row only says which one it was (CrawlSavedNight).
--   public.crawl_roll        one row beside a night_photos row: the bar it goes under on the roll,
--                            and whether the host has hidden it from the roll. The photo itself is
--                            a night_photos row, added through add_shared_night_photo, which this
--                            file does not touch.
--   public.crawl_night_seed(p_plan)
--                            the caller's own seed for their log: the bars they tapped in at, at
--                            their own times, and the people who were at the same bars. Reads only.
--                            CrawlConversion.seed.
--   public.crawl_recap_act(p_plan, p_action, p_gut, p_position, p_night, p_photo, p_taken_at)
--                            one tap on the morning after, by whoever is signed in. CrawlRecapAction.
--   public.crawl_recap(p_plan)
--                            the morning after as the caller may see it. CrawlRecap.make.
--   lore_private.crawl_recap_open(p_plan)
--                            the night is over and the crawl is still here. CrawlRecapRules.isOpen.
--   lore_private.crawl_roll_night(p_plan)
--                            the night the crawl's photos hang on: the first one saved from it.
--
-- What it replaces: nothing. No earlier draft is edited, and no live function is.
--
-- NOTHING HERE WRITES A NIGHT FOR ANYONE (G7). crawl_night_seed hands back what the log opens with
-- and writes nothing. The night is saved by the person, through the log, the way every night is.
-- 'saved_night' only records which of the caller's own nights that turned out to be.
--
-- crawl_recap_act answers with one word, CrawlRecapOutcome's own:
--   'done'  'unchanged'  'notOpen'  'notOnIt'  'rollFull'  'notYours'
-- A refusal is an answer, not an error, and nothing was written.
--   p_action 'give'         p_gut ('loved', 'fine', 'meh') and p_position (the favorite stop, or null).
--                           One take each: giving again replaces it.
--   p_action 'saved_night'  p_night: a night of the caller's own, on the crawl's evening.
--   p_action 'add_photo'    p_photo: a night_photos row of the caller's own, already added to the
--                           roll's night through add_shared_night_photo. p_taken_at: when the camera
--                           says it was taken, or null. Thirty each (CrawlRules.photosEach).
--   p_action 'hide'         p_photo: the host's, on someone else's photo. Out of the roll, and
--                           still its owner's on their night. One way.
-- There is no 'take_back' here: a photo is taken back by deleting the caller's own night_photos
-- row the way a shared night's photo already is, and its crawl_roll row goes with it (cascade).
--
-- Privacy (G2, G5, G7). Nobody reads these tables: row level security is on with no policy, and
-- every read goes through crawl_recap or crawl_night_seed.
--   signed out, a bar, someone   nothing. crawl_recap is null for them, crawl_night_seed is null,
--   waiting, asked, left or      and no function given to anon touches these tables. A bar never
--   taken off                    sees a take, a photo or who saved a night: 0005's doors read none
--                                of this file's rows.
--   going (whoever set it up     their own take in full. Other people's as two things only: that
--   is going, on a person's      they loved it, or that they "added their side". Someone else's
--   crawl)                       Fine or Meh NEVER LEAVES THIS FILE: crawl_recap hands out
--                                "loved_it" as a boolean and no gut (the rule in NightTakes.swift).
--                                The crawl's favorite as a stop, with no number beside it.
--   whose they see               the people crawl_seen_by (0003) names for them: on a person's
--                                crawl, everyone going; on a bar's crawl, only the ones they
--                                follow, for whoever set it up too. That last part is 0002's one
--                                rule, lore_private.crawl_bar_organizer_sees_everyone(), asked
--                                through crawl_seen_by and decided nowhere else. It covers takes,
--                                photos, and the people in the seed.
--   a hidden photo               out of the roll for everyone but its owner, who is told only they
--                                see it.
--   before it's over             nothing, for everyone: crawl_recap and crawl_night_seed are null
--                                until crawl_moment (0003) says 'over'.
-- There is no count of anyone in anything this file hands out, and no location: a photo's place on
-- the roll is a stop's number. The self-test fails if a column that sounds like a spot is added.
-- No notification is sent from here, and nothing here could send one.
-- The takes, the roll's rows and the saved-night rows go with the plan, on delete cascade, 2 days
-- after the crawl starts (LocalCrawlStore.forgetGoneRecaps).
--
-- Where it knowingly differs from the Swift engine
--   - The photos. On the phone a photo is a file in the app's own folder and goes with the crawl.
--     Here a photo is a night_photos row on a person's own saved night, so it is kept and removed
--     by the rules nights already have, and it outlives the crawl as part of that night. What goes
--     with the crawl is the roll (crawl_roll): which bar it was under, and the link to the crawl.
--     Ben and Noah should read this one before anything ships (G6).
--   - So the roll needs a night to hang on: nobody can add a photo until someone who went has
--     saved their night (crawl_roll_night). The phone has no such wait.
--   - A stop is its position on the route (1 to 8), as in 0003.
--   - crawl_recap_act answers with a word and the recap is then read with crawl_recap, where
--     CrawlCenter.recap hands back both in one call.
--   - Someone who joined from the web page with only a first name (crawl_rsvps.user_id null) has
--     no morning after here: there's nobody signed in to be. That's Part 6's to decide.
--
-- !! CHANGES TO THINGS THAT MUST SHIP WITH THIS, AND ARE NOT IN THIS FILE !!
--   1. The log's save must set nights.tagged_from_night_id to lore_private.crawl_roll_night(plan)
--      when the night being saved came from a crawl's seed and someone has already saved theirs,
--      so the crawl is one shared night with many sides. That is the existing shared-night path
--      and a live function: a reviewed change on the day bar crawls ship.
--   2. lore_private.contributed_photo_url_ok and add_shared_night_photo are used exactly as they
--      are. If the roll should take photos before anyone has saved a night, that is a new rule for
--      them, and a reviewed change too.
--   3. docs/privacy-policy.md must say a crawl keeps a take and a roll, who sees each, and that a
--      photo added to the roll is part of the night it was added to.
--   Not now, and not from this folder.
--
-- Limits: one take and one saved night per person per crawl (their keys), thirty photos each on a
-- crawl's roll, and the 400 people per crawl that 0002 already holds to.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regclass('public.crawl_details') is null
     or to_regclass('public.crawl_stops') is null
     or to_regclass('public.crawl_rsvps') is null
     or to_regclass('public.crawl_checkins') is null
     or to_regprocedure('lore_private.crawl_lock(uuid)') is null
     or to_regprocedure('lore_private.crawl_moment(uuid)') is null
     or to_regprocedure('lore_private.crawl_seen_by(uuid, uuid)') is null
     or to_regprocedure('lore_private.crawl_bar_organizer_sees_everyone()') is null then
    raise exception 'Apply 0001_crawls.sql, 0002_crawl_rsvps.sql and 0003_crawl_live.sql first. Nothing was changed.';
  end if;
  if to_regclass('public.night_photos') is null
     or to_regprocedure('public.add_shared_night_photo(uuid, text)') is null then
    raise exception 'The roll hangs on shared nights (night_photos, add_shared_night_photo). Nothing was changed.';
  end if;
end $$;


-- 1. The tables --------------------------------------------------------------------------------------
-- "How was the crawl?": one tap, and a favorite stop if they have one. One each.
create table if not exists public.crawl_takes (
  plan_id            uuid not null references public.night_plans (id) on delete cascade,
  user_id            uuid not null references public.users (id) on delete cascade,
  -- The App Clip's own three (ClipGut).
  gut                text not null,
  -- The stop's place on the route, as crawl_stops.position. Null: no favorite.
  favorite_position  smallint null,
  at                 timestamptz not null default now(),
  constraint crawl_takes_pkey primary key (plan_id, user_id),
  constraint crawl_takes_gut check (gut in ('loved', 'fine', 'meh')),
  constraint crawl_takes_favorite check (favorite_position is null or favorite_position between 1 and 8)
);

-- Which night of their own each person saved from the crawl. The night is theirs; this is a pointer.
create table if not exists public.crawl_nights (
  plan_id   uuid not null references public.night_plans (id) on delete cascade,
  user_id   uuid not null references public.users (id) on delete cascade,
  night_id  uuid not null references public.nights (id) on delete cascade,
  saved_at  timestamptz not null default now(),
  constraint crawl_nights_pkey primary key (plan_id, user_id)
);

-- A photo's place on a crawl's roll. The photo is the night_photos row; deleting it takes this too.
create table if not exists public.crawl_roll (
  plan_id    uuid not null references public.night_plans (id) on delete cascade,
  photo_id   uuid not null references public.night_photos (id) on delete cascade,
  -- Whose photo it is: night_photos.user_id, kept here so the thirty-each rule is one index away.
  user_id    uuid not null references public.users (id) on delete cascade,
  -- The bar it goes under. Null: "Along the way".
  position   smallint null,
  -- When the camera says it was taken, for the roll's order. Null: when it was added.
  taken_at   timestamptz null,
  added_at   timestamptz not null default now(),
  -- The host took it out of the roll. It is still its owner's, on their night.
  hidden_at  timestamptz null,
  hidden_by  uuid null references public.users (id) on delete set null,
  constraint crawl_roll_pkey primary key (plan_id, photo_id),
  constraint crawl_roll_position check (position is null or position between 1 and 8),
  constraint crawl_roll_hidden check ((hidden_at is null) = (hidden_by is null) or hidden_by is null)
);

create index if not exists crawl_roll_person on public.crawl_roll (plan_id, user_id);

comment on table public.crawl_takes is
  'How a bar crawl was for one person who went: Loved, Fine or Meh, and a favorite stop. Read only through crawl_recap, which never hands out someone else''s Fine or Meh. Deleted with the plan, 2 days after it starts.';
comment on table public.crawl_nights is
  'Which night of their own a person saved from a bar crawl. Nothing writes a night for anyone: the night is saved by its owner through the log. Deleted with the plan; the night is not.';
comment on table public.crawl_roll is
  'Where a photo sits on a bar crawl''s roll: the stop it goes under, and whether the host hid it from the roll. The photo is a night_photos row on its owner''s night. Deleted with the plan; the photo is not.';

-- Nobody reads or writes these but the functions below.
alter table public.crawl_takes enable row level security;
alter table public.crawl_nights enable row level security;
alter table public.crawl_roll enable row level security;
revoke all on table public.crawl_takes, public.crawl_nights, public.crawl_roll from public, anon, authenticated;


-- 2. When the morning after is open, and the night the roll hangs on -----------------------------------
-- The night is over (the host's "That's the night", or the clock's end: 0003's crawl_moment), the
-- crawl wasn't called off, and it's still here. The twin of CrawlRecapRules.isOpen.
create or replace function lore_private.crawl_recap_open(p_plan uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.night_plans p
    join public.crawl_details d on d.plan_id = p.id
    where p.id = p_plan and p.expires_at > now() and d.cancelled_at is null
      and (select m.o_place from lore_private.crawl_moment(p.id) m) = 'over');
$$;

revoke all on function lore_private.crawl_recap_open(uuid) from public, anon, authenticated;

-- The night the crawl's photos hang on: the first one saved from it that is still there. Everyone
-- else's night from the crawl is tagged from it (the first note at the top), which is what lets
-- add_shared_night_photo take their photos.
create or replace function lore_private.crawl_roll_night(p_plan uuid)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select n.night_id
  from public.crawl_nights n
  where n.plan_id = p_plan
  order by n.saved_at, n.user_id
  limit 1;
$$;

revoke all on function lore_private.crawl_roll_night(uuid) from public, anon, authenticated;


-- 3. public.crawl_night_seed ---------------------------------------------------------------------------
-- What the caller's log opens with, the morning after. Null unless they were going and the night
-- is over. The twin of CrawlConversion.seed. IT WRITES NOTHING: a seed fills a form (G7).
--   "plan_id", "title"
--   "night_date"  the evening the crawl started, as a date in the crawl's own time zone, with the
--                 day turning at 5 AM (WeekRhythm.dayString): a crawl that starts at 1 AM belongs
--                 to the evening before.
--   "stops"       [{"position", "name", "area", "lat", "lng", "venue_id", "minutes"}] in route
--                 order. The bars THE CALLER tapped "I'm here" at, each at the minute of their own
--                 tap. With no tap of theirs all night: every bar, at the plan's times, since
--                 that's the best guess and it's theirs to change.
--   "people"      [{"user_id"}]: the others going who tapped in at one of the same bars, and whom
--                 the caller may see (crawl_seen_by: on a bar's crawl, only the ones they follow).
--                 With no tap of the caller's own, nobody: Lore doesn't know they shared a bar.
--   "prepicked"   [user_id]: the ones of those the caller follows (PlanJoinRules.preselected).
--                 Faces lit up on "Who was there?". Nobody is tagged until the person saving taps.
-- Only the caller's own check-in times are read into "stops". Nobody else's time leaves this file.
create or replace function public.crawl_night_seed(p_plan uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_plan    public.night_plans;
  v_details public.crawl_details;
  v_tapped  boolean;
begin
  if v_uid is null or p_plan is null then return null; end if;
  if not lore_private.crawl_recap_open(p_plan) then return null; end if;
  select * into v_plan from public.night_plans p where p.id = p_plan;
  select * into v_details from public.crawl_details d where d.plan_id = p_plan;
  -- Only someone who was going. Someone who left or was taken off gets nothing.
  if not exists (select 1 from public.crawl_rsvps r
                 where r.plan_id = p_plan and r.user_id = v_uid and r.status = 'going') then
    return null;
  end if;

  v_tapped := exists (select 1 from public.crawl_checkins c where c.plan_id = p_plan and c.user_id = v_uid);

  return jsonb_build_object(
    'plan_id', v_plan.id,
    'title', v_plan.title,
    'night_date', to_char((v_plan.starts_at at time zone v_details.time_zone) - interval '5 hours', 'YYYY-MM-DD'),
    'stops', (
      select coalesce(jsonb_agg(jsonb_build_object(
                 'position', s.position, 'name', s.name, 'area', s.area, 'lat', s.lat, 'lng', s.lng,
                 'venue_id', s.venue_id,
                 'minutes', (extract(hour from (coalesce(c.at, s.arrives_at) at time zone v_details.time_zone)) * 60
                             + extract(minute from (coalesce(c.at, s.arrives_at) at time zone v_details.time_zone)))::integer)
               order by s.position), '[]'::jsonb)
      from public.crawl_stops s
      left join public.crawl_checkins c
        on c.plan_id = s.plan_id and c.position = s.position and c.user_id = v_uid
      where s.plan_id = p_plan and (not v_tapped or c.user_id is not null)),
    'people', (
      select coalesce(jsonb_agg(jsonb_build_object('user_id', o.user_id) order by o.user_id), '[]'::jsonb)
      from (select distinct c.user_id
            from public.crawl_checkins c
            join public.crawl_checkins mine
              on mine.plan_id = c.plan_id and mine.position = c.position and mine.user_id = v_uid
            where c.plan_id = p_plan and c.user_id <> v_uid
              and c.user_id in (select s from lore_private.crawl_seen_by(p_plan, v_uid) s)) o),
    'prepicked', (
      select coalesce(jsonb_agg(o.user_id order by o.user_id), '[]'::jsonb)
      from (select distinct c.user_id
            from public.crawl_checkins c
            join public.crawl_checkins mine
              on mine.plan_id = c.plan_id and mine.position = c.position and mine.user_id = v_uid
            where c.plan_id = p_plan and c.user_id <> v_uid
              and c.user_id in (select s from lore_private.crawl_seen_by(p_plan, v_uid) s)
              and exists (select 1 from public.follows f
                          where f.follower_id = v_uid and f.following_id = c.user_id)) o));
end $$;

revoke all on function public.crawl_night_seed(uuid) from public, anon;
grant execute on function public.crawl_night_seed(uuid) to authenticated;


-- 4. public.crawl_recap_act ----------------------------------------------------------------------------
-- One tap on the morning after. The twin of CrawlRecapRules.apply:
--   the morning after isn't open (not over yet, called off, gone), nobody signed in   'notOpen'
--   the caller isn't going                                                            'notOnIt'
--   'give'         a take with a gut that isn't one of the three, or a favorite that
--                  isn't a stop of this crawl: raises 22023. The same take again:    'unchanged'
--   'saved_night'  a night that isn't the caller's own:                               'notYours'
--   'add_photo'    a photo that isn't the caller's own, or isn't on the roll's night: 'notYours'
--                  thirty of theirs already on this crawl's roll:                     'rollFull'
--   'hide'         anyone but the host:                                               'notYours'
--                  already hidden, or not on the roll:                                'unchanged'
create or replace function public.crawl_recap_act(
  p_plan     uuid,
  p_action   text,
  p_gut      text default null,
  p_position integer default null,
  p_night    uuid default null,
  p_photo    uuid default null,
  p_taken_at timestamptz default null)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid   uuid := auth.uid();
  v_plan  public.night_plans;
  v_tz    text;
  v_place integer;
  v_rows  integer;
begin
  if v_uid is null or p_plan is null then return 'notOpen'; end if;
  if p_action is null or p_action not in ('give', 'saved_night', 'add_photo', 'hide') then
    raise exception 'action is give, saved_night, add_photo or hide' using errcode = '22023';
  end if;

  select * into v_plan from public.night_plans p where p.id = p_plan and p.expires_at > now();
  if v_plan.id is null then return 'notOpen'; end if;
  if v_plan.user_id <> v_uid and lore_private.block_between(v_plan.user_id, v_uid) then return 'notOpen'; end if;

  perform lore_private.crawl_lock(v_plan.id);
  if not lore_private.crawl_recap_open(v_plan.id) then return 'notOpen'; end if;
  -- The morning after is for people who went.
  if not exists (select 1 from public.crawl_rsvps r
                 where r.plan_id = v_plan.id and r.user_id = v_uid and r.status = 'going') then
    return 'notOnIt';
  end if;

  if p_action = 'give' then
    if p_gut is null or p_gut not in ('loved', 'fine', 'meh') then
      raise exception 'gut is loved, fine or meh' using errcode = '22023';
    end if;
    if p_position is not null
       and not exists (select 1 from public.crawl_stops s where s.plan_id = v_plan.id and s.position = p_position) then
      raise exception 'the favorite is one of this crawl''s stops' using errcode = '22023';
    end if;
    if exists (select 1 from public.crawl_takes t
               where t.plan_id = v_plan.id and t.user_id = v_uid and t.gut = p_gut
                 and t.favorite_position is not distinct from p_position) then
      return 'unchanged';
    end if;
    insert into public.crawl_takes (plan_id, user_id, gut, favorite_position)
    values (v_plan.id, v_uid, p_gut, p_position)
    on conflict (plan_id, user_id)
    do update set gut = excluded.gut, favorite_position = excluded.favorite_position, at = now();
    return 'done';
  end if;

  if p_action = 'saved_night' then
    -- Their own night, and nobody else's. This reads the night; it never writes one.
    if p_night is null
       or not exists (select 1 from public.nights n where n.id = p_night and n.user_id = v_uid) then
      return 'notYours';
    end if;
    if exists (select 1 from public.crawl_nights n
               where n.plan_id = v_plan.id and n.user_id = v_uid and n.night_id = p_night) then
      return 'unchanged';
    end if;
    insert into public.crawl_nights (plan_id, user_id, night_id)
    values (v_plan.id, v_uid, p_night)
    on conflict (plan_id, user_id) do update set night_id = excluded.night_id, saved_at = now();
    return 'done';
  end if;

  if p_action = 'add_photo' then
    -- The caller's own photo, already on a night saved from this crawl (add_shared_night_photo
    -- put it there, under its own rules: their folder, their night, thirty a night).
    if p_photo is null
       or not exists (select 1
                      from public.night_photos ph
                      join public.crawl_nights n on n.night_id = ph.night_id and n.plan_id = v_plan.id
                      where ph.id = p_photo and ph.user_id = v_uid) then
      return 'notYours';
    end if;
    if exists (select 1 from public.crawl_roll r where r.plan_id = v_plan.id and r.photo_id = p_photo) then
      return 'unchanged';
    end if;
    if (select count(*) from public.crawl_roll r where r.plan_id = v_plan.id and r.user_id = v_uid) >= 30 then
      return 'rollFull';
    end if;
    -- The bar the plan had the crawl at when it was taken: the last stop whose time had come.
    -- Before the first bar's time, or once the night was over by the clock (0003's crawl_ends_at),
    -- it goes along the way. The twin of CrawlRecapRules.stopId(forPhotoAt:). No location is read.
    if p_taken_at is not null and p_taken_at < lore_private.crawl_ends_at(v_plan.id) then
      select s.position into v_place
      from public.crawl_stops s
      where s.plan_id = v_plan.id and s.arrives_at <= p_taken_at
      order by s.position desc
      limit 1;
    end if;
    insert into public.crawl_roll (plan_id, photo_id, user_id, position, taken_at)
    values (v_plan.id, p_photo, v_uid, v_place, p_taken_at);
    return 'done';
  end if;

  -- 'hide': the host's. On a bar's crawl that's whoever set it up for them; the bar has no door here.
  if v_plan.user_id <> v_uid then return 'notYours'; end if;
  update public.crawl_roll r
  set hidden_at = now(), hidden_by = v_uid
  where r.plan_id = v_plan.id and r.photo_id = p_photo and r.hidden_at is null;
  get diagnostics v_rows = row_count;
  return case when v_rows > 0 then 'done' else 'unchanged' end;
end $$;

revoke all on function public.crawl_recap_act(uuid, text, text, integer, uuid, uuid, timestamptz) from public, anon;
grant execute on function public.crawl_recap_act(uuid, text, text, integer, uuid, uuid, timestamptz) to authenticated;


-- 5. public.crawl_recap ---------------------------------------------------------------------------------
-- The morning after as the caller may see it. Null for anyone it isn't for, and until the night is
-- over: nobody signed in; a crawl that isn't there, was called off or is gone; a block with whoever
-- set it up; someone who isn't going. The twin of CrawlRecap.make.
--
-- What it gives:
--   "mine"          {"gut", "favorite_position"}: the caller's own take, in full. Null until given.
--   "my_night_id"   the night of their own they saved from the crawl, or null.
--   "sides"         [{"user_id", "loved_it", "favorite_position"}]: the takes of the people going
--                   the caller may see (crawl_seen_by), oldest first, never their own.
--                   "loved_it" is true or false AND THAT IS ALL: whether a take that isn't a Loved
--                   was a Fine or a Meh is not in the result, in any key. The page says
--                   "added their side".
--   "favorite_position"
--                   the stop most of the takes the caller may see picked (their own included), the
--                   earlier stop on a tie. A stop, with no number of people beside it.
--   "roll_night_id" the night to add a photo to, through add_shared_night_photo. Null until
--                   someone who went has saved their night.
--   "photos"        [{"id", "user_id", "url", "position", "taken_at", "hidden"}]: by stop, then by
--                   time, along-the-way last. Of the people the caller may see, and their own. A
--                   hidden one only to its owner, with "hidden": true.
--   "photos_left"   how many more of their own the roll takes: a number about the caller only.
--   "is_host"       they can hide a photo from the roll.
-- There is no count of people anywhere in it, and nothing about where anyone is.
create or replace function public.crawl_recap(p_plan uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid  uuid := auth.uid();
  v_plan public.night_plans;
begin
  if v_uid is null or p_plan is null then return null; end if;
  if not lore_private.crawl_recap_open(p_plan) then return null; end if;
  select * into v_plan from public.night_plans p where p.id = p_plan;
  if v_plan.user_id <> v_uid and lore_private.block_between(v_plan.user_id, v_uid) then return null; end if;
  if not exists (select 1 from public.crawl_rsvps r
                 where r.plan_id = p_plan and r.user_id = v_uid and r.status = 'going') then
    return null;
  end if;

  return jsonb_build_object(
    'mine', (select jsonb_build_object('gut', t.gut, 'favorite_position', t.favorite_position)
             from public.crawl_takes t where t.plan_id = p_plan and t.user_id = v_uid),
    'my_night_id', (select n.night_id from public.crawl_nights n where n.plan_id = p_plan and n.user_id = v_uid),
    -- Someone else's Fine or Meh stops here: only whether it was a Loved is handed on.
    'sides', (select coalesce(jsonb_agg(jsonb_build_object(
                         'user_id', t.user_id, 'loved_it', t.gut = 'loved', 'favorite_position', t.favorite_position)
                       order by t.at, t.user_id), '[]'::jsonb)
              from public.crawl_takes t
              where t.plan_id = p_plan and t.user_id <> v_uid
                and t.user_id in (select s from lore_private.crawl_seen_by(p_plan, v_uid) s)),
    'favorite_position', (select t.favorite_position
                          from public.crawl_takes t
                          where t.plan_id = p_plan and t.favorite_position is not null
                            and (t.user_id = v_uid
                                 or t.user_id in (select s from lore_private.crawl_seen_by(p_plan, v_uid) s))
                          group by t.favorite_position
                          order by count(*) desc, t.favorite_position
                          limit 1),
    'roll_night_id', lore_private.crawl_roll_night(p_plan),
    'photos', (select coalesce(jsonb_agg(jsonb_build_object(
                          'id', r.photo_id, 'user_id', r.user_id, 'url', ph.url, 'position', r.position,
                          'taken_at', coalesce(r.taken_at, r.added_at), 'hidden', r.hidden_at is not null)
                        order by r.position nulls last, coalesce(r.taken_at, r.added_at), r.photo_id), '[]'::jsonb)
               from public.crawl_roll r
               join public.night_photos ph on ph.id = r.photo_id
               where r.plan_id = p_plan
                 and (r.user_id = v_uid
                      or (r.hidden_at is null
                          and r.user_id in (select s from lore_private.crawl_seen_by(p_plan, v_uid) s)))),
    'photos_left', greatest(0, 30 - (select count(*) from public.crawl_roll r
                                     where r.plan_id = p_plan and r.user_id = v_uid))::integer,
    'is_host', v_plan.user_id = v_uid);
end $$;

revoke all on function public.crawl_recap(uuid) from public, anon;
grant execute on function public.crawl_recap(uuid) to authenticated;


comment on function public.crawl_night_seed(uuid) is
  'What the caller''s log opens with the morning after a bar crawl they went on: the bars they tapped in at, at their own times. Reads only. Nothing writes a night for anyone.';
comment on function public.crawl_recap_act(uuid, text, text, integer, uuid, uuid, timestamptz) is
  'One tap on a bar crawl''s morning after, by the caller: their take, which night of their own they saved, a photo of their own onto the roll, or the host hiding one from the roll. Answers with one word; a refusal is an answer, not an error.';
comment on function public.crawl_recap(uuid) is
  'A bar crawl''s morning after as the caller may see it: their own take, that others loved it or added their side (never a Fine or a Meh), the crawl''s favorite stop, and the roll. Only for people who went, only once it is over. No count of people.';

-- Self-test (writes nothing; a failure undoes the whole file).
do $$
begin
  if has_function_privilege('anon', 'public.crawl_night_seed(uuid)', 'EXECUTE')
     or has_function_privilege('anon', 'public.crawl_recap(uuid)', 'EXECUTE')
     or has_function_privilege('anon', 'public.crawl_recap_act(uuid, text, text, integer, uuid, uuid, timestamptz)', 'EXECUTE')
     or has_function_privilege('authenticated', 'lore_private.crawl_recap_open(uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'lore_private.crawl_roll_night(uuid)', 'EXECUTE')
     or has_table_privilege('anon', 'public.crawl_takes', 'SELECT')
     or has_table_privilege('anon', 'public.crawl_nights', 'SELECT')
     or has_table_privilege('anon', 'public.crawl_roll', 'SELECT')
     or has_table_privilege('authenticated', 'public.crawl_takes', 'SELECT, INSERT, UPDATE, DELETE')
     or has_table_privilege('authenticated', 'public.crawl_nights', 'SELECT, INSERT, UPDATE, DELETE')
     or has_table_privilege('authenticated', 'public.crawl_roll', 'SELECT, INSERT, UPDATE, DELETE') then
    raise exception 'Self-test: a client role can do more than it should';
  end if;
  if exists (select 1 from pg_catalog.pg_class c
             where c.oid in ('public.crawl_takes'::regclass, 'public.crawl_nights'::regclass, 'public.crawl_roll'::regclass)
               and not c.relrowsecurity) then
    raise exception 'Self-test: a table of the morning after is readable without its function';
  end if;
  if exists (select 1 from pg_catalog.pg_policies p
             where p.schemaname = 'public' and p.tablename in ('crawl_takes', 'crawl_nights', 'crawl_roll')) then
    raise exception 'Self-test: a table of the morning after has a policy, so something reads it directly';
  end if;
  -- A photo's place on the roll is a stop's number. Nothing here may hold where a phone was.
  if exists (select 1 from information_schema.columns c
             where c.table_schema = 'public' and c.table_name in ('crawl_takes', 'crawl_nights', 'crawl_roll')
               and c.column_name ~* '(lat|lng|lon|location|geo|coord|accuracy|heading|speed)') then
    raise exception 'Self-test: a table of the morning after has a column for a location';
  end if;
  -- The host-visibility rule for a bar's crawl is still 0002's, and still the one that was decided.
  if lore_private.crawl_bar_organizer_sees_everyone() then
    raise exception 'Self-test: the host-visibility rule for a bar''s crawl is not the one that was decided';
  end if;
  -- Someone else's Fine or Meh never leaves: crawl_recap's body may name a gut only for "mine".
  if (select count(*) from regexp_matches(
        (select p.prosrc from pg_catalog.pg_proc p where p.oid = 'public.crawl_recap(uuid)'::regprocedure),
        '''gut''', 'g')) <> 1 then
    raise exception 'Self-test: crawl_recap hands out a gut somewhere other than the caller''s own take';
  end if;
  -- Signed out, every tap is a refusal, nothing is read, and nothing is written.
  if public.crawl_recap_act('00000000-0000-4000-8000-000000000000', 'give', 'loved') <> 'notOpen'
     or public.crawl_recap('00000000-0000-4000-8000-000000000000') is not null
     or public.crawl_night_seed('00000000-0000-4000-8000-000000000000') is not null then
    raise exception 'Self-test: the morning after answered someone who is not signed in';
  end if;
  if exists (select 1 from public.crawl_takes) or exists (select 1 from public.crawl_nights)
     or exists (select 1 from public.crawl_roll) then
    raise exception 'Self-test: the self-test wrote something';
  end if;
end $$;

commit;


-- pgTAP outline (supabase/tests/crawl_recap_test.sql, the day this graduates) -------------------------
-- Not a test file: a list of what the real one asserts. Nothing here runs.
--
--   Setup, in one transaction that is rolled back: the people of 0002's outline (Noah hosts; Sam,
--   Ava, Jo, Leo and Maya going; Ben waitlisted; Theo asked; Dev left), crawl W with four stops, a
--   night run through 0003's calls so that Noah tapped in at all four, Sam at 1, 3 and 4, Ava and Jo
--   at 1 to 3, Leo at 1 and 2, and Maya at none. A second crawl J hosted by a bar, set up by Noah,
--   with Sam and Ava going, where Sam follows Ava and Noah follows Sam only. auth.uid() is set per
--   case.
--
--   When it opens
--     1. while the night is on: crawl_recap and crawl_night_seed are null for everyone, and every
--        crawl_recap_act answers 'notOpen'. No row is written.
--     2. after Noah's 'finish': open. With no 'finish', three hours after the last stop's time: open.
--     3. a crawl called off: null and 'notOpen', before and after its time.
--     4. 2 days after it started (night_plans.expires_at): null and 'notOpen'.
--
--   crawl_night_seed
--     5. Sam: "stops" are positions 1, 3 and 4 in that order, each with the minute of Sam's own tap
--        in the crawl's time zone. Not Dante, which Sam never tapped in at.
--     6. Maya, who never tapped: all four stops at the plan's own minutes; "people" is [].
--     7. Sam's "people": Noah, Ava and Jo (they shared a bar), and Leo (stop 1). Not Maya, who
--        tapped nowhere. Not Sam. "prepicked" is only the ones Sam follows.
--     8. Ben, Theo, Dev, someone holding the link, a stranger: null. Signed out: can't be called.
--     9. a crawl that starts at 1 AM: "night_date" is the day before. One that starts at 8 PM: its own day.
--    10. nobody else's check-in time is anywhere in the result: its keys are exactly plan_id, title,
--        night_date, stops, people, prepicked, and "people" rows hold a user_id and nothing else.
--    11. the call writes nothing: nights, night_photos and every crawl table are row for row as they were.
--    12. on J: Sam's "people" is Ava only (followed). Ava, who follows nobody: [].
--        Noah, who set it up: only the ones he follows who shared a bar with him.
--
--   'give'
--    13. Maya 'loved' with 3: 'done', one row. Again the same: 'unchanged'. Then 'fine' with null:
--        'done', still one row, now fine with no favorite.
--    14. a gut of 'great', and null: raises 22023. A favorite of 5 on a four-stop crawl: raises 22023.
--    15. Ben, Theo, Dev: 'notOnIt'. Signed out: 'notOpen'.
--
--   crawl_recap: the takes
--    16. with Noah loved/2, Sam loved/4, Ava fine/2, Jo meh/null: Sam's "mine" is {loved, 4};
--        "sides" is Noah {true, 2}, Ava {false, 2}, Jo {false, null}, oldest first.
--    17. THE ONE THAT MATTERS: for every viewer, the text of the whole result contains the word
--        'fine' or 'meh' only inside their own "mine". Ava's Fine is in Ava's result and in no
--        other; Jo's Meh in Jo's and in no other.
--    18. "favorite_position" is 2 (two picks against one). With one pick each for 2 and 4: 2, the
--        earlier. With no favorites at all: null. No key holds how many picked it.
--    19. the result holds no number of people: its keys are exactly mine, my_night_id, sides,
--        favorite_position, roll_night_id, photos, photos_left, is_host.
--    20. Ben, Theo, Dev, a stranger: null.
--    21. someone going who blocks Sam (not Noah): each is missing from the other's "sides" and "photos".
--
--   'saved_night'
--    22. Sam with a night of his own: 'done'; "my_night_id" is it; "roll_night_id" is it (the first).
--        Again: 'unchanged'.
--    23. Sam with Ava's night: 'notYours', nothing written. With null: 'notYours'.
--    24. Ava then saves hers: "roll_night_id" is still Sam's.
--    25. no call here inserts into public.nights: after every case above, nights has exactly the
--        rows the test itself made.
--
--   The roll
--    26. before anyone has saved a night: "roll_night_id" is null, and 'add_photo' with any id is 'notYours'.
--    27. Ava adds a photo to the roll's night through add_shared_night_photo, then 'add_photo' with
--        a time during stop 2: 'done', a crawl_roll row at position 2. With no time: position null.
--        With a time before the first bar's, or after the clock's end: position null ("Along the way").
--    28. 'add_photo' with Sam's photo id, as Ava: 'notYours'. With a photo on a night that isn't
--        from this crawl: 'notYours'. The same photo twice: 'unchanged'.
--    29. thirty of Ava's on the roll: the thirty-first is 'rollFull', and "photos_left" is 0.
--        Sam's is still 30.
--    30. "photos" is ordered by position, then time, with position null last.
--    31. Ava deletes her own photo the way a shared night's photo is deleted: its crawl_roll row is
--        gone with it, and it's in nobody's "photos".
--    32. 'hide' by Sam: 'notYours'. By Noah: 'done'; the photo is in Ava's own "photos" with
--        "hidden": true and in nobody else's, Noah's included; the night_photos row is untouched.
--        Again: 'unchanged'.
--
--   A bar's crawl (J)
--    33. Sam, who follows only Ava: "sides" and "photos" hold Ava's, and nobody else's. Ava, who
--        follows nobody: only her own photos, and "sides" is [].
--    34. Noah, who set it up: only those of the people he follows. "favorite_position" is worked
--        out from the takes he may see, so it tells him nothing about anyone he can't.
--    35. with lore_private.crawl_bar_organizer_sees_everyone() replaced by true (inside the test's
--        transaction only): Noah's recap has everyone's; Sam's is unchanged. Rolled back.
--    36. the venue's own doors (0005's crawl_partner_view, once it exists) return no row, id, take,
--        photo or count from crawl_takes, crawl_nights or crawl_roll.
--
--   Privileges
--    37. anon and authenticated have no privilege on the three tables; row level security is on each
--        with no policy.
--    38. every function here has search_path '' (proconfig) and is security definer; the
--        lore_private ones can't be executed by a client role; the three public ones can't be
--        executed by anon.
--    39. p_action 'take_back', and null: raises 22023 for someone signed in.
--
--   Cleanup
--    40. after cleanup_expired_night_plans(), 2 days after a crawl started: no row of it is left in
--        crawl_takes, crawl_nights or crawl_roll. The nights people saved and their photos are
--        still there: they are theirs.
--    41. deleting a user deletes their take, their saved-night row and their roll rows.
--    42. deleting a night deletes its crawl_nights row and, through night_photos, its roll rows.
--
--   With the changes listed at the top (each its own reviewed change):
--    43. a second person saving their night from the crawl's seed gets tagged_from_night_id set to
--        crawl_roll_night, and can then add a photo to it through add_shared_night_photo.
