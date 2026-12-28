# Release checklist: Xcode → TestFlight

For Noah, once the paid Apple Developer membership is active. About 20 minutes the first time.

## One-time setup
1. **Xcode → Settings → Apple Accounts.** Sign in with the Apple ID that paid. Under Teams you should see a team *without* "(Personal Team)".
2. **Project → LoreApp target → Signing & Capabilities**
   - "Automatically manage signing": on.
   - **Team**: the paid team (not "Personal Team"). The project currently says `84B3JYWRP9`. If your paid team ID is different, picking it here updates the project. Commit that one-line change.
   - Bundle Identifier: `com.noahbutler.LoreApp` (leave it).
   - Push Notifications: already in the entitlements file (`LoreApp/LoreApp.entitlements`, `aps-environment`). If Xcode shows a "Push Notifications" warning, click **+ Capability → Push Notifications** once and it will register the App ID.
3. **App Store Connect → My Apps → +**: New App, iOS, name **Lore**, language English (U.S.), bundle ID `com.noahbutler.LoreApp`, SKU `lore-ios`, Full Access. (Claude can do this in Chrome.)

4. **The Home Screen widget (LoreWidget, new in 1.1).** Once, before the first 1.1 archive. It uses the App Group the app and the App Clip already have.
   1. Xcode → project **LoreApp** → target **LoreWidget** → **Signing & Capabilities**. "Automatically manage signing" is on and the Team is the paid one. Xcode registers `com.noahbutler.LoreApp.Widget` by itself.
   2. Under **App Groups** there, `group.com.noahbutler.LoreApp` is ticked and not red. If it's red, click the refresh arrow under the list, or tick the group.
   3. Only if it stays red: [Identifiers](https://developer.apple.com/account/resources/identifiers/list) → `com.noahbutler.LoreApp.Widget` (**+** → App IDs → App if it isn't there, explicit bundle ID) → tick **App Groups** → **Configure** → tick `group.com.noahbutler.LoreApp` → Continue → Save. Then **Try Again** in Xcode.
   4. Archive the **LoreApp** scheme as usual: the widget is inside it. Bump Version and Build on every target together.

## Every build
1. Bump the build number: target → General → **Build** (`CURRENT_PROJECT_VERSION`). Increase it by 1 for every upload (1, 2, 3…). Change **Version** (`MARKETING_VERSION`, 1.0) only for a new App Store release.
   - **A big update?** Add its What's New popup in the same PR as the Version bump: see [whats-new.md](whats-new.md). Patches and small updates need nothing.
2. Top bar destination: **Any iOS Device (arm64)**.
3. **Product → Archive.** Wait for the Organizer window.
4. **Distribute App → App Store Connect → Distribute.** Keep the defaults: upload symbols on, automatic signing.
5. Export compliance won't be asked: `ITSAppUsesNonExemptEncryption = NO` is in Info.plist (HTTPS only).
6. Wait 10–30 minutes for processing. You'll get an email when it's ready in App Store Connect → TestFlight.

## TestFlight
- **Internal testing** (no Apple review, instant): App Store Connect → Users and Access → add Ben (`bwwils109@gmail.com`) with the **Developer** or **App Manager** role. Then go to TestFlight → Internal Testing → **+** group "Team", and add yourself and Ben. Both get an email to install via the TestFlight app.
- **External testers** (friends, up to 10,000): needs a short Beta App Review (usually under a day). Add a group under External Testing and paste the reviewer notes from `docs/app-store.md`.

## Before "Submit for Review"
For 1.0, follow [archived launch-friday.md](https://github.com/LoreApplication/Lore/blob/125d373d694b4bd0abec5bf21c7b27213853eb01/docs/launch-friday.md) step by step. The text and answers it uses are in [app-store.md](app-store.md).

## Already configured in the project (no action)
| Setting | Value |
|---|---|
| Devices | iPhone only (`TARGETED_DEVICE_FAMILY = 1`), portrait |
| Minimum iOS | 17.0 |
| App icon | 1024×1024 RGB PNG, no alpha |
| Privacy manifest | `LoreApp/PrivacyInfo.xcprivacy` (no tracking, UserDefaults CA92.1) |
| Permission strings | Contacts, Location (when in use + always), Photos (read + add) |
| Background modes | none (visit detection doesn't need one) |
| URL scheme | `lore://` (invites, password reset fallback) |
| Associated Domains | `applinks:loreapplication.github.io` (password reset). Needs the one-time setup in `docs/password-reset.md` before a build ships |
| Dev-only code | `LOREDEV` invite bypass and debug logging compile only in Debug |
