-- 20261219120000_people_web_density.sql
--
-- The People web's density as algo_params rows, so it can be tuned without an app release
-- (Ben and Noah's People web picks, Dec 19; LoreCore PeopleWebDensity in PeopleWebPicks.swift):
--
--   people_web_max_faces          15   At most this many faces on a web: your closest. Everyone
--                                      else is behind "More", which opens the list. The app keeps
--                                      it between 5 and 40.
--   people_web_fade_start_nights  10   One-night people stay at full strength until the web's
--                                      owner has logged this many nights...
--   people_web_fade_end_nights    30   ...and are at people_web_faded_opacity from this many on.
--   people_web_faded_opacity      0.4  The faintest a one-night face gets (the app never goes
--                                      below 0.15). You are never faded on someone else's web.
--
-- Adds four rows to public.algo_params and nothing else: no table, column, function, policy or
-- grant changes. algo_params is already readable by authenticated (engagement_core). The app reads
-- these four keys with a plain select, and until they exist (or if the read fails) it uses the
-- same values built in (PeopleWebDensity.standard), so it ships before this is applied.
--
-- To tune later, as postgres in the SQL editor, e.g.:
--     update public.algo_params set value = 18 where key = 'people_web_max_faces';
--
-- NOT APPLIED. Needs Ben or Noah to apply it by hand in the Supabase SQL editor, as postgres,
-- after review. Nothing in the app or CI applies it to the live database. One transaction;
-- safe to re-run (insert ... on conflict do nothing keeps any value already tuned).
--
-- Tests: supabase/tests/people_web_density.sql, pgTAP. Run it on a local stack or a branch DB,
-- never live.

begin;

do $$
begin
  if to_regclass('public.algo_params') is null then
    raise exception 'public.algo_params is missing. Apply 20261213235415_engagement_core.sql first. Nothing was changed.';
  end if;
end $$;

insert into public.algo_params (key, value, later_value, note) values
  ('people_web_max_faces',         15,  15,  'People web: at most this many faces (your closest); the rest are behind More. App clamps to 5-40'),
  ('people_web_fade_start_nights', 10,  10,  'People web: one-night people start to fade once the owner has logged more than this many nights'),
  ('people_web_fade_end_nights',   30,  30,  'People web: one-night people are fully faded (people_web_faded_opacity) from this many nights'),
  ('people_web_faded_opacity',     0.4, 0.4, 'People web: the faintest a one-night face gets (app floor 0.15); never applied to the viewer themselves')
on conflict (key) do nothing;

commit;
