# Tonight v2: "Try this night" (suggestions, not plans)

> Example people and nights follow [`mockups/EXAMPLES.md`](../../EXAMPLES.md): never "Priya" or "Tacos and a long walk", and use vivid, specific night names.


**Status:** mockups only. No app code, PR, migration or Slack post. This replaces v1 (`../`), which had plans, "I'm in" and a Who picker.

Noah's feedback on v1: people won't plan their nights on Lore, and plans change once people are out. So Lore should spark ideas and let the group chat do the rest.

## Contact sheets
| Sheet | What it shows |
|---|---|
| `sheet-v2-launch-light.png` | 1 ••• menu · 2 Try this night sheet · 3 iOS share sheet · 4 Messages with the prefilled line · 5 web link · 6 from your own past night · 7 cold start (example night on the first-run feed) · 8 NYE share text |
| `sheet-v2-launch-dark.png` | The same 8 screens in dark |
| `sheet-v2-rounds-and-later.png` | Round 1 sheet → final sheet · **Later:** the "Ideas for tonight" feed card, light and dark |

Single screens (393×852 @3x) are in this folder, each with a `-dark` twin except `r1-try-sheet`.

## Launch (build target)
1. **"Try this night"** is the first item in the ••• menu on any night card: a friend's public night, your own past night, or the example night. It **replaces the feed card's bookmark** (Want to try).
2. It opens a **small sheet** with:
   - the night's title;
   - "Theo & Nia did this last Saturday" (or "You did this Dec 6 · your #1 night");
   - a map strip with numbered stops;
   - the stops with their times;
   - **one button: "Send to the group chat"**, with the line "Sends a link. It opens without the app."
3. The button opens the **iOS share sheet**. The link preview carries the route as a map snapshot, and the message has a prefilled line:
   - "this, tonight? 👀" on Thu–Sat evenings;
   - "this, this weekend? 👀" at other times;
   - "this, for NYE? 🥂" on Dec 29–31.
4. The **web link** shows the night (title, first names, map, stops, times) and "Get the app". There are no reply buttons and no photos.
5. **Cold start:** a brand-new user sees it only on friends' nights or on the first-run feed's **example night**, which has the same ••• menu.

There is no plan object, "I'm in", "Not tonight", Swap, Who picker or feed card for received suggestions. The group chat handles everything after the send.

## Later (one frame, marked "Later · not in launch")
An **"Ideas for tonight"** feed card on Thu–Sat evenings and NYE, with 2–3 routes: friends' public nights plus routes 5+ people did nearby. Tapping a route opens the same Try this night sheet. It is switched on **per area** once enough nights exist nearby (`algo_params`, for example 5+ qualifying routes in the area in the last 14 days). It shares the one-prompt-a-day slot.

## Rounds
**Round 1 (`r1-try-sheet.png`).** A full-height sheet with a big map, the score stub, photos, the stops, "Send to the group chat" and "Copy link".
- Problems: it repeated the card the user had just tapped (score, photos). Copy link is already in the share sheet. The full-height sheet felt like a destination when it should be a quick action.

**Round 2.**
- Cut the photos and the score. They're on the card underneath, and the web link shouldn't carry people's photos anyway.
- Cut Copy link.
- The sheet became a half sheet with the feed still visible, so it reads as "send this", not a new page.
- The map strip became smaller, with labels on the pins so the stops read without scrolling.

**Round 3 (final).**
- Who did it went down to one short line ("did this last Saturday"). The rank stays on the card.
- The prefilled line follows the day: tonight, this weekend, or NYE.
- Own past nights work too ("your #1 night").
- The link preview in Messages shows the route itself, so the chat sees the idea without tapping.
- The cold case uses the existing example night rather than a new empty state.

**Considered and cut:**
- Skipping the sheet (••• → share sheet directly). It saves a tap but loses the look at the route before sending. See open question 1.
- A "Who" picker: the share sheet already suggests the group chat.
- Swap, and a received-suggestion card in Lore.

## What it replaces
- **Want to try**: its list sheet and its 4 Save points. The feed card bookmark becomes "Try this night" in •••. The place-search bookmark and the Spots Save are removed with no replacement.
- **#198 trending/popular hint cards** at launch. "Ideas for tonight" (Later) is their eventual route-based replacement.
- v1's Profile "Map of places" change is **not** part of this scope.

## Privacy
- Try this night appears only on nights the viewer can already see. Friends' **public** nights name only people whose own copy is public; anyone private is left out silently.
- The web link shows first names, the title, the stops and the times. It never shows photos, scores of others, comments or profiles.
- **Your own private night:** the link shares stops and times only, with no title and no names (see open question 3).
- "Later" routes use the existing aggregate thresholds. A route shows at 5+ people, 2+ of them not followed by the viewer, with venues named; the counts are bucketed and nobody is named. Below the threshold nothing shows; there is no area-only route.
- Blocked users never appear.

## Data needed
- **Launch:** no new tables. The night link reuses the web-link pattern (`loreapplication.github.io/Lore/…?code=`) plus one read-only RPC, `night_route_public(code)`, that returns the title, stops, times and public first names. The preview image comes from `MKMapSnapshotter` on the device and goes into `LPLinkMetadata`, with no server render.
- **Later:** `popular_routes(area, window)` precomputed in the pg_cron engagement job, with the thresholds in `algo_params` (Ben's side).

## Open questions
1. **Noah:** keep the small sheet, or go straight from ••• to the share sheet (one tap fewer)?
2. **Noah:** is the prefilled copy OK ("this, tonight? 👀" / "this, this weekend? 👀" / "this, for NYE? 🥂")?
3. **Noah/Ben:** should "Try this night" on your own *private* night share a stops-only link, or should the item be hidden on private nights?
4. **Ben:** does a night web link already exist (beyond invite.html), and can a token-only read RPC serve it under RLS?
5. **Ben:** check on a real phone that Messages shows the app-provided `LPLinkMetadata` image for the link.
