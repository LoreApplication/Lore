# Rank-fun: ranking spots inside logging, capped and fun

> Example people and nights follow [`mockups/EXAMPLES.md`](../EXAMPLES.md): never "Priya" or "Tacos and a long walk", and use vivid, specific night names.


These are mockups only: no app code and no PR. They cover Noah and Ben's decision that stops stay ranked (#213 "No"), which reverses draft #213's "rank the night only". The taps are capped, and the flow is meant to be fun, especially for first-time users.

iPhone 393×852 @3x, rendered in light and dark. Light mode uses page #FFFFFF and cards #F5F5F7. Serif (New York; Gelasio stands in for it here) is used only for names and headlines. Each screen has one left edge and at most one accent action.

## Sheets

| Sheet | Frames |
|---|---|
| `sheet-rank-fun-flow.png` | The final flow for a 3-stop night: gut take (Lucien) · gut take with a drawn place card (Insa, no photo) · Tonight's showdown · showdown tapped · history face-off with the live chip · Dante lands #2 · New #1! · night face-off · Saved reveal |
| `sheet-rank-fun-states.png` | Cap hit, where the engine estimates "~#12 of 61" and shows "We'll sharpen this as you log more" · New #1 under Reduce Motion (static) · spot rating copy board |
| `sheet-rank-fun-dark.png` | Dark mode: gut take · showdown · showdown tapped · New #1! · first-run grid |
| `sheet-rank-fun-first-run-proposal.png` | **Proposal only** (see below): Been to any of these? · quick face-off 1 of 3 · Your top 3 · cold case city picker |
| `sheet-rank-fun-rounds.png` | Round 1 (2 frames) · Round 2 (2 frames) · Round 3 (the final showdown and compare) |
| `screens/*.jpg` | Every frame on its own, at 2x |
| `src/` | The generator (`s_rank.py`, `run.py`). It needs `/home/claude/lorework`. |

## The final flow (3 stops: Lucien → Dante → Insa)

1. **Gut take, one tap per stop, in route order.** The screen asks "How was Lucien?" over a big photo card and offers Loved it / Good / Meh. Tapping a choice moves on by itself. A stop with no photo gets a drawn place card: the category tint, a matchbook frame, the category icon and the name in serif.
2. **Tonight's showdown.** If two of tonight's stops land in the same band, they face off before anything else: "Dante vs Insa. Both great. Which was better?" On a tap, the winner scales to 1.03 with a rose ring, an "Insa takes it" chip and a tiny sparkle, and the loser dims. Haptic: `.impact(.medium)`.
3. **Climb.** Each stop is placed against your history with "Which was better?". A live chip shows where the stop stands so far ("Dante · top 3 so far"). After placement, the stop slides into your list ("Dante lands #2 of your 8 spots"). The climb screen moves on by itself after about 1.2 s; tap anywhere to skip. A **New #1!** gets about 250 ms of ink-line confetti, and only a new #1 gets confetti, so it stays special. Under Reduce Motion the row is just highlighted, with no slide and no confetti.
4. **The night.** The gut take is pre-filled from the stops ("Great night · from your spots · tap to change"), so it costs no tap. Then come up to 2 night face-offs, starting at the slot the stops suggest.
5. **Saved reveal.** The rank is big ("**#2** of your nights"), with "Great night · 9.1" small beside it. The **weekly streak** ("3-week streak") appears here and nowhere else in the flow. The reveal also lists tonight's spots with their new ranks. Done is the only accent action.

The progress line at the top is minimal ("Stop 2 of 3", "Tonight's spots", "The night") over a 2 px bar, with no dots.

## Tap counts (decisions only; Save/Done is not counted, as it isn't today)

Example night. Before tonight the list has 6 spots: Loved it has Bar Pisellino, Los Tacos No. 1 and Smalls; Good has Joe's Pizza and High Line; Meh has Nom Wah. There are 24 nights. Tonight: Lucien = Good, Dante = Loved it, Insa = Loved it.

