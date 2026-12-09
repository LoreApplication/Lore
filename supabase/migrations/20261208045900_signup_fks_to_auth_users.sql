-- APPLIED to uuvmkntzriiwnrqbjdtg on 2026-12-08 (before the RLS file).
-- redeem_invite (20261208050000_rls_policies) writes invites and follows before the
-- public.users profile row exists, so these two keys must point at auth.users.
-- See docs/security-rls.md: "invites.invitee_id and follows.follower_id must NOT reference public.users".
alter table public.invites drop constraint if exists invites_invitee_id_fkey;
alter table public.invites add constraint invites_invitee_id_fkey
  foreign key (invitee_id) references auth.users (id) on delete cascade;
alter table public.follows drop constraint if exists follows_follower_id_fkey;
alter table public.follows add constraint follows_follower_id_fkey
  foreign key (follower_id) references auth.users (id) on delete cascade;
