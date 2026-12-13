# Lore app audit: is there too much?

Audited: `origin/main` at `772a004` (Dec 12, 2026), plus open PRs #191, #198, #185, #183 and branch `claude/who-was-there-people-icons`. The lore proposal `PLAN.md` was not in `/home/claude/lore-mockups/` when this was written, so the proposal is judged from its 39 mockup PNGs. No code was changed.

## Summary (5 lines)

1. **Yes, there is too much.** Main has about 39 reachable screens, sheets and covers. It has 7 ways into the add flow, 5 into the share card and 5 into Edit night. A new user can get about 20 prompts and notifications in week 1. Profile stacks 17 blocks.
2. **The biggest cost is in the core loop itself.** Every stop is ranked pairwise inside its category before the night is ranked. A 3-stop night costs about 20–25 taps, and the "who was there" step, which carries Lore's identity, comes last and is optional.
3. **About 15% of the code serves features that are Beli-shaped or rarely seen.** That is roughly 4,000–4,500 of about 27,600 lines (app plus LoreCore): Want to try, friend leaderboard, badges, weekly recap, streak tiles, the stats bars, the map, search and spot detail. These make Lore look like Beli for nights.
4. **The open PRs add about 13,000 lines and cut almost nothing.** #198 adds a fourth morning prompt, "Stayed in" logging, trending cards and an anonymous-trends setting. #191 adds a taste-match ring, which is Beli's match %. The people-icons branch adds 6 ways to add a person and a texting step after Save.
5. **Cut and merge before building the "night with your people" features. One essential piece is missing:** nothing tells you when the people you tagged have ranked the night. Right now, "Rank it too" also makes a duplicate night in the feed, so a shared night shows up as several separate posts.

---

## 1. Inventory (main)

Taps are counted from the tab root (Feed or Profile). The "+" button is 1 tap. **Wk1** means a typical new user hits it in the first week. **Core** means it serves the loop *log a night → rank → share or see friends*: **Y** = core, **P** = partly, **N** = no. Lines are approximate and include the LoreCore logic behind each feature.

### Shell and onboarding

| # | Surface | Where | Taps | Wk1 | Code | Overlaps | Core | Verdict |
|---|---|---|---|---|---|---|---|---|
| 1 | Login / sign-up (invite code), password reset | `LoginView`, `AuthModel` | 0 | Y | 2 files, ~600 | – | Gate | **Keep** |
| 2 | Onboarding cover ("Your nights out, ranked"; Log last night → / Find friends first) | `OnboardingView` | 0 | Y (once) | 1, 141 | Get started card, feed first-run | P | **Keep**, rewrite copy for the new identity |
| 3 | Header ("Lore" plus a subtitle per tab) and sync-error banner | `RootView` | 0 | Y | in RootView | – | – | **Keep** |
| 4 | Tab bar: Feed · + · Profile | `RootView` | 0 | Y | in RootView | – | Y | **Keep** |

### Core loop: the add flow ("+")

