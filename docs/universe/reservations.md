# Universe: reservations and connectors

Design and phased build plan for **reservation sharing, importer connectors and Lore-native reservation requests**.

**Status: built, Parts 1 to 6, and switched off. Not for 1.1.** Everything is on branch `universe/reservations`, behind four `LaunchFlags` switches that are `false` in every build. With the flags off, 1.0 and 1.1 behave exactly as they do today. Nothing reaches a server, no migration exists, and no flag may turn on before the decisions in section 4 are answered. Section 22, "What was built", says where the build differs from this plan and what is left. Sections 1 to 21 are the plan as it was written, unchanged.

Written Jan 1 2027 against commit `f817bb09f`. Every path, type and command below was read from the repo at that commit.

---

## 1. Ground rules

| Rule | What it means here |
| --- | --- |
| Branch | Stay on `universe/reservations`. Never touch `main` or `wave11/final`. No force-push, no rebase. The branch still tracks `origin/wave11/final` until the first `git push -u origin universe/reservations`; always push with the branch name spelled out. |
| Flags | Every entry point and behavior is behind `LaunchFlags.reservationImport`, `.reservationOnPlans`, `.reservationReminders` or `.reservationRequests`, all `false`. |
| No database changes | Nothing under `supabase/migrations/`, nothing applied to Supabase. Future schema is draft SQL under `supabase/drafts/universe/reservations/` only. The app and LoreCore talk to protocols with local and fake implementations. |
| Noah's files | No edits to `NightBriefCard.swift`, the feed card, `NightCommentsView`, photo viewers, how night pages open, the Share action on shared nights, or night cards in profiles. See section 15. |
| Secrets | Never read `~/Documents/Projects/Lore/.lore-test-login.txt`. No TestFlight, no App Store Connect. |
| Tests | AGENTS.md applies to every part: new logic gets tests, tests are offline and secret-free, red means stop. |

---

## 2. What is already in the repo (and gets reused)

**A planned night already exists.** It is a "night people can join":

- `Packages/LoreCore/Sources/LoreCore/PlanInvite.swift`: `PlanDraft` (name, start, up to `PlanDraft.maxStops` = 6 stops, at most `PlanDraft.daysAhead` = 59 days ahead), `InviteStop` (name, `at`, area, latitude, longitude, `Category`, `isPrivate`), `PlanInvite` (what someone who opens the plan sees, including `people: [SBFriend]`, `isMine`, `host`), `PlanMorning`, `PlanInviteCopy`.
- `Packages/LoreCore/Sources/LoreCore/PlanJoins.swift`: `SentPlan`, `JoinedPlan`, `PlanLists`, `PlanJoinPreselection`, `PlanCopy`.
- `Packages/LoreCore/Sources/LoreCore/PlanLink.swift`: `PlanLink` (`https://loreapplication.github.io/Lore/plan.html?t=TOKEN`, `lore://plan?t=TOKEN`).
- `LoreApp/API/PlansAPI.swift`: `protocol PlansAPI`, `savePlan(_:planId:calendar:)`, `fetchPlanInvite(token:planId:)`.
- `LoreApp/Views/WeekRhythmExplore.swift`: `WeekPlansSource` (closures, so tests run offline), `WeekPlans.shared`, `WeekPlansSection` ("Your plans" on Explore), `PlanJoinHost`.
- `LoreApp/Views/PlanMakerView.swift`: `PlanMakeRow`, `PlanMakerView(draft:changing:onChanged:onClose:)`, `PlanStopSearch`, and `FlowState.fill(from: SentPlan)`.
- `LoreApp/Views/PlanInviteView.swift`: `PlanInviteView`, `PlanInviteSheet`, `PlanPeopleSheet`, and the `PlanShot` screenshot screens.
- `LoreApp/HomeWidget.swift`: `PlanPageRouter.shared.planId` plus `PlanPageHost` open one of your plans from outside (the widget uses it).

**A plan already becomes a ranked night.** The morning after, `AddFlowView.lastNightsPlan(for:)` (`LoreApp/Views/AddFlow.swift:184`) finds your plan through `PlanMorning.plan(for:in:ownerId:now:calendar:)`, `FlowState.fill(from:)` fills the log with its name and stops, "Who was there?" pre-picks the joiners you follow (`PlanJoinPreselection`), and the normal rank flow follows. A reservation that sits on a plan gets all of that for free.

**The share extension already takes text and links.** `LoreShare/ShareViewController.swift` reads shared URLs and text, asks `MapsLink.saveLink(sharedURLs:texts:)` (LoreCore) for a `lore://save?...` link and opens the app with it. `LoreShare/Info.plist` already activates on text and one web URL. There is no App Group, so the extension keeps nothing. In the app, `LoreApp.openIncoming(_:)` (`LoreApp/LoreApp.swift:198`) routes the link to `MapsSaveRouter.shared`, and `RootView.moreModifiers` shows the sheet with `.mapsSaveSheet(isBusy:)`.

**Local notifications have a strict rule.** `OnePushADay` and `LorePush` in `Packages/LoreCore/Sources/LoreCore/EveningNudge.swift`; schedulers in `LoreApp/PushNotifications.swift` (`LastNightReminderScheduler`, `EveningNudgeScheduler`) and `LoreApp/OnThisDayPush.swift`. `EveningNudgeScheduler.lorePush(identifier:userInfo:date:)` reads any identifier it doesn't know as a `.server` push, so the photo nudge already steps aside for any other pending Lore notification on the same day.

**Partner venues have a start.** `VenueInfo` and `VenuePage` (`Packages/LoreCore/Sources/LoreCore/VenuePage.swift`), `VenueStore` (`LoreApp/VenueStore.swift`), the place page's link rows in `PlacePageView.actions(_:_:type:venue:)` (`LoreApp/Views/PlacePageView.swift:357`), the invented example venue "Juniper Room" in `docs/venue-pilot.md`, and hosted plans (`PlanInvite.host`).

**Calendar invites from Resy and OpenTable are already recognised** for guessing a stop (`CalendarVenueMatch`, `InviteSource.resy`, `.openTable`). That code stays as it is. The new parsers are separate and only share `PlaceGuess.sameName` for comparing venue names.

**Build facts that shape the plan.**

- `LoreApp/` is **not** a synchronized folder. Every new app file needs four entries in `LoreApp.xcodeproj/project.pbxproj`. `LoreAppTests/`, `LoreShare/`, `LoreClip/` and `LoreWidget/` are synchronized, and LoreCore is a Swift package, so files there need no project edits.
- LoreCore sources are flat: `Packages/LoreCore/Sources/LoreCore/*.swift`. Test resources are copied whole (`resources: [.copy("Resources")]`) and read with `Bundle.module.url(forResource:withExtension:subdirectory:)`, as `MapsImportTests` does.
- Screenshot screens are Debug-only views picked by name in the `ScreenshotHarness` switch in `LoreApp/LoreApp.swift` (for example `case let name where PlanShot.screens.contains(name): PlanShot(name: name)`), shot by `scripts/ci-screenshots.sh` and checked by `scripts/screenshot_harness.py`.
- Web pages live as single files with a Node test (`docs/web/plan.html`, `docs/web/plan.test.mjs`) and are published by hand to a separate `gh-pages` site, so a file under `docs/` is never live on its own.
- `LaunchFlags` are compile-time constants. Tests cannot flip them, so flag-dependent logic takes the flags as a value (section 5).

---

## 3. The product, in four flows

1. **Share a reservation.** In Mail or Messages, select a Resy, OpenTable, SevenRooms or Tock confirmation and share it to Lore, or copy it and tap "Add a reservation" on Explore. Lore reads the venue, date and time, party size, confirmation details and any notes, and shows one review page. "Plan this night" opens the plan maker with the venue as the first stop at the reservation's time. Sending the plan's link invites friends, exactly as plans do today. The morning after, the log opens filled in and the night gets ranked.
2. **Importer connectors.** One `ReservationConnector` per site, each a pure parser with its own fixtures. Official API adapters (`ReservationAPIClient`) are defined and stubbed, ready for a partnership.
3. **Lore-native requests.** On a partner bar's page, or on a plan that stops at one, ask for a time and a party size. The bar confirms or offers another time. Everyone on the plan sees the request's status change. In this phase the bar's side is a Debug-only screen and a standalone web page mock, both on made-up data.
4. **Group reservations.** One person books. Everyone on the plan sees the reservation on the plan page: where, when, for how many, who booked. Each person can ask for one reminder. The booker can change or cancel, and everyone's page says what changed.

---

## 4. Decisions needed from Ben and Noah before any flag turns on

The build can proceed without these, because each has a conservative default. None may ship without an answer.

| # | Question | Why it is a question | Default built |
| --- | --- | --- | --- |
| D1 | May a reservation reminder exist at all? | `docs/emotion-guardrails.md` says "At most 1 push a day" and, for plans, "No tab, no push, no reminder". | Opt-in per reservation, off until the person turns it on, one per reservation, and it obeys `OnePushADay` (it is not set on a day another Lore notification has gone off or is set). Behind its own flag, `reservationReminders`. |
| D2 | What may a partner bar see? | The guardrails say a hosting place "only ever gets a total, from 10 people on", and the venue form in `docs/venue-pilot.md` promises "What we'll never tell you: who logged a night at your place". A request has to carry a name and a party size. | The bar sees the booker's first name, the party size, the time and an optional note. Never who else is in the group, never a profile, never anything after the night. The request page says so before sending. The venue form needs a new paragraph. |
| D3 | Where do confirmation numbers and manage links live? | A manage link can cancel a real booking. | On the booker's phone only. Never sent to Lore's server, never shown to friends, never in share text. |
| D4 | Is "Table for 6" a head count? | The guardrails ban counts of who is in. | The booking's size is shown as the booking's size. Lore never shows "4 of 6" or who hasn't answered. |
| D5 | Does a change or cancellation push the group? | One push a day. | No push. The plan page says "Moved to 8:30 PM" until each person has seen it. A quiet Activity row is a later option. |
| D6 | New data types | Reservation details (venue, time, party size, provider), and a request sent to a venue (first name, party size, time, note). | Nothing is collected in this phase: it all stays on the phone or in fakes. Before launch, `docs/privacy-policy.md` and `docs/app-store.md` are updated and the PR says **New data type**. |
| D7 | May Lore open a booking link to read more? | Manage links carry tokens. | Never. Lore reads only the text and the link's own characters. |
| D8 | Prepaid bookings (Tock) | The guardrails say "No tickets, payment or drink deals". | Lore shows "Prepaid" as a fact from the confirmation. No payments, no totals. |

---

## 5. Architecture

```
                  Share sheet            Paste            Partner bar page / plan
                      |                    |                       |
              LoreShare (extension)   ReservationPasteSheet   ReservationRequestSheet
                      |                    |                       |
        ReservationShareLink  <---- ReservationConnectors ---->    |
        lore://reservation?...        (Resy, OpenTable,            |
                      |                SevenRooms, Tock)           |
                      v                    |                       v
             ReservationImportRouter ------+----> Reservations (app model, @MainActor)
                                                   |           |            |
                                          ReservationStore  ReservationRequestStore  ReservationReminderScheduling
                                          (protocol)        (protocol)               (protocol)
                                           |      |          |                        |          |
                                LocalReservationStore   InMemory...Store     UN...Scheduler   Fake...Scheduler
                                (on the phone)          (tests, shots, desk)  (app)            (tests)
                                           |
                                 later: SupabaseReservationStore  <-- supabase/drafts/universe/reservations/*.sql
```

Three layers, matching how the repo is already split.

1. **LoreCore (pure, Foundation only).** Models, the connector protocol and the four parsers, the share link, the plan mapping, the request state machine, group and reminder rules, all copy, the store and scheduler protocols, in-memory implementations and seed data. Everything here is `public` and tested with `swift test` in seconds.
2. **The app.** One `@MainActor` model (`Reservations`, in the style of `WeekPlans`), a local on-phone store, the `UNUserNotificationCenter` scheduler and SwiftUI views in new files. It reaches the server through nothing: there is no network call anywhere in this feature in this phase.
3. **Hooks.** Twelve small edits to existing files, ten of them flag-gated insertions and the other two the flags themselves and the project file (section 14).

**How flags are tested.** `LaunchFlags` values are constants, so LoreCore gets a small value type:

```swift
public struct ReservationFlags: Equatable, Sendable {
    public var importing: Bool      // LaunchFlags.reservationImport
    public var onPlans: Bool        // LaunchFlags.reservationOnPlans
    public var reminders: Bool      // LaunchFlags.reservationReminders
    public var requests: Bool       // LaunchFlags.reservationRequests
    public static let launch = ReservationFlags(importing: LaunchFlags.reservationImport, ...)
    public static let allOn = ReservationFlags(importing: true, onPlans: true, reminders: true, requests: true)
    public static let allOff = ReservationFlags(importing: false, onPlans: false, reminders: false, requests: false)
    public var any: Bool { importing || onPlans || reminders || requests }
}
```

Models, view modifiers and rules take `flags: ReservationFlags = .launch`. Tests pass `.allOn` and `.allOff`. Screenshot screens draw the views directly, as `PlanShot` does, so they need no flag.

---

## 6. `LaunchFlags` additions

Appended to `Packages/LoreCore/Sources/LoreCore/LaunchFlags.swift`, each with a doc comment in the file's existing style that says what it turns on, what it needs before a build with it ships, and what off means.

