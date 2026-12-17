-- 20261216165822_ranked_feed_own_nights.sql
--
-- Feed: your own nights are ranked in the relevance feed (PR #270, option B; Noah chose B,
-- Ben approved it for launch on Dec 16).
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as postgres, after
-- review. Nothing in the app or CI sends this file to live. Until it is applied, the app works
-- as before: ranked_feed returns followed people's nights only, and your own nights show once
-- the ranked pages run out and the newest-first pages (follows plus you, #270) take over.
--
-- Why. public.ranked_feed (20261213235415_engagement_core.sql) picks its candidates from the
-- people the caller follows only. Since #198 the feed asks ranked_feed first, so while it is
-- live your own nights only appear after the ranked feed runs out (up to 300 nights). #270 asks
-- for your own posts in the feed; option B puts them in the ranking itself, not after it.
--
-- What changes (public.ranked_feed only; same name, arguments, columns and grants):
--   * Candidates: nights by the people the caller follows AND the caller's own nights, in
--     the same window (feed_candidate_days, 30) and under the same cap (feed_candidate_cap,
--     300), newest first. This is the same set the app's newest-first feed asks for
--     (FeedView.feedAuthors: the follows plus you).
--   * Scoring: your own nights go through the same score as everyone else's (recency,
--     quality, social, novelty, the per-author diversity multipliers and the "never more than
--     2 in a row" spread), with two differences:
--       closeness  is feed_own_closeness (new algo_params row, 0.35: the same floor as a
--                  mutual follow), not the "out together" count, which for yourself would
--                  count every night you logged and push your own nights above everyone.
--       you were there  is never set by authorship (only by a tag row, as before), so your
--                  own night is not pinned to the top for 48 hours.
--     So a night you just logged ranks like a close friend's night from the same hour, and
--     sinks with age like everyone else's.
--   * Unchanged: SECURITY INVOKER, so every live RLS policy still applies as the caller
--     (private nights, private accounts, blocks, night_tags rules). Your own "Only me" nights
--     come back to you only (the owner can read them; nobody else's ranked_feed picks them,
--     because RLS hides them and they are not anyone else's own nights). Nobody gets a night
--     from someone they don't follow: the only new candidates are the caller's own nights.
--     A blocked person's tag on your night is still left out of the night_tags embed (RLS).
--
-- Re-runnable: create or replace, insert ... on conflict do nothing (a tuned value is kept).
-- One transaction; the guard and the self-test undo everything on failure.
--
-- Tests: supabase/tests/ranked_feed_own_nights.sql (pgTAP), plus the reference set in
-- supabase/tests/engagement_core.sql (now the follows plus the viewer, as the app's feed asks).
begin;

-- 0. Guard ------------------------------------------------------------------------
do $$
begin
  if to_regprocedure('public.ranked_feed(integer, integer)') is null
     or to_regclass('public.algo_params') is null
     or to_regprocedure('lore_private.param(text, numeric)') is null
     or to_regprocedure('lore_private.feed_author_spread(uuid[], integer)') is null
     or to_regprocedure('lore_private.core_place_key(text, double precision, double precision)') is null
     or to_regprocedure('lore_private.caller_followers()') is null then
    raise exception 'ranked_feed or an engagement helper is missing; apply 20261213235415_engagement_core.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. Parameter --------------------------------------------------------------------
insert into public.algo_params (key, value, later_value, note) values
  ('feed_own_closeness', 0.35, 0.35, 'Feed closeness for the viewer''s own nights (0.35 = a mutual follow)')
on conflict (key) do nothing;


-- 2. ranked_feed ------------------------------------------------------------------
-- The body of 20261213235415_engagement_core.sql section 6, with the changes marked "own".
create or replace function public.ranked_feed(p_offset integer default 0, p_limit integer default 20)
returns table (
  id uuid,
  user_id uuid,
  title text,
  person text,
  date text,
  score double precision,
  bucket text,
  created_at timestamptz,
  card_url text,
  rank_index integer,
  tagged_from_night_id uuid,
  visibility text,
  stops jsonb,
  night_photos jsonb,
  night_tags jsonb,
  feed_score double precision
)
language sql
stable
security invoker
set search_path = ''
as $$
  with
  prm as (
    select lore_private.param('feed_w_recency', 0.30)::float8        as w_rec,
           lore_private.param('feed_w_closeness', 0.25)::float8      as w_clo,
           lore_private.param('feed_w_you_were_there', 0.15)::float8 as w_there,
           lore_private.param('feed_w_quality', 0.10)::float8        as w_q,
           lore_private.param('feed_w_social', 0.10)::float8         as w_soc,
           lore_private.param('feed_w_novelty', 0.10)::float8        as w_nov,
           greatest(lore_private.param('feed_half_life_hours', 36), 1)::float8 as half_life,
           lore_private.param('feed_full_score_days', 7)::float8     as full_days,
           lore_private.param('feed_candidate_days', 30)::int        as cand_days,
           lore_private.param('feed_candidate_cap', 300)::int        as cand_cap,
           lore_private.param('feed_diversity_2nd', 0.6)::float8     as div2,
           lore_private.param('feed_diversity_3rd', 0.35)::float8    as div3,
           lore_private.param('feed_max_run', 2)::int                as max_run,
           lore_private.param('feed_tagged_pin_hours', 48)::float8   as pin_hours,
           lore_private.param('feed_tagged_pin_boost', 1)::float8    as pin_boost,
           lore_private.param('feed_together_days', 90)::int         as together_days,
           lore_private.param('feed_interaction_days', 60)::int      as inter_days,
           -- own: closeness for the caller's own nights.
           lore_private.param('feed_own_closeness', 0.35)::float8    as own_closeness
  ),
  -- Filters on RLS tables are written as "column = any(array)" / "column =
  -- (select auth.uid())": leakproof conditions Postgres may apply through an index
  -- before the tables' RLS policies, so policies run only on the rows kept.
  followed as materialized (
    select coalesce(array_agg(f.following_id), '{}'::uuid[]) as a
    from public.follows f
    where f.follower_id = (select auth.uid())
  ),
  -- own: the feed's authors are the people the caller follows plus the caller (the app's
  -- FeedView.feedAuthors). Without a signed-in user this is the follows alone (none).
  feed_authors as materialized (
    select array_remove((select a from followed) || (select auth.uid()), null) as a
  ),
  -- Bounded candidate set: followed authors and the caller, recent, newest first, capped.
  cand as materialized (
    select n.*
    from public.nights n
    where n.user_id = any((select a from feed_authors)::uuid[])
      and n.created_at > now() - make_interval(days => (select cand_days from prm))
    order by n.created_at desc, n.id desc
    limit (select cand_cap from prm)
  ),
  -- Only nights young enough to get the full score need the per-night signals:
  -- older ones are scored on recency alone.
  cids as materialized (
    select coalesce(array_agg(c.id), '{}'::uuid[]) as a
    from cand c
    where c.created_at > now() - make_interval(days => (select full_days from prm)::int)
  ),
  authors as materialized (select distinct c.user_id from cand c),
  -- You were there: the caller's own tag rows on candidate nights.
  tagged_me as materialized (
    select distinct t.night_id
    from public.night_tags t
    where t.tagged_user_id = (select auth.uid())
      and t.night_id = any((select a from cids)::uuid[])
  ),
  -- Nights the caller was on in the closeness window: their own, and ones tagging them.
  my_recent as materialized (
    select n.id, coalesce(n.tagged_from_night_id, n.id) as k
    from public.nights n
    where n.user_id = (select auth.uid())
      and n.created_at > now() - make_interval(days => (select together_days from prm))
    union
    select n.id, coalesce(n.tagged_from_night_id, n.id)
    from public.nights n
    where n.id = any(array(select t.night_id from public.night_tags t
                           where t.tagged_user_id = (select auth.uid())))
      and n.created_at > now() - make_interval(days => (select together_days from prm))
  ),
  my_recent_ids as materialized (select coalesce(array_agg(m.id), '{}'::uuid[]) as a from my_recent m),
  together as materialized (
    select x.person, count(distinct x.k)::int as nights
    from (
      select n.user_id as person, m.k
      from my_recent m join public.nights n on n.id = m.id
      union all
      select t.tagged_user_id, m.k
      from public.night_tags t join my_recent m on m.id = t.night_id
      where t.night_id = any((select a from my_recent_ids)::uuid[])
    ) x
    where x.person in (select a.user_id from authors a)
    group by x.person
  ),
  interactions as materialized (
    select y.author, count(*)::int as n
    from (
      select n.user_id as author
      from public.nights n
      join (select l.night_id from public.night_likes l
            where l.user_id = (select auth.uid())
              and l.created_at > now() - make_interval(days => (select inter_days from prm))) l
        on l.night_id = n.id
      where n.user_id = any((select a from followed)::uuid[])
      union all
      select n.user_id
      from public.nights n
      join (select cm.night_id from public.night_comments cm
            where cm.user_id = (select auth.uid())
              and cm.created_at > now() - make_interval(days => (select inter_days from prm))) cm
        on cm.night_id = n.id
      where n.user_id = any((select a from followed)::uuid[])
    ) y
    where y.author in (select a.user_id from authors a)
    group by y.author
  ),
  followers as materialized (select cf.follower_id from lore_private.caller_followers() cf),
  stop_sig as materialized (
    select s.night_id,
           bool_or(coalesce(s.highlight, false)) as starred,
           array_agg(lore_private.core_place_key(s.name, s.latitude, s.longitude))
             filter (where s.latitude is not null) as keys,
           array_agg(lower(btrim(s.name))) as names
    from public.stops s
    where s.night_id = any((select a from cids)::uuid[])
    group by s.night_id
  ),
  photo_sig as materialized (
    select distinct p.night_id from public.night_photos p
    where p.night_id = any((select a from cids)::uuid[])
  ),
  social as materialized (
    select z.night_id, count(*)::int as n
    from (
      select l.night_id, l.user_id from public.night_likes l
      where l.night_id = any((select a from cids)::uuid[])
        and l.user_id = any((select a from followed)::uuid[])
      union all
      select cm.night_id, cm.user_id from public.night_comments cm
      where cm.night_id = any((select a from cids)::uuid[])
        and cm.user_id = any((select a from followed)::uuid[])
    ) z
    group by z.night_id
  ),
  my_keys as materialized (
    select distinct lore_private.core_place_key(s.name, s.latitude, s.longitude) as k
    from public.stops s
    where s.night_id = any(array(select n.id from public.nights n where n.user_id = (select auth.uid())))
      and s.latitude is not null
  ),
  want as materialized (
    select lore_private.core_place_key(w.place_name, w.lat, w.lng) as k,
           lower(btrim(w.place_name)) as name
    from public.want_to_do w
    where w.user_id = (select auth.uid()) and w.done_at is null
  ),
  novelty as materialized (
    select ss.night_id,
           case
             when exists (select 1 from want w
                          where w.k = any(ss.keys)
                             or (w.k is null and w.name = any(ss.names))) then 1.0
             when exists (select 1 from unnest(ss.keys) as u(k)
                          where u.k is not null and u.k not in (select mk.k from my_keys mk where mk.k is not null)) then 0.6
             else 0.3
           end::float8 as v
    from stop_sig ss
  ),
  -- One row of lookup maps (night or author id -> signal), so scoring is a single
  -- pass over the candidates with no join per signal.
  maps as materialized (
    select
      (select coalesce(jsonb_object_agg(t.night_id::text, true), '{}'::jsonb) from tagged_me t) as there,
      (select coalesce(jsonb_object_agg(t.person::text, t.nights), '{}'::jsonb) from together t) as together,
      (select coalesce(jsonb_object_agg(i.author::text, i.n), '{}'::jsonb) from interactions i) as inter,
      (select coalesce(jsonb_object_agg(f.follower_id::text, true), '{}'::jsonb) from followers f) as follows_me,
      (select coalesce(jsonb_object_agg(ss.night_id::text, ss.starred), '{}'::jsonb) from stop_sig ss) as starred,
      (select coalesce(jsonb_object_agg(ph.night_id::text, true), '{}'::jsonb) from photo_sig ph) as photos,
      (select coalesce(jsonb_object_agg(so.night_id::text, so.n), '{}'::jsonb) from social so) as social,
      (select coalesce(jsonb_object_agg(nv.night_id::text, nv.v), '{}'::jsonb) from novelty nv) as novelty
  ),
  scored as (
    select c.*,
           -- own: the caller's own night.
           (c.user_id = (select auth.uid())) as own,
           extract(epoch from (now() - c.created_at)) / 3600.0 as age_h,
           (mp.there ? c.id::text) as there,
           coalesce((mp.together ->> c.user_id::text)::int, 0) as together_n,
           coalesce((mp.inter ->> c.user_id::text)::int, 0) as inter_n,
           (mp.follows_me ? c.user_id::text) as mutual,
           (case when c.bucket = 'loved' then 0.4 else 0 end
            + case when coalesce((mp.starred ->> c.id::text)::boolean, false) then 0.3 else 0 end
            + case when mp.photos ? c.id::text then 0.3 else 0 end)::float8 as quality,
           least(1.0, ln(1 + coalesce((mp.social ->> c.id::text)::int, 0)) / ln(11))::float8 as social,
           coalesce((mp.novelty ->> c.id::text)::float8, 0.3) as novelty
    from cand c
    cross join maps mp
  ),
  raw as (
    select s.*,
           power(0.5, greatest(s.age_h, 0) / prm.half_life) as recency,
           case
             -- own: a fixed closeness, not the count of nights out "with yourself".
             when s.own then prm.own_closeness
             else greatest(
               case when s.together_n > 0 then 0.6 when s.mutual then 0.35 else 0.15 end,
               0.6 * least(s.together_n, 5) / 5.0 + 0.4 * least(s.inter_n, 10) / 10.0
             )
           end as closeness,
           prm.*
    from scored s cross join prm
  ),
  raw2 as (
    select r.*,
           case
             when r.age_h > r.full_days * 24 then r.w_rec * r.recency
             else r.w_rec * r.recency
                + r.w_clo * r.closeness
                + r.w_there * (case when r.there then 1 else 0 end)
                + r.w_q * r.quality
                + r.w_soc * r.social
                + r.w_nov * r.novelty
                + case when r.there and r.age_h < r.pin_hours then r.pin_boost else 0 end
           end as raw_score
    from raw r
  ),
  ranked as (
    select r.*,
           r.raw_score * case row_number() over (partition by r.user_id
                                                 order by r.raw_score desc, r.created_at desc, r.id desc)
                           when 1 then 1.0
                           when 2 then r.div2
                           else r.div3
                         end as fs
    from raw2 r
  ),
  -- Spread: never more than feed_max_run nights in a row by one person (you included),
  -- over the whole candidate list, so every page and every page seam keeps the rule.
  ordered as materialized (
    select array_agg(r.id order by r.fs desc, r.created_at desc, r.id desc) as ids,
           array_agg(r.user_id order by r.fs desc, r.created_at desc, r.id desc) as authors
    from ranked r
  ),
  spread as materialized (
    select o.ids[sp.src] as id, sp.pos
    from ordered o
    cross join lateral unnest(lore_private.feed_author_spread(o.authors, (select max_run from prm)))
      with ordinality as sp(src, pos)
  ),
  page as (
    select r.*, sp.pos
    from ranked r
    join spread sp on sp.id = r.id
    order by sp.pos
    offset greatest(coalesce(p_offset, 0), 0)
    limit least(greatest(coalesce(p_limit, 20), 1), 50)
  )
  select pg.id, pg.user_id, pg.title, pg.person, pg.date, pg.score, pg.bucket, pg.created_at,
         pg.card_url, pg.rank_index, pg.tagged_from_night_id, pg.visibility,
         coalesce((select jsonb_agg(to_jsonb(s) order by s.sort_order nulls last, s.id)
                   from public.stops s where s.night_id = pg.id), '[]'::jsonb),
         coalesce((select jsonb_agg(jsonb_build_object('url', p.url, 'stop_id', p.stop_id)
                                    order by p.created_at, p.id)
                   from public.night_photos p where p.night_id = pg.id), '[]'::jsonb),
         coalesce((select jsonb_agg(jsonb_build_object('tagged_user_id', t.tagged_user_id)
                                    order by t.created_at, t.id)
                   from public.night_tags t where t.night_id = pg.id), '[]'::jsonb),
         pg.fs::float8
  from page pg
  order by pg.pos;
$$;

comment on function public.ranked_feed(integer, integer) is
  'Relevance-ranked feed: nights by people the caller follows and the caller''s own nights, last feed_candidate_days, at most feed_candidate_cap, best first, never more than feed_max_run in a row by one person. SECURITY INVOKER: RLS applies as the caller. 20261216165822_ranked_feed_own_nights.sql.';

revoke all on function public.ranked_feed(integer, integer) from public, anon;
grant execute on function public.ranked_feed(integer, integer) to authenticated;


-- 3. Self-test (writes nothing; a failure undoes the whole file) ------------------
do $$
declare
  v_oid oid := to_regprocedure('public.ranked_feed(integer, integer)')::oid;
begin
  if (select p.prosecdef from pg_proc p where p.oid = v_oid) then
    raise exception 'Self-test: ranked_feed must be SECURITY INVOKER so RLS applies';
  end if;
  if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                 where p.oid = v_oid and c.setting in ('search_path=""', 'search_path=')) then
    raise exception 'Self-test: ranked_feed search_path should be empty';
  end if;
  if has_function_privilege('anon', v_oid, 'EXECUTE')
     or not has_function_privilege('authenticated', v_oid, 'EXECUTE') then
    raise exception 'Self-test: ranked_feed grants are wrong (authenticated, never anon)';
  end if;
  if exists (select 1 from public.ranked_feed(0, 20)) then
    raise exception 'Self-test: ranked_feed returned rows without a signed-in user';
  end if;
  if not exists (select 1 from public.algo_params where key = 'feed_own_closeness') then
    raise exception 'Self-test: algo_params feed_own_closeness is missing';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