| # | Surface | Where | Taps | Wk1 | Code | Overlaps | Core | Verdict |
|---|---|---|---|---|---|---|---|---|
| 5 | **New night out**: date pill, optional name, place search (MapKit), category menu for typed places, timeline with a time stepper per stop, star a stop, up to 6 photos per stop, draft restore, Discard dialog | `AddFlow`, `TimelineSection`, `NightPhotosSection`, `VenueSearch`, `LogDraft` | 1 | Y | 5, ~1,790 | Edit night (#26) repeats it all | Y | **Simplify**: times become optional (no stepper by default), photos are per night, and "Who was there" moves here |
| 6 | Bookmark on place search results (saves the place to Want to try instead of adding it to tonight) | `AddFlow` `StopSearchField` | 2 | P | in #5 | Want to try (#22) | N | **Cut**: it is a second action on the main input |
| 7 | **Rank step**: for each stop, a gut take (Loved it / Fine / Not great), then pairwise "Which was better?" against your other stops in that category; then the same again for the whole night. Undo, Skip, Too tough, progress dots | `RevealStep` (RankStepView, Triage, CompareCard), `RankSession`, `RankingEngine` | 2+ | Y | 4, ~1,400 | Re-rank (#27) | Y | **Simplify**: rank the *night* only. Stops get a star, not pairwise questions. This is the most Beli-like mechanic in the app |
| 8 | Rank wait / "Couldn't load your nights" / Try again | `RevealStep` | – | Rare | ~40 | – | Y | **Keep** (users don't notice it) |
| 9 | **Reveal**: "#N", score pill (band label until 10 ranked nights), "Scores unlock at 10" card, "moved past X" climb card, Share the card / Done | `RevealStep` | – | Y | ~220 | Get started step, unlock hints (#31) | Y | **Keep**. Show the unlock card at most once |
| 10 | **Who was there?** (after the reveal, optional): friend chips, Find a friend / Search everyone you follow, "Or type a name", Save / Skip | `AddFlow` `WhoWasThereView`, `FriendTagging` | – | Y | 2, ~340 | Person line in Edit night | **Y (identity)** | **Simplify and move up** to the log screen, before ranking |
| 11 | Friend picker sheet | `FriendTagging` | +1 | P | ~110 | Find Friends search | Y | **Keep** |

### Feed tab

| # | Surface | Where | Taps | Wk1 | Code | Overlaps | Core | Verdict |
|---|---|---|---|---|---|---|---|---|
| 12 | Feed list (paged, pull to refresh, "You're all caught up") | `FeedView`, `FeedData` | 0 | Y | 2, ~550 | – | Y | **Keep** |
| 13 | Feed first run (following nobody): Sync / Search card, example post, Invite friends | `FeedView` | 0 | Y | ~180 | Onboarding, Get started | Y | **Keep** |
| 14 | Big "Invite friends to Lore" button plus "Find Friends" pill, always at the top of the feed | `FeedView` | 0 | Y | ~60 | Find Friends invite rows, onboarding | P | **Simplify** to one header icon (the mockups already do this) |
| 15 | Notification permission card | `PushNotifications` `NotificationPrompt` | 0 | Y | ~90 | Same card in Find Friends; Settings row | P | **Keep**, but in one place only |
| 16 | "Suggested for you" row (contact matches) | `FeedView` `SuggestedRow` | 0 | P | ~150 | Find Friends' "Suggested from contacts" | P | **Merge** into Find Friends |
| 17 | **Feed post card**: avatar/byline, "· person", tagged row, Save, Share, ⋯ Report/Block, title, score pill, rank context ("a standout night"), route line, Save-a-stop menu, "Rank it too" / "Compare your ranks", photo strips per stop and per night, like, comments | `FeedView` `FeedPostCard`, `NightSocial` | 0 | Y | ~400 | Share in 5 places; Save in 4 places | Y | **Simplify**: drop Save and Save-a-stop; move Share into ⋯; one photo strip. That takes the card from about 12 controls to 6 |
| 18 | Comments sheet (add, delete, report) | `NightSocial` | 1 | P | ~300 | – | Y | **Keep** |
| 19 | "You were there. Rank it too →" (creates *your own copy* of the friend's night and ranks it) | Feed card → `RootView` → add flow | 1 | P | ~250 (`RankedCopies`, router) | Compare (#20); duplicates the night in feeds | Y | **Merge** into a single shared night ("Add yours") |
| 20 | Compare your ranks (yours vs. each tagged friend's) plus "Share the comparison" | `CompareView`, `CompareNight` | 1 | Rare | 2, ~410 | Night recap button; Rank it too | Y | **Merge** into the night page as the group verdict |
| 21 | Friend profile sheet: header, Follow / Requested / Unfollow, their request, bio, taste tags, their nights | `FriendProfileView` | 1 | Y | 1, 797 | – | Y | **Keep**; drop taste tags |
| 22 | Report sheet, Block (night, comment, account) | `ReportBlock` | 2 | Rare | ~380 | – | App Store | **Keep** |
| 23 | Find Friends sheet: Sync contacts, suggested from contacts, invite rows, invite code, user search | `FindFriendsView`, `ContactSync` | 1 | Y | 2, ~620 | #14, #16, #15 | Y | **Keep** as the one place for growth |

### Profile tab (one long scroll on main)

| # | Surface | Where | Taps | Wk1 | Code | Overlaps | Core | Verdict |
|---|---|---|---|---|---|---|---|---|
| 24 | Header: avatar, name, @, "N nights · N spots ranked", Edit (pencil), Settings (gear), bio, taste tags | `ProfileView`, `EditProfileView` | 0 | Y | ~250 | Edit profile also in Settings | P | **Simplify**: drop taste tags; keep only one way into Edit profile |
| 25 | **Get started** checklist (account, first night, follow 3, rank 10 nights) | `ProfileView`, `GetStarted` | 0 | Y | ~180 | Onboarding, unlock hints, first-run screens | P | **Cut**: the first-run empty states already do this job, and "Rank 10 nights" is a grind goal |
| 26 | 6 stat tiles: Nights logged, Spots ranked, Avg night, Top night, Weeks in a row, Longest weekly streak | `ProfileView`, `ProfileStats` | 0 | Y | ~450 | Badges, weekly recap, year in review | P | **Simplify** to 3 tiles (Nights, #1 night, People) |
| 27 | Year in review card → sheet (unlocks at 10 nights in a year) | `YearInReviewView` | 1 | N | 1, 350 | Weekly recap, stats | N | **Later**: seasonal (Dec–Jan) and earned |
| 28 | Badges (8 kinds shown × 5 tiers; the server awards 16) | `ProfileView`, `Badges`, `BadgeDisplay` | 0 | P | ~380 | Streak tiles, stats | N | **Cut/Hide** |
| 29 | "Want to try" row → list sheet (notes, done, sort) | `WantToTryView`, `WantToTryModel` | 1 | P | 2, ~700 + API | Save buttons in 4 places | N | **Cut**: Beli's exact feature and name; a discovery tool, not "your people" |
| 30 | "Map of places" row → map sheet (pins colored by band, callout → Edit night) | `PlacesMapView` | 1 | P | 1, 416 | Spots, spot detail | N | **Later** (with Places, after 10 nights) |
| 31 | Friend leaderboard (unlocks at following 3) → sheet ranked by nights logged / avg score | `FriendLeaderboardView`, `Leaderboard` ×2 | 1 | P | 3, ~600 | Stats | N | **Cut**: it makes your friends competitors, which is the opposite of "your people" |
| 32 | Follow requests row plus Private account switch | `FollowRequestsView` `AccountPrivacySection` | 0–1 | P | ~400 | Private switch also in Settings | P | **Merge** into Settings (#191 already moves requests) |
| 33 | "Who you go with" (top 3 people) | `ProfileView` | 0 | P | ~20 | – | **Y (identity)** | **Promote** to "Your people" near the top |
| 34 | "Your top spots" (top 5) | `ProfileView` | 0 | P | ~20 | Spots list | P | **Merge** into Places |
| 35 | "How your nights land" (band bars) and "Where you go" (category bars) | `ProfileView` | 0 | P | ~110 | Stats tiles | N | **Cut** |

### Screens pushed from Profile

| # | Surface | Where | Taps | Wk1 | Code | Overlaps | Core | Verdict |
|---|---|---|---|---|---|---|---|---|
| 36 | **Nights** (tap the "Nights logged" tile): ranked list, unlock hint, night cards (rank, score, photos, tagged, Share, Edit), long-press Re-rank / Edit / Share, photo-retry banner, search icon | `NightsView` | 1 | Y | 1, 399 | – | Y | **Keep**, and make it the body of the Profile tab instead of a pushed screen behind a tile |
| 37 | Weekly recap banner (Mondays) → sheet with share image and week streak | `WeeklyRecapView`, `WeeklyRecap` | 2 | P | 2, ~435 | Streak tiles, badges, year in review | N | **Cut** (or fold into a feed memory card later) |
| 38 | Night recap sheet (tap a night): header, score, share nudge, gallery, read-only timeline, Share card / Compare with friends / Edit | `NightRecapView` | 2 | Y | 1, 423 | Feed card, Compare | Y | **Keep**: it becomes the night page, shared by everyone tagged |
| 39 | Share nudge ("Everyone else shared this night. Make yours public?") | `NightRecapView`, `ShareNudge` | 2 | N | ~175 | Private nights, which are *not applied on the server* | N | **Cut** |
| 40 | Edit night sheet: title, person, date, Re-rank night, photos, timeline, add a stop → forced stop ranking | `EditNightView`, `RerankView`, `EditNightNewStops` | 2–3 | P | 3, ~720 | Duplicates #5; Re-rank in 3 places | Y | **Simplify**: reuse the log screen |
| 41 | Re-rank sheet (night or stop) | `RerankView` | 2–3 | N | ~130 | – | P | **Keep**, with one entry (⋯ on the night) |
| 42 | Search nights and places (Nights toolbar) | `SearchView` | 2 | N | 227 | – | N | **Later** (after about 20 nights) |
| 43 | **Spots** (tap the "Spots ranked" tile): a ranked list per category (Dinner/Drinks/Club/Activity/Coffee/Other), separate stop-score unlock | `SpotsView` | 1 | P | 373 | Top spots, map | N | **Merge** into a "Places" section → **Later** |
| 44 | Spot detail sheet (visits, best, average, Maps link, nights there) | `SpotDetailView` | 2 | N | 173 | – | N | **Later** |
| 45 | Full-screen photo pager | `NightPhotosSection` | +1 | Y | ~160 | – | Y | **Keep** |

### Sharing

| # | Surface | Where | Taps | Wk1 | Code | Overlaps | Core | Verdict |
|---|---|---|---|---|---|---|---|---|
| 46 | **Share card editor** (Light/Dark theme, pick photos, Save to this night, Share) | `ShareCardEditor`, `ShareCard`, `ShareCardLayout` | 1–2 | Y | 3, ~1,090 | Weekly recap image, compare image | Y | **Keep**: it is the artifact. Take #185, which removes the theme picker |

### Settings

| # | Surface | Where | Taps | Wk1 | Code | Overlaps | Core | Verdict |
|---|---|---|---|---|---|---|---|---|
| 47 | Settings sheet: Account (Edit profile, email), Display (Appearance), Privacy (Private account, Blocked people), Notifications, Help (feedback, policy, terms, version), Log out, Delete account | `SettingsView`, `SettingsLogic` | 1 | P | 2, ~530 | Edit profile and the Private switch are also on Profile | – | **Keep**. Already lean; make it the only home for account and privacy |
| 48 | Edit profile (name, bio, avatar, taste tags) | `EditProfileView` | 1–2 | P | 177 | – | – | **Keep**; drop taste tags |
| 49 | Blocked people; Delete account (2 steps) | `ReportBlock`, `DeleteAccountView` | 2 | N | ~250 | – | App Store | **Keep** |

### Prompts, nudges and notifications

| # | Surface | Trigger | Wk1 | Code | Overlaps | Verdict |
|---|---|---|---|---|---|---|
| 50 | iOS When-In-Use location prompt | At **session start** (launch or sign-up), before onboarding, with no explanation (`LocationManager.sessionDidStart`) | Y | in `LocationManager` 344 | #51 | **Simplify**: ask in context (after the first night, or with #51) |
| 51 | "Let Lore notice your nights out" sheet → iOS Always prompt | At a calm moment; up to 2 times, 7 days apart | Y | in `LocationManager`, `RootView` ~150 | #50 | **Keep** one ask, timed after a logged night |
| 52 | Notification permission card | Feed and Find Friends | Y | ~90 | – | **Keep**, one place |
| 53 | Contacts permission | Find Friends → Sync | Y | `ContactSync` | – | **Keep** |
| 54 | **Morning debrief** full-screen cover | On opening the app, once a day, if a night was logged today/yesterday ("Here's last night · Looks good / Add or edit details") *or* a visit was detected ("Log last night / Nothing to log") | Y (several times) | `MorningDebriefView` 430 plus ~200 in RootView | #55, Edit night, reveal | **Cut** the "Here's last night" variant (it shows a night you just logged). Keep only the detected-visit ask, then replace it with the auto-drafted night |
| 55 | Local "Out last night? Log it while it's fresh." | 11:00, or 13:00 after a late night, when Lore was backgrounded during a night out and the night isn't logged | P | `LastNightReminder` 159 plus ~200 | #54 | **Keep** (one per night) |
| 56 | Push: "@x logged a night" | **Every** night by anyone you follow, including Rank-it-too copies | Y (most frequent) | `push-notify` | Feed | **Simplify**: a daily digest, and skip copies of a night you were on |
| 57 | Push: "@x tagged you in a night" | When tagged (only if you follow them) | Y | `push-notify` | – | **Keep**: this is the core social signal |

### Unlocks and gamification (spread across screens)

| # | Mechanic | Where it shows | Verdict |
|---|---|---|---|
| 58 | Night scores hidden until **10 ranked nights**; stop scores until 10 ranked stops (separately) | Reveal card, Nights hint, Spots hint, Get started, feed/profile pills, leaderboard | **Simplify**: one threshold (5), shown in one place (the reveal). It is the same mechanic as Beli's "rank 10 to unlock" |
| 59 | Weekly streaks (current, longest, recap streak) | Stat tiles, weekly recap, "On a Roll" badge | **Cut** (keep at most one) |
| 60 | Taste tags | Profile, Edit profile, friend profile | **Cut** |

### DEBUG screenshot screens (not user-facing)

`-LoreShotScreen`: `log-draft`, `log-discard`, `log-reopen`, `log-empty`, `log-empty-close`, `log-keep-editing`, `log-discard-close`, `log-discard-reopen`, `tap-targets`, `tap-targets-plain`, `who`. That is 11 screens, all for the log flow. Each open PR adds its own set (#191: 9, people-icons: 6, #198: an `EngagementScreenshots.swift` of 220 lines). Not a user issue, but the harness is growing as fast as the features.

---

## 2. Counts

**Screens, sheets and covers a user can reach on main: 39.**
- Login, password reset, Onboarding
- Feed, Profile, Nights, Spots
- New night out, Discard dialog, Rank wait, Rank, Reveal, Who was there, Friend picker
- Comments, Compare, Friend profile, Report, Find Friends, Invite sheet, Share card editor
- Settings, Edit profile, Blocked, Delete account, Follow requests
- Year in review, Want to try, Map, Leaderboard, Weekly recap
- Night recap, Edit night, Re-rank, Search, Spot detail, Photo pager
- Morning debrief, Always-location sheet

On top of that come the iOS prompts: location twice, notifications, contacts, photo picker, Messages.

**Card and block types:**
- Profile: 17 blocks (header, Get started, 6 tiles, year card, badges, Want to try, Map, leaderboard, privacy rows, people, spots, bands, categories).
- Feed: 6 types (post, first-run, invite/find, notification prompt, suggested row, example post).
- Feed post card: about 12 controls.

**Entry points into the same thing:**

| Destination | Ways in | Where |
|---|---|---|
| Add flow | 7 | "+", onboarding "Log last night", empty Nights, empty Spots, morning debrief, "Out last night?" push, "Rank it too" |
| Share card | 5 | Reveal, Nights card button, Nights long-press, Night recap, Feed card. Plus 2 other share images (weekly recap, comparison) |
| Edit night | 5 | Nights card, Nights long-press, Night recap, morning debrief, map callout |
| Re-rank | 3 | Nights long-press, Edit night "Re-rank night", stop long-press in Edit night |
| Compare | 3 | Feed "Compare your ranks", Night recap "Compare with friends", "Rank it too" when already ranked |
| Want to try | 5 | 1 to view (Profile row) and 4 to save (feed night Save, feed Save-a-stop, log-screen search bookmark, Spots/spot detail) |
| Find Friends | 5 | Feed pill, feed first-run Sync, feed first-run Search, onboarding, leaderboard |
| Night recap | 3 | Nights, Search, Spot detail |
| Edit profile | 2 | Pencil, Settings |
| Private account switch | 2 | Profile, Settings |
| Notification ask | 3 | Feed card, Find Friends card, Settings |
| Settings | 1 | Gear |

**Prompts, nudges and notifications in week 1.** Assume a new user who goes out twice, follows 5 friends, and those friends log about 2 nights each:

| Kind | Count in week 1 |
|---|---|
| Permission asks | 4–5: location When-In-Use at launch, Always sheet plus iOS Always, notifications, contacts |
| Full-screen covers | 1 onboarding + 2–4 morning debriefs |
| Persistent cards | Get started, notification card, unlock hints on the reveal, Nights and Spots |
| Pushes | about 10 "logged a night" + 1–2 "tagged you" + 0–2 "Out last night?" |
| **Total** | **about 20 interruptions**, about half of them full-screen or push |

**Steps from opening the app to a posted night.** The night posts when ranking finishes. Taking the "Who was there" step adds 1–3 more taps.

| Case | Count |
|---|---|
| First night (empty library, 3 stops) | about 12 taps + 3 searches: + → change date (2) → 3 stops → Rank (1) → 3 stop takes (no compares yet) → night take (1) → Done → Skip |
| 20th night (3 stops, about 20 nights and 30 stops ranked) | **about 22–26 taps** + 3 searches: + (1), date (2), 3 stops (3), Rank (1), stop takes (3), stop compares (2–4 each, 6–10), night take (1), night compares (3–4), Done (1), Who (2–3) |
| Screens in the flow | 4: log → rank (a card per question) → reveal → who |
| Share card | Extra: reveal "Share the card" → editor → Share (+2–3 taps) |

If stops were not ranked pairwise, the 20th night would take about **12–14 taps**.

---

## 3. Judgement per item, and the Beli check

**Keep (core, 19 items):** login, onboarding, tab bar, log screen, rank (night), reveal, who was there, friend picker, feed, first-run feed, post card, comments, likes, friend profile, report/block, Find Friends, Nights list, night recap → night page, share card, Settings (and its sub-screens), "tagged you" push, "Out last night?" reminder, photo pager.

**Merge (7):**

| Merge | Into |
|---|---|
| Rank it too + Compare + Night recap | One shared night page with the group verdict |
| Suggested row | Find Friends |
| Invite button + Find Friends pill | Header icon |
| Profile privacy rows | Settings |
| Top spots + Spots + Map + Spot detail | A "Places" section |
| Edit night | The log screen, reused |
| Morning debrief (visit variant) + reminder | One morning ask; later the auto-drafted night |

**Simplify (8):**

| Item | Change |
|---|---|
| Rank step | Night only; stops get a star |
| Feed card | Half the controls |
| Stat tiles | 6 → 3 |
| Score unlock | One threshold, one place |
| Profile header | No taste tags, one Edit entry |
| Location ask | In context |
| "Logged a night" push | Daily digest |
| Log screen | Optional times, per-night photos |

**Cut/Hide (12):** Want to try (and all 4 Save points), friend leaderboard, badges, weekly recap, streak tiles, band bars, category bars, Get started card, share nudge, taste tags, the "Here's last night" debrief, the bookmark in place search.

**Later (progressive unlock):**

| Feature | Unlocks |
|---|---|
| Places (Spots + Map + Spot detail) | After 10 nights |
| Search | After 20 nights |
| Year in review | In Dec–Jan, once 10 nights are in that year |

**Beli-like items that weaken Lore's identity:**
- **Per-stop pairwise ranking inside a category**, with Spots as six category leaderboards. This is Beli's core loop applied to bars. It is also where most taps go.
- **Want to try**: the same name and job as Beli's list.
- **Rank 10 to unlock scores**: Beli's onboarding gate.
- **Friend leaderboard by count**: Beli's leaderboard.
- **Map of places colored by score**: Beli's map.
- **Badges/streaks**: generic engagement mechanics.
- **Taste match ring** in PR #191: Beli's "match %".
- **Trending, popular and friends' favorites cards** in PR #198: Beli/Corner discovery.

**What is Lore-native and should get more room:**
- The night as one unit, with its route and times.
- The starred stop.
- Who was there.
- Rank it too and Compare, which are the seed of the group verdict.
- The share card.
- "Who you go with".

Right now these are buried: last step, optional, or 2–3 taps deep.

---

## 4. In-flight PRs and the proposal: what adds without replacing

| PR / branch | Size | Adds | Replaces | Net verdict |
|---|---|---|---|---|
| **#191** Profile redesign | +3,827 / −556, 18 files | #1 hero, badges row (with a grid sheet), pinned Nights / Spots / Map / Stats tabs, sort and search, Together card **with a taste-match ring**, friend #1 hero, follow-request dot, "Log a night with <Name>" | Pushed Nights/Spots screens; Want to try leaves Profile (moves to the header); follow requests move to Settings | **Take the reorganization, not the additions.** Nights inline, requests in Settings and Want to try off Profile are all good. Drop the taste-match ring (Beli). Drop the badges row and the 4-tab bar: Map, Spots and Stats keep Beli's surfaces one tap away. Keep "nights together". It still moves Want to try to a *more* visible header button, which is the opposite of cutting it. |
| **#198** Engagement | +3,347 / −59, 15 files | Relevance-ranked feed, hint cards (friends went out, trending, new neighborhood, friends' favorites, popular), a **"Were you out?" card** (4th morning prompt), **"Stayed in" logging** (6 emoji night-in kinds, "your streak's safe"), People-you-might-know row inline, **Anonymous trends** setting | Nothing removed. Its "one morning prompt per day" arbitration is good logic | **Mostly do not merge.** Keep only two parts: the author-spread rule (no more than 2 in a row by one person) and the one-prompt-a-day arbitration. "Stayed in" adds a second kind of log just to protect a streak we should cut. Trending cards push Lore toward discovery. |
| **#185** Share card Night mode | +2,205 / −451, 19 files (stacked on #180) | Main photo, photo-based background, receipt layout for 0 photos, route | **Removes the Light/Dark theme picker** (`CardTheme`) | **Keep.** It improves the artifact and removes a choice. The "☆ Main" control adds a step only for people who want it. |
| **#183** Who was there: contacts | +1,052 / −2, 7 files | From contacts (system picker), invite a non-user by Messages, invite someone | – | **Fine on its own:** adding people who aren't on Lore yet fits the identity. |
| **`claude/who-was-there-people-icons`** (#183 + more; #196 is its CI check) | +3,805 / −50, 16 files (+ #197 migration) | Avatar chips, "+" sheet with 4 ways to add (search friends, from contacts, add by name, add by phone number), QR code, "ask a friend who was there to pass it on", a **post-Save step that opens one Messages compose per person**, claim tokens with a `pending_night_tags` migration | – | **Too much.** Keep the identity win (people as avatars; not-yet-members get the night when they join). Collapse to one "+" sheet (friends + contacts) and one invite share. Drop the phone-number form, QR and "ask a friend", and the per-person texting loop. It still sits *after* the reveal. |
| **Lore proposal** (mockups; PLAN.md not yet written) | 39 mockups | Shared night page ("Started by Sam", "Add a stop", "Added by Ben", photos from all 4); verdict card and push; **lore lines** ("What's the story?" step plus quotes in the feed); **auto-drafted night** ("Your night's ready ✨ Review and post"); **Crews** page ("You, Sam & Ben"); **On this night** memories; **NYE** mode; *later*: live activity, superlatives, friend drops into your draft | If built as one system: shared night replaces Rank it too copies + Compare + Night recap; the verdict replaces "Compare your ranks"; the auto-draft replaces the morning debrief + "Out last night?" + "Were you out?" | **The right direction, but four parts add without replacing.** (1) "What's the story?" is a *5th* add-flow step: make the lore line a field on the log screen or night page. (2) Crews overlaps #191's Together card and Profile's "Who you go with": pick one (Crews) and delete the others. (3) "On this night" adds a feed card type: ship it only if Weekly recap and Year-in-review cards go. (4) NYE mode is a one-off. Keep it a dated variant of the verdict, not new screens. The verdict push should *replace* "@x logged a night" pushes for nights you were on, not add to them. |

Together (counting #183 once, since the people-icons branch contains it) the open work adds about +13,200 lines and removes about −1,100. None of it deletes a feature that was in the audit's cut list.

---

## 5. Answer: is there too much?

**Yes.** Lore does one thing well: log the night as a route, rank it, share a card. Around that it has a second app (a Beli-style places ranker with Spots, Map, Want to try, Search and Spot detail) and a third (a gamification layer with badges, streaks, a leaderboard, weekly recap, the Get started checklist and the 10-night unlock). The pending PRs add a fourth (discovery: trending and popular cards) and a fifth (nights in). The core step that makes Lore different, *who was there*, is the last and optional one.

### Recommendations, ranked by impact vs. effort

| Rank | Change | Impact | Effort | What it removes |
|---|---|---|---|---|
| **1** | **Rank the night, not every stop.** Keep the Loved/Fine/Not great take plus pairwise for the night only. Stops get a star (the highlight) and nothing else. Spots stop being category leaderboards. | **High**: about 10–12 fewer taps per night (about 45%); removes the most Beli-like mechanic; reveal comes sooner | **M**: `RankSession` venue stage, stop-score unlock, Spots scores, Edit-night forced stop ranking | Stop triage and compares, stop-score unlock, forced stop re-rank in Edit night |
| **2** | **Move "Who was there" onto the log screen**, above stops: people avatars, typed names merged in. Tagged people get the "tagged you" push as soon as the night posts. | **High**: puts the identity first; more tags means more of the growth loop | **S–M** (much of it exists in the people-icons branch) | The separate post-reveal step |
| **3** | **Cut the Beli/gamification layer:** Want to try (5 entry points), friend leaderboard, badges, weekly recap, streak tiles, band and category bars, Get started, taste tags, share nudge. Hide them (`#if` or a flag) before deleting the code. | **High**: Profile goes from 17 blocks to about 5; feed cards lose 2 controls; about 2,600 lines stop shipping | **S** | ~12 surfaces |
| **4** | **One shared night page.** Merge Night recap + Compare + "Rank it too" into the night page. People on it "Add yours" (rank, add photos and a stop) instead of creating a copy. Its group verdict replaces "Compare your ranks". | **High**: fixes duplicate feed posts and duplicate "logged a night" pushes for one night; becomes the home for lore lines | **M–L** (server: a copy becomes a participant) | 3 surfaces, `RankedCopies` bookkeeping, 2 extra share images |
| **5** | **One morning ask, permissions in context.** Delete the "Here's last night" debrief cover. Keep one ask per night ("Out last night?" or the detected-visit card), using #198's arbitration rule; later the auto-draft card replaces it. Move the location prompt out of app launch to after the first logged night. Show the notification card in one place. Digest "logged a night" pushes. | **Medium–High**: week-1 interruptions drop from about 20 to about 8 | **S** (digest: M, server) | 2–4 full-screen covers and about 8 pushes a week |
| 6 | **Feed card diet + header:** remove Save and Save-a-stop; Share and Report go into ⋯; one photo strip; Invite and Find Friends become one header icon; Suggested row moves into Find Friends. | Medium | S | about 6 controls per card, 2 feed blocks |
| 7 | **Profile = your people + your nights:** header (Edit and privacy only in Settings), 3 tiles, "Your people", then the ranked Nights list inline (from #191). | Medium | S (with #191) | 2 duplicate entries, pushed screens |
| 8 | **Progressive unlocks:** Places (Spots + Map + detail) after 10 nights; Search after 20; Year in review in Dec–Jan; one score unlock at 5 nights, shown only on the reveal. | Medium | S | Empty Beli-like surfaces in week 1 |
| 9 | **Edit night reuses the log screen.** | Low–Medium | M | about 400 lines of duplicate form |
| 10 | **Close #198** except author spread and prompt arbitration; **trim the people-icons branch** to one "+" sheet and one invite. | Prevents about 6,000 lines of new surface | S | – |

### Is an essential feature missing?

There is one: **the return signal on a shared night.**

When you tag Sam and Ben, nothing on main tells you when they have ranked it. The push service has only two kinds, `friend_night` and `night_tag`. The comparison only exists if you go and look (Feed → "Compare your ranks", or Nights → night → "Compare with friends"). Meanwhile their "Rank it too" creates a *separate* night: a separate feed post and a separate "logged a night" push to their followers. So the loop *log → tag → friends add theirs → see where it landed for each of you* has no last step. That last step is the whole "night with your people" identity.

The minimum to build:
- One push and one feed card per night: **"The verdict is in"**, sent when a tagged person ranks it. It opens the comparison.
- Copies of the same night collapse into one feed post.

Everything else in the proposal (lore lines, crews, auto-draft, on-this-night) is valuable but not essential for the loop.

Nothing else essential is missing. Logging, ranking, sharing, the feed, comments, likes, follow, report/block and invite all exist. The app's problem is surplus, not gaps.

---

## Proposed simpler app

**Tabs: Feed · + · You** (same 3 slots). About 21 screens, up from none to 3 more as they unlock, vs. 39 today.

**Feed**
- Header: "lore" + one people+ icon (Find Friends: search, contacts, invite).
- One morning card at most: "Out last night?" or the visit/auto-draft card.
- "The verdict is in" cards for nights you were on.
- Night cards, one per night however many people added to it:
  - who (people avatars) and when, title
  - route with the starred stop, the lore line if any
  - photos
  - score/verdict, like, comment, ⋯ (Share card, Report)
- First run: Sync contacts / Search, example night, Invite.

**+ Log a night** (3 screens)
1. **The night**: when · **who was there** (avatars, add friends or contacts, type a name) · stops (search, star the best one; time optional) · photos · optional one-line lore.
2. **How was it?** Loved it / Fine / Not great, then 0–4 "which was better?" against your nights.
3. **Reveal**: #N (score after 5 nights), climb line, Share the card / Done.

**Night page** (own or shared; opens from feed, You, push)
- Header and people.
- **Group verdict**: each person's rank; "Add yours" if you were there. Their ranks show once you add yours.
- Overlapping nights link by default, with one-tap Leave (**decide with Ben**).
- Route, photos from everyone, comments.
- Share card.
- ⋯ Edit (same form as Log), Re-rank, Delete.

**You**
- Header: avatar, name, gear.
- 3 tiles: Nights · #1 night · People.
- **Your people / crews**: who you go out with most, and best nights together.
- **Your nights**: the ranked list inline (sort: best/newest).
- *Unlocks later:* Places (spots + map, after 10 nights), Search (after 20), Year in review (Dec–Jan).

**Friend profile:** header, Follow, nights together, their nights.

**Invites:** one link per night. It opens the night on the web without the app, and joining puts the night on their profile. This replaces the per-person texting step, the QR code, "ask a friend" and the phone form.

**Streak (decide with Ben):** keep one weekly streak, shown only on the reveal, or none.

**Settings:** Edit profile · Private account + Follow requests · Blocked · Notifications · Appearance · Help · Log out · Delete account.

**Notifications (at most):** tagged you · verdict is in · friends went out (daily digest) · "Out last night?" (one per night).

**Permissions:** notifications after the first follow; location after the first logged night (one explainer, one ask); contacts only from Find Friends or "who was there".


---

## 6. Checked against apps that work (added Dec 12, evening)

| App | What it does | What it changes for Lore |
|---|---|---|
| **Strava** | Activities recorded together show as one feed post with one map and everyone listed. Overlap is detected automatically, anyone can leave the group, and a privacy setting controls it. A friend who didn't record can be added and gets the activity on their profile. | Confirms one shared night page and one card per night. **New:** link overlapping nights by default with one-tap Leave, instead of asking (decide with Ben; privacy). Added people get the night when they join (#197). |
| **Partiful** | Guests open the invite link and RSVP without the app; seeing who's going builds hype. | **New:** one night link that opens on the web and shows who was there. It replaces the per-person texting loop, the QR code and "ask a friend" in the people-icons branch. |
| **Beli** | A gut take (liked / fine / didn't), then "which was better?" until the place is placed, one restaurant at a time. Friends can be tagged in the rating. It sells weekly-streak restores. | Confirms ranking the night only, with people on the log screen. **Open:** one weekly streak on the reveal, or none (decide). Still skip Beli's map, leaderboards, match % and want-to-try. |
| **Letterboxd** | "+" logs a film with date, rating and review in one sheet. The diary is the profile; year in review comes later. It has a watchlist. | Confirms the lore line as a field, not a step, and the nights list as the profile. Year in review stays a seasonal unlock. Lore still skips a watchlist: that's discovery, not your people. |
| **BeReal** | One notification a day; you see friends' posts after you post. It goes quiet when a friend group stops posting. | Confirms at most one prompt a day. **New:** the group verdict unlocks when you add yours. Retention has to come from your people, not from the ping. |

**Net change to the proposal:** no new screens. Three changes replace existing pieces: verdict-after-you-add (replaces showing Compare to anyone), overlaps link by default (replaces the add/link prompts), and the web night link (replaces 4 invite paths). Two items go to the decision session: default linking, and one streak or none.
