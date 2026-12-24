-- 20261224130000_night_asks_only_me.sql
--
-- Asks on a night that became "Only me" (Dec 24 bug bash). A night can be switched to "Only me"
-- (nights.visibility = 'private') after someone asked to be added to it. Until now the ask stayed
-- in the owner's Activity, and tapping Add still tagged the asker onto the private night.
--
-- NOT APPLIED. Apply by hand in the Supabase SQL editor, as postgres, after
-- 20261219200100_night_asks.sql (and 20261223140000_ask_on_friends_night.sql, whose asks live in
-- the same table). One transaction: if anything fails, nothing changes. Safe to run again
-- (create or replace, same signatures, same grants).
--
-- What changes
--   * public.my_night_asks(): only asks whose night is still 'public' are listed. A night switched
--     back to public shows its pending asks again, while they are within 7 days.
--   * public.answer_night_ask(p_ask_id uuid, p_add boolean): 'gone' when the ask's night is not
--     'public', whether Add or Ignore was tapped. Nothing is written: no tag, and the ask stays
--     pending, so it comes back if the night is made public again.
-- Same signatures, return types and grants as before. Everything else is unchanged.
--
-- Test: supabase/tests/night_asks_only_me.sql.

begin;
set local lock_timeout = '5s';

-- 0. Guard ------------------------------------------------------------------------------------
do $$
begin
  if to_regclass('public.night_asks') is null
     or to_regprocedure('public.my_night_asks()') is null
     or to_regprocedure('public.answer_night_ask(uuid, boolean)') is null then
    raise exception 'Apply 20261219200100_night_asks.sql first. Nothing was changed.';
  end if;
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'nights' and column_name = 'visibility') then
    raise exception 'public.nights.visibility is missing. Nothing was changed.';
  end if;
end $$;


-- 1. my_night_asks: public nights only ---------------------------------------------------------
create or replace function public.my_night_asks()
returns table (
  id uuid,
  night_id uuid,
  night_title text,
  asker_id uuid,
  asker_username text,
  asker_display_name text,
  asker_avatar_url text,
  via text,
  created_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $function$
  select a.id, a.night_id, n.title, a.asker_id, u.username, u.display_name, u.avatar_url,
         a.via, a.created_at
  from public.night_asks a
  join public.nights n on n.id = a.night_id and n.user_id = a.owner_id
  join public.users u on u.id = a.asker_id
  where auth.uid() is not null
    and a.owner_id = auth.uid()
    and a.status = 'pending'
    and a.created_at > pg_catalog.now() - interval '7 days'
    and n.visibility = 'public'
    and not lore_private.block_between(a.owner_id, a.asker_id)
    and not exists (select 1 from public.night_tags t
                    where t.night_id = a.night_id and t.tagged_user_id = a.asker_id)
  order by a.created_at desc, a.id desc
  limit 50;
$function$;

revoke all on function public.my_night_asks() from public, anon;
grant execute on function public.my_night_asks() to authenticated;


-- 2. answer_night_ask: 'gone' on a night that is not public ------------------------------------
create or replace function public.answer_night_ask(p_ask_id uuid, p_add boolean)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_ask public.night_asks%rowtype;
begin
  if v_uid is null then
    raise exception 'Sign in to answer.' using errcode = '42501';
  end if;

  select a.* into v_ask from public.night_asks a
  where a.id = p_ask_id and a.owner_id = v_uid
  for update;
  if not found then
    return 'gone';
  end if;

  if v_ask.status <> 'pending'
     or v_ask.created_at <= pg_catalog.now() - interval '7 days'
     or lore_private.block_between(v_ask.owner_id, v_ask.asker_id)
     or not exists (select 1 from public.nights n
                    where n.id = v_ask.night_id and n.user_id = v_uid and n.visibility = 'public') then
    return 'gone';
  end if;

  if coalesce(p_add, false) then
    -- The same tag the owner makes on "Who was there?": the whole night, tagged by them.
    insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id)
    values (v_ask.night_id, v_ask.asker_id, v_uid, null)
    on conflict on constraint night_tags_one_per_person do nothing;

    if exists (select 1 from public.night_tags t
               where t.night_id = v_ask.night_id and t.tagged_user_id = v_ask.asker_id) then
      update public.night_asks set status = 'added', answered_at = pg_catalog.now() where id = v_ask.id;
      return 'added';
    end if;
    -- The tag didn't take (they left the night): nothing to add them to.
    update public.night_asks set status = 'ignored', answered_at = pg_catalog.now() where id = v_ask.id;
    return 'gone';
  end if;

  update public.night_asks set status = 'ignored', answered_at = pg_catalog.now() where id = v_ask.id;
  return 'ignored';
end
$function$;

revoke all on function public.answer_night_ask(uuid, boolean) from public, anon;
grant execute on function public.answer_night_ask(uuid, boolean) to authenticated;


-- 3. Self-test (a failure undoes the whole file) ------------------------------------------------
do $$
declare
  f text;
  v_fn oid;
  v_def text;
begin
  foreach f in array array['public.my_night_asks()', 'public.answer_night_ask(uuid, boolean)'] loop
    v_fn := to_regprocedure(f)::oid;
    if v_fn is null then
      raise exception 'Self-test: % is missing', f;
    end if;
    if not (select p.prosecdef from pg_proc p where p.oid = v_fn) then
      raise exception 'Self-test: % should be SECURITY DEFINER', f;
    end if;
    if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                   where p.oid = v_fn and c.setting in ('search_path=""', 'search_path=')) then
      raise exception 'Self-test: % search_path should be empty', f;
    end if;
    if has_function_privilege('anon', v_fn, 'EXECUTE')
       or not has_function_privilege('authenticated', v_fn, 'EXECUTE') then
      raise exception 'Self-test: % grants are wrong (authenticated, never anon)', f;
    end if;
    if exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
               where p.oid = v_fn and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
      raise exception 'Self-test: PUBLIC can execute %', f;
    end if;
    v_def := pg_get_functiondef(v_fn);
    if position('visibility = ''public''' in v_def) = 0 then
      raise exception 'Self-test: % does not check that the night is public', f;
    end if;
  end loop;
end $$;

notify pgrst, 'reload schema';

commit;
