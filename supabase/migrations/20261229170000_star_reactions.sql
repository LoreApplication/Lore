-- 20261229170000_star_reactions.sql
--
-- The five star reactions (Noah and Ben, Dec 29 2026): night_likes.kind also takes shooting_star,
-- north_star, planet, eclipse and supernova.
--
-- NOT APPLIED. Ben applies by hand in the Supabase SQL editor, as postgres, after his OK, and after
-- 20261219200000_hall_of_fame_reactions.sql. Nothing in the app or CI runs this file against live.
-- Apply it before 1.1 goes live. The app works without it: a new star the server refuses (23514) is
-- saved as 'legendary', and the card then shows the supernova that everyone else sees.
--
-- What it changes: the check on night_likes.kind, and the column's comment. Nothing else.
--   * legendary, there and next stay valid, so Lore 1.0.1 keeps saving. No row is rewritten: 1.1 reads
--     legendary as a supernova, next as a shooting star and there as an eclipse.
--   * The default stays 'legendary', and "I was there" stays for people on the night
--     (lore_private.night_likes_kind_guard).
--   * 1.1 still saves a supernova as 'legendary', so friends on 1.0.1 see that one. 1.0.1 leaves the
--     other four out: no crash, but it doesn't show them.
--   * Policies, grants and set_reaction are unchanged. No new personal data.
--
-- One transaction, safe to re-run.
--
-- Undo (each new star becomes a plain like, so nobody's reaction is lost; which star it was is):
--     begin;
--     update public.night_likes set kind = 'legendary' where kind not in ('legendary', 'there', 'next');
--     alter table public.night_likes drop constraint if exists night_likes_kind_check;
--     alter table public.night_likes
--       add constraint night_likes_kind_check check (kind in ('legendary', 'there', 'next'));
--     commit;
--
-- Tests: supabase/tests/star_reactions.sql, pgTAP, on a local stack or a branch DB, never live.

begin;

set local lock_timeout = '5s';


-- 0. Guard ------------------------------------------------------------------------
do $$
begin
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'night_likes'
                   and column_name = 'kind' and data_type = 'text') then
    raise exception 'night_likes.kind is missing. Apply 20261219200000_hall_of_fame_reactions.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. The kinds ----------------------------------------------------------------------
alter table public.night_likes drop constraint if exists night_likes_kind_check;
alter table public.night_likes add constraint night_likes_kind_check
  check (kind in ('legendary', 'there', 'next', 'shooting_star', 'north_star', 'planet', 'eclipse', 'supernova'));

comment on column public.night_likes.kind is
  'Which star the reaction is: shooting_star, north_star, planet, eclipse or supernova. From Lore 1.0: '
  'legendary (a supernova, and every like from before), next (a shooting star) and there (an eclipse; '
  'people on the night only). One per person per night.';


-- 2. Self-test (writes nothing; a failure undoes the whole file) ---------------------------
do $$
begin
  if (select count(*) from pg_constraint c
      where c.conrelid = 'public.night_likes'::regclass and c.contype = 'c' and c.convalidated
        and pg_get_constraintdef(c.oid) like '%kind%') <> 1 then
    raise exception 'Self-test: night_likes.kind should have exactly one check. Nothing was changed.';
  end if;
end $$;

commit;
