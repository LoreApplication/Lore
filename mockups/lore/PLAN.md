# Lore: "your friends' lore". Plan for the mockups in this folder

**Status:** a proposal for Noah and Ben to decide on together. Nothing here is built, and no app code was changed.

**Positioning:** the unit is the night with your people, not the venue. Beli ranks venues per person; Lore keeps the legend of a night that a group of friends shared. The goals are:
- more posting and more opens;
- it feels good to use;
- nobody feels left out.

Launch is New Year's Eve.

## 1. Information architecture

**Night page.** One shared page per night. It replaces `NightRecapView`, `CompareView` and the `RankTooRouter` entry (the "Rank it too" footer on feed cards). From top to bottom:
- hero with your rank chip;
- the people who were there;
- the verdict strip (Compare's job);
- the route, including stops other people added;
- the merged photo wall;
- lore moments;
- comments.

"Add yours" (Rank it, Photos, Moment, Stop) takes over from Rank it too. After this ships:
- `CompareView`'s list layout is deleted;
- `compareSides` and `compare_night` stay as the data source;
- `RankTooRouter` becomes one `addYours(night)` route.

**Feed.** Five card types in a fixed order:
1. verdict;
2. a shared night you were on;
3. the morning slot (auto-draft, "Were you out?" or "A few friends went out", one at a time);
4. On this night;
5. friends' nights from `ranked_feed`.

No more than 3 lore cards sit above the first friend night. Trend cards and People you might know need a decision; see the flags at the end.

**Profile.** A "Who you go out with" strip under the badges, on your own profile only. It leads to a group page: the people, plain facts, Best nights together, Latest. Proposed consolidations are in section 7.

**Add flow.** The steps are unchanged up to Who was there. Then comes an optional last step, "What's the story?", which replaces the free-text note. On Dec 31 the flow opens as "Log your New Year's Eve" with a midnight stop. The auto-draft (P1) pre-fills the whole flow, and the user still taps Rank it and Post.

## 2. Data and backend, per feature

All migrations are written as PRs and applied by Ben. Every number below lives in `algo_params`.

**Contributions to a shared night.** The base night is the original; tagged copies point at it through `nights.tagged_from_night_id`.
- **Photos:** add `contributed_by` to `night_photos`.
- **Moments:** `night_moments(id, base_night_id, user_id, body ≤ 80, photo_id?, at_time, stop_id?)`, plus `moment_plus(moment_id, user_id)` and `moment_replies(id, moment_id, user_id, body)`.
- **Missing stops:** `night_stop_additions(base_night_id, user_id, name, place_key, time)`. They show on the shared route only; nobody's own copy or score changes.
- **Policies:**
  - Insert is allowed for the base night's owner and for people in `night_tags` (or a claimed `pending_night_tags` row, #197), minus blocks.
  - Select goes through `can_see_night(base)`.
  - Delete is allowed for the author or the base night's owner.
  - Contributions only ever add; nobody can edit what someone else added.
- **Best line:** the line with the most +1s, ties to the earliest. It goes on the shared share card and on the On this night card.

**Verdict.** A `night_verdict(p_night_id)` RPC wraps `compare_night`, so the private and anonymous handling from #132 carries over as is.
- **Reveal:** fires when every tagged person has ranked, or 48 h after the second rank. It needs at least 2 ranked. `verdict_state(night_id, revealed_at)` makes it fire once.
- **Shown rows:**
  - a person's position shows only when it is ≤ `verdict_show_max_position` (5);
  - otherwise the row says "Ranked";
  - private rows are "Someone else who was there" and never count.
- **Consensus wording:** it uses only the shown rows and only ever states positives.
  - Everyone ranked it #1: "#1 for all N of you."
  - Everyone ≤ 3 (or ≤ 5): "All N of you put it in your top 3 (5)."
  - Otherwise, up to 3 positive positions: "Your #1. Sam's #2."
  - Never "N of you", which would point at who is missing.
- **Push kinds:** add `verdict` and `nudge` next to `friend_night` and `night_tag` in push-notify.
- **Nudges:** `nudges(night_id, to_user, from_user, sent_at)` with `unique(night_id, to_user)` allows one nudge per person per night. Muting uses a `mute_nudges` setting plus `night_mutes(user_id, night_id)`.

**Groups ("Who you go out with").** A nightly pg_cron job reads participant sets: base night owner plus tagged users who have a copy or accepted the tag.
- It counts the exact sets and the subsets of size 2–6 seen on 2 or more nights in 365 days, and keeps the maximal ones.
- It writes `groups(id, members uuid[] sorted, member_hash unique, nights, since, usual_last_stop)`, `group_names(group_id, name, set_by)`, `group_hidden(user_id, group_id)` and `group_best(group_id, night_id, position, points)`.
- RLS: `auth.uid() = any(members)`. No other path can read a group.
- This builds on `together_stats` (#189) and the engagement job's `tag_pairs`.

**Best nights together (Hall of Fame).** This is a Borda count over the group's nights. A night counts when every member was there; guests are fine.
- Each member scores `1 - (pos - 1) / N_member` from their own rank list.
- Only members who ranked the night count, and private copies are excluded.
- A night needs 2 or more ranks.
- Ties go to the more recent night, then the more recently logged one.
- The job keeps the top 10 per group.

**On this night.** The daily job writes `feed_hints` rows of kind `on_this_night` from the viewer's own and tagged nights, in this order:
1. same month and day, 1 year ago;
2. at launch: 30 days ago, then 7 days ago, then last Friday's verdict.

It picks the best-ranked night and skips anything in `otn_hidden(user_id, night_id)` or `otn_hidden_people(user_id, person_id)`. It needs an index on `nights(user_id, date)`.

**Lore line (replaces the note).** Today no night has a free-text note field. The `Evening` model has title, person, date and stops, and no migration adds `nights.note`. So the "same field, new prompt" is really a new field.

My suggestion: the owner's own line becomes their row in `night_moments`, so a solo night and a shared night use one model. The starters are built on the phone from the night's own data:
- the end time, when the night ended after 2 AM;
- the stops;
- `@` the tagged friends;
- a photo strip;
- rotating fallbacks;
- "At midnight…" on NYE.

Dictation uses the keyboard mic, and no AI writes anything.

**Auto-draft (P1).** Everything happens on the phone. No server call is made until the user posts.
- **Data:** CLVisit, which the Morning debrief already uses, plus a PhotoKit fetch of the night window (6 PM to 7 AM; full or limited access). Photo EXIF locations are clustered to the visits.
- **Venue match:** an MKLocalPointsOfInterestRequest around each visit's coordinate, with a "Change" button.
- **Confidence:** visits under 25 min, or with a weak POI match, are dashed "Were you here?" stops.
- **Battery:** visit monitoring only, never continuous GPS.
- **Replaces:** the Morning debrief's single "Looks like you were at …" prompt and most manual stop entry.
- **Risks:**
  - Wrong venue matches: handled by the POI lookup and "Change".
  - Permission friction: everything works without permissions; it falls back to "Out last night? Log it".

**Reuse.**
- `night_tags`, Rank it too copies, and `compare_night` (plus its private/anonymous rows);
- `together_stats` (#189), `pending_night_tags` (#197);
- the engagement backend's `algo_params`, pg_cron precompute and `feed_hints`/`ranked_feed`;
- share card A "Night mode" (`ShareCard.swift`): the lore line, verdict and NYE variants are layouts of it;
- push-notify `Kind`.

## 3. Privacy

- Private copies stay private. They show as "Someone else who was there" and never feed a count, a consensus line or Best nights together.
- A contribution is visible exactly to the people who can see the base night.
- Groups are visible only to their members. Suggestions are private and shown once. Friend profiles never show groups.
- Nudges never shame. There is one per person per night, other people never see who was nudged, and everyone can mute them.
- Superlatives (Later) are positive only and the votes are anonymous.
- The verdict share card shows only the people shown on the reveal.
  - **Flag:** a public share puts friends' first names and ranks on Instagram. Consider showing only first names of people who have public accounts and "+1" for everyone else.

## 4. Battery

- Groups, Best nights together, On this night and verdict states are all precomputed server-side in the existing 20-minute or nightly jobs. The phone reads small, indexed, owner-only tables.
- The auto-draft uses visit monitoring, and its work runs once when the app opens in the morning.

## 5. UX check

Each feature: how it helps / how it could hurt / the mitigation.

- **Shared night:** everyone adds their side / a pile-on, or unwanted content / contributions only add; the owner removes anything; authors remove their own.
- **Add yours:** gives tagged people a reason to open the app / feels like a chore / shown only to people who were tagged and haven't added anything; it disappears once you add.
- **Verdict:** a reason to come back and to share / reveals a friend's low rank / numbers only for top 5, positive-only consensus, private copies anonymous.
- **Nudge:** finishes the verdict / nagging / one per person per night, friendly copy, mutable, nobody else sees it.
- **Lore line:** the fun lives in users' own words / a blank-box block / context starters, a photo tap, dictation, a big Skip, addable later.
- **Groups:** a sense of belonging / exclusion ("why am I not in it?") / members-only, never public, no forced name, a quiet hide.
- **Best nights together:** nostalgia and a reason to go out again / ranks clash between friends / combined Borda score only, no per-person numbers.
- **On this night:** nostalgia, opens on quiet days / painful memories (breakups, falling-outs) / Hide this memory, Don't show nights with a person, turn it off entirely.
- **NYE template:** a launch moment / pressure to have had a big night / "Log a regular night instead", and Stayed in still counts.
- **Auto-draft:** posting takes seconds / feels like surveillance / on-device only, an explainer first, nothing posts without a tap, works without permissions.

## 6. Voice

- Never use "crew", "squad", "fam", "legend" or "legendary" in the UI. The existing "Crew" badge needs a new name; the mockup shows "Together".
- Groups are the people ("You, Sam & Ben"). A name is optional, comes from a small "Name this" link, and Lore never prompts for one.
- Write quiet and dry, like a friend texting: "All 3 of you put this in your top 3." No exclamation stacks. Confetti appears only on the verdict reveal, and lightly.
- The users' lore lines are where the fun is. Show them as attributed quotes: "line" — Ben · 2:14 AM · Pacha.
- Band labels: pick A (All-timer / Good time / Not it) or B (Great night / Good night / Meh). I lean B.
- Show ranks first: "#3 of your nights", with the score small or hidden.

## 7. Simplicity budget

Each new piece and what it replaces:

| New piece | Replaces or removes |
|---|---|
| Shared night page | Night recap, Compare, the Rank-it-too entry |
| Verdict | The Compare list |
| Lore line | The free-text note (a new field; see section 2) |
| Auto-draft | The Morning debrief prompt and most manual stop entry |
| Feed | Capped at 5 card types |

Consolidations proposed for Ben and Noah to decide:
- Badges and streaks move into the Stats tab.
- Want to try becomes a bookmark on place cards plus a Spots filter, instead of its own screen.
- The Leaderboard goes into Stats.

## 8. Priority

- **P0 (NYE launch):**
  - the shared night page with Add yours, replacing Recap, Compare and Rank it too;
  - contributions (photos, moments, stops);
  - the lore line step with context starters;
  - the verdict, the waiting state, the nudge, and the `verdict` and `nudge` pushes;
  - the feed order with the verdict, shared-night and On this night cards (launch variants);
  - the NYE template, NYE verdict and NYE card, and the Jan 1 banner;
  - share card A with the lore line and verdict layouts;
  - the voice copy pass (band labels, rank-first).
- **P1 (first weeks):**
  - groups, the group page and Best nights together;
  - +1 and "Yes, and…" threads;
  - the auto-draft (explainer, push, card, review, fallback);
  - On this night at 1 year.
- **Later (post-launch):**
  - **Lore drop:** Live Activity capture during the night, the top candidate for the first post-launch update;
  - **Friend moment prompt:** one gentle push per tagged person;
  - **Superlatives** (positive only): one-tap votes among the tagged people, e.g. "Last one standing", "Best dressed", "Found the spot";
  - **Song of the night:** MusicKit search, on the night page and the share card. This is a proposed addition, not P0.

## Flags

- **No note field exists.** The lore line needs a new field. My suggestion is `night_moments` for everything.
- **The 5-type feed cap** leaves no room for the trend card or People you might know, which shipped in the engagement work. Decide whether to drop them, merge them into the morning slot, or allow a sixth type at most once per session.
- **Verdict share card privacy:** friends' names and ranks would be public on Instagram (see section 3).
- **Reveal timing:** the brief says to show the verdict once 2 people have ranked, and also asks for a "2 of 4 ranked" waiting state. These mockups resolve that as "minimum 2, reveal when everyone is in or after 48 h".
- **Badge rename:** the existing "Crew" badge breaks the voice rule.