```swift
/// Sharing a reservation into Lore (universe/reservations, docs/universe/reservations.md): a Resy,
/// OpenTable, SevenRooms or Tock confirmation shared or pasted becomes a plan of yours. Off in every
/// build. Nothing is sent anywhere: the details stay on the phone. Off means the share sheet takes
/// only Maps links and Explore has no "Add a reservation", as in 1.1.
public static let reservationImport = false

/// A reservation on a plan: everyone on the plan sees where, when and for how many, and the booker
/// can change or cancel it. Off in every build. Needs the draft schema in
/// supabase/drafts/universe/reservations before friends can see anything. Off means a plan's page
/// is as in 1.1.
public static let reservationOnPlans = false

/// One local reminder for a reservation, asked for on that reservation. Off in every build, and it
/// needs Ben and Noah's call on the one-push-a-day rule first (decision D1). Off means nothing is
/// ever scheduled.
public static let reservationReminders = false

/// Asking a partner bar for a table from Lore, and the bar's answer. Off in every build. The bar's
/// side is made up in this phase. It is a new data type sent to a venue (decision D2). Off means a
/// venue's page has only its links, as in 1.1.
public static let reservationRequests = false
```

The sibling branch `universe/bar-crawls` will append its own flags to the same file. Both append at the end, so a later merge conflicts in one obvious place.

---

## 7. Core models (`Packages/LoreCore/Sources/LoreCore/Reservation.swift`)

```swift
public enum ReservationProvider: String, Codable, CaseIterable, Sendable {
    case resy, openTable = "opentable", sevenRooms = "sevenrooms", tock, lore
    public var name: String            // "Resy", "OpenTable", "SevenRooms", "Tock", "Lore"
    public var linkHosts: [String]     // hosts a manage link may be on; anything else is dropped
}

public struct ReservationVenue: Equatable, Codable, Sendable {
    public var name: String
    public var address: String?
    public var area: String?
    public var latitude: Double?
    public var longitude: Double?
    public var providerSlug: String?   // "carbone", from a link
    public var category: Category      // .dinner for the four sites unless the text says otherwise
}

/// Only ever on the booker's phone (decision D3).
public struct ReservationConfirmation: Equatable, Codable, Sendable {
    public var number: String?
    public var manageURL: URL?
    public var nameOnBooking: String?
    public var experience: String?     // "Dining Room", "Chef's Counter"
    public var isPrepaid: Bool
}

/// What a connector read. Any part can be missing; `missing` is what the review page asks for.
public struct ParsedReservation: Equatable, Sendable {
    public enum Kind: String, Sendable { case confirmed, changed, cancelled, reminder }
    public enum Field: String, CaseIterable, Sendable { case venue, day, time, partySize }
    public enum Confidence: Int, Comparable, Sendable { case guess, likely, exact }

    public var provider: ReservationProvider
    public var kind: Kind
    public var venue: ReservationVenue?
    public var day: DateComponents?      // year, month, day on the venue's wall clock
    public var time: DateComponents?     // hour, minute
    public var partySize: Int?
    public var confirmation: ReservationConfirmation
    public var notes: String?
    public var confidence: Confidence
    public var missing: Set<Field> { get }
    public func startsAt(calendar: Calendar) -> Date?
}

public enum ReservationStatus: Equatable, Codable, Sendable {
    case booked
    case cancelled(at: Date)
    case logged(nightId: String)
}

public struct Reservation: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public var provider: ReservationProvider
    public var venue: ReservationVenue
    public var startsAt: Date
    public var partySize: Int            // 1...ReservationRules.maxParty (50)
    public var confirmation: ReservationConfirmation
    public var notes: String?            // at most ReservationRules.maxNotes (280) characters
    public var status: ReservationStatus
    public var bookedBy: String          // user id
    public var bookedByName: String?
    public var planId: String?           // night_plans.id once it is on a plan
    public var revision: Int             // goes up with every change
    public var lastChange: ReservationChange?
    public var updatedAt: Date
    public func isOver(now: Date) -> Bool   // 12 hours after it starts, as PlanInvite.isOver
}

public struct ReservationChange: Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case time, partySize, cancelled }
    public var kind: Kind
    public var from: Date?
    public var to: Date?
    public var fromParty: Int?
    public var toParty: Int?
    public var at: Date
    public var revision: Int
}
```

`ReservationRules` holds the limits and validation (`isValid(_:)`, party 1 to 50, notes 280 characters, a start between 1 day ago and 365 days ahead). `ReservationCopy` holds every string. Copy follows `docs/emotion-guardrails.md` and must pass `CopyLintTests`: note that "declined your request" is a banned phrase, so a bar that can't take a table is "Juniper Room can't do 10:30 PM", never a refusal aimed at the person.

---

## 8. Connector boundary

`Packages/LoreCore/Sources/LoreCore/ReservationConnector.swift`:

```swift
/// What was shared or pasted. No network, no files: only characters.
public struct ReservationSource: Equatable, Sendable {
    public var subject: String?
    public var sender: String?
    public var body: String            // cut to ReservationText.maxBody (20_000) characters
    public var urls: [URL]
    public var receivedAt: Date        // resolves "Thu, Jan 14" to a year
    public init(text: String, urls: [URL] = [], receivedAt: Date)   // splits Subject:/From: lines off pasted mail
}

public enum ReservationMatch: Int, Comparable, Sendable { case no, maybe, yes }

public protocol ReservationConnector: Sendable {
    var provider: ReservationProvider { get }
    /// Cheap: the sender's domain, a link's host, or the site's own words.
    func recognizes(_ source: ReservationSource) -> ReservationMatch
    /// The reservation in a confirmation, change, cancellation or reminder. Nil when it isn't one.
    func parse(_ source: ReservationSource, calendar: Calendar) -> ParsedReservation?
    /// A bare booking link: the venue from its path, the day, time and party size from its query.
    func parse(link: URL) -> ParsedReservation?
}

public enum ReservationConnectors {
    public static let all: [any ReservationConnector] = [ResyConnector(), OpenTableConnector(),
                                                         SevenRoomsConnector(), TockConnector()]
    /// The best reading: the connector that is surest it is theirs, then the fullest parse.
    public static func parse(_ source: ReservationSource, connectors: [any ReservationConnector] = all,
                             calendar: Calendar) -> ParsedReservation?
    public static func recognizes(_ source: ReservationSource, connectors: [any ReservationConnector] = all) -> Bool
}
```

Shared helpers in the same file, `enum ReservationText` (internal, tested directly):

- `plain(_:)`: strips HTML tags and entities, forwarded-mail chrome ("---------- Forwarded message ---------", "Begin forwarded message:", `>` quote marks, "Fwd:" and "FW:" prefixes), zero-width characters and repeated blank lines.
- `day(in:reference:calendar:)`: "Thursday, January 14, 2027", "Thu, Jan 14", "Jan 14, 2027", "1/14/27", "2027-01-14", "14 January 2027". With no year it is the next such day on or after `reference`, and a named weekday has to agree.
- `time(in:)`: "8:00 PM", "8 PM", "8:00pm", "20:00", "8.00 pm".
- `partySize(in:)`: "Party of 4", "Table for 4", "4 guests", "4 people", "for 4", "Guests: 4", "Party Size: 4", "2 adults".
- `labelled(_:in:)`: the value after "Confirmation #:", "Confirmation Number:", "Reservation ID:" and similar labels.
- `deslug(_:)`: "bar-pisellino" to "Bar Pisellino", with a `guess` confidence.

### Per-site parsers

One file each: `ResyConnector.swift`, `OpenTableConnector.swift`, `SevenRoomsConnector.swift`, `TockConnector.swift`. Each has a table of subject patterns, body labels, link hosts and query keys, so a wording change is a one-line fix with a new fixture.

**Honesty note on formats.** The shapes below are modelled from memory of these sites' mail and links. They are not verified against today's mail. The fixtures in Part 2 are synthetic and cover these shapes plus variations. Before `reservationImport` turns on, at least five real, redacted confirmations per site (Ben's and Noah's own inboxes) are added as fixtures, and any parser that misreads one is fixed first. That gate is in section 19.

| Site | Recognised by | Subject shapes | Body shapes | Link shapes |
| --- | --- | --- | --- | --- |
| Resy | sender on `resy.com`; links on `resy.com`; "Resy" | "Your reservation at Carbone is confirmed", "Reminder: your reservation at Carbone", "Your reservation at Carbone has been updated", "...has been canceled" | venue name as a heading; "Thu, Jan 14" or a full date; "8:00 PM"; "Party of 4" or "4 Guests"; a seating type line ("Dining Room", "Bar", "Patio"); venue address; "Add to calendar" and "Manage reservation" links | `https://resy.com/cities/<city>/<venue-slug>?date=2027-01-14&seats=4`, and `/cities/<city>/venues/<venue-slug>` |
| OpenTable | sender on `opentable.com`; links on `opentable.com` and regional hosts (`opentable.co.uk` and the like); "OpenTable" | "Your reservation confirmation for Gramercy Tavern", "Reservation reminder for ...", "Your reservation at ... has been modified", "...has been cancelled" | "Table for 2 on Friday, January 15, 2027 at 7:30 PM"; "Confirmation #: 2110045873"; the name on the booking; address and phone; special request text | `https://www.opentable.com/r/<venue-slug>?dateTime=2027-01-15T19:30&covers=2`, and `/booking/view?...confnumber=...` (manage link, booker only) |
| SevenRooms | sender on `sevenrooms.com`, often "on behalf of" the venue; links on `sevenrooms.com`; "SevenRooms" in the footer | "Your reservation at Dante is confirmed", "Reservation Confirmation for Dante", "Your reservation has been updated", "...cancelled" | a label block: "Date: Saturday, January 16, 2027", "Time: 9:15 PM", "Party Size: 6" or "Guests: 6", "Reservation Name: ...", "Confirmation Number: ..."; venue-written notes and policies | `https://www.sevenrooms.com/reservations/<venue-slug>?date=2027-01-16&party_size=6`, and `/explore/<venue-slug>/reservations/...` |
| Tock | sender on `exploretock.com`; links on `exploretock.com`; "Tock" | "Your reservation at Atomix is confirmed", "Reminder: ... at Atomix", "Your reservation has been changed", "...canceled" | venue name; an experience name ("Chef's Counter Tasting Menu"); "Sat, Jan 23, 2027 at 6:00 PM"; "Party of 2"; "Confirmation: ..."; a receipt block when prepaid (which sets `isPrepaid` and is otherwise ignored) | `https://www.exploretock.com/<venue-slug>?date=2027-01-23&size=2&time=18:00`, and `/<venue-slug>/experience/<id>/<name>` |

Rules every parser follows:

- A mail that mentions two sites (an OpenTable confirmation with a Tock ad) goes to the one whose sender or manage link it is.
- A "directions" link to Apple Maps or Google Maps inside a confirmation does not make it a Maps share. A recognised reservation wins (tested in Part 3).
- A cancellation or a change is parsed as such (`kind`), and is matched to the reservation already on the phone by confirmation number, else by site, venue (`PlaceGuess.sameName`) and day (section 11).
- A manage link is kept only when it is `https` and on one of `provider.linkHosts`. Anything else is dropped.
- A bare link gives at most the venue (de-slugged, a `guess`), the day, the time and the party size. Whatever is absent is in `missing`, and the review page asks.
- Nothing is ever fetched. The parser reads characters (decision D7).
- Input is cut to 20,000 characters, so the share extension stays well inside its memory limit.

### Fixtures

`Packages/LoreCore/Tests/LoreCoreTests/Resources/Reservations/<site>/NN-name.txt`, one case per file: an expectations header, then the mail or link exactly as it would be pasted.

```
# provider: resy
# kind: confirmed
# venue: Carbone
# day: 2027-01-14
# time: 20:00
# party: 4
# experience: Dining Room
# missing:
# received: 2027-01-02T15:04:00-05:00
---
Subject: Your reservation at Carbone is confirmed
From: Resy <no-reply@resy.com>

...
```

At least twelve per site (48 and up in total), the same set of situations for each:

1. Plain-text confirmation, full date with year.
2. HTML confirmation (tags, entities, tracking links).
3. No year in the date; `received` decides it, including a December mail for a January table.
4. Forwarded by Apple Mail ("Begin forwarded message:").
5. Forwarded by Gmail ("---------- Forwarded message ---------"), quoted with `>`.
6. Pasted body only, with no Subject or From line.
7. Reminder mail.
8. Changed: new time, and new party size.
9. Cancelled.
10. A bare booking link with day and party size in its query.
11. A bare venue link with nothing in its query (venue is a guess, everything else missing).
12. A venue name that is hard: "The Bar at Baccarat", an apostrophe, an ampersand, an accent, all capitals.

Plus shared cases under `Resources/Reservations/none/`: a Maps share, a Partiful invite, a newsletter that mentions Resy, a receipt from a delivery app, an empty string. Each must parse to nil.

---

## 9. Official API adapters (`ReservationAPIClient.swift`)

None of the four sites offers an open API for this. Each needs a partnership. The boundary is defined now so a partnership is an adapter, not a redesign.

