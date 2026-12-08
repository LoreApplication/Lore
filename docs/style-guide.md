# Lore style guide

How Lore looks, reads, and is put together, written so a feature job can follow it without re-reading every view.

- **Describes:** `main` at `7f535f6` (iOS 17, SwiftUI, light mode only). Every token and component named here compiles on that commit.
- **Source of truth:** `LoreApp/Theme.swift` for colors, `LoreApp/Views/Shared.swift` for shared components. If this doc and the code disagree, the code wins and this doc needs fixing.
- **Heads-up:** an unmerged branch, `ben/theme-cleanup` (PR #5, at `1e54304`), renames every token and adds dark mode and Dynamic Type. Nothing from it compiles on `main`. See [section 8](#8-pending-bentheme-cleanup) for the old-to-new mapping and how to write code today that ports cleanly.

## The short version

1. Colors come from `Theme`. No new hex literals, no new `Color.white` surfaces (use `Theme.cream`).
2. Rose is the only accent. It means tappable, selected, or "loved". Amber means highlight. Nothing else gets a hue.
3. Serif (`design: .serif`) is for night titles, card headlines, scores, ranks, times, and the wordmark. Everything else is the system sans.
4. Pick a font size from the [type scale](#2-type-scale). Do not invent a new one.
5. A card is `Theme.cream`, radius 16, 1 pt `Theme.line` border, no shadow.
6. One `PrimaryButton` per screen, at the bottom, with a verb label in sentence case.
7. Icons are SF Symbols, outline by default, `.fill` when selected. Category icons come from `Category.icon`.
8. Say "night", "stop", "spot", "highlight", "log". Sentence case. Periods on sentences, none on buttons or labels.
9. Errors are one plain inline line, not an alert: what happened, then what to do. Rose when it blocks the task, muted when the person can carry on.
10. Tab-root content needs `.padding(.bottom, 90)` so the raised add button does not cover it.

---

## 1. Colors

### Theme tokens

All defined in `LoreApp/Theme.swift` as `Theme.<name>`.

| Token | Value | Role | Use it for |
|---|---|---|---|
| `ink` | `#1C151A` | Primary text | Titles, body, field input. Also the app-wide default foreground (set in `LoreApp.swift`). As a fill it has two uses: the square add-stop button beside a place-search field (in the add flow and in Edit night), and the top of the debrief gradient. |
| `muted` | `#8A7C82` | Secondary text | Captions, metadata, timestamps, overline labels, inactive tab, neutral icons, "Cancel". Also the "Not great" score color. |
| `rose` | `#C2185B` | The accent | Primary buttons, selected chips, active tab, text links, leading row icons, progress, inline errors, the "Loved it" score color. Also the app-wide `.tint`. |
| `wine` | `#7A1F3D` | Deep accent | The dark end of the wine-to-rose gradient. Emphasized text on light or blush (a person's name, rank context, hint text, taste tags). Avatar background for other people: `AvatarView` defaults to `rose`, which is what your own avatar gets, and rows showing someone else pass `bg: Theme.wine`. Not a button fill. |
| `blush` | `#FBE7EE` | Accent wash | Background behind rose content: tinted icon buttons, soft-selected chips, tags, hint boxes, the accent stat card, the add-photo tile, icon tiles in search results, timeline nodes. |
| `amber` | `#C98A2E` | Highlight | The starred stop, streak flames, first-place trophy, the "It was fine" score color. Never a button or link. |
| `paper` | `#FCF8F5` | Warm page | Background of sheets, flows, and login. Also the inset fill inside a cream card (neutral icon buttons, unselected reaction pills, `Chip`, the time stepper). |
| `cream` | `Color.white` | Surface | Cards, the header, the tab bar, text fields. |
| `line` | `#EBDDE2` | Hairline | 1 pt borders and dividers. Also disabled button fill, "Following" fill, bar tracks, photo placeholders, unstarred stars, empty-state icons. |
| `frameBg` | `#EFE6E9` | Root backdrop | Set once behind the tab shell in `RootView`. Do not use it anywhere else. |

`Theme.serif` exists (`Font.Design.serif`) but nothing calls it. Views write `design: .serif` directly. Follow the views.

### How surfaces stack

- Sheets, flows, and login set `Theme.paper` explicitly (`.background(Theme.paper.ignoresSafeArea())`). Cards and fields on top are `Theme.cream`.
- Tab content (Feed and Profile, plus Nights and Spots, which are pushed from Profile) does not set a background of its own. It sits on the `NavigationStack`'s system background, which is white because light mode is forced. Cards there are `Theme.cream`, also white, with a `Theme.line` border, and the border is what separates them.
- Inside a cream card, a recessed element goes back to `Theme.paper`.
- Depth comes from borders, not shadows. The only shadows in the app are under the raised add button and on the exported share card.

### Score colors

Scores are colored by band, from `BANDS` / `bandForScore(_:)` in `Models.swift`. Never pick a score color by hand.

| Band | Range | Label | Color |
|---|---|---|---|
| Loved | 7.0 to 10.0 | "Loved it" | `Theme.rose` |
| Fine | 4.0 to 6.9 | "It was fine" | `Theme.amber` |
| Meh | 1.0 to 3.9 | "Not great" | `Theme.muted` |

A missing score renders as "—" in the Fine color. `ScorePill` puts the number on its own band color at 8% opacity.

### Text on color

- On rose, wine, or the gradient: `.white`. Secondary text there is `.white.opacity(0.7)` to `0.85`.
- On blush: `Theme.rose` for actions and icons, `Theme.wine` for reading text.
- On the dark debrief screen: a card is `.white.opacity(0.10)`, the close circle is `.white.opacity(0.12)`, an outline button border is `.white.opacity(0.4)`.
- Over a photo: white glyph on `Color.black.opacity(0.4)` (`0.3` for the avatar upload overlay).

### The gradient

Gradients are reserved for hero moments, and there are three on `main`. Two are `LinearGradient(colors: [Theme.wine, Theme.rose], …)`: the "Invite friends to Lore" button (leading to trailing) and the "On this day" throwback card (top-leading to bottom-trailing). The third is the morning debrief background, `[Theme.ink, Theme.wine]`, top to bottom. Do not add a fourth without a reason; `ben/theme-cleanup` removes all three (the first two become a flat accent fill, the debrief becomes the plain page background).

### Contrast, approximately

Ratios against white, calculated from the hex values rather than measured on a device. WCAG AA asks for 4.5:1 on text and 3:1 on large text and icons.

| Color | Ratio | Consequence |
|---|---|---|
| `rose` | about 5.9:1 | Passes for text at any size, and for white text on rose. |
| `muted` | about 4.0:1 | Just under the 4.5:1 text threshold, and slightly lower again on `paper`. The app uses it for captions anyway. Do not set it below 11 pt, and do not use it for anything someone must read in order to act. |
| `amber` | about 2.9:1 | Under 3:1, so it fails even for icons. Keep it to the star, the flame, and large numerals. `main` sets one 11.5 pt line in it ("· El Techo was the highlight"); do not add more small amber text. |

### Literals that exist outside `Theme`

These are on `main` today. They are listed so you can recognize them, not so you can add more.

| Literal | Where | What it is |
|---|---|---|
| `#FBF1DF` | `Chip`, timeline node | Highlight wash (amber's version of blush). Used twice; if you need it a third time, add it to `Theme` instead. |
| `#3E6B89` `#9A6A2E` `#5B7A55` `#7A4F6D` `#2E6B5B` `#8B4513` | `FeedData.swift` | Avatar backgrounds for feed authors, chosen by hashing the username. `#9A6A2E` is also hardcoded in the leaderboard. |
| `#B0A8A0`, `#C8956A` | `NightCard` | Second and third place trophies. First is `Theme.amber`. |
| `#211A1E` `#C4B8BE` `#ECE4DC` `#F3EEE9` `#FFF8E7` `#FBF3E2` | `CardTheme` in `ShareCard.swift` | The exported share card's own light and dark palettes. The share card is an image, not app chrome, and keeps its own palette. |
| `Color.white` | Fields and cards in sheets | Same value as `Theme.cream`. New code should write `Theme.cream`. |

### App-level settings

`LoreApp.swift` forces `.preferredColorScheme(.light)`, sets `.tint(Theme.rose)`, and sets the default `.foregroundColor(Theme.ink)`. The `AccentColor` asset is empty, so the tint comes only from code. There is no dark mode on `main`.

---

## 2. Type scale

Two families, both system: SF (the default) and New York (`design: .serif`). All sizes are fixed points via `.font(.system(size:weight:design:))`. Dynamic Type is not supported on `main`.

### When to use serif

Serif marks the things the app is about. Use it for:

- the title of a night, or the name of a place when it is the headline of a card
- every score, and the big stat and leaderboard numerals
- a night's rank ("#4") and times (the stepper, the start time in the feed)
- the "Lore" wordmark and screen-level headlines in flows
- avatar initials

Everything else is sans: labels, buttons, body, metadata, chips, form fields. So are place names in rows (a stop, a spot, a search result) and plain counts, including the position number in a `SpotRow` and the reaction and category counts.

### Serif roles

Weight is `.semibold` unless noted.

| Role | Size | Examples |
|---|---|---|
| Hero score | 72 | The score on the reveal step |
| Wordmark, large numeral | 34 | "Lore" on login, the debrief score |
| Greeting, stat value | 30 | "Good morning, …", `StatCard` value |
| Flow headline | 24 | `StepHeader` title, reveal title (26 on the triage card) |
| Card headline | 22 | Header wordmark, feed post title, profile name, leaderboard count, throwback score (21 for the titles of choice and throwback cards) |
| Score pill | 20, or 16 small | `ScorePill` |
| Row headline | 17 | `NightCard` title (the debrief's "Log it before the details fade." is 17 medium, the one medium serif) |
| Inline numeral | 14 to 15 | "#4" rank, per-stop score, time stepper (11.5 for the start time in the feed's itinerary line) |
| Avatar initial | `size * 0.4`, bold | `AvatarView` |

Apart from avatar initials, bold, heavy, and italic serif appear only on the share card and in the italic "vs" of the compare step. Do not use them in app chrome.

### Sans roles

| Role | Size | Weight | Examples |
|---|---|---|---|
| Button label | 15.5 | semibold | `PrimaryButton`, debrief buttons |
| Input | 15 | regular | `AppTextField`, search fields |
| Row title | 14.5 | semibold | Spot name, friend name, stop name (14 medium in the reveal's stop list) |
| Body | 13.5 | regular | Bio, empty-state text, feed byline |
| Supporting | 13 | regular | `StepHeader` subtitle, prompts above a choice |
| Text link | 13 to 14.5 | semibold | "Log out", "Save to this night", the login mode switch |
| Label | 12.5 | semibold | `FieldLabel`, pill and chip labels |
| Secondary | 12.5 | regular | Subtype after a name, inline errors, status lines |
| Meta | 12 | regular | "@username", "3 nights · 7 spots ranked" |
| Caption | 11.5 | regular / medium / semibold | Timestamps and stat labels / `Chip` / counts |
| Overline | 11 to 11.5 | bold or semibold, ALL CAPS, `muted` | "THIS MONTH", "WHERE YOU GO", `SectionLabel`. Three all-caps labels sit outside this recipe: the Spots category header (12.5 bold, `ink`), the reveal's "YOUR NIGHT WITH MAYA" (13 regular), and "ON THIS DAY" (10.5 bold, white on the gradient). Use the recipe, not the outliers. |
| Help text | 11 | regular, `muted` | The line under a field |
| Micro | 10 to 10.5 | semibold or bold | Tab labels, "ON THIS DAY", the "new" badge |

### Rules

- **Do not add sizes.** The app already has more than it needs. Find the role above and use its size.
- **Floor is 10 pt** for new text. (One 9.5 pt label exists in the leaderboard; do not copy it.)
- **Weight tracks function.** Regular for reading. Medium for chips. Semibold for anything tappable or anything that titles a row. Bold for overlines, badges, and a name emphasized inside a sentence.
- **Mixed emphasis in one line** uses `Text` concatenation, with one `.font` on the whole expression:

  ```swift
  (Text("with ").foregroundColor(Theme.muted) +
   Text(ev.person).foregroundColor(Theme.wine).fontWeight(.semibold) +
   Text(" · \(formatDateLabel(ev.date))").foregroundColor(Theme.muted))
      .font(.system(size: 12))
  ```

- **Numbers that change in place** (times) get `.monospacedDigit()`.
- **Let titles wrap.** User-written titles use `.fixedSize(horizontal: false, vertical: true)`. Use `.lineLimit(1)` only on metadata. This also keeps layouts intact when Dynamic Type arrives.
- **No letter-spacing in the app.** `.tracking` is used once, on the share card's date line.

---

## 3. Spacing and layout rhythm

### Screen structure

Most screens are a `ScrollView` wrapping one leading-aligned `VStack`. Short fixed screens (the first add step, the rank steps, the debrief) are a plain `VStack` with a `Spacer`. Only the rank steps, the reveal, and empty states center their content. Nothing uses `List`, `Form`, `TabView`, or `Divider()`.

### Gutters

| Context | Horizontal | Notes |
|---|---|---|
| Tab content (Feed, Profile, and the pushed Nights and Spots) | 16 | Top 8 (14 on Profile), **bottom 90** to clear the tab bar and raised add button |
| Sheets and the add flow | 18 | `.padding(18)` on all sides. The app header also uses 18. Find Friends is the exception: its rows run edge to edge with 16 inside each. |
| Share card editor sections | 20 | |
| Login, morning debrief | 24 | Full-screen moments get more air |

### Vertical rhythm

| Between | Spacing |
|---|---|
| Feed cards | 12 |
| Night cards, stat cards, stacked buttons | 10 |
| Category sections on Spots | 22 |
| Field groups in a sheet | 18 to 20 |
| Field groups on login and the first add step | 14 |
| `FieldLabel` and its field | 6 |
| A label, its help line, and a chip group | 8 |
| An overline and the content under it | 8 to 12 |
| Chips in a wrap row | 5 to 7 (`WrapHStack` defaults to 6) |
| Icon and text inside a pill | 4 to 5 |
| Elements in a list row | 10 |
| Two lines of text in a row | 2 |

The working set is **4, 6, 8, 10, 12, 14, 16, 18, 24**. Odd values (5, 7, 9, 11, 13) exist in the code as drift. Do not add more of them.

### Padding inside containers

| Container | Padding |
|---|---|
| Feed post card, throwback card | 16 |
| Leaderboard, suggested row, `StatCard` | 14 |
| `NightCard`, inline row card, text field | 12 |
| Choice card, debrief card | 18 |
| Triage card | 26 |
| Plain list row | 10 to 12 vertical, with a bottom hairline |

### Corner radii

| Radius | Used on |
|---|---|
| Capsule | Chips, tags, reaction pills. The action pills ("Follow", "Find Friends", "Sync contacts") get the same shape from a large `cornerRadius` (16 to 22); new pills use `Capsule()`. |
| Circle | Avatars, icon buttons |
| 18 | Hero cards in the rank flow and the debrief |
| 16 | Standard cards |
| 14 | `PrimaryButton`, the invite button, the debrief buttons, the loading HUD |
| 12 | Text fields, inline row cards, photo thumbnails, the add-photo tile, `ScorePill`, the add-stop button (13 on the triage options) |
| 8 to 10 | Small inset elements: icon tile (8), time stepper (9), hint box (10) |

For new work choose 16 (card), 12 (field or inline card), or a capsule. Use 14 only through `PrimaryButton`.

### Borders and dividers

- Border: `.overlay(RoundedRectangle(cornerRadius: r).stroke(Theme.line, lineWidth: 1))`. The radius in the overlay must match the `.cornerRadius`.
- Emphasis: the same border in `Theme.rose` at 2 pt (the just-added night, the whole-night triage card). The per-stop triage card is also 2 pt, but in `Theme.line`. Compare cards use 1.5 pt in `Theme.line`; triage options use 1.5 pt in their band color.
- Divider: a hairline overlay, not `Divider()`:

  ```swift
  .overlay(Rectangle().fill(Theme.line).frame(height: 1), alignment: .bottom)
  ```

### Touch targets

Icon buttons are 30, 34, or 36 pt circles; the add button is 52; the add-stop button is 46. The star and remove glyphs in stop rows are bare icons with no frame. For new icon buttons use at least a 34 pt circle, and prefer a 44 pt tappable area.

---

## 4. Components

Shared components live in `LoreApp/Views/Shared.swift` unless noted. Use them before building anything new.

| Component | What it is |
|---|---|
| `PrimaryButton(title:disabled:action:)` | The full-width rose button |
| `AppTextField(placeholder:text:)` | The standard text field |
| `FieldLabel(label:)` | The label above a field or control group |
| `StepHeader(title:sub:onBack:onClose:)` | Headline and back/close circles for a flow step |
| `ProgressDots(done:total:)` | Segmented progress bar for a flow |
| `SectionLabel(n:unit:)` | Count overline, e.g. "3 NIGHTS" |
| `ScorePill(score:band:small:)` | The colored score badge |
| `Chip(name:icon:highlight:)` | Read-only stop chip, amber when highlighted |
| `PlaceMeta(area:price:compact:)` | "Mission, SF  ·  $$" line |
| `WrapHStack(spacing:)` | Flow layout for chip rows |
| `AvatarView(url:initial:size:bg:)` | Photo with initial fallback; `size` defaults to 56, `bg` to `Theme.rose` (`EditProfileView.swift`) |
| `StatCard(icon:label:value:sub:accent:)` | Profile stat tile (`ProfileView.swift`) |
| `NightCard(ev:rank:score:db:fresh:)` | A ranked night row with trophy or "#n", chips, and score (`NightsView.swift`) |
| `FlowChips(stopIds:db:)` | A night's stops as a wrapping row of `Chip`s (`NightsView.swift`) |
| `ItineraryLine(stops:)` | One-line itinerary: start time, the stops joined by arrows, and the highlight (`FeedView.swift`) |
| `TimelineSection(stops:)` | Editable stop list on a time rail (`TimelineSection.swift`) |
| `NightPhotosSection(images:)` | Photo picker strip (`NightPhotosSection.swift`) |
| `ShareCardEditor(nightId:data:isPresented:)` | The share-card sheet; pass `nightId: nil` for a night the user does not own (`ShareCardEditor.swift`) |
| `ShareSheet(items:)` | The iOS share sheet (`ShareSheet.swift`) |

### Buttons

Listed from most to least prominent. A screen has at most one primary.

**Primary.** `PrimaryButton`. Full width, rose fill, white 15.5 semibold label, 15 pt vertical padding, radius 14. It sits at the bottom of the form or step.

- Disabled: `Theme.line` fill. The label is meant to be `Theme.muted` but renders white on `main` (see [section 7](#7-known-inconsistencies-on-main)). Pass `disabled:` rather than hiding the button.
- Busy: swap the title and disable, e.g. `title: saving ? "Saving…" : "Save changes", disabled: saving`.
- A button that advances a flow ends in an arrow: "Add the stops →", "Rank this night →".

**Text link.** Rose, semibold, 13 to 14.5 pt, no background, centered under the primary or at the foot of a screen: "Log out", "Save to this night", "Don't have an account? Sign up". ("Change photo" under the avatar looks like one at 12.5 pt but is a caption; the tappable part is the camera badge.)

**Pill.** A compact action that sits inside content.

| Variant | Recipe | Example |
|---|---|---|
| Filled | white on `rose`, semibold, fully rounded. 13 pt with 14×7 padding in a row; 14 pt with 20×10 when it is the call to action of an empty state; 11.5 pt with 14×5 on the small suggested-friend card | "Follow", "Sync contacts" |
| Tinted | `rose` on `blush`, 12.5 semibold, padding 12×7, fully rounded | "Find Friends" |
| Done state | `muted` on `line` | "Following" |

**Icon button.** A glyph centered in a circle.

```swift
Image(systemName: "pencil")
    .font(.system(size: 14, weight: .semibold))
    .foregroundColor(Theme.rose)
    .frame(width: 36, height: 36)
    .background(Theme.blush).clipShape(Circle())
```

- Tinted (`rose` on `blush`): the main action on a card or header, such as edit profile or share a night.
- Neutral (`muted` on `paper`): a secondary action on a cream card.
- Plain (`ink` or `muted` on white, 34 pt): back and close in `StepHeader`. Back is `arrow.left`, close is `xmark`.

**Selectable chip.** For picking one or many from a short set (category, taste tags, layout).

```swift
Text(label)
    .font(.system(size: 12.5, weight: .semibold))
    .foregroundColor(on ? .white : Theme.muted)
    .padding(.horizontal, 11).padding(.vertical, 7)
    .background(on ? Theme.rose : Theme.cream)
    .overlay(Capsule().stroke(on ? Theme.rose : Theme.line, lineWidth: 1))
    .clipShape(Capsule())
```

That is the category chip. The other two solid chips vary slightly: taste tags are 12.5 medium with 12×7 padding, and the share editor's layout and theme chips are 13 semibold with 16×8. Off-state text is `muted` on category chips and `ink` on taste tags and share-editor chips. `main` writes the off-state fill as `Color.white`; new code uses `Theme.cream`.

A softer selected state (`rose` text on `blush`, rose border) is used where a solid fill would compete with something nearby: reaction pills, which sit in a card footer and can all be on at once, and activity subtypes, which are a sub-choice under an already solid category chip. Subtype chips are 12 semibold, `muted` when off, with a dashed `line` border until selected.

**Choice row.** The three triage options. White, radius 13, 14 pt padding, 1.5 pt border in the band color, a 9 pt dot in the band color, 15 semibold label. On the whole-night triage, the option the stop average points to gets its band color at 8% as a fill and a lowercase "suggested" tag. Specific to the rank flow.

**On dark.** The debrief only. Solid white with an `ink` label for the main action; a `.white.opacity(0.4)` outline with a white label for the dismissal.

**Hero.** The gradient invite button. There is one, and it should stay the only one.

**Toolbar buttons.** In sheet nav bars, plain system text buttons. "Cancel" goes leading in `Theme.muted`. For "Done" the app is inconsistent today (trailing rose in Find Friends, leading muted in the share editor). For new sheets: leading and muted for "leave without saving", trailing and rose for "finished".

### Cards and containers

**Standard card.** Feed posts, night cards, leaderboard, stat tiles.

```swift
VStack(alignment: .leading, spacing: 10) { … }
    .padding(14)                       // 16 for feed posts, 12 for dense rows
    .background(Theme.cream)
    .cornerRadius(16)
    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line, lineWidth: 1))
```

**Inline row card.** A single row that needs a container: stops in the timeline, the reveal's delta note, "Most nights out with". Same recipe at radius 12, padding 12 (14 on the delta note).

**Plain row.** A list of like things needs no card. Give each row 10 to 12 pt vertical padding and a bottom hairline (`SpotRow`, friend rows, the reveal's stop list).

**Accent card.** `Theme.blush` fill for the one tile that should stand out (`StatCard(accent: true)`), or a hint box: `Theme.wine` 12.5 pt text on blush, radius 10.

**Hero card.** The gradient throwback card with white text and no border. Keep it to one per feed; the code does not enforce that.

**Choice card.** The rank flow's compare and triage cards: white, radius 18, 1.5 to 2 pt border, 18 to 26 pt padding, serif headline. The whole card is the button.

**Anatomy of a content card,** top to bottom, as in `FeedPostCard`: avatar and byline, then serif title with the `ScorePill` on the trailing edge, then one or two small annotation lines with a leading icon, then the itinerary, then photos, then a footer above a hairline. Keep the score on the trailing edge, baseline-aligned with the title.

**Just-added state.** After logging a night the sheet closes, the app switches to Profile → Nights, and the new card gets a 2 pt rose border for a couple of seconds (`AppModel.justAdded`). Use the same idea for new creation flows: show the result where it lives rather than a success screen.

### Header and tab bar

Both are custom views in `RootView.swift`. The app does not use `TabView`.

**Header** (`HeaderView`). The "Lore" wordmark in 22 pt serif over an 11.5 pt muted subtitle that changes per tab. Cream background, bottom hairline, 18 pt gutters.

**Tab bar** (`TabBarView`). Two tabs with a raised add button between them.

- Tab: icon at 17 pt over a 10.5 pt semibold label. Selected is `rose` with the `.fill` symbol; unselected is `muted` with the outline symbol.
- Add button: 52 pt rose circle, white `plus` at 22 pt bold, wrapped in a 6 pt cream ring, lifted 22 pt above the bar, with a soft rose shadow. It opens the add flow as a sheet.
- Cream background, top hairline.

To add a tab: add a case to `AppTab`, a branch in `RootView`'s `switch tab`, a subtitle in `HeaderView.subtitle`, and a `tabButton` call. Pass the outline symbol name; the code appends `.fill` for the selected state, so the symbol must have a fill variant. Subtitles are a short phrase in sentence case with no period ("What your friends are up to").

Screens pushed inside a tab (Nights, Spots) use the system navigation bar with a one-word title, underneath the custom header. The root's `ScrollView` wraps only the tab content, and neither pushed screen adds one, so a new pushed screen has to bring its own.

### Sheets

| Presentation | Use it for | Examples |
|---|---|---|
| `.sheet` with a nav bar | Editing one thing, or a self-contained tool | `EditNightView`, `EditProfileView`, `ShareCardEditor`, `FindFriendsView` |
| `.sheet` with `StepHeader` | A multi-step creation flow | `AddFlowView` |
| `.fullScreenCover` | A once-a-day moment that deserves the whole screen | `MorningDebriefView` |
| `ShareSheet` | Handing content to iOS | Invite link, share card image |
| `NavigationLink` push | Drilling into your own data | Profile → Nights, Spots |

**Form sheet skeleton:**

```swift
NavigationStack {
    ScrollView {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                FieldLabel(label: "Who with?")
                AppTextField(placeholder: "A name or nickname", text: $person)
            }
            // more groups …
            PrimaryButton(title: saving ? "Saving…" : "Save changes", disabled: saving) { save() }
                .padding(.top, 4)
        }
        .padding(18)
    }
    .background(Theme.paper.ignoresSafeArea())
    .navigationTitle("Edit night")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
        ToolbarItem(placement: .navigationBarLeading) {
            Button("Cancel") { isPresented = false }.foregroundColor(Theme.muted)
        }
    }
}
```

- Title is inline, sentence case, and names the task: "Edit night", "Edit profile", "Share card".
- The primary button is the last item in the scroll content, not a toolbar item and not pinned.
- A read-only field is `Theme.line.opacity(0.4)` fill, `muted` text, no border, with a help line under it ("Username can't be changed.").

**Flow sheet** (`AddFlowView`): no nav bar. The first three steps start with `StepHeader` (serif 24 title, 13 pt muted subtitle). The first step passes `onClose`, the second passes `onBack`, and the rank step passes neither, so ranking cannot be backed out of once it starts. The reveal has no `StepHeader`; it opens with an all-caps line and a centered serif title. `.padding(18)`, `Theme.paper` background, and `.interactiveDismissDisabled()` so a swipe cannot throw away a half-logged night. Ranking steps show `ProgressDots` under the header. A step that advances by button puts it at the bottom with a trailing "→"; the last step's button names where you land ("See it in your rankings").

**Not used anywhere:** `.alert`, `.confirmationDialog`, `.presentationDetents`. Reach for inline text first (see below). If a destructive action genuinely needs confirmation, a `confirmationDialog` is the right addition, and it would be the first one.

### Forms

- Group: `FieldLabel` then the field, 6 pt apart. Optional help line under the field in 11 pt `muted`.
- Optional fields say so in the label: "Phone (optional)".
- Fields are white, radius 12, 1 pt `line` border, 12 pt padding, 15 pt text. Use `AppTextField`. `SecureField` and multi-line fields cannot use it, so they repeat the same modifiers by hand; copy them exactly. A trailing spinner goes in a `ZStack(alignment: .trailing)` around the field, as in `FindFriendsView`.
- Dates use the system `DatePicker` with `.labelsHidden()` under a `FieldLabel`.

### Empty states

There is no shared component yet; two views use the same recipe.

```swift
VStack(spacing: 8) {
    Image(systemName: "mappin").font(.system(size: 26)).foregroundColor(Theme.line)
    Text("No stops yet. Add where the night took you.")
        .font(.system(size: 13.5)).foregroundColor(Theme.muted)
        .multilineTextAlignment(.center)
}
.frame(maxWidth: .infinity).padding(.vertical, 40).padding(.horizontal, 24)
```

- The icon is pale (`Theme.line`), 26 pt. It is decoration, not a call to action.
- One line of copy: what is missing, then what to do about it.
- With an action (the contacts prompt): 30 pt icon, the line of copy, a filled rose pill, then a 10.5 pt reassurance line. Vertical padding drops to 30.
- End of a list: a single 12 pt `muted` line, "You're all caught up."
- Placeholder content is labeled as such: "Example content — follow friends to see real nights."
- A missing value inside a layout is an em dash, "—", never "N/A" or 0.
- If a section has nothing to show and nothing to ask, render nothing (`SuggestedRow` returns `EmptyView()`).

### Loading and status

- Loading a list: a bare `ProgressView()` with `.padding(.vertical, 50)`.
- Loading inside a control: `ProgressView().scaleEffect(0.5…0.7)` at the trailing edge of the field or beside the label.
- A blocking wait over content: `ProgressView().padding(20).background(.ultraThinMaterial).cornerRadius(14)`.
- A busy button changes its title ("Saving…") and disables.
- An item being enriched in the background shows a small spinner in place of its metadata until the data arrives (a stop being tagged in the timeline).
- Errors that block the task: 12.5 pt `Theme.rose` text, inline, directly above the primary button or below the field. Use `.fixedSize(horizontal: false, vertical: true)` so it wraps, as `LoginView` does.
- Soft failures and confirmations: 12.5 pt `Theme.muted`, inline. A failure is soft when the person can carry on without it, like "Couldn't reach search. Type the name and hit +." The share editor's single status line is also muted, for its confirmation ("Saved to your night.") and its failure ("Couldn't build the card. Try again.") alike.

---

## 5. Icons

- **SF Symbols only,** through `Image(systemName:)`. The asset catalog holds the app icon and an empty `AccentColor`, nothing else.
- **Size with a font,** `.font(.system(size: n))`, so the symbol aligns with adjacent text. Do not use `.imageScale` or `.resizable()` on symbols.
- **Monochrome.** Color comes from `.foregroundColor`: `rose` for brand and active, `muted` for neutral, `amber` for highlight, `line` for decoration, white on a rose fill.
- **Outline by default, `.fill` for selected.** Tabs and reactions build the selected name by appending `".fill"` to the outline name, so choose symbols that have a fill variant. The highlight star spells out both names (`"star.fill"` / `"star"`).
- **Always-filled exceptions** are small status or decorative glyphs that never toggle: `flame.fill`, `trophy.fill`, `envelope.fill`, `camera.fill`, `person.2.fill`, `moon.stars.fill`, `xmark.circle.fill` on a photo.

### Sizes

| Context | Size |
|---|---|
| Inline beside caption text | 10 to 12 |
| Inside a chip, pill, or icon button | 12 to 14 (semibold in icon buttons) |
| Leading a row or section; tab icons | 15 to 17 |
| Add-photo tile | 18 |
| Add button | 22, bold |
| Empty state or hero | 26 to 34 |

### Vocabulary

One symbol, one meaning is the aim. Reuse these before choosing a new one. `main` breaks the rule twice: `heart` is both the Nights stat and the "Saving for date night" reaction, and `sparkles` also fronts one Find Friends empty state.

| Symbol | Meaning |
|---|---|
| `fork.knife` `wineglass` `music.note` `ticket` `cup.and.saucer` `ellipsis.circle` | Dinner, Drinks, Club, Activity, Coffee, Other. Always via `Category.icon`, never hardcoded. |
| `plus` | Add (a night, a stop, a photo); also the time stepper's increment, with `minus` |
| `xmark` | Close or remove (`xmark.circle.fill` on a photo thumbnail) |
| `arrow.left` | Back within a flow |
| `pencil` | Edit |
| `square.and.arrow.up` | Share |
| `star` / `star.fill` | The highlight of a night. Amber when on, `line` when off. |
| `sparkles` | Rank context; "the whole night" |
| `flame` / `flame.fill` | Streaks and frequency |
| `trophy` / `trophy.fill` | Best and top three |
| `heart` | Nights |
| `mappin` | Spots and stops |
| `chart.line.uptrend.xyaxis` | Averages |
| `bookmark` `hand.thumbsdown` `heart` | Reactions: "Need to try this", "Overrated", "Saving for date night" |
| `message` | Comments |
| `newspaper` `person` | Feed tab, Profile tab |
| `person.badge.plus` `person.2.fill` | Find friends, contacts |
| `envelope.fill` | Invite |
| `clock.arrow.circlepath` | "On this day" throwback |
| `camera.fill` | Change photo |
| `moon.stars.fill` | Last night (debrief) |
| `point.topleft.down.curvedto.point.bottomright.up` | Itinerary |
| `person.slash`, `person.crop.circle.badge.questionmark`, `person.crop.circle.badge.xmark` | Empty and permission states for people |
| `heart.fill` `sparkle` | Decoration on the exported share card only. Not app chrome. |

The arrows in "Rank this night →" and "Ippudo  →  Westlight" are text characters, not symbols.

### Accessibility

No view sets an accessibility label today, so icon-only buttons are read by symbol name. For new icon-only buttons add `.accessibilityLabel("Share night")` using the same wording a text button would have.

---

## 6. Copy tone

### Voice

Lore sounds like a friend with good taste going over last night with you: warm, brief, a little dry, and willing to have an opinion.

- **Talk to the person.** "Your taste, by the numbers" "Your gut take?" "Here's last night."
- **Short.** Most strings are under eight words. If a line needs a second sentence, the second one says what to do.
- **Opinionated, not cute.** "No star ratings: your ranking is the only verdict." "Off night, even with good spots."
- **Honest about bad nights.** A 4.2 is "a rough one", not "room to grow".
- **Contractions always.** "Couldn't", "can't", "you're", "here's".
- **No exclamation points, no emoji, no "Oops".** One exclamation point exists on `main` ("invite a friend!"); do not add another.

### Vocabulary

| Say | Not | Notes |
|---|---|---|
| night, night out | date, evening, event, outing | The code says `Evening`; the UI never does. "Date" appears once, in the reaction "Saving for date night". |
| stop | venue, location | A place within one night. "Venues" appears once on `main`, in the help text under the stop search; do not copy it. |
| spot | venue, location | A place in your all-time rankings |
| place | venue, business | The real-world thing you search for, before it is a stop or a spot: "Search a place…", "Each stop is a place." |
| highlight | favorite, best | The starred stop: "Star the one that made the night." |
| log | post, create, submit | "Log last night", "Nights logged" |
| rank, ranked | rate, rated, review | There are no ratings, only rankings. |
| with Maya | and Maya, w/ Maya | Always "with" |
| Log in / Sign up / Log out | Sign in, Register, Sign out | Two words as verbs |
| Lore | lore, LORE, the app | |

The three verdicts are fixed strings from `BANDS`: **"Loved it"**, **"It was fine"**, **"Not great"**. Do not reword them per screen.

### Capitalization

| Style | Where | Examples |
|---|---|---|
| Sentence case | Buttons, field labels, sheet titles, step titles, taglines. This is the default for everything. | "Save changes", "Invite code", "Edit night", "New night out", "See it in your rankings" |
| ALL CAPS | Overline labels only, in small bold `muted` (white on the throwback card) | "THIS MONTH", "ON THIS DAY", "WHERE YOU GO", "THE STOPS", "3 NIGHTS" |
| lowercase | Tiny inline status tags, rank-context fragments, and the share card's tagline | "new", "suggested", "vs", "a standout night", "still her #1 of all time", "your nights, ranked" |
| Title Case | Nowhere new. "Find Friends" is the one outlier on `main`; new strings use sentence case. | |

### Punctuation

- **Periods on sentences, even short ones:** "Welcome back." "You're all caught up." "Username can't be changed."
- **No period** on buttons, labels, titles, taglines, the greeting headline, or lowercase fragments.
- **Questions make good labels:** "Who with?" "When?" "What was the night?" "Which was better?"
- **Ellipsis is one character, `…`,** and means in progress or keep typing: "Saving…", "Please wait…", "Search a place…".
- **Em dash with spaces** for an aside: "Tag who you were with — naming it is optional."
- **Middle dot** joins metadata: "with Maya · May 3", "3 nights · 7 spots ranked". `PlaceMeta` pads it with two spaces each side.
- **Arrow** joins stops in order, two spaces each side: "La Taqueria  →  El Techo". A trailing " →" on a button means "next step". With single spaces it spells a path through Settings: "Settings → Lore → Contacts".
- **`×`** for counts ("4×"), not "x".

### Numbers, dates, times

| Thing | Format | How |
|---|---|---|
| Score | One decimal, always: "8.6", "9.0" | `String(format: "%.1f", …)` |
| Missing score | "—" | |
| Rank | "#2", "ranked #3 of 12" | |
| Ordinals in prose | "3rd best night", "2nd worst" | |
| Date | "May 3" | `formatDateLabel(_:)` |
| Relative time | "5m", "2h", "Yesterday", "3d" | `timeAgo(_:)` |
| Time, read-only | "9 PM", "9:30 PM" | `shortTime(_:)` drops ":00" |
| Time, editable | "9:00 PM" | The timeline stepper always shows minutes |
| Price | "$" to "$$$$" | `priceStr(_:)` |

### Patterns with examples

**Headlines** name the moment, not the feature.

> "New night out" · "The itinerary" · "How did it stack up?" · "Good morning, noah"

**Subtitles** give the one instruction that matters.

> "Each stop is a place. Star the one that made the night."

**Placeholders** show an example or a plain description, never a repeat of the label.

> "e.g. Tacos and a long walk" · "A name or nickname" · "you@example.com" · "A line about your taste…"

**Empty states** say what is missing, then the next move.

> "No stops yet. Add where the night took you."
> "Find friends already on Lore from your contacts."

**Errors** say what happened in plain words, then what to do. No codes, no blame, no apology.

> "Couldn't reach search. Type the name and hit +."
> "Couldn't build the card. Try again."
> "Username is required."
> "An invite code is required to join."

The shape is "Couldn't *verb* *thing*." plus a next step. The fallback is "Something went wrong."

These are the strings the app writes itself. Most network failures on `main` do not go through them: login, profile save, Find Friends, and "Save to this night" show the server's message or `error.localizedDescription` as is. New code should catch the error and show a line in the shape above.

**Confirmations** are one quiet line.

> "Saved to your night."

**Privacy and permissions** state what Lore does, then what it does not do.

> "Your contacts are matched privately and never posted."
> "Lore is invite-only. Ask a friend for their code."
> "Nothing is uploaded until you choose to add it." (photo permission prompt)

**Insight lines** (reveal, rank flow) read like an observation from a friend.

> "Your gut put it 0.8 above its stop average — the night was more than its parts."
> "Its stops average 7.4 — but a night is more than its parts."

**Generated text** follows the same voice.

> Auto-title: "noah's Friday night" (the username as typed, plus the weekday), or "Your Friday night" with no username
> Rank context: "a standout night" (9+), "a great night" (7+), "a solid night" (5+), "a rough one"
> Invite message: "Join me on Lore — log your nights out and see your friends' too."

**About other people.** The mock feed says "her 3rd best night ever". Lore does not know anyone's pronouns, so strings built from real data stay neutral, as the live feed's rank context already does ("a great night").

### Quick check

| Instead of | Write |
|---|---|
| "Submit" | "Save changes" |
| "Create New Evening" | "New night out" |
| "Oops! Something went wrong!" | "Couldn't save your night. Try again." |
| "No Data Available" | "No stops yet. Add where the night took you." |
| "Rate this venue" | "Your gut take?" |
| "Loading..." | "Saving…" |
| "N/A" | "—" |

---

## 7. Known inconsistencies on main

These exist in the code. Do not treat them as precedent, and do not fix them as a side effect of a feature job.

- **`Color.white` versus `Theme.cream`.** Same value, used interchangeably. New code uses `Theme.cream`.
- **Hardcoded highlight wash.** `Color(hex: "FBF1DF")` appears in `Chip` and `TimelineSection`.
- **Disabled `PrimaryButton` label.** The intent is a `muted` label on `line`. The label carries two `.foregroundColor` modifiers and the inner `.white` takes precedence, so a disabled button shows white text on pale `line` and is close to unreadable. Do not work around it at call sites; `ben/theme-cleanup` removes the extra modifier.
- **"Find Friends"** is Title Case, both as a button and as a nav title.
- **"Done" placement** differs between Find Friends (trailing, rose) and the share editor (leading, muted).
- **Missing periods.** In Find Friends, one empty-state line has no period and the other ends in "!". The feed hint "Follow friends to see their nights" has none either.
- **Radius drift.** 13 next to 14, 18 next to 16, 9 and 10 next to 8.
- **Font size drift.** Pairs like 21/22, 14/14.5, and 11/11.5 fill the same role.
- **Fields restyled by hand.** `SecureField`, the bio field, and the two place-search fields repeat `AppTextField`'s modifiers inline.
- **All-caps labels off the overline recipe.** The Spots category header (12.5 bold `ink`) and the reveal's "YOUR NIGHT WITH …" line (13 regular).
- **Raw error text.** Login, profile save, Find Friends, and "Save to this night" show the server's message or `error.localizedDescription` unedited.
- **A placeholder that repeats its label.** "Enter your invite code" under "Invite code". The password field has no placeholder at all.
- **Vocabulary slips.** "venues" in the stop-search help text, "No users found" in Find Friends.
- **Pushed screens have no `ScrollView`.** `NightsView` and `SpotsView` are pushed as bare `VStack`s; the root's `ScrollView` wraps only the tab content, so a list taller than the screen has nothing to scroll it.
- **The rank step has no exit.** No back or close in its `StepHeader`, and swipe-to-dismiss is disabled for the whole flow.
- **Dead code.** `StopRowEditing` in `AddFlow.swift` is not used anywhere; `TimelineSection` replaced it. Do not copy from it. `Theme.serif` is also never called.
- **No accessibility labels** on icon-only buttons, and no Dynamic Type.

---

## 8. Pending: `ben/theme-cleanup`

`origin/ben/theme-cleanup` (PR #5, four commits ending at `1e54304`) rewrites `Theme.swift` and moves every view onto it. It is not merged into `main` as of `7f535f6`. Until it is, the tokens in sections 1 to 3 are the ones that compile, and none of the names in this section exist on `main`. This section is here so new code can be written to port with as little hand-mapping as possible.

The two sides share no token names. `main` has `ink`, `muted`, `rose`, `wine`, `blush`, `amber`, `paper`, `cream`, `line`, `frameBg`. The branch has `text`, `textSecondary`, `border`, `accent`, `onAccent`, `accentWash`, `surface`, `background`, `loved`, `fine`, `meh`, `scrim`, `onScrim`.

### What changes

- Tokens are named by role and resolve separately for light and dark. The forced light mode is removed.
- Ten colors become thirteen, but three hues become one: `wine` and `amber` both fold into `accent`, so the highlight no longer has a color of its own.
- Score bands get their own colors (`loved`, `fine`, `meh`), separate from the accent and from secondary text.
- Fonts become five Dynamic Type styles instead of fixed sizes. Serif survives on headlines, scores, and stat values; a night's rank and the times become sans.
- Spacing and radius constants are added to `Theme`, and radii settle on 8, 12, and 16. `PrimaryButton`, the invite button, and the action pills move to 16; hero cards drop from 18 to 16; triage options and the hint box move to 12.
- Gradients become flat fills and the add button loses its shadow.
- The morning debrief stops being a dark screen. It uses `background`, `surface`, `text`, and a standard accent button with a bordered secondary.
- `Color(hex:)`, `Theme.serif`, and the per-user avatar colors are removed. Every avatar is `accent` with an `onAccent` initial.

### Color mapping

| On `main` | On `ben/theme-cleanup` | Light / dark |
|---|---|---|
| `ink` | `text` | `#1A1614` / `#F3EEE6` |
| `muted` | `textSecondary` | `#6F675F` / `#A69C92` |
| `line` | `border` | `#E3DBD1` / `#322C28` |
| `rose` | `accent` | `#C23B56` / `#F2A8B4` |
| `.white` on rose | `onAccent` | `#FFF8F6` / `#1A1614` |
| `blush` | `accentWash` | `#F8E6EA` / `#3C242A` |
| `wine` (as text, or as an avatar background) | `accent` | |
| `wine` to `rose` gradient (invite button, throwback card) | flat `accent` | |
| `ink` to `wine` gradient (debrief) | `background` | |
| `.white` and `.white.opacity(…)` on the debrief | `text`, `textSecondary`, `surface`, `border` | |
| `ink` as a fill with a white glyph (add-stop button) | `text` fill, `background` glyph | |
| `cream`, `Color.white` as a surface | `surface` | `#FBF8F4` / `#1C1916` |
| `paper` (page, or inset inside a card), `frameBg` | `background` | `#F3EEE6` / `#12100E` |
| `amber` (star, streak flame, first trophy, highlight text and chip border) | `accent` | |
| `#FBF1DF` highlight wash | `accentWash` | |
| `#B0A8A0`, `#C8956A` (second and third trophies) | `textSecondary`, `border` | |
| Feed avatar colors, `#9A6A2E` in the leaderboard | `accent` (leaderboard counts: `accent` for you, `text` for others) | |
| Band colors `rose` / `amber` / `muted` | `loved` / `fine` / `meh` | `#1F6B45` / `#8FCBAA`, `#6E5220` / `#E2C48A`, `#6E5A54` / `#CDB5AC` |
| `Color.black.opacity(0.3)` and `(0.4)` over photos, white glyph | `scrim`, `onScrim` | black at 45%, white, the same in both modes |

`line` as a fill (disabled button, "Following", bar tracks, photo placeholders, unstarred stars, empty-state icons) follows `line` to `border`. Nothing on the branch replaces `frameBg` as a separate color.

Because `amber`, `wine`, and `rose` all land on `accent`, two things that differ on `main` look the same on the branch: a highlighted timeline node and a plain one, and a highlighted stop's category icon in the reveal. In both places the star glyph is the only thing left marking the highlight. `Chip` keeps a visible difference (wash fill, accent border, star).

### Type, spacing, radius

| Token | Value |
|---|---|
| `Theme.display` | `.largeTitle`, serif, semibold (34 at default size) |
| `Theme.score` | `.title`, serif, semibold (28) |
| `Theme.title` | `.title3`, serif, semibold (20) |
| `Theme.body` | `.body` (17) |
| `Theme.caption` | `.caption`, medium (12) |
| `spaceXS` / `SM` / `MD` / `LG` / `XL` | 4 / 8 / 12 / 16 / 24 |
| `radiusSM` / `MD` / `LG` | 8 / 12 / 16 |

The branch assigns styles by role, not by today's point size:

| Becomes | What on `main` |
|---|---|
| `display` | The wordmark (header and login), `StepHeader` and reveal titles, the debrief greeting, `StatCard` values, avatar initials (scaled down to fit), empty-state icons |
| `score` | `ScorePill` at both sizes, the reveal's hero score (72 pt today, 28 on the branch), per-stop scores, the throwback and debrief scores |
| `title` | Card and row headlines: feed post, `NightCard`, throwback, compare and triage cards, profile name, the debrief night title, leaderboard counts. Also the add button's `plus`. |
| `body` | Button labels, inputs, row titles and names, body copy and empty-state copy, the feed byline, text links, triage option labels, and the numerals that were small serif (a night's "#4", the time stepper). Add `.fontWeight(.semibold)` where `main` was semibold. |
| `caption` | Everything smaller or secondary: field labels, chips, pills, tags, metadata, timestamps, help text, inline errors, status lines, overlines, tab labels, `StepHeader` subtitles, prompts above a choice, "vs" |

Weight carries over as a modifier: `.fontWeight(.semibold)` or `.bold()` on top of the token. `caption` is medium by default, so today's regular-weight small text gets slightly heavier. Symbols take the same tokens (`Image(systemName:).font(Theme.caption)`) in place of point sizes.

### Writing code today that ports cleanly

- Use `Theme` tokens for every color. A raw `Color.white`, `.black`, or hex literal is something a person has to find and map by hand later.
- Use `Theme.cream` for surfaces and `Theme.paper` for page backgrounds, so each maps to exactly one new token.
- Use `.white` only for content on a rose fill, where it maps to `onAccent`. White as a surface is `Theme.cream`.
- Do not introduce gradients or shadows, and do not build anything new on the dark debrief treatment.
- Do not add new uses of `Theme.wine`; it has no successor other than `accent`.
- Do not let amber-versus-rose carry meaning alone. Pair the highlight with the star glyph, which survives the port.
- Do not hand-pick score colors; go through `bandForScore(_:)`. In particular do not use `Theme.muted` or `Theme.rose` to mean a band.
- Prefer 4, 8, 12, 16, 24 for spacing and 8, 12, 16 for radii when the neighboring code does not force another value.
- Let text wrap and avoid fixed heights around text, since sizes will scale.

### Merge note

The branch was cut before the share card landed (PRs #6 and #8 on `main`). It does not contain `ShareCard.swift`, `ShareCardEditor.swift`, or `SupabaseAPI.saveNightCard`, and neither its `NightsView` nor its `FeedPostCard` has a share button. On `main` that code references `Theme.paper`, `Theme.ink`, `Theme.muted`, `Theme.rose`, `Theme.amber`, `Theme.line`, `Theme.blush`, and `Color(hex:)`, all of which the branch deletes, so it needs porting as part of that merge. `CardTheme`'s six hex literals need a replacement for `Color(hex:)` as well, since the branch's hex initializer is private to `Theme.swift`.

---

## 9. Checklist for a new screen

- [ ] Background set: `Theme.paper` for a sheet or flow; nothing for a tab root.
- [ ] Gutters: 16 on a tab root, 18 in a sheet, 24 on a full-screen moment. Bottom 90 on a tab root.
- [ ] Every color is a `Theme` token. No hex, no `Color.white`.
- [ ] Every font size is in the type scale. Serif only for night titles, card headlines, scores, ranks, and times.
- [ ] Cards are cream, radius 16, 1 pt `line` border, no shadow.
- [ ] One `PrimaryButton`, at the bottom, verb-first, sentence case, with a busy title.
- [ ] Shared components used where they fit: `FieldLabel`, `AppTextField`, `ScorePill`, `Chip`, `PlaceMeta`, `AvatarView`, `StepHeader`.
- [ ] Icons from the vocabulary table; outline unless selected; category icons via `Category.icon`.
- [ ] Empty, loading, and error states exist, all inline.
- [ ] Copy says night, stop, spot, highlight, log. Sentences have periods; buttons and labels do not. No exclamation points.
- [ ] Icon-only buttons have an `.accessibilityLabel`.
