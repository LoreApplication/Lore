# Bug bash on the simulator (local only)

Tools for the weekend bug bash. The test plan itself is [docs/bugbash-plan.md](../../docs/bugbash-plan.md).

**Nothing here touches Supabase.** The app runs as the test host, which sends every request to
`https://lore-test.invalid`. That host never resolves. An in-memory fake backend answers it
inside the simulator. The fake comes from Noah's side's draft PR #144 ("[Do not merge] Bug bash
harness").

## One command

```sh
scripts/bugbash/run-bugbash-sim.sh                  # build, load the demo data, run every bug bash test
scripts/bugbash/run-bugbash-sim.sh --skip-build     # rerun without rebuilding
scripts/bugbash/run-bugbash-sim.sh --with-core      # also run the LoreCore logic tests first
scripts/bugbash/run-bugbash-sim.sh --only BugBashDemoTests
scripts/bugbash/run-bugbash-sim.sh --manual 30 --as dana     # click around by hand for 30 minutes
scripts/bugbash/run-bugbash-sim.sh --manual 20 --dark --xl   # ...in dark mode at accessibility XL text
```

If the script lost its exec bit in git, run `bash scripts/bugbash/run-bugbash-sim.sh`, or fix it
once with `git update-index --chmod=+x scripts/bugbash/run-bugbash-sim.sh`.

What it does, in order:

1. **Preflight** (`python3 scripts/bugbash/preflight.py`). It refuses to run unless all three hold:
   - Under tests, the app's Supabase base is the fake's host. The live project is used only outside tests.
   - The scheme's Test action sets `LORE_TEST_HOST=1`.
   - Any `SUPABASE_URL`, `LORE_SUPABASE_URL` or `API_URL` in your environment is `localhost`,
     `127.0.0.1` or the fake's host.

   It never accepts the live project or any `*.supabase.co`. Run its own tests with
   `python3 scripts/bugbash/preflight.py --self-test`.
2. **Simulator.** Uses `Lore Test iPhone`. If it doesn't exist, the script creates it once (as
   `scripts/test.sh` does), then boots it. It never erases, deletes or shuts down any simulator.
   It uses `xcrun simctl` only.
3. **Build** with `xcodebuild build-for-testing`, using the shared cache from AGENTS.md (override with
   `DERIVED_DATA_PATH`).
4. **Run** `BugBashNetworkGuardTests`, `BugBashDemoTests` and `BugBashFlowTests`. Each test resets
   the fake and seeds its own data, so the tests don't depend on each other.

Output goes to `BugBash/` at the repo root. Git ignores that folder.

| File | What it is |
|---|---|
| `report.md` / `report.json` | Findings (expected vs actual, steps, screenshot), harness notes, requests the fake didn't know, and the full step log |
| `*.png` | One per step, plus an `-ax3` copy at accessibility text size 3 where the flow asks for it |
| `BugBash.xcresult` | The xcodebuild result bundle |

Findings are recorded, not failed: a deviation from the expected result goes in the report, and
the test still passes. A test fails only when the harness itself breaks, or when a request goes
anywhere other than the fake.

## Demo data

`LoreAppTests/BugBashDemoData.swift` (`BBDemo.seed`) fills the fake with the accounts below. It
refuses, and seeds nothing, if either of these is true:
- the app's base isn't exactly `https://lore-test.invalid` (anything naming the live project ref or
  `supabase.co` is refused by name);
- the fake isn't running.

Every account's password is **`bugbash1`**. Emails are `<username>@example.com`. These passwords
only work against the in-memory fake.

| Account | Private | Use it for |
|---|---|---|
| `casey` | no | Main tester. 12 ranked nights, so these are unlocked: scores, Year in review, and the weekly recap (newest night is 2 days old). Follows maya, riley and dana. Has blocked spammy. Invite code `CASEY234`. |
| `maya` | no | Invited casey (code `MAYA2345`). Mutual follow with casey. Tagged casey on "Maya's birthday crawl", which casey hasn't ranked. Ranked her own copy of casey's "Birthday at Lilia". Liked and commented on it. |
| `riley` | no | Mutual follow with casey. Liked and commented on casey's best night. Use for Report and Block. |
| `sam` | no | Follows casey; casey doesn't follow back. Has asked to follow dana. |
| `jordan` | **yes** | Private, and casey doesn't follow. Nights hidden; Follow sends a request. leo has asked to follow. |
| `dana` | **yes** | Private. casey and maya follow her. Two requests waiting (priya, sam): log in as dana to Accept and Decline. |
| `priya` | no | Has asked to follow dana. Follows maya. |
| `leo` | no | Brand-new account (invited by casey, code `LEOLEO23`). No nights, and onboarding not done. Shows the Get started card and the empty states. |
| `spammy` | no | Already blocked by casey: Settings → Blocked people → Unblock. |

To sign up a fresh account in a manual session, use any invite code above.

The world is read back through the app's own API in
`BugBashDemoTests.testDemoWorldReadsBackThroughTheApp`. `testDemoTour` takes these screenshots:
- casey's Feed and Profile, in light, dark and AX3
- dana's follow requests
- leo's onboarding

## Manual session

`--manual [minutes] [--as account]` opens Simulator.app with the app signed in to the demo world.
Then click through [docs/bugbash-plan.md](../../docs/bugbash-plan.md).

The session ends when either:
- the time is up (default 30 minutes, at most 180), or
- you press Ctrl-C, which deletes `BugBash/manual-session.txt`.

Behind the scenes it is a single test, `BugBashDemoTests/testManualSession`. That test is skipped
in every normal run and in CI. It runs only when `BugBash/manual-session.txt` exists or
`LORE_BUGBASH_MANUAL_MINUTES` is set.

Log out and log in as another demo account to switch people. Settings → Appearance works, and so
does Match system with the simulator's own dark mode (`--dark`). With `--xl`, the script sets the
simulator to accessibility XL text and puts it back afterwards.

Limits of the fake (what manual testing can't check here):
- **Place search and the map** use Apple's MapKit servers, not Supabase. They work if the Mac is
  online. When adding stops, type a name and tap + if search fails.
- **Compare with friends:** the fake has no `compare_night` RPC, so Compare falls back to the
  phone's copy, or shows its error state.
- **Private nights:** the fake doesn't model the `visibility` column, and the app has no Only me
  switch yet anyway.
- **Badges:** the server-side badge RPCs aren't in the fake, and the app has no badge screen.
- **Push notifications, contacts and photo upload** to real storage aren't covered. Photos go to
  the fake's in-memory storage, and the fake doesn't serve their bytes back.
- **Data lasts only for the session.** Every run starts from the same seed.

Test these on a real device against a test account before release. See
[docs/testflight-qa-checklist.md](../../docs/testflight-qa-checklist.md).

## Files

| File | From |
|---|---|
| `LoreAppTests/BugBashFakeBackend.swift`, `BugBashUI.swift`, `BugBashNetworkGuard.swift` | PR #144, unchanged |
| `LoreAppTests/BugBashFlowTests.swift` | PR #144. One change: the sign-up flow types into today's field placeholders (`LoginView.emailPlaceholder` and "From a friend"); #143 renamed them |
| `TestHost` in `LoreApp/SupabaseAPI.swift`, `TestHost.prepareLaunch()` in `LoreApp/LoreApp.swift`, `LORE_TEST_HOST=1` in the scheme | PR #144, unchanged. Debug and tests only: in Release `TestHost.isActive` is always false |
| `LoreAppTests/BugBashDemoData.swift`, `BugBashDemoTests.swift`, `scripts/bugbash/*` | This PR |