```swift
public struct ReservationSlot: Equatable, Sendable { public var startsAt: Date; public var partySize: Int; public var experience: String? }
public struct ReservationBooking: Equatable, Sendable { public var venueSlug: String; public var startsAt: Date; public var partySize: Int; public var name: String; public var note: String? }

public enum ReservationAPIError: Error, Equatable {
    case notConnected(ReservationProvider)   // no partnership yet
    case notFound, unauthorized, rateLimited, unavailable
}

public protocol ReservationAPIClient: Sendable {
    var provider: ReservationProvider { get }
    var isConnected: Bool { get }
    func lookUp(confirmation: String, lastName: String?) async throws -> ParsedReservation
    func availability(venueSlug: String, day: DateComponents, partySize: Int) async throws -> [ReservationSlot]
    func book(_ booking: ReservationBooking) async throws -> ParsedReservation
    func change(confirmation: String, to booking: ReservationBooking) async throws -> ParsedReservation
    func cancel(confirmation: String) async throws
}
```

- `ResyAPIClient`, `OpenTableAPIClient`, `SevenRoomsAPIClient`, `TockAPIClient`: stubs. `isConnected` is false and every call throws `.notConnected(provider)`. Each carries a short comment on what the site's partner programme is known to require, left as an open item to confirm.
- `ReservationAPIClients.client(for:)` returns the stub for a site.
- `FakeReservationAPIClient` (an actor, public, in Sources so app tests can use it): scripted answers and a call log.
- The rest of the code asks `isConnected` and falls back to "Change it on Resy, then update it here" (section 11) when it is false, which is always in this phase.

---

## 10. Store boundaries, the local store and seed data

`Packages/LoreCore/Sources/LoreCore/ReservationStore.swift`:

```swift
public enum ReservationEvent: Equatable, Sendable {
    case saved(Reservation), changed(Reservation), cancelled(Reservation), removed(id: String)
}

public protocol ReservationStore: Sendable {
    /// Yours, and the ones on plans you are on.
    func reservations(for userId: String) async throws -> [Reservation]
    /// As `viewer` may see it: the booker gets everything, anyone else never gets `confirmation`.
    func reservation(onPlan planId: String, viewer: String) async throws -> Reservation?
    func save(_ reservation: Reservation) async throws -> Reservation
    func attach(_ id: String, toPlan planId: String, by userId: String) async throws -> Reservation
    func change(_ id: String, startsAt: Date?, partySize: Int?, by userId: String, at: Date) async throws -> Reservation
    func cancel(_ id: String, by userId: String, at: Date) async throws -> Reservation
    func markLogged(_ id: String, nightId: String) async throws
    func remove(_ id: String, by userId: String) async throws
    /// The revision `userId` has seen, so "Moved to 8:30 PM" shows once.
    func seenRevision(_ id: String, userId: String) async -> Int
    func markSeen(_ id: String, revision: Int, userId: String) async
    func events() -> AsyncStream<ReservationEvent>
}

public enum ReservationStoreError: Error, Equatable { case notFound, notYours, invalid, over }
```

Rules the protocol's implementations share (`ReservationStoreRules`, pure, so both are held to the same tests): only the booker changes, cancels or removes; a cancelled or past reservation can't be changed; every change bumps `revision` and records `lastChange`; a non-booker never receives `confirmation`.

**Implementations**

| Type | Where | For |
| --- | --- | --- |
| `InMemoryReservationStore` (actor) | LoreCore, `ReservationStore.swift` | LoreCore tests, app tests, screenshots, the Debug demo. Takes seed reservations and plan membership (`[planId: [userId]]`) so "everyone on the plan" can be played by several viewers against one store. |
| `LocalReservationStore` | app, `LoreApp/ReservationsModel.swift` | The real store for this phase: the signed-in person's own reservations as JSON in Application Support, one file per account id (the per-account pattern of `MapsImportStore`), with `confirmation` in the Keychain through LoreCore's `SecretStore` protocol (`KeychainStore(service:)` with its own service name). Takes a directory and a `SecretStore` in its initializer, so tests use a temporary folder and an in-memory fake. Cleared at log out. |
| `SupabaseReservationStore` | not built | The future server store, shaped by the draft SQL in section 16. |

A friend's phone has nothing to read in this phase, because nothing is on a server. The group experience is real in code and tests (several viewers, one `InMemoryReservationStore`) and visible in screenshots and the Debug demo, and becomes real between phones only when the draft schema ships.

`ReservationRequestStore` (section 12) and `ReservationReminderScheduling` (section 13) follow the same pattern: protocol and fake in LoreCore, the real one in the app.

**The app model** (`LoreApp/ReservationsModel.swift`), in the style of `WeekPlans`:

```swift
@MainActor final class Reservations: ObservableObject {
    static let shared = Reservations()
    @Published private(set) var mine: [Reservation] = []
    init(store: any ReservationStore = LocalReservationStore.shared, requests: any ReservationRequestStore = ...,
         reminders: any ReservationReminderScheduling = ..., flags: ReservationFlags = .launch,
         me: @escaping () -> String? = { SupabaseAPI.shared.userId }, now: @escaping () -> Date = Date.init)
    func refresh() async
    func keep(_ parsed: ParsedReservation, edits: ReservationEdits) async -> Reservation?
    func onPlan(_ planId: String) async -> Reservation?
    func bind(toSentPlans plans: [SentPlan]) async      // section 11
    func change(...) / cancel(...) / clear()
}
```

With every flag off, `Reservations.shared` is never created by a code path a person can reach, reads nothing and writes nothing.

**Seed data** (`Packages/LoreCore/Sources/LoreCore/ReservationSeed.swift`, public, used by tests, screenshots and the Debug demo). New York, January 2027, with the made-up people the plan screenshots already use (Sam, Ava, Jo, Leo, Noah).

| Id | Site | Venue | When | Party | Booked by | State |
| --- | --- | --- | --- | --- | --- | --- |
| `seed-resy` | Resy | Carbone | Thu Jan 14 2027, 8:00 PM | 4 | you | on the plan "Thursday at Carbone"; Sam and Ava are in |
| `seed-opentable` | OpenTable | Gramercy Tavern | Fri Jan 15, 7:30 PM | 2 | you | not on a plan yet |
| `seed-sevenrooms` | SevenRooms | Dante | Sat Jan 16, 9:15 PM | 6 | Noah | you are on Noah's plan (the member's view) |
| `seed-sevenrooms-moved` | SevenRooms | Dante | moved from 9:15 to 9:45 PM | 6 | Noah | `lastChange` is a time change you haven't seen |
| `seed-tock` | Tock | Atomix | Sat Jan 23, 6:00 PM | 2 | you | prepaid, "Chef's Counter" |
| `seed-cancelled` | Resy | Bar Pisellino | Wed Jan 13, 6:30 PM | 3 | Sam | cancelled |
| `seed-lore` | Lore | Juniper Room (invented) | Thu Jan 14, 10:30 PM | 6 | you | a request, in each of its states |

Partner bars in the seed are invented, so no real venue is ever shown as a partner: Juniper Room (already the invented venue in `docs/venue-pilot.md` and the `plan-hosted` screenshot), Low Tide and Paper Lantern. One seed crawl slot: "West Village crawl, stop 2: Juniper Room, 9:30 to 10:15 PM".

---

## 11. Flow 1: share or paste a reservation, and what it becomes

### From the share sheet

`Packages/LoreCore/Sources/LoreCore/ReservationShareLink.swift` does for reservations what `MapsLink.saveLink` does for places. The extension links LoreCore, so it parses on the spot and hands the app only the few fields it read:

```
lore://reservation?v=1&p=resy&k=confirmed&n=Carbone&a=181%20Thompson%20St&d=2027-01-14&t=20:00&s=4&c=...&x=Dining%20Room&u=https%3A%2F%2Fresy.com%2F...
```

```swift
public enum ReservationShareLink {
    public static let host = "reservation"
    /// The link for what the share sheet handed over, or nil when no connector recognises it.
    public static func link(sharedURLs: [URL], texts: [String], now: Date, calendar: Calendar) -> URL?
    /// Recognised but not readable: `lore://reservation?v=1&p=resy&raw=<first 1,500 characters>`.
    public static func parse(_ url: URL) -> SharedReservation?
    /// What the extension opens: with the flag off, exactly `MapsLink.saveLink`'s answer. With it on, a
    /// recognised reservation first (its mail can hold a Maps directions link), else the Maps answer.
    public static func handOff(sharedURLs: [URL], texts: [String], flag: Bool, now: Date, calendar: Calendar) -> URL?
}
public enum SharedReservation: Equatable, Sendable { case parsed(ParsedReservation), unread(provider: ReservationProvider?, text: String) }
```

Any app can open a `lore://` link, so `parse` trusts nothing: every field is length-capped and validated, the manage link is dropped unless it is `https` on the site's own hosts, and the link only ever opens the review page. Nothing is saved until the person taps.

### From a paste

"Add a reservation" is a row under "Plan a night" in "Your plans" on Explore. It opens `ReservationPasteSheet`: a text box and SwiftUI's `PasteButton`, which reads the pasteboard only on that tap and never shows the paste prompt. The text goes through `ReservationConnectors.parse`.

### The review page

`ReservationReviewSheet` shows what Lore read: the venue, the day and time, "Table for 4", the site, and the notes. Each line can be changed. Anything in `missing` is asked for plainly ("What time?"), with no red states, as the guardrails ask of the log. The confirmation number shows with the line "Only you see this." Two buttons:

- **Plan this night**: keeps the reservation, then opens `PlanMakerView(draft: ReservationPlan.draft(for:calendar:), onClose:)`, the existing plan maker, with the venue as the first stop at the reservation's time. "Send it" saves the plan and offers its link, as today. That link is the invitation to friends.
- **Keep it**: keeps the reservation on the phone without a plan. It waits under "Your plans" as its own row ("Fri, Jan 15 · 7:30 PM, Gramercy Tavern, table for 2") and can become a plan later.

When an open plan of yours is on the same evening, the page offers **Add to "One before New Year's"** instead: `ReservationPlan.adding(_:to:)` builds `PlanDraft(changing:now:)`, adds the stop, sets its time with `setTime(_:to:calendar:)`, and saves through `WeekPlans.shared.save(_:planId:)`.

A reservation more than `PlanDraft.daysAhead` days out can only be kept. The page says when it can become a plan.

If the plan list can't be made (`WeekPlans.shared.canMake` is false), only "Keep it" shows.

### Tying a reservation to its plan without touching the plan maker

`PlanMakerView` reports nothing when a new plan is saved, and it is not edited. Instead, `ReservationPlan.planId(for:in:calendar:)` (pure) finds the plan in `WeekPlans.shared.sent` whose start is the reservation's to the second and whose first stop is its venue, the way `SentPlan.link(in:title:startsAt:stopNames:now:)` already recognises a plan. `Reservations.bind(toSentPlans:)` runs that whenever the sent list changes and calls `store.attach(_:toPlan:by:)`.

### A change or a cancellation shared later

`ReservationMerge.target(for:in:)` (pure) matches a parsed change or cancellation to a kept reservation: same site and confirmation number, else same site, same venue by `PlaceGuess.sameName` and same day. The review page then says "Carbone moved to 8:30 PM. Update it?" or "Cancelled. Take it off the plan?", and the store's `change` or `cancel` runs. No match, and it is treated as new.

### Becoming a ranked night

- **On a plan:** nothing new is needed. The morning after, `PlanMorning` and `FlowState.fill(from:)` open the log filled in, and ranking follows.
- **Not on a plan:** one flag-gated line where the log is prefilled (`AddFlowView.init`, beside the existing plan check) fills the log from the reservation when there is no plan and no draft: `start.fill(from: reservation)`, an extension in `LoreApp/ReservationsModel.swift` that mirrors `fill(from: SentPlan)` with one stop. `ReservationMorning.reservation(for:in:ownerId:now:calendar:)` (pure) picks it, with `PlanMorning`'s rules: yours, that evening, over, not cancelled.
- **Afterwards:** `ReservationMorning.loggedNight(for:in:)` (pure) finds the saved night on that date with a stop at that venue, and the store marks the reservation `.logged(nightId:)`. It leaves "Your plans" and the confirmation number is deleted from the Keychain.

---

## 12. Flow 3: Lore-native requests

`Packages/LoreCore/Sources/LoreCore/ReservationRequest.swift`:

