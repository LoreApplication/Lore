#!/usr/bin/env bash
# Decides which expensive macOS CI jobs a pull request can affect, so PRs that can't affect them
# skip them. Used by the cheap Linux `changes` / `gate` jobs in swift.yml and screenshots.yml
# (and meant for sim-tests.yml too). See docs/ci.md, "What a PR skips".
#
#   ci-changes.sh classify   reads changed paths on stdin (one per line), prints app=, ui=, sim=
#   ci-changes.sh decide     in a workflow: lists the PR's changed files and writes app=, ui=,
#                            sim= to $GITHUB_OUTPUT (env: EVENT, PR, CHANGED_FILES, GH_TOKEN,
#                            GITHUB_REPOSITORY)
#
# Outputs, each true or false:
#   app  Swift (`LoreCore + app tests`): LoreCore tests + app build + LoreAppTests.
#   ui   Screenshots (`Screenshots (standard + XL text)`).
#   sim  Sim tests (LoreAppUITests on the simulator).
#
# Only pull_request events ever skip. Any other event (push to main, workflow_dispatch, schedule)
# gets everything true. Anything unexpected (the files API fails, or lists fewer files than the PR
# has, e.g. over GitHub's 3000-file cap) also gets everything true: when in doubt, run.
#
# Which files: the PR's own changes against its merge base (what GitHub's PR "Files" tab and
# `paths` filters see), including the old path of renamed files. Changes that main picked up since
# the PR branched aren't counted: they were already tested by the run on their push to main, and a
# PR that touches none of the paths below can't change how they build or behave.
set -euo pipefail

# Prints app=, ui=, sim= for the changed paths on stdin.
classify() {
  local code=false app=false ui=false sim=false path
  while IFS= read -r path || [[ -n "$path" ]]; do
    [[ -z "$path" ]] && continue

    # Screenshots: only the app's and the App Clip's sources and assets (the harnesses are
    # ScreenshotHarness in LoreApp/LoreApp.swift and ClipShots in LoreClip/LoreClipApp.swift) and
    # the screenshot pipeline itself.
    case "$path" in
      LoreApp/* | LoreClip/* | scripts/ci-screenshots.sh | .github/workflows/screenshots.yml) ui=true ;;
    esac

    # Sim tests: their own test target, script, fixtures and workflow (plus `code`, below).
    case "$path" in
      LoreAppUITests/* | scripts/sim-tests.sh | scripts/sim-fixtures/* | .github/workflows/sim-tests.yml) sim=true ;;
    esac

    # Swift app tests: their own workflow (plus `code`, below).
    case "$path" in
      .github/workflows/swift.yml) app=true ;;
    esac

    # `code`: anything that can change how the app or LoreCore builds or tests. Everything counts
    # unless it's on this list of paths that can't:
    #   docs/, any .md file   documentation (no .md file is bundled into the app or a package);
    #   supabase/             SQL, edge functions and DB tests (the app tests are offline);
    #   scripts/              none is part of the Xcode build or the Swift workflow; the ones the
    #                         screenshot and sim workflows run are matched above;
    #   .github/              CI config; a workflow's own file is matched above;
    #   .gitignore            not read by a build.
    case "$path" in
      docs/* | *.md | supabase/* | scripts/* | .github/* | .gitignore) ;;
      *) code=true ;;
    esac
  done

  if [[ "$code" == true ]]; then
    app=true
    sim=true
  fi
  echo "app=$app"
  echo "ui=$ui"
  echo "sim=$sim"
}

all_true() {
  echo "Running everything: $1" >&2
  printf 'app=true\nui=true\nsim=true\n'
}

# Writes the decision for this workflow run to $GITHUB_OUTPUT (and the log and job summary).
decide() {
  local result listing count
  if [[ "${EVENT:-}" != pull_request* ]]; then
    result=$(all_true "event is ${EVENT:-unknown}, not a pull request")
  elif ! listing=$(gh api --paginate "repos/$GITHUB_REPOSITORY/pulls/$PR/files?per_page=100" \
      --jq '.[] | [.filename, (.previous_filename // "")] | @tsv'); then
    result=$(all_true "could not list the PR's files")
  else
    count=0
    [[ -n "$listing" ]] && count=$(grep -c '' <<<"$listing")
    echo "PR #$PR changes $count file(s) (GitHub says ${CHANGED_FILES:-?}):"
    [[ -n "$listing" ]] && awk -F'\t' '{ print "  " $1 ($2 != "" ? "  (renamed from " $2 ")" : "") }' <<<"$listing"
    if [[ "$count" != "${CHANGED_FILES:-}" ]]; then
      result=$(all_true "listed $count file(s) but the PR has ${CHANGED_FILES:-?}")
    else
      result=$(tr '\t' '\n' <<<"$listing" | classify)
    fi
  fi

  echo "Decision:"
  sed 's/^/  /' <<<"$result"
  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    echo "$result" >>"$GITHUB_OUTPUT"
  fi
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    {
      echo "### Which macOS jobs this run needs"
      echo
      echo "| Job | Needed |"
      echo "|---|---|"
      sed -e 's/^app=/| Swift: LoreCore + app tests | /' \
          -e 's/^ui=/| Screenshots | /' \
          -e 's/^sim=/| Sim tests | /' \
          -e 's/$/ |/' <<<"$result"
    } >>"$GITHUB_STEP_SUMMARY"
  fi
}

case "${1:-}" in
  classify) classify ;;
  decide) decide ;;
  *)
    echo "usage: $0 classify|decide" >&2
    exit 2
    ;;
esac
