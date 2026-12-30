-- Follow and tag push notifications.
--
-- NOT APPLIED. Ben applies by hand. Safe to apply before push-notify is
-- redeployed: the live function ignores inserts into follows and
-- follow_requests. Safe to run again. 1.0 keeps working: no existing
-- function signature the app calls changes. push_targets_for_night keeps
-- its signature; a ranked copy no longer sends the friend-night push to
-- people who are on that shared night.
--
-- What it adds
--   * A push when someone follows you, and when someone asks to follow a
--     private account. Tapping it opens that person. Follow requests
--     already waiting when this file runs are recorded as already told,
--     so going public later does not send a burst of "followed you".
--     The backfill sends nothing.
--   * Tag pushes: the tagged person, whether or not they follow whoever
--     tagged them, only when they can open the night, never for tagging
--     yourself, never for the night's owner, and only once per person
--     per night. The push names the night's creator. The night title is
--     included only when the recipient follows the creator, or is the
--     creator. Tags added after the night was saved still notify. A later
--     tag of the same person on the same night does not.
--   * Rank pushes: only when another participant ranks the shared night,
--     not when the creator ranks their own night. Someone on that night
--     who has not ranked it is asked once. Someone who already ranked it
--     gets no rank push. Re-ranking stays quiet. The ranker's own copy
--     has to be public and still ranked at send time, so an Only me
--     ranking is not announced. A private ranker is named only to people
--     who follow them. A skipped recipient is not logged, so a later
--     send can still reach them. The manual verdict nudge then skips
--     anyone the rank push already asked, so the same ask is not sent
--     twice. The night title follows the same rule as a tag push.
--   * A ranked copy still sends the usual friend-night push to followers
--     who are not on that shared night. People who are on the night get
--     no friend-night push and no digest for that copy, including someone
--     who already ranked it and gets no rank push.
--   * Blocks: a follow or a tag across a block never happens, and the
--     target functions also refuse a pair that is blocked.
--
-- Who is decided in SQL, as with the other pushes. The webhook sends
-- only the follow pair; push-notify reads the rest from the database.
--
-- Tests: supabase/tests/follow_tag_notifications.sql,
-- supabase/functions/push-notify/lib_test.ts.

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regclass('public.device_tokens') is null
     or to_regclass('public.follows') is null
     or to_regclass('public.night_tags') is null
     or to_regprocedure('public.push_targets_for_tag(uuid)') is null then
    raise exception 'Apply 20261208070100_device_tokens.sql and 20261208060000_night_tags.sql first. Nothing was changed.';
  end if;
  if to_regprocedure('lore_private.shared_night_can_read(uuid, uuid)') is null
     or to_regprocedure('lore_private.shared_night_has_ranked(uuid, uuid)') is null
     or to_regclass('public.verdict_nudges') is null then
    raise exception 'Apply 20261214015244_shared_night_contributions.sql first. Nothing was changed.';
  end if;
end $$;

create schema if not exists lore_private;

-- One row per follow or request that already produced a push, so a
-- repeated webhook cannot notify twice. Rows go when either account does.
create table if not exists lore_private.follow_push_log (
  actor_id uuid not null,
  recipient_id uuid not null,
  kind text not null,
  pushed_at timestamptz not null default now(),
  constraint follow_push_log_pkey primary key (actor_id, recipient_id, kind),
  constraint follow_push_log_kind check (kind in ('follow', 'follow_request'))
);
alter table lore_private.follow_push_log enable row level security;
revoke all on table lore_private.follow_push_log from public, anon, authenticated;

-- One row per person per night that already produced a tag push, so
-- untagging and tagging again stays quiet. Rows go when the night or
-- the tagged account does.
create table if not exists lore_private.tag_push_log (
  night_id uuid not null,
  user_id uuid not null,
  pushed_at timestamptz not null default now(),
  constraint tag_push_log_pkey primary key (night_id, user_id)
);
alter table lore_private.tag_push_log enable row level security;
revoke all on table lore_private.tag_push_log from public, anon, authenticated;

