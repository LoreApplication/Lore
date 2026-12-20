# CI: builds, tests and screenshots on GitHub Actions

Lore builds, tests and takes simulator screenshots on GitHub's macOS runners. The repo is public, so these runners are free (up to 5 macOS jobs at once). **Agents should use CI instead of running `xcodebuild` or the simulator on the Mac** (it has 8 GB of memory; a local build plus a simulator swaps it to a crawl). `swift test --package-path Packages/LoreCore` is still fine locally: it takes seconds and needs no simulator.

## What runs

| Workflow | File | When | Jobs |
| --- | --- | --- | --- |
| Swift | `.github/workflows/swift.yml` | Every PR into any branch (stacked PRs too), and every push to `main`. On a PR the macOS job is skipped when the PR can't affect it (see "What a PR skips"); pushes to `main` skip it only when just `docs/` or `.md` files change. | `Detect changes` (Linux, seconds), then `LoreCore + app tests`: the LoreCore tests (`swift test`), then the app build and LoreAppTests (xcodebuild on an iPhone simulator), on one runner: `macos-latest`, or Noah's Mac when `USE_NOAH_MAC` is on and `USE_NOAH_MAC_SCREENSHOTS` is `false` (see "Noah's Mac runner"). |
| Screenshots | `.github/workflows/screenshots.yml` | PRs that change `LoreApp/**`, `scripts/ci-screenshots.sh` or the workflow; PRs with the `screenshots` label (adding the label starts a run); pushes to `main` that change the app or this pipeline (baseline shots); or by hand. | `gate` (Linux, seconds), `Screenshot harness tests` (Linux), then `Screenshots (standard + XL text)`: every screen of the Debug-only screenshot harness, at standard text and at the XL accessibility size (`accessibility-extra-large`), on Noah's Mac when `USE_NOAH_MAC` is on (the default choice), else `macos-latest` (see "Noah's Mac runner"). On a PR, a Linux `Screenshot diff report` job then compares the shots with `main` (see [screenshot-harness.md](screenshot-harness.md)). |
| Bug sweep | `.github/workflows/bug-sweep.yml` | Every hour on `main`, every push to `main`, by hand (`gh workflow run bug-sweep.yml`), and PRs that change the sweep itself. Not a required check. | `Full-app sweep (tests + every screenshot)`: LoreCore tests, every testable in the LoreApp scheme, every harness screen (the full list, not the PR default) at standard and XL text, and a check for app crash reports, on one runner. Uploads `TestResults`, `screenshots` and `sweep-report`. On `main`, a failure opens or comments on the issue "Bug sweep failure on main" (with the failing tests and run link); the next green run closes it. |
| Retry jobs that never got a runner | `.github/workflows/retry-unassigned-runners.yml` | When a Swift, Screenshots or Bug sweep run fails. | Reruns the failed jobs (up to 2 extra attempts) only when a job never got a macOS runner (ran no steps). Real build or test failures are left alone. |
| Cache cleanup | `.github/workflows/cache-cleanup.yml` | Mondays, or by hand. | Deletes repo caches created more than 7 days ago. |

A newer push to the same PR cancels that PR's older runs. In the Swift job a LoreCore failure doesn't stop the app tests: both suites always run, and the job fails if either did.

GitHub's macOS pool is sometimes short on capacity. A job that no runner picks up fails after ~15 minutes with "The job was not acquired by Runner of type hosted even after multiple attempts", having run no steps. That isn't your code: the retry workflow reruns it, or you can rerun it yourself with `gh run rerun <run-id> --failed`.

## What a PR skips

GitHub's macOS queue is the bottleneck, so a PR doesn't start a macOS job it can't affect. A cheap Linux job (`Detect changes` in Swift, `gate` in Screenshots) runs `.github/scripts/ci-changes.sh` on the PR's changed files and the macOS job runs only if it's needed:

| macOS job | Runs on a PR when it changes | Skipped when the PR changes only |
| --- | --- | --- |
| `LoreCore + app tests` (Swift) | anything else, e.g. `LoreApp/`, `LoreAppTests/`, `Packages/`, `LoreApp.xcodeproj/`, any new top-level path, or `swift.yml` | `docs/`, `.md` files, `supabase/`, `scripts/`, `.github/` (other than `swift.yml`), `.gitignore` |
| `Screenshots (standard + XL text)` | `LoreApp/**` (views, assets and the harness), `scripts/ci-screenshots.sh`, `screenshots.yml`, or the PR has the `screenshots` label | anything else |
| Sim tests (`sim-tests.yml`, once merged) | what Swift runs on (except `swift.yml`), plus `LoreAppUITests/`, `scripts/sim-tests.sh`, `scripts/sim-fixtures/`, `sim-tests.yml` | the same list as Swift |

