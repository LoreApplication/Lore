# Repo sweep, current main (a8ebf9e), Thu Dec 10 2026, 5:50 PM ET

Read-only. Nothing was merged, deleted or closed. Security review skipped (Ben's side is running the audit). Docs-only PR, so CI skips it by design.

CI = `build-and-test` result on the PR's current head. "Behind" = commits on main that the head does not contain yet, so a fresh run is needed before merge.

## 1. Open PRs (26)

| PR | What it does | State | Recommendation |
|---|---|---|---|
| 157 | Records the live night-cards storage lockdown (H1) as a migration file | green, contains main | Merge (SQL file only, already live) |
| 156 | Bug-bash prep (Ben, draft, empty so far) | draft | Defer until Ben's job fills it |
| 155 | Docs: cost and token use | docs, no CI | Merge after Noah's side's numbers are in |
| 154 | Cleanup from the UI-merges review (dead stop-tag code, Get started count, duplicates) | green, behind 2 | Merge after fresh run |
| 153 | Log screen: auto-save draft and discard confirm (Ben, draft) | draft, last run cancelled | Defer; Ben's job is fixing it up |
| 152 | Saving a new night waits behind re-ranks and edits (BB-5) | green, behind 4 | Merge in queue (code only; touches SupabaseAPI so fresh run) |
| 151 | Wait for nights to load before ranking (BB-6) | green, behind 4 | Hold for Ben's screenshot OK, then merge |
| 150 | Log out clears visit tracker, unsent photos, compare cache (BB-7, BB-8) | green, behind 4 | Merge in queue |
| 149 | Login: whole email visible at large text | green, behind 4 | Hold for Ben's screenshot OK |
| 148 | Friend search escapes wildcards; blocked profiles show Unblock (BB-4) | green, contains main | Merge now (Ben OK'd) |
| 146 | Auth errors as plain sentences (BB-2) | green, contains main | Merge now (Ben OK'd) |
| 145 | Compare: private copies as an anonymous row, nudge to share | had a merge conflict in `supabase/tests/compare_night_tagged.sql` (clash with #129's version on main); main merged in, 47-check test kept, fresh run pending | Merge after a green run on current main; its SQL waits for an app build |
| 144 | Bug-bash harness (draft, do not merge) | draft, green | Keep open as a tool |
| 141 | UI preview renderer (draft, do not merge) | draft | Keep open as a tool |
| 140 | Share card shows the year | green, behind 13 | Merge in queue (needs fresh run) |
| 131 | Profile: earned badges | green, behind 3 | Merge in queue |
| 126 | First five minutes: empty states | green, behind 3 | Merge in queue |
| 124 | Onboarding in one screen | green, behind 3 | Merge in queue |
| 123 | "Log last night?" reminder | green, behind 3 | Merge in queue |
| 119 | Offline sync (Ben) | conflicts, behind 29, last run cancelled | Rebuild (Ben's side is doing it as ben/offline-sync-rebuild); #119 stays open until that rebuild is finished |
| 116 | Edge fixes 2: stored dates, rank column, chip names | green, behind 2 | Hold for Ben's screenshot OK |
| 102 | Direct tests for the score formula | green, behind 2 | Merge after the queue |
| 97 | Launch copy drafts | docs, no CI | Defer merge until placeholders are decided |
| 96 | DB drafts (private nights superseded by #132) | draft, 52 behind | Defer; redo remaining SQL post-launch against #132 |
| 91 | App Store assets (draft, 2,843 files, carries `.dd/` build cache) | draft, 68 behind | Defer; redo from main after UI freeze, keep demo-mode commit |
| 71 | public_profiles hides accounts that blocked you (SQL only) | green | Needs Ben's OK, then Code Bot applies |

## 2. Branches (list only; Ben decides)

170 branches. 111 belong to merged PRs and could be deleted (all squash-merged; GitHub's "delete branch on merge" setting is probably off). Closed unmerged (8): claude/ui-preview-all, claude/ui-screens, ben/profile-stats, ben/edit-night-rank, ben/privacy, ben/screenshots, fix-bad-features, fix-stop-sync. No PR (23): claude/journey-audit; `gh-pages` (keep, serves the invite page); 21 `preview-screens/<run id>` branches (screenshot artifacts, deletable except the newest). Do not delete branches of open PRs.

## 3. Code

- No TODO, FIXME or placeholder text that ships to users. Remaining "placeholder" hits are the placeholder text of input fields.
- The pink "screen edge" overlay is not in the app on main; it exists only in the #141 preview tool.
- Dead code: `NightTagsField` (FriendTagging.swift) has no users; #154 removes it with the other stop-tag leftovers.
- Debug leftovers: three `print(` calls, all inside `#if DEBUG` (ErrorReporter x2, PushNotifications.swift:115). Nothing to fix.
- Duplicate logic: `Theme.fieldBody` duplicate and three identical `ScreenWithActions` tests are in #154.
- Not checked in depth: unused functions inside files and unused image assets beyond a quick scan (only AccentColor/AppIcon matched, both used by the system).

## 4. Tests and CI

- One workflow, `.github/workflows/swift.yml`, one job (`build-and-test`). No broken or unused workflows. It reports one check, not separate `build` and `test` checks.
- One skip: `BadgeCatalogTests` uses `XCTSkip` when the migration file isn't reachable from the test run (could silently skip in CI; worth asserting the path instead).
- Flaky: many PR runs end `cancelled` for lack of a macOS runner (#119, #153, #91 at present); they need re-runs, not fixes.
- Counts on main per last runs: 245 LoreCore, 337 to 355 app tests.
- Coverage gaps by core flow: sign-up (good, #147 added an offline suite), log a night (draft/restore only in #153), rank (strong, LoreCore engine plus perf tests), compare (pgTAP 32 + 47 checks, thin app-side tests), friends (follow/block mostly via pgTAP; few app tests for follow-request flow).
- Docs-only PRs get no check at all (by design); the PR rule "Tests: N passed" can't apply to them.

## 5. Database

- On main, not live: `rotate_short_invite_codes` (Ben said it is already live under another name; the live migration list has no entry with that name, so worth a one-line confirmation).
- Live, not on main: `storage_lockdown_night_cards` (file is in PR #157) and `storage_night_cards_private` (no file anywhere yet; needs adding to #157 or a new PR).
- Pending after #145 merges: `20261210150000_compare_night_private_anon.sql`, waits for an app build.
- #71's SQL is not applied.

## 6. Docs and config

- README matches the App Store text; `docs/app-store.md` no longer mentions date night as positioning.
- Handoff docs (`docs/handoff-rls.md`, `handoff-stop-photos.md`, `handoff-want-to-try.md`) are from Dec 8 to 9 and describe finished work; candidates to archive or delete.
- `supabase/seed/README.md` and perf scripts are fine. Edge function `push-notify` waits on Noah's Apple key and secrets.
- No third-party Swift package dependencies (LoreCore is local only), so nothing to update. Repo secret `LORE_TOUR_INVITE_CODE` (empty) was only for #33, now closed, so it can go.
- Not checked: GitHub Actions versions beyond `actions/checkout@v4` and `actions/cache@v4` (current majors).

## Decisions needed from Ben (recommended option first)

1. Delete the 111 merged-PR branches and 8 closed-PR branches, and turn on "delete branch on merge"? Recommend yes (keep gh-pages).
2. Delete old `preview-screens/*` branches except the newest? Recommend yes.
3. Add `storage_night_cards_private` as a migration file to #157, then merge #157? Recommend yes.
4. Confirm `rotate_short_invite_codes` is live (and under which version)? Recommend a quick check.
5. Archive the three handoff docs? Recommend delete (history keeps them).
6. Replace `XCTSkip` in BadgeCatalogTests with a hard assertion? Recommend yes.
7. Turn on required checks for `build-and-test` on main? Recommend yes once the queue clears.
