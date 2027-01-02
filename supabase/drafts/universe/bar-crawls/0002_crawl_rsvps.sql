-- 0002_crawl_rsvps.sql
--
-- DRAFT. NEVER APPLIED. Not a migration: never copy this into supabase/migrations/, never run it
-- against Supabase, and CI doesn't read it. Written by Part 3 of docs/universe/bar-crawls.md
-- (universe/bar-crawls), as the server twin of LoreCore's CrawlRSVPEngine.swift, Crawl21Gate.swift
-- and the people rules in CrawlVisibility.swift. It has not been parsed by Postgres.
--
-- Who's coming on a bar crawl: the cap, the waitlist, "I'm 21 or older", asking to join, and the
-- host's answers. Would build on 0001_crawls.sql.
--
-- What it adds
--   public.crawl_rsvps       one row per person per crawl: where they stand (asked, going,
--                            waitlisted, turned_down, left, taken_off), their place in line (ord),
--                            the time they said "I'm 21 or older", and how they came (app or web).
--                            The host has a row too, going, first in line: room counts them.
--   public.crawl_ask(p_token, p_confirmed_21, p_via)
--                            "I'm in", "Ask to join", "Join the waitlist": the crawl's own rules
--                            decide which. CrawlRSVPAction.ask.
--   public.crawl_decide(p_plan, p_user, p_yes)
--                            the host's "Yes" or "Not this time". .approve and .turnDown.
--   public.crawl_leave(p_plan)
--                            "Can't make it". .leave.
--   public.crawl_take_off(p_plan, p_user)
--                            the host takes someone off. Quiet, and they can't come back. .takeOff.
--   public.crawl_set_cap(p_plan, p_cap)
--                            the host changes the room. Never under who's going. .setCap.
--   lore_private.crawl_move_up(p_plan)
--                            whoever has waited longest gets each spot that opens, until the crawl
--                            starts. Run under the crawl's lock after anything that could open one.
--   lore_private.crawl_bar_organizer_sees_everyone()
--                            THE ONE PLACE the host-visibility rule for a bar's crawl lives on this
--                            side. See section 2.
--
-- What it replaces (README.md, "Reading order")
--   public.crawl_page        with the one that knows people: "full" is true when it is, and who's
--                            going, who asked and the line are there for whoever may see them.
--   public.set_crawl_host    adds what 0001 said this file would: who hosts can't change once anyone
--                            else is on the crawl.
--
-- Each of the five calls answers with one word, the same words as CrawlRSVPOutcome and as
-- Tests/LoreCoreTests/Resources/crawl-rsvp-cases.json:
--   'going'  'waitlisted:next'  'waitlisted'  'asked'  'needs21'  'closed'  'notOpen'  'unchanged'  'done'
-- A refusal is an answer, not an error. Nothing is written unless the word is going, waitlisted,
-- asked or done.
--
-- The nine rules (docs/universe/bar-crawls.md, section 5.6), and where each is kept here:
--   1. 21 and over first            crawl_ask: 'needs21' until p_confirmed_21, kept as a time.
--   2. ask to join                  crawl_ask puts them in 'asked'; crawl_decide answers.
--   3. the cap, and the waitlist    crawl_ask and crawl_decide: going while there's room, else waitlisted.
--   4. moving up                    crawl_move_up, in ord, by itself. Nobody is asked twice.
--   5. leaving                      crawl_leave. The host can't: a crawl is called off, not left.
--   6. a no is silent               'turned_down' is read back as 'asked' by crawl_page, to them.
--   7. taken off is final           crawl_ask answers 'notOpen' for someone taken off, for good.
--   8. the room                     crawl_set_cap, and the guard on crawl_details: never under who's going.
--   9. it closes when it starts     asking, answering and the room stop at starts_at; leaving and
--                                   taking off go on until it's over; nobody moves up after the start.
--
-- Privacy. Nobody reads crawl_rsvps: row level security is on with no policy, and every read goes
-- through crawl_page (the twin of CrawlVisibility.snapshot).
--   signed out                   the route, the cap, "full". Nobody who's going. No count.
--   holding the link, waiting,   their own place ("my"), and nobody else. Someone waiting is told
--   asked, or left               when they're first in line ("next"): a word, never a number.
--   going                        who else is going. On a bar's crawl, only the ones they follow.
--   the host of their own crawl  everyone going, who asked, and the line.
--   whoever set up a bar's crawl what the bar sees, a headcount, plus the friends anyone going
--                                would see. Never who asked, never the line. (Section 2.)
--   a bar                        nothing from here at all. Its number comes from 0005's
--                                crawl_partner_view, which never returns a row of this table.
-- There is no birthday and no ID anywhere: confirmed_21_at is the time of a tap.
--
-- What it leaves for later files: the night itself (0003); the morning after (0004); partner bars
-- and the web page's own way to join without an account (0005 and Part 6: web_name is here for it,
-- and the door for it is not).
--
-- !! CHANGES TO LIVE THINGS THAT MUST SHIP WITH THIS, AND ARE NOT IN THIS FILE !!
--   1. lore_private.can_join_plan must refuse a plan that has a crawl_details row (0001's note).
--      With RSVPs it matters more: join_plan and join_open_plan would put someone on a crawl past
--      the cap, past "Ask to join" and past the 21 and over tap.
--   2. A block must end each one's place on the other's crawls, as 20261228123000 does for
--      plan_joins: set status = 'taken_off' on crawl_rsvps where the crawl's owner and the person
--      have a block between them, then crawl_move_up. crawl_page already hides each from the
--      other; this is what keeps a blocked person from holding a spot.
--   3. save_crawl (0001) should report a cap under who's going as the problem "capBelowGoing", with
--      its other problems. Until it does, the guard in section 4 refuses it with an error instead.
--   Each changes something live or something an earlier draft owns, so each is a real, reviewed
--   migration on the day bar crawls ship. Not now, and not from this folder.
--
-- Limits: at most 400 rows per crawl (going, waiting, asked and gone, together), which is far past
-- the biggest cap of 60 and stops a link being used to fill a table.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regclass('public.crawl_details') is null
     or to_regclass('public.crawl_stops') is null
     or to_regprocedure('public.crawl_page(text, uuid)') is null
     or to_regprocedure('lore_private.crawl_stops_shown(uuid)') is null then
    raise exception 'Apply 0001_crawls.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. The table ---------------------------------------------------------------------------------------
create table if not exists public.crawl_rsvps (
  plan_id          uuid not null references public.night_plans (id) on delete cascade,
  -- Their place in line: when they asked. Someone back after leaving gets a new one, at the end.
  ord              bigserial not null,
  -- Someone on Lore. Null for someone who joined from the web page with only a first name (Part 6).
  user_id          uuid null references public.users (id) on delete cascade,
  web_name         text null,
  status           text not null,
  -- The tap on "I'm 21 or older", as a time. Never a birthday, never an ID. Kept through leaving
  -- and coming back, so nobody is asked twice on one crawl.
  confirmed_21_at  timestamptz null,
  via              text not null default 'app',
  -- They turned on the host's "Time to move" notes (0003 uses it).
  move_notes       boolean not null default false,
  constraint crawl_rsvps_pkey primary key (plan_id, ord),
  constraint crawl_rsvps_status check (status in ('asked', 'going', 'waitlisted', 'turned_down', 'left', 'taken_off')),
  constraint crawl_rsvps_via check (via in ('app', 'web')),
  constraint crawl_rsvps_who check ((user_id is not null and web_name is null)
                                    or (user_id is null and char_length(btrim(web_name)) between 1 and 40))
);

-- One row per person per crawl.
create unique index if not exists crawl_rsvps_person on public.crawl_rsvps (plan_id, user_id) where user_id is not null;
-- "Your crawls": the ones someone is on.
create index if not exists crawl_rsvps_user on public.crawl_rsvps (user_id) where user_id is not null;

comment on table public.crawl_rsvps is
  'Who is on a bar crawl and where they stand. Read only through crawl_page. Deleted with the plan, 2 days after it starts.';
comment on column public.crawl_rsvps.confirmed_21_at is
  'When they tapped "I''m 21 or older" for this crawl. Not a birthday and not a check of one.';

-- Nobody reads or writes it but the functions below.
alter table public.crawl_rsvps enable row level security;
revoke all on table public.crawl_rsvps from public, anon, authenticated;
revoke all on sequence public.crawl_rsvps_ord_seq from public, anon, authenticated;


-- 2. The host-visibility rule for a bar's crawl -------------------------------------------------------
-- THE ONE PLACE THIS RULE LIVES ON THE SERVER. The twin of LoreCore's
-- CrawlVisibility.organizerOfABarsCrawlSees (Packages/LoreCore/Sources/LoreCore/CrawlVisibility.swift).
--
-- On a crawl hosted by a bar, the person who set it up (who speaks for the bar) sees what the bar
-- sees: the friends they follow by name, plus a headcount. Never who asked to join, and never the
-- waitlist. Ben's decision, kept as built (Jan 2 2027): false here is `.asTheBar` there.
--
-- To change the reading, change this to true and that to `.everyone`, together. crawl_page asks
-- this and nothing else decides it ("v_sees_all").
create or replace function lore_private.crawl_bar_organizer_sees_everyone()
returns boolean
language sql
immutable
security definer
set search_path = ''
as $$
  select false;
$$;

revoke all on function lore_private.crawl_bar_organizer_sees_everyone() from public, anon, authenticated;


-- 3. One at a time, moving up, and where someone stands ----------------------------------------------
-- Every change to who's on a crawl, and to its room, happens under this lock, so two asks at once
-- for the last spot get one spot and one place in line. The pattern of plan_joins_enforce_limit
-- (20261228123000), with a key of this file's own.
create or replace function lore_private.crawl_lock(p_plan uuid)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext('lore_private.crawl_rsvps'),
                                           pg_catalog.hashtext(p_plan::text));
