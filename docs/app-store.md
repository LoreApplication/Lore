# Lore — App Store submission prep (DRAFT)

> **Draft for review.** Engineering prep to speed up App Store Connect setup. Fill `[bracketed]` items. Pair with `docs/privacy-policy.md` and `docs/terms.md`.

## Listing copy (final draft; promotional text and description updated Dec 16 for the new share card)
Counts are characters (keywords: bytes), checked with Python. Limits are from App Store Connect Help (see "Sources" at the end).

**Dec 16 (Ben's call, 11:54 AM ET): new promotional text for the share card redesign (#185).** The old text said "pick the better of two" and "share the best ones as a torn-paper collage". The collage card is gone since #185, and since #213 ranking starts with a gut take per stop before the face-offs. Recounted Dec 16: subtitle 24/30 (unchanged, still accurate), promotional text 166/170 (was 156), description 1682/4000 (was 1569). Keywords are unchanged at 97/100 bytes (see the note on "collage" below).

| Field | Limit | Count | Value |
|---|---|---|---|
| App name | 30 | 4 | Lore |
| Subtitle | 30 | 24 | Every night out, ranked. |
| Promotional text | 170 | 166 | Your nights out with friends, ranked. Log each stop, settle a few face-offs, and share the night as a card: your best photo, the route you took and the night's score. |
| Keywords | 100 bytes | 97 | restaurant,bar,cocktail,night out,diary,journal,places,timeline,collage,friends,map,dinner,review |
| Description | 4000 | 1795 | below (updated Dec 16 for #185 and #213, Dec 20 for open sign-up, Dec 23 for who can see a night) |

Old promotional text (Dec 9, 156): "Every night out deserves a rank. Log where you went, pick the better of two, and watch your scores unlock. Then share the best ones as a torn-paper collage."

**Keyword "collage" (not changed here, for Ben or Noah):** the card is no longer a collage, so this keyword now points at something the app doesn't do. Keywords need a new version to change, unlike promotional text.

**Positioning:** nights out with friends (never date night or couples). The subtitle is Ben's pick from #88. Promotional text can be changed any time without a new build. Everything else needs a new version.

**Keyword rules applied:**
- No other app or company names. "beli" is removed, because Apple says "Names of other apps or companies aren't allowed".
- No words that are already in the name or subtitle (lore, rank). "night out" is kept on purpose (Ben's call in #88). Apple already indexes those.
- No spaces after commas.
- Every keyword is longer than two characters.

- **Category:** Primary: Lifestyle. Secondary: Social Networking.
- **Support URL:** https://loreapplication.github.io/Lore/
- **Marketing URL:** optional, leave empty.
- **Privacy Policy URL (required):** https://loreapplication.github.io/Lore/privacy.html
- **Copyright:** © 2026 Noah Butler

**Description** (1795/4000; 1657 before Dec 23, 1682 on Dec 16, 1569 on Dec 9, 1251 before that).

Dec 16 changes, checked against code on `main` (c682824d):
- **RANK IT** is rewritten for #213's flow (`RankFunCopy`): a gut take per stop (Loved it, Good or Meh), a few "Which was better?" face-offs, then the night's own place. The heading is now "RANK IT IN A FEW TAPS", since a log is capped at 12 taps. Scores still unlock at 10 ranked (`RankingConfig.minRankedBeforeScores`).
- **SHARE IT** describes #185's card instead of the torn-paper collage: the main photo you pick, a background made from its colors, "The route" and the "Night score" ticket. The ticket shows the verdict instead of the number while scores are locked. The card is story-sized (1080×1920), and Share opens the system share sheet.
- **PRIVATE BY DESIGN:** Report and Block are now in the menu on a night, a friend's profile and a comment (`ModerationMenu` in `NightView`, `FriendProfileView`, `NightSocial`). The old line said "on their night or in Find Friends". Since Explore, finding people mostly happens in search, so the profile is the clearer place to name.
- The other paragraphs are unchanged. The features they name are still on `main`: Want to try, Year in review, Search nights, private accounts, invite codes and Delete account. The paths they name are unchanged since the Dec 9 audit.
- **Dec 23, who can see a night:** PRIVATE BY DESIGN no longer says nights are shown "only to people who follow you". People tagged on a night see it too, and anyone with a night's link can see a short version of it, unless the owner's account is private (`public_night`, `docs/night-link.md`). The live privacy page (#400) says the same. `README.md` and `docs/support-faq.md` are updated to match. The App Store Connect description needs the same edit.
- **Dec 20, open sign-up (#361, in launch-1.1):** PRIVATE BY DESIGN no longer says invite-only. Sign-up has no invite code box, and a friend's invite link only credits the friend (and follows them). The server side is `20261220050000_open_signup.sql`, which must be applied before this description ships.

Dec 9 changes (consultant audit, see [consultant-audit.md](consultant-audit.md)):
- Private accounts and follow requests (#43, live) are now mentioned.
- Two wrong paths are fixed. Report and block are in the ••• menu on a night and in Find Friends, not on a profile page. Delete account is in Settings, not on Profile itself.
- The morning suggestion is described as what it is: a screen shown when you open the app, not a reminder notification.
- The verdicts use the app's fixed labels (Loved it, It was fine, Not great), and stops are ranked as well as nights.
- Two accurate lines from the Consultant draft were folded in: "Was last night better than your birthday?" and "The best recommendations come from people you actually know."
- Leaderboards are still left out. The earlier note said they were hidden in the app. Only the feed leaderboard is hidden; Profile → Friend leaderboard is live. Adding a line for it is Noah's call.

**Ranking rework:** rechecked Dec 16 after #213, and the "RANK IT" paragraph was rewritten (above). A suggested past night (Add past nights) and the re-rank sheet still use the older Loved it / It was fine / Not great labels. The paragraph describes the flow for a night you log yourself.

  Lore turns your nights out into a story you can rank, relive and share.

  LOG A NIGHT, STOP BY STOP
  Dinner, drinks, a show, the late-night slice: add each place you went and Lore lays it out on a timeline. Search real places from Apple Maps as you type, tag the friends who were there, and add photos to each stop.

  RANK IT IN A FEW TAPS
  Was last night better than your birthday? No star ratings. Give each stop a quick gut take (Loved it, Good or Meh), settle a few face-offs (which was better?), and watch where it lands on your list. Then the night gets its own place among your nights. Once you've ranked 10, real scores unlock.

  RELIVE THE GOOD ONES
  Open any night as a full recap, see every night at a favorite spot, search your whole history, and look back with your year in review. If you allow location, Lore can notice where you spent the evening and ask about it the next morning when you open the app.

  SHARE IT
  Turn a night into a share card for your story or the group chat: the photo you pick up front, a background in its colors, the route you took and the night's score. Follow friends to see their nights in your feed, and like or comment on them. The best recommendations come from people you actually know.

  YOUR LIST OF PLACES TO GO
  Save spots to Want to try, and Lore checks them off when you log a night there.

  PRIVATE BY DESIGN
  Anyone can join Lore, no invite code needed. Your nights are shown to people who follow you and people tagged on them. If you share a night's link, anyone who has it can see a short version of the night, unless your account is private. Keep them to friends you choose with a private account: new followers need your OK first. Report or block anyone from the menu on their night, profile or comment, and delete your account anytime in Settings.

**Alternates from the Consultant draft** (accurate and within limits; for Noah's pick, not applied). Promotional text can be swapped any time without a build.

| Field | Count | Alternate |
|---|---|---|
| Subtitle | 23 | Your nights out, ranked |
| Subtitle | 29 | Go out. Rank it. Remember it. |
| Subtitle | 24 | Nights worth remembering |
| Promotional text | 128 | Dinner turned into drinks turned into a story. Keep every stop, rank the whole night, and see what your friends have been up to. |

The Consultant's other promo lines and its keyword set weren't used. They claim a "top ten" the app doesn't have, a New York-only scope the app doesn't have, and keywords that repeat the subtitle. See [consultant-audit.md](consultant-audit.md).

## App Privacy "nutrition label" map
Fill this into App Store Connect → App Privacy. Lore does **not** track users (no IDFA, no cross-app or cross-site tracking, no ad or data-broker SDKs), so answer **"No"** to tracking for every type. Answers below were checked against the code on `main` (Dec 8) and match `LoreApp/PrivacyInfo.xcprivacy`; change both together.

**Data Linked to You** (all purpose: App Functionality; none used for tracking)

| App Store category → type | What Lore actually collects | Where it comes from |
|---|---|---|
| Contact Info → **Name** | Display name, username | Profile (`users`) |
| Contact Info → **Email Address** | Sign-in email | Supabase Auth signup / login |
| Contact Info → **Phone Number** | Your own phone number | Signup profile (`users.phone`), used so friends can find you |
| Contacts → **Contacts** | Phone numbers from your address book (hashed in first run), sent to the server to look up which friends are on Lore; not stored. Stored: for someone not on Lore whom you add to a night, the name you added and a keyed hash of their number, with that night | `ContactSync` → `match_contacts`, `match_contact_hashes`; `pending_night_tags` |
| Location → **Coarse Location** | The middle of the area Explore shows (the neighborhoods you usually log nights in), rounded to about 1 km, sent to read-only queries (`popular_spots`, `heat_cells`, `hot_routes`, `trend_lines`) when Explore opens or changes its time window. After a tap on the location button it is roughly where you are. Not saved to your account | `ExploreServerRequest.coordinate`, `SupabaseAPI.fetchExploreModules` (#287) |
| Location → **Precise Location** | Coordinates of the places you log (stored on each stop), of places saved to Want to try, and of places saved to your own lists (Lists v2). Visit detection runs on the device. Sent but not stored: where each stop of a night being guessed was (rounded to about 11 m, with the night's date and the time there), for Deepvision's crowd and friends hints | MapKit venue search, `stops.latitude/longitude`, `want_to_do.lat/lng`, `list_items.lat/lng`; `LocationManager` (CLVisit); `SupabaseAPI.fetchDeepvisionSignals` (`deepvision_signals`) |
| User Content → **Photos or Videos** | Photos you attach to nights, stops, avatars and share cards | Photo picker → Storage buckets |
| User Content → **Other User Content** | Nights (including the free-text "Who with?" names), stops, ratings/rankings, Hall of Fame marks, notes, comments, reactions (likes with their word), tags, saved places (Want to try), plans you send and who joined them (the week's rhythm), lists you make and the places and nights saved to them (private to you), bio and taste tags, follows and follow requests, blocks and reports | `nights`, `stops`, `night_comments`, `night_likes`, `night_tags`, `want_to_do`, `night_plans`, `plan_joins`, `lists`, `list_items`, `users.bio/taste_tags`, `follows`, `follow_requests`, `blocks`, `reports` |
| Identifiers → **User ID** | Account id | Supabase Auth |
| Identifiers → **Device ID** | APNs push token | `device_tokens` (#17) |
| Diagnostics → **Crash Data** | Crash reports from MetricKit, saved with the signed-in user id | `app_errors` (#22) |
| Diagnostics → **Other Diagnostic Data** | App and request error reports, saved with the signed-in user id | `app_errors` (#22) |
| Diagnostics → **Performance Data** | MetricKit hangs, CPU and disk-write limit hits, slow launches and abnormal exit counts, saved with the signed-in user id | `app_errors` via `MetricKitReporter` (#104) |

**Not collected today:** Health, Financial, Purchases, Browsing/Search history, Sensitive info, Audio, Gameplay, Advertising data, Usage data.


**Checked again Dec 9 against recently merged PRs. No new data types:**
- #37 report and block: reports are Other User Content, and blocks are Other User Content. Both are already declared.
- #56 password reset: uses the email address already declared under Contact Info. Nothing new is stored.
- #58 invite links: the invite page (loreapplication.github.io/Lore/invite.html) has no analytics or third-party scripts and collects nothing.
- #43 friend profiles and follow requests (merged): follow requests are Other User Content, already declared.
- #104 performance metrics: the timing points (`PerfSignpost`) stay on the phone. Nothing is stored or sent.
- Add past nights (onboarding imports): calendar events and photo times and places are read on the phone and not sent to Lore, so they aren't collected. Place lookups go to Apple Maps. A kept night, whose name starts as the calendar event's, is Other User Content and Precise Location, already declared. `docs/privacy-policy.md` changed, so update the published page before this ships.
- #288 last night's draft from the calendar: with calendar access already allowed (Add past nights asks), the morning draft reads last night's events with a place, on the phone. Not sent to Lore, so not collected; the planned place's map spot goes to Apple Maps for its name. A kept night, whose name may start as the event's, is Other User Content, already declared. `docs/privacy-policy.md` changed, so update the published page before this ships.
- Signs in photos (photo autofill): Add past nights and the morning draft read the words in up to three photos per stop with Apple's Vision, on the phone, to pick between places nearby. The words are used for the guess and dropped: not stored, logged or sent, so not collected. `docs/privacy-policy.md` and the photo permission text changed, so update the published page before this ships.
- Deepvision (the place engine behind Add past nights and the morning draft): the words are now read in up to two photos per stop (the sharpest), and the phone also uses each photo's altitude and reads calendar events' titles and the start of their notes to find the place a booking names. All on the phone, used for the guess and dropped: not stored, logged or sent, so not collected. `docs/privacy-policy.md` changed, so update the published page before this ships. Two more parts were built turned off and are on since Dec 19 (Ben's call; `LaunchFlags.deepvisionCrowd`, `LaunchFlags.deepvisionMotion`):
  - **New data type: motion activity.** The morning draft reads Core Motion's record of whether the phone was still, walking or riding (iOS asks for Motion & Fitness; `NSMotionUsageDescription` is in the app already so the binary is valid). Read on the phone and dropped, so not collected. `docs/privacy-policy.md` has a Motion & Fitness line now, so update the published page before this ships. Still open: the ask has no screen that explains it first.
  - **New use of location: an unsaved stop's spot sent to Lore.** The app sends where each stop of a night being guessed was (rounded to about 11 m, with the night's date and the time there) to `deepvision_signals`, to get back what Lore's crowd and the person's friends logged there. It isn't stored. `docs/privacy-policy.md` says so now (it used to say a noticed place "isn't sent to Lore's servers"), so update the published page and check Precise Location's purposes on the App Store label before this ships. `supabase/migrations/20261219140000_deepvision_signals.sql` has to be applied before this ships too: until it is, the call fails and the guess goes on without these hints.
- Deepvision v2 (Dec 20). On the phone, used for the guess and dropped, so not collected: what a stop's photos show (Apple's Vision picture classifier: plates, glasses, a crowd, a hotel room, the inside of a car), how long a stop was and where it came in the night, and the hours a place of its kind usually keeps (worked out on the phone: no key, no network). The morning draft now also reads when and where last night's video clips were taken, as Add past nights already did, and both read a few frames of a clip, and of a Live Photo's own short clip, for words and for the scene. A clip is never uploaded by the morning draft; on an Add past nights card a clip starts unchecked, as before. `docs/privacy-policy.md` changed, so update the published page before this ships. The photo permission text still says "photos" and "signs": check whether it should mention video clips and what the pictures show. Two more parts are on since Dec 20 (Ben's call; `LaunchFlags.deepvisionFeedback`, `LaunchFlags.deepvisionPlaces`, on in Debug and Release):
  - **New data type: where a kept stop's photos were, next to the place it was.** When someone settles what a stop was (keeps the guess, taps the second or third choice, or picks another place) and then keeps that night, the app sends `deepvision_feedback` the place, where the stop's photos or visit were (rounded to about 11 m), how high up (whole meters), how vague the fix was (to 5 m), the time (to a quarter hour) and the night's date. Stored, write-only, only for a night the person kept, never for an Only me night or Someone's place, deleted with the account. `docs/privacy-policy.md` says so now (it used to say a changed place "stays on your phone and isn't sent to Lore's servers"), so update the published page and check Precise Location's purposes on the App Store label before this ships. `supabase/migrations/20261220120000_deepvision_feedback.sql` has to be applied before this ships too: until it is, the call fails and the answer is lost, nothing else.
  - **New service provider: Google Places, for opening hours.** When the guess can't tell which of a stop's top places it was (and only then: never for a stop it's sure of), the app sends the `deepvision-place-enrich` Edge Function the names and map spots of up to three of those places, signed in. The function answers from a shared, short-lived cache (`deepvision_place_cache`: by place, no account) and asks Google Places API (New) for a place not looked up in the last 23 hours, sending Google the place's name and map spot and nothing about the person. The places are public ones from Apple Maps or Lore's own data, never Someone's place, and not where the phone was or when. Stored about the account: a daily count of lookups it caused (`deepvision_user_daily_usage`: an id, a day, a number), deleted with the account. No new data type on the App Store label (the candidates' names and pins aren't the person's own data, and Google gets nothing that identifies anyone), but Google is a new service provider: `docs/privacy-policy.md` names it now, so update the published page before this ships. Before it can answer: apply `supabase/migrations/20261220150000_deepvision_place_cache.sql`, deploy `supabase/functions/deepvision-place-enrich` and set its `GOOGLE_PLACES_API_KEY` secret. Until then the app falls back to the usual hours it works out on the phone. Cost: capped in the database at 900 Google calls a month for everyone (Google's free count for this kind of call is 1,000) and 10 a day for one account. Google's terms on keeping Places content (a place ID may be stored; anything else may only be cached for a short while): the function asks Google for three fields only (the place's ID, its name and its opening hours; no rating, type, address or pin), never stores the name, and the cache keeps just the place ID and the hour windows worked out from the listing, for 23 hours. The table refuses any row with more than 24 hours to live, and expired rows are deleted on every request and hourly (`deepvision_purge_place_cache`). The app keeps an answer in memory for the session, never on disk. Still open: Google also asks for attribution where its content is shown. Lore shows none of it (it only weighs the hours in the guess), so confirm that reading with the Google Maps Platform terms before this ships.
- Deepvision V4: a night now starts at 2 PM in Add past nights, so it reads afternoon plans and photos as well as evening ones. The morning draft reads last night's photos from 2 PM too (Ben's call, Dec 23), and keeps the afternoon's only when the night went on past 6 PM; its calendar plans still start at 6 PM. Same data, same handling, so nothing new to declare. The calendar permission text and `docs/privacy-policy.md` say "afternoon and evening plans", so update the published page before this ships.
- Consultant audit: the table now also names Want to try coordinates, "Who with?" names, bio, taste tags, follows, blocks and reports. All of them fall in categories that were already declared, so `PrivacyInfo.xcprivacy` doesn't change. No analytics or ad SDKs: the app has no third-party Swift packages.

**Checked again Dec 17 for Lists v2 (#314). No new data types:**
- #314 lists you make: `lists` (the list's name) and `list_items` (a place's name, optional place id and coordinates, or a saved night's id). Owner-only RLS, never shown to anyone else, deleted with the list or the account (`on delete cascade`). List names and saved places and nights are Other User Content, and saved places' coordinates are Precise Location. Both are already declared, so `PrivacyInfo.xcprivacy` doesn't change. `docs/privacy-policy.md` changed, and the published page is updated in #336.

**Checked again Dec 19 for Hall of Fame and reactions (PR "Hall of Fame (the orb), Good company, Top 10 chip"). New data types, both in a category already declared:**
- `nights.hall_of_fame_at`: when you put your own night in your Hall of Fame. Readable only by people who can read the night (row level security on nights), owner-only to set, deleted with the night or the account. Other User Content, already declared.
- `night_likes.kind`: the word of a reaction (legendary, there, next). Every like from before is a Legendary. Other User Content, already declared.
- So `PrivacyInfo.xcprivacy` doesn't change. `docs/privacy-policy.md` changed: update the published page before this ships (needs the migration applied first).
**Checked Dec 19 for the invite loop (Who was there? suggestions, the night as the invite, asks, Story share). New data type: "asked to be added to a night" requests.**
- `night_asks` (who asked, which night, when, where the link was shared, the owner's answer) and `night_share_links` (a random share token per night and kind of share). Both are **Other User Content**, already declared; RLS on with no direct grants, only the owner sees an ask (7 days), deleted with the night or either account. `PrivacyInfo.xcprivacy` doesn't change. `docs/privacy-policy.md` changed, so update the published page before this ships.
- "Add to your story" hands the card image and two colours to Instagram on the phone (the pasteboard); nothing is sent to Meta by Lore. It stays hidden until a Meta app ID is set (`LoreMetaAppID`).
**Checked Dec 20 for the week's rhythm. New data type: plan joins:**
- `night_plans` (a plan's title, start time, place names and a server-made link code, kept 3 days) and `plan_joins` (who joined a plan, and when), in supabase/migrations/20261220120100_plan_joins.sql. 20261222120000_plan_expiry_cleanup.sql deletes a plan and its joins once the 3 days are up (hourly with pg_cron, and whenever anyone makes, opens or lists plans). Owner-only plans; a join is seen only by its plan's owner and the person who joined, and only people the owner follows can join (`join_plan`). Both are Other User Content, already declared under Data Linked to You, so the label's categories and `PrivacyInfo.xcprivacy` don't change. The table above names them. `LaunchFlags.weekRhythm` is on in Release now, so before a Release build ships both migrations must be applied to the live Supabase project (until they are, plans go out as text with no link) and the published privacy page must name them too. Saved-place dots and the feed's "seen" nights (which, on what day, and how many comments, reactions and photos each had) stay on the phone and aren't collected.
- The Maps share extension (LoreShare) keeps and sends nothing: it only opens Lore with the link. Its `PrivacyInfo.xcprivacy` declares no collected data and one required-reason API (`UserDefaults`, `CA92.1`), because LoreCore is linked into it.
**Checked again Dec 20 for the App Clip (LoreClip, docs/app-clip.md). New data type: a clip take:**
- `clip_takes` (a gut, Loved / Fine / Meh, and a favorite stop, per person per night) is Other User Content, already declared. Sign in with Apple gives the name and email Apple shares: Name and Email Address, already declared. The App Clip shares the app's App Privacy answers. `LoreClip/PrivacyInfo.xcprivacy` declares the four types the clip collects and its one required-reason API (`UserDefaults`, `CA92.1`). `docs/privacy-policy.md` changed, so update the published page before the clip ships.

**Privacy manifest:** `LoreApp/PrivacyInfo.xcprivacy` declares no tracking, the collected types above, and the two required-reason APIs the app uses: `UserDefaults` (reason `CA92.1`) and system boot time (`ProcessInfo.systemUptime`, reason `35F9.1`: time between two events in the app). Apple rejects uploads that use required-reason APIs without it; `PrivacyManifestTests` (LoreCore) checks each target's code against its manifest.

## Review-readiness checklist (Apple commonly checks)
- [x] Public Privacy Policy URL live and matching the App Privacy answers (loreapplication.github.io/Lore/privacy.html).
- [x] In-app **account deletion**: Profile → Settings (gear) → Delete account (`DeleteAccountView`, `delete_my_account`).
- [x] **Report & block** (#37): the ••• menu on a friend's night (Feed, and the map's night sheet) has Report night and Block; the ••• on a person in Find Friends has Report account and Block. Unblock in Profile → Settings → Blocked people. Reports land in `public.reports`. (Corrected Dec 9: this line used to say comments could be reported and people could be blocked from profiles. Neither is in the app.)
- [x] **Reporting gaps closed (Dec 20, `claude/report-block`).** A comment has Report comment and Block in its ••• and on a long press anywhere on the row (`moderationContextMenu` in `NightSocial`). A friend's or anyone else's profile has Report account and Block in the ••• at the top right (`FriendProfileView`). A block takes that person's comments off the open thread at once, and the profile switches to "You blocked @name." No server change: `public.reports` already takes `comment` and `user` targets.
- [x] **Terms agreed at signup** (guideline 1.2): the signup screen links the Terms and Privacy Policy and states there's no tolerance for objectionable content or abusive users.
- [x] Clear permission usage strings: contacts, calendar (read, for Add past nights), location (when-in-use + always), photos (read) and photos (add, for Save Image on share cards). No `location` background mode: visit detection (CLVisit) wakes the app without it, so declaring it would invite a rejection for unused continuous background location.
- [x] Privacy manifest (`PrivacyInfo.xcprivacy`) in the app target.
- [x] App icon: 1024×1024 PNG, no transparency (#44).
- [x] Export compliance: `ITSAppUsesNonExemptEncryption = NO` in Info.plist (HTTPS only), so App Store Connect won't ask on every upload.
- [ ] Demo account for the reviewer. Noah creates it and puts the login in App Review → Sign-in information. Sign-up is open (20261220050000_open_signup.sql), so it needs no invite code: sign up in the app like anyone else. Have it follow two or three accounts that have nights, so the feed, a friend's profile and tagging all have content.
- [x] **Decide: "Always" location.** Decided (BB-25, Ben): ask for Always. Visits only arrive in the background with Always. First run asks for While Using, then Always. Someone on While Using whom iOS hasn't asked gets one page that explains Always after a saved night, once ever, then iOS's prompt; later, a small row on a night Lore couldn't fill in. Logic and tests: `PermissionNudgeRule` in LoreCore, `PermissionNudgeTests`.
- [ ] Support page (gh-pages `index.html`, not in this repo's `main`) says "open Profile and tap Delete account under Log out". The real path is Profile → gear (Settings) → Delete account. Fixed on gh-pages in PR `claude/pages-launch` (also fixes the same path on `privacy.html`); tick once it's merged.
- [ ] **Open sign-up.** #361 opens it (`20261220050000_open_signup.sql`, not applied yet): invite codes only credit the friend, and the demo account item above already assumes it. The description and the review notes now say anyone can join, so apply the migration before submitting, and update the support page's "Joining Lore" section with it.
- [ ] Screenshots: iPhone (Dynamic Island) only; the app is iPhone-only since #64. See "Screenshots" below; Ben's #33 captures them.
- [ ] Age rating questionnaire: answers below. Lore is now 18+ at sign up (Ben, Dec 13); decide whether the App Store rating should be 18+ to match.
- [ ] Someone checks `public.reports` daily: the Terms promise review within 24 hours.

## Age rating answers (App Store Connect → App Information → Age Rating)
Apple replaced the old 4+/9+/12+/17+ system in 2025 with **4+, 9+, 13+, 16+ and 18+**, and the questionnaire changed. Answers for the current questions (from App Store Connect Help, "Age ratings"):

**In-App Controls**
- Parental Controls: **No**
- Age Assurance: **Yes**. Sign up requires 18+ and checks it with Apple's Declared Age Range (an "I'm 18 or older" tap when the person declines or the API can't answer).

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

**Expected result: 13+** from the content answers. The Terms' minimum age is now 18, so consider choosing 18+ as the rating. If App Store Connect shows something higher, check the Alcohol and Dating answers first.

## Screenshots
Requirements (App Store Connect Help, "Screenshot specifications"): at least 1 and up to 10 per size, PNG or JPEG with **no transparency**, portrait.
- **iPhone (required):** iPhone with Dynamic Island, medium display: **1206 × 2622** (or 1179 × 2556). Recommended: also upload the large Dynamic Island display set, **1320 × 2868** (or 1290 × 2796), so the biggest phones don't get scaled-down art.
- **iPad 13":** not needed. `TARGETED_DEVICE_FAMILY = 1` (iPhone-only) is on main since #64, so Apple shows the iPhone app on iPad in compatibility mode.

The 6 screens to capture, in this order, using the demo account with real-looking nights (Ben's #33 screenshot tour can produce them):
1. **Nights list with scores unlocked.** Caption: "Every night out, ranked."
2. **The "Which was better?" comparison.** Caption: "No stars. Just pick the better night."
3. **Night recap with timeline and photos.** Caption: "Relive it, stop by stop."
4. **Share card editor** (the Night mode card from #185, with its main photo; the collage editor is gone). Caption: "Turn a great night into a keepsake."
5. **Feed with a friend's night, likes and comments.** Caption: "See where your friends went."
6. **Year in review.** Caption: "Your year in nights out."

Alternate captions from the Consultant draft that match a real screen (Noah's pick): "Every stop. One story." (3), "Some stories need sharing." (4), "Good taste runs in the group." (5). Its other headlines were not used: "Did it make the top ten?" (the app has no top ten), "Good nights deserve good lore." (see the tagline note in [competitive-teardown.md](competitive-teardown.md)) and "Quite the reputation." (no matching screen).

## Reviewer notes (paste into App Review → Notes)
Updated Dec 9 in the consultant audit. Every path below was checked against `SettingsView.swift`, `FeedView.swift`, `FindFriendsView.swift` and `ReportBlock.swift` on `main`, but not tapped through in a running build. Changes:
- The opening summary and the suggested path come from the Consultant draft, corrected.
- Report and block now point at the ••• menus that exist. The old note said "block from a profile", and profile pages have no menu.
- Location now says what the app asks for (While Using, then an explained ask for Always, BB-25).
- Notifications are a new line.

Dec 20: comments and profiles now have Report and Block too (the note below says where).

"Lore is an iPhone app for logging nights out with friends: you add each stop of a night, rank it against your earlier nights, and follow friends to see theirs. Anyone can sign up; no invite code is needed. The demo account in Sign-in Information follows a few accounts and has nights logged, so every screen has content.
Suggested path: tap + to log a night with two stops, rank it ('Which was better?'), see where it lands, then open the Feed and tap a friend's name to see their profile.
• Location: Lore asks for 'While Using', then 'Always', during first run, after a screen that explains both. Someone on 'While Using' who was never offered 'Always' sees one page explaining it after saving a night, once. Anyone who said no sees a small row only on a night Lore couldn't fill in. With 'Always', Lore can notice a place you stopped at even when the app is closed and offer to log it the next morning. It only looks for places you stop at (visit detection), never your route. Both are optional, and everything works with location off.
• Contacts are read in first run's "Your people" step (after a screen that explains it, then iOS's prompt) and in Feed → Find Friends. First run sends only SHA-256 hashes of the numbers; Find Friends sends phone numbers. Either way they're matched on the server and not stored. If you add someone who isn't on Lore to a night, the server keeps the name you added and a hash of their number with that night.
• Photos you add to a stop come from the picker. Saving a share card to Photos uses the add-only permission.
• Add past nights (after Find friends in the intro, on Nights while it's empty, or Profile → the gear button (Settings) → Add past nights) suggests nights out from the past few months, going back up to two years. Calendar and full photo access are asked for there, each from its own Allow button, and either one is enough. The calendar and the time and place of photos are read on the phone and never sent to our server, except that a night the person keeps starts with its calendar event's name, which they can change. To tell which place a stop was, the phone reads signs in a few of its photos (Apple's Vision, on the phone); neither the pictures nor the words are sent to our server. Place names come from Apple Maps. A night is saved only after you keep it and rank it.
• Notifications are offered from a card in the Feed (and in Find Friends once you follow someone), never at launch, and are only about people you follow.
• Report and block: on a friend's night in the Feed, tap ••• → Report night or Block. On a comment, tap its ••• or press and hold it → Report comment or Block. On anyone's profile, tap ••• at the top right → Report account or Block. In Find Friends, tap ••• next to a person → Report account or Block. Unblock in Profile → the gear button (Settings) → Blocked people. Reports are reviewed within 24 hours.
• Account deletion: Profile → the gear button (Settings) → Delete account, at the bottom."

---
*Still to fill: reviewer demo login (in App Store Connect, not this file), Noah's subtitle and promo picks, and screenshots.*

## Sources
- App Store Connect Help, App information (name and subtitle are 30 characters each): https://developer.apple.com/help/app-store-connect/reference/app-information/app-information
- App Store Connect Help, Platform version information (promotional text 170, description 4000, keywords 100 bytes, no other app names): https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information
- App Store Connect Help, Screenshot specifications: https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications
- App Store Connect Help, Age ratings: https://developer.apple.com/help/app-store-connect/reference/age-ratings
- Apple Developer News, "Updated age ratings in App Store Connect" (2025): https://developer.apple.com/news/?id=ks775ehf
