# Lore — App Store submission prep (DRAFT)

> **Draft for review.** Engineering prep to speed up App Store Connect setup. Fill `[bracketed]` items. Pair with `docs/privacy-policy.md` and `docs/terms.md`.

## Listing copy (draft)
- **App name:** Lore
- **Subtitle (30 chars max):** Every night out, ranked.
- **Category:** Primary: Lifestyle (or Social Networking). Secondary: [optional]
- **Promotional text (170 chars):** Turn your nights out into a ranked history you actually revisit. Log where you went, rank it against the rest, and share a collage with friends.
- **Description (draft):**
  Lore is where your nights out become a story. Log a night out stop by stop, lay it out on a timeline, and rank it against every other night with quick "which was better?" comparisons. Revisit any night as a full recap, see all your nights at a favorite place, and search your whole history. When a night's worth sharing, build a torn-paper collage card and send it to friends. Invite-only, made for nights out with friends.
- **Keywords (100 chars, comma-separated):** night out,rank,review,restaurant,bar,friends,log,diary,places,nights,share,collage,beli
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
| Diagnostics → **Crash Data** | Crash reports from MetricKit, saved with the signed-in user id | `app_errors` (#22) |
| Diagnostics → **Other Diagnostic Data** | App and request error reports, saved with the signed-in user id | `app_errors` (#22) |

**Not collected today:** Health, Financial, Purchases, Browsing/Search history, Sensitive info, Audio, Gameplay, Advertising data, Coarse location (precise covers it), Usage data.


**When #37 (report and block) merges:** reports are Other User Content (already declared). No new type.

**Privacy manifest:** `LoreApp/PrivacyInfo.xcprivacy` declares no tracking, the collected types above, and the one required-reason API the app uses (`UserDefaults`, reason `CA92.1`). Apple rejects uploads that use required-reason APIs without it.

## Review-readiness checklist (Apple commonly checks)
- [x] Public Privacy Policy URL live and matching the App Privacy answers (loreapplication.github.io/Lore/privacy.html).
- [x] In-app **account deletion**: Profile → Delete account (`DeleteAccountView`, `delete_my_account`).
- [x] **Report & block** (#37): report a night, comment or account, block from profiles, Find Friends rows and the feed; Profile → Blocked users to unblock. Reports land in `public.reports`.
- [x] **Terms agreed at signup** (guideline 1.2): the signup screen links the Terms and Privacy Policy and states there's no tolerance for objectionable content or abusive users.
- [x] Clear permission usage strings: contacts, location (when-in-use + always), photos (read) and photos (add, for Save Image on share cards). No `location` background mode: visit detection (CLVisit) wakes the app without it, so declaring it would invite a rejection for unused continuous background location.
- [x] Privacy manifest (`PrivacyInfo.xcprivacy`) in the app target.
- [x] App icon: 1024×1024 PNG, no transparency (#44).
- [x] Export compliance: `ITSAppUsesNonExemptEncryption = NO` in Info.plist (HTTPS only), so App Store Connect won't ask on every upload.
- [ ] Demo account for the reviewer (signup is invite-only). Noah creates it and puts the login in App Review → Sign-in information.
- [ ] Screenshots for required device sizes (Ben #33).
- [ ] Age rating questionnaire (see below).
- [ ] Someone checks `public.reports` daily: the Terms promise review within 24 hours.

## Age rating answers (App Store Connect → App Information → Age Rating)
Lore has no violence, gambling, drugs, sexual content or medical content of its own. What matters is that users post photos, comments and tags and can message nothing privately.
- **User-generated content:** Yes. Moderation: report + block, reports reviewed within 24 hours.
- **Social / messaging between users:** Yes (comments, tags, follows). No private chat.
- **Alcohol references:** answer "Infrequent/Mild". Nights out often include bars, and stops can be bars.
- **Unrestricted web access:** No.
- Everything else: None.
The Terms set a minimum age of 13, so the resulting rating should be at least that. Pick the higher option if the questionnaire offers a choice.

## Reviewer notes (paste into App Review → Notes)
"Lore is invite-only. Sign in with the demo account in Sign-in Information; it already has a few nights logged so every screen has content.
• Location: 'Always' is optional. It lets Lore notice places you stay a while (CLVisit) and suggest logging that night the next morning. The app is fully usable with 'While Using' or with location off.
• Contacts are read only when you tap Find Friends → sync contacts. Numbers are matched on the server and not stored.
• Photos come from the picker only when you add one to a night.
• User content: report any night, comment or account from its ••• menu; block from a profile. Reports are reviewed within 24 hours.
• Account deletion: Profile → Delete account."

---
*Still to fill: reviewer demo login (in App Store Connect, not this file) and screenshots.*
