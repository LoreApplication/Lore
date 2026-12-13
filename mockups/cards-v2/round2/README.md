# Profile redo, round 2 (Noah's cuts, Ben's badges, "nights and people")

These are mockups only. The night cards are real v2 share-card renders, drawn by the same renderer as `../cards/` (`../src/`). All screens are 393×852 @3x, in light and dark, with XL text where noted.

## What the profile is now

The own profile runs, top to bottom:
1. **App header.** "lore." and the gear. The bookmark is gone.
2. **Profile header.** Avatar (tap it to open the photo viewer), name, @handle, and one line: "8 nights · out with 9 people". The pencil stays.
3. **Your #1 night.** The real v2 share card, with a "1" badge on its corner and a share button.
4. **Your people.** Faces with "N nights together".
5. **Your nights.** A Best first / Newest switch, then the ranked list.
6. **Places.** A quiet locked row at the end: "Unlocks at 10 nights · 2 to go".

Cut, as Noah signed off: the 4-number stats strip, the Spots, Map and Stats tabs, the bookmark, taste tags, Get started, the leaderboard and the stats bars. Badges stay, but made quieter (B1 or B2 below).

The sample user has 8 nights, so the Places row reads as a real lock.

## Contact sheets

| File | What it shows |
|---|---|
| `own-A2-vs-C2-light.png`, `own-A2-vs-C2-dark.png` | A2 first screen, A2 scrolled, C2 first screen, C2 scrolled |
| `badges-B1-vs-B2.png` | Light then dark: B1, B2, B2 scrolled (stamps on rows), and the badge sheet |
| `xl.png` | XL text for the header line, the badge row and the people row, light and dark |
| `people-hide-and-friend.png` | Long-press → "Hide from my people" (light, dark), then a friend's profile top and scrolled (light, dark) |
| `avatar-and-cover.png` | Avatar viewer ("Change photo" / "Edit profile"), the photo pager with "Set as cover", and the same pager when the photo is already the cover ("Cover ★") |
| `frames/` | Every frame at full size |
| `iterations/` | Earlier rounds |

## A2 vs C2: is the card only the hero, or the whole list?

- **A2.** The #1 night is the card. Every other night is a compact row: rank, cover photo, title, who with and date, score.
- **C2.** A poster wall of v2 cards: #1 is a 2×2 tile with #2 and #3 beside it, then "More nights" three across.
  - To keep Noah's order, the people row sits between the top 3 and the rest.

**I recommend A2.**
- **One highlight per kind.** The card is the highlight for nights and the faces are the highlight for people. Both fit on the first screen; in C2 the people row falls below the fold.
- **Rows scan better than posters.** At 116 pt, a card's title, who and date are hard to read. A row shows rank, who, date and score at a glance, and its cover thumbnail keeps it visual.
- **Cheaper.** A2 renders one card (#1). C2 renders and caches a card for every night.

## Badges: B1 vs B2

Both variants use Lore-native badges, one tier each, each tied to the night that earned it:
- Earned: "Four-stop night", "Closed the bar", "Birthday crew", "3 nights with Jess", "Regular at Dante", "First night".
- Still to earn: "First NYE", "5 nights with Sam" (2 of 5), "Ten nights" (8 of 10, which also unlocks Places), "Out past 4".

The two variants:
- **B1.** A quiet row under the header line: 5 small stamps, "+1", then "Badges ›", with no labels. Tapping it opens the badge sheet.
- **B2.** No row. The header line ends with "· 6 badges ›", which opens the same sheet. A badge shows as a stamp on the card of the night that earned it, angled across the ticket stub ("FOUR-STOP NIGHT"), and as a tiny stamp mark next to that night's row.

**I recommend B2.**
- It turns badges into part of the nights instead of adding a row, and nothing new sits between the header and the card.
- You see where each badge was earned.
- If Ben wants badges easier to find, B1 is the fallback. It is still quieter than the card and the people.

## People: automatic and safe to share

- **Automatic.** "Your people" is built only from who you tag on nights, ordered by nights together, then by most recent. There is no "add to my people" button anywhere.
- **Own profile.** Faces with "N nights together". People with no Lore account show initials on a dashed circle (Lee in the mock) and only you see them.
- **Friend's profile.** Never their people list. You see only a "You & Sam · 3 nights together" block with your shared nights, each marked "You ranked it #N". No "best friend", "#1 person" or "top 3" labels anywhere.
- **Hiding.** Long-press a face to get "Nights with Theo" and "Hide from my people". Theo won't be told, and Settings → Privacy undoes it.

## Changes across the rounds

- **r1.**
  - The card had a "Your #1 night" section header and sat at 260 pt wide, so only the people header showed on the first screen.
  - "Your nights, ranked" wrapped to two lines.
  - The B1 row read "+1 · 6 badges".
- **r2.**
  - The section header was dropped for a "1" badge on the card's corner and a share button on the card. The in-app card hides its "Lore" wordmark (one flag) so the badge doesn't cover half of it.
  - The list heading became "Your nights" with a switch that doesn't wrap, and the Places row moved to the end of the list.
  - The hide menu is positioned from the real face position.
- **r3.**
  - The card shrank to 220 pt, so the people faces and names are on the first screen next to the card.
  - The B2 stamp moved twice: off the small photos' captions, then off the "#1 night" label. It now sits across the ticket stub.

## Data and engine needs

- **"Out with N people".** The number of distinct people tagged on your nights, counting contacts without a Lore account and leaving out people you've hidden.
- **Your people order.** Per person: nights together and the date of your latest night together.
- **Hidden people.** A private per-user list, undone from Settings → Privacy. Hiding sends no notification.
- **Cover photo.** A per-night `cover_photo_id`, defaulting to the first photo.
  - It is the share card's main photo and the row thumbnail.
  - The editor's "main photo" and the pager's "Set as cover" write the same field.
- **Badges.** Computed automatically from nights: badge id, the night it was earned on and when, plus progress for the ones still to earn. One tier each.
- **Places unlock.** A night-count threshold (10).
- **"You & Sam".** The nights you were both on (both logged or tagged), with your rank for each.
- **Avatar.** Photo upload and storage for "Change photo".
- **Card in the profile.**
  - `ShareCardView` needs `showsWordmark: false`.
  - The hero card (yours or a friend's #1) is rendered once and cached, because the blurred background is too costly to redo on every profile open.
  - C2 would need this for every night.
