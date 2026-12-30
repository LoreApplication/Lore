# Push notifications

Lore notifies you when someone follows you, when you are tagged in a night, when someone on a night you were on ranks it, and when a night's verdict is waiting on you. A push goes out only when there's something for you to do, plus "followed you". A friend logging a night, the nightly "added to" digest, and On this day stay in the app. Settings has no On this day switch: Lore no longer sends that notification, and the "A year ago tonight" page and the On this day feed card are still in the app.

**Status (Dec 9, 2026):** everything is built and on `main`, except the two things that need Noah: the Apple key and the secrets. Specifically:
- `device_tokens`, `register_device_token`, `push_targets_for_night` and `push_targets_for_tag` are applied.
- `push-notify` is deployed (v1, JWT verification off), and it refuses every call until the secrets exist.
- The app registers tokens and handles taps.
- The webhook triggers are written in `supabase/migrations/20261210210002_push_webhooks.sql` but not applied yet (Ben applies migrations).

## How it works

1. **The app asks, in context.** A card in the feed (and in Find Friends once you follow someone) offers notifications. iOS's prompt appears only when its button is tapped. Nothing is asked at launch.
2. **The app registers.** Once allowed, iOS gives the app a device token, and the app stores it with `register_device_token` along with the Apple environment it belongs to:
   - `sandbox`: Xcode builds and the Simulator.
   - `production`: TestFlight, App Store and ad hoc builds. It's read from the build's provisioning profile in `PushManager.apnsEnvironment`.
3. **The database calls the function.** Triggers on `INSERT` into `nights`, `night_tags`, `follows`, `follow_requests` and `rank_takes` call `push-notify` through `pg_net`. They send only the new row's id (or the follow pair), plus the `x-push-secret` header, which they read from Vault.
4. **The function asks the database who to notify** (`push_targets_for_tag` / `push_targets_for_follow` / `push_targets_for_follow_request` / `push_targets_for_rank_take` / `push_targets_for_verdict_nudge`), then sends through APNs to the right host for each token's environment. `push_targets_for_night` and `push_targets_for_shared_night_digest` stay callable and return no devices (`20261229180000_only_push_when_something_to_do.sql`).
5. **Tapping a notification** opens that night over the Feed tab, or the person who followed you. A night that's gone or private says so and stays on the Feed (`PushedNight`). The payload carries `type` (`night_tag` / `rank_take` / `verdict_nudge`) and `night_id`, or `type` (`follow` / `follow_request`) and `actor_id`, which `PushRoute` reads.

