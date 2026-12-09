# Handoff: photos on each stop

WIP. No feature code was written. This branch only records what the next agent needs so they do not have to rediscover it.

Investigation started at `6d8cf04cbf37ac467caf56ac79c643b86712ecc0`. Before the first push, `git pull --rebase origin main` moved the base to `69628fb` (Merge pull request #2, timeline slider). Read this update first.

## Update after the timeline landed

PR #2 touched the same files this feature needs: `Models.swift`, `RankSession.swift`, `SupabaseAPI.swift`, `RootView.swift`, `AddFlow.swift`, `EditNightView.swift`, `FeedView.swift`, `FeedData.swift`, `project.pbxproj`, plus new `LoreApp/Views/TimelineSection.swift`.

What changed that matters here:

- `StopDraft`, `Venue`, and `SBStopRow` now carry `timeMinutes` (`time_minutes` on the server). `syncNight`'s stop tuple gained a `timeMinutes` field, and the stop insert writes it. Any new insert must keep that field.
- Add and edit no longer list stops with `StopRowEditing`. Both pass `$stops` into `TimelineSection`. Putting the photo picker only inside `StopRowEditing` will not show it. Attach it where `TimelineSection` draws each stop, and keep the night-level `NightPhotosSection(images: $flow.photos)` from being the only picker.
- `RootView.swift` still owns `commit` and the night-level photo upload. It now also copies `timeMinutes`. Still do not edit that file if `ben/daily-greeting` is in flight; the signature of `syncNight` changed, so a photo hook inside `syncNight` must accept the new tuple.
- `project.pbxproj` was rewritten enough to add `TimelineSection.swift` (and quote style on paths changed). Keep every file reference, including `TimelineSection.swift`.

The schema notes below were probed before this timeline work. `stops.time_minutes` may now exist. `night_photos.stop_id` still did not exist at probe time. Do not assume the photo column appeared with the timeline.

## Done

Investigation only. Confirmed against the repo and the live Supabase project (read-only probes). Nothing was migrated, uploaded, or applied.

## What already exists

- `LoreApp/PhotoLibrary.swift` loads Photos assets by date range (`PHPhotoLibrary`, up to 1200px). The add flow does not call it. There is no resize-to-1600 or JPEG 0.8 helper here. Avatar upload in `ProfileModel` only does `jpegData(compressionQuality: 0.8)` with no resize.
- `LoreApp/Views/NightPhotosSection.swift` is the reusable picker: `PhotosPicker`, thumbnails, remove button, binds `[UIImage]`. Cap is **10**, not 6. It does not enforce a total cap across multiple picks.
- It is used once, for the **whole night**, at the bottom of the stops step in `LoreApp/Views/AddFlow.swift` (`NightPhotosSection(images: $flow.photos)`). Not per stop.
- `FlowState.photos` lives on `FlowState` in `LoreApp/RankSession.swift`. `StopDraft` has no photo field.
- When ranking finishes, `RankStepView` in `LoreApp/Views/RevealStep.swift` calls `model.commit(..., pendingPhotos: flow.photos)`. That is `AppModel.commit` in `LoreApp/RootView.swift`. Do not edit `RootView.swift` (parallel work: `ben/daily-greeting`).
- `commit` JPEG-encodes at 0.8 and calls `SupabaseAPI.uploadNightPhotos`, which **swallows every error** (`try?`) and has no retry.
- `SupabaseAPI.uploadNightPhoto` uploads to bucket `night-photos` at `{auth uid}/{nightId}/{timestamp}_{random}.jpg`, then inserts `night_photos` with `night_id`, `user_id`, and `url` only. No `stop_id`.
- `SBPhotoRow` is `{ url }` only. Feed select is `night_photos(url)`. `FeedView` shows those URLs in a horizontal strip. Tapping a photo does nothing. There is no full-screen viewer.
- `NSPhotoLibraryUsageDescription` is already set on both Debug and Release in `LoreApp.xcodeproj/project.pbxproj` (`INFOPLIST_KEY_NSPhotoLibraryUsageDescription`). `LoreApp/Info.plist` holds only the URL scheme and the export-compliance key (the `location` background mode was removed; CLVisit doesn't need it). Do not add a second conflicting key. PhotosPicker itself does not need the usage string; `PhotoLibrary.requestAccess` does.
- There is **no** `supabase/` directory in the repo. Noah applies SQL by hand. Do not apply it from here.
- Night detail is not a separate screen. Tapping a night in `NightsView` opens `EditNightView`. Stops are `SpotRow` in `SpotsView`. The feed card is the only photo strip.
- `EditNightView` reuses `StopRowEditing` from `AddFlow.swift`. `AppModel.updateNight` patches the night title/person/date on the server and does **not** sync stops.
- `Theme.swift` is already on main. Leave it alone (`ben/theme-cleanup` is restyling views). New UI should use plain system styles.

## Live schema (probed, not changed)

`night_photos` columns that exist: `id`, `night_id`, `user_id`, `url`, `created_at`. **`stop_id` does not exist** (PostgREST `42703`).

`stops` columns: `id`, `night_id`, `name`, `category`, `subtype`, `area`, `highlight`, `sort_order`. No `user_id`, no `price`, no `created_at`. `stops.id` is `uuid`. `stops.night_id` is `uuid`.

`nights.id` and `nights.user_id` are `uuid`. `night_photos.night_id` and `night_photos.user_id` are `uuid` (a well-formed uuid insert was rejected by RLS, `42501`, not by a type error).

Bucket `night-photos` exists. Anon upload is denied by storage RLS. Existing objects are laid out as `{uid}/{localNightId}/{timestamp}_{rand}.jpg`. Example prefix `17f10404-92ab-4b8f-a3ab-e1fc322dc7cc/id1012/`. Those files are about 1–2 MB. The public URL shape the app already builds is `{base}/storage/v1/object/public/night-photos/{path}`.

## What's left

1. Per stop in add and edit: `PhotosPicker`, several photos, cap **6 per stop**, thumbnails, remove before save. Reuse `NightPhotosSection` (add a limit) inside `StopRowEditing` so add and edit both get it. Remove the night-level picker so photos are not only attached to the night.
2. Add `photos: [UIImage]` to `StopDraft`. Resize the longest edge to about 1600px and encode JPEG at about 0.8 before upload (and before holding the full picker payload in memory).
3. Upload to `night-photos` at `{auth.uid()}/{night_id}/{stop_id}/{uuid}.jpg`. Insert `night_photos` with `stop_id` set. Keep the old night-level upload method compiling, because `RootView.commit` still calls it.
4. New migration under `supabase/migrations/`. Nullable `stop_id uuid references public.stops(id) on delete set null`. Do not apply it.
5. RLS in that same file: owner-only insert/update/delete where `user_id = auth.uid()`. Storage policies: writes on bucket `night-photos` only when the first folder equals `auth.uid()::text`. Do not drop policies you did not create.
6. Show a horizontal strip on the night and on the stop, tap opens a full-screen pager. Practical surfaces: `NightCard`, `EditNightView` (this is the night detail), `SpotRow`, and make the existing feed strip tappable.
7. If upload fails, keep the night saved and show a retry. Today failures are ignored.
8. If you add a new `.swift` file, register it in `project.pbxproj` (PBXBuildFile, PBXFileReference, group, Sources) matching existing entries. Prefer not adding a file.
9. Branch stays `ben/stop-photos`. No force-push. After this first push, update with merge, not rebase. PR into `main`. CI is `.github/workflows/swift.yml` (`xcodebuild` iphonesimulator) and runs on PRs to `main`.

## Gotchas

- **Do not edit** `RootView.swift`. Photo upload for a new night is started from `RevealStep` via `commit`. Stage per-stop JPEG on a shared uploader **before** `commit`, then have `syncNight` in `SupabaseAPI.swift` consume that queue after the stop insert returns ids. `commit` will not learn about stop photos unless `RootView` changes.
- **Local ids are not uuids.** `IDGen.next()` returns `id1001`, `id1002`, … `syncNight` posts that string as `nights.id`. The live column is `uuid`, so the insert fails with `22P02`. `commit` uses `try?`, so the night looks saved on device and the server row is missing. Storage already contains uploads under those `id####` night folders, which means the object upload can succeed while the `night_photos` row insert fails the uuid cast. A `stop_id` foreign key cannot be satisfied until the night and stops actually exist as uuids. Smallest fix that does not touch `RootView`: make new ids uuid strings before they are passed into `syncNight`. `IDGen` is in `Models.swift`, which `ben/ranking-engine` may also edit. Seed ids (`e1`, and venues created through `IDGen` during `seedDatabase`) are local-only.
- **Server stop ids are not the local stop ids.** `RankSession` allocates a fresh id per stop and does not keep `StopDraft.tmpId`. `syncNight` does not send an id; Postgres generates the uuid. Ask for `return=representation`, decode `id` and `sort_order`, and match photos by `sort_order`. The response order is not guaranteed.
- **Do not put `stop_id` in the feed select until the migration is applied.** `night_photos(url,stop_id)` returns `42703` for the whole feed request if the column is missing. Decode `stopId` as optional, and fall back to `night_photos(url)` when the error says the column does not exist.
- **Edit does not create server stops.** Photos added on a stop that was never inserted will have nothing to reference. `EditNightView` has to insert or fetch stops itself. Match fetched stops to local stops by `sort_order`, then name.
- **Retry payload.** Keep the JPEG bytes, `night_id`, `stop_id`, and the local stop id. Retrying must not insert the night again. If the night insert failed, retry cannot attach a row; say so. Upload each photo independently so one failure does not drop the rest. Catch photo errors inside `syncNight` so a photo failure does not surface as a failed night save.
- **Offline.** `URLSession` throws. The local night is already committed in `AppModel` before the network task finishes. Retry belongs on `NightsView` and `EditNightView`, because the reveal screen may already be gone.
- **Large images.** Picker `Data` can be full resolution. Resize before appending to `StopDraft`. Existing bucket objects are over 1 MB with no resize. Renderer scale must be 1, and the longest **pixel** side (`size * image.scale`) should be about 1600, or a `@3x` image stays huge.
- **RLS holes to avoid.** An insert policy that only checks `user_id = auth.uid()` still lets someone point `stop_id` at another person's stop. `stops` has no `user_id`; ownership is `nights.user_id`. Prefer `user_id = auth.uid()` and (`stop_id` is null or that stop's night belongs to `auth.uid()`), and the same check for `night_id`. Storage write policies must be `bucket_id = 'night-photos'` and `(storage.foldername(name))[1] = auth.uid()::text` for insert, update, and delete. Do not grant write on the whole bucket. Leave public read alone; the app uses `/object/public/` URLs, and the feed shows other people's photos, so select on `night_photos` cannot be owner-only. Use `drop policy if exists` only for the policy names this migration creates.
- **Cap.** `maxSelectionCount` is per picker session. Also refuse to append past 6, and disable the picker when full (`maxSelectionCount` must be at least 1).
- **Parallel edits.** Avoid `RootView.swift`, ranking logic in `RankSession` beyond adding a field on `StopDraft`, and theme/color/font sweeps. `NightPhotosSection` already uses `Theme`; leave those colors. New chrome (strip, full screen, retry) should be system styles.
- **pbxproj.** Other branches will touch it. Keep every existing file reference if you edit it. Never take theirs or ours wholesale.

## CI

No build has been run. This commit does not change Swift, so a green `xcodebuild` would only prove the branch still matches main.