-- Safe to run again: add the delete cascades if an earlier run of this
-- file made the tables without them.
do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'follow_push_log_actor_id_fkey') then
    alter table lore_private.follow_push_log
      add constraint follow_push_log_actor_id_fkey
      foreign key (actor_id) references public.users (id) on delete cascade;
  end if;
  if not exists (select 1 from pg_constraint where conname = 'follow_push_log_recipient_id_fkey') then
    alter table lore_private.follow_push_log
      add constraint follow_push_log_recipient_id_fkey
      foreign key (recipient_id) references public.users (id) on delete cascade;
  end if;
  if not exists (select 1 from pg_constraint where conname = 'tag_push_log_night_id_fkey') then
    alter table lore_private.tag_push_log
      add constraint tag_push_log_night_id_fkey
      foreign key (night_id) references public.nights (id) on delete cascade;
  end if;
  if not exists (select 1 from pg_constraint where conname = 'tag_push_log_user_id_fkey') then
    alter table lore_private.tag_push_log
      add constraint tag_push_log_user_id_fkey
      foreign key (user_id) references public.users (id) on delete cascade;
  end if;
end $$;

-- True when either person has blocked the other. Uses lore_private.block_between
-- when that function is there (report_block); otherwise reads public.blocks.
create or replace function lore_private.push_blocked(p_a uuid, p_b uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  if p_a is null or p_b is null or p_a = p_b then
    return false;
  end if;
  if to_regprocedure('lore_private.block_between(uuid, uuid)') is not null then
    return lore_private.block_between(p_a, p_b);
  end if;
  if to_regclass('public.blocks') is null then
    return false;
  end if;
  return exists (
    select 1 from public.blocks b
    where (b.blocker_id = p_a and b.blocked_id = p_b)
       or (b.blocker_id = p_b and b.blocked_id = p_a)
  );
end
$$;
revoke all on function lore_private.push_blocked(uuid, uuid) from public, anon, authenticated;

-- Requests that were already waiting never went through the new push.
-- Record them as told, and send nothing. Going public later then stays
-- quiet, the same as a request this file already pushed. Safe to run again.
do $$
begin
  if to_regclass('public.follow_requests') is null then
    return;
  end if;
  insert into lore_private.follow_push_log (actor_id, recipient_id, kind, pushed_at)
  select r.requester_id, r.target_id, 'follow_request', r.created_at
  from public.follow_requests r
  join public.users requester on requester.id = r.requester_id
  join public.users target on target.id = r.target_id
  on conflict do nothing;
end $$;

-- A new tag: same devices and the same signature, so the deployed
-- push-notify keeps working. The follow-the-tagger check is gone.
-- The tagged person still has to be able to open the night.
create or replace function public.push_targets_for_tag(p_tag_id uuid)
returns table (user_id uuid, token text, environment text,
               actor text, night_id uuid, night_title text)
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $body$
#variable_conflict use_column
declare
  v_night uuid;
  v_tagged uuid;
  v_logged boolean;
  v_quiet boolean := false;
begin
  if to_regclass('public.night_tags') is null then
    return;
  end if;

  select g.night_id, g.tagged_user_id
    into v_night, v_tagged
  from public.night_tags g
  join public.nights n on n.id = g.night_id
  where g.id = p_tag_id
    and n.visibility = 'public'
    and g.tagged_user_id <> g.tagged_by
    and g.tagged_user_id <> n.user_id
    and lore_private.shared_night_can_read(n.id, g.tagged_user_id)
    and not lore_private.push_blocked(g.tagged_user_id, g.tagged_by)
    and not lore_private.push_blocked(g.tagged_user_id, n.user_id)
    and not exists (select 1
                    from public.night_tags e
                    where e.night_id = g.night_id
                      and e.tagged_user_id = g.tagged_user_id
                      and (e.created_at, e.id) < (g.created_at, g.id));

  if v_night is null then
    return;
  end if;

  if to_regprocedure('lore_private.push_tag_is_quiet(uuid)') is not null then
    execute 'select lore_private.push_tag_is_quiet($1)' into v_quiet using p_tag_id;
    if v_quiet then
      return;
    end if;
  end if;

  v_logged := exists (
    select 1 from lore_private.tag_push_log l
    where l.night_id = v_night and l.user_id = v_tagged
  );
  -- Already told about this person and night. A tag has at most five
  -- phones, so paging cannot need a second answer.
  if v_logged then
    return;
  end if;

  -- The title is the creator's words. Someone who does not follow the
  -- creator does not get it on the lock screen.
  return query
    select d.user_id, d.token, d.environment,
           u.username::text, n.id,
           case
             when g.tagged_user_id = n.user_id
               or exists (select 1 from public.follows f
                          where f.follower_id = g.tagged_user_id
                            and f.following_id = n.user_id)
             then n.title::text
             else ''::text
           end
    from public.night_tags g
    join public.nights n on n.id = g.night_id
    join public.users u on u.id = n.user_id
    cross join lateral (
      select t.user_id, t.token, t.environment
      from public.device_tokens t
      where t.user_id = g.tagged_user_id
      order by t.updated_at desc
      limit 5
    ) d
    where g.id = p_tag_id;

  -- Record even when they have no phone: a later tag of the same person
  -- on this night must stay quiet. Untag-and-retag does not start a
  -- second push.
  insert into lore_private.tag_push_log (night_id, user_id)
  values (v_night, v_tagged)
  on conflict do nothing;
end
$body$;

revoke execute on function public.push_targets_for_tag(uuid) from public, anon, authenticated;
grant execute on function public.push_targets_for_tag(uuid) to service_role;

-- Someone followed you. actor_id is the follower, so a tap can open them.
-- night_id is empty: this push is not about a night.
create or replace function public.push_targets_for_follow(p_follower_id uuid, p_following_id uuid)
returns table (user_id uuid, token text, environment text,
               actor text, night_id text, night_title text, actor_id text)
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $body$
#variable_conflict use_column
declare
  v_logged boolean;
  v_private boolean := false;
begin
  if p_follower_id is null or p_following_id is null or p_follower_id = p_following_id then
    return;
  end if;

  if not exists (select 1 from public.follows f
                 where f.follower_id = p_follower_id and f.following_id = p_following_id) then
    return;
  end if;

  if lore_private.push_blocked(p_follower_id, p_following_id) then
    return;
  end if;

  -- A private account already heard about the request. Accepting it deletes
  -- the request before the follow is pushed, and going public turns every
  -- waiting request into a follow and then deletes the requests. Either way
  -- the request push is already in the log, so the follow stays quiet.
  if exists (select 1 from lore_private.follow_push_log l
             where l.actor_id = p_follower_id
               and l.recipient_id = p_following_id
               and l.kind = 'follow_request') then
    return;
  end if;
  if to_regclass('public.follow_requests') is not null
     and exists (select 1 from public.follow_requests r
                 where r.requester_id = p_follower_id and r.target_id = p_following_id) then
    return;
  end if;
  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'users' and column_name = 'is_private') then
    select coalesce(u.is_private, false) into v_private
    from public.users u where u.id = p_following_id;
    if v_private then
      return;
    end if;
  end if;

  v_logged := exists (
    select 1 from lore_private.follow_push_log l
    where l.actor_id = p_follower_id and l.recipient_id = p_following_id and l.kind = 'follow'
  );
  if v_logged then
    return;
  end if;

  return query
    select d.user_id, d.token, d.environment,
           u.username::text, ''::text, ''::text, p_follower_id::text
    from public.users u
    cross join lateral (
      select t.user_id, t.token, t.environment
      from public.device_tokens t
      where t.user_id = p_following_id
      order by t.updated_at desc
      limit 5
    ) d
    where u.id = p_follower_id;

  insert into lore_private.follow_push_log (actor_id, recipient_id, kind)
  values (p_follower_id, p_following_id, 'follow')
  on conflict do nothing;
