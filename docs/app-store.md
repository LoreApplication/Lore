# Lore — App Store submission prep (DRAFT)

> **Draft for review.** Engineering prep to speed up App Store Connect setup. Fill `[bracketed]` items. Pair with `docs/privacy-policy.md` and `docs/terms.md`.

## Listing copy (draft)
- **App name:** Lore
- **Subtitle (30 chars max):** Log, rank & share date nights
- **Category:** Primary: Lifestyle (or Social Networking). Secondary: [optional]
- **Promotional text (170 chars):** Turn your nights out into a ranked history you actually revisit. Log where you went, rank it against the rest, and share a collage with friends.
- **Description (draft):**
  Lore is where your nights out become a story. Log a date night stop by stop, lay it out on a timeline, and rank it against every other night with quick "which was better?" comparisons. Revisit any night as a full recap, see all your nights at a favorite place, and search your whole history. When a night's worth sharing, build a torn-paper collage card and send it to friends. Invite-only, built for two.
- **Keywords (100 chars, comma-separated):** date night,rank,review,restaurant,bar,couples,log,diary,places,nights,share,collage,beli
- **Support URL:** https://loreapplication.github.io/Lore/
- **Marketing URL:** [optional]
- **Privacy Policy URL (required):** https://loreapplication.github.io/Lore/privacy.html
- **Age rating:** [set in App Store Connect; social + user photos + user-generated content → likely 12+ or 17+ depending on moderation answers]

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

**Not collected today:** Health, Financial, Purchases, Browsing/Search history, Sensitive info, Audio, Gameplay, Advertising data, Coarse location (precise covers it), Usage data, Diagnostics.

**When #22 (crash reporting) merges:** add Diagnostics → **Crash Data** and **Other Diagnostic Data**, linked to the user (reports are saved with the signed-in user id in `app_errors`), purpose App Functionality. Add the same two types to `PrivacyInfo.xcprivacy`.

**When #37 (report and block) merges:** reports are Other User Content (already declared). No new type.

**Privacy manifest:** `LoreApp/PrivacyInfo.xcprivacy` declares no tracking, the collected types above, and the one required-reason API the app uses (`UserDefaults`, reason `CA92.1`). Apple rejects uploads that use required-reason APIs without it.

## Review-readiness checklist (Apple commonly checks)
- [ ] Public Privacy Policy URL live and matching the App Privacy answers.
- [ ] In-app **account deletion** reachable (Ben #36) — Apple requires it for account-based apps.
- [ ] **Report & block** for user content (Ben #37) — required for apps with user-generated content; also add an EULA/no-tolerance-for-objectionable-content note.
- [ ] Clear permission usage strings — ✅ present in build settings (contacts, location when-in-use + always, photos) with background-location mode set.
- [x] Privacy manifest (`PrivacyInfo.xcprivacy`) in the app target.
- [ ] Demo account / invite code for the reviewer (signup is invite-only) — provide one in App Review notes.
- [ ] Screenshots for required device sizes (Ben #33 captures these).
- [ ] App icon (all sizes).
- [ ] Export compliance (uses HTTPS only → usually "exempt," confirm).

## Reviewer notes (draft to paste into App Review)
"Lore is invite-only. Use invite code [REVIEWER_CODE] to create an account. Location is optional and only powers 'log this night' suggestions; the app is fully usable without it. Contacts and photos are used only when you tap to find friends or add a photo."

---
*Placeholders to fill: support/marketing/privacy URLs, age-rating answers, and reviewer invite code.*