| Event | Who is notified | What they see |
|---|---|---|
| A night is logged | Nobody. The night shows in the feed. | — |
| Someone is tagged | The tagged person, if they can open the night, whether or not they follow the tagger. Once per person per night. The name is the night's creator. The night title is included only when the recipient follows the creator. | **maya tagged you in a night** / WV Holiday Bar Crawl, or the title left off |
| Someone on a shared night ranks it | Someone on that night who has not ranked it, once, and only when another participant ranks a public copy. An Only me ranking sends nothing. A private ranker is named only to people who follow them. Someone who already ranked it gets no rank push. The creator ranking their own night sends no rank push. The title follows the same rule as a tag push. | **sam gave their take, what's yours?** |
| Someone follows you | The person who was followed | **maya followed you** |
| Someone asks to follow a private account | The private account | **maya asked to follow you** |
| A report is filed (once turned on) | Only the accounts you choose, never anyone else | **Lore** / A report is waiting. [How to turn it on](report-block.md#get-told-when-a-report-arrives) |

Rules (they live in the SQL functions, so a forged call can't invent a notification):
- **Who a push is about.** A tag push goes to the tagged person when they can open the night, even if they do not follow the tagger. On a private account, a tagged person who does not follow the owner cannot open the night, and gets no tag push. Night visibility is unchanged. A friend logging a night sends no push.
- **No stranger's title on the lock screen.** Anyone can be tagged. If the recipient does not follow the night's creator, the tag push and the rank push leave the night title off. The creator still sees their own title. A follower of the creator sees it too.
- **Requests already waiting.** Applying the follow migration records each waiting follow request as already told, and sends nothing. Going public later does not turn those requests into a burst of "followed you" pushes.
- **One ask.** The rank push asks someone who has not ranked the night. The manual verdict nudge skips anyone that rank push already asked, so the same person is not asked twice. The nudge is still there for someone the rank push did not ask.
- **One push for a rank.** Someone on the shared night who has not ranked it gets the ask. Someone who already ranked it gets no rank push. The creator ranking their own night sends no rank push: logging already ranks it, and tagged people already get the tag push. A later rank by the creator is the same night they were told about, so it stays quiet too. The ranker's own copy has to be public and still ranked when the push is sent, so an Only me ranking is not announced. A private ranker is named only to people who follow them, and someone skipped for that is not logged, so following later can still get the push. Activity's take row is separate: it tells only the night's owner, from `clip_takes`, and it does not depend on whether the owner has ranked.
- **Never about yourself.** The owner is excluded from their own night, and nobody gets a notification for tagging themselves.
- **Friend-night pushes are off.** Logging a night writes no `night_push_log` row and sends nothing. The old hourly and daily caps stay in `algo_params` for an undo.
- **Blocks:**
  - Blocking removes follows in both directions (the `blocks_remove_follows` trigger), so a blocked person stops getting night notifications.
  - `blocks_no_follow` stops them re-following.
  - `blocks_no_tag` stops tags across a block, so no tag notification can happen.
- **No duplicates.**
  - Several tags of the same person on one night (night plus stops) send one notification.
  - `apns-collapse-id` = `night-<id>`, so if two do arrive for one night, the second replaces the first.
- **One retry.** When Apple answers 429 or 5xx it took nothing, so `push-notify` waits 2 seconds and tries those devices once more. A timeout isn't retried: that push may have arrived.
- **The nightly digest is off.** Photos, lines and stops others add show in Activity. `push_targets_for_shared_night_digest` returns no rows, so the old skip (filter after the top night was picked) and naming a private contributor cannot happen. The 23:00 UTC job and the settle job can stay: they call `push-notify`, which sends nothing.
- **What's in the payload:** the actor's username and, when the recipient may see it, the night's title (clipped to 140 characters). A tag or rank push leaves the title off when the recipient does not follow the night's creator. Nothing else: no places, phone numbers, emails or photos.
- **Dead tokens:** when Apple answers `410 Unregistered`, the token is deleted (unless the same phone registered again since).
- **Logging out:** deletes this device's token and calls `unregisterForRemoteNotifications`.

## What Noah needs to do

These steps only work once the paid Apple Developer membership is active. Do them in order. 🟥 marks your steps.

### 🟥 1. Apple: enable Push and make the key

At [developer.apple.com/account](https://developer.apple.com/account) → Certificates, Identifiers & Profiles:

1. **Identifiers** → `com.noahbutler.LoreApp` → tick **Push Notifications** → Save. (Xcode may do this itself the first time it signs with the capability.)
2. **Keys** → **+** → name it `Lore APNs` → tick **Apple Push Notifications service (APNs)**. If asked, choose **Sandbox & Production** and **Team Scoped (All Topics)**. Then Continue → Register.
3. **Download** `AuthKey_XXXXXXXXXX.p8`. Apple lets you download it **once**. Keep it safe and never put it in the repo (`*.p8` is git-ignored).
4. Note the **Key ID** (10 characters, also in the file name) and your **Team ID** (Membership details page).

### 🟥 2. Xcode: make sure the team matches

`project.pbxproj` has `DEVELOPMENT_TEAM = 84B3JYWRP9`. In Xcode → target **LoreApp** → **Signing & Capabilities**, pick your paid team. If its ID isn't `84B3JYWRP9`, Xcode updates the project, so commit that change. **Push Notifications** should be listed. It comes from `LoreApp/LoreApp.entitlements` (`aps-environment` = development; App Store and TestFlight exports switch it to production automatically).

### 🟥 3. Supabase: the function's secrets

Dashboard → Edge Functions → Secrets. The names must be exactly these (they're what `supabase/functions/push-notify/index.ts` reads):

| Name | Value |
|---|---|
| `PUSH_WEBHOOK_SECRET` | A long random string you make up, 32+ characters. You paste the same value again in step 4. |
| `APNS_KEY_ID` | The Key ID from step 1. |
| `APNS_TEAM_ID` | The Team ID from step 1. |
| `APNS_PRIVATE_KEY` | The whole `.p8` file, including the `-----BEGIN PRIVATE KEY-----` and `-----END PRIVATE KEY-----` lines. |
| `APNS_BUNDLE_ID` | Optional. Leave it unset; it defaults to `com.noahbutler.LoreApp`. |

No redeploy is needed after adding secrets. The function reads them on each call.

### 🟥 4. Supabase: the same webhook secret in Vault

The database triggers read the header value from Vault, so the secret never sits in a migration or a trigger definition. In the SQL editor, run this with **the same value** as `PUSH_WEBHOOK_SECRET`:

```sql
select vault.create_secret('PASTE-THE-SAME-LONG-RANDOM-STRING', 'push_webhook_secret',
                           'x-push-secret header for push-notify');
```

(Or use Project Settings → Vault → Add new secret, with name `push_webhook_secret`.) To change it later, update both this Vault secret and the Edge Function secret.

### 5. Ben: apply the webhook migration

Apply `supabase/migrations/20261210210002_push_webhooks.sql`. It:
- enables `pg_net` (not enabled on this project yet);
- adds `lore_private.push_notify_webhook()`;
- adds two `AFTER INSERT` triggers (`push_nights`, `push_night_tags`). `20261215171341_leave_delete_night.sql` recreates the second one so that rejoining a night you left doesn't send you a push. Run that file again if you ever run this one again.

It's safe before step 4: without the Vault secret, the triggers do nothing. **Don't** also create dashboard Database Webhooks, or every notification arrives twice.

### 🟥 6. Check it end to end

1. **Get a token stored.**
   - **From Xcode:** run the app on a real iPhone, log in, open Settings in Lore, tap **Notifications** (Continue) and allow. `device_tokens` gets a row with your user id and `environment` = `sandbox`.
   - **From TestFlight:** the row says `production`.
2. **Send a test notification.** In the SQL editor (this keeps the secret out of your shell history):

   ```sql
   select net.http_post(
     url := 'https://uuvmkntzriiwnrqbjdtg.supabase.co/functions/v1/push-notify',
     body := jsonb_build_object('type', 'TEST', 'user_id', 'YOUR-USER-UUID'),
     headers := jsonb_build_object('content-type', 'application/json',
       'x-push-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'push_webhook_secret')));
   -- a few seconds later:
   select status_code, content from net._http_response order by created desc limit 1;
   ```

   A working setup answers `{"devices":1,"sent":1,"failed":{},"removed":0}`, and the phone shows "Lore: Notifications are working."

| Answer | Meaning |
|---|---|
| `{"error":"Unauthorized"}` | The Vault value doesn't match `PUSH_WEBHOOK_SECRET`, or the secret is shorter than 16 characters or not set. |
| `"devices":0` | No token stored for that user. Redo item 1 (Get a token stored). |
| `"403 InvalidProviderToken"` | The Key ID, Team ID and private key don't belong together. |
| `"400 BadDeviceToken"` | The token's environment doesn't match the build, or the key was limited to one environment. |
| `"400 DeviceTokenNotForTopic"` | The bundle id isn't `com.noahbutler.LoreApp`. Set `APNS_BUNDLE_ID`. |
| `"0 Timeout"` / `"0 NetworkError"` | The function couldn't reach Apple at all. |
| `{"error":"user_id must be a user's uuid"}` (400) | The TEST call's `user_id` isn't a uuid. |
| `{"error":"…"}` | A secret is missing, or the `.p8` didn't paste in whole. The text says which. |

3. **For real:** with two accounts where B follows A and B has notifications on, A logs a night. B gets no "logged a night" push; the night shows in the feed. Then A tags B, and B gets "A tagged you in a night". The function's Logs tab shows one line per event.

## "Out last night?" reminder (local, no server)

Besides pushes, the app sets one local notification itself (`LastNightReminderScheduler` in `LoreApp/PushNotifications.swift`; timing in `Packages/LoreCore/Sources/LoreCore/LastNightReminder.swift`). It works alongside the morning debrief (the night's draft from visits and photos), not instead of it.

- **When it's set:** Lore goes to the background between 6 PM and 7 AM local time (the night ends at 7 AM, `nightAfterMidnightEndHour`, the same rule as night dates and timelines). It fires at 11:00 the next morning (or that same morning, after midnight), or at 13:00 when Lore went to the background between 4 and 7 AM, so a late one isn't woken up: **Out last night?** / Log it while it's fresh.
- **One at a time:** it always uses the identifier `lore.lastNightReminder`, so leaving the app again replaces it.
- **When it's dropped:** that night is logged (a night logged before 7 AM and dated that day counts as the evening before, the same after-midnight rule as timelines, so it never stands in for the next night); Lore is opened after that night is logged; the morning debrief asks about that night; or the person logs out or deletes the account. Just opening Lore the next morning keeps it.
- **Permission:** only set when notifications are already allowed. It never shows the system prompt.
- **With the morning debrief:** one rule decides (`lastNightPrompt` in LoreCore, tests in `LastNightPromptTests`). The reminder is set for every night that isn't logged. The morning debrief now drafts the night itself ("the night writes itself", `NightDraftRules` in LoreCore, tests in `NightDraftTests` and `AutoDraftTests`): from 7 AM to 7 PM the day after, if the phone has something to draft that night from (a visit of 25 minutes or more, or photos taken at one place) and your nights have loaded, opening Lore shows the draft once, and tapping the reminder opens it too. Without that (no location, no photos, or nothing found), tapping it opens the add flow dated to that night. Never two asks for one night: when the debrief shows a night's draft (from the tap or from opening Lore), that night is saved (`lore.lastNightReminder.debriefNight`), its reminder is dropped (pending, or taken out of Notification Center), and the debrief cover doesn't come up for it again. The cover comes up at most once a day (`lastDebriefDate.<user id>`). The debrief can still show a recap of a night that's already logged; that isn't asking to log it.
- **Tapping it** opens the debrief or the add flow, as above (`LastNightReminderScheduler.destination`). The payload is `{"type": "last_night", "night_date": "yyyy-MM-dd"}`, read by `PushRoute`.
- **New Year's Eve** has its own (`refreshNewYears`, rule and words in `NewYearsReminder`, identifier `lore.newYearsReminder`), in place of the ordinary one: set whenever Lore is open in December or on January 1 before it's due, for January 1 at 11:00 (13:00 when Lore was open between 4 and 7 AM). Same payload, and dropped for the same reasons. New Year's Eve gets both: the evening photo nudge can still come on December 31 (Noah, Dec 30, 2026).

## Evening photo nudge (local, no server)

The app's second local notification (`EveningNudgeScheduler` in `LoreApp/PushNotifications.swift`; rules, copy and tests in `Packages/LoreCore/Sources/LoreCore/EveningNudge.swift` and `EveningNudgeTests`). On a night you're likely out it says, once, to grab a photo on your phone's Camera; the morning draft pulls those photos in the next day. There's no Lore camera and no Live Activity (push-to-start is not at launch).

- **Signals, all on the phone:** a timed calendar plan at a place starting 5 to 11 PM today (90 minutes in; only when calendar access was already given, never asked for here); one of your usual nights (3 of the last 4 same weekdays logged; an hour after the median first stop, 7 PM to 11:30 PM); or, with Always location, a visit that began after 9 PM (20 minutes in, skipped if iOS reports it more than an hour late, dropped if you leave first). The earliest wins.
- **Window:** 7 PM to midnight, only for tonight, and only once a night. Not for a night already logged or marked Stayed in.
- **One push a day (`OnePushADay`):** not on a calendar day any other Lore notification went off or is set to; a pending nudge is dropped when a server push arrives while Lore is open. The night's "Out last night?" doesn't also fire the next morning, and a pending one for the same night gives way when the nudge is set.
- **When it's set:** Lore comes forward or goes to the background (that day), or is woken for a visit with Always location. Same identifier `lore.eveningNudge`, so a newer one replaces it. Only when notifications are already allowed.
- **Copy:** no place names. Calendar: "Enjoy your plans tonight"; usual night: "Friday night out?"; location: "Out somewhere good?". The body is always "Take a picture!"; the Settings footer says Lore finds the photos in the morning.
- **Mute:** "Turn off photo nudges" on the notification (category `lore.evening`), or Settings → Privacy and notifications → Photo nudges (`lore.photoNudges.on`, on by default). Log out drops it.
- **Payload:** `{"type": "evening_nudge", "night_date": "yyyy-MM-dd", "trigger": "calendar|usual|location"}`. Tapping it just opens Lore.
- **Known gap:** a server push sent while Lore is closed, after the nudge was set, can't move it. The planned server-side daily cap (`push_log`) closes that; nothing on the server changes in this PR.

## Things to know

- **Wording** lives in `nightAlert` and `tagAlert` in `supabase/functions/push-notify/lib.ts` (tests: `deno test supabase/functions/push-notify/`). Changing it means redeploying the function (`supabase functions deploy push-notify --no-verify-jwt --project-ref uuvmkntzriiwnrqbjdtg`), not the app.
- **Past-night tags.** A tag on a past night stays quiet when the same person already tagged that same friend on another public night in the previous 6 hours, so tagging one friend on a run of past nights sends one push. A night from the last couple of days still pushes the tag. Friend-night pushes are off, so logging a run of past nights sends nothing.
- **No in-app switch.** Use Settings → Lore → Notifications, or log out.
- **Expired sessions** are refreshed by the app (#50), so token uploads no longer fail after an hour.
- **Private accounts** (#43, merged): a follow request pushes the private account once ("asked to follow you"). Accepting it, or going public, does not send a second "followed you" push. Requests that were already waiting when the follow migration runs are recorded the same way, and that backfill sends nothing.

## Copy library (for review)

Added Dec 9 from the Consultant's push library, checked against `supabase/functions/push-notify/index.ts` and `20261210210002_push_webhooks.sql` on `main`. **Nothing here is wired up.** The wording that ships is still the two lines in `notifyNight` / `notifyTag`. Lines are written as **title** / body. Consultant's numbering is kept; numbers missing from it were removed before the audit.

### Rules for any push copy

The card, footer and "maya logged a night" quoted in the first two rules below are from Dec 9, 2026. From 1.1, a friend logging a night sends no push and shows in the feed.

- **The promise.** The in-app card says "Only about people you follow. Nothing else." The Settings footer says "Lore tells you when someone you follow logs a night or tags you in one." A push that isn't about someone the person follows (reminders, recaps, weekend prompts) breaks that promise. Change the card and the footer first, and give those pushes their own switch. There is no in-app switch today, only iOS Settings.
- **Names.** Lore has no first name. Use `{username}`, as typed and lowercase, like today's "maya logged a night". `display_name` is optional and often empty. The Consultant's `{firstName}` is written as `{username}` below.
- **Only real events.** The Consultant's own rule, and the right one: a push can only claim something the database recorded.
- **Length.** The Consultant's 90-character cap (title plus body, after substitution) is a good target for lock screens. Today's body is the night's title, clipped at 140, so it can go past 90. Clipping to fit is a function change.
- **Lock screen.** Today's body shows the night's title. People who want less on the lock screen can use iOS's "Show Previews".

### Exists today

| Trigger | Today's copy | Alternates (Consultant, accurate) | Not used |
|---|---|---|---|
| Someone you follow logs a night (`friend_night`) | Off. The night shows in the feed. | — | |
| The night's creator tags you, or someone tags you on their night (`night_tag`) | **{username} tagged you in a night** / {night title} | 05 **You were there** / {username} tagged you in a night. · 06 **A familiar story** / {username} added you to the night. · 07 **One for the group** / You've been tagged in a new night. | 08 "{username} shared a memory with you" doesn't say it's a tag. |
| Someone on a shared night ranks it (`rank_take`) | **{username} gave their take, what's yours?** / {night title}, and only if you have not ranked it | | |

Keeping today's copy is the recommendation. The night's title as the body tells you which night it was, and the Consultant's alternates drop it. 07 is the option if lock-screen privacy matters more: it doesn't name the tagger.

### Proposed (no trigger exists)

Each of these needs new server work. None of the data or functions below exist on `main` unless the row says so. Most also break the promise above.

| Trigger | Consultant lines worth keeping | What it would take | Breaks the promise? |
|---|---|---|---|
| Invite accepted | 25 **They're in** / {username} accepted your invite. · 26 **Invite well spent** / {username} is officially on Lore. | A trigger on `invites` (written by `redeem_invite`). The new person already follows the inviter automatically, so this could honestly say "{username} joined with your invite and is following you." Drop 28 "You and {username} are now connected": the follow goes one way only. Drop 27: it says the invite "made it", which is the wrong moment. | Yes: the inviter doesn't follow the new person yet. |
| Friend joined | 01 **A familiar face** / {username} just joined Lore. | The server can't know who has your number: contacts are matched and not stored. It could only work for the inviter (see above) or by storing contacts, which the privacy policy says Lore doesn't do. Drop 02 to 04. | Yes |
| Friend ranked one of your spots | 11 **Taste in common** / {username} visited one of your go-to spots. | A way to match the same place across two people's stops. Stops store a name, area and coordinates, but no place id. Drop 09 "ranked one of your favorites" (it isn't known which spots are someone's favorites in a way a push can claim) and 10 "Someone in your circle" (vague). The Consultant flagged this one too. | No, if the friend is someone you follow |
| Streak reminder (Sunday) | 13 **A week in review** / Been out this week? Add it whenever you're ready. · 16 **Before the week ends** / Anything worth remembering from this week? | A scheduler (none exists: no pg_cron, no scheduled function), each person's time zone, and an opt-out. Profile shows weekly streaks ("Weeks in a row"), so the idea fits. Drop 15 "Keep your memories up to date, if you like" (says "memories", not "nights"). | Yes |
| Weekly recap | — | The one recap a week is a card on the feed, Monday to Wednesday, and sends no push (Noah and Ben, Dec 28 2026). | Yes |
| Friday / Saturday | 31 **The weekend begins** / Somewhere familiar or somewhere new? · 34 **The usual, or something new?** / See what your friends have been loving. | A scheduler and a marketing opt-in. Drop 33 and 36 (no reason to open the app). | Yes |
| Inactive two weeks | 38 **Still here** / Your favorite nights are right where you left them. · 40 **From your circle** / See what your friends have been up to lately. | A scheduler and a last-active date (not stored today). | Yes |

### The Consultant's delivery rules, checked

| Rule | Today |
|---|---|
| At most two non-transactional pushes a week; Friday or Saturday, not both; inactivity once per period | Today there are none, so this only matters once any of the proposed pushes ship. Adopt it as the cap. |
| Batch joins; de-duplicate invite accepted and joined | Would apply to the proposed pushes. Today's two already de-duplicate: a tagged follower gets only the tag push, and `apns-collapse-id` is `night-<id>`. |
| Local time, quiet hours | None. Pushes go out when the event happens. "Almost no rate limit" under Things to know still applies. |
| Respect opt-outs | iOS Settings only. No per-type switch. |
| 90-character cap after substitution | Not enforced (title clipped at 140). |
| Only claims backed by real events | Holds for the two that exist. |

## Undo

To turn friend-night and digest pushes back on, restore the two function bodies from `20261229160000_follow_tag_notifications.sql` and redeploy `push-notify` with the quiet checks removed.

To stop every server push:

```sql
drop trigger if exists push_nights on public.nights;
drop trigger if exists push_night_tags on public.night_tags;
drop function if exists lore_private.push_notify_webhook();
```

Then delete the `push-notify` function and the `push_webhook_secret` Vault secret. The app keeps working; it just gets no notifications.

## storage-cleanup

A second function the database calls with the same secret. Deleting a night queues the files friends had added to it, and `storage-cleanup` removes them through the Storage API, hourly when there are any. It needs `20261222150000_supabase_audit_low_fixes.sql`, `PUSH_WEBHOOK_SECRET` and the `push_webhook_secret` Vault secret above, and nothing else:

```sh
supabase functions deploy storage-cleanup --no-verify-jwt
```

To see what is waiting, or stuck after 10 tries: `select * from lore_private.storage_cleanup_queue order by attempts desc;`