end
$body$;

revoke execute on function public.push_targets_for_follow(uuid, uuid) from public, anon, authenticated;
grant execute on function public.push_targets_for_follow(uuid, uuid) to service_role;

-- Someone asked to follow a private account.
create or replace function public.push_targets_for_follow_request(p_requester_id uuid, p_target_id uuid)
returns table (user_id uuid, token text, environment text,
               actor text, night_id text, night_title text, actor_id text)
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $body$
#variable_conflict use_column
declare
  v_logged boolean;
begin
  if to_regclass('public.follow_requests') is null then
    return;
  end if;
  if p_requester_id is null or p_target_id is null or p_requester_id = p_target_id then
    return;
  end if;
  if not exists (select 1 from public.follow_requests r
                 where r.requester_id = p_requester_id and r.target_id = p_target_id) then
    return;
  end if;
  if lore_private.push_blocked(p_requester_id, p_target_id) then
    return;
  end if;
  if exists (select 1 from public.follows f
             where f.follower_id = p_requester_id and f.following_id = p_target_id) then
    return;
  end if;

  v_logged := exists (
    select 1 from lore_private.follow_push_log l
    where l.actor_id = p_requester_id and l.recipient_id = p_target_id and l.kind = 'follow_request'
  );
  if v_logged then
    return;
  end if;

  return query
    select d.user_id, d.token, d.environment,
           u.username::text, ''::text, ''::text, p_requester_id::text
    from public.users u
    cross join lateral (
      select t.user_id, t.token, t.environment
      from public.device_tokens t
      where t.user_id = p_target_id
      order by t.updated_at desc
      limit 5
    ) d
    where u.id = p_requester_id;

  insert into lore_private.follow_push_log (actor_id, recipient_id, kind)
  values (p_requester_id, p_target_id, 'follow_request')
  on conflict do nothing;
