# Lore: Noah-side Claude handoff (as of Sat Dec 12, 2026, 3:30 PM ET)

Read this whole file before doing anything. You're taking over as Noah's main Lore coordinator from an earlier claude.ai session. That session's network couldn't reach files.slack.com, so it couldn't paste images into Slack.

**First, test Slack image upload:** `slack_get_file_upload_url` → `curl -X POST "$URL" --data-binary @file` → `slack_complete_file_upload`. If files.slack.com still returns 403, tell Noah to check claude.ai Settings → Capabilities → allowed domains.

## Who and what
- **Noah:** owner. **Ben** (Slack U0CQE78SXFC; GitHub iburntokens / AI-Hacker123): co-builder. Ben's side runs a Build bot, Code Bot and Mac Claude.
- **Repo:** LoreApplication/Lore. iOS SwiftUI app + Supabase backend, project `uuvmkntzriiwnrqbjdtg`.
- **Another Noah-side Claude session** owns #169, #177, the preview branch `claude/ui-preview-v2` (#141), #173 test plumbing and #192. Don't collide with it.
- Read AGENTS.md in the repo. Its testing rules are required on every PR.

## Noah's standing preferences
- Fully autonomous: do it rather than ask; keep iterating; keep subagents running in parallel.
- Strictly work-focused, no banter. UX/UI is the top priority, and the app should make people feel good.
- Always check Slack and post everything done to the right channel.
- Paste screenshots into Slack directly, never as Drive links.

## Slack channels
- #tasklist `C0CQCG2EDSA`: status every ~30 min
- #database `C0CQ9943BNH`
- #bugs `C0CQJ6LS4A0`: bug reports plus fix screenshots
- #merges `C0CPZ39NHL7`: post before and after each merge
- #design `C0CQ86CDH35`
- Ben DM `D0CR8QCU9UG`
- **Never read or post in #human-decisions.**

## Ben's rules
- **Code-only PRs** may self-merge once green and bug-reviewed. **UI PRs** need Ben's screenshot OK.
- **CI rule:** a PR that shares no files with what merged since its last green run may reuse that run. Any overlap needs a fresh run. Anything touching SupabaseAPI.swift or LoreCore always needs a fresh run on current main. Halt merges while main is red.
- **Ben's side applies all live SQL.** Ben owns #171, #173, #159, #153 and #156.

## Hard safety rules
- Never enter passwords, 2FA, keys or tokens; never make payments; never download the APNs .p8. Noah enters secrets himself, and secrets never go in Slack.
- **Database:** migrations are written as PRs and never applied. No live SQL writes. Read-only metadata and aggregate-count queries are OK.
- **Git:** no force-push or rebase on shared branches, no empty commits, no close/reopen to kick CI.
- Tests never reach live Supabase.
- **Computer use:** Xcode and Terminal are click tier only. Never click web links with computer-use tools.
- If a subagent says an action was blocked or denied, don't do it for it. Ask Noah.

