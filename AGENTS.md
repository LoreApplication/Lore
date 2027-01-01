# Instructions for coding agents working on Lore

These rules apply to every AI coding agent on this repo: Claude Code, Cursor / Grok Build agents, the Slack "Build" bot, and anyone's personal agents.

## Testing rules (required on every PR)

1. **Every feature PR adds tests** for its new logic. **Every bug fix adds a regression test** that fails before the fix and passes after.
2. **Run the full test suite before marking a PR ready**, and put the result (pass count) in the PR description.
3. **Red means stop.** A failing test blocks the merge. Never delete, skip, or loosen a test just to get green. Fix the code, or explain in the PR why the test itself was wrong.
4. **Keep tests offline and secret-free.** No network calls, no live Supabase, no real user data, no credentials, keys, or tokens in test files.
5. **Tests touch only test files** unless a small change is needed to make code testable. Call that out in the PR.
6. **Keep tests fast.** Prefer plain XCTest unit tests of logic over UI tests. The whole suite should run in about a minute.

## Emotion guardrails (required on every UI or copy change)

Every UI and copy change follows [docs/emotion-guardrails.md](docs/emotion-guardrails.md): the right emotion per feature, never the wrong one (no guilt, FOMO, follower counts, live locations, or nagging pushes; any new kind of data collected must be flagged in the PR as "New data type" and added to the privacy policy and App Store privacy labels). Screenshot audits check against it, and `CopyLintTests` (LoreCore) fails on banned phrases. For a justified exception, add an allowlist entry with a reason instead of rewording the test.

## How to run the tests

There are two test suites, and both run in CI (`.github/workflows/swift.yml`) on every PR. "The full test suite" in the rules above means both.

**Prefer CI to local builds.** Push your branch and open the PR: GitHub's macOS runners build the app, run both suites and take simulator screenshots, so you don't run `xcodebuild` or a simulator on the Mac. See [docs/ci.md](docs/ci.md) for how to watch runs and download screenshots with `gh run download`. The local steps below are for when you really need them.

### 1. Logic tests: LoreCore (seconds, no simulator)

Lore's pure logic (night and stop scores, the ranking engine, leaderboards, invite text, date and timeline labels, map place keys) lives in a local Swift package, `Packages/LoreCore`. It has no UI, no network and no database calls, so its tests (`Packages/LoreCore/Tests/LoreCoreTests/`) run on the Mac in a few seconds:

```sh
swift test --package-path Packages/LoreCore
```

- New pure logic (Foundation only) and its tests go in LoreCore. Anything that needs SwiftUI, UIKit, Supabase/`SupabaseAPI`, Contacts, Photos, UserNotifications or MetricKit stays in the app.
- Anything in LoreCore that the app uses must be `public` (with a `public init` when the app builds one), and app files that use it need `import LoreCore`.
- LoreCore's `Tests/LoreCoreTests` folder is picked up by `swift test` automatically: no project file edits.

### 2. App tests: LoreAppTests (iPhone simulator)

Tests that need the app (views, `AppModel`, `RankSession`, `SupabaseAPI` decoding, photos) live in `LoreAppTests/`. CI picks its own iPhone simulator. To run them locally, use Xcode (Product > Test, or Cmd+U) or:

```sh
scripts/test.sh
```

That script runs the LoreCore tests first, then uses the dedicated `Lore Test iPhone` simulator for the app tests. The equivalent `xcodebuild` commands are under "Fast, repeatable test runs" below. Xcode builds the LoreCore package as part of the app, so nothing extra is needed for it.

## Fast, repeatable test runs

Local test runs are slow mainly because of setup, not the tests: a cold build from scratch and a simulator starting from off. Follow these steps to skip that setup. The quickest way is `scripts/test.sh` (see the end of this section), which does steps 1–3 for you.

### 1. Shared build cache

Always pass `-derivedDataPath` pointing at one shared folder on this Mac, so only the files that changed get rebuilt:

```sh
-derivedDataPath ~/Library/Developer/Xcode/DerivedData/Lore-shared
```

Never use a fresh `/tmp/...` folder for each run, because that forces a full rebuild every time.

- **One agent at a time, or runs one after another:** the shared path is fine, even across separate worktrees.
- **Two test runs that could overlap** (parallel agents): give each worktree its own persistent path, e.g. `<worktree>/.derived`, and set `DERIVED_DATA_PATH` to it when using the script. `.derived/` is gitignored. Still never a new temp folder each run.

### 2. One reusable simulator: "Lore Test iPhone"

Use a dedicated simulator named `Lore Test iPhone` and leave it running between runs.

Create it once, only if it doesn't exist (an iPhone 16 device on the newest installed iOS runtime):

