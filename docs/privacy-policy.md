# Lore — Privacy Policy

**Effective date:** December 8, 2026
**Who we are:** Lore ("we", "us") is operated by Noah Butler, New York, NY, USA.
**Contact:** nbutler070@gmail.com

> **Draft for review (Dec 9 consultant audit).** The policy text was checked against the code on `main` and corrected where it didn't match. Accurate points from the Consultant draft were folded in. Every legal question that draft raised is listed under [Open items for legal review](#open-items-for-legal-review-not-part-of-the-policy) at the end; none of them is answered here. That section is not part of the policy: leave it out when publishing to `privacy.html`. The effective date is unchanged; set a new one when this version is published.

## Summary
Lore lets you log your nights out, rank them, and share them with friends. We collect the account details you give us, the nights and photos you create, and, only with your permission, your location, contacts, photo library, and calendar, to make those features work. We don't sell your data, we don't show ads, and we don't use analytics or advertising tools from other companies.

## What we collect

**You give us directly**
- Account: username, display name, optional bio, taste tags and avatar, and the email and password used to sign in. If you add a phone number at signup (it's optional), we keep it so friends who have your number can find you.
- Invite: the invite code you joined with, and a record of who invited you and who you invited (Lore is invite-only).
- Content you create: nights, places/stops, times, ratings and rankings, notes, photos you add, share cards you save, and places you save to Want to try (with their location).
- The names you type in "Who with?" on a night. These can be names of people who don't use Lore.
- Social actions: who you follow, follow requests, tags, likes, comments, and the accounts you block.
- Reports: if you report a night or an account, the reason, any note you add, and a copy of the night's title as it was when you reported it.

**With your permission (iOS will prompt)**
- **Location:** Lore asks for location "While Using" the app. If you allow it, Lore notices when you've spent time at a place (visit detection) so it can suggest logging that night the next time you open the app. Later, Lore may explain and then ask to change this to "Always" (you can say Not now). With "Always", this can also happen in the background. Lore only looks for places you stop at and never tracks your route. Detection runs on your phone. To show the place's name, Lore sends its location to Apple's map service. The place it noticed is kept on your phone and isn't sent to Lore's servers. When you log a night, we store the location of each place you add (from Apple Maps), so your nights can appear on your map. You can decline or revoke location access in iOS Settings; the app works without it.
- **Contacts:** if you allow it, we read the phone numbers in your contacts and send them to our server only to check which friends already use Lore. We don't store them, and we never show anyone else's phone number to you. Names in your contacts stay on your phone.
- **Photos:** if you allow it, we access photos you pick to attach to a stop or a share card. If you tap Save Image on a share card, we add that image to your photo library. If you use Add past nights, your phone also looks at when and where your photos were taken over the past two years, to suggest nights you might want to add. Lore doesn't open or upload the pictures for this.
- **Calendar:** if you use Add past nights and allow it, your phone looks through the past two years of your calendar for evening plans at a place, to suggest nights. Your calendar isn't sent to Lore's servers. If you keep a suggested night, its name starts as the name of the calendar event. You can change it first, and your followers can see it.
- **Add past nights and Apple Maps:** to name the places on a suggested night, Lore sends Apple's map service the spot where a group of photos was taken, or the place and city named in an event's location. If the event names no city, it looks around where your photos from that time were taken, or where you usually are. It does this one night at a time, as you look at each suggestion, and doesn't send the photos, times or event names. A night is saved to Lore only if you keep it and rank it. The dates of nights you skip are kept on your phone.
- **Notifications:** a device token so we can send push notifications (when someone you follow logs a night or tags you in one). If notifications are on, the app may also remind you the morning after a night out to log it; that reminder is set on your phone and sends us nothing. You can turn these off.

**Automatically**
- Crash and error reports, to keep the app working. These include the app version, iOS version and iPhone model, and are linked to your account. We remove tokens, email addresses and phone numbers from error text before it's sent.

## How we use it
To operate core features (logging, ranking, feed, sharing, follows), to find and invite friends, to send notifications you've enabled, to detect and fix crashes, and to keep the service secure (e.g. row-level security on your data). We also use reports and blocks to investigate abuse and protect the people who use Lore.

## How it's shared
- **With other users:**
  - Your nights, with their stops, photos, rankings, tags, likes and comments, are shown only to people who follow you. If your account is private, new followers need your OK first.
  - Any signed-in Lore user can see your name, @username, profile photo, bio and taste tags, and whether your account is private.
  - When you block someone, each of you stops seeing the other's nights, tags, likes and comments.
  - A share card you export is an image file. Once it leaves the app, anyone you send it to can see and forward it.
- **Links to photos:** profile photos and saved share cards are stored at web addresses that anyone with the exact link can open. Photos on nights are stored the same way for now.
- **Service providers:** we use Supabase (database, authentication, file storage), Apple Push Notification service (notifications) and Apple Maps (place search and place names: what you type in the place search, the location of a place Lore noticed, and the places on a suggested past night go to Apple). They process data on our behalf.
- **Legal:** we may disclose information if required by law, or where necessary to address fraud, security or safety issues.
- **We do not sell your personal information.**

## Storage, retention, security
Your data is stored with our backend provider (Supabase). We apply row-level security so users can only access data they're permitted to. We keep your data while your account is active.

## Deleting your account
You can delete your account in the app (Profile → Settings → **Delete account**, under Log out). Deleting removes your account and associated content from active systems; backups age out on our provider's schedule. Some things aren't removed:
- reports you made or that were made about you (we keep them to deal with abuse; your name is removed from reports you made);
- names other people typed in "Who with?" on their own nights;
- share cards or screenshots someone already saved or sent outside Lore.

See also Apple's requirement that account-bearing apps offer in-app deletion.

## Your choices
- Revoke Location, Contacts, Photos, Calendar, or Notifications anytime in iOS Settings.
- Make your account private, so new followers need your OK.
- Block or report people from the menu on their night or in Find Friends.
- Edit your nights and profile in the app.
- Delete your account (above).
- Ask us for a copy of your data, or to correct or delete it, by emailing nbutler070@gmail.com. We answer within 30 days.
- If you're in the EU, UK or a similar region, you can also object to or restrict how we use your data, and complain to your local data protection authority.
- If you're a California resident, you have the rights the CCPA gives you. We don't sell or share your personal information for advertising.

## Security
We take steps to protect your information, including row-level security on the database and limiting each person's access to their own data, but no service can guarantee absolute security.

## Age and children
Lore is for people 18 and over. When you sign up, Lore asks Apple (through its Declared Age Range feature, on iPhones that have it) whether you're 18 or older. Apple tells Lore only that, never your birthday or exact age, and you can choose not to share it and confirm your age yourself instead. Lore keeps only "18+" on your phone. It isn't sent to our servers, shown to anyone, or used for suggestions. We don't knowingly collect data from anyone under 18. If you think someone under 18 has an account, email nbutler070@gmail.com and we'll delete it.

## Changes
We'll update this policy as the app changes and revise the effective date; material changes will be surfaced in-app or by notice.

---

## Open items for legal review (not part of the policy)

These come from the Consultant draft's `[LAWYER]` notes and from the audit. They are questions, not answers. Facts below are what the repo on `main` shows (Dec 9); the legal call is for whoever reviews this.

| # | Question | What the repo shows |
|---|---|---|
| L1 | Operator: is "Noah Butler, New York, NY" the right legal entity and address? | Same as the effective policy, the Terms, and the site footer. No company name anywhere in the repo. |
| L2 | Effective date and notice process for this revision. | Still December 8, 2026. This revision changes what the policy discloses, so it probably needs a new date and a notice. |
| L3 | Data inventory: confirm against the shipping build: authentication, device identifiers, IP logs, push tokens, photo metadata, invite records, location. | Tables: `users`, `nights`, `stops`, `night_photos`, `night_tags`, `follows`, `follow_requests`, `invites`, `want_to_do`, `night_likes`, `night_comments`, `device_tokens`, `app_errors`, `blocks`, `reports`. Photos are re-encoded before upload, which should drop EXIF/GPS metadata. That is inferred from the code (`preparedForUpload`, `jpegData`) and not tested. Supabase's platform keeps request logs, which normally include IP addresses. The repo doesn't record what they hold or for how long; check the Supabase plan. |
| L4 | Purposes and legal bases (GDPR-style). | Only purposes are listed. No legal bases are stated. |
| L5 | Visibility: private-account behavior, tags, blocked users, search. | Nights: followers only, for public and private accounts alike. Profile basics: any signed-in user, so a private account still appears in Find Friends search. A blocked person can still find the blocker in search (`docs/report-block.md`, "Things to know"). |
| L6 | Public photo links: is "anyone with the exact link can open it" an acceptable disclosure, or must night photos be private before launch? | `night-photos` is still a public bucket until the manual step in `docs/security-rls.md` is done. `avatars` and `night-cards` are public on purpose. |
| L7 | Vendors, contracts, hosting region, international transfers. | Supabase (project `uuvmkntzriiwnrqbjdtg`; region not recorded in the repo), Apple APNs, Apple Maps. No other SDKs. |
| L8 | "We don't sell or share for advertising / no tracking": confirm before publishing. | No ad, analytics or tracking SDKs; `PrivacyInfo.xcprivacy` declares no tracking. |
| L9 | Retention: deletion timing, backups, legal holds, reports kept after deletion. | Deletion is immediate in the database (one transaction). Supabase backups age out on Supabase's schedule (not recorded). Reports survive deletion with the reporter id removed (`docs/report-block.md`). Error reports: no retention limit set. |
| L10 | Deleting one night: the old text said "Edit or delete your nights". | The app can't delete a single night today (no UI, no API call). The sentence now says "Edit". Decide: build night deletion before launch, or offer it by email. |
| L11 | Rights requests: process, verification, appeals; which state, federal and international laws apply. | Email only, "within 30 days". |
| L12 | Security: describe actual safeguards and incident response. | Row-level security, scoped Storage policies, HTTPS. No incident-response process is written down. |
| L13 | Age: minimum age, children's procedures, age-related requirements. | 18+ (Ben, Dec 13). Sign up checks it with Apple's Declared Age Range (iOS 26+), falling back to an "I'm 18 or older" tap when the person declines or the API can't answer. Only "18+" is kept, on the phone. No birthdate. Decide: whether a self-confirmation is enough where a law requires age assurance, and the App Store age rating (`docs/app-store.md`). |
| L14 | People who aren't users: "Who with?" names and contact phone numbers. | Contact numbers are matched and not stored. "Who with?" names are stored on the night, visible to the author's followers, and not removed if that person deletes their own account. |
