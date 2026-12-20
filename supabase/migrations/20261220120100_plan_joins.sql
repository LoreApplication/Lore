-- night_plans and plan_joins: "Send the plan" from the week's rhythm (Dec 19 mockup, "week = yes";
-- behind LaunchFlags.weekRhythm, off in Release).
--
-- DRAFT FOR BEN'S REVIEW. NOT APPLIED. Nothing in the app or CI runs this against a live database.
-- Ben applies migrations by hand; supabase/tests/plan_joins.sql tests this file.
--
-- NEW DATA TYPE: plan joins. A plan join records that a signed-in person tapped "join" on a plan
-- someone sent them. docs/privacy-policy.md and docs/app-store.md say so in the same PR.
--
-- What it stores:
--   night_plans  a plan you made from a saved place: its title, when it starts, its stops (place
--                names, as the app shows them) and a share token the server makes. Owner-only.
--   plan_joins   one row per person who joined a plan. Seen by the person who joined and by the
--                plan's owner, nobody else.
--
-- The rules (LoreCore PlanJoinRules mirrors them):
--   - Only friends the plan was sent to can join: the joiner holds the token AND the owner follows
--     them. Someone who only found the link can't join.
--   - Never the owner, never across a block (either way), never after the plan expires (3 days).
--   - A join is never a tag. It only pre-picks the person on "Who was there?" when the owner logs
--     the night, and the owner confirms who came. Nobody can add themselves to a night.
--   - There is no INSERT or UPDATE privilege on plan_joins for the client: joining goes through
--     public.join_plan(token), which checks the rules. The joiner can leave (delete their row) and
--     the owner can remove anyone (delete rows on their plan).
--   - plan_by_token(token) shows a plan only to its owner or to someone who could join it, and
--     the same "nothing" answer covers a wrong token, an expired plan, a block and a stranger, so
--     it can't be used to probe who follows whom.
--
-- Limits: 30 open plans per person, 1-12 stops, a title of 1-80 characters.
--
-- This file only creates its own objects. The only drops are its own triggers, policies and
-- functions, dropped just before they are created again, so a re-run ends in the same place.

create schema if not exists lore_private;

create table if not exists public.night_plans (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.users (id) on delete cascade,
  title text not null,
  starts_at timestamptz null,
  -- [{"name": "Bar Pisellino"}, ...]: place names only, as the app shows them.
  stops jsonb not null,
  -- 32 hex characters, made here. The client can't choose one (see the column grants below).
  share_token text not null unique default replace(gen_random_uuid()::text, '-', ''),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '3 days',
  constraint night_plans_title_length check (char_length(btrim(title)) between 1 and 80),
  -- CASE, so jsonb_array_length never sees a non-array (AND doesn't promise an order).
  constraint night_plans_stops_shape check (case when jsonb_typeof(stops) = 'array'
                                                 then jsonb_array_length(stops) between 1 and 12
                                                 else false end),
  constraint night_plans_token_shape check (share_token ~ '^[0-9a-f]{32}$'),
  constraint night_plans_expiry check (expires_at > created_at)
);

create index if not exists night_plans_user_id_idx on public.night_plans (user_id);

create table if not exists public.plan_joins (
  plan_id uuid not null references public.night_plans (id) on delete cascade,
  user_id uuid not null references public.users (id) on delete cascade,
  joined_at timestamptz not null default now(),
  constraint plan_joins_pkey primary key (plan_id, user_id)
);

create index if not exists plan_joins_user_id_idx on public.plan_joins (user_id);


-- Table privileges --------------------------------------------------------------------------
-- Supabase's default privileges hand every new table to anon and authenticated with ALL (including
-- TRUNCATE, which ignores RLS). Start from nothing, then grant back only what the policies govern.
-- Never anon.
revoke all on table public.night_plans, public.plan_joins from public, anon, authenticated;
-- night_plans: the owner reads and deletes their plans, makes them without choosing the token or
-- the expiry, and can edit the title, the time and the stops.
grant select, delete on table public.night_plans to authenticated;
grant insert (user_id, title, starts_at, stops) on table public.night_plans to authenticated;
grant update (title, starts_at, stops) on table public.night_plans to authenticated;
-- plan_joins: read and leave only. Joining is join_plan().
grant select, delete on table public.plan_joins to authenticated;

grant all on table public.night_plans, public.plan_joins to service_role;


-- The open-plan limit ---------------------------------------------------------------------
-- SECURITY INVOKER: it counts only the caller's own rows, which RLS lets them see.
create or replace function lore_private.night_plans_enforce_limit()
returns trigger
language plpgsql
security invoker
set search_path = pg_catalog, public
as $$
begin
  perform pg_advisory_xact_lock(hashtext('lore_private.night_plans_enforce_limit'), hashtext(new.user_id::text));
  if (select count(*) from public.night_plans p where p.user_id = new.user_id and p.expires_at > now()) >= 30 then
    raise exception 'You can keep up to 30 plans at once.' using errcode = '23514';
  end if;
  return new;
