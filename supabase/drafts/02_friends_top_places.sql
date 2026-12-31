-- DRAFT, not applied. "Where to tonight?": places the caller's friends rank highest.
-- SECURITY INVOKER on purpose: every existing rule (blocks, private accounts, and
-- private nights from 01) applies, because the caller can only aggregate stops they
-- could already read.
-- Mockup: Noah's canvas, "Where should we go tonight?".

create or replace function public.friends_top_places(
  p_category text default null,   -- 'Dinner', 'Drinks', 'Club', 'Activity', 'Coffee', 'Other'
  p_limit integer default 10
)
returns table (
  name text,
  area text,
  category text,
  friends integer,   -- distinct friends who logged a night there
  loved integer,     -- stops there ranked 'loved'
  latitude double precision,
  longitude double precision
)
language sql
stable
security invoker
set search_path = public, pg_temp
as $$
  with f as (
    select following_id from public.follows where follower_id = (select auth.uid())
  ),
  s as (
    select s.name, s.area, s.category, s.bucket, s.latitude, s.longitude, n.user_id
    from public.stops s
    join public.nights n on n.id = s.night_id
    where n.user_id in (select following_id from f)
      and (p_category is null or s.category = p_category)
  )
  select min(s.name), min(s.area), min(s.category),
         count(distinct s.user_id)::int,
         count(*) filter (where s.bucket = 'loved')::int,
         avg(s.latitude), avg(s.longitude)
  from s
  group by lower(s.name), coalesce(lower(s.area), '')
  order by 5 desc, 4 desc, 1
  limit greatest(1, least(coalesce(p_limit, 10), 50))
$$;
revoke all on function public.friends_top_places(text, integer) from public, anon;
grant execute on function public.friends_top_places(text, integer) to authenticated;