- Only `pull_request` runs skip. Pushes to `main`, `workflow_dispatch` and schedules always get everything (`ci-changes.sh` answers true for any other event).
- "Changed files" means the PR's own diff against its merge base (the PR's Files tab), including the old path of a renamed file. What `main` picked up since the PR branched isn't counted: those changes were tested by their own push to `main`.
- When in doubt it runs: if the files list can't be read or is incomplete (over GitHub's 3000-file cap), everything runs; and the Swift job skips only on an explicit `app=false`, so it still runs if `Detect changes` fails.
- A skipped job still reports its check, as "skipped", which GitHub counts as passing. That's why the filtering is in jobs and not in a workflow-level `paths` filter: a required check whose workflow never starts stays "Expected" forever and blocks the merge. So these checks can safely be made required.
- The rules are tested by `.github/scripts/ci-changes-test.sh` (offline, under a second), which runs before every decision. Change a rule there and in `ci-changes.sh` together. To check a list of paths by hand: `printf '%s\n' LoreApp/X.swift docs/y.md | bash .github/scripts/ci-changes.sh classify`.
- Need a skipped job anyway? Screenshots: add the `screenshots` label. Swift: touch something it watches, or run the Bug sweep on your branch (`gh workflow run bug-sweep.yml --ref <branch>`).

## Noah's Mac runner

To get macOS jobs off GitHub's queue, one of two jobs can run on Noah's Mac, registered as a self-hosted runner with the labels `self-hosted`, `macOS`, `noah-mac`: Screenshots' `Screenshots (standard + XL text)` (the default) or Swift's `LoreCore + app tests`. Never both: the Mac is one runner and runs one job at a time, so with both on it a PR that changes `LoreApp/` would run its app tests and screenshots one after the other there, and every other PR's jobs would wait behind them. `Detect changes` and `gate` stay on Linux, and the Bug sweep stays on GitHub's `macos-latest`.

Two repository variables pick the runner. No push is needed to switch, and nothing is skipped either way:

| `USE_NOAH_MAC` | `USE_NOAH_MAC_SCREENSHOTS` | Screenshots runs on | App tests run on |
| --- | --- | --- | --- |
| `true` | unset, or anything but `false` | Noah's Mac | `macos-latest` |
| `true` | `false` | `macos-latest` | Noah's Mac |
| anything but `true` (or unset) | any | `macos-latest` | `macos-latest` |

```sh
gh variable set USE_NOAH_MAC --body true  -R LoreApplication/lore              # Mac on (Screenshots by default)
gh variable set USE_NOAH_MAC_SCREENSHOTS --body false -R LoreApplication/lore  # Mac takes app tests instead
gh variable set USE_NOAH_MAC_SCREENSHOTS --body true  -R LoreApplication/lore  # back to Screenshots
gh variable set USE_NOAH_MAC --body false -R LoreApplication/lore              # Mac off: both on macos-latest
gh variable list -R LoreApplication/lore                                        # see the current values
```

New runs pick up the change. A job already waiting for Noah's Mac keeps waiting: if the Mac is off or asleep, turn `USE_NOAH_MAC` off, cancel the run (`gh run cancel <run-id>`) and start a fresh one (push again, or `gh run rerun <run-id>` and check in the job log which runner it got). A job queued for a self-hosted runner that never comes online waits up to 24 hours; `timeout-minutes` only counts once it starts.

**The repo is public, so a job only goes to Noah's Mac when all of these are true:**

1. `USE_NOAH_MAC` is `true`,
2. `USE_NOAH_MAC_SCREENSHOTS` picks that job (see the table), and
3. the run isn't from a fork: for a `pull_request` run, the PR's head repo (`github.event.pull_request.head.repo.full_name`) must be `LoreApplication/lore` itself. Pushes to `main` and runs started by hand count as not from a fork.

A PR from a fork always runs on `macos-latest`, whatever the variables say. Anyone on GitHub can open one, and on a self-hosted runner its code would run on Noah's Mac. A PR from a branch in this repo needs write access, so only the team can send a job to the Mac. (Adding the `screenshots` label to a fork's PR still runs on `macos-latest`: the check looks at the PR's head repo, not at who added the label.)

The choice is one `runs-on` expression in each workflow. `screenshots.yml`:

```yaml
runs-on: ${{ fromJSON((vars.USE_NOAH_MAC == 'true' && vars.USE_NOAH_MAC_SCREENSHOTS != 'false' && (github.event_name != 'pull_request' || github.event.pull_request.head.repo.full_name == github.repository)) && '["self-hosted","macOS","noah-mac"]' || '"macos-latest"') }}
```

