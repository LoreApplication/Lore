# Push notifications

Lore notifies you when someone you follow logs a night, and when someone you follow tags you in one.

**Status (Dec 9, 2026):** everything is built and on `main`, except the two things that need Noah: the Apple key and the secrets. Specifically:
- `device_tokens`, `register_device_token`, `push_targets_for_night` and `push_targets_for_tag` are applied.
- `push-notify` is deployed (v1, JWT verification off), and it refuses every call until the secrets exist.
- The app registers tokens and handles taps.
- The webhook triggers are written in `supabase/migrations/20261209060000_push_webhooks.sql` but not applied yet (Ben applies migrations).

## How it works

1. **The app asks, in context.** A card in the feed (and in Find Friends once you follow someone) offers notifications. iOS's prompt appears only when its button is tapped. Nothing is asked at launch.
2. **The app registers.** Once allowed, iOS gives the app a device token, and the app stores it with `register_device_token` along with the Apple environment it belongs to:
   - `sandbox`: Xcode builds and the Simulator.
   - `production`: TestFlight, App Store and ad hoc builds. It's read from the build's provisioning profile in `PushManager.apnsEnvironment`.
3. **The database calls the function.** Triggers on `INSERT` into `nights` and `night_tags` call `push-notify` through `pg_net`. They send only the new row's id, plus the `x-push-secret` header, which they read from Vault.
4. **The function asks the database who to notify** (`push_targets_for_night` / `push_targets_for_tag`), then sends through APNs to the right host for each token's environment.
5. **Tapping a notification** opens Lore on the Feed tab and reloads it. The payload carries `type` (`friend_night` / `night_tag`) and `night_id`, which `PushRoute` reads.

| Event | Who is notified | What they see |
|---|---|---|
| A night is logged | Everyone who follows the person who logged it | **maya logged a night** / Tacos and a long walk |
| Someone is tagged | The tagged person, if they follow the person who tagged them | **maya tagged you in a night** / Tacos and a long walk |

Rules (they live in the SQL functions, so a forged call can't invent a notification):
- **Only people you follow.** A push is only ever about someone the recipient follows. This matches the card's promise ("Only about people you follow, and your own nights.") and night visibility (`can_see_night`).
- **Never about yourself.** The owner is excluded from their own night, and nobody gets a notification for tagging themselves.
- **Blocks:**
  - Blocking removes follows in both directions (the `blocks_remove_follows` trigger), so a blocked person stops getting night notifications.
  - `blocks_no_follow` stops them re-following.
  - `blocks_no_tag` stops tags across a block, so no tag notification can happen.
- **No duplicates.**
  - A follower who is also tagged on a night gets only the tag notification: the function waits 8 seconds so the tags exist first.
  - Several tags of the same person on one night (night plus stops) send one notification.
  - `apns-collapse-id` = `night-<id>`, so if two do arrive for one night, the second replaces the first.
- **What's in the payload:** the actor's username and the night's title (clipped to 140 characters). Nothing else: no places, phone numbers, emails or photos.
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

Apply `supabase/migrations/20261209060000_push_webhooks.sql`. It:
- enables `pg_net` (not enabled on this project yet);
- adds `lore_private.push_notify_webhook()`;
- adds two `AFTER INSERT` triggers (`push_nights`, `push_night_tags`).

It's safe before step 4: without the Vault secret, the triggers do nothing. **Don't** also create dashboard Database Webhooks, or every notification arrives twice.

### 🟥 6. Check it end to end

1. **Get a token stored.**
   - **From Xcode:** run the app on a real iPhone, log in, tap **Turn on notifications** in the feed and allow. `device_tokens` gets a row with your user id and `environment` = `sandbox`.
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

3. **For real:** with two accounts where B follows A and B has notifications on, A logs a night. About 10 seconds later B gets "A logged a night", and tapping it opens B's feed. Then A tags B, and B gets "A tagged you in a night". The function's Logs tab shows one line per event.

## "Out last night?" reminder (local, no server)

Besides pushes, the app sets one local notification itself (`LastNightReminderScheduler` in `LoreApp/PushNotifications.swift`; timing in `Packages/LoreCore/Sources/LoreCore/LastNightReminder.swift`). It replaced the morning check-in screen and the location-based visit detection, which were cut.

- **When it's set:** Lore goes to the background between 6 PM and 4 AM local time. It fires at 11:00 the next morning (or that same morning, after midnight): **Out last night?** / Log it while it's fresh.
- **One at a time:** it always uses the identifier `lore.lastNightReminder`, so leaving the app again replaces it.
- **When it's dropped:** that night is logged (a night logged before 5 AM and dated that day counts as the evening before, the same after-midnight rule as timelines, so it never stands in for the next night); Lore is opened after that night is logged; or the person logs out or deletes the account. Just opening Lore the next morning keeps it.
- **Permission:** only set when notifications are already allowed. It never shows the system prompt.
- **Tapping it** opens the add flow, dated to that night. The payload is `{"type": "last_night", "night_date": "yyyy-MM-dd", "night_dates": [...]}`, read by `PushRoute`.

## Things to know

- **Wording** lives in `nightAlert` and `tagAlert` in `supabase/functions/push-notify/lib.ts` (tests: `deno test supabase/functions/push-notify/`). Changing it means redeploying the function (`supabase functions deploy push-notify --no-verify-jwt --project-ref uuvmkntzriiwnrqbjdtg`), not the app.
- **No rate limit.** Someone who logs five nights in a row sends their followers five notifications.
- **No in-app switch.** Use Settings → Lore → Notifications, or log out.
- **Expired sessions** are refreshed by the app (#50), so token uploads no longer fail after an hour.
- **Private accounts** (#43, open): notifications follow `follows`, so a pending follow request gets nothing until it's accepted.

## Undo

```sql
drop trigger if exists push_nights on public.nights;
drop trigger if exists push_night_tags on public.night_tags;
drop function if exists lore_private.push_notify_webhook();
```

Then delete the `push-notify` function and the `push_webhook_secret` Vault secret. The app keeps working; it just gets no notifications.
