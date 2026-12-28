#!/usr/bin/env bash
# Tests for ci-changes.sh's path rules. Offline, takes well under a second. The `changes` / `gate`
# jobs run it before every decision, so a broken rule turns that job red (and the macOS jobs then
# run, since they only skip on an explicit false).
#
#   bash .github/scripts/ci-changes-test.sh
set -euo pipefail

script="$(dirname "$0")/ci-changes.sh"
fails=0
n=0

# expect "<app> <ui> <sim>" path...
expect() {
  local want="$1"
  shift
  local got
  got=$(printf '%s\n' "$@" | bash "$script" classify | sed 's/^[a-z]*=//' | paste -sd' ' -)
  n=$((n + 1))
  if [[ "$got" != "$want" ]]; then
    echo "FAIL: [$*] -> app ui sim = $got, want $want"
    fails=$((fails + 1))
  fi
}

#      app   ui    sim
# Nothing for the macOS jobs.
expect "false false false" docs/ci.md
expect "false false false" README.md AGENTS.md CLAUDE.md supabase/seed/README.md
expect "false false false" supabase/migrations/20261216000000_x.sql supabase/tests/x.sql
expect "false false false" supabase/functions/push/index.ts
expect "false false false" scripts/migration-repair.sh scripts/perf_report.py scripts/test.sh
expect "false false false" scripts/bug-sweep-report.py .github/workflows/bug-sweep.yml
expect "false false false" .github/workflows/db-tests.yml .github/workflows/retry-unassigned-runners.yml
expect "false false false" .github/scripts/ci-changes.sh .github/scripts/ci-changes-test.sh
expect "false false false" .github/scripts/ci-runner-test.sh
expect "false false false" .gitignore
expect "false false false" # no files

# The app and its tests.
expect "true true true" LoreApp/Views/NightView.swift
expect "true true true" LoreApp/LoreApp.swift
expect "true true true" LoreApp/Assets.xcassets/AppIcon.appiconset/Contents.json
expect "true true true" LoreApp/Info.plist
# The App Clip: its own screenshots, and it's built with the app.
expect "true true true" LoreClip/ClipScreens.swift
expect "true true true" LoreClip/Info.plist
# The share extension: built with the app, no screenshots of its own.
expect "true false true" LoreShare/ShareViewController.swift
expect "true false true" LoreAppTests/FeedPostTests.swift
expect "true false true" Packages/LoreCore/Sources/LoreCore/Leaderboard.swift
expect "true false true" Packages/LoreCore/Tests/LoreCoreTests/LeaderboardTests.swift
expect "true false true" LoreApp.xcodeproj/project.pbxproj
expect "true false true" LoreApp.xcodeproj/xcshareddata/xcschemes/LoreApp.xcscheme
# The Home Screen widget: built with the app. Its picture is in LoreApp/Views, with the screenshots.
expect "true false true" LoreWidget/LoreWidget.swift
# Unknown new paths count as code.
expect "true false true" Package.swift
expect "true false true" LoreWatch/Watch.swift

# Each pipeline's own files.
expect "true false false" .github/workflows/swift.yml
expect "false true false" .github/workflows/screenshots.yml
expect "false true false" scripts/ci-screenshots.sh
expect "false false true" .github/workflows/sim-tests.yml
expect "false false true" scripts/sim-tests.sh scripts/sim-fixtures/new-user.json
expect "true false true" LoreAppUITests/NewUserFirstNightTests.swift

# Mixed PRs: one relevant file is enough.
expect "true true true" docs/ci.md LoreApp/Views/NightView.swift
expect "true false true" supabase/migrations/x.sql Packages/LoreCore/Sources/LoreCore/X.swift
# This kind of PR: workflow files only.
expect "true true false" .github/workflows/swift.yml .github/workflows/screenshots.yml .github/scripts/ci-changes.sh docs/ci.md
# A rename out of the app counts its old path (decide passes both names).
expect "true true true" docs/old-view.swift LoreApp/Views/OldView.swift

if [[ "$fails" -gt 0 ]]; then
  echo "ci-changes-test: $fails of $n failed"
  exit 1
fi
echo "ci-changes-test: all $n passed"
