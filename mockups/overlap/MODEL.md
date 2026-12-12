# Overlapping nights: the model

Mockups: `sheet-overlap.png`, plus one PNG per screen in this folder. Generator: `/home/claude/overlapwork/` (`run.py`, `s_overlap.py`, `nightmap.py`, `cards_overlap.py`, `sheet_overlap.py`). No app code was changed.

**In one line:** your night is always yours. People are attached to stops, and stops link across friends. When two people's paths differ, the route shows who was at each stop (see Visualization: A replaces the subway map).

## UX rules that keep it simple
1. **Logging looks like today.** There is one "Who was there?" row for the whole night. Per-stop people sit behind one quiet link, "Not everyone at every stop?". Each stop starts with the people from the stop before.
2. **"+ Add to my night" is the only new verb.** It appears on a friend's stop, on the friend's whole night (all the stops you were tagged at), on a private place, and on a morning-draft suggestion.
3. **Nothing links without a tap or an exact match.** A link needs the same place key and start times within 90 minutes, or someone's tap. Users never see the word "link". To undo one, you remove a person in "Who was here" or use "Remove from my night".
4. **No new view.** If everyone was at every stop, the page is today's route. When paths differ, the same route gains face stacks and one-line story notes (Visualization, option A).
5. **Two groups in one night is not a new concept.** It comes from per-stop people plus the visibility rule below.

## Visualization: who was where
Three options were drawn for the same night (`sheet-whowaswhere.png`):
- **A. Route with faces.** Today's route list with a face stack on each stop and one grey line of story between stops ("You got here · 10:50 PM", "Ben headed home · 11:05 PM", "Maya joined"). Stops you weren't at are indented and grey ("Sam kept going").
- **B. Presence strip.** One row per person and one dot per stop.
- **C. Subway map.** One colored line per person.

**Recommendation: A.**
- **Zero learning.** It's the route people already read. There are no lines, no per-person colors and no legend.
- **Matches today's route.** It's the same component, so there's no "Night map" page, row or mode to find. The group share card (`card-group-A.png`) uses the same layout.
- **Scales.** A stack shows 4 faces and then "+3", so a 12-person night stays one row per stop. C breaks past 4–5 lines, and B breaks past about 6 stops.
- **Screen-reader friendly.** Each row reads as a sentence: "Le Bain, 11:20 PM, with Sam and you. Ben headed home at 11:05 PM." C has no natural reading order.

Rounds on A:
- **A1:** Story notes appear only when someone arrives or leaves. A night where nothing changes looks exactly like today.
- **A2:** Stops you weren't at are indented, grey and marked with a dashed dot. Your own path still reads straight down.
- **A3:** Notes start with the person's face instead of a + or → icon, so the note ties to the stacks without any color coding.
- **A4:** Faces keep a fixed order (you first, then by arrival), so a face that disappears from the stack is easy to notice.
- **A5:** A replaces the separate night map page and the "Night map" row (`night-map.png`, `card-group.png` and `your-night-added.png` show the superseded C design).

The `nightMapLayout` client step simplifies to a story builder in LoreCore. It merges everyone's stops by link group in time order, marks each stop as yours or an aside, and emits a note wherever the set of people changes. The cost is O(stops × people).

## Data model
- **`stops.linked_group_id uuid null`** (indexed). Stops that share an id are the same stop seen by different people. I chose a column over a `stop_links` table because there's one row per stop, no join table, and the cascade is trivial. Deleting a stop removes it from its group.
- **Per-stop people.** `night_tags` already has a nullable `stop_id` and `unique nulls not distinct (night_id, tagged_user_id, stop_id)`. A per-stop tag is a `night_tags` row with `stop_id` set, so **no `stop_tags` table is needed**. The rule: if a person has any stop-level tag on a night, they were at only those stops. Otherwise their whole-night tag (`stop_id null`) means they were at every stop. The migration file `20261208060000_night_tags.sql` says "NOT APPLIED", so check the live database before building.
- **Private places.** Add `stops.place_kind text not null default 'venue'` (`'venue' | 'private'`). A private stop keeps `name` ("Kemi's place"), `category` and `area` (the neighborhood). It stores no `latitude` or `longitude`, ever. It never auto-links because it has no place key. It links only through "+ Add to my night".
- **Linking:**
  - **Explicit:** "+ Add to my night" copies the stop (name, category, area, coordinates, `time_minutes`) into your night for that date, creating the night if you have none. Both stops get the same `linked_group_id`.
  - **Automatic:** this runs on post, in an RPC such as `link_my_night(night_id)`. Each of your stops is matched against friends' posted stops from the same night date. A match needs the same LoreCore `placeKey(name, lat, lng)` and `|time_minutes| ≤ 90`. Friends means mutual follows, or anyone tagged either way on either night. It never links blocked users or private nights. Two people whose morning drafts both caught the visit are linked with zero taps.
- **Visibility.** A private place's name is shown only to its owner and to the people tagged at that stop. Everyone else sees "A private place in <area>", and no one ever sees an address. A viewer tagged on only part of your night sees the run of stops connected to theirs. Runs break where consecutive stops share no people. That viewer also gets an auto title built from those stops, because your title ("Dad's 60th") could leak the other group.

## What it replaces
- **Rank it too.** Today it copies the whole night (`nights.tagged_from_night_id`, the `RankedCopies` cache, `taggedFromNightId` in `RankSession` and `AddFlow`). It becomes per-stop "+ Add to my night". To check "Have I added this?", look for a stop of yours in that `linked_group_id`. No cache is needed.
- **Compare's list** (`CompareView`, `compare_night`) becomes the verdict card on the night map. Keep `compare_night` until old builds age out.

