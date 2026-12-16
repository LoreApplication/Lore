#!/usr/bin/env bash
# Fast, repeatable local test runs for Lore. See AGENTS.md, "Fast, repeatable test runs".
#
# Usage:
#   scripts/test.sh                         # LoreCore logic tests, then build once and run the full LoreAppTests suite
#   scripts/test.sh --only FeedPostTests    # build once, then run one LoreAppTests class (skips LoreCore)
#   scripts/test.sh --skip-build            # LoreCore tests, then rerun app tests without rebuilding
#
# Exits non-zero if either suite fails. Optional: DERIVED_DATA_PATH=<path> overrides the shared
# build cache (use a persistent <worktree>/.derived if two agents might run tests at the same time).

set -euo pipefail

SIM_NAME="Lore Test iPhone"
DERIVED_DATA_PATH="${DERIVED_DATA_PATH:-$HOME/Library/Developer/Xcode/DerivedData/Lore-shared}"
ONLY=""
SKIP_BUILD=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --only)
      [[ $# -ge 2 ]] || { echo "--only needs a test class name" >&2; exit 2; }
      ONLY="$2"; shift 2 ;;
    --skip-build) SKIP_BUILD=1; shift ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done

cd "$(dirname "$0")/.."

# 0. LoreCore logic tests (seconds, no simulator), as in CI. Skipped with --only, which names one
# LoreAppTests class. A failure is remembered so the app tests still run, then the script exits 1.
CORE_FAILED=0
# Report a LoreCore failure on every exit path: if the simulator setup, build or app tests fail
# later, `set -e` exits there and the swift test output is long scrolled away.
trap 'if [[ "$CORE_FAILED" -ne 0 ]]; then echo "LoreCore tests FAILED (see swift test output above)." >&2; fi' EXIT
if [[ -z "$ONLY" ]]; then
  swift test --package-path Packages/LoreCore || CORE_FAILED=1
fi

# 1. Create the dedicated simulator once, if it doesn't exist yet.
if ! xcrun simctl list devices -j | python3 -c '
import json, sys
name = sys.argv[1]
devs = json.load(sys.stdin)["devices"]
sys.exit(0 if any(d["name"] == name for ds in devs.values() for d in ds) else 1)' "$SIM_NAME"; then
  DEVICE_TYPE=$(xcrun simctl list devicetypes -j | python3 -c '
import json, sys
types = {t["name"]: t["identifier"] for t in json.load(sys.stdin)["devicetypes"]}
for name in ("iPhone 16", "iPhone 17", "iPhone 16 Pro"):
    if name in types:
        print(types[name]); break
else:
    sys.exit("no iPhone simulator device type found")')
  RUNTIME=$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
rs = [r for r in json.load(sys.stdin)["runtimes"] if r.get("platform") == "iOS" and r.get("isAvailable")]
if not rs:
    sys.exit("no iOS simulator runtime installed")
rs.sort(key=lambda r: tuple(int(p) for p in r["version"].split(".")))
print(rs[-1]["identifier"])')
  xcrun simctl create "$SIM_NAME" "$DEVICE_TYPE" "$RUNTIME"
fi

# 2. Boot it if needed, and leave it running for next time.
xcrun simctl bootstatus "$SIM_NAME" -b

COMMON=(
  -project LoreApp.xcodeproj
  -scheme LoreApp
  -destination "platform=iOS Simulator,name=$SIM_NAME"
  -derivedDataPath "$DERIVED_DATA_PATH"
  CODE_SIGNING_ALLOWED=NO
)

# 3. Build once...
if [[ "$SKIP_BUILD" -eq 0 ]]; then
  xcodebuild build-for-testing "${COMMON[@]}"
fi

# ...then test without rebuilding.
if [[ -n "$ONLY" ]]; then
  xcodebuild test-without-building "${COMMON[@]}" "-only-testing:LoreAppTests/$ONLY"
else
  xcodebuild test-without-building "${COMMON[@]}"
fi

# LoreAppTests passed; the EXIT trap reports a LoreCore failure.
if [[ "$CORE_FAILED" -ne 0 ]]; then
  exit 1
fi