end
$body$;

revoke execute on function public.push_targets_for_follow_request(uuid, uuid) from public, anon, authenticated;
grant execute on function public.push_targets_for_follow_request(uuid, uuid) to service_role;

-- follows and follow_requests have no id column, so they cannot use
-- push_notify_webhook(), which sends new.id. Same Vault secret, same
-- function URL, same failure rule: a push never fails the follow.
create or replace function lore_private.push_follow_webhook()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_secret text;
  v_record jsonb;
begin
  if to_regclass('vault.decrypted_secrets') is null then
    return null;
  end if;

  select ds.decrypted_secret into v_secret
  from vault.decrypted_secrets ds
  where ds.name = 'push_webhook_secret'
  limit 1;

  if v_secret is null or length(v_secret) < 16 then
    return null;
  end if;

  if tg_table_name = 'follows' then
    v_record := jsonb_build_object('follower_id', new.follower_id, 'following_id', new.following_id);
  elsif tg_table_name = 'follow_requests' then
    v_record := jsonb_build_object('requester_id', new.requester_id, 'target_id', new.target_id);
  else
    return null;
  end if;

  perform net.http_post(
    url := 'https://uuvmkntzriiwnrqbjdtg.supabase.co/functions/v1/push-notify',
    body := jsonb_build_object(
      'type', 'INSERT',
      'schema', tg_table_schema,
      'table', tg_table_name,
      'record', v_record
    ),
    headers := jsonb_build_object(
      'content-type', 'application/json',
      'x-push-secret', v_secret
    ),
    timeout_milliseconds := 5000
  );
  return null;
exception when others then
  raise warning 'push_follow_webhook (%): %', tg_table_name, sqlerrm;
  return null;
end
$$;
revoke all on function lore_private.push_follow_webhook() from public, anon, authenticated;

do $$
begin
  if to_regclass('public.follows') is not null then
    drop trigger if exists push_follows on public.follows;
    create trigger push_follows
      after insert on public.follows
      for each row execute function lore_private.push_follow_webhook();
  end if;
  if to_regclass('public.follow_requests') is not null then
    drop trigger if exists push_follow_requests on public.follow_requests;
    create trigger push_follow_requests
      after insert on public.follow_requests
      for each row execute function lore_private.push_follow_webhook();
  end if;
end $$;

-- One row the first time a person ranks a shared night. Re-ranking does
-- not insert again, so it does not push again. The webhook sends only id.
create table if not exists public.rank_takes (
  id uuid primary key default gen_random_uuid(),
  night_id uuid not null references public.nights (id) on delete cascade,
  ranker_id uuid not null references public.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  constraint rank_takes_one_per_person unique (night_id, ranker_id)
);
alter table public.rank_takes enable row level security;
revoke all on table public.rank_takes from public, anon, authenticated;
grant select on table public.rank_takes to service_role;