`swift.yml` is the same with `vars.USE_NOAH_MAC_SCREENSHOTS == 'false'`, so exactly one of the two can match.

**Both jobs stay read-only**, because they can land on a machine that isn't GitHub's: `permissions: contents: read`, no secrets, no token passed to any step, and checkout runs with `persist-credentials: false` so the token isn't left in `.git/config` on the Mac. Neither workflow uses secrets or has a `pull_request_target` trigger. Screenshots' Linux `gate` and `Screenshot harness tests` jobs stay read-only too. The Linux `Screenshot diff report` job is the one exception: it needs `pull-requests: write` to post a sticky comment, and it never runs on the Mac. `.github/scripts/ci-runner-test.sh` (run by Swift's `Detect changes` on every PR) checks all of this, the exact `runs-on` expressions, that no other workflow names the self-hosted runner, and the Screenshots clean-up below, so a later edit that breaks it turns the check red. Don't add secrets, write permissions on a Mac job, or a `pull_request_target` trigger to either workflow.

**Screenshots on a Mac that isn't wiped between jobs.** A GitHub runner is a fresh machine every time; Noah's Mac isn't. So the Screenshots job:

- Builds into a per-run folder under the runner's temp folder (`$RUNNER_TEMP/DerivedData-<run id>-<attempt>`), which GitHub empties at the start and end of every job, never into `~/Library/Developer/Xcode/DerivedData` or the checkout.
- Shoots on its own simulator, `Lore CI Shots iPhone`, never one of Noah's. `ci-screenshots.sh` reuses it by name, or creates it on the newest installed iOS runtime and a recent iPhone model if it's missing (or its runtime was removed).
- Erases that simulator before shooting (the harness keeps drafts between launches, and a cancelled run could leave the text size or status bar changed), and shuts it down and erases it again in a last step that runs even when the job fails or is cancelled.
- Prints the selected Xcode (`xcode-select -p`, `xcodebuild -version`) and the installed iOS runtimes, and stops with a clear error if there is none.
- Has a time limit (`timeout-minutes` in the workflow).

For Noah's Mac (setup, not part of this repo):

- Xcode, opened once so its first-launch setup is done and its licence accepted, and selected with `sudo xcode-select -s /Applications/Xcode.app` (or whichever Xcode should build; the job uses the selected one).
- An iOS simulator runtime for that Xcode (Xcode > Settings > Components, or `xcodebuild -downloadPlatform iOS`), and the iPhone 17, 16, 17 Pro, 16 Pro or 15 device type (any recent Xcode has them). The app tests also need at least one available iPhone simulator, which installing the runtime creates.
- `python3` (the one that comes with Xcode's command line tools is fine).
- About 5 GB free for a build and the simulator. The runner service must run in a logged-in session (the default `./svc.sh install` LaunchAgent does) so the simulator can boot; the Mac shouldn't sleep while it's on.
- Ideally the runner runs as its own macOS user, with no personal sign-ins or keys, since it runs this repo's branch code.
- In the repo's Settings > Actions > General, keep fork PR workflows needing approval for outside contributors (a second guard: fork PRs run on `macos-latest` anyway).
- The jobs build from scratch each time (the app tests' checkout removes the last run's `DerivedData` and `TestResults.xcresult`; Screenshots builds in the emptied temp folder), so a run isn't faster than on `macos-latest`; the gain is not waiting in GitHub's queue.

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

For a PR, prefer the lightweight diff report (contact sheets of changed screens only, plus `summary.md`):

```sh
scripts/fetch-pr-screenshots.sh <pr-number>
```

See [screenshot-harness.md](screenshot-harness.md). The Screenshots run also posts one sticky PR comment with the changed / unchanged / flagged counts.

The screens come from `ScreenshotHarness` in `LoreApp/LoreApp.swift` (launch argument `-LoreShotScreen <name>`; made-up data, no sign-in, no network). To add a screen, add a case there and add its name to `DEFAULT_SCREENS` in `scripts/ci-screenshots.sh`. Any name can end in `@2`, `@3`… to shoot the same screen scrolled down that many pages; pages needed only at XL text go in `XL_SCREENS`. To change the text sizes, set `SIZES` (simctl `content_size` names) in the workflow.

## Caching

The app has no remote Swift packages, so there is nothing worth caching: DerivedData is not cached (it was ~100 MB per entry and filled the repo's 10 GB cache limit, and Swift rebuilds most files after a fresh checkout anyway). If remote packages are added, the `Cache Swift packages` step caches them, keyed on `Package.resolved`. The weekly cleanup removes anything older than 7 days; to clear everything now: `gh workflow run cache-cleanup.yml -f max_age_days=0`.
