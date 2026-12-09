# Lore — App Store submission prep (DRAFT)

> **Draft for review.** Engineering prep to speed up App Store Connect setup. Fill `[bracketed]` items. Pair with `docs/privacy-policy.md` and `docs/terms.md`.

## Listing copy (final draft, limits checked Dec 9)
Counts are characters (keywords: bytes), checked with Python. Limits are from App Store Connect Help (see "Sources" at the end).

| Field | Limit | Count | Value |
|---|---|---|---|
| App name | 30 | 4 | Lore |
| Subtitle, option A | 30 | 23 | Your nights out, ranked |
| Subtitle, option B | 30 | 30 | Log, rank & relive date nights |
| Promotional text, option A | 170 | 156 | Every night out deserves a rank. Log where you went, pick the better of two, and watch your scores unlock. Then share the best ones as a torn-paper collage. |
| Promotional text, option B | 170 | 145 | Turn date nights into a ranked history you'll actually revisit. Log each stop, compare nights head to head, and see where your friends have been. |
| Keywords | 100 bytes | 100 | restaurant,bar,cocktail,couples,diary,journal,places,timeline,collage,friends,map,dinner,review,wine |
| Description | 4000 | 1251 | below |

**Noah picks:** one subtitle (A or B) and one promotional text (A or B). Promotional text can be changed any time without a new build. Everything else needs a new version.

**Keyword rules applied:**
- No other app or company names. "beli" is removed, because Apple says "Names of other apps or companies aren't allowed".
- No words that are already in the name or either subtitle (lore, night, rank, date, log). Apple already indexes those.
- No spaces after commas.
- Every keyword is longer than two characters.

- **Category:** Primary: Lifestyle. Secondary: Social Networking.
- **Support URL:** https://loreapplication.github.io/Lore/
- **Marketing URL:** optional, leave empty.
- **Privacy Policy URL (required):** https://loreapplication.github.io/Lore/privacy.html
- **Copyright:** © 2026 Noah Butler

**Description** (1251/4000). Every claim is checked against code on `main`. Leaderboards are hidden in the app, and #43's private accounts and follow requests aren't merged, so neither is mentioned. Update this text if #43 ships first.

  Lore turns your nights out into a story you can rank, relive and share.

  LOG A NIGHT, STOP BY STOP
  Add each place you went (dinner, drinks, the late-night slice) and Lore lays it out on a timeline. Search real places from Apple Maps as you type, tag the friends who were there, and add photos.

  RANK IT, TWO AT A TIME
  No star ratings. Lore asks one question: which was better? Pick between two nights and your list sorts itself. Every night starts as Loved, Fine or Meh, and once you've ranked 10, real scores unlock.

  RELIVE THE GOOD ONES
  Open any night as a full recap, see every night at a favorite spot, search your whole history, and look back with your year in review. Lore can also notice places you spent the evening and remind you the next morning to log the night.

  SHARE IT
  Turn a night into a torn-paper collage card and send it anywhere. Follow friends to see their nights in your feed, and like or comment on them.

  YOUR LIST OF PLACES TO GO
  Save spots to Want to try, and Lore checks them off when you log a night there.

  PRIVATE BY DESIGN
  Lore is invite-only: join with a friend's invite code. Your nights are shown only to people who follow you. Report or block anyone from their profile, and delete your account anytime from Profile.

## App Privacy "nutrition label" map
Fill this into App Store Connect → App Privacy. Lore does **not** track users (no IDFA, no cross-app or cross-site tracking, no ad or data-broker SDKs), so answer **"No"** to tracking for every type. Answers below were checked against the code on `main` (Dec 8) and match `LoreApp/PrivacyInfo.xcprivacy`; change both together.

**Data Linked to You** (all purpose: App Functionality; none used for tracking)

