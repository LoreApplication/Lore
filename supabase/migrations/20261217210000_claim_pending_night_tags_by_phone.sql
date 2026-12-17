-- 20261217210000_claim_pending_night_tags_by_phone.sql
--
-- Auto-claim on join: someone added to a night by phone number on "Who was there?" gets the
-- night when they join Lore with that number, with no link needed.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as postgres, after
-- his OK. Nothing in the app or CI runs this file. Until it is applied the app gets a
-- missing-function reply from claim_pending_night_tags_by_phone and shows nothing (the claim
-- token in the invite link still works as before).
--
-- One transaction: if the guard, the create or the self-test fails, nothing changes. Safe to
-- re-run (create or replace, same grants).
--
-- Tests: supabase/tests/claim_pending_night_tags_by_phone.sql, pgTAP. Run it with pg_prove or
-- psql on a local stack or a branch DB, never live.
--
-- Why only a verified number. 20261213225931_pending_night_tags.sql deliberately did not claim
-- by number, because public.users.phone is typed at sign-up and never checked: anyone could
-- type someone else's number and collect every night that person was added to. This function
-- never reads public.users.phone. It reads auth.users.phone only when auth.users.phone_confirmed_at
-- is set, which Supabase Auth sets after the account proved the number with an SMS code (phone
-- sign-up, phone sign-in or a confirmed phone change). An account without a confirmed number
-- claims nothing here.
--
-- NOTE FOR REVIEW: as of Dec 17 no Lore account has a confirmed number (the app has no SMS
-- step: auth.users.phone_confirmed_at is null for every row on live). So this changes nothing
-- until a phone check is added to sign-up. It is safe to apply before that.
--
-- What it adds
--   * public.claim_pending_night_tags_by_phone()
--       SECURITY DEFINER, search_path = '', VOLATILE. EXECUTE for authenticated only. Needs a
--       signed-in caller. Takes nothing: the number is the caller's own confirmed one, read on
--       the server, so a caller can't ask about anyone else's number.
--       Hashes it the way the app does (lowercase hex SHA-256 of the E.164 string, "+" and
--       digits; Supabase Auth keeps the number without the "+"), and claims every pending row
--       with that phone_hash that is:
--         unclaimed (claimed_at is null), so each row is claimed once, by one person, whether
--           through its link or through this; a row its link already claimed is left alone,
--         not expired,
--         not the caller's own (the inviter's own number),
--         not across a block, either way,
--         not on a night the caller left (leave_night; rejoin_night puts them back).
--       A claim is the same as claim_pending_night_tag's: a night_tags row for the whole night,
--       tagged_by = the inviter (so the usual tag push and badge triggers fire), and the row
--       marked claimed by the caller. Rows are locked (for update skip locked), so this and a
--       link claim running at once can't both take one row.
--       Returns one row per night claimed: night_id, and night_title only when the night is
--       public and the caller may read it now (the same test claim_pending_night_tag uses).
--       Nothing else: no inviter, no names, no count of rows passed over. Rows it skips stay as
--       they were, and the caller never learns they exist. Calling it again returns nothing
--       new (everything it could claim is claimed).
--   * No table, column, grant or policy changes. pending_night_tags RLS is unchanged: the
--     claimer still can't read any row, before or after.

begin;

-- 0. Guard ------------------------------------------------------------------------
do $$
begin
  if to_regclass('public.pending_night_tags') is null then
    raise exception 'public.pending_night_tags is missing. Apply 20261213225931_pending_night_tags.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('public.claim_pending_night_tag(text)') is null then
    raise exception 'public.claim_pending_night_tag is missing. Apply 20261213225931_pending_night_tags.sql first. Nothing was changed.';
  end if;
  if to_regclass('lore_private.night_leaves') is null then
    raise exception 'lore_private.night_leaves is missing. Apply 20261215171341_leave_delete_night.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing. Apply 20261208091000_report_block.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('public.can_see_night(uuid)') is null
     or to_regprocedure('public.friend_profiles_can_view(uuid)') is null then
    raise exception 'public.can_see_night or public.friend_profiles_can_view is missing. Nothing was changed.';
  end if;
  if not exists (select 1 from pg_attribute a
                 where a.attrelid = 'auth.users'::regclass and a.attname = 'phone_confirmed_at'
                   and a.attnum > 0 and not a.attisdropped) then
    raise exception 'auth.users.phone_confirmed_at is missing. Nothing was changed.';
  end if;
end $$;