end $$;

revoke all on function lore_private.night_plans_enforce_limit() from public, anon, authenticated;

drop trigger if exists night_plans_limit on public.night_plans;
create trigger night_plans_limit
  before insert on public.night_plans
  for each row execute function lore_private.night_plans_enforce_limit();


-- Row level security ------------------------------------------------------------------------
alter table public.night_plans enable row level security;
alter table public.plan_joins enable row level security;

drop policy if exists night_plans_select_own on public.night_plans;
create policy night_plans_select_own on public.night_plans
  for select to authenticated using (user_id = (select auth.uid()));

drop policy if exists night_plans_insert_own on public.night_plans;
create policy night_plans_insert_own on public.night_plans
  for insert to authenticated with check (user_id = (select auth.uid()));

drop policy if exists night_plans_update_own on public.night_plans;
create policy night_plans_update_own on public.night_plans
  for update to authenticated using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

drop policy if exists night_plans_delete_own on public.night_plans;
create policy night_plans_delete_own on public.night_plans
  for delete to authenticated using (user_id = (select auth.uid()));

-- The person who joined sees their join; the plan's owner sees every join on their plan.
drop policy if exists plan_joins_select_mine_or_my_plan on public.plan_joins;
create policy plan_joins_select_mine_or_my_plan on public.plan_joins
  for select to authenticated using (
    user_id = (select auth.uid())
    or exists (select 1 from public.night_plans p where p.id = plan_id and p.user_id = (select auth.uid()))
  );

-- Leave a plan, or (as its owner) take someone off it. Nobody is told.
drop policy if exists plan_joins_delete_mine_or_my_plan on public.plan_joins;
create policy plan_joins_delete_mine_or_my_plan on public.plan_joins
  for delete to authenticated using (
    user_id = (select auth.uid())
    or exists (select 1 from public.night_plans p where p.id = plan_id and p.user_id = (select auth.uid()))
  );


-- Who may join ------------------------------------------------------------------------------
-- True when p_joiner may join p_plan: not its owner, the owner follows them, no block either way,
-- and the plan hasn't expired.
create or replace function lore_private.can_join_plan(p_plan public.night_plans, p_joiner uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_joiner is not null
     and p_plan.user_id <> p_joiner
     and p_plan.expires_at > now()
     and exists (select 1 from public.follows f
                 where f.follower_id = p_plan.user_id and f.following_id = p_joiner)
     and not exists (select 1 from public.blocks b
                     where (b.blocker_id = p_plan.user_id and b.blocked_id = p_joiner)
                        or (b.blocker_id = p_joiner and b.blocked_id = p_plan.user_id));
$$;

revoke all on function lore_private.can_join_plan(public.night_plans, uuid) from public, anon, authenticated;


-- public.join_plan(token) -------------------------------------------------------------------
-- Joins the plan behind the token. Returns 'joined', 'already' or 'unavailable' (a wrong token,
-- an expired plan, a block, the owner, or someone the owner doesn't follow: all the same answer).
drop function if exists public.join_plan(text);
create function public.join_plan(p_token text)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_plan public.night_plans;
  v_rows integer;
begin
  if v_uid is null or p_token is null or p_token !~ '^[0-9a-f]{32}$' then
    return 'unavailable';
  end if;
  select * into v_plan from public.night_plans p where p.share_token = p_token;
  if not found or not lore_private.can_join_plan(v_plan, v_uid) then
    return 'unavailable';
  end if;
  insert into public.plan_joins (plan_id, user_id) values (v_plan.id, v_uid)
    on conflict (plan_id, user_id) do nothing;
  get diagnostics v_rows = row_count;
  return case when v_rows = 0 then 'already' else 'joined' end;
end $$;

revoke all on function public.join_plan(text) from public, anon;
grant execute on function public.join_plan(text) to authenticated;


-- public.plan_by_token(token) ---------------------------------------------------------------
-- The plan behind a token (its id, title, start time, stops and owner's display name), for its
-- owner or for someone who could join it. No rows otherwise.
drop function if exists public.plan_by_token(text);
create function public.plan_by_token(p_token text)
returns table (plan_id uuid, title text, starts_at timestamptz, stops jsonb, owner_name text, joined boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select p.id, p.title, p.starts_at, p.stops, u.display_name,
         exists (select 1 from public.plan_joins j where j.plan_id = p.id and j.user_id = auth.uid())
  from public.night_plans p
  join public.users u on u.id = p.user_id
  where p_token ~ '^[0-9a-f]{32}$'
    and p.share_token = p_token
    and (p.user_id = auth.uid() or lore_private.can_join_plan(p, auth.uid()));
$$;

revoke all on function public.plan_by_token(text) from public, anon;
grant execute on function public.plan_by_token(text) to authenticated;
