# Share card v2 (bigger photos) and the share card on the profile

> Example people and nights follow [`mockups/EXAMPLES.md`](../EXAMPLES.md): never "Priya" or "Tacos and a long walk", and use vivid, specific night names.


Mockups only. No app code changed. Noah asked: "photos on the share card should be bigger. and maybe a version of the share card shows up on your profile?"

Everything is drawn with one renderer (`src/v2card.py`, built on `cardwork/build.py`). It copies #185's `ShareCard.swift` positions for the "current" column, so the before/after comparison is fair. The profile mockups use the same card PNGs, scaled down.

## 1. Share card: bigger photos

- `share-card-before-after.png`: pairs of current #185 and v2, for 1 photo, 2 photos, 4 photos, and a long title with 7 stops and "Loved it".
- `share-card-v2-all.png`: v2 with 1, 2, 3 and 4 photos, the long title, and the 0-photo receipt (unchanged).
- `cards/`: full-size 1080×1920 renders. `iterations/card-r1..r3.jpg` show the earlier rounds.

| Photos | Main photo width, #185 → v2 | All photo area, #185 → v2 |
|---|---|---|
| 1 | 600 → 820 px (56% → 76%) | +68% |
| 2 | 560 → 720 px (52% → 67%; 70% with the frame) | +54% |
| 3–4 | 460 → 820 px (43% → 76%) | +67% |

What changed. The header, the ticket, the route and the colours are all unchanged.
- **Main polaroid.** It fills the band between "with Sam" and the route (y 632–1530). The ticket now overlaps its top-right corner, as if pinned on.
- **2 photos.** The second photo moves up and overlaps the main photo's right edge, so the main photo's caption and date stamp stay visible.
- **3–4 photos.** The other photos form a row along the bottom edge of the main polaroid, about 40% bigger in area than #185's 200 px side photos. The 4-photo layout hides the main photo's caption, because the row covers it and the route already names the stop. The 3-photo layout keeps the caption, centred between the two lower photos.
- **Crop.** The main photo uses a landscape crop in the 3–4 layout, anchored at 30% from the top so it keeps the upper part of a portrait photo.
- **Route.** It moves down 26 px. It fits in two lines and ends near y 1720 (#185: about y 1690). With more stops it shows "+N more" sooner, using the same ViewThatFits ladder.
- **Long titles.** Long titles shrink to stay within 3 lines, as `lineLimit(3)` does. The header box is 440 tall instead of 550, so the photos can start higher.
- **0 photos.** The receipt is unchanged. I didn't find a clear improvement.

Rounds:
- **r1.** The main photo was much bigger. In the 4-photo layout, the bottom row covered the main photo's caption.
- **r2.** I tried a portrait main photo with the other photos in a right-hand column. The column was cramped, captions hid each other, and the photos touched the route.
- **r3.** Back to the bottom row. The main photo's caption was dropped, the long title was capped at 3 lines, and the route height was fixed.
- **r4 (final).** I fixed the date stamp being covered, cropped the main photo from the top, centred the 3-photo caption, and added sparkles.

## 2. The share card on the profile

- `profile-options-light.png` and `profile-options-dark.png`, in this order: #191 now (a real CI render, whose sample data has 10.0), A, B, C.
- `profile/`: full-size @3x renders. `iterations/profile-r1..r3.jpg` show the earlier rounds.

**A. Your #1 card next to your stats.** The real share card of your #1 night sits at 186 pt wide with a piece of tape. Beside it: "#1 night of 24", the four stats in a 2×2 grid, and a Share button.
- Replaces: #191's custom #1 hero (`ProfileLayout` hero) **and** the stats strip. Two components become one.
- Data: only what the hero already loads for the #1 night.

**B. The Nights tab as a grid of posters, 2 across.** Each night is its own share card, with a rose rank badge on the corner. Tapping a card opens the night.
- Replaces: #191's #1 hero and the text-heavy night rows.
- The #1 night is just the first poster.

**C. Poster wall.** The same grid, but 3 across, with your #1 night as a 2×2 tile and #2 and #3 stacked beside it. Rows of three follow.
- Replaces: the same as B. The emphasis the hero used to give #1 comes from the bigger tile, not a separate component.

Profile rounds:
- **r1.** Full 9:16 cards. They were too tall, and the rank chips covered titles on small tiles.
- **r2.** The profile shows the card without Instagram's empty top and bottom bands (crop y 150–1770, 2:3). That fits about 30% more on screen.
- **r3–r4.** The rank chip moved from top-left, where it covered titles, to bottom-left, where the tab bar hid it. It is now a round badge pinned over the corner. For B and C the card is drawn with its "Lore" wordmark hidden (one flag), because the badge sits there.

## Recommendation

1. **Ship the v2 share card.** It does exactly what was asked: the photos are about 1.5–1.7× bigger, there is no new feature, and only the layout specs change.
2. **Build A on the profile next.** It answers "a version of the share card shows up on your profile" with the smallest change.
   - It removes #191's custom hero and the stats strip: one renderer instead of two.
   - It needs no new data.
   - Share is one tap from your profile.
3. **Keep C as the bolder follow-up** if Noah wants the profile to feel like a wall of posters. It is the most fun of the three, but it drops info from each row: the band label, who with, likes and comments.
   - C also has a real cost: see below.
   - B is the plainer version of C. C beats it because #1 still reads as #1.

## What needs a data or engine change

- **v2 layout.**
  - New `PolaroidSpec` values in `ShareCardView.specs`.
  - A flag on `Polaroid` to hide the caption (4-photo layout) and one to centre it (3-photo layout).
  - A crop anchor for the main photo.
  - The header box goes from 550 to 440, and the route offset from 1530 to 1556.
- **A.**
  - The profile has to render `ShareCardView` for the #1 night with its picked photos and `NightBackdrop`.
  - The picks (main photo and order) are only known inside the editor today. They need to be saved per night, or else the first photos are used.
- **B and C.**
  - Every night in the list needs its share-card data: photos (up to 4, with the main one), stops with times, score or band label, people, and date.
  - A blurred backdrop per tile is too slow in a scrolling grid. The card needs to be rendered once per night (ImageRenderer at about 1x), cached on disk, and re-rendered when the night or its photos change.
  - The renderer also needs a `showsWordmark: false` option for the in-app tiles.
