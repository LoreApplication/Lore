#!/usr/bin/env bash
# Download a PR's lightweight screenshot-diff-report artifact: contact sheets,
# summary.md, summary.json, and report.html. Does not download the full-res
# `screenshots` PNGs.
#
# Works for any teammate or agent with a normal `gh` login. No private paths
# or extra credentials.
#
# Usage:
#   scripts/fetch-pr-screenshots.sh <pr-number> [dest-dir]
#
# dest-dir defaults to ./screenshot-diff-report
set -euo pipefail

PR="${1:?usage: scripts/fetch-pr-screenshots.sh <pr-number> [dest-dir]}"
DEST="${2:-screenshot-diff-report}"
REPO="${GITHUB_REPOSITORY:-}"

if ! command -v gh >/dev/null 2>&1; then
  echo "gh is required (https://cli.github.com/)" >&2
  exit 1
fi

if [[ -z "$REPO" ]]; then
  REPO=$(gh repo view --json nameWithOwner --jq .nameWithOwner)
fi

BRANCH=$(gh pr view "$PR" --repo "$REPO" --json headRefName --jq .headRefName)
RUN_ID=""
while IFS= read -r candidate; do
  [[ -z "$candidate" ]] && continue
  if gh api "repos/$REPO/actions/runs/$candidate/artifacts" --jq '.artifacts[].name' \
      | grep -qx 'screenshot-diff-report'; then
    RUN_ID="$candidate"
    break
  fi
done < <(gh run list --repo "$REPO" --workflow screenshots.yml --branch "$BRANCH" --limit 20 \
  --json databaseId,status --jq '.[] | select(.status == "completed") | .databaseId')

if [[ -z "$RUN_ID" ]]; then
  echo "No completed Screenshots run with a screenshot-diff-report artifact for PR #$PR (branch $BRANCH)." >&2
  exit 1
fi

mkdir -p "$DEST"
if ! gh run download "$RUN_ID" --repo "$REPO" -n screenshot-diff-report -D "$DEST"; then
  echo "Run $RUN_ID has no screenshot-diff-report artifact yet." >&2
  echo "Wait for the Screenshots workflow's Diff job, or download full shots with:" >&2
  echo "  gh run download $RUN_ID -n screenshots -D shots" >&2
  exit 1
fi

echo "Downloaded screenshot-diff-report from run $RUN_ID into $DEST"
if [[ -f "$DEST/summary.md" ]]; then
  echo
  cat "$DEST/summary.md"
fi
