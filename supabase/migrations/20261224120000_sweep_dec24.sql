-- 20261224120000_sweep_dec24.sql
--
-- NOT APPLIED. Ben applies this by hand in the Supabase SQL editor, as postgres, after
-- 20261223130000_bug_bash_dec23.sql. One transaction: if the guard, the self-test or anything else
-- fails, nothing changes. Safe to run again. It neither needs nor touches the held
-- 20261217220000_night_photos_bucket_private.sql. The app works with or without it.
--
-- No RPC changes its name, arguments, grants or answer shape.
--
-- 1. Photos a friend added to a night are hidden once that friend is off it (they left, were taken
--    off, or there is a block with whoever tagged them), in night_photos and in Storage. The night's
--    page already hid them (shared_night_contributions, 20261214015244: "Untagging someone hides
--    what they added"); the feed and every other direct read of night_photos didn't. Nothing is
--    deleted: put back on the night, their photos show again. A person can always read their own.
-- 2. follows.created_at and night_tags.created_at are the server's when the app writes them, as
--    nights.created_at has been since 20261222130000. Activity and "added you to a night" sort by
--    them. The app never sends them. Rows dated in the future are set to now.
-- 3. Claiming your own spot on a night (an invite link, the App Clip) no longer sends you "tagged you
--    in a night" about your own tap, as rejoining a night already didn't.
-- 4. When someone deletes their account, the invite rows they had claimed lose the keyed hash of
--    their number and end. Only the account's id was cleared: the hash stayed, and "Your people"
--    offered to send them the same, already used, link again. The row itself stays, with the name
--    the inviter typed: invite_activation_stats (20261223120000) counts it as one sent.
--
-- Re-running 20261210210002_push_webhooks.sql or 20261215171341_leave_delete_night.sql puts the old
-- push trigger (3) back. Run this one again after either.
--
-- Locks: writes to night_photos, follows, night_tags and pending_night_tags wait while this runs
-- (moments at today's size).
--
-- Test: supabase/tests/sweep_dec24.sql.

begin;
set local lock_timeout = '5s';

-- 0. Guard ------------------------------------------------------------------------------------
do $$
declare
  v_missing text;
begin
  select string_agg(x.what, ', ') into v_missing
  from (values
    ('lore_private.shared_night_role(uuid, uuid) (20261214015244)',
                                  to_regprocedure('lore_private.shared_night_role(uuid, uuid)') is not null),
    ('public.night_photos',       to_regclass('public.night_photos') is not null),
    ('public.night_tags',         to_regclass('public.night_tags') is not null),
    ('public.follows',            to_regclass('public.follows') is not null),
    ('public.pending_night_tags', to_regclass('public.pending_night_tags') is not null)
  ) as x(what, present)
  where not x.present;
  if v_missing is not null then
    raise exception 'Apply the earlier migrations first. Missing: %. Nothing was changed.', v_missing;
  end if;
end $$;


-- 1. Photos of someone no longer on the night -----------------------------------------------------
-- The night's owner, or someone tagged on it now: shared_night_contributions' own test. A yes or no
-- for policies only; lore_private isn't an API schema.
create or replace function lore_private.photo_author_on_night(p_night_id uuid, p_author uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select lore_private.shared_night_role(p_night_id, p_author) is not null;
$$;

revoke all on function lore_private.photo_author_on_night(uuid, uuid) from public, anon;
grant execute on function lore_private.photo_author_on_night(uuid, uuid) to authenticated;

drop policy if exists former_guests_hide_night_photos on public.night_photos;
create policy former_guests_hide_night_photos on public.night_photos
  as restrictive for select to authenticated
  using (user_id = (select auth.uid()) or lore_private.photo_author_on_night(night_id, user_id));

-- The files: night-photos/<who added it>/<night>/... A name of any other shape is left to the other
-- policies.
drop policy if exists lore_former_guests_hide_night_photos on storage.objects;
create policy lore_former_guests_hide_night_photos on storage.objects
  as restrictive for select to authenticated
  using (
    bucket_id <> 'night-photos'
    or (storage.foldername(name))[1] = (select auth.uid())::text
    or case
         when (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
          and (storage.foldername(name))[2] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
           then lore_private.photo_author_on_night(((storage.foldername(name))[2])::uuid,
                                                   ((storage.foldername(name))[1])::uuid)
         else true
       end
  );


-- 2. Times on follows and tags --------------------------------------------------------------------
-- Only the app's own writes: rejoin_night puts back a tag's first time, and runs as the owner.
create or replace function lore_private.created_at_guard()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_user in ('anon', 'authenticated') then
    new.created_at := case when tg_op = 'UPDATE' then old.created_at else pg_catalog.now() end;
  end if;
  return new;
end $$;

revoke all on function lore_private.created_at_guard() from public, anon, authenticated;

drop trigger if exists follows_created_at_guard on public.follows;
create trigger follows_created_at_guard before insert or update of created_at on public.follows
  for each row execute function lore_private.created_at_guard();

drop trigger if exists night_tags_created_at_guard on public.night_tags;
create trigger night_tags_created_at_guard before insert or update of created_at on public.night_tags
  for each row execute function lore_private.created_at_guard();

update public.follows set created_at = now() where created_at > now();
update public.night_tags set created_at = now() where created_at > now();


-- 3. No push about your own tap -------------------------------------------------------------------
-- As in 20261215171341_leave_delete_night.sql, and not when the person tagged is the one calling.
do $$
begin
  if exists (select 1 from pg_trigger
             where tgname = 'push_night_tags' and tgrelid = 'public.night_tags'::regclass) then
    drop trigger push_night_tags on public.night_tags;
    create trigger push_night_tags
      after insert on public.night_tags
      for each row
      when (coalesce(current_setting('lore.rejoining', true), '') <> 'on'
            and new.tagged_user_id is distinct from auth.uid())
      execute function lore_private.push_notify_webhook();
  end if;
end $$;


-- 4. Invite rows of a deleted account --------------------------------------------------------------
-- claimed_by is on delete set null, and that update runs this. Nothing else ever clears it.
create or replace function lore_private.pending_night_tags_claimer_gone()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.phone_hash := null;
  new.expires_at := least(new.expires_at, pg_catalog.now());
  return new;
end $$;

revoke all on function lore_private.pending_night_tags_claimer_gone() from public, anon, authenticated;

drop trigger if exists pending_night_tags_claimer_gone on public.pending_night_tags;
create trigger pending_night_tags_claimer_gone before update of claimed_by on public.pending_night_tags
  for each row when (old.claimed_by is not null and new.claimed_by is null)
  execute function lore_private.pending_night_tags_claimer_gone();

-- Rows left by accounts deleted before this.
update public.pending_night_tags
set phone_hash = null, expires_at = least(expires_at, now())
where claimed_at is not null and claimed_by is null
  and (phone_hash is not null or expires_at > now());


-- 5. Self-test (a failure undoes the whole file) ----------------------------------------------------
do $$
begin
  if has_function_privilege('anon', 'lore_private.photo_author_on_night(uuid, uuid)', 'EXECUTE') then
    raise exception 'Self-test: anon can call photo_author_on_night';
  end if;
  if (select count(*) from pg_policies p
      where (p.schemaname, p.tablename, p.policyname) in
              (('public', 'night_photos', 'former_guests_hide_night_photos'),
               ('storage', 'objects', 'lore_former_guests_hide_night_photos'))
        and p.permissive = 'RESTRICTIVE' and p.cmd = 'SELECT') <> 2 then
    raise exception 'Self-test: a photo policy is missing or not restrictive';
  end if;
  if exists (select 1 from public.pending_night_tags
             where claimed_at is not null and claimed_by is null and phone_hash is not null) then
    raise exception 'Self-test: a deleted account''s number hash is still kept';
  end if;
end $$;

commit;
