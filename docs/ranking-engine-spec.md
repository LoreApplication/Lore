# Ranking engine spec

Implement this spec in the Lore iOS app. The numbers below are defaults Ben can change later. Put every tunable number in `LoreApp/RankingConfig.swift` and nowhere else. Do not invent a second config file.

> **Moved (Dec 2026):** `RankingConfig.swift` and `RankingEngine.swift` now live in the LoreCore package, at `Packages/LoreCore/Sources/LoreCore/`, and their tests at `Packages/LoreCore/Tests/LoreCoreTests/` (run with `swift test --package-path Packages/LoreCore`). Every tunable number is still in that one `RankingConfig.swift`. The paths and project file IDs below are from when the spec was written.

## Do not touch

- Do not edit `LoreApp/Views/MorningDebriefView.swift`.
- Do not edit `TabBarView` or the plus button in `LoreApp/RootView.swift`. You may edit `AppModel` in that file and add a sync banner above the tab bar.
- Do not edit `.gitignore`, `README.md`, `.github/workflows/swift.yml`, or `LoreApp/Views/AddFlow.swift`.
- Do not edit the other checkout at `/Users/benwilson/Documents/Projects/Lore/Lore`.
- Do not commit, push, merge, rebase, or switch branches.
- Do not run `xcodebuild`, `simctl`, or boot a simulator.
- Do not apply SQL, and do not insert or update rows in the live Supabase project.
- Do not remove existing file references from `LoreApp.xcodeproj/project.pbxproj`. Add new ones only.
- Keep the current visual style (Theme colors, serif titles, white cards, rose accents).

## What exists today

Ranking lives in `LoreApp/RankSession.swift` and `LoreApp/Models.swift`.

- A new stop is triaged into Loved / Fine / Meh, then binary-inserted into that category's ordered list (`catRanks`), best first. The same flow then ranks the whole night into `eveningRank` / `eveningBucket`.
- Comparison: `mid = (lo + hi) / 2`, new-is-better sets `hi = mid`, otherwise `lo = mid + 1`, insert when `lo >= hi`.
- There is no skip, too-tough, or undo.
- `computeScores` maps bucket + position to one decimal. Today Loved is 7...10, Fine 4...6.9, Meh 1...3.9, and a one-item list gets the top of the band. The last item of a longer list does not reach the bottom of the band (`j / k`, not `j / (k - 1)`).
- `aggregateFor` averages stop scores. A highlighted stop counts double (`weight 2`). That average only suggests the night's bucket and is shown as a delta on the reveal screen. The night's own score comes from its bucket and rank, not from the stops.
- `IDGen` is a counter starting at 1000 (`id1001`). It restarts every launch.
- `AppModel.commit` posts the night with `try?` and drops errors. Buckets and rank order are not columns in the client payload. On launch, `AppModel` loads `seedDatabase()` (sample nights) and never reads the user's rankings back.
- Stops are inserted without client ids. Nights are inserted with the client id.

## Allowlist of files you may create or edit

- `docs/ranking-engine-spec.md` (this file; leave it in place)
- `LoreApp/RankingConfig.swift` (new)
- `LoreApp/RankingEngine.swift` (new)
- `LoreApp/Models.swift`
- `LoreApp/RankSession.swift`
- `LoreApp/Views/RevealStep.swift`
- `LoreApp/RootView.swift` (AppModel and a banner only; not `TabBarView`)
- `LoreApp/SupabaseAPI.swift`
- `LoreApp.xcodeproj/project.pbxproj`
- `LoreApp.xcodeproj/xcshareddata/xcschemes/LoreApp.xcscheme`
- `LoreAppTests/RankingEngineTests.swift` (new)
- `supabase/migrations/20261208043000_rank_bucket_and_order.sql` (new)

Every new app Swift file must be in the LoreApp target. The test file must be in a LoreAppTests unit-test target. `RankingConfig.swift` and `RankingEngine.swift` are app sources, not test sources.

## RankingConfig

Create a struct `RankingConfig` with defaulted stored properties. `static let standard = RankingConfig()`. The engine, scores, suggestion thresholds, and band ranges all read `RankingConfig.standard` unless a test passes a copy.

Use these comments and defaults verbatim so a non-coder can tune them. One plain-English comment directly above each number.

