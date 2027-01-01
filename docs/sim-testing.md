# Simulator tests: real-user journeys and chaos

`LoreAppUITests` drives the app on an iPhone simulator the way people use it: signing up, logging
and ranking nights, browsing the feed, tagging friends, losing signal, saying no to permissions.
It runs against an **in-memory fake Supabase** inside the app, so it needs no account, no network
and no database, and it can never touch live Supabase.

Unit tests (`LoreAppTests`) and screenshot runs (`-LoreShotScreen`, `-LorePhotoShots`) can't reach it
either: `LiveServerBlock` (`LoreApp/FakeServer.swift`) is on from launch and refuses the live host on the
phone. A test that needs an answer registers a stub (`StubNetwork`), which is asked first.

## Fake-server mode

A Debug build launched with `-LoreFakeServer <scenario>` swaps the network for a fake
(`LoreApp/FakeServer.swift`, scenarios in `LoreApp/FakeServerSeed.swift`; both compile only in
Debug):

- `SupabaseAPI` points at `https://fake-supabase.lore.invalid`. A `URLProtocol` answers every
  `URLSession.shared` request in the app: PostgREST tables (filters, `or=`, order, limit/offset,
  embedded selects like `stops(*)` and `users!night_tags_tagged_user_id_fkey(...)`, `Prefer`
  upserts), the RPCs the app calls, Auth (sign-up, log in, refresh) and Storage (uploads, public
  and signed photo URLs, drawn placeholder images). Requests to any other host, the live project
  included, fail on the phone with "can't connect" and are never sent.
- Row level security is modelled on the real policies: `users` returns only your own row, other
  people come from `public_profiles`, private accounts' nights only reach followers, blocks hide
  both ways, writes are checked per owner.
- Unknown columns and tables fail the way PostgREST does (`42703`, `PGRST204`, `PGRST205`), so an
  app typo shows up in these tests too.
- Writes (log a night, rank, tag, like, comment, follow, accept a request, go private) change the
  in-memory tables for the rest of that launch. Every launch starts from a clean phone: the
  app's defaults and Application Support are wiped, then the scenario's session is put back.
- Place search uses a made-up gazetteer (`FakePlaces`), not MapKit.
- With `LORE_SIM_OUT` set, the app writes `app-errors.jsonl` (every row it sent to `app_errors`),
  `hangs.log` (main thread blocked for more than 5 s) and `outbox.jsonl` (each invite text it
  handed to Messages or the share sheet: the simulator can't text, so this is how a test reads
  the link) there.
- Two phones, one server: with `LORE_FAKE_STATE_FILE` set (a journey sets `keepsServerState`),
  the tables and accounts are written to that file after every write and read back at the next
  launch. The phone itself is still wiped on every launch, so the next launch is a fresh install
  that finds what the last one wrote.
- `-LoreFakeContacts "Sam Okafor:+12125550177"` gives the phone a made-up address book with
  Contacts access already on. Without it the real address book and permission are used.
- Invite claims: `pending_night_tags` and `claim_pending_night_tag` follow
  `20261213225931_pending_night_tags.sql` (RLS, column grants, defaults, the 50 cap, every
  branch of the claim). `InviteLoopFakeServerTests` checks them.
- `FakeServerTests` (in LoreAppTests, so in every build-and-test run) fails if fake mode could
  reach the live base URL, and checks the fake answers the real `SupabaseAPI` correctly.

### Scenarios

| Scenario | Signed in as | What's there |
|---|---|---|
| `new` | nobody | Open sign-up (no invite code required); an optional invite link with `LOREFAKE` (Maya's) credits and follows Maya |
| `empty` | `newbie` | 0 nights, follows 3 |
| `regular` | `alex` | 8 nights, follows 6 (incl. private `kai`), 3 followers, 1 incoming request, tagged on Maya's latest night |
| `power` | `jules` | 60 nights, follows 10, a feed several pages long, 2 incoming requests |
| `private` | `robin` | a private account, 8 nights, 2 incoming requests (Omar, Zoe), 1 sent (Theo) |
| `noah` | `noah` | 2 nights, follows Maya and Leo (who follow back), invite code `NOAHFAKE9`: the inviter in the invite journey |

Everyone: 12 made-up people (Maya Chen, Leo Park, ... `kai` and `theo` are private), each with
nights, stops, photos and likes. Maya's "Dumplings, then dancing" (last night, 2 photos, 4 likes,
2 comments) tops every feed. The signed-in account's #1 night is "Best night of the year".
Passwords are `lorefake1`, emails `<username>@fake.lore`. Data is the same on every run.

To look around by hand: in Xcode, edit the `LoreSimTests` scheme → Run → Arguments, tick
`-LoreFakeServer regular` (or change the scenario), and run on a simulator.

