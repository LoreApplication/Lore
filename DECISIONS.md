# Decision session: Noah + Ben

The inputs are on this branch:
- `audit/AUDIT.md` and `audit/app-map.png`
- `mockups/lore/PLAN.md`
- `mockups/lore/sheet-*.png`
- `mockups/sheet-*.png` (engagement + place picker)
- `mockups/ALGORITHMS.md`

Rule: every new piece names what it replaces. Bugs beat features. NYE scope is capped.

## 1. Identity
- [ ] Is "the night with your people" (shared nights + group verdict + lore lines) Lore's identity, distinct from Beli's per-venue ranking?
- [ ] Is the X factor loop right? Night drafts itself → tag friends (invite) → verdict → share card → new users.

## 1b. Overlapping nights (the X factor's core)
Design: `mockups/overlap/MODEL.md`, `www-A-route-faces.png`, `sheet-whowaswhere.png`, `card-group-A.png`.
- [ ] Your night stays yours. People are tracked per stop (reusing `night_tags.stop_id`). "+ Add to my night" is the only new verb. Same-place, same-time stops link automatically between friends.
- [ ] Display: **A, route with faces** (recommended) vs B, presence dots vs C, subway map. Noah found C too complex.
- [ ] Replaces Rank it too's full-night copy and the Compare list. Existing copies are backfilled.
- [ ] Build status: #204 migration (behind flag) and the overlap app branch (behind flag `overlappingNights`).

## 2. Simplify (audit top 5)
- [ ] **Rank the night, not every stop.** Keep a star for the best stop. About 45% fewer taps. Reverses the earlier "stops always ranked" decision.
- [ ] **Move "Who was there" onto the log screen**, above the stops.
- [ ] **Cut or hide the Beli and gamification layer:** Want to try, leaderboard, badges, weekly recap, streaks, stats bars, Get started, taste tags, the share-public nudge. Hide first, delete later.
- [ ] **One shared night page** replacing Night recap, Compare and Rank it too. This also fixes the duplicate posts and pushes.
- [ ] **One morning ask per night**, location permission asked in context, and "logged a night" pushes sent as a daily digest.

## 3. Open PRs
- [ ] #201 engagement core migration: apply? Enable pg_cron, or use a scheduled Edge Function?
- [ ] #198 spread rule: at most 2 posts per author in the top 10, or no more than 2 in a row? "People you might know" above the feed or after the 2nd night? Hint copy: "a few friends" or exact counts?
- [ ] **#191 profile:** keep the reorganization; drop the taste-match ring, the badges row and the 4-tab bar?
- [ ] **#198 feed:** keep only the per-author spread and the one-morning-prompt logic; close the rest (trends, hints, Stayed in, the trends setting)?
- [ ] **Backend:** merge only `ranked_feed`, `suggested_follows` and `who_was_there_suggestions`; shelve the rest?
- [ ] **#200 people:** one "+" sheet and one invite. QR and "ask a friend" stay off.
- [ ] **#185 share card:** keep (it removes the theme picker). Decide its order with #190.

## 4. NYE launch cut (max 3)
Candidates:
- shared night page
- group verdict
- lore line (needs a new `night_moments` table; nights have no note field)
- auto-drafted night
- NYE as a dated verdict

## 5. Voice
- [ ] Band labels: keep the current set (Beli-like), or switch to B "Great night / Good night / Meh" (recommended) or A "All-timer / Good time / Not it".
- [ ] Rank-first display ("#3 of your nights" big, score small)?
- [ ] Rename the "Crew" badge, or cut it with badges.

## 6. Privacy calls
- [ ] Verdict share card: friends' names only for public accounts, "+1" for everyone else?
- [ ] Verdict shows once at least 2 people have ranked: reveal when everyone is in, or after 48 hours?

## 7. Later list (post-launch)
Crews and Best nights together, On this night, Lore drop (Live Activity), friend moment prompt, superlatives, song of the night, place picker extras (map mode, photo places, next stop).

## Added after checking against Strava / Partiful / Beli / Letterboxd / BeReal (see audit/AUDIT.md §6)
- **Overlapping nights link by default, with one-tap Leave** (as Strava groups activities), or ask first as #205 does now? Privacy: it needs a setting like Strava's.
- **One weekly streak, shown only on the reveal** (Beli sells streak restores), or no streaks at all?

## Dec 12, 7:54 PM: Noah signed off on all the cuts in audit/AUDIT.md (§3, §5, §6 and the app map)
Waiting on Ben's OK. Still open: one weekly streak or none; overlapping nights linking by default.
Build order (nothing merges without Ben):
1. Rank the night only (stops get a star). Independent, started now as a draft.
2. Profile cuts inside #191 (taste match, badges row, Get started, stats bars, leaderboard, Want to try), after the in-flight #191 work.
3. Feed card diet and Save buttons, after #198 settles. Close #198 except author spread and prompt arbitration.
4. Who was there on the log screen. Trim #200 to one "+" sheet and the night link.
5. Shared night page plus verdict (needs SQL, Ben's side).
6. One morning prompt; permissions in context; "logged a night" digest.

- 7:58 PM: badges are NOT cut (they matter to Ben). Keep them, reshaped: a compact earned row or stamps on the night card. Decide with Ben.

## Ben's picks (Dec 13, 5:57 PM, via Build)
Identity: yes, all in. Cuts: yes, except some (he'll tell Noah which). Stops stay ranked (#213 = No) → capped to 4 taps per stop and made fun. No suggested gut take. One weekly streak, on the reveal only. One morning prompt a day: yes. Profile direction: yes. Badges: B2. Card v2 + cover: yes. Overlapping nights: yes, linking automatically + one-tap Leave + a privacy setting. Try this night: yes, straight to the share sheet. Rating names: Great night / Good night / Meh; rank shown big. Feed: never more than 2 in a row. pg_cron: yes. Launch: keep all the features. Merge OK: #187 #179 #184 #183 #200 after fresh runs. DB: Code Bot applies #189 #197 #210 now, #201 #204 after (asked to hold those two for the tweaks). #201: keep 1 mutual, update the docs promise. Ben's side owns the invite-code profanity filter and onboarding imports.
- 6:00 PM: Noah: "go with what he says, we're on the phone and are aligned." Ben's picks are final. Launch keeps all six: shared night page, group verdict, lore line, night writes itself, overlapping nights, NYE as a dated verdict. Build queue after the current agents finish: lore line field on the log sheet → NYE dated verdict → night writes itself (auto-draft) → shared night page + verdict (needs SQL, Ben's side).
