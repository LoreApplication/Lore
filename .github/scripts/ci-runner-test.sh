#!/usr/bin/env bash
# Guards the self-hosted runner setup (docs/ci.md, "Noah's Mac runner"). Offline, under a second.
# Swift's `changes` job runs it, so a workflow edit that breaks one of these turns that job red.
#
# The repo is public, so a job that can land on Noah's self-hosted Mac must:
#   - pick that runner only when USE_NOAH_MAC is true AND the run isn't from a fork;
#   - stay read-only: no secrets, no write permissions, no token left in .git/config.
# Two jobs may land there: Swift's `tests` and Screenshots' `screenshots`. USE_NOAH_MAC_SCREENSHOTS
# picks which one (never both): 'false' sends the app tests, anything else (unset too) Screenshots.
# Every other macOS job (the Bug sweep) stays on GitHub's runners.
#
#   bash .github/scripts/ci-runner-test.sh
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
wf="$root/.github/workflows"
swift="$wf/swift.yml"
shots="$wf/screenshots.yml"
fails=0
n=0

check() { # check "<description>" <command...>
  local what="$1"
  shift
  n=$((n + 1))
  if ! "$@" >/dev/null 2>&1; then
    echo "FAIL: $what"
    fails=$((fails + 1))
  fi
}
absent() {
  # grep -Eq pattern file   OR   absent pattern <(content) via a file path
  if [[ $# -eq 2 && -e "$2" ]]; then
    ! grep -Eq "$1" "$2"
  else
    ! grep -Eq "$@"
  fi
}

# job_block <file> <job id>: that job's block (up to the next job or the end of the file), without
# comment lines (so the comments explaining the rules can't trip the checks).
job_block() {
  awk -v job="  $2:" '$0 == job {on=1; print; next} on && /^  [A-Za-z0-9_-]+:/ {on=0} on' "$1" |
    grep -v '^[[:space:]]*#' || true
}
tests_code=$(job_block "$swift" tests)
shots_code=$(job_block "$shots" screenshots)
has() { [[ "$1" == *"$2"* ]]; }          # literal, may span lines
lacks() { ! grep -Eq -- "$2" <<<"$1"; }

fork_guard="(github.event_name != 'pull_request' || github.event.pull_request.head.repo.full_name == github.repository)"
noah="'[\"self-hosted\",\"macOS\",\"noah-mac\"]' || '\"macos-latest\"') }}"
want_tests_runs_on="runs-on: \${{ fromJSON((vars.USE_NOAH_MAC == 'true' && vars.USE_NOAH_MAC_SCREENSHOTS == 'false' && $fork_guard) && $noah"
want_shots_runs_on="runs-on: \${{ fromJSON((vars.USE_NOAH_MAC == 'true' && vars.USE_NOAH_MAC_SCREENSHOTS != 'false' && $fork_guard) && $noah"

# The rules every job that can land on Noah's Mac must follow.
# guard_job <label> <job code> <wanted runs-on> <wanted permissions block (up to the next key)>
guard_job() {
  local label="$1" code="$2" runs_on="$3" perms="$4"
  check "$label job exists" test -n "$code"
  check "$label runs-on: Noah's Mac only with USE_NOAH_MAC, its USE_NOAH_MAC_SCREENSHOTS value and no fork, else macos-latest" has "$code" "$runs_on"
  check "$label has exactly one runs-on" test "$(grep -c 'runs-on:' <<<"$code")" -eq 1
  check "$label permissions are contents: read" has "$code" "$perms"
  check "$label checkout drops the token (persist-credentials: false)" has "$code" $'      - uses: actions/checkout@v4\n        with:\n          persist-credentials: false'
  check "$label uses no secrets" lacks "$code" 'secrets\.'
  check "$label has no write permission" lacks "$code" ':[[:space:]]*write'
  check "$label doesn't pass GH_TOKEN / github.token" lacks "$code" 'github\.token|GH_TOKEN|GITHUB_TOKEN'
}
guard_job "Swift tests" "$tests_code" "$want_tests_runs_on" $'    permissions:\n      contents: read\n    timeout-minutes'
guard_job "Screenshots" "$shots_code" "$want_shots_runs_on" $'    permissions:\n      contents: read\n    timeout-minutes'

# Workflow-wide rules for both files. Screenshots' Linux `diff` job may write a
# PR comment; every job that can land on Noah's Mac stays read-only.
for f in "$swift" "$shots"; do
  name=$(basename "$f")
  check "$name uses no secrets" absent 'secrets\.' "$f"
  check "$name has no pull_request_target trigger" absent 'pull_request_target' "$f"
  check "$name names noah-mac only in one runs-on" \
    test "$(grep -v '^[[:space:]]*#' "$f" | grep -c 'noah-mac')" -eq 1
done
check "swift.yml grants no write permission" absent '^[[:space:]]+[a-z-]+:[[:space:]]*write' "$swift"
shots_without_diff=$(awk '$0 == "  diff:" {skip=1; next} skip && /^  [A-Za-z0-9_-]+:/ {skip=0} !skip' "$shots")
check "screenshots.yml grants write only on the Linux diff job" \
  absent '^[[:space:]]+[a-z-]+:[[:space:]]*write' <(printf '%s\n' "$shots_without_diff")
diff_code=$(job_block "$shots" diff)
check "Screenshots diff job exists" test -n "$diff_code"
check "Screenshots diff job runs on ubuntu-latest" has "$diff_code" "runs-on: ubuntu-latest"
check "Screenshots diff job never names the self-hosted Mac" lacks "$diff_code" 'noah-mac|self-hosted'
swift_text=$(cat "$swift")
shots_text=$(cat "$shots")
check "swift.yml workflow permissions are contents: read" has "$swift_text" $'\npermissions:\n  contents: read\n\njobs:'
check "screenshots.yml workflow permissions are read-only" has "$shots_text" $'\npermissions:\n  contents: read\n  pull-requests: read\n\njobs:'

# Only those two workflows may name the self-hosted runner.
others=$(grep -l 'self-hosted\|noah-mac' "$wf"/*.yml | grep -v '/swift.yml$' | grep -v '/screenshots.yml$' || true)
check "no other workflow uses the self-hosted runner (found: ${others:-none})" test -z "$others"

# Screenshots on a Mac that isn't wiped between jobs: its own build folder per run, a CI-only
# simulator erased before and after (the last step runs even on failure or cancel), a time limit.
check "Screenshots builds into a per-run DerivedData under the runner temp folder" \
  has "$shots_code" 'DERIVED_DATA=$RUNNER_TEMP/DerivedData-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT'
check "Screenshots passes that DerivedData to xcodebuild" has "$shots_code" '-derivedDataPath "$DERIVED_DATA"'
check "Screenshots never builds into the workspace's DerivedData" lacks "$shots_code" '-derivedDataPath DerivedData'
check "Screenshots uses its own simulator name" has "$shots_code" $'    env:\n      SIM_NAME: Lore CI Shots iPhone\n'
check "Screenshots erases that simulator before shooting" has "$shots_code" $'      - name: Reset the CI simulator\n'
check "Screenshots shuts down and erases it at the end, always" \
  has "$shots_code" $'      - name: Shut down and erase the CI simulator\n        if: always()\n'
check "Screenshots has a time limit" grep -Eq '^    timeout-minutes: [0-9]+$' <<<"$shots_code"

if [[ "$fails" -gt 0 ]]; then
  echo "ci-runner-test: $fails of $n failed"
  exit 1
fi
echo "ci-runner-test: all $n passed"