-- Who already heard that this ranker ranked this night. asked is true
-- when that push was the "what's yours?" ask, so a later manual nudge
-- does not ask again.
create table if not exists lore_private.rank_take_push_log (
  night_id uuid not null references public.nights (id) on delete cascade,
  ranker_id uuid not null references public.users (id) on delete cascade,
  recipient_id uuid not null references public.users (id) on delete cascade,
  asked boolean not null default false,
  pushed_at timestamptz not null default now(),
  constraint rank_take_push_log_pkey primary key (night_id, ranker_id, recipient_id)
);
alter table lore_private.rank_take_push_log enable row level security;
revoke all on table lore_private.rank_take_push_log from public, anon, authenticated;

create or replace function lore_private.note_rank_take()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_night uuid;
  v_ranked boolean;
  v_was boolean;
begin
  v_ranked := new.rank_index is not null or new.bucket is not null;
  -- A copy that was already ranked and public has already had its take.
  -- A ranked Only me copy has not, so making it public can still record one.
  v_was := tg_op = 'UPDATE'
    and (old.rank_index is not null or old.bucket is not null)
    and old.visibility = 'public'
    and old.tagged_from_night_id is not null;
  if not v_ranked or v_was then
    return new;
  end if;
  -- The creator ranking their own night is part of logging it, or a later
  -- rank of a night people were already told about. Only another
  -- participant's copy sends a rank push.
  if new.tagged_from_night_id is null then
    return new;
  end if;
  v_night := new.tagged_from_night_id;
  -- The ranker has to be on that night.
  if not exists (
       select 1 from public.nights n
       where n.id = v_night
         and (n.user_id = new.user_id
              or exists (select 1 from public.night_tags t
                         where t.night_id = n.id and t.tagged_user_id = new.user_id))
     ) then
    return new;
  end if;
  if not exists (
    select 1 from public.nights n
    where n.id = v_night and n.visibility = 'public'
  ) then
    return new;
  end if;
  -- An Only me copy is not a take yet. Making that ranked copy public
  -- later records the take, so the push can still go out.
  if new.visibility is distinct from 'public' then
    return new;
  end if;
  insert into public.rank_takes (night_id, ranker_id)
  values (v_night, new.user_id)
  on conflict (night_id, ranker_id) do nothing;
  return new;
exception when others then
  raise warning 'note_rank_take: %', sqlerrm;
  return new;
end
$$;
revoke all on function lore_private.note_rank_take() from public, anon, authenticated;

drop trigger if exists note_rank_take on public.nights;
create trigger note_rank_take
  after insert or update of rank_index, bucket, tagged_from_night_id, visibility on public.nights
  for each row execute function lore_private.note_rank_take();

-- Other people on the shared night who have not ranked it. Someone who
-- already ranked gets no row. has_ranked stays in the result so the
-- function signature does not change; a returned row has it false.
-- Signature is new; 1.0 never calls it.
create or replace function public.push_targets_for_rank_take(p_take_id uuid)
returns table (user_id uuid, token text, environment text,
               actor text, night_id uuid, night_title text, has_ranked boolean)
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $body$
#variable_conflict use_column
declare
  v_night uuid;
  v_ranker uuid;
