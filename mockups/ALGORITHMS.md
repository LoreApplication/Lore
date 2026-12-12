# Lore engagement features: how they rank and what they may use

Mockups are in this folder (sheet-feed, sheet-prompts, sheet-people, sheet-privacy). This note covers what each feature computes, where it runs, and what it is never allowed to use. Nothing here is built yet.

## 0. Shared plumbing

**One job, small tables.** A `pg_cron` job runs `lore_private.refresh_engagement()` every 20 minutes (anywhere in 15–30 is fine). It only touches **active users** (opened the app in the last 14 days) and only rows changed since the last run. It writes small per-user tables that the app reads with one indexed `select … where viewer_id = auth.uid()`:

| Table | Rows per user | Index |
|---|---|---|
| `feed_rank(viewer_id, night_id, score, reason)` | ≤ 50 | `(viewer_id, score desc)` |
| `feed_hints(viewer_id, kind, payload jsonb, valid_until)` | ≤ 5 | `(viewer_id)` |
| `follow_suggestions(viewer_id, candidate_id, tier, score, reason_code, reason_args)` | ≤ 30 | `(viewer_id, tier, score desc)` |
| `tag_suggestions(viewer_id, candidate_id, kind, n)` plus `tag_pairs(viewer_id, a, b, n)` | ≤ 20 + ≤ 200 | `(viewer_id)` |
| `trend_impact(user_id, people_helped_30d)` | 1 | PK |

Contributor lists behind trends live in `lore_private` and are never readable by `authenticated`. All tables are owner-only under RLS. **The phone never ranks more than 50 rows**; it only re-sorts what it is given (recency decays while the app is open, and it drops a card you just dismissed).

**Tunable thresholds.** Every number below lives in `public.algo_params(key text primary key, launch_value numeric, later_value numeric, pinned boolean, note text)`, read by the job on every run, so they change without an app release. **Auto-raise:** the job computes weekly active users per city (`city_wau`). When a city passes `auto_raise_wau` (suggest **1,000**), that city uses `later_value` for every key. `pinned = true` keeps a key at its launch value regardless. City = a small `metros` table of bounding boxes; a user's city comes from the stops on their own recent nights.

| Key | Launch | Later | Meaning |
|---|---|---|---|
| `trend_public_min_people` | 1 | 1 | Public nights need no privacy minimum (quality knob only) |
| `trend_private_min_people` | 3 | 5 | Distinct people needed before private nights may count |
| `trend_private_min_unfollowed` | 2 | 2 | Of those, how many the viewer must NOT follow |
| `trend_venue_min_people` | 5 | 5 | Below this, show the neighborhood only, never the venue |
| `trend_window_days` | 14 | 7 | Window for private-inclusive trends |
| `wyo_min_friend_nights` | 1 | 2 | Visible friend nights needed for "Were you out?" |
| `hint_min_friends` | 1 | 1 | Friends needed for the "went out last night" hint |
| `wyo_backoff_after` | 3 | 3 | "Not this time" in a row before backing off to weekly |
| `suggest_dismiss_days` | 90 | 90 | How long a × on a suggestion lasts |
| `auto_raise_wau` | 1000 | — | City WAU that switches to later values |

## 1. Feed ranked by relevance

**Candidates:** nights from the last 14 days that `can_see_night()` allows for the viewer (people they follow, plus nights they are tagged on), minus blocks in either direction. A SQL view `feed_candidates_v` with indexes on `nights(user_id, date desc)` and `night_tags(tagged_user_id)`.

**Score** (0–1 each, weighted):

| Signal | Weight | How |
|---|---|---|
| Recency | 0.30 | `exp(-age_hours / 36)` |
| Closeness to author | 0.25 | nights out together in 90 days (cap 5) × 0.6 + viewer's likes/comments on the author in 60 days (cap 10) × 0.4 |
| You were there | 0.15 | viewer tagged on it; also pinned into the top 3 for 48 h |
| Quality | 0.10 | night bucket loved, a starred stop, has photos |
| Social proof | 0.10 | log(1 + likes and comments from people the viewer follows) |
| Novelty | 0.10 | a place the viewer saved to Want to try, or has never logged |

Diversity: at most 2 nights per author in the top 10. Hint cards are slotted by the server: friends hint at the top (or the "Were you out?" card, never both), one trend card after the first night, the People-you-might-know row after the second night, at most once per session.

## 2. "N friends went out last night" hint

