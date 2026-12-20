-- 20261219200100_night_asks.sql (was 20261219200000; renamed in Launch 1.1 so it no longer shares a version with 20261219200000_hall_of_fame_reactions.sql)
--
-- The invite loop's claim rules (Noah, Dec 19): the share link carries the night, and anyone
-- who opened the owner's own share link can ask to be added, once per night. Nothing about
-- them shows on the night, in anyone's takes or on the People web until the owner taps Add.
-- The owner gets one quiet Activity row with Add and Ignore; Ignore is silent and the asker is
-- never told. Asks expire after 7 days. People the owner tagged claim their spot as before
-- (a normal tag, claim_pending_night_tag, claim_pending_night_tags_by_phone); nothing here
-- changes that.
--
-- NOT APPLIED. Needs Ben/Noah to apply, by hand in the Supabase SQL editor, as postgres. Nothing
-- in the app or CI runs this file against live. Until it is applied the app falls back:
--   * night_share_token is missing, so the shared link carries the night and the invite code
--     but no share token (`s`), and nobody can ask;
--   * my_night_asks is missing, so Activity shows no ask rows.
--
-- One transaction: if the guard, any create or the self-test fails, nothing changes. Safe to
-- re-run (if not exists / create or replace, same grants).
--
-- Tests: supabase/tests/night_asks.sql, pgTAP (CI "DB tests" runs it on a throwaway local
-- database, never live).
--
-- New data type (privacy policy and App Store labels): "asked to be added to a night" requests:
-- who asked, which night, when, from which kind of share (story, Messages, link) and the
-- owner's answer. Kept until the night or either account is deleted, so a person can ask only
-- once per night; only the owner ever sees an ask, and only for 7 days.
--
-- What it adds
--   * public.night_share_links: one share token per (night, where it was shared). 32 hex
--     characters (128 bits) from gen_random_bytes, unique, 30 days from the latest share.
--     No grants to anon or authenticated, RLS on with no policies: only the functions below
--     read or write it.
--   * public.night_asks: one row per (night, asker), ever. status pending | added | ignored.
--     No grants to anon or authenticated, RLS on with no policies.
--   * public.night_share_token(p_night_id uuid, p_via text) returns text
--       The owner's token for a public night of theirs, made on first use and kept 30 days
--       from the latest share. Null for a private night or anyone else's night.
--   * public.ask_to_join_night(p_token text) returns table (status text, night_id uuid)
--       'asked'     the ask was made, or had been before (the same answer, whatever the owner
--                   did, so an Ignore is never told; nothing new is written)
--       'on_night'  the caller is tagged on the night already (night_id is returned)
--       'own'       the owner opened their own link
--       'expired'   the link is past its 30 days
--       'invalid'   unknown token, a block either way, or the night is private or gone. All
--                   read the same, so nobody learns about a block.
--   * public.my_night_asks() returns the caller's pending asks from the last 7 days, newest
--     first (at most 50), with the asker's name and avatar and the night's title. Never an
--     asker who is blocked either way or already tagged.
--   * public.answer_night_ask(p_ask_id uuid, p_add boolean) returns text
--       'added'    the asker is tagged on the whole night by the owner (the usual tag push
--                  goes out, as for any tag)
--       'ignored'  marked ignored; nothing is sent to anyone
--       'gone'     not the caller's, expired, answered already, or a block. Nothing written.
--   All four: SECURITY DEFINER, search_path = '', EXECUTE for authenticated only.
--
-- Notes for review
--   * Asks write nothing to night_tags, nights or people tables until Add, so the night page,
--     everyone's takes and the People web never see an asker who wasn't added.
--   * There is no push for an ask: it is one Activity row (docs/emotion-guardrails.md, at most
--     one push a day).
--   * A night made private after it was shared refuses asks ('invalid').
--   * Someone who left the night (leave_delete_night) can ask, but Add can't put them back
--     (left_no_tag drops the tag); answer_night_ask then says 'gone' and marks it ignored.

begin;

