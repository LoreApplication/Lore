-- DRAFT, not applied. Needs 01 first. Shared night web page for people not on Lore.
-- The owner turns sharing on per night (the app sets a random token when they share a
-- card or send a tag invite); the page loads the night by that token. No token, no
-- read. Private nights never load. Shown: title, date, owner's name, stop names, areas
-- and times, rank position. NOT shown: who they were with (nights.person), photos,
-- comments, likes, tags.
-- Mockup: Noah's canvas, "Shared night web page (non-users)".

alter table public.nights
  add column if not exists share_token text unique
  check (share_token is null or char_length(share_token) between 22 and 64);

create or replace function public.shared_night(p_token text)
returns table (
  title text,
  date text,
  owner_name text,
  rank_position integer,
  ranked_total integer,
  stops jsonb
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select n.title,
         n.date,
         coalesce(nullif(u.display_name, ''), u.username),
         case when n.rank_index is null then null else n.rank_index + 1 end,
         (select count(*)::int from public.nights o
           where o.user_id = n.user_id and o.rank_index is not null and o.visibility <> 'private'),
         coalesce((
           select jsonb_agg(jsonb_build_object(
                    'name', s.name, 'area', s.area, 'time_minutes', s.time_minutes)
                  order by s.sort_order)
           from public.stops s where s.night_id = n.id
         ), '[]'::jsonb)
  from public.nights n
  join public.users u on u.id = n.user_id
  where p_token is not null
    and char_length(p_token) between 22 and 64
    and n.share_token = p_token
    and n.visibility <> 'private'
$$;
revoke all on function public.shared_night(text) from public;
grant execute on function public.shared_night(text) to anon, authenticated;

-- FOR BEN: rank_index is assumed to be 0-based best-first; adjust the +1 if not.
