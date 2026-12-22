#!/usr/bin/env bash
# Simulator persona + chaos tests (LoreAppUITests) on the fake server. See docs/sim-testing.md.
#
#   scripts/sim-tests.sh device "iPhone 15"          # make + boot a simulator, print its UDID
#   scripts/sim-tests.sh build <udid>                 # build-for-testing (scheme LoreSimTests)
#   scripts/sim-tests.sh test <udid> [xcodebuild args...]   # test-without-building
#   scripts/sim-tests.sh smoke                        # local: device + build + the 2 smoke journeys
#
# Environment for `test` (passed to the tests as TEST_RUNNER_*):
#   LORE_APPEARANCE=light|dark  LORE_TEXT_SIZE=default|ax-xl|ax-xxxl  LORE_CELL=<name>
#   LORE_SIM_OUT=<dir> (default SimResults)  LORE_CHAOS_SEED  LORE_CHAOS_MINUTES  LORE_CHAOS_SCENARIO
#   WORKERS=1 (2+ splits the tests over parallel simulator clones)  DERIVED_DATA_PATH=DerivedData  XCTESTRUN=<file> (use built products)
set -euo pipefail
cd "$(dirname "$0")/.."

DERIVED_DATA_PATH="${DERIVED_DATA_PATH:-DerivedData}"

