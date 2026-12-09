-- Stop coordinates for the places map.
--
-- NOT APPLIED. Noah applies this by hand; nothing in the repo runs it.
--
-- Adds two nullable columns to public.stops and nothing else: no RLS, policy,
-- or grant changes. Stops saved before this have null coordinates and stay
-- off the map.

alter table public.stops add column if not exists latitude double precision;
alter table public.stops add column if not exists longitude double precision;
