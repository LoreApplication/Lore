-- supabase/ci/bootstrap_schema.sql
--
-- CI ONLY. Creates the pre-migration baseline that supabase/migrations/*.sql
-- assume, so every migration (in the order live applied them, see
-- supabase/ci/prepare.sh) can apply to an empty Supabase local Postgres, and
-- supabase/tests/*.sql (pgTAP) can then run. Used by
-- .github/workflows/db-tests.yml.
--
-- NEVER apply this to the live project (uuvmkntzriiwnrqbjdtg): those tables
-- already exist there with real data.
--
-- Source: derived from a read of the live schema on Dec 15, 2026 (catalog
-- only, no row data): columns with exact types, defaults and nullability,
-- constraints, indexes, RLS flags, policies and triggers of the six tables
-- below. It replaces the earlier hand-reconstructed version of this file.
--
-- Why it exists: public.users, nights, stops, night_photos, invites and
-- follows were created in the Supabase dashboard before migrations existed.
-- No file in the repo has a CREATE TABLE for them, so
-- 20261208033000_night_photos_stop_id.sql (the first migration) fails on an
-- empty database.
--
-- How the live read was cut back to the pre-migration baseline
--   Every live object was grepped for in supabase/migrations. Anything a
--   migration creates or alters is left out here, so that migration does it
--   itself:
--     columns     nights.bucket, rank_index (20261208043000),
--                 tagged_from_night_id (20261209143834), visibility
--                 (20261210205340), cover_photo_id (20261213225937);
--                 stops.bucket, category_rank (20261208043000), latitude,
--                 longitude (20261208070000), linked_group_id, created_at,
--                 place_kind (20261214015225); night_photos.stop_id
--                 (20261208033000); users.is_private (20261208120000),
--                 auto_link_nights (20261214015225), share_in_trends
--                 (20261214045056)
--     constraints nights_bucket_check, nights_rank_index_check,
--                 stops_bucket_check, stops_category_rank_check
--                 (20261208043000); nights_tagged_from_night_id_fkey
--                 (20261209143834); nights_visibility_check (20261210205340);
--                 stops_place_kind_check, stops_private_place_no_coordinates
--                 (20261214015225); night_photos_stop_id_fkey (20261208033000,
--                 20261212170045); invites_invitee_id_fkey and
--                 follows_follower_id_fkey (20261208045900 drops and re-adds
--                 both, pointing at auth.users)
--     indexes     every non-key index: 20261208210000, 20261208033000,
--                 20261209143834, 20261214015225, 20261213235415,
--                 20261214015244
--     RLS         enabled by 20261208033000, 20261208043000 and
--                 20261208050000 (section 1 enables it on every public
--                 table). FORCE ROW LEVEL SECURITY stays off (20261208050000
--                 refuses to run if it is on).
--     policies    all of them (20261208050000 and later)
--     triggers    all of them (users_require_invite from 20261208050000,
--                 the rest from later migrations)
--     grants      left at Supabase's defaults; 20261208050000 section 3
--                 revokes and re-grants them.
--   Kept although live added them outside any migration file:
--     nights.lore_line, nights.lore_line_at and nights_lore_line_length.
--     No migration creates them, so this is the only place CI gets them.
--   Column order follows live (attnum order, with the migration-added
--   columns removed).
--
-- Other rules
--   * Run as postgres (the role `supabase db` uses), so postgres owns the
--     tables: 20261208050000, 20261208091000, 20261208120000 and later files
--     check the runner owns them or has BYPASSRLS.
--   * Nothing is created on auth.users. The app inserts public.users itself
--     after redeem_invite(), and the tests insert auth.users and public.users
--     rows themselves.
--   * The storage.buckets rows at the end are not part of the live read;
--     they are the buckets the migrations and app expect to exist.

begin;

-- public.users ----------------------------------------------------------------
create table if not exists public.users (
  id           uuid not null,
  username     text not null,
  phone        text,
  created_at   timestamptz default now(),
  display_name text,
  bio          text,
  avatar_url   text,
  taste_tags   text[],
  invite_code  text,
  constraint users_pkey primary key (id),
  constraint users_id_fkey
    foreign key (id) references auth.users (id) on delete cascade,
  constraint users_username_key unique (username),
  constraint users_invite_code_key unique (invite_code)
);

-- public.invites ----------------------------------------------------------------
create table if not exists public.invites (
  id         uuid not null default gen_random_uuid(),
  inviter_id uuid,
  invitee_id uuid,
  code_used  text,
  created_at timestamptz default now(),
  constraint invites_pkey primary key (id),
  constraint invites_inviter_id_fkey
    foreign key (inviter_id) references public.users (id) on delete set null
  -- invites_invitee_id_fkey: created by 20261208045900.
);

-- public.follows ----------------------------------------------------------------
create table if not exists public.follows (
  follower_id  uuid not null,
  following_id uuid not null,
  created_at   timestamptz default now(),
  constraint follows_pkey primary key (follower_id, following_id),
  -- follows_follower_id_fkey: created by 20261208045900.
  constraint follows_following_id_fkey
    foreign key (following_id) references public.users (id) on delete cascade
);

-- public.nights -----------------------------------------------------------------
create table if not exists public.nights (
  id           uuid not null default gen_random_uuid(),
  user_id      uuid not null,
  title        text not null,
  person       text not null,
  date         text not null,
  score        double precision,
  created_at   timestamptz default now(),
  card_url     text,
  lore_line    text,
  lore_line_at timestamptz,
  constraint nights_pkey primary key (id),
  constraint nights_user_id_fkey
    foreign key (user_id) references public.users (id) on delete cascade,
  constraint nights_lore_line_length check (
    lore_line is null
    or (char_length(lore_line) >= 1 and char_length(lore_line) <= 280)
  )
);

-- public.stops ------------------------------------------------------------------
create table if not exists public.stops (
  id           uuid not null default gen_random_uuid(),
  night_id     uuid not null,
  name         text not null,
  category     text not null,
  subtype      text,
  area         text,
  highlight    boolean default false,
  sort_order   integer default 0,
  time_minutes integer,
  constraint stops_pkey primary key (id),
  constraint stops_night_id_fkey
    foreign key (night_id) references public.nights (id) on delete cascade
);

-- public.night_photos -----------------------------------------------------------
create table if not exists public.night_photos (
  id         uuid not null default gen_random_uuid(),
  night_id   uuid not null,
  user_id    uuid not null,
  url        text not null,
  created_at timestamptz default now(),
  constraint night_photos_pkey primary key (id),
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