-- 0. Guard ------------------------------------------------------------------------
do $$
begin
  if to_regclass('public.nights') is null or to_regclass('public.night_tags') is null
     or to_regclass('public.users') is null then
    raise exception 'public.nights, public.night_tags or public.users is missing; night_asks expects every earlier file in supabase/migrations applied. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is null then
    raise exception 'lore_private.block_between is missing. Apply 20261208091000_report_block.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('extensions.gen_random_bytes(integer)') is null then
    raise exception 'extensions.gen_random_bytes (pgcrypto) is missing. Nothing was changed.';
  end if;
  if not exists (select 1 from pg_constraint
                 where conrelid = 'public.night_tags'::regclass and conname = 'night_tags_one_per_person') then
    raise exception 'night_tags_one_per_person is missing on public.night_tags. Nothing was changed.';
  end if;
end $$;


-- 1. Share links ------------------------------------------------------------------
create table if not exists public.night_share_links (
  id uuid primary key default gen_random_uuid(),
  night_id uuid not null,
  owner_id uuid not null,
  via text not null,
  token text not null default encode(extensions.gen_random_bytes(16), 'hex'),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '30 days'),
  constraint night_share_links_night_id_fkey
    foreign key (night_id) references public.nights (id) on delete cascade,
  constraint night_share_links_owner_id_fkey
    foreign key (owner_id) references public.users (id) on delete cascade,
  constraint night_share_links_via check (via in ('story', 'messages', 'link')),
  constraint night_share_links_token_key unique (token),
  constraint night_share_links_token_format check (token ~ '^[0-9a-f]{32}$'),
  constraint night_share_links_one_per_via unique (night_id, via)
);

create index if not exists night_share_links_owner_id_idx on public.night_share_links (owner_id);

revoke all on table public.night_share_links from public, anon, authenticated;
grant all on table public.night_share_links to service_role;
alter table public.night_share_links enable row level security;


-- 2. Asks -------------------------------------------------------------------------
create table if not exists public.night_asks (
  id uuid primary key default gen_random_uuid(),
  night_id uuid not null,
  owner_id uuid not null,
  asker_id uuid not null,
  share_link_id uuid null,
  via text null,
  status text not null default 'pending',
  created_at timestamptz not null default now(),
  answered_at timestamptz null,
  constraint night_asks_night_id_fkey
    foreign key (night_id) references public.nights (id) on delete cascade,
  constraint night_asks_owner_id_fkey
    foreign key (owner_id) references public.users (id) on delete cascade,
  constraint night_asks_asker_id_fkey
    foreign key (asker_id) references public.users (id) on delete cascade,
  constraint night_asks_share_link_id_fkey
    foreign key (share_link_id) references public.night_share_links (id) on delete set null,
  constraint night_asks_via check (via is null or via in ('story', 'messages', 'link')),
  constraint night_asks_status check (status in ('pending', 'added', 'ignored')),
  constraint night_asks_not_owner check (asker_id <> owner_id),
  -- Once per night, ever: an ignored ask is never re-asked.
  constraint night_asks_once_per_night unique (night_id, asker_id)
);

create index if not exists night_asks_owner_inbox_idx on public.night_asks (owner_id, status, created_at desc);
create index if not exists night_asks_asker_id_idx on public.night_asks (asker_id);
create index if not exists night_asks_share_link_id_idx on public.night_asks (share_link_id);

revoke all on table public.night_asks from public, anon, authenticated;
grant all on table public.night_asks to service_role;
alter table public.night_asks enable row level security;


-- 3. night_share_token ---------------------------------------------------------------
create or replace function public.night_share_token(p_night_id uuid, p_via text)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_via text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_via, '')));
  v_token text;
begin
  if v_uid is null then
    raise exception 'Sign in to share this night.' using errcode = '42501';
  end if;
  if v_via not in ('story', 'messages', 'link') then
    raise exception 'Unknown share kind.' using errcode = '22023';
  end if;
  -- Only the owner, and only a public night: a private night has no link to carry.
  if not exists (select 1 from public.nights n
                 where n.id = p_night_id and n.user_id = v_uid and n.visibility = 'public') then
    return null;
  end if;

  insert into public.night_share_links as l (night_id, owner_id, via)
  values (p_night_id, v_uid, v_via)
  on conflict on constraint night_share_links_one_per_via
  do update set expires_at = pg_catalog.now() + interval '30 days'
  returning l.token into v_token;

  return v_token;
end
$function$;

