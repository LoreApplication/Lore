-- 0003_crawl_live.sql
--
-- DRAFT. NEVER APPLIED. Not a migration: never copy this into supabase/migrations/, never run it
-- against Supabase, and CI doesn't read it. Written by Part 4 of docs/universe/bar-crawls.md
-- (universe/bar-crawls), as the server twin of LoreCore's CrawlLiveEngine.swift, CrawlMoveRules.swift,
-- LocalCrawlStore+Live.swift and the night's part of CrawlVisibility.swift. It has not been parsed
-- by Postgres.
--
-- The night itself: where the crawl is ("Stop 2 of 4"), "I'm here", the host's "Time to move", and
-- "Running late". Would build on 0001_crawls.sql and 0002_crawl_rsvps.sql.
--
-- What it adds
--   public.crawl_live        one row per crawl the host has tapped on: at a stop, walking to one, or
--                            over, and since when. No row: nobody has tapped, and the plan's own
--                            times say where it is.
--   public.crawl_checkins    one row per person per stop: a tap on "I'm here", and when. Never a
--                            place on a map: there is no column for one.
--   public.crawl_moves       one row per walk: the host's "Time to move", and when. A row the page
--                            reads. Nothing is sent because of it.
--   public.crawl_late        one row per person: "Running late", said by them, and the stop they'll
--                            catch up at (or none: "On my way").
--   public.crawl_live_act(p_plan, p_action, p_position)
--                            one tap on the night, by whoever is signed in. CrawlLiveAction.
--   public.crawl_live_page(p_plan)
--                            the night as the caller may see it: only for people going (and whoever
--                            set it up), only while it's on. CrawlSnapshot.live.
--   lore_private.crawl_ends_at(p_plan)
--                            when the night ends by the clock. CrawlLiveEngine.endsAt.
--   lore_private.crawl_moment(p_plan)
--                            where the crawl is now: the host's taps, or the plan's own times.
--                            CrawlLiveEngine.moment.
--   lore_private.crawl_seen_by(p_plan, p_viewer)
--                            the people going whose taps a viewer may see. The same people
--                            crawl_page (0002) lists for them.
--   lore_private.crawl_live_set(p_plan, p_phase, p_position)
--                            keeps where the crawl is. Only crawl_live_act calls it.
--
-- What it replaces: nothing. crawl_page (0002) is as it was; the night has its own read,
-- crawl_live_page, so this file edits no earlier one. A client that shows a crawl to someone going
-- asks both, as CrawlSnapshot holds both.
--
-- crawl_live_act answers with one word. The first six are CrawlLiveEvent's own:
--   'started'  'arrived'  'moved'  'checkedIn'  'saidLate'  'finished'  'dropped'  'notOpen'
-- 'dropped' is a tap the rules don't allow: it's an answer, not an error, and nothing was written
-- (CrawlLiveEngine.apply hands back the state as it was, with no events). 'notOpen' is nobody
-- signed in, a crawl that isn't there, or a block. A check-in that also clears the person's
-- "Running late" answers 'checkedIn': nothing is said about the other (.lateCleared).
--
-- The seven rules (CrawlLiveEngine.swift, and docs/universe/bar-crawls.md, section 5.7), and where
-- each is kept here:
--   1. the crawl has a place;      crawl_moment. The host's taps decide; with none, the plan's own
--      people don't                times do; a host a whole stop behind the plan is caught up by it.
--                                  No table here says where a person is: a check-in is a tap at a bar.
--   2. only the host starts it     crawl_live_act 'start': the plan's owner, from an hour before its
--                                  time, once. 'arrive' is the host's too, and only forwards.
--   3. "I'm here" is a tap         'check_in': only someone 'going' in crawl_rsvps, only at the stop
--                                  the crawl is at (or the one after it) or the one it's walking to,
--                                  once per stop (the key of crawl_checkins).
--   4. "Time to move"              'move': the host's, once per walk (the key of crawl_moves), never
--                                  before the start and never after the last stop.
--   5. "Running late"              'running_late': the row is always auth.uid()'s own, so nobody can
--                                  say it for someone else. The next stop, or none. A check-in
--                                  anywhere deletes it, without a word. Nothing here marks anyone
--                                  late by the clock, by the host, or by not checking in.
--   6. the end                     'finish': the host's, at the last stop. Or the clock:
--                                  crawl_ends_at, three hours after the last stop's time or twelve
--                                  after the start, whichever is first.
--   7. after the end, nothing      every action answers 'dropped' once crawl_moment says 'over'.
--
-- Privacy (G2, G3, G4). Nobody reads these tables: row level security is on with no policy, and
-- every read goes through crawl_live_page (the twin of CrawlVisibility's `live`).
--   signed out, a bar, someone   nothing. crawl_live_page is null for them, and no function given
--   waiting, asked, left or      to anon touches these tables. A bar's number comes from 0005's
--   taken off                    crawl_partner_view, which never reads a row of this file's.
--   going, or whoever set it up  where the crawl is, the host's moves, and the check-ins and
--                                "Running late" of the people going they may see (crawl_seen_by):
--                                on a person's crawl, everyone going; on a bar's crawl, only the
--                                ones they follow, for whoever set it up too. That last part is
--                                0002's one rule, lore_private.crawl_bar_organizer_sees_everyone(),
--                                asked here and decided nowhere else.
--   before it's on, and after    nothing, for everyone: crawl_live_page is null until the crawl
--                                starts (by the host's tap or by its time) and from the moment it's
--                                over. Nobody is handed where it was or who tapped.
-- There is no location anywhere: no latitude, no longitude, no permission. A check-in is a person, a
-- stop's number and a time. The self-test fails if a column that sounds like a spot is ever added.
-- No notification is sent from here, and nothing here could send one: a "Time to move" is a row in
-- crawl_moves that the page of someone going reads the next time it asks. crawl_rsvps.move_notes
-- (0002) is not read by this file. A real note would need a new rule first (G3): on a crawl night,
-- people who said yes and turned it on can get one note per move, muted from the note itself.
-- Everything here goes with the plan, on delete cascade, 2 days after the crawl starts: a check-in
-- never outlives its crawl (LocalCrawlStore.forgetGoneNights).
--
-- What it leaves for later files: the morning after, which reads the caller's own check-ins to fill
-- their log (0004's crawl_night_seed: their own rows, and nobody else's); partner bars (0005).
--
-- Where it knowingly differs from the Swift engine
--   - A stop is its position on the route (1 to 8), where CrawlCheckIn and CrawlMove hold the stop's
--     id. So the route mustn't be reordered once the night has a row (the first note below).
--   - crawl_live_act answers with a word, and the night is then read with crawl_live_page, where
--     CrawlLiveStoring.live hands back the state in one call.
--   - A move's sender isn't handed out: only the host can send one, and on a bar's crawl the person
--     who set it up is named to nobody (0001). CrawlMove.sentBy is kept in the table only.
--   - Someone who joined from the web page with only a first name (crawl_rsvps.user_id null) can't
--     tap anything here: there's nobody signed in to tap as. That's Part 6's to decide.
--
-- !! CHANGES TO THINGS THAT MUST SHIP WITH THIS, AND ARE NOT IN THIS FILE !!
--   1. save_crawl (0001) must refuse to add, remove or reorder stops once the crawl has a crawl_live
--      row or any crawl_checkins row: these tables keep a stop as its position. Changing a time is
--      fine. Until then a host who reorders the route mid-night moves everyone's "I'm here" with it.
--   2. crawl_page (0002) should list "people" by calling lore_private.crawl_seen_by, so the rule for
--      whose name a viewer sees and whose taps they see is one piece of SQL, not two that agree.
--   3. The block migration 0002 asks for (its second note) is enough here as it is: someone set to
--      'taken_off' is no longer 'going', so their taps stop showing and they can't tap again.
--   Each changes something an earlier draft owns, so each is a reviewed change on the day bar crawls
--   ship. Not now, and not from this folder.
--
-- Limits: at most 8 check-ins per person per crawl and 7 moves per crawl (their keys), one "Running
-- late" per person, and the 400 people per crawl that 0002 already holds to.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regclass('public.crawl_details') is null
     or to_regclass('public.crawl_stops') is null
     or to_regclass('public.crawl_rsvps') is null
     or to_regprocedure('lore_private.crawl_lock(uuid)') is null
     or to_regprocedure('lore_private.crawl_bar_organizer_sees_everyone()') is null then
    raise exception 'Apply 0001_crawls.sql and 0002_crawl_rsvps.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. The tables --------------------------------------------------------------------------------------
-- Where the crawl is, once the host has tapped. No row: nobody has, and the plan's own times decide
-- (CrawlLiveEngine.untouched). The crawl has a place; people don't.
create table if not exists public.crawl_live (
  plan_id        uuid primary key references public.night_plans (id) on delete cascade,
  -- 'at' a stop, 'walking' to one, or 'over'. "Not started" is having no row.
  phase          text not null,
  -- The stop it's at, or is walking to. Null once it's over.
  stop_position  smallint null,
  -- When that phase began.
  since          timestamptz not null default now(),
  constraint crawl_live_phase check (phase in ('at', 'walking', 'over')),
  constraint crawl_live_stop check ((phase = 'over' and stop_position is null)
                                    or (phase <> 'over' and stop_position between 1 and 8))
);

-- A tap on "I'm here": who, which stop, when. Never where the phone is.
create table if not exists public.crawl_checkins (
  plan_id   uuid not null references public.night_plans (id) on delete cascade,
  user_id   uuid not null references public.users (id) on delete cascade,
  -- The stop's place on the route, as crawl_stops.position.
  position  smallint not null,
  at        timestamptz not null default now(),
  -- Once per person and stop: a second tap changes nothing.
  constraint crawl_checkins_pkey primary key (plan_id, user_id, position),
  constraint crawl_checkins_position check (position between 1 and 8)
);

-- "Time to move": the host's, once per walk. The walk is named by the stop it leads to.
create table if not exists public.crawl_moves (
  plan_id      uuid not null references public.night_plans (id) on delete cascade,
  to_position  smallint not null,
  sent_by      uuid not null references public.users (id) on delete cascade,
  at           timestamptz not null default now(),
  -- One per plan and leg.
  constraint crawl_moves_pkey primary key (plan_id, to_position),
  -- Never to the first stop: nothing walks there.
  constraint crawl_moves_position check (to_position between 2 and 8)
);

-- "Running late": only ever the person's own row. Gone when they check in anywhere.
create table if not exists public.crawl_late (
  plan_id            uuid not null references public.night_plans (id) on delete cascade,
  user_id            uuid not null references public.users (id) on delete cascade,
  -- "Meet you at Employees Only": the stop they'll catch up at. Null: "On my way".
  meets_at_position  smallint null,
  at                 timestamptz not null default now(),
  constraint crawl_late_pkey primary key (plan_id, user_id),
  constraint crawl_late_position check (meets_at_position is null or meets_at_position between 2 and 8)
);

comment on table public.crawl_live is
  'Where a bar crawl is, once its host has tapped: at a stop, walking to one, or over. The crawl has a place; people do not. Deleted with the plan, 2 days after it starts.';
comment on table public.crawl_checkins is
  'A tap on "I''m here" at a stop of a bar crawl. A tap, never a location. Read only through crawl_live_page, only by people going, only while the crawl is on. Deleted with the plan.';
comment on table public.crawl_moves is
  'The host''s "Time to move", once per walk. A row the crawl''s page reads: nothing is sent because of it.';
comment on table public.crawl_late is
  '"Running late", said by the person themselves. Nobody is marked late by the clock or by anyone else. Deleted when they check in, and with the plan.';

-- Nobody reads or writes these but the functions below.
alter table public.crawl_live enable row level security;
alter table public.crawl_checkins enable row level security;
alter table public.crawl_moves enable row level security;
alter table public.crawl_late enable row level security;
revoke all on table public.crawl_live, public.crawl_checkins, public.crawl_moves, public.crawl_late
  from public, anon, authenticated;


-- 2. The clock, and where the crawl is ----------------------------------------------------------------
-- When the night ends by the clock: three hours after the last stop's time, or twelve hours after
-- the start, whichever is first. The twin of CrawlLiveEngine.endsAt.
create or replace function lore_private.crawl_ends_at(p_plan uuid)
returns timestamptz
language sql
stable
security definer
set search_path = ''
as $$
  select least(p.starts_at + interval '12 hours',
               (select s.arrives_at + interval '3 hours'
                from public.crawl_stops s
                where s.plan_id = p.id
                order by s.position desc
                limit 1))
  from public.night_plans p
  where p.id = p_plan;
$$;

revoke all on function lore_private.crawl_ends_at(uuid) from public, anon, authenticated;

-- Where the crawl is now. The twin of CrawlLiveEngine.moment:
--   o_place      'before' (it hasn't started), 'at', 'walking', or 'over'.
--   o_position   the stop it's at, or is walking to. Null before and after.
--   o_count      how many stops: "Stop 2 of 4".
--   o_by_plan    the plan's own times put it here, not a tap from the host.
-- The host's taps decide. With none, the plan's own times do: the last stop whose time has come
-- (CrawlLiveEngine.planIndex). A host who stopped tapping doesn't strand it: at a stop, once the
-- plan is two stops on, the plan's times take over; walking, once the plan has reached the stop
-- they were walking to. The plan's times never say 'walking': that's the host's word.
-- 'over' for a crawl that isn't there, has no stops, was called off, was finished by the host, or
-- has run past crawl_ends_at.
create or replace function lore_private.crawl_moment(p_plan uuid, out o_place text, out o_position integer,
                                                     out o_count integer, out o_by_plan boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_starts     timestamptz;
  v_cancelled  timestamptz;
  v_phase      text;
  v_stop       integer;
  v_planned    integer;
  v_index      integer;
begin
  o_place := 'over';
  o_position := null;
  o_count := 0;
  o_by_plan := false;

  select p.starts_at, d.cancelled_at into v_starts, v_cancelled
  from public.night_plans p
  join public.crawl_details d on d.plan_id = p.id
  where p.id = p_plan and p.expires_at > now();
  if not found or v_starts is null then return; end if;

  select count(*)::integer into o_count from public.crawl_stops s where s.plan_id = p_plan;
  if o_count = 0 or v_cancelled is not null or now() >= lore_private.crawl_ends_at(p_plan) then return; end if;

  select l.phase, l.stop_position::integer into v_phase, v_stop from public.crawl_live l where l.plan_id = p_plan;
  if v_phase = 'over' then return; end if;

  -- Where the plan's own times put it. Null before the start.
  if now() >= v_starts then
    select coalesce(max(s.position), 1)::integer into v_planned
    from public.crawl_stops s
    where s.plan_id = p_plan and s.arrives_at <= now();
  end if;

  if v_phase is null then
    -- Nobody has tapped.
    if v_planned is null then
      o_place := 'before';
    else
      o_place := 'at';
      o_position := v_planned;
      o_by_plan := true;
    end if;
    return;
  end if;

  -- A position outside the route is read inside it.
  v_index := least(o_count, greatest(1, v_stop));
  if v_phase = 'at' then
    if v_planned is not null and v_planned >= v_index + 2 then
      o_place := 'at';
      o_position := v_planned;
      o_by_plan := true;
    else
      o_place := 'at';
      o_position := v_index;
    end if;
  else
    if v_planned is not null and v_planned >= v_index + 1 then
      o_place := 'at';
      o_position := v_planned;
      o_by_plan := true;
    else
      o_place := 'walking';
      o_position := v_index;
    end if;
  end if;
end $$;

revoke all on function lore_private.crawl_moment(uuid) from public, anon, authenticated;

-- Keeps where the crawl is. Only crawl_live_act calls it, under the crawl's lock.
create or replace function lore_private.crawl_live_set(p_plan uuid, p_phase text, p_position integer)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  insert into public.crawl_live (plan_id, phase, stop_position, since)
  values (p_plan, p_phase, p_position, now())
  on conflict (plan_id) do update
    set phase = excluded.phase, stop_position = excluded.stop_position, since = excluded.since;
$$;

revoke all on function lore_private.crawl_live_set(uuid, text, integer) from public, anon, authenticated;


-- 3. Whose taps a viewer may see ----------------------------------------------------------------------
-- The people going on a crawl whose "I'm here" and "Running late" p_viewer may see: the same people
-- crawl_page (0002) lists for them as "people", which is what CrawlVisibility hands its `live` as
-- seenIds. Themselves; on a person's crawl, everyone going; on a bar's crawl, only the ones they
-- follow, for whoever set it up too, unless 0002's one rule says the organizer sees everyone. Never
-- someone with a block either way. Someone who has left or been taken off isn't going, so their
-- taps stop showing.
--
-- The host-visibility rule for a bar's crawl is NOT decided here. It is asked of the one place it
-- lives, lore_private.crawl_bar_organizer_sees_everyone() (0002, section 2).
create or replace function lore_private.crawl_seen_by(p_plan uuid, p_viewer uuid)
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select r.user_id
  from public.crawl_rsvps r
  join public.night_plans p on p.id = r.plan_id
  join public.crawl_details d on d.plan_id = r.plan_id
  where r.plan_id = p_plan and r.status = 'going' and r.user_id is not null
    and (r.user_id = p_viewer
         or (not lore_private.block_between(r.user_id, p_viewer)
             and (d.host_kind <> 'bar'
                  or (p.user_id = p_viewer and lore_private.crawl_bar_organizer_sees_everyone())
                  or exists (select 1 from public.follows f
                             where f.follower_id = p_viewer and f.following_id = r.user_id))));
$$;

revoke all on function lore_private.crawl_seen_by(uuid, uuid) from public, anon, authenticated;


-- 4. public.crawl_live_act ---------------------------------------------------------------------------
-- One tap on the night, by whoever is signed in. There is no parameter for who: the host's taps are
-- the plan's owner's, and "I'm here" and "Running late" are always the caller's own, so nobody
-- checks anyone else in and nobody is said to be late by anyone but themselves.
--
-- p_action, and what p_position means for it (a stop's place on the route, 1 to 8):
--   'start'          the host: "Start the crawl". p_position is ignored.            .start
--   'arrive'         the host: "We're here", at stop p_position.                    .arrive
--   'move'           the host: "Time to move". p_position is ignored.               .move
--   'check_in'       "I'm here", at stop p_position.                                .checkIn
--   'running_late'   "Meet you at" stop p_position, or "On my way" with null.       .runningLate
--   'finish'         the host: "That's the night". p_position is ignored.           .finish
--
-- The twin of CrawlLiveEngine.apply, in the engine's order:
--   nobody signed in, no such crawl, a block          'notOpen'
--   called off, or over by the tap or the clock       'dropped'
--   start     not the host; started already; more than an hour early                'dropped'
--             else 'started': at the first bar, or where the plan's times have it.
--   arrive    not the host; not a stop; before the start; not forwards
--             (walking: the stop it's walking to, or further; at a stop: further)   'dropped'
--             else 'arrived'.
--   move      not the host; not at a stop with one after it; said for this walk     'dropped'
--             else 'moved': the crawl is walking to the next stop.
--   check_in  not going; not the stop the crawl is at, the one after it, or the one
--             it's walking to; tapped there already                                 'dropped'
--             else 'checkedIn', and their "Running late" is gone without a word.
--   running_late
--             not going; the crawl isn't on; they've tapped "I'm here" where the
--             crawl is or is heading; a stop that isn't the next one (or the one
--             it's walking to); the same thing they said already                    'dropped'
--             else 'saidLate'.
--   finish    not the host; not at the last stop                                    'dropped'
--             else 'finished'.
-- Every tap is under the crawl's own lock (0002's), so a check-in and a "Can't make it" at the same
-- moment happen one after the other.
create or replace function public.crawl_live_act(p_plan uuid, p_action text, p_position integer default null)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_plan    public.night_plans;
  v_details public.crawl_details;
  v_place   text;
  v_here    integer;
  v_count   integer;
  v_by_plan boolean;
  v_host    boolean;
  v_going   boolean;
  v_next    integer;
  v_meet    integer;
begin
  if v_uid is null or p_plan is null then return 'notOpen'; end if;
  if p_action is null or p_action not in ('start', 'arrive', 'move', 'check_in', 'running_late', 'finish') then
    raise exception 'action is start, arrive, move, check_in, running_late or finish' using errcode = '22023';
  end if;

  select * into v_plan from public.night_plans p where p.id = p_plan and p.expires_at > now();
  if v_plan.id is null then return 'notOpen'; end if;
  if v_plan.user_id <> v_uid and lore_private.block_between(v_plan.user_id, v_uid) then return 'notOpen'; end if;

  perform lore_private.crawl_lock(v_plan.id);
  select * into v_details from public.crawl_details d where d.plan_id = v_plan.id;
  if v_details.plan_id is null then return 'notOpen'; end if;

  select m.o_place, m.o_position, m.o_count, m.o_by_plan into v_place, v_here, v_count, v_by_plan
  from lore_private.crawl_moment(v_plan.id) m;
  -- Called off, or over by the tap or by the clock: nothing more happens on it.
  if v_details.cancelled_at is not null or v_place = 'over' then return 'dropped'; end if;

  v_host := v_plan.user_id = v_uid;
  v_going := exists (select 1 from public.crawl_rsvps r
                     where r.plan_id = v_plan.id and r.user_id = v_uid and r.status = 'going');
  -- The stop after the one the crawl is at. Null at the last stop, and while walking.
  v_next := case when v_place = 'at' and v_here < v_count then v_here + 1 end;

  if p_action = 'start' then
    if not v_host
       or exists (select 1 from public.crawl_live l where l.plan_id = v_plan.id)
       or now() < v_plan.starts_at - interval '1 hour' then
      return 'dropped';
    end if;
    -- Early: at the first bar. Already under way by the plan's times: where the plan has it.
    perform lore_private.crawl_live_set(v_plan.id, 'at', case when v_place = 'before' then 1 else v_here end);
    return 'started';

  elsif p_action = 'arrive' then
    -- Only forwards: the stop it's walking to, or one further along.
    if not v_host or p_position is null or p_position not between 1 and v_count or v_here is null
       or not case when v_place = 'walking' then p_position >= v_here
                   else v_place = 'at' and p_position > v_here end then
      return 'dropped';
    end if;
    perform lore_private.crawl_live_set(v_plan.id, 'at', p_position);
    return 'arrived';

  elsif p_action = 'move' then
    -- Once per walk, not before the start, not after the last stop.
    if not v_host or v_next is null
       or exists (select 1 from public.crawl_moves m where m.plan_id = v_plan.id and m.to_position = v_next) then
      return 'dropped';
    end if;
    insert into public.crawl_moves (plan_id, to_position, sent_by) values (v_plan.id, v_next, v_uid);
    perform lore_private.crawl_live_set(v_plan.id, 'walking', v_next);
    return 'moved';

  elsif p_action = 'check_in' then
    if not v_going or p_position is null or v_here is null
       -- The stop the crawl is at and the one after it (for whoever gets there first), or the one
       -- it's walking to. CrawlMoment.checkInIndexes.
       or not (p_position = v_here or (v_next is not null and p_position = v_next))
       -- Once per stop: a second tap changes nothing.
       or exists (select 1 from public.crawl_checkins c
                  where c.plan_id = v_plan.id and c.user_id = v_uid and c.position = p_position) then
      return 'dropped';
    end if;
    insert into public.crawl_checkins (plan_id, user_id, position) values (v_plan.id, v_uid, p_position);
    -- Checking in anywhere clears "running late", without comment.
    delete from public.crawl_late t where t.plan_id = v_plan.id and t.user_id = v_uid;
    return 'checkedIn';

  elsif p_action = 'running_late' then
    if not v_going or v_here is null
       -- Someone who's tapped "I'm here" where the crawl is, or is heading, isn't running late.
       or exists (select 1 from public.crawl_checkins c
                  where c.plan_id = v_plan.id and c.user_id = v_uid and c.position = v_here) then
      return 'dropped';
    end if;
    -- They'll catch up at the next stop (or the one the crawl is already walking to), or they're
    -- on their way. Nowhere else. CrawlMoment.meetIndex.
    v_meet := case when v_place = 'walking' then v_here else v_next end;
    if p_position is not null and (v_meet is null or p_position <> v_meet) then return 'dropped'; end if;
    if exists (select 1 from public.crawl_late t
               where t.plan_id = v_plan.id and t.user_id = v_uid
                 and t.meets_at_position is not distinct from p_position) then
      return 'dropped';
    end if;
    insert into public.crawl_late (plan_id, user_id, meets_at_position, at)
    values (v_plan.id, v_uid, p_position, now())
    on conflict (plan_id, user_id) do update
      set meets_at_position = excluded.meets_at_position, at = excluded.at;
    return 'saidLate';

  else
    -- 'finish': "That's the night", at the last stop.
    if not v_host or v_place <> 'at' or v_here <> v_count then return 'dropped'; end if;
    perform lore_private.crawl_live_set(v_plan.id, 'over', null);
    return 'finished';
  end if;
end $$;

revoke all on function public.crawl_live_act(uuid, text, integer) from public, anon;
grant execute on function public.crawl_live_act(uuid, text, integer) to authenticated;


-- 5. public.crawl_live_page --------------------------------------------------------------------------
-- The night as the caller may see it. Null for anyone it isn't for, and whenever it isn't on:
--   nobody signed in; a crawl that isn't there or was called off; a block with whoever set it up
--   someone who isn't going and didn't set it up (waiting, asked, left, taken off, or just holding
--     the link): the night is for the people going, and nobody else
--   before it's on: it hasn't started, by the host's tap or by its own time
--   once it's over: the host's "That's the night", or the clock's (crawl_ends_at)
-- The twin of CrawlVisibility.isOn and CrawlVisibility's `live`. A bar can't call this as a bar at
-- all: there is no door here that takes a venue or a partner's code.
--
-- What it gives:
--   "phase", "stop_position", "since"
--                the host's last tap: 'at', 'walking', or 'not_started' when nobody has tapped.
--   "moment"     where the crawl is right now, the taps and the plan's own times read together:
--                {"place": 'at' | 'walking', "stop_position", "stop_count", "by_the_plan"}.
--                "Stop 2 of 4": bars, never people.
--   "check_ins"  [{"user_id", "position", "at"}], oldest first: only the caller's own and those of
--                the people going they may see (crawl_seen_by). Names and faces are the ones
--                crawl_page already gave them as "people"; this adds none.
--   "late"       [{"user_id", "meets_at_position", "at"}]: the same people, each in the words they
--                chose. Nothing here is worked out about anyone.
--   "moves"      [{"to_position", "at"}]: the host's "Time to move", one per walk. The page shows
--                the latest for two minutes (CrawlMoveRules.current). Who sent it isn't given.
-- There is no count of anyone, and nothing about where anybody is.
create or replace function public.crawl_live_page(p_plan uuid)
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
  v_live    public.crawl_live;
  v_place   text;
  v_here    integer;
  v_count   integer;
  v_by_plan boolean;
begin
  if v_uid is null or p_plan is null then return null; end if;
  select * into v_plan from public.night_plans p where p.id = p_plan and p.expires_at > now();
  if v_plan.id is null then return null; end if;
  select * into v_details from public.crawl_details d where d.plan_id = v_plan.id;
  if v_details.plan_id is null or v_details.cancelled_at is not null then return null; end if;

  -- Only for people going, and whoever set it up.
  if v_plan.user_id <> v_uid then
    if lore_private.block_between(v_plan.user_id, v_uid)
       or not exists (select 1 from public.crawl_rsvps r
                      where r.plan_id = v_plan.id and r.user_id = v_uid and r.status = 'going') then
      return null;
    end if;
  end if;

  -- Only while it's on.
  select m.o_place, m.o_position, m.o_count, m.o_by_plan into v_place, v_here, v_count, v_by_plan
  from lore_private.crawl_moment(v_plan.id) m;
  if v_place not in ('at', 'walking') then return null; end if;

  select * into v_live from public.crawl_live l where l.plan_id = v_plan.id;

  return jsonb_build_object(
    'phase', coalesce(v_live.phase, 'not_started'),
    'stop_position', v_live.stop_position,
    'since', coalesce(v_live.since, v_plan.starts_at),
    'moment', jsonb_build_object('place', v_place, 'stop_position', v_here, 'stop_count', v_count,
                                 'by_the_plan', v_by_plan),
    'check_ins', (select coalesce(jsonb_agg(jsonb_build_object('user_id', c.user_id, 'position', c.position, 'at', c.at)
                                            order by c.at, c.user_id), '[]'::jsonb)
                  from public.crawl_checkins c
                  where c.plan_id = v_plan.id
                    and c.user_id in (select s from lore_private.crawl_seen_by(v_plan.id, v_uid) s)),
    'late', (select coalesce(jsonb_agg(jsonb_build_object('user_id', t.user_id,
                                                          'meets_at_position', t.meets_at_position, 'at', t.at)
                                       order by t.at, t.user_id), '[]'::jsonb)
             from public.crawl_late t
             where t.plan_id = v_plan.id
               and t.user_id in (select s from lore_private.crawl_seen_by(v_plan.id, v_uid) s)),
    'moves', (select coalesce(jsonb_agg(jsonb_build_object('to_position', m.to_position, 'at', m.at)
                                        order by m.at), '[]'::jsonb)
              from public.crawl_moves m
              where m.plan_id = v_plan.id));
end $$;

revoke all on function public.crawl_live_page(uuid) from public, anon;
grant execute on function public.crawl_live_page(uuid) to authenticated;


comment on function public.crawl_live_act(uuid, text, integer) is
  'One tap on a bar crawl''s night, by the caller: the host starting it, arriving, "Time to move" or ending it; anyone going saying "I''m here" or "Running late" for themselves. Answers with one word; a tap the rules don''t allow is ''dropped'', not an error. Reads no location and sends nothing.';
comment on function public.crawl_live_page(uuid) is
  'A bar crawl''s night as the caller may see it: where the crawl is, and the check-ins and late notes of the people going they may see. Only for people going, only while it is on. Null otherwise.';
comment on function lore_private.crawl_seen_by(uuid, uuid) is
  'The people going whose taps a viewer may see. On a bar''s crawl, only the ones they follow; the organizer rule is asked of lore_private.crawl_bar_organizer_sees_everyone(), never decided here.';

-- Self-test (writes nothing; a failure undoes the whole file).
do $$
begin
  if has_function_privilege('anon', 'public.crawl_live_act(uuid, text, integer)', 'EXECUTE')
     or has_function_privilege('anon', 'public.crawl_live_page(uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'lore_private.crawl_ends_at(uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'lore_private.crawl_moment(uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'lore_private.crawl_live_set(uuid, text, integer)', 'EXECUTE')
     or has_function_privilege('authenticated', 'lore_private.crawl_seen_by(uuid, uuid)', 'EXECUTE')
     or has_table_privilege('anon', 'public.crawl_live', 'SELECT')
     or has_table_privilege('anon', 'public.crawl_checkins', 'SELECT')
     or has_table_privilege('anon', 'public.crawl_moves', 'SELECT')
     or has_table_privilege('anon', 'public.crawl_late', 'SELECT')
     or has_table_privilege('authenticated', 'public.crawl_live', 'SELECT, INSERT, UPDATE, DELETE')
     or has_table_privilege('authenticated', 'public.crawl_checkins', 'SELECT, INSERT, UPDATE, DELETE')
     or has_table_privilege('authenticated', 'public.crawl_moves', 'SELECT, INSERT, UPDATE, DELETE')
     or has_table_privilege('authenticated', 'public.crawl_late', 'SELECT, INSERT, UPDATE, DELETE') then
    raise exception 'Self-test: a client role can do more than it should';
  end if;
  if exists (select 1 from pg_catalog.pg_class c
             where c.oid in ('public.crawl_live'::regclass, 'public.crawl_checkins'::regclass,
                             'public.crawl_moves'::regclass, 'public.crawl_late'::regclass)
               and not c.relrowsecurity) then
    raise exception 'Self-test: a table of the night is readable without its function';
  end if;
  if exists (select 1 from pg_catalog.pg_policies p
             where p.schemaname = 'public'
               and p.tablename in ('crawl_live', 'crawl_checkins', 'crawl_moves', 'crawl_late')) then
    raise exception 'Self-test: a table of the night has a policy, so something reads it directly';
  end if;
  -- A check-in is a tap. Nothing of the night may hold where a phone is.
  if exists (select 1 from information_schema.columns c
             where c.table_schema = 'public'
               and c.table_name in ('crawl_live', 'crawl_checkins', 'crawl_moves', 'crawl_late')
               and c.column_name ~* '(lat|lng|lon|location|geo|coord|accuracy|heading|speed)') then
    raise exception 'Self-test: a table of the night has a column for a location';
  end if;
  -- The host-visibility rule for a bar's crawl is still 0002's, and still the one that was decided.
  if lore_private.crawl_bar_organizer_sees_everyone() then
    raise exception 'Self-test: the host-visibility rule for a bar''s crawl is not the one that was decided';
  end if;
  -- Signed out, every tap is a refusal, nothing is read, and nothing is written.
  if public.crawl_live_act('00000000-0000-4000-8000-000000000000', 'start') <> 'notOpen'
     or public.crawl_live_act('00000000-0000-4000-8000-000000000000', 'arrive', 2) <> 'notOpen'
     or public.crawl_live_act('00000000-0000-4000-8000-000000000000', 'move') <> 'notOpen'
     or public.crawl_live_act('00000000-0000-4000-8000-000000000000', 'check_in', 1) <> 'notOpen'
     or public.crawl_live_act('00000000-0000-4000-8000-000000000000', 'running_late') <> 'notOpen'
     or public.crawl_live_act('00000000-0000-4000-8000-000000000000', 'finish') <> 'notOpen' then
    raise exception 'Self-test: a tap did something with nobody signed in';
  end if;
  if public.crawl_live_page('00000000-0000-4000-8000-000000000000') is not null then
    raise exception 'Self-test: crawl_live_page answered without a crawl';
  end if;
  -- A crawl that isn't there is over, and has nowhere to be.
  if (select m.o_place from lore_private.crawl_moment('00000000-0000-4000-8000-000000000000') m) <> 'over'
     or lore_private.crawl_ends_at('00000000-0000-4000-8000-000000000000') is not null then
    raise exception 'Self-test: a crawl that is not there has a night';
  end if;
end $$;

commit;


-- pgTAP outline (becomes supabase/tests/crawl_live.sql on the day this graduates) ------------------------
--
--   Setup: Noah (host), Sam, Ava, Jo, Leo, Maya going; Ben waiting; Theo asked; Dev taken off; a
--   stranger who blocks Noah. Sam follows Ava and nobody else. Crawls made through save_crawl and
--   joined through crawl_ask, then their times moved (as the table owner, inside the test's
--   transaction) so "now" falls where each test needs it:
--     W  four stops 75 minutes apart, walks of 6, 6 and 8 minutes (the seed's West Village crawl).
--     J  the same route hosted by a bar (set_crawl_host before anyone joins), Noah having set it up.
--   "at T+n" below means the crawl's start was set to now() - n. The cases are the tests of
--   CrawlLiveEngineTests, CrawlMoveRulesTests and CrawlLiveStoreTests, by the same names.
--
--   1. Where the crawl is: lore_private.crawl_moment
--      1. no crawl_live row, a minute before the start: 'before', no position, count 4.
--      2. no row, at T+0, T+74m, T+75m, T+150m, T+225m: 'at' 1, 1, 2, 3, 4, by_the_plan true each
--         time. Never 'walking' at any minute of the night: that's the host's word.
--      3. a row 'at' 2 at T+80m: 'at' 2, by_the_plan false. The same row at T+225m (the plan is two
--         stops on): 'at' 4, by_the_plan true. At T+150m (one stop on): still 'at' 2.
--      4. a row 'walking' to 2 at T+70m: 'walking' 2. At T+75m (the plan has reached it): 'at' 2,
--         by_the_plan true.
--      5. a row 'over': 'over'. No row, three hours after the last stop's time: 'over'. A crawl of
--         one long night (last stop 10 hours in): 'over' at twelve hours, not thirteen.
--      6. called off: 'over'. A plan that isn't a crawl, and an id of nothing: 'over', count 0.
--      7. crawl_ends_at: least(start + 12 hours, last stop + 3 hours), for W and for the long night.
--
--   2. Starting and arriving: crawl_live_act 'start', 'arrive'
--      8. Sam 'start': 'dropped'. Noah 'start' 61 minutes early: 'dropped'. 60 minutes early:
--         'started', and the row is 'at' 1. Again: 'dropped', and since is as it was.
--      9. Noah 'start' at T+80m with no row: 'started', and the row is 'at' 2 (where the plan has it).
--     10. 'arrive' by Sam: 'dropped'. By Noah before any start and before the time: 'dropped'.
--     11. at stop 1: 'arrive' 1 is 'dropped' (not forwards); 'arrive' 2 is 'arrived'; 'arrive' 4 from
--         2 is 'arrived' (a bar skipped); 'arrive' 3 from 4 is 'dropped'; 'arrive' 0, 5 and null: 'dropped'.
--     12. walking to 2: 'arrive' 2 is 'arrived'; from a fresh walk to 2, 'arrive' 1 is 'dropped'.
--     13. no row, the plan's times having it at 2: Noah 'arrive' 3 is 'arrived' (no 'start' needed).
--
--   3. "I'm here": 'check_in'
--     14. Ben (waiting), Theo (asked), Dev (taken off), someone holding only the link, the stranger:
--         'dropped' or 'notOpen', and crawl_checkins has no row.
--     15. the crawl at 2: Sam at 2 'checkedIn'; at 3 'checkedIn' (the one after it); at 1 and at 4
--         'dropped'; at 0, 9 and null 'dropped'.
--     16. walking to 3: at 3 'checkedIn'; at 2 and at 4 'dropped'.
--     17. before the start: 'dropped'. At the last stop: only the last stop.
--     18. Sam at 2 twice: 'checkedIn' then 'dropped', one row, its time the first tap's.
--     19. crawl_checkins, crawl_live, crawl_moves and crawl_late have no column whose name holds lat,
--         lng, lon, location, geo or coord; crawl_live_act has no parameter for one.
--     20. Sam leaves (crawl_leave) and taps again: 'dropped'.
--
--   4. "Time to move": 'move'
--     21. Sam: 'dropped'. Noah before the start: 'dropped'. Noah at 1: 'moved'; crawl_moves has
--         (W, 2, Noah); the row is 'walking' to 2. Again at once: 'dropped', still one row.
--     22. after 'arrive' 2, 'move': 'moved' (to 3). One row per walk, three for the night; a fourth
--         'move' at the last stop: 'dropped'.
--     23. a host who walked on without saying so ('arrive' 2 with no move), then 'arrive' 3, then
--         nothing: crawl_moves is empty, and nothing made a row for them.
--     24. nothing in this file inserts into any notification table, calls pg_net or http, or
--         performs pg_notify: the function bodies in pg_proc are searched for those words.
--     25. asking crawl_moment every minute of a night with no taps writes no row anywhere
--         (the clock sends nothing).
--
--   5. "Running late": 'running_late'
--     26. the crawl at 2: Sam with 3: 'saidLate', a row (W, Sam, 3). With null: 'saidLate', the same
--         row now null ("On my way"). With null again: 'dropped'. With 4, with 2, with 1: 'dropped'.
--     27. walking to 3: with 3 'saidLate'; with 4 'dropped'.
--     28. at the last stop: with null 'saidLate'; with any stop 'dropped'.
--     29. Ava, who tapped "I'm here" at 2 while the crawl is at 2: 'dropped'.
--     30. before the start, and for Ben, Theo and Dev: 'dropped'.
--     31. there is no call that sets anyone else's: crawl_live_act takes no user, and the row is
--         auth.uid()'s. Noah, as host, has no way to write a crawl_late row for Sam.
--     32. Sam says 3, then checks in at 2: 'checkedIn', and crawl_late has no row for Sam.
--         crawl_live_page's "late" no longer has him, and nothing anywhere says he was.
--     33. a whole night on which Maya never taps: no crawl_late row, no crawl_checkins row, and no
--         column or key in crawl_live_page that says anything about her.
--
--   6. The end: 'finish', and the clock
--     34. Sam: 'dropped'. Noah at 3 of 4: 'dropped'. Walking to 4: 'dropped'. At 4: 'finished', the
--         row is 'over' with no position.
--     35. with no 'finish', three hours after the last stop's time: crawl_moment is 'over'.
--
--   7. After the end, nothing changes
--     36. after 'finish', and after the clock's end, and on a crawl called off: all six actions by
--         the host and by Sam answer 'dropped', and the four tables are row for row as they were.
--
--   crawl_live_page
--     37. signed out: can't be called (no grant to anon). Ben, Theo, Dev, someone holding the link,
--         the stranger: null, during the night.
--     38. Maya, going, a minute before the start with no row: null. At T+0 with no row: "phase" is
--         'not_started', "moment" is {'at', 1, 4, true}, the three lists are [].
--     39. after Noah starts 30 minutes early: Maya's page is there ("moment" 'at' 1), before the time.
--     40. at stop 2 with Noah, Ava, Jo and Leo checked in and Sam late for 3: Maya's "check_ins" has
--         those four at position 2 in the order they tapped, and earlier ones at 1; "late" is Sam
--         with 3; "moves" is [{2, at}] with no sender.
--     41. after 'finish': null for everyone, Noah included. After the clock's end: null.
--     42. called off mid-night: null.
--     43. the result holds no number of people, no latitude and no longitude: its keys are exactly
--         phase, stop_position, since, moment, check_ins, late, moves.
--     44. someone going who blocks Sam (not Noah): each is missing from the other's "check_ins".
--     45. Sam leaves mid-night: his rows are still in the tables, and are in nobody's page.
--
--   A bar's crawl (J)
--     46. Sam, who follows only Ava: "check_ins" and "late" hold Sam's own and Ava's, and nobody
--         else's, with everyone having tapped. Ava, who follows nobody: only her own.
--     47. Noah, who set it up: only his own and those of the people he follows. He still runs the
--         night: 'start', 'move', 'arrive' and 'finish' all answer for him.
--     48. with lore_private.crawl_bar_organizer_sees_everyone() replaced by true (inside the test's
--         transaction only): Noah's page has everyone's; Sam's is unchanged. Rolled back.
--     49. the venue's own doors (0005's crawl_partner_view, once it exists) return no row, id, time
--         or count from crawl_live, crawl_checkins, crawl_moves or crawl_late.
--
--   Privileges
--     50. anon and authenticated have no privilege on the four tables; row level security is on each
--         with no policy.
--     51. every function here has search_path '' (proconfig) and is security definer; the
--         lore_private ones can't be executed by a client role; crawl_live_act and crawl_live_page
--         can't be executed by anon.
--     52. p_action 'teleport', and null: raises 22023 for someone signed in.
--
--   Cleanup
--     53. after cleanup_expired_night_plans(), 2 days after a crawl started: no row of it is left in
--         crawl_live, crawl_checkins, crawl_moves or crawl_late. A check-in never outlives its crawl.
--     54. deleting a user deletes their check-ins, their "Running late" and the moves they sent.
--
--   With the changes listed at the top (each its own reviewed change):
--     55. save_crawl reordering, adding or removing a stop once the night has a row: refused, with
--         the route as it was. Changing a time: fine.
--     56. crawl_page's "people" and crawl_seen_by name the same people, for every viewer in 37 to 48.
