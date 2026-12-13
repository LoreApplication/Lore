# Round 3: simple and beautiful

Noah, on round 2: "There are so many icons and buttons! It makes me feel like I'm going to throw up. Let's simplify that without losing any of it." Then: "It should look simple and beautiful."

These are mockups only. Every capability from round 2 is still there; most of them moved into the thing you tap or into one •••. The night cards are the real v2 share-card renders.

## Sheets

The counts are also written on each sheet, above each frame.

| File | Before → after |
|---|---|
| `profile-own-before-after.png` | Round 2 own profile (A2 + B1) → round 3 (top and scrolled, light and dark) |
| `profile-friend-before-after.png` | Round 2 friend profile → round 3 |
| `feed-before-after.png` | #198's real CI feed → round 3 feed card, plus its ••• menu |
| `night-before-after.png` | Night page mockup (lorework `s_night`; there is no real CI render of it) → round 3, plus its ••• menu |
| `favourite-own-profile-light.png` | My favourite frame, full size |
| `frames/` | Every round 3 frame at @3x |
| `iterations/` | r1, r2 |

## Counts

How I counted: visible tappable controls on the first screen, not counting the status bar. Icons are icon glyphs, not photos or faces. "Accent" means controls drawn in the accent colour. The feed is counted per card, because #198's screen also has People you might know, which is out of scope here.

| Screen | Controls | Icons | Accent controls |
|---|---|---|---|
| Own profile | 14 → **7** | 12 → **4** | 4 → **1** (the + tab) |
| Friend profile | 8 → **6** | 1 → **1** | 2 → **0** |
| Feed card | 7 → **5** | 7 → **3** | 0 → **0** |
| Night page | 14 → **8** | 15 → **3** | 5 → **1** (Share) |

The after screens on each screen:
- **Own profile:** gear, avatar, "6 badges", card, Feed, +, Profile.
- **Friend profile:** •••, Done, avatar, "5 badges", Following, card.
- **Feed card:** author, card, heart, comment, •••.
- **Night page:** back, •••, cover photo, people line, 3 stops, Share.

## Where each control went (nothing removed)

| Was | Now |
|---|---|
| Pencil (edit profile) | Tap the avatar → viewer with Change photo / Edit profile |
| Share button on the #1 card | Tap the card → night page → Share (its one primary action) |
| Badge icon row, or badge stamps | "6 badges" in the line under your name → badge sheet |
| Bookmark (want to try) in the header | Feed card ••• → Try this night |
| Header subtitle "Your taste, by the numbers" | Dropped. The bar is "lore." and the gear. |
| Best first / Newest toggle | "Best first ▾" text menu |
| Score pills, band labels | The score as plain text, right-aligned |
| Locked Places row | Hidden. It appears when it unlocks at 10 nights. |
| Feed Save pill, share icon, route bookmark | Feed card ••• → Try this night, Share, Report |
| Night page share icon | One Share button at the bottom |
| "Add a stop", "Add" photos links | Night ••• → Add a stop, Add photos |
| Set cover (pager button) | Night ••• → Set cover. It stays in the photo pager too. |
| Re-rank, edit, leave | Night ••• |
| Verdict card with face chips | "Top 3 for all four of you" under the people line. Tap it to see who ranked what. |
| Category icons, "Added by" | One meta line: "11:45 PM · Club · the highlight" |
| Faces (nights with that person), long-press to hide | Unchanged |

## Visual rules applied

- **Spacing:** one left edge at 24 pt, and only 8 / 16 / 24 / 32 spacing. No boxes or borders around sections; a heading and space do that job.
- **Type:**
  - The serif is used only for the wordmark, the profile name and night titles.
  - The sans is used for everything else, in 5 sizes (28/20/17/15/13) and 2 weights.
  - Scores are sans semibold.
- **Colour:**
  - The accent appears only on the one primary action (+ on tab screens, Share on the night page) and on the #1 night ("Your #1 night", "your #1 of 24").
  - Meta text is grey.
  - Photos and the card carry the colour.
- **Shapes:** radii are 16 for cards and photos and 10 for thumbnails. There are no hairlines; the light theme uses one soft shadow on the card.
- **Top bars:** one icon on the tab screens (the gear). Pushed screens have back and •••.

## Rounds

- **r1.**
  - New visual system.
  - The cut controls were moved into the avatar tap, "6 badges" and one ••• per object.
  - The feed card shows the night's cover photo.
- **r2.**
  - The friend name wrapped to two lines next to Following. Following now sits under the meta line.
  - The night page photo grid wrapped to 2 columns because of a fractional width; it is now 3 columns.
- **r3.**
  - "You & Sam" rows keep the rank column (blank), so their thumbnails line up with Sam's ranked list below.
  - The feed ••• menu now opens next to its •••.

## Open points

- **People below the fold.** At full width, your #1 card fills the first screen of your profile, so "Your people" starts just below it. I kept the card at full width because it is the most beautiful frame and the one highlight on that screen. If Noah wants the people on the first screen, the card has to go to about 260 pt wide, centred, which breaks the one left edge.
- **Empty thumbnails.** A night with no photos shows a soft empty square, so the titles stay aligned.

## Data

Nothing new beyond round 2, except:
- The feed card shows the night's cover photo (`cover_photo_id` from round 2), so the feed query has to return it.
- "Top 3 for all four of you" uses the shared-night verdict data that the verdict card already uses.
