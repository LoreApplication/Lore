-- DRAFT. Not a migration. Never apply. See docs/universe/reservations.md.
--
-- The partner desk: how a bar reads and answers its table requests without an account.
-- (Branch universe/reservations, behind LaunchFlags.reservationRequests, off in every build. Part 5.)
--
-- No new data type beyond 03_reservation_requests.sql's. A desk is a secret link a bar is handed
-- when it signs the form in docs/venue-pilot.md.
--
-- What it stores:
--   lore_private.venue_desks   one row per link: the bar it is for, the SHA-256 of its token, when it
--                              was made and when it was taken away. The token itself is never stored:
--                              it is shown once, when the desk is opened, and is in the bar's link.
--   lore_private.desk_calls    how many times each desk read and answered, by minute, for the caps.
--   No client role can read or write either.
--
-- What a bar gets (decision D2), and ALL it gets, is what LoreCore's PartnerDeskRow has:
--   id, first_name, party_size, time, note, slot_label, status.
-- It never gets requested_by, plan_id, the asker's account name, anyone else on the plan, the events,
-- or another bar's requests. lore_private.desk_row is the one place a request becomes a row, and
-- `PartnerDeskRowTests` (LoreCore) holds the app to the same seven.
--
-- The rules:
--   - A token is 64 lowercase hex characters. One that isn't, one that is unknown and one whose desk
--     was closed all get the same null, so a link can't be used to find out which bars have a desk.
--   - A desk reads and answers only its own bar's requests. Another bar's request is 'not_found',
--     the same as one that doesn't exist.
--   - A bar's steps are 'confirm', 'offer' (with a time), 'cant_do' and 'cancel'. Which may follow
--     what is 03's lore_private.table_request_step: the same function the guest's steps go through,
--     so the two sides can't disagree, and two answers at once leave one winner.
--   - At most 600 reads and 120 answers per desk in an hour (public.algo_params).
--   - NEVER anon, here as everywhere in these drafts. desk_requests and desk_answer are for
--     service_role only. A bar with no account reaches them through an Edge Function (not written:
--     `partner-desk`), which takes the token from the bar's link, adds a per-address limit, and
--     answers with exactly what these two return. See README.md, open questions.
--
-- Follows 03_reservation_requests.sql, which it needs (reservation_requests, reservation_slots,
-- lore_private.table_request_step), and 20261213235415_engagement_core.sql (lore_private.param).
-- Only creates its own objects. Safe to run again, when it is one day run.

create schema if not exists lore_private;

-- Desks -------------------------------------------------------------------------------------------------------
create table if not exists lore_private.venue_desks (
  id          uuid primary key default gen_random_uuid(),
  venue_id    uuid not null references public.venues (id) on delete cascade,
  -- sha256 of the token, which is never stored.
  token_hash  bytea not null unique,
  -- "The host stand's iPad": for whoever hands links out. Never shown to a guest.
  label       text null,
  created_at  timestamptz not null default now(),
  revoked_at  timestamptz null,
  constraint venue_desks_token_hash check (octet_length(token_hash) = 32),
  constraint venue_desks_label check (label is null or char_length(label) between 1 and 80)
);

create index if not exists venue_desks_venue_idx on lore_private.venue_desks (venue_id);

alter table lore_private.venue_desks enable row level security;
revoke all on table lore_private.venue_desks from public, anon, authenticated;

-- One row per desk, kind of call and minute; the old ones are deleted on the next call.
create table if not exists lore_private.desk_calls (
  desk_id uuid not null references lore_private.venue_desks (id) on delete cascade,
  kind    text not null,
  minute  timestamptz not null,
  calls   integer not null,
  primary key (desk_id, kind, minute)
);

alter table lore_private.desk_calls enable row level security;
revoke all on table lore_private.desk_calls from public, anon, authenticated;

