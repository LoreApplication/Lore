-- 20261220120000_deepvision_feedback.sql
--
-- Deepvision's place guess, corrected by the person: one write-only RPC and the table it writes
-- to. When someone confirms the place Lore guessed for a stop, taps option 2 or 3, or picks a
-- different place, and then keeps that night, the app sends one small entry per stop here so the
-- crowd data can learn which place a spot really is. Nothing reads the table yet: a later file
-- can (see lore_private.deepvision_hand_picked at the end).
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as postgres, after his
-- OK. Nothing in the app or CI sends this file to the live project. Apply it after every earlier
-- file; the guard refuses otherwise. One transaction, safe to re-run. It adds one table and
-- three functions and changes no existing table, column, policy or function
-- (deepvision_signals is untouched).
--
-- The app calls it only behind LaunchFlags.deepvisionFeedback (off until Ben turns it on), from
-- SupabaseAPI.sendDeepvisionFeedback, after the night is saved. LoreCore's DeepvisionFeedback
-- builds the body. The app doesn't wait on the answer or show it: fire and forget.
--
--   public.deepvision_feedback(p_night_date text, p_stops jsonb) -> integer
--     p_night_date  "yyyy-MM-dd", the night's date as nights.date has it (before 7 AM belongs to
--                   the night before)
--     p_stops  [{ "venue": text, "category": text (optional),
--                 "venue_lat": number, "venue_lng": number (optional, both or neither),
--                 "lat": number, "lng": number,
--                 "altitude_m": number (optional), "accuracy_m": number (optional),
--                 "minutes": 0..1439,
--                 "choice": "confirmed" | "option2" | "option3" | "changed" | "searched",
--                 "rank": 1..3 (optional), "guess": text (optional) }]
--              venue        the place the stop ended up as
--              venue_lat/lng  that place's own pin
--              lat, lng     where the phone or the photos were (the app rounds to 4 decimals)
--              minutes      when, minutes since local midnight
--              choice       confirmed: kept Lore's guess; option2, option3: tapped that option;
--                           changed: picked another place from the list; searched: typed one in
--              rank         where the chosen place was in Lore's top 3, when it was there
--              guess        the place Lore guessed first, when the person picked another
--              Only the first 12 are read. A night has a handful.
--     returns  how many entries were stored (new or replaced). 0 is a normal answer.
--     It never raises for odd input. Not signed in, p_stops not an array, or a date that isn't
--     one: 0. An entry with no venue, a spot off the map or at 0,0, a time that isn't a whole
--     minute of the day, or an unknown choice is skipped. An optional field that makes no sense
--     is stored as null and the entry is kept.
--
-- Privacy. New data type: this is the first place Lore's server keeps where a phone was for a
-- stop, apart from the stop itself. It is kept to what the person already posted.
--   * Signed-in callers only. EXECUTE is revoked from PUBLIC and anon. The helpers in
--     lore_private can't be called by anyone.
--   * Write-only. The function answers with a count and nothing else. The table is in
--     lore_private (not in the API), has row level security on with no policies, and no grants
--     to anon, authenticated or service_role: the app can't read it, not even the caller's own
--     rows.
--   * Only nights the person kept. An entry is stored only when the caller already has a night
--     of their own on that date with a stop of that name (case and spacing aside). The schema
--     has no drafts: a night in public.nights is a posted night. So the server learns nothing
--     about a night that was never saved, and nothing it couldn't already see in the stop.
--   * Never an "Only me" night (nights.visibility 'private').
--   * Never someone's place (stops.place_kind 'private'). Those have no coordinates either.
--   * The spot is rounded here again to 4 decimals (about 11 m), whatever the app sent, and a
--     check on the table refuses more. The time is floored to the quarter hour. Altitude and
--     accuracy are whole meters.
--   * No night id, stop id or photo is stored. The row is tied to the person and the date.
--   * Deleting the account deletes the rows (foreign key to public.users, on delete cascade).
--     Deleting or hiding the night later does not: a row can outlive its night. Anything that
--     reads this table must start from a stop it may already use and look the row up from
--     there, as deepvision_hand_picked is meant to be used, never the other way round.
--   * At most 500 rows a person. After that new entries are skipped; a re-send of one already
--     stored still replaces it.
--
-- A re-send replaces. The key is the person, the date, the quarter hour and the rounded spot, so
-- sending a night again (an edit, a retry) updates the rows instead of adding more. The newer
-- choice wins and created_at is refreshed.
--
-- These are one person's say-so. The name is checked against their own night; the spot and the
-- time are not checked against anything. Whatever reads this later should want several people,
-- as Explore does, before it believes a place is somewhere.
--
-- Cost: one indexed read of the caller's nights on that date and their stops, one count of the
-- caller's rows (500 at most), then one primary-key upsert per entry, 12 at most. One round
-- trip a night.
--
-- Tests: supabase/tests/deepvision_feedback.sql (pgTAP). CI: db-tests.yml. Never live.

