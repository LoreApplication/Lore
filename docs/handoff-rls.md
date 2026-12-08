# Handoff: database security rules (RLS)

WIP. Stopped before any SQL or Swift edits. Nothing has been applied to the live Supabase project (`uuvmkntzriiwnrqbjdtg`), and it must stay that way until Noah runs the migration himself.

The next pass still has to write:

- `supabase/migrations/<YYYYMMDDHHMMSS>_rls_policies.sql`
- `docs/security-rls.md` (plain English for Noah: what each rule protects, how to apply, how to test, a rollback script, and which app code breaks)
- the small Swift edits that keep the app working once those rules exist

Branch: `ben/rls-policies`, cut from `origin/main` at `6d8cf04` (Merge pull request #1). Open the PR into `main` only when the migration is actually in the branch. Title: `Database security rules (RLS) for Noah to apply`.

## What’s done

- Every Supabase call in the app was traced. They all live in `LoreApp/SupabaseAPI.swift`. The rest of the Swift files only call that type. There is no Supabase Swift SDK. Auth, PostgREST, RPCs, and Storage are raw `URLSession` requests. The anon key is hardcoded in that file (about line 105). Do not paste it into docs or commits.
- Call sites were checked in `AuthModel`, `RootView`, `RankSession`, `FeedView`, `FindFriendsView`, `ProfileModel`, `EditProfileView`, and `LoreApp`.
- `origin/main` was fetched. The branch was cut from `6d8cf04`, then rebased onto `69628fb` before the push (merge of PR #2, the timeline slider). Remote heads seen before that were `main`, `ben/daily-greeting`, `cursor/clean-buildable-lore-d48d`, and `timeline-slider`.
- `ben/friend-tagging` was **not** on the remote. `git grep` on the other three branches found no `night_tags`, friend-tagging, or `tagged_user` references. There is no SQL, schema, or migration anywhere in the repo. Column types below are inferred from the Swift inserts and selects, not from the live database.

## What’s left

1. Read the live schema without writing to it. PostgREST publishes it to a logged-out caller:

   `GET https://uuvmkntzriiwnrqbjdtg.supabase.co/rest/v1/`

   with the anon key as `apikey` and `Authorization: Bearer`, and `Accept: application/openapi+json`.

   Confirm table names, column types, foreign keys (the feed embed needs them), and the real argument and return types of `code_is_valid` and `inviter_for_code`. Do not assume the types in the next section until that response agrees.

2. Ask Noah to snapshot function bodies and policies **before** anyone runs the migration. `CREATE OR REPLACE` will destroy the current function source, and we do not have a copy:

   ```sql
   SELECT n.nspname, p.proname, pg_get_functiondef(p.oid)
   FROM pg_proc p
   JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname IN ('public', 'storage');

   SELECT * FROM pg_policies WHERE schemaname IN ('public', 'storage');
   ```

3. Write one idempotent migration that Noah can paste into the Supabase SQL editor or run with the Supabase CLI. Do not run it against the hosted project.

4. Change only the Swift that would break or would keep leaking data. The list is under “App changes” below.

5. Write `docs/security-rls.md` for a non-coder, including a rollback script. Say clearly that rollback turns the old wide-open access back on.

6. Review the finished SQL as two attackers: a stranger holding only the anon key, and a normal logged-in user calling PostgREST directly (not through the app). Close the holes listed below. Policies are OR’d together. One leftover `USING (true)` policy cancels the new ones. Drop existing policies on the tables this migration owns before creating the new ones.

7. Push to `ben/rls-policies` only. Before each push: `git pull --rebase origin main`, resolve conflicts by hand, keep both sides. Never force-push, commit to `main`, or merge. Small commits (SQL, then Swift, then the Noah doc) rather than amending this WIP commit.

8. CI is `.github/workflows/swift.yml`: `xcodebuild` for the iOS Simulator on `macos-latest`, on pull requests to `main`. This VM cannot run Xcode. After the Swift edits, the PR’s GitHub Actions run is the compile check.

A local throwaway Postgres is fine for a syntax check. The hosted project is not.

## Every call the app makes

Base URL: `https://uuvmkntzriiwnrqbjdtg.supabase.co`. Authenticated calls send the user JWT. Calls marked anon send the anon key as the bearer token (`authd: false`).

| When | Auth | Call | Notes |
| --- | --- | --- | --- |
| Signup, before an account exists | anon | `POST /rest/v1/rpc/code_is_valid` body `{code}` | Must decode as a JSON boolean. A failure blocks signup (except the Debug `LOREDEV` bypass). |
| Signup, still anon | anon | `POST /rest/v1/rpc/inviter_for_code` body `{code}` | Decoded as a JSON string, the inviter’s id. `try?`, so a failure only skips the later follow. This is the leak to close. |
| Signup, still anon | anon | `GET /rest/v1/users?username=eq.<name>&select=id` | “Is this username taken?” Today it returns another user’s id. |
| Signup | anon | `POST /auth/v1/signup` `{email, password}` | Then the session is saved and later calls are authenticated. |
| Signup | user | `POST /rest/v1/users` `{id, username, invite_code, phone?}` | `id` is `auth.user.id`. Invite code is generated on the device. |
| Signup | user | `POST /rest/v1/invites` `{invitee_id, code_used, inviter_id?}` | `try?`. `inviter_id` is whatever the client was told. |
| Signup | user | `POST /rest/v1/follows` `{follower_id, following_id}` | `try?`. One direction only: the new user follows the inviter. |
| Sign-in | anon, then user | `POST /auth/v1/token?grant_type=password`, then `GET /rest/v1/users?id=eq.<self>&select=username` | Username read is the signed-in user’s own row. |
| My invite code | user | `GET /rest/v1/users?id=eq.<self>&select=invite_code` | Own row. Cached in `UserDefaults` under `sb.invite` and preferred over the server. |
| My profile | user | `GET /rest/v1/users?id=eq.<self>&select=id,username,phone,display_name,bio,avatar_url,taste_tags` | Own row. |
| Edit profile | user | `PATCH /rest/v1/users?id=eq.<self>` `{taste_tags, display_name, bio, avatar_url?}` | Does not change username, phone, or invite code. A direct API caller still could, unless the grants stop them. |
| Avatar | user | `POST /storage/v1/object/avatars/<uid>/avatar_<unix>.jpg` with `x-upsert: true` | Public URL saved: `.../storage/v1/object/public/avatars/<path>`. |
| Save a night | user | `POST /rest/v1/nights` `{id, user_id, title, person, date, score?}` | `id` is **not** a uuid. See gotchas. |
| Save stops | user | `POST /rest/v1/stops` array of `{night_id, name, category, subtype?, area?, highlight, sort_order, time_minutes?}` | No stop id from the client. `time_minutes` arrived with the timeline slider on `main` (`69628fb`). No update or delete of stops exists in the app. |
| Edit a night | user | `PATCH /rest/v1/nights?id=eq.<id>` `{title, person, date}` | The filter does **not** include `user_id`. RLS has to be the only owner check. |
| Feed | user | `GET /rest/v1/follows?follower_id=eq.<self>&select=following_id` | Only rows where I am the follower. |
| Feed | user | `GET /rest/v1/nights?user_id=in.(<self and people I follow>)&select=*,stops(*),users(username),night_photos(url)&order=created_at.desc&limit=50` | The `users(username)` embed is a foreign-key read of `public.users`. It breaks if that role cannot `SELECT` other people’s rows. |
| Follow / unfollow | user | `POST /rest/v1/follows` and `DELETE` where `follower_id` and `following_id` match | Delete is scoped to the caller’s own follow. |
| “Am I following these ids?” | user | `GET /rest/v1/follows?follower_id=eq.<self>&following_id=in.(...)&select=following_id` | Own outbound follows only. |
| Night photo file | user | `POST /storage/v1/object/night-photos/<uid>/<nightId>/<unix>_<1000-9999>.jpg` | No upsert. Public URL stored in `night_photos.url`. |
| Night photo row | user | `POST /rest/v1/night_photos` `{night_id, user_id, url}` | |
| Photos for one night | user | `GET /rest/v1/night_photos?night_id=eq.<id>&select=url&order=created_at.asc` | |
| Contact match | user | `GET /rest/v1/users?phone=in.(...)&id=neq.<self>&select=id,username,phone,display_name,bio,avatar_url,taste_tags` | Up to 300 numbers. Returns other people’s phone numbers. Find Friends only displays name, username, and avatar. |
| Username search | user | `GET /rest/v1/users?username=ilike.*<q>*&id=neq.<self>&select=id,username,phone&limit=20` | Selects `phone` and does not even ask for display name or avatar, though the row UI wants those. |

No other table, RPC, or bucket appears in the client. Feed reactions and comments are local sample data only.

## Inferred shape (confirm before writing SQL)

`public.users` is the app profile table, not `auth.users`.

- `users`: `id` (same value as `auth.uid()`, likely `uuid`), `username`, `phone`, `display_name`, `bio`, `avatar_url`, `taste_tags` (array; the client sends a JSON array), `invite_code`
- `invites`: `invitee_id`, `code_used`, `inviter_id` (nullable)
- `follows`: `follower_id`, `following_id`
- `nights`: `id`, `user_id`, `title`, `person`, `date`, `score`, `created_at`. `person` is a typed name (“Maya”), not a user id, and must not be used for access checks.
- `stops`: `id` (server generated), `night_id`, `name`, `category`, `subtype`, `area`, `highlight`, `sort_order`, `time_minutes` (optional minutes-since-midnight; omitted on older rows)
- `night_photos`: `night_id`, `user_id`, `url`, `created_at`
- Foreign keys the feed depends on: `nights.user_id → users.id`, `stops.night_id → nights.id`, `night_photos.night_id → nights.id`. Do not add new foreign keys in this migration. A constraint on existing rows can make Noah’s script fail.

`RankSession` sets `eveningId = IDGen.next()`, and `IDGen` is an in-memory counter that restarts at `id1001` on every launch (`LoreApp/Models.swift`). Night primary keys are short text, not uuids, and two devices can generate the same id. That is a pre-existing data bug, not something to “fix” inside RLS, but `nights.id` and the storage path must be typed as text.

## Rules to implement

Enable RLS on `users`, `invites`, `follows`, `nights`, `stops`, `night_photos`, and every other table in `public`. For a table the app does not use, enable RLS and add no policies (default deny) so a forgotten table is not world-readable. Say that in Noah’s doc so a future feature that expected the old open access fails closed and loudly.

`anon` gets no `SELECT` on `users`.

`public_profiles` view, columns only: `id`, `username`, `display_name`, `avatar_url`. Grant `SELECT` to `authenticated`, not to `anon`. The view has to run as the owner (`security_invoker = false` on current Supabase Postgres) or RLS on `users` hides every row but the caller’s. Set `security_barrier = true`. A security-definer view repeats any column you add, so keep the select list boring.

Own profile reads and the sign-in username read stay on `users` with `id = auth.uid()`.

Writes:

- `users` `INSERT`: `id = auth.uid()`. Grant insert only on `id`, `username`, `phone`, `invite_code`.
- `users` `UPDATE`: `id = auth.uid()`, and grant update only on `display_name`, `bio`, `taste_tags`, `avatar_url`. Otherwise a logged-in caller changes their invite code or username, or overwrites someone else’s row. The `PATCH` filter in the app is not enforcement.
- `nights` insert and update: `user_id = auth.uid()`, and `WITH CHECK` must reject changing `user_id`. No delete policy (the app never deletes).
- `stops` insert: the parent night’s `user_id` is `auth.uid()`. No update or delete policy.
- `night_photos` insert: `user_id = auth.uid()` and the parent night is owned by that same user. Tagged friends do not get a write. No update or delete policy.
- `follows` insert: `follower_id = auth.uid()` and `follower_id <> following_id`. Delete: both columns match the caller’s own row. Select: `follower_id = auth.uid()` only. The app never reads “who follows me.” Leaving that closed means a follower list UI does not work until a later policy.
- `invites`: do not grant the client a direct insert. See `redeem_invite` below. No select policy. The app never reads this table.

Reads of nights, stops, and photos: the owner, someone who follows the owner, and a user tagged on that night. Put the shared check in one `SECURITY DEFINER` function with `search_path` locked (`SET search_path = public` is the minimum the task asked for; qualifying every name and setting `search_path = pg_catalog, public` is safer). The function reads the tables itself so policies do not recurse. Policies on `nights` that subquery `nights`, or on `nights` and `night_tags` that subquery each other, infinite-loop in Postgres and the feed returns 500.

`code_is_valid(code text)` stays callable by `anon` and returns a boolean only. On any internal error, return false. Do not put a user id in the message. `REVOKE` execute from `PUBLIC` and grant it back only to `anon` and `authenticated`. New functions in Postgres are executable by `PUBLIC` by default.

`inviter_for_code` must not return an id to `anon`. Replace the client flow with a `SECURITY DEFINER` function `redeem_invite(code text) returns boolean`, granted to `authenticated` only:

- resolve the inviter inside the function
- insert the invite row with the server-side inviter id
- insert the single follow (new user → inviter), matching the code that ships today
- return true or false, never an id

`REVOKE` execute on `inviter_for_code` from `anon` and `PUBLIC`. A logged-in user brute-forcing codes through the old function is the same leak, so do not leave a version that returns an id to `authenticated` either.

`username_is_available(name text) returns boolean`, `SECURITY DEFINER`, `search_path` locked, granted to `anon` and `authenticated`. Boolean only. The current `select=id` tells the caller the other account’s id.

`match_contacts(phones text[])`, `SECURITY DEFINER`, `authenticated` only. Exact match on the submitted numbers, never `LIKE`. Cap the array (the app sends at most 300). Ignore values shorter than 7 digits. Exclude `auth.uid()`. Return only `id`, `username`, `display_name`, `avatar_url`. Do not return `phone`, `bio`, `taste_tags`, or `invite_code`. This still lets a logged-in caller test whether a number they typed is registered. That is the feature. It must not let them download the phone book.

Storage, writes: `storage.objects` policies so `authenticated` can insert (and, for avatars, update, because the client sends `x-upsert`) only when `bucket_id` is `avatars` or `night-photos` and `(storage.foldername(name))[1] = auth.uid()::text`. No insert for `anon`.

Avatars stay a public bucket so the existing public URLs and `AsyncImage` keep working. Grant public read on that bucket only.

Night photos: the bucket is public today, and the object path is `<uid>/<night id>/<unix time>_<1000-9999>.jpg`. The user id will be on `public_profiles`, the night id looks like `id1001`, and the suffix is four digits. A public bucket plus that path is guessable for a specific person. Prefer a **private** `night-photos` bucket and signed URLs. Do not flip `storage.buckets.public` in the same script Noah runs unless the app change below is in the build he ships with it. A private bucket with no app change makes every night photo in the feed fail. Put the `UPDATE storage.buckets SET public = false` statement in Noah’s doc as a step he runs with the app update, or gate it clearly in the SQL. Signed-URL reads need a `SELECT` policy on `storage.objects`: owner, follower of the night’s owner, or tagged user. A storage policy cannot see PostgREST RLS, so call the same definer function. The night id is the second folder.

Also drop any pre-existing permissive policies on these public tables, and any storage policy that lets `anon` write or lets a user write outside their folder. Adding a strict policy does not turn an old `USING (true)` policy off.

### night_tags

`ben/friend-tagging` was not on origin at this handoff, and no branch that was on origin mentions the table. Do not invent column names in a policy the parser has to resolve at create time. `CREATE POLICY` will fail if it names a table that is not there.

Use `to_regclass('public.night_tags')` inside the definer function, and only add the tag branch if the table exists **and** the expected columns exist in `information_schema.columns`. If the shape does not match, skip tags (owner and follower still work) and `RAISE WARNING`. A wrong column name inside the function turns every night read into an error.

Attack to close when the table does exist: if a user can insert a tag of themselves onto someone else’s night, the “tagged people can read” rule becomes “anyone who can insert can read.” Tag inserts belong to the night’s owner only. If the tagging branch has a pending/accepted status, only an accepted tag should grant read. Document the dependency at the top of the migration in a sentence Noah can see: if friend-tagging lands after this file, run the tag block again.

The current feed query will still not *return* nights you are merely tagged in. It filters `user_id IN (me + people I follow)`. Allowing the read is what the tagging branch needs. Shipping that query change is that branch’s job, not this one.

### Invite gate is client-side today

`#if DEBUG` accepts the code `LOREDEV` and skips both RPCs. Release builds check the code, then insert the profile from the client. Anyone with the anon key can `POST /auth/v1/signup` and insert a `users` row with no invite. A trigger or a `redeem_invite` requirement on profile insert is what actually keeps Lore invite-only. If you add that trigger, Debug `LOREDEV` signups start failing. Do not special-case `LOREDEV` in the database. Say so in Noah’s doc.

The device builds invite codes as five letters of the username plus four digits (`generateInviteCode`). `code_is_valid` on `anon` lets a stranger walk that space. Generate a long random code in a trigger and ignore the client’s value if you want that closed. Then the Swift cache bug below matters: signup writes the device code into `UserDefaults`, and `fetchMyInviteCode` returns the cache first, so the share sheet would keep sharing the weak code after the database replaced it. Read the code back from the server and cache that.

The comment in `signUp` says the inviter is followed “both ways.” The code inserts one row. Match the code. A mutual follow would let the inviter see the new user’s nights, which does not happen today.

## App changes

All of these are in `LoreApp/SupabaseAPI.swift` unless noted.

1. Username check: call `username_is_available` instead of `GET /users`. If this is not changed, RLS makes the check see zero rows, signup thinks every name is free, and a unique index then fails after the auth user was already created (an orphaned login).

2. After `save(auth, ...)`, call `redeem_invite`. Delete the anon `inviter_for_code` call and the client inserts into `invites` and the signup follow. `LOREDEV` should skip `redeem_invite` the same way it skips the check today.

3. `searchUsers`: `GET /rest/v1/public_profiles` with `id,username,display_name,avatar_url`. Drop `phone`. `SBProfile` already treats every field except `id` and `username` as optional, so the decoder can stay.

4. `matchContacts`: call `match_contacts` and decode the same public fields. The Find Friends screen uses id, username, display name, and avatar only.

5. `fetchFeed`: remove the `users(username)` embed. It reads `public.users` through the foreign key, and that role will no longer see other people’s rows. Load `public_profiles` for the author ids and fill `SBNight.users` (`SBProfileSlim` is just `username`). Without this, the feed still loads and every author renders as `"someone"` (`FeedData.swift`).

6. Signed night-photo URLs, only if the bucket is made private. `FeedView` and `AvatarView` load whatever string is in the row with `AsyncImage`. Avatars can keep public URLs. Night photos cannot: store the storage path (or derive it from the old public URL), and after each fetch ask Storage for a signed URL as the signed-in user. Existing rows contain full `.../object/public/night-photos/...` URLs, so the reader has to accept both shapes. Signed URLs expire; refresh them when the feed loads. This is the app change Noah’s doc has to describe even if the private-bucket switch is a separate step he runs by hand.

Own-row calls (`signIn` username, `fetchMyProfile`, `fetchMyInviteCode`, `updateProfile`, follow, unfollow, `syncNight`, `updateNight`) can stay if the policies above exist. Do not widen them.

## Attacker pass (do this again on the finished SQL)

Stranger, anon key only:

- `GET /rest/v1/users` today returns every phone, invite code, bio, and taste tag. Afterward it returns nothing.
- `GET /rest/v1/public_profiles` returns nothing to `anon`.
- `code_is_valid` returns true or false and nothing else.
- `inviter_for_code` is not executable.
- Inserts into nights, follows, invites, storage, and other people’s profile ids all fail.
- Storage upload into `someone-elses-uid/...` fails.
- OpenAPI and `GET /rest/v1/<table>?select=*` on invites, follows, nights, stops, photos all fail.

Logged-in normal user, calling PostgREST with their JWT and the anon key, ignoring the app:

- `GET /users?id=neq.<me>` and `select=phone,invite_code` return nothing. Own row still returns those columns.
- `PATCH /users` cannot change `username`, `phone`, `invite_code`, or `id`, and cannot touch another id.
- `PATCH /nights?id=eq.<someone else's night>` changes nothing.
- `POST /stops` or `/night_photos` against someone else’s `night_id` fails, including a tagged friend’s night.
- `POST /follows` with `follower_id` set to someone else fails. Delete of someone else’s follow fails.
- `POST /invites` with a made-up `inviter_id` fails because the client has no direct insert.
- `match_contacts` with a list of numbers does not echo phone numbers and does not return rows for numbers that were not in the list.
- Feed select of a stranger’s night fails. Feed select of someone I follow, my own night, or (once `night_tags` exists and I am actually tagged) a night I am tagged in, succeeds, including embedded stops and photos.
- I cannot insert a `night_tags` row that tags me on a night I do not own.
- I cannot `SELECT` another person’s follow list.

## Gotchas

- Snapshot the live functions first. We cannot roll back to a definition we never captured. Rollback in `docs/security-rls.md` should drop the policies and functions this migration creates and disable RLS, and it should say that this reopens the data.
- Idempotent SQL: `DROP POLICY IF EXISTS`, `CREATE OR REPLACE`, and a loop to drop unknown old policies on these tables before creating the new ones.
- `auth.uid()` is `uuid`. If `users.id` comes back as `text` in the OpenAPI spec, compare with `auth.uid()::text`. Getting this wrong makes every policy deny the owner, and signup’s profile insert fails.
- Security-definer functions bypass RLS, including ones owned by `postgres`. Keep their bodies to a single job. Lock `search_path`. `REVOKE ALL FROM PUBLIC`.
- Do not query `nights` from a `nights` policy. Use the definer function.
- `users(username)` in the feed is the embed that silently turns into `"someone"`, not a hard error. Test it.
- Username check fails open if Swift is not updated (empty result looks like “available”).
- `inviter_for_code` fails soft (`try?`). Signup would succeed with no follow and a half-written invite. Still remove it.
- Client-generated night ids collide across launches and devices. Out of scope, but do not cast them to `uuid`.
- Editing a night does not write stops back to Supabase. Absence of a stop-update policy matches the app.
- Contact matching stays an oracle for “is this exact number registered.” Document it. Do not return the number.
- Four-digit invite codes plus an anon boolean check are brute-forceable. Document it, and prefer a server-generated code plus the cache fix.
- `LOREDEV` is compiled out of Release. Do not add it to SQL.
- Making `night-photos` private before the signed-URL Swift change breaks `AsyncImage` for every night photo. Avatar URLs can stay public.
- Supabase public buckets serve `/object/public/...` without consulting a nice SELECT policy. Write policies alone do not hide an existing public object.
- This file is notes for the next agent. Noah’s document is still `docs/security-rls.md`, which does not exist yet.
