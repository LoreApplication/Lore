-- 20261212220000_night_cover_photo.sql
--
-- The night's cover photo: nights.cover_photo_id, the photo its owner chose to
-- show big (profile #1 hero, night cards, feed, share card Main).
--
-- NOT APPLIED. Ben applies by hand in the Supabase SQL editor, as postgres,
-- after his OK. Nothing in the app or CI runs this file. The app works with or
-- without it: it never names cover_photo_id in a nights select, asks for the
-- covers in a separate request, and until this is applied it hides "Set as
-- cover" and uses the default cover (the starred stop's first photo, else the
-- night's first photo).
--
-- Live as of Dec 12 (read with information_schema / pg_constraint / pg_policies):
--     nights        id, user_id, ..., card_url, rank_index, tagged_from_night_id, visibility
--                   no cover column
--     night_photos  id (pk), night_id -> nights ON DELETE CASCADE, user_id,
--                   url, created_at, stop_id -> stops ON DELETE CASCADE
--     nights UPDATE nights_update_own (authenticated): USING and WITH CHECK
--                   user_id = auth.uid(); authenticated has UPDATE on nights.
--     triggers      nights: badges_nights_ins, badges_nights_upd, push_nights;
--                   night_photos: badges_photos_ins
--
-- What it adds
--   1. nights.cover_photo_id uuid null. Null means "no choice": the app shows
--      the default cover.
--   2. A BEFORE INSERT / UPDATE OF cover_photo_id trigger: the photo must be a
--      night_photos row of the same night, or the write fails (23503,
--      "That photo isn't on this night."). It runs as the caller (SECURITY
--      INVOKER), so it only sees photos the caller can already read.
--   3. An AFTER DELETE trigger on night_photos: deleting the cover photo (or a
--      stop, which cascades to its photos) sets the night's cover_photo_id
--      back to null, so it falls back to the default.
--   Who can set it: only the night's owner. That is the existing
--   nights_update_own policy (row level security on nights); this file adds no
--   policy and no grant. Another user's PATCH matches no row and changes nothing.
--
-- Why no FOREIGN KEY (cover_photo_id REFERENCES night_photos(id)):
-- night_photos already has a foreign key to nights (night_id). A second one,
-- from nights to night_photos, makes PostgREST's embed `nights?select=*,
-- night_photos(...)` ambiguous: it fails with PGRST201 ("more than one
-- relationship was found"). The feed and friend profiles load nights with
-- exactly that embed, so every app build already installed would stop loading
-- the feed the moment this is applied. The two triggers give the same rules
-- as the foreign key (the photo must exist, and be this night's; deleting it
-- sets the cover to null) without adding a relationship PostgREST can see.
-- If a foreign key is ever wanted, every embed must first name its
-- relationship (night_photos!night_photos_night_id_fkey(...)) in every build
-- people still use.
--
-- Cost: a cover change is an UPDATE on nights, so badges_nights_upd refreshes
-- the owner's badges once, as any other night edit does. The delete trigger
-- only updates nights when the deleted photo was a cover, so an ordinary photo
-- delete fires no nights trigger.
--
-- One transaction: if the guard, a step or the self-test fails, nothing
-- changes. Safe to re-run: the column is added if missing, the functions are
-- replaced, and the triggers are dropped by name and made again.
--
-- Tests: supabase/tests/night_cover_photo.sql, pgTAP. Run it with pg_prove or
-- psql on a local stack or a branch DB, never live.

begin;

-- Adding a column and triggers needs a brief exclusive lock on the tables. If
-- something else holds it, give up after five seconds; nothing is changed.
set local lock_timeout = '5s';


-- 0. Guard ------------------------------------------------------------------------
do $$
begin
  if to_regclass('public.nights') is null or to_regclass('public.night_photos') is null then
    raise exception 'public.nights or public.night_photos is missing. Nothing was changed.';
  end if;
  if (select count(*) from information_schema.columns
      where table_schema = 'public'
        and ((table_name = 'nights' and column_name in ('id', 'user_id'))
          or (table_name = 'night_photos' and column_name in ('id', 'night_id')))
        and data_type = 'uuid') <> 4 then
    raise exception 'nights.id, nights.user_id, night_photos.id or night_photos.night_id is missing or not a uuid. Nothing was changed.';
  end if;
  if to_regnamespace('lore_private') is null then
    raise exception 'Schema lore_private is missing. Apply 20261209080000_live_security_fixes.sql first. Nothing was changed.';
  end if;
  if not (select relrowsecurity from pg_class where oid = 'public.nights'::regclass) then
    raise exception 'Row level security is off on public.nights. Apply 20261208050000_rls_policies.sql first. Nothing was changed.';
  end if;
  -- The owner-only rule for setting a cover is the existing UPDATE policy.
  if not exists (select 1 from pg_policies p
                 where p.schemaname = 'public' and p.tablename = 'nights'
                   and p.cmd in ('UPDATE', 'ALL') and p.permissive = 'PERMISSIVE'
                   and p.qual ~ 'auth\.uid\(\)' and p.qual ~ 'user_id') then
    raise exception 'public.nights has no owner-only UPDATE policy (nights_update_own). Nothing was changed.';
  end if;
  if exists (select 1 from pg_attribute a
             where a.attrelid = 'public.nights'::regclass and a.attname = 'cover_photo_id'
               and not a.attisdropped and a.atttypid <> 'uuid'::regtype) then
    raise exception 'public.nights.cover_photo_id exists but is not a uuid. Nothing was changed.';
  end if;
end $$;


-- 1. Column -------------------------------------------------------------------------
alter table public.nights add column if not exists cover_photo_id uuid;

comment on column public.nights.cover_photo_id is
  'The photo (night_photos.id of this night) its owner chose as the cover. Null: the app''s default '
  '(starred stop''s first photo, else the first photo). Checked by nights_cover_photo_check; set back '
  'to null when the photo is deleted (night_photos_clear_cover). No foreign key on purpose: see '
  '20261212220000_night_cover_photo.sql.';


-- 2. The photo must be this night's ------------------------------------------------------
create or replace function lore_private.nights_cover_photo_check()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if new.cover_photo_id is not null
     and not exists (select 1 from public.night_photos p
                     where p.id = new.cover_photo_id and p.night_id = new.id) then
    raise exception 'That photo isn''t on this night.'
      using errcode = '23503',
            hint = 'nights.cover_photo_id must be the id of a night_photos row of the same night.';
  end if;
  return new;
end $$;

revoke all on function lore_private.nights_cover_photo_check() from public, anon, authenticated;

drop trigger if exists nights_cover_photo_check on public.nights;
create trigger nights_cover_photo_check
  before insert or update of cover_photo_id on public.nights
  for each row
  when (new.cover_photo_id is not null)
  execute function lore_private.nights_cover_photo_check();


-- 3. Deleting the cover photo clears it ------------------------------------------------------
-- SECURITY DEFINER so it also runs for deletes the owner didn't make directly
-- (a stop's photos going with the stop, account deletion). It only ever sets
-- the cover of the deleted photo's own night back to null.
create or replace function lore_private.night_photos_clear_cover()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (select 1 from public.nights n
             where n.id = old.night_id and n.cover_photo_id = old.id) then
    update public.nights set cover_photo_id = null
    where id = old.night_id and cover_photo_id = old.id;
  end if;
  return null;
end $$;

revoke all on function lore_private.night_photos_clear_cover() from public, anon, authenticated;

drop trigger if exists night_photos_clear_cover on public.night_photos;
create trigger night_photos_clear_cover
  after delete on public.night_photos
  for each row
  execute function lore_private.night_photos_clear_cover();


-- 4. Self-test (writes nothing; a failure undoes the whole file) ---------------------------
do $$
begin
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'nights'
                   and column_name = 'cover_photo_id' and data_type = 'uuid' and is_nullable = 'YES') then
    raise exception 'Self-test: nights.cover_photo_id should be a nullable uuid';
  end if;
  -- No relationship from nights to night_photos, so night_photos(...) embeds stay unambiguous.
  if exists (select 1 from pg_constraint c
             where c.conrelid = 'public.nights'::regclass and c.contype = 'f'
               and c.confrelid = 'public.night_photos'::regclass) then
    raise exception 'Self-test: nights must not have a foreign key to night_photos (PostgREST PGRST201 on the feed''s embed)';
  end if;
  if (select count(*) from pg_constraint c
      where c.conrelid = 'public.night_photos'::regclass and c.contype = 'f'
        and c.confrelid = 'public.nights'::regclass) <> 1 then
    raise exception 'Self-test: night_photos should have exactly one foreign key to nights';
  end if;
  if not exists (select 1 from pg_trigger t
                 where t.tgrelid = 'public.nights'::regclass and t.tgname = 'nights_cover_photo_check'
                   and not t.tgisinternal and t.tgenabled <> 'D') then
    raise exception 'Self-test: trigger nights_cover_photo_check is missing or disabled';
  end if;
  if not exists (select 1 from pg_trigger t
                 where t.tgrelid = 'public.night_photos'::regclass and t.tgname = 'night_photos_clear_cover'
                   and not t.tgisinternal and t.tgenabled <> 'D') then
    raise exception 'Self-test: trigger night_photos_clear_cover is missing or disabled';
  end if;
  if exists (select 1 from pg_proc p
             where p.oid in ('lore_private.nights_cover_photo_check()'::regprocedure,
                             'lore_private.night_photos_clear_cover()'::regprocedure)
               and (p.proconfig is null or not ('search_path=""' = any (p.proconfig)))) then
    raise exception 'Self-test: the cover trigger functions should pin search_path to empty';
  end if;
  if (select prosecdef from pg_proc where oid = 'lore_private.nights_cover_photo_check()'::regprocedure) then
    raise exception 'Self-test: nights_cover_photo_check should run as the caller (SECURITY INVOKER)';
  end if;
  if has_function_privilege('authenticated', 'lore_private.night_photos_clear_cover()', 'EXECUTE')
     or has_function_privilege('anon', 'lore_private.night_photos_clear_cover()', 'EXECUTE') then
    raise exception 'Self-test: anon and authenticated must not be able to call night_photos_clear_cover directly';
  end if;
  if not (select relrowsecurity from pg_class where oid = 'public.nights'::regclass) then
    raise exception 'Self-test: row level security is off on public.nights';
  end if;
  if has_table_privilege('anon', 'public.nights', 'UPDATE') then
    raise exception 'Self-test: anon must not have UPDATE on public.nights';
  end if;
end $$;

-- The app reads and writes the column through PostgREST; reload its schema cache now.
notify pgrst, 'reload schema';

commit;