begin
  select r.night_id, r.ranker_id into v_night, v_ranker
  from public.rank_takes r
  join public.nights n on n.id = r.night_id
  where r.id = p_take_id
    and n.visibility = 'public';
  if v_night is null then
    return;
  end if;

  -- The original night being public is not enough. The ranker's own copy
  -- has to be public and still ranked when the push is sent. Return
  -- before the log so an Only me ranking does not block a later send.
  if not exists (
    select 1 from public.nights c
    where c.user_id = v_ranker
      and c.tagged_from_night_id = v_night
      and c.visibility = 'public'
      and (c.rank_index is not null or c.bucket is not null)
  ) then
    return;
  end if;

  -- A recipient already logged for this take is left out below. A
  -- recipient skipped because the ranker is private is not logged, so a
  -- later send can still reach them. One night stays well under one page
  -- of phones, as a tag does.

  return query
    select d.user_id, d.token, d.environment,
           u.username::text, n.id,
           case
             when p.uid = n.user_id
               or exists (select 1 from public.follows f
                          where f.follower_id = p.uid
                            and f.following_id = n.user_id)
             then n.title::text
             else ''::text
           end,
           lore_private.shared_night_has_ranked(n.id, p.uid)
    from (
      select n0.user_id as uid from public.nights n0 where n0.id = v_night
      union
      select t.tagged_user_id from public.night_tags t where t.night_id = v_night
    ) p
    join public.nights n on n.id = v_night
    join public.users u on u.id = v_ranker
    cross join lateral (
      select tok.user_id, tok.token, tok.environment
      from public.device_tokens tok
      where tok.user_id = p.uid
      order by tok.updated_at desc
      limit 5
    ) d
    where p.uid <> v_ranker
      and lore_private.shared_night_role(n.id, p.uid) is not null
      and lore_private.shared_night_can_read(n.id, p.uid)
      and not lore_private.push_blocked(p.uid, v_ranker)
      and not lore_private.push_blocked(p.uid, n.user_id)
      and not lore_private.shared_night_has_ranked(n.id, p.uid)
      and not exists (select 1 from public.verdict_nudges v
                      where v.night_id = n.id and v.to_user = p.uid)
      and not exists (select 1 from public.verdict_nudge_mutes m
                      where m.user_id = p.uid
                        and (m.night_id is null or m.night_id = n.id))
      and not exists (select 1 from lore_private.rank_take_push_log a
                      where a.night_id = n.id and a.recipient_id = p.uid and a.asked)
      and not exists (select 1 from lore_private.rank_take_push_log l
                      where l.night_id = n.id and l.ranker_id = v_ranker
                        and l.recipient_id = p.uid)
      and (not coalesce(u.is_private, false)
           or exists (select 1 from public.follows f
                      where f.follower_id = p.uid
                        and f.following_id = v_ranker));

  insert into lore_private.rank_take_push_log (night_id, ranker_id, recipient_id, asked)
  select v_night, v_ranker, p.uid,
         not lore_private.shared_night_has_ranked(v_night, p.uid)
         and not exists (select 1 from public.verdict_nudges v
                         where v.night_id = v_night and v.to_user = p.uid)
         and not exists (select 1 from public.verdict_nudge_mutes m
                         where m.user_id = p.uid
                           and (m.night_id is null or m.night_id = v_night))
  from (
    select n.user_id as uid from public.nights n where n.id = v_night
    union
    select t.tagged_user_id from public.night_tags t where t.night_id = v_night
  ) p
  where p.uid <> v_ranker
    and lore_private.shared_night_role(v_night, p.uid) is not null
    and lore_private.shared_night_can_read(v_night, p.uid)
    and not lore_private.push_blocked(p.uid, v_ranker)
    and (not exists (select 1 from public.users ru
                     where ru.id = v_ranker and coalesce(ru.is_private, false))
         or exists (select 1 from public.follows f
                    where f.follower_id = p.uid and f.following_id = v_ranker))
  on conflict do nothing;
end
$body$;

revoke execute on function public.push_targets_for_rank_take(uuid) from public, anon, authenticated;
grant execute on function public.push_targets_for_rank_take(uuid) to service_role;

-- The manual nudge stays. It skips anyone the rank push already asked.
create or replace function lore_private.verdict_nudge_candidates(p_night_id uuid, p_from uuid)
returns table (user_id uuid)
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select distinct p.uid
  from (
    select n.user_id as uid from public.nights n where n.id = p_night_id
    union
    select t.tagged_user_id from public.night_tags t where t.night_id = p_night_id
  ) p
  where p.uid <> p_from
    and lore_private.shared_night_role(p_night_id, p.uid) is not null
    and lore_private.shared_night_can_read(p_night_id, p.uid)
    and not lore_private.block_between(p.uid, p_from)
    and not lore_private.shared_night_has_ranked(p_night_id, p.uid)
    and not exists (select 1 from public.verdict_nudges v
                    where v.night_id = p_night_id and v.to_user = p.uid)
    and not exists (select 1 from public.verdict_nudge_mutes m
                    where m.user_id = p.uid and (m.night_id is null or m.night_id = p_night_id))
    and not exists (select 1 from lore_private.rank_take_push_log a
                    where a.night_id = p_night_id and a.recipient_id = p.uid and a.asked)
$$;

