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

## 2. Simplify (audit top 5)
- [ ] **Rank the night, not every stop.** Keep a star for the best stop. About 45% fewer taps. Reverses the earlier "stops always ranked" decision.
- [ ] **Move "Who was there" onto the log screen**, above the stops.
- [ ] **Cut or hide the Beli and gamification layer:** Want to try, leaderboard, badges, weekly recap, streaks, stats bars, Get started, taste tags, the share-public nudge. Hide first, delete later.
- [ ] **One shared night page** replacing Night recap, Compare and Rank it too. This also fixes the duplicate posts and pushes.
- [ ] **One morning ask per night**, location permission asked in context, and "logged a night" pushes sent as a daily digest.

## 3. Open PRs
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