| Step | Today | R1 | R2 | **R3 (final)** |
|---|---|---|---|---|
| Gut takes (3 stops) | 3 | 3 | 3 | **3** |
| Same-night showdown (Dante vs Insa) | – | – | 1 | **1** |
| Lucien vs history (Good: 2 items) | 2 | 2 | 2 | **2** |
| Dante vs history (Loved it: 3 items) | 2 | 2 | 2 | **2** |
| Insa vs history (above Dante; only Pisellino is left) | 3 | 3 | 1 | **1** |
| Night gut take | 1 | 1 | 1 | **0** (pre-filled) |
| Night face-offs (Great nights: about 8) | 3–4 | 3 | 3 | **2** (predicted start) |
| **Total** | **14–15** | **14** | **13** | **11** |

- The hard caps are at most 4 taps per stop (1 gut take + 3 compares), at most 4 for the night, and **at most 12 for the whole log**. Past a cap the engine estimates the position and shows the quiet line "We'll sharpen this as you log more".
- A 1-stop night takes 1 + ≤3 + ≤2 = **≤6** taps (today it's about 8). A 5-stop night stays at **≤12**: 5 gut takes, then the night's compares, with the rest of the budget going to showdowns first and then history.

## Rounds ("can it be better, simpler, more fun?")

**R1: port today's flow and add the cap.** The gut take is text only, with today's labels (Loved it / It was fine / Not great). History compares use plain text cards. There's a dot progress row and a Next button on every screen. *Problems:* 14 taps, two taps per decision (choose, then Next), dot clutter, nothing to look at, and an old place asked about before tonight's fresh ones.

**R2: add the fun.** Tonight's showdown comes first, with big photo cards and a "vs" disc. The climb screen gets New #1! and confetti, and the cards carry photos. *What changed:* 13 taps, because the showdown placed Insa above Dante and saved 2 history compares. *Problems:* a Next button is still on the showdown, the climb screen needs a Continue tap, the confetti is long and heavy, the dots are still there, and the night gut take is still asked.

**R3: simpler (final).**
- Tapping a choice is the answer: no Next or Continue anywhere, and the climb moves on by itself (tap to skip).
- The dots became one line ("Stop 2 of 3") with a 2 px bar.
- The climb moved *into* the compare screen as a live chip ("Dante · top 3 so far"), so you see it rising while you answer.
- The night gut take is pre-filled from the stops (0 taps).
- Night face-offs start at the slot the stops predict (2 instead of 3–4).
- Confetti is only for New #1, ≤ 250 ms, ink-line, with a static version under Reduce Motion.
- A stop with no photo gets a drawn place card instead of a grey box.
- Undo sits beside Too tough and Skip, in quiet text.

Result: **11 taps** for this night (target ≤12), 12 at most.

## Rating copy (Ben's pick for nights; my proposal for spots)

Nights: **Great night / Good night / Meh** (Ben).

Spots: the frame `b01-band-copy` compares the options. **I'd pick B: Loved it / Good / Meh.**
- It answers "How was Dante?" the way a friend would.
- It's short enough for big buttons.
- It shares "Meh" with nights.
- It keeps "Loved it" from today.

Option A, "Great spot / Good spot / Meh", mirrors the night labels, but "spot" repeats the question. With either option the colors and thresholds stay the same; only the copy changes.

## First run: PROPOSAL ONLY, to coordinate with Ben

> Ben owns "onboarding imports" (Code Bot). The seed below is a proposal and must be coordinated with Ben's onboarding import work before anyone builds it. If his import already brings in a user's past spots, this screen should show only when the import finds nothing, or it should merge with the import.

Empty spots list → **"Been to any of these?"** shows a 3×4 grid of popular spots near you as drawn place cards (name, neighbourhood, category; no photos of people). It's multi-select, and the button reads "Rank these 5". Next come **3 quick face-offs** (a mini tournament: A vs B, C vs D, then the winners) and then the reveal **"Your top 3"** with a light confetti and "We'll sharpen this as you log more". The CTA is "Log a night". The whole thing takes about 30 seconds. The first real night then has spots to climb against.

- **Cold case:** with no location, "Where do you go out?" offers a city search and list, "Use my location instead", or Skip. Skip goes straight to logging, as today.
- 0 picked → nothing is seeded. 1 picked → no face-offs.

## Engine changes needed

The work lands in LoreCore `RankingEngine` / `RankingConfig` (see `docs/ranking-engine-spec.md`). It is listed here only; none of it is built.

1. **Per-stop compare cap.** Set `maxComparisonsPerInsert = 3`. Add a **per-log budget**: `maxTapsPerLog = 12`, counting gut takes, showdowns, compares and Too tough. Meh stops get at most 1 compare.
2. **Estimate placement when the cap is hit.** Today a hit cap inserts at `lo`, the best slot still allowed, which is an optimistic bias. Change it to insert at the **middle of the open window** `[lo, hi)` and mark the item `estimated = true`. The UI then shows "~#12" plus the sharpen line. **Sharpening:** later inserts prefer an `estimated` item as the opponent when it sits inside the window, and clear the flag once its window closes.
3. **Same-night first.**
   - Order of play: gut takes for all stops, then pairwise showdowns among tonight's stops that share a band (binary insertion among themselves), then history placement in route order.
   - A showdown result is a constraint: when the second stop is placed, its window is clipped by the first stop's index. The showdown answer counts toward both stops' caps.
   - If the bands disagree with a showdown (the winner was put in a lower band), the bands win and the showdown result is dropped.
4. **Night predicted start.** Begin the night's search at the slot predicted by `aggregateFor` (the stop average). Use galloping (±1, ±2, …) rather than starting at the middle. Pre-fill the night band from that suggestion; the user can change it with a tap.
5. **Live rank** for the chip: the best and worst possible positions given the answers so far (`lo`, `hi`), shown as "top 3 so far" or "#2 so far".
6. **Seeded spots (first run, if Ben agrees).**
   - They are inserted with `source = seed` and `estimated = true`.
   - They get no score and no band shown publicly until the user logs them in a night.
   - They do count as opponents and appear in the user's own spots list. Open question: should they also appear in the friend-visible list?

### Seed list data (Ben's side)

- A server-side aggregate over existing stops: an RPC `popular_spots(lat, lng, radius_km, limit)` or `popular_spots(city)`, grouped by place key.
- Thresholds: **≥ 5 distinct users** and **≥ 8 nights** in the last 180 days, so no single person's history leaks.
- It returns only name, neighbourhood, category and the place key. No user ids, no photos, no counts. Ranking order is distinct users, with recency as the tie-break.
- Fallback where a city is below the thresholds: a small curated `seed_spots` table per city (maintained by Ben), or an on-device MapKit points-of-interest search (nightlife, restaurant) with no server call.
- Drawn place cards are rendered on the client, so no photo pipeline is needed.

## What this replaces

- Draft #213's "rank the night only, star the best stop". Stops stay ranked. The star can stay as a highlight or go; see the open questions.
- Today's uncapped binary insert with a triage screen and a Next button.
- Today's band copy "Loved it / It was fine / Not great": nights become Great night / Good night / Meh, and spots Loved it / Good / Meh.

## Open questions

1. Is spot copy B (Loved it / Good / Meh) OK, or A (Great spot / Good spot / Meh)?
2. Does the stop star (#213) survive now that a stop can be a "New #1"? I'd drop the star.
3. Should the climb screens auto-advance (as mocked: 1.2 s, tap to skip), or should they wait for a tap? The tap counts assume auto-advance.
4. The hard 12-tap budget: should long nights (5+ stops) lean more on estimates, or is 12 a soft target?
5. First-run seed: does it merge with or replace Ben's onboarding import, and are seeded spots visible to friends?
6. Should the streak on the reveal count weeks with a logged night only, or also weeks with a first-run seed? I'd count logged nights only.