```swift
import Foundation

/// Every number that changes how Lore ranks or scores a stop or a night.
/// Edit the numbers in this file only. Raising a number makes the thing
/// described in its comment count for more. Lowering it makes that thing count for less.
struct RankingConfig: Equatable {
    /// Highest score a Loved stop or night can receive. Raising it makes a favorite look better. Lowering it squeezes Loved toward Fine.
    var lovedHigh: Double = 10.0
    /// Lowest score a Loved stop or night can receive. Raising it lifts the bottom of Loved. Lowering it lets a weak Loved sit closer to Fine.
    var lovedLow: Double = 6.8
    /// Highest score in Fine. Raising it pushes the best Fine night toward Loved. Lowering it makes Fine start lower.
    var fineHigh: Double = 6.7
    /// Lowest score in Fine. Raising it shortens Fine. Lowering it lets Fine reach further down.
    var fineLow: Double = 3.4
    /// Highest score in Meh. Raising it makes the best Meh look closer to Fine. Lowering it makes Meh harsher.
    var mehHigh: Double = 3.3
    /// Lowest score in Meh. Raising it saves a floor under the worst night. Lowering it (including below 0, until the floor clamp) makes the worst night look worse.
    var mehLow: Double = 0.0
    /// Digits after the decimal on a saved score. Raising it shows finer gaps (8.25). Lowering it to 0 shows whole numbers (8).
    var scoreDecimalPlaces: Int = 1
    /// Where a bucket's only item sits between that bucket's low (0) and high (1). Raising it makes an uncompared Loved look closer to a 10. Lowering it parks a single item nearer the bottom of its bucket.
    var singleItemFractionFromLow: Double = 1.0
    /// Pairwise questions asked while inserting one item. 0 means no cap (about log2 of the list). Raising a positive cap allows more questions and a tighter slot. Lowering it finishes faster and may leave the new item a few places off.
    var maxComparisonsPerInsert: Int = 0
    /// Too-tough placement. 0 puts the new item just after the one you could not separate (that one stays ahead). 1 puts the new item just before it. Any other number is treated as 0.
    var tiePutsNewItemAhead: Int = 0
    /// How many ordinary stops a starred stop counts as in the night's "stops average" hint. Raising it makes starred stops dominate that hint. 1 treats a star like any other stop. 0 drops starred stops out of the hint.
    var highlightWeight: Double = 2
    /// Weight of a stop that is not starred, in that same hint. Raising it makes ordinary stops matter more. Lowering it toward 0 makes only starred stops move the hint.
    var unhighlightedWeight: Double = 1
    /// How much of the night's saved score comes from its stops instead of from the night's own ranking. 0 means the night is scored on its own. 1 means the night score is only the stop average. 0.5 is halfway between them.
    var nightScoreFromStopsWeight: Double = 0
    /// Extra bump for a newer night or stop. 0 means age does not change the score. Raising it makes recent nights score higher than older ones with the same rank.
    var recencyWeight: Double = 0
    /// Age in days at which the recency bump falls to nothing. Raising it lets older nights keep the bump longer. Lowering it means only the last few days get a bump. Ignored while recency weight is 0.
    var recencyFadeDays: Double = 365
    /// Extra bump from a friend signal. 0 means friends do not change scores. Raising it increases the score when a friend factor is supplied. The app currently supplies 0 for every row because that signal does not exist yet.
    var friendWeight: Double = 0
    /// Re-ranking something already in the list. 0 means starting a ranking for an id that is already ranked does nothing. 1 removes it and ranks it again in the bucket you pick.
    var allowRerank: Int = 0
    /// Lowest number a score is allowed to show, after weights. Raising it hides very low scores. Lowering it lets weights and Meh reach further down.
    var scoreFloor: Double = 0
    /// Highest number a score is allowed to show, after weights. Raising it lets a recency or friend bump go past 10. Lowering it caps even a perfect Loved score.
    var scoreCeiling: Double = 10

    static let standard = RankingConfig()

    func range(for bucket: Bucket) -> (low: Double, high: Double) {
        switch bucket {
        case .loved: return (lovedLow, lovedHigh)
        case .fine: return (fineLow, fineHigh)
        case .meh: return (mehLow, mehHigh)
        }
    }

    /// True when the numbers still describe three real buckets and safe weights.
    var isReasonable: Bool {
        lovedLow <= lovedHigh && fineLow <= fineHigh && mehLow <= mehHigh
            && (0...4).contains(scoreDecimalPlaces)
            && (0...1).contains(singleItemFractionFromLow)
            && maxComparisonsPerInsert >= 0
            && highlightWeight >= 0 && unhighlightedWeight >= 0
            && (0...1).contains(nightScoreFromStopsWeight)
            && recencyWeight >= 0 && friendWeight >= 0
            && scoreFloor < scoreCeiling
    }
}
```

