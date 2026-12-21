# Screenshot diff harness

A zero-AI Python harness that compares a PR's simulator screenshots with `main`, writes compact contact sheets, and publishes a self-contained HTML gallery. Any teammate or agent can run it with Python 3, Pillow, and a normal `gh` login. There are no user-specific paths and no private credentials.

## What it produces

`scripts/screenshot_harness.py` writes:

| File | Purpose |
| --- | --- |
| `summary.json` | Machine-readable counts and per-screen results |
| `summary.md` | PR-comment / Slack-ready Markdown |
| `report.html` | Self-contained gallery (contact sheets inlined) |
| `contact-sheets/*.png` | Side-by-side `Baseline \| PR \| Diff` strips for changed, new, missing, and flagged screens only |

Unchanged screens never appear in the contact sheets, so a human or an optional later audit reads far fewer pixels.

## Local compare

```sh
python3 -m pip install pillow
gh run download <pr-run-id> -n screenshots -D shots
# Baseline: latest successful Screenshots run on main, artifact name `screenshots`
gh run download <main-run-id> -n screenshots -D baseline
python3 scripts/screenshot_harness.py --pr-dir shots --baseline-dir baseline --out report
open report/report.html   # or just read report/summary.md
```

If `--baseline-dir` is omitted or empty, every PR screen is marked **new**. That is the first-run path.

Screen files are matched by folder plus name with the leading `NN-` index stripped, so `large/11-who.png` and `large/04-who.png` are the same screen.

## iOS chrome masking

Before diffing, the harness paints over:

- the top **7%** of each frame (status bar: clock, signal, battery, Dynamic Island)
- the bottom **4.5%** (home indicator)

A clock-only change therefore counts as **unchanged**. Real UI changes below those strips still show up.

## Quality checks (no model)

The harness flags:

- blank or solid-colour frames
- corrupt / unreadable images
- resolution mismatches
- aspect-ratio mismatches
- screens that are new on the PR
- screens that the baseline has and the PR does not

## Fetch a PR report (lightweight)

After the Screenshots workflow finishes, download only the diff report:

```sh
scripts/fetch-pr-screenshots.sh <pr-number>
# writes ./screenshot-diff-report/{summary.md,summary.json,report.html,contact-sheets/}
```

That artifact is the contact sheets plus the summaries. It does **not** download dozens of full-resolution PNGs.

## CI

On every Screenshots run that captures shots, a follow-up **Ubuntu** job:

1. downloads this run's `screenshots` artifact
2. downloads `main`'s latest successful `screenshots` artifact (skips cleanly on the first run)
3. runs `scripts/screenshot_harness.py`
4. uploads `screenshot-diff-report`
5. posts or updates one sticky PR comment with the changed / unchanged / flagged counts

The macOS / Noah's Mac capture job stays read-only. The Ubuntu job is the only step that comments on the PR.

`main` itself runs the Screenshots workflow on pushes that touch the app or this pipeline, so later PRs have a matching baseline. Until that first `main` run exists, the harness treats every screen as new. A leftover `main` artifact with fewer than half as many screens as the PR is treated the same way, so an old short dispatch cannot mark hundreds of current screens as new.

The sticky PR comment lists at most 40 changed/new/flagged screens; `summary.json` has the full set. Contact sheets are capped at 40, preferring flagged and changed screens.

## Tests

```sh
python3 -m pip install pillow
python3 scripts/tests/test_screenshot_harness.py
```

The suite uses synthetic PNGs only: identical screens, status-bar-only clock change, a real UI diff, a blank frame, a new screen, a missing screen, contact-sheet generation, and HTML/JSON/MD output.
