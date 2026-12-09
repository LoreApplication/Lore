# Lore App Store assets

Made on Dec 9, 2026 from the DEBUG demo mode on branch `ben/app-store-assets` (`-LoreDemoMode -LoreDemoScreen <screen>`). Everything uses demo data and the 15 AI placeholder photos. No sign-in, no real users, no real photos. Positioning is nights out with friends; subtitle "Every night out, ranked." No Friend leaderboard row appears in any frame.

> **Where the files are right now:** the job session couldn't write outside the repo worktree, so the finished files are in
> `worktrees/app-store-assets/.assets-work/out/`. Copy them into `app-store-assets/` with:
> `cp -R /Users/benwilson/Documents/Projects/Lore/worktrees/app-store-assets/.assets-work/out/ /Users/benwilson/Documents/Projects/Lore/app-store-assets/`
> Don't commit them (`.assets-work/` is untracked on purpose).

Every image was checked with `sips` (size, no alpha) and viewed. Videos were checked with AVFoundation (`.assets-work/probe.swift`) and by viewing extracted frames.

## Screenshots (PNG, RGB, no alpha)

Layout: cream #F3EEE6, New York semibold headline #1A1614, SF Pro Text medium subline #6F675F, device frame with no tilt. Light mode, status bar 9:41, full signal and battery.

| File | Size | Headline / subline |
|---|---|---|
| `screenshots/6.9-master/01-nights.png` | 1320x2868 | Every night out, ranked. / Log your nights and see where each one lands. |
| `screenshots/6.9-master/02-stops.png` | 1320x2868 | Log every stop. / Dinner, drinks, the late one. |
| `screenshots/6.9-master/03-compare.png` | 1320x2868 | Which was better? / No stars. You just pick. |
| `screenshots/6.9-master/04-reveal.png` | 1320x2868 | See where it landed. / Your list sorts itself. |
| `screenshots/6.9-master/05-feed.png` | 1320x2868 | See where your friends go. / Their nights show up in your feed. |
| `screenshots/6.9-master/06-signup.png` | 1320x2868 | Invite-only in NYC. / Got a code from a friend? You're in. |
| `screenshots/6.3/01-nights.png` … `06-signup.png` (6 files) | 1206x2622 | Same six, re-rendered at the 1206 width (not scaled) |
| `screenshots/ipad-13/01-nights.png` … `06-signup.png` (6 files) | 2064x2752 | Same six headlines, captured on an iPad Pro 13" simulator |

## App Preview

| File | Size | Format |
|---|---|---|
| `preview/lore-app-preview-886x1920.mp4` | 886x1920 | 15.000 s, H.264 High, 30 fps, about 10.4 Mbps, silent stereo AAC track (48 kHz, encoder set to 256 kbps) |
| `preview/lore-preview-reels-1080x1920.mp4` | 1080x1920 | The same edit for Reels: app footage fitted at full height, with thin cream bars at the sides |

Edit: real simulator footage with hard cuts. The stop-level triage is jump-cut out. Overlays: "Log your night." (0–1.65 s), "Every stop, in order." (3.6–5.95 s), "Which was better?" (8.1–10.95 s), "See where it landed." with "Invite-only in NYC." (11.25–15 s). Each overlay stays up at least 1.5 s and keeps clear of the top 150 px and bottom 200 px. Small tap dots mark each tap.

**Poster frame: use about 9.0 s, not the spec's 9.5 s.** A tap dot sits over the NYE card from 9.4 to 9.66 s. At 9.0 s the frame shows the clean comparison with the "Which was better?" overlay.

## Share cards (PNG, 1080x1920, no alpha)