-- 1. claim_pending_night_tags_by_phone ----------------------------------------------
create or replace function public.claim_pending_night_tags_by_phone()
returns table (night_id uuid, night_title text)
language plpgsql
volatile
security definer
set search_path = ''
as $function$
#variable_conflict use_column
declare
  v_uid uuid := auth.uid();
  v_phone text;
  v_digits text;
  v_hash text;
  v_row record;
  v_title text;
  v_owner uuid;
  v_public boolean;
  v_done uuid[] := '{}';
begin
  if v_uid is null then
    raise exception 'Sign in to claim nights.' using errcode = '42501';
  end if;

  -- Only a number this account proved it owns. The profile's phone column is never read:
  -- it is typed at sign-up and never checked.
  select u.phone into v_phone
  from auth.users u
  where u.id = v_uid
    and u.phone_confirmed_at is not null;

  v_digits := pg_catalog.regexp_replace(coalesce(v_phone, ''), '[^0-9]', '', 'g');
  -- E.164: at most 15 digits; under 8 is too short to be real (PhoneNumber.e164 in the app).
  if pg_catalog.length(v_digits) not between 8 and 15 then
    return;
  end if;

  -- The app's PhoneHash: lowercase hex SHA-256 of "+" and the digits.
  v_hash := pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to('+' || v_digits, 'UTF8')), 'hex');

  for v_row in
    select p.id, p.night_id, p.inviter_id
    from public.pending_night_tags p
    where p.phone_hash = v_hash
      and p.claimed_at is null
      and p.expires_at > pg_catalog.now()
      and p.inviter_id <> v_uid
    order by p.created_at, p.id
    limit 200
    -- A row a link claim (or another call) holds right now is left to it.
    for update of p skip locked
  loop
    -- A block either way, or a night they left: passed over, and the row stays as it was.
    continue when lore_private.block_between(v_row.inviter_id, v_uid);
    continue when exists (select 1 from lore_private.night_leaves l
                          where l.night_id = v_row.night_id and l.user_id = v_uid);

    -- The same tag the night's owner would have made: the whole night, tagged by them.
    insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id)
    values (v_row.night_id, v_uid, v_row.inviter_id, null)
    on conflict on constraint night_tags_one_per_person do nothing;

    update public.pending_night_tags p
    set claimed_by = v_uid, claimed_at = pg_catalog.now()
    where p.id = v_row.id;

    -- One answer per night, even if the inviter added this number to it twice.
    continue when v_row.night_id = any (v_done);
    v_done := v_done || v_row.night_id;

    select n.title, n.user_id, (n.visibility = 'public') into v_title, v_owner, v_public
    from public.nights n
    where n.id = v_row.night_id;

    night_id := v_row.night_id;
    -- The title only if this caller may read the night now (claim_pending_night_tag's test).
    night_title := case when v_public and public.friend_profiles_can_view(v_owner)
                             and public.can_see_night(v_row.night_id)
                        then v_title else null end;
    return next;
  end loop;
end
$function$;

revoke all on function public.claim_pending_night_tags_by_phone() from public, anon;
grant execute on function public.claim_pending_night_tags_by_phone() to authenticated;


-- 2. Self-test (writes nothing; a failure undoes the whole file) ----------------------
do $$
declare
  v_fn oid := to_regprocedure('public.claim_pending_night_tags_by_phone()')::oid;
begin
  if v_fn is null then
    raise exception 'Self-test: public.claim_pending_night_tags_by_phone() is missing';
  end if;
  if not (select p.prosecdef from pg_proc p where p.oid = v_fn) then
    raise exception 'Self-test: claim_pending_night_tags_by_phone should be SECURITY DEFINER';
  end if;
  if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                 where p.oid = v_fn and c.setting in ('search_path=""', 'search_path=')) then
    raise exception 'Self-test: claim_pending_night_tags_by_phone search_path should be empty ('''')';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE')
     or not has_function_privilege('authenticated', v_fn, 'EXECUTE') then
    raise exception 'Self-test: claim_pending_night_tags_by_phone grants are wrong (authenticated, never anon)';
  end if;
  if exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
             where p.oid = v_fn and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
    raise exception 'Self-test: PUBLIC can execute claim_pending_night_tags_by_phone';
  end if;
  -- It must never read the unverified profile number.
  if (select p.prosrc ~ 'public\.users' from pg_proc p where p.oid = v_fn) then
    raise exception 'Self-test: claim_pending_night_tags_by_phone must not read public.users';
  end if;
  -- Hashes the way the app does (the same vector as LoreAppTests and pending_night_tags.sql).
  if pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to('+15552010001', 'UTF8')), 'hex')
     <> '74be353cde383ad65d836254153b9d25613fb7fbf989d172a643ce170e44791d' then
    raise exception 'Self-test: the phone hash does not match the app''s';
  end if;
end $$;

-- PostgREST picks up the new function on its next schema reload.
notify pgrst, 'reload schema';

commit;