end $$;

revoke all on function lore_private.crawl_lock(uuid) from public, anon, authenticated;

-- How many are going, the host included.
create or replace function lore_private.crawl_going(p_plan uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select count(*)::integer from public.crawl_rsvps r where r.plan_id = p_plan and r.status = 'going';
$$;

revoke all on function lore_private.crawl_going(uuid) from public, anon, authenticated;

-- A spot that opened goes to whoever has waited longest, by itself: nobody is asked twice. Not once
-- the crawl has started (nobody gets "you're in" at 11 for a crawl that left at 8), and not on one
-- that's been called off. Returns how many moved. The caller holds crawl_lock.
-- The twin of CrawlRSVPEngine.moveUp and .settle.
create or replace function lore_private.crawl_move_up(p_plan uuid)
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_cap       integer;
  v_cancelled timestamptz;
  v_starts    timestamptz;
  v_room      integer;
  v_moved     integer := 0;
begin
  select d.spot_cap, d.cancelled_at, p.starts_at into v_cap, v_cancelled, v_starts
  from public.crawl_details d
  join public.night_plans p on p.id = d.plan_id
  where d.plan_id = p_plan and p.expires_at > now();
  if not found or v_cancelled is not null or v_starts is null or now() >= v_starts then return 0; end if;

  -- Null: no limit, so everyone waiting moves up (LIMIT NULL is no limit).
  v_room := case when v_cap is null then null else greatest(v_cap - lore_private.crawl_going(p_plan), 0) end;
  with next as (
    select r.ord
    from public.crawl_rsvps r
    where r.plan_id = p_plan and r.status = 'waitlisted'
    order by r.ord
    limit v_room
  )
  update public.crawl_rsvps r
  set status = 'going'
  from next
  where r.plan_id = p_plan and r.ord = next.ord;
  get diagnostics v_moved = row_count;
  return v_moved;
end $$;

revoke all on function lore_private.crawl_move_up(uuid) from public, anon, authenticated;

-- Where one person stands, as the word a call answers with. A no is silent: 'turned_down' reads as
-- 'asked'. Null when they aren't on it. The twin of CrawlRSVPEngine.standing.
create or replace function lore_private.crawl_standing(p_plan uuid, p_user uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case r.status
           when 'going' then 'going'
           when 'asked' then 'asked'
           when 'turned_down' then 'asked'
           when 'waitlisted' then
             case when exists (select 1 from public.crawl_rsvps w
                               where w.plan_id = r.plan_id and w.status = 'waitlisted' and w.ord < r.ord)
                  then 'waitlisted' else 'waitlisted:next' end
           else 'done'
         end
  from public.crawl_rsvps r
  where r.plan_id = p_plan and r.user_id = p_user;
$$;

revoke all on function lore_private.crawl_standing(uuid, uuid) from public, anon, authenticated;


-- 4. The host has a place, and the room never goes under who's going ----------------------------------
-- Whoever makes a crawl is going, first in line: room counts them. save_crawl (0001) inserts the
-- crawl_details row; this puts them on. Making it is their own yes to 21 and over, as
-- LocalCrawlStore.save keeps it.
create or replace function lore_private.crawl_details_host_row()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.crawl_rsvps (plan_id, user_id, status, confirmed_21_at, via)
  select p.id, p.user_id, 'going', case when new.asks_21 then now() end, 'app'
  from public.night_plans p
  where p.id = new.plan_id
  on conflict (plan_id, user_id) where user_id is not null do nothing;
  return new;
end $$;

revoke all on function lore_private.crawl_details_host_row() from public, anon, authenticated;

drop trigger if exists crawl_details_host_row on public.crawl_details;
create trigger crawl_details_host_row
  after insert on public.crawl_details
  for each row execute function lore_private.crawl_details_host_row();

-- Crawls made before this file (none, outside a test database).
insert into public.crawl_rsvps (plan_id, user_id, status, confirmed_21_at, via)
select p.id, p.user_id, 'going', case when d.asks_21 then now() end, 'app'
from public.crawl_details d
join public.night_plans p on p.id = d.plan_id
on conflict (plan_id, user_id) where user_id is not null do nothing;

-- The room can't go under who's going, whoever writes it: lowering it never takes anyone off
-- (CrawlCapRules.canSet, and CrawlDraftProblem.capBelowGoing). crawl_set_cap checks first and
-- answers 'unchanged'; this is the backstop for save_crawl, which doesn't know people yet (see
-- the third note at the top). More room, or no limit, moves the line up.
create or replace function lore_private.crawl_details_cap_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.spot_cap is distinct from old.spot_cap then
    perform lore_private.crawl_lock(new.plan_id);
    if new.spot_cap is not null and new.spot_cap < lore_private.crawl_going(new.plan_id) then
      raise exception 'capBelowGoing' using errcode = '23514';
    end if;
  end if;
  return new;
end $$;

revoke all on function lore_private.crawl_details_cap_guard() from public, anon, authenticated;

drop trigger if exists crawl_details_cap_guard on public.crawl_details;
create trigger crawl_details_cap_guard
  before update of spot_cap on public.crawl_details
  for each row execute function lore_private.crawl_details_cap_guard();

create or replace function lore_private.crawl_details_cap_moved()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.spot_cap is distinct from old.spot_cap then
    perform lore_private.crawl_move_up(new.plan_id);
  end if;
  return null;
end $$;

revoke all on function lore_private.crawl_details_cap_moved() from public, anon, authenticated;

drop trigger if exists crawl_details_cap_moved on public.crawl_details;
create trigger crawl_details_cap_moved
  after update of spot_cap on public.crawl_details
  for each row execute function lore_private.crawl_details_cap_moved();


-- 5. public.crawl_ask --------------------------------------------------------------------------------
-- The one button: "I'm in", "Ask to join" or "Join the waitlist". From the link, signed in. The
-- crawl's own rules decide what comes of it. The twin of CrawlRSVPAction.ask, in the engine's order:
--   called off, over, or started            'closed'
--   taken off                               'notOpen', for good
--   on it already, in any way               'unchanged' (someone the host said no to as well)
--   the crawl asks for 21, and no yes yet   'needs21'
--   an ask-to-join crawl                    'asked'
--   room                                    'going'
--   full                                    'waitlisted:next' or 'waitlisted'
-- 'notOpen' too for a code that opens nothing, a plan that isn't a crawl, and a block either way.
--
-- p_confirmed_21 is the tap on "I'm 21 or older", just now. A yes kept from before on this crawl
-- counts (Crawl21Gate.needsTap). An age band from Apple's Declared Age Range would be passed as true
-- by the app: the server has no age to check, and doesn't pretend to.
create or replace function public.crawl_ask(p_token text, p_confirmed_21 boolean default false, p_via text default 'app')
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
  v_mine    public.crawl_rsvps;
  v_status  text;
begin
  if v_uid is null or p_token is null or p_token !~ '^[0-9a-f]{32}$' then return 'notOpen'; end if;
  if p_via is null or p_via not in ('app', 'web') then
    raise exception 'via is app or web' using errcode = '22023';
  end if;

  select * into v_plan from public.night_plans p where p.share_token = p_token and p.expires_at > now();
  if v_plan.id is null then return 'notOpen'; end if;
  if lore_private.block_between(v_plan.user_id, v_uid) then return 'notOpen'; end if;

  perform lore_private.crawl_lock(v_plan.id);
  select * into v_details from public.crawl_details d where d.plan_id = v_plan.id;
  if v_details.plan_id is null then return 'notOpen'; end if;
  -- Called off, or started: the list is closed.
  if v_details.cancelled_at is not null or v_plan.starts_at is null or now() >= v_plan.starts_at then
    return 'closed';
  end if;

  select * into v_mine from public.crawl_rsvps r where r.plan_id = v_plan.id and r.user_id = v_uid;
  if v_mine.status = 'taken_off' then return 'notOpen'; end if;
  if v_mine.status in ('going', 'waitlisted', 'asked', 'turned_down') then return 'unchanged'; end if;
  if v_details.asks_21 and not coalesce(p_confirmed_21, false) and v_mine.confirmed_21_at is null then
    return 'needs21';
  end if;
  if v_mine.plan_id is null and (select count(*) from public.crawl_rsvps r where r.plan_id = v_plan.id) >= 400 then
    return 'notOpen';
  end if;

  -- A bar's crawl is always a link crawl, whatever it was saved as (CrawlRSVPEngine.access).
  v_status := case
    when v_details.access = 'approval' and v_details.host_kind = 'person' then 'asked'
    when v_details.spot_cap is null or lore_private.crawl_going(v_plan.id) < v_details.spot_cap then 'going'
    else 'waitlisted' end;

  if v_mine.plan_id is null then
    insert into public.crawl_rsvps (plan_id, user_id, status, confirmed_21_at, via)
    values (v_plan.id, v_uid, v_status, case when v_details.asks_21 then now() end, p_via);
  else
    -- Back after leaving: a new place in line, and the yes to 21 they gave before is kept.
    update public.crawl_rsvps r
    set status = v_status,
        ord = pg_catalog.nextval('public.crawl_rsvps_ord_seq'::pg_catalog.regclass),
        confirmed_21_at = coalesce(r.confirmed_21_at, case when v_details.asks_21 then now() end),
        via = p_via
    where r.plan_id = v_plan.id and r.user_id = v_uid;
  end if;

  perform lore_private.crawl_move_up(v_plan.id);
  return lore_private.crawl_standing(v_plan.id, v_uid);
end $$;

revoke all on function public.crawl_ask(text, boolean, text) from public, anon;
grant execute on function public.crawl_ask(text, boolean, text) to authenticated;


-- 6. public.crawl_decide -----------------------------------------------------------------------------
-- The host's answer to someone who asked: "Yes" (p_yes) or "Not this time". One yes is enough:
-- with no room they wait, and move up without being asked about again. A no is kept as
-- 'turned_down' and told to nobody: they go on reading "Asked to join".
-- The twin of .approve and .turnDown:
--   called off, over, or started            'closed'
--   not the host, or a bar's crawl          'notOpen' (a bar never sees who asks, so nobody answers for it)
--   they haven't asked (or were answered)   'unchanged'
--   yes                                     where they now stand: 'going', 'waitlisted:next', 'waitlisted'
--   not this time                           'done'
create or replace function public.crawl_decide(p_plan uuid, p_user uuid, p_yes boolean)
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
begin
  if v_uid is null or p_plan is null or p_user is null or p_yes is null then return 'notOpen'; end if;
  select * into v_plan from public.night_plans p where p.id = p_plan and p.expires_at > now();
  if v_plan.id is null then return 'notOpen'; end if;

  perform lore_private.crawl_lock(v_plan.id);
  select * into v_details from public.crawl_details d where d.plan_id = v_plan.id;
  if v_details.plan_id is null then return 'notOpen'; end if;
  if v_details.cancelled_at is not null or v_plan.starts_at is null or now() >= v_plan.starts_at then
    return 'closed';
  end if;
  if v_plan.user_id <> v_uid or v_details.host_kind <> 'person' then return 'notOpen'; end if;
  if not exists (select 1 from public.crawl_rsvps r
                 where r.plan_id = v_plan.id and r.user_id = p_user and r.status = 'asked') then
    return 'unchanged';
  end if;

  if not p_yes then
    update public.crawl_rsvps r set status = 'turned_down' where r.plan_id = v_plan.id and r.user_id = p_user;
    perform lore_private.crawl_move_up(v_plan.id);
    return 'done';
  end if;

  update public.crawl_rsvps r
  set status = case when v_details.spot_cap is null or lore_private.crawl_going(v_plan.id) < v_details.spot_cap
                    then 'going' else 'waitlisted' end
  where r.plan_id = v_plan.id and r.user_id = p_user;
  perform lore_private.crawl_move_up(v_plan.id);
  return lore_private.crawl_standing(v_plan.id, p_user);
end $$;

revoke all on function public.crawl_decide(uuid, uuid, boolean) from public, anon;
grant execute on function public.crawl_decide(uuid, uuid, boolean) to authenticated;


-- 7. public.crawl_leave ------------------------------------------------------------------------------
-- "Can't make it", from going, waiting or asked. Their row stays as 'left' (with the yes to 21 they
-- gave), so coming back is one tap. A spot they held goes to whoever has waited longest, until the
-- crawl starts. The twin of .leave:
--   called off or over (12 hours past)      'closed'
--   the host, not on it, or gone already    'unchanged' (a crawl is called off, not left)
--   otherwise                               'done'
create or replace function public.crawl_leave(p_plan uuid)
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
begin
  if v_uid is null or p_plan is null then return 'notOpen'; end if;
  select * into v_plan from public.night_plans p where p.id = p_plan and p.expires_at > now();
  if v_plan.id is null then return 'notOpen'; end if;

  perform lore_private.crawl_lock(v_plan.id);
  select * into v_details from public.crawl_details d where d.plan_id = v_plan.id;
  if v_details.plan_id is null then return 'notOpen'; end if;
  if v_details.cancelled_at is not null or v_plan.starts_at is null
     or now() >= v_plan.starts_at + interval '12 hours' then
    return 'closed';
  end if;
  if v_plan.user_id = v_uid then return 'unchanged'; end if;

  update public.crawl_rsvps r
  set status = 'left'
  where r.plan_id = v_plan.id and r.user_id = v_uid
    and r.status in ('going', 'waitlisted', 'asked', 'turned_down');
  if not found then return 'unchanged'; end if;
  perform lore_private.crawl_move_up(v_plan.id);
  return 'done';
end $$;

revoke all on function public.crawl_leave(uuid) from public, anon;
grant execute on function public.crawl_leave(uuid) to authenticated;


-- 8. public.crawl_take_off ---------------------------------------------------------------------------
-- The host takes someone off, from going, waiting or asked. Quiet: nobody is told. Final: the link
-- won't let them back on ("Taking someone off is quiet. The link won't let them back on.").
-- The twin of .takeOff:
--   called off or over (12 hours past)      'closed'
--   not the host                            'notOpen'
--   the host themselves, nobody, or someone already taken off   'unchanged'
--   otherwise                               'done'
-- On a bar's crawl whoever set it up can do this too, for the people they can see (section 2).
create or replace function public.crawl_take_off(p_plan uuid, p_user uuid)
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
begin
  if v_uid is null or p_plan is null or p_user is null then return 'notOpen'; end if;
  select * into v_plan from public.night_plans p where p.id = p_plan and p.expires_at > now();
  if v_plan.id is null then return 'notOpen'; end if;

  perform lore_private.crawl_lock(v_plan.id);
  select * into v_details from public.crawl_details d where d.plan_id = v_plan.id;
  if v_details.plan_id is null then return 'notOpen'; end if;
  if v_details.cancelled_at is not null or v_plan.starts_at is null
     or now() >= v_plan.starts_at + interval '12 hours' then
    return 'closed';
  end if;
  if v_plan.user_id <> v_uid then return 'notOpen'; end if;
  if p_user = v_uid then return 'unchanged'; end if;

  update public.crawl_rsvps r
  set status = 'taken_off'
  where r.plan_id = v_plan.id and r.user_id = p_user and r.status <> 'taken_off';
  if not found then return 'unchanged'; end if;
  perform lore_private.crawl_move_up(v_plan.id);
  return 'done';
end $$;

revoke all on function public.crawl_take_off(uuid, uuid) from public, anon;
grant execute on function public.crawl_take_off(uuid, uuid) to authenticated;


-- 9. public.crawl_set_cap ----------------------------------------------------------------------------
-- The host changes the room: 2 to 60, or null for no limit. Never under who's going, so lowering it
-- takes nobody off. More room, or no limit, moves the line up (the trigger in section 4).
-- The twin of .setCap and CrawlCapRules.canSet:
--   called off, over, or started            'closed'
--   not the host                            'notOpen'
--   the room it already has, out of range, or under who's going   'unchanged'
--   otherwise                               'done'
create or replace function public.crawl_set_cap(p_plan uuid, p_cap integer default null)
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
begin
  if v_uid is null or p_plan is null then return 'notOpen'; end if;
  select * into v_plan from public.night_plans p where p.id = p_plan and p.expires_at > now();
  if v_plan.id is null then return 'notOpen'; end if;

  perform lore_private.crawl_lock(v_plan.id);
  select * into v_details from public.crawl_details d where d.plan_id = v_plan.id;
  if v_details.plan_id is null then return 'notOpen'; end if;
  if v_details.cancelled_at is not null or v_plan.starts_at is null or now() >= v_plan.starts_at then
    return 'closed';
  end if;
  if v_plan.user_id <> v_uid then return 'notOpen'; end if;
  if p_cap is not distinct from v_details.spot_cap
     or (p_cap is not null and (p_cap not between 2 and 60 or p_cap < lore_private.crawl_going(v_plan.id))) then
    return 'unchanged';
  end if;

  update public.crawl_details d set spot_cap = p_cap where d.plan_id = v_plan.id;
  return 'done';
end $$;

revoke all on function public.crawl_set_cap(uuid, integer) from public, anon;
grant execute on function public.crawl_set_cap(uuid, integer) to authenticated;


-- 10. public.crawl_page, the one that knows people ---------------------------------------------------
-- Replaces 0001's. By its token (the link), or by its id for whoever set it up and for anyone on it
-- (going, waiting or asked; until then the link is the only way in). Null for anything the caller
-- can't open: a wrong code, a crawl that's gone, a block either way.
--
-- The twin of CrawlVisibility.snapshot(of:in:for:now:). Everything 0001's returned, and:
--   "full"       the cap is reached. For everyone: it's a fact about the night, like the cap.
--   "my"         the caller's own place, when they have one: {"status", "next", "confirmed_21",
--                "move_notes"}. 'turned_down' is given as 'asked': a no is silent. "next" is true
--                for someone waiting who is first in line. It's a word on the page, never a number.
--   "people"     who's going, in the order they got on. Only for the host and for people going;
--                for everyone else, and on a crawl that's called off, it's empty.
--                On a bar's crawl: only the caller and the ones the caller follows, for whoever
--                set it up too (unless section 2 says otherwise). Never someone with a block
--                either way. Someone who joined from the web page is a first name and nothing else.
--   "asked", "waitlist"
--                only for the host of their own crawl ("v_sees_all"): never on a bar's crawl, by
--                section 2, and the keys aren't there at all for anyone else.
--   "headcount"  only for whoever set up a bar's crawl: the number the bar gets. Nobody else is
--                given a count of anything.
create or replace function public.crawl_page(p_token text default null, p_plan uuid default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid      uuid := auth.uid();
  v_plan     public.night_plans;
  v_details  public.crawl_details;
  v_mine     boolean;
  v_host     jsonb;
  v_rsvp     public.crawl_rsvps;
  v_going    integer;
  v_by_bar   boolean;
  v_sees_all boolean;
  v_my       jsonb;
  v_people   jsonb := '[]'::jsonb;
  v_out      jsonb;
begin
  if p_token is not null then
    if p_token !~ '^[0-9a-f]{32}$' then return null; end if;
    select * into v_plan from public.night_plans p where p.share_token = p_token and p.expires_at > now();
  elsif p_plan is not null and v_uid is not null then
    select * into v_plan from public.night_plans p
    where p.id = p_plan and p.expires_at > now()
      and (p.user_id = v_uid
           or exists (select 1 from public.crawl_rsvps r
                      where r.plan_id = p.id and r.user_id = v_uid
                        and r.status in ('going', 'waitlisted', 'asked', 'turned_down')));
  else
    return null;
  end if;
  if v_plan.id is null then return null; end if;

  select * into v_details from public.crawl_details d where d.plan_id = v_plan.id;
  -- A plan that isn't a crawl has its own page (plan_invite).
  if v_details.plan_id is null then return null; end if;

  v_mine := coalesce(v_plan.user_id = v_uid, false);
  if v_uid is not null and not v_mine and lore_private.block_between(v_plan.user_id, v_uid) then
    return null;
  end if;

  v_by_bar := v_details.host_kind = 'bar';
  if v_by_bar then
    select jsonb_build_object('kind', 'bar', 'venue_id', v.id, 'name', v.name) into v_host
    from public.venues v where v.id = v_details.host_venue_id and v.is_active;
    -- The bar's page was turned off: the crawl keeps its route, and says no more about who hosts.
    v_host := coalesce(v_host, jsonb_build_object('kind', 'bar'));
  else
    select case when v_uid is null
                then jsonb_build_object('kind', 'person', 'name', split_part(btrim(u.display_name), ' ', 1))
                else jsonb_build_object('kind', 'person', 'id', u.id, 'username', u.username,
                                        'name', u.display_name, 'avatar_url', u.avatar_url) end
      into v_host
    from public.users u where u.id = v_plan.user_id;
  end if;

  v_going := lore_private.crawl_going(v_plan.id);
  -- THE HOST-VISIBILITY RULE: everything below that's only for "the host" asks this. On a bar's
  -- crawl it is whatever section 2 says, which is: no.
  v_sees_all := v_mine and (not v_by_bar or lore_private.crawl_bar_organizer_sees_everyone());

  if v_uid is not null then
    select * into v_rsvp from public.crawl_rsvps r where r.plan_id = v_plan.id and r.user_id = v_uid;
  end if;
  if v_rsvp.plan_id is not null then
    v_my := jsonb_build_object(
      -- A no is silent.
      'status', case when v_rsvp.status = 'turned_down' then 'asked' else v_rsvp.status end,
      'next', v_details.cancelled_at is null and v_rsvp.status = 'waitlisted'
              and not exists (select 1 from public.crawl_rsvps w
                              where w.plan_id = v_plan.id and w.status = 'waitlisted' and w.ord < v_rsvp.ord),
      'confirmed_21', v_rsvp.confirmed_21_at is not null,
      'move_notes', v_rsvp.move_notes);
  end if;

  -- Who's going: for the host, and for people going. Nobody on a crawl that's called off.
  if v_details.cancelled_at is null and (v_mine or v_rsvp.status = 'going') then
    select coalesce(jsonb_agg(x.person order by x.ord), '[]'::jsonb) into v_people
    from (select r.ord,
                 case when u.id is null
                      then jsonb_build_object('name', split_part(btrim(r.web_name), ' ', 1))
                      else jsonb_strip_nulls(jsonb_build_object('id', u.id, 'username', u.username,
                                                                'name', u.display_name, 'avatar_url', u.avatar_url))
                 end as person
          from public.crawl_rsvps r
          left join public.users u on u.id = r.user_id
          where r.plan_id = v_plan.id and r.status = 'going'
            and (r.user_id = v_uid
                 or ((r.user_id is null or not lore_private.block_between(r.user_id, v_uid))
                     -- On a bar's crawl, who's in stays private: the ones the caller follows.
                     and (not v_by_bar or v_sees_all
                          or exists (select 1 from public.follows f
                                     where f.follower_id = v_uid and f.following_id = r.user_id))))
          order by r.ord
          limit 400) x;
  end if;

  v_out := jsonb_build_object(
    'id', v_plan.id,
    'token', case when v_mine then v_plan.share_token end,
    'name', v_plan.title,
    'starts_at', v_plan.starts_at,
    'time_zone', v_details.time_zone,
    'expires_at', v_plan.expires_at,
    'look', v_plan.look,
    'host', v_host,
    'stops', lore_private.crawl_stops_shown(v_plan.id),
    'access', case when v_by_bar then 'link' else v_details.access end,
    'spot_cap', v_details.spot_cap,
    'asks_21', v_details.asks_21,
    'cancelled_at', v_details.cancelled_at,
    'mine', v_mine,
    -- Joining closes when the crawl starts (rule 9); the crawl itself is open for 12 hours after.
    'open', v_details.cancelled_at is null and now() < v_plan.starts_at + interval '12 hours',
    'list_open', v_details.cancelled_at is null and now() < v_plan.starts_at,
    'full', v_details.spot_cap is not null and v_going >= v_details.spot_cap,
    'people', v_people);
  if v_my is not null then v_out := v_out || jsonb_build_object('my', v_my); end if;

  if v_mine and v_details.cancelled_at is null then
    -- Whoever speaks for a bar that hosts gets the number the bar gets.
    if v_by_bar then v_out := v_out || jsonb_build_object('headcount', v_going); end if;
    if v_sees_all then
      v_out := v_out || jsonb_build_object(
        'asked', (select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                           'id', u.id, 'username', u.username, 'name', u.display_name, 'avatar_url', u.avatar_url))
                         order by r.ord), '[]'::jsonb)
                  from public.crawl_rsvps r join public.users u on u.id = r.user_id
                  where r.plan_id = v_plan.id and r.status = 'asked'
                    and not lore_private.block_between(u.id, v_uid)),
        'waitlist', (select coalesce(jsonb_agg(
                              case when u.id is null
                                   then jsonb_build_object('name', split_part(btrim(r.web_name), ' ', 1))
                                   else jsonb_strip_nulls(jsonb_build_object(
                                          'id', u.id, 'username', u.username, 'name', u.display_name,
                                          'avatar_url', u.avatar_url)) end
                              order by r.ord), '[]'::jsonb)
                     from public.crawl_rsvps r left join public.users u on u.id = r.user_id
                     where r.plan_id = v_plan.id and r.status = 'waitlisted'
                       and (r.user_id is null or not lore_private.block_between(r.user_id, v_uid))));
    end if;
  end if;
  return v_out;
