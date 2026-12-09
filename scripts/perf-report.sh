#!/usr/bin/env bash
# perf-report.sh: Lore's cheap performance numbers, as a BIOS-style dashboard.
#
# Usage:
#   bash scripts/perf-report.sh [options]
#
# By default it runs the LoreCore performance tests,
#   swift test --package-path Packages/LoreCore -c release --filter PerformanceTests
# (and a debug run instead if the release build fails), reads each test's timing, compares it
# with its budget in docs/perf/budgets.txt, and writes:
#   docs/perf/dashboard.html   one self-contained page; open it in a browser
#   docs/perf/latest.txt       the same tables as plain text (also printed)
#
# Options:
#   --log <file>        Parse a saved `swift test` log instead of running the tests.
#   --xcresult <path>   Read test timings from an .xcresult bundle with xcrun xcresulttool
#                       instead of running the tests. Best effort: if this Xcode's format
#                       isn't supported, it says so and carries on.
#   --signposts <file>  Read app timings from a saved log: every line containing
#                       `perf <name> <ms> ms`, which is what PerfSignpost logs
#                       (see docs/perf/README.md for how to capture one).
#   --sql <file>        Read psql output of supabase/perf/hot_queries.sql
#                       (local or seeded database only; never production).
#   --debug             Run the tests in debug instead of release.
#   --no-tests          Don't run the tests (e.g. just render --signposts / --sql).
#   -h, --help          Show this help.
#
# Missing data shows as `--` with status N/A. Exits 0 unless the script itself breaks.
# Needs bash, python3 (standard library only) and, to run the tests, swift. The parsing and
# the HTML live in scripts/perf_report.py.

set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LOG=""
XCRESULT=""
SIGNPOSTS=""
SQL=""
CONFIG="release"
RUN_TESTS=1

usage() { sed -n '2,/^$/p' "$0" | sed -E 's/^# ?//'; }

need_value() {
  if [ $# -lt 2 ] || [ -z "$2" ]; then
    echo "perf-report: $1 needs a value" >&2
    exit 2
  fi
}

while [ $# -gt 0 ]; do
  case "$1" in
    --log)       need_value "$@"; LOG="$2"; RUN_TESTS=0; shift 2 ;;
    --xcresult)  need_value "$@"; XCRESULT="$2"; RUN_TESTS=0; shift 2 ;;
    --signposts) need_value "$@"; SIGNPOSTS="$2"; shift 2 ;;
    --sql)       need_value "$@"; SQL="$2"; shift 2 ;;
    --debug)     CONFIG="debug"; shift ;;
    --no-tests)  RUN_TESTS=0; shift ;;
    -h|--help)   usage; exit 0 ;;
    *)           echo "perf-report: unknown option $1" >&2; usage >&2; exit 2 ;;
  esac
done

TEST_SOURCE="not run"
if [ "$RUN_TESTS" = 1 ]; then
  LOG="${TMPDIR:-/tmp}/lore-perf-$$.log"
  echo "Running LoreCore performance tests ($CONFIG)..."
  swift test --package-path "$ROOT/Packages/LoreCore" -c "$CONFIG" --filter PerformanceTests >"$LOG" 2>&1
  STATUS=$?
  if [ "$STATUS" != 0 ] && [ "$CONFIG" = "release" ]; then
    echo "Release run failed (exit $STATUS); running in debug instead."
    CONFIG="debug"
    swift test --package-path "$ROOT/Packages/LoreCore" -c "$CONFIG" --filter PerformanceTests >"$LOG" 2>&1
    STATUS=$?
  fi
  if [ "$STATUS" != 0 ]; then
    echo "warning: swift test exited $STATUS; reporting whatever it measured. Log: $LOG"
  else
    echo "Test log saved to $LOG (reuse it with --log)."
  fi
  TEST_SOURCE="ran now"
elif [ -n "$LOG" ]; then
  CONFIG=""            # perf_report.py reads it from the log
  TEST_SOURCE="log"
elif [ -n "$XCRESULT" ]; then
  CONFIG="from xcresult"
  TEST_SOURCE="xcresult"
else
  CONFIG="-- (tests not run)"
fi

python3 "$ROOT/scripts/perf_report.py" "$ROOT" "$LOG" "$XCRESULT" "$SIGNPOSTS" "$SQL" "$CONFIG" "$TEST_SOURCE"
