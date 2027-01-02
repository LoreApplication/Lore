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
| `03_reservation_requests.sql` | what a partner venue needs to take requests (five columns on `venues`), `reservation_slots`, `reservation_requests` and its events, the one step function that holds the transition table, the guest's functions (`request_table`, `answer_table_request`, `my_table_requests`, `plan_table_request`), the clock, the cap | Part 5 |
| `04_partner_desk.sql` | how a bar answers without an account: `lore_private.venue_desks` (hashed tokens), `desk_requests`, `desk_answer`, the desk's caps | Part 5 |
| `05_retention.sql` | `lore_private.clean_up_reservations()`: deletes reservations, requests and set times 30 days after their time, with everything that hangs off them, and a desk's old call counts. Scheduled by nothing. | Part 6 |
| `tests/*.sql` | pgTAP drafts, in the style of `supabase/tests/plan_joins.sql`: `reservation_group.sql` (Part 4), `reservation_requests.sql` and `partner_desk.sql` (Part 5), `retention.sql` (Part 6). Not run: see each file's header. | Parts 4, 5, 6 |
| `inbound-email.md` | a design note on forwarding a confirmation to Lore: what it would need, and the privacy question that decides its design. No SQL. Not built. | Part 6 |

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
  a note (decision D2). `lore_private.desk_row` (`04_partner_desk.sql`) is the one place a request becomes
  what a bar is handed: seven keys, the same seven as LoreCore's `PartnerDeskRow`.
- **A desk's token.** Only its SHA-256 is kept. The token is shown once, when the desk is opened, and
  lives in the bar's link.

## Open questions these drafts leave for review

- `01_reservations.sql` lets only a plan's **owner** put a reservation on it. "Noah booked it" on Noah's
  own plan works. A friend who booked for the group on someone else's plan would need the owner to allow
  it, which isn't designed yet.
- **How a bar with no account reaches its desk.** The plan has the bar open a secret link. These drafts
  never grant anything to `anon` (`ReservationBoundaryTests` fails a draft that does), so `desk_requests`
  and `desk_answer` are granted to `service_role` only, and an Edge Function (`partner-desk`, not written)
  would stand in front of them: it takes the token from the link, adds a per-address limit, and passes
  the two functions' answers through. Whether that is one more Edge Function or an `anon` grant with the
  token as the only key is a decision for the database session.
- **A confirmed table is kept while a change is asked for.** Section 12's table sends `confirmed` back to
  `requested` on `ask_to_change` and doesn't say what becomes of the table. Here, and in LoreCore's
  `ReservationRequestRules`, the table stands (`confirmed_for`, `confirmed_party`) until the bar confirms
  the change, and an ask that ends any other way leaves it exactly as it was. While a change is out the
  bar's row shows the new ask only: it is not told "they already have 10:30 PM", which would be an
  eighth thing on the row.
- **Set times.** `reservation_slots` is a table of its own so that reservations never reads a crawl
  table. When the bar-crawl branch has its schema, its stops either write rows here or a view replaces
  this table.
- **The clock.** `lore_private.lapse_table_requests()` is written and not scheduled. A migration would
  schedule it with pg_cron every minute.
- **The clean-up.** `lore_private.clean_up_reservations()` (`05_retention.sql`) is written and not
  scheduled either. A migration would run it once a day with pg_cron. Unlike the plan clean-up it is
  not also run on normal traffic, so on a server without pg_cron nothing would run it: that has to be
  settled before it is a migration.
- **30 days is the plan's number, and nobody has promised it yet.** `docs/privacy-policy.md` says
  nothing about reservations because nothing is collected. The number in `05_retention.sql` and the
  number in the policy have to be the same, in the same PR.
- **"Its time" for a request** is the latest time it was ever about: the time asked for, the bar's
  other time, or the table that stood. A reservation or a set time that a request still points at
  waits for the request, so nothing loses what it points at while it is still there.
- **Set times are cleaned here for now.** When the bar-crawl branch owns its own schema, it may want
  to delete its stops itself, and `05_retention.sql` would stop touching `reservation_slots`.
- **The phone has no clean-up.** The phone's own file keeps a past table until the person removes it
  or signs out. A server rule of 30 days should have the same rule on the phone
  (`docs/universe/reservations.md`, "What was built").
- An offer doesn't restart the clock: the guest has until the request's own `expires_at` to take it.
- `venue_time_zone` is there for a table booked in another city. The app reads a confirmation's wall
  clock in the phone's own time zone in this phase and never sets it.
