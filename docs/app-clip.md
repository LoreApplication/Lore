# The App Clip (LoreClip)

A friend's night opens straight from a link, with no install. They tap Loved, Fine or Meh right under the night (that's their take), can pick a favorite stop, sign in with Apple last, and Lore is offered once, at the end. A personal link knows who they are; from a share, the take is an ask. Built from Noah's mockup "Who was there? Invites and the App Clip" (Dec 19, screens 13 to 23). Noah approved it on Dec 19.

**The App Clip only works once the app (with the clip in it) is live on the App Store and an App Clip experience is set up in App Store Connect.** Until then the link opens the web invite page, as today. The manual steps are below.

**1.1 (`LaunchFlags.inviteIsTheNight`): the night first, with one button.** The night, "I was there", your name (filled in with the one the owner added) and Continue with Apple, "How was the night?" in one tap, then "You're on the night." and Lore, offered once. The spot is claimed as soon as they've signed in (`claim_pending_night_tag`), so they're on the night even if they stop there. From a share the button is "Ask Sam to add you" (`ask_to_join_night`), with no rating. "Not Jo?" on the name page asks too. No server change. The rules are `ClipInvite` in LoreCore, the screens `LoreClip/ClipInviteScreens.swift`. The hand-off says what was answered, so the app never asks it again. Off, the clip is as the table below says.

## What it does

| Screen | From the mockup |
|---|---|
| The night: the photo, the date and the name over the faint real sky, the stops | 14 (personal link: "Noah added you to this night"), 15 (a share: "Were you here?") |
| Which one are you? Only behind "Not Sam?" on the take (Dec 23: it used to come before the take for everyone, and from a share every pick was an ask anyway). The names Noah tagged who aren't on Lore yet, and "Ask Noah to add you" | 16, 22 |
| How was it? Loved, Fine or Meh (already picked on the night), an optional favorite stop, **Continue with Apple** (the system button and sheet) | 17, 18 |
| "Your take is in." with Noah's and Ava's faces and blank score slots, or "Asked Noah." | 19, 23 |
| Get the full app: the system `SKOverlay`, once, 0.7 s after the take is saved | 19, 23 |

Where the mockup says "he" (for Noah), the clip says the owner's name, because it can't know anyone's pronouns: "Ask Noah to add you", "nothing shows until noah adds you", "If Noah adds you, ...". "Ava's already on Lore, so she adds hers" is "Ava's already on Lore and adds theirs in the app."

