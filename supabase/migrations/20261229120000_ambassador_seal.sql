-- 20261229120000_ambassador_seal.sql
--
-- Lore's ambassadors: a gold seal on the profile of the people Noah and Ben pick. How to give it and
-- take it away: docs/ambassadors.md. Until this is applied the app shows no seal and no welcome.
--
-- NOT APPLIED. Apply it by hand. Test: supabase/tests/ambassador_seal.sql.
--
-- Additive: one new private table and four new functions. public.users, its grants and its policies
-- are not touched, so there is no column on your own row to change, and none of the functions that
-- write public.users can reach this. 1.0 and 1.0.1 never ask about it.
--
-- What it does
--   1. lore_private.ambassadors: who has the seal, when they got it, and when they saw the welcome.
--      Not in the API's schema, row level security on with no policy, no rights for anon or
--      authenticated. A row goes with its account (on delete cascade).
--   2. give_ambassador_seal(names) and take_ambassador_seal(names), for the SQL editor and the service
--      role only. One line back for each name. Taking it keeps the row, switched off, so the welcome
--      isn't shown a second time if it's given back.
--   3. ambassador_status(p_user): for the profile page. Everyone who can open the profile (any
--      signed-in person, with no block either way: friend_profile's rule) gets whether it carries the
--      seal. welcome_due is your own business: null for anyone else.
--   4. ambassador_welcomed(): you've seen the welcome. It can only do that, once, to your own row.
--
-- One transaction. Safe to run again.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing (20261208091000_report_block.sql). Nothing was changed.';
  end if;
end $$;


-- 1. Who has it ----------------------------------------------------------------------------------
create table if not exists lore_private.ambassadors (
  user_id     uuid primary key references public.users (id) on delete cascade,
  active      boolean not null default true,
  given_at    timestamptz not null default now(),
  welcomed_at timestamptz null
);
alter table lore_private.ambassadors enable row level security;
revoke all on table lore_private.ambassadors from public, anon, authenticated;

comment on table lore_private.ambassadors is
  'Lore ambassadors. Written only by give_ambassador_seal and take_ambassador_seal (docs/ambassadors.md).';


-- 2. Giving and taking ---------------------------------------------------------------------------
-- The shared part: each name once, without its @, in the order given.
create or replace function lore_private.set_ambassador_seal(p_names text[], p_on boolean)
returns table (username text, result text)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_name  text;
  v_id    uuid;
  v_shown text;
  v_had   boolean;
begin
  -- Never from inside the app, whatever its grants say.
  if auth.uid() is not null then
    raise exception 'Not allowed.' using errcode = '42501';
  end if;

  for v_name in
    select min(x.name)
    from (select ltrim(btrim(n.name), '@') as name, n.at
          from unnest(p_names) with ordinality as n(name, at)) x
    where x.name <> ''
    group by lower(x.name)
    order by min(x.at)
  loop
    select u.id, u.username::text into v_id, v_shown
    from public.users u
    where lower(btrim(u.username)) = lower(v_name);

    username := coalesce(v_shown, v_name);
    if v_id is null then
      result := 'No account with that username. Nothing changed.';
    else
      select a.active into v_had from lore_private.ambassadors a where a.user_id = v_id;
      v_had := coalesce(v_had, false);
      if p_on then
        insert into lore_private.ambassadors as a (user_id) values (v_id)
        on conflict (user_id) do update set active = true, given_at = now() where not a.active;
        result := case when v_had then 'Already has the seal.' else 'Seal given.' end;
      else
        update lore_private.ambassadors a set active = false where a.user_id = v_id and a.active;
        result := case when v_had then 'Seal taken away.' else 'Didn''t have the seal.' end;
      end if;
    end if;
    return next;
  end loop;
end $$;

create or replace function public.give_ambassador_seal(variadic p_usernames text[])
returns table (username text, result text)
language sql
volatile
security definer
set search_path = ''
as $$ select s.username, s.result from lore_private.set_ambassador_seal(p_usernames, true) s $$;

create or replace function public.take_ambassador_seal(variadic p_usernames text[])
returns table (username text, result text)
language sql
volatile
security definer
set search_path = ''
as $$ select s.username, s.result from lore_private.set_ambassador_seal(p_usernames, false) s $$;


-- 3. The profile ---------------------------------------------------------------------------------
create or replace function public.ambassador_status(p_user uuid)
returns table (ambassador boolean, welcome_due boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(a.active, false),
         case when u.id = auth.uid() then coalesce(a.active and a.welcomed_at is null, false) end
  from public.users u
  left join lore_private.ambassadors a on a.user_id = u.id
  where auth.uid() is not null
    and u.id = p_user
    and not lore_private.block_between(auth.uid(), u.id);
$$;


-- 4. The welcome was seen ------------------------------------------------------------------------
create or replace function public.ambassador_welcomed()
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;
  update lore_private.ambassadors a
  set welcomed_at = now()
  where a.user_id = auth.uid() and a.active and a.welcomed_at is null;
end $$;


-- 5. Who may call what ---------------------------------------------------------------------------
revoke all on function lore_private.set_ambassador_seal(text[], boolean) from public, anon, authenticated;
revoke all on function public.give_ambassador_seal(text[]) from public, anon, authenticated;
revoke all on function public.take_ambassador_seal(text[]) from public, anon, authenticated;
revoke all on function public.ambassador_status(uuid) from public, anon, authenticated;
revoke all on function public.ambassador_welcomed() from public, anon, authenticated;
grant execute on function public.give_ambassador_seal(text[]) to service_role;
grant execute on function public.take_ambassador_seal(text[]) to service_role;
grant execute on function public.ambassador_status(uuid) to authenticated, service_role;
grant execute on function public.ambassador_welcomed() to authenticated;


-- 6. Self-test: the app can't reach the seal, or nothing is installed ----------------------------
do $$
declare
  r text;
begin
  foreach r in array array['anon', 'authenticated'] loop
    if has_function_privilege(r, 'public.give_ambassador_seal(text[])', 'execute')
       or has_function_privilege(r, 'public.take_ambassador_seal(text[])', 'execute')
       or has_function_privilege(r, 'lore_private.set_ambassador_seal(text[], boolean)', 'execute')
       or has_table_privilege(r, 'lore_private.ambassadors', 'select, insert, update, delete, truncate')
       or has_any_column_privilege(r, 'lore_private.ambassadors', 'select, insert, update') then
      raise exception 'Self-test: % can reach the ambassador seal. Nothing was changed.', r;
    end if;
  end loop;
end $$;

commit;
