-- 20261212190000_pending_night_tags.sql
--
-- Pending night tags: someone who isn't on Lore yet, added to a night on
-- "Who was there?", gets that night once they join, through a claim token in
-- their invite link.
--
-- NOT APPLIED. Ben applies migrations by hand in the Supabase SQL editor, as
-- postgres, after his OK. Nothing in the app or CI runs this file. Until it is
-- applied the app falls back to what it does today: the person's name goes in
-- the night's typed "with" text and the invite link carries no token
-- (SupabaseAPI.createPendingNightTag gets PGRST205, claimPendingNightTag gets
-- Err.isMissingFunction and keeps the token for a later try).
--
-- One transaction: if the guard, any create or the self-test fails, nothing
-- changes. Safe to re-run (if not exists / create or replace / drop policy if
-- exists by exact name, same grants).
--
-- Tests: supabase/tests/pending_night_tags.sql, pgTAP. Run it with pg_prove or
-- psql on a local stack or a branch DB, never live.
--
-- Why a token and not the phone number. Phone numbers on profiles are not
-- verified: anyone can type anyone's number into their profile. Claiming by
-- number would let a stranger collect every night their target was added to.
-- So the night goes to whoever opens the invite link (a 128-bit random token,
-- one per person added) and signs in. The phone number is kept only as a
-- SHA-256 hash (of the E.164 form, made on the phone; the raw number never
-- reaches the server) and is not used to claim anything.
--
-- What it adds
--   * public.pending_night_tags
--       id           uuid, primary key
--       night_id     the night, on delete cascade
--       inviter_id   default auth.uid(); the night's owner (RLS checks it)
--       display_name the name the inviter typed, 1-80 characters
--       phone_hash   nullable; 64 lowercase hex characters (sha256 of E.164)
--       token        default 32 lowercase hex characters from
--                    extensions.gen_random_bytes(16) (128 bits); unique;
--                    url-safe as it is
--       created_at, expires_at (default now() + 30 days)
--       claimed_by   on delete set null; claimed_at (set together by the RPC;
--                    claimed_at stays if the claimer's account is deleted)
--   * Grants: authenticated may SELECT and DELETE, and INSERT only night_id,
--     display_name and phone_hash. So the app can never choose a token, an
--     inviter, an expiry or a claim: those come from the defaults and the RPC.
--     No UPDATE for anyone but service_role. Never anon.
--   * RLS: the inviter inserts rows for their own nights only, and selects and
--     deletes their own rows only. Nobody else reads a row, the claimer
--     included (the RPC reads it for them).
--   * A cap of 50 rows per night (lore_private.pending_night_tags_cap), so one
--     account can't fill the table.
--   * public.claim_pending_night_tag(token text)
--       SECURITY DEFINER, search_path = '', VOLATILE. EXECUTE for authenticated
--       only. Needs a signed-in caller. Returns one row:
--         status       'claimed' | 'expired' | 'own' | 'invalid'
--         night_id     the night, when claimed
--         night_title  its title, when claimed and the night is public
--       'claimed': the caller is now tagged on the night (a normal
--         night_tags row, tagged_by = the inviter, whole night), and the row
--         is marked claimed by them. Calling it again with the same token
--         returns 'claimed' again and writes nothing (so a tag the inviter has
--         since removed is not put back).
--       'invalid': no such token, claimed by someone else, or a block between
--         the inviter and the caller in either direction. The three read the
--         same, so a caller can't learn about a block or someone else's claim.
--         Nothing is written.
--       'expired': past expires_at. Nothing is written.
--       'own': the inviter opened their own link. Nothing is written.
--
-- Notes for review
--   * The block trigger on night_tags (blocks_no_tag) skips its check when
--     tagged_by isn't the caller, which is the case here, so this function
--     checks lore_private.block_between itself before it writes.
--   * A private ("Only me") night is still claimed: the tag exists, and the
--     night shows up for the claimer if the owner makes it public. Its title
--     is not returned.
--   * The token is a bearer secret: whoever has the link can claim it once.
--     The inviter can remove a wrong tag as they can any tag.
--   * The night's typed "with" text isn't changed: it may still name the
--     person after they are tagged.
--   * Inserting the tag fires the existing push and badge triggers as any tag
--     does.

begin;

-- 0. Guard ------------------------------------------------------------------------
do $$
begin
  if to_regclass('public.nights') is null or to_regclass('public.night_tags') is null then
    raise exception 'public.nights or public.night_tags is missing; pending_night_tags expects every earlier file in supabase/migrations applied. Nothing was changed.';
  end if;
  if not exists (select 1 from pg_attribute a
                 where a.attrelid = 'public.nights'::regclass and a.attname = 'visibility'
                   and a.attnum > 0 and not a.attisdropped) then
    raise exception 'public.nights.visibility is missing. Apply 20261209214700_private_nights.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing. Apply 20261208091000_report_block.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('public.night_tags_caller_owns_night(uuid, uuid)') is null then
    raise exception 'public.night_tags_caller_owns_night is missing. Apply 20261208060000_night_tags.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('extensions.gen_random_bytes(integer)') is null then
    raise exception 'extensions.gen_random_bytes (pgcrypto) is missing. Nothing was changed.';
  end if;
  if not exists (select 1 from pg_constraint
                 where conrelid = 'public.night_tags'::regclass and conname = 'night_tags_one_per_person') then
    raise exception 'night_tags_one_per_person is missing on public.night_tags. Nothing was changed.';
  end if;
end $$;


-- 1. The table --------------------------------------------------------------------
create table if not exists public.pending_night_tags (
  id uuid primary key default gen_random_uuid(),
  night_id uuid not null,
  inviter_id uuid not null default auth.uid(),
  display_name text not null,
  phone_hash text null,
  token text not null default encode(extensions.gen_random_bytes(16), 'hex'),
  created_at timestamptz not null default now(),
  claimed_by uuid null,
  claimed_at timestamptz null,
  expires_at timestamptz not null default (now() + interval '30 days'),
  constraint pending_night_tags_night_id_fkey
    foreign key (night_id) references public.nights (id) on delete cascade,
  constraint pending_night_tags_inviter_id_fkey
    foreign key (inviter_id) references public.users (id) on delete cascade,
  constraint pending_night_tags_claimed_by_fkey
    foreign key (claimed_by) references public.users (id) on delete set null,
  constraint pending_night_tags_token_key unique (token),
  constraint pending_night_tags_token_format check (token ~ '^[0-9a-f]{32}$'),
  constraint pending_night_tags_display_name_length
    check (char_length(btrim(display_name)) between 1 and 80),
  constraint pending_night_tags_phone_hash_format
    check (phone_hash is null or phone_hash ~ '^[0-9a-f]{64}$')
);

-- Lookups by token use the unique constraint's index. One index per foreign key.
create index if not exists pending_night_tags_night_id_idx on public.pending_night_tags (night_id);
create index if not exists pending_night_tags_inviter_id_idx on public.pending_night_tags (inviter_id);
create index if not exists pending_night_tags_claimed_by_idx on public.pending_night_tags (claimed_by);

-- New tables aren't granted to authenticated by default in this project; these
-- are the only grants. Column-level INSERT keeps token, inviter_id, expires_at
-- and the claim columns on their defaults. Never anon.
revoke all on table public.pending_night_tags from public, anon, authenticated;
grant select, delete on table public.pending_night_tags to authenticated;
grant insert (night_id, display_name, phone_hash) on table public.pending_night_tags to authenticated;
grant all on table public.pending_night_tags to service_role;

alter table public.pending_night_tags enable row level security;

drop policy if exists pending_night_tags_insert on public.pending_night_tags;
create policy pending_night_tags_insert on public.pending_night_tags
  for insert to authenticated
  with check (
    inviter_id = (select auth.uid())
    and public.night_tags_caller_owns_night(night_id, null)
  );

drop policy if exists pending_night_tags_select on public.pending_night_tags;
create policy pending_night_tags_select on public.pending_night_tags
  for select to authenticated
  using (inviter_id = (select auth.uid()));

drop policy if exists pending_night_tags_delete on public.pending_night_tags;
create policy pending_night_tags_delete on public.pending_night_tags
  for delete to authenticated
  using (inviter_id = (select auth.uid()));


-- 2. At most 50 per night ---------------------------------------------------------
create or replace function lore_private.pending_night_tags_cap()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- One night at a time, so two inserts can't both pass the count.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext('pending_night_tags:' || new.night_id::text));
  if (select pg_catalog.count(*) from public.pending_night_tags p where p.night_id = new.night_id) >= 50 then
    raise exception 'This night already has 50 people waiting to join.' using errcode = '54000';
  end if;
  return new;
end $$;

revoke all on function lore_private.pending_night_tags_cap() from public, anon, authenticated;

drop trigger if exists pending_night_tags_cap on public.pending_night_tags;
create trigger pending_night_tags_cap
  before insert on public.pending_night_tags
  for each row execute function lore_private.pending_night_tags_cap();


-- 3. claim_pending_night_tag ------------------------------------------------------
create or replace function public.claim_pending_night_tag(token text)
returns table (status text, night_id uuid, night_title text)
language plpgsql
volatile
security definer
set search_path = ''
as $function$
#variable_conflict use_column
declare
  v_uid uuid := auth.uid();
  v_token text := pg_catalog.lower(pg_catalog.btrim(coalesce(claim_pending_night_tag.token, '')));
  v_row public.pending_night_tags%rowtype;
  v_title text;
  v_owner uuid;
  v_public boolean;
  v_show boolean := false;
begin
  if v_uid is null then
    raise exception 'Sign in to claim this night.' using errcode = '42501';
  end if;

  if v_token !~ '^[0-9a-f]{32}$' then
    return query select 'invalid'::text, null::uuid, null::text;
    return;
  end if;

  -- Locked, so two claims of one token can't both win.
  select p.* into v_row
  from public.pending_night_tags p
  where p.token = v_token
  for update;

  if not found then
    return query select 'invalid'::text, null::uuid, null::text;
    return;
  end if;

  -- A block either way reads as an unknown token, whatever the token's state: checked
  -- before the claimed branch, so a claimer the inviter later blocks can't keep
  -- re-reading the night through the old link. The token stays as it was.
  if lore_private.block_between(v_row.inviter_id, v_uid) then
    return query select 'invalid'::text, null::uuid, null::text;
    return;
  end if;

  select n.title, n.user_id, (n.visibility = 'public') into v_title, v_owner, v_public
  from public.nights n
  where n.id = v_row.night_id;

  -- Already claimed. By the caller: the same answer again, nothing written.
  -- By anyone else: the same answer as an unknown token.
  if v_row.claimed_at is not null then
    if v_row.claimed_by = v_uid then
      -- The title only if this caller may read the night today (a removed tag or a
      -- private account closes it), the same test the night's own policies use.
      v_show := v_public and public.friend_profiles_can_view(v_owner)
                and public.can_see_night(v_row.night_id);
      return query select 'claimed'::text, v_row.night_id,
                          case when v_show then v_title else null end;
    else
      return query select 'invalid'::text, null::uuid, null::text;
    end if;
    return;
  end if;

  if v_row.inviter_id = v_uid then
    return query select 'own'::text, null::uuid, null::text;
    return;
  end if;

  if v_row.expires_at <= pg_catalog.now() then
    return query select 'expired'::text, null::uuid, null::text;
    return;
  end if;

  -- The same tag the night's owner would have made: the whole night, tagged by them.
  insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id)
  values (v_row.night_id, v_uid, v_row.inviter_id, null)
  on conflict on constraint night_tags_one_per_person do nothing;

  update public.pending_night_tags p
  set claimed_by = v_uid, claimed_at = pg_catalog.now()
  where p.id = v_row.id;

  v_show := v_public and public.friend_profiles_can_view(v_owner)
            and public.can_see_night(v_row.night_id);
  return query select 'claimed'::text, v_row.night_id,
                      case when v_show then v_title else null end;