The sky is the real one over the last stop at its time (`NightSky` in LoreCore: the mockup's star catalog, sidereal time, the Sun and Moon to about a degree, checked against astronomy-engine in `NightSkyTests`). Planets aren't drawn.

### The claim rule (Noah, Dec 19)

- **Only someone the owner tagged claims a spot at once**, and only with the personal link made for that tag (its claim token `t`, from Send next to their name). The clip preselects that name.
- **Anyone else asks**: picking "Ask Noah to add you", or picking a tagged name without that name's link (for example from a story share). The owner gets the one quiet Activity row from #357, with Add and Ignore. The asker's take is saved for them alone. Nothing about them shows on the night, in anyone's takes or on the People web until the owner adds them.
- The server decides, not the clip: `clip_add_take` checks the token again (`supabase/migrations/20261220150001_app_clip.sql`). `ClipRules` in LoreCore is what the clip shows and asks for.

### The links

The clip is invoked by Lore's invite page URLs, the same ones Universal Links use (docs/universal-links.md):

- `https://loreapplication.github.io/Lore/invite.html?code=<code>&t=<claim token>#from=Noah&title=...` (a personal link, "Noah added you to this night")
- `https://loreapplication.github.io/Lore/invite.html?night=<id>&code=<code>&s=<share token>#title=...&when=...&stop=...` (a share from #357, "Were you here?")

A plain invite (`?code=<code>#user=noah`, no night in it) shows who it's from and the App Store overlay, with no network call.

`ClipLink.parse` (LoreCore) reads the two night links. The text after `#` shows at once while the night loads; the server's answer (`clip-night`) replaces it. The owner's invite code (`code`), when the link has one, credits the owner for a brand-new account, as at sign-up; an account can be made without it.

### Files

| | |
|---|---|
| `LoreClip/` | The App Clip target: `LoreClipApp.swift` (the invocation URL, the overlay, the screenshot harness `ClipShots`), `ClipModel.swift`, `ClipAPI.swift` (URLSession only), `ClipScreens.swift`, `ClipSkyView.swift`, `ClipStyle.swift`, the mockup's fonts (Gelasio, Inter, DM Mono, SIL OFL, `Fonts/OFL.txt`), `Info.plist`, `LoreClip.entitlements`, `PrivacyInfo.xcprivacy` |
| Shared with the app | LoreCore, `LoreApp/SupabaseProject.swift` (the project URL and anon key, moved out of SupabaseAPI.swift), `LoreApp/Assets.xcassets` (the icon) |
| LoreCore | `AppClip.swift` (links, the night, the claim rule, the words, dates, the hand-off, usernames), `NightSky.swift` and `NightSkyCatalog.swift` |
| Server | `supabase/migrations/20261220150001_app_clip.sql` (`clip_takes`, `clip_night`, `clip_add_take`), `supabase/functions/clip-night/` (the night plus a 10-minute signed link to its cover photo, always one of the owner's own) |
| Tests | `AppClipTests`, `NightSkyTests`, CopyLint (now reads `LoreClip/` too), `supabase/tests/app_clip.sql` (48 pgTAP; the 9 ask tests skip until #357's migration is applied), `supabase/functions/clip-night/lib_test.ts` |

The clip shares no app views: only LoreCore and its own few screens, so it stays small (see "Size").

### Hand-off to the full app

The hand-off also carries the night's id when the take is on it (`ClipHandoff.nightId`), so the app opens on that night (`HeldNight`), with the take at the top, and first run's steps follow. An ask carries none: it isn't their night until the owner adds them.

The clip writes its session to the App Group container `group.com.noahbutler.LoreApp` (`ClipHandoff`). At launch, with no session of its own, the app reads it once, signs in with it and deletes it (`SupabaseAPI.importClipHandoff`). With no container (the capability isn't on the App IDs) nothing is written or read, and nothing is said.

**The hand-off is a shortcut, not the only way in.** The app has Continue with Apple on both sign-in forms. Apple gives both bundles the same person ID, because they belong to one team, so Supabase finds the account made in the clip and their take is there. Someone new goes on to a username, the 18+ check and the rest of first run. That step also asks "Already have a Lore account?": with Hide My Email, Supabase can't find an account made with an email, so "Log in to it" leaves the new login and opens Log in. `LoreApp/AppleSignIn.swift` (nonce, reading Apple's answer) is compiled into both targets.

### Deleting an account made in the clip

In the full app: Profile → gear → Delete account (docs/delete-account.md, "Accounts that use Sign in with Apple"). The clip has no delete of its own; its end screen offers the app, and its Privacy Policy link says how, with an email address for someone who doesn't want the app.

### Against Apple's rules (checked Dec 23)

| Rule | Where Lore stands |
|---|---|
| 2.5.16(a): everything in the clip is also in the app, no ads | Seeing the night, the three takes, the favorite stop, asking to be added and Continue with Apple are all in the app. No ads |
| 5.1.1(v): an account can be deleted in the app | Yes, for clip accounts too, and Apple's token is revoked first |
| Same version and build on the app, the clip and the share extension | 1.0 (1) on all. `AppClipPackagingTests` fails if they drift |
| Privacy manifest | `LoreClip/PrivacyInfo.xcprivacy` lists name, email, user ID and other user content: what the clip sends. No change needed |
| A clip opened with no link must still work | It says to open a night a friend shared |

## Manual steps

### 1. Apple Developer and Xcode (Noah)

In [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources) → Identifiers. Do these before the first archive: both entitlements files already ask for all of it, so signing fails until the App IDs have it. Xcode's automatic signing can add some of it by itself, but not the grouping or the key.

1. `com.noahbutler.LoreApp`: tick **Sign in with Apple** (Configure → Enable as a primary App ID), **App Groups**, **Associated Domains** and **Declared Age Range**. Save.
2. **+** → App IDs → **App Clip**, parent `com.noahbutler.LoreApp`, product name `Clip`. Tick the same four. For Sign in with Apple, Configure → **Group with an existing primary App ID** → `com.noahbutler.LoreApp`. Then Apple asks someone to share their name and email once, not once in the clip and again in the app.
3. Identifiers, the menu at the top right → **App Groups** → **+** → `group.com.noahbutler.LoreApp`. Back on both App IDs: App Groups → Configure → tick it.
4. Keys → **+** → name `Lore Sign in with Apple`, tick **Sign in with Apple** → Configure → primary App ID `com.noahbutler.LoreApp` → Register → **Download**. The file downloads once. It goes only into Supabase's secrets (step 2), never into the repo or Slack.
5. In Xcode, open **Signing & Capabilities** on LoreApp and on LoreClip and check there's no red text.
6. Archive the **LoreApp** scheme as usual. The clip is embedded and uploads with it. **Bump version and build on every target together.**

### 2. Supabase (Ben)

1. Apply `20261219200100_night_asks.sql` (#357), then `20261220150001_app_clip.sql`. Without #357's file the clip still claims personal links, but a share opens nothing and nobody can ask.
2. Deploy the function: `supabase functions deploy clip-night`. Keep JWT verification on (the clip sends the anon key). It needs no secrets of its own. It answers at most 60 requests a minute from one address (counted in memory; no address is stored).
3. **Authentication → Sign In / Providers → Apple**: turn it on, and put `com.noahbutler.LoreApp,com.noahbutler.LoreApp.Clip` under **Client IDs**. Both sign in natively with the identity token (`grant_type=id_token` with a nonce), so the secret key field for the web flow stays empty.
4. **Edge Functions → Secrets**: `APPLE_SIGNIN_KEY_ID`, `APPLE_SIGNIN_TEAM_ID` and `APPLE_SIGNIN_PRIVATE_KEY` (the whole text of the file from step 1.4). Noah types them in himself. Then `supabase functions deploy apple-revoke`, with JWT verification on.

### 3. The website (Ben)

1. **The site file, with the `appclips` key.** `docs/password-reset-site/apple-app-site-association` in this PR is the new version. It must be served, with no redirect and as JSON, at `https://loreapplication.github.io/.well-known/apple-app-site-association`, from the `loreapplication.github.io` repository (the domain's root, with an empty `.nojekyll` next to it; docs/password-reset.md, step 3). The change is one key:

   ```json
   "appclips": {
     "apps": ["84B3JYWRP9.com.noahbutler.LoreApp.Clip"]
   }
   ```

   Nothing is pushed to gh-pages or that repository by this PR. Apple caches the file, so allow a day, or check it with `https://app-site-association.cdn-apple.com/a/v1/loreapplication.github.io`.
2. **The Smart App Banner on the invite page** (gh-pages `invite.html`), so Safari shows the App Clip card. In its `<head>`, once the app has an App Store ID:

   ```html
   <meta name="apple-itunes-app" content="app-id=<App Store ID>, app-clip-bundle-id=com.noahbutler.LoreApp.Clip, app-clip-display=card">
   ```
3. The invite page should pass `s` on through an install the way it passes `t` (#357's follow-up), so a share link still works after someone gets the full app.

### 4. App Store Connect (Noah)

On the app's version page, under **App Clip**, once a build with the clip is uploaded. The default experience is required to submit; the advanced one isn't. For the reviewer, put one real night link in **App Review Information → App Clip URLs** (a share link of the reviewer account's own night).

1. **Default App Clip experience**
   - **Header image: 1800 × 1200 px** (3:2), PNG or JPEG, no transparency, no text. Use Lore's sky with no words (the mockup's card, screen 13): it's set once per experience, not per night, so it can't be a night's photo. The night's photo and name come through the link preview instead.
   - **Subtitle:** `Say how this night was` (at most 56 characters).
   - **Action:** Open.
2. **Advanced App Clip experience** (Messages and Safari need this for these URLs): App Clip → **Edit Advanced Experiences** → **Add**:
   - **App Clip experience URL:** `https://loreapplication.github.io/Lore/invite` (a prefix: it covers `invite.html`, `invite`, `invite/` and every query string).
   - **Title:** `Lore` (at most 30 characters). **Subtitle:** `Say how this night was`. **Header image:** the same 1800 × 1200 image. **Action:** Open.
   - Not tied to a place (no location, no business). Language: English.
   - It shows as valid only once the site file above has the `appclips` key.
3. The clip goes live with that app version.

Before that, test on a phone: install a development build, then **Settings → Developer → Local Experiences → Register Local Experience** with the URL prefix `https://loreapplication.github.io/Lore/invite`, bundle ID `com.noahbutler.LoreApp.Clip`, title `Lore`, subtitle `Say how this night was`, action Open. Opening such a link in Messages then shows the card. In Xcode, the **LoreClip** scheme has a `_XCAppClipURL` environment variable (off) to launch the clip with a link. TestFlight can also run App Clip invocations for testers.

## Size

Apple's limits for the uncompressed, thinned clip: 10 MB for iOS 16 and earlier, 15 MB on iOS 17 and later for every invocation (physical codes included), and 50 MB on iOS 17 and later for digital invocations only (Messages, Safari). The clip targets iOS 17. It uses SwiftUI, StoreKit, AuthenticationServices and URLSession only, plus LoreCore and about 350 KB of fonts, so it should be a few MB; aim to stay well under 10. CI prints the Debug simulator build's size (not thinned, so larger than the real one). For the real number, export an archive with an App Thinning Size Report.

## Screenshots

The Screenshots workflow also shoots the clip (`ClipShots` in `LoreClip/LoreClipApp.swift`, made-up data from the mockup and a drawn stand-in photo, no network), into `screenshots/clip/`: `clip-night`, `clip-shared`, `clip-who`, `clip-ask`, `clip-take`, `clip-done`, `clip-asked`, and `-light` versions of four of them. The App Clip card, the Messages preview, the Apple sheet and the "Get the full app" banner are the system's own, so they aren't in the clip's screenshots.

## Not in this PR

- Takes in the app (Dec 23): `NightTakesPanel` shows them on the night, and someone tagged adds theirs there in one tap. Friends' takes need `supabase/migrations/20261224100000_night_takes.sql` (not applied); until then each person sees only their own.
- The App Store ID for the Smart App Banner, and the invite page passing `s` (step 3).