```swift
public struct ReservablePartner: Identifiable, Equatable, Codable, Sendable {
    public let id: String              // venues.id when the schema ships
    public var name: String
    public var area: String?
    public var latitude: Double?; public var longitude: Double?
    public var takesRequests: Bool
    public var opensAt: Int; public var closesAt: Int   // minutes of the day, for the time picker
    public var largestParty: Int
}

/// A set time at a partner bar, such as a bar crawl's stop. The crawl feature owns crawls; this is all
/// reservations needs to know about one.
public struct ReservableSlot: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public var partnerId: String
    public var label: String           // "West Village crawl, stop 2"
    public var startsAt: Date; public var endsAt: Date
    public var largestParty: Int?
}

public protocol ReservableSlotSource: Sendable { func slots(partnerId: String, on day: Date) async -> [ReservableSlot] }

public enum ReservationRequestStatus: String, Codable, Sendable {
    case requested, confirmed, alternateOffered, cantDo, withdrawn, cancelledByVenue, expired
}

public struct ReservationRequest: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public var partnerId: String
    public var slotId: String?
    public var planId: String?
    public var requestedBy: String
    public var firstName: String       // all the bar learns about who
    public var partySize: Int
    public var requestedFor: Date
    public var offered: Date?          // the bar's other time
    public var note: String?
    public var venueNote: String?
    public var status: ReservationRequestStatus
    public var history: [ReservationRequestEvent]
    public var revision: Int
    public var expiresAt: Date
}

public enum ReservationRequestAction: Equatable, Sendable {
    // The guest
    case request, acceptOffer, turnDownOffer, withdraw, askToChange(time: Date?, partySize: Int?)
    // The bar
    case confirm, offer(time: Date, note: String?), cantDo(note: String?), cancel(note: String?)
    // The clock
    case expire
}

public enum ReservationRequestRules {
    public enum Side: Sendable { case guest, venue, clock }
    /// The one place that says what may follow what.
    public static func apply(_ action: ReservationRequestAction, to request: ReservationRequest, by side: Side,
                             at now: Date) -> Result<ReservationRequest, ReservationRequestProblem>
    /// A request lapses 24 hours after it was made, or 2 hours before the time asked for, whichever is first.
    public static func expiry(requestedAt: Date, requestedFor: Date) -> Date
    /// Confirmed: the reservation that goes on the plan (provider .lore).
    public static func reservation(from request: ReservationRequest, partner: ReservablePartner, bookerName: String?) -> Reservation?
}
```

Transitions:

| From | Guest may | Bar may | Clock |
| --- | --- | --- | --- |
| `requested` | `withdraw`, `askToChange` (stays `requested`, revision up) | `confirm`, `offer`, `cantDo` | `expire` |
| `alternateOffered` | `acceptOffer` (to `confirmed` at the offered time), `turnDownOffer` (to `withdrawn`), `askToChange` (back to `requested`) | `offer` again, `cantDo` | `expire` |
| `confirmed` | `withdraw` (a cancellation), `askToChange` (back to `requested`; the confirmed table is kept until the bar answers) | `cancel` | none |
| `cantDo`, `withdrawn`, `cancelledByVenue`, `expired` | a new request | nothing | nothing |

Anything else is a `ReservationRequestProblem`, and the request is returned unchanged.

```swift
public protocol ReservationRequestStore: Sendable {
    func partners() async -> [ReservablePartner]
    func requests(for userId: String) async throws -> [ReservationRequest]
    func request(onPlan planId: String) async throws -> ReservationRequest?
    func send(_ action: ReservationRequestAction, on requestId: String?, draft: ReservationRequest?,
              by side: ReservationRequestRules.Side, at now: Date) async throws -> ReservationRequest
    /// The bar's inbox: only what a bar may see (decision D2).
    func desk(partnerId: String) async -> [PartnerDeskRow]
    func changes() -> AsyncStream<ReservationRequest>
}
```

`InMemoryReservationRequestStore` (actor, LoreCore) is the only implementation in this phase. Guest and bar act on the same store, and `changes()` is what makes the status live: the guest's page and every group member's plan page redraw when the bar answers.

`PartnerDeskRow` is what the bar gets: first name, party size, time, note, slot label, status. It has no user id, no plan id and nobody else's name. A test builds one from a request with a full group and checks that nothing else is in it.

**Where the person meets it**

- On a partner bar's place page: a "Request a table" row under the venue's links.
- On a plan that stops at a partner bar with no reservation yet: the same row on the plan page, for the plan's owner.
- `ReservationRequestSheet`: a time (inside the bar's hours, or a crawl slot's), a party size stepper, an optional note, and before sending, one strictly true line: "Juniper Room sees your first name, the time and how many. Nothing else."
- `ReservationRequestStatusView`: "Asked Juniper Room for 10:30 PM", then "Confirmed for 10:30 PM", or "Juniper Room can do 10:45 PM instead" with "That works" and "No thanks", or "Juniper Room can't do 10:30 PM" with "Ask for another time". Everyone on the plan sees the status line. Only the asker sees the buttons.

**The bar's side (made up)**

- `PartnerDeskView` (`#if DEBUG`, in `LoreApp/Views/ReservationRequestViews.swift`): the bar's inbox for one seed partner, with Confirm, Offer another time and Can't do it. It is reachable only as a screenshot screen. The screen `reservation-live` draws the guest's status view above the desk on one store, so tapping on the desk changes the guest's view. That is the demo of "live".
- `docs/web/universe/reservations/partner.html`: a standalone page in the style of `docs/web/plan.html` (one file, its own script, no libraries). It is a mock: made-up requests in the page, the same states and words, no `fetch`, no Supabase address, no external file. It is opened from disk and is never published (pages go live only when copied to `gh-pages` by hand). `partner.test.mjs` beside it follows `plan.test.mjs` (`node --test`, no network). Node isn't installed on Ben's Mac, so the guarantee that matters is also a Swift test: `ReservationPartnerPageTests` reads the page's source and fails if it contains `fetch(`, `XMLHttpRequest`, `supabase`, `http://` or an `https://` address, and checks that its status words are `ReservationCopy`'s.

---

## 13. Flow 4: group reservations, reminders, change and cancel

### On the plan, for everyone

`Packages/LoreCore/Sources/LoreCore/ReservationGroup.swift`:

```swift
public struct ReservationCard: Equatable, Sendable {
    public var title: String            // "Table for 4 at Carbone"
    public var when: String             // "thu, jan 14 · 8 pm", as PlanInviteCopy.when
    public var bookedLine: String       // "You booked it on Resy" / "Noah booked it"
    public var statusLine: String?      // "Moved to 8:30 PM" / "Cancelled" / the request's status
    public var showsConfirmation: Bool  // the booker only
    public var canChange: Bool          // the booker only, while it is ahead
    public var isNewToViewer: Bool      // revision > seenRevision
}
public enum ReservationGroup {
    public static func card(_ reservation: Reservation, request: ReservationRequest?, viewer: String,
                            seenRevision: Int, now: Date, calendar: Calendar) -> ReservationCard
}
```

`ReservationPlanStrip` (app) is one view placed on `PlanInviteView` between the time line and "Who's in". It asks `Reservations.shared.onPlan(invite.id)` and draws the card, or nothing at all when the plan has no reservation. "Everyone in the group" is the plan's owner and the people who are in (`PlanInvite.people`), which is who can already open the plan.

- A tap opens `ReservationDetailSheet`: the card, the venue's address with "Open in Apple Maps", the notes, and for the booker the confirmation number, "Manage on Resy" (opens the manage link in the browser), "Send the details", "Change it" and "Cancel it".
- "Send the details" is text through the share sheet, nothing stored: "Table for 4 at Carbone. Thu, Jan 14, 8 PM. Booked by Ben." and the plan's link. Never the confirmation number.
- Opening the sheet marks the revision seen, and "Moved to 8:30 PM" becomes part of the ordinary time line.
- It never says who has or hasn't seen it, and never compares the party size with who is in.

### Change or cancel

`ReservationChangeSheet`, for the booker:

- **A reservation from one of the four sites.** Lore can't change the real booking. The sheet says so in one line ("Change it on Resy first, then tell Lore."), offers "Open Resy" and then the new time and party size. Sharing the site's "updated" mail does the same through `ReservationMerge` with nothing to type.
- **A Lore reservation.** The change is `askToChange` on the request. The plan shows "Asked Juniper Room for 11:00 PM" and keeps the confirmed time until the bar answers.
- **Cancel.** One confirmation dialog in the style of `PlanCopy.cancelTitle`, saying what happens: "It comes off the plan for everyone. Cancel it on Resy too, Lore can't." For a Lore reservation: "Juniper Room is told."

What follows a change, in one place (`ReservationGroup.effects(of:)`, pure): the store's revision goes up; the plan's stop time follows when the reservation is the plan's first stop (a `PlanDraft(changing:)` save through `WeekPlans`, only for the plan's owner); reminders are reconciled (below); every other member's card shows the change once. A cancellation leaves the plan and its stop alone: the night can still happen.

### Reminders

`Packages/LoreCore/Sources/LoreCore/ReservationReminder.swift`:

```swift
public struct ReservationReminder: Equatable, Sendable {
    public var id: String               // "lore.reservation." + reservation.id
    public var reservationId: String
    public var planId: String?
    public var fireDate: Date
    public var title: String            // "Table at 8 PM"
    public var body: String             // "Carbone, for 4."
    public var revision: Int
}
public enum ReminderAuthorization: Sendable { case allowed, denied, notAsked }

public protocol ReservationReminderScheduling: Sendable {
    func authorization() async -> ReminderAuthorization
    func ask() async -> ReminderAuthorization        // iOS's own prompt, only from the person's tap
    func pending() async -> [ReservationReminder]
    func otherLorePushes() async -> [LorePush]       // everything else from Lore, delivered today or set
    func schedule(_ reminder: ReservationReminder) async throws
    func cancel(ids: [String]) async
}

public enum ReservationReminderRules {
    public static let lead: TimeInterval = 2 * 3600
    /// Two hours before; nil when that has passed, or the table is under 30 minutes away.
    public static func fireDate(for reservation: Reservation, now: Date) -> Date?
    /// What should be set and what should go, given what is wanted and what is pending.
    public static func reconcile(reservations: [Reservation], wanted: Set<String>, pending: [ReservationReminder],
                                 others: [LorePush], now: Date, calendar: Calendar,
                                 policy: Policy = .onePushADay) -> (schedule: [ReservationReminder], cancel: [String])
    public enum Policy: Sendable { case onePushADay, alwaysFires }
}
```

- `FakeReservationReminderScheduler` (actor, LoreCore) records what was scheduled and cancelled, with a settable authorization. It is what every test uses.
- `ReservationReminderScheduler` (app, `LoreApp/ReservationReminders.swift`) is the `UNUserNotificationCenter` implementation, built like `EveningNudgeScheduler.makeRequest`: a `UNCalendarNotificationTrigger`, identifier `lore.reservation.<id>`, `userInfo` of `["type": "reservation_reminder", "plan_id": ...]`, and a "Turn off this reminder" action on the notification itself, as the guardrails require of every kind of push.
- The switch "Remind me 2 hours before" is a row in `ReservationDetailSheet`, off until turned on, for each person on their own phone. Turning it on when iOS hasn't asked yet brings iOS's prompt. If notifications are off, the row says so and does nothing else.
- Under `.onePushADay` a reminder is not set on a day another Lore notification has gone off or is set, and the row tells the truth ("Set for 6 PM" only when it is). The photo nudge already steps aside for it with no code change, because `EveningNudgeScheduler.lorePush` counts an unknown identifier as a push that day. `.alwaysFires` is there for decision D1 and is one constant to change.
- A change moves the reminder, a cancellation removes it, logging out removes all of them.
- A tap on the reminder opens the plan through the existing `PlanPageRouter`.
- The copy never mentions other people, and the notification carries no confirmation details.
- The guardrails also ask for a mute in Settings for every kind of push. A "Reservation reminders" switch under Settings, Privacy and notifications, is one more small hook in `LoreApp/Views/SettingsView.swift`. It is left for the launch checklist, because with a per-reservation switch that starts off, nothing can fire that wasn't asked for.

---

## 14. Every hook into existing files

These are the only edits to files that exist today. Each is gated, and with the flags off each compiles to the code that is there now.

| # | File | Where | The edit | Flag | Part |
| --- | --- | --- | --- | --- | --- |
| H1 | `Packages/LoreCore/Sources/LoreCore/LaunchFlags.swift` | end of `LaunchFlags` | the four flags | all | 1 |
| H2 | `LoreApp.xcodeproj/project.pbxproj` | four sections | six new app files, registered once | none (build) | 1 |
| H3 | `LoreApp/LoreApp.swift` | `ScreenshotHarness` switch, beside `PlanShot` | `case let name where ReservationShot.screens.contains(name): ReservationShot(name: name)` | Debug only | 1 |
| H4 | `LoreShare/ShareViewController.swift` | `handOff()` | the `MapsLink.saveLink(sharedURLs:texts:)` call becomes `ReservationShareLink.handOff(sharedURLs:texts:flag: LaunchFlags.reservationImport, now:calendar:)`, which returns the same link when the flag is off; the failure copy is unchanged when the flag is off | `reservationImport` | 3 |
| H5 | `LoreApp/LoreApp.swift` | `openIncoming(_:)`, before the `IncomingLinks.mapsPlace` branch | `else if LaunchFlags.reservationImport, let shared = ReservationShareLink.parse(url) { Task { @MainActor in ReservationImportRouter.shared.open(shared) } }` | `reservationImport` | 3 |
| H6 | `LoreApp/RootView.swift` | `moreModifiers`, after `.mapsSaveSheet(isBusy:)` | `.reservationImportSheet(isBusy: { somethingOnScreen || openNight != nil })`; the modifier returns its content untouched when the flag is off | `reservationImport` | 3 |
| H7 | `LoreApp/Views/WeekRhythmExplore.swift` | `WeekPlansSection.body`, after `if canMake { PlanMakeRow() }` | `if LaunchFlags.reservationImport { ReservationRows() }` | `reservationImport` | 3 |
| H8 | `LoreApp/Views/AddFlow.swift` | `AddFlowView.init`, after the `lastNightsPlan` block | `else if LaunchFlags.reservationImport, prefill == nil, store.restorableDraft == nil, let r = Reservations.lastNights(for: ...) { start.fill(from: r) }` | `reservationImport` | 3 |
| H9 | `LoreApp/Views/PlanInviteView.swift` | `words(_:)`, before `whosIn` | `if LaunchFlags.reservationOnPlans { ReservationPlanStrip(planId: invite.id, isMine: invite.isMine, now: now, calendar: calendar).padding(.top, 14) }` | `reservationOnPlans` | 4 |
| H10 | `LoreApp/PushNotifications.swift` | `userNotificationCenter(_:didReceive:...)`, before `PushRoute(userInfo:)` | when the flag is on and the response is a reservation reminder: its "Turn off this reminder" action, or `PlanPageRouter.shared.planId = planId` | `reservationReminders` | 4 |
| H11 | `LoreApp/AuthModel.swift` | log out clean-up, beside `EveningNudgeScheduler.cancel()` and `WeekPlans.shared.clear()` | `ReservationReminderScheduler.cancelAll()` and `Reservations.shared.clear()`, inside `if ReservationFlags.launch.any` | any | 4 |
| H12 | `LoreApp/Views/PlacePageView.swift` | `actions(_:_:type:venue:)`, after the `VenuePage.links` rows | `if LaunchFlags.reservationRequests, let venue { ReservationRequestRow(venueId: venue.id, name: venue.name) }` (draws nothing unless the bar takes requests) | `reservationRequests` | 5 |

