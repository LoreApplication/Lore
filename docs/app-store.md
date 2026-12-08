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
- **Support URL:** [https://yourdomain.com/support]
- **Marketing URL:** [optional]
- **Privacy Policy URL (required):** [public URL hosting docs/privacy-policy.md]
- **Age rating:** [set in App Store Connect; social + user photos + user-generated content → likely 12+ or 17+ depending on moderation answers]

## App Privacy "nutrition label" map
Fill this into App Store Connect → App Privacy. Lore does **not** use data for tracking (no cross-app/IDFA tracking), so answer **"No"** to tracking for every type below unless that changes.

| Data type | Collected? | Linked to the user? | Used for tracking? | Purpose |
|---|---|---|---|---|
| Name (display name) | Yes | Yes | No | App Functionality |
| Email address (sign-in) | Yes | Yes | No | App Functionality, Account |
| User ID (account id) | Yes | Yes | No | App Functionality |
| Photos (added to nights/cards) | Yes | Yes | No | App Functionality |
| Other user content (nights, places, ratings, notes, comments) | Yes | Yes | No | App Functionality |
| Precise location (dwell/visit detection) | Yes | Yes | No | App Functionality |
| Contacts | Yes | Yes | No | App Functionality (find/invite friends) |
| Device ID / push token | Yes | Yes | No | App Functionality (notifications) |
| Crash data / diagnostics | Yes | [No if anonymized, else Yes] | No | App Functionality / Analytics |

Notes:
- **Location** is "Precise" because visit detection uses real coordinates; declare background use.
- **Contacts** — declare only if the Contacts feature ships enabled; matched privately, not posted.
- If crash reports (MetricKit, #22) can be tied to a user, mark Diagnostics as linked.

## Review-readiness checklist (Apple commonly checks)
- [ ] Public Privacy Policy URL live and matching the App Privacy answers.
- [ ] In-app **account deletion** reachable (Ben #36) — Apple requires it for account-based apps.
- [ ] **Report & block** for user content (Ben #37) — required for apps with user-generated content; also add an EULA/no-tolerance-for-objectionable-content note.
- [ ] Clear permission usage strings — ✅ present in build settings (contacts, location when-in-use + always, photos) with background-location mode set.
- [ ] Demo account / invite code for the reviewer (signup is invite-only) — provide one in App Review notes.
- [ ] Screenshots for required device sizes (Ben #33 captures these).
- [ ] App icon (all sizes).
- [ ] Export compliance (uses HTTPS only → usually "exempt," confirm).

## Reviewer notes (draft to paste into App Review)
"Lore is invite-only. Use invite code [REVIEWER_CODE] to create an account. Location is optional and only powers 'log this night' suggestions; the app is fully usable without it. Contacts and photos are used only when you tap to find friends or add a photo."

---
*Placeholders to fill: support/marketing/privacy URLs, age-rating answers, reviewer invite code, and the Diagnostics linkage answer.*
