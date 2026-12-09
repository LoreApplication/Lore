# Want-to-try handoff

WIP. No feature code is in this commit. This file is the research and the plan so the next agent can implement without re-reading the app from scratch.

Base: `origin/main` at `69628fb` (merge of PR #2, timeline slider). Branch: `ben/want-to-try`.

## What is done

- Read the current app: models, Supabase client, profile, add-night flow, feed, nights, spots, venue search, Xcode project, and CI.
- Confirmed there is no `supabase/` folder and no existing `want_to_do` table or migration.
- Chose an entry point that does not edit `RootView.swift` (see gotchas).
- Nothing is implemented: no Swift, no SQL, no `project.pbxproj` edits, no CI run.

## What the feature is

A private list of places, and optionally a whole night, that the signed-in user wants to try. Like a bookmark list next to the nights they have already ranked.

The user must be able to:

- Add a place from search, or from a stop they are logging or have logged.
- Save a friend's night, or one stop on that night, with a Save bookmark.
- Type a place name by hand.
- See the list, remove an item, edit a note, and sort by date added or by name.
- Mark an item done when that place is logged as a stop on a night.

Storage is a new Supabase table `want_to_do`. Noah applies the SQL. Do not run it from here.

Columns, as specified:

- `id`
- `user_id`
- `place_name`
- `place_id` nullable
- `lat` nullable
- `lng` nullable
- `note` nullable
- `source_night_id` nullable
- `created_at`
- `done_at` nullable

Owner-only RLS: every policy must use `auth.uid() = user_id`. Select, insert, update, and delete. Insert and update need `with check` as well as `using`, so a user cannot write a row onto someone else's id.

## What is left

1. New migration, for example `supabase/migrations/20261208040000_want_to_do.sql`. Do not edit any other SQL file. Do not apply it.
2. API methods on `SupabaseAPI` (list mine, insert, update note, delete, mark matching open rows done). Follow the existing `call(...)` helper. Decode with `Codable` and snake_case `CodingKeys`, same as `SBNight`.
3. A small `@MainActor` model, same shape as `ProfileModel`.
4. A list screen: rows, remove, note field, sort control (date added vs name), a way to add by search or by typed name. Use the existing `VenueSearcher`, `AppTextField`, `PrimaryButton`, and `Theme` colors. Do not edit `Theme.swift`. Plain system fonts and SF Symbols, matching the screens that already exist.
5. A profile entry point. Add a section or button in `LoreApp/Views/ProfileView.swift` that presents the list as a sheet. Do not add a `ProfileDestination` case. That enum and its `navigationDestination` live in `RootView.swift`.
6. Save bookmarks, kept small:
   - Friend's night and each of its stops: `LoreApp/Views/FeedView.swift` (`FeedPostCard`, and the throwback card).
   - A stop while logging: `LoreApp/Views/AddFlow.swift` (`StopRowEditing` or the search result row).
   - A stop the user already ranked: `LoreApp/Views/SpotsView.swift` (`SpotRow`). Editing nights is optional; `EditNightView` is another place a bookmark can sit if it stays a few lines.
7. Mark done when a night is logged. Hook this inside `SupabaseAPI.syncNight` after the stops POST succeeds, passing the stop names. That avoids editing `AppModel.commit` in `RootView.swift`. Match open rows (`done_at` is null) whose normalized `place_name` equals a logged stop name: trim, lowercase, collapse internal spaces. If both sides have a `place_id`, match on that too.
8. Register every new `.swift` file in `LoreApp.xcodeproj/project.pbxproj`: `PBXBuildFile`, `PBXFileReference`, the right group (`LoreApp` or `Views`), and the Sources build phase. Copy the style of `TimelineSection.swift`, which landed on main in PR #2. A missing Sources entry compiles locally in some setups and fails GitHub Actions.
9. Commit in small steps on `ben/want-to-try`. Before every push: `git pull --rebase origin main`. Resolve conflicts by hand and keep both sides. Never force-push, never commit to `main`, never merge, never `reset --hard`, never take `--ours` or `--theirs` for a whole file. Keep every `pbxproj` reference from both sides.
10. Open the PR into `main` titled `Add want-to-try list` only once the feature is actually in the branch. CI is `.github/workflows/swift.yml`: `xcodebuild` for the iOS Simulator on macOS. This VM cannot run Xcode. Watch that check and fix compile errors until it is green.

Suggested files (names can change, the split should not):

- `supabase/migrations/20261208040000_want_to_do.sql`
- `LoreApp/WantToTryModel.swift`
- `LoreApp/Views/WantToTryView.swift`
- Edits: `SupabaseAPI.swift`, `ProfileView.swift`, `FeedView.swift`, `AddFlow.swift`, `SpotsView.swift`, `project.pbxproj`
- Leave `RootView.swift` and `Theme.swift` untouched unless a rebase forces a conflict.

## Design notes the next agent can keep

- A saved place is one row: `place_name` is the venue name.
- A saved whole night is one row, not one row per stop: `place_name` is the night title, `source_night_id` is that night's id. The Save control on a night and the Save control on a stop are different actions.
- Skip a second open row when this user already has an open item with the same normalized name. If the only match is already done, insert a new open row so they can want it again.
- Notes are the user's. Do not stuff the stop list into `note` when saving a night.
- Show open items first. Keep done items visible in a second group so "mark done" is obvious. Sort applies inside each group.
- `id` and `created_at` can be database defaults. Insert with `Prefer: return=representation` so the app gets the row back.
- Send nulls as `NSNull()` only when the column must be cleared. Omitting a key is fine on insert.
- Dates stay strings, matching `SBNight.createdAt`. `timeAgo` already parses Supabase timestamps with and without fractional seconds.
- `place_id` will usually be null. MapKit on iOS 17 does not give a stable place id. `MKMapItem.identifier` is iOS 18. Latitude and longitude come from `item.placemark.coordinate` after `VenueSearcher.resolve` or `classifyVenue`. `PlaceResult` does not carry coordinates today. Add them in the want-to-try path, or extend `PlaceResult` with optional `lat`, `lng`, and `placeId`. A typed name that never resolves stays null for all three.

SQL shape to check against the live tables before writing the migration:

```sql
create table public.want_to_do (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.users (id) on delete cascade,
  place_name text not null,
  place_id text,
  lat double precision,
  lng double precision,
  note text,
  source_night_id text,
  created_at timestamptz not null default now(),
  done_at timestamptz
);

alter table public.want_to_do enable row level security;

create policy want_to_do_select_own
  on public.want_to_do for select
  using (auth.uid() = user_id);

create policy want_to_do_insert_own
  on public.want_to_do for insert
  with check (auth.uid() = user_id);

create policy want_to_do_update_own
  on public.want_to_do for update
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

create policy want_to_do_delete_own
  on public.want_to_do for delete
  using (auth.uid() = user_id);
```

`source_night_id` is text on purpose. Do not add a foreign key until the type of `public.nights.id` is confirmed. There is no schema dump in the repo.

Grant the `authenticated` role the usual privileges if other tables do that in Noah's existing SQL. This repo does not show those grants.

## Gotchas

- Night ids are not UUIDs. `IDGen` in `Models.swift` makes ids like `id1001`. Seed evenings are `e1`, `e2`, `e3`. `syncNight` posts that string as `nights.id`. A uuid foreign key on `source_night_id` will reject real saves. Confirm with the Supabase OpenAPI doc (`GET /rest/v1/` plus the anon key) or Noah's table list before locking the column type.
- The sample feed in `FeedData.swift` (`FEED`, ids `f1`…`f5`) is not in Supabase. `FeedView.loadFeed` keeps it when the network feed is empty. Saving a sample card must not send `source_night_id`, or a foreign key will fail. Real cards come from `SBNight.toFeedPost()` and use the night's real id.
- `AppModel.updateNight` only PATCHes the night title, person, and date. Stops added in `EditNightView` stay on the device. Marking want-to-try done from that path will not see a server stop. The reliable hook is `syncNight`, which runs from `AppModel.commit` after the ranking flow.
- `syncNight`'s stop tuple now includes `timeMinutes`. Main changed this in PR #2. Do not revert that parameter. Stops also have `time_minutes` in `SBStopRow`.
- `ReactionKind.tryIt` is already a bookmark-shaped reaction ("Need to try this") on the feed. The Save action is separate. Do not reuse the reaction toggle for the list.
- Parallel branches that must not be overwritten:
  - `ben/daily-greeting` edits `RootView.swift` (debrief and tab bar).
  - `ben/theme-cleanup` edits colors and fonts, including `Theme.swift`.
  - `ben/ranking-engine` will touch ranking (`RankSession.swift`, rank UI).
  - `ben/stop-photos` will touch photo upload and `NightPhotosSection.swift`.
  - `ben/friend-tagging` and `ben/friends-feed` will touch the feed and friends.
  - `ben/map-view` will touch MapKit. `VenueSearch.swift` is the likely overlap if coordinates are added to `PlaceResult`.
  - `ben/rls-policies` will add SQL. Use a new migration file only.
- `RootView.swift` also holds `AppModel`. A small edit there collides with the greeting branch. Keep the done-marking call in `SupabaseAPI.syncNight`.
- Profile navigation is a `NavigationStack` inside `RootView`. A sheet owned by `ProfileView` does not need a new route.
- CI builds `LoreApp.xcodeproj` scheme `LoreApp`, iOS Simulator, Debug, signing off. Swift must be valid for Swift 5 and iOS 17. Deployment target is 17.0. No `Package.swift`.
- `SupabaseAPI.call` throws on HTTP status >= 400 and the UI often uses `try?`. Surface a short error on the list screen when a save fails, otherwise a bookmark looks successful and the row never appears.
- RLS does not stop the app from sending another user's id. The insert body must set `user_id` from `SupabaseAPI.userId` (the signed-in user). Never take `user_id` from the feed post's author.
- Duplicate place names that differ only by case should count as the same open item.
- Whole-night rows use the night title as `place_name`. They will not flip to done when the user logs one of that night's venues, unless a logged stop happens to share the title. That matches the column list. Say so in the PR so Noah is not surprised.
- This environment cannot run Xcode. Read the Swift against the call sites before pushing. After pushing, use the Actions check on the PR.

## Files read while planning

`LoreApp/Models.swift`, `SupabaseAPI.swift`, `ProfileModel.swift`, `RootView.swift`, `VenueSearch.swift`, `FeedData.swift`, `RankSession.swift`, `Theme.swift`, `LoreApp.swift`, `Views/ProfileView.swift`, `Views/AddFlow.swift`, `Views/FeedView.swift`, `Views/NightsView.swift`, `Views/SpotsView.swift`, `Views/EditNightView.swift`, `Views/Shared.swift`, `LoreApp.xcodeproj/project.pbxproj`, `.github/workflows/swift.yml`.

`RootView.swift` on this commit also gained the timeline stop payload (`timeMinutes`) inside `commit` and `updateNight`. Re-read it before editing anything nearby. `Views/TimelineSection.swift` is new and unrelated; leave it alone.
