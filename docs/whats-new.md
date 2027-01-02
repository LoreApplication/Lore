# What's New: the popup after a big update

When Lore ships a **big update** (a new App Store version with features worth telling people about), people who already had Lore see one clean "What's new" sheet the first time they open the updated app. **Patches and small fixes show nothing.** Lore 1.0 shipped with no popups at all.

- **To ship a big update with a popup:** follow the [release checklist](#release-checklist-a-big-update-with-a-whats-new-popup) below. It's one entry in one file.
- **To ship a patch or a small update:** do nothing. No entry means no popup.

| Where | What |
|---|---|
| `Packages/LoreCore/Sources/LoreCore/WhatsNew.swift` | **The only file you edit**: `WhatsNewCatalog.releases`. Also the version parsing, the rules and the saved state. |
| `Packages/LoreCore/Tests/LoreCoreTests/WhatsNewTests.swift` | Tests for every rule, plus `WhatsNewCatalogTests`, which checks your entry. |
| `LoreApp/Views/WhatsNewView.swift` | The sheet, the `whats-new` screenshot screen and an Xcode preview. |
| `LoreApp/RootView.swift` | When the sheet is presented (`presentWhatsNewIfCalm`). |
| `LoreAppTests/WhatsNewViewTests.swift` | Checks that every SF Symbol exists and that the app's version parses. |

---

## 1.0.1: registered

1.0.1 is the first update after 1.0, and the first with a What's New popup: `lore-1.0.1`, version `1.0.1`, in `WhatsNewCatalog.releases`. Xcode's Version is already 1.0.1 (build 2), and 1.0.1 hasn't been uploaded to Apple, so everyone updating comes from 1.0.

1.0 shipped the What's New tracking with an empty catalog, and saved each signed-in account's version (`recordVersion` in `RootView`). So an account that used 1.0 has `lastSeenVersion` "1.0", and opening 1.0.1 shows this popup once, at a calm moment. A fresh install of 1.0.1, or a new account, has nothing saved and gets the baseline instead: no popup. An account that already opened a 1.0.1 build has "1.0.1" saved and sees nothing.

| Highlight | From |
|---|---|
| **Your top 10, ranked** | Lists redesign, [#414](https://github.com/LoreApplication/Lore/pull/414) |
| **Text a night's link** | [#418](https://github.com/LoreApplication/Lore/pull/418): "Text the link" under Share on a saved night |
| **Change a stop's place** | #418: "Change place" on a stop's sheet while logging, which keeps its time and photos. Changing a stop on an already saved night needs the `change_stop_place` migration, so the copy only talks about logging. |
| **Delete a saved photo** | #418: "Delete photo" in the photo viewer on your own night |
| **Take a stop off** | [#412](https://github.com/LoreApplication/Lore/pull/412): each stop's X and Undo while logging |

All five are for everyone.

## 1.0.2: registered

`lore-1.0.2`, version `1.0.2`, in `WhatsNewCatalog.releases`, with Xcode's Version at 1.0.2 (build 5). A small update for New Year's Eve: anyone who opened 1.0.1 or 1.0 sees this popup once. Someone going straight from 1.0 sees only this one, not 1.0.1's after it.

| Highlight | What it is |
|---|---|
| **Open it together** | The New Year's Eve pack: once everyone on the night has added it, the group's pack is there to open. **Only true in a build that has the pack**, so this entry ships with it or not at all. |
| **Everyone's photos** | A shared night shows its own photos, then the others' (`SharedNightPhotos`), on the feed, Explore and the night's page |
| **Keep your place** | Coming back to the feed's tab loads it again only for a reason (`FeedPaging.reloadsOnReturn`) |

All three are for everyone, and none waits on a database file.

**App Store, "What's New in This Version":**

> A New Year's Eve pack.
>
> • When everyone adds New Year's Eve, your group gets a pack to open together.
> • Friends' photos show on nights you share.
> • The feed stays put when you come back to it.

## 1.1: registered

`lore-1.1`, in `WhatsNewCatalog.releases`, with Xcode's Version at 1.1 (build 6). 1.0.2 ships first, so this comes after it in the list. The `whats-new` screenshot screens show this release now. Someone going straight from 1.0 or 1.0.1 sees only this one, not 1.0.2's after it. Nothing 1.0.2 already said is said again: not the New Year's Eve pack, everyone's photos or the feed staying put.

| Highlight | What it is |
|---|---|
| **Reactions are stars** | Your reaction joins the constellation in the night's sky (`NightStars`). Without `20261229172000_star_reactions.sql` a new star is saved, and shown, as a supernova, so the copy doesn't promise a choice of five. |
| **A new way to add a night** | Three short screens (where you went, who was there, its name), then Rank it, with a sky that gains a star for each place. If `nightSkyBuilds` or `nightInSteps` is switched off, this line has to change: the words are beside it in `WhatsNew.swift` |
| **Rankings that feel right** | A past night gets up to five face-offs, up from two. A new night asks as many as it needs, as before |
| **Lore on your Home Screen** | The widget |
| **Works with no signal** | Opening Lore and logging a night offline |

All five are for everyone, and none waits on a database file. Left out because they do: "Sam ranked your friend's night too" in Activity, and picking your night's top 3 photos.

**App Store, "What's New in This Version":**

> Adding a night is now three quick questions: where you went, who was there and what to call it. Every place you add lights up as a star.
>
> • Night cards have a bigger photo, a map of the route, and the rest of the photos a swipe away.
> • Say who was at which place.
> • Comments look like a conversation.
> • React to a friend's night and your star joins its sky.
> • Past nights get up to five face-offs, so they rank better.
> • Add a night with no signal. It saves when you're back.
> • A Home Screen widget.
> • Swipe down to close a night or a photo.

---

## How it works, end to end

### 1. The catalog: one entry per big release

`WhatsNewCatalog.releases` is a list of `WhatsNewRelease`s, oldest first. Each one has:

| Field | Example | Notes |
|---|---|---|
| `id` | `"lore-2.0"` | Stable and unique. Marks the popup as seen on each phone. **Never change it once shipped.** |
| `version` | `"2.0"` | The first app version that shows it: Xcode's **Version** (`MARKETING_VERSION`). |
| `title` | `"What's new in Lore"` | The sheet's big serif title. |
| `subtitle` | `"A few things we built for your next night out."` | One sentence under the title. |
| `features` | 3 to 5 `WhatsNewFeature`s | Each one: `symbol` (an SF Symbol name), `headline` (a few words), `detail` (one sentence), and optionally `onlyIfLastSeenBelow` (a version). At least 3 have no condition. |

Only releases worth telling people about get an entry. A version with no entry (1.2, 2.0.3) never shows anything. 1.0.1 has one, because the changes planned for 1.1 moved into it, and 1.0.2 has one for the New Year's Eve pack.

**Highlights for some people only.** When a patch already gave people a feature, it's news only to those who skipped the patch. `onlyIfLastSeenBelow: "1.0.1"` shows that line only to an account whose last seen version is older than 1.0.1. The filter runs when the popup is presented; the entry itself doesn't change. At least 3 highlights must have no condition, so everyone gets a full popup, and there are at most 5 in all.

### 2. Versions are compared as numbers

`AppVersion` reads the app's `CFBundleShortVersionString` (Xcode's Version), like `"2.0"` or `"2.1.3"`, as up to three numbers. Missing parts are 0 (`"2"` = `"2.0"` = `"2.0.0"`), and each part is compared as a number, so **1.10 is newer than 1.9**. Anything else (`"v2.0"`, `"2.0-beta"`, `"2.0 (45)"`) doesn't parse, and then nothing shows. An app test checks that the build's real version parses.

### 3. What each account has seen is saved on the phone

For each account on each phone, Lore saves a `WhatsNewState` in `UserDefaults` under `lore.whatsNew.<user id>`:

- `lastSeenVersion`: the newest app version this account has opened here. It only goes up.
- `seenReleaseIds`: the releases this account is done with.

It's per account, like onboarding: a second account on the same phone is tracked on its own. Deleting the app clears it, so a reinstall counts as a fresh install.

### 4. The rules (`whatsNewDecision` in LoreCore)

Every time Lore checks (at launch and at each calm moment), it works through these rules in order:

1. **Signed out, or a version that doesn't parse:** nothing.
2. **Fresh install or brand-new account** (nothing saved for this account yet): save today's version, mark every release up to it as seen, and **show nothing**. So someone who installs 2.0 never sees 2.0's popup. They only see the popup for the *next* big release. This is saved as soon as the signed-in screens appear, even while onboarding is up.
3. **Work out what's due:** releases newer than `lastSeenVersion`, no newer than today's version, and not already seen.
   - **None due** (a patch, a small update, nothing new): save today's version and show nothing.
4. **One or more due:** wait for a calm moment (below), then show **only the newest**, without any highlight whose `onlyIfLastSeenBelow` this account is past. Closing it marks *every* due release seen and saves today's version.

### 5. Several versions at once: one popup, never a stack

Someone who goes from 1.0 straight to 3.0, skipping 2.0, sees **only 3.0's popup**. Closing it marks 2.0 seen too, so 2.0's popup never follows. Someone who goes from 1.0 straight to 2.0.2 (a patch of a big release) sees 2.0's popup, because 2.0 is newer than 1.0 and no newer than 2.0.2.

### 6. Never over sign-in, onboarding or another sheet

The sheet goes up only when all of these are true (`WhatsNewGate`):

- **Signed in.** It never shows on log in, sign up or a password reset: those are outside `RootView`.
- **Onboarding is done** for this account.
- **Lore is in front.**
- **Nothing else is presented:** not the add flow, the morning debrief, past nights, the Always location ask, a night from a link, Settings or any other sheet. It never replaces one.

`RootView` checks at the same calm moments as the Always location ask: about a second after launch, after the sheets `RootView` owns close (the add flow, the debrief, past nights, a night from a link, What's New itself), on switching tabs and on coming back to Lore. If something is up, the popup stays due and tries again at the next calm moment. Nothing is lost.

What's New goes before the Always ask, and the morning debrief and night links wait while it's up. When it closes, whatever waited gets its turn.

### 7. Shown once, marked seen when it closes

**Continue** and a swipe down both close the sheet, and both mark it seen. If the app is killed while the sheet is up, it wasn't closed, so it shows again next launch.

---

## Release checklist: a big update with a What's New popup

Do all of this **in the same PR that bumps the Version** for the big release.

1. **Bump the version.** In Xcode, select the LoreApp target, open General, and set **Version** (`MARKETING_VERSION`) to the new release, for example `2.0`. See [release-checklist.md](release-checklist.md).

2. **Add the entry.** Open `Packages/LoreCore/Sources/LoreCore/WhatsNew.swift`, find `WhatsNewCatalog.releases`, and add **one** entry **at the end** of the list:

   ```swift
   public static let releases: [WhatsNewRelease] = [
       WhatsNewRelease(
           id: "lore-2.0",
           version: "2.0",
           title: "What's new in Lore",
           subtitle: "A few things we built for your next night out.",
           features: [
               WhatsNewFeature(symbol: "map", headline: "Explore your city",
                               detail: "See the spots your friends loved, all on one map."),
               WhatsNewFeature(symbol: "person.2", headline: "Nights you shared",
                               detail: "Out with friends who use Lore? Your stops link up with theirs."),
               WhatsNewFeature(symbol: "sparkles", headline: "A brighter reveal",
                               detail: "A new #1 night gets the moment it deserves."),
           ]),
   ]
   ```

   - `id`: `lore-` followed by the version, in lowercase letters, digits, dots and dashes. It must be unique.
   - `version`: exactly the Version from step 1.

3. **Write the copy** (the test enforces the limits):
   - A title of up to 40 characters and a subtitle of up to 110: one plain sentence.
   - **3 to 5 highlights, most important first**, at least 3 of them for everyone. Each has a headline of up to 32 characters and one sentence of up to 90.
   - Say what people can *do* now, in Lore's voice ([style-guide.md](style-guide.md)). Follow [emotion-guardrails.md](emotion-guardrails.md): no FOMO, no guilt, no "don't miss", no follower counts. `CopyLintTests` checks the banned phrases.
   - No real people's names, and no example nights from real users.
   - Don't add line breaks. The sheet wraps text itself.

4. **Pick the icons.** Use SF Symbol names from Apple's free SF Symbols app (for example `map`, `person.2`, `sparkles`, `photo.on.rectangle`, `bell`), available on iOS 17. Prefer outline symbols: the sheet draws them in the accent color on a soft tile. `WhatsNewViewTests` fails if a name doesn't exist.

5. **Run the logic tests:**

   ```sh
   swift test --package-path Packages/LoreCore --filter WhatsNew
   ```

   `WhatsNewCatalogTests` checks that the id is unique and well formed, the version parses and is newer than the entry before it, there are 3 to 5 highlights (at least 3 for everyone), any condition is a version, and the copy fits. Each failure says what to fix.

6. **Preview it.** The `whats-new` screenshot screen always shows the **newest entry in the catalog**:
   - **On CI (no Mac simulator needed):** the PR's Screenshots run shoots `whats-new`, `whats-new-dark` and `whats-new-end` (scrolled to the bottom, where Continue sits at XL text) at standard and XL text. Download them with `gh run download <run-id> -n screenshots -D shots` (see [ci.md](ci.md)), then look at `shots/large/` and `shots/accessibility-extra-large/`. Or run just those two screens: `gh workflow run screenshots.yml --ref <branch> -f screens="whats-new whats-new-dark whats-new-end"`.
   - **In Xcode:** open `LoreApp/Views/WhatsNewView.swift` and use the canvas's "What's New" preview. You can also run a Debug build with the launch argument `-LoreShotScreen whats-new` (Product, Scheme, Edit Scheme, Run, Arguments).

7. **Open the PR** with the Version bump and the entry together. Check both screenshots: XL text should scroll, and Continue should sit after the highlights.

8. **After it ships, leave the entry alone.** Don't edit its `id` or `version`, and don't remove it. The next big release goes **after** it in the list.

### Testing on a real upgrade (optional, TestFlight)

1. Install the **previous** TestFlight build, sign in and finish onboarding.
2. Update to the new build in TestFlight and open Lore. The popup appears about a second after the feed is up (after the morning debrief, if that shows first).
3. Tap Continue, then quit and reopen Lore. It doesn't show again.
4. A fresh install of the new build (delete Lore first) shows **no** popup.

---

## Minor and patch releases

**Do nothing.** Bump the Version or build number as usual and don't touch `WhatsNewCatalog`. With no entry for that version, nobody sees a popup. Each person's saved version simply moves up quietly.

That covers every small update: bug fixes (2.0 to 2.0.1), small feature updates (2.0 to 2.1) and TestFlight-only builds (same Version, new build number).

---

## Common mistakes to avoid

- **Never edit an already-shipped release's `id`.** The id is how phones remember that someone saw the popup. A new id shows the popup again to everyone who updated. To fix a typo in shipped copy, edit `title`, `subtitle` or `features` and keep the same `id`; people who already saw it won't see it again.
- **Never change a shipped release's `version`**, and never remove a shipped entry. Add new releases at the end.
- **Never try to show it on fresh installs.** New people get onboarding, not a changelog. The rules already skip it (rule 2). Don't work around them, and don't make the baseline or `recordVersion` call in `RootView` conditional.
- **Never block onboarding, sign-in or another sheet.** Don't present `WhatsNewView` from anywhere else. Everything goes through `presentWhatsNewIfCalm`, which waits for a calm moment.
- **Keep to 3 to 5 short highlights.** It's a glance, not release notes. The test fails at 2 or at 6.
- **Add the entry in the same build as the version bump.** An entry added in a later patch (2.0 shipped, entry added in 2.0.1) won't show to people who already opened 2.0, because 2.0 isn't newer than what they've seen.
- **Don't register patch updates.** "We fixed some bugs" is not a popup.
- **Don't put `WhatsNewCatalog.sample` in `releases`.** It's made-up copy for tests, and the catalog test fails if it's there.
- **Don't use a version Xcode won't produce.** `version` must look like `2.0` or `2.1.3`: no `v`, no `-beta`, no build number.