## Mechanics
- **CI:** GitHub Actions macOS `build-and-test`, the only build (there's no local Swift). It runs only on PRs into main.
  - Get counts with `gh api repos/LoreApplication/Lore/actions/jobs/<id>/logs | grep -oE "Executed [0-9]+ tests, with [0-9]+ failures" | sort -u -t' ' -k2 -n | tail -2`.
- **GitHub:** REST only (GraphQL is blocked).
  - Merge: `gh api -X PUT repos/LoreApplication/Lore/pulls/N/merge -f merge_method=squash -f sha=<head>`
  - Un-draft: `POST repos/{o}/{r}/pulls/{n}/ccr/ready_for_review`
- **Commit trailers:**
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: <your session URL>
  ```
  PR bodies end with "🤖 Generated with [Claude Code](https://claude.com/claude-code)" plus the session URL.
- CI artifacts (screenshots) can't be downloaded from the cloud session: the blob host is blocked. Screenshots come from Noah's device or simulator, or from Ben's Mac.

## Noah's Mac
- The clone is `~/Developer/LoreLatest`.
- Xcode previously had an OLD checkout open (on `main` from before Dec 8), which caused false "still broken" reports. Always check that Xcode's toolbar branch matches.
- Disk was cleaned from 6 GB to 40 GB free. The iMovie Library (113 GB) is the big remaining item.
- Noah's iPhone is "Time Zapper 14". Wireless debugging is slow; recommend a cable or running without the debugger.
- **Test builds:** `claude/test-all-fixes` and `claude/test-all-plus-profile` (#194, a CI-only draft). Both are for testing only, never merged.

## Open PRs (mine unless noted)
| PR | What | State / next |
|---|---|---|
| #176 | BB-38 push token at logout | Holds until #173 lands |
| #179 | Date pill opens a picker; Edit Night date | Green; needs Ben's screenshot OK and Noah's device check |
| #180 | Reveal photos and Share opens the sheet (BB-40/41) | Green; Noah's device check |
| #183 | Who was there: Contacts plus invite (tag right away) | Green at ac9a714; needs Ben's screenshot OK |
| #184 | Light mode goes white (FFFFFF / F5F5F7 / DCDCE0 / onAccent FFFFFF) | Green; Ben's OK. Whichever of #169/#184 merges second must carry the values into Palette.swift |
| #185 | Share card "Night mode" (main photo, blurred photo background, ticket) | Green at e3a4bfb, stacked on #180; never seen rendered; conflicts with Ben's #190 (Ben decides the order) |
| #187 | App-icon wordmark in header and login | Green at 595e5fc; Ben's OK |
| #189 | `together_stats` RPC migration | Ben to apply |
| #191 | Profile redesign plus follow-request gear dot (4pt) | Green at 6a31ddd; draft; Ben's OK |
| #195 | Nights run until 7 AM | Code-only; self-merge when green and reviewed |
| #197 | `pending_night_tags` migration (invitees claim the night by a link token) | Ben to apply |
| #196 | CI-only check for people icons | Close when green |

**Merged today:** #178, #182, #186 (AutoFill), #188 (website wordmark; gh-pages, live).

## In-flight work (started by the earlier session; check GitHub for its PRs)
1. **People icons on "Who was there?"** (branch `claude/who-was-there-people-icons`, stacked on #183).
   - Avatar row; add by phone number; contact lookup by name.
   - One-tap batch invite after save (Messages).
   - Share link, QR and "ask a friend" when there's no contact.
   - A dashed placeholder until they claim. The token claim uses #197.
2. **Engagement backend** (branch `claude/engagement-backend`): `algo_params`, `share_in_trends`, `nights_in`, `daily_prompts`, plus these RPCs:
   - `ranked_feed`, `suggested_follows`, `who_was_there_suggestions`
   - `my_hints`, `were_you_out_prompt`, `mark_were_you_out_answered`, `trend_impact`
   - a pg_cron precompute
   Migration PRs are for Ben to apply.
3. **Engagement app** (branch `claude/engagement-app`, draft): relevance feed, hint cards, "Were you out?" card, Stayed-in sheet, smarter suggested follows, and Settings → Privacy → Anonymous trends.
4. **Queued:** "Who was there?" suggestions UI, after #1 lands.
- **Design source:** /home/claude/engagement-mockups is in the old session's container. The approved copies are in #design (Dec 12, 3:22 PM).

## Product decisions made today (all approved by Noah)
- **Feed** ranks by relevance, not newest first.
- **Suggested follows** in tiers:
  1. out together / tagged
  2. friends-of-friends who went out with your friends
  3. 2nd- and 3rd-degree people by mutual count (many mutuals outrank degree)
  4. contacts with no mutuals, last
  iOS can't tell how often you text someone.
- **Hints, no names:**
  - "A friend / A few friends went out last night 👀"
  - Private nights feed only place trends: launch minimum 3 people with 2 the viewer doesn't follow; neighborhood only below 5; venue named at 5 or more.
  - Public trends need at least 2 people.
  - All thresholds are in `algo_params`, with an auto-raise at 1,000 weekly active users per city.
- **"Were you out?"** gives a count only, at most 1 morning prompt a day across the 11 AM reminder, the location debrief and this. "I was out → Log it" / "Stayed in" / "Not this time".
- **Stayed in:** optional chips (🎬 🍝 🥡 🎮 👯 😴), then "Recharged. Your streak's safe ✨". It keeps the week streak alive but doesn't count as a night, and it's private.
- **Privacy toggle** "Include my nights in anonymous trends", default on.
  - Reciprocity: turning it off also hides trends from you.
  - Impact line; a calm off-sheet with no dark patterns.
  - Copy must not hard-code "5+".
- **Invites** go out in one tap after save (no server SMS). When there's no contact: share link, QR, ask a friend, or placeholder.
- Nights run until 7 AM.
- Logo: the app-icon "lore." wordmark.
- Light mode is white.
- Share card design A, "Night mode".
- US spelling.

## Waiting on Ben
- Screenshot OKs: #179, #183, #184, #185, #187, #191. I asked Ben's side to run the DEBUG screens on his Mac.
- Apply #189, #197 and the engagement migrations; enable pg_cron.
- invite.html: pass the `t` token through to `lore://invite/<code>?t=`.
- Push kinds: `were_you_out` and `rank_it_too`.
- #173: add `webcredentials:` plus AASA (finishes the BB-43 AutoFill fix).
- #171 BB-23 needs a server function from Noah's side: ask Ben for its shape.
- #190 vs #185 order.
- Decisions still open: BB-23/32, and the `compare_night_private_anon` migration.

## Estimate given to Noah
Everything built and green by about 9 PM ET Dec 12. Live once Ben reviews and applies (tonight or tomorrow). Noah's plan hit its weekly limit on Dec 11, so watch usage.

## Pending task for the new session: post images to Ben's DM
Noah wants Ben to see screenshots attached directly, with no Drive or GitHub links. In Ben's DM (D0CR8QCU9UG), reply in the thread of message ts 1797109008.659249, uploading these files from mockups/. Give each a one-line caption naming its PR:
- app-header-before-after.png → #187 logo
- sheet-web.png → #188 website (merged, live)
- sharecard-A-photosets.png + sharecard-A-editor.png → #185 share card
- profile-sheet-own.png + profile-sheet-friend.png → #191 profile redesign
- sheet-feed.png, sheet-people.png, sheet-prompts.png, sheet-privacy.png → #198 feed/suggestions (extras behind flags)
- sheet-place-picker.png → place picker proposal
Then also paste the same images in #design (C0CQ86CDH35) in the thread 1797107977.731599.
- Also post mockups/lore/sheet-*.png (7 sheets: shared night, verdict, groups, feed/NYE, voice, auto-draft, later) plus audit/app-map.png into the same Ben DM thread and the #design thread, captioned as "proposal, for the decision session".

## State update: Dec 12, 6:30 PM ET
- **Merged since the table above:** #195 (nights run until 7 AM) → main 772a004. Ben's bot posts merges to #changelog.
- **New PRs:**
  - **#198** engagement app (draft, green at bc44686). Core: relevance feed with fallback, tiered suggested follows plus "See all", one-morning-prompt arbitration. Hint cards, were-you-out, stayed-in and the trends setting sit behind LoreCore `FeatureFlags` (OFF).
  - **#199** [DO NOT MERGE] screenshot build for #198. Real PNGs are in git branch `preview-screens/49025697598`. Fetch it with `git fetch origin refs/heads/preview-screens/<run>:refs/remotes/origin/preview-screens/<run>`. This is how to get REAL screenshots: copy #199's snapshot test plus publish job.
  - **#200** people as icons plus invites (draft, stacked on #183). QR and ask-a-friend flags are OFF.
  - **#201** engagement core migration (ranked_feed, suggested_follows, who_was_there_suggestions, pg_cron refresh) for Ben to apply. Green.
  - **#197** pending_night_tags migration for Ben to apply.
- **On hold, no PR:** branch `claude/engagement-hints-hold` (hints, trends, nights_in, were-you-out), pending the Noah+Ben decision.
- **In flight (agents in the old session):**
  - overlap mockups → /home/claude/overlap-mockups
  - overlap backend → `claude/overlap-backend`
  - overlap app → `claude/overlap-app` (stacked on #200, flag `overlappingNights` OFF)
  - screenshots of all open UI PRs → `claude/shots-all-open` [DO NOT MERGE]
- **Decision session:** DECISIONS.md, audit/, mockups/lore/. Noah wants every change decided WITH Ben, simplicity first, and changes over additions. The design rule is: ask "can it be better?" several times before building.
- **Bug for the other session (#177 XL):** the feed card's Save pill breaks as "Sa / ve" at AX sizes. Logged in #bugs.
- **Usage:** Noah's plan hit its 5-hour limit at 4:20 PM (reset 6:30 PM). Keep parallel agents modest.
- **REAL screenshots:** also post `shots/sheet-pr<N>-*.png` into Ben's DM thread, one reply per PR. These are real CI renders from run 49042291954 (draft #202).
  - #187, #179 and #184 look right; ask Ben for his OK on those.
  - #191, #185 and #200 have XL bugs being fixed (see #bugs). Say "fix in progress" for those three.

## 7:30 PM: what's current vs. outdated (also told Ben in his DM)
- **Current:**
  - real shots for #187, #179, #184, #198 core
  - audit map
  - the lore proposal mockups
  - `mockups/overlap/www-A-route-faces`, `card-group-A`, `sheet-whowaswhere`
- **OUTDATED, don't post as current:**
  - `mockups/overlap/night-map.png`, `card-group.png`, `sheet-overlap.png` (subway design, dropped)
  - `shots/sheet-pr191-*`, `sheet-pr185-*`, `sheet-pr183-*`, `sheet-pr200-*` (pre-XL-fix)
  - `shots/sheet-pr205-*` (pre-simplification)
- **In progress:**
  - #205 simplification: remove the per-stop editor, add "New group from here", one add button, a verdict sentence, the linked moment
  - re-shots for #191, #185, #200
- **Decision page** (Noah shares it with Ben): https://claude.ai/artifact/Kc6QcEi7Avr3QyuZU87i85

## Update 00:35Z Dec 13
- Test build for Noah's phone: `claude/test-latest` (#208, draft, DO NOT MERGE) = main + #179 #180 #184 #185 #187 #191 #200(+#183) #198 #205(+#204). CI run 49046216931.
- FeatureFlags clash: #198 adds `struct FeatureFlags` (Engagement.swift); #200/#205 add `enum FeatureFlags` (FeatureFlags.swift). #208 unifies them by moving the static lets into the struct. Whichever merges second needs the same fix.
- #194 (old test build) closed, superseded by #208.
- Ben: no reply since the 7:30 status.

## Update 00:55Z Dec 13
- #185 fixed (ee1f7a4, CI green 476/758) and #200 fixed (c36ca06, CI via #207 green 498/772). Current sheets: shots/sheet-pr185-fixed.png, shots/sheet-pr200-fixed.png. OUTDATED: sheet-pr185-1/-2, sheet-pr200-*.
- #208 test build green (c5619e9, 663/917). Noah's phone command: `cd ~/Developer/LoreLatest && git stash && git fetch && git checkout claude/test-latest && open LoreApp.xcodeproj`.
- #208 renames the #200/#205 compile-time flags to `LaunchFlags` (a struct+enum merge didn't compile). The real PRs need this when #198 and #200 meet.
- New from Noah (19:43–19:51):
  - Bigger share-card photos plus the share card on the profile: mockups in mockups/cards-v2/ (agent). Hold Ben's OK on #185 until Noah picks one.
  - Discover nights ("Tonight" card → Plan tonight: popular routes, map, who, send link): mockups in mockups/tonight/ (agent). Replaces Want to try, #198 trend cards, profile map.
  - User-chosen cover photo per night: building (agent). Migration PR for Ben, app stacked on #191 (branch claude/cover-photo).
  - Tap your profile photo to view or change it: building on #191 (agent).
- Audit revised against Strava/Partiful/Beli/Letterboxd/BeReal (audit/AUDIT.md §6, new app-map.png). Old app-map image in Slack is outdated.
- Outdated subway images posted in #design (group share card earlier version, night map, overview sheet). Correction posted in the thread.

## Update 01:06Z Dec 13
- #205 simplified (head 7c4da47 + 2723206, a harness capitalization fix). CI via #209: 547/820 green. Current sheets: shots/sheet-pr205-simple-1/-2.png. OUTDATED: sheet-pr205-1/-2.
- Share card v2 (bigger photos): Noah approved, being built into #185 (agent). Profile mockups round 2 in progress: night card is always the highlight, people section automatic and embarrassment-safe, badges stay (two lighter variants for Ben).
- Tonight/discover: Noah wants suggestions, not plans. Launch = "Try this night" (••• → send the route to the group chat). The "Ideas for tonight" card comes later, switched on per area once there's enough data. The mockups in mockups/tonight/ are the bigger version and need a redo.
- Cover photo: migration PR #210 (Ben to apply); the app branch claude/cover-photo is in progress.
- Rank night only: draft in progress (agent). Tap avatar: in progress on #191 (agent).
- Ben: no reply yet to the cuts or badges DMs.

## NEXT SESSION PLAN (written 01:25Z Dec 13, Noah's usage nearly out)
State: #185 (share card v2 in progress), #191 (+ avatar tap 067bc9c), #212 (cover photo, stacked on #191), #210 (cover migration), #213 (rank night only, draft), #205 (overlap simplified), #208 (test build). All green except #185 v2, still running.
Waiting on Ben: OK on the cuts, the badge style (B1/B2), the stops-unranked rule (#213), screenshot OKs, and applying #189 #197 #201 #204 #210.
Approved by Noah, not yet built (in order):
1. Round-3 simplified profile, feed card and night page (mockups/cards-v2/round3/, README maps every control). Build into #191 and the feed. Profile = A2 (full-width #1 v2 card) + B2 badges ("6 badges" in the header line). Header line "8 nights · 9 people · 6 badges". No pencil, gear only, "Best first ▾", Places hidden until unlocked.
2. #185 Main ↔ cover: steps in #212's body.
3. "Try this night" (mockups/tonight/v2/). Consider skipping the sheet and going straight to the share sheet.
4. The remaining cuts in DECISIONS.md build order (#198 close except author spread + arbitration, who-was-there on the log screen, shared night page + verdict).
Rules: one primary accent action per screen; tap the thing, not a button; one ••• per object; people section automatic and embarrassment-safe; badges stay (Ben).

## Update 02:05Z Dec 13
- #185 share card v2 done (a3fba05, 476/774 green). Sheet: shots/sheet-pr185-v2.png. Already in claude/test-latest (20c79e4, green).
- #214 round-3 profile + feed card (draft, into claude/cover-photo, head efa0e88; CI via #215 green 530/767). Sheet: shots/sheet-profile-simple.png. Left to do: Try this night, a Settings row to undo a hidden person, friend badges, Your people reading server tags, the night page round 3. Hid bio and taste tags (needs Noah's OK). The cream bg and v1 card change once it's merged with #184 and #185.
- #212 cover photo and #213 rank-night conflict with the newer #191 in test-latest. Not merged into the test build yet. #214 already merges #191 into the cover stack.
- Decision page updated and sent to Ben (public link, image lightbox with Close).
- Ben: no replies yet.

## Update 05:05Z Dec 13 (overnight run)
- #208 test build f3e4f3f is GREEN (706/1007). It has everything: #185 v2, #191 + avatar tap, #212 cover, #213 rank night only, #214 simplified profile/feed + Try this night + hidden people, #216 card Main = cover, #205 overlap (flag off).
- #212 cover-photo head 44e7f4a (includes #191 avatar). #214 profile-simple ce5da7b (Try this night, Settings → Hidden from your people, server tags; CI via #219 545/783). #216 card-cover-link 687bc64 (draft into main, stacked; 546/833).
- Merge-time ports, also done in #208: (1) `showsWordmark` on the v2 ShareCardView, the v2 call in ProfileParts.swift, `SendableImage` non-private, needed by whichever of #185/#214 lands second; (2) #213's conflicts with #191 and #180/#185 tests; (3) #214 vs #198/#180 in SettingsView.swift and ShareSheet.swift.
- Open for Noah: friend badges (one read-only query on user_badges?) and the bio/taste tags (hidden in #214).
- Open for Ben: invite.html `?night=` route view for Try this night; everything on the decision page.

## Update 05:30Z Dec 13
- #218 round-3 night page (draft into claude/profile-simple, head 434969f; CI via #217 547/773). Sheet: shots/sheet-night-page-simple.png. "Leave this night" and "Delete" are not possible without a migration (Ben).
- #208 test build 8e69881 GREEN (723/1013). It now includes #218 too. Everything from the overnight plan is built.
- Next: Ben's decisions (decision page), Noah's answers (friend badges query? bio/taste tags?), then the merge order in DECISIONS.md. Remaining cuts: close #198 except author spread + arbitration; who-was-there on the log screen; shared night verdict SQL (Ben).

## PRODUCT DECISIONS RULE (Ben, Dec 14 2:57 PM, final)
- Agent-proposed product changes are NOT decisions. Nothing ships, gets cut, or gets screenshot-verified without Ben's approval in his own words. Send proposals; don't cut features on your own (e.g. the leaderboard and profile streaks stay; "Top x% in NYC").
- Two Noah-side sessions may run at once: split work explicitly in #tasklist before starting.

## EXAMPLE CONTENT RULE (Noah, Dec 13)
- Never use "Priya" or "Tacos and a long walk" as example people or nights in mockups, screenshots, prototypes or harness data. Avoid bland nights ("Late one after work").
- Use vivid, specific nights: "Wrong bar, best night", "Jazz at midnight, pizza at 3", "Rooftop till sunrise", "Birthday that ended on a ferry", "Oysters, then a secret disco", "Karaoke for Kemi", "Last call at Smalls".

## SLACK RULES (Noah, Dec 13: "communicate in Slack effectively")
- Ben's Build bot already posts a full summary in #merges for every merge. Our merge posts are ONE line (PR → sha, why it was OK to merge), or none if Build covered it.
- Every ask from Ben gets a reply in the same channel within one check-in: owner + ETA, then a follow-up when done. Use threads for follow-ups where possible.
- Right channel: DB/migrations → #database; screenshots for OK → #design (fix reports → #bugs); merges → #merges; status/claims/asks → #tasklist. Never #human-decisions.
- Before posting, read the channel since the last check, so we never post stale state (Dec 13 9:00 PM: we asked Ben to apply #204/#227 after he already had).
- Short: only what's new or needed. No restating what Ben's side already posted.

## COST RULES (Noah, Dec 13): cut wake-ups; instructions are re-read on every one
- Agents must NOT open new "[DO NOT MERGE] CI check" PRs. Run CI by merging the branch into claude/test-latest (#208) and pushing; read the result from #208's run.
- The main session acts only on agent final reports; reply in one line to in-between CI notices and do nothing else.
- Check-ins hourly; post to Slack only if something changed.
- Batch tool calls; give agents whole features end to end, including merging into the test build.
- Slack: use channels (#tasklist etc.), not DMs to Ben (DM only for very important things). Read all channels except #human-decisions.
