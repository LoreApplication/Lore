# Consultant launch package: audit (Dec 9, 2026)

## Summary for Ben

The Consultant's writing is good, and its tone is mostly right for Lore. Where it went wrong, it described an app a bit different from ours. It invented four things:
- sharing a night as a web link (we share an image card);
- a "top ten";
- pushes we don't send (friend joined, recaps, streak reminders, weekend prompts);
- a "nearby spots" screen.

It also wrote Lore as a New York app, when nothing in the app is New York-specific, and its App Review and FAQ paths were guesses ("Settings > Account > Delete Account", "open their profile and Block").

Checking it against the code also turned up mistakes in **our own** docs, now fixed:
- The App Store description and reviewer notes said you can report or block "from their profile". You can't: report and block live in the ••• menu on a night in the Feed or on the map, and next to a person in Find Friends.
- They also said comments can be reported. There's no report button on comments.
- The privacy policy said you can delete your nights. The app has no way to delete a single night.
- The reviewer notes said "Always" location is optional. The app only ever asks for While Using.

I kept the Consultant's accurate lines and folded them in where they fit. I fixed what was wrong, and moved every legal question into open-item tables instead of answering it. **Badge copy was excluded on Ben's decision.** It isn't audited, restored or added anywhere.

Docs only: no Swift, strings, SQL, migrations or Xcode project changed. Facts come from the code on `main` (`415e780`). Paths were read from the code, not tapped through in a running build.

## Where everything went

| Deliverable | Now lives in |
|---|---|
| 01 Competitive teardown + positioning | [competitive-teardown.md](competitive-teardown.md) (new) |
| 02 App Store listing | [app-store.md](app-store.md): Listing copy (description updated, alternates table), App Privacy table rows, Review-readiness checklist, Screenshots (alternate captions) |
| 06 App Review notes | [app-store.md](app-store.md): Reviewer notes |
| 03 Empty states, errors, microcopy | [copy-review-empty-states-errors.md](copy-review-empty-states-errors.md) (new) |
| 04 Push notifications | [push-notifications.md](push-notifications.md): new "Copy library (for review)" section |
| 05 Privacy policy | [privacy-policy.md](privacy-policy.md), plus "Open items for legal review" |
| 05 Terms | [terms.md](terms.md), plus "Open items for legal review" |
| 06 Support FAQ | [support-faq.md](support-faq.md) (new) |
| 07 TestFlight QA | [testflight-qa-checklist.md](testflight-qa-checklist.md) (new); [release-checklist.md](release-checklist.md) unchanged and linked |

---

## 01 Competitive teardown

