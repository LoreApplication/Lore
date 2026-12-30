-- 20261229150000_night_top_photos.sql
--
-- The night's top three photos: nights.top_photo_ids, the photos its owner picked to take turns at
-- the top of the night, in order. The first one is also the cover (nights.cover_photo_id), which stays
-- what every older build and the public page read.
--
-- NOT APPLIED. Ben applies by hand in the Supabase SQL editor, as postgres, after his OK, and after
-- 20261213225937_night_cover_photo.sql. Nothing in the app or CI runs this file against live. The app
-- works with or without it: it never names top_photo_ids in a nights select, asks for the picks in a
-- request of their own, and until this is applied offers only "Set cover", with the cover and the next
-- two photos taking turns by themselves.
--
-- What it adds
--   1. nights.top_photo_ids uuid[] null, at most three. Null or empty: nothing picked.
--   2. A BEFORE INSERT / UPDATE OF top_photo_ids trigger in the style of nights_cover_photo_check: each
--      one is a night_photos row of the same night (23503), none is null or there twice (22023). It
--      runs as the caller (SECURITY INVOKER).
--   3. An AFTER DELETE trigger on night_photos: a deleted photo leaves the picks. When it was the cover
--      too, the next pick becomes the cover (night_photos_clear_cover, which runs first, clears it).
--   Who can set it: only the night's owner, by the existing nights_update_own policy. No policy here.
--
-- Set as cover, in this build or an older one, changes only cover_photo_id: the app shows the cover
-- first and then the other picks, so the two never disagree on screen.
--
-- No foreign key, as for cover_photo_id: one from nights to night_photos would break the feed's embed
-- (PGRST201). An array can't have one anyway.
--
-- One transaction, safe to re-run.
--
-- Undo (the app goes back to the cover alone):
--     begin;
--     drop trigger if exists night_photos_clear_top on public.night_photos;
--     drop trigger if exists nights_top_photos_check on public.nights;
--     drop function if exists lore_private.night_photos_clear_top();
--     drop function if exists lore_private.nights_top_photos_check();
--     alter table public.nights drop column if exists top_photo_ids;
--     notify pgrst, 'reload schema';
--     commit;
--
-- Tests: supabase/tests/night_top_photos.sql, pgTAP, on a local stack or a branch DB, never live.

begin;

set local lock_timeout = '5s';


-- 0. Guard ------------------------------------------------------------------------
do $$
begin
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'nights'
                   and column_name = 'cover_photo_id' and data_type = 'uuid')
     or to_regprocedure('lore_private.night_photos_clear_cover()') is null then
    raise exception 'nights.cover_photo_id is missing. Apply 20261213225937_night_cover_photo.sql first. Nothing was changed.';
  end if;
  if not exists (select 1 from pg_policies p
                 where p.schemaname = 'public' and p.tablename = 'nights' and p.policyname = 'nights_update_own'
                   and p.cmd = 'UPDATE' and replace(p.qual, ' ', '') like '%user_id=%auth.uid()%') then
    raise exception 'nights_update_own is missing or no longer owner-only. Nothing was changed.';
  end if;
  if exists (select 1 from pg_attribute a
             where a.attrelid = 'public.nights'::regclass and a.attname = 'top_photo_ids'
               and not a.attisdropped and a.atttypid <> 'uuid[]'::regtype) then
    raise exception 'public.nights.top_photo_ids exists but is not a uuid[]. Nothing was changed.';
  end if;
end $$;


-- 1. Column -------------------------------------------------------------------------
alter table public.nights add column if not exists top_photo_ids uuid[];

alter table public.nights drop constraint if exists nights_top_photo_ids_max;
alter table public.nights add constraint nights_top_photo_ids_max
  check (top_photo_ids is null or cardinality(top_photo_ids) <= 3);

comment on column public.nights.top_photo_ids is
  'The photos (night_photos.id of this night, at most three, in order) its owner picked for the top of '
  'the night. The first is also cover_photo_id. Null: the app''s own choice. Checked by '
  'nights_top_photos_check; a deleted photo is taken out (night_photos_clear_top).';