```sh
if ! xcrun simctl list devices | grep -q "Lore Test iPhone"; then
  DEVICE_TYPE=$(xcrun simctl list devicetypes -j | python3 -c '
import json, sys
types = {t["name"]: t["identifier"] for t in json.load(sys.stdin)["devicetypes"]}
for name in ("iPhone 16", "iPhone 17", "iPhone 16 Pro"):
    if name in types:
        print(types[name]); break
else:
    sys.exit("no iPhone simulator device type found")')
  RUNTIME=$(xcrun simctl list runtimes available -j | python3 -c '
import json, sys
rs = [r for r in json.load(sys.stdin)["runtimes"] if r.get("platform") == "iOS" and r.get("isAvailable")]
rs.sort(key=lambda r: tuple(int(p) for p in r["version"].split(".")))
print(rs[-1]["identifier"])')
  xcrun simctl create "Lore Test iPhone" "$DEVICE_TYPE" "$RUNTIME"
fi
```

Boot it if it isn't booted (this waits until it's ready, and does nothing if it's already up):

```sh
xcrun simctl bootstatus "Lore Test iPhone" -b
```

Then target it:

```sh
-destination 'platform=iOS Simulator,name=Lore Test iPhone'
```

- Don't open Simulator.app; the simulator runs fine in the background.
- Don't erase or shut down `Lore Test iPhone` between runs.

### 3. Build once, test many

Build the app and tests once, then rerun the tests without rebuilding:

```sh
# Once (and again only after code changes):
xcodebuild build-for-testing \
  -project LoreApp.xcodeproj -scheme LoreApp \
  -destination 'platform=iOS Simulator,name=Lore Test iPhone' \
  -derivedDataPath ~/Library/Developer/Xcode/DerivedData/Lore-shared \
  CODE_SIGNING_ALLOWED=NO

# Every test run after that:
xcodebuild test-without-building \
  -project LoreApp.xcodeproj -scheme LoreApp \
  -destination 'platform=iOS Simulator,name=Lore Test iPhone' \
  -derivedDataPath ~/Library/Developer/Xcode/DerivedData/Lore-shared \
  CODE_SIGNING_ALLOWED=NO
```

### 4. Targeted tests while iterating

While working, run only the test classes for the files you touched:

```sh
xcodebuild test-without-building \
  -project LoreApp.xcodeproj -scheme LoreApp \
  -destination 'platform=iOS Simulator,name=Lore Test iPhone' \
  -derivedDataPath ~/Library/Developer/Xcode/DerivedData/Lore-shared \
  -only-testing:LoreAppTests/FeedPostTests \
  CODE_SIGNING_ALLOWED=NO
```

For LoreCore logic, filter the package tests instead (no simulator):

```sh
swift test --package-path Packages/LoreCore --filter LeaderboardTests
```

Before you finish (and before marking a PR ready), still run the full suite once, as the testing rules require.

### 5. Hang guard

If a test run shows no output for 10+ minutes, the simulator is probably stuck. Restart just the test simulator and retry once, rather than waiting:

```sh
xcrun simctl shutdown "Lore Test iPhone" && xcrun simctl boot "Lore Test iPhone"
```

### Helper script

`scripts/test.sh` runs the LoreCore tests (`swift test`), then does steps 1–3: it creates `Lore Test iPhone` if missing, boots it, builds once with the shared cache, and runs the tests without rebuilding. It exits non-zero if either suite fails.

```sh
scripts/test.sh                          # LoreCore + full LoreAppTests suite
scripts/test.sh --only FeedPostTests     # one LoreAppTests class (step 4); skips LoreCore
scripts/test.sh --skip-build             # LoreCore + rerun app tests without rebuilding
DERIVED_DATA_PATH=.derived scripts/test.sh   # per-worktree cache for parallel agents
```

## Other repo rules

- Work on a feature branch and open a PR. Never push to `main` or force-push shared branches.
- Database changes go in `supabase/migrations/` as a new timestamped file. Never edit an applied migration, and never apply SQL to the live database from an agent run.
- LoreAppTests is a synchronized folder: just drop new test files in it, no project file edits.
- LoreCore (`Packages/LoreCore`) is a local Swift package linked to the LoreApp and LoreAppTests targets. Files added under its `Sources/LoreCore` or `Tests/LoreCoreTests` need no project file edits either.
- Deepvision (V6, places) and Hydra (V2, the on-device face count, `Sources/Hydra`) stay apart: neither imports the other, and a face count never goes into a Deepvision signal or anything sent or saved. `HydraBoundaryTests` checks it. User-facing copy never says "Hydra", only that Lore counts faces on your phone.