end $$;

revoke all on function public.crawl_page(text, uuid) from public;
grant execute on function public.crawl_page(text, uuid) to anon, authenticated;


-- 11. public.set_crawl_host, with people in mind -----------------------------------------------------
-- Replaces 0001's, adding what it said this file would. Who hosts decides who sees who's coming
-- (on a bar's crawl: friends and a number, and whoever set it up sees no more than the bar). So it
-- can't change once anyone but that person is on the crawl, either way: they said yes knowing who'd
-- see. The twin of LocalCrawlStore.save's CrawlDraftProblem.hostIsSet.
create or replace function public.set_crawl_host(p_plan uuid, p_venue uuid default null)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner   uuid;
  v_details public.crawl_details;
begin
  select p.user_id into v_owner from public.night_plans p where p.id = p_plan and p.expires_at > now() for update;
  if not found then return false; end if;
  perform lore_private.crawl_lock(p_plan);
  select * into v_details from public.crawl_details d where d.plan_id = p_plan;
  if v_details.plan_id is null or v_details.cancelled_at is not null then return false; end if;

  -- The same host again is fine, and changes nothing.
  if (p_venue is null and v_details.host_kind = 'person')
     or (p_venue is not null and v_details.host_kind = 'bar' and v_details.host_venue_id = p_venue) then
    return true;
  end if;
  if exists (select 1 from public.crawl_rsvps r
             where r.plan_id = p_plan and r.user_id is distinct from v_owner
               and r.status not in ('left', 'taken_off')) then
    return false;
  end if;

  if p_venue is null then
    update public.crawl_details d set host_kind = 'person', host_venue_id = null where d.plan_id = p_plan;
    return true;
  end if;
  if v_details.access <> 'link'
     or not exists (select 1 from public.venues v where v.id = p_venue and v.is_active)
     or not exists (select 1 from public.crawl_stops s where s.plan_id = p_plan and s.venue_id = p_venue) then
    return false;
  end if;
  update public.crawl_details d set host_kind = 'bar', host_venue_id = p_venue where d.plan_id = p_plan;
  return true;
end $$;

revoke all on function public.set_crawl_host(uuid, uuid) from public, anon, authenticated;
grant execute on function public.set_crawl_host(uuid, uuid) to service_role;


comment on function public.crawl_page(text, uuid) is
  'A bar crawl as the caller may see it. Signed out: its name, time, route, host line, cap and whether it is full; no person, and no count. Null when it can''t be opened.';
comment on function public.crawl_ask(text, boolean, text) is
  'Join a bar crawl from its link: going, waiting or asked, by the crawl''s own rules. Answers with one word; a refusal is an answer.';
comment on function lore_private.crawl_bar_organizer_sees_everyone() is
  'The host-visibility rule for a bar''s crawl. False: whoever set it up sees what the bar sees (friends by name, a headcount), never who asked or who is waiting. Twin of CrawlVisibility.organizerOfABarsCrawlSees.';

-- Self-test (writes nothing; a failure undoes the whole file).
do $$
begin
  if has_function_privilege('anon', 'public.crawl_ask(text, boolean, text)', 'EXECUTE')
     or has_function_privilege('anon', 'public.crawl_decide(uuid, uuid, boolean)', 'EXECUTE')
     or has_function_privilege('anon', 'public.crawl_leave(uuid)', 'EXECUTE')
     or has_function_privilege('anon', 'public.crawl_take_off(uuid, uuid)', 'EXECUTE')
     or has_function_privilege('anon', 'public.crawl_set_cap(uuid, integer)', 'EXECUTE')
     or has_function_privilege('anon', 'public.set_crawl_host(uuid, uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.set_crawl_host(uuid, uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'lore_private.crawl_move_up(uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'lore_private.crawl_lock(uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'lore_private.crawl_going(uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'lore_private.crawl_standing(uuid, uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'lore_private.crawl_bar_organizer_sees_everyone()', 'EXECUTE')
     or has_table_privilege('anon', 'public.crawl_rsvps', 'SELECT')
     or has_table_privilege('authenticated', 'public.crawl_rsvps', 'SELECT, INSERT, UPDATE, DELETE') then
    raise exception 'Self-test: a client role can do more than it should';
  end if;
  if not (select c.relrowsecurity from pg_catalog.pg_class c where c.oid = 'public.crawl_rsvps'::regclass) then
    raise exception 'Self-test: crawl_rsvps is readable without its function';
  end if;
  if exists (select 1 from pg_catalog.pg_policies p where p.schemaname = 'public' and p.tablename = 'crawl_rsvps') then
    raise exception 'Self-test: crawl_rsvps has a policy, so something reads it directly';
  end if;
  -- Ben's decision, kept as built. Changing it is changing this line too, on purpose.
  if lore_private.crawl_bar_organizer_sees_everyone() then
    raise exception 'Self-test: the host-visibility rule for a bar''s crawl is not the one that was decided';
  end if;
  if public.crawl_page() is not null or public.crawl_page('not a code') is not null then
    raise exception 'Self-test: crawl_page answered without a crawl';
  end if;
  -- Signed out, every call is a refusal and writes nothing.
  if public.crawl_ask('0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a', true) <> 'notOpen'
     or public.crawl_leave('00000000-0000-4000-8000-000000000000') <> 'notOpen'
     or public.crawl_decide('00000000-0000-4000-8000-000000000000', '00000000-0000-4000-8000-000000000001', true) <> 'notOpen'
     or public.crawl_take_off('00000000-0000-4000-8000-000000000000', '00000000-0000-4000-8000-000000000001') <> 'notOpen'
     or public.crawl_set_cap('00000000-0000-4000-8000-000000000000', 12) <> 'notOpen' then
    raise exception 'Self-test: a call did something with nobody signed in';
  end if;
end $$;

commit;


-- pgTAP outline (becomes supabase/tests/crawl_rsvps.sql on the day this graduates) ----------------------
--
--   Setup: Noah (host), Sam, Ava, Kit, Morgan, Ben, and a stranger who blocks Noah. Sam follows Ava
--   and nobody else. Three crawls made through save_crawl, all a week ahead: A (link, room for 3,
--   asks 21), B (approval, room for 3), C (link, no cap, asks_21 false). An active venue on A's route.
--   The steps of Tests/LoreCoreTests/Resources/crawl-rsvp-cases.json are the long form of 1 to 30:
--   the day this graduates, a loader runs that file against these functions as it runs against
--   CrawlRSVPEngine and the web page's JavaScript.
--
--   The host's own row
--     1. after save_crawl: crawl_rsvps has one row, Noah, 'going', confirmed_21_at set on A and B and
--        null on C. Saving the same crawl again adds no row.
--
--   crawl_ask
--     2. signed out, a malformed token, a token of a plan that isn't a crawl, the stranger: 'notOpen',
--        and no row.
--     3. Sam on A with p_confirmed_21 false: 'needs21', no row. With true: 'going', confirmed_21_at set.
--     4. Sam on C with false: 'going' (the crawl doesn't ask), confirmed_21_at null.
--     5. Sam again on A: 'unchanged', still one row.
--     6. Ava on A: 'going' (3 of 3). Kit: 'waitlisted:next'. Morgan: 'waitlisted'.
--     7. Sam on B: 'asked'. Sam again: 'unchanged'.
--     8. Noah on his own crawl: 'unchanged'.
--     9. after starts_at: 'closed' for someone new, and 'unchanged' is not reached.
--    10. on a crawl called off: 'closed'.
--    11. p_via 'fax': raises 22023.
--    12. two sessions asking for A's last spot at once (two connections, one held at the lock): one
--        'going', one 'waitlisted:next', going is 3.
--    13. the 401st row on one crawl: 'notOpen'.
--
--   crawl_leave and moving up
--    14. Ava leaves A: 'done'; Kit is 'going' with nobody having done anything; Morgan is
--        'waitlisted:next' in crawl_page's "my".
--    15. Ava asks again: 'waitlisted' (behind Morgan: a new ord), and 'needs21' is not asked of her twice.
--    16. Noah leaves his own crawl: 'unchanged'.
--    17. someone who isn't on it, and someone who already left: 'unchanged'.
--    18. after starts_at Sam leaves: 'done', and nobody moves up. 13 hours after: 'closed'.
--
--   crawl_decide
--    19. Sam calling it on Noah's crawl B: 'notOpen'. On a bar's crawl, whoever set it up: 'notOpen'.
--    20. Noah says yes to Sam: 'going'. Yes again: 'unchanged'.
--    21. with B full, Noah says yes to Kit: 'waitlisted:next'; someone leaves; Kit is 'going' and Noah
--        wasn't asked again.
--    22. Noah says no to Morgan: 'done'; Morgan's crawl_page "my".status is still 'asked', and is
--        byte for byte what it was before; Morgan asking again: 'unchanged'.
--    23. after starts_at: 'closed'.
--
--   crawl_take_off
--    24. Sam calling it: 'notOpen'. Noah on himself: 'unchanged'.
--    25. Noah takes Sam off A: 'done'; the line moves up; Sam's crawl_ask: 'notOpen', now and after
--        Noah raises the cap; Sam's crawl_page by id: null, by token: "my".status 'taken_off', no people.
--    26. taking someone off who asked, and someone who's waiting: 'done' both.
--
--   crawl_set_cap, and the guard
--    27. Sam: 'notOpen'. Noah to the same cap, to 1, to 61, to under who's going: 'unchanged'.
--    28. Noah to one more: 'done', and the first in line is going. To null: 'done', nobody waits.
--    29. an update of crawl_details.spot_cap under who's going (as save_crawl would): raises 23514
--        'capBelowGoing', and the cap is as it was.
--    30. after starts_at: 'closed'.
--
--   crawl_page
--    31. anon by token: "full" true on A when it is; "people" is []; no "my", "asked", "waitlist" or
--        "headcount" key; the result holds no user id but the host's own absence of one (first name only).
--    32. Kit, holding the link and not on it: "people" [], no "my".
--    33. Morgan waiting: "my" is {"status": "waitlisted", "next": true, ...}; "people" [].
--        Ben behind Morgan: "next" false. No number anywhere in either result but the cap.
--    34. Sam going on A: "people" has everyone going, in ord, each with id, username, name, photo.
--    35. Noah on A: "people", "waitlist" in ord; on B: "asked" too. No "headcount".
--    36. by id: Noah, and anyone going, waiting or asked: the page. Someone who left, or was taken
--        off, or never joined: null.
--    37. the stranger who blocks Noah: null by token. Someone going who blocks Sam (not Noah): each
--        is missing from the other's "people".
--    38. A hosted by a bar (set_crawl_host before anyone joins), then Sam and Ava join:
--        Sam's "people" is Sam and Ava (he follows her); Ava's is only Ava.
--        Noah's, who set it up: only the ones Noah follows, and "headcount" 3. No "asked" key and no
--        "waitlist" key, with people waiting. "access" is 'link' whatever was saved.
--    39. with lore_private.crawl_bar_organizer_sees_everyone() replaced by true (inside the test's
--        transaction only): Noah's page on that crawl has everyone, and "waitlist". Rolled back.
--    40. called off: "people" [], no "headcount", "my".next false, "open" and "list_open" false.
--
--   set_crawl_host
--    41. with only Noah on it: a venue on the route, true; null, true (handed back).
--    42. once Sam is on it: a venue, false; and on a bar's crawl once Sam is on it, null is false:
--        whoever set it up can't hand it to themselves to see the names.
--    43. the same host again: true, and nothing changed. After Sam leaves: it can change again.
--
--   Privileges
--    44. anon and authenticated have no privilege on crawl_rsvps or its sequence; row level security
--        is on with no policy.
--    45. every function here has search_path '' (proconfig) and is security definer; the lore_private
--        ones can't be executed by a client role.
--
--   Cleanup
--    46. after cleanup_expired_night_plans(): no crawl_rsvps row of an expired crawl is left.
--
--   With the live changes listed at the top (each its own migration):
--    47. join_plan and join_open_plan on a crawl's token: 'unavailable', and plan_joins has no row.
--    48. Sam blocks Noah while going on A: Sam's row is 'taken_off' and the line moved up.
