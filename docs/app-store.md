# Lore — App Store submission prep (DRAFT)

> **Draft for review.** Engineering prep to speed up App Store Connect setup. Fill `[bracketed]` items. Pair with `docs/privacy-policy.md` and `docs/terms.md`.

## Listing copy
Counted with Python (keywords in bytes). Ben saved his Dec 23 wording (#401) in App Store Connect. The text below starts from it. **Nothing here is in App Store Connect yet**: Noah and Ben agree on the changes below first.

| Field | Limit | Count | Value |
|---|---|---|---|
| App name | 30 | 4 | Lore |
| Subtitle | 30 | 24 | Every night out, ranked. |
| Promotional text | 170 | 140 | Your nights out with friends, ranked. One of you builds the night, everyone adds their side, and the best ones become a card for your story. |
| Keywords | 100 bytes | 99 | restaurant,bar,cocktail,night out,diary,journal,places,timeline,nightlife,friends,map,dinner,review |
| Description | 4000 | 2299 | below |

- **Check the app name in App Store Connect.** This file has always said "Lore". Noah has also used "Lore: Nights Out, Ranked" (24). With that name the approved subtitle repeats it. A subtitle that doesn't: "One night, everyone's take" (26).
- **Category:** Primary: Lifestyle. Secondary: Social Networking. **Price:** free. **Availability:** United States only.
- **Support URL:** https://loreapplication.github.io/Lore/
- **Marketing URL:** leave empty. **Privacy Policy URL:** https://loreapplication.github.io/Lore/privacy.html
- **Copyright:** © 2026 Noah Butler
- **Keyword rules:** no other app or company names, no words already in the name or subtitle ("night out" is kept on purpose, Ben's call in #88), no spaces after commas. Only change from the first set: "collage" became "nightlife".
- **Positioning:** nights out with friends, never date night or couples.

**Description** (2299/4000)

  Lore turns your nights out into a story you can rank, relive and share. One of you builds the night, and everyone who was there adds their side.

  LOG A NIGHT, STOP BY STOP
  Dinner, drinks, a show, the late-night slice: add each place you went and Lore lays it out on a timeline. Search real places from Apple Maps as you type, tag the friends who were there, and add photos to each stop. If you allow location, Lore can notice where you spent the evening and have the night drafted for you the next morning when you open the app.

  ONE NIGHT, EVERYONE'S SIDE
  Tag your friends and the night is on their Lore too. They add their side in one tap, and their own photos and stops if they like. Not on Lore yet? Send them the night's link.

  RANK IT IN A FEW TAPS
  Was last night better than your birthday? No star ratings. Give each stop a quick gut take (Loved it, Good or Meh), settle a few face-offs (which was better?), and watch where it lands on your list. Then the night gets its own place among your nights. Once you've ranked 10, real scores unlock.

  RELIVE THE GOOD ONES
  Open any night as a full recap, see every night at a favorite spot, search your whole history, and look back with your year in review.

  SHARE IT
  Turn a night into a share card for your story or the group chat: one full-screen photo you pick, the night's name, its stops and the route you took. Follow friends to see their nights in your feed, and react to or comment on them. The best recommendations come from people you actually know.

  WHERE TO NEXT
  Explore shows where your friends have been going, and places to try. Open a night, tap Try this night, and its stops become a plan you can send. Save spots to your own lists, or share them to Lore from Apple Maps or Google Maps.

  PRIVATE BY DESIGN
  Anyone 18 or over can join Lore, no invite code needed. Your nights are shown to people who follow you and people tagged on them. If you share a night's link, anyone who has it can see a short version of the night. Set a night to Only me and nobody else sees it. Keep your nights to friends you choose with a private account: new followers need your OK first. Report or block anyone from the menu on their night, profile or comment, and delete your account anytime in Settings.

### What changes against Ben's saved version
Everything not in this table stays word for word.

| Where | Ben's version (saved now) | Proposed | Why |
|---|---|---|---|
| Opening | (one sentence) | adds "One of you builds the night, and everyone who was there adds their side." | What makes Lore different, in the lines people see before "more" |
| LOG A NIGHT | ends at "add photos to each stop." | adds "If you allow location, Lore can notice where you spent the evening and have the night drafted for you the next morning when you open the app." | The morning draft. Replaces the RELIVE sentence below |
| ONE NIGHT, EVERYONE'S SIDE | (not there) | new paragraph, three short points | Tagging, one tap to add your side (`NightTakesPanel`; "side" is the app's word), the night's link |
| RELIVE | "If you allow location, Lore can notice where you spent the evening and ask about it the next morning when you open the app." | removed | Moved to LOG A NIGHT |
| SHARE IT | "the photo you pick up front, a background in its colors, the route you took and the night's score" | "one full-screen photo you pick, the night's name, its stops and the route you took" | **No longer true.** Today's card has no background made from colors, and the score is only on a night you Loved (`StoryCardView`) |
| SHARE IT | "and like or comment on them" | "and react to or comment on them" | Likes became reactions with a word |
| YOUR LIST OF PLACES TO GO | "Save spots to Want to try, and Lore checks them off when you log a night there." | headed WHERE TO NEXT, with two sentences on Explore and Try this night first, and "or share them to Lore from Apple Maps or Google Maps" | Explore wasn't mentioned, and guideline 4.4 wants extensions disclosed in the listing |
| PRIVATE | "Anyone can join Lore" | "Anyone 18 or over can join Lore" | Sign-up is 18+ |
| PRIVATE | "anyone who has it can see a short version of the night, unless your account is private." | "anyone who has it can see a short version of the night." | **Not true today, and it promises privacy.** `LinkedNight.shareURL` checks the night, not the account, and the link itself carries the title, date and stops. `clip_night` doesn't check the owner's account either. Only `public_night`, inside the app, does |
| PRIVATE | (not there) | "Set a night to Only me and nobody else sees it." | Only me is in this build (••• on your own night, Edit night, and while logging) |
| PRIVATE | "Keep them to friends you choose" | "Keep your nights to friends you choose" | After the link sentence, "them" could mean the links |

`README.md` and `docs/support-faq.md` carried the same "unless your account is private" line and are corrected here. If Ben would rather keep the promise, the fix is in code: no link for a private account in `LinkedNight.shareURL`, and an owner check in `clip_night` (a migration).

**The promotional text also needs replacing.** The saved one says the card shows "the night's score", which is only true of a night you Loved. It can be changed any time without a build.

## App Privacy answers
App Store Connect → App Privacy. **Tracking: No** for every type: no advertising identifier, no third-party packages, no analytics or ad code. **Everything is linked to the person.** Purpose is App Functionality unless the table says more. Checked against the app and every migration on Dec 23. `LoreApp/PrivacyInfo.xcprivacy` says the same, and `PrivacyManifestTests` holds it to that: change them together.

| Type | What Lore collects | Proof in the code | Against the last version of this file |
|---|---|---|---|
| Contact Info → **Name** | Display name, username (and the ones you had before a change), the name Apple shares | `users`, `lore_private.old_usernames`; `updateProfile`; `signInWithApple` | Same type |
| Contact Info → **Email Address** | Sign-in email, or the one Apple shares; a new one waiting for its link | `/auth/v1/signup`, `/auth/v1/token`, `/auth/v1/user` | Same type |
| Contact Info → **Phone Number** | Your own number, optional, and a hash of it for matching. Matching can be turned off (`users.findable_by_number`, 1.1) | `users.phone`, `user_phone_hashes` | Same type; the hash wasn't listed |
| Contacts → **Contacts** | Numbers sent to find friends (hashed in setup, plain after), not stored. Stored: the name and a keyed hash of the number of someone not on Lore whom you add to a night | `match_contact_hashes`, `match_contacts`, `pending_night_tags` | Same |
| Location → **Precise Location** | Map spots of places you log and save. The draft's stops, to about 11 m: sent, not stored. For a kept night, where its photos or visit were, stored | `stops`, `want_to_do`, `list_items`, `deepvision_signals`, `deepvision_feedback` | Same type; the stored `deepvision_feedback` was only in the notes |
| Location → **Coarse Location** | The middle of Explore's area, to about 1 km, on opening Explore, and for the feed's trending night. Not stored | `fetchExploreModules`, `fetchCrowdRoutes` | Same |
| User Content → **Photos or Videos** | Photos you add to nights, stops, your profile and saved cards | Storage buckets `night-photos`, `night-cards`, `avatars` | Same |
| User Content → **Other User Content** | Nights, stops, rankings, takes, comments, reactions, tags, plans and joins, asks, lists, saved places, bio, taste tags, follows, blocks, reports | The matching tables | **Different: add the purpose Product Personalization.** The feed's order (`ranked_feed`) and who to follow (`suggested_follows`) are worked out from it |
| Identifiers → **User ID** | Account id | Supabase Auth | Same |
| Identifiers → **Device ID** | Push token | `device_tokens` | Same |
| Usage Data → **Product Interaction** | When you last opened the feed, updated at most once an hour, kept up to 120 days | `lore_private.engagement_seen` | **New. The old file said "Not collected: Usage data"** |
| Diagnostics → **Crash Data** | MetricKit crash reports | `app_errors` | Same |
| Diagnostics → **Performance Data** | Hangs, CPU and disk limits, slow launches | `app_errors` | Same |
| Diagnostics → **Other Diagnostic Data** | Failed requests and app errors, with tokens, emails and numbers taken out | `app_errors`, `ErrorReporter` | Same |

**Not collected:** Health, Financial, Purchases, Browsing or Search History, Sensitive Info, Audio, Gameplay, Advertising Data. Read on the phone and never sent: calendar, motion, the words and scenes in photos, whether a night's photos have at least two faces, the 18+ answer.

**Flags**
1. In App Store Connect, add **Usage Data → Product Interaction** and tick **Product Personalization** on Other User Content. The app's manifest already has both.
2. The live privacy page (read Jan 2) is behind `docs/privacy-policy.md`. Missing there: the check for two or more faces in a night's photos, photos you add to a friend's night, finding yours for a night you're tagged on, a sign-up photo waiting on the phone, the inviter being told you joined, today's notifications, and what waits on the phone to be sent. Publish it before 1.1 is out.
3. `invite_activation_stats` (20261223120000, not applied) counts who invited whom and who became active, for payouts. If it's applied and used, tick **Analytics** on User ID and Other User Content.
4. Night photos are stored privately and open through links that last an hour (`20261217220000_night_photos_bucket_private`). Profile photos still open for anyone with the exact link. The privacy page says both.

### Earlier checks

**Checked Jan 2 for the last 1.1 changes. No new data types:**
- A comment that hasn't sent, or is half typed, is kept on the phone until it's posted, and goes when you log out. Who was at which place is kept there until it's saved. Both go to the server as comments and tags: Other User Content, already declared. Comments are sent once posted, as before.
- Private photos opening through links that last an hour: already in `docs/privacy-policy.md` and in Flags above.
- `docs/privacy-policy.md` now says what waits on the phone to be sent, and that tags can be for one place. Update the published page before 1.1 ships.

**Adding a profile photo at sign-up (Dec 29). No new data types:** the photo was already listed (Photos or Videos). It waits on the phone until the account is made. `docs/privacy-policy.md` changed, so update the published page before this ships.

**Changing your username, email and password (Dec 28). No new data types:** earlier usernames are kept with the account (Name), and a new email waits in Supabase Auth until its link is opened (Email Address). `docs/privacy-policy.md` changed, so update the published page before this ships.

**Checked again Dec 9 against recently merged PRs. No new data types:**
- #37 report and block: reports are Other User Content, and blocks are Other User Content. Both are already declared.
- #56 password reset: uses the email address already declared under Contact Info. Nothing new is stored.
- #58 invite links: the invite page (loreapplication.github.io/Lore/invite.html) has no analytics or third-party scripts and collects nothing.
- #43 friend profiles and follow requests (merged): follow requests are Other User Content, already declared.
- #104 performance metrics: the timing points (`PerfSignpost`) stay on the phone. Nothing is stored or sent.
- Add past nights (onboarding imports): calendar events and photo times and places are read on the phone and not sent to Lore, so they aren't collected. Place lookups go to Apple Maps. A kept night, whose name starts as the calendar event's, is Other User Content and Precise Location, already declared. `docs/privacy-policy.md` changed, so update the published page before this ships.
- #288 last night's draft from the calendar: with calendar access already allowed (Add past nights asks), the morning draft reads last night's events with a place, on the phone. Not sent to Lore, so not collected; the planned place's map spot goes to Apple Maps for its name. A kept night, whose name may start as the event's, is Other User Content, already declared. `docs/privacy-policy.md` changed, so update the published page before this ships.
- Faces in a night's photos (1.1, "Looks like you were out with people. Who were they?"): **no new data type.** Apple's Vision counts face rectangles in the photos on a night with nobody on it, on the phone, only to choose the words of "Who was there?": the new words need at least two faces, and one face keeps "Who was there?". No recognition, and no rectangles, counts or crops are stored, logged or sent. `docs/privacy-policy.md` changed, so update the published page before this ships.
- Signs in photos (photo autofill): Add past nights and the morning draft read the words in up to three photos per stop with Apple's Vision, on the phone, to pick between places nearby. The words are used for the guess and dropped: not stored, logged or sent, so not collected. `docs/privacy-policy.md` and the photo permission text changed, so update the published page before this ships.
- Deepvision (the place engine behind Add past nights and the morning draft): the words are now read in up to two photos per stop (the sharpest), and the phone also uses each photo's altitude and reads calendar events' titles and the start of their notes to find the place a booking names. All on the phone, used for the guess and dropped: not stored, logged or sent, so not collected. `docs/privacy-policy.md` changed, so update the published page before this ships. Two more parts were built turned off and are on since Dec 19 (Ben's call; `LaunchFlags.deepvisionCrowd`, `LaunchFlags.deepvisionMotion`):
  - **New data type: motion activity.** The morning draft reads Core Motion's record of whether the phone was still, walking or riding (iOS asks for Motion & Fitness; `NSMotionUsageDescription` is in the app already so the binary is valid). Read on the phone and dropped, so not collected. `docs/privacy-policy.md` has a Motion & Fitness line now, so update the published page before this ships. The page after the first night explains it first, with Always.
  - **New use of location: an unsaved stop's spot sent to Lore.** The app sends where each stop of a night being guessed was (rounded to about 11 m, with the night's date and the time there) to `deepvision_signals`, to get back what Lore's crowd and the person's friends logged there. It isn't stored. `docs/privacy-policy.md` says so now (it used to say a noticed place "isn't sent to Lore's servers"), so update the published page and check Precise Location's purposes on the App Store label before this ships. `supabase/migrations/20261219140000_deepvision_signals.sql` has to be applied before this ships too: until it is, the call fails and the guess goes on without these hints.
- Deepvision v2 (Dec 20). On the phone, used for the guess and dropped, so not collected: what a stop's photos show (Apple's Vision picture classifier: plates, glasses, a crowd, a hotel room, the inside of a car), how long a stop was and where it came in the night, and the hours a place of its kind usually keeps (worked out on the phone: no key, no network). The morning draft now also reads when and where last night's video clips were taken, as Add past nights already did, and both read a few frames of a clip, and of a Live Photo's own short clip, for words and for the scene. A clip is never uploaded by the morning draft; on an Add past nights card a clip starts unchecked, as before. `docs/privacy-policy.md` changed, so update the published page before this ships. The photo permission text still says "photos" and "signs": check whether it should mention video clips and what the pictures show. Two more parts are on since Dec 20 (Ben's call; `LaunchFlags.deepvisionFeedback`, `LaunchFlags.deepvisionPlaces`, on in Debug and Release):
  - **New data type: where a kept stop's photos were, next to the place it was.** When someone settles what a stop was (keeps the guess, taps the second or third choice, or picks another place) and then keeps that night, the app sends `deepvision_feedback` the place, where the stop's photos or visit were (rounded to about 11 m), how high up (whole meters), how vague the fix was (to 5 m), the time (to a quarter hour) and the night's date. Stored, write-only, only for a night the person kept, never for an Only me night or Someone's place, deleted with the account. `docs/privacy-policy.md` says so now (it used to say a changed place "stays on your phone and isn't sent to Lore's servers"), so update the published page and check Precise Location's purposes on the App Store label before this ships. `supabase/migrations/20261220120000_deepvision_feedback.sql` has to be applied before this ships too: until it is, the call fails and the answer is lost, nothing else.
  - **New service provider: Google Places, for opening hours.** When the guess can't tell which of a stop's top places it was (and only then: never for a stop it's sure of), the app sends the `deepvision-place-enrich` Edge Function the names and map spots of up to three of those places, signed in. The function answers from a shared, short-lived cache (`deepvision_place_cache`: by place, no account) and asks Google Places API (New) for a place not looked up in the last 23 hours, sending Google the place's name and map spot and nothing about the person. The places are public ones from Apple Maps or Lore's own data, never Someone's place, and not where the phone was or when. Stored about the account: a daily count of lookups it caused (`deepvision_user_daily_usage`: an id, a day, a number), deleted with the account. No new data type on the App Store label (the candidates' names and pins aren't the person's own data, and Google gets nothing that identifies anyone), but Google is a new service provider: `docs/privacy-policy.md` names it now, so update the published page before this ships. Before it can answer: apply `supabase/migrations/20261220150000_deepvision_place_cache.sql`, deploy `supabase/functions/deepvision-place-enrich` and set its `GOOGLE_PLACES_API_KEY` secret. Until then the app falls back to the usual hours it works out on the phone. Cost: capped in the database at 900 Google calls a month for everyone (Google's free count for this kind of call is 1,000) and 10 a day for one account. Google's terms on keeping Places content (a place ID may be stored; anything else may only be cached for a short while): the function asks Google for three fields only (the place's ID, its name and its opening hours; no rating, type, address or pin), never stores the name, and the cache keeps just the place ID and the hour windows worked out from the listing, for 23 hours. The table refuses any row with more than 24 hours to live, and expired rows are deleted on every request and hourly (`deepvision_purge_place_cache`). The app keeps an answer in memory for the session, never on disk. Still open: Google also asks for attribution where its content is shown. Lore shows none of it (it only weighs the hours in the guess), so confirm that reading with the Google Maps Platform terms before this ships.
- Deepvision V4: a night now starts at 2 PM in Add past nights, so it reads afternoon plans and photos as well as evening ones. The morning draft reads last night's photos from 2 PM too (Ben's call, Dec 23), and keeps the afternoon's only when the night went on past 6 PM; its calendar plans still start at 6 PM. Same data, same handling, so nothing new to declare. The calendar permission text and `docs/privacy-policy.md` say "afternoon and evening plans", so update the published page before this ships.
- Consultant audit: the table now also names Want to try coordinates, "Who with?" names, bio, taste tags, follows, blocks and reports. All of them fall in categories that were already declared, so `PrivacyInfo.xcprivacy` doesn't change. No analytics or ad SDKs: the app has no third-party Swift packages.