# Picks a simulator, boots it, turns off keyboard tips and autocorrect (they change what tests
# type), and adds the photo fixtures. Like swift.yml, it uses a simulator the machine already has
# (on CI, one that comes with the runner image), newest iOS first: the wanted model, else the
# closest current one, else any iPhone. A new "Lore Sim <name>" is made only when there is none:
# on the macos-26 image a freshly made one wasn't a destination xcodebuild could find.
device() {
  local want="$1"
  local udid
  udid=$(python3 - "$want" <<'PY'
import json, subprocess, sys
want = sys.argv[1]
fallback = {
    "iPhone SE (3rd generation)": ["iPhone 16e", "iPhone 17"],
    "iPhone 15": ["iPhone 16", "iPhone 17"],
    "iPhone 15 Pro Max": ["iPhone 16 Pro Max", "iPhone 17 Pro Max"],
}
names = [want] + fallback.get(want, [])
def j(*args):
    return json.loads(subprocess.check_output(["xcrun", "simctl", "list", *args, "-j"]))
def ver(rt):
    tail = rt.rsplit("iOS-", 1)[-1]
    return tuple(int(p) for p in tail.split("-") if p.isdigit())
existing = j("devices", "available")["devices"]
ios = sorted((k for k in existing if "iOS" in k), key=ver, reverse=True)
for rt_id in ios:
    for name in names:
        for d in existing[rt_id]:
            if d["name"] in (name, f"Lore Sim {name}"):
                print(d["udid"]); print(f"using {d['name']} on {rt_id}", file=sys.stderr); sys.exit(0)
for rt_id in ios:
    for d in existing[rt_id]:
        if d["name"].startswith("iPhone"):
            print(d["udid"]); print(f"no {want}: using {d['name']} on {rt_id}", file=sys.stderr); sys.exit(0)
types = {t["name"]: t["identifier"] for t in j("devicetypes")["devicetypes"]}
runtimes = [r for r in j("runtimes", "available")["runtimes"] if r.get("platform") == "iOS" and r.get("isAvailable")]
runtimes.sort(key=lambda r: tuple(int(p) for p in r["version"].split(".")))
rt = runtimes[-1]
supported = {d.get("name") for d in rt.get("supportedDeviceTypes", [])}
devices = existing.get(rt["identifier"], [])
for name in names:
    if name not in types or (supported and name not in supported):
        continue
    for d in devices:
        if d["name"] == f"Lore Sim {name}":
            print(d["udid"]); print(f"reusing {name} on {rt['name']}", file=sys.stderr); sys.exit(0)
    out = subprocess.run(["xcrun", "simctl", "create", f"Lore Sim {name}", types[name], rt["identifier"]],
                         capture_output=True, text=True)
    if out.returncode == 0:
        print(out.stdout.strip()); print(f"created {name} on {rt['name']}", file=sys.stderr); sys.exit(0)
    print(out.stderr, file=sys.stderr)
sys.exit(f"no simulator for {want}")
PY
)
  xcrun simctl boot "$udid" >&2 2>/dev/null || true
  xcrun simctl bootstatus "$udid" -b >/dev/null
  for key in DidShowContinuousPathIntroduction DidShowGestureKeyboardIntroduction; do
    xcrun simctl spawn "$udid" defaults write com.apple.keyboard.preferences "$key" -bool true >&2 || true
  done
  for key in KeyboardAutocorrection KeyboardPrediction KeyboardAutocapitalization KeyboardCheckSpelling; do
    xcrun simctl spawn "$udid" defaults write com.apple.Preferences "$key" -bool false >&2 || true
  done
  xcrun simctl addmedia "$udid" scripts/sim-fixtures/*.jpg >&2 || echo "warning: couldn't add photos" >&2
  echo "$udid"
}

build() {
  local udid="$1"
  xcodebuild build-for-testing \
    -project LoreApp.xcodeproj -scheme LoreSimTests -configuration Debug \
    -sdk iphonesimulator -destination "platform=iOS Simulator,id=$udid" \
    -derivedDataPath "$DERIVED_DATA_PATH" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
}

# Installs the built app and opens it once on the fake server, so the first XCTest launch isn't the
# simulator's slow first-ever launch (XCTest gives up after about a minute).
warm_up() {
  local udid="$1"
  local app_path
  app_path=$(ls -d "$DERIVED_DATA_PATH"/Build/Products/Debug-iphonesimulator/LoreApp.app 2>/dev/null | head -1)
  [ -n "$app_path" ] || return 0
  xcrun simctl install "$udid" "$app_path" >&2 || return 0
  xcrun simctl launch "$udid" com.noahbutler.LoreApp -LoreFakeServer empty >&2 || true
  sleep 20
  xcrun simctl terminate "$udid" com.noahbutler.LoreApp >&2 || true
}

run_tests() {
  local udid="$1"; shift
  warm_up "$udid"
  local out="${LORE_SIM_OUT:-$PWD/SimResults}"
  mkdir -p "$out"
  export TEST_RUNNER_LORE_APPEARANCE="${LORE_APPEARANCE:-light}"
  export TEST_RUNNER_LORE_TEXT_SIZE="${LORE_TEXT_SIZE:-default}"
  export TEST_RUNNER_LORE_CELL="${LORE_CELL:-local}"
  export TEST_RUNNER_LORE_SIM_OUT="$out"
  export TEST_RUNNER_LORE_CHAOS_SEED="${LORE_CHAOS_SEED:-1}"
  export TEST_RUNNER_LORE_CHAOS_MINUTES="${LORE_CHAOS_MINUTES:-2}"
  export TEST_RUNNER_LORE_CHAOS_SCENARIO="${LORE_CHAOS_SCENARIO:-}"
  local source_args
  if [ -n "${XCTESTRUN:-}" ]; then
    source_args=(-xctestrun "$XCTESTRUN")
  else
    source_args=(-project LoreApp.xcodeproj -scheme LoreSimTests -derivedDataPath "$DERIVED_DATA_PATH")
  fi
  local workers="${WORKERS:-1}"
  local parallel=(-parallel-testing-enabled NO)
  if [ "$workers" -gt 1 ]; then
    parallel=(-parallel-testing-enabled YES -parallel-testing-worker-count "$workers")
  fi
  # Diagnostic: samples the app's stacks if its main thread stops answering (see the script).
  local sampler=""
  if [ "${LORE_HANG_SAMPLE:-1}" = 1 ] && command -v sample >/dev/null 2>&1; then
    bash "$(dirname "$0")/sim-hang-sample.sh" "$out" >> "$out/hang-sample.log" 2>&1 &
    sampler=$!
  fi
  local status=0
  xcodebuild test-without-building "${source_args[@]}" \
    -destination "platform=iOS Simulator,id=$udid" \
    "${parallel[@]}" \
    -resultBundlePath "${RESULT_BUNDLE:-$out/${LORE_CELL:-local}.xcresult}" \
    "$@" || status=$?
  if [ -n "$sampler" ]; then
    kill "$sampler" 2>/dev/null || true
    wait "$sampler" 2>/dev/null || true
  fi
  return "$status"
}

# Writes <out>/<cell>/summary.txt from an xcodebuild log: one PASS/FAIL line per test (both the
# serial and the parallel-testing formats), then the totals.
summarize() {
  local logfile="$1" cell="$2" out="$3"
  mkdir -p "$out/$cell"
  python3 - "$logfile" "$cell" > "$out/$cell/summary.txt" <<'PY'
import os, re, sys
text = open(sys.argv[1], errors="replace").read() if os.path.exists(sys.argv[1]) else ""
results = {}
for m in re.finditer(r"Test [Cc]ase '(?:-\[)?(?:\w+\.)?(\w+)[ .](\w+)(?:\(\))?\]?' (passed|failed)", text):
    results[f"{m.group(1)}.{m.group(2)}"] = m.group(3)
print(f"cell: {sys.argv[2]}")
for name, result in sorted(results.items()):
    print(("PASS " if result == "passed" else "FAIL ") + name)
passed = sum(1 for r in results.values() if r == "passed")
failed = len(results) - passed
status = ("TEST SUCCEEDED" if re.search(r"\*\* TEST (EXECUTE )?SUCCEEDED \*\*", text)
          else "TEST FAILED" if re.search(r"\*\* TEST (EXECUTE )?FAILED \*\*", text) else "NO RESULT")
print(f"result: {passed} passed, {failed} failed ({status})")
PY
  cat "$out/$cell/summary.txt"
}

case "${1:-}" in
  device) device "$2" ;;
  build) build "$2" ;;
  summarize) summarize "$2" "$3" "$4" ;;
  test) shift; udid="$1"; shift; run_tests "$udid" "$@" ;;
  smoke)
    udid=$(device "${DEVICE:-iPhone 15}")
    build "$udid"
    run_tests "$udid" \
      -only-testing:LoreAppUITests/NewUserFirstNightTests \
      -only-testing:LoreAppUITests/OfflineMidLogTests
    ;;
  *) sed -n '2,15p' "$0"; exit 2 ;;
esac
