# Draft schema for reservations

**Drafts. Not migrations. Never apply.** Nothing in this folder is run by the app, by CI or by an agent.
The feature (branch `universe/reservations`, `docs/universe/reservations.md`) keeps everything on the
phone or in fakes in this phase. These files are the shape a server store would take, written down so
it can be reviewed by reading.

- Every `.sql` file here starts with `-- DRAFT. Not a migration. Never apply. See docs/universe/reservations.md.`
- `supabase/migrations/`, `supabase/held/` and `supabase/tests/` are what `db-tests.yml` reads. It does
  not read `supabase/drafts/`, so these files are inert there.
- `ReservationBoundaryTests` (LoreCore) fails if any file under `supabase/migrations/` mentions a
  reservation, and if a draft is missing its first line.

## The files, in the order they would be applied

| File | What it holds | Written in |
| --- | --- | --- |
| `01_reservations.sql` | `public.reservations`, `lore_private.is_on_plan`, row level security, `public.plan_reservation(p_plan)` | Part 1 (this commit) |
| `02_reservation_group.sql` | `reservation_changes`, `reservation_seen`, the change, cancel, seen and list functions, the block trigger | Part 4 |
| `03_reservation_requests.sql` | what a partner venue needs to take requests, `reservation_requests` and its events, the guest's functions | Part 5 |
| `04_partner_desk.sql` | how a bar answers without an account: desk tokens, `desk_requests`, `desk_answer`, rate limits | Part 5 |
| `05_retention.sql` | deletes reservations and requests 30 days after their time | Part 6 |
| `tests/*.sql` | pgTAP drafts, in the style of `supabase/tests/plan_joins.sql` | Parts 4, 5, 6 |
| `inbound-email.md` | a design note on forwarding a confirmation to Lore. No SQL. | Part 6 |

They follow `20261220120100_plan_joins.sql` and `20261228123000_nights_people_can_join.sql`: `revoke all`
first, column-level grants, helpers in `lore_private`, never `anon` on a table.

## What has to be true before any of this becomes a migration

1. Ben and Noah have answered decisions D1 to D8 in `docs/universe/reservations.md`, section 4, and the
   answers are written into `docs/emotion-guardrails.md`.
2. `docs/privacy-policy.md` and `docs/app-store.md` name the new data types (reservation details, and
   requests sent to a venue), and the PR says **New data type**.
3. The venue form in `docs/venue-pilot.md` has its new paragraph on what a bar sees of a request
   (decision D2).
4. A database session has reviewed the drafts, moved them to `supabase/migrations/` as new timestamped
   files, and put their pgTAP tests in `supabase/tests/`. Agents on this branch do not do that.
5. `SupabaseReservationStore` exists against LoreCore's `ReservationStore` protocol and passes the same
   store tests as `InMemoryReservationStore`.

## What is never in this schema

- **The confirmation number, the manage link and the name on the booking.** They stay on the booker's
  phone, in the Keychain (decision D3). `01_reservations.sql` has no column for them, and no later file
  may add one.
- **Who has or hasn't seen a change, as something anyone can read.** `reservation_seen` (Part 4) is
  readable only by the person it is about.
- **Anything that lets a bar learn who is in a group.** A bar gets a first name, a party size, a time and
  a note (decision D2).

## Open questions these drafts leave for review

- `01_reservations.sql` lets only a plan's **owner** put a reservation on it. "Noah booked it" on Noah's
  own plan works. A friend who booked for the group on someone else's plan would need the owner to allow
  it, which isn't designed yet.
- `venue_time_zone` is there for a table booked in another city. The app reads a confirmation's wall
  clock in the phone's own time zone in this phase and never sets it.