insert into public.algo_params (key, value, later_value, note) values
  ('hourly_cap_desk_reads',   600, 600, 'Times one partner desk can read its table requests in an hour'),
  ('hourly_cap_desk_answers', 120, 120, 'Answers one partner desk can give to table requests in an hour')
on conflict (key) do nothing;


-- Opening and closing a desk --------------------------------------------------------------------------------
-- Run by hand, as postgres, when a bar signs the form. Returns the token, ONCE: it goes into the
-- bar's link and nowhere else. 244 random bits from gen_random_uuid, as 64 hex characters.
create or replace function lore_private.open_venue_desk(p_venue uuid, p_label text default null)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_token text := pg_catalog.replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
begin
  if not exists (select 1 from public.venues v where v.id = p_venue and v.takes_requests) then
    raise exception 'That venue does not take table requests.' using errcode = '23514';
  end if;
  insert into lore_private.venue_desks (venue_id, token_hash, label)
  values (p_venue, pg_catalog.sha256(pg_catalog.convert_to(v_token, 'UTF8')),
          nullif(pg_catalog.btrim(pg_catalog.left(coalesce(p_label, ''), 80)), ''));
  return v_token;
end $$;

-- A closed desk's link stops working at once and is never reopened: a new desk is a new link.
create or replace function lore_private.close_venue_desk(p_desk uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  update lore_private.venue_desks d set revoked_at = pg_catalog.now()
  where d.id = p_desk and d.revoked_at is null;
$$;

revoke all on function lore_private.open_venue_desk(uuid, text) from public, anon, authenticated, service_role;
revoke all on function lore_private.close_venue_desk(uuid) from public, anon, authenticated, service_role;


-- Whose desk a token is -----------------------------------------------------------------------------------------
-- The desk a token opens, or nothing: for a token that isn't 64 hex characters, one nobody was
-- handed, and one whose desk was closed or whose bar stopped taking requests.
create or replace function lore_private.desk_for(p_token text)
returns lore_private.venue_desks
language sql
stable
security definer
set search_path = ''
as $$
  select d.*
  from lore_private.venue_desks d
  join public.venues v on v.id = d.venue_id
  where p_token ~ '^[0-9a-f]{64}$'
    and d.token_hash = pg_catalog.sha256(pg_catalog.convert_to(p_token, 'UTF8'))
    and d.revoked_at is null
    and v.is_active and v.takes_requests;
$$;

revoke all on function lore_private.desk_for(text) from public, anon, authenticated;

-- Counts one call by a desk, and says whether it is inside the cap. As 03's count_hourly_write.
create or replace function lore_private.count_desk_call(p_desk uuid, p_kind text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_minute timestamptz := pg_catalog.date_trunc('minute', pg_catalog.now());
  v_used   bigint;
begin
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('lore.desk_calls:' || p_kind || ':' || p_desk::text, 0));
  delete from lore_private.desk_calls c
  where c.desk_id = p_desk and c.kind = p_kind and c.minute < v_minute - interval '1 hour';
  insert into lore_private.desk_calls as c (desk_id, kind, minute, calls)
  values (p_desk, p_kind, v_minute, 1)
  on conflict (desk_id, kind, minute) do update set calls = c.calls + 1;
  select pg_catalog.sum(c.calls) into v_used
  from lore_private.desk_calls c
  where c.desk_id = p_desk and c.kind = p_kind;
  return v_used <= lore_private.param('hourly_cap_desk_' || p_kind, 'Infinity');
end $$;

revoke all on function lore_private.count_desk_call(uuid, text) from public, anon, authenticated;


-- A request as a bar sees it --------------------------------------------------------------------------------
-- The ONE place a request becomes what a bar is handed. Seven keys, LoreCore's PartnerDeskRow's, and
-- nothing else may ever be added here without decision D2 changing first. The time is the one on the
-- table now: the bar's own offer while one is out, else the time asked for.
create or replace function lore_private.desk_row(p_request uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
           'id', q.id,
           'first_name', q.first_name,
           'party_size', q.party_size,
           'time', case when q.status = 'alternate_offered' then coalesce(q.offered_for, q.requested_for)
                        else q.requested_for end,
           'note', q.note,
           'slot_label', s.label,
           'status', q.status)
  from public.reservation_requests q
  left join public.reservation_slots s on s.id = q.slot_id
  where q.id = p_request;
$$;

revoke all on function lore_private.desk_row(uuid) from public, anon, authenticated;


-- public.desk_requests(p_token) ---------------------------------------------------------------------------------
-- The bar's inbox: its own requests whose evening isn't over (12 hours after the time, as a
-- reservation is over), what is still open first (asked, offered or confirmed), then by time. Null
-- for a token that opens no desk. {"ok": false, "problem": "too_many"} past the cap.
drop function if exists public.desk_requests(text);
create function public.desk_requests(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  d lore_private.venue_desks := lore_private.desk_for(p_token);
begin
  if d.id is null then
    return null;
  end if;
  if not lore_private.count_desk_call(d.id, 'reads') then
    return jsonb_build_object('ok', false, 'problem', 'too_many');
  end if;
  return jsonb_build_object('ok', true, 'requests', coalesce((
    select jsonb_agg(lore_private.desk_row(q.id)
                     order by (q.status in ('cant_do', 'withdrawn', 'cancelled_by_venue', 'expired')),
                              q.requested_for, q.id)
    from public.reservation_requests q
    where q.venue_id = d.venue_id
      and q.requested_for > pg_catalog.now() - interval '12 hours'), '[]'::jsonb));
end $$;


-- public.desk_answer(p_token, p_request, p_action, p_time, p_note) ----------------------------------------------
-- One answer from the bar: 'confirm', 'offer' (p_time is the other time), 'cant_do' or 'cancel',
-- with a note for the guest when there is one. {"ok": true, "request": {the row}} when it was taken,
-- else {"ok": false, "problem": "..."} with the row as it stands now, so the desk can redraw: the
-- guest may have moved first. 'not_found' for a request that is another bar's, the same as for one
-- that doesn't exist. A guest's step ('withdraw' and the rest) is 'not_your_step' here. Null for a
-- token that opens no desk.
drop function if exists public.desk_answer(text, uuid, text, timestamptz, text);
create function public.desk_answer(p_token text, p_request uuid, p_action text, p_time timestamptz default null,
                                   p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  d         lore_private.venue_desks := lore_private.desk_for(p_token);
  v_problem text;
begin
  if d.id is null then
    return null;
  end if;
  if not lore_private.count_desk_call(d.id, 'answers') then
    return jsonb_build_object('ok', false, 'problem', 'too_many');
  end if;
  if p_request is null or not exists (select 1 from public.reservation_requests q
                                      where q.id = p_request and q.venue_id = d.venue_id) then
    return jsonb_build_object('ok', false, 'problem', 'not_found');
  end if;
  if p_action is null or p_action not in ('confirm', 'offer', 'cant_do', 'cancel') then
    return jsonb_build_object('ok', false, 'problem', 'not_your_step');
  end if;
  v_problem := lore_private.table_request_step(p_request, p_action, 'venue', p_time, null, p_note);
  if v_problem is not null then
    return jsonb_build_object('ok', false, 'problem', v_problem, 'request', lore_private.desk_row(p_request));
  end if;
  return jsonb_build_object('ok', true, 'request', lore_private.desk_row(p_request));
end $$;

-- Never anon, and not the signed-in app either: a guest has no business at a desk. The Edge Function
-- that stands in front of these runs as service_role.
revoke all on function public.desk_requests(text) from public, anon, authenticated;
revoke all on function public.desk_answer(text, uuid, text, timestamptz, text) from public, anon, authenticated;
grant execute on function public.desk_requests(text) to service_role;
grant execute on function public.desk_answer(text, uuid, text, timestamptz, text) to service_role;
