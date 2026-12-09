# Instructions for coding agents working on Lore

These rules apply to every AI coding agent on this repo: Claude Code, Cursor / Grok Build agents, the Slack "Build" bot, and anyone's personal agents.

## Testing rules (required on every PR)

1. **Every feature PR adds tests** for its new logic. **Every bug fix adds a regression test** that fails before the fix and passes after.
2. **Run the full test suite before marking a PR ready**, and put the result (pass count) in the PR description.
3. **Red means stop.** A failing test blocks the merge. Never delete, skip, or loosen a test just to get green. Fix the code, or explain in the PR why the test itself was wrong.
4. **Keep tests offline and secret-free.** No network calls, no live Supabase, no real user data, no credentials, keys, or tokens in test files.
5. **Tests touch only test files** unless a small change is needed to make code testable. Call that out in the PR.
6. **Keep tests fast.** Prefer plain XCTest unit tests of logic over UI tests. The whole suite should run in about a minute.

## How to run the tests

Tests live in `LoreAppTests/` and run in CI (`.github/workflows/swift.yml`) on every PR. CI picks its own iPhone simulator. To run them locally, use Xcode (Product > Test, or Cmd+U) or:

```sh
scripts/test.sh
```

That script uses the dedicated `Lore Test iPhone` simulator. The equivalent `xcodebuild` commands are under "Fast, repeatable test runs" below.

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
  -only-testing:LoreAppTests/LeaderboardTests \
  CODE_SIGNING_ALLOWED=NO
```

Before you finish (and before marking a PR ready), still run the full suite once, as the testing rules require.

### 5. Hang guard

If a test run shows no output for 10+ minutes, the simulator is probably stuck. Restart just the test simulator and retry once, rather than waiting:

```sh
xcrun simctl shutdown "Lore Test iPhone" && xcrun simctl boot "Lore Test iPhone"
```

### Helper script

`scripts/test.sh` does steps 1–3: it creates `Lore Test iPhone` if missing, boots it, builds once with the shared cache, and runs the tests without rebuilding.

```sh
scripts/test.sh                          # full suite
scripts/test.sh --only LeaderboardTests  # one test class (step 4)
scripts/test.sh --skip-build             # rerun tests without rebuilding
DERIVED_DATA_PATH=.derived scripts/test.sh   # per-worktree cache for parallel agents
```

## Other repo rules

- Work on a feature branch and open a PR. Never push to `main` or force-push shared branches.
- Database changes go in `supabase/migrations/` as a new timestamped file. Never edit an applied migration, and never apply SQL to the live database from an agent run.
- LoreAppTests is a synchronized folder: just drop new test files in it, no project file edits.