revoke all on function lore_private.verdict_nudge_candidates(uuid, uuid) from public, anon, authenticated;
grant execute on function lore_private.verdict_nudge_candidates(uuid, uuid) to service_role;

do $$
begin
  if to_regprocedure('lore_private.push_notify_webhook()') is not null then
    drop trigger if exists push_rank_takes on public.rank_takes;
    create trigger push_rank_takes
      after insert on public.rank_takes
      for each row execute function lore_private.push_notify_webhook();
  end if;
end $$;

-- Same friend-night push as 20261222140000, except a ranked copy does not
-- go to someone who is on the shared night. Someone who has not ranked
-- gets the rank ask. Someone who already ranked gets no push for that copy.
-- Followers who are not on the night still hear "logged a night".
create or replace function public.push_targets_for_night(p_night_id uuid)
returns table (user_id uuid, token text, environment text,
               actor text, night_id uuid, night_title text)
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $body$
#variable_conflict use_column
declare
  v_author uuid;
  v_logged boolean;
  v_rows   bigint;
begin
  select n.user_id into v_author
  from public.nights n
  where n.id = p_night_id
    and n.visibility = 'public'
    and not lore_private.push_night_is_quiet(n.id);
  if v_author is null then
    return;
  end if;

  perform pg_advisory_xact_lock(hashtextextended('lore.night_push:' || v_author::text, 0));
  v_logged := exists (select 1 from lore_private.night_push_log l where l.night_id = p_night_id);
  if not v_logged and exists (
       select 1
       from lore_private.night_push_log l
       where l.author_id = v_author and l.pushed_at > now() - interval '24 hours'
       having count(*) >= lore_private.param('night_push_daily_cap', 10)
           or count(*) filter (where l.pushed_at > now() - interval '1 hour')
              >= lore_private.param('night_push_hourly_cap', 5)) then
    return;
  end if;

  return query
    select distinct d.user_id, d.token, d.environment,
           u.username::text, n.id, n.title::text
    from public.nights n
    join public.users u on u.id = n.user_id
    join public.follows f on f.following_id = n.user_id
                         and f.follower_id <> n.user_id
    cross join lateral (
      select t.user_id, t.token, t.environment
      from public.device_tokens t
      where t.user_id = f.follower_id
      order by t.updated_at desc
      limit 5
    ) d
    where n.id = p_night_id
      and n.visibility = 'public'
      and not exists (select 1
                      from public.night_tags g
                      where g.night_id = n.id
                        and g.tagged_user_id = f.follower_id)
      and not exists (
        select 1
        from public.nights src
        where src.id = n.tagged_from_night_id
          and (src.user_id = f.follower_id
               or exists (select 1 from public.night_tags g
                          where g.night_id = src.id
                            and g.tagged_user_id = f.follower_id))
      );
  get diagnostics v_rows = row_count;

  if v_rows > 0 and not v_logged then
    insert into lore_private.night_push_log (author_id, night_id) values (v_author, p_night_id);
    delete from lore_private.night_push_log l
    where l.author_id = v_author and l.pushed_at < now() - interval '2 days';
  end if;
end
$body$;

revoke execute on function public.push_targets_for_night(uuid) from public, anon, authenticated;
grant execute on function public.push_targets_for_night(uuid) to service_role;

-- Same digest as 20261214142805, except a ranked copy is not digested to
-- someone who is on the shared night, whether or not they already ranked.
create or replace function public.push_targets_for_shared_night_digest(p_since timestamptz,
                                                                      p_until timestamptz)
