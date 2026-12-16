# Lore performance dashboard

Cheap timings for testing, shown as an old BIOS setup screen: `docs/perf/dashboard.html` (open it in a browser) and the same tables as text in `docs/perf/latest.txt`. It measures; it doesn't make anything faster. It is for reading, not a CI gate.

## Run it

```sh
bash scripts/perf-report.sh                      # runs the LoreCore perf tests (release), writes both files
bash scripts/perf-report.sh --debug              # same, debug build (slower; budgets assume release)
bash scripts/perf-report.sh --log test.log       # parse a saved `swift test` log instead of running
bash scripts/perf-report.sh --xcresult R.xcresult  # timings from an .xcresult bundle (best effort)
bash scripts/perf-report.sh --signposts app.log  # add app timings (see "App signposts")
bash scripts/perf-report.sh --sql hot.log        # add query timings (see "Database queries")
bash scripts/perf-report.sh --no-tests --signposts app.log   # app timings only
```

Flags combine. Anything not measured shows `--` and `N/A`. The script exits 0 unless it breaks itself. It needs only bash, python3 (standard library) and swift. The parsing and HTML are in `scripts/perf_report.py`.

## Budgets

All budgets live in **`docs/perf/budgets.txt`**, one line per metric: `<section> <metric> <budget_ms>`. A value over its budget shows `FAIL` in yellow.

**They are starting values (2026-12-09), meant to be tightened after a few runs.** The logic budgets are about 4x or more what a release run measured on an Intel Core i5 MacBook. The signpost and database budgets are guesses, since nothing has been measured there yet. Starting values: rank insert 2–6 ms, scores 2–30 ms, leaderboard 6–120 ms, date helpers 100–300 ms, launch 2 s, feed 2–3 s, rank steps 50–100 ms, user search 1.5 s, place lookup 3 s, and 5–150 ms per database query.

## LoreCore logic (`PerformanceTests`)

`Packages/LoreCore/Tests/LoreCoreTests/PerformanceTests.swift` runs with every `swift test`, CI included. Each test times one block 5 times; **Value = average ms per iteration**. The tests never fail on time: there are no baselines and no timing asserts. The suffix is the input size.

| Metric | One iteration |
|---|---|
| `rankInsert_N` | 20 inserts into a ranked list of N: `beginInsert`, then `newIsBetter` / `opponentIsBetter` / `skip` / `tooTough` until placed |
| `mergeRanked_N` | 20 `mergeRanked` write-backs into a list of N (+10% unranked ids) |
| `bucketRange_N` | 90 `bucketRange` lookups on a list of N |
| `computeScores_N` | 5 `computeScores` (`RankingEngine.scores`) on N items |
| `engineScoresWeighted_1000` | 5 `RankingEngine.scores` with recency and friend weights on |
| `venueScores_N` / `eveningScores_N` | 2 `venueScoresFor` / 3 `eveningScoresFor` on a library of N nights (3 stops each) |
| `eveningScoresBlended_200` | 1 `eveningScoresFor` with the stop blend on |
| `recencyFactor_100` | `recencyFactor` on 100 dates (each call builds a DateFormatter) |
| `leaderboard_N` | `Leaderboard.tallies` over 10·N nights, then `standings` for N people |
| `timelineSort_1000` | 2 sorts of 1,000 stop times by `nightTimelineKey` |
| `statDay_200` / `formatDateLabel_200` | each on 200 night dates |

## App signposts

`PerfSignpost` (bottom of `LoreApp/MetricKitReporter.swift`) marks these intervals. They change no behavior, and nothing is stored or sent.

| Name | From → to |
|---|---|
| `launch.firstScreen` | `LoreApp.init` → RootView (or LoginView, signed out) first appears |
| `feed.firstPage` | FeedView page 0: follows + first page + like/comment counts |
| `feed.fetch` | one `SupabaseAPI.fetchFeed` page (including names and photo signing) |
| `rank.begin` / `rank.answer` | choosing a bucket / answering one comparison (includes the reveal when it is the last one) |
| `rank.reveal` | building the reveal (scores, position, stops) |
| `search.users` | `SupabaseAPI.searchUsers` |
| `place.lookup` | one MapKit place lookup (`firstMapItem`) |

**Instruments:** Product → Profile, add the *os_signpost* instrument and filter on subsystem `com.noahbutler.LoreApp`, category `perf`.

**Console / log stream:** each interval also logs a debug-level line `perf <name> <ms> ms`. Debug lines aren't saved to disk, so capture them live. On the simulator:

```sh
xcrun simctl spawn booted log stream --level debug \
  --predicate 'subsystem == "com.noahbutler.LoreApp" AND category == "perf"' > app.log
# use the app, then Ctrl-C
bash scripts/perf-report.sh --no-tests --signposts app.log
```

On a device, use Console.app: select the phone, turn on Action → Include Debug Messages, search `category:perf`, then copy the lines into a file. The report shows the median per name, with `(n=…)` when there are several.

## Database queries

`supabase/perf/hot_queries.sql` runs `EXPLAIN (ANALYZE, BUFFERS)` on the app's hot reads (feed pages, my library, map, leaderboard, friend profile, compare, user search, contacts). It acts as one user, with row level security on, the way the app's requests run.

**Read-only. Run it only against a local or seeded database, such as a local Supabase stack with fake data. Never run it against the live or production database.** `EXPLAIN ANALYZE` really executes each statement. Every statement is a SELECT, in a READ ONLY transaction that ends in ROLLBACK.

```sh
psql 'postgresql://postgres:postgres@127.0.0.1:54322/postgres' \
     -v viewer_id=<uuid of a seeded user> -f supabase/perf/hot_queries.sql > hot.log
bash scripts/perf-report.sh --no-tests --sql hot.log
```

Optional variables (`friend_id`, `night_id`, `search_text`, `phones`) are listed at the top of the file. Plans on an empty database mean little, so seed it with realistic data first.