begin;

set local lock_timeout = '5s';

-- 0. Guard ------------------------------------------------------------------------------------
do $$
declare
  f text;
  c text[];
begin
  if to_regnamespace('lore_private') is null then
    raise exception 'The lore_private schema is missing; this file expects every earlier file in supabase/migrations applied. Nothing was changed.';
  end if;
  foreach f in array array[
    'auth.uid()', 'public.deepvision_signals(jsonb)'
  ] loop
    if to_regprocedure(f) is null then
      raise exception '% is missing; this file expects every earlier file in supabase/migrations applied. Nothing was changed.', f;
    end if;
  end loop;
  foreach c slice 1 in array array[
    ['users', 'id'], ['nights', 'id'], ['nights', 'user_id'], ['nights', 'date'], ['nights', 'visibility'],
    ['stops', 'night_id'], ['stops', 'name'], ['stops', 'place_kind']
  ] loop
    if not exists (select 1 from pg_attribute a
                   where a.attrelid = to_regclass('public.' || c[1])
                     and a.attname = c[2] and a.attnum > 0 and not a.attisdropped) then
      raise exception 'public.%.% is missing. Nothing was changed.', c[1], c[2];
    end if;
  end loop;
  -- nights.date is text ("yyyy-MM-dd"), and the function compares it with the text it was given.
  if not exists (select 1 from pg_attribute a
                 where a.attrelid = to_regclass('public.nights') and a.attname = 'date'
                   and a.atttypid = 'text'::regtype) then
    raise exception 'public.nights.date is not text; deepvision_feedback compares it as text. Nothing was changed.';
  end if;
end $$;


-- 1. The table --------------------------------------------------------------------------------
-- One row per stop a person confirmed or corrected, on a night they kept. No client access: the
-- function in section 3 is the only way in, and nothing in the app can read it back.
-- The foreign key takes a short lock on public.users; lock_timeout above gives up after 5 s
-- rather than queue behind a long write. Just run the file again.
create table if not exists lore_private.deepvision_feedback (
  user_id         uuid not null references public.users (id) on delete cascade,
  night_date      date not null,
  venue           text not null check (char_length(venue) between 1 and 120),
  category        text check (char_length(category) between 1 and 40),
  venue_latitude  double precision,          -- the venue's own pin
  venue_longitude double precision,
  latitude        double precision not null, -- where the phone or the photos were, 4 decimals
  longitude       double precision not null,
  altitude_m      integer,                   -- whole meters
  accuracy_m      integer,
  minutes         integer not null,          -- since local midnight, floored to the quarter hour
  choice          text not null,
  option_rank     smallint check (option_rank between 1 and 3),
  guess           text check (char_length(guess) between 1 and 120),
  created_at      timestamptz not null default now(),
  -- A re-send replaces. Also serves reads by (user_id, night_date).
  primary key (user_id, night_date, minutes, latitude, longitude),
  constraint deepvision_feedback_choice_check
    check (choice in ('confirmed', 'option2', 'option3', 'changed', 'searched')),
  constraint deepvision_feedback_minutes_check
    check (minutes between 0 and 1439 and minutes % 15 = 0),
  -- Never more than 4 decimals (about 11 m), whoever writes the row.
  constraint deepvision_feedback_spot_check
    check (latitude between -90 and 90 and longitude between -180 and 180
           and latitude = round(latitude::numeric, 4)::double precision
           and longitude = round(longitude::numeric, 4)::double precision),
  constraint deepvision_feedback_venue_pin_check
    check ((venue_latitude is null) = (venue_longitude is null)
           and (venue_latitude is null
                or (venue_latitude between -90 and 90 and venue_longitude between -180 and 180)))
);
-- For a later read of what people said about a spot.
create index if not exists deepvision_feedback_lat_lng_idx
  on lore_private.deepvision_feedback (latitude, longitude);
