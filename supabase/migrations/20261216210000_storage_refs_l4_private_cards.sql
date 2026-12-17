-- 20261216210000_storage_refs_l4_private_cards.sql
--
-- PR #159 follow-ups (Ben, Dec 16): security audit L4, and share cards of private nights.
--
-- NOT APPLIED. Ben applies it by hand in the Supabase SQL editor, as postgres, after his OK.
-- Nothing in the app applies it, and CI's DB tests only run it on a throwaway local database.
-- The app works with or without it: before it is applied, the app's own checks (below) apply
-- and the cleanup call is skipped.
--
-- 1. L4: only our own Storage in the photo columns
--    night_photos.url and nights.card_url took any text, so anyone could point their row at
--    any URL, and other people's apps would load it. Now a write from the app's roles (anon,
--    authenticated: what PostgREST runs as) must be one of:
--      <user_id>/<night_id>/<file>                       (night-photos and night-cards)
--      <user_id>/<night_id>/<stop uuid>/<file>           (night-photos only: stop photos)
--      https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/<bucket>/<one of those>
--    where <user_id> is the row's owner (night_photos.user_id, nights.user_id), <night_id> the
--    row's night, both compared without case (the app has written night folders in upper case),
--    and <file> is 1-100 of [A-Za-z0-9_.-] starting with a letter or digit. That is every value
--    any app build writes: new builds the bare path, older builds the full public URL.
--    Anything else fails with 22023 (photo_not_in_storage / card_not_in_storage).
--    Helper: lore_private.storage_ref_ok. The app has the same rule (LoreCore
--    StorageObjectRef.isStorableRef), and it also never loads a stored value that isn't in our
--    own Storage (StorageObjectRef.ownedPath), so rows written before this stay harmless.
--    Not checked:
--      * rows already there (only a change to url / card_url is checked, so editing an old
--        row's other columns still works);
--      * server code: the SQL editor, service_role, and SECURITY DEFINER functions such as
--        add_shared_night_photo, which checks its own URL (20261214031345).
--
-- 2. Private nights hold no share card
--    Making a night private didn't touch its saved share card. Storage already hides the file
--    from everyone else (20261210205340 section 4, 20261210222513) and night-cards is already a
--    private bucket (20261210222950), but the row kept naming it and the file stayed.
--      a. A night that isn't public can't hold a card_url: a BEFORE INSERT / UPDATE OF
--         visibility, card_url trigger sets it to null (any role). Making a night private
--         drops its card link, and an older build saving a card on a private night stores none.
--      b. Nights that are already private lose their card_url now (one UPDATE; it fires
--         badges_nights_upd once, push_nights is insert-only).
--      c. public.my_private_night_card_files(): the signed-in user's own night-cards files
--         whose night isn't public. SQL can't remove a Storage file (the bytes live outside the
--         database), so the app deletes these through the Storage API: when it makes a night
--         private, when a card save finds the night private, and once per launch.
--
-- One transaction: if the guard, a step or the self-test fails, nothing changes. Safe to
-- re-run: functions are replaced, triggers dropped by name and made again.
--
-- Tests: supabase/tests/storage_refs_l4_private_cards.sql (pgTAP; CI's DB tests run it on a
-- throwaway local database, never live).

begin;

set local lock_timeout = '5s';


-- 0. Guard ------------------------------------------------------------------------------------
do $$
begin
  if not exists (select 1 from pg_roles
                 where rolname = current_user and (rolsuper or rolbypassrls)) then
    raise exception 'Run this as postgres (the SQL editor''s default), not %. Nothing was changed.', current_user;
  end if;
  if to_regclass('public.nights') is null or to_regclass('public.night_photos') is null then
    raise exception 'public.nights or public.night_photos is missing. Nothing was changed.';
  end if;
  if (select count(*) from information_schema.columns
      where table_schema = 'public'
        and ((table_name = 'nights' and column_name in ('id', 'user_id', 'card_url', 'visibility'))
          or (table_name = 'night_photos' and column_name in ('night_id', 'user_id', 'url')))) <> 7 then
    raise exception 'nights (id, user_id, card_url, visibility) or night_photos (night_id, user_id, url) is missing a column. Apply 20261210205340_private_nights.sql first. Nothing was changed.';
  end if;
  if to_regnamespace('lore_private') is null then
    raise exception 'Schema lore_private is missing. Nothing was changed.';
  end if;
  if not has_schema_privilege('authenticated', 'lore_private', 'USAGE') then
    raise exception 'authenticated has no USAGE on schema lore_private. Apply 20261208091000_report_block.sql first. Nothing was changed.';
  end if;
  if to_regclass('storage.objects') is null or to_regprocedure('storage.foldername(text)') is null then
    raise exception 'storage.objects or storage.foldername(text) is missing. Nothing was changed.';
  end if;
end $$;


-- 1. L4 --------------------------------------------------------------------------------------

-- Whether p_value may be stored for a photo or card of night p_night owned by p_owner.
-- Pure: reads no table. The same rule as LoreCore StorageObjectRef.isStorableRef.
create or replace function lore_private.storage_ref_ok(p_bucket text, p_value text,
                                                        p_owner uuid, p_night uuid)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_prefix text;
  v_path   text;
  v_parts  text[];
  v_n      integer;
begin
  if p_bucket is null or p_value is null or p_owner is null or p_night is null
     or p_bucket not in ('night-photos', 'night-cards')
     or pg_catalog.char_length(p_value) > 600 then
    return false;
  end if;
  v_prefix := 'https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/' || p_bucket || '/';
  if pg_catalog.left(p_value, pg_catalog.char_length(v_prefix)) = v_prefix then
    v_path := pg_catalog.substr(p_value, pg_catalog.char_length(v_prefix) + 1);
  elsif pg_catalog.strpos(p_value, '://') > 0 then
    return false;
  else
    v_path := p_value;
  end if;
  v_parts := pg_catalog.string_to_array(v_path, '/');
  v_n := coalesce(pg_catalog.array_length(v_parts, 1), 0);
  if v_n < 3 or v_n > (case when p_bucket = 'night-photos' then 4 else 3 end) then
    return false;
  end if;
  if pg_catalog.lower(v_parts[1]) <> p_owner::text or pg_catalog.lower(v_parts[2]) <> p_night::text then
    return false;
  end if;
  if v_n = 4 and v_parts[3] !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return false;
  end if;
  return coalesce(v_parts[v_n] ~ '^[A-Za-z0-9][A-Za-z0-9_.-]{0,99}$', false);
end
$$;

-- The triggers below run as the writer (SECURITY INVOKER), so the app's role calls this. It
-- reads nothing and lives outside the API's schemas, so it can't be called over the API.
revoke all on function lore_private.storage_ref_ok(text, text, uuid, uuid) from public, anon;
grant execute on function lore_private.storage_ref_ok(text, text, uuid, uuid) to authenticated, service_role;

create or replace function lore_private.night_photos_url_check()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if current_user in ('anon', 'authenticated')
     and (tg_op = 'INSERT' or new.url is distinct from old.url)
     and not lore_private.storage_ref_ok('night-photos', new.url, new.user_id, new.night_id) then
    raise exception 'photo_not_in_storage' using errcode = '22023',
      hint = 'night_photos.url must be <user_id>/<night_id>/[<stop id>/]<file> in night-photos, or its public URL in this project.';
  end if;
  return new;
end
$$;

revoke all on function lore_private.night_photos_url_check() from public, anon, authenticated;

drop trigger if exists night_photos_url_check on public.night_photos;
create trigger night_photos_url_check
  before insert or update of url on public.night_photos
  for each row
  execute function lore_private.night_photos_url_check();


-- 2a. A night that isn't public holds no card; 1. L4 for card_url ----------------------------
create or replace function lore_private.nights_card_url_check()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  -- Anything other than 'public' counts as private, as everywhere else.
  if new.visibility is distinct from 'public' and new.card_url is not null then
    new.card_url := null;
  end if;
  if new.card_url is not null
     and current_user in ('anon', 'authenticated')
     and (tg_op = 'INSERT' or new.card_url is distinct from old.card_url)
     and not lore_private.storage_ref_ok('night-cards', new.card_url, new.user_id, new.id) then
    raise exception 'card_not_in_storage' using errcode = '22023',
      hint = 'nights.card_url must be <user_id>/<night id>/<file> in night-cards, or its public URL in this project.';
  end if;
  return new;
end
$$;

revoke all on function lore_private.nights_card_url_check() from public, anon, authenticated;

drop trigger if exists nights_card_url_check on public.nights;
create trigger nights_card_url_check
  before insert or update of card_url, visibility on public.nights
  for each row
  execute function lore_private.nights_card_url_check();


-- 2b. Nights already private drop their card link ---------------------------------------------
update public.nights
set card_url = null
where card_url is not null
  and visibility is distinct from 'public';


-- 2c. The signed-in user's card files on nights that aren't public -----------------------------
-- Only the caller's own folder, only nights the caller owns that aren't public. The app deletes
-- them through the Storage API (the delete rules there check the folder again).
create or replace function public.my_private_night_card_files()
returns table (name text)
language sql
stable
security definer
set search_path = ''
as $$
  select o.name::text
  from storage.objects o
  join public.nights n
    on n.id::text = pg_catalog.lower((storage.foldername(o.name))[2])
  where o.bucket_id = 'night-cards'
    and (select auth.uid()) is not null
    and (storage.foldername(o.name))[1] = (select auth.uid())::text
    and n.user_id = (select auth.uid())
    and n.visibility is distinct from 'public'
  order by 1
  limit 1000;
$$;

revoke all on function public.my_private_night_card_files() from public, anon, service_role;
grant execute on function public.my_private_night_card_files() to authenticated;


-- 3. Self-test (writes nothing; a failure undoes the whole file) -------------------------------
do $$
declare
  u constant uuid := '11111111-1111-4111-8111-111111111111';
  n constant uuid := '22222222-2222-4222-8222-222222222222';
  s constant text := '33333333-3333-4333-8333-333333333333';
  pub constant text := 'https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/';
begin
  -- What the app writes.
  if not (lore_private.storage_ref_ok('night-photos', u || '/' || n || '/a1b2.jpg', u, n)
      and lore_private.storage_ref_ok('night-photos', u || '/' || upper(n::text) || '/1700000000_1234.jpg', u, n)
      and lore_private.storage_ref_ok('night-photos', u || '/' || n || '/' || s || '/A1B2-C3.jpg', u, n)
      and lore_private.storage_ref_ok('night-photos', pub || 'night-photos/' || u || '/' || n || '/x.jpg', u, n)
      and lore_private.storage_ref_ok('night-cards', u || '/' || n || '/card_' || s || '.jpg', u, n)
      and lore_private.storage_ref_ok('night-cards', pub || 'night-cards/' || u || '/' || n || '/card_1.jpg', u, n)) then
    raise exception 'Self-test: storage_ref_ok refuses a value the app writes';
  end if;
  -- What it must refuse.
  if lore_private.storage_ref_ok('night-photos', 'https://evil.example/storage/v1/object/public/night-photos/' || u || '/' || n || '/x.jpg', u, n)
     or lore_private.storage_ref_ok('night-photos', pub || 'night-photos/' || u || '/' || n || '/x.jpg?t=1', u, n)
     or lore_private.storage_ref_ok('night-photos', pub || 'night-cards/' || u || '/' || n || '/x.jpg', u, n)
     or lore_private.storage_ref_ok('night-photos', '99999999-9999-4999-8999-999999999999/' || n || '/x.jpg', u, n)
     or lore_private.storage_ref_ok('night-photos', u || '/99999999-9999-4999-8999-999999999999/x.jpg', u, n)
     or lore_private.storage_ref_ok('night-photos', u || '/' || n || '/../x.jpg', u, n)
     or lore_private.storage_ref_ok('night-photos', u || '/' || n || '/.x', u, n)
     or lore_private.storage_ref_ok('night-photos', u || '/' || n || '/not-a-stop/x.jpg', u, n)
     or lore_private.storage_ref_ok('night-cards', u || '/' || n || '/' || s || '/x.jpg', u, n)
     or lore_private.storage_ref_ok('night-photos', u || '/' || n, u, n)
     or lore_private.storage_ref_ok('night-photos', 'test/f1/1.jpg', u, n)
     or lore_private.storage_ref_ok('avatars', u || '/' || n || '/x.jpg', u, n) then
    raise exception 'Self-test: storage_ref_ok accepts a value it must refuse';
  end if;
  if not exists (select 1 from pg_trigger where tgrelid = 'public.night_photos'::regclass
                 and tgname = 'night_photos_url_check' and not tgisinternal and tgenabled <> 'D') then
    raise exception 'Self-test: trigger night_photos_url_check is missing or disabled';
  end if;
  if not exists (select 1 from pg_trigger where tgrelid = 'public.nights'::regclass
                 and tgname = 'nights_card_url_check' and not tgisinternal and tgenabled <> 'D') then
    raise exception 'Self-test: trigger nights_card_url_check is missing or disabled';
  end if;
  if exists (select 1 from public.nights where card_url is not null and visibility is distinct from 'public') then
    raise exception 'Self-test: a night that isn''t public still has a card_url';
  end if;
  if not has_function_privilege('authenticated', 'public.my_private_night_card_files()', 'EXECUTE')
     or has_function_privilege('anon', 'public.my_private_night_card_files()', 'EXECUTE') then
    raise exception 'Self-test: my_private_night_card_files should be for authenticated only';
  end if;
  if (select prosecdef from pg_proc where oid = 'lore_private.night_photos_url_check()'::regprocedure)
     or (select prosecdef from pg_proc where oid = 'lore_private.nights_card_url_check()'::regprocedure) then
    raise exception 'Self-test: the check triggers must run as the writer (SECURITY INVOKER)';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