end
$function$;

revoke all on function public.claim_pending_night_tag(text) from public, anon;
grant execute on function public.claim_pending_night_tag(text) to authenticated;


-- 4. Self-test (writes nothing; a failure undoes the whole file) ----------------------
do $$
declare
  v_fn oid := to_regprocedure('public.claim_pending_night_tag(text)')::oid;
  v_tbl oid := to_regclass('public.pending_night_tags')::oid;
begin
  if v_fn is null then
    raise exception 'Self-test: public.claim_pending_night_tag(text) is missing';
  end if;
  if not (select p.prosecdef from pg_proc p where p.oid = v_fn) then
    raise exception 'Self-test: claim_pending_night_tag should be SECURITY DEFINER';
  end if;
  if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                 where p.oid = v_fn and c.setting in ('search_path=""', 'search_path=')) then
    raise exception 'Self-test: claim_pending_night_tag search_path should be empty ('''')';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE')
     or not has_function_privilege('authenticated', v_fn, 'EXECUTE') then
    raise exception 'Self-test: claim_pending_night_tag grants are wrong (authenticated, never anon)';
  end if;
  if exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
             where p.oid = v_fn and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
    raise exception 'Self-test: PUBLIC can execute claim_pending_night_tag';
  end if;
  if not (select c.relrowsecurity from pg_class c where c.oid = v_tbl) then
    raise exception 'Self-test: RLS is off on pending_night_tags';
  end if;
  if has_table_privilege('anon', v_tbl, 'SELECT') or has_table_privilege('anon', v_tbl, 'INSERT')
     or has_table_privilege('authenticated', v_tbl, 'UPDATE')
     or has_column_privilege('authenticated', v_tbl, 'token', 'INSERT')
     or has_column_privilege('authenticated', v_tbl, 'inviter_id', 'INSERT')
     or has_column_privilege('authenticated', v_tbl, 'expires_at', 'INSERT')
     or has_column_privilege('authenticated', v_tbl, 'claimed_by', 'INSERT')
     or not has_column_privilege('authenticated', v_tbl, 'display_name', 'INSERT') then
    raise exception 'Self-test: pending_night_tags grants are wrong';
  end if;
  if (select count(*) from pg_policies where schemaname = 'public' and tablename = 'pending_night_tags') <> 3 then
    raise exception 'Self-test: pending_night_tags should have exactly 3 policies';
  end if;
  -- The default token is 32 hex characters.
  if encode(extensions.gen_random_bytes(16), 'hex') !~ '^[0-9a-f]{32}$' then
    raise exception 'Self-test: the token default does not give 32 hex characters';
  end if;
end $$;

-- PostgREST picks up the new table and function on its next schema reload.
notify pgrst, 'reload schema';

commit;
