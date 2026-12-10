# Weekend bug bash plan (simulator)

A step-by-step pass over every screen and flow in the iOS simulator. Do it against the demo data,
which lives in an in-memory fake backend on the simulator. **Nothing in this plan touches the live
Supabase project.** Tools and accounts: [scripts/bugbash/README.md](../scripts/bugbash/README.md).

Written Dec 10, 2026 against `main` at a8ebf9e (#129). It also covers **PR #153 (log-X auto-save)**,
which is not merged yet: those steps are marked **[#153]**. Skip them unless the build includes it.

## How to run it

1. **Automated pass first** (about 6 minutes once built):
   `bash scripts/bugbash/run-bugbash-sim.sh` (`bash` because the script may not carry its exec bit).
   - It runs every harness flow, with screenshots, and writes `BugBash/report.md`.
   - Read the findings there before you start. Most of them are already filed below under
     [Known issues](#known-issues-found-while-preparing).
2. **Manual pass**: `bash scripts/bugbash/run-bugbash-sim.sh --manual 60` (signs in as casey).
   - Use `--as <account>` to start as someone else.
   - Use `--dark` and `--xl` for the dark mode and Dynamic Type passes.
   - Switch people with Settings → Log out, then log in as `<name>@example.com` / `bugbash1`.
3. Work through the flows below in order. Tick each `- [ ]` as it passes. For a failure, file a bug
   with the template at the end and a screenshot: in Simulator press Cmd-S, or run
   `xcrun simctl io booted screenshot <file>.png`.
4. Every run starts from the same seed, so a flow that changes data (block, delete account) can be
   redone by restarting the session.

### Demo accounts (password `bugbash1`, email `<name>@example.com`)

| Account | Set up as |
|---|---|
| casey | Main tester. 12 ranked nights (scores, Year in review and weekly recap unlocked). Follows maya, riley, dana. Blocked spammy. |
| maya | Mutual with casey. Tagged casey on "Maya's birthday crawl". Ranked her own copy of "Birthday at Lilia". Liked and commented on it. |
| riley | Mutual with casey. Liked and commented on casey's best night. Your Report and Block target. |
| sam | Follows casey; casey doesn't follow back. |
| jordan | Private. casey doesn't follow. |
| dana | Private. Requests from priya and sam are waiting. |
| priya | Asked to follow dana. |
| leo | Brand new: no nights, onboarding not done. |
| spammy | Blocked by casey. |

Invite codes for new sign-ups: `CASEY234`, `MAYA2345`, `LEOLEO23`.

### What the fake can't do (test these on a device against a test account instead)

- **No offline.** The fake answers even with the Mac offline. The offline checks in §16 are for a
  device or a TestFlight build. Here, they are covered only by the harness's injected failures.
- **Compare with friends:** the fake has no `compare_night` RPC (§6).
- **Private nights:** there is no app UI for them, and the fake doesn't model them (§11).
- **Badges:** there is no app UI (§13).
- **Not covered:** push notifications, contacts matching, real photo storage, and password reset
  emails.
- **Place search and the map** use Apple's servers. They work while the Mac is online. If search
  fails, type the place name and tap +.

## Coverage map

How each flow maps to the harness. #144 is Noah's side's draft PR "[Do not merge] Bug bash
harness"; its flows are in `LoreAppTests/BugBashFlowTests.swift`. "Demo" means
`LoreAppTests/BugBashDemoTests.swift`, added in this PR.

| # | Flow | Harness test | Gaps (manual only) |
|---|---|---|---|
| 1 | Sign up, log in, errors | #144 `test01SignUp` | Forgot password, invite link, unfinished sign-up message after relaunch |
| 2 | Onboarding | Demo `testDemoTour` (first screen only) | Stepping through, Skip, Find friends sheet |
| 3 | Log a night | #144 `test02LogNight` | Place search, photos, date picker. **[#153]** X, Discard, draft restore: **GAP** (not on base) |
| 4 | Ranking, reveal, re-rank | #144 `test02LogNight`, `test04Reveal`, `test03EditNight` (re-rank) | Undo, Skip, Too tough; re-rank from a long-press or a stop |
| 5 | Edit night | #144 `test03EditNight` | Add a stop (MapKit), the "Rank this stop" sheet, date change |
| 6 | Compare with friends | none | **GAP**: the fake has no `compare_night` |
| 7 | Friends: search, follow, requests, profiles, feed | #144 `test06Friends`, `test07Settings`; Demo `testDemoTour`, `testDemoWorldReadsBackThroughTheApp` | Decline, cancel a sent request, suggested row, likes and comments, invites |
| 8 | Tagging | #144 `test02LogNight`, `test03EditNight` | Tag picker search; blocked or private people in the picker |
| 9 | Report and block | #144 `test06Friends` | Report a night, block from the feed menu, the blocked side's view |
| 10 | Private account | #144 `test06Friends`, `test07Settings` | Switch on Profile vs Settings staying in sync |
| 11 | Private nights | none | **BLOCKED**: no app UI; DB only (`supabase/tests/private_nights_audit.sql`) |
| 12 | Share card | #144 `test04Reveal` (opens the editor only) | Layouts, theme, photos, Share, Save to this night, weekly recap and compare share |
| 13 | Badges and unlocks | Score unlock: #144 `test04Reveal`. Badge rules: LoreCore `BadgeCatalogTests` | **BLOCKED**: no badge screen in the app |
| 14 | Spots, Want to try, map, leaderboard, recaps, search | #144 `test05Spots` | Map, Friend leaderboard, Year in review, weekly recap, search |
| 15 | Settings, log out, delete account | #144 `test07Settings`, `test08DeleteAccount` | Appearance, Send feedback, Privacy/Terms links, Cancel at each delete step |
| 16 | Offline and failures | #144 `test01SignUp` (dropped connection), `test08DeleteAccount` (server error) | **GAP**: logging, feed and following offline (needs a device) |
| 17 | Dynamic Type XL | AX3 screenshots in every #144 flow and in `testDemoTour`, plus the `*XL*` layout unit tests | Every screen by hand at XL and AX3 |
| 18 | Dark mode | Demo `testDemoTour` (Feed and Profile) | Every other screen |

---

## 1. Sign up, log in, error states

**Harness:** #144 `test01SignUp`. It covers:
- an empty form, a bad code, a taken username, a short password, an email with a trailing space
- a connection dropped mid sign-up, then a retry
- a wrong password, and a good login

**Gaps:** forgot password, invite link, and the unfinished sign-up message.

**Start:** log out (Settings → Log out), or start a manual session and log out.

Steps:
1. On "Welcome back.", tap **Don't have an account? Sign up**.
2. Tap **Sign up** with every field empty.
3. Fill in Email `new1@example.com`, Invite code `NOPE2345`, Username `new1`, Password `bugbash1`, then tap **Sign up**.
4. Change the code to `MAYA2345` and the username to `maya`, then tap **Sign up**.
5. Change the username to `new1` and the password to `abc`, then tap **Sign up**.
6. Use password `bugbash1` and email `new1@example.com ` (trailing space, as QuickType adds one), then tap **Sign up**.
7. Fix the email, use invite code `maya2345` (lower case), then tap **Sign up**.
8. Log out. Log in with `casey@example.com` and password `wrongpass`.
9. Log in with `casey@example.com` / `bugbash1`.
10. Log out. Tap **Forgot password?**, enter `casey`, and tap **Send reset link**. Then enter `casey@example.com` and tap it again.

Edge cases:
- Each field's placeholder at XL text.
- Tap **Sign up** twice quickly.
- Paste an invite code with spaces around it.
- Phone (optional) left empty, then filled.
- An email in capitals.
- **Already have an account? Log in** keeps what you typed.

Expected:
- [ ] Step 2 says "An invite code is required to join." (no account made).
- [ ] Step 3 says "That invite code isn't valid. Ask a friend for theirs."
- [ ] Step 4 says "Username 'maya' is already taken." and no login is created.
- [ ] Step 5 explains the password is too short (not "Something went wrong."). See KI-3.
- [ ] Step 6 either trims the email and signs up, or says the email is the problem. See KI-4.
- [ ] Step 7 signs up. Onboarding opens. The new account already follows maya.
- [ ] Step 8 says the password is wrong (not "Something went wrong."). See KI-3.
- [ ] Step 9 opens the app as casey on the Feed.
- [ ] Step 10 says "Enter the email you signed up with." for `casey`. With the real address it says "If casey@example.com has a Lore account, we sent it a link…" and the button reads **Send again**.
- [ ] "Signing up…" and "Logging in…" show while busy, and the button can't be tapped twice.

## 2. Onboarding

**Harness:** Demo `testDemoTour` (screenshot `demo-tour-*-leo-onboarding.png`). **Gap:** everything after the first screen.

**Start:** `--as leo`, or log in as `leo@example.com`.

Steps:
1. Open the app as leo. Onboarding covers the screen.
2. Read "Your nights out, ranked". Tap **See how it works →**.
3. On "The morning after", tap back, then forward again. Tap **Bring your friends →**.
4. Tap **Find friends**. Search `may`, follow maya, then tap **Done**. (leo already follows casey,
   who invited leo.)
5. Tap **Go to your feed**.
6. Log out and back in as leo.
7. As a fresh sign-up (§1 step 7), tap **Skip** on the first screen.

Edge cases: rotate the simulator; use AX3 text (buttons stay on screen and the copy isn't clipped); background the app mid-onboarding.

Expected:
- [ ] Onboarding shows on leo's first launch only (it is stored per account on this phone).
- [ ] The example card on screen 1 says it's an example ("Example night — log yours to start your rankings.").
- [ ] **Skip** shows on screens 1–2 only, and back shows on screens 2–3.
- [ ] Following from the Find friends sheet sticks after **Done**.
- [ ] **Go to your feed** and **Skip** both end onboarding for good: it doesn't return after a relaunch.
- [ ] leo's Profile shows the Get started card ("Rank 10 nights — Then your scores show up", **Hide**) and empty stat tiles.

## 3. Log a night

**Harness:** #144 `test02LogNight`. It covers:
- three stops, an empty name (which gets an automatic title), ranking, the first reveal
- Who was there with a typed person, then a second named night with a tag
- a check that the ranking survives a relaunch

**Gaps:** place search (MapKit), photos, the date pill, and **[#153]** draft/X.

**Start:** casey. Tap the centre **+** ("Log a night").

Steps:
1. "New night out" opens. Check the "When" date pill (today), "Name the night (optional)" and "Stops".
2. Search `Lilia` and tap + on a result. Search `Bar Goto` and add it. Type `My friend's place`, pick a category and tap +.
3. Star Bar Goto. Change Lilia's time to 7:00 PM and the typed stop's time to 11:30 PM. Watch the list reorder.
4. Add a photo to one stop: drag an image into the simulator's Photos first.
5. Leave the name empty. Tap **Rank this night →**.
6. Rank it (see §4), then **Done** on the reveal. On "Who was there?", tap the Maya chip, type `Alex`, and tap **Save**.
7. **[#153]** Tap + again. Type a name and add one stop, then tap the X.
8. **[#153]** Tap **Keep editing**. Tap X again, then **Discard**.
9. **[#153]** Tap +, add a stop, and force-quit the app (stop the session, then start it again with `--manual`). Tap +.
10. **[#153]** On an empty "New night out", tap X.

Edge cases:
- the same place twice
- a stop after midnight (1:30 AM)
- a future date (it should be blocked)
- six photos on one stop
- **Rank this night →** while a photo is still loading (it should stay disabled)
- a very long name or emoji
- place search failing (it should say "Couldn't reach search. Type the name and tap +.")
- the bookmark on a search result (Save to Want to try)

Expected:
- [ ] **Rank this night →** is disabled with no stops.
- [ ] Stops stay in time order. The star and the times are kept.
- [ ] An empty name becomes "casey's <Weekday> night".
- [ ] After **Save**, the app lands on Profile → Nights. The new night is there, with Alex and @maya.
- [ ] Without #153, closing "New night out" with content **loses it without asking**. This is known; it is what #153 fixes. Note it, don't file it.
- [ ] **[#153]** X with content asks "Discard this night?" ("What you've entered for this night will be deleted.") with **Discard** and **Keep editing**.
- [ ] **[#153]** **Keep editing** keeps everything. **Discard** closes, and the next + opens empty.
- [ ] **[#153]** After a relaunch, + reopens the draft with "Picked up where you left off." under the title.
- [ ] **[#153]** X on an empty form closes at once, with no dialog.
- [ ] **[#153]** Log out with a draft, then log in as someone else: the draft is gone.

## 4. Ranking, reveal and re-rank

**Harness:**
- #144 `test02LogNight`: first night, gut takes, compares, the climb to #1, and the server order.
- #144 `test04Reveal`: the scored reveal matches the server and the Nights list.
- #144 `test03EditNight`: re-rank from Edit night.

**Gaps:** Undo, Skip and Too tough, and re-rank from a long-press or a stop.

**Start:** casey, during §3 step 6. For a first-ever night, use leo.

Steps:
1. Each stop asks "Your gut take?" (**Loved it / It was fine / Not great**). Then "Which was better?" compares it with casey's stops in the same category.
2. Tap **Undo** once mid-compare. Tap **Skip** on one compare, and **Too tough** on another.
3. The night then asks "Overall, how did it feel?", followed by compares against casey's nights.
4. On the reveal, read the "#N" and the score, plus the "#N of your 13 nights" line or "Your new best night, out of 13".
5. Tap **Done**. Open Profile → Nights logged and find the night.
6. Long-press another night and choose **Re-rank**. Pick a bucket, compare, and finish. Then do the same from a stop's re-rank control.
7. As leo, log a first night.

Edge cases:
- tap fast through compares
- background the app mid-ranking
- there is no close button once ranking starts; note whether that's acceptable
- re-rank, then close without picking ("Close to keep it where it is")

Expected:
- [ ] Compares only pair stops in the same category, and nights in the same bucket.
- [ ] **Undo** goes back one answer. **Skip** and **Too tough** move on without breaking the order.
- [ ] The reveal's #N and score match the night's place and score in Profile → Nights (casey has scores unlocked).
- [ ] Beating the #1 shows the climb card ("New", "Was #1").
- [ ] leo's first night says "Your first ranked night", and shows a band, not a number (scores are locked below 10 nights).
- [ ] Re-rank moves the night or stop, and the new order survives a relaunch.
- [ ] Closing re-rank without choosing leaves it where it was.

## 5. Edit night

**Harness:** #144 `test03EditNight`. It covers: fields filled in, renaming, a new person, highlight, removing a stop, Save, Cancel, and survival across a relaunch. **Gaps:** adding a stop, and changing the date.

**Start:** casey → Profile → Nights logged. Use the pencil on "Quiet Tuesday" (or long-press → **Edit**).

Steps:
1. Check that "What was the night?", "Who with? (optional)" and "When?" are filled in, and Ranking shows "#5 of 12 nights".
2. Rename the night. Change who it was with, star Dante, remove Via Carota, and tap **Save changes**.
3. Open it again, change the name, and tap **Cancel**.
4. Open "Birthday at Lilia". Check "Tagged on Lore" shows @maya.
5. Add a stop: search, or type a name and tap +. Then **Save changes**. Rank it in the "Rank this stop" sheet.
6. Clear the name entirely and tap **Save changes**.

Expected:
- [ ] Edits save, show on the card straight away, and survive a relaunch.
- [ ] **Cancel** keeps the night as it was.
- [ ] "Tagged on Lore" shows @maya. **Fails today, see KI-1.**
- [ ] A new stop opens "Rank this stop". Its only exit is ranking it, or "Remove this stop".
- [ ] An empty name is refused, or replaced with an automatic one. Note what happens.
- [ ] The search error reads the same here as in the add flow ("tap +").

## 6. Compare with friends

**Harness:** none. **GAP:** the fake has no `compare_night` RPC, so in the simulator this shows the
phone's copy or the error state. Run it fully on a device against two test accounts.

**Start:** casey. On the Feed, find "Maya's birthday crawl" (maya tagged casey).

Steps:
1. Tap **You were there. Rank it too →**. Ranking opens straight away, with an X and no "Who was there?" step. Rank it.
2. Back on the Feed card, tap **Compare your ranks →**.
3. Open casey's "Birthday at Lilia" recap, then tap **Compare with friends**. maya ranked her copy.
4. Tap **Share the comparison**.

Expected (on a device; in the simulator, note what shows):
- [ ] Rank it too saves casey's own copy, linked to maya's night.
- [ ] Compare shows "You" and maya, each with "#N" and their band, plus a verdict line ("You and Maya both loved it.").
- [ ] With no friend ranked yet: "No one else has ranked this night yet. When a friend you tagged ranks it, you'll see both ranks here."
- [ ] An error reads "Couldn't load the comparison. …", not a blank screen.
- [ ] **Share the comparison** only shows once a friend has ranked.

## 7. Friends: search, follow, requests, profiles, feed

**Harness:**
- #144 `test06Friends`: search, follow a public and a private account, accept, the feed, and unfollowing a private account with its confirmation.
- #144 `test07Settings`: going public lets waiting requests in.
- Demo `testDemoTour`: casey's feed, and dana's requests.

**Gaps:** Decline, cancelling a sent request, the suggested row, likes and comments, and invites.

**Start:** casey.

Steps:
1. On the Feed, check that maya's, riley's and dana's nights show. jordan's (private, not followed) and spammy's (blocked) must not.
2. Tap ♥ on "Riley's late show". Open its comments, type a comment, and tap **Send**. Delete it ("Delete this comment?" → **Delete comment**).
3. Open "Birthday at Lilia" (casey's own): two likes, plus comments from maya and riley.
4. Feed → **Find Friends**. Type `s`, then `sa`. Follow @sam.
5. Search `jor`. Tap **Follow** on @jordan; it changes to **Requested**. Open @jordan's profile.
6. Profile → **Follow requests** → "SENT BY YOU" → **Cancel** the jordan request.
7. Log out. Log in as **dana**. Go to Profile → **Follow requests**. **Accept** priya and **Decline** sam.
8. As dana, search `may` and open @maya's profile. dana doesn't follow maya (maya follows dana), so
   it says "Follow to see their nights." Tap **Follow**: maya is public, so her nights show at once.
9. Log in as casey. Unfollow @maya from her profile (public, so no confirmation). Follow her again.
10. Feed → **Invite friends to Lore**. Cancel the share sheet.

Edge cases:
- one-character search
- search with `_` or `%` (KI-5)
- following, then unfollowing at once
- the Suggested for you row
- a profile with no nights (as casey, follow @leo, then open @leo's profile)
- pull to refresh on the Feed

Expected:
- [ ] Feed: "Maya's birthday crawl", "Riley's late show" and "Dana at the opera" show. "Sam's karaoke marathon" shows only after step 4. "Jordan's secret supper" and spammy's night never show.
- [ ] Likes and comments save and show the right counts. Your own comment can be deleted.
- [ ] Search starts at 2 characters. One character shows nothing misleading (note what it says).
- [ ] Following a public account shows **Following** at once. A private one shows **Requested**, and its profile says "Request sent. Their nights show up here once they accept."
- [ ] Cancelling a sent request clears it from "SENT BY YOU" and from jordan's inbox.
- [ ] dana: Accept moves priya into followers. Decline removes sam's request without making a follow. "1 person is waiting on you" updates.
- [ ] Unfollowing a private account asks "Unfollow @x?" first. A public one doesn't.
- [ ] The invite message includes casey's code (`CASEY234`).

## 8. Tagging

**Harness:**
- #144 `test02LogNight`: the Maya chip and a typed person on Who was there, and the tag saved to the server.
- #144 `test03EditNight`: "Tagged on Lore".

**Gaps:** picker search, and blocked or private people in the picker.

**Start:** casey, during §3 step 6.

Steps:
1. On "Who was there?", tap a friend chip, then **Find a friend**. Search the people you follow, pick one, and tap **Save**.
2. Check the tag shows on the night in Profile → Nights and on the Feed for the tagged friend (log in as them).
3. Stop the session and start it again. Then log a night and tag maya; leave the session running. Restart the session once more. Look at the night in Profile → Nights and in Edit night.
4. Try to find spammy (blocked) and jordan (private, not followed) in the picker.
5. Tap **Skip** on Who was there.

Expected:
- [ ] Only people you follow can be tagged. Blocked people never appear.
- [ ] **Save** stays disabled until a tag or name is given. **Skip** finishes without either.
- [ ] Tags still show on your nights after a relaunch. **Fails today, see KI-1.**
- [ ] The tagged friend sees the night with "You were there. Rank it too →".
- [ ] Known: tags can't be added or removed after logging. Edit night shows them read-only. Don't file this.

## 9. Report and block

**Harness:** #144 `test06Friends`. It covers:
- reporting an account (Spam), then blocking from the report sheet
- the follows going both ways, and the feed and search
- the blocked side's follow attempt, and unblocking

**Gaps:** report a night, and block from the feed menu.

**Start:** casey.

Steps:
1. On "Riley's late show", tap **…** → **Report night** → Harassment. Add a note and tap **Send report**.
2. On the same card, tap **…** → **Block @riley** → **Block**.
3. Check the Feed, search `ril`, and casey's best night (riley's like and comment).
4. Open @riley's profile from the comments, or from a card opened before blocking.
5. Log in as riley: search `cas` and tap **Follow**.
6. Log in as casey. Go to Settings → **Blocked people**, and **Unblock** @riley and @spammy.

Expected:
- [ ] The report sends ("Report sent." / "The Lore team will take a look."). A second report of the same thing still says "Report sent.".
- [ ] Blocking removes the follows both ways. Riley's nights, likes, comments and tags vanish for casey, and casey's vanish for riley.
- [ ] riley's Follow fails with a plain message ("Couldn't follow that account." or "Unblock this account to follow it.").
- [ ] A blocked account's profile says it's blocked and offers Unblock. **Today it says "Couldn't load this profile." (KI-2).**
- [ ] Unblock empties the list ("You haven't blocked anyone. …") and doesn't follow anyone again ("Unblocking doesn't follow anyone again.").

## 10. Private account

**Harness:**
- #144 `test06Friends`: a private profile hides nights until you're accepted.
- #144 `test07Settings`: the switch on and off, waiting requests let in when going public, and the error when the server lacks the rules.

**Gap:** the Profile switch and the Settings switch staying in sync.

**Start:** casey.

Steps:
1. Go to Profile → **Private account**, and turn it on. Open Settings → Privacy and check it's on there too.
2. Log in as priya (public, doesn't follow casey). Search `cas`, then tap **Follow**. Open casey's profile.
3. Log in as casey. Turn Private account off.
4. Log in as priya and check casey's nights.

Expected:
- [ ] Both switches always agree. The footer changes to "New followers need your OK before they see your nights. People who already follow you still can."
- [ ] priya gets **Requested**. casey's profile shows "Request sent. Their nights show up here once they accept." and no nights.
- [ ] Turning private off lets priya in automatically. priya then sees casey's nights.
- [ ] People who already followed (maya, riley, sam, leo) keep seeing casey's nights while private.

## 11. Private nights ("Only me")

**Harness:** none. **BLOCKED:**
- The app has no Only me switch (no `visibility` anywhere in `LoreApp/`).
- The migration `20261209214700_private_nights.sql` is on main but not applied to the live database.
- The DB behaviour is covered by the pgTAP audit `supabase/tests/private_nights_audit.sql`. See [private-nights.md](private-nights.md).

- [ ] Confirm there's no way to make a night private in this build. That's expected; don't file it.
- [ ] Once the UI lands: retest with owner, follower, tagged friend and stranger, per the table in private-nights.md.

## 12. Share card

**Harness:** #144 `test04Reveal`. It opens the card editor from the reveal. **Gaps:** everything in the editor.

**Start:** casey.

Steps:
1. Reveal → **Share the card** (log a night first, or use Nights → long-press → **Share**).
2. In "Share card", add photos ("N of 4") from "From this night" and "From your library". Try a fifth.
3. Switch Theme **Light / Dark**.
4. Tap **Share**. The iOS share sheet opens; choose Save Image.
5. From a recap (Profile → Nights → open "Birthday at Lilia" → **Share this night**), tap **Save to this night**.
6. Nights → the "YOUR WEEK … See your recap →" banner → "Your week" → **Share**, then **Not now**.
7. Feed → the share icon on a friend's card.

Expected:
- [ ] The preview updates for photos and theme. A fifth photo says "The card holds 4 photos. Take one off first."
- [ ] Library photos say they only go on the card, and they aren't added to the night.
- [ ] The share sheet gets the rendered image. Save Image asks for add-only Photos access.
- [ ] **Save to this night** shows only for your own night, and confirms "Saved to your night."
- [ ] With scores locked (leo, under 10 nights), no card or recap shows a numeric score. Check the Night recap in particular.
- [ ] The weekly recap card shows casey's nights from the last 7 days.

## 13. Badges and unlocks

**Harness:**
- Score unlock: #144 `test04Reveal` (10 ranked nights unlock scores).
- Badge tiers: LoreCore `BadgeCatalogTests` (`swift test --package-path Packages/LoreCore`).

**BLOCKED:** there is no badge screen in the app. The server badges in `20261209180000_server_badges.sql` have no UI yet ([server-badges.md](server-badges.md)).

Expected:
- [ ] casey (12 nights): scores show on Nights, the reveal and Spots.
- [ ] leo (0 nights): the Nights list says "Rank N more nights to unlock scores". Pills show band names, and the Avg night tile shows "—".
- [ ] Profile → **Friend leaderboard** shows for casey, who follows 3. It's hidden for leo.
- [ ] Profile → "<year> in review" shows for casey (12 nights in 2026), and not for leo.
- [ ] No badge UI anywhere. That's expected; don't file it.

## 14. Spots, Want to try, map, leaderboard, recaps, search

**Harness:**
- #144 `test05Spots`: Spots by category, ranked order, saving to Want to try, and spot detail.

**Gaps:** map, leaderboard, Year in review, weekly recap and search.

**Start:** casey → Profile.

Steps:
1. Tap **Spots ranked**. Check the categories and the order. Bookmark one spot and open another.
2. Tap **Want to try**. "Dhamaka" (with a note) and "Bemelmans Bar" are listed. Add a place, edit a note, remove one, and mark one done.
3. Tap **Map of places**. Switch between Mine and Friends, and tap a pin.
4. Open **Friend leaderboard**. Switch between "Nights logged" and "Avg night". Tap **Find more friends**.
5. Open "2026 in review", then **Done**.
6. Nights → magnifier → search `lilia`, `maya` and `zzz`.

Expected:
- [ ] Spots match the ranking ("Lilia" above "Joe's Shanghai" under Dinner).
- [ ] Want to try saves, edits and removes, and **Save** on a Feed card turns to **Saved**.
- [ ] The map shows pins only for stops with coordinates. The demo stops have none, so expect few or no pins. Note what the empty state says.
- [ ] Search finds nights, people and places, and "No matches for …" for zzz.

## 15. Settings, log out, delete account

**Harness:**
- #144 `test07Settings`: email shown, private switch, blocked list, Edit profile save, log out with its confirmation.
- #144 `test08DeleteAccount`: Delete stays disabled until the username is typed; a server error keeps everything; a successful delete signs out and wipes the server; the email can sign up again.

**Gaps:** Appearance, Send feedback, the Privacy/Terms links, Cancel at each delete step, and Edit profile Cancel.

**Start:** casey → Profile → gear.

Steps:
1. Check each row: **Edit profile**, Email, Display → **Appearance**, Privacy → **Private account**, **Blocked people**, Notifications, **Send feedback**, **Privacy Policy**, **Terms of Service**, Version.
2. Set Appearance to **Dark**, then **Light**, then **Match system**. With Match system, toggle the simulator's appearance (Features → Toggle Appearance, or Shift-Cmd-A).
3. **Edit profile**: change the Display name and Bio, add a taste tag, then **Save profile**. Open it again, change something, and tap **Cancel**.
4. **Log out** → "Log out of Lore?" → **Cancel**. Then **Log out** → **Log out**.
5. Log in as leo → Settings → **Delete account**. Step 1, "This is permanent", lists what goes. Tap **Cancel**.
6. Go through **Continue →** to "Last check". Type `@Leo ` (with the at sign, capital and space), and tap **Delete my account**.
7. Try to log in as leo again.

Expected:
- [ ] Appearance applies at once, to every screen and sheet, and persists after a relaunch.
- [ ] "Username can't be changed." shows in Edit profile.
- [ ] Edit profile **Cancel** leaves the profile as it was. Check Profile after cancelling.
- [ ] Log out asks first, then returns to "Welcome back.".
- [ ] Delete is disabled until the username matches. It ignores case, spaces and a leading @.
- [ ] "Deleting…" with "Keep Lore open until it's done." shows, then the login screen. Logging in as leo fails.
- [ ] casey no longer sees leo anywhere.

## 16. Offline and failures

**Harness:**
- #144 `test01SignUp`: the connection drops right after the login is created, then a retry.
- #144 `test08DeleteAccount`: the file listing fails once.

**GAP:** the fake always answers, so there is no offline in the simulator session. Run this section on a device, or in a TestFlight build against a test account, with Airplane mode.

Steps:
1. Launch offline.
2. Log a night offline. Relaunch online.
3. Edit a night offline.
4. Follow someone, like a night and comment, all offline.
5. Add a stop photo offline, then go online.
6. Delete account offline.

Expected:
- [ ] Launch offline shows "Couldn't load your nights: …". It retries on returning to the app.
- [ ] Logging offline shows "Your night didn't save to the server: …". **Check whether the night survives a relaunch.** The code says it doesn't retry; if it is gone, file it as data loss.
- [ ] Editing offline shows "Your changes didn't save to the server: …".
- [ ] Follow says "No connection. Try again." on a profile. Like and comment say "Couldn't save your like. Try again." and "Couldn't send your comment. Try again.".
- [ ] Photos show "N photos didn't upload" with **Retry** and **Discard**.
- [ ] Delete account offline says "No connection. Nothing was deleted. Try again."
- [ ] Nothing is duplicated after coming back online.

## 17. Dynamic Type XL

**Harness:**
- Every #144 flow writes `-ax3` screenshots (accessibility size 3).
- `testDemoTour` adds AX3 shots of Feed, Profile, dana's requests and leo's onboarding.
- The layout unit tests run in the normal suite: `DynamicTypeLayoutTests`, `LogAndRankXLTests`, `CompareLayoutXLTests`, `SettingsRowLabelXLTests`, `ShareEditorXLTests`, `WeeklyRecapCardXLTests`, `XLPolishTests`, and others.

**Start:** `run-bugbash-sim.sh --manual 60 --xl` (accessibility XL). Repeat key screens at the largest
size: Settings → Accessibility → Display & Text Size → Larger Text, or Xcode's Environment Overrides.

Go through §1–§15 again quickly, looking only at layout:
- [ ] No clipped or overlapping text. Buttons stay reachable; action buttons scroll with the content.
- [ ] "New night out": the date pill moves to its own row.
- [ ] Ranking: the triage hint moves below the options, and compare cards stack one per row.
- [ ] The reveal climb card stacks.
- [ ] Night recap text scales. It uses fixed-size fonts in places, so check it.
- [ ] Login fields: placeholders are readable, and the email placeholder doesn't break mid-word.
- [ ] Tab bar and + button stay usable.

## 18. Dark mode

**Harness:** Demo `testDemoTour` (Feed and Profile in dark: `demo-tour-*-dark.png`). Everything else is light only.

**Start:** `run-bugbash-sim.sh --manual 60 --dark`. Or Settings → Appearance → Dark.

Go through §1–§15 again quickly, looking only at colour:
- [ ] No black-on-black or white-on-white text, and no invisible icons, dividers or placeholders.
- [ ] Sheets, alerts and the share sheet follow the app's choice.
- [ ] The share card's own Light/Dark theme is independent of the app's.
- [ ] The login screen follows Appearance too.

---

## Known issues found while preparing

These came out of the harness runs and code checks on Dec 10. File them once; don't re-file. Each
has a screenshot in `BugBash/` from a harness run.

| Id | Issue | Severity | Where |
|---|---|---|---|
| KI-1 | Friends tagged on your own nights disappear after a relaunch (Nights list and Edit night "Tagged on Lore") | Medium | §5, §8 |
| KI-2 | A blocked account's profile says "Couldn't load this profile." with Try again | Low | §9 |
| KI-3 | Supabase Auth errors show "Something went wrong." (short password, wrong password). Already expected in testflight-qa-checklist.md item 02 | Medium | §1 |
| KI-4 | Sign-up and log-in don't trim the email: a trailing space (QuickType adds one) fails with "Something went wrong." | Medium | §1 |
| KI-5 | Username search treats `_` and `%` as wildcards | Low | §7 |

KI-3 and KI-4 rest on the fake's model of Supabase Auth's error body (`msg`, which
`SupabaseAPI.swift` itself documents next to `SBAuthErrorCode`). Confirm them once against a real
test project before fixing. Full write-ups are in the queue job's summary.

## Bug report template

```
Title:
Flow / section of this plan:
Build (commit) / simulator model and iOS:
Demo account (username only):
Appearance / text size:
Steps to reproduce:
Expected:
Actual:
Severity (blocker / high / medium / low):
Screenshot:
Notes:
```
