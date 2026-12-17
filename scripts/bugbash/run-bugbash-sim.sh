#!/usr/bin/env bash
# Weekend bug bash on the iOS simulator, in one command. LOCAL ONLY: nothing touches Supabase.
#
# Boots the "Lore Test iPhone" simulator (creates it once if missing; never erases or deletes
# any simulator), builds the app and tests, loads the demo data into the in-memory fake backend
# from PR #144, and runs the bug bash flows. Screenshots and a findings report land in BugBash/.
#
# Usage:
#   scripts/bugbash/run-bugbash-sim.sh                    # build, then run every bug bash test
#   scripts/bugbash/run-bugbash-sim.sh --skip-build       # rerun without rebuilding
#   scripts/bugbash/run-bugbash-sim.sh --with-core        # also run the LoreCore logic tests first
#   scripts/bugbash/run-bugbash-sim.sh --only BugBashDemoTests      # one test class
#   scripts/bugbash/run-bugbash-sim.sh --manual 30 --as dana        # click around by hand for 30 min
#   scripts/bugbash/run-bugbash-sim.sh --manual 20 --dark --xl      # ... in dark mode at XL text
#
# Manual mode opens Simulator.app with the app signed in to the demo world (default account
# casey). Every demo account's password is bugbash1; emails are <username>@example.com. Stop
# early with Ctrl-C. See scripts/bugbash/README.md and docs/bugbash-plan.md.
#
# Optional: DERIVED_DATA_PATH=<path> (default: the shared cache from AGENTS.md).

set -euo pipefail

SIM_NAME="Lore Test iPhone"
DERIVED_DATA_PATH="${DERIVED_DATA_PATH:-$HOME/Library/Developer/Xcode/DerivedData/Lore-shared}"
SKIP_BUILD=0
WITH_CORE=0
ONLY=""
MANUAL_MINUTES=""
MANUAL_AS="casey"
DARK=0
XL=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-build) SKIP_BUILD=1; shift ;;
    --with-core) WITH_CORE=1; shift ;;
    --only)
      [[ $# -ge 2 ]] || { echo "--only needs a test class name" >&2; exit 2; }
      ONLY="$2"; shift 2 ;;
    --manual)
      MANUAL_MINUTES="30"
      if [[ $# -ge 2 && "$2" =~ ^[0-9]+$ ]]; then MANUAL_MINUTES="$2"; shift; fi
      shift ;;
    --as)
      [[ $# -ge 2 ]] || { echo "--as needs a demo username (casey, maya, riley, sam, jordan, dana, priya, leo, spammy)" >&2; exit 2; }
      MANUAL_AS="$2"; shift 2 ;;
    --dark) DARK=1; shift ;;
    --xl) XL=1; shift ;;
    -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done

cd "$(dirname "$0")/../.."
OUT="BugBash"
SESSION_FILE="$OUT/manual-session.txt"

# 0. Refuse to run unless the test host can only reach the in-memory fake (never the live project).
python3 scripts/bugbash/preflight.py

if [[ "$WITH_CORE" -eq 1 ]]; then
  swift test --package-path Packages/LoreCore
fi

# 1. The dedicated simulator: create it once if missing (same as scripts/test.sh), then boot it.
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
xcrun simctl bootstatus "$SIM_NAME" -b
UDID=$(xcrun simctl list devices -j | python3 -c '
import json, sys
name = sys.argv[1]
for ds in json.load(sys.stdin)["devices"].values():
    for d in ds:
        if d["name"] == name and d.get("state") == "Booted":
            print(d["udid"]); sys.exit(0)
sys.exit("simulator not booted")' "$SIM_NAME")

COMMON=(
  -project LoreApp.xcodeproj
  -scheme LoreApp
  -destination "platform=iOS Simulator,id=$UDID"
  -derivedDataPath "$DERIVED_DATA_PATH"
  CODE_SIGNING_ALLOWED=NO
)

# 2. Build once (skip with --skip-build).
if [[ "$SKIP_BUILD" -eq 0 ]]; then
  xcodebuild build-for-testing "${COMMON[@]}"
fi

mkdir -p "$OUT"

# 3a. Manual session: the demo world on screen for a person to click through.
if [[ -n "$MANUAL_MINUTES" ]]; then
  [[ "$DARK" -eq 1 ]] && xcrun simctl ui "$UDID" appearance dark
  [[ "$XL" -eq 1 ]] && xcrun simctl ui "$UDID" content_size accessibility-extra-large
  echo "$MANUAL_MINUTES $MANUAL_AS" > "$SESSION_FILE"
  restore() {
    rm -f "$SESSION_FILE"
    [[ "$DARK" -eq 1 ]] && xcrun simctl ui "$UDID" appearance light || true
    [[ "$XL" -eq 1 ]] && xcrun simctl ui "$UDID" content_size large || true
  }
  trap restore EXIT
  open -a Simulator --args -CurrentDeviceUDID "$UDID" || true
  echo "Manual bug bash: signed in as $MANUAL_AS for $MANUAL_MINUTES min. Password for every demo account: bugbash1."
  echo "Accounts: casey maya riley sam jordan dana priya leo spammy (<name>@example.com). Ctrl-C to stop."
  xcodebuild test-without-building "${COMMON[@]}" \
    "-only-testing:LoreAppTests/BugBashDemoTests/testManualSession"
  exit 0
fi

# 3b. Automated flows. Start a fresh report: the harness carries an existing report.json forward.
rm -f "$SESSION_FILE" "$OUT/report.json" "$OUT/report.md" "$OUT"/*.png
rm -rf "$OUT/BugBash.xcresult"
if [[ -n "$ONLY" ]]; then
  TESTS=("-only-testing:LoreAppTests/$ONLY")
else
  TESTS=(
    "-only-testing:LoreAppTests/BugBashNetworkGuardTests"
    "-only-testing:LoreAppTests/BugBashDemoTests"
    "-only-testing:LoreAppTests/BugBashFlowTests"
  )
fi
STATUS=0
xcodebuild test-without-building "${COMMON[@]}" "${TESTS[@]}" \
  -resultBundlePath "$OUT/BugBash.xcresult" || STATUS=$?

echo
echo "Bug bash report: $OUT/report.md (findings, harness notes, step log)"
echo "Screenshots:     $OUT/*.png (each step, plus -ax3 copies at accessibility text size 3)"
echo "Test results:    $OUT/BugBash.xcresult"
if [[ "$STATUS" -ne 0 ]]; then
  echo "Some bug bash tests FAILED (a harness break or a request that left the simulator)." >&2
fi
exit "$STATUS"