Count = distinct authors (not the viewer) of nights dated last night (viewer's local evening, same after-midnight rule as `nightOfDate`) that the viewer can see. Shown when count ≥ `hint_min_friends`. "1 friend" / "N friends". The job stores the night ids with the count, so tapping opens exactly those nights and the number always matches. Valid until 6 PM. Dots are color only, never an avatar or photo.

## 3. Place trends (anonymous)

**What counts as a love:** a stop with bucket `loved`, a starred stop, or a stop on a night with bucket `loved`. Grouped by venue (`place_key`) and by neighborhood (normalized `stops.area` within the city; geohash-6 when `area` is empty).

**Trend score:** loves in the window ÷ (weekly average over the previous 8 weeks + 1). Kinds: *Trending in {area}* (top rising in the viewer's city), *New neighborhood for you* (an area the viewer has never logged), *Near places you love* (venue within ~600 m of a venue the viewer loved).

**Two kinds of input, different rules:**

- **Public nights** (public night on a public account): already public, so no privacy minimum (`trend_public_min_people`). A trend built only from these may name the venue.
- **Private nights** (visibility private, or any night on a private account): may only add to a trend when, **for this viewer**, the trend has ≥ `trend_private_min_people` distinct people (launch 3, later 5), at least `trend_private_min_unfollowed` of them people the viewer does not follow (so it can't be traced to a friend), inside `trend_window_days` (launch 14, later 7). If those fail, the trend falls back to its public-only count, or is not shown.
- **Venue vs neighborhood:** a venue name appears only at ≥ `trend_venue_min_people` (5) distinct people. Below that the card names the neighborhood only and says "A few people" (no exact count).
- Always: place-level only. Never names, faces, photos, friend counts or times. Time is a coarse window ("last weekend", "this month", "lately").

**Opt-out and reciprocity.** `users.include_in_trends boolean default true` ("Include my nights in anonymous trends"). Off removes all of that user's nights from every anonymous aggregate (Trending, New neighborhood, Near places, Popular on Lore) and, reciprocally, that user receives no anonymous trend cards. Friends' favorites still show, because they come from nights the user can already see.

**Cold start** (no trend passes): first *Your friends' favorites* (venues loved on ≥ 2 nights the viewer can see in 60 days, not yet logged by the viewer), then *Popular on Lore this month* (most-loved venues on public nights in the viewer's city, opted-in users only).

**Impact line** ("Your nights helped 14 people find a new spot this month"): computed in the same job. For each user, distinct other people in the last 30 days who tapped Want to try on, or logged a first visit to, a trend whose contributor set included that user. Hidden at 0. Counts only; never who.

## 4. "Were you out?" and Stayed in

**Eligible** when all hold: the viewer has not logged a night for last night, has not answered "Stayed in", has had no prompt today, and either ≥ `wyo_min_friend_nights` visible friend nights happened last night or the existing night-window signal fired (app backgrounded 6 PM–4 AM). Friend nights counted only from nights the viewer can see; private nights never counted. Copy: "A friend went out last night" for 1, "A few friends" for 2+.

**One per day, across every channel.** A `daily_prompts(user_id, night_date, channel, answer)` row with `unique(user_id, night_date)` gates the push, the in-feed card and the existing Morning debrief. The push replaces the current local 11:00 "Out last night?" reminder (cancel the local one when the server one is scheduled), sent at 11:00 local. Answering anywhere clears it everywhere. After `wyo_backoff_after` "Not this time" in a row, drop to at most one a week for 3 weeks. The Notifications setting turns it off.

**Stayed in.** `stay_ins(user_id, night_date, kinds text[])`, owner-only RLS, unique per night, deleted with the account. Never posts, never in any count, trend or friend-facing surface. The week streak treats a week with a stay-in and no night as **kept**: it doesn't break the streak and doesn't add to it (moon in the strip). This changes `NightStats.weekStreaks` and `recapWeekStreak`, so it needs LoreCore tests per AGENTS.md. The confirmation only says "Your streak's safe" when there is a streak to keep; otherwise "Recharged. Nights in count too."

## 5. Suggested follows

Score = tier base + in-tier score; top 30 stored, refreshed by the job and marked dirty on follow/unfollow/block.

1. **Out together** (base 300): nights the viewer can see where both are tagged, one tagged the other, or a linked copy exists (`tagged_from_night_id`). 20 per night + recency. Reasons: "You were out together 3×", "Tagged you on {Halloween / Sat, Oct 31}".
2. **Out with your friends** (base 200): visible nights where the candidate is tagged with people the viewer follows. Reason names the two most frequent: "Out with Sam and Ben 2×".
3. **Mutuals** (base 100): mutual friends = people the viewer follows or is followed by who are connected to the candidate either way. Ranked by mutual count only, so a 3rd-degree person (by follow hops) with 14 mutuals ranks above a 2nd-degree person with 1. "1 mutual friend" / "14 mutual friends". A contact with mutuals lands here by its count ("6 mutual friends · In your contacts").
4. **Contacts** (base 0): matched by `match_contacts`, no mutuals. "In your contacts".

Excluded: already followed, blocked either way, dismissed within `suggest_dismiss_days`, deleted accounts. Private accounts may appear (Follow → Requested); their reason lines use only what the viewer can see.

**Contacts on iOS:** apps get no message history and no call frequency, so "people you text a lot" is impossible. Favorites and contact photos are not exposed to apps either. Contacts therefore rank by mutual count only.

## 6. "Who was there?" suggestions

The job stores, per viewer, the top 20 companions (nights together in 180 days) in `tag_suggestions`, and co-tag counts between pairs of people the viewer follows in `tag_pairs` (≤ 200 edges, from nights the viewer can see). The phone ranks locally with no network call as tags change: (1) people you often go out with (count ≥ 2, "Out 6×"); (2) people usually out with anyone already tagged tonight (pair count ≥ 2, "with Sam"); (3) mutual follows by last interaction ("Mutual"). Max 12, already-tagged removed, only people the viewer follows (the taggable set), blocked never.

## 7. Privacy rules (all features)

- Blocked users, in either direction, are never a signal, a candidate or a count.
- Private nights only ever feed place-level anonymous aggregates under the rules in section 3: never counts of friends, names, times, reasons, prompts or feed ranking.
- Every prompt, count and reason line is built only from nights the viewer can already see (`can_see_night`).
- Opt-out (`include_in_trends`) is honored on every run; reciprocal as above.
- Stay-ins are owner-only and feed nothing.

## 8. Battery and data budget

- One read on open or foreground: `feed_rank` + `feed_hints` (≤ 55 rows, about 15 KB gzipped). Suggestions load only when Find friends opens (≤ 30 rows, ~4 KB); tag suggestions when the add flow opens (~3 KB).
- No polling, no background fetch, no silent pushes, no location tracking. One visible push a day at most.
- Phone work is a sort of ≤ 50 rows and a local re-rank of ≤ 12 avatars.
- Server: incremental, active users only; target under 2 s per run at 10k users. Indexes listed in section 0 plus `stops(night_id)` and `night_tags(night_id)` (already present).