Notes:

- `WeekRhythmTests` scans `WeekRhythmExplore.swift` for notification code and banned words. H7 adds neither: the row's view lives in a new file.
- `AddFlow.swift` and `RootView.swift` are busy files of Noah's but not on the no-touch list. H6 and H8 are one statement each, nowhere near how a night's page opens.
- `scripts/ci-screenshots.sh` is **not** edited. Its `DEFAULT_SCREENS` list stays as it is, and reservation screens are shot by name with `SCREENS=...` (section 17). They join the default list when a flag is about to turn on.
- `LoreShare/Info.plist` is not edited: its activation rule already takes text and a link.

### The project file (H2)

Part 1 creates all six app files as stubs and registers them once, so later parts never touch `project.pbxproj` and parallel work can't collide there. Each file gets the four entries `PlanInviteView.swift` has (a `PBXBuildFile`, a `PBXFileReference`, a line in its group's `children`, a line in the app target's Sources phase). Ids: `2E5E7A01000000000000000N` for build files and `2E5E7A02000000000000000N` for file references (the prefix `2E5E` is unused in the project today).

| N | File | Group |
| --- | --- | --- |
| 1 | `LoreApp/ReservationsModel.swift` | the `LoreApp` group (where `VenueStore.swift` is) |
| 2 | `LoreApp/ReservationReminders.swift` | the `LoreApp` group |
| 3 | `LoreApp/Views/ReservationImportViews.swift` | `Views` (`2C1D44F9780A45FDBEA9805B`) |
| 4 | `LoreApp/Views/ReservationPlanViews.swift` | `Views` |
| 5 | `LoreApp/Views/ReservationRequestViews.swift` | `Views` |
| 6 | `LoreApp/Views/ReservationShots.swift` | `Views` |

---

## 15. Noah-file avoidance map

| Noah's area | Where it is in the repo | This feature |
| --- | --- | --- |
| `NightBriefCard.swift` | `LoreApp/Views/NightBriefCard.swift` | Never opened for editing. The agent settings also deny it. |
| The feed card | `FeedPostCard` and everything else in `LoreApp/Views/FeedView.swift`; `LoreApp/FeedData.swift`; `LoreApp/Views/FeedMixViews.swift` | No edits. Reservations never appear in the feed. |
| `NightCommentsView` | `LoreApp/Views/NightSocial.swift` | No edits to the file. |
| Photo viewers | `PhotoPagerView` in `LoreApp/Views/NightPhotosSection.swift`, `AvatarPhotoViewer` in `LoreApp/Views/EditProfileView.swift`, `LoreApp/Views/NightPhotoCard.swift`, `LoreApp/Views/ExplorePhotos.swift` | No edits. Reservations have no photos. |
| How night pages open (swipe down to close) | `openNight` and its `.sheet(item:)` in `LoreApp/RootView.swift`; `FriendNightPage` and the rest of `LoreApp/Views/NightView.swift`; `friendNight` in `LoreApp/Views/ExploreView.swift` | No edits to any of it. A reservation lives on the plan page (`PlanInviteView`), not a night's page. The one `RootView.swift` edit (H6) adds a modifier in `moreModifiers` and doesn't touch `openNight`. |
| The Share action on shared nights | `LoreApp/Views/SharedRouteView.swift`, `ShareCard.swift`, `ShareCardEditor.swift`, `ShareSheet.swift`, `NightRecapView.swift` | No edits. `ShareSheet(items:)` is used as it is, from new files. |
| Night cards in profiles | `NightCard` in `LoreApp/Views/NightsView.swift`; `HeroNightCard` in `ProfileParts.swift`; `FriendOneNightCard` in `ProfileV2View.swift`; `FriendProfileV2Parts.swift` | No edits. A reservation is never on a profile. |