## The journeys (`LoreAppUITests/PersonaJourneyTests.swift`)

1. **New user's first night**: sign up with an invite, the intro, log a 2-stop night, rank it, the
   page after it says "Your first night", "Who was there?" offers the inviter, the night is on Profile → Nights.
2. **Power user** (60 nights): feed, like, scroll several pages, Profile counts 60, edit the #1
   night's name, re-rank it, the list shows the new name.
3. **Four-stop night**: 4 stops, photos on two of them (system photo picker), rank, tag Maya plus
   "Grandma Rose" (not on Lore), the night's own page shows both and nothing failed to save.
   **A night half finished** (`UnfinishedNightTests`, with the personas): the X's Finish later closes a
   half-logged night, and + opens it again as it was.
4. **Private account**: starts private, accepts one of two requests, goes public (the rest are
   accepted), goes private again.
5. **Offline mid-log**: the connection drops while logging; ranking still works, the banner says
   the night didn't save and why, the night stays on the phone; back online, the feed and likes work.
   **Opened offline** (`OfflineOpenTests`, with the personas): Lore is used once, closed, and opened with no
   connection. Your nights and the feed are there under "No connection. Showing your last update.",
   a night is logged and ranked, and it is sent once the connection is back.
6. **Permissions denied**: location and contacts denied; the feed loads, Find Friends says contact
   access is off, and a night with a photo still logs (Lore uses the out-of-process photo picker,
   which needs no library permission, so there is no photos prompt to deny). iOS keeps its answers
   between tests, so a test with `allowsPermissions = false` first takes back what an earlier test on
   the same simulator allowed (`forgetPermissionsIfDenying`).
7. **Largest text + VoiceOver labels**: Accessibility XXXL; the tabs, like, comments, close, date,
   search and rank controls have labels and can be reached; every on-screen button on feed,
   profile, logging and the reveal has a VoiceOver label (any without one fails the test and is
   listed in `unlabeled-buttons.txt`).
   **Back out of ranking** (`BackOutOfRankingTests`): the first question goes back to the night's page
   with everything on it, a stop is added, and it's ranked after all.

8. **A friend joins from an invite** (`InvitedFriendJourneyTests.swift`): Noah logs a night and
   adds Sam from his contacts (not on Lore); the invite text has the link with Noah's code and
   Sam's claim token. A fresh install opens `lore://invite/CODE?t=TOKEN`, Sign up carries the code
   filled in, Sam signs up (18+), the night is claimed and opens at once, and closing
   it ends sign-up. Sam sees it in his feed as a night he
   was at, adds it and finds it in his Nights. Noah opens Lore again: Sam is tagged on the night
   and in Your people. Three launches and two rankings, several minutes: nightly only.
9. **Explore's panel** (`ExplorePanelJourneyTests.swift`): swipe the night cards sideways, raise the
   panel to the whole screen, scroll its list, pull it back down with one finger, then the handle
   and the Map button. A second journey opens the search and checks the nav bar stays behind the
   keyboard. Nightly, or by name with Run workflow.
