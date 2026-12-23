-- 20261223140000_ask_on_friends_night.sql
--
-- "Were you there?" in Activity (Noah, Dec 23 2026). When a close friend adds a night you were
-- plausibly on, "I was there" asks its owner to add you: the same ask, in the same table, with the
-- same Add and Ignore row, that opening the owner's share link makes (20261219200100_night_asks.sql).
-- People the owner tagged still need nobody's say; nothing here changes that.
--
-- NOT APPLIED. Needs Ben/Noah to apply, by hand in the Supabase SQL editor, as postgres. Nothing in
-- the app or CI runs this file against live. Until it is applied the app gets a "function not
-- found", asks nobody, and shows the friend's night as a plain row.
--
-- One transaction. Safe to re-run (create or replace, same grants). No table changes.
--
-- Who may ask, without a share link. All of:
--   * they can already read the night (caller_can_read_night: follow or public, no block, public
--     night), so an answer tells them nothing new;
--   * it isn't theirs, they aren't tagged on it, and they haven't left it;
--   * the owner knows them: the owner follows them, or has tagged them on a night before. Following
--     a public account isn't enough, so a stranger can't ask;
--   * they haven't asked about this night before, whatever came of it.
--
-- What it adds
--   * public.night_ask_openings(p_night_ids uuid[]) returns setof uuid: which of these nights the
--     caller may ask about (the first 50 looked at). Reads only.
--   * public.ask_on_friends_night(p_night_id uuid) returns text
--       'asked'    asked now or before (the same answer, so an Ignore is never told)
--       'on_night' tagged on it already
--       'own'      it's theirs
--       'invalid'  anything else, always the same
--   * lore_private.can_ask_on_night(uuid): the rule above. Not callable by the app.
--   Both public ones: SECURITY DEFINER, search_path = '', EXECUTE for authenticated only. No push.
--
-- New data: none beyond 20261219200100's (who asked, which night, when). `via` is null: no link.
--
-- Tests: supabase/tests/ask_on_friends_night.sql.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regclass('public.night_asks') is null or to_regclass('lore_private.night_leaves') is null
     or to_regprocedure('lore_private.caller_can_read_night(uuid)') is null then
    raise exception 'Apply 20261219200100_night_asks.sql, leave_delete_night and engagement_core first. Nothing was changed.';
  end if;
end $$;

create or replace function lore_private.can_ask_on_night(p_night_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1
    from public.nights n
    where n.id = p_night_id
      and n.user_id <> auth.uid()
      and n.visibility = 'public'
      and not exists (select 1 from public.night_tags t
                      where t.night_id = n.id and t.tagged_user_id = auth.uid())
      and not exists (select 1 from lore_private.night_leaves l
                      where l.night_id = n.id and l.user_id = auth.uid())
      and not exists (select 1 from public.night_asks a
                      where a.night_id = n.id and a.asker_id = auth.uid())
      and (exists (select 1 from public.follows f
                   where f.follower_id = n.user_id and f.following_id = auth.uid())
           or exists (select 1 from public.night_tags t
                      where t.tagged_user_id = auth.uid() and t.tagged_by = n.user_id))
      and lore_private.caller_can_read_night(n.id)
  );
$function$;

revoke all on function lore_private.can_ask_on_night(uuid) from public, anon, authenticated;


create or replace function public.night_ask_openings(p_night_ids uuid[])
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $function$
  select x.id
  from (select distinct u.id from unnest(p_night_ids[1:50]) as u(id)) x
  where auth.uid() is not null and lore_private.can_ask_on_night(x.id);
$function$;

revoke all on function public.night_ask_openings(uuid[]) from public, anon;
grant execute on function public.night_ask_openings(uuid[]) to authenticated;


create or replace function public.ask_on_friends_night(p_night_id uuid)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_owner uuid;
begin
  if v_uid is null then
    raise exception 'Sign in to ask.' using errcode = '42501';
  end if;
  -- Nothing is said about a night they can't read.
  if not lore_private.caller_can_read_night(p_night_id) then
    return 'invalid';
  end if;
  select n.user_id into v_owner from public.nights n where n.id = p_night_id;
  if v_owner = v_uid then
    return 'own';
  end if;
  if exists (select 1 from public.night_tags t where t.night_id = p_night_id and t.tagged_user_id = v_uid) then
    return 'on_night';
  end if;
  if exists (select 1 from public.night_asks a where a.night_id = p_night_id and a.asker_id = v_uid) then
    return 'asked';
  end if;
  if not lore_private.can_ask_on_night(p_night_id) then
    return 'invalid';
  end if;

  insert into public.night_asks (night_id, owner_id, asker_id)
  values (p_night_id, v_owner, v_uid)
  on conflict on constraint night_asks_once_per_night do nothing;
  return 'asked';
end
$function$;

revoke all on function public.ask_on_friends_night(uuid) from public, anon;
grant execute on function public.ask_on_friends_night(uuid) to authenticated;


-- Self-test (writes nothing; a failure undoes the whole file) -----------------------------
do $$
declare
  f text;
begin
  foreach f in array array['public.night_ask_openings(uuid[])', 'public.ask_on_friends_night(uuid)'] loop
    if has_function_privilege('anon', f, 'EXECUTE') or not has_function_privilege('authenticated', f, 'EXECUTE') then
      raise exception 'Self-test: % grants are wrong (authenticated, never anon)', f;
    end if;
  end loop;
  if has_function_privilege('authenticated', 'lore_private.can_ask_on_night(uuid)', 'EXECUTE') then
    raise exception 'Self-test: can_ask_on_night should not be callable by the app';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