## Cheap computation (per night, on read, small N)
- **Server.** One SECURITY DEFINER read, `night_map(p_night_id)`, shaped like `compare_night`. It walks link groups out from the caller's night, limited to the same night date. It returns people (user, `bucket`, `rank_index`, and whether they're anonymous) and stops (`user_id`, `linked_group_id`, `time_minutes`, plus name and area masked by the private-place rule). It drops blocked users and returns private nights as "Someone else who was there" with no stops. Expect N ≤ about 10 people and about 40 stops: one indexed query.
- **Client (superseded by A's story builder; kept for reference).** A pure LoreCore function, `nightMapLayout`, unit-testable:
  1. Rows are link groups sorted by their earliest time.
  2. Each person's path is their own stops in time order.
  3. If every visible person has the same set of groups, the result is a plain route.
  4. Otherwise, lanes are you, then the people with the most stops shared with you (5 at most). People at a station are bundled next to each other.
  5. The cost is O(rows × people).
- **Verdict.** It covers everyone who shares at least one stop with the caller's group, meaning the connected component. It uses the existing top-5 rule and the existing private/anonymous and blocked rules.

## Migration from today's night tags
1. Apply `night_tags` if it isn't live. Add `stops.linked_group_id` and `stops.place_kind`. Neither changes existing reads.
2. Backfill: for each night with `tagged_from_night_id`, give each copy stop and its original the same `linked_group_id`. Match them on `placeKey` first and `sort_order` second.
3. Existing whole-night tags keep their meaning (at every stop), so nothing else needs a backfill.
4. New builds stop writing `tagged_from_night_id`. The button becomes "+ Add to my night", and CompareView points to the night map. Drop the column once no supported build reads it.

## Tap count (extra taps beyond logging the stops)
| Scenario | Today | Proposed |
|---|---|---|
| Everyone together all night (3 friends) | You: 3 tags. Each friend: 1 (Rank it too) + ranking | You: 3 tags. Each friend: 1 ("+ Add to my night") + ranking, or **0** if their auto-draft caught it |
| You arrived late (Sam logs 4 stops, you were at the last 3) | You: Rank it too (1), then delete Dante (swipe + confirm, 2) = 3. Otherwise your night is wrong | If Sam marks it (+2: link, then your face off at Dante), you tap 1. If he doesn't, you tap "+ Add to my night" on 3 stops = 3. Your morning draft gives **0–1** |
| Two groups (dinner with Mom and Dad, then Pacha with Sam and Ben) | 4 tags. Sam and Ben see your parents and Lucien. The only real fix is two separate nights (a second full add flow) | 4 tags + 5: link (1), Sam and Ben off at Lucien (2), "Sam and Ben joined" (1), "Mom and Dad left" (1). Joe's Pizza carries over (0) |

## Hallway test (before building)
Show 5 friends who use Lore three screens: `log-who-default` → `log-who-perstop`, `friend-night-add`, and `www-A-route-faces`. Explain nothing. Give each friend three tasks:
1. "You got there late and Ben left early. Log it." Watch whether they find "Not everyone at every stop?", and count their taps.
2. "Sam posted last night and you were at two of his stops. Get them onto your night." Watch whether they reach for the big button or the per-stop ones, and whether they hesitate.
3. "Who went home first? Where did Sam end up? How did Ben rank it?" This tests reading the route with faces with no help. Optionally, run B and C as a quick A/B/C preference check.

Note every pause over 3 seconds, every wrong tap, and the words they use. The pass bar is 4 of 5 people finishing each task unaided. If task 1 fails, change the link copy. If task 3 fails, make the story notes more prominent.

## Open questions for Noah and Ben
1. Auto-link scope: mutual follows only, or also anyone tagged either way? I recommend both, never strangers.
2. Stops store only a start time. Should drafts also save the CLVisit departure time, so "left early" is real rather than inferred from the next stop?
3. Followers who are in neither group: should they see your whole night as they do today? I recommend yes, with only tagged partial viewers getting the run rule.
4. Is the auto title for partial viewers ("Pacha, then Joe's Pizza") right, or should your title show when it names no person or place?
5. Should Ben show as "Ranked" when the night is outside his top 5, or should his slot show no rank at all?
6. Should we have a fixed line palette? The mockups make Ben's avatar slightly bluer and Maya's slightly warmer than earlier mockups so the four lines read apart.
7. Group share card: can anyone in it share it, and should people who haven't ranked yet appear?
8. Private place names are free text. Who can rename "Kemi's place": only the person who created it?

## Design rounds ("can this be better?")
- **Round 1:** Drafted visits at the same place and time link when both people post. That takes zero taps.
- **Round 2:** If a friend posted first, your morning draft offers their stops: "Sam logged Bar Pisellino at 10:15 PM. You too?" One tap on "+ Add to my night" accepts. This is the main way onto a shared night.
- **Round 3:** The group share card's hero is the people-lines map (`card-group.png`).
- **Round 4:** Lanes come from each person's own night, not from your tags. Per-stop people only matter for friends who don't log, so the expanded editor is rarely needed.
- **Round 5:** The night map is not a mode or tab. It's one row on your night page, and it shows only when paths differ. When everyone was together, the page is exactly today's.
- **Round 6:** Each line starts with the person's face, so the map reads without a legend. The legend card doubles as the verdict, giving one card instead of two.
- **Round 7:** Chips merge people who move together ("Mom and Dad left", "Sam and Ben joined"). This cuts two groups in one night from +7 to +5 taps.
- **Round 8:** Partial viewers get a title built from their stops, so your title can't leak the other group. Unlinking lives in "Who was here" and "Remove from my night", so the word "link" never appears.
- **Round 9:** Noah found the subway map too complicated. Who was where became the existing route with face stacks and grey story notes (option A); see Visualization.