grant insert (top_photo_ids), update (top_photo_ids) on public.nights to authenticated;


-- 2. Only this night's photos, each once ------------------------------------------------------
create or replace function lore_private.nights_top_photos_check()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_count integer := pg_catalog.cardinality(new.top_photo_ids);
begin
  if (select count(distinct t.id) from unnest(new.top_photo_ids) as t(id)) <> v_count then
    raise exception 'Each top photo can be picked once.' using errcode = '22023';
  end if;
  if (select count(*) from public.night_photos p
      where p.night_id = new.id and p.id = any (new.top_photo_ids)) <> v_count then
    raise exception 'That photo isn''t on this night.'
      using errcode = '23503',
            hint = 'nights.top_photo_ids must be ids of night_photos rows of the same night.';
  end if;
  return new;
end $$;

revoke all on function lore_private.nights_top_photos_check() from public, anon, authenticated;

drop trigger if exists nights_top_photos_check on public.nights;
create trigger nights_top_photos_check
  before insert or update of top_photo_ids on public.nights
  for each row
  when (new.top_photo_ids is not null)
  execute function lore_private.nights_top_photos_check();


-- 3. A deleted photo leaves the picks ------------------------------------------------------------
-- SECURITY DEFINER for the same reason as night_photos_clear_cover. Keeps only picks that still exist:
-- a stop's photos go in one statement, and their rows are all gone by the time this runs. Named to run
-- after night_photos_clear_cover (triggers fire in name order), which has cleared a deleted cover.
create or replace function lore_private.night_photos_clear_top()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_left uuid[];
begin
  select coalesce(array_agg(t.id order by t.at), '{}') into v_left
  from public.nights n
  cross join lateral unnest(n.top_photo_ids) with ordinality as t(id, at)
  where n.id = old.night_id
    and exists (select 1 from public.night_photos p where p.id = t.id and p.night_id = n.id);

  update public.nights n
  set top_photo_ids = nullif(v_left, '{}'),
      cover_photo_id = coalesce(n.cover_photo_id, v_left[1])
  where n.id = old.night_id and old.id = any (n.top_photo_ids);
  return null;
end $$;

revoke all on function lore_private.night_photos_clear_top() from public, anon, authenticated;

drop trigger if exists night_photos_clear_top on public.night_photos;
create trigger night_photos_clear_top
  after delete on public.night_photos
  for each row
  execute function lore_private.night_photos_clear_top();


-- 4. Self-test (writes nothing; a failure undoes the whole file) ---------------------------
do $$
begin
  if (select count(*) from pg_trigger t
      where not t.tgisinternal and t.tgenabled <> 'D'
        and ((t.tgrelid = 'public.nights'::regclass and t.tgname = 'nights_top_photos_check')
          or (t.tgrelid = 'public.night_photos'::regclass and t.tgname = 'night_photos_clear_top'))) <> 2 then
    raise exception 'Self-test: a top photos trigger is missing or disabled';
  end if;
  if exists (select 1 from pg_proc p
             where p.oid in ('lore_private.nights_top_photos_check()'::regprocedure,
                             'lore_private.night_photos_clear_top()'::regprocedure)
               and (p.proconfig is null or not ('search_path=""' = any (p.proconfig)))) then
    raise exception 'Self-test: the top photos functions should pin search_path to empty';
  end if;
  if (select prosecdef from pg_proc where oid = 'lore_private.nights_top_photos_check()'::regprocedure) then
    raise exception 'Self-test: nights_top_photos_check should run as the caller (SECURITY INVOKER)';
  end if;
  if has_function_privilege('authenticated', 'lore_private.night_photos_clear_top()', 'EXECUTE')
     or has_function_privilege('anon', 'lore_private.night_photos_clear_top()', 'EXECUTE') then
    raise exception 'Self-test: nobody should be able to call night_photos_clear_top directly';
  end if;
  if has_column_privilege('anon', 'public.nights', 'top_photo_ids', 'UPDATE') then
    raise exception 'Self-test: anon must not have UPDATE on nights.top_photo_ids';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
