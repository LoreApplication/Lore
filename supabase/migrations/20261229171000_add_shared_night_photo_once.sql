-- 20261229171000_add_shared_night_photo_once.sql
--
-- Adding the same photo to a friend's night twice adds it once. The app names a photo's file once and
-- sends it again when an answer was lost (a dropped connection, Lore closed mid-upload). It looks for the
-- photo's row first, but a first call still running on the server can land after that look, and
-- add_shared_night_photo then added a second row for the same file.
--
-- NOT APPLIED. Ben applies by hand in the Supabase SQL editor, as postgres, after his OK, and after
-- 20261222130000_supabase_security_perf_audit.sql. Nothing in the app or CI runs this file against live.
-- The app works with or without it: this only closes that last gap.
--
-- What it changes
--   add_shared_night_photo(uuid, text), the body of 20261222130000 with one step added after its lock: a
--   photo of the caller's with this address on this night already gives back that row's id, also at the
--   limit of 30. Who may add, the address check, the limit and the grants stay as they were.
--
-- One transaction, safe to re-run. Changes no rows.
--
-- Undo: run section 6's `CREATE OR REPLACE FUNCTION public.add_shared_night_photo` from
-- 20261222130000_supabase_security_perf_audit.sql again.
--
-- Tests: supabase/tests/add_shared_night_photo_once.sql, pgTAP, on a local stack or a branch DB, never live.

begin;

set local lock_timeout = '5s';


-- 0. Guard ------------------------------------------------------------------------
do $$
begin
  if to_regprocedure('public.add_shared_night_photo(uuid, text)') is null
     or to_regprocedure('lore_private.contributed_photo_url_ok(text, uuid, uuid)') is null
     or pg_get_functiondef('public.add_shared_night_photo(uuid, text)'::regprocedure)
          not like '%pg_advisory_xact_lock(%' then
    raise exception 'Apply 20261222130000_supabase_security_perf_audit.sql first. Nothing was changed.';
  end if;
end $$;


-- 1. The function -------------------------------------------------------------------
create or replace function public.add_shared_night_photo(p_night_id uuid, p_url text)
returns uuid
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $$
declare
  v_uid  uuid := auth.uid();
  v_role text := lore_private.shared_night_role(p_night_id, auth.uid());
  v_id   uuid;
begin
  -- Dec 13 security fix: on the night, and able to read it (caller_can_read_night).
  if v_role is null or not lore_private.caller_can_read_night(p_night_id) then
    raise exception 'not_on_this_night' using errcode = '42501';
  end if;
  -- Dec 14 hardening: our Storage host, the caller's folder under this night, nothing else.
  if not lore_private.contributed_photo_url_ok(p_url, v_uid, p_night_id) then
    raise exception 'photo_not_in_your_folder' using errcode = '22023';
  end if;
  -- One add per person and night at a time, so parallel calls can't all pass the count.
  perform pg_advisory_xact_lock(hashtextextended('lore.shared_photo:' || p_night_id::text || ':' || v_uid::text, 0));
  -- Sent again: it's on the night already.
  select p.id into v_id from public.night_photos p
  where p.night_id = p_night_id and p.user_id = v_uid and p.url = p_url
  limit 1;
  if v_id is not null then
    return v_id;
  end if;
  if (select count(*) from public.night_photos p
      where p.night_id = p_night_id and p.user_id = v_uid) >= 30 then
    raise exception 'photo_limit' using errcode = '54000';
  end if;
  insert into public.night_photos (night_id, user_id, url)
  values (p_night_id, v_uid, p_url)
  returning id into v_id;
  return v_id;
end
$$;

revoke all on function public.add_shared_night_photo(uuid, text) from public, anon;
grant execute on function public.add_shared_night_photo(uuid, text) to authenticated, service_role;


-- 2. Self-test (writes nothing; a failure undoes the whole file) ---------------------------
do $$
begin
  if has_function_privilege('anon', 'public.add_shared_night_photo(uuid, text)', 'EXECUTE')
     or not has_function_privilege('authenticated', 'public.add_shared_night_photo(uuid, text)', 'EXECUTE') then
    raise exception 'Self-test: add_shared_night_photo should be for signed-in people only';
  end if;
  if not exists (select 1 from pg_proc p
                 where p.oid = 'public.add_shared_night_photo(uuid, text)'::regprocedure
                   and p.prosecdef and 'search_path=pg_catalog, public' = any (p.proconfig)) then
    raise exception 'Self-test: add_shared_night_photo should be SECURITY DEFINER with its search_path pinned';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
