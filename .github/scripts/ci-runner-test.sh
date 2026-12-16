#!/usr/bin/env bash
# Guards the self-hosted runner setup (docs/ci.md, "Noah's Mac runner"). Offline, under a second.
# Swift's `changes` job runs it, so a workflow edit that breaks one of these turns that job red.
#
# The repo is public, so a job that can land on Noah's self-hosted Mac must:
#   - pick that runner only when USE_NOAH_MAC is true AND the run isn't from a fork;
#   - stay read-only: no secrets, no write permissions, no token left in .git/config.
# Every other macOS job (Screenshots included) stays on GitHub's runners.
#
#   bash .github/scripts/ci-runner-test.sh
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
wf="$root/.github/workflows"
swift="$wf/swift.yml"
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
absent() { ! grep -Eq "$@"; }

# The `tests:` job block of swift.yml (up to the next job or the end of the file).
tests_job=$(awk '/^  tests:/ {on=1; print; next} on && /^  [A-Za-z0-9_-]+:/ {on=0} on' "$swift")
# Same, without comment lines (so the comments explaining the rules can't trip them).
tests_code=$(grep -v '^[[:space:]]*#' <<<"$tests_job" || true)
swift_text=$(cat "$swift")
has_tests() { [[ "$tests_code" == *"$1"* ]]; }           # literal, may span lines
tests_lacks() { ! grep -Eq -- "$1" <<<"$tests_code"; }

want_runs_on="runs-on: \${{ fromJSON((vars.USE_NOAH_MAC == 'true' && (github.event_name != 'pull_request' || github.event.pull_request.head.repo.full_name == github.repository)) && '[\"self-hosted\",\"macOS\",\"noah-mac\"]' || '\"macos-latest\"') }}"

check "swift.yml has a tests job" test -n "$tests_job"
check "tests job runs-on: Noah's Mac only with USE_NOAH_MAC and no fork, else macos-latest" has_tests "$want_runs_on"
check "tests job has exactly one runs-on" test "$(grep -c 'runs-on:' <<<"$tests_code")" -eq 1
check "tests job permissions are contents: read" has_tests $'    permissions:\n      contents: read\n    timeout-minutes'
check "tests job checkout drops the token (persist-credentials: false)" has_tests $'      - uses: actions/checkout@v4\n        with:\n          persist-credentials: false'
check "tests job uses no secrets" tests_lacks 'secrets\.'
check "tests job has no write permission" tests_lacks ':[[:space:]]*write'
check "tests job doesn't pass GH_TOKEN / github.token" tests_lacks 'github\.token|GH_TOKEN|GITHUB_TOKEN'
check "swift.yml uses no secrets" absent 'secrets\.' "$swift"
check "swift.yml grants no write permission" absent '^[[:space:]]+[a-z-]+:[[:space:]]*write' "$swift"
swift_has() { [[ "$swift_text" == *"$1"* ]]; }
check "swift.yml workflow permissions are contents: read" swift_has $'\npermissions:\n  contents: read\n\njobs:'
check "swift.yml has no pull_request_target trigger" absent 'pull_request_target' "$swift"

# Only swift.yml's tests job may name the self-hosted runner.
others=$(grep -l 'self-hosted\|noah-mac' "$wf"/*.yml | grep -v '/swift.yml$' || true)
check "no other workflow uses the self-hosted runner (found: ${others:-none})" test -z "$others"
check "swift.yml names noah-mac only in the tests job's runs-on" \
  test "$(grep -v '^[[:space:]]*#' "$swift" | grep -c 'noah-mac')" -eq 1
check "screenshots stay on macos-latest" grep -Eq '^    runs-on: macos-latest$' "$wf/screenshots.yml"

if [[ "$fails" -gt 0 ]]; then
  echo "ci-runner-test: $fails of $n failed"
  exit 1
fi
echo "ci-runner-test: all $n passed"