| App Store category → type | What Lore actually collects | Where it comes from |
|---|---|---|
| Contact Info → **Name** | Display name, username | Profile (`users`) |
| Contact Info → **Email Address** | Sign-in email | Supabase Auth signup / login |
| Contact Info → **Phone Number** | Your own phone number | Signup profile (`users.phone`), used so friends can find you |
| Contacts → **Contacts** | Phone numbers from your address book, sent to the server only to look up which friends are on Lore; not stored | `ContactSync` → `match_contacts` |
| Location → **Precise Location** | Coordinates of the places you log (stored on each stop). Background visit detection runs on the device and isn't uploaded on its own | MapKit venue search, `stops.latitude/longitude`; `LocationManager` (CLVisit) |
| User Content → **Photos or Videos** | Photos you attach to nights, stops, avatars and share cards | Photo picker → Storage buckets |
| User Content → **Other User Content** | Nights, stops, ratings/rankings, notes, comments, likes, tags, saved places (Want to try) | `nights`, `stops`, `night_comments`, `night_likes`, `night_tags`, `want_to_do` |
| Identifiers → **User ID** | Account id | Supabase Auth |
| Identifiers → **Device ID** | APNs push token | `device_tokens` (#17) |
| Diagnostics → **Crash Data** | Crash reports from MetricKit, saved with the signed-in user id | `app_errors` (#22) |
| Diagnostics → **Other Diagnostic Data** | App and request error reports, saved with the signed-in user id | `app_errors` (#22) |

**Not collected today:** Health, Financial, Purchases, Browsing/Search history, Sensitive info, Audio, Gameplay, Advertising data, Coarse location (precise covers it), Usage data.


**Checked again Dec 9 against recently merged PRs. No new data types:**
- #37 report and block: reports are Other User Content, and blocks are Other User Content. Both are already declared.
- #56 password reset: uses the email address already declared under Contact Info. Nothing new is stored.
- #58 invite links: the invite page (loreapplication.github.io/Lore/invite.html) has no analytics or third-party scripts and collects nothing.
- #43 friend profiles and follow requests (not merged yet): follow requests are Other User Content, already declared.

**Privacy manifest:** `LoreApp/PrivacyInfo.xcprivacy` declares no tracking, the collected types above, and the one required-reason API the app uses (`UserDefaults`, reason `CA92.1`). Apple rejects uploads that use required-reason APIs without it.

## Review-readiness checklist (Apple commonly checks)
- [x] Public Privacy Policy URL live and matching the App Privacy answers (loreapplication.github.io/Lore/privacy.html).
- [x] In-app **account deletion**: Profile → Delete account (`DeleteAccountView`, `delete_my_account`).
- [x] **Report & block** (#37): report a night, comment or account, block from profiles, Find Friends rows and the feed; Profile → Blocked users to unblock. Reports land in `public.reports`.
- [x] **Terms agreed at signup** (guideline 1.2): the signup screen links the Terms and Privacy Policy and states there's no tolerance for objectionable content or abusive users.
- [x] Clear permission usage strings: contacts, location (when-in-use + always) and photos, with background-location mode set.
- [x] Privacy manifest (`PrivacyInfo.xcprivacy`) in the app target.
- [x] App icon: 1024×1024 PNG, no transparency (#44).
- [x] Export compliance: `ITSAppUsesNonExemptEncryption = NO` in Info.plist (HTTPS only), so App Store Connect won't ask on every upload.
- [ ] Demo account for the reviewer (signup is invite-only). Noah creates it and puts the login in App Review → Sign-in information.
- [ ] Screenshots: iPhone (Dynamic Island) plus iPad 13" while iPad is supported. See "Screenshots" below; Ben's #33 captures them.
- [ ] Age rating questionnaire: answers below, expected 13+.
- [ ] Someone checks `public.reports` daily: the Terms promise review within 24 hours.

## Age rating answers (App Store Connect → App Information → Age Rating)
Apple replaced the old 4+/9+/12+/17+ system in 2025 with **4+, 9+, 13+, 16+ and 18+**, and the questionnaire changed. Answers for the current questions (from App Store Connect Help, "Age ratings"):

**In-App Controls**
- Parental Controls: **No**
- Age Assurance: **No**. The Terms say users must be 13+, but the app doesn't verify age.

**Capabilities**
- Unrestricted Web Access: **No**. No in-app browser to arbitrary sites.
- User-Generated Content: **Yes**. Nights, photos, comments and tags are visible to followers.
- Social Media: **Yes**. Follows, a feed of friends' nights, likes and comments. This one sets the floor at **13+**.
- Messaging and Chat: **Yes**. Apple's description includes "public posting", and comments count. There's no private DM.
- Shared Location: **No**. Stops store a place's coordinates, but users don't share their live location with each other.
- Advertising: **No**.

**Mature Themes**
- Profanity or Crude Humor: **None**. The app has none of its own; user content is covered above.
- Horror/Fear Themes: **None**
- Alcohol, Tobacco, or Drug Use or References: **Infrequent**. Nights often include bars and cocktails. This maps to **13+**; "Frequent" would make the app 18+.
- Dating and Relationships: **None**, with a judgment-call note. Apple's 18+ descriptor is about dating and romantic-relationship content. Lore is a logbook for nights out with someone you already know. It has no matchmaking, no meeting strangers and no romantic content. If Review disagrees, this is the answer they'd push on.

**Medical or Wellness, Sexuality or Nudity, Violence, Chance-Based Activities (gambling, simulated gambling, contests, loot boxes):** all **None** or **No**.

**Expected result: 13+**, which matches the Terms' minimum age of 13. If App Store Connect shows something higher, check the Alcohol and Dating answers first.

## Screenshots
Requirements (App Store Connect Help, "Screenshot specifications"): at least 1 and up to 10 per size, PNG or JPEG with **no transparency**, portrait.
- **iPhone (required):** iPhone with Dynamic Island, medium display: **1206 × 2622** (or 1179 × 2556). Recommended: also upload the large Dynamic Island display set, **1320 × 2868** (or 1290 × 2796), so the biggest phones don't get scaled-down art.
- **iPad 13" (required while the app supports iPad):** **2064 × 2752** (or 2048 × 2732). The project currently has `TARGETED_DEVICE_FAMILY = "1,2"`, so Lore installs on iPad and iPad screenshots are mandatory. If the release-config PR switches the project to iPhone-only (`"1"`), skip iPad. Apple then shows the iPhone app on iPad in compatibility mode.

The 6 screens to capture, in this order, using the demo account with real-looking nights (Ben's #33 screenshot tour can produce them):
1. **Nights list with scores unlocked.** Caption: "Every night out, ranked."
2. **The "Which was better?" comparison.** Caption: "No stars. Just pick the better night."
3. **Night recap with timeline and photos.** Caption: "Relive it, stop by stop."
4. **Share card collage editor.** Caption: "Turn a great night into a keepsake."
5. **Feed with a friend's night, likes and comments.** Caption: "See where your friends went."
6. **Year in review.** Caption: "Your year in nights out."

## Reviewer notes (paste into App Review → Notes)
"Lore is invite-only. Sign in with the demo account in Sign-in Information; it already has a few nights logged so every screen has content.
• Location: 'Always' is optional. It lets Lore notice places you stay a while (CLVisit) and suggest logging that night the next morning. The app is fully usable with 'While Using' or with location off.
• Contacts are read only when you tap Find Friends → sync contacts. Numbers are matched on the server and not stored.
• Photos come from the picker only when you add one to a night.
• User content: report any night, comment or account from its ••• menu; block from a profile. Reports are reviewed within 24 hours.
• Account deletion: Profile → Delete account."

---
*Still to fill: reviewer demo login (in App Store Connect, not this file), Noah's subtitle and promo picks, and screenshots.*

## Sources
- App Store Connect Help, App information (name and subtitle are 30 characters each): https://developer.apple.com/help/app-store-connect/reference/app-information/app-information
- App Store Connect Help, Platform version information (promotional text 170, description 4000, keywords 100 bytes, no other app names): https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information
- App Store Connect Help, Screenshot specifications: https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications
- App Store Connect Help, Age ratings: https://developer.apple.com/help/app-store-connect/reference/age-ratings
- Apple Developer News, "Updated age ratings in App Store Connect" (2025): https://developer.apple.com/news/?id=ks775ehf