10. **Saving a place** (`ListsPlaceJourneyTests.swift`): Lists → Want to try, opens a saved place's
   page (a friend's night there, Apple Maps, Saved), goes back, and opens it again from Lists.
   Then the map: opens it, taps the #1 pin, opens that place and folds the map back.
11. **New Year's** (`NewYearsJourneyTests.swift`): joining on December 31 at 8 PM ends on the tabs;
   joining on January 1 with every permission refused ends on "Add your New Year's Eve"; opening Lore on
   January 1 opens it by itself, five stops across midnight (one with no place) and six friends (two on
   Lore) go all the way to Profile; and when a friend already built the night, theirs opens instead.
   The clock is `-LoreNewYearsNow` (the year is 2028, so a run on a real January 1 is the same).
   Nightly, or by name with Run workflow.
12. **Sign-up's choices** (`SignUpChoicesTests`, with the personas): a night link to a night that isn't
   there says so in one line and goes on to the pages; and with no photo night,
   "Did you go out last night?", one place, one tap, and the feed with that night on it. Nightly, or by name with Run workflow.
13. **Profile's pinned tabs at large text** (`ProfilePinnedHeaderTests.swift`): at Accessibility XL, whatever
   the cell, a night that has scrolled behind People · Nights · Gallery can't be tapped through them, the
   one below them opens, and the tabs still switch. Nightly, or by name with Run workflow.

Each journey saves screenshots at its key steps and a `steps.log`.

## Chaos (`LoreAppUITests/ChaosTests.swift`)

A seeded random walk: taps anything tappable (from one accessibility snapshot per step), scrolls,
types, goes back, dismisses sheets, answers permission alerts. It skips Log out, Delete and links
that leave the app (Apple Maps too), and closes iOS's share sheet rather than tapping into other apps' share
extensions. It fails on a **crash** (app not running), a **hang** (the UI takes over 5 s to answer,
or the app's watchdog saw its main thread blocked over 5 s, and the UI still takes over 5 s when
asked again 3 s later) or a **blank screen** (no accessibility elements and a flat-colour screenshot,
twice, 2 s apart). A stall that recovers on the second ask (system menus and sheets presenting on a
busy CI simulator) is a **STALL**: written to `stalls.log`, published, not failed. The watchdog
starts 5 s after launch, so a slow cold launch isn't counted. The same seed and scenario walk the same way, so a
failure reproduces: `LORE_CHAOS_SEED`, `LORE_CHAOS_MINUTES`, `LORE_CHAOS_SCENARIO`
(default by seed: regular, power, private, empty).

## Running locally

```sh
scripts/sim-tests.sh smoke              # an iPhone 15 simulator (or the closest you have), builds, runs the 2 smoke journeys
WORKERS=2 scripts/sim-tests.sh test "$UDID"   # split over 2 simulator clones (needs a machine with cores to spare)
```

Or step by step:

```sh
UDID=$(scripts/sim-tests.sh device "iPhone 15")      # or "iPhone SE (3rd generation)", "iPhone 15 Pro Max"
scripts/sim-tests.sh build "$UDID"
LORE_APPEARANCE=dark LORE_TEXT_SIZE=ax-xl scripts/sim-tests.sh test "$UDID"          # all journeys + chaos
scripts/sim-tests.sh test "$UDID" -only-testing:LoreAppUITests/OfflineMidLogTests     # one journey
LORE_CHAOS_SEED=202 LORE_CHAOS_MINUTES=10 WORKERS=1 \
  scripts/sim-tests.sh test "$UDID" -only-testing:LoreAppUITests/ChaosTests
```

Results land in `SimResults/<cell>/<Test>/` (gitignored): `steps.log`, `shots/*.jpg`, and on
failure `failure.jpg` and `FAILED`. In Xcode: pick the `LoreSimTests` scheme and press Cmd+U.

`device` turns off keyboard tips and autocorrect on that simulator and adds three photos
(`scripts/sim-fixtures/`) for the photo picker.

### Against a local Supabase later (Ben's Mac)

The journeys only need the app to be signed in with known data, so they can also run against a
local stack (`supabase start` with the migrations and a seed) instead of the fake:

1. Make the base URL and anon key configurable in Debug (`SupabaseAPI.liveBase` is the one place
   the URL lives; the fake already overrides it the same way).
2. Seed the local database with the same people and nights as `FakeSeed` (or point the tests'
   expected names at your seed).
3. Launch without `-LoreFakeServer` and with the local URL. Nothing else in the tests changes.

Never point them at the live project.

## CI (`.github/workflows/sim-tests.yml`)

| When | What | Runner minutes |
|---|---|---|
| Every PR into main | Smoke: journeys 1 (new user) and 5 (offline), iPhone 15, light, default text | ~15 |
| PR labelled `sim-full` | Also the nightly matrix | as nightly |
| Actions → Sim tests → Run workflow, `tests` = class names (e.g. `InvitedFriendJourneyTests`) | Only those classes, on the smoke cell. For a long journey, or a PR whose base isn't main (the PR trigger only fires for main) | ~15 + the tests |
| Nightly 08:17 UTC, and Actions → Sim tests → Run workflow | Build once, then 12 cells: iPhone SE (3rd gen) / iPhone 15 / iPhone 15 Pro Max x light / dark x default / Accessibility XL, all 8 journeys, one simulator per cell (cells run in parallel on separate runners); plus 3 chaos seeds (101, 202, 303) x 10 min. At most 3 cells + 1 chaos job at a time, so PR CI keeps a macOS slot | ~360, ~2.5 h wall clock (cap 655) |

A device the installed iOS runtime can't run falls back to the nearest current one (SE → 16e,
15 → 16, 15 Pro Max → 16 Pro Max); the job log says which.

Results are committed to `sim-results/<run_id>-<attempt>` (artifact downloads are blocked in some
review sandboxes):

```sh
git fetch origin refs/heads/sim-results/<run>-1:refs/remotes/origin/sim-results/<run>-1
git show origin/sim-results/<run>-1:SUMMARY.md
```

It holds `SUMMARY.md` (pass/fail per cell), each cell's `summary.txt`, every test's `steps.log`
and `app-errors.jsonl`, everything for failing tests (`failure.jpg`, screenshots, hangs), and the
key-step screenshots of the reference cells (smoke, iPhone 15 light default, chaos). A failing
nightly run opens (or comments on) the issue "Nightly simulator tests failing".
