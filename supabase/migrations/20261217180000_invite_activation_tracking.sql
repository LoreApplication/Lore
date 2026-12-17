-- 20261217180000_invite_activation_tracking.sql
--
-- Invite and activation tracking (backlog #13): per inviter, how many people
-- they invited, how many of those made an account, and how many activated.
-- For Ben and Noah only (the dinner and the $100 payouts).
--
-- NOT APPLIED. Ben applies it by hand in the Supabase SQL editor, as postgres,
-- after review. Nothing in the app or CI applies it to live; CI only applies it
-- to a throwaway local database to run the tests.
--
-- Tests: supabase/tests/invite_activation_tracking.sql (pgTAP).
--
-- What it adds (and nothing else)
--   public.invite_activation_stats()
--     returns table (inviter_id            uuid,
--                    username              text,
--                    invites_sent          bigint,
--                    accounts_made         bigint,
--                    activated_count       bigint,
--                    activated_invitee_ids uuid[])
--     LANGUAGE sql, STABLE (Postgres refuses any write inside it), SECURITY
--     DEFINER, search_path pinned to pg_catalog, public, every table name
--     schema-qualified. No arguments.
--     One row per existing account that has invited at least one person,
--     ordered by activated_count desc, accounts_made desc, invites_sent desc,
--     username. People who invited nobody get no row.
--
-- Who can call it
--   service_role only (the founders' dashboard role), the same model as
--   push_targets_for_night in 20261208070100_device_tokens.sql. EXECUTE is
--   revoked from PUBLIC, anon and authenticated, so no signed-in user and no
--   anonymous caller can read anyone's invite or activation numbers. It is a
--   function, not a view or table, so there are no table privileges
--   (TRUNCATE, TRIGGER, REFERENCES, SELECT) to revoke and nothing reads around
--   row level security: the only way in is EXECUTE, which only service_role
--   has. postgres (the owner) can run it from the SQL editor.
--
-- What it returns, and what it never returns
--   The inviter's id and username (so the right person gets paid), the three
--   counts, and the ids of the activated invitees (only so a payout can be
--   checked against real accounts before money moves). Never phone numbers,
--   phone hashes, emails, invite codes, claim tokens, display names, night
--   titles, or any invitee's name.
--
-- Definitions (and why)
--   What the server records about an invitation:
--     * public.invites: one row per code redemption, written by
--       redeem_invite() when a new login signs up with someone's invite code
--       (invitee_id, inviter_id, code_used, created_at). It is written before
--       the public.users profile row, and users_require_invite refuses a
--       profile without one, so every account has exactly one.
--     * public.pending_night_tags: someone not yet on Lore added to one of the
--       inviter's nights; the app sends them an invite link with a claim
--       token. claimed_by / claimed_at are set when they join and claim it.
--   The server does NOT record shares, texts, link opens or invite-code
--   copies. So "invites sent" cannot be the number of times someone shared
--   their link; it can only count invitations the server has a row for.
--
--   invites_sent: distinct people the inviter invited, from the rows above:
--     * every person who redeemed the inviter's code (by invitee id), whether
--       or not they finished making a profile, plus
--     * every person the inviter added to a night as a pending tag, counted
--       once: a claimed row is the claimer's account (so someone who both
--       claimed the inviter's tag and used their code counts once); an
--       unclaimed row with a phone hash is that hash (added to three nights is
--       one person; if any row with the same hash was claimed, it is that
--       claimer); an unclaimed row with no phone hash is one person. Expired
--       rows still count: the invitation was sent.
--     The phone hash is only compared, never returned.
--   accounts_made: people who redeemed the inviter's code and have a
--     public.users profile today (a finished signup). The invites table is
--     the record of who brought whom, and it holds one inviter per account,
--     so an account is credited to exactly one inviter and is never paid
--     twice. If an account somehow had two invites rows, the earliest wins.
--     A pending-tag claimer who signed up with someone else's code counts as
--     that other person's account, but still in this inviter's invites_sent.
--   activated_count: accounts_made where, within 30 days of signup
--     (users.created_at; invites.created_at if that is null), measured as 720
--     hours so the window does not move with the session's time zone, and
--     inclusive of the exact 30-day mark, BOTH:
--     (a) the invitee posted at least 2 nights: public.nights rows they own
--         (user_id = invitee) with created_at inside the window. Nights other
--         people posted, including ones the invitee is tagged on, do not
--         count. Private nights and "Rank it too" copies are nights they
--         posted, so they count.
--     (b) the invitee tagged at least one friend who accepted: a
--         public.night_tags row made inside the window (created_at), tagged
--         by the invitee, on a night the invitee owns, of another account,
--         where today
--           * the tag is still there. Tags have no accepted or pending state
--             (a row exists or it doesn't); the only way a tagged person says
--             no is leave_night, which deletes their tag, so a tag still
--             present is one they kept. A person added as a pending night tag
--             only becomes a night_tags row when they join and claim it, so an
--             unclaimed pending tag never counts;
--           * the two are friends through an accepted follow, in either
--             direction (a public.follows row). A follow request still waiting
--             (public.follow_requests) is not accepted and does not count, and
--             neither does a stranger with no follow at all;
--           * neither has blocked the other (public.blocks).
--   activated_invitee_ids: those invitees' ids, sorted, '{}' when none.
--
--   Deleted accounts. delete_my_account deletes the person's invites rows in
--   both directions, and deleting the login cascades the invitee's row, so a
--   deleted invitee drops out of all three counts (counts can go down). A
--   pending tag they claimed keeps claimed_at with claimed_by set to null, so
--   it still counts once in invites_sent (by its phone hash, or as its own
--   row). A deleted inviter has no profile and so no row, and their invitees
--   are credited to nobody. Rows with no inviter are ignored.
--
-- Open questions for Ben and Noah (also in the PR)
--   * invites_sent undercounts: shares and link opens are not recorded, a
--     pending tag the inviter removed (or whose night was deleted) is gone,
--     and an unclaimed pending tag without a phone hash for someone who later
--     joined with the code (without claiming) counts twice.
--   * Should tagging the inviter count as the friend tag? Today it does
--     (signing up with a code follows the inviter), which an inviter could use
--     to activate a sock-puppet account.
--   * Should activation be final once reached? Today it is recomputed on
--     every call, so it can be lost later (the friend leaves the night,
--     unfollows, blocks, or either account is deleted).
--
-- Migration rules followed: no explicit begin/commit (the runner wraps the
-- file); safe to re-run (create or replace; revoke and grant are idempotent);
-- drops nothing, writes no rows, and changes no existing table, policy, grant
-- or function.

-- 0. Guard: everything the function reads must already exist. ---------------------
do $$
declare
  t text;
begin
  foreach t in array array['users', 'invites', 'nights', 'night_tags', 'pending_night_tags',
                           'follows', 'blocks'] loop
    if to_regclass('public.' || t) is null then
      raise exception 'public.% is missing; invite_activation_stats expects every earlier file in supabase/migrations applied. Nothing was changed.', t;
    end if;
  end loop;
end $$;


-- 1. The function ----------------------------------------------------------------------
create or replace function public.invite_activation_stats()
returns table (
  inviter_id            uuid,
  username              text,
  invites_sent          bigint,
  accounts_made         bigint,
  activated_count       bigint,
  activated_invitee_ids uuid[]
)
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  with redemptions as (
    -- One row per invitee: the earliest invite they redeemed. Rows with no
    -- inviter (a deleted inviter, or accounts made outside the invite flow)
    -- and self-invites are ignored.
    select distinct on (i.invitee_id)
           i.inviter_id as r_inviter,
           i.invitee_id as r_invitee,
           (u.id is not null) as r_has_account,
           coalesce(u.created_at, i.created_at) as r_signup_at
    from public.invites i
    left join public.users u on u.id = i.invitee_id
    where i.inviter_id is not null
      and i.invitee_id is not null
      and i.invitee_id <> i.inviter_id
    order by i.invitee_id, i.created_at nulls last, i.id
  ),
  pending_people as (
    -- One key per invited person (see the header): the claimer's account, else
    -- the account that claimed another row with the same phone hash, else the
    -- phone hash, else the row itself.
    select p.inviter_id as p_inviter,
           coalesce(
             'u:' || p.claimed_by::text,
             'u:' || (select min(q.claimed_by::text)
                      from public.pending_night_tags q
                      where q.inviter_id = p.inviter_id
                        and q.phone_hash = p.phone_hash
                        and q.claimed_by is not null),
             'h:' || p.phone_hash,
             'r:' || p.id::text
           ) as p_key
    from public.pending_night_tags p
  ),
  sent as (
    select r.r_inviter as s_inviter, 'u:' || r.r_invitee::text as s_key
    from redemptions r
    union
    select pp.p_inviter, pp.p_key
    from pending_people pp
  ),
  accounts as (
    select r.r_inviter as a_inviter,
           r.r_invitee as a_invitee,
           (
             -- (a) at least 2 of their own nights posted inside the window
             (select count(*)
              from public.nights n
              where n.user_id = r.r_invitee
                and n.created_at >= r.r_signup_at
                and n.created_at <= r.r_signup_at + interval '720 hours') >= 2
             and
             -- (b) at least one friend tag, made inside the window, still there,
             --     with an accepted follow either way and no block either way
             exists (
               select 1
               from public.night_tags t
               join public.nights tn on tn.id = t.night_id
               where t.tagged_by = r.r_invitee
                 and tn.user_id = r.r_invitee
                 and t.tagged_user_id <> r.r_invitee
                 and t.created_at >= r.r_signup_at
                 and t.created_at <= r.r_signup_at + interval '720 hours'
                 and exists (select 1
                             from public.follows f
                             where (f.follower_id = r.r_invitee and f.following_id = t.tagged_user_id)
                                or (f.follower_id = t.tagged_user_id and f.following_id = r.r_invitee))
                 and not exists (select 1
                                 from public.blocks b
                                 where (b.blocker_id = r.r_invitee and b.blocked_id = t.tagged_user_id)
                                    or (b.blocker_id = t.tagged_user_id and b.blocked_id = r.r_invitee))
             )
           ) as a_activated
    from redemptions r
    where r.r_has_account
  ),
  per_inviter as (
    select s.s_inviter as k_inviter,
           count(*) as k_sent,
           (select count(*) from accounts a where a.a_inviter = s.s_inviter) as k_made,
           (select count(*) from accounts a where a.a_inviter = s.s_inviter and a.a_activated) as k_activated,
           coalesce((select array_agg(a.a_invitee order by a.a_invitee)
                     from accounts a
                     where a.a_inviter = s.s_inviter and a.a_activated),
                    '{}'::uuid[]) as k_ids
    from sent s
    group by s.s_inviter
  )
  select k.k_inviter, u.username::text, k.k_sent, k.k_made, k.k_activated, k.k_ids
  from per_inviter k
  join public.users u on u.id = k.k_inviter
  order by k.k_activated desc, k.k_made desc, k.k_sent desc, u.username, k.k_inviter;
$$;

comment on function public.invite_activation_stats() is
  'Backlog #13. Per inviter: invites_sent, accounts_made, activated_count (2 own nights and 1 accepted friend tag within 30 days of signup). service_role only. Definitions: supabase/migrations/20261217180000_invite_activation_tracking.sql.';


-- 2. Grants: service_role only ---------------------------------------------------------
-- New functions are executable by PUBLIC, and Supabase's default privileges
-- also grant anon and authenticated; take all of that back. service_role gets
-- EXECUTE (granting it again also restores it if a re-run's revoke ever
-- reached it). postgres owns the function and keeps it.
revoke all on function public.invite_activation_stats() from public, anon, authenticated;
grant execute on function public.invite_activation_stats() to service_role;


-- 3. Self-test (reads only; a failure undoes the whole file) -----------------------------
do $$
declare
  v_fn oid := to_regprocedure('public.invite_activation_stats()')::oid;
begin
  if v_fn is null then
    raise exception 'Self-test: public.invite_activation_stats() is missing';
  end if;
  if not (select p.prosecdef and p.provolatile = 's' from pg_proc p where p.oid = v_fn) then
    raise exception 'Self-test: invite_activation_stats should be SECURITY DEFINER and STABLE';
  end if;
  if not exists (select 1 from pg_proc p, unnest(coalesce(p.proconfig, '{}'::text[])) as c(setting)
                 where p.oid = v_fn and c.setting = 'search_path=pg_catalog, public') then
    raise exception 'Self-test: invite_activation_stats search_path should be pg_catalog, public';
  end if;
  if exists (select 1 from pg_proc p, aclexplode(p.proacl) as a
             where p.oid = v_fn and a.grantee = 0 and a.privilege_type = 'EXECUTE')
     or (select p.proacl is null from pg_proc p where p.oid = v_fn) then
    raise exception 'Self-test: PUBLIC can execute invite_activation_stats';
  end if;
  if has_function_privilege('anon', v_fn, 'EXECUTE')
     or has_function_privilege('authenticated', v_fn, 'EXECUTE')
     or not has_function_privilege('service_role', v_fn, 'EXECUTE') then
    raise exception 'Self-test: invite_activation_stats grants are wrong (service_role only)';
  end if;
  -- It runs against the real tables (and writes nothing).
  perform count(*) from public.invite_activation_stats();
end $$;

-- Let PostgREST see the new function straight away (for the dashboard's rpc call).
notify pgrst, 'reload schema';
