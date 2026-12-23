-- night_takes: the takes on a night, for the people who were there.
--
-- NOT APPLIED. Ben applies it by hand, after 20261220150001_app_clip.sql (clip_takes) and
-- 20261223130000_bug_bash_dec23.sql (clip_stop_key). Without it the app still works: each person can
-- add a take (clip_add_take) and sees their own, and nobody sees anyone else's.
--
-- public.night_takes(p_night) returns (user_id, name, avatar_url, gut, favorite_stop), for
-- authenticated only. Nothing unless:
--   * the caller can read the night now (lore_private.caller_can_read_night: private nights, private
--     accounts and blocks, as everywhere else), and
--   * the caller is on it: its owner, or tagged. A follower gets nothing.
-- A take is there only while its author is tagged, so someone who asked to be added shows nowhere
-- until the owner adds them, and an untag hides theirs. Never across a block, either way, with the
-- caller or the owner.
-- What comes back about someone else is only what flatters the night: 'loved', else a null gut (they
-- added a take). Your own is always whole. A favorite stop is named only while it is still one of the
-- night's public places, so a stop made private since is never named.
--
-- It reads clip_takes and writes nothing. No table, policy or existing function changes, and nothing
-- new is collected. Safe to re-run.

begin;

set local lock_timeout = '5s';

do $$
begin
  if to_regclass('public.clip_takes') is null then
    raise exception 'clip_takes is missing. Apply 20261220150001_app_clip.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.clip_stop_key(text)') is null then
    raise exception 'clip_stop_key is missing. Apply 20261223130000_bug_bash_dec23.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.caller_can_read_night(uuid)') is null
     or to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'caller_can_read_night or block_between is missing. Nothing was changed.';
  end if;
end $$;

create or replace function public.night_takes(p_night uuid)
returns table (user_id uuid, name text, avatar_url text, gut text, favorite_stop text)
language sql
stable
security definer
set search_path = ''
as $function$
  select k.user_id,
         coalesce(nullif(pg_catalog.split_part(pg_catalog.btrim(coalesce(u.display_name, '')), ' ', 1), ''), u.username),
         u.avatar_url,
         case when k.user_id = auth.uid() or k.gut = 'loved' then k.gut end,
         case when exists (select 1 from public.stops s
                           where s.night_id = k.night_id and s.place_kind is distinct from 'private'
                             and lore_private.clip_stop_key(s.name) = lore_private.clip_stop_key(k.favorite_stop))
              then k.favorite_stop end
  from public.clip_takes k
  join public.nights n on n.id = k.night_id
  join public.users u on u.id = k.user_id
  where k.night_id = p_night
    and auth.uid() is not null
    and lore_private.caller_can_read_night(p_night)
    and (n.user_id = auth.uid()
         or exists (select 1 from public.night_tags t where t.night_id = p_night and t.tagged_user_id = auth.uid()))
    and exists (select 1 from public.night_tags t where t.night_id = p_night and t.tagged_user_id = k.user_id)
    and (k.user_id = auth.uid()
         or (not lore_private.block_between(k.user_id, auth.uid())
             and not lore_private.block_between(k.user_id, n.user_id)))
  order by k.created_at, k.user_id
  limit 100;
$function$;

revoke all on function public.night_takes(uuid) from public, anon;
grant execute on function public.night_takes(uuid) to authenticated;

-- Self-test (a failure undoes the whole file).
do $$
begin
  if has_function_privilege('anon', 'public.night_takes(uuid)', 'EXECUTE') then
    raise exception 'Self-test: anon can call night_takes';
  end if;
  if exists (select 1 from public.night_takes(gen_random_uuid())) then
    raise exception 'Self-test: night_takes answered with nobody signed in';
  end if;
end $$;

commit;