comment on table lore_private.deepvision_feedback is
  'Deepvision: the place a person confirmed or picked for a stop on a night they kept (spot to 4 decimals, time to the quarter hour). Written only by public.deepvision_feedback; no client access. A row can outlive its night: read it only starting from a stop you may already use. See supabase/migrations/20261220120000_deepvision_feedback.sql.';

alter table lore_private.deepvision_feedback enable row level security;
revoke all on table lore_private.deepvision_feedback from public, anon, authenticated, service_role;


-- 2. Names ------------------------------------------------------------------------------------
-- A name as it is stored and compared: runs of whitespace become one space, the ends are
-- trimmed, and it is cut to p_max characters. Nothing left: null.
create or replace function lore_private.deepvision_clean(p_text text, p_max integer)
returns text
language sql
immutable
set search_path = ''
as $$
  select nullif(btrim(left(btrim(regexp_replace(p_text, '\s+', ' ', 'g')), p_max)), '');
$$;


-- 3. deepvision_feedback ------------------------------------------------------------------------
create or replace function public.deepvision_feedback(p_night_date text, p_stops jsonb)
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_max      constant integer := 12;
  c_cap      constant integer := 500;
  v_uid      uuid := auth.uid();
  v_day      date;
  v_kept     text[];
  v_rows     integer;
  v_known    boolean;
  v_stored   integer := 0;
  v_stop     jsonb;
  v_venue    text;
  v_category text;
  v_guess    text;
  v_choice   text;
  v_lat      numeric;
  v_lng      numeric;
  v_vlat     numeric;
  v_vlng     numeric;
  v_alt      numeric;
  v_acc      numeric;
  v_min      numeric;
  v_rank     numeric;
  v_dlat     double precision;
  v_dlng     double precision;
  v_minutes  integer;