**Wrong or risky** (claims about Lore; the competitor claims are the Consultant's own and still unverified):
- "Opportunity: Shareable reveal cards and web links that work without an installation." The share card exists, but **night web links don't**. The only web page is the invite page.
- "Opportunity: A memory map showing nights, companions and rankings at each venue." Presented as new. Lore already has Profile → Map of places (Mine / Friends) and a spot page listing every night there.
- "Opportunity: Let friends save or recreate an entire itinerary." Saving a friend's night to Want to try already exists. Recreating it stop by stop doesn't.
- Positioning lines 1, 3 and 5 use "lore" in lowercase as a common noun, which the style guide rules out.

**Changed:** kept the teardown text, added a "Lore today" line under each opportunity, and noted the style question on each positioning line.

**Human decides:**
- whether "Good nights deserve good lore." is the brand tagline (it needs a style-guide exception);
- whether to position Lore as a New York app.

## 02 App Store listing

**Wrong, invented or risky:**
- "Share a night with a simple link. Your friends can see it even if they haven't joined Lore yet." Invented: nights are shared as an image only.
- "find out which nights make the top ten" (promo 3) and the screenshot headline "Did it make the top ten?". Lore has no top ten.
- "Lore is where New York keeps its nights out", "BUILT FOR NEW YORK", "start building your own history of New York", and the keyword `nyc`. Nothing in the app is NYC-specific (place search has no region; no NYC strings in code). This is a product claim, not just a launch market.
- "Compare each new night against your past favorites". It compares against nights in the same group (Loved it / It was fine / Not great), not your favorites, and stops are ranked too. That detail is also changing in the rework.
- "Discover your friends' favorite spots and highest-ranked nights". A friend's profile shows their nights, not their top spots.
- "Choose who can see your activity with account privacy controls." Roughly true, but vague. Nights are only ever shown to followers; private accounts add approval for new followers.
- Keywords: `ranking` repeats the subtitle's "ranked"; `goingout` isn't a search term; `social`, `city` and `weekend` are weak. The set is 97 bytes, under the limit, but weaker than the current one.
- Version 1.0 "What's New": App Store Connect doesn't ask for release notes on an app's first version (check when filling it in), so this isn't needed. It also says "New York".
- All five subtitles (18–29 characters) and all three promo lines (128–148) are within limits. Limits weren't the problem; accuracy was.

**Our own mistakes, found while checking:**
- The description said "Report or block anyone from their profile" and "delete your account anytime from Profile". Wrong: report and block are in the ••• menu on a night or in Find Friends, and delete is in Settings.
- It said "remind you the next morning". The app shows a screen when you open it; there's no notification.
- It said "Loved, Fine or Meh". The app's fixed labels are Loved it / It was fine / Not great.
- It still left out private accounts and follow requests (#43, live).
- The note said leaderboards are hidden. Only the feed leaderboard is hidden; Profile → Friend leaderboard is live.
- The review-readiness checklist said comments can be reported and people can be blocked "from profiles". Neither is true.

**Changed** (in `app-store.md`):
- **Description** rewritten in place on the existing base. It's now 1569/4000 characters (was 1251), counted with the same Python method, which reproduces the old 1251.
- **Two Consultant lines folded in:** "Was last night better than your birthday?" and "The best recommendations come from people you actually know." Also "Know someone on Lore? You know what to do." and "send it to the group chat".
- **Unchanged:** subtitle (24/30), promotional text (156/170) and keywords (97/100 bytes), recounted.
- **New alternates table** of accurate Consultant subtitles and promo text, with counts, for Noah's pick.
- **Screenshot captions:** three accurate Consultant alternates listed.
- **App Privacy table:** the rows now name Want to try coordinates, "Who with?" names, bio, taste tags, follows, follow requests, blocks and reports. These are all inside categories already declared, so there's no manifest change.

**Human decides:**
- the New York positioning;
- the subtitle and promo pick;
- whether to mention the friend leaderboard;
- whether "Every stop and every night starts as Loved it, It was fine or Not great" still holds **after the ranking rework**. The "RANK IT" paragraph is marked to recheck.

## 03 Empty states, errors and microcopy

**Wrong, invented or risky:**
- "No nearby spots … / Explore nearby". No such feature.
- "Private profile: … Connect with this person to see their nights and favorite spots. / Add friend". Lore uses Follow / Requested, and friend profiles don't show spots.
- "Username: … / Edit username". Usernames can't be changed after signup.
- "Invite: … ask your friend for a new one". Each person has one code; there's no "new one".
- "Session: Time to sign back in … / Sign in". There's no general session screen (the app refreshes the login silently), and Lore says "Log in", not "Sign in".
- "Breached password …". It can't happen today: Supabase's leaked-password protection is off, and the app would show "Something went wrong." even if it were on.
- "Top ten: Straight into the top ten." and "Outside top ten: …". There's no top ten.
- "Deletion: Remove this night?" You can't delete a night.
- "Comparison: Which night would you relive?" The same screen compares stops, and "Which was better?" is the product's core line.
- "start building your lore" and "Save: One for the lore." Lowercase "lore".

**Changed:** new [copy-review-empty-states-errors.md](copy-review-empty-states-errors.md). It sets each Consultant line next to the real string and file, with a verdict (keep / adopt / adapt / drop). It adds the real states the Consultant missed (map with no places, password length, the Nights list with no empty state) and a list of eight engineering follow-ups. Two of those are real bugs in today's copy: a bare `HTTP <status>` can reach the user, and the Nights list has no empty state. No Swift was changed.

**Human decides:**
- the first-night and new-#1 reveal lines (**recheck after the ranking rework**);
- "One for the lore." (style exception);
- whether to take the follow-ups.

## 04 Push notifications

**Wrong, invented or risky:**
- Only two pushes exist: "{username} logged a night" and "{username} tagged you in a night". Their triggers are written but not yet applied (see that doc's Status).
- **No trigger exists** for anything else in the library: friend joined (01–04), friend ranked a favorite (09–12), streak reminder (13–16), weekly recap (21–24), invite accepted (25–28), Friday/Saturday (29–36), inactive (37–40). There's also no scheduler of any kind.
- Every scheduled or marketing push would break the promise on the in-app card, "Only about people you follow. Nothing else.", and the Settings footer.
- `{firstName}`: Lore has no first name. Pushes use the username.
- 08 "shared a memory with you" misdescribes a tag.
- 28 "You and {firstName} are now connected": an invite creates a one-way follow.
- "Friend joined" can't work as written: contacts are matched and never stored, so the server doesn't know who has your number.
- The Consultant's own rule, "Only send claims supported by actual events", is right, and most of its library breaks it today.

**Changed:** new "Copy library (for review)" section in [push-notifications.md](push-notifications.md). It has:
- rules for any push copy;
- an "Exists today" table with today's copy and accurate alternates (05, 06, 07);
- a "Proposed (no trigger exists)" table: the lines worth keeping, what each trigger would take, and whether it breaks the promise;
- the delivery rules, checked.

Also fixed one stale status word in that doc: "#43, open" → "#43, merged".

**Human decides:**
- whether Lore sends any non-friend pushes at all (that means changing the card's promise and adding an in-app switch);
- whether to clip push bodies to 90 characters.

## 05 Privacy policy and terms

**Wrong or risky in the Consultant draft:**
- "We collect your name, username, email address and phone number for invites". The phone number is optional and is for friends finding you, not invites.
- "We also collect basic analytics events about how you use Lore." **False.** There are no analytics: no third-party SDKs at all, and no usage events. The only telemetry is crash and error reports.
- "We use Supabase for hosting and Apple Push Notification service". It misses **Apple Maps**: what you type in place search goes to Apple, and so does the location of a place Lore noticed (`LocationManager` asks Apple's geocoder for its name). Our own policy missed it too.
- "A night shared through a web link may be accessible to anyone who receives the link, including people without Lore." (privacy) and "A web link may be forwarded beyond your intended audience." (terms) No night web links exist. The forwarding risk is real, but it's about the share-card image.
- "You can make your account private and block users". Correct.
- Otherwise the draft is mostly `[LAWYER]` placeholders, and it ignores the existing policy's real operator, date, contact and 13+ age.

**Our own mistakes, found while checking:**
- "Edit or delete your nights". There's no delete-a-night.
- It said nothing about:
  - reports being kept after account deletion;
  - "Who with?" names, which can be about people who don't use Lore;
  - profile basics being visible to every signed-in user;
  - public photo links;
  - follow requests, blocks and Want to try locations.
- The location section implied background detection by default; the app only asks for While Using.

**Changed:**
- **[privacy-policy.md](privacy-policy.md):** same date, operator and contact. Corrected the items above and added a Security section from the Consultant draft. A new "Open items for legal review" table (L1–L14) keeps every Consultant `[LAWYER]` question, each with what the repo shows; none is answered.
- **[terms.md](terms.md):** same date, provider and contact. Added the Consultant's accurate sections: "Rankings and places", "Sharing" (rewritten for the image card), and the extra acceptable-use rules (spam, minors, private info, getting around privacy or blocks). Also an availability sentence and the in-app delete path. A new "Open items" table (T1–T10) keeps every `[LAWYER]` question. Sections 6–11 are now 8–13; nothing in the repo linked to them by number.

**Human decides (legal; for counsel, not answered here):**
- the legal entity;
- a new effective date and how users are notified;
- legal bases;
- retention periods, including reports kept after deletion and error-report retention;
- whether public photo links are acceptable at launch, or `night-photos` must go private first;
- vendor contracts and hosting region;
- the age policy (13+ with no age check, alcohol references);
- rights-request process;
- moderation, appeals and DMCA;
- Apple EULA terms;
- arbitration.

**Product decides:**
- whether to build night deletion and tag removal, or promise them by email.

## 06 Support FAQ and App Review notes

**Wrong, invented or risky:**
- Every navigation path was a guess, and most were wrong:
  - "Settings > Account > Delete Account": it's Profile → gear (Settings) → Delete account, the last row.
  - "Reporting: open a user profile or eligible content and select Report" and "Blocking: open a user profile and select Block": profiles have no menu; use the ••• on a night or in Find Friends.
- "Share a night using its web link": image only.
- "Connect with people you know through Lore's friend features": it's Find Friends → search or Sync contacts → Follow.
- "ask a friend for an invite code": true, but the invite link fills it in for you.
- "Suggested review flow: … test sharing" leaned on the web link.
- Good: "Reviewers can access the app without obtaining a personal invitation using the supplied review credentials." That's kept.

**Changed:**
- **New [support-faq.md](support-faq.md):** 19 answers. Every `[PRODUCT CHECK]` is resolved from the code: re-ranking exists, tags can't be removed, what non-followers see, exact block, report and delete paths. Added answers for single-night deletion, notifications, password reset and location.
- **Reviewer notes** in `app-store.md`: rewritten with the Consultant's opening summary and suggested path, corrected. They now cover location (While Using only), notifications, the real report and block menus, and the delete path.
- **Review-readiness checklist** (in `app-store.md`), new items:
  - the reporting gap
  - the "Always" location string
  - the demo account needs a redeemed invite and some follows
  - the live support page's wrong delete path

**Human decides:**
- **Reporting gaps (App Review guideline 1.2):** comments and profile pages have no Report or Block. Add them before submission, or accept the risk.
- **The "Always" location string:** the app never asks for it. Keep it and add an ask, or remove it. Also check that visit detection works with While Using.
- Whether to promise tag removal and night deletion by email in the FAQ.
- **The live support page** (gh-pages `index.html`) says "open Profile and tap Delete account under Log out". That was read from `origin/gh-pages` during this audit and isn't on `main`. Fix it there.

## 07 TestFlight QA checklist

**Wrong, invented or risky:**
- "Try invalid, expired, reused codes": codes don't expire, and one code is used by many people. The real risk it missed: `LOREDEV` must fail outside Debug builds.
- "breached password": only possible once the dashboard switch is on.
- "Expected: authorized nights, top places appear" (friend profile): no top places there.
- "Share night link … opens in Safari without app installation" and "revoked links": no night links.
- "Try duplicate tags, … removed tags": tags can't be removed.
- "Test direct links, cached screens, tags and search results" (private toggle): there are no direct links, and private accounts still appear in search on purpose.
- Good, and kept:
  - the two-account setup
  - offline, midnight and time-zone edge cases
  - the appearance check (the Light / Dark / Match system setting exists)
  - the bug template
  - the release gate

**Changed:** new [testflight-qa-checklist.md](testflight-qa-checklist.md):
- 16 flows with expected results matching the app, exact strings to look for, and the rework note on ranking;
- added flows for notifications, contacts and location;
- links to `release-checklist.md` (unchanged) and the feature docs' two-account tests.

**Human decides:** items 04 and 05 (ranking and reveal) need a **recheck after the ranking rework**.

---

## How this was checked

- Read all seven Consultant files and every doc named in the job, plus `docs/security-advisors.md`, `docs/leaderboards.md` and `docs/ranking-engine-spec.md`.
- Searched the code on `main` for:
  - every feature and string quoted here
  - the `ModerationMenu` call sites
  - the `push-notify` function's notification kinds
  - the permission strings in `project.pbxproj`
  - the location permission calls
  - delete-night and tag-removal API calls (none)
  - NYC references (none)
  - the PR #104 diff (on-device timing only)
- Character counts were checked with Python. Subtitle 24, promo 156, keywords 97 bytes, description 1569. Consultant alternates: 23, 29, 24 and 128.
- Not done:
  - no build and no simulator (docs only)
  - nothing tapped through in a running app
  - no database queried
  - `gh` not used
