-- 20261208080000_night_likes_comments.sql
--
-- Likes and comments on nights (CB-24).
--
-- NOT APPLIED. Noah: nothing in the app or CI runs this file. Paste the whole
-- file into the Supabase SQL editor and run it as postgres. It runs in one
-- transaction, so a failure leaves nothing behind, and it is safe to run again.
-- Until it is applied the app still works: live feed cards show 0 likes and 0
-- comments, and a like or a comment fails with a one-line message.
--
-- It needs public.nights and public.follows and nothing else. It does not
-- depend on any other pending migration and can go in before or after them.
--
-- What it creates
--   * public.night_likes      one row per person per night
--   * public.night_comments   text comments, at most 500 characters
--   * public.night_social_can_see_night(uuid)
--     public.night_social_owns_night(uuid)
--                             yes/no helpers the policies call
--   * public.night_social_summary(uuid[])
--                             like count, comment count and "did I like it"
--                             for the nights on screen, in one request
--
-- Who can do what (RLS on both tables; authenticated only, anon gets nothing)
--   read      the night's owner and the people who follow the owner. You can
--             also always read your own rows, so you can always remove them.
--   like      anyone who can see the night, as themselves, once per night
--   unlike    your own like
--   comment   anyone who can see the night, as themselves
--   delete    your own comment, or any comment on a night you own
--   edit      nobody. There is no UPDATE grant and no UPDATE policy.
--
-- What it does not do
--   * Touch nights, stops, night_photos, follows or users. No RLS is switched
--     on for them, no policy on them is dropped or changed, no grant on them
--     is revoked. The only policies this file drops are its own, by name, on
--     the two tables it creates.
--   * Revoke anything from service_role. The dashboard uses that role, and
--     this file grants it the new tables and functions explicitly.
--
-- Three choices worth knowing about
--   * night_id is uuid with a foreign key to nights, so a night's likes and
--     comments go when the night goes. Live nights.id is uuid. The app only
--     calls these tables for a night id that parses as a UUID.
--   * user_id points at auth.users, not public.users, on purpose. A table with
--     foreign keys to both nights and public.users can look like a join table
--     to PostgREST, which would give nights a second route to users and make
--     the feed's plain users(username) embed ambiguous. The app looks comment
--     authors' usernames up in a separate request instead.
--   * "Can see the night" here means owner or follower. ben/rls-policies has
--     its own can_see_night(uuid), which also lets a tagged friend in. The two
--     agree for everyone the feed shows a night to today. If tagged friends
--     should like and comment too, change the body of
--     night_social_can_see_night below; every policy goes through it.
--
-- If 20261208050000_rls_policies.sql runs after this file, it warns that
-- night_likes and night_comments have policies it does not manage. That is
-- expected; it leaves them alone.
--
-- To check afterwards:
--   select tablename, policyname, cmd from pg_policies
--   where schemaname = 'public' and tablename in ('night_likes', 'night_comments')
--   order by 1, 2;   -- expect 3 rows for each table
--
-- To undo (this deletes every like and comment):
--   drop function if exists public.night_social_summary(uuid[]);
--   drop table if exists public.night_comments, public.night_likes;
--   drop function if exists public.night_social_owns_night(uuid);
--   drop function if exists public.night_social_can_see_night(uuid);

begin;

-- 0. Preconditions ------------------------------------------------------------
-- Fail with a plain message before creating anything if the tables this file
-- leans on are missing or keyed differently from what it expects.
do $$
declare
  t text;
  n integer;
begin
  foreach t in array array['nights', 'follows'] loop
    if to_regclass('public.' || t) is null then
      raise exception 'public.% is missing; this migration expects it', t;
    end if;
  end loop;

  select count(*) into n
  from information_schema.columns c
  where c.table_schema = 'public'
    and c.udt_name = 'uuid'
    and ((c.table_name = 'nights' and c.column_name in ('id', 'user_id'))
      or (c.table_name = 'follows' and c.column_name in ('follower_id', 'following_id')));

  if n <> 4 then
    raise exception 'Expected nights.id, nights.user_id, follows.follower_id and follows.following_id to all be uuid; found % of 4', n;
  end if;
end $$;


-- 1. Tables ---------------------------------------------------------------------
create table if not exists public.night_likes (
  id uuid primary key default gen_random_uuid(),
  night_id uuid not null,
  user_id uuid not null,
  created_at timestamptz not null default now(),
  constraint night_likes_night_id_fkey
    foreign key (night_id) references public.nights (id) on delete cascade,
  constraint night_likes_user_id_fkey
    foreign key (user_id) references auth.users (id) on delete cascade,
  -- One like per person per night. The app's like request names these two
  -- columns (on_conflict=night_id,user_id) so a repeated like is a no-op.
  constraint night_likes_one_per_person unique (night_id, user_id)
);

-- Lookups by night use the unique constraint's index (night_id first).
create index if not exists night_likes_user_id_idx on public.night_likes (user_id);

create table if not exists public.night_comments (
  id uuid primary key default gen_random_uuid(),
  night_id uuid not null,
  user_id uuid not null,
  body text not null,
  created_at timestamptz not null default now(),
  constraint night_comments_night_id_fkey
    foreign key (night_id) references public.nights (id) on delete cascade,
  constraint night_comments_user_id_fkey
    foreign key (user_id) references auth.users (id) on delete cascade,
  -- At most 500 characters, and not blank. The app trims and caps at 500 too.
  constraint night_comments_body_check
    check (char_length(body) <= 500 and body ~ '\S')
);