begin
  -- Fire and forget: anything that isn't a night's feedback from someone signed in stores
  -- nothing and says 0.
  if v_uid is null
     or p_stops is null or jsonb_typeof(p_stops) <> 'array'
     or p_night_date is null or p_night_date !~ '^\d{4}-\d{2}-\d{2}$' then
    return 0;
  end if;
  begin
    v_day := p_night_date::date;
  exception when others then
    return 0;   -- the right shape, but no such day (2026-02-30)
  end;

  -- The places on nights the caller kept on that date: posted (not "Only me"), and not
  -- someone's place. An entry for anything else is not stored. nights.date is text, and
  -- p_night_date is known to be yyyy-MM-dd by now.
  select coalesce(array_agg(distinct k.venue_key), '{}'::text[]) into v_kept
  from (select lower(lore_private.deepvision_clean(s.name, 120)) as venue_key
        from public.nights n
        join public.stops s on s.night_id = n.id
        where n.user_id = v_uid
          and n.date = p_night_date
          and n.visibility = 'public'
          and s.place_kind = 'venue') k
  where k.venue_key is not null;
  if cardinality(v_kept) = 0 then
    return 0;
  end if;

  -- One call at a time per person, so two can't both pass the count.
  perform pg_advisory_xact_lock(hashtext('lore_private.deepvision_feedback'), hashtext(v_uid::text));
  select count(*) into v_rows
  from lore_private.deepvision_feedback f
  where f.user_id = v_uid;

  for v_stop in
    select x.e from jsonb_array_elements(p_stops) with ordinality x(e, i) order by x.i limit c_max
  loop
    -- "is distinct from": a missing key has no type at all, and null <> 'string' is not true.
    if jsonb_typeof(v_stop) is distinct from 'object' then
      continue;
    end if;

    v_venue  := case when jsonb_typeof(v_stop -> 'venue') = 'string'
                     then lore_private.deepvision_clean(v_stop ->> 'venue', 120) end;
    v_choice := case when jsonb_typeof(v_stop -> 'choice') = 'string' then v_stop ->> 'choice' end;
    -- Numbers are read as numeric first: a JSON number can be too big for the column types.
    v_lat := case when jsonb_typeof(v_stop -> 'lat') = 'number' then (v_stop ->> 'lat')::numeric end;
    v_lng := case when jsonb_typeof(v_stop -> 'lng') = 'number' then (v_stop ->> 'lng')::numeric end;
    v_min := case when jsonb_typeof(v_stop -> 'minutes') = 'number' then (v_stop ->> 'minutes')::numeric end;

    -- Every value is tested for null by name, so a null can't make the whole test "unknown".
    if v_venue is null
       or v_choice is null
       or v_choice not in ('confirmed', 'option2', 'option3', 'changed', 'searched')
       or v_lat is null or v_lng is null
       or v_lat not between -90 and 90 or v_lng not between -180 and 180
       or v_min is null or v_min not between 0 and 1439 or v_min <> trunc(v_min) then
      continue;
    end if;

    -- Rounded here whatever the app sent: 4 decimals, about 11 m. Then 0,0 is no place.
    v_lat := round(v_lat, 4);
    v_lng := round(v_lng, 4);
    if v_lat = 0 and v_lng = 0 then
      continue;
    end if;

    -- The privacy gate: only a place on a night the caller kept.
    if not (lower(v_venue) = any (v_kept)) then
      continue;
    end if;

    -- The optional parts. One that makes no sense is left out; the entry is still kept.
    v_vlat := case when jsonb_typeof(v_stop -> 'venue_lat') = 'number' then (v_stop ->> 'venue_lat')::numeric end;
    v_vlng := case when jsonb_typeof(v_stop -> 'venue_lng') = 'number' then (v_stop ->> 'venue_lng')::numeric end;
    if v_vlat is null or v_vlng is null
       or v_vlat not between -90 and 90 or v_vlng not between -180 and 180
       or (v_vlat = 0 and v_vlng = 0) then
      v_vlat := null;
      v_vlng := null;
    end if;
    v_alt := case when jsonb_typeof(v_stop -> 'altitude_m') = 'number' then (v_stop ->> 'altitude_m')::numeric end;
    if v_alt is not null and v_alt not between -10000 and 10000 then   -- the app's own limits
      v_alt := null;
    end if;
    v_acc := case when jsonb_typeof(v_stop -> 'accuracy_m') = 'number' then (v_stop ->> 'accuracy_m')::numeric end;
    if v_acc is not null and v_acc not between 0 and 10000 then
      v_acc := null;
    end if;
    v_rank := case when jsonb_typeof(v_stop -> 'rank') = 'number' then (v_stop ->> 'rank')::numeric end;
    if v_rank is not null and v_rank not in (1, 2, 3) then
      v_rank := null;
    end if;
    v_guess := case when jsonb_typeof(v_stop -> 'guess') = 'string'
                    then lore_private.deepvision_clean(v_stop ->> 'guess', 120) end;
    v_category := case when jsonb_typeof(v_stop -> 'category') = 'string'
                       then lore_private.deepvision_clean(v_stop ->> 'category', 40) end;

    v_dlat := v_lat::double precision;
    v_dlng := v_lng::double precision;
    v_minutes := (v_min::integer / 15) * 15;   -- floored to the quarter hour

    -- The cap: past it, only an entry already stored may be replaced.
    v_known := exists (select 1 from lore_private.deepvision_feedback f
                       where f.user_id = v_uid and f.night_date = v_day and f.minutes = v_minutes
                         and f.latitude = v_dlat and f.longitude = v_dlng);
    if not v_known and v_rows >= c_cap then
      continue;
    end if;

    insert into lore_private.deepvision_feedback as f
      (user_id, night_date, venue, category, venue_latitude, venue_longitude, latitude, longitude,
       altitude_m, accuracy_m, minutes, choice, option_rank, guess)
    values
      (v_uid, v_day, v_venue, v_category, v_vlat::double precision, v_vlng::double precision, v_dlat, v_dlng,
       round(v_alt)::integer, round(v_acc)::integer, v_minutes, v_choice, v_rank::smallint, v_guess)
    on conflict (user_id, night_date, minutes, latitude, longitude) do update
    set venue = excluded.venue,
        category = excluded.category,
        venue_latitude = excluded.venue_latitude,
        venue_longitude = excluded.venue_longitude,
        altitude_m = excluded.altitude_m,
        accuracy_m = excluded.accuracy_m,
        choice = excluded.choice,
        option_rank = excluded.option_rank,
        guess = excluded.guess,
        created_at = now();

    if not v_known then
      v_rows := v_rows + 1;
    end if;
    v_stored := v_stored + 1;
  end loop;

  return v_stored;
end $$;

comment on function public.deepvision_feedback(text, jsonb) is
  'Deepvision: stores which place the caller confirmed or picked for up to 12 stops of a night they kept (not "Only me", not someone''s place), with the spot rounded to 4 decimals and the time to the quarter hour. Write-only: returns how many were stored and never raises for odd input. See supabase/migrations/20261220120000_deepvision_feedback.sql.';


