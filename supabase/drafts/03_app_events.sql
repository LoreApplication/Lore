-- DRAFT, not applied. First-party product events for the weekly scorecard
-- (launch checklist 0.5 and 1.5): signups, first night, invites sent, weekly active.
-- First-party only: no third parties, no device ids. Users can write their own events
-- and can't read anyone's; the scorecard reads them from the dashboard.
-- PRIVACY: add "Product Interaction" (app functionality/analytics, linked, not tracking)
-- to the App Store privacy answers and one line to the privacy policy before shipping.

create table if not exists public.app_events (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  name text not null check (name in (
    'signup', 'app_open', 'night_logged', 'invite_sent', 'tag_invite_sent', 'share_card_sent'
  )),
  props jsonb not null default '{}'::jsonb check (pg_column_size(props) <= 2048),
  created_at timestamptz not null default now()
);
create index if not exists app_events_name_created_idx on public.app_events (name, created_at);
create index if not exists app_events_user_idx on public.app_events (user_id);

alter table public.app_events enable row level security;

create policy app_events_insert_own on public.app_events
  for insert to authenticated
  with check (user_id = (select auth.uid()));

revoke all on public.app_events from anon, authenticated;
grant insert on public.app_events to authenticated;
-- No SELECT policy and no SELECT grant: nobody reads events through the API.
