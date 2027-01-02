# Universe: Bar Crawls

**Status: plan only. Nothing here is built, and none of it ships in 1.1.**
Branch `universe/bar-crawls`, cut from `wave11/final` at `f817bb09f`. Written Jan 1 2027.

A bar crawl is a night people can join (Lore 1.1's `PlanInvite`) with more structure: 3 to 8 bars in order, a time at each, a walking route, a host who can be a bar, a list of who's coming with a cap, a live mode on the night, and a shared night afterwards.

This page is the design and the build plan. Every file, type and command named below was checked against the repo at `f817bb09f`. Line numbers are from that commit and will drift; the symbol names are what to search for.

---

## 1. Rules for every part

1. **Branch.** Work only on `universe/bar-crawls`. Never commit to, merge into, or push `main` or `wave11/final`. Never force-push and never rebase. To pick up new 1.1 work, merge `origin/wave11/final` *into* this branch with a merge commit.
2. **Flags.** Every entry point and behavior sits behind the new `LaunchFlags` flags in section 4, all `false`. With them off, 1.0 and 1.1 behave exactly as they do at `f817bb09f`.
3. **No database.** Nothing is applied to Supabase, and nothing is added to `supabase/migrations/`, `supabase/held/` or `supabase/tests/` (CI's `supabase/ci/prepare.sh` and `db-tests.yml` read exactly those three). Future schema is draft SQL under `supabase/drafts/universe/bar-crawls/` only. The app and LoreCore talk to protocols with local implementations and seed data. No crawl file calls `SupabaseAPI`, `LoreAPI` or `URLSession`.
4. **Noah's files are off limits** (section 7). New files, plus the five small hooks and one project-file entry that Part 1 adds elsewhere.
5. **Never read** `~/Documents/Projects/Lore/.lore-test-login.txt`. No TestFlight, no App Store Connect.
6. **AGENTS.md applies.** Every part adds tests, runs both suites before it's called done, and records the pass counts in the build log (section 12). Tests stay offline. Copy follows `docs/emotion-guardrails.md` (section 3 is where this feature strains it).
7. **Heavy commands go through the lock.** `swift test`, `xcodebuild`, simulator runs and screenshot runs are always run as `/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh <command…>` from the worktree root `/Users/benwilson/lore-side/wt-universe-bar-crawls`. Don't create, remove or edit `~/lore-side/heavy-work.lock`.
8. **No pull request** until Ben asks for one. A PR would have to target `main` or `wave11/final`, and a stray merge is the one way this branch could change 1.1.

---

## 2. What exists today, and what crawls reuse

"Nights people can join" is already in `wave11/final`. Crawls build on it by composition: new types hold or convert to the existing ones, and no existing plan file is edited.

| Existing piece | Where | How crawls use it |
| --- | --- | --- |
| `PlanDraft` (name, start, up to 6 stops sorted by time, a sky) | `Packages/LoreCore/Sources/LoreCore/PlanInvite.swift` | Not reused as the crawl's draft: a crawl's stops are ordered by hand and number 3 to 8. `CrawlDraft` is new and borrows its conventions (`usualStart`, `daysAhead = 59`). |
| `InviteStop` (name, `at`, area, lat/lng, `Category`, `isPrivate`) | same file | `CrawlPlace` converts to and from it, so the stop search and the morning-after fill keep working. A crawl stop is never `isPrivate`: someone's place can't be on a crawl. |
| `PlanLook`, `PlanTime`, `PlanMoment`, `PlanSky` | same file | Reused as they are: the crawl's sky, its time labels, "now / next" by the plan's own times. |
| `PlanInvite`, `PlanInviteCopy.hosted(_:)` ("Hosted by Juniper Room") | same file | `CrawlPlan.asInvite` gives a `PlanInvite` for views that draw one. The host line reuses the copy. |
| `PlanLink` (`lore://plan?t=`, `/Lore/plan.html?t=`, 32 hex) and `PlanJoinRules.isToken` | `PlanLink.swift`, `WeekRhythm.swift` (`PlanJoinRules`, line 954) | `CrawlLink` is a sibling with the same token rule: `lore://crawl?t=` and `/Lore/crawl.html?t=`. |
| `SentPlan`, `JoinedPlan`, `PlanLists`, `PlanJoinPreselection` | `PlanJoins.swift` | `PlanJoinPreselection`'s rule (only people you follow are pre-picked on "Who was there?") is reused after a crawl. |
| `PlanMorning.plan(for:in:ownerId:now:calendar:)` and `FlowState.fill(from: SentPlan)` | `PlanInvite.swift`; `LoreApp/Views/PlanMakerView.swift` (bottom) | The model for "the crawl becomes last night's log": `CrawlConversion` and `FlowState.fill(from: CrawlNightSeed)`. The call site is `AddFlowView.init` in `LoreApp/Views/AddFlow.swift` (line 157). |
| `PlansAPI` protocol, `LoreAPI.plans` | `LoreApp/API/PlansAPI.swift`, `LoreApp/API/LoreAPI.swift` | Not touched. Crawls get their own protocols (`CrawlPlanStoring` and its siblings, 5.4) and `CrawlServices`, since they must not reach the server. |
| `WeekPlans` / `WeekPlansSource` (closures so tests run offline), `WeekPlansSection`, `PlanMakeRow`, `PlanJoinHost` | `LoreApp/Views/WeekRhythmExplore.swift`, `PlanMakerView.swift` | The pattern for `CrawlCenter`, and the place on Explore where the crawl rows go (`ExploreView.swift` line 1013). |
| `PlanStartSheet`, `PlanStopSearch`, `PlanBackdrop`, `PlanSkyButton`, `WeekCTA`, `WeekPill`, `LNSheetHeader`, `LNButton` | `PlanMakerView.swift`, `PlanSkyView.swift`, week and log views | Called, not edited. |
| `PlanShot` (names, `-dark` twins, fixed New York clock via `WeekShots.ny` / `WeekShots.at`) | `LoreApp/Views/PlanInviteView.swift` (bottom), hooked at `LoreApp/LoreApp.swift` line 692 | The pattern for `CrawlShot`. |
| Web invite page (one file, inline script, asks `rpc/plan_invite` with the anon key, opens `lore://plan?t=`) and its test | `docs/web/plan.html`, `docs/web/plan.test.mjs` | The look and the safety rules (text only, cut to size, no answer can do more than be read) carry over to the crawl pages, which ask no server at all. |
| Server side of plans: `night_plans` (`look`, `link_joins`, `host_label`, `host_venue_id`, `taken_off`), `plan_joins.shown`, `plan_invite`, `join_open_plan`, `set_plan_host`, `plan_host_total` | `supabase/migrations/20261228123000_nights_people_can_join.sql` (its header says NOT APPLIED) | Read only. The draft schema in section 6 hangs crawl tables off `night_plans`. |
| `VenueInfo`, `venues` table, the venue form | `VenuePage.swift`, `supabase/migrations/20261228121000_venue_pages.sql`, `docs/venue-pilot.md` | A host or partner bar is a venue. `CrawlVenue` can be made from a `VenueInfo`. |
| `AgeGate` (18+, Apple's Declared Age Range, band kept on the phone only) | `AgeGate.swift` | Separate. A crawl needs 21+, asked per crawl: `Crawl21Gate`. |
| `ClipGut` (loved, fine, meh), `NightTake`, `NightTakes` | `AppClip.swift`, `NightTakes.swift` | A crawl take is the same gut, plus a favorite stop. The rule that someone else's Fine or Meh is never shown carries over. |
| `draftDistanceMeters(_:_:_:_:)` | `NightDraft.swift` line 258 | The straight-line distance inside the fake route estimator. |

Two facts that shape the plan:

- **`LoreApp/` is not a synchronized folder.** `LoreAppTests`, `LoreAppUITests`, `LoreClip`, `LoreShare` and `LoreWidget` are (`PBXFileSystemSynchronizedRootGroup` in `LoreApp.xcodeproj/project.pbxproj`), but each file under `LoreApp/` has four hand-written entries in the project file. Part 1 adds one synchronized folder, `LoreApp/Universe`, so later parts add app files with no project edits.
- **There is no walking-route code yet.** Nothing in the app uses `MKDirections`. `RouteLoader.swift` is the loading animation, not a route.

---

## 3. Where this feature strains the guardrails

`docs/emotion-guardrails.md` has a section for nights people can join. Its words: *"Avoid: a guest list, a head count, being chased."* *"No tab, no push, no reminder."* *"It never knows or says where anyone is."* *"The place only ever gets a total, from 10 people on. No tickets, payment or drink deals."* *"Saying yes is never being on the night."* And from notifications: *"At most 1 push a day."*

A bar crawl as scoped asks for a cap, a waitlist, check-ins, a nudge and a headcount for bars. The plan below builds each one in the gentlest form that still does the job, and **none of the flags should turn on until Ben and Noah have answered these**. Each row is a decision, with the default this plan builds.

| # | The ask | The rule it meets | What this plan builds (default) |
| --- | --- | --- | --- |
| G1 | Spot cap and waitlist | No guest list, no head count; no scarcity or countdowns (checklist 6) | The cap is stated once as a fact about the night ("Room for 12"). Never "3 spots left", never a bar filling up. When full, the button is "Join the waitlist" with "If a spot opens, you're in." Your own place on the waitlist is words ("You're next" for first, otherwise "You're on the waitlist"), never a number. Only the host sees the whole list, as names in three groups. Everyone else sees names and faces, "and others" past three, as today. |
| G2 | "We're at stop 2 of 4", check-in at each bar | Never live locations; never where anyone is (checklist 3) | The status is the **crawl's**, not a person's: it moves when the host taps, or by the plan's own times if they don't. A check-in is a tap ("I'm here"), never GPS, and asks for no permission. It shows only to people going on that crawl, only while the crawl is on, by first name. It's never on the feed, Explore, a profile or the bar's page. It's deleted with the plan two days later; what stays is on each person's own phone, as the stops their log opens with. **This is still near-live data about people, and needs a yes.** |
| G3 | Time-to-move nudge to the group | At most 1 push a day; no reminder; nudges are opt-in, sent once, private, mutable | Sent only by the host's tap, at most once per leg. On this branch it's an in-app banner on the crawl's page and nothing else: no crawl file may touch `UNUserNotificationCenter` (a test checks). A real notification would need a new rule: "on a crawl night, people who said yes and turned it on can get one note per move, muted from the note itself". That's written down here, not built. |
| G4 | "Running late / meet you at the next stop" | No pressure, no calling out | Only ever set by the person themselves, in one tap. It reads "Sam will meet you at Dante". Nobody is marked late by the clock, by the host or by not checking in, and it clears without comment when they check in. |
| G5 | The bar sees expected headcount and arrival time | A place gets only a total, from 10 on. The venue form promises "We'll never tell you who logged a night at your place" | The bar gets a number and a time per slot, never a name, face or list. The number is exact (a bar staffing for 8 or for 14 needs it), which departs from "from 10 on". Each person is told before they join: "The bars on the route see how many are coming, never who." Rounding to the nearest five is one constant away (`CrawlRules.partnerHeadcountStep`). |
| G6 | 21+ confirmation, web requests, check-ins, a photo roll | Disclosure must match collection | Four **new data types** if this ever reaches the server: a 21+ confirmation per RSVP (a yes and a time, never a birthday), a first name from someone with no account who asks to join on the web, check-ins (person, stop, time), and crawl photos. On this branch all four stay on the device or in the browser's own storage. Before any launch: `docs/privacy-policy.md`, `docs/app-store.md` and `docs/who-can-see-what.md`. |
| G7 | "Automatically converts into the ranked night for everyone" | Saying yes is never being on the night; nobody is on it until they save | Automatic up to the last tap. The morning after, each person's log opens already filled from the crawl: its name, the stops they checked in at, in order, at the times they got there. One tap for how it was (`FlowState.nightOnly`, as `LaunchFlags.inviteIsTheNight` does). Nobody's night is posted for them, and nobody is tagged until the person saving taps. A ranking is a person's own taps, so it can't be made for them anyway. |
| G8 | Approve-to-join | "An ask that was ignored is never told"; `CopyLintTests` bans "declined your request" | A no is silent. The asker sees "Asked to join" until the crawl starts, then the crawl closes for them like any other. Being taken off is silent and final (as `night_plans.taken_off`). |
| G9 | Partner bars | No tickets, payment or drink deals | The partner page has Confirm and nothing else: no price, no deal, no promo field, no payment. A test scans the page for those words. |
| G10 | A way in | One row on Explore; no tab | One row, "Plan a crawl", under "Plan a night". No tab, no feed card, no badge. A crawl is never listed or searchable: the link is the only way in. |

Section 11 has draft wording for a "Bar crawls" section of the guardrails doc. It goes into `docs/emotion-guardrails.md` only after the answers.

---

## 4. Flags

New file `Packages/LoreCore/Sources/LoreCore/LaunchFlags+BarCrawls.swift`. It is an extension in its own file so that it can never conflict with edits to `LaunchFlags.swift` on `wave11/final` or on another universe branch.

```swift
public extension LaunchFlags {
    /// Bar crawls (universe/bar-crawls, not in 1.1). The master switch: "Plan a crawl" on Explore,
    /// Your crawls, a crawl's page and its link. Off: none of it exists.
    static let barCrawls = false
    /// A bar can host a crawl ("Hosted by"), and a stop can name a partner bar. Needs barCrawls.
    static let barCrawlHosts = false
    /// A cap, the waitlist, the 21+ confirmation and asking to join. Needs barCrawls.
    /// Off: a crawl is joined like any night people can join.
    static let barCrawlRSVP = false
    /// The night itself: the status card, check-ins, "Time to move", "Running late". Needs barCrawls.
    static let barCrawlLive = false
    /// The morning after: the log filled from the crawl, the photo roll, the recap card. Needs barCrawls.
    static let barCrawlRecap = false
}
```

New file `Packages/LoreCore/Sources/LoreCore/CrawlGate.swift`:

```swift
public enum CrawlFeature: CaseIterable, Sendable { case planning, hosts, rsvp, live, recap }

public struct CrawlFlags: Equatable, Sendable {
    public var planning, hosts, rsvp, live, recap: Bool
    /// What ships: LaunchFlags, every one of them off.
    public static let launch = CrawlFlags(planning: LaunchFlags.barCrawls, hosts: LaunchFlags.barCrawlHosts,
                                          rsvp: LaunchFlags.barCrawlRSVP, live: LaunchFlags.barCrawlLive,
                                          recap: LaunchFlags.barCrawlRecap)
    public static let allOn = CrawlFlags(planning: true, hosts: true, rsvp: true, live: true, recap: true)
}

public enum CrawlGate {
    /// A feature is on only with the master switch. `debugOverride` is the Debug-only launch argument.
    public static func isOn(_ feature: CrawlFeature, flags: CrawlFlags = .launch, debugOverride: Bool = false) -> Bool
}
```

The app asks through one helper, `CrawlSwitch.isOn(_:)` (new, `LoreApp/Universe/BarCrawls/CrawlServices.swift`). In a Debug build it passes `debugOverride: true` when the app was launched with `-LoreUniverseBarCrawls YES`, so the feature can be walked through on a simulator. In Release that code is compiled out (`#if DEBUG`) and the answer is `CrawlGate.isOn(feature)`, which is `false`.

Why injectable flags: tests need to see both sides. This is the repo's own pattern (`MainNav(exploreTab:profileV2:)`, `yearInReviewEntry(profileV2:tabsShown:)`). `CrawlFlagsTests` asserts that every `LaunchFlags.barCrawl…` is `false` and that no feature is on with the defaults; the day a flag is turned on, that test is the one that has to change, on purpose.

The two web pages have no app flag. They are drafts under `docs/web/universe/bar-crawls/`, not on the live site, and no app build links to them.

---

## 5. Architecture

```
Packages/LoreCore/Sources/LoreCore/Crawl*.swift      pure rules, models, engines, the local store, seed data
        ▲                         ▲
LoreApp/Universe/BarCrawls/*.swift                   docs/web/universe/bar-crawls/*  (standalone drafts)
  CrawlServices  (store, route estimator, clock)       crawl-logic.js   the same rules, in JS
  CrawlCenter    (ObservableObject, like WeekPlans)     crawl-mock.js    local mock data
  views, mounts, shots                                  crawl.html, partner.html, crawl.css
        ▲
5 small hooks in existing files, each behind CrawlSwitch.isOn(…)     supabase/drafts/universe/bar-crawls/*.sql  (never applied)
```

### 5.1 Models (`CrawlModels.swift`, LoreCore, Part 1)

All `Equatable`, `Codable`, `Sendable`. Part 1 defines the data for every phase, so Parts 2 to 6 can be built side by side against fixtures; the behavior (engines) comes with each part.

```swift
public struct CrawlPerson: Identifiable { id: String; userId: String?   // nil: asked on the web, no account
                                          name: String; username: String?; avatarURL: String? }   // init(_ friend: SBFriend)
public struct CrawlVenue: Identifiable  { id: String; name: String; area: String?; latitude: Double; longitude: Double }   // init(_ venue: VenueInfo)
public struct CrawlPlace               { name: String; area: String?; latitude: Double?; longitude: Double?; category: Category }
                                         // init?(_ stop: InviteStop) is nil for a private place; var inviteStop: InviteStop
public enum CrawlHost                  { case person(CrawlPerson), bar(CrawlVenue) }
public struct CrawlPartnerSlot         { venue: CrawlVenue; token: String; status: Status /* asked, confirmed */; confirmedAt: Date? }
public struct CrawlStop: Identifiable  { id: String; place: CrawlPlace; arrivesAt: Date; partner: CrawlPartnerSlot? }
public enum CrawlAccess: String        { case link        // whoever has the link, as a night people can join
                                         case approval }  // "Ask to join": the host says yes
public struct CrawlPlan: Identifiable  { id: String; token: String; name: String; startsAt: Date; timeZoneId: String; look: PlanLook
                                         host: CrawlHost; organizerId: String; stops: [CrawlStop]; legs: [CrawlLeg]
                                         access: CrawlAccess; spotCap: Int?; asks21: Bool; createdAt: Date; cancelledAt: Date? }
                                         // var asInvite: PlanInvite; var link: CrawlLink?; func isOver(now:) (12 h after the start, as PlanInvite)

public enum CrawlRSVPStatus: String    { case asked, going, waitlisted, turnedDown, left, takenOff }
public struct CrawlRSVP                { person: CrawlPerson; status: CrawlRSVPStatus; order: Int   // when they first asked; the waitlist's order
                                         confirmed21At: Date?; via: Via /* app, web */; moveNotes: Bool }
public struct CrawlRoster              { rsvps: [CrawlRSVP] }   // going, waitlist, asked: computed, in `order`

public struct CrawlCheckIn             { personId: String; stopId: String; at: Date }
public struct CrawlLateNote            { personId: String; meetsAtStopId: String?; at: Date }
public struct CrawlMove                { toStopId: String; sentBy: String; at: Date }           // one "Time to move"
public struct CrawlLiveState           { phase: Phase /* notStarted, at(stopIndex), walking(toStopIndex), over */; since: Date
                                         checkIns: [CrawlCheckIn]; late: [CrawlLateNote]; moves: [CrawlMove] }

public struct CrawlPhoto: Identifiable { id: String; personId: String; stopId: String?; takenAt: Date; ref: String }   // a local file or a seed asset
public struct CrawlTake                { personId: String; gut: ClipGut; favoriteStopId: String? }
public struct CrawlNightSeed           { crawlId: String; nightDate: String; title: String; stops: [Stop /* place, minutes */]; people: [CrawlPerson] }

public struct CrawlWorld               { plans: [CrawlPlan]; rosters: [String: CrawlRoster]; live: [String: CrawlLiveState]
                                         photos: [String: [CrawlPhoto]]; takes: [String: [CrawlTake]]
                                         people: [CrawlPerson]; follows: [String: Set<String>]; venues: [CrawlVenue]
                                         managers: [String: [String]] }   // venue id -> the people who may speak for it
public enum CrawlViewer                { case signedOut, person(String), venue(String) }
public struct CrawlSnapshot            { plan: CrawlPlan; mine: CrawlRSVP?; isHost: Bool; people: [CrawlPerson]   // as far as this viewer may see
                                         asked: [CrawlRSVP]; waitlist: [CrawlRSVP]                                 // the host only
                                         isFull: Bool; live: CrawlLiveState?; headcount: Int? }                   // headcount: a partner bar only
```

`CrawlRules` holds the constants: `minStops = 3`, `maxStops = 8`, `usualStay = 45` minutes, `minCap = 2`, `maxCap = 60`, `openFor = 12` hours after the start, `partnerHeadcountStep = 1`, `photosEach = 30`.

`PlanLook` gains `Codable` in the new file (`extension PlanLook: Codable {}`); it's a `String` enum, so the compiler writes it and `PlanInvite.swift` isn't touched.

### 5.2 Rules and engines (LoreCore, pure, each with its own tests)

| File | Part | What it decides |
| --- | --- | --- |
| `CrawlDraft.swift` | 1 | The crawl being made: add, remove, move a stop; times; `problems()` (too few, too many, a time before the one before it, not enough time to walk there, no spot on the map, a cap below who's going, a host bar that isn't on the route). |
| `CrawlRoute.swift` | 1 | `CrawlRouteEstimating`, the deterministic `GridWalkEstimator`, `FixedRouteEstimator` for tests, `CrawlSchedule.times(start:stay:legs:)`, `CrawlRouteSketch` (where the stops go in a drawing with no map tiles). |
| `CrawlLink.swift` | 1 | `lore://crawl?t=` and `https://loreapplication.github.io/Lore/crawl.html?t=`; same token rule as `PlanLink`. |
| `CrawlVisibility.swift` | 1 | `snapshot(of:in:for:)`: what each kind of viewer may see. The one place the privacy rules live; the draft SQL's `crawl_page` mirrors it. |
| `CrawlStore.swift` | 1 | `CrawlPlanStoring`, `LocalCrawlStore` and `FailingCrawlStore`. Each later protocol is declared in its own part's `LocalCrawlStore+….swift`. |
| `CrawlSeed.swift` | 1 | The made-up world (5.5). |
| `CrawlPageContent.swift`, `CrawlHostRules.swift`, `CrawlCopy.swift` | 2 | What a crawl's page says; who may pick a bar as host; the copy. |
| `CrawlRSVPEngine.swift`, `Crawl21Gate.swift`, `CrawlRSVPCopy.swift` | 3 | Section 5.6. |
| `CrawlLiveEngine.swift`, `CrawlMoveRules.swift`, `CrawlLiveCopy.swift` | 4 | Section 5.7. |
| `CrawlConversion.swift`, `CrawlRecap.swift`, `CrawlRecapCopy.swift` | 5 | Section 5.8. |
| `CrawlPartnerView.swift` | 6 | What a partner bar's page lists: slot, arrival, headcount. |

### 5.3 Route estimating

```swift
public struct CrawlCoordinate { latitude: Double; longitude: Double }
public struct CrawlLeg        { fromStopId: String; toStopId: String; meters: Double; walkMinutes: Int
                                path: [CrawlCoordinate]; source: Source /* estimate, maps */ }
public protocol CrawlRouteEstimating: Sendable {
    /// One leg between each stop and the next. Throws when a stop has no spot.
    func legs(between stops: [CrawlStop]) async throws -> [CrawlLeg]
}
```

- **`GridWalkEstimator`** (LoreCore): straight-line metres (`draftDistanceMeters`) × 1.3 for streets, at 80 m a minute, rounded up, never under 1. The path is the two ends. Same input, same answer, on a Mac or a phone: this is what tests, screenshots and the web page use.
- **`FixedRouteEstimator`** (LoreCore): answers from a table, or throws, for tests.
- **`MapKitCrawlRouteEstimator`** (app, Part 2): `MKDirections` with `transportType = .walking`, one request per leg (7 at most), each answer kept for the life of the draft. Any error, a timeout of 4 s, or no connection falls back to `GridWalkEstimator` for that leg, and the leg says so (`source: .estimate`; the page writes "about 6 min"). It takes its directions call as a closure, so its test never reaches MapKit. It is never used under XCTest or `-LoreShotScreen`.

The map is SwiftUI `Map` with `MapPolyline` and numbered pins (the app's deployment target is iOS 17.0, which has both). Screenshots and tests draw `CrawlRouteSketchView` instead, from `CrawlRouteSketch`, so they never wait for tiles.

### 5.4 The store boundary

```swift
public protocol CrawlPlanStoring: Sendable {
    func crawls(for viewer: CrawlViewer) async throws -> [CrawlSnapshot]        // hosting, going, waitlisted, asked
    func crawl(id: String, for viewer: CrawlViewer) async throws -> CrawlSnapshot?
    func crawl(token: String, for viewer: CrawlViewer) async throws -> CrawlSnapshot?
    func save(_ draft: CrawlDraft, id: String?, by organizer: CrawlPerson) async throws -> CrawlPlan
    func cancel(id: String, by personId: String) async throws
}
public protocol CrawlRSVPStoring: Sendable    { func rsvp(_ action: CrawlRSVPAction, crawlId: String) async throws -> CrawlRSVPOutcome }          // Part 3
public protocol CrawlLiveStoring: Sendable    { func live(_ action: CrawlLiveAction, crawlId: String) async throws -> CrawlLiveState }             // Part 4
public protocol CrawlRecapStoring: Sendable   { func add(_ photo: CrawlPhoto, crawlId: String) async throws; func remove(photoId:crawlId:by:) …
                                                func give(_ take: CrawlTake, crawlId: String) async throws; func recap(crawlId:for:) … }          // Part 5
public protocol CrawlPartnerStoring: Sendable { func slots(venueToken: String) async throws -> [CrawlPartnerView.Slot]
                                                func confirm(slotToken: String) async throws }                                                   // Part 6
```

Five small protocols, not one big one, so each part adds its own and nobody edits another's.

**`LocalCrawlStore`** (LoreCore, an `actor`) is the only implementation on this branch. It holds a `CrawlWorld`, a clock (`@Sendable () -> Date`) and an id maker, both passed in, so tests are exact. It is thin on purpose: every change is `world = Engine.apply(action, to: world, …)`, so the rules are tested without it and a later `SupabaseCrawlStore` only has to carry the same actions to RPCs. Each part adds its conformance in its own file (`LocalCrawlStore+RSVP.swift`, `+Live.swift`, `+Recap.swift`, `+Partner.swift`) through one internal door, `func change<T>(_ body: (inout CrawlWorld) throws -> T) rethrows -> T`.

`FailingCrawlStore` (LoreCore, public, beside `LocalCrawlStore`, so both test suites can use it) throws on every call, for the "put it back when the server said no" tests.

**In the app** (`LoreApp/Universe/BarCrawls/`):

- `CrawlServices`: `static let local: LocalCrawlStore` (over a JSON file in Application Support, `universe-bar-crawls.json`, removed on sign-out), `static var plans: any CrawlPlanStoring = local`, `static var routes: any CrawlRouteEstimating`, `static var now: () -> Date`. Each later part adds its own door in its own file, for example `extension CrawlServices { static var rsvps: any CrawlRSVPStoring = local }` in `CrawlCenter+RSVP.swift`, so `CrawlServices.swift` is written once. Tests swap a door for a fake and put it back. Under `-LoreUniverseBarCrawls YES`, the local store starts from `CrawlSeed.world(now:)`. The route door is the grid rule in Part 1 and becomes the MapKit estimator in Part 2.
- `CrawlCenter`: `@MainActor final class … : ObservableObject`, the crawl twin of `WeekPlans`: `crawls`, `refresh()`, `open(_:)`, and a change shows at once and is put back if the store throws. Parts 3, 4 and 5 add their calls in `CrawlCenter+RSVP.swift`, `+Live.swift`, `+Recap.swift`.

### 5.5 Seed data (`CrawlSeed.swift`, Part 1)

One made-up world, fixed to a clock the caller passes in, so the same seed reads as "next Saturday", "tonight at stop 2" or "the morning after". People are the repo's own demo cast (Noah, Sam Okafor, Ava, Jo, Leo, Maya, Jordan Lee, Nia Brooks, Theo, Dev) with ids in the demo range (`0de00000-0000-4000-8000-…`). Plain stops reuse the places the repo's demos already name. **Host and partner bars are invented**, since a "Hosted by" or "Partner" mark on a real bar would claim a deal that doesn't exist.

| Crawl | Host | Stops (arrive) | Joining | State it's for |
| --- | --- | --- | --- | --- |
| West Village Winter Crawl, Sat Jan 16 2027, 8 PM | Noah (a person) | Bar Pisellino 8:00, Dante 9:15, Employees Only 10:30, Smalls 11:45 | link, no cap | the plain case; live mode at "stop 2 of 4"; the morning after |
| Juniper Room's Thursday Crawl, Thu Jan 21 2027, 7 PM | Juniper Room (a bar) | Juniper Room 7:00, The Lantern 8:10 (partner, confirmed), Half Moon Social 9:20 (partner, asked), Velvet Anchor 10:30, Night Heron 11:40 | link, room for 12: 12 going, 2 waiting | hosted, partners, a full crawl, the waitlist, the bar's page |
| Jo's Birthday Crawl, Fri Jan 29 2027, 8:30 PM | Jo (a person) | 3 stops | ask to join, room for 8: 5 going, 2 asked | approval |
| An eight-stop crawl and a two-stop draft | Noah | | | the limits, and `problems()` |

Coordinates are rough West Village ones, good enough for a 4 to 9 minute walk between stops. The seed also holds check-ins, one "Running late", one move, six photos (asset names, no files) and four takes for the first crawl.

### 5.6 RSVPs (`CrawlRSVPEngine.swift`, Part 3)

```swift
public enum CrawlRSVPAction { case ask(CrawlPerson, confirmed21: Bool, via: CrawlRSVP.Via)
                              case approve(personId: String, by: String), turnDown(personId: String, by: String)
                              case leave(personId: String), takeOff(personId: String, by: String)
                              case setCap(Int?, by: String) }
public enum CrawlRSVPOutcome { case going, waitlisted(isNext: Bool), asked, needs21, closed, notOpen, unchanged }
public enum CrawlRSVPEvent   { case movedUp(personId: String) }        // a waitlisted person got a spot
public enum CrawlRSVPEngine {
    public static func apply(_ action: CrawlRSVPAction, to roster: CrawlRoster, plan: CrawlPlan, now: Date)
        -> (roster: CrawlRoster, outcome: CrawlRSVPOutcome, events: [CrawlRSVPEvent])
}
```

The rules, each one a test:

1. **21+ first.** On a crawl that asks (`asks21`, on unless turned off), `ask` without `confirmed21` answers `needs21` and changes nothing. The confirmation is a tap on "I'm 21 or older", kept as a time on the RSVP. No birthday, no ID. `Crawl21Gate` also takes an age band's lower bound, so Apple's Declared Age Range can answer for the person later without changing callers.
2. **A link crawl:** `ask` → `going` while there's room, else `waitlisted`.
3. **An approval crawl:** `ask` → `asked`. `approve` → `going` if there's room, else `waitlisted`; being approved once is enough, the waitlist needs no second yes. `turnDown` → `turnedDown`, which the asker never sees as such (G8).
4. **Moving up is automatic.** After any change, while `going.count < cap` and someone is waiting, the one with the lowest `order` becomes `going`, and a `movedUp` event is recorded. A spot opens when someone leaves, is taken off, or the cap is raised or removed.
5. **Lowering the cap** never takes anyone off. It can't be set below `going.count` (`problems()` says so); nothing moves up until there's room.
6. **The host has a place** and counts toward the cap.
7. **Left and back:** someone who left can ask again and gets a new `order` (the back of the line). Someone taken off gets `notOpen`, always. Asking twice is `unchanged`.
8. **The list closes** when the crawl starts: no more moving up (nobody gets "you're in" at 11 PM for a crawl that left at 8). Leaving stays possible. After `CrawlRules.openFor`, every action is `closed`.
9. **A bar-hosted crawl is always a link crawl.** A bar never sees who asks, so it can't approve; `CrawlDraft.problems()` refuses `.approval` with a bar host (G5).

`CrawlVisibility` decides who sees the result: the host sees names in Going, Waitlist and Asked; someone going sees who else is going (first names, faces, "and others" past three); on a bar-hosted crawl they see only friends, as `plan_invite` does today; someone signed out sees the route, the host line, "Room for 12" and whether it's full, and no names.

### 5.7 The night (`CrawlLiveEngine.swift`, Part 4)

```swift
public enum CrawlLiveAction { case start(by: String), arrive(stopIndex: Int, by: String), move(by: String)    // the host
                              case checkIn(personId: String, stopId: String)
                              case runningLate(personId: String, meetsAtStopId: String?), finish(by: String) }
public enum CrawlLiveEngine {
    public static func apply(_ action: CrawlLiveAction, to state: CrawlLiveState, plan: CrawlPlan, roster: CrawlRoster, now: Date)
        -> (state: CrawlLiveState, events: [CrawlLiveEvent])
    /// With no taps from the host, the plan's own times decide, as PlanMoment does.
    public static func moment(_ state: CrawlLiveState, plan: CrawlPlan, now: Date) -> CrawlMoment   // stop 2 of 4, at or walking, the next stop, its walk
    /// The host's own prompt: it's about time to go. Never sent to anyone by itself.
    public static func suggestsMove(_ state: CrawlLiveState, plan: CrawlPlan, now: Date) -> Bool
}
```

- **The status card** says "Stop 2 of 4", the bar's name, and "next Employees Only, 10:30 PM, 6 min walk". It's drawn inside `TimelineView(.everyMinute)`, as `PlanInviteView` draws "now and next".
- **Check-in:** only someone going, only at the stop the crawl is at or the one it's walking to, once per stop; a second tap changes nothing. No location is read.
- **Time to move:** `move(by:)` from the host only, once per leg (a second is dropped), not before the crawl starts and not after the last stop. `suggestsMove` turns true when `now ≥ next.arrivesAt − walkMinutes − 5 min`; it only lights the host's button. Delivery goes through `CrawlMoveDelivering` (a protocol): `InAppCrawlMoves` shows a banner on the crawl's page; `RecordingCrawlMoves` is the test fake. There is no notification implementation on this branch (G3).
- **Running late:** one tap, by the person. `meetsAtStopId` is the next stop ("meet you at the next stop") or nil ("running late"). Checking in anywhere clears it.
- **It ends** when the host taps Done at the last stop, or by the clock: 3 hours after the last stop's time, or `CrawlRules.openFor` after the start, whichever is first.

### 5.8 The morning after (`CrawlConversion.swift`, `CrawlRecap.swift`, Part 5)

- **`CrawlConversion.seed(for:plan:live:roster:follows:calendar:) -> CrawlNightSeed?`** Nil unless the person was going and the crawl is over. The stops are the ones they checked in at, in route order, at the time of each check-in. With no check-ins at all (they never opened the app that night), it's every stop at the plan's times, since that's the best guess and it's theirs to change. The people are the others who checked in at one of the same stops; only the ones they follow are pre-picked on "Who was there?" (`PlanJoinRules.preselected`, the existing rule), the rest are faces to tap.
- **The log opens filled** (`FlowState.fill(from: CrawlNightSeed)`, app): name, stops, times, `nightOnly = true`. Then the existing flow: one tap for how it was, at most one face-off, the card. Nothing is saved until the person saves it (G7).
- **One night, many sides.** In the local world the crawl keeps which night each person saved (`CrawlRecap.nights`), so the recap can say whose sides are in. On the server this is the existing shared night (`nights.tagged_from_night_id`); see the draft SQL.
- **Takes.** `CrawlTake`: the gut and a favorite stop. `CrawlRecap.favorite(of:)` is the stop most people picked, the earlier one on a tie, shown as a name with no count. Someone else's Fine or Meh is never shown, only "added their side" (the rule in `NightTakes.swift`).
- **The photo roll.** `CrawlRecap.roll(photos:stops:)`: photos by stop, then by time, each with whose it is. Anyone who was going can add theirs and take their own back; the host can hide one from the roll. On this branch photos are files in the app's own folder and nothing is uploaded.
- **The recap card.** `CrawlRecapCardContent` (pure): the name, the day, the stops numbered in order, "1.2 miles on foot", who by first name ("and others", no number), the favorite. `CrawlRecapCardView` draws it at 1080 × 1920 and shares an image through the existing `ShareSheet(items:)`. No score, no rank and no head count on it.

---

## 6. Draft SQL plan

Folder: `supabase/drafts/universe/bar-crawls/`. **Drafts. Never applied, never copied into `supabase/migrations/`, and not read by CI.** Each file opens with that warning and names the part that wrote it. They exist so the local rules have a written server twin, and so whoever ships this later starts from something reviewed.

The shape: a crawl **is a `night_plans` row** (so its link, its expiry and its cleanup are the existing ones) with rows beside it.

| File | Part | Tables | Functions |
| --- | --- | --- | --- |
| `README.md` | 1 | | What this folder is, and the order to read it in. |
| `0001_crawls.sql` | 1 | `crawl_details` (`plan_id` pk → `night_plans` on delete cascade, `access`, `spot_cap`, `asks_21`, `host_kind`, `host_venue_id`, `time_zone`), `crawl_stops` (`plan_id`, `position` 1…8, `venue_id` null, `name`, `arrives_at`, `lat`, `lng`, `walk_minutes_next`, `walk_meters_next`) | `crawl_page(p_token)` for anon and authenticated: the `CrawlVisibility` rules. `save_crawl(...)`. A note: `lore_private.can_join_plan` must refuse a plan that has `crawl_details`, or 1.1's `join_open_plan` would walk past the cap and the 21+ ask. That is a change to a live function, so it is a real migration on the day this ships, not now. |
| `0002_crawl_rsvps.sql` | 3 | `crawl_rsvps` (`plan_id`, `user_id` null, `web_name` null, `status`, `ord` bigserial, `confirmed_21_at`, `via`, `move_notes`) | `crawl_ask`, `crawl_decide`, `crawl_leave`, `crawl_take_off`, `lore_private.crawl_move_up(plan)` under the same advisory lock pattern as `plan_joins_enforce_limit`, fired after any status or cap change. |
| `0003_crawl_live.sql` | 4 | `crawl_live` (`plan_id`, `phase`, `stop_position`, `since`), `crawl_checkins` (`plan_id`, `user_id`, `position`, `at`, unique per person and stop), `crawl_moves` (unique per plan and leg), `crawl_late` | `crawl_live_act(...)`. Everything here goes with the plan, 2 days after it starts: a check-in never outlives the crawl. |
| `0004_crawl_recap.sql` | 5 | `crawl_takes`; photos reuse `night_photos` through `add_shared_night_photo` | `crawl_night_seed(p_plan)`: the caller's own seed. Nothing here writes a night for anyone. |
| `0005_crawl_partners.sql` | 6 | `crawl_partner_slots` (`plan_id`, `position`, `venue_id`, `token`, `status`, `confirmed_at`) | `crawl_partner_view(p_token)` for anon: a time and a number per slot, never a row of `crawl_rsvps`. `crawl_partner_confirm(p_token)`. |

Every function is `security definer` with `set search_path = ''`, revoked from `public`, and ends with a self-test block, as the existing plan migrations do. Each file also sketches its pgTAP test as comments, so the tests exist in outline when the schema graduates.

Optional check for whoever writes them: the drafts can be parsed against a throwaway local Postgres (the portable Postgres 17 recipe from the Dec 22 audit), never against Supabase. Not required to finish a part.

---

## 7. Noah-file avoidance map

**Never edited, in any part:**

| Claimed | The files |
| --- | --- |
| `NightBriefCard.swift` | `LoreApp/Views/NightBriefCard.swift` (`NightBriefMapView`, `HallOfFameShortLine`, `NightBriefShot`) |
| The feed card | `LoreApp/Views/FeedView.swift`, `LoreApp/Views/NightPhotoCard.swift`, `LoreApp/Views/FeedMixViews.swift` |
| `NightCommentsView` | `LoreApp/Views/NightSocial.swift` (all of it) |
| Photo viewers | `LoreApp/Views/NightPhotosSection.swift` (`PhotoPagerView`), `LoreApp/Views/EditProfileView.swift` (`AvatarPhotoViewer`) |
| How night pages open, swipe down to close | `LoreApp/Views/NightView.swift`, and `LoreApp/RootView.swift` (`openNight`, its `.sheet`, line 3539 on) |
| Share on shared nights | `NightView.share(_:)` (line 568), "Share this night" in `LoreApp/Views/NightRecapView.swift`, "Share the night, from all of us" in `LoreApp/Views/OverlapViews.swift`, and the route's share card in `LoreApp/Views/SharedRouteView.swift` |
| Night cards in profiles | `LoreApp/Views/ProfileParts.swift`, `ProfileV2View.swift`, `NightsView.swift`, `ProfileGalleryView.swift`, `ProfileView.swift`, `FriendProfileView.swift` |

What that rules out, and what crawls do instead:

- A crawl never appears as a feed card or a profile card. It lives on Explore and on its own page.
- The live status is never a card at the top of the feed (`FeedView` hosts that spot). It's a row on Explore and a small pill over the tab bar, drawn by a modifier in `LoreApp.swift`.
- The photo roll has its own plain grid and pager (`CrawlPhotoRollView`). It doesn't open `PhotoPagerView`.
- The recap has its own share button and card. It doesn't hang anything on a night page's Share.
- After a crawl, each person's saved night is an ordinary night, and Noah's screens show it like any other, with no crawl mark.
- `RootView.swift` gets no hook at all, though `PlanJoinHost` is there: the crawl's presenter is attached in `LoreApp.swift` beside `.onOpenURL`.

**The only edits to existing files, all in Part 1:**

| File | Where | The line |
| --- | --- | --- |
| `LoreApp.xcodeproj/project.pbxproj` | `PBXFileSystemSynchronizedRootGroup` section; the `LoreApp` group's children (line 901); the `LoreApp` target (line 1053) | One synchronized folder, `LoreApp/Universe`, in the app target. Three small edits. |
| `LoreApp/LoreApp.swift` | `openIncoming(_:)`, after the `PlanLink.isPlanLink(url)` branch (line 202) | `} else if CrawlSwitch.isOn(.planning), let link = CrawlLink.parse(url) { CrawlRouter.shared.open(link)` |
| `LoreApp/LoreApp.swift` | beside `.onOpenURL { url in openIncoming(url) }` (line 111) | `.modifier(CrawlLinkHost(isOn: CrawlSwitch.isOn(.planning)))` |
| `LoreApp/LoreApp.swift` | `ScreenshotHarness`'s switch, after the `PlanShot` case (line 692). Debug only. | `case let name where CrawlShot.screens.contains(name): CrawlShot(name: name)` |
| `LoreApp/Views/ExploreView.swift` | after the `WeekPlansSection(...)` block (line 1013) | `if CrawlSwitch.isOn(.planning) { CrawlExploreSection() }` |
| `LoreApp/Views/AddFlow.swift` | `AddFlowView.init`, right after the block that begins `if prefill == nil, let plan = Self.lastNightsPlan(...)` (line 157). Added after it, so no existing line changes; a crawl you went on wins over a plan of your own for the same evening. | `if prefill == nil, CrawlSwitch.isOn(.recap), store.restorableDraft == nil, let seed = CrawlMorning.seed(for: auth.prefillNightDate ?? start.date) { start.date = auth.prefillNightDate ?? start.date; start.fill(from: seed) }` |

`scripts/ci-screenshots.sh` is **not** edited: crawl screens are shot by naming them in `SCREENS=…`, so the 1.1 tour and its `ScreenshotTourTests` are untouched. `LaunchFlags.swift`, `LoreAPI.swift`, `PlansAPI.swift`, `PlanInvite.swift`, `WeekRhythmExplore.swift`, `docs/web/plan.html`, `docs/emotion-guardrails.md`, `docs/privacy-policy.md` and `docs/app-store.md` are not edited either.

`CrawlHookGuardTests` (Part 1, LoreCore, reading the repo's files as `ScreenshotTourTests` does) keeps this true: every line in those three Swift files that names a `Crawl…` type is on, or within two lines after, a `CrawlSwitch.isOn(` check, or is the Debug harness's `CrawlShot` case; none of the files in the first table contains `CrawlSwitch`, `CrawlGate`, `CrawlCenter`, `CrawlServices` or `LaunchFlags.barCrawl`; no file under `supabase/migrations`, `supabase/held` or `supabase/tests` contains `crawl_`. (The word "Crawl" alone can't be the test: the demo night "WV Holiday Bar Crawl" is already in several of Noah's files.)

And by hand, at the end of every part:

```sh
git diff --stat f817bb09f...HEAD -- LoreApp/Views/NightBriefCard.swift LoreApp/Views/FeedView.swift LoreApp/Views/NightPhotoCard.swift \
  LoreApp/Views/FeedMixViews.swift LoreApp/Views/NightSocial.swift LoreApp/Views/NightPhotosSection.swift LoreApp/Views/EditProfileView.swift \
  LoreApp/Views/NightView.swift LoreApp/RootView.swift LoreApp/Views/NightRecapView.swift LoreApp/Views/OverlapViews.swift \
  LoreApp/Views/SharedRouteView.swift LoreApp/Views/ProfileParts.swift LoreApp/Views/ProfileV2View.swift LoreApp/Views/NightsView.swift \
  LoreApp/Views/ProfileGalleryView.swift LoreApp/Views/ProfileView.swift LoreApp/Views/FriendProfileView.swift supabase/migrations supabase/held supabase/tests
```

It must print nothing. (After merging `origin/wave11/final` in, compare against the merge's second parent instead, since Noah's own changes arrive that way.)

---

## 8. File layout

```
Packages/LoreCore/Sources/LoreCore/
  LaunchFlags+BarCrawls.swift  CrawlGate.swift  CrawlModels.swift  CrawlDraft.swift  CrawlRoute.swift  CrawlLink.swift
  CrawlVisibility.swift  CrawlStore.swift  CrawlSeed.swift                                               (Part 1)
  CrawlPageContent.swift  CrawlHostRules.swift  CrawlCopy.swift                                          (Part 2)
  CrawlRSVPEngine.swift  Crawl21Gate.swift  CrawlRSVPCopy.swift  LocalCrawlStore+RSVP.swift              (Part 3)
  CrawlLiveEngine.swift  CrawlMoveRules.swift  CrawlLiveCopy.swift  LocalCrawlStore+Live.swift           (Part 4)
  CrawlConversion.swift  CrawlRecap.swift  CrawlRecapCopy.swift  LocalCrawlStore+Recap.swift             (Part 5)
  CrawlPartnerView.swift  LocalCrawlStore+Partner.swift                                                  (Part 6)
Packages/LoreCore/Tests/LoreCoreTests/
  Crawl…Tests.swift (one per source file)      Resources/crawl-rsvp-cases.json (Part 3)
LoreApp/Universe/BarCrawls/          a synchronized folder: files here need no project edits
  CrawlServices.swift  CrawlCenter.swift  CrawlHooks.swift  CrawlMorningFill.swift  CrawlShot.swift
  CrawlRSVPMount.swift  CrawlLiveMount.swift  CrawlRecapMount.swift
  CrawlPlanShots.swift  CrawlRSVPShots.swift  CrawlLiveShots.swift  CrawlRecapShots.swift                 (Part 1: stubs)
  …each later part's views
LoreAppTests/Crawl…AppTests.swift    a synchronized folder already
docs/web/universe/bar-crawls/        crawl.html  partner.html  crawl.css  crawl-logic.js  crawl-mock.js  crawl-page.js
                                     partner-page.js  crawl.test.mjs  README.md                           (Part 6)
supabase/drafts/universe/bar-crawls/ README.md  0001…0005 *.sql
docs/universe/bar-crawls.md          this page
```

**How the parts stay out of each other's way.** Part 1 lands every edit to an existing file, and a stub for each thing a later part fills in:

- `CrawlHooks.swift` holds `CrawlExploreSection` (draws nothing until Part 2), `CrawlLinkHost` and `CrawlRouter` (hold a link, open nothing until Part 2) and `CrawlMorning.seed(for:)` (nil until Part 5).
- `CrawlRSVPMount`, `CrawlLiveMount`, `CrawlRecapMount`: three views, each `init(snapshot: CrawlSnapshot, center: CrawlCenter)` with an empty body. Part 2's crawl page places all three. Parts 3, 4 and 5 each fill in their own.
- `CrawlShot` (Debug) joins four lists, `CrawlPlanShots.names`, `CrawlRSVPShots.names`, `CrawlLiveShots.names`, `CrawlRecapShots.names`, each empty until its part.

So after Part 1, each part owns a set of files nobody else edits, and Parts 2 to 6 touch no existing file.

---

## 9. Commands

All from `/Users/benwilson/lore-side/wt-universe-bar-crawls`. The wrapper waits for `~/lore-side/heavy-work.lock`, holds it for one command, and runs it at low priority. Build caches are this branch's own (`~/lore-side/dd-universe-bar-crawls` and `…-core`), so nothing is rebuilt from scratch between runs and nothing collides with another session.

```sh
# A. LoreCore, the crawl tests only (seconds; every crawl test class is named Crawl…Tests)
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh swift test --package-path Packages/LoreCore \
  --scratch-path /Users/benwilson/lore-side/dd-universe-bar-crawls-core --jobs 3 --filter Crawl

# B. LoreCore, everything (required before a part is done)
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh swift test --package-path Packages/LoreCore \
  --scratch-path /Users/benwilson/lore-side/dd-universe-bar-crawls-core --jobs 3

# C. Build the app and its tests once (again after any code change)
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh xcodebuild build-for-testing -project LoreApp.xcodeproj -scheme LoreApp \
  -destination 'platform=iOS Simulator,name=Lore Test iPhone' -derivedDataPath /Users/benwilson/lore-side/dd-universe-bar-crawls \
  -jobs 3 CODE_SIGNING_ALLOWED=NO

# D. One app test class, without rebuilding (swap the class name)
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh xcodebuild test-without-building -project LoreApp.xcodeproj -scheme LoreApp \
  -destination 'platform=iOS Simulator,name=Lore Test iPhone' -derivedDataPath /Users/benwilson/lore-side/dd-universe-bar-crawls \
  CODE_SIGNING_ALLOWED=NO -only-testing:LoreAppTests/CrawlHooksAppTests

# E. Both suites, whole (required before a part is done). Builds, then tests; exits non-zero if either fails.
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh env DERIVED_DATA_PATH=/Users/benwilson/lore-side/dd-universe-bar-crawls scripts/test.sh

# F. Screenshots of named screens, standard and XL text, from the app C built (swap SCREENS and the part's folder)
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh env SIM_NAME="Lore Test iPhone" SIZES="large accessibility-extra-large" \
  SCREENS="crawl-make-dark crawl-page-dark" bash scripts/ci-screenshots.sh \
  /Users/benwilson/lore-side/dd-universe-bar-crawls/Build/Products/Debug-iphonesimulator/LoreApp.app \
  /Users/benwilson/lore-side/universe-bar-crawls-shots/part2
xcrun simctl ui "Lore Test iPhone" content_size large      # put the simulator's text size back
python3 scripts/screenshot_harness.py --pr-dir /Users/benwilson/lore-side/universe-bar-crawls-shots/part2 \
  --out /Users/benwilson/lore-side/universe-bar-crawls-shots/part2-report   # flags blank or broken frames; needs Pillow
```

Notes:
- `Lore Test iPhone` exists on this Mac and is booted (`DF9C0CD8-5120-4088-B898-8D4BBB82CC43`). Don't erase it or shut it down. If a run is silent for 10 minutes: `xcrun simctl shutdown "Lore Test iPhone" && xcrun simctl boot "Lore Test iPhone"`, then once more (AGENTS.md, "Hang guard").
- A `-dark` screen sets its own color scheme, as `PlanShot` does. No simulator appearance change is needed.
- There is no `node` or `deno` on this Mac, and no workflow in `.github/workflows` runs `docs/web/*.test.mjs`. So the web pages' rules are tested from Swift, with JavaScriptCore, inside command A (Part 6). JavaScriptCore was checked from `swift` on this Mac on Jan 1 2027: it runs a script and settles a promise.
- To look at a web page by hand (light, no lock needed): `python3 -m http.server 8765 --directory docs/web/universe/bar-crawls`, then `http://localhost:8765/crawl.html?t=0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a`.

---

## 10. The build, in six parts

Order: **Part 1 first. Then Parts 2, 3, 4 and 5 in any order or side by side. Part 6 after Part 3.** Each part ends with B and E green, the `git diff --stat` from section 7 empty, and a row in the build log.

### Part 1. Foundation: flags, models, route rule, local store, seed, and every hook (all inert)

**Goal.** Everything later parts stand on, and every change to an existing file, in one reviewable step that changes nothing a person can see.

**New files**

- LoreCore: `LaunchFlags+BarCrawls.swift`, `CrawlGate.swift`, `CrawlModels.swift`, `CrawlDraft.swift`, `CrawlRoute.swift`, `CrawlLink.swift`, `CrawlVisibility.swift`, `CrawlStore.swift`, `CrawlSeed.swift`.
- LoreCore tests: `CrawlFlagsTests`, `CrawlModelsTests`, `CrawlDraftTests`, `CrawlRouteTests`, `CrawlLinkTests`, `CrawlVisibilityTests`, `CrawlStoreTests`, `CrawlSeedTests`, `CrawlHookGuardTests`, `CrawlCopyGuardTests`.
- App, in `LoreApp/Universe/BarCrawls/`: `CrawlServices.swift` (with `CrawlSwitch`), `CrawlCenter.swift`, `CrawlHooks.swift`, `CrawlMorningFill.swift`, `CrawlShot.swift`, the three mounts and the four shot lists (stubs).
- App tests: `CrawlHooksAppTests`, `CrawlCenterAppTests`.
- `supabase/drafts/universe/bar-crawls/README.md`, `0001_crawls.sql`.

**Existing files hooked:** the six rows in section 7. Nothing else.

**Models, protocols, seed:** sections 5.1 to 5.5. `CrawlDraft` in full:

```swift
public struct CrawlDraft: Equatable {
    public var name: String; public var look: PlanLook; public var host: CrawlHost
    public var access: CrawlAccess; public var spotCap: Int?; public var asks21: Bool
    public private(set) var startsAt: Date; public private(set) var stops: [Stop]   // Stop: id, place, arrivesAt, partner, timeIsSet
    public init(startsAt: Date, host: CrawlHost, look: PlanLook = .midnight)
    public init(changing plan: CrawlPlan)
    public mutating func add(_ place: CrawlPlace)          // refused past 8; after the last stop, a usual stay later
    public mutating func remove(_ id: String); public mutating func move(_ id: String, to index: Int)
    public mutating func start(at date: Date)              // the whole night moves with it, as PlanDraft.start(at:)
    public mutating func setArrival(_ id: String, to clock: Date, calendar: Calendar)   // marks that stop's time as set by hand
    public mutating func setPartner(_ venue: CrawlVenue?, at id: String)
    public mutating func retime(legs: [CrawlLeg])          // every time not set by hand: the one before + a usual stay + the walk
    public func problems(legs: [CrawlLeg], going: Int) -> [CrawlDraftProblem]
    public func title(calendar: Calendar) -> String        // "Saturday's crawl" until it's named
}
```

**Tests**

- `CrawlFlagsTests`: all five flags are `false`; with the defaults no feature is on; a sub-flag without the master is off; `allOn` turns all five on; `debugOverride` turns them on.
- `CrawlDraftTests`: 3 to 8; a ninth is refused; moving a stop keeps hand-set times with their stops; `retime` fills the rest from the legs; each problem has a case; a private place can't be added; changing a saved crawl and saving gives the same plan.
- `CrawlRouteTests`: the grid rule on known pairs (400 m in a line is 7 minutes); never under a minute; the same answer twice; a stop with no spot throws; `FixedRouteEstimator` answers its table and throws on request; the sketch keeps every stop inside its frame and in order.
- `CrawlLinkTests`: the cases `WeekRhythmTests` has for `PlanLink`, for crawl links; a plan link is not a crawl link and the other way round.
- `CrawlVisibilityTests`: for each seed crawl and each viewer (signed out, host, going, waiting, asked, taken off, a stranger, a partner bar): exactly what's in the snapshot. No name ever reaches `.signedOut` or `.venue`.
- `CrawlStoreTests`: save, read by id and by token, change, cancel; someone else can't change or cancel; ids and tokens come from the maker passed in; the world survives a round trip through JSON.
- `CrawlSeedTests`: every seed crawl has no `problems()`; every person and venue an id; the same world for the same clock.
- `CrawlHookGuardTests`: section 7. `CrawlCopyGuardTests`: every string literal in `Crawl*.swift` (LoreCore and app) is free of the week's banned list ("right now", "hurry", "last chance", …), of scarcity ("spots left", "left!", "almost full", "filling up"), of blame ("you're late", "late again", "no-show"), of emoji; and no crawl source file contains `UNUserNotificationCenter`, `UNNotificationRequest`, `URLSession`, `SupabaseAPI.` or `LoreAPI.`.
- `CrawlHooksAppTests` (`@MainActor`, `@testable import LoreApp`): with the shipping flags `CrawlSwitch.isOn` is false for all five; `CrawlExploreSection` has nothing to show; a crawl link is left alone; `CrawlMorning.seed` is nil; `FlowState.fill(from: CrawlNightSeed)` sets the title, the stops in order with their minutes, `nightOnly`, and leaves `tagged` empty.
- `CrawlCenterAppTests`: over a `LocalCrawlStore` with the seed, `refresh()` lists the viewer's crawls; over `FailingCrawlStore` it keeps what it had.

**Screenshots:** none of its own. It proves nothing moved: shoot `plan-row-dark explore-friends-dark plan-make-dark` at this commit and at `f817bb09f` and compare with `scripts/screenshot_harness.py --pr-dir … --baseline-dir …`; all three must come back unchanged.

**Depends on:** nothing. **Everything else depends on it.**

**Risk to settle here:** the synchronized `LoreApp/Universe` folder in a target whose other files are listed one by one is the project format's own feature (`objectVersion = 77`, and four other targets use it), but it has not been tried in this project's app target. The first run of command C settles it. If it doesn't build, fall back to listing each new file the old way (four entries each, as `PlanInviteView.swift` at lines 136, 429, 798 and 1406), and say so in the build log, because later parts then edit the project file too and can no longer run side by side without care.

**Commands**

```sh
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh swift test --package-path Packages/LoreCore --scratch-path /Users/benwilson/lore-side/dd-universe-bar-crawls-core --jobs 3 --filter Crawl
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh xcodebuild build-for-testing -project LoreApp.xcodeproj -scheme LoreApp -destination 'platform=iOS Simulator,name=Lore Test iPhone' -derivedDataPath /Users/benwilson/lore-side/dd-universe-bar-crawls -jobs 3 CODE_SIGNING_ALLOWED=NO
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh xcodebuild test-without-building -project LoreApp.xcodeproj -scheme LoreApp -destination 'platform=iOS Simulator,name=Lore Test iPhone' -derivedDataPath /Users/benwilson/lore-side/dd-universe-bar-crawls CODE_SIGNING_ALLOWED=NO -only-testing:LoreAppTests/CrawlHooksAppTests -only-testing:LoreAppTests/CrawlCenterAppTests -only-testing:LoreAppTests/PlanInviteAppTests -only-testing:LoreAppTests/WeekRhythmAppTests
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh env SIM_NAME="Lore Test iPhone" SIZES="large" SCREENS="plan-row-dark explore-friends-dark plan-make-dark" bash scripts/ci-screenshots.sh /Users/benwilson/lore-side/dd-universe-bar-crawls/Build/Products/Debug-iphonesimulator/LoreApp.app /Users/benwilson/lore-side/universe-bar-crawls-shots/part1
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh swift test --package-path Packages/LoreCore --scratch-path /Users/benwilson/lore-side/dd-universe-bar-crawls-core --jobs 3
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh env DERIVED_DATA_PATH=/Users/benwilson/lore-side/dd-universe-bar-crawls scripts/test.sh
```

---

### Part 2. Plan a crawl, its route, and who hosts it

**Goal.** Someone can make a crawl (name, day, start, 3 to 8 bars in order, a time at each), see the walk between stops on a map, say who hosts it, name a partner bar at a stop, and open the crawl's page. Scope items 1 and 2.

**New files**

- LoreCore: `CrawlPageContent.swift`, `CrawlHostRules.swift`, `CrawlCopy.swift`; tests `CrawlPageContentTests`, `CrawlHostRulesTests`, `CrawlCopyTests`.
- App: `CrawlMakerModel.swift`, `CrawlMakerView.swift`, `CrawlStopSheet.swift`, `CrawlHostPicker.swift`, `CrawlHostBadge.swift`, `CrawlRouteMapView.swift` (with `CrawlRouteSketchView`), `MapKitCrawlRouteEstimator.swift`, `CrawlPageView.swift`, `CrawlExploreRows.swift`; fills in `CrawlHooks.swift` (the section, the link host, the router) and `CrawlPlanShots.swift`.
- App tests: `CrawlMakerAppTests`, `CrawlRouteEstimatorAppTests`, `CrawlPlanShotTests`.

**Existing files hooked:** none.

**What's in it**

- `CrawlMakerModel` (`@MainActor`, `ObservableObject`): owns a `CrawlDraft`, asks `CrawlServices.routes` for legs after every change to the stops (the newest ask wins; an older answer is dropped), calls `retime`, exposes `problems`, and saves through `CrawlServices.plans`. All of the maker's behavior is here, so it's tested without a view.
- `CrawlMakerView`: the map on top, then the name, the day and start (the existing `PlanStartSheet`), the stops as a list that can be dragged into order, each row with its time and "6 min walk" to the next, "Add a bar" (the existing `PlanStopSearch`, turned into a `CrawlPlace`; a private place is refused with one line), the host, then "Send it". At accessibility text sizes the map gives way to the list, as `PlanMakerView` does with `PlanStopList`.
- `CrawlStopSheet`: a stop's time, "Partner bar" on or off (when `CrawlSwitch.isOn(.hosts)`), and taking it off.
- `CrawlHostPicker` (behind `.hosts`): "You", or a bar you speak for. `CrawlHostRules.canHost(personId:venue:in:)` reads `CrawlWorld.managers`; in the seed, Noah speaks for Juniper Room. With no such bar the picker isn't shown and the host is you. A bar host must be a stop on the route, and makes the crawl a link crawl.
- `CrawlHostBadge`: "Hosted by Juniper Room" (`PlanInviteCopy.hosted`), on the crawl's page and on that bar's stop. A confirmed partner's stop says "Partner"; one that's only been asked says nothing.
- `CrawlPageView`: the crawl as whoever opens it sees it, from a `CrawlSnapshot`: the sky or the map, the name, the host line, "sat, jan 16 · 8 pm", the stops with their times and walks, "1.1 miles on foot" in all, then the three mounts (`CrawlRSVPMount`, `CrawlLiveMount`, `CrawlRecapMount`). For the host: Change it, Send again, Show a code, Cancel. With `.rsvp` off, joining is the plain "I'm in" of a night people can join.
- `CrawlExploreRows`: "Plan a crawl" (one row, a twin of `PlanMakeRow`) and a row for each crawl you host or are on.
- `CrawlPageContent` (pure): every line above as text, including VoiceOver's reading of the route ("Bar Pisellino at 8 PM, then a 6 minute walk to Dante at 9:15 PM").

**Tests**

- `CrawlPageContentTests`: each line for each seed crawl; an estimated leg says "about"; miles to one decimal; no number of people anywhere.
- `CrawlHostRulesTests`: who may pick which bar; a bar host off the route is a problem; a bar host forces a link crawl; the partner mark only once confirmed.
- `CrawlMakerAppTests`: with `FixedRouteEstimator` and a `LocalCrawlStore`: three stops get their times from the legs; a hand-set time is kept; an answer that arrives late doesn't overwrite a newer one; saving shows the crawl in `CrawlCenter`; a failed save keeps the draft and says one line; the second stop can't be sent.
- `CrawlRouteEstimatorAppTests`: the MapKit estimator with its directions call replaced: a good answer is used and marked `.maps`; an error, a timeout and an empty answer each fall back to the grid rule and are marked `.estimate`.
- `CrawlPlanShotTests`: the names are unique, each has a `-dark` twin or is one, and each builds a view.

**Screenshots (dark, plus two light):** `crawl-row-dark`, `crawl-make-empty-dark`, `crawl-make-dark`, `crawl-make-eight-dark`, `crawl-make-problem-dark`, `crawl-stop-dark`, `crawl-host-pick-dark`, `crawl-page-dark`, `crawl-page-hosted-dark`, `crawl-page-owner-dark`, `crawl-make`, `crawl-page`. Standard and XL text.

**Depends on:** Part 1. **Can run side by side with** Parts 3, 4, 5 and 6.

**Commands**

```sh
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh swift test --package-path Packages/LoreCore --scratch-path /Users/benwilson/lore-side/dd-universe-bar-crawls-core --jobs 3 --filter Crawl
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh xcodebuild build-for-testing -project LoreApp.xcodeproj -scheme LoreApp -destination 'platform=iOS Simulator,name=Lore Test iPhone' -derivedDataPath /Users/benwilson/lore-side/dd-universe-bar-crawls -jobs 3 CODE_SIGNING_ALLOWED=NO
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh xcodebuild test-without-building -project LoreApp.xcodeproj -scheme LoreApp -destination 'platform=iOS Simulator,name=Lore Test iPhone' -derivedDataPath /Users/benwilson/lore-side/dd-universe-bar-crawls CODE_SIGNING_ALLOWED=NO -only-testing:LoreAppTests/CrawlMakerAppTests -only-testing:LoreAppTests/CrawlRouteEstimatorAppTests -only-testing:LoreAppTests/CrawlPlanShotTests
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh env SIM_NAME="Lore Test iPhone" SIZES="large accessibility-extra-large" SCREENS="crawl-row-dark crawl-make-empty-dark crawl-make-dark crawl-make-eight-dark crawl-make-problem-dark crawl-stop-dark crawl-host-pick-dark crawl-page-dark crawl-page-hosted-dark crawl-page-owner-dark crawl-make crawl-page" bash scripts/ci-screenshots.sh /Users/benwilson/lore-side/dd-universe-bar-crawls/Build/Products/Debug-iphonesimulator/LoreApp.app /Users/benwilson/lore-side/universe-bar-crawls-shots/part2
xcrun simctl ui "Lore Test iPhone" content_size large
python3 scripts/screenshot_harness.py --pr-dir /Users/benwilson/lore-side/universe-bar-crawls-shots/part2 --out /Users/benwilson/lore-side/universe-bar-crawls-shots/part2-report
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh swift test --package-path Packages/LoreCore --scratch-path /Users/benwilson/lore-side/dd-universe-bar-crawls-core --jobs 3
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh env DERIVED_DATA_PATH=/Users/benwilson/lore-side/dd-universe-bar-crawls scripts/test.sh
```

---

### Part 3. RSVPs: the cap, the waitlist, 21+, and asking to join

**Goal.** A crawl can have room for so many; past that people wait, and move up by themselves when a spot opens; a crawl can ask for 21+; a crawl can be ask-to-join, with the host saying yes. Scope item 3, in the app. (Its web page is Part 6.)

**New files**

- LoreCore: `CrawlRSVPEngine.swift`, `Crawl21Gate.swift`, `CrawlRSVPCopy.swift`, `LocalCrawlStore+RSVP.swift`; tests `CrawlRSVPEngineTests`, `CrawlRSVPInvariantTests`, `CrawlRSVPCasesTests`, `Crawl21GateTests`, `CrawlRSVPCopyTests`, `CrawlRSVPStoreTests`; `Tests/LoreCoreTests/Resources/crawl-rsvp-cases.json`.
- App: `CrawlCenter+RSVP.swift`, `CrawlJoinBar.swift`, `Crawl21Sheet.swift`, `CrawlRosterSheet.swift`, `CrawlCapSheet.swift`; fills in `CrawlRSVPMount.swift` and `CrawlRSVPShots.swift`.
- App tests: `CrawlRSVPAppTests`, `CrawlRSVPShotTests`.
- `supabase/drafts/universe/bar-crawls/0002_crawl_rsvps.sql`.

**Existing files hooked:** none.

**What's in it**

- The engine and its nine rules: section 5.6.
- `crawl-rsvp-cases.json`: about 30 cases, each a plan (cap, access, asks21, start), a list of actions with their times, and what's expected after each (the outcome, who's going, who's waiting, in order). `CrawlRSVPCasesTests` runs the engine over it. Part 6 runs the page's JavaScript over the same file, which is how the two stay the same.
- `CrawlJoinBar`: the one button and the line under it, by state. Not on it: "I'm in" or "Ask to join". Full: "Join the waitlist" and "If a spot opens, you're in." Going: "You're in", with "Can't make it". Waiting: "You're on the waitlist" or "You're next". Asked: "Asked to join". Under any of them, before the first tap, who'll see: "People going see that you're in. The bars on the route see how many are coming, never who."
- `Crawl21Sheet`: one line, "This crawl is 21 and over.", and two buttons, "I'm 21 or older" and "Not now". Not now closes it and nothing is kept or said.
- `CrawlRosterSheet` (the host): Going, Waitlist, Asked, as names and faces. Asked rows have "Yes" and "Not this time"; any row can be taken off, with the existing quiet line (`PlanInviteCopy.removeFine`). No totals in the headers.
- `CrawlCapSheet` (the host): "Room for" with a stepper, or no limit. It won't go under who's going.
- A spot opening while you're waiting shows the next time the crawl is read: the page says "A spot opened. You're in." once. No notification on this branch.

**Tests**

- `CrawlRSVPEngineTests`: one test per rule in 5.6, by name.
- `CrawlRSVPInvariantTests`: 500 runs of 200 random actions from a seeded generator; after every action: going is never over the cap unless the cap was lowered; nobody waits while there's room before the start; nobody is in two states; the waitlist is in `order`; someone taken off never comes back.
- `Crawl21GateTests`: asked and not confirmed; confirmed; a crawl that doesn't ask; a band of 21 and up passes without the tap; 18 to 20 doesn't.
- `CrawlRSVPCopyTests`: no number in anything a guest reads; every state has its lines.
- `CrawlRSVPStoreTests`: the store applies the engine and keeps the result; two asks at once for the last spot: one goes, one waits.
- `CrawlRSVPAppTests`: through `CrawlCenter`: join, wait, move up after someone leaves; a change shows at once and goes back when `FailingCrawlStore` throws; with `.rsvp` off the mount draws the plain "I'm in".

**Screenshots (dark, plus two light):** `crawl-join-dark`, `crawl-join-21-dark`, `crawl-join-full-dark`, `crawl-in-dark`, `crawl-waiting-dark`, `crawl-waiting-next-dark`, `crawl-moved-up-dark`, `crawl-asked-dark`, `crawl-roster-dark`, `crawl-roster-asked-dark`, `crawl-cap-dark`, `crawl-join`, `crawl-roster`. Each shot draws the mount's own views over a fixed snapshot, so they don't need Part 2.

**Depends on:** Part 1. **Can run side by side with** Parts 2, 4 and 5. (On the crawl's page it shows once Part 2 is in too; nothing needs editing when both are.)

**Commands**

```sh
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh swift test --package-path Packages/LoreCore --scratch-path /Users/benwilson/lore-side/dd-universe-bar-crawls-core --jobs 3 --filter Crawl
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh xcodebuild build-for-testing -project LoreApp.xcodeproj -scheme LoreApp -destination 'platform=iOS Simulator,name=Lore Test iPhone' -derivedDataPath /Users/benwilson/lore-side/dd-universe-bar-crawls -jobs 3 CODE_SIGNING_ALLOWED=NO
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh xcodebuild test-without-building -project LoreApp.xcodeproj -scheme LoreApp -destination 'platform=iOS Simulator,name=Lore Test iPhone' -derivedDataPath /Users/benwilson/lore-side/dd-universe-bar-crawls CODE_SIGNING_ALLOWED=NO -only-testing:LoreAppTests/CrawlRSVPAppTests -only-testing:LoreAppTests/CrawlRSVPShotTests
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh env SIM_NAME="Lore Test iPhone" SIZES="large accessibility-extra-large" SCREENS="crawl-join-dark crawl-join-21-dark crawl-join-full-dark crawl-in-dark crawl-waiting-dark crawl-waiting-next-dark crawl-moved-up-dark crawl-asked-dark crawl-roster-dark crawl-roster-asked-dark crawl-cap-dark crawl-join crawl-roster" bash scripts/ci-screenshots.sh /Users/benwilson/lore-side/dd-universe-bar-crawls/Build/Products/Debug-iphonesimulator/LoreApp.app /Users/benwilson/lore-side/universe-bar-crawls-shots/part3
xcrun simctl ui "Lore Test iPhone" content_size large
python3 scripts/screenshot_harness.py --pr-dir /Users/benwilson/lore-side/universe-bar-crawls-shots/part3 --out /Users/benwilson/lore-side/universe-bar-crawls-shots/part3-report
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh swift test --package-path Packages/LoreCore --scratch-path /Users/benwilson/lore-side/dd-universe-bar-crawls-core --jobs 3
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh env DERIVED_DATA_PATH=/Users/benwilson/lore-side/dd-universe-bar-crawls scripts/test.sh
```

---

### Part 4. The night: where the crawl is, check-ins, "Time to move", "Running late"

**Goal.** On the night, everyone going sees where the crawl is ("Stop 2 of 4"), can tap that they're there, gets the host's word that it's time to move, and can say in one tap they'll catch up. Scope item 4.

**New files**

- LoreCore: `CrawlLiveEngine.swift`, `CrawlMoveRules.swift` (with `CrawlMoveDelivering` and `RecordingCrawlMoves`), `CrawlLiveCopy.swift`, `LocalCrawlStore+Live.swift`; tests `CrawlLiveEngineTests`, `CrawlMoveRulesTests`, `CrawlLiveCopyTests`, `CrawlLiveStoreTests`.
- App: `CrawlCenter+Live.swift`, `CrawlLiveCard.swift`, `CrawlLiveView.swift`, `CrawlHostControls.swift`, `CrawlLateButton.swift`, `CrawlMoveBanner.swift` (with `InAppCrawlMoves`), `CrawlLivePill.swift`; fills in `CrawlLiveMount.swift` and `CrawlLiveShots.swift`.
- App tests: `CrawlLiveAppTests`, `CrawlLiveShotTests`.
- `supabase/drafts/universe/bar-crawls/0003_crawl_live.sql`.

**Existing files hooked:** none. (`CrawlLivePill` is drawn by `CrawlLinkHost`, the modifier Part 1 put in `LoreApp.swift`, through a small closure in `CrawlHooks.swift` that this part sets.)

**What's in it**

- The engine: section 5.7.
- `CrawlLiveCard`: "Stop 2 of 4", "Dante", "next Employees Only, 10:30 PM · 6 min walk", and who's here by first name ("Sam, Ava and Jo are here", "and others" past three, never a count).
- `CrawlLiveView`: the route as a list with the current stop lit; "I'm here" on the stop the crawl is at; after it, "You're here". `CrawlLateButton`: "Running late", then one tap on "Meet you at Employees Only" or "On my way". What others read: "Sam will meet you at Employees Only."
- `CrawlHostControls` (the host): "We're here" at each stop, "Time to move" (lit when `suggestsMove`, spent once used for that leg), "That's the night" at the last stop.
- `CrawlMoveBanner`: "Heading to Employees Only. 6 min walk.", across the top of the crawl's page for two minutes or until tapped.
- `CrawlLivePill`: a small "Stop 2 of 4 · Dante" over the tab bar while a crawl you're going on is under way; a tap opens it. Behind `.live`.
- Everything that depends on the time takes a clock, and the views redraw with `TimelineView(.everyMinute)`.

**Tests**

- `CrawlLiveEngineTests`: start only by the host and not a day early; the moment by taps and by the plan's times alone; check-in only by someone going, only at this stop or the next, once; a move once per leg, only by the host, never after the last stop; late set only by the person, cleared by a check-in; the night ends by the tap and by the clock; every action after the end changes nothing.
- `CrawlMoveRulesTests`: when `suggestsMove` turns on; it sends nothing itself; `RecordingCrawlMoves` got one move per leg, addressed only to people going, and never to someone who left.
- `CrawlLiveCopyTests`: every line for 3, 4 and 8 stops, first and last stop; no count of people; nothing that marks anyone late except their own note.
- `CrawlLiveAppTests`: with a fixed clock and the seed at "stop 2 of 4": the card's lines; a check-in shows at once and goes back on a failed store; the banner shows on a move and goes; with `.live` off the mount and the pill draw nothing.
- `CrawlCopyGuardTests` (Part 1) already fails if any crawl file schedules a notification.

**Screenshots (dark, plus two light):** `crawl-live-before-dark`, `crawl-live-stop-dark`, `crawl-live-here-dark`, `crawl-live-walking-dark`, `crawl-live-move-dark`, `crawl-live-late-dark`, `crawl-live-host-dark`, `crawl-live-last-dark`, `crawl-live-pill-dark`, `crawl-live-stop`, `crawl-live-host`.

**Depends on:** Part 1. **Can run side by side with** Parts 2, 3, 5 and 6. (It reads who's going from the snapshot, which Part 1's seed already fills; it doesn't need Part 3's engine.)

**Commands**

```sh
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh swift test --package-path Packages/LoreCore --scratch-path /Users/benwilson/lore-side/dd-universe-bar-crawls-core --jobs 3 --filter Crawl
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh xcodebuild build-for-testing -project LoreApp.xcodeproj -scheme LoreApp -destination 'platform=iOS Simulator,name=Lore Test iPhone' -derivedDataPath /Users/benwilson/lore-side/dd-universe-bar-crawls -jobs 3 CODE_SIGNING_ALLOWED=NO
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh xcodebuild test-without-building -project LoreApp.xcodeproj -scheme LoreApp -destination 'platform=iOS Simulator,name=Lore Test iPhone' -derivedDataPath /Users/benwilson/lore-side/dd-universe-bar-crawls CODE_SIGNING_ALLOWED=NO -only-testing:LoreAppTests/CrawlLiveAppTests -only-testing:LoreAppTests/CrawlLiveShotTests
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh env SIM_NAME="Lore Test iPhone" SIZES="large accessibility-extra-large" SCREENS="crawl-live-before-dark crawl-live-stop-dark crawl-live-here-dark crawl-live-walking-dark crawl-live-move-dark crawl-live-late-dark crawl-live-host-dark crawl-live-last-dark crawl-live-pill-dark crawl-live-stop crawl-live-host" bash scripts/ci-screenshots.sh /Users/benwilson/lore-side/dd-universe-bar-crawls/Build/Products/Debug-iphonesimulator/LoreApp.app /Users/benwilson/lore-side/universe-bar-crawls-shots/part4
xcrun simctl ui "Lore Test iPhone" content_size large
python3 scripts/screenshot_harness.py --pr-dir /Users/benwilson/lore-side/universe-bar-crawls-shots/part4 --out /Users/benwilson/lore-side/universe-bar-crawls-shots/part4-report
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh swift test --package-path Packages/LoreCore --scratch-path /Users/benwilson/lore-side/dd-universe-bar-crawls-core --jobs 3
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh env DERIVED_DATA_PATH=/Users/benwilson/lore-side/dd-universe-bar-crawls scripts/test.sh
```

---

### Part 5. The morning after: the ranked night, everyone's take, the photo roll, the recap card

**Goal.** The crawl becomes a night for each person who went, already filled in; the crawl's page turns into its recap, with each person's take, one roll of everyone's photos, and a card to share. Scope item 5.

**New files**

- LoreCore: `CrawlConversion.swift`, `CrawlRecap.swift`, `CrawlRecapCopy.swift`, `LocalCrawlStore+Recap.swift`; tests `CrawlConversionTests`, `CrawlRecapTests`, `CrawlRecapCardTests`, `CrawlRecapCopyTests`, `CrawlRecapStoreTests`.
- App: `CrawlCenter+Recap.swift`, `CrawlRecapView.swift`, `CrawlTakeRow.swift`, `CrawlPhotoRollView.swift` (its own grid and pager), `CrawlPhotoFiles.swift`, `CrawlRecapCardView.swift`; fills in `CrawlRecapMount.swift`, `CrawlRecapShots.swift` and `CrawlMorning.seed(for:)` in `CrawlHooks.swift`.
- App tests: `CrawlMorningAppTests`, `CrawlRecapAppTests`, `CrawlRecapShotTests`.
- `supabase/drafts/universe/bar-crawls/0004_crawl_recap.sql`.

**Existing files hooked:** none (the `AddFlow.swift` line is Part 1's; this part makes what it calls return something).

**What's in it**

- Section 5.8, all of it.
- `CrawlMorning.seed(for nightDate:)`: the crawl you were going on whose evening was `nightDate`, once it's over and that evening is behind us (the same "never tonight's" rule as `PlanMorning`), turned into a `CrawlNightSeed`. With two, the one you checked in at.
- The log card on the feed is not touched: "Out last night?" shows as it does today, and the log it opens is the one that's filled in.
- `CrawlRecapView` (in the mount, once the crawl is over): "How was the crawl?" if you haven't said; then the takes ("Sam loved it. Favorite: Dante"; for a Fine or a Meh, "Ava added her side"); the crawl's favorite; the roll; "Share the recap".
- `CrawlPhotoRollView`: photos by stop. "Add yours" opens the system photo picker (`PhotosPicker`, which needs no permission); the picked photos are copied into `Application Support/universe-bar-crawls/photos/` and nowhere else. Your own have "Take it back".
- `CrawlRecapCardView`: `CrawlRecapCardContent` drawn at 1080 × 1920 with `ImageRenderer`, shared with `ShareSheet(items:)`.

**Tests**

- `CrawlConversionTests`: only someone who was going, only once it's over; the stops they checked in at, in route order, at their own times; no check-ins means every stop at the plan's times; the people are those who shared a stop; only the followed ones are pre-picked; someone who left or was taken off gets nothing; the night's date is the evening it started, past midnight too.
- `CrawlRecapTests`: the favorite and its tie rule; a Fine or a Meh from someone else never leaves the function; the roll's order; thirty photos each and no more; only your own can be taken back; a hidden photo is out of the roll and still its owner's.
- `CrawlRecapCardTests`: the card's lines for 3 and 8 stops; long names are cut, not shrunk away; no score, rank or count of people; miles from the legs.
- `CrawlMorningAppTests`: `AddFlowView`'s start state from a seed: title, stops, minutes, `nightOnly`, nobody tagged; with `.recap` off, or a plan of your own for the same night and no crawl, the log opens as it does today (the existing `PlanInviteAppTests` cases still pass untouched).
- `CrawlRecapAppTests`: giving a take shows at once and goes back on a failed store; a photo added is a file in the crawl's folder and a row in the roll, and taking it back removes both; the card renders to an image of 1080 × 1920; signing out empties the folder.

**Screenshots (dark, plus two light):** `crawl-morning-log-dark`, `crawl-recap-ask-dark`, `crawl-recap-dark`, `crawl-recap-takes-dark`, `crawl-recap-roll-dark`, `crawl-recap-roll-empty-dark`, `crawl-recap-photo-dark`, `crawl-recap-card-dark`, `crawl-recap`, `crawl-recap-card`. The roll's shots use drawn tiles, not photographs, like the other harness screens.

**Depends on:** Part 1. **Can run side by side with** Parts 2, 3, 4 and 6. (It reads check-ins from the seed; it doesn't need Part 4's engine to exist.)

**Commands**

```sh
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh swift test --package-path Packages/LoreCore --scratch-path /Users/benwilson/lore-side/dd-universe-bar-crawls-core --jobs 3 --filter Crawl
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh xcodebuild build-for-testing -project LoreApp.xcodeproj -scheme LoreApp -destination 'platform=iOS Simulator,name=Lore Test iPhone' -derivedDataPath /Users/benwilson/lore-side/dd-universe-bar-crawls -jobs 3 CODE_SIGNING_ALLOWED=NO
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh xcodebuild test-without-building -project LoreApp.xcodeproj -scheme LoreApp -destination 'platform=iOS Simulator,name=Lore Test iPhone' -derivedDataPath /Users/benwilson/lore-side/dd-universe-bar-crawls CODE_SIGNING_ALLOWED=NO -only-testing:LoreAppTests/CrawlMorningAppTests -only-testing:LoreAppTests/CrawlRecapAppTests -only-testing:LoreAppTests/CrawlRecapShotTests -only-testing:LoreAppTests/PlanInviteAppTests
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh env SIM_NAME="Lore Test iPhone" SIZES="large accessibility-extra-large" SCREENS="crawl-morning-log-dark crawl-recap-ask-dark crawl-recap-dark crawl-recap-takes-dark crawl-recap-roll-dark crawl-recap-roll-empty-dark crawl-recap-photo-dark crawl-recap-card-dark crawl-recap crawl-recap-card" bash scripts/ci-screenshots.sh /Users/benwilson/lore-side/dd-universe-bar-crawls/Build/Products/Debug-iphonesimulator/LoreApp.app /Users/benwilson/lore-side/universe-bar-crawls-shots/part5
xcrun simctl ui "Lore Test iPhone" content_size large
python3 scripts/screenshot_harness.py --pr-dir /Users/benwilson/lore-side/universe-bar-crawls-shots/part5 --out /Users/benwilson/lore-side/universe-bar-crawls-shots/part5-report
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh swift test --package-path Packages/LoreCore --scratch-path /Users/benwilson/lore-side/dd-universe-bar-crawls-core --jobs 3
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh env DERIVED_DATA_PATH=/Users/benwilson/lore-side/dd-universe-bar-crawls scripts/test.sh
```

---

### Part 6. The web: the join page and the bar's page (standalone drafts)

**Goal.** Two pages that open from a file or a local server with no app and no database: one where someone without Lore sees the route and asks to join, one where a partner bar sees who's coming when and taps Confirm. Scope items 3 (web) and 6.

**New files**

- `docs/web/universe/bar-crawls/`: `crawl.html`, `partner.html`, `crawl.css`, `crawl-logic.js`, `crawl-mock.js`, `crawl-page.js`, `partner-page.js`, `crawl.test.mjs`, `README.md`.
- LoreCore: `CrawlPartnerView.swift`, `LocalCrawlStore+Partner.swift`; tests `CrawlPartnerViewTests`, `CrawlWebLogicTests`, `CrawlWebPageGuardTests`.
- `supabase/drafts/universe/bar-crawls/0005_crawl_partners.sql`.

**Existing files hooked:** none. `docs/web/plan.html` and `docs/web/invite-1.1.html` are not edited, and nothing is copied to the live site's repository.

**What's in it**

- `crawl-mock.js`: the seed's three crawls as plain data (`globalThis.CrawlMock`), keyed by token, as a signed-out viewer would get them: no names of who's going.
- `crawl-logic.js`: no page, no storage, no network; it only sets `globalThis.CrawlWeb`: `readToken(search)`, `page(crawl, now)` (every line the page shows, as text, cut to size as `plan.html` cuts its own), `walk(from, to)` (the grid rule, the same numbers as `GridWalkEstimator`), `sketch(stops)`, `ask(roster, plan, action, now)` (the RSVP rules of 5.6), `slots(crawls, venueToken, now)` (the bar's rows), `headcount(going, step)`.
- `crawl.html` + `crawl-page.js` + `crawl.css`: the look of `plan.html` (its sky, fonts and colors, copied into the new stylesheet). It shows the name, "Hosted by", the day and time, the stops with times and walks, a drawn route, "Room for 12" and whether it's full. Then a first name, "I'm 21 or older" (a checkbox the button waits for, on a crawl that asks), and "Ask to join". The answer comes from `CrawlWeb.ask` and is kept in this browser's `localStorage` (`lore.crawl.asks`), so reopening the link shows "Asked to join", "You're in" or "You're on the waitlist". Under the button: "The bars on the route see how many are coming, never who." And "Open in Lore" (`lore://crawl?t=…`), as the plan page has. A bad or missing token says "This link isn't a crawl" and shows nothing else.
- `partner.html` + `partner-page.js`: opened with `?v=<the bar's token>`. For each slot: the crawl's name, the day, "arriving about 8:10 PM", "about 45 minutes", "12 people", and Confirm. Confirmed slots say "Confirmed" and when. That is all: no names, no list, no price, no deal, no payment. Confirming is kept in `localStorage` (`lore.crawl.partner`).
- Neither page has a `fetch`, a form that posts, a tracker, a script from another site or a key. All text goes in with `textContent`.
- `CrawlPartnerView` (Swift): the same rows, for the store and the future RPC: a slot per partner stop, the stop's arrival time, the headcount (`going`, in steps of `CrawlRules.partnerHeadcountStep`), never a person.
- `README.md`: what these are, that they're not live, how to open them, and what would have to change to make them real (an RPC in place of the mock, a secret per request so an asker can come back from another device, the site file's `/Lore/crawl*` entry).

**Tests**

- `CrawlWebLogicTests` (Swift, in LoreCore's tests, `#if canImport(JavaScriptCore)`): reads `crawl-logic.js` and `crawl-mock.js` from the repo (the way `ScreenshotTourTests` finds files; skipped, not failed, if they can't be reached) and runs them in a `JSContext`:
  - every case in `crawl-rsvp-cases.json` gives the same outcome, going list and waitlist as `CrawlRSVPEngine`;
  - `walk` agrees with `GridWalkEstimator` on every leg of the seed;
  - `page` for each mock crawl has the same lines as `CrawlPageContent`; nasty input (`<img onerror…>`, a 200-character name, 40 stops, a wrong type in every field) is cut down and stays text;
  - `slots` and `headcount` agree with `CrawlPartnerView`; a slot never carries a name;
  - every bad token in `plan.test.mjs`'s list is refused.
- `CrawlWebPageGuardTests` (Swift, reading the files): none of the nine files contains `fetch(`, `XMLHttpRequest`, `supabase`, `apikey`, `sendBeacon`, `innerHTML`, `eval(`, `document.write`, `http://`, or an `https://` address other than the App Store link; no `<script src>` outside the folder; `partner.html` and its script contain none of "pay", "price", "deal", "ticket", "discount", "$"; both pages have `noindex` and `no-referrer`, as `plan.html` does; the mock's crawls match `CrawlSeed` (name, stops, times).
- `CrawlPartnerViewTests`, and the store's confirm (once; a wrong token does nothing).
- `crawl.test.mjs`: the same checks in the house style of `plan.test.mjs`, for anyone with Node (`node --test docs/web/universe/bar-crawls/crawl.test.mjs`). It is not what this part is judged by, since nothing on this Mac or in CI runs it today.

**Screenshots:** none from the simulator. By hand, both pages at a phone's width in light and dark, with the local server in section 9, saved to `~/lore-side/universe-bar-crawls-shots/part6/`.

**Depends on:** Part 1 and Part 3 (the rules and `crawl-rsvp-cases.json`). **Can run side by side with** Parts 2, 4 and 5.

**Commands**

```sh
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh swift test --package-path Packages/LoreCore --scratch-path /Users/benwilson/lore-side/dd-universe-bar-crawls-core --jobs 3 --filter 'CrawlWeb|CrawlPartner'
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh swift test --package-path Packages/LoreCore --scratch-path /Users/benwilson/lore-side/dd-universe-bar-crawls-core --jobs 3
/Users/benwilson/lore-side/heavy-universe-bar-crawls.sh env DERIVED_DATA_PATH=/Users/benwilson/lore-side/dd-universe-bar-crawls scripts/test.sh
python3 -m http.server 8765 --directory docs/web/universe/bar-crawls     # by hand: crawl.html?t=…  and  partner.html?v=…
```

---

### After the last part: one pass over the whole thing

Whoever lands the last part adds `CrawlJourneyTests` (LoreCore): one crawl from the seed, start to finish through `LocalCrawlStore`: made, twelve people in and two waiting, one leaves and the first waiter moves up, the night runs through four stops with check-ins, one move per leg and one "meet you there", it ends, each person's seed has the stops they were at, takes and photos go in, the recap card's lines are right, and the partner bar's page never held a name. Then commands B and E, every crawl screen in one run of F, and the `git diff --stat` from section 7.

---

## 11. Before any flag turns on

Not part of the build. The list for the day someone wants to ship this.

1. Ben and Noah answer G1 to G10 (section 3). Then a "Bar crawls" section goes into `docs/emotion-guardrails.md`. Draft:

   > **Bar crawls.** **Evoke:** a night with a shape, and the fun of doing it together. **Avoid:** a door list, a countdown, being herded.
   > - One row on Explore, "Plan a crawl". A crawl is never listed or found: the link is the only way in.
   > - Room is a fact, said once ("Room for 12"). Never how many are left. A full crawl offers the waitlist, and a spot that opens is yours without asking. Your place in line is words, never a number. Only the host sees the list.
   > - A no to someone who asked is silent, and so is being taken off.
   > - On the night, the crawl has a place ("Stop 2 of 4"); people don't. "I'm here" is a tap, never the phone's location, seen only by the others going and gone with the plan.
   > - "Time to move" is the host's tap, once per walk. "Running late" is only ever said by the person themselves.
   > - A bar on the route sees a time and a number. Never a name, a face or a list. No tickets, payment or drink deals.
   > - The morning after, your log is filled in and waiting. Nothing is posted for you.

2. Privacy: `docs/privacy-policy.md`, `docs/app-store.md`, `docs/who-can-see-what.md` and the venue form in `docs/venue-pilot.md` (it promises a bar only rounded totals from 10 people on) for the four new data types in G6 and the headcount in G5.
3. The server: the drafts in section 6 reviewed, turned into real migrations with pgTAP tests, including the guard on `can_join_plan`; a `SupabaseCrawlStore` behind the same protocols; the move note as a real notification only if G3 says yes.
4. The site: `crawl.html` and `partner.html` wired to the RPCs and published, and `/Lore/crawl*` added to the site file so the link opens Lore.
5. 21+: decide whether a tap is enough or Apple's Declared Age Range should answer (`Crawl21Gate` takes either).
6. Add the crawl screens to `DEFAULT_SCREENS` in `scripts/ci-screenshots.sh` so they're shot on every PR.
7. Flip the flags in `LaunchFlags+BarCrawls.swift`, and change `CrawlFlagsTests` on purpose.

---

## 12. Build log

One row per part, filled in by whoever builds it.

| Part | Commit | LoreCore (B) | App (E) | Screens shot | Section 7 diff empty | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | `49622f5a4` | 4,529 pass, 0 fail (the 10 `Crawl…` suites: 150) | 3,367 pass, 0 fail (`CrawlHooksAppTests` 16, `CrawlCenterAppTests` 12) | None of its own. `plan-row-dark`, `explore-friends-dark`, `plan-make-dark` at this commit and at `f817bb09f`: 3 unchanged. (A first pass shot this commit's Explore before its map had loaded and read as changed; both apps shot again back to back read as unchanged.) | Yes | **The synchronized `LoreApp/Universe` folder built first time**, with all 12 files in the app: later parts add files there with no project edit. No fallback was needed. Jan 1, 2027. Things later parts should know are listed under this table. |
| 2 | | | | | | |
| 3 | `0b390967b` | 4,624 pass, 0 fail (the `Crawl…` suites: 245; Part 3's six new suites: 57) | 3,434 pass, 0 fail (`CrawlRSVPAppTests` 11, `CrawlRSVPShotTests` 8, `CrawlHooksAppTests` 17) | The plan's thirteen plus `crawl-host-row-dark`, at standard and XL text: 28 images, all looked at, nothing clipped or overlapping. | Yes | The host-visibility rule for a bar's crawl is one value, `CrawlVisibility.organizerOfABarsCrawlSees`. Who hosts can't change once someone else is on the crawl. `0002_crawl_rsvps.sql` is a draft that was never run through Postgres. Jan 2, 2027. See "Notes from Part 3" under this table. |
| 4 | `51700bda8` | 4,688 pass, 0 fail (the `Crawl…` suites: 309; Part 4's four new suites: 64) | 3,457 pass, 0 fail (`CrawlLiveAppTests` 13, `CrawlLiveShotTests` 10, `CrawlHooksAppTests` 17) | The plan's eleven at standard and XL text, plus four of them scrolled down and `crawl-page-dark`: 32 images, all looked at. A first pass had the pill sitting on the tab bar's planets; it was raised and shot again, and now nothing is clipped or overlapping. (At XL text the pill floats over the last line of a long row behind it, as anything over a list does.) | Yes | Started from an earlier session's uncommitted LoreCore work (the engine, the move rules, the copy and their tests), which passed as written and was kept. No existing file outside the crawl's own was hooked; two lines changed in Part 2's `CrawlPageView`. The host-visibility rule for a bar's crawl is still the one value. `0003_crawl_live.sql` is a draft that was never run through Postgres. Jan 2, 2027. See "Notes from Part 4" under this table. |
| 5 | `c7fb36651` | 4,751 pass, 0 fail (the `Crawl…` suites: 372; Part 5's five new suites: 63) | 3,502 pass, 0 fail (`CrawlMorningAppTests` 13, `CrawlRecapAppTests` 19, `CrawlRecapShotTests` 13, `CrawlHooksAppTests` 17) | The plan's ten at standard and XL text, plus four of them scrolled down: 28 images, all looked at. A first pass had the take rows touching each other at XL text and a small plus on "Add yours"; both were fixed and shot again, and now nothing is clipped or overlapping. (On the recap card the sky's moon sits behind the crawl's name, which still reads.) | Yes | The first full LoreCore pass was red once: `CopyLintTests` caught "Only you see this one." ("only you" is a banned phrase). The line was reworded to "Off the roll, and still yours.", not allowlisted, and everything was run again. No existing file outside the crawl's own was hooked; one line changed in Part 2's `CrawlPageView`. The host-visibility rule for a bar's crawl is still the one value. `0004_crawl_recap.sql` is a draft that was never run through Postgres. Jan 2, 2027. See "Notes from Part 5" under this table. |
| 6 | | | | n/a | | |
| Final pass | | | | | | |

### Notes from Part 1, for Parts 2 to 6

Where Part 1 had to decide something the sections above leave open. None changes a rule; each is a place to look before building on it.

1. **`CrawlVisibility.snapshot(of:in:for:now:)` takes the time.** What's live, and whether a crawl is over or gone, depends on the clock, so the clock is passed in. `LocalCrawlStore` passes its own.
2. **On a bar's crawl, the person who set it up sees what the bar sees:** friends by name, a headcount, and never who asked or who's waiting. That is one reading of G5. Ben and Noah should confirm it before Part 3 builds the roster.
3. **`CrawlDraft` carries its time zone and the legs it was last timed with** (`timeZoneId`, `legs`), so `save(_:id:by:)` needs no legs passed in and a saved crawl can be changed without asking the map again.
4. **The first stop is always the start.** Moving a stop to the front gives it the start time. Every other hand-set time stays with its stop.
5. **Saving a bigger cap moves nobody up.** That is Part 3's engine (`CrawlRSVPEngine`). `problems()` already refuses a cap below the number going.
6. **The two mounts that hooks reach are static functions in each part's own file:** `CrawlLiveMount.overTabBar()` (Part 4) and `CrawlRecapMount.morningSeed(for:)` (Part 5). Fill those in. `CrawlHooks.swift` doesn't need another edit for them.
7. **Who's looking.** `CrawlServices.me` is the seed's Noah in a Debug walk through, and nobody otherwise: no crawl file may ask the server who is signed in. Screens get their viewer from `CrawlServices.viewer`, and shots pass their own.
8. **`CrawlServices.signedOut()` is written and tested, and nothing calls it.** A call at sign-out would be a seventh hook in an existing file. It belongs to the day the flags turn on (section 11).
9. **`CrawlVenue` has no link code of its own.** Part 6's bar page opens from a partner slot's code (`CrawlPartnerSlot.token`); a host bar that is not also a partner needs its own lookup there.
10. **Added beside the plan's list:** `CrawlRules.keptFor` (2 days), `CrawlDraftProblem.capOutOfRange` and `.barHostNeedsLink`, `CrawlStoreError.closed`, and the Debug launch argument `-LoreUniverseBarCrawlsClock before|tonight|morning` (with `-LoreUniverseBarCrawls YES`) to stop the clock at one of the seed's three moments.
11. **`0001_crawls.sql` also drafts `cancel_crawl` and `set_crawl_host`** (service role only, as `set_plan_host`), and `crawl_details.cancelled_at`. Its `crawl_page` returns no people and `"full": false`: `0002` replaces it. The draft has not been parsed against any Postgres (the throwaway local one from the Dec 22 audit is gone); do that before it graduates.
12. **Measuring "draws nothing" in app tests:** a hosted `EmptyView` alone measures 393 by 10 in `XLLayoutProbe.fittingSize`. `CrawlHooksAppTests.added(_:)` measures what a view adds beside a line of text; use that for a mount that should be empty.
13. **The heavy-work lock is not a queue.** On Jan 1 a wait ran anywhere from a minute to over an hour, and a waiter can be passed over. Running a part's commands as one script under one hold (compile, its own tests, then the full suites) costs far fewer waits than one hold per command.

### Notes from Part 2, for Parts 3 to 6

What Part 2 decided where the sections above leave it open, and what it found while building.

1. **Joining is all Part 3's.** `CrawlPageView` draws no join button and no answer of its own: the store has no way to join until Part 3 adds one. `CrawlRSVPMount` owns that whole area, including the plain "I'm in" when `.rsvp` is off (as `CrawlRSVPAppTests` already expects). What the page does draw, above the mounts, is who's in: up to four faces and one line ("You, Noah and others are in"), from `snapshot.people`, never a count.
2. **Where the mounts sit.** In this order: `CrawlRSVPMount`, `CrawlLiveMount`, `CrawlRecapMount`, in one column under the who's in line, inside the page's 24 point side padding. The host's "Send again" comes after them. A mount that draws nothing takes no room.
3. **The page's doors.** `CrawlPageView(snapshot:center:refreshes:onClose:now:me:sketch:)`. Shots and tests pass their own clock, their own person, `sketch: true`, and a `CrawlCenter` over `FailingCrawlStore` so nothing they do is kept. A crawl's page is dark in light mode too, as a plan's is, so `crawl-page` and `crawl-page-dark` look alike.
4. **The map is never asked under tests or screenshots.** `CrawlRouteMapView.drawsSketch` and `MapKitCrawlRouteEstimator.forLaunch()` both read the XCTest environment and `LoreShotScreen`: there it is always the sketch and the grid rule, so every walk says "about". On a phone it is Apple Maps' walk (four seconds at most, then the grid rule for that leg), and an answer from the map is kept so the same two bars are not asked about twice.
5. **Pins keep clear of buttons.** `CrawlRouteMapView` and `CrawlRouteSketchView` take `margins`: the room the pins stay out of (the buttons over the top, a card or a fade over the bottom). Part 4's live map should pass its own. `CrawlPinView` is the numbered pin, the same in the map and in the list.
6. **The status bar's height reads as zero inside a view that runs under it.** `GeometryReader.safeAreaInsets.top` is 0 once `.ignoresSafeArea(edges: .top)` is on that same reader. `CrawlMakerView` and `CrawlPageView` read it from a second reader one level out. The first screenshots caught this: pins and a badge sat under the close button.
7. **At the biggest text sizes the picture is only the sky.** On the maker and on the page, at accessibility sizes the list is the route and the top is a strip of sky for the buttons to sit on. No pins, no map. "Open in Apple Maps" stays in the page's menu.
8. **Shooting below the fold.** `SCREENS="crawl-make-dark@2 crawl-make-dark@9"` scrolls the same screen down a page, or to the end (`@9`). Part 2's run shot eleven of these beside the twelve named screens, and they sit in the same folder.
9. **Two doors added beside `CrawlServices`' own** (in `CrawlMakerModel.swift`): `CrawlServices.hostBars` (the bars a person speaks for) and `CrawlServices.venues` (the bars Lore knows). Both read the world on the phone. The day crawls have a server, these are the server's answers.
10. **Naming a partner.** The "Partner bar" switch shows only at a stop that is a bar Lore knows (`CrawlHostRules.partnerVenue`), never at the host bar's own stop, and only with `.hosts` on. Turned on in the maker it is a slot with no code; the store gives it one when the crawl is saved. The maker's rows say "Partner, asked" so the person planning can see it; the page says nothing until the bar confirms.
11. **The hooks check their switch again.** `CrawlExploreSection` and `CrawlLinkHost` each take `isOn` and draw nothing without it, on top of the `if` in the hooked file. "Plan a crawl" shows only when `CrawlServices.me()` is someone. A link opens `CrawlLinkPage` over the app: looking, then the crawl, or "This link isn't a crawl."
12. **Two Part 1 tests changed, on purpose.** `CrawlHooksAppTests` pinned "no crawl screens to shoot yet" and compared the Explore section to a literal `EmptyView`; both were about Part 1's stubs. They now say: Part 2's list is its twelve and the other three are still empty; the section asks for no room at all with its switch off. `CrawlCopyGuardTests`' list of files it must read grew by Part 2's twelve. Nothing was loosened.
13. **Like `PlanMakerView`, the maker's form scrolls under the close button and the status bar.** A crawl's form is longer, so it shows more. Changing it means changing the plan maker too, which is not this branch's to change.
14. **Two bars a minute apart share a spot on the sketch.** On the eight bar seed, pins 4 and 5 overlap (Death & Co and Amor y Amargo). The real map does the same at that zoom. The list under it is what tells them apart.

### Notes from Part 3, for Parts 4 to 6

What Part 3 decided where the sections above leave it open, and what it found while building.

1. **The host-visibility rule on a bar's crawl lives in one place.** Ben's decision (Jan 2, 2027): keep it as built. Whoever set up a bar's crawl sees what the bar sees, the friends they follow by name plus a headcount, and never who asked or who's waiting. It is the constant `CrawlVisibility.organizerOfABarsCrawlSees` (`.asTheBar`) in `Packages/LoreCore/Sources/LoreCore/CrawlVisibility.swift`, read through `CrawlVisibility.organizerSees(_:)`. The snapshot, the page's first look (`CrawlRSVPEngine.preview`), the roster's words (`CrawlRosterContent`) and the roster sheet all ask it; nothing else decides it. Changing the reading is changing that value to `.everyone`, and `CrawlVisibilityTests.testTheHostVisibilityRuleForABarsCrawlIsOneValue` with it. Its written server twin is `lore_private.crawl_bar_organizer_sees_everyone()` in `0002_crawl_rsvps.sql`.
2. **Who hosts can't change once anyone else is on the crawl.** Found while building: without it, whoever set up a bar's crawl could open the maker, hand the crawl to "You", and read every name and the waitlist. `LocalCrawlStore.save` now refuses with `CrawlDraftProblem.hostIsSet` ("People are on this crawl already, so who hosts it stays as it is."), either way round, and the draft's `set_crawl_host` does the same. The maker still shows the host picker on such a crawl and says the line on Save; hiding the picker there would be tidier and is a small change to Part 2's maker.
3. **Two things the engine has beside section 5.6's list.** `CrawlRSVPAction.joinPlainly` is the plain yes for when `.rsvp` is off: no cap, no waitlist, no 21 and over, no asking. It is not in the cases file and has no server twin. `CrawlRSVPOutcome.done` is the answer when a change has nobody's own place to report (leaving, taking off, not this time, the room). Part 6's JavaScript needs `done`, not `joinPlainly`.
4. **The cases file.** `Tests/LoreCoreTests/Resources/crawl-rsvp-cases.json`: 36 cases, 151 steps, each case tagged with the rule it is about. Every case starts with only the host (`noah`) going. A step is `{at, action: {do, person, by, confirmed21, via, cap}, outcome, going, waiting, asked, movedUp}`; outcomes are the nine words listed in the file's `outcomes` (`waitlisted:next` is first in line). A `setCap` that answers `done` changes the cap for the steps after it. Ids are compared without case. `CrawlRSVPCasesTests` is the reader to copy. The expectations were reasoned by hand from section 5.6, not produced by the engine.
5. **"You're next" comes from visibility.** `CrawlSnapshot.isNext` is true for someone waiting who is first in line. Nobody but a person who hosts sees the line, so a guest's place can only ever be those words.
6. **"A spot opened. You're in." is the phone's own memory.** There is no server record of having said it, and no notification. `CrawlSeenPlaces` (in `CrawlCenter+RSVP.swift`) keeps the last place this phone showed you on each crawl, a status by crawl id and nothing else, in the app's defaults; `CrawlRSVPEngine.spotOpened(lastSeen:now:)` is the rule. `CrawlServices.signedOut` clears it. It remembers nothing under tests, screenshots and the Debug walk through.
7. **A mount that changes the crawl tells the page.** `CrawlRSVPMount` takes `onChange`, and `CrawlPageView` passes `{ snapshot = $0 }` with its own clock and person, so "who's in" follows a join at once. Parts 4 and 5 can do the same. This was one line changed in Part 2's page; the plan's "nothing needs editing" held for everything else.
8. **What's shown first is the engine's own answer.** `CrawlRSVPEngine.preview` applies the same rules to what the viewer can see and stands in for the people they can't (a full crawl reads as full without a name). For a person who hosts it is exact; for a guest it is their own place, and the store's reading replaces it. `CrawlCenter.rsvp(_:on:through:now:)` shows it, asks the store, puts it back if the store throws, and returns the store's outcome and reading. A refusal (`needs21`, `closed`, `notOpen`) is an outcome, not an error.
9. **Saving more room moves people up.** `LocalCrawlStore.save` settles the waitlist after a change (Part 1's note 5 said this was Part 3's). `CrawlStoreTests.testTheCapCantGoUnderWhoIsGoing` was changed on purpose to expect it.
10. **The roster reads Asked, Going, Waitlist.** The plan lists Going first. Asked is first here because those rows are the ones waiting on the host. Asked rows have "Yes", "Not this time" and "Take off"; "Not this time" is the quiet no (they go on reading "Asked to join"), "Take off" is final.
11. **The maker can't set "Ask to join" or turn 21 and over off.** `CrawlDraft` has both (`access`, `asks21`) and the store keeps them; no screen sets them yet, so every crawl made on a phone is a link crawl that asks. The room is set from the page ("Room for 12" in the host's row), not in the maker. The seed's birthday crawl is the ask-to-join one.
12. **The 21 and over gate takes an age band and nothing gives it one.** `CrawlServices.ageBandLowerBound` is the door, and answers nil. The day Apple's Declared Age Range is wired, that closure is the only change.
13. **Everyone in the seed is on Juniper Room's crawl** (twelve going, two waiting). A test or a shot that needs someone new to it has to bring their own person; `CrawlRSVPShots.kit` is one.
14. **One screen more than the plan's thirteen:** `crawl-host-row-dark`, the host's own row on the page, which none of the thirteen shows. The join screens draw the mount under the crawl's name and time rather than the whole page, since the page's top is the route.
15. **Part 1's tests that changed, on purpose.** `CrawlHooksAppTests`: the RSVP list is now fourteen names, and the RSVP mount "adds nothing to the page with the shipping flags" (it was compared to a literal `EmptyView`). `CrawlCopyGuardTests`' list of files it must read grew by Part 3's nine. Nothing was loosened.
16. **`0002_crawl_rsvps.sql` has not been parsed by Postgres.** The run that wrote it may not use `psql`. It also lists three changes to live things that must ship with it and are not in it: `can_join_plan` refusing crawls, a block ending a place on a crawl, and `save_crawl` reporting a cap under who's going as a problem (until then a trigger refuses it with an error). A web guest's way to join without an account (`web_name`) has a column and no door: that is Part 6's.

### Notes from Part 4, for Parts 5 and 6

What Part 4 decided where the sections above leave it open, and what it found while building.

1. **When a night is over.** `CrawlLiveEngine.isOver(_:plan:now:)`: the host's "That's the night", the clock (`endsAt`: three hours after the last stop's time, or twelve after the start, whichever is first), or the crawl being called off. Part 5's morning after should wait for this, not for `CrawlPlan.isOver`, which is only the twelve hours. `CrawlVisibility.isOn` now stops at `endsAt` too (one line changed in Part 1's file), so nobody is handed where a crawl was, or who tapped, once it has ended.
2. **The store keeps the whole night until the plan is gone.** Nobody is handed check-ins after the end, and `CrawlWorld.live` still holds them, for `CrawlConversion` (Part 5) to read on the phone. They go two days after the crawl starts: `forgetGoneNights` runs with every tap on any crawl, and is public for a sweep at launch. A night whose plan is missing is dropped too.
3. **What the engine has beside section 5.7's list.**
   - The host can start up to an hour early (`CrawlLiveEngine.opensBefore`), and the night's card shows from then: "Starts at 8 PM", the first bar, "The first of 4 bars." Earlier than that the mount draws nothing.
   - "I'm here" can also be tapped at the stop after the one the crawl is at, for whoever gets there first (`CrawlMoment.checkInIndexes`).
   - The host's "We're here" only goes forwards, and can skip a bar.
   - A host who stops tapping doesn't strand the crawl: once the plan's own times are a whole stop past where they left it, the plan's times take over (`CrawlMoment.byThePlan`). With no taps at all the plan's times never say "walking": that is the host's word.
   - Someone who has tapped "I'm here" where the crawl is can't say they're running late, and saying the same thing twice changes nothing.
   - A tap that isn't allowed is dropped, not an error: the state comes back as it was with no events.
4. **What a tap answers with.** `CrawlLiveStoring.live` hands back the night as whoever tapped may see it: on a bar's crawl, only the taps of people they follow, for whoever set it up too (the same one value, `CrawlVisibility.organizerOfABarsCrawlSees`). Once it's over, someone on the crawl gets where it stands and nobody's taps; anyone else gets an untouched night. `LocalCrawlStore.liveResult` also hands back the engine's events and the "Time to move" notes, for tests and for a later server store.
5. **How "Time to move" reaches a phone.** The store sends nothing. `CrawlCenter.live` sees a move that wasn't there before and hands a `CrawlMoveNote` to `CrawlMoveDelivering`; the app's only one is `InAppCrawlMoves`, which keeps it for the crawl's page to draw as a banner. A phone that reads the crawl rather than being told finds the latest move while it's up (`CrawlMoveRules.current`), and the same move is only ever shown once. The banner drops a note that isn't for whoever holds the phone. `CrawlRSVP.moveNotes` is still read by nothing: it's for the notification this branch doesn't have (G3).
6. **Two lines changed in Part 2's page** (`CrawlPageView.swift`), as Part 3's note 7 said a mount could: `CrawlLiveMount` is handed the page's clock, person and `onChange`, and `CrawlLiveMount.overPage` is laid over the top for the banner. Nothing else outside Part 4's own files changed but `CrawlVisibility.isOn` (note 1).
7. **The pill.** `CrawlLiveMount.overTabBar()` is `CrawlLivePillHost`: the first of your crawls that's under way, read each minute, `OrbitNav.heightAboveSafeArea + 8` above the bottom of the safe area (the tab bar's planets rise past `TabBarClearance.bottom`, and a first pass at that height sat on them). It's drawn at the app's root, so it shows on every tab while the tab bar does; a full-screen cover or a sheet covers it. It says where the crawl is ("Stop 2 of 4 · Dante", "Walking to Dante"), never anything about a person.
8. **After "That's the night" the mount says one line**, "That's the night.", until the page is closed. Then the night's place on the page is empty, and Part 5's recap mount is what shows.
9. **The mount's doors.** `CrawlLiveMount(snapshot:center:liveOn:now:me:store:moves:lateOpen:onChange:)`. Shots and tests pass the switch as on, their own clock and person, `FailingCrawlStore` and `RecordingCrawlMoves`, so nothing they do is kept and no banner goes up anywhere else. `CrawlLiveMount.content(_:now:live:)` is every word it draws (`CrawlLiveContent`, LoreCore).
10. **Part 1's and Part 3's tests that changed, on purpose.** `CrawlHooksAppTests`: the live list is now eleven names, and the live mount and the pill "add nothing with the shipping flags" (they were compared to a literal `EmptyView`). `CrawlRSVPShotTests`: the harness's list now ends with Part 4's. `CrawlCopyGuardTests`' list of files it must read grew by Part 4's eleven. Nothing was loosened.
11. **`0003_crawl_live.sql` has not been parsed by Postgres**, like the two before it. It keeps a stop as its position on the route where Swift keeps the stop's id, so it lists one change that must ship with it and isn't in it: `save_crawl` refusing to add, remove or reorder stops once a night has rows. It also suggests `crawl_page` list people through its `lore_private.crawl_seen_by`, so names and taps follow one piece of SQL. Someone who joined on the web with only a first name can't tap anything there: that is Part 6's to decide.
12. **The seed's night is one the engine allows.** `CrawlLiveEngineTests.testTheSeedsNightIsOneTheEngineAllows` and `CrawlLiveStoreTests.testTheWholeNightThroughTheStoreIsTheSeedsNight` replay it tap for tap. Sam's "meet you at Employees Only" and Maya never tapping are the two cases Part 5's conversion should lean on.

### Notes from Part 5, for Part 6

What Part 5 decided where the sections above leave it open, and what it found while building.

1. **The one host-visibility value covers the morning after too.** `CrawlRecap.make` is built from `CrawlVisibility.snapshot(...).people`, so on a bar's crawl the takes, the photos, the people in a night seed and the first names on the recap card are only those of friends the viewer follows, for whoever set it up too. `CrawlVisibility.organizerOfABarsCrawlSees` is still the one place to change it; nothing in Part 5 decides it again. The draft SQL asks the same question through 0003's `crawl_seen_by`.
2. **When the morning after is open.** `CrawlRecapRules.isOpen`: the crawl wasn't called off, isn't gone, and `CrawlLiveEngine.isOver` says the night is over (Part 4's note 1). It's for people who are going: someone waiting, asked, left or taken off gets no recap and no seed. Two days after the crawl starts the takes, the roll and the saved-night rows go with it (`forgetGoneRecaps`, run with every tap and as the app opens), and the app clears that crawl's photo files then (`CrawlPhotoFiles.sweep`).
3. **What the models gained** (Part 1's `CrawlModels.swift`): `CrawlPhoto.hiddenAt`; `CrawlNightSeed.prepickedIds`; `CrawlSavedNight`; `CrawlWorld.nights`. A world file written before Part 5 still reads (`nights` is read if present).
4. **Someone else's Fine or Meh.** It never leaves `CrawlRecap.make`: a side is a person, whether they loved it, and their favorite stop. The page says "Ava added their side." The plan's own example says "her side"; Lore doesn't know anyone's pronouns, so the line is "their side". Their favorite stop still shows ("Ava added their side. Favorite: Dante") and still counts toward the crawl's favorite, which is a name with no number beside it.
5. **A hidden photo.** The host's "Hide from the roll" asks first and is one way. The photo is then out of the roll for everyone but its owner, who sees it with "Off the roll, and still yours." and can still take it back. (A first wording, "Only you see this one.", was caught by `CopyLintTests`: "only you" is one of the phrases the emotion guardrails ban. It was reworded, not allowlisted.)
6. **Where a photo goes on the roll.** Under the bar the plan had the crawl at when the camera says it was taken (`CrawlRecapRules.stopId(forPhotoAt:)`), or "Along the way" when the picture doesn't say, or was taken before the first bar's time or after the night's end. The phone's location is never read, and a picked photo is redrawn smaller before it's kept, which leaves its own metadata (where it was taken included) behind (`CrawlPhotoImport`).
7. **Who is "there" on the recap card.** The viewer first, then the people they may see who tapped in, gave a take, saved a night or added a photo. Never someone who only said yes. Up to three first names, then "and others", with no number.
8. **The log's seeds are read ahead.** `AddFlowView` is built in one go and the store is an actor, so `CrawlMorning.seed(for:)` can't ask it. `CrawlMorningSeeds` (`CrawlServices.mornings`) holds the viewer's seeds, read as the app opens (`CrawlRecapMount.atLaunch`, from `CrawlLinkHost`) and whenever a crawl's recap is read. With the recap switch off nothing is read and the answer is nil. Signing out clears them, and empties the photo folder (`CrawlServices.signedOut` gained `photos:` and `mornings:`).
9. **Two things the store can do that nothing calls yet**, because each needs a hook in a file this branch doesn't own:
   - **"Who was there?" faces.** A seed carries its people and `prepickedIds`, and `CrawlConversion.prepicked` is tested, but `FlowState.fill(from: CrawlNightSeed)` still tags nobody and the Who step isn't handed the seed's people. Wiring it means a line in `AddFlow.swift`.
   - **"Your night is saved."** `.savedNight` and `CrawlRecap.myNightId` work through the store and are tested, but nothing tells the crawl a night was saved: there's no such notification to listen to. Until then the recap's line is "Your log has last night filled in…" whenever the log would open filled.
   Both are for the day the flags go on, like `CrawlServices.signedOut()`'s call site.
10. **The Debug walk through.** With `-LoreUniverseBarCrawlsClock morning` the clock is stopped at the seed's Sunday morning, but the log asks about the real last night. So with a stopped clock `CrawlRecapMount.morningSeed` answers for the evening before the stopped clock whatever date it's asked for (the log keeps the real date it asked about, with the seed's bars). Debug only; the shipping path compares the real dates.
11. **One line changed in Part 2's page** (`CrawlPageView.swift`): `CrawlRecapMount` is handed the page's clock and person. `CrawlHooks.swift` gained the launch read on `CrawlLinkHost`. No file outside the crawl's own was touched.
12. **The mount's doors.** `CrawlRecapMount(snapshot:center:recapOn:now:me:store:files:recap:parts:takeOpen:logIsFilled:)`. Shots and tests pass the switch as on, their own clock and person, `FailingCrawlStore`, a folder in tmp and a recap to start from. `CrawlRecapMount.content(_:logIsFilled:)` is every word it draws (`CrawlRecapContent`, LoreCore). The roll (`CrawlPhotoRollView`, `CrawlPhotoPager`) is the crawl's own grid and pager; no photo viewer of the app's is used.
13. **Part 1's, 3's and 4's tests that changed, on purpose.** `CrawlHooksAppTests`: the recap list is now ten names, and the recap mount "adds nothing with the shipping flags" (it was compared to a literal `EmptyView`). `CrawlRSVPShotTests` and `CrawlLiveShotTests`: the harness's list now ends with Part 5's. `CrawlCopyGuardTests`' list of files it must read grew by Part 5's ten. Nothing was loosened.
14. **`0004_crawl_recap.sql` has not been parsed by Postgres**, like the three before it. It differs from the phone in one way worth a decision: there a photo is a `night_photos` row on a person's saved night (through the existing `add_shared_night_photo`, untouched), so it outlives the crawl as part of that night, and the roll can't take a photo until someone who went has saved their night. On the phone a photo is a file that goes with the crawl. It lists one change to a live path that must ship with it: the log's save tagging a night from a crawl to the first one saved from it. Someone who joined on the web with only a first name has no morning after there: Part 6's to decide.
