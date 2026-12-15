-- supabase/ci/bootstrap_schema.sql
--
-- CI ONLY. Creates the pre-migration baseline that supabase/migrations/*.sql
-- assume, so every migration (in the order live applied them, see
-- supabase/ci/prepare.sh) can apply to an empty Supabase local Postgres, and
-- supabase/tests/*.sql (pgTAP) can then run. Used by
-- .github/workflows/db-tests.yml.
--
-- NOT a dump of production. Hand-reconstructed from the migrations, the pgTAP
-- tests, the app code and the docs. NEVER apply this to the live project
-- (uuvmkntzriiwnrqbjdtg): those tables already exist there with real data.
-- Replace this file with a real schema-only dump of the pre-migration baseline
-- (`supabase db dump --schema public` of the six tables, taken before
-- 20261208033000) as soon as one is available.
--
-- Why it exists: public.users, nights, stops, night_photos, invites and
-- follows were created in the Supabase dashboard before migrations existed.
-- No file in the repo has a CREATE TABLE for them, so
-- 20261208033000_night_photos_stop_id.sql (the first migration) fails on an
-- empty database.
--
-- Rules followed
--   * Only what existed before the first migration. Columns, constraints,
--     indexes, policies and functions that a migration adds are left out so
--     that migration adds them itself. Left out on purpose:
--       nights.bucket, rank_index (20261208043000), tagged_from_night_id
--       (20261209143834), visibility (20261210205340), cover_photo_id
--       (20261213225937); stops.bucket, category_rank (20261208043000),
--       latitude, longitude (20261208070000); night_photos.stop_id
--       (20261208033000); users.is_private (20261208120000); every index
--       from 20261208210000; users_require_invite() and its trigger
--       (20261208050000 section 8); every RLS policy and grant.
--   * RLS is NOT enabled here. 20261208043000, 20261208033000 and
--     20261208050000 enable it. FORCE ROW LEVEL SECURITY stays off
--     (20261208050000 refuses to run if it is on).
--   * Grants are left at Supabase's defaults; 20261208050000 section 3
--     revokes and re-grants them.
--   * Run as postgres (the role `supabase db` uses), so postgres owns the
--     tables: 20261208050000, 20261208091000, 20261208120000 and later files
--     check the runner owns them or has BYPASSRLS.
--   * Nothing is created on auth.users. There is no handle_new_user-style
--     trigger: the app inserts public.users itself after redeem_invite()
--     (20261208050000 sections 7-8), and the tests insert auth.users and
--     public.users rows themselves.
--
-- Objects and evidence
--   public.users
--     id uuid pk -> auth.users(id) on delete cascade
--         (uuid checked in 20261208090000/091000/120000 preconditions;
--          delete_my_account deletes it before auth.users)
--     username text not null unique
--         (20261208050000 grants insert(id, username, phone, invite_code);
--          username_is_available; compare_night returns it as text;
--          public_profile_rows() copies its type)
--     display_name, bio, avatar_url text
--         (20261208050000 grant update(display_name, bio, taste_tags,
--          avatar_url); friend_profile() casts them ::text)
--     taste_tags text[] (friend_profile(): coalesce(to_jsonb(taste_tags),
--         '[]'::jsonb); app sends [String])
--     phone text (match_contacts: u.phone = text input)
--     invite_code text unique (code_is_valid, users_require_invite,
--         20261208213500_rotate_short_invite_codes)
--     created_at timestamptz default now()
--   public.invites
--     id uuid pk default gen_random_uuid() (tests insert id)
--     inviter_id uuid null -> public.users on delete set null
--         (docs/db-review-2026-12-09.md: "inviter FK is SET NULL")
--     invitee_id uuid not null, constraint invites_invitee_id_fkey ->
--         public.users on delete cascade (20261208045900 drops this exact
--         name and re-points it at auth.users)
--     code_used text (redeem_invite inserts it)
--     created_at timestamptz default now()
--   public.follows
--     follower_id uuid, constraint follows_follower_id_fkey -> public.users
--         on delete cascade (20261208045900 drops/re-adds this exact name)
--     following_id uuid, constraint follows_following_id_fkey ->
--         public.users on delete cascade
--     primary key (follower_id, following_id) (redeem_invite handles
--         unique_violation; friend_profiles uses on conflict do nothing)
--     created_at timestamptz default now()
--   public.nights
--     id uuid pk default gen_random_uuid()
--     user_id uuid not null, nights_user_id_fkey -> public.users on delete
--         cascade (the app embeds users(username) from nights)
--     title text, person text, date text ("nights.date is free text",
--         20261209191952 lore_private.safe_date),
--     score double precision (20261213235415 ranked_feed returns it uncast
--         as double precision; no migration adds it), card_url text
--         (20261213225937 header lists live columns "..., card_url, ...";
--          20261210222513 "it writes a public URL to nights.card_url")
--     created_at timestamptz not null default now() (badge_metrics,
--         compare_night order by n.created_at)
--   public.stops
--     id uuid pk default gen_random_uuid()
--     night_id uuid not null, stops_night_id_fkey -> nights on delete cascade
--     name, category, subtype, area text; highlight boolean default false;
--     sort_order integer; time_minutes integer
--         (20261208050100 grant update(name, category, subtype, area,
--          highlight, sort_order, time_minutes, ...); add_stop_with_rank
--          types its arguments from these columns with %type and checks all
--          13 columns exist)
--     no created_at (20261214015225 adds it: "live stops has no created_at")
--   public.night_photos
--     id uuid pk default gen_random_uuid(), created_at timestamptz default
--         now() (20261213225937 header: "id (pk), night_id -> nights ON
--         DELETE CASCADE, user_id, url, created_at")
--     night_id uuid not null, night_photos_night_id_fkey -> nights on delete
--         cascade (20261212170045 self-test requires the cascade)
--     user_id uuid not null -> public.users on delete cascade
--     url text not null (20261212170045 guard checks url exists)
--   storage.buckets rows avatars, night-photos, night-cards (all public)
--     (20261209040000 updates their limits; 20261210222513 says night-photos
--      and night-cards are still public; 20261209080000 says avatars and
--      share cards stay public; delete_my_account/list_my_account_files
--      name all three)

begin;

-- public.users ----------------------------------------------------------------
create table if not exists public.users (
  id           uuid primary key,
  username     text not null,
  display_name text,
  phone        text,
  invite_code  text,
  bio          text,
  taste_tags   text[],
  avatar_url   text,
  created_at   timestamptz not null default now(),
  constraint users_id_fkey
    foreign key (id) references auth.users (id) on delete cascade,
  constraint users_username_key unique (username),
  constraint users_invite_code_key unique (invite_code)
);

-- public.invites ----------------------------------------------------------------
create table if not exists public.invites (
  id         uuid primary key default gen_random_uuid(),
  inviter_id uuid,
  invitee_id uuid not null,
  code_used  text,
  created_at timestamptz not null default now(),
  constraint invites_inviter_id_fkey
    foreign key (inviter_id) references public.users (id) on delete set null,
  -- Replaced by 20261208045900_signup_fks_to_auth_users.sql (-> auth.users).
  constraint invites_invitee_id_fkey
    foreign key (invitee_id) references public.users (id) on delete cascade
);

-- public.follows ----------------------------------------------------------------
create table if not exists public.follows (
  follower_id  uuid not null,
  following_id uuid not null,
  created_at   timestamptz not null default now(),
  constraint follows_pkey primary key (follower_id, following_id),
  -- Replaced by 20261208045900_signup_fks_to_auth_users.sql (-> auth.users).
  constraint follows_follower_id_fkey
    foreign key (follower_id) references public.users (id) on delete cascade,
  constraint follows_following_id_fkey
    foreign key (following_id) references public.users (id) on delete cascade
);

-- public.nights -----------------------------------------------------------------
create table if not exists public.nights (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null,
  title      text,
  person     text,
  date       text,
  score      double precision,
  card_url   text,
  created_at timestamptz not null default now(),
  constraint nights_user_id_fkey
    foreign key (user_id) references public.users (id) on delete cascade
);

-- public.stops ------------------------------------------------------------------
create table if not exists public.stops (
  id           uuid primary key default gen_random_uuid(),
  night_id     uuid not null,
  name         text,
  category     text,
  subtype      text,
  area         text,
  highlight    boolean not null default false,
  sort_order   integer,
  time_minutes integer,
  -- No created_at: "live stops has no created_at"; 20261214015225 adds it.
  constraint stops_night_id_fkey
    foreign key (night_id) references public.nights (id) on delete cascade
);

-- public.night_photos -----------------------------------------------------------
create table if not exists public.night_photos (
  id         uuid primary key default gen_random_uuid(),
  night_id   uuid not null,
  user_id    uuid not null,
  url        text not null,
  created_at timestamptz not null default now(),
  constraint night_photos_night_id_fkey
    foreign key (night_id) references public.nights (id) on delete cascade,
  constraint night_photos_user_id_fkey
    foreign key (user_id) references public.users (id) on delete cascade
);

-- Storage buckets -----------------------------------------------------------------
-- Rows only; no storage.objects policies (the migrations manage those).
insert into storage.buckets (id, name, public)
values ('avatars', 'avatars', true),
       ('night-photos', 'night-photos', true),
       ('night-cards', 'night-cards', true)
on conflict (id) do nothing;

commit;