-- A night's comments, in the order the app reads them.
create index if not exists night_comments_night_id_created_at_idx
  on public.night_comments (night_id, created_at);
create index if not exists night_comments_user_id_idx on public.night_comments (user_id);


-- 2. Table privileges -------------------------------------------------------------
-- New tables aren't granted to authenticated by default in this project, so
-- without these grants every call fails with "permission denied" even though
-- the policies below allow it. Start the client roles from nothing so a re-run
-- ends in the same place, then grant back only what the app uses. Never anon.
revoke all on table public.night_likes, public.night_comments
  from public, anon, authenticated;

-- INSERT is granted per column: the client chooses the night, itself as the
-- author, and the text. It cannot set id or created_at, so it cannot backdate
-- a comment. There is no UPDATE: nothing edits a like or a comment.
grant select, delete on public.night_likes to authenticated;
grant insert (night_id, user_id) on public.night_likes to authenticated;

grant select, delete on public.night_comments to authenticated;
grant insert (night_id, user_id, body) on public.night_comments to authenticated;

-- The dashboard connects as service_role. A no-op if the project already
-- grants new tables to it.
grant all on table public.night_likes, public.night_comments to service_role;

alter table public.night_likes enable row level security;
alter table public.night_comments enable row level security;


-- 3. Policy helpers -----------------------------------------------------------------
-- SECURITY DEFINER so they read nights and follows as the table owner, whatever
-- RLS those tables have now or get later, and so no policy here depends on
-- another table's policies. Each answers yes or no about the caller only.
-- (That is why this file is run as postgres, which owns those tables.)

-- The caller owns the night or follows its owner.
create or replace function public.night_social_can_see_night(p_night_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select exists (
    select 1
    from public.nights n
    where n.id = p_night_id
      and (n.user_id = auth.uid()
           or exists (select 1
                      from public.follows f
                      where f.follower_id = auth.uid()
                        and f.following_id = n.user_id))
  );
$$;

-- The caller owns the night.
create or replace function public.night_social_owns_night(p_night_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select exists (
    select 1
    from public.nights n
    where n.id = p_night_id
      and n.user_id = auth.uid()
  );
$$;

-- Policies run as the caller, so authenticated needs EXECUTE. service_role
-- keeps it too: granting it here also restores it if anything ever revoked it
-- (create or replace keeps old grants).
revoke execute on function public.night_social_can_see_night(uuid) from public, anon;
revoke execute on function public.night_social_owns_night(uuid) from public, anon;
grant execute on function public.night_social_can_see_night(uuid) to authenticated, service_role;
grant execute on function public.night_social_owns_night(uuid) to authenticated, service_role;


-- 4. Policies -----------------------------------------------------------------------
-- Only this file's own policies, on this file's own tables, are dropped, so
-- that running it again applies any edit made to them.

-- night_likes
drop policy if exists night_likes_select on public.night_likes;
create policy night_likes_select on public.night_likes
  for select to authenticated
  using (
    user_id = (select auth.uid())
    or public.night_social_can_see_night(night_id)
  );

-- Only as yourself, only on a night you can see.
drop policy if exists night_likes_insert on public.night_likes;
create policy night_likes_insert on public.night_likes
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and public.night_social_can_see_night(night_id)
  );

drop policy if exists night_likes_delete on public.night_likes;
create policy night_likes_delete on public.night_likes
  for delete to authenticated
  using (user_id = (select auth.uid()));

-- night_comments
drop policy if exists night_comments_select on public.night_comments;
create policy night_comments_select on public.night_comments
  for select to authenticated
  using (
    user_id = (select auth.uid())
    or public.night_social_can_see_night(night_id)
  );

-- Only as yourself, only on a night you can see.
drop policy if exists night_comments_insert on public.night_comments;
create policy night_comments_insert on public.night_comments
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and public.night_social_can_see_night(night_id)
  );

-- Your own comment, or any comment on a night you own.
drop policy if exists night_comments_delete on public.night_comments;
create policy night_comments_delete on public.night_comments
  for delete to authenticated
  using (
    user_id = (select auth.uid())
    or public.night_social_owns_night(night_id)
  );


-- 5. Feed summary -------------------------------------------------------------------
-- One row per night id asked for: how many likes and comments it has, and
-- whether the caller liked it. SECURITY INVOKER, so the policies above decide
-- what is counted; a night the caller can't see comes back as zeros. Takes the
-- first 200 ids (a feed page is 50).
create or replace function public.night_social_summary(p_night_ids uuid[])
returns table (night_id uuid, like_count integer, comment_count integer, liked_by_me boolean)
language sql
stable
security invoker
set search_path = pg_catalog, public
as $$
  select ids.id,
         (select count(*)::integer
          from public.night_likes l
          where l.night_id = ids.id),
         (select count(*)::integer
          from public.night_comments c
          where c.night_id = ids.id),
         exists (select 1
                 from public.night_likes l
                 where l.night_id = ids.id
                   and l.user_id = auth.uid())
  from (select distinct u.id
        from unnest((p_night_ids)[1:200]) as u(id)
        where u.id is not null) as ids;
$$;

revoke execute on function public.night_social_summary(uuid[]) from public, anon;
grant execute on function public.night_social_summary(uuid[]) to authenticated, service_role;


-- Let PostgREST see the new tables and functions straight away.
notify pgrst, 'reload schema';

commit;