revoke all on function public.night_share_token(uuid, text) from public, anon;
grant execute on function public.night_share_token(uuid, text) to authenticated;


-- 4. ask_to_join_night -------------------------------------------------------------------
create or replace function public.ask_to_join_night(p_token text)
returns table (status text, night_id uuid)
language plpgsql
volatile
security definer
set search_path = ''
as $function$
#variable_conflict use_column
declare
  v_uid uuid := auth.uid();
  v_token text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_token, '')));
  v_link public.night_share_links%rowtype;
  v_owner uuid;
  v_visibility text;
begin
  if v_uid is null then
    raise exception 'Sign in to ask.' using errcode = '42501';
  end if;

  if v_token !~ '^[0-9a-f]{32}$' then
    return query select 'invalid'::text, null::uuid;
    return;
  end if;

  select l.* into v_link from public.night_share_links l where l.token = v_token;
  if not found then
    return query select 'invalid'::text, null::uuid;
    return;
  end if;

  select n.user_id, n.visibility into v_owner, v_visibility
  from public.nights n where n.id = v_link.night_id;
  if not found or v_owner <> v_link.owner_id
     or lore_private.block_between(v_link.owner_id, v_uid)
     or v_visibility is distinct from 'public' then
    return query select 'invalid'::text, null::uuid;
    return;
  end if;

  if v_link.owner_id = v_uid then
    return query select 'own'::text, null::uuid;
    return;
  end if;

  -- Tagged already (or claimed their spot): it's theirs.
  if exists (select 1 from public.night_tags t
             where t.night_id = v_link.night_id and t.tagged_user_id = v_uid) then
    return query select 'on_night'::text, v_link.night_id;
    return;
  end if;

  -- Once per night: the same answer as the first time, whatever the owner did.
  if exists (select 1 from public.night_asks a
             where a.night_id = v_link.night_id and a.asker_id = v_uid) then
    return query select 'asked'::text, null::uuid;
    return;
  end if;

  if v_link.expires_at <= pg_catalog.now() then
    return query select 'expired'::text, null::uuid;
    return;
  end if;

  insert into public.night_asks (night_id, owner_id, asker_id, share_link_id, via)
  values (v_link.night_id, v_link.owner_id, v_uid, v_link.id, v_link.via)
  on conflict on constraint night_asks_once_per_night do nothing;

  return query select 'asked'::text, null::uuid;
end
$function$;

revoke all on function public.ask_to_join_night(text) from public, anon;
grant execute on function public.ask_to_join_night(text) to authenticated;


-- 5. my_night_asks -----------------------------------------------------------------------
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
    and not lore_private.block_between(a.owner_id, a.asker_id)
    and not exists (select 1 from public.night_tags t
                    where t.night_id = a.night_id and t.tagged_user_id = a.asker_id)
  order by a.created_at desc, a.id desc
  limit 50;
$function$;

revoke all on function public.my_night_asks() from public, anon;
grant execute on function public.my_night_asks() to authenticated;


-- 6. answer_night_ask --------------------------------------------------------------------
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
     or not exists (select 1 from public.nights n where n.id = v_ask.night_id and n.user_id = v_uid) then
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


-- 7. Self-test (writes nothing; a failure undoes the whole file) -------------------------
do $$
declare
  f text;
  v_fn oid;
begin
  foreach f in array array['public.night_share_token(uuid, text)', 'public.ask_to_join_night(text)',
                           'public.my_night_asks()', 'public.answer_night_ask(uuid, boolean)'] loop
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
  end loop;
  foreach f in array array['public.night_share_links', 'public.night_asks'] loop
    if not (select c.relrowsecurity from pg_class c where c.oid = to_regclass(f)) then
      raise exception 'Self-test: RLS is off on %', f;
    end if;
    if has_table_privilege('anon', f, 'SELECT') or has_table_privilege('authenticated', f, 'SELECT')
       or has_table_privilege('authenticated', f, 'INSERT') or has_table_privilege('authenticated', f, 'UPDATE')
       or has_table_privilege('authenticated', f, 'DELETE') then
      raise exception 'Self-test: % should have no grants for anon or authenticated', f;
    end if;
  end loop;
end $$;

notify pgrst, 'reload schema';

commit;