`ReservationBoundaryTests` (LoreCore, reads the repo's source the way `CopyLintTests` and `HydraBoundaryTests` do) makes this a test: none of the files above contains the word "Reservation"; no file under `supabase/migrations/` mentions "reservation"; and each hook site in section 14 sits on a line or in a block that names its flag.

---

## 16. Draft SQL plan (`supabase/drafts/universe/reservations/`)

Drafts only. Every file starts with `-- DRAFT. Not a migration. Never apply. See docs/universe/reservations.md.` Nothing here is run in this phase: agents on this branch can't run `psql` or `supabase`, and the drafts are reviewed by reading. They follow the conventions of `20261220120100_plan_joins.sql` and `20261228123000_nights_people_can_join.sql`: `revoke all` first, column-level grants, helpers in `lore_private`, never `anon` on a table.

| File | Contents | Written in |
| --- | --- | --- |
| `README.md` | What the drafts are, the order they would be applied in, and what has to be true first (decisions D1 to D8, privacy policy, venue form). | Part 1 |
| `01_reservations.sql` | `public.reservations`: `id`, `booked_by` (users), `plan_id` (night_plans, `on delete set null`), `provider` (check: resy, opentable, sevenrooms, tock, lore), `venue_name`, `venue_address`, `venue_lat`, `venue_lng`, `venue_id` (venues, null), `starts_at`, `party_size` (check 1 to 50), `experience`, `is_prepaid`, `notes` (check 280), `status` (check: booked, cancelled), `revision`, `created_at`, `updated_at`. **No confirmation number and no manage link column** (decision D3). `lore_private.is_on_plan(plan, user)`: the owner or a `plan_joins` row. RLS: the booker reads and writes their own; people on the plan read. RPC `plan_reservation(p_plan uuid)`. | Part 1 |
| `02_reservation_group.sql` | `public.reservation_changes` (append-only: reservation, revision, kind, old and new values, by, at) and `public.reservation_seen` (reservation, user, seen revision). RPCs `change_reservation`, `cancel_reservation`, `mark_reservation_seen`, `my_reservations`. A trigger that removes a blocked person's read, as `blocks_remove_plan_joins` does for plans. | Part 4 |
| `03_reservation_requests.sql` | `venues.takes_requests boolean not null default false`, request hours and largest party. `public.reservation_requests`: partner venue, optional slot, plan, `requested_by`, `first_name`, `party_size`, `requested_for`, `offered_for`, `note`, `venue_note`, `status` (the seven states), `revision`, `expires_at`. `public.reservation_request_events` (append-only). RPCs for the guest's actions that enforce the transition table of section 12. A confirmed request inserts the `reservations` row. | Part 5 |
| `04_partner_desk.sql` | How a bar answers without an account: `lore_private.venue_desks` (venue, hashed token, created, revoked), and `desk_requests(p_token)` and `desk_answer(p_token, p_request, p_action, p_time, p_note)`, security definer, returning only what `PartnerDeskRow` has. Rate limits in the style of `rate_limits_and_scaling`. | Part 5 |
| `05_retention.sql` | A clean-up in the style of `20261222120000_plan_expiry_cleanup.sql`: reservations and requests are deleted 30 days after their time. | Part 6 |
| `tests/*.sql` | pgTAP drafts in the style of `supabase/tests/plan_joins.sql`: who can read, who can change, that a member never gets more than the card, that a desk token sees only its venue, and every transition. | Parts 4, 5, 6 |
| `inbound-email.md` | Design note, no SQL: what "forward the confirmation to Lore" would need (an inbound address, an Edge Function that runs the same parsers, and the privacy questions). Not built. In this phase "forward" means the forwarded mail's text parses when it is shared or pasted. | Part 6 |

A PR that touches `supabase/**` starts the `db-tests.yml` workflow. That job reads `supabase/migrations`, `supabase/held` and `supabase/tests`, not `supabase/drafts`, so the drafts are inert there.

---

## 17. Privacy, guardrails and copy

- **Nothing leaves the phone in this phase.** No network call, no new table, no analytics event. The share extension keeps nothing. A test asserts that no file with "Reservation" in its name under `LoreApp/` or `LoreShare/` contains `SupabaseAPI.shared.call`, `URLSession` or `URLRequest`.
- **Confirmation numbers and manage links** are in the Keychain, on the booker's phone, and are deleted when the reservation is logged, removed or cancelled, and at log out.
- **New data types** to declare before launch (decision D6): reservation details, and requests to venues. The PR that turns on a flag carries **New data type:** lines.
- **Emotion guardrails** (`docs/emotion-guardrails.md`): the feeling is anticipation. Copy is "an idea", never pressure. No count of who is in, no "4 of 6", nothing about who hasn't answered or seen. A bar that can't is "can't do 10:30 PM". Leaving, changing and cancelling are quiet. No red states on the review page.
- **Copy lint:** all strings are in `ReservationCopy` (LoreCore), which `CopyLintTests` already scans. No allowlist entries are expected.
- **A guardrails section** for reservations is drafted in Part 6 as a proposed addition to `docs/emotion-guardrails.md`, kept in this doc until Ben and Noah agree to it.

---

## 18. Testing and screenshots

All commands run from the worktree, through the wrapper that holds the shared heavy-work lock:

```sh
cd /Users/benwilson/lore-side/wt-universe-reservations
H=/Users/benwilson/lore-side/heavy-universe-reservations.sh
```

**LoreCore (seconds, no simulator)**

```sh
$H swift test --package-path Packages/LoreCore --filter Reservation      # every Reservation* test class
$H swift test --package-path Packages/LoreCore --filter ResyConnectorTests
$H swift test --package-path Packages/LoreCore                           # the whole package, before finishing a part
```

**App tests (simulator `Lore Test iPhone`)**

```sh
$H scripts/test.sh --only ReservationImportAppTests     # builds once, runs one LoreAppTests class
$H scripts/test.sh                                      # LoreCore + the full LoreAppTests suite: required before a part is done
```

The Mac has about 11 GB free, so use the shared build cache (`scripts/test.sh`'s default, `~/Library/Developer/Xcode/DerivedData/Lore-shared`) rather than a per-worktree `.derived`. The lock makes runs one after another, which AGENTS.md says is what the shared cache is for. Because other worktrees build into the same cache, use `--skip-build` only inside the same lock hold as the build:

```sh
$H bash -c 'scripts/test.sh --only ReservationImportAppTests && scripts/test.sh --only ReservationPlanAppTests --skip-build'
```

If a run is silent for ten minutes, restart the simulator as AGENTS.md says: `xcrun simctl shutdown "Lore Test iPhone" && xcrun simctl boot "Lore Test iPhone"`.

**Screenshots (dark and light, standard and XL text)**

Screens are named `reservation-...`, with a `-dark` twin each, as `PlanShot.screens` does. Build and shoot in one lock hold, so the app in the cache is this branch's:

```sh
APP="$HOME/Library/Developer/Xcode/DerivedData/Lore-shared/Build/Products/Debug-iphonesimulator/LoreApp.app"
OUT=/Users/benwilson/lore-side/universe-reservations-shots/part3
$H bash -c "scripts/test.sh --only ReservationImportAppTests && \
  SCREENS='reservation-paste-dark reservation-review-dark reservation-review-missing-dark reservation-row-dark' \
  SIZES='large accessibility-extra-large' bash scripts/ci-screenshots.sh '$APP' '$OUT'"
python3 scripts/screenshot_harness.py --pr-dir "$OUT" --out "$OUT-report"
```

`scripts/ci-screenshots.sh` launches the app once per screen with `-LoreShotScreen <name>` on the simulator `Lore Shots iPhone`. `scripts/screenshot_harness.py` (Pillow is installed) then flags blank, corrupt or wrong-sized frames and writes `summary.md` and contact sheets. With no baseline every screen is "new", which is expected. Read each dark PNG once against the review checklist in `docs/emotion-guardrails.md`.

**The partner page:** `node --test docs/web/universe/reservations/partner.test.mjs` where Node exists. It doesn't on Ben's Mac, so `ReservationPartnerPageTests` in LoreCore is the check that always runs.

**CI:** this branch has no PR, so CI doesn't run on it by itself. Ben can run the hourly sweep on it by hand: `gh workflow run bug-sweep.yml --ref universe/reservations`.

---

## 19. The build, in six parts

```
Part 1  Foundation ───┬──> Part 2  Connectors ────────┐
                      ├──> Part 3  Share to plan ─────┤
                      ├──> Part 4  Group + reminders ─┼──> Part 6  End to end
                      └──> Part 5  Lore requests ─────┘
```

Parts 2, 3, 4 and 5 each depend only on Part 1 and can be built in parallel, because Part 1 fixes the models and protocols, creates every app file as a stub and registers them all in the project. Each part is one commit on `universe/reservations` (`git push origin universe/reservations`, no PR), and each ends with the full suite green and its pass count in the commit message.

Every part's definition of done: its tests pass, `$H scripts/test.sh` passes in full, the flags are still `false`, `ReservationBoundaryTests` passes, and nothing under `supabase/migrations/` or in Noah's files changed (`git diff --stat` against the part's first commit shows only the files the part lists).

---

### Part 1: Foundation (flags, models, boundaries, stores, seed, scaffolding)

**Goal.** Fix every contract the other parts build on, with nothing a person can see.

**Depends on:** nothing. **Blocks:** Parts 2 to 5.

**New files**

| File | Contents |
| --- | --- |
| `Packages/LoreCore/Sources/LoreCore/Reservation.swift` | `ReservationProvider`, `ReservationVenue`, `ReservationConfirmation`, `ParsedReservation`, `ReservationStatus`, `Reservation`, `ReservationChange`, `ReservationRules`, `ReservationFlags` |
| `Packages/LoreCore/Sources/LoreCore/ReservationConnector.swift` | `ReservationSource`, `ReservationMatch`, `protocol ReservationConnector`, `ReservationConnectors` (with `all` empty for now), `ReservationText` helpers |
| `Packages/LoreCore/Sources/LoreCore/ReservationStore.swift` | `ReservationEvent`, `protocol ReservationStore`, `ReservationStoreError`, `ReservationStoreRules`, `InMemoryReservationStore` |
| `Packages/LoreCore/Sources/LoreCore/ReservationRequest.swift` | the types and `protocol ReservationRequestStore` of section 12 (signatures and the model only; the rules and the in-memory store are Part 5) |
| `Packages/LoreCore/Sources/LoreCore/ReservationReminder.swift` | `ReservationReminder`, `ReminderAuthorization`, `protocol ReservationReminderScheduling`, `FakeReservationReminderScheduler` (the rules are Part 4) |
| `Packages/LoreCore/Sources/LoreCore/ReservationCopy.swift` | `enum ReservationCopy`, starting with the site names and shared lines |
| `Packages/LoreCore/Sources/LoreCore/ReservationSeed.swift` | the seed table of section 10, and `ReservationSeed.store(viewer:)` |
| the six app files of section 14 | stubs: a header comment, and in `ReservationShots.swift` a Debug-only `ReservationShot` with `static let screens: [String] = ReservationImportShots.names + ReservationPlanShots.names + ReservationRequestShots.names`, each list empty and living in its own views file |
| `supabase/drafts/universe/reservations/README.md`, `01_reservations.sql` | section 16 |

**Existing files hooked:** H1 (flags), H2 (project file), H3 (harness case).

**Tests**

- LoreCore, `ReservationModelTests`: `missing` and `startsAt(calendar:)`; the rules' limits; `Codable` round trips; `isOver`; `ReservationFlags.launch` is all off (`XCTAssertFalse(LaunchFlags.reservationImport)` and the other three, mirroring the existing `XCTAssertTrue(LaunchFlags.weekRhythm)` tests).
- LoreCore, `ReservationTextTests`: every date, time and party-size form in section 8; year resolution across a new year; weekday disagreement; forwarded-mail chrome; HTML stripping; the 20,000-character cut.
- LoreCore, `ReservationStoreTests`: the in-memory store against `ReservationStoreRules` (only the booker changes or cancels; a member never gets `confirmation`; revisions and `lastChange`; seen revisions; `events()` order; `attach`; `markLogged`).
- LoreCore, `ReservationSeedTests`: every seed row is valid and the seed store answers each viewer correctly.
- LoreCore, `ReservationBoundaryTests`: section 15's three checks.
- LoreAppTests, `ReservationScaffoldAppTests`: the app builds with the stubs, and every name in `ReservationShot.screens` starts with `reservation-`, is there once and has its `-dark` twin (true of the empty list now, and it keeps later parts' names honest).

**Screenshots:** none.

**Commands**

```sh
$H swift test --package-path Packages/LoreCore --filter Reservation
$H scripts/test.sh --only ReservationScaffoldAppTests
$H scripts/test.sh
```

---

### Part 2: Importer connectors and API adapter stubs

**Goal.** Four dedicated, well-tested parsers, and the adapter boundary for official APIs.

**Depends on:** Part 1. **Can run in parallel with:** Parts 3, 4 and 5. LoreCore only, so no simulator is needed until the final full run.

**New files**

| File | Contents |
| --- | --- |
| `Packages/LoreCore/Sources/LoreCore/ResyConnector.swift` | `ResyConnector` |
| `Packages/LoreCore/Sources/LoreCore/OpenTableConnector.swift` | `OpenTableConnector` |
| `Packages/LoreCore/Sources/LoreCore/SevenRoomsConnector.swift` | `SevenRoomsConnector` |
| `Packages/LoreCore/Sources/LoreCore/TockConnector.swift` | `TockConnector` |
| `Packages/LoreCore/Sources/LoreCore/ReservationAPIClient.swift` | section 9: the protocol, errors, four stubs, `ReservationAPIClients`, `FakeReservationAPIClient` |
| `Packages/LoreCore/Tests/LoreCoreTests/Resources/Reservations/{resy,opentable,sevenrooms,tock,none}/*.txt` | at least 12 fixtures per site and 5 that are nothing (section 8) |
| `Packages/LoreCore/Tests/LoreCoreTests/ReservationFixture.swift` | the loader: reads a fixture's header into expectations and its body into a `ReservationSource` |

**Existing files hooked:** only Part 1's `ReservationConnector.swift`, where `ReservationConnectors.all` gets its four entries.

**Tests (LoreCore)**

- `ResyConnectorTests`, `OpenTableConnectorTests`, `SevenRoomsConnectorTests`, `TockConnectorTests`: every fixture in the site's folder parses to its header's expectations, field by field, with a failure message naming the file; plus hand-written cases for the site's link shapes and for `recognizes`.
- `ReservationConnectorsTests`: every fixture, run through `ReservationConnectors.parse`, is claimed by its own site and no other; the `none` folder parses to nil; a mail naming two sites goes to the sender's; a confirmation with a Maps directions link is still a reservation; a manage link off the site's hosts is dropped; garbage, a megabyte of text and an empty string return quickly and don't crash.
- `ReservationAPIClientTests`: each stub is not connected and throws `.notConnected` for every call; the fake replays its script and logs calls.

**Screenshots:** none.

**Commands**

```sh
$H swift test --package-path Packages/LoreCore --filter Connector          # the four sites' tests and ReservationConnectorsTests
$H swift test --package-path Packages/LoreCore --filter ReservationAPIClientTests
$H swift test --package-path Packages/LoreCore
$H scripts/test.sh
```

**Launch gate recorded here, not done here:** five real, redacted confirmations per site become fixtures before `reservationImport` turns on.

---

### Part 3: Share a reservation, and it becomes a planned night

**Goal.** Share or paste a confirmation, review it, keep it, turn it into a plan that invites friends, and have the morning after open the log filled in.

**Depends on:** Part 1. **Can run in parallel with:** Parts 2, 4 and 5. Until Part 2 lands it is built and tested against a `StubConnector` in the tests and against `ParsedReservation` values; the real parsers join in Part 6's end-to-end tests.

**New or filled files**

| File | Contents |
| --- | --- |
| `Packages/LoreCore/Sources/LoreCore/ReservationShareLink.swift` | `ReservationShareLink`, `SharedReservation` (section 11) |
| `Packages/LoreCore/Sources/LoreCore/ReservationPlan.swift` | `ReservationPlan.draft(for:calendar:)`, `.adding(_:to:now:calendar:)`, `.planId(for:in:calendar:)`, `.eveningPlan(for:in:now:calendar:)`; `ReservationMerge`; `ReservationMorning`; `ReservationEdits` |
| `LoreApp/ReservationsModel.swift` (stub filled) | `Reservations`, `LocalReservationStore`, `ReservationImportRouter` (holds a shared reservation until `RootView` can show it, like `MapsSaveRouter`), `FlowState.fill(from: Reservation)` |
| `LoreApp/Views/ReservationImportViews.swift` (stub filled) | `ReservationRows` (the "Add a reservation" row and kept reservations, styled as `PlanMakeRow` and `WeekPlanRow`), `ReservationPasteSheet`, `ReservationReviewSheet`, `ReservationImportSheetModifier` and `View.reservationImportSheet(isBusy:)` (waits until the screen is free, as `PlanJoinHost` does), `ReservationImportShots` |

**Existing files hooked:** H4, H5, H6, H7, H8.

**Tests**

- LoreCore, `ReservationShareLinkTests`: a link round-trips every field; odd characters and a plus sign survive (the `MapsLinkTests` cases); `raw` is cut to 1,500 characters; a hostile link (a party of 9,999, a date in 1999, a manage link on another host, a 50,000-character name) is cut down or refused; `lore://save` and `lore://plan` links are not reservation links; a Maps share returns nil.
- LoreCore, `ReservationPlanTests`: the draft has one stop, at the reservation's time, named for the venue, and `usualName` reads "Thursday at Carbone"; adding to an existing plan keeps its other stops and sorts by time; a full plan (six stops) isn't offered; `planId(for:in:)` finds the plan by start and first stop and ignores look-alikes; past `daysAhead` it can only be kept.
- LoreCore, `ReservationMergeTests`: a change matches by confirmation number, else by site, venue and day; a cancellation does the same; no match means new.
- LoreCore, `ReservationMorningTests`: `PlanMorning`'s rules, for a reservation: yours, that evening, over, not cancelled; the logged night is found by date and venue name.
- LoreAppTests, `ReservationImportAppTests`: `Reservations` on an `InMemoryReservationStore` keeps, binds to a sent plan and clears; `LocalReservationStore` in a temporary folder round-trips, is per account, keeps the confirmation out of its JSON file and removes it at `clear()`; the router holds a request until asked; with `ReservationFlags.allOff` the modifier and `ReservationRows` draw nothing and the model reads nothing; `FlowState.fill(from:)` gives one stop at the right minutes.
- LoreCore, `ReservationHandOffTests`: the choice H4 makes (`ReservationShareLink.handOff`) returns exactly `MapsLink.saveLink`'s answer with the flag off, for a Maps share, a reservation share and nonsense; with it on, a confirmation that holds a Maps directions link is a reservation, and a plain Maps share is still a Maps save.

**Screenshots (dark and light):** `reservation-row`, `reservation-paste`, `reservation-review`, `reservation-review-missing`, `reservation-review-add-to-plan`, `reservation-review-change`, `reservation-unread`, each with `-dark`.

**Commands**

```sh
$H swift test --package-path Packages/LoreCore --filter Reservation
$H scripts/test.sh --only ReservationImportAppTests
# screenshots: the recipe in section 18 with this part's screen names
$H scripts/test.sh
```

---

### Part 4: Group reservations, reminders, change and cancel

**Goal.** Everyone on the plan sees the reservation. Each person can ask for one reminder. The booker can change or cancel, and the group's pages follow.

**Depends on:** Part 1. **Can run in parallel with:** Parts 2, 3 and 5. It reads reservations by plan id from the store, so seed data stands in for Part 3's import.

**New or filled files**

| File | Contents |
| --- | --- |
| `Packages/LoreCore/Sources/LoreCore/ReservationGroup.swift` | `ReservationCard`, `ReservationGroup.card(...)`, `.effects(of:)`, `.shareText(...)` |
| `Packages/LoreCore/Sources/LoreCore/ReservationReminder.swift` (extended) | `ReservationReminderRules` (section 13) |
| `LoreApp/ReservationReminders.swift` (stub filled) | `ReservationReminderScheduler` (the `UNUserNotificationCenter` implementation), its notification category, `reservationId(in:)` and `planId(in:)` for H10, `cancelAll()` |
| `LoreApp/Views/ReservationPlanViews.swift` (stub filled) | `ReservationPlanStrip`, `ReservationDetailSheet`, `ReservationChangeSheet`, `ReservationReminderRow`, `ReservationPlanShots` |
| `supabase/drafts/universe/reservations/02_reservation_group.sql`, `tests/reservation_group.sql` | section 16 |

**Existing files hooked:** H9, H10, H11.

**Tests**

- LoreCore, `ReservationGroupTests`: the card for the booker, for a member and for someone not on the plan (nothing); a member's card never has the confirmation; "Moved to 8:30 PM" shows until seen and once only; a cancelled reservation's card; the share text never contains the confirmation number or the manage link; no string in any card contains a count of people other than the party size.
- LoreCore, `ReservationReminderTests`: the fire date (two hours before; nil inside 30 minutes or in the past; right across a daylight-saving change); `reconcile` schedules what is wanted, moves a reminder when the time changes, cancels on cancellation and when unwanted, and is idempotent; under `.onePushADay` a day with another Lore push gets no reminder and says so; under `.alwaysFires` it does; a reminder's text has no confirmation details and no other person's name.
- LoreCore, `ReservationChangeTests`: `effects(of:)` for a time change, a party change and a cancellation; the plan's stop follows only when the reservation is the first stop and the viewer owns the plan.
- LoreAppTests, `ReservationPlanAppTests`: three viewers on one `InMemoryReservationStore` (booker, member, stranger) each get the right strip; a change by the booker reaches the member's model through `events()`; marking seen clears the line; with `FakeReservationReminderScheduler`, the switch schedules once, a change reschedules, cancel and log out remove; with the flags off the strip draws nothing and nothing is scheduled.
- LoreAppTests, `ReservationReminderSchedulerTests`: the `UNNotificationRequest` built for a reminder (identifier, trigger components, category, `userInfo`), in the style of `EveningNudgeSchedulerTests`, without touching the real notification center; and that `EveningNudgeScheduler.lorePush` reads the reminder's identifier as a push on its day, so the photo nudge steps aside.

**Screenshots (dark and light):** `reservation-plan-booker`, `reservation-plan-member`, `reservation-plan-moved`, `reservation-plan-cancelled`, `reservation-detail-booker`, `reservation-detail-member`, `reservation-change`, `reservation-change-lore`, `reservation-cancel-ask`, `reservation-reminder-on`, `reservation-reminder-off-today`, each with `-dark`. The plan screens draw `PlanInviteView` with the seed plan, as `PlanShot` does, with the strip given `.allOn`.

**Commands**

```sh
$H swift test --package-path Packages/LoreCore --filter Reservation
$H bash -c 'scripts/test.sh --only ReservationPlanAppTests && scripts/test.sh --only ReservationReminderSchedulerTests --skip-build'
# screenshots: the recipe in section 18 with this part's screen names
$H scripts/test.sh
```

---

### Part 5: Lore-native requests (partner bars and crawl slots)

**Goal.** Ask a partner bar for a time and a party size, let the bar confirm or offer another time, and show the status to everyone on the plan, with the bar's side made up.

**Depends on:** Part 1. **Can run in parallel with:** Parts 2, 3 and 4. The status line on the plan page is drawn by Part 4's strip when it exists; until then this part's own screens show it.

**New or filled files**

| File | Contents |
| --- | --- |
| `Packages/LoreCore/Sources/LoreCore/ReservationRequest.swift` (extended) | `ReservationRequestRules` (the transition table, expiry, the confirmed reservation), `ReservationRequestProblem`, `PartnerDeskRow`, `InMemoryReservationRequestStore`, `SeedSlotSource`, request copy in `ReservationCopy` |
| `LoreApp/Views/ReservationRequestViews.swift` (stub filled) | `ReservationRequestRow`, `ReservationRequestSheet`, `ReservationRequestStatusView`, Debug-only `PartnerDeskView` and the `reservation-live` demo, `ReservationRequestShots` |
| `LoreApp/ReservationsModel.swift` (extended) | `Reservations` gains the request calls and listens to `changes()` |
| `docs/web/universe/reservations/partner.html`, `partner.test.mjs` | the standalone partner page mock and its Node test (section 12) |
| `supabase/drafts/universe/reservations/03_reservation_requests.sql`, `04_partner_desk.sql`, `tests/reservation_requests.sql`, `tests/partner_desk.sql` | section 16 |

**Existing files hooked:** H12.

**Tests**

- LoreCore, `ReservationRequestRulesTests`: every cell of the transition table, allowed and refused, for each side; a refused action returns the request unchanged; revisions and history; expiry (24 hours, or 2 hours before, whichever is first); a party over the bar's largest and a time outside its hours are refused; accepting an offer confirms at the offered time; a confirmed request makes a valid `.lore` reservation.
- LoreCore, `ReservationRequestStoreTests`: guest and bar on one in-memory store; `changes()` delivers each step in order to two listeners; two answers racing leave one winner; the desk lists only its own bar's requests.
- LoreCore, `PartnerDeskRowTests`: the row built from a request with a plan and a group has a first name, a party size, a time, a note, a slot label and a status, and nothing else (checked by encoding it and listing its keys).
- LoreCore, `ReservationPartnerPageTests`: the page has no network call or outside address, and its status words are `ReservationCopy`'s.
- LoreAppTests, `ReservationRequestAppTests`: the model sends a request and follows it through confirm, offer and accept, can't-do and expiry against the in-memory store; a second viewer on the plan sees each status; the row draws nothing for a venue that takes no requests and with the flag off.

**Screenshots (dark and light):** `reservation-request`, `reservation-request-slot`, `reservation-request-sent`, `reservation-request-confirmed`, `reservation-request-offer`, `reservation-request-cant`, `reservation-request-expired`, `reservation-desk`, `reservation-live`, `reservation-place-row`, each with `-dark`.

**Commands**

```sh
$H swift test --package-path Packages/LoreCore --filter Reservation
$H swift test --package-path Packages/LoreCore --filter PartnerDesk
$H scripts/test.sh --only ReservationRequestAppTests
# screenshots: the recipe in section 18 with this part's screen names
# where Node exists: node --test docs/web/universe/reservations/partner.test.mjs
$H scripts/test.sh
```

---

### Part 6: End to end

**Goal.** Prove the parts work together, and leave the branch ready for a product decision.

**Depends on:** Parts 1 to 5.

**New or extended files**

| File | Contents |
| --- | --- |
| `Packages/LoreCore/Tests/LoreCoreTests/ReservationJourneyTests.swift` | whole journeys in pure logic |
| `LoreAppTests/ReservationJourneyAppTests.swift` | whole journeys through the app model |
| `LoreApp/Views/ReservationShots.swift` (extended) | a tour: `reservation-tour-1` to `-6`, the journey as six screens |
| `supabase/drafts/universe/reservations/05_retention.sql`, `tests/retention.sql`, `inbound-email.md` | section 16 |
| `docs/universe/reservations.md` (this file) | a "What was built" section: what differs from this plan and why, the proposed `docs/emotion-guardrails.md` section, the privacy-policy and App Store label wording, the venue form paragraph, and the launch checklist below, filled in |

**Existing files hooked:** none new. Every hook of section 14 is re-read against the flags-off behavior.

**Tests**

- LoreCore, `ReservationJourneyTests`: (1) a Resy fixture, through `ReservationShareLink`, becomes a `PlanDraft`, is bound to its plan, moves to 8:30 through a shared "updated" fixture, and the morning after is picked for the log; (2) the same for each other site; (3) a request goes out, the bar offers another time, the guest accepts, the reservation is on the plan, the reminder is set, the bar cancels, the reminder goes; (4) a crawl slot request.
- LoreAppTests, `ReservationJourneyAppTests`: the same journeys through `Reservations` with the in-memory stores and the fake scheduler, for a booker and a member side by side; and the flags-off journey: every entry point given `.allOff` draws nothing, schedules nothing, stores nothing.
- `ReservationBoundaryTests` gains the no-network check of section 17.
- The full suite, once more, and a last `git diff --stat f817bb09f -- LoreApp/Views/NightBriefCard.swift LoreApp/Views/FeedView.swift LoreApp/Views/NightSocial.swift LoreApp/Views/NightPhotosSection.swift LoreApp/Views/NightView.swift LoreApp/Views/NightsView.swift supabase/migrations` that prints nothing.

**Screenshots (dark and light):** the tour, and a re-shoot of every `reservation-...` screen at standard and XL text for one audit against the guardrails' review checklist.

**Commands**

```sh
$H swift test --package-path Packages/LoreCore
$H scripts/test.sh --only ReservationJourneyAppTests
# screenshots: the recipe in section 18 with SCREENS set to every reservation screen
$H scripts/test.sh
```

---

## 20. Risks and open questions

| Risk | What the plan does about it |
| --- | --- |
| The four sites' mail changes, or already differs from what the fixtures assume. | Label tables per site, tolerant shared helpers, a review page that asks for whatever is missing, and the real-sample gate before launch. A parser never guesses silently: low confidence shows as a field to confirm. |
| Mail can't be "shared" whole from Apple Mail. | Select-and-share and copy-and-paste both work, and forwarded text parses. True forwarding to an address is designed, not built (`inbound-email.md`). |
| A friend's phone sees nothing until there is a server. | Stated plainly in section 10. The group logic is complete and tested against the protocol, so the server store is one new type. |
| `lore://reservation` can be opened by any app. | The link only opens a review page, is validated field by field, and saves nothing without a tap. |
| Reminders against the one-push rule. | Their own flag, opt-in, `OnePushADay` by default, decision D1. |
| A bar learning who is coming. | `PartnerDeskRow` and its test, the line on the request page, decision D2. |
| `project.pbxproj`, `LaunchFlags.swift` and the harness switch will conflict with `universe/bar-crawls` and with `main` when this is one day merged. | All project edits happen once, in Part 1, in one block with one id prefix. Flags are appended at the end. The harness gets one line. |
| The bar-crawl feature's real slots. | `ReservableSlot` and `ReservableSlotSource` are the whole seam. Reservations never imports a crawl type; the crawl branch conforms to the protocol when both exist. |
| Plans can be at most 59 days ahead and expire after the night. | A far-off reservation is kept on the phone and offered as a plan when it is in range. |
| Time zones: a confirmation gives the venue's wall clock. | Parsers return wall-clock parts. `startsAt(calendar:)` resolves them in the phone's calendar, which is right when you book where you live. A venue time zone field is in the draft schema for later. |

## 21. Launch checklist (for the day a flag is considered)

1. Decisions D1 to D8 answered and written into `docs/emotion-guardrails.md`.
2. Five real, redacted confirmations per site added as fixtures, all passing.
3. Draft SQL reviewed, moved to `supabase/migrations/` as new timestamped files by a database session, with its pgTAP tests in `supabase/tests/`.
4. `SupabaseReservationStore` written against the same protocol and the same store tests.
5. `docs/privacy-policy.md`, `docs/app-store.md` and the venue form in `docs/venue-pilot.md` updated. The PR says **New data type**.
6. Reservation screens added to `DEFAULT_SCREENS` in `scripts/ci-screenshots.sh`.
7. A "Reservation reminders" switch in Settings, if reminders ship (decision D1).
8. The flag's doc comment in `LaunchFlags.swift` rewritten to say what it needs live, as the other flags do.

---

## 22. What was built

Written Jan 2 2027, at the end of Part 6. Six commits on `universe/reservations`, one a part, on top of
the plan's own commit:

| Part | Commit | What it added |
| --- | --- | --- |
| 1 | `523f167c6` | the four flags, the models, the boundaries, the in-memory stores, the seed, six app stubs, `01_reservations.sql` |
| 2 | `365cee972` | the four connectors on one shared reader, the API stubs, 70 synthetic fixtures |
| 3 | `fb5269af5` | share or paste, the review page, "Plan this night", the on-phone store, the morning after |
| 4 | `59e8f770f` | the table on a plan for everyone on it, change and cancel, the one reminder, `02_reservation_group.sql` |
| 5 | `a48bac1c0` | requests to a partner bar, the bar's answer, crawl set times, the mock desk, `03` and `04` |
| 6 | this commit | the journeys end to end, the tour, the no-network check, `05_retention.sql`, `inbound-email.md`, this section |

All four flags are `false`. With them off the app draws nothing of this, reads nothing, keeps nothing
and schedules nothing: `ReservationJourneyAppTests` tries every step of every journey against a phone
with the flags off and counts the calls (none). Nothing in the feature can reach a network
(`ReservationBoundaryTests`), and nothing was applied to any database.

### 22.1 Where the build differs from this plan, and why

**Hooks (section 14)**

- **H6 is three lines, not one.** The plan's one-line form puts a reservation on a line that says
  `openNight`, which Part 1's own boundary test forbids. Same behavior, and the test stands unchanged.
- **H9 and H12 check their flag inside the view, not around it.** `ReservationPlanStrip` and
  `ReservationRequestRow` read their flags from the environment (default: the launch flags, all off)
  and are zero views when off. That is what lets a screenshot draw them on the real page with a flag
  handed in. Tests check that they take no height, not even a stack's spacing, and read nothing.
- **One more gated line in `PushNotifications.swift` (H10):** the reminder's category is registered at
  launch when the reminders flag is on, so "Turn off this reminder" still works after a restart.
- **`CopyLintTests.swift` has one allowlist entry**, which section 17 said would not be needed.
  "Only you see this." under the confirmation number trips the "only you" rule. It is a privacy line,
  not a comparison, and the entry says so. Rewording `ReservationCopy.onlyYou` removes the need.

**Models and rules**

- **Friends get two facts from the confirmation:** the seating ("Dining Room") and "Prepaid". They never
  get the number, the manage link or the name on the booking (`ReservationConfirmation.forGroup`). If
  friends should get none of it, that is one line.
- **A bar gets seven things, not six:** the request's own id is the seventh, so its answer can say
  which request it is for (`PartnerDeskRow`). Still nothing about who else is coming.
- **A confirmed table stands while a change is asked for.** Section 12's table sends the request back
  to "requested" and doesn't say what becomes of the table. Here the table stays exactly as it was
  until the bar confirms the change, and any other ending leaves it standing. Only the guest taking it
  back, or the bar cancelling, ends a table.
- **Nothing can be asked for less than 2 hours away** (it would lapse as it was made) or more than 60
  days ahead. The request page asks for a first name and sends only its first word.
- **A cancelled reservation stays on its plan**, said as "Cancelled" for everyone, and the plan and its
  stop are left alone: the night can still happen. Off a plan, a cancelled reservation just goes.
- **How sure a reading is** has three levels (exact, likely, guess). A bare venue link inside a page of
  prose opens the paste page instead of a half-empty review page.
- **With the requests flag on, the app's own request store has no bars in it.** No real venue can be a
  partner until there is a schema, so the row can't appear on a real venue's page by accident.
- A few signatures differ (`ReservationPlan.draft(for:)` and `planId(for:in:)` take no calendar;
  `ReservationMerge.target` also takes who booked and the time). The four sites share one reader in
  `ReservationConnector.swift`, and each site's file is a short table of its own labels.

**Part 6**

- **A shared "updated" mail now moves the plan's stop too.** Part 4 made the plan's first stop follow
  the table when the booker changed it on the plan's own page. A change that arrived as a shared mail
  (Part 3's path) moved the table and left the plan where it was, so the two disagreed. The app
  journey found it. `Reservations.apply(_:plans:)` now does what `change` does, under the same flag,
  and a plan that can't be read or saved still leaves the table updated.
- **The no-network check is wider than section 17's sentence.** It reads the six app files, LoreCore's
  eleven reservation files and the four connectors, looks for more than the three words the plan
  names, allows exactly one mention of the app's server object (who is signed in, read from memory),
  checks that no hook line in an existing file reaches the network, and that no Edge Function names
  the feature.
- **The tour is the feature's real screens under one line each.** `reservation-tour-1` to `-6`: paste,
  review, the booker's plan page, a friend's page after the move, the booker's reminder, and a partner
  bar answering. Steps 4 and 5 are pictures no earlier part had.
- **`05_retention.sql` cleans more than section 16 lists:** set times and a desk's old call counts as
  well, because Part 5 added them. A request's "time" is the latest time it was ever about, and a
  reservation or set time that a request still points at waits for the request. It returns what went.
- **The app journeys read pasted text, not the fixture files.** The fixtures are LoreCore test
  resources, which the app's tests can't open. The LoreCore journeys run all four sites' fixtures.
- `ReservationScaffoldAppTests` lists the tour's names now. The list it checks grew; nothing was loosened.

### 22.2 What is not there

None of this blocks anything while the flags are off. All of it matters before one turns on.

- **A friend's phone shows nothing.** The on-phone store holds only your own reservations. Everything
  about friends is proven against the store protocol with the in-memory store, which stands in for a
  server that doesn't exist.
- **"Booked by Ben" is missing for real imports.** Nothing gives `Reservations` the signed-in person's
  display name yet, so a friend's card and the share text fall back to "Booked on Resy".
- **The fixtures are invented.** Real mail will differ. Section 21's gate (five real, redacted
  confirmations a site) is not met.
- **Never tried on a real phone:** the share sheet's hand-off, the system Paste button, the Keychain,
  and a real notification. Tests use an in-memory Keychain and a scheduler that only records.
- **The phone never cleans up.** A table that is over and was never logged stays in the phone's file,
  hidden. `05_retention.sql` is the server's rule; the phone needs the same one.
- **A reservation is marked as logged when the log next opens**, not the moment a night is saved.
- **If the phone's file can't be read, it reads as empty**, and the next tidy-up drops the reminder
  wishes for its tables. Worth a second look.
- **A phone set to a non-Gregorian calendar.** Every caller passes a Gregorian calendar and a test
  holds them to it, but `ParsedReservation.startsAt(calendar:)` itself trusts the calendar it is given.
- **The share sheet's failure line still says "place"** for a reservation ("Try sharing the place again.").
- **A plan that can't follow a shared change says nothing.** The table is right and the plan's page
  shows the table's own time, but the stop stays where it was until the plan is next saved.
- **The draft SQL has never been run.** Five files and four pgTAP files, all read against the
  migrations they lean on, none executed. Their test counts are unchecked.
- **The bar's page is a mock.** `partner.html` loads nothing and is never published. Its own test runs
  under Node, which CI doesn't run for it; `ReservationPartnerPageTests` holds the same guarantees.
- **At the largest text size** some pages put their buttons below the first screenful. Those scrolled
  pages were not shot.
- **No Settings switch** for reservation reminders.

### 22.3 Proposed section for `docs/emotion-guardrails.md`

Not added there. It is kept here until Ben and Noah have answered section 4, and each line names the
decision it stands on.

> ### Reservations
> - **Evoke:** anticipation. A table to look forward to, and one less thing to organise. **Avoid:** a
>   guest list, a head count, being chased, a receipt.
> - A reservation gets into Lore only when its owner shares or pastes it. Lore reads the text and the
>   link's own characters. It never opens a booking link, signs in to a site or reads a mailbox (D7).
> - The confirmation number, the manage link and the name on the booking stay on the booker's phone.
>   Friends never see them, they are never in anything shared, and they never reach Lore's server (D3).
> - "Table for 6" is the booking's size, as the confirmation says it. Lore never sets it beside who is
>   in: no "4 of 6", no seats left, and nothing about who hasn't answered or hasn't looked (D4).
> - A change is said once and quietly. Everyone else's plan page says "Moved to 8:30 PM" until they
>   have seen it, then it is just the time. No push, no badge, and nobody learns who has seen it (D5).
> - Cancelled is said plainly and about the table, never about a person. The plan stays: the night can
>   still happen. Changing, cancelling, leaving and taking a table off are all silent to everyone else.
> - One reminder, only when asked. "Remind me 2 hours before" is a switch each person turns on for
>   themselves, on one table, on their own phone. It is the push of the day or it isn't sent: on a day
>   with another Lore notification it is not set, and the page says so. It names the place, the time
>   and the table's size, and never a person (D1).
> - Nothing on the review page is red. What couldn't be read is a question ("What day?"), never an error.
> - A bar is asked, never chased. A request says what the bar will see before it is sent: a first
>   name, the time, how many, and a note. The bar never learns who else is coming, never gets a
>   profile, and hears nothing after the night (D2).
> - A bar's answer is about the bar. "Juniper Room can't do 10:30 PM", "Juniper Room had to cancel":
>   never "declined", never "rejected". An ask nobody answered lapses quietly ("No answer from Juniper
>   Room about 10:30 PM"), with a way to ask again and no countdown while it waits.
> - "Prepaid" is a fact from the confirmation. No amounts, no totals, no payment, no deposits (D8).
> - The morning after, the booker's log can open on the table, as it does on a plan. Nobody is on the
>   night until the person logging says so, and a table never puts anyone on it.

Against the review checklist: nothing here reaches someone who stayed in (1); nothing compares anyone
(2); nothing is live, and a table's time is the booking's, not where anyone is (3); the only
permission is notifications, asked at the moment of the switch, and the new data types are below
(4); "Cancelled" is the one line that tells people something was lost, and it is about the table
(5); no countdown, no scarcity (6); the reminder is the push of the day or it isn't sent (7).

### 22.4 Proposed wording for the privacy policy and the App Store label

Not added to `docs/privacy-policy.md` or `docs/app-store.md`: nothing is collected while the flags are
off. This is the wording for the PR that turns a flag on, and that PR says **New data type**. It
assumes the drafts' design: the server store exists, and decisions D2, D3 and D6 stand as built.

For "What we collect", under "You give us directly":

> - Reservations: when you share or paste a confirmation from Resy, OpenTable, SevenRooms or Tock, your
>   phone reads it. If you keep it, we keep the place (its name, address and map spot), the date and
>   time, how many it is for, which site it was booked on, the seating if the confirmation names one,
>   whether it says prepaid, and any note you add. The confirmation number, the link to manage the
>   booking and the name on the booking stay on your phone and are never sent to us. Lore never opens
>   the booking link, signs in to the site, or reads your mail.
> - When you put a reservation on a plan, everyone on that plan can see the place, the time, how many
>   it is for, and that you booked it. They never see the confirmation number or the link. If you move
>   or cancel it, we keep what changed and when, so their plan page can say so, and we keep which
>   change each person has seen. Only that person can read what they have seen.
> - Table requests: when you ask a partner bar for a table through Lore, we keep the bar, the time, how
>   many, the first name you give, your note to the bar, the bar's answer and note, and each step the
>   request took.

For "How it's shared":

> - With a bar you ask for a table: the first name you give, the time, how many, and your note. Nothing
>   else: not your profile, not your phone number or email, not who else is coming, and nothing after
>   the night. The request page shows you exactly what the bar will see before you send it.

For "Storage, retention, security":

> - A reservation and a table request are deleted 30 days after their time, with everything kept about
>   them, and right away when you delete your account. Taking a reservation off deletes it at once.

For "With your permission", under Notifications:

> - If you turn on "Remind me 2 hours before" on a reservation, your phone sets that one reminder
>   itself. It isn't sent from our servers, and it is removed if the table moves, is cancelled, or you
>   log out.

For `docs/app-store.md`, App Privacy answers:

- **No new category.** Reservation details and table requests are **Other User Content**, linked to
  the person, for App Functionality, which is already declared. The first name sent to a bar is
  **Contact Info → Name**, already declared. `PrivacyInfo.xcprivacy` does not change.
- **Not collected, and say so in the notes:** the confirmation number, the manage link and the name
  on the booking (on the phone only), and anything about payment ("Prepaid" is read as a yes or no).
- **What is new is who receives data:** a bar receives a first name, a time, a party size and a note.
  The label's categories don't record that, so the privacy page has to, and it has to be published
  before the requests flag turns on.
- **If forwarding mail to Lore is ever built** (`inbound-email.md`), the label gains **User Content →
  Emails or Text Messages**. That is a heavier label than anything Lore has, and a decision of its own.
- Nothing about payment is collected, so "Financial Info" and "Purchases" stay under **Not collected**.

### 22.5 Proposed paragraph for the venue form (decision D2)

Not added to `docs/venue-pilot.md`. The form is a draft for a lawyer to read, and so is this. It would
sit after "What we'll never tell you":

> **Table requests (only if you turn them on).** People using Lore can ask your place for a table.
> For each request you get a first name, the time, how many, and a note if they write one. You don't
> get anyone's profile, phone number or email, you aren't told who else is coming, and you hear nothing
> from us about them after the night. You answer from a private link we give you: yes, another time,
> or can't do it. Keep that link to your staff, because anyone who has it can answer for you, and tell
> us if it gets out so we can give you a new one. A request you say yes to is your booking to keep.
> Lore takes no payment or deposit, holds no table and promises nobody will show up. You can stop
> taking requests at any time, and the ones you already said yes to still stand.

### 22.6 The launch checklist, filled in

Section 21's eight items, as they stand on Jan 2 2027, and what the build added to the list.

| # | Item | Where it stands |
| --- | --- | --- |
| 1 | Decisions D1 to D8 answered and written into the guardrails | **Not answered.** Each default is built and tested. The proposed section is 22.3. D1 is one constant (`ReservationReminderRules.policy`, `.onePushADay`). |
| 2 | Five real, redacted confirmations a site | **Not done.** 70 fixtures, all invented: 16 a site and 6 that are not reservations. |
| 3 | Draft SQL reviewed and moved to migrations by a database session | **Drafts only.** `01` to `05` and four pgTAP drafts under `supabase/drafts/universe/reservations/`. Never run. The README lists the open questions. |
| 4 | `SupabaseReservationStore` against the same protocol and tests | **Not written.** The protocol, its rules as pure functions (`ReservationStoreRules`) and the tests to run it against are there. A request store for the server is the same again. |
| 5 | Privacy policy, App Store notes and the venue form updated | **Not updated, on purpose.** Proposed wording is in 22.4 and 22.5. |
| 6 | Reservation screens in `DEFAULT_SCREENS` | **Not added.** 72 names (36 screens, light and dark) are listed by `ReservationShot.screens` and shot by name. |
| 7 | A "Reservation reminders" switch in Settings | **Not built.** Each reservation has its own switch. |
| 8 | Each flag's doc comment says what it needs live | **Not rewritten.** They still say "off in every build". |
| 9 | How a bar with no account reaches its desk | **Open.** The drafts grant the desk's functions to `service_role` only. An Edge Function in front of them (not written), or the token as the only key, is the database session's call. |
| 10 | The clock and the clean-up are scheduled | **Open.** `lapse_table_requests()` and `clean_up_reservations()` are written and scheduled by nothing. |
| 11 | The phone deletes what the server deletes | **Not built.** See 22.2. |
| 12 | The booker's name reaches `Reservations` | **Not built.** See 22.2. |
| 13 | One pass on a real phone | **Not done.** Share sheet, Paste, Keychain, a real reminder. |
| 14 | Real partner bars, and the crawl branch's real set times | **Not started.** The seam is `ReservableSlotSource`. Reservations never imports a crawl type. |

### 22.7 What was run

Every build and test went through the shared heavy-work lock. The last run, on the committed code:

| Run | Result |
| --- | --- |
| All of LoreCore (`swift test --package-path Packages/LoreCore`) | 4,774 tests, 0 failures |
| `ReservationJourneyAppTests` | 10 tests, 0 failures |
| The other reservation app test classes (request, plan, reminder scheduler, import, scaffold) | 99 tests, 0 failures (26, 28, 15, 24 and 6) |
| Full suite (`scripts/test.sh`) | LoreCore 4,774 tests and the app 3,448 tests, 0 failures |
| The no-touch check of section 19 (`git diff --stat f817bb09f -- …`) | prints nothing |

Screenshots: the tour and every reservation screen, dark and light, at standard and XL text, 144
images, taken with the zero-AI harness, none flagged. Not run: the SQL drafts (see 22.2).