## Score mapping

`RankingEngine.scores(items:config:recencyFactor:friendFactor:)` returns id -> score.

Items are best-first and grouped by bucket. Position is the index inside that bucket, not the index in the whole list.

- One item in the bucket: `low + (high - low) * singleItemFractionFromLow`.
- Two or more: index 0 (best) = high, last index = low, linear in between: `high - (high - low) * (Double(index) / Double(count - 1))`.
- Clamp that raw value into the bucket's low...high.
- Multiply by `(1 + recencyWeight * factor)` and then by `(1 + friendWeight * factor)`. Missing factors are 0.
- Round to `scoreDecimalPlaces` with `rounded()` (half away from zero via Foundation's `rounded()`).
- Clamp into `scoreFloor...scoreCeiling`.

`recencyFactor(for dateString:now:config:)` parses `yyyy-MM-dd`. Unparseable dates return 0. Age in days is `max(0, now - date)`. Factor is `max(0, 1 - ageDays / recencyFadeDays)`. If `recencyFadeDays` is 0 or less, return 0.

`blendedNightScore(ranked:stopAverage:config:)` is `(1 - w) * ranked + w * stopAverage`, then the same rounding and floor/ceiling clamp. `w` is `nightScoreFromStopsWeight` clamped to 0...1.

`band(for:config:)` keeps today's labels and colors (Loved it / rose, It was fine / amber, Not great / muted) but hi/lo come from the config range. `bandForScore` uses the config: nil -> Fine; score >= lovedLow -> Loved; score >= fineLow -> Fine; otherwise Meh. Delete the hardcoded 7 and 4 cutovers. Replace the `BANDS` global with these functions and update the one call site in `RevealStep.swift`.

`computeScores` becomes a wrapper around `RankingEngine.scores`. `aggregateFor` uses `highlightWeight` and `unhighlightedWeight` instead of the literals 2 and 1. The night-bucket suggestion in `RankSession` uses `lovedLow` and `fineLow` instead of 7 and 4.

`AppModel.eveningScores` uses the ranked score, then blends with `aggregate` when `nightScoreFromStopsWeight != 0`. Nights with no bucket keep `Evening.serverScore` when the server sent a score and the local bucket is missing.

`AppModel.venueScores` passes a recency factor only when `recencyWeight != 0`, using the parent night's date. Friend factors are always empty.

## RankingEngine

Pure value type. No UIKit, SwiftUI, or network.

```swift
struct RankedItem: Equatable {
    var id: String
    var bucket: Bucket
}

enum RankStep: Equatable {
    case needsChoice(newId: String, opponentId: String, comparisonIndex: Int)
    case placed(index: Int)
}

struct RankingEngine {
    private(set) var items: [RankedItem]
    var config: RankingConfig
    var canUndo: Bool { get }
    var currentOpponentId: String? { get }

    init(items: [RankedItem] = [], config: RankingConfig = .standard)
    mutating func beginInsert(id: String, bucket: Bucket) -> RankStep
    mutating func newIsBetter() -> RankStep
    mutating func opponentIsBetter() -> RankStep
    mutating func skip() -> RankStep
    mutating func tooTough() -> RankStep
    /// Restores the previous comparison. Nil means "back out of this insert" (nothing left to undo).
    mutating func undo() -> RankStep?
}
```

Lists stay best-first and bucket-contiguous: all Loved, then all Fine, then all Meh.

`beginInsert`:

- If the id is already present and `allowRerank == 0`, return `.placed` at its current index and do not change `items`. `canUndo` is false.
- If `allowRerank != 0`, remove it first, then insert it into the chosen bucket.
- Search only inside the chosen bucket's half-open range `[start, end)`.
- Empty range: insert immediately at `start` and return `.placed`. Undo removes it and returns nil.
- Otherwise ask about an opponent and return `.needsChoice`. `comparisonIndex` is how many answers have already been given (0 on the first question).

Opponent choice: among indexes in `[lo, hi)` that were not skipped, pick the middle one (`candidates[candidates.count / 2]`).

Answers, each recorded so undo can restore items and the window:

- `newIsBetter`: `hi = opponentIndex` (new item belongs strictly before them).
- `opponentIsBetter`: `lo = opponentIndex + 1`.
- `skip`: remember that index. Do not move `lo` or `hi`. Never ask that index again during this insert.
- `tooTough`: stop. If `tiePutsNewItemAhead == 0`, insert at `opponentIndex + 1` (adjacent, opponent stays ahead). Otherwise insert at `opponentIndex` (adjacent, new item ahead). Do not keep searching.

After a better/worse/skip answer, stop and insert when any of these is true:

- `lo >= hi`
- no unskipped opponent remains in the window
- `maxComparisonsPerInsert > 0` and the number of answers in this insert has reached that cap

Insertion index when the search stops (not the too-tough rule):

- If every answer was a skip and there was no better/worse answer, insert at `hi` (bottom of the bucket). You never said the new item was better than anyone.
- Otherwise insert at `lo` (best slot still allowed by the answers). A hit comparison cap uses this same rule.
- Added Dec 2026: with `capPlacesInMiddle = 1`, a hit cap inserts in the middle of `lo...hi` instead while there are still nights it could ask about. Only suggested past nights use it (`RankingConfig.forImportedNight`, capped by `maxComparisonsPerImportedNight`). See [onboarding-imports-plan.md](onboarding-imports-plan.md#ranking-a-past-night).

`undo` pops the state from before the last answer, including an undo of the placement itself, and returns the comparison that should show again. If there is nothing to pop, restore the list from before `beginInsert`, clear the session, and return nil.

Calling better/worse/skip/tooTough with no active question is a no-op that returns `.placed` at the current index of the new id, or index 0 if it is absent. Do not crash.

## Wire the existing ranking UI

`RankSession` keeps owning the screens. Replace its private `search` binary search with `RankingEngine`.

- `beginSearch` writes the chosen bucket onto the current stop or night, builds an engine from the current category list or the night list, and calls `beginInsert`.
- On `.placed`, write the engine's ids and buckets back to `catRanks` / `items[].bucket` or `eveningRank` / `eveningBucket`, then advance exactly as today.
- On `.needsChoice`, `mode = "compare"`. `compareCards()` uses `currentOpponentId` and the same card content as today.
- Add `skipCompare()`, `tooTough()`, `undoCompare()`, and `canUndo`.
- Undo that returns nil goes back to triage (`triage` or `eveningTriage`) and clears the bucket you just set on the current item if that item is not in the list.
- Publish a revision (or call `objectWillChange`) so the buttons refresh.

In `CompareCardView`, under the two choice cards, add a row: Undo, Skip, Too tough. Same type size and wine color as the existing secondary text. Undo is disabled and muted when `canUndo` is false. Do not restyle the choice cards.

## Ids

`IDGen.next()` returns `UUID().uuidString.lowercased()`. Remove the counter. Seed data may keep its fixed string ids.

## Persistence

New file `supabase/migrations/20261208043000_rank_bucket_and_order.sql` with the SQL at the bottom of this spec. The app must not execute it.

Client behavior in `SupabaseAPI`:

- Extend night sync so each stop sends its id, `bucket` (`loved` / `fine` / `meh` or omit if nil), and `category_rank` (0-based index in that category list). The night sends `bucket` and `rank_index` the same way, plus the score it already sends.
- `syncRankPositions` PATCHes every other ranked night's `bucket`, `rank_index`, and `score`, and every ranked stop's `bucket` and `category_rank`, so an insert that shifts neighbors updates them. It sends only the rows the server isn't known to have (`RankRecord`), and all of them after a write that may or may not have landed.
- If a write fails because `bucket`, `rank_index`, or `category_rank` is missing from the schema cache, retry that write without those fields so the night itself still saves, then throw a clear error: the night saved, but rankings are not stored on the server until the migration is applied.
- Any other error is thrown, not ignored.
- `uploadNightPhotos` returns the error strings instead of swallowing them.
- `fetchMyLibrary()` loads the signed-in user's nights and nested stops, oldest first. Prefer a select that includes `bucket`, `rank_index`, and `stops.category_rank`. If that fails because those columns are missing, refetch without them and report `rankingColumnsAvailable = false`.
- Build an `AppDatabase` from that payload. Sort nights by `rank_index` (missing ranks last, then `created_at`). Sort each category by `category_rank` (missing last, then `sort_order`, then id). Parse buckets. Store the server's night `score` on `Evening.serverScore` for nights that have no bucket.
- A stop with a null id still appears, with a fresh UUID, and the load should not crash.

`AppModel` starts from an empty database (all categories present, no sample nights), not `seedDatabase()`. Keep `seedDatabase()` in the project. On appear, `loadFromServer()` replaces `db` with `fetchMyLibrary()`. If the ranking columns are missing, set `syncMessage` to a short explanation. On failure, set `syncMessage` to the error and leave the empty database. Do not fall back to the sample nights for a signed-in account.

`commit` and `updateNight` assign `syncMessage` from thrown errors and from photo errors. Clear the message with a dismiss control on the banner. The banner is a blush rounded text row under the header, wine colored, not a new visual system. Do not change `TabBarView`.

`isMissingRankingColumn(_:)` is a pure function in `RankingEngine.swift`. True only when the message mentions a ranking column (`bucket`, `rank_index`, or `category_rank`) and also mentions `column`, `schema cache`, or `pgrst204`. Case insensitive.

## Tests

`LoreAppTests` is an iOS unit-test bundle hosted on LoreApp (`@testable import LoreApp`). Cover at least:

- Insert between two Loved items lands in the right slot (the worked example: list a, b, c; first opponent is b; new beats b; a beats new; order becomes a, x, b, c).
- Always choosing "the existing one is better" on a list of 16 uses at most `ceil(log2(16)) + 1` comparisons.
- Skip never asks the same opponent twice. Skipping the only opponent places the new item at the bottom.
- Too tough with `tiePutsNewItemAhead == 0` places the new item immediately after the opponent. A config copy with the flag set to 1 places it immediately before.
- Undo after one answer shows the same opponent and does not leave the new id in the list. Undo after placement returns to the comparison that caused it.
- `maxComparisonsPerInsert = 1` stops after a single better/worse answer even when the window is still open.
- `allowRerank == 0` leaves an existing id where it is. `allowRerank == 1` removes it and inserts it into the new bucket.
- For several reasonable config copies (change highs, lows, the single-item fraction, and decimal places), every weight-free score stays inside its own bucket and a bucket's scores are non-increasing from best to worst. Do not hardcode 10.0 or 6.8 as the only expected output. Read the range off the config you passed in.
- A one-item list with fraction 1 scores the bucket high (after rounding and clamps). Fraction 0 scores the bucket low.
- Raising `lovedHigh` on a copy does not lower the score of a single Loved item.
- `nightScoreFromStopsWeight` 0 returns the ranked score. 1 returns the stop average.
- `recencyWeight` 0 ignores a recency factor. A positive weight and factor 1 increases the score when the ceiling allows it. Same for `friendWeight`.
- `aggregateFor` changes when `highlightWeight` changes and a stop is highlighted.
- `isMissingRankingColumn` is true for a PostgREST schema-cache error about `bucket` or `rank_index`, and false for an unrelated HTTP 401 or a missing `title` column.

Tests must keep passing if the defaults in `RankingConfig` move, as long as `isReasonable` stays true. Build expected one-item and two-item endpoints from `config.range(for:)` plus the engine's own rounding, not from copied literals.

## Xcode project

Add the new Swift files without deleting any existing PBXFileReference or PBXBuildFile. Use these ids:

- RankingConfig.swift file ref `RKCFG0012FF7600100395BE1`, build file `RKCFG0022FF7600100395BE1`
- RankingEngine.swift file ref `RKENG0012FF7600100395BE1`, build file `RKENG0022FF7600100395BE1`
- LoreAppTests target `RKTST0012FF7600100395BE1`, product ref `RKTST0022FF7600100395BE1`, sources phase `RKTST0032FF7600100395BE1`, frameworks phase `RKTST0042FF7600100395BE1`, test file ref `RKTST0052FF7600100395BE1`, test build file `RKTST0062FF7600100395BE1`, Debug config `RKTST0072FF7600100395BE1`, Release config `RKTST0082FF7600100395BE1`, config list `RKTST0092FF7600100395BE1`, container proxy `RKTST00A2FF7600100395BE1`, target dependency `RKTST00B2FF7600100395BE1`

Test bundle id `com.noahbutler.LoreAppTests`. Deployment target 17.0. `TEST_HOST` is `$(BUILT_PRODUCTS_DIR)/LoreApp.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/LoreApp` and `BUNDLE_LOADER` is `$(TEST_HOST)`. The test target depends on LoreApp (`DD55D023AD674FD1B944C5DC`). Add it to the project target list and the shared scheme's Test action. Generate Info.plist. Swift 5.

## Migration SQL

Write this file exactly.

```sql
-- Bucket and rank order for nights and stops.
-- Apply in the Supabase SQL editor. The iOS app does not run this file.
-- rank_index and category_rank are 0-based, best first, for the night's owner.
-- category_rank is the stop's place among that user's stops in the same category.
-- sort_order remains the order of stops inside one night.

alter table public.nights add column if not exists bucket text;
alter table public.nights add column if not exists rank_index integer;
alter table public.stops add column if not exists bucket text;
alter table public.stops add column if not exists category_rank integer;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'nights_bucket_check') then
    alter table public.nights
      add constraint nights_bucket_check
      check (bucket is null or bucket in ('loved', 'fine', 'meh'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'stops_bucket_check') then
    alter table public.stops
      add constraint stops_bucket_check
      check (bucket is null or bucket in ('loved', 'fine', 'meh'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'nights_rank_index_check') then
    alter table public.nights
      add constraint nights_rank_index_check
      check (rank_index is null or rank_index >= 0);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'stops_category_rank_check') then
    alter table public.stops
      add constraint stops_category_rank_check
      check (category_rank is null or category_rank >= 0);
  end if;
end $$;

alter table public.nights enable row level security;
alter table public.stops enable row level security;

-- Writes are limited to the owner. Reads cover your nights and nights of
-- people you follow, which is what the feed requests. Each policy is
-- permissive, so it ORs with any policy that already exists. Re-running
-- this file only replaces policies with these names.

drop policy if exists nights_select_own_or_followed on public.nights;
create policy nights_select_own_or_followed on public.nights
  for select using (
    auth.uid() = user_id
    or exists (
      select 1 from public.follows f
      where f.follower_id = auth.uid()
        and f.following_id = nights.user_id
    )
  );

drop policy if exists nights_insert_own on public.nights;
create policy nights_insert_own on public.nights
  for insert with check (auth.uid() = user_id);

drop policy if exists nights_update_own on public.nights;
create policy nights_update_own on public.nights
  for update using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

drop policy if exists nights_delete_own on public.nights;
create policy nights_delete_own on public.nights
  for delete using (auth.uid() = user_id);

drop policy if exists stops_select_via_night on public.stops;
create policy stops_select_via_night on public.stops
  for select using (
    exists (
      select 1 from public.nights n
      where n.id = stops.night_id
        and (
          n.user_id = auth.uid()
          or exists (
            select 1 from public.follows f
            where f.follower_id = auth.uid()
              and f.following_id = n.user_id
          )
        )
    )
  );

drop policy if exists stops_insert_via_night on public.stops;
create policy stops_insert_via_night on public.stops
  for insert with check (
    exists (
      select 1 from public.nights n
      where n.id = night_id and n.user_id = auth.uid()
    )
  );

drop policy if exists stops_update_via_night on public.stops;
create policy stops_update_via_night on public.stops
  for update using (
    exists (
      select 1 from public.nights n
      where n.id = night_id and n.user_id = auth.uid()
    )
  ) with check (
    exists (
      select 1 from public.nights n
      where n.id = night_id and n.user_id = auth.uid()
    )
  );

drop policy if exists stops_delete_via_night on public.stops;
create policy stops_delete_via_night on public.stops
  for delete using (
    exists (
      select 1 from public.nights n
      where n.id = night_id and n.user_id = auth.uid()
    )
  );
```

## Logging a night: the capped flow (rank-fun R3)

A new night is ranked by `LogRanker` (LoreCore), which drives `RankingEngine` with `InsertLimits`:

1. A gut take per stop in route order (Loved it / Good / Meh), one tap each.
2. Tonight's showdown: stops that share a category list and a band face off (binary insertion among themselves). A result is a constraint on the history placement (`InsertLimits.below` / `above`); if it contradicts the bands, the bands win.
3. Each stop is placed in its category list in route order, binary search, with a live range for the "top N so far" chip.
4. The night's band is pre-filled from the stops' average score (no tap). Up to 2 face-offs start at the slot that score predicts and gallop (1, 2, 4 rows) until an answer turns back, then halve.

Caps (`LogRankCaps`): 4 taps per stop (gut take + 3 face-offs, showdowns count for both stops), 1 face-off for a Meh stop, 4 taps for the night, 12 for the whole log. Every answer is a tap (Skip and Too tough too; Undo is not). The night's 2 face-offs are kept in reserve while stops are placed. Past a cap the item goes in the middle of the window still open (`estimateWhenCapped`) and is marked estimated ("~#12", "We'll sharpen this as you log more"). Estimates aren't stored: the data model and RPCs are unchanged, so later logs don't yet prefer estimated spots as opponents.