**Checked again Dec 17 for Lists v2 (#314). No new data types:**
- 1.1 venue pages and "Loved this week" (supabase/migrations/20261228121000_venue_pages.sql): no new data type. `venues` holds a business's own details and photos, nothing about the people who use Lore. "Loved this week", "Goes well with" and a venue's rounded monthly total are counted from nights already declared (Other User Content), through the same opt-out as the other Explore layers. New use: a rounded total may be told to a venue, by hand. `docs/privacy-policy.md` says so now, so update the published page before this ships.
- #314 lists you make: `lists` (the list's name) and `list_items` (a place's name, optional place id and coordinates, or a saved night's id). Owner-only RLS, never shown to anyone else, deleted with the list or the account (`on delete cascade`). List names and saved places and nights are Other User Content, and saved places' coordinates are Precise Location. Both are already declared, so `PrivacyInfo.xcprivacy` doesn't change. `docs/privacy-policy.md` changed, and the published page is updated in #336.

**Checked again Dec 19 for Hall of Fame and reactions (PR "Hall of Fame (the orb), Good company, Top 10 chip"). New data types, both in a category already declared:**
- `nights.hall_of_fame_at`: when you put your own night in your Hall of Fame. Readable only by people who can read the night (row level security on nights), owner-only to set, deleted with the night or the account. Other User Content, already declared.
- `night_likes.kind`: which star a reaction is (shooting_star, north_star, planet, eclipse, supernova, or legendary, there and next from 1.0). Every like from before is a supernova. Other User Content, already declared.
- So `PrivacyInfo.xcprivacy` doesn't change. `docs/privacy-policy.md` changed: update the published page before this ships (needs the migration applied first).
**Checked Dec 19 for the invite loop (Who was there? suggestions, the night as the invite, asks, Story share). New data type: "asked to be added to a night" requests.**
- `night_asks` (who asked, which night, when, where the link was shared, the owner's answer) and `night_share_links` (a random share token per night and kind of share). Both are **Other User Content**, already declared; RLS on with no direct grants, only the owner sees an ask (7 days), deleted with the night or either account. `PrivacyInfo.xcprivacy` doesn't change. `docs/privacy-policy.md` changed, so update the published page before this ships.
- "Add to your story" hands the card image and two colours to Instagram on the phone (the pasteboard); nothing is sent to Meta by Lore. It stays hidden until a Meta app ID is set (`LoreMetaAppID`).
**Checked Dec 20 for the week's rhythm. New data type: plan joins:**
- `night_plans` (a plan's title, start time, place names and a server-made link code, kept 3 days) and `plan_joins` (who joined a plan, and when), in supabase/migrations/20261220120100_plan_joins.sql. 20261222120000_plan_expiry_cleanup.sql deletes a plan and its joins once the 3 days are up (hourly with pg_cron, and whenever anyone makes, opens or lists plans). Owner-only plans; a join is seen only by its plan's owner and the person who joined, and only people the owner follows can join (`join_plan`). Both are Other User Content, already declared under Data Linked to You, so the label's categories and `PrivacyInfo.xcprivacy` don't change. The table above names them. `LaunchFlags.weekRhythm` is on in Release now, so before a Release build ships both migrations must be applied to the live Supabase project (until they are, plans go out as text with no link) and the published privacy page must name them too. Saved-place dots and the feed's "seen" nights (which, on what day, and how many comments, reactions and photos each had) stay on the phone and aren't collected.
- The Maps share extension (LoreShare) keeps and sends nothing: it only opens Lore with the link. Its `PrivacyInfo.xcprivacy` declares no collected data and one required-reason API (`UserDefaults`, `CA92.1`), because LoreCore is linked into it.
**Checked Dec 28 for nights people can join (1.1). New data type: a plan's look, stop times and stop places, and that someone was taken off:**
- `night_plans` also keeps a look, each stop's time, kind, neighborhood and map spot, whether the link is open to whoever has it, a host's name, and who the owner took off; `plan_joins` keeps whether the person said yes on the invite (supabase/migrations/20261228123000_nights_people_can_join.sql, not applied). A plan now lives until 2 days after it starts when that's later than 3 days. All of it is Other User Content, already declared under Data Linked to You, so the label's categories and `PrivacyInfo.xcprivacy` don't change. What changes is who sees it: the web page (docs/web/plan.html) shows a plan to anyone with its link, and people who open it in Lore see who's in. A hosted plan's total goes to the place from 10 people on, never a name. `docs/privacy-policy.md` changed: publish it before the migration is applied, because 1.0.1's plans for later days live longer from then on too.
**Checked Dec 28 for when a night ended (1.1). New data type: when you left a night's last place:**
- `stops.left_minutes`, in supabase/migrations/20261229125000_stop_left_minutes.sql, not applied. Read with the stop by the same people as its start time, never on a night's public link; on a friend's home only by those who were there. Suggested on the phone from the last photo, a visit or the calendar event's end, and saved only with a night the person keeps. Other User Content, already declared, so `PrivacyInfo.xcprivacy` doesn't change. `docs/privacy-policy.md` changed, so update the published page before this ships.
**Checked Dec 28 for the ambassador seal (after 1.0.1). New data type: that an account is a Lore ambassador:**
- `lore_private.ambassadors` (that Noah or Ben gave an account the seal, when, and when its owner saw the welcome), in supabase/migrations/20261229120000_ambassador_seal.sql, not applied. Written only by the service role, except when the welcome was seen. Deleted with the account. It is Other User Content, already declared under Data Linked to You, so `PrivacyInfo.xcprivacy` doesn't change. `docs/privacy-policy.md` changed, so update the published page before this ships.
**Checked again Dec 20 for the App Clip (LoreClip, docs/app-clip.md). New data type: a clip take:**
- `clip_takes` (a gut, Loved / Fine / Meh, and a favorite stop, per person per night) is Other User Content, already declared. Sign in with Apple gives the name and email Apple shares: Name and Email Address, already declared. The App Clip shares the app's App Privacy answers. `LoreClip/PrivacyInfo.xcprivacy` declares the four types the clip collects and its one required-reason API (`UserDefaults`, `CA92.1`). `docs/privacy-policy.md` changed, so update the published page before the clip ships.
**Checked Dec 28 for the Home Screen widget (LoreWidget, 1.1). Nothing new is collected:**
- The app writes `home-widget.json` into the App Group on the phone (up to ten Loved nights' names, dates, places' names and a drawing of their shape, and open plans); the widget only reads it. Nothing leaves the phone, so the label doesn't change. `LoreWidget/PrivacyInfo.xcprivacy` declares no collected data and `UserDefaults` (`CA92.1`), because LoreCore is linked into it. `docs/privacy-policy.md` changed, so update the published page before 1.1 ships.
**Checked Dec 28 for opening Lore offline (1.1). Nothing new is collected:**
- The app keeps its last library, feed page, friends' nights, lists, profile and viewed photos on the phone (`Application Support/SavedCopies`, `Caches/LorePhotos`), per account, protected until first unlock and out of backups. Nothing new leaves the phone, so the label doesn't change, and no new required-reason API is used (the photo cache keeps its own list of when each was seen, not file dates). `docs/privacy-policy.md` changed, so update the published page before 1.1 ships.
- `supabase/migrations/20261228201000_numbers_and_homes.sql` (not applied): `users.findable_by_number`, the switch for being found by number, and a count of the contact numbers an account checked each day, now kept 7 days instead of 1. A switch and a count, no number: the label and `PrivacyInfo.xcprivacy` don't change. The phone also keeps which contacts are on Lore for two days, without their numbers. `docs/privacy-policy.md` changed: publish it when the migration is applied, before the update ships.

**Privacy manifest:** `LoreApp/PrivacyInfo.xcprivacy` declares no tracking, the collected types above, and the two required-reason APIs the app uses: `UserDefaults` (reason `CA92.1`) and system boot time (`ProcessInfo.systemUptime`, reason `35F9.1`: time between two events in the app). Apple rejects uploads that use required-reason APIs without it; `PrivacyManifestTests` (LoreCore) checks each target's code against its manifest.

## Review-readiness checklist (Apple commonly checks)
- [ ] Public Privacy Policy URL live (loreapplication.github.io/Lore/privacy.html). It is behind this repo: see "Flags" above.
- [x] In-app **account deletion**: Profile → Settings (gear) → Delete account (`DeleteAccountView`, `delete_my_account`).
- [x] **Report & block** (#37): the ••• menu on a friend's night (Feed, and the map's night sheet) has Report night and Block; the ••• on a person in Find Friends has Report account and Block. Unblock in Profile → Settings → Blocked people. Reports land in `public.reports`. (Corrected Dec 9: this line used to say comments could be reported and people could be blocked from profiles. Neither is in the app.)
- [x] **Two more gaps closed (Dec 23).** A friend's night open on Explore and "Noah added you to a night" had no •••. Both have Report night and Block now.
- [x] **Reporting gaps closed (Dec 20, `claude/report-block`).** A comment has Report comment and Block in its ••• and on a long press anywhere on the row (`moderationContextMenu` in `NightSocial`). A friend's or anyone else's profile has Report account and Block in the ••• at the top right (`FriendProfileView`). A block takes that person's comments off the open thread at once, and the profile switches to "You blocked @name." No server change: `public.reports` already takes `comment` and `user` targets.
- [x] **Terms agreed at signup** (guideline 1.2): the signup screen links the Terms and Privacy Policy and states there's no tolerance for objectionable content or abusive users.
- [x] Clear permission usage strings: contacts, calendar (read, for Add past nights), location (when-in-use + always), photos (read) and photos (add, for Save Image on share cards). No `location` background mode: visit detection (CLVisit) wakes the app without it, so declaring it would invite a rejection for unused continuous background location.
- [x] Privacy manifest (`PrivacyInfo.xcprivacy`) in the app target.
- [x] App icon: 1024×1024 PNG, no transparency (#44).
- [x] Export compliance: `ITSAppUsesNonExemptEncryption = NO` in Info.plist (HTTPS only), so App Store Connect won't ask on every upload.
- [ ] Demo account for the reviewer. Noah creates it and puts the login in App Review → Sign-in information. Sign-up is open (20261220050000_open_signup.sql), so it needs no invite code: sign up in the app like anyone else. Have it follow two or three accounts that have nights, so the feed, a friend's profile and tagging all have content. Give it at least 10 ranked nights of its own from this year: scores and Year in review, both in the description, stay hidden until then.
- [x] **Decide: "Always" location.** Decided (BB-25, Ben): ask for Always. Visits only arrive in the background with Always. Sign-up doesn't ask for location; iOS asks for While Using the first time someone searches for a place (Noah, Dec 30 2026). After a saved night at least a day later, once ever, one page explains Always and motion together, whose only button, Continue, opens iOS's two prompts one after the other; later, a small row on a night Lore couldn't fill in. Logic and tests: `PermissionNudgeRule` in LoreCore, `PermissionNudgeTests`.
- [ ] **Still live as of Dec 23, evening:** support page (gh-pages `index.html`, not in this repo's `main`) says "open Profile and tap Delete account under Log out". The real path is Profile → gear (Settings) → Delete account. Fixed on gh-pages in PR `claude/pages-launch` (also fixes the same path on `privacy.html`); tick once it's merged.
- [x] **Open sign-up** (`20261220050000_open_signup.sql`): applied, says Ben (Dec 22). The support page's "Joining Lore" still says invite-only; see the item above.
- [ ] Screenshots: the seven in "Screenshots" below.
- [ ] Age rating questionnaire: answers below, then choose 18+.
- [ ] Reports are read within 24 hours, as the Terms promise. The alert that tells you one is waiting has to be turned on: [report-block.md](report-block.md#get-told-when-a-report-arrives). Until then someone checks `public.reports` daily.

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

**Expected result: 13+** from the content answers. **Then choose 18+**: the Terms and sign-up both require it. The form should offer a higher rating than the calculated one; confirm that on the screen. If App Store Connect shows something higher, check the Alcohol and Dating answers first.

## Screenshots
**Nobody has to take these by hand.** Two ways, both with made-up nights and no real people:
- GitHub → Actions → Screenshots → Run workflow, with device `iPhone 17 Pro Max` and the seven names below in `screens`. Download the `screenshots` artifact and use the `large` folder.
- On a Mac, with a Debug simulator build: `scripts/store-screenshots.sh <LoreApp.app>`. It takes exactly these, checks the size and saves JPEGs (App Store Connect refuses transparency).

6.9-inch, **1320 x 2868**, dark, portrait. Up to 10 allowed. iPad isn't needed (iPhone-only). Apple's page says a size with no pictures of its own may borrow from another, so if App Store Connect asks for the medium size too (1206 x 2622), run the script's list again with `iPhone 17 Pro`.

| # | Harness screen | Caption |
|---|---|---|
| 1 | `night-page-sky-dark` | One of you builds the night. Everyone adds their side. |
| 2 | `lognight-stops-dark` | Add each stop, with the photos you took there. |
| 3 | `lognight-faceoff-dark` | No stars. Which was better? |
| 4 | `lognight-reveal-dark` | See where the night lands. |
| 5 | `explore-friends-dark` | See where your friends have been going. |
| 6 | `nav-orbit-you-dark` | Your nights, all in one place. |
| 7 | `lognight-end-dark` | Every place ranked, and who was there. |

App Store Connect has no caption field: captions have to be drawn above the picture. Plain screens are fine to submit with. Look at all seven before uploading. #5 and, since 1.1, #6 (the night cards) need the network for their maps.

**Checked in the code for 1.1 (Jan 2), not looked at:** all seven names still exist. #2 is now the first of the three screens, "Where did you go?", with the night sky over the stops and their photos, so its caption still holds. #6 is the profile's nights, whose cards have the bigger photo and a map.

## What's New in This Version, 1.1 (541 characters)
Paste into App Store Connect → 1.1 → What's New in This Version. Nothing in it waits on a database file. The first paragraph is only true with `LaunchFlags.nightInSteps` and `nightSkyBuilds` on.

```
Adding a night is now three quick questions: where you went, who was there and what to call it. Every place you add lights up as a star.

• Night cards have a bigger photo, a map of the route, and the rest of the photos a swipe away.
• Say who was at which place.
• Comments look like a conversation.
• React to a friend's night and your star joins its sky.
• Past nights get up to five face-offs, so they rank better.
• Add a night with no signal. It saves when you're back.
• A Home Screen widget.
• Swipe down to close a night or a photo.
```

## Reviewer notes (paste into App Review → Notes)
3688/4000 with the App Clip, 3447/4000 without. Written for 1.1. **Every path was read in the code on Jan 2, 2027. Nobody has tapped through them in a 1.1 build yet**: do it once on the demo account, signed out first, before submitting.

```
Lore is an iPhone app for logging nights out with friends. One person adds each stop of a night and ranks it; friends tagged on it add their side. Sign-up is open, 18+, no invite code. The demo account in Sign-in Information follows accounts with nights and has nights of its own.

FIRST SIGN-IN: after a short intro tap Let's go, then Log in, top right. The demo account has nights, so it opens on the feed with no setup. From January 1 to 7 the feed may ask about New Year's Eve; X closes that.

NEW ACCOUNT: name and username, then Apple or email. Lore offers to find one past night in recent photos; with none, it asks about last night, then offers to find friends from contacts. A page before an iOS prompt has one button, Continue, and everything works after Don't Allow.

SUGGESTED PATH: 1) Tap +. Search a bar, add a second, Next. Pick who was there, or Just me. Name the night; Rank it asks for a name if it's blank. 2) A gut take per stop, then "Which was better?". Each place shows where it landed for about 2 seconds, then goes on by itself. 3) The last page has every rank: tap Done. 4) Feed: open a friend's night and its comments. 5) Explore: open a night > Try this night makes a plan to send. Scores and Year in review show from 10 nights.

PERMISSIONS (all optional)
- Photos: to find past nights, read on the phone; Apple Maps names the spots. Signs, scenes and whether a photo has two or more faces (only to word "Who was there?") are read on the phone with Apple Vision. No face recognition; nothing about faces is kept or sent. A photo uploads only if the person adds it.
- Contacts: to find friends. Sign-up sends SHA-256 hashes of numbers; later checks send numbers. Neither is stored. Adding a contact who isn't on Lore to a night keeps the name and a keyed hash of the number.
- Location: While Using, the first time you search for a place. Once, after a saved night at least a day later, a page explains Always and Motion, then iOS asks. Always notices places you stop (visit detection, no route, no background mode) to draft the night by morning. Each stop, rounded to about 11 m, is compared with places on our server; that check isn't stored. If the person keeps the night, the confirmed place and rounded spot are stored to improve guesses.
- Motion: tells a stop from the ride there. On the phone only.
- Calendar: asked only in Settings > Add past nights. On the phone only.
- Notifications: asked the first time Lore is opened on a later evening, or after adding friends to a night.
Explore and the feed send the usual area, rounded to about 1 km. Google Places gets a place's name and pin for opening hours, nothing about the person.

SAFETY
- 18+: sign-up asks Apple's Declared Age Range, or asks the person to confirm. Under 18 can't join.
- Report and Block: ••• on a friend's night, on a comment (or press and hold it), and at the top right of a profile. Slurs are refused in comments, names and bios. Reports are reviewed within 24 hours.
- Settings (Profile > gear): Blocked people, "People with my number can find me", Send feedback.
- Delete account: Settings, last row > Delete my account > Delete forever. With Sign in with Apple, Apple's sheet comes first so we can revoke the token.

SHARE EXTENSION: share a place from Apple Maps or Google Maps to Lore; it opens on "Save to Want to try".

WIDGET: a night you loved, or a plan the day before and the day of.

APP CLIP: a friend's night link opens the night with no install (use the link in App Clip URLs). Tap the button on it, then Continue with Apple: this makes a Lore account, 18+. All of it is in the app too, where the account can be deleted.

There are no purchases, ads or tracking.
```

**Not seen working on a phone, so check these first:** the demo account going straight to the feed on a phone that has never had Lore, iOS's location prompt in the place search, the page about Always a day later, the widget, and the share extension. A night link opens the App Clip only with the link that is in App Clip URLs.

**If the App Clip is left out**, delete the APP CLIP paragraph. If Sign in with Apple is left out too, also delete the last sentence of the Delete account line.

The demo login goes in App Review → Sign-in information, never in this file.

## Review risks, most likely first

| # | Risk | Guideline | What the code does | Smallest fix | Before Friday? |
|---|---|---|---|---|---|
| 1 | **The App Clip and Sign in with Apple aren't set up in time** | 2.1 | The code is done. It needs Apple's App IDs, group and key, Supabase's Apple provider, `clip-night` and `apple-revoke`. A Continue with Apple button that fails is a rejection | The go/no-go in [archived launch-friday.md](https://github.com/LoreApplication/Lore/blob/125d373d694b4bd0abec5bf21c7b27213853eb01/docs/launch-friday.md), 8 PM December 24. If it's no, leave them out (below) | **Yes** |
| 2 | **Deleting an Apple account** | 5.1.1(v) | Apple is asked for a fresh code, `apple-revoke` revokes, then the account goes. If Apple can't be told, the person can still delete and is told how to finish in iOS Settings | Deploy the function with its three secrets and delete one real Apple account | **Yes** |
| 3 | **The live support page contradicts the app** | 1.5, 2.1 | It says Lore is invite-only and points to the wrong place for Delete account. Fixed on `claude/pages-launch`, never published | Publish `index.html` from that branch | **Yes** |
| 4 | **Asks before iOS's prompts** | 5.1.1(iv) | Every button of ours right before an iOS permission prompt says "Continue", with what is asked and why above it. No setup screen that explains a permission can be skipped before the prompt. A test holds the words. **1.1 (Dec 31):** sign-up's photos and friends pages follow the same rule: one button, Continue, and a no goes on without it | Done. Tap through on a build | Done |
| 5 | **"Select all" and "Invite all" on people from contacts** | 5.1.2(v) | Apple: no Select All when contacting people from Contacts. Setup's button is now "Follow all" and only follows accounts. "Invite all" is gone: invites go one person at a time | Done | Done |
| 6 | **A filter for what people post** | 1.2 | There was none. **Added on this branch:** `PostFilter` refuses slurs in comments, usernames, names and bios. Night names and photos aren't filtered; Report, Block and the 24-hour promise cover them | Done. Someone must read `public.reports` every day | Done |
| 7 | **Missing server parts** | 2.1 | Three migrations on #399 aren't applied. Without them some features are quiet | Apply them before the reviewer opens the app | Yes |
| 7b | **The password reset page isn't on the site** | 2.1 | "Forgot password?" emails a link to `reset-password.html`, which no `gh-pages` branch has. When iOS doesn't open Lore from the email, the person gets a 404 | Copy `docs/password-reset-site/reset-password.html` to `gh-pages`, then reset a password on a phone ([password-reset.md](password-reset.md)) | **Yes** |
| 7c | **The plan page says invite-only** | 2.1, 2.3 | `plan.html` on `gh-pages` still reads "Lore is invite-only, so ask your friend for their invite code too". The reviewer reaches it by sending a plan | Replace that sentence with "Anyone can join." | **Yes** |
| 8 | **Share extension opens the app** | 4.4, 2.5.1 | It finds `UIApplication` up the responder chain, because Apple gives share extensions no call for this. Public API, unusual use | Keep it. If rejected, remove the extension; pasting a Maps link in Lore still works | No |
| 9 | **Permission text** | 5.1.1(ii) | Location left out Explore and noticing stops; Calendar left out the photo reminder. **Fixed on this branch**, and since Dec 23 Always says it works while Lore is closed, and Photos says videos and what they show | Done | Done |
| 10 | **Always location** | 2.5.4, 5.1.1 | Visit detection only, no background mode. Asked once, on a page after a saved night, with Motion & Fitness. The page's only button is Continue, and it says no is fine (5.1.1(iv)) | Explained in the notes | No |
| 11 | **Age** | 2.3.6 | 18+ at sign-up, but the questionnaire alone gives 13+ | Choose 18+ in App Store Connect | Yes |
| 12 | **Alcohol** | 1.4.3 | Bars and bar crawls, nothing that pushes drinking | Keep it out of captions | No |

**Not checked:** state app store age laws (Texas, Utah and others). Ask Apple or a lawyer if in doubt.

### Without the App Clip
**The fallback, if the 8 PM go/no-go is a no.** What it costs: a night's link opens the web page instead of the clip. The page shows the night and leads to the App Store, and the link still opens the app for people who have it.

**Leave out the clip only**, when Continue with Apple works in the app but the clip doesn't:
1. `project.pbxproj`, LoreApp target: take `Embed App Clips` out of its build phases and the LoreClip `PBXTargetDependency` out of its dependencies.
2. `LoreApp.entitlements`: remove `com.apple.developer.associated-appclip-app-identifiers` and the `appclips:` domain.
3. `.github/workflows/swift.yml`: remove the `LoreApp.app/AppClips/LoreClip.app` check. `screenshots.yml` builds the clip through the app, so skip its clip step.
4. Delete the APP CLIP paragraph from the review notes.

**Leave out both**, when Continue with Apple doesn't work: do the four above, then remove `if appleSignUp == nil { appleButton }` from `LoginView` and `com.apple.developer.applesignin` and the App Group from `LoreApp.entitlements` (and the app's line in `AppClipPackagingTests`). Email sign-in is unchanged. The rest can stay: nothing reaches it.

Either way the clip can come in 1.1. Once a version with the clip is out, every later one has to carry it.

## Sources
- App Review Guidelines: https://developer.apple.com/app-store/review/guidelines/
- Human Interface Guidelines, Privacy (screens before an iOS prompt): https://developer.apple.com/design/human-interface-guidelines/privacy
- Offering account deletion in your app: https://developer.apple.com/support/offering-account-deletion-in-your-app/
- TN3194, account deletion and revoking Sign in with Apple tokens: https://developer.apple.com/documentation/technotes/tn3194-handling-account-deletions-and-revoking-tokens-for-sign-in-with-apple
- App Store Connect Help, Overview of App Clips (required experience, review URLs): https://developer.apple.com/help/app-store-connect/offer-app-clip-experiences/overview-of-app-clips
- App Store Connect Help, App information (name and subtitle are 30 characters each): https://developer.apple.com/help/app-store-connect/reference/app-information/app-information
- App Store Connect Help, Platform version information (promotional text 170, description 4000, keywords 100 bytes, no other app names): https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information
- App Store Connect Help, Screenshot specifications: https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications
- App Store Connect Help, Age ratings: https://developer.apple.com/help/app-store-connect/reference/age-ratings
- Apple Developer News, "Updated age ratings in App Store Connect" (2025): https://developer.apple.com/news/?id=ks775ehf
