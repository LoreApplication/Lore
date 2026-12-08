# Push notifications (CB-20)

Lore notifies you when someone you follow logs a night, and when someone you follow tags you in one.

**Status:** the code is written on `ben/push-notifications`. Nothing has been applied, deployed, or configured. The SQL has not been run, the Edge Function has not been deployed, and no Apple key exists yet. The Swift has not been compiled either (see [Not verified](#not-verified)). Until Noah does the steps below, the app behaves as it does today: the token upload fails quietly and is retried later.

## How it works

1. **The app asks, in context.** A card in the feed, and in Find Friends once you follow someone, offers notifications. iOS's own prompt appears only when that card's button is tapped. Nothing is asked at launch.
2. **The app registers.** Once allowed, iOS gives the app a device token. The app stores it in Supabase (`device_tokens`) for the logged-in user, along with which Apple environment the build belongs to (sandbox for Xcode builds, production for TestFlight and the App Store).
3. **The database tells the server when something happens.** Two Database Webhooks fire on a new row in `nights` and in `night_tags` and call the `push-notify` Edge Function.
4. **The function asks the database who to notify,** then sends each device a notification through Apple (APNs).

| Event | Who is notified | What they see |
|---|---|---|
| A night is logged | Everyone who follows the person who logged it | **maya logged a night** / Tacos and a long walk |
| Someone is tagged | The tagged person, if they follow the person who tagged them | **maya tagged you in a night** / Tacos and a long walk |

- A push is only ever about someone the recipient follows. That is what the card promises ("Only about people you follow. Nothing else."), and it stops a stranger pushing text to someone's lock screen by tagging them.
- Someone who follows the owner and is tagged gets the tag notification only.
- Tagging one person on a night and on several of its stops sends one notification, not one per tag.
- Logging out removes the device's token and tells iOS to stop delivering to that device. Logging in registers again, under the new user.
- If permission is denied, nothing registers and nothing else changes. The card goes away.

## What is in the branch

| File | What it is |
|---|---|
| `LoreApp/PushNotifications.swift` | New. `PushManager` (permission, token, log in and log out), `AppDelegate` (receives the token from iOS), `NotificationPrompt` (the card). |
| `LoreApp/LoreApp.swift` | One line: attaches `AppDelegate`. |
| `LoreApp/AuthModel.swift` | Tells `PushManager` about log in, sign up, and log out. |
| `LoreApp/SupabaseAPI.swift` | `registerDeviceToken` and `deleteDeviceToken`. |
| `LoreApp/Views/FeedView.swift`, `LoreApp/Views/FindFriendsView.swift` | Show the card. |
| `LoreApp/LoreApp.entitlements`, `LoreApp.xcodeproj/project.pbxproj` | The Push Notifications capability, and the new files registered in the target. |
| `supabase/migrations/20261208070100_device_tokens.sql` | **Not applied.** The table, its rules, and three functions. |
| `supabase/functions/push-notify/index.ts` | **Not deployed.** The Edge Function. |
| `.gitignore` | Ignores `*.p8`, so the Apple key can't be committed by accident. |

`RootView.swift`, `Theme.swift` and `Info.plist` are unchanged.

## What Noah needs to do

In this order. Steps 1 to 3 make the app register its token. Steps 4 to 6 make notifications arrive.

### 1. Apple Developer

Push needs the paid Apple Developer Program. A free personal team cannot use it, and with this branch such a team can no longer build to a phone (the Simulator still works).

At [developer.apple.com/account](https://developer.apple.com/account) → Certificates, Identifiers & Profiles:

1. **Identifiers** → `com.noahbutler.LoreApp` → tick **Push Notifications** → Save. Xcode usually does this itself the first time it builds with the capability, so it may already be ticked.
2. **Keys** → **+** → name it `Lore APNs` → tick **Apple Push Notifications service (APNs)**. If it asks you to configure the key, choose **Sandbox & Production** and **Team Scoped (All Topics)**. Continue → Register.
3. **Download** the key. It is a file named `AuthKey_XXXXXXXXXX.p8`, and Apple lets you download it once. Keep it somewhere safe and do not put it in the repo.
4. Note two values:
   - **Key ID**: the 10 characters shown on the key's page (also the `XXXXXXXXXX` in the file name).
   - **Team ID**: on the Membership details page. The Xcode project uses `84B3JYWRP9`.

One key works for both development and App Store builds. No certificates are needed.

### 2. Xcode

1. Open the project on this branch. Target **LoreApp** → **Signing & Capabilities** should list **Push Notifications**. It comes from `LoreApp/LoreApp.entitlements`.
2. If signing shows an error about the provisioning profile, step 1.1 has not taken effect yet. Fix that, then let Xcode retry.

### 3. Supabase: the SQL

Open the SQL editor, paste the whole of `supabase/migrations/20261208070100_device_tokens.sql`, and run it.

- It only adds things: the `device_tokens` table and three functions. It does not change `nights`, `follows`, `users`, `night_tags`, or any existing policy or grant.
- It is safe to run twice.
- It does not need `night_tags` to exist, and does not need re-running when `night_tags` is created later.

**Check:** run the app from Xcode on a phone (or a Simulator on an Apple silicon Mac), log in, tap **Turn on notifications** in the feed, and allow. In the Table editor, `device_tokens` should have one row with your user id and `environment` = `sandbox`.

### 4. Supabase: the Edge Function

**Secrets first** (Edge Functions → Secrets):

| Name | Value |
|---|---|
| `PUSH_WEBHOOK_SECRET` | A long random string you make up, 32 characters or more. A password manager's generator is fine. You will paste it again in step 5. |
| `APNS_KEY_ID` | The Key ID from step 1. |
| `APNS_TEAM_ID` | The Team ID from step 1. |
| `APNS_PRIVATE_KEY` | The whole contents of the `.p8` file, including the `-----BEGIN PRIVATE KEY-----` and `-----END PRIVATE KEY-----` lines. Open it in a text editor and copy everything. |

**Then deploy.** Either way works:

- **Dashboard:** Edge Functions → Deploy a new function → Via Editor. Name it exactly `push-notify`, replace the sample code with the contents of `supabase/functions/push-notify/index.ts`, and deploy. Then open the function's settings and turn **JWT verification off** (the switch is labelled "Verify JWT" or "Enforce JWT verification").
- **CLI:** `supabase functions deploy push-notify --no-verify-jwt --project-ref uuvmkntzriiwnrqbjdtg`

JWT verification is off because the webhooks do not log in as anyone. The function checks `PUSH_WEBHOOK_SECRET` instead and refuses every call without it.

**Check**, before any webhook exists. Use your own `users.id` (it is the `user_id` in the row from step 3):

```sh
curl -X POST 'https://uuvmkntzriiwnrqbjdtg.supabase.co/functions/v1/push-notify' \
  -H 'x-push-secret: YOUR_PUSH_WEBHOOK_SECRET' \
  -H 'content-type: application/json' \
  -d '{"type":"TEST","user_id":"YOUR_USER_ID"}'
```

A working setup answers `{"devices":1,"sent":1,"failed":{},"removed":0}` and the phone shows "Lore: Notifications are working." Otherwise:

| Answer | Meaning |
|---|---|
| `{"error":"Unauthorized"}` | The header does not match `PUSH_WEBHOOK_SECRET`, or the secret is not set. |
| `"devices":0` | No token stored for that user. Redo the check in step 3. |
| `"failed":{"403 InvalidProviderToken":1}` | Key ID, Team ID, and private key do not belong together. |
| `"failed":{"400 BadDeviceToken":1}` | The token's environment is wrong for the build, or the key was limited to one environment in step 1.2. |
| `"failed":{"400 DeviceTokenNotForTopic":1}` | The bundle id is not `com.noahbutler.LoreApp`. Set the `APNS_BUNDLE_ID` secret if it changed. |
| `"failed":{"0 …":1}` | The function could not reach Apple at all. Send the text after the 0 to Ben. |
| `{"error":"…"}` with any other text | A secret is missing, or the private key did not paste in whole. The text says which. |

### 5. Supabase: the webhooks

Dashboard → Integrations → Database Webhooks (on older dashboards: Database → Webhooks). Enable webhooks if it asks.

Create this one now:

| Field | Value |
|---|---|
| Name | `push_nights` |
| Table | `nights` |
| Events | **Insert** only |
| Type | Supabase Edge Functions → `push-notify` |
| Method | POST |
| Timeout | 5000 |
| HTTP Headers | Add `x-push-secret` with the `PUSH_WEBHOOK_SECRET` value. Leave the others as they are. |

Create the second **after** the `night_tags` migration from `ben/friend-tagging` has been applied (the table has to exist to pick it). Same settings, except:

| Field | Value |
|---|---|
| Name | `push_night_tags` |
| Table | `night_tags` |

Create it soon after that migration is applied. Once `night_tags` exists, followers who are tagged on a night are left to the tag notification, so without the second webhook they get neither.

Do not create more than one webhook per table, or every notification arrives twice.

### 6. Try it for real

With two accounts where B follows A, and B has notifications on:

- A logs a night → about ten seconds later B's phone shows "A logged a night".
- A tags B on a night → B's phone shows "A tagged you in a night", and no second notification for the same night.

The function's Logs tab has one line per event, for example `{"table":"nights","id":"…","devices":3,"sent":3,"failed":{},"removed":0}`.

## Things to know

- **Friend-night pushes need a fix that is not on `main` yet.** On `main` the app gives a new night an id like `id1001`, the database wants a uuid, and the insert fails, so no row and no webhook. The uuid fix is on `ben/stop-photos`. Once it merges, friend-night pushes work with no change here.
- **Tag pushes need `ben/friend-tagging`:** its migration applied, its app code merged, and the second webhook from step 5.
- **The ten-second wait is deliberate.** The app saves a night, then its tags a moment later. The function waits 8 seconds before notifying followers so it can skip anyone who got tagged.
- **Tapping a notification opens the app and nothing more.** The payload carries `type` (`friend_night` or `night_tag`) and `night_id`, ready for a deep link later.
- **There is no in-app switch.** To turn notifications off, use Settings → Lore → Notifications, or log out.
- **Dead tokens clean themselves up.** When Apple reports a token as no longer in use, the function deletes its row, unless the same phone has registered again since.
- **There is no limit on how often one person can notify.** Someone who logs five nights in a row sends their followers five notifications.
- **Expired sessions.** The app does not refresh its Supabase session today. If a session has expired, storing the token fails quietly like every other call, and is tried again later.
- **Wording** of the two notifications lives in `notifyNight` and `notifyTag` in `index.ts`. Changing it means redeploying the function, not the app.
- **To notify on any tag,** not only tags from someone the person follows, delete the `and exists (… public.follows …)` clause in `push_targets_for_tag` and run the migration again.

## Not verified

- **The Swift has not been compiled.** `xcodebuild` and the Simulator were off-limits for this job, and a compiler-only check was blocked in the session. The PR's GitHub Actions run is the first compile.
- **The SQL has not been run** against any database, and the Edge Function has not been run or deployed. The check in step 4 is the first real test of the Apple side.

## Undo

Delete the two webhooks and the `push-notify` function in the dashboard, then:

```sql
drop function if exists public.push_targets_for_tag(uuid);
drop function if exists public.push_targets_for_night(uuid);
drop function if exists public.register_device_token(text, text);
drop table if exists public.device_tokens;
notify pgrst, 'reload schema';
```

The app keeps working without them. It just stops being able to store its token.