returns table (user_id uuid, token text, environment text, actor text, night_id uuid,
               night_title text, photos integer, lines integer, stops integer, others integer,
               more_nights integer)
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  with added as (
    select p.night_id, p.user_id as author, p.created_at, 'photo'::text as kind
    from public.night_photos p
    join public.nights n on n.id = p.night_id
    where p.created_at >= p_since and p.created_at < p_until and p.user_id <> n.user_id
    union all
    select l.night_id, l.user_id, l.updated_at, 'line' from public.night_lines l
    where l.updated_at >= p_since and l.updated_at < p_until
    union all
    select s.night_id, s.user_id, s.created_at, 'stop' from public.night_stop_additions s
    where s.created_at >= p_since and s.created_at < p_until
  ),
  valid as (
    select a.* from added a
    where lore_private.shared_night_role(a.night_id, a.author) is not null
  ),
  recipients as (
    select distinct v.night_id, r.uid
    from (select distinct night_id from valid) v
    cross join lateral (
      select n.user_id as uid from public.nights n where n.id = v.night_id
      union
      select t.tagged_user_id from public.night_tags t where t.night_id = v.night_id
    ) r
    where lore_private.shared_night_role(v.night_id, r.uid) is not null
      and lore_private.shared_night_can_read(v.night_id, r.uid)
  ),
  per_night as (
    select r.uid, r.night_id,
           count(*) filter (where a.kind = 'photo')::int as photos,
           count(*) filter (where a.kind = 'line')::int as lines,
           count(*) filter (where a.kind = 'stop')::int as stops,
           count(*)::int as total,
           (array_agg(a.author order by a.created_at))[1] as first_author,
           count(distinct a.author)::int as authors
    from recipients r
    join valid a on a.night_id = r.night_id
                and a.author <> r.uid
                and not lore_private.block_between(a.author, r.uid)
    group by r.uid, r.night_id
  ),
  ranked as (
    select pn.*,
           row_number() over (partition by pn.uid order by pn.total desc, pn.night_id) as pos,
           count(*) over (partition by pn.uid) as nights
    from per_night pn
  )
  select d.user_id, d.token, d.environment,
         split_part(lore_private.shared_night_name(k.first_author), ' ', 1),
         k.night_id, n.title::text, k.photos, k.lines, k.stops,
         k.authors - 1, (k.nights - 1)::int
  from ranked k
  join public.nights n on n.id = k.night_id
  cross join lateral (
    select t.user_id, t.token, t.environment
    from public.device_tokens t
    where t.user_id = k.uid
    order by t.updated_at desc
    limit 5
  ) d
  where k.pos = 1
    and not exists (
      select 1
      from public.nights src
      where src.id = n.tagged_from_night_id
        and (src.user_id = k.uid
             or exists (select 1 from public.night_tags g
                        where g.night_id = src.id and g.tagged_user_id = k.uid))
    )
$$;

revoke all on function public.push_targets_for_shared_night_digest(timestamptz, timestamptz)
  from public, anon, authenticated;
grant execute on function public.push_targets_for_shared_night_digest(timestamptz, timestamptz)
  to service_role;

-- Self-test (writes nothing).
do $$
declare
  f text;
begin
  foreach f in array array[
    'public.push_targets_for_tag(uuid)',
    'public.push_targets_for_follow(uuid,uuid)',
    'public.push_targets_for_follow_request(uuid,uuid)',
    'public.push_targets_for_rank_take(uuid)',
    'public.push_targets_for_night(uuid)',
    'public.push_targets_for_shared_night_digest(timestamp with time zone, timestamp with time zone)'
  ] loop
    if has_function_privilege('anon', f, 'EXECUTE')
       or has_function_privilege('authenticated', f, 'EXECUTE') then
      raise exception 'Self-test: the app must not be able to call %', f;
    end if;
    if not has_function_privilege('service_role', f, 'EXECUTE') then
      raise exception 'Self-test: push-notify must be able to call %', f;
    end if;
  end loop;
  if has_table_privilege('authenticated', 'lore_private.follow_push_log', 'SELECT')
     or has_table_privilege('authenticated', 'lore_private.tag_push_log', 'SELECT')
     or has_table_privilege('authenticated', 'lore_private.rank_take_push_log', 'SELECT')
     or has_table_privilege('authenticated', 'public.rank_takes', 'SELECT') then
    raise exception 'Self-test: the app must not read the push logs';
  end if;
  if to_regclass('public.follow_requests') is not null
     and exists (
       select 1
       from public.follow_requests r
       join public.users requester on requester.id = r.requester_id
       join public.users target on target.id = r.target_id
       where not exists (
         select 1 from lore_private.follow_push_log l
         where l.actor_id = r.requester_id
           and l.recipient_id = r.target_id
           and l.kind = 'follow_request'
       )
     ) then
    raise exception 'Self-test: a waiting follow request was not recorded';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
