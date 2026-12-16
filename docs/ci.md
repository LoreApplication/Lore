# CI: builds, tests and screenshots on GitHub Actions

Lore builds, tests and takes simulator screenshots on GitHub's macOS runners. The repo is public, so these runners are free (up to 5 macOS jobs at once). **Agents should use CI instead of running `xcodebuild` or the simulator on the Mac** (it has 8 GB of memory; a local build plus a simulator swaps it to a crawl). `swift test --package-path Packages/LoreCore` is still fine locally: it takes seconds and needs no simulator.

## What runs

| Workflow | File | When | Jobs |
| --- | --- | --- | --- |
| Swift | `.github/workflows/swift.yml` | Every PR into any branch (stacked PRs too), and every push to `main`. Skipped when only `docs/` or `.md` files change. | `LoreCore + app tests`: the LoreCore tests (`swift test`), then the app build and LoreAppTests (xcodebuild on an iPhone simulator), on one runner. |
| Screenshots | `.github/workflows/screenshots.yml` | PRs that change `LoreApp/**`; PRs with the `screenshots` label (adding the label starts a run); or by hand. | `Screenshots (standard + XL text)`: every screen of the Debug-only screenshot harness, at standard text and at the XL accessibility size (`accessibility-extra-large`). |
| Bug sweep | `.github/workflows/bug-sweep.yml` | Every hour on `main`, every push to `main`, by hand (`gh workflow run bug-sweep.yml`), and PRs that change the sweep itself. Not a required check. | `Full-app sweep (tests + every screenshot)`: LoreCore tests, every testable in the LoreApp scheme, every harness screen (the full list, not the PR default) at standard and XL text, and a check for app crash reports, on one runner. Uploads `TestResults`, `screenshots` and `sweep-report`. On `main`, a failure opens or comments on the issue "Bug sweep failure on main" (with the failing tests and run link); the next green run closes it. |
| Retry jobs that never got a runner | `.github/workflows/retry-unassigned-runners.yml` | When a Swift, Screenshots or Bug sweep run fails. | Reruns the failed jobs (up to 2 extra attempts) only when a job never got a macOS runner (ran no steps). Real build or test failures are left alone. |
| Cache cleanup | `.github/workflows/cache-cleanup.yml` | Mondays, or by hand. | Deletes repo caches created more than 7 days ago. |

A newer push to the same PR cancels that PR's older runs. In the Swift job a LoreCore failure doesn't stop the app tests: both suites always run, and the job fails if either did.

GitHub's macOS pool is sometimes short on capacity. A job that no runner picks up fails after ~15 minutes with "The job was not acquired by Runner of type hosted even after multiple attempts", having run no steps. That isn't your code: the retry workflow reruns it, or you can rerun it yourself with `gh run rerun <run-id> --failed`.

## How an agent uses it

1. Commit and push your branch: `git push -u origin <branch>`.
2. Open the PR (draft is fine while you iterate): `gh pr create --base <base> ...`. Stacked PRs get CI too.
3. Watch the runs:
   ```sh
   gh pr checks <pr> --watch          # all checks on the PR
   gh run list --branch <branch>      # run ids
   gh run watch <run-id> --exit-status
   ```
4. If something fails, read the log and fix it:
   ```sh
   gh run view <run-id> --log-failed
   ```
   The app test job uploads `TestResults` (an `.xcresult` bundle) for a closer look:
   `gh run download <run-id> -n TestResults -D results` then `xcrun xcresulttool get test-results summary --path results/TestResults.xcresult` (or open it in Xcode).
5. Put the pass result of the `LoreCore + app tests` job (both suites' counts) in the PR description (AGENTS.md's "run the full test suite" rule).

## Screenshots

They run on their own when your PR changes app sources. For any other PR, add the label:

```sh
gh pr edit <pr> --add-label screenshots
```

Or start a run by hand on any branch (only once `screenshots.yml` is on `main`), optionally for a few screens:

```sh
gh workflow run screenshots.yml --ref <branch>
gh workflow run screenshots.yml --ref <branch> -f screens="who who-search log-draft"
```

Download them (kept 14 days):

```sh
gh run list --workflow screenshots.yml --branch <branch> --limit 1   # the run id
gh run download <run-id> -n screenshots -D shots
```

`shots/large/` has standard text size; `shots/accessibility-extra-large/` has the XL size. Files are numbered in harness order, e.g. `shots/large/11-who.png`. The run's summary page lists every file and links the artifact.

The screens come from `ScreenshotHarness` in `LoreApp/LoreApp.swift` (launch argument `-LoreShotScreen <name>`; made-up data, no sign-in, no network). To add a screen, add a case there and add its name to `DEFAULT_SCREENS` in `scripts/ci-screenshots.sh`. To change the text sizes, set `SIZES` (simctl `content_size` names) in the workflow.

## Caching

The app has no remote Swift packages, so there is nothing worth caching: DerivedData is not cached (it was ~100 MB per entry and filled the repo's 10 GB cache limit, and Swift rebuilds most files after a fresh checkout anyway). If remote packages are added, the `Cache Swift packages` step caches them, keyed on `Package.resolved`. The weekly cleanup removes anything older than 7 days; to clear everything now: `gh workflow run cache-cleanup.yml -f max_age_days=0`.