-- 4. Did they pick it by hand? ------------------------------------------------------------------
-- True when that person has feedback for that date and place where they chose the place
-- themselves (option 2 or 3, another from the list, or a search) rather than keeping Lore's
-- guess. For a later file: deepvision_signals can weigh a friend's vote more when it is true.
-- Call it for a stop the reader may already use (a friend's posted stop), with that stop's name
-- and its night's date (nights.date::date); the row alone proves nothing about a night today.
-- Only SECURITY DEFINER functions can call it, so it reads as their owner.
create or replace function lore_private.deepvision_hand_picked(p_user uuid, p_night_date date, p_venue text)
returns boolean
language sql
stable
set search_path = ''
as $$
  select exists (
    select 1
    from lore_private.deepvision_feedback f
    where f.user_id = p_user
      and f.night_date = p_night_date
      and f.choice in ('option2', 'option3', 'changed', 'searched')
      and lower(f.venue) = lower(lore_private.deepvision_clean(p_venue, 120)));
$$;

revoke all on function lore_private.deepvision_clean(text, integer) from public, anon, authenticated;
revoke all on function lore_private.deepvision_hand_picked(uuid, date, text) from public, anon, authenticated;
revoke all on function public.deepvision_feedback(text, jsonb) from public, anon;
grant execute on function public.deepvision_feedback(text, jsonb) to authenticated;


-- 5. Self-test (writes nothing; a failure undoes the whole file) -------------------------------
do $$
declare
  v_fn oid := to_regprocedure('public.deepvision_feedback(text, jsonb)')::oid;
  v_helpers oid[] := array[
    to_regprocedure('lore_private.deepvision_clean(text, integer)')::oid,
    to_regprocedure('lore_private.deepvision_hand_picked(uuid, date, text)')::oid];
  v_table oid := to_regclass('lore_private.deepvision_feedback')::oid;
begin
  if v_fn is null or v_table is null or exists (select 1 from unnest(v_helpers) h where h is null) then
    raise exception 'Self-test: deepvision_feedback, its table or one of its helpers is missing';
  end if;
  if not (select p.prosecdef and p.provolatile = 'v' from pg_proc p where p.oid = v_fn) then
    raise exception 'Self-test: deepvision_feedback should be SECURITY DEFINER and VOLATILE';
  end if;
  if exists (select 1 from pg_proc p
             where p.oid = any (v_helpers || v_fn)
               and not exists (select 1 from unnest(coalesce(p.proconfig, '{}'::text[])) c(setting)
                               where c.setting like 'search_path=%')) then
    raise exception 'Self-test: a function has no pinned search_path';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE')
     or not has_function_privilege('authenticated', v_fn, 'EXECUTE')
     or exists (select 1 from unnest(v_helpers) h
                where has_function_privilege('anon', h, 'EXECUTE')
                   or has_function_privilege('authenticated', h, 'EXECUTE'))
     or exists (select 1 from pg_proc p, aclexplode(p.proacl) a
                where p.oid = any (v_helpers || v_fn) and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
    raise exception 'Self-test: the grants are wrong (deepvision_feedback: authenticated only; the helpers: nobody)';
  end if;
  if not (select c.relrowsecurity from pg_class c where c.oid = v_table)
     or exists (select 1 from pg_policy p where p.polrelid = v_table) then
    raise exception 'Self-test: the table should have row level security on and no policies';
  end if;
  if exists (select 1 from unnest(array['anon', 'authenticated']::name[]) r(role_name)
             where has_table_privilege(r.role_name, v_table, 'SELECT')
                or has_table_privilege(r.role_name, v_table, 'INSERT')
                or has_table_privilege(r.role_name, v_table, 'UPDATE')
                or has_table_privilege(r.role_name, v_table, 'DELETE')) then
    raise exception 'Self-test: the app roles should have no access to lore_private.deepvision_feedback';
  end if;
  if lore_private.deepvision_clean(E'  Osteria \t  Luna \n', 120) is distinct from 'Osteria Luna'
     or lore_private.deepvision_clean('   ', 120) is not null
     or char_length(lore_private.deepvision_clean(repeat('a', 130), 120)) <> 120 then
    raise exception 'Self-test: deepvision_clean is off';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
