# Lore style guide

How Lore looks, reads, and is put together, written so a feature job can follow it without re-reading every view.

- **Describes:** `main` at `65ed768` (iOS 17, SwiftUI, light and dark). The theme cleanup (PR #5) is merged there as `424eec5`. Every token, text style, and spacing constant named here is defined in `LoreApp/Theme.swift` on that commit.
- **Source of truth:** `LoreApp/Theme.swift` for color, type, spacing, and radius. `LoreApp/Views/Shared.swift` for shared components. If this doc and the code disagree, the code wins and this doc needs fixing.
- **Use these names.** Color, type, spacing, and radius in new UI come from `Theme`. Do not add a hex literal, a one-off point size, or a color named for a hue.

## The short version

1. Colors come from `Theme`. No new hex literals. `Color.white` and `Color.black` are already spoken for by `onScrim` and `scrim`.
2. `accent` is the only action hue. It means tappable or selected. `loved`, `fine`, and `meh` are score colors and never a button or a link.
3. `display`, `title`, and `score` are serif. `body` and `caption` are the system sans. There is no sixth style.
4. Pick a text style from the [type scale](#2-type-scale). Do not pass a point size to `.font(.system(size:))`.
5. A card is `Theme.surface`, `Theme.radiusLG`, a 1 pt `Theme.border` stroke, and no shadow.
6. One `PrimaryButton` per screen, at the bottom, with a verb label in sentence case.
7. Icons are SF Symbols, outline by default, `.fill` when selected. Category icons come from `Category.icon`.
8. Say "night", "stop", "spot", "highlight", "log". Sentence case. Periods on sentences, none on buttons or labels.
9. Errors are one plain inline sentence, not an alert: what happened, then what to do. `accent` when it blocks the task, `textSecondary` when the person can carry on.
10. Tab-root content needs `.padding(.bottom, 90)` so the raised add button does not cover it.

---

## 1. Colors

### Theme tokens

All defined in `LoreApp/Theme.swift` as `Theme.<name>`. Each adaptive color resolves from the interface style at render time. The hex values below live in LoreCore's `Palette` (`Packages/LoreCore/Sources/LoreCore/Palette.swift`), where `PaletteContrastTests` checks every text pairing against WCAG AA (4.5:1) in both modes.

| Token | Light | Dark | Role | Use it for |
|---|---|---|---|---|
| `text` | `#1A1614` | `#F3EEE6` | Primary text | Titles, body, field input. Also the app-wide default foreground (set in `LoreApp.swift`). As a fill it is the square add-stop button beside a place-search field, with a `background` glyph. |
| `textSecondary` | `#6F675F` | `#A69C92` | Secondary text | Captions, metadata, timestamps, overline labels, inactive tabs, neutral icons, "Cancel", help under a field. |
| `border` | `#DCDCE0` | `#322C28` | Hairline | 1 pt strokes and dividers. Also disabled button fill, the "Following" fill, unstarred stars, empty-state icons, and the third-place trophy. |
| `fieldBorder` | `#8F8882` | `#6A645F` | Field outline | The 1 pt outline of text fields. Darker than `border` so a field's edge is at least 3:1 against `surface` and `background` (WCAG 1.4.11). Cards and dividers keep `border`. |
| `accent` | `#BE3753` | `#F2A8B4` | The action hue | Primary buttons, selected chips, the active tab, text links, leading row icons, inline errors, the starred stop, the first-place trophy. Also the app-wide `.tint`. Not a score color. |
| `onAccent` | `#FFFFFF` | `#1A1614` | Content on `accent` | Labels and glyphs on an `accent` fill, including avatar initials. |
| `accentWash` | `#FBEEF1` | `#3C242A` | Accent wash | Background behind accent content: tinted pills, soft-selected chips, the highlighted `Chip`, icon tiles in search results, `ScoreUnlockHint`. |
| `surface` | `#F5F5F7` | `#1C1916` | Card and chrome | Cards, the header, the tab bar, text fields, the debrief card. |
| `background` | `#FFFFFF` | `#12100E` | Page | Root shell, sheets, flows, login, and the morning debrief. Also the inset fill inside a `surface` card (unselected chips, reaction pills when off). |
| `destructive` | `#B3261E` | `#FF6B61` | Destructive text | The Discard button on the discard dialog. 4.5:1 or more on `background` and `surface` in both modes, unlike iOS's systemRed in light. |
| `loved` | `#1F6B45` | `#8FCBAA` | Loved scores | The "Loved it" band only. Never a button, link, or icon that is not a score. |
| `fine` | `#6E5220` | `#E2C48A` | Fine scores | The "It was fine" band only. A missing score uses this band. |
| `meh` | `#6E5A54` | `#CDB5AC` | Meh scores | The "Not great" band only. |
| `danger` | `#C0392F` | `#FF453A` | Destructive text | "Delete account". Use instead of `.red` (3.1:1 in light mode). |
| `warning` | `#AD4E00` | `#FF9F0A` | Warning text | A failed photo upload. Use instead of `.orange` (2.0:1 in light mode). |
| `pinLoved` / `pinFine` / `pinMeh` | `#C0392F` / `#AD4E00` / `#68686D` | `#FF453A` / `#FF9F0A` / `#8E8E93` | Map pins | Places map pins, legend dots and the callout score, by band. |
| `onPin` | `#FFFFFF` | `#1A1614` | Glyph on a pin | The category glyph on the callout's filled pin circle. |
| `scrim` | black at 45% | black at 45% | Photo dimmer | `Color.black.opacity(0.45)`. Stays dark in both modes because the photo does not flip. Avatar-upload overlay and the circle behind a photo's remove glyph. |
| `onScrim` | white | white | Glyph on `scrim` | `Color.white`. The remove glyph on a photo thumbnail. |

`scrim` and `onScrim` are the only tokens that are not adaptive hex pairs.

### How surfaces stack

- The tab shell, sheets, flows, login, and the morning debrief set `Theme.background`. Cards and fields on top are `Theme.surface`.
- `RootView` paints `Theme.background` once behind everything. Tab content does not need a second page color unless it is a pushed screen building its own stack.
- Light mode is a white page (`#FFFFFF`) with light grey cards (`#F5F5F7`), so a card sits slightly darker than the page. Dark mode keeps a lighter card on a darker page.
- Inside a `surface` card, an inset element goes back to `Theme.background` (an off reaction pill, an unselected `Chip`). In light mode that is white on the grey card; in dark mode it is darker than the card.
- Depth comes from `border`, not shadows. The shadows that remain are on the exported share card, which is an image, not app chrome. The add button has no shadow.

### Score colors

Scores are colored by band. Never pick a score color by hand.

`band(for:config:)` in `Models.swift` attaches the color. With `RankingConfig.standard` the ranges are:

| Band | Range | Label | Color |
|---|---|---|---|
| Loved | 6.8 to 10.0 | "Loved it" | `Theme.loved` |
| Fine | 3.4 to 6.7 | "It was fine" | `Theme.fine` |
| Meh | 0.0 to 3.3 | "Not great" | `Theme.meh` |

`bandForScore(_:)` sends a missing score to Fine. At or above `lovedLow` (6.8) is Loved; at or above `fineLow` (3.4) is Fine; anything lower is Meh.

`displayBand(bucket:score:scoresVisible:)` is what rows should call. While scores are hidden and a bucket was picked, the band follows the bucket. Once scores are visible, it follows `bandForScore`. `RankingConfig.minRankedBeforeScores` is 10: until a list has that many ranked items, `ScorePill` shows the band label instead of the number.

`ScorePill` draws the number, or the label, in `band.color` on that color at 8% opacity.

Map pins are the exception that should not spread. `pinColor(for:)` in `PlacesMapView.swift` returns `.red`, `.orange`, and `.gray`. New score UI uses `loved`, `fine`, and `meh`.

### Text on color

- On `accent`: `onAccent`. Secondary text on that fill is `onAccent` at 0.75 to 0.85 opacity (the throwback card).
- On `accentWash`: `accent` for actions and icons, `text` for reading text.
- On `scrim`: `onScrim`.
- The morning debrief is an ordinary page: `background`, a `surface` card, `text`, an `accent` primary button, and a secondary button that is `text` inside a `border` stroke. It does not use a separate dark treatment.

### Fills, not gradients

App chrome has no gradient. The invite button and the "On this day" card are a flat `accent` fill with `onAccent` content. Do not add a gradient or a shadow to chrome.

### Contrast, approximately

Ratios calculated from the light and dark hex values, not measured on a device. WCAG AA asks for 4.5:1 on text and 3:1 on large text and icons.

| Pair | Light | Dark |
|---|---|---|
| `text` on `background` | about 18.0:1 | about 16.4:1 |
| `text` on `surface` | about 16.5:1 | about 15.2:1 |
| `textSecondary` on `background` | about 5.5:1 | about 7.0:1 |
| `textSecondary` on `surface` | about 5.1:1 | about 6.5:1 |
| `accent` on `background` | about 5.4:1 | about 10.0:1 |
| `accent` on `surface` | about 5.0:1 | about 9.2:1 |
| `accent` on `accentWash` | about 4.8:1 | about 7.5:1 |
| `destructive` on `background` | about 6.5:1 | about 6.8:1 |
| `destructive` on `surface` | about 6.0:1 | about 6.3:1 |
| `onAccent` on `accent` | about 5.4:1 | about 9.4:1 |
| `loved` / `fine` / `meh` on `surface` | about 5.9 / 6.7 / 5.9:1 | about 9.4 / 10.4 / 9.0:1 |
| `fieldBorder` on `background` / `surface` (non-text, 3:1) | about 3.5 / 3.2:1 | about 3.3 / 3.0:1 |

`textSecondary` clears 4.5:1 on both page colors in both modes. Light `accent` (#BE3753) is 5.0:1 on `surface` and 5.4:1 on the white page (the old #C23B56 was 4.49:1 on the old cream page). Use `accent` freely for controls, icons, and short labels. Do not set a long paragraph in `accent`. Score colors clear AA for text on `surface` in both modes, and they still stay on scores. `LoreAppTests/LightModePaletteTests.swift` checks these pairs.

### Literals that exist outside `Theme`

These are in the app today. They are listed so you can recognize them, not so you can add more.

| Literal | Where | What it is |
|---|---|---|
| `Color(hex:)` values on `CardInk` | `ShareCard.swift` | The exported share card's own fixed palette (Night mode): Lore's colours pinned so the image doesn't change with the phone's light or dark mode. The card is an image, not app chrome, and does not follow `Theme`. `Color.init(hex: String)` exists for that card. New chrome does not call it. |
| `.red` `.orange` `.gray` | `pinColor` in `PlacesMapView.swift` | Map pins. New score color uses `loved`, `fine`, `meh`. |
| `.font(.system(size:))` | Map, search, spot detail, want-to-try, night recap, the share-card editor, and the share card | Fixed sizes that skipped the text styles. New text uses the five styles in section 2. The share card is an exported image and keeps fixed sizes on purpose. |

### App-level settings

`LoreApp.swift` sets `.tint(Theme.accent)` and the default `.foregroundColor(Theme.text)`. It does not force a color scheme. Light and dark follow the system, because every adaptive token resolves from the interface style.

The launch screen is generated by iOS (`INFOPLIST_KEY_UILaunchScreen_Generation`, no color set), so it is the system background: white in light mode, which matches the white page.

---

## 2. Type scale

Five Dynamic Type styles, all on `Theme`. Point sizes below are the default content size, from the comment in `Theme.swift` ("Five sizes: 34, 28, 20, 17, 12"). They scale with the system text size. Do not replace them with a fixed `Font.system(size:weight:design:)`.

| Token | Definition | Default size | Design |
|---|---|---|---|
| `Theme.display` | `Font.system(.largeTitle, design: .serif, weight: .semibold)` | 34 | Serif |
| `Theme.score` | `Font.system(.title, design: .serif, weight: .semibold)` | 28 | Serif |
| `Theme.title` | `Font.system(.title3, design: .serif, weight: .semibold)` | 20 | Serif |
| `Theme.body` | `Font.system(.body)` | 17 | Sans |
| `Theme.caption` | `Font.system(.caption, weight: .medium)` | 12 | Sans, medium |

`display`, `title`, and `score` already include semibold. `caption` is already medium. `body` is the system body weight. Add `.fontWeight(.semibold)` or `.bold()` on top when the role needs more emphasis. Do not add a second font family.

### When to use serif

Serif marks the things the app is about. That is exactly `display`, `title`, and `score`:

- a flow headline, the debrief greeting, a stat value, avatar initials (`display`). The wordmark is the app icon's drawing, not type: see `LoreWordmark` below
- the title of a night, or the name of a place when it is the headline of a card (`title`)
- a score numeral (`score`)

A night's rank ("#4") and the times are `body`, not serif. Everything else is `body` or `caption`: labels, buttons, metadata, chips, form fields, place names in rows.

### Which style

| Style | Use it for |
|---|---|
| `display` | `StepHeader` title. The reveal's night title and its hero score or rank. The debrief greeting ("Good morning, …"). `StatCard` value. Avatar initials, scaled down with `.minimumScaleFactor(0.3)` so the initial fits the circle. Empty-state icons. |
| `score` | `ScorePill` when it shows a number. Per-stop scores on the reveal. The throwback score. The debrief score. |
| `title` | Card and row headlines: feed post, `NightCard`, throwback, compare and triage cards, profile name, the debrief night title, the "Log it before the details fade." prompt. Also the add button's `plus`. |
| `body` | Button labels, inputs, row titles and names, body copy, empty-state copy, the feed byline, text links, triage option labels, a night's "#4", a stop's time. Add `.fontWeight(.semibold)` where the text is a title or a control. |
| `caption` | Field labels, chips, pills, tags, metadata, timestamps, help under a field, inline errors, status text, overlines, tab labels, `StepHeader` subtitles, prompts above a choice, "vs", the band label inside a hidden `ScorePill`. |

Symbols take the same tokens: `Image(systemName:).font(Theme.caption)` rather than a point size. `.fontWeight(.semibold)` on an icon button, `.bold()` on an overline.

### Rules

- **Do not add a text style or a point size.** Find the role above and use its token.
- **Weight tracks function.** `body` for reading. `caption` is medium already, which is the chip and label weight. Semibold for anything tappable or anything that titles a row. Bold for overlines (`SectionLabel` uses semibold; a few overlines add `.bold()`), badges, and a name emphasized inside a sentence.
- **Mixed emphasis in one sentence** uses `Text` concatenation, with one font on the whole expression:

  ```swift
  (Text("with ").foregroundColor(Theme.textSecondary) +
   Text(ev.person).foregroundColor(Theme.accent).fontWeight(.semibold) +
   Text(" · \(formatDateLabel(ev.date))").foregroundColor(Theme.textSecondary))
      .font(Theme.caption)
  ```

- **Let titles wrap.** User-written titles use `.fixedSize(horizontal: false, vertical: true)` or a multiline alignment. Use `.lineLimit(1)` only on metadata. Dynamic Type will grow these styles; do not pin text inside a fixed height.
- **Usernames and emails wrap without hyphens.** Show an @username or an email address with `WrappingText` (or `TextBreaks.wrappable` for a string inside other text). It breaks at `_`, `.` and `@` instead of being cut short or hyphenated mid-word.
- **No letter-spacing in app chrome.** `.tracking` belongs to the share card, if it is used at all.

---

## 3. Spacing and layout rhythm

### The constants

`Theme.swift` defines five spacing constants and three radii. New layout uses these and not a nearby number.

| Token | Value |
|---|---|
| `Theme.spaceXS` | 4 |
| `Theme.spaceSM` | 8 |
| `Theme.spaceMD` | 12 |
| `Theme.spaceLG` | 16 |
| `Theme.spaceXL` | 24 |
| `Theme.radiusSM` | 8 |
| `Theme.radiusMD` | 12 |
| `Theme.radiusLG` | 16 |

### Screen structure

Most screens are a `ScrollView` wrapping one leading-aligned `VStack`. Short fixed screens (the first add step, the rank steps, the debrief) are a plain `VStack` with a `Spacer`. Only the rank steps, the reveal, and empty states center their content. The friend picker uses a `List`, and the photo pager uses a `TabView`. Nothing uses `Form` or `Divider()`.

`RootView` sets `Theme.background` behind the header, the tab content, and the tab bar. Nights and Spots are pushed on the profile `NavigationStack`, and each destination is its own `ScrollView`.

### Gutters

| Context | Horizontal | Notes |
|---|---|---|
| Tab content (Feed, Profile, and the pushed Nights and Spots) | `spaceLG` (16) | Top is `spaceSM` (8). Profile's top padding is a literal 14. **Bottom is a literal 90** to clear the tab bar and the raised add button. 90 is not a `Theme` constant; it stays 90. |
| Sheets and the add flow | literal 18 | `.padding(18)` on all sides. The header uses 18 horizontally and on top. 18 is not a spacing token. Match it on a new sheet so the sheet lines up with Edit night; do not invent a token for it. |
| Login, morning debrief | `spaceXL` (24) | The debrief pads the page with `spaceXL`. Login uses the same page color with its own top padding on the wordmark. |

### Vertical rhythm

Prefer a spacing token. The code also uses a few literals (6 between a `FieldLabel` and its field, 14 under a `StepHeader`, 10 between stacked debrief buttons, 22 above a profile overline). Those are existing. A new gap should be `spaceXS`, `spaceSM`, `spaceMD`, `spaceLG`, or `spaceXL`.

| Between | Spacing |
|---|---|
| Feed cards | `spaceMD` (12) |
| Stacked blocks inside a card | `spaceSM` (8) or `spaceMD` (12) |
| `FieldLabel` and its field | 6, in the login and edit-profile forms |
| An overline and the content under it | `spaceSM` (8) |
| Chips in a wrap row | `WrapHStack` defaults to 6 |
| Icon and text inside a chip | `spaceXS` (4) |
| Page sections that need air | `spaceXL` (24) |

### Padding inside containers

| Container | Padding |
|---|---|
| Feed post, throwback | `spaceLG` (16) |
| `NightCard` | `spaceMD` (12) |
| Debrief card | literal 18 |
| Text field | `spaceMD` (12), from `AppTextField` |

### Corner radii

| Radius | Used on |
|---|---|
| Capsule | Chips and tags. Some action pills get a close result from `radiusLG` (16) on a short label; new pills can use `Capsule()`. |
| Circle | Avatars, icon buttons, the add button |
| `radiusLG` (16) | Cards, `PrimaryButton`, the invite button, the throwback card, the debrief card |
| `radiusMD` (12) | Text fields, inline row cards, photo thumbnails, the add-stop button, `ScorePill` |
| `radiusSM` (8) | Small icon tiles in search results |

Write `Theme.radiusMD` and `Theme.radiusLG`, including on the stroke overlay. A few overlays still spell `12` or `16` next to a constant of the same value. The debrief's secondary button spells `14`, which is not a token. New work uses 8, 12, or 16 through the constants.

### Borders and dividers

- Border: `.overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))`. The radius in the overlay must match the corner.
- Emphasis: the same stroke in `Theme.accent` at 2 pt. `NightCard` does this while `fresh` is true, for the night just logged.
- Divider: a hairline overlay, not `Divider()`:

  ```swift
  .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
  ```

### Touch targets

`StepHeader` back and close are 34 pt circles. The debrief close button is 36. The add button is 52. The add-stop button is 46. For a new icon button use at least a 34 pt circle, and prefer a 44 pt tappable area.

---

## 4. Components

Shared components live in `LoreApp/Views/Shared.swift` unless noted. Use them before building anything new.

| Component | What it is |
|---|---|
| `PrimaryButton(title:disabled:action:)` | The full-width `accent` button |
| `AppTextField(placeholder:text:)` | The standard text field |
| `FieldLabel(label:)` | The label above a field or control group |
| `StepHeader(title:sub:onBack:onClose:)` | Headline and back/close circles for a flow step |
| `ProgressDots(done:total:)` | Segmented progress bar for a flow |
| `SectionLabel(n:unit:)` | Count overline, e.g. "3 NIGHTS" |
| `ScorePill(score:band:small:hidden:)` | The colored score badge. `hidden` swaps the number for the band label. |
| `ScoreUnlockHint(remaining:unit:)` | "Rank N more nights to unlock scores", `accent` on `accentWash` |
| `Chip(name:icon:highlight:)` | Read-only stop chip. Highlight uses `accentWash`, an `accent` stroke, and a star. |
| `PlaceMeta(area:price:compact:)` | "Mission, SF  ·  $$" |
| `WrapHStack(spacing:)` | Flow layout for chip rows. Default spacing is 6. |
| `AvatarView(url:initial:size:bg:)` | Photo with an initial fallback. `size` defaults to 56, `bg` to `Theme.accent`. The initial is `display`, scaled down, in `onAccent`. |
| `StatCard(icon:label:value:sub:accent:)` | Profile stat tile (`ProfileView.swift`). The value is `display`. |
| `NightCard(ev:rank:score:db:fresh:)` | A ranked night row. Optional `bucket`, `showScore`, `photoURLs`, and `tagged`. |
| `FlowChips(stopIds:db:)` | A night's stops as a wrapping row of `Chip`s (`NightsView.swift`) |
| `ItineraryLine(stops:)` | The night's route: start time, the stops joined by arrows, and the highlight. Flows stop by stop (`RouteFlow`): an arrow leads a wrapped row, the dot before the highlight drops at a wrap (`FeedView.swift`) |
| `TimelineSection(stops:)` | Editable stop list on a time rail (`TimelineSection.swift`) |
| `NightPhotosSection(images:)` | Photo picker strip (`NightPhotosSection.swift`) |
| `ShareCardEditor(data:isPresented:cover:)` | The share-card sheet. Pass `cover` only for a night the user owns. |
| `ShareSheet(items:)` | The iOS share sheet (`ShareSheet.swift`) |
| `ModerationMenu(target:circled:onBlocked:confirmLeave:)` | The "…" menu with Report and Block for someone else's night, comment or account (`ReportBlock.swift`). Hides itself on your own content. Pass `confirmLeave` on a night you're tagged on to add "Leave this night", with `.leaveNight(_:isPresented:onLeft:)` to ask first. |
| `.question(_:message:action:isPresented:onConfirm:)` | A question before something is removed, in a sheet as tall as its text with the action and **Cancel** (`Shared.swift`). Use it instead of `confirmationDialog` when the message is more than a short line: iOS 26 cuts long ones off at the largest text sizes and shows no Cancel. |
| `LeftNightLine(text:night:onRejoined:)` | "You left this night." with **Undo** right after leaving, or **Rejoin** later (`ReportBlock.swift`). Show it while `LeftNightsStore` has the night. |

### Buttons

Listed from most to least prominent. A screen has at most one primary.

**Primary.** `PrimaryButton`. Full width, `accent` fill, `onAccent` label in `body` semibold, 15 pt vertical padding, `radiusLG`. It sits at the bottom of the form or step.

- Disabled: `border` fill, `textSecondary` label. Pass `disabled:` rather than hiding the button.
- Busy: swap the title and disable, e.g. `title: saving ? "Saving…" : "Save changes", disabled: saving`.
- A button that advances a flow ends in an arrow: "Add the stops →".

**Text link.** `accent`, semibold, `body` or `caption`, no background: "Log out", "Don't have an account? Sign up".

**Pill.** A compact action that sits inside content.

| Variant | Recipe | Example |
|---|---|---|
| Filled | `onAccent` on `accent`, `caption` semibold, `radiusLG` | "Follow" |
| Tinted | `accent` on `accentWash`, `caption` semibold | "Find Friends" |
| Done | `textSecondary` on `border` | "Following" |

**Icon button.** A glyph centered in a circle.

```swift
Image(systemName: "pencil")
    .font(Theme.caption).fontWeight(.semibold)
    .foregroundColor(Theme.accent)
    .frame(width: 36, height: 36)
    .background(Theme.accentWash).clipShape(Circle())
```

- Tinted (`accent` on `accentWash`): the main action on a card or header, such as edit or share.
- On fill (`onAccent` on `accent`): the camera badge on the avatar, the add button.
- Plain (`text` or `textSecondary` on `surface`, 34 pt): back and close in `StepHeader`. Back is `arrow.left`, close is `xmark`.

**Selectable chip.** For picking one or many from a short set (category, taste tags).

```swift
Text(label)
    .font(Theme.caption).fontWeight(.semibold)
    .foregroundColor(on ? Theme.onAccent : Theme.textSecondary)
    .padding(.horizontal, 11).padding(.vertical, 7)
    .background(on ? Theme.accent : Theme.surface)
    .overlay(Capsule().stroke(on ? Theme.accent : Theme.border, lineWidth: 1))
    .clipShape(Capsule())
```

A softer selected state (`accent` text on `accentWash`, `accent` stroke) is for a choice that should not compete with a solid chip nearby: reaction pills, and activity subtypes under an already solid category chip. Subtype chips use a dashed `border` until selected.

**On a page, not on a dark special case.** The debrief's main action is the same `accent` / `onAccent` / `radiusLG` button as `PrimaryButton`. The dismissal is `text` inside a `border` stroke. There is no white-on-dark button style.

**Toolbar buttons.** In sheet nav bars, plain system text buttons. "Cancel" goes leading in `textSecondary`. "Done" goes trailing in `accent` when it means finished, leading in `textSecondary` when it means leave. New sheets: leading and `textSecondary` for "leave without saving", trailing and `accent` for "finished".

### Cards and containers

**Standard card.** Feed posts, night cards, stat tiles.

```swift
VStack(alignment: .leading, spacing: Theme.spaceMD) { … }
    .padding(Theme.spaceLG)           // spaceMD for a dense row such as NightCard
    .background(Theme.surface)
    .cornerRadius(Theme.radiusLG)
    .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
```

**Inline row card.** A single row that needs a container: a stop in the timeline, a search result group. Same recipe at `radiusMD` and padding `spaceMD`.

**Plain row.** A list of like things needs no card. Give each row vertical padding and a bottom hairline (`SpotRow`, friend rows).

**Accent card.** `accentWash` for the one tile that should stand out, or for `ScoreUnlockHint`. Reading text on that fill is `text`; the action or the hint is `accent`.

**Hero card.** The throwback card: flat `accent`, `onAccent` text, `radiusLG`, no stroke. Keep it to one per feed.

**Choice card.** The rank flow's compare and triage cards: `surface`, `radiusLG`, a `border` or band-colored stroke, `title` headline. The whole card is the button. Triage options use the band color (`loved`, `fine`, or `meh`) for the dot and the stroke, not `accent`.

**A night in the feed, and in your profile's nights,** is the night page abbreviated (`NightBriefCard`): on the night's own sky, the photo beside the route's map (`NightBriefLayout`), the name with the score, who and when, then the stops in one line; under it only what the screen adds. No live MapKit view in a list.

**Anatomy of a content card,** top to bottom: avatar and byline, then a `title` with the `ScorePill` on the trailing edge, then one or two short annotation sentences with a leading icon, then the itinerary, then photos, then a footer above a hairline. Keep the score on the trailing edge, baseline-aligned with the title.

**Just-added state.** After logging a night the sheet closes, the app switches to Profile → Nights, and the new card gets a 2 pt `accent` stroke for a couple of seconds (`fresh` on `NightCard`). Use the same idea for new creation flows: show the result where it lives rather than a success screen.

The highlight is the star, not a second hue. A starred stop and an ordinary stop both use `accent` on the category icon. `Chip` is the place that still looks different when highlighted (`accentWash`, `accent` stroke, `star.fill`). If a highlight has to be obvious, draw the star.

### Header and tab bar

Both are custom views in `RootView.swift`. The app does not use `TabView`.

**Header** (`HeaderView`). Feed only: the wordmark (`LoreWordmark`, 44 pt) over the date line in DM Mono 11, with the 44 pt Activity bell at the right. `background` ground, no hairline, sizes in LoreCore's `FeedHeaderSpec`. Profile has no app name over it: the banner (`FaceliftProfileTile`) is the top of the page, 4 pt under the status bar.

**Profile banner** (`FaceliftProfileTile`, sizes in `ProfileBannerSpec`). A pastel card, the same in light and dark mode, so everything on it uses fixed colors: `ink` text (labels at 0.70), Share and Settings top right, your bio under your name (0.80, every line, nothing when empty), the stats, and Following and Edit profile (`FaceliftTilePill`: white at 0.55, an ink hairline, 36 pt tall with a 44 pt tap area).

**Wordmark** (`LoreWordmark`, in `Shared.swift`). "lore." from the app icon, as a vector template image (`LoreWordmark` in `Assets.xcassets`) tinted `text`, so it follows light and dark mode. 26 pt tall at the default text size (the "l" about the cap height of `display`), growing with `largeTitle` up to 36 pt. VoiceOver reads "Lore"; `isHeader: true` where it is the screen's title (the header and login). Use it, not `Text("Lore")`, wherever the app shows its name as a logo. The share card, weekly recap and compare card still set "Lore" in type; moving them to the wordmark is a follow-up.

**Tab bar** (`TabBarView`). Two tabs with a raised add button between them.

- Tab: icon in `body` over a `caption` semibold label. Selected is `accent` with the `.fill` symbol; unselected is `textSecondary` with the outline symbol.
- Add button: 52 pt `accent` circle, `onAccent` `plus` in `title`, wrapped in a 6 pt `surface` ring, lifted 22 pt, with no shadow. It opens the add flow as a sheet.
- `surface` background, top hairline.

To add a tab: add a case to `AppTab`, a branch in `RootView`'s `switch tab`, a subtitle in `HeaderView.subtitle`, and a `tabButton` call. Pass the outline symbol name; the code appends `.fill` for the selected state, so the symbol must have a fill variant. Subtitles are a short phrase in sentence case with no period ("What your friends are up to").

### Sheets

| Presentation | Use it for | Examples |
|---|---|---|
| `.sheet` with a nav bar | Editing one thing, or a self-contained tool | `EditNightView`, `EditProfileView`, `ShareCardEditor`, `FindFriendsView` |
| `.sheet` with `StepHeader` | A multi-step creation flow | `AddFlowView` |
| `.fullScreenCover` | A once-a-day moment that deserves the whole screen | `MorningDebriefView` |
| `ShareSheet` | Handing content to iOS | Invite link, share card image |
| `NavigationLink` push | Drilling into your own data | Profile → Nights, Spots, and the map |

**Form sheet skeleton:**

```swift
NavigationStack {
    ScrollView {
        VStack(alignment: .leading, spacing: Theme.spaceLG) {
            VStack(alignment: .leading, spacing: 6) {
                FieldLabel(label: "Who with?")
                AppTextField(placeholder: "A name or nickname", text: $person)
            }
        }
        .padding(18)
    }
    .background(Theme.background.ignoresSafeArea())
    .navigationTitle("Edit night")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
        ToolbarItem(placement: .navigationBarLeading) {
            Button("Cancel") { isPresented = false }.foregroundColor(Theme.textSecondary)
        }
        ToolbarItem(placement: .navigationBarTrailing) {
            Button(saving ? "Saving…" : "Save") { save() }.fontWeight(.semibold)
                .foregroundColor(saving ? Theme.textSecondary : Theme.accent).disabled(saving)
        }
    }
}
```

- Title is inline, sentence case, and names the task: "Edit night", "Edit profile", "Share card".
- On a form longer than the screen (`EditNightView`), Save is in the top bar opposite Cancel, and nowhere else. When it can't save yet it scrolls to the line that says why. On a short sheet the primary button is the last item in the scroll content, not pinned.
- A read-only field is `border` at low opacity, `textSecondary` text, no stroke, with a line under it when there is something to say ("You can change it again after January 27.").

**Flow sheet** (`AddFlowView`): no nav bar. The early steps start with `StepHeader` (`display` title, `caption` subtitle in `textSecondary`). The first step passes `onClose`. Ranking a new night has a back arrow on its first question, which goes back to the night's page with everything still on it; after an answer the same spot is Undo. A ranking opened from somewhere else (a suggested past night, "Rank it too") has an X instead. `.padding(18)`, `Theme.background`, and `.interactiveDismissDisabled()` so a swipe cannot throw away a half-logged night. Ranking steps show `ProgressDots` under the header. A step that advances by button puts it at the bottom with a trailing "→"; the last step's button names where you land ("See it in your rankings").

Reach for inline text first. Three system presentations already exist, and they are the pattern to copy when you need the same thing: an `.alert` titled "Couldn't save" when a bookmark fails (`AddFlow`, `WantToTryView`), a `.confirmationDialog` when discarding photos that never uploaded (`NightPhotosSection`), and `.presentationDetents([.medium, .large])` on the map's night sheet. Do not add an alert for a validation error or a soft failure; those stay inline.

### Forms

- Group: `FieldLabel` then the field, 6 pt apart. Optional help under the field in `caption` and `textSecondary`.
- Optional fields say so in the label: "Phone (optional)".
- Fields are `surface`, `radiusMD`, 1 pt `border`, `spaceMD` padding, `body` text, `accent` tint. Use `AppTextField`. `SecureField` cannot use it, so it repeats the same modifiers by hand; copy them from `LoginView`.
- Dates use the system `DatePicker` with `.labelsHidden()` under a `FieldLabel`.

### Empty states

There is no shared component. The shape is a `display` symbol in `border`, then `body` in `textSecondary`, centered.

```swift
VStack(spacing: Theme.spaceSM) {
    Image(systemName: "mappin").font(Theme.display).foregroundColor(Theme.border)
    Text("No stops yet. Add where the night took you.")
        .font(Theme.body).foregroundColor(Theme.textSecondary)
        .multilineTextAlignment(.center)
}
.frame(maxWidth: .infinity)
```

- The icon is `border`. It is decoration, not a call to action.
- One sentence: what is missing, then what to do about it.
- End of a list: a single `caption` sentence in `textSecondary`, "You're all caught up."
- Never show made-up people or nights as if they were real. With nothing real to show, show the empty state.
- First-run screens (Nights, Spots) may add one static example under the empty state, so a new user sees where things will go. It is visibly labeled "Example" (`ExampleTag`, or a caption that starts with "Example"), it comes from `FirstRunExamples` in LoreCore (real New York places, never from the server), it can't be tapped into or saved, and its score pill shows the band label, never a number.
- A missing value inside a layout is an em dash, "—", never "N/A" or 0.
- If a section has nothing to show and nothing to ask, render nothing (`SuggestedRow` returns `EmptyView()`).

### Loading and status

- The best loading screen is none: keep what was there last time, and show nothing new for the first 0.35 s (`LoaderTiming`).
- Loading a page: `ScreenLoading(screen:)`, a route drawing itself, with its line of words after 2 s. Put `.loaderFades(_:)` on the scroll view or stack that holds both it and the content, so it's held briefly and cross-fades.
- A small wait in a row, a button or a search box: `ProgressView()`. The app draws it as the page's own route, small (`RouteProgressStyle`, set once in LoreApp.swift): the pastels, the glowing dot, the changing routes. On a pastel button it's in the button's ink (`inTint: true`). On a line, a photo or a card of its own: `LineLoader()`. Never `.progressViewStyle(.circular)` or a UIKit spinner.
- A busy button changes its title ("Saving…") and disables.
- An item being enriched in the background shows the small loader (`ProgressView()`) in place of its metadata until the data arrives.
- Errors that block the task: `caption` in `Theme.accent`, inline, directly above the primary button or below the field. Use `.fixedSize(horizontal: false, vertical: true)` so it wraps, as `LoginView` does.
- Soft failures and confirmations: `caption` in `Theme.textSecondary`, inline. A failure is soft when the person can carry on without it.

---

## 5. Icons

- **SF Symbols only,** through `Image(systemName:)`.
- **Size with a text style,** `.font(Theme.caption)` or `.font(Theme.body)`, so the symbol scales with Dynamic Type and aligns with adjacent text. Do not use `.imageScale` or `.resizable()` on symbols, and do not pass a point size for a new symbol.
- **Monochrome.** Color comes from `.foregroundStyle` or `.foregroundColor`: `accent` for an action or a highlight, `textSecondary` for neutral, `border` for decoration, `onAccent` on an `accent` fill, `onScrim` on a photo dimmer. `loved`, `fine`, and `meh` only for scores.
- **Outline by default, `.fill` for selected.** Tabs and reactions build the selected name by appending `".fill"` to the outline name, so choose symbols that have a fill variant. The highlight star spells out both names (`"star.fill"` / `"star"`).

### Sizes

Use a style, not a new point size.

| Context | Style |
|---|---|
| Inline beside caption text, inside a chip or pill | `caption` |
| Leading a row, tab icons, empty-state decoration that should match body text | `body` |
| The add button | `title` |
| Empty state or a hero glyph | `display` |

### Vocabulary

One symbol, one meaning is the aim. Reuse these before choosing a new one.

| Symbol | Meaning |
|---|---|
| `fork.knife` `wineglass` `music.note` `ticket` `cup.and.saucer` `ellipsis.circle` | Dinner, Drinks, Club, Activity, Coffee, Other. Always via `Category.icon`, never hardcoded. |
| `plus` | Add (a night, a stop, a photo) |
| `xmark` | Close or remove (`xmark.circle.fill` on a photo thumbnail, in `onScrim` on `scrim`) |
| `arrow.left` | Back within a flow |
| `pencil` | Edit |
| `square.and.arrow.up` | Share |
| `star` / `star.fill` | The highlight of a night. `accent` when on, `border` when off. |
| `sparkles` | Rank context; "the whole night" |
| `flame` / `flame.fill` | Streaks, drawn by `StreakFlame` in the streak's heat (`StreakHeatTier`): grey under 2 weeks, gold from 2, orange from 4, coral from 8, magenta from 12, white-hot from 26. On the pastel banner the streak sits on an ink chip in the dark-mode colors. |
| `trophy` / `trophy.fill` | Best and top three. First is `accent`, second is `text`, third is `textSecondary`, so each clears 3:1 on the page in both modes. |
| `heart` | Nights |
| `mappin` | Spots and stops |
| `map` | The map entry on Profile |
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
| `lock` | Scores still hidden (`ScoreUnlockHint`) |
| `ellipsis` | More options on a row or card: a `Menu` (`ModerationMenu`, the want-to-do row) |
| `flag` | Report |
| `hand.raised` | Block, and the Blocked people list |
| `person.crop.circle.badge.minus` | Leave a night you're tagged on |

The arrows in "Add the stops →" and "Ippudo  →  Westlight" are text characters, not symbols.

### Accessibility

For a new icon-only button add `.accessibilityLabel("Share night")` using the same wording a text button would have. `SyncBanner`'s dismiss button already does this.

---

## 6. Copy tone

### Voice

Lore sounds like a friend with good taste going over last night with you: warm, brief, a little dry, and willing to have an opinion.

- **Talk to the person.** "Your taste, by the numbers" "Your gut take?" "Here's last night."
- **Short.** Most strings are under eight words. If a sentence needs a second one, the second one says what to do.
- **Opinionated, not cute.** "No star ratings: your ranking is the only verdict." "Off night, even with good spots."
- **Honest about bad nights.** A 4.2 is "a rough one", not "room to grow".
- **Contractions always.** "Couldn't", "can't", "you're", "here's".
- **No exclamation points, no emoji, no "Oops".** One exclamation point exists on `main` ("invite a friend!"); do not add another.

### Vocabulary

| Say | Not | Notes |
|---|---|---|
| night, night out | date, evening, event, outing | The code says `Evening`; the UI never does. "Date" appears once, in the reaction "Saving for date night". |
| stop | venue, location | A place within one night. |
| spot | venue, location | A place in your all-time rankings |
| place | venue, business | The real-world thing you search for, before it is a stop or a spot: "Search a place…", "Each stop is a place." |
| highlight | favorite, best | The starred stop: "Star the one that made the night." |
| add a night (your own); I was there (a friend's); rank it | log, post, create, submit, add your side | "Add a night", "I was there", "Rank it". "Logged" stays for counts: "Nights logged" |
| rank, ranked | rate, rated, review | There are no ratings, only rankings. |
| with Maya | and Maya, w/ Maya | Always "with" |
| Log in / Sign up / Log out | Sign in, Register, Sign out | Two words as verbs |
| Lore | lore, LORE, the app | |

The three verdicts are fixed strings from `band(for:)`: **"Loved it"**, **"It was fine"**, **"Not great"**. Do not reword them per screen.

### Capitalization

| Style | Where | Examples |
|---|---|---|
| Sentence case | Buttons, field labels, sheet titles, step titles, taglines. This is the default for everything. | "Save changes", "Phone (optional)", "Edit night", "Add a night", "See it in your rankings" |
| ALL CAPS | Overline labels only, in `caption` bold or semibold, `textSecondary` (`onAccent` on the throwback card) | "THIS MONTH", "ON THIS DAY", "WHERE YOU GO", "THE STOPS", "3 NIGHTS" |
| lowercase | Tiny inline status tags and rank-context fragments | "new", "suggested", "vs", "a standout night", "your nights, ranked" |
| Title Case | Nowhere new. "Find Friends" is the one outlier on `main`; new strings use sentence case. | |

### Punctuation

- **Periods on sentences, even short ones:** "Welcome back." "You're all caught up." "Enter your new email."
- **No period** on buttons, labels, titles, taglines, the greeting headline, or lowercase fragments.
- **Questions make good labels:** "Who with?" "When?" "What was the night?" "Which was better?"
- **Ellipsis is one character, `…`,** and means in progress or keep typing: "Saving…", "Please wait…", "Search a place…".
- **Em dash with spaces** for an aside: "Tag who you were with — naming it is optional."
- **Middle dot** joins metadata: "with Maya · May 3", "3 nights · 7 spots ranked". `PlaceMeta` pads it with two spaces each side. A line that can wrap uses `ChoiceCardView.MetaLine`, which drops the dot where the line breaks, so none is left at the end of a line.
- **Arrow** joins stops in order, two spaces each side: "La Taqueria  →  El Techo". A trailing " →" on a button means "next step". With single spaces it spells a path through Settings: "Settings → Lore → Contacts".
- **`×`** for counts ("4×"), not "x".

### Numbers, dates, times

| Thing | Format | How |
|---|---|---|
| Score | One decimal, always: "8.6", "9.0" | `String(format: "%.1f", …)`, which matches `RankingConfig.scoreDecimalPlaces` (1) |
| Missing score | "—" | `bandForScore` still treats the missing value as Fine when a color is required |
| Rank | "#2", "ranked #3 of 12" | Shown in place of the number while scores are hidden |
| Ordinals in prose | "3rd best night", "2nd worst" | |
| Date | "May 3" | `formatDateLabel(_:)` |
| Relative time | "5m", "2h", "Yesterday", "3d" | `timeAgo(_:)` |
| Time, read-only | "9 PM", "9:30 PM" | `shortTime(_:)` drops ":00" |
| Time, editable | "9:00 PM" | A stop's time over its dot always shows minutes |
| Price | "$" to "$$$$" | `priceStr(_:)` |

### Patterns with examples

**Headlines** name the moment, not the feature.

> "Add a night" · "The itinerary" · "How did it stack up?" · "Good morning, noah"

**Subtitles** give the one instruction that matters.

> "Each stop is a place. Star the one that made the night."

**Placeholders** show an example or a plain description, never a repeat of the label.

> "e.g. WV Holiday Bar Crawl" · "A name or nickname" · "you@example.com" · "A sentence about your taste…"

**Empty states** say what is missing, then the next move.

> "No stops yet. Add where the night took you."
> "Find friends already on Lore from your contacts."

**Errors** say what happened in plain words, then what to do. No codes, no blame, no apology.

> "Couldn't reach search. Type the name and hit +."
> "Couldn't build the card. Try again."
> "Username is required."
> "Choose a username."

The shape is "Couldn't *verb* *thing*." plus a next step. The fallback is "Something went wrong."

**Confirmations** are one quiet sentence.

> "Saved to Next bar crawl"

**Privacy and permissions** state what Lore does, then what it does not do.

> "Lore checks your contacts' numbers on its server to find friends. It doesn't keep or post them."
> "Nothing is uploaded until you choose to add it."

**Insight copy** (reveal, rank flow) reads like an observation from a friend.

> "Your gut put it 0.8 above its stop average — the night was more than its parts."
> "Its stops average 7.4 — but a night is more than its parts."

**Generated text** follows the same voice.

> Auto-title: "Noah's Friday night" (the username with its first letter capitalized, plus the weekday), or "Your Friday night" with no username
> Rank context: "a standout night" (9+), "a great night" (7+), "a solid night" (5+), "a rough one"
> Invite message: "Join me on Lore — log your nights out and see your friends' too."

**About other people.** Lore does not know anyone's pronouns, so strings built from real data stay neutral ("a great night").

### Quick check

| Instead of | Write |
|---|---|
| "Submit" | "Save changes" |
| "Create New Evening" | "Add a night" |
| "Oops! Something went wrong!" | "Couldn't save your night. Try again." |
| "No Data Available" | "No stops yet. Add where the night took you." |
| "Rate this venue" | "Your gut take?" |
| "Loading..." | "Saving…" |
| "N/A" | "—" |

---

## 7. Known inconsistencies on main

These exist in the code at `65ed768`. Do not treat them as precedent, and do not fix them as a side effect of a feature job.

- **Fixed point sizes.** `PlacesMapView`, `SearchView`, `WantToTryView`, `NightRecapView`, `ShareCardEditor`, and parts of `TimelineSection` and `RevealStep` still call `.font(.system(size:))`. New text uses `display`, `score`, `title`, `body`, or `caption`. The share card is an image and is allowed to keep fixed sizes.
- **Map pins ignore the score tokens.** `pinColor` returns `.red`, `.orange`, and `.gray`. The comment above it also describes the old band cutoffs. `bandForScore` is the rule (Loved from 6.8, Fine from 3.4). New score color uses `loved`, `fine`, and `meh`.
- **Radius and spacing literals.** Strokes sometimes spell `12` or `16` instead of `radiusMD` and `radiusLG`. The debrief's secondary button uses `14`, which is not a radius token. Sheets and the header use `18`, and tab roots use a bottom padding of `90`. Neither number is a `Theme` constant.
- **"Find Friends"** is Title Case, both as a button and as a nav title.
- **Highlight and `accent` are the same hue.** On the reveal, a starred stop's category icon and an ordinary one are both `accent`. The star is what marks the highlight. Do not invent a second hue to tell them apart.
- **The share card is a separate palette.** `CardInk` in `ShareCard.swift` has its own hex colors, fixed type, and shadows, and it calls `Color(hex:)`. Do not copy that palette into chrome.
- **Fields restyled by hand.** `SecureField` repeats `AppTextField`'s modifiers inline.
- **The rank step has no exit.** No back or close once ranking starts, and swipe-to-dismiss is disabled for the whole add flow.
- **The failed-upload banner uses system chrome.** `StopPhotoRetryBanner` fills with `.secondarySystemBackground`, tints text with `.secondary`, and uses `.borderedProminent` / `.bordered` buttons. New chrome uses `Theme` tokens and `PrimaryButton` or a pill instead.

---

## 8. Current: theme merged on main

The theme is the one in section 1, section 2, and section 3. It is not waiting on another branch.

PR #5 (`ben/theme-cleanup`) merged into `main` as `424eec5`. `main` at `65ed768` contains that merge, and so does this branch. `LoreApp/Theme.swift` on both is the role-based palette: adaptive colors, five Dynamic Type styles, and the spacing and radius constants. Feature jobs follow those names. There is no second palette to port to.

What that merge made current, and what this guide now treats as the rules:

- Tokens are named by role and resolve separately for light and dark. The app does not force light mode.
- One action hue, `accent`, plus `onAccent` and `accentWash`. Score bands have their own colors, `loved`, `fine`, and `meh`, and those are not buttons or links.
- Type is `display`, `score`, `title`, `body`, and `caption`. Serif is the first three. Rank numerals and times are `body`.
- Spacing is `spaceXS` through `spaceXL` (4, 8, 12, 16, 24). Radii are `radiusSM`, `radiusMD`, and `radiusLG` (8, 12, 16).
- Chrome fills are flat. The invite button, the throwback card, and the debrief use `accent`, `background`, and `surface`, not a gradient and not a separate dark screen.
- Avatars are `accent` with an `onAccent` initial. `scrim` and `onScrim` cover photos and do not flip with the color scheme.

Earlier hue-named colors are not in `Theme`. Do not bring them back, and do not add a color beyond the tokens in section 1. If a screen still uses a fixed point size or a map pin's system color, match the tokens in this guide instead of matching that screen.

---

## 9. Checklist for a new screen

- [ ] Background is `Theme.background` for a sheet, a flow, or a full-screen moment. The tab shell already paints it.
- [ ] Gutters: `spaceLG` on a tab root, 18 in a sheet, `spaceXL` on a full-screen moment. Bottom 90 on a tab root.
- [ ] Every color is a `Theme` token. No hex, no `Color.white`, no `Color.black` except by using `onScrim` and `scrim`.
- [ ] Every font is `display`, `score`, `title`, `body`, or `caption`. Serif only by using the first three.
- [ ] Spacing is `spaceXS` / `spaceSM` / `spaceMD` / `spaceLG` / `spaceXL`. Radius is `radiusSM` / `radiusMD` / `radiusLG`.
- [ ] Cards are `surface`, `radiusLG`, 1 pt `border`, no shadow.
- [ ] Scores go through `displayBand` or `bandForScore` and use `loved`, `fine`, or `meh`.
- [ ] One `PrimaryButton`, at the bottom, verb-first, sentence case, with a busy title.
- [ ] Shared components used where they fit: `FieldLabel`, `AppTextField`, `ScorePill`, `Chip`, `PlaceMeta`, `AvatarView`, `StepHeader`.
- [ ] Icons from the vocabulary table; outline unless selected; category icons via `Category.icon`.
- [ ] Empty, loading, and error states exist, all inline.
- [ ] Copy says night, stop, spot, highlight, log. Sentences have periods; buttons and labels do not. No exclamation points.
- [ ] Text can grow with Dynamic Type: titles wrap, and text is not locked to a fixed height.
- [ ] Icon-only buttons have an `.accessibilityLabel`.