| File | What |
|---|---|
| `share-cards/share-card-1-scatter-light-nye.png` | Clean card: Scatter, Light. THU, DEC 31 · NYE on the Lower East Side · with the crew · Loved it |
| `share-cards/share-card-1-scatter-light-nye-story.png` | Story mockup. Sticker: "Logging tonight on Lore. Let's see if it beats last year." / "My code: [CODE]" + "Join Lore" link |
| `share-cards/share-card-2-column-light-tacos.png` | Clean card: Column, Light. SAT, NOV 14 · Tacos and a long walk · with Maya · Loved it |
| `share-cards/share-card-2-column-light-tacos-story.png` | Story mockup. Sticker: "Ranked #2 of my nights out." / "It's invite-only in NYC. My code: [CODE]" + "Join Lore" link |
| `share-cards/share-card-3-stack-dark-birthday.png` | Clean card: Stack, Dark. FRI, OCT 23 · Birthday that ran until 3am · with Sam and the crew · Loved it |
| `share-cards/share-card-3-stack-dark-birthday-story.png` | Story mockup. Sticker: "Every night out, ranked." / "My code: [CODE]" + "Join Lore" link |

Story mockups: cream background, card at 66% (713x1267 at x=184, y=270), text sticker centered near y=1290, and nothing in the top 250 px or bottom 340 px.

## Placeholder copy still in the assets

- **"[CODE]"** in all three Story stickers. Swap in a real invite code before posting.
- **"YOURCODE"** in the Invite code field on the signup screenshot (iPhone 6.9", 6.3" and iPad `06-signup.png`).
- **"JOIN LORE"** link sticker is a drawn placeholder, not Instagram's real link sticker. Add the real one when posting.
- **Demo names** (maya, sam, jess, Maya, Sam, Jess, "the crew") and generic venue names (Pizza Place, Cocktail Bar, Dance Spot, Taco Spot, …) are placeholders for Ben and Noah to approve.

## Open issues for Ben and Noah

1. **NYE share card title is cut off: "NYE on the Lower East Si…"** (card 1, clean and Story). `ShareCardView` limits the title to 2 lines at 28 pt, so a real user's card would look the same. On the same card, the "Cocktail Bar" label is hidden under the pizza photo, and the sparklers photo is also labeled "Dance Spot" (4 photos, 3 stops). This is app behavior and wasn't changed. Fix it in the app, or use a shorter title for this card.
2. **iPad feed screenshot (`ipad-13/05-feed.png`) has text-only posts.** The placeholder photos were never copied into the iPad simulator's app container, and the job session wasn't allowed to copy files from outside the repo. To fix it, copy the photos and re-shoot:
   ```
   DATA=$(xcrun simctl get_app_container 8A0DBD00-EC24-4D2A-A8D1-8E16145E3C42 com.noahbutler.LoreApp data)
   mkdir -p "$DATA/Documents/demo-photos" && cp app-store-assets/_work/photos/*.jpg "$DATA/Documents/demo-photos/"
   # boot the sim, launch with -LoreDemoMode -LoreDemoScreen feed, wait 25 s, screenshot to .assets-work/raw/ipad/5.png
   python3 .assets-work/compose.py ipad13 .assets-work/raw/ipad .assets-work/out/screenshots/ipad-13 5
   ```
3. **The iPad add-flow shots (`ipad-13/02`, `03`, `04`) show a taller sheet than the real app.** Demo mode uses the "page" sheet size on iPad so all three stops and "Rank this night →" fit. The real app shows a smaller form sheet on iPad, which is too short to fit all three stops.
4. **Hearts.** The feed's like button is a heart icon, and the share cards have a heart sticker and a heart in the "Lore" wordmark. These are app design, flagged per the brief.
5. **"Join Lore" link sticker position.** It's centered on the card's bottom edge (about y=1537) instead of the spec's y≈1430, because y≈1430 lands on the card's own "Lore" wordmark. It still stays above the bottom 340 px.
6. **The iPad frames show iPadOS 26's small window-resize corner mark** at the bottom-right of the screen. It's system UI, not app UI.
7. **The app footage in the preview shows "NYE on the Lower East Side"** because that's the night being logged. None of the overlay text is seasonal.

## How these were made

The scripts are in `worktrees/app-store-assets/.assets-work/`: `compose.py` (screenshots), `story.py` (Story mockups), `overlays.py` + `overlay-spec.json` (preview overlays), `editor.swift` + `plan886.json` / `plan1080.json` (the AVFoundation preview edit; run with `swift editor.swift plan.json`), and `probe.swift` (video check and frame grabs). Raw captures are in `.assets-work/raw/`.
