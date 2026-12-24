# Delete account (CB-31)

A person can permanently delete their own Lore account from inside the app.

**Status:** the code is merged to `main` (#36), and the migration is applied to the live database (it is in the live migration history read on Dec 9, 2026; see [migration-history-repair.md](migration-history-repair.md)). Without the SQL, the button is there but answers "Deleting accounts isn't switched on yet. Nothing was deleted." and nothing else in the app changes.

Migration: `supabase/migrations/20261208090000_delete_account.sql`

## What the person sees

1. Profile → the gear button (Settings) → **Delete account**, the last row, under Log out.
2. **Step 1, "This is permanent."** A list of what goes: nights, stops and rankings, photos and share cards, follows in both directions and tags, saved places, the profile, username and login. Cancel closes it. **Continue →** goes on.
3. **Step 2, "Last check."** They type their username. The **Delete my account** button stays grey until it matches.
4. The button reads "Deleting…". The sheet can't be swiped away while it works.
5. When it's done they are on the login screen, logged out, with nothing of the account left on the phone.
6. If anything fails, they stay logged in, one sentence says what happened and whether anything is gone yet, and they can try again.

## How it works

The app never deletes a login itself and holds no key that could. It asks the database, and the database only ever acts on the person who is asking.

1. **Dry run.** The app calls `delete_my_account(true)`. The database runs every delete and then undoes all of them. If the account can't be deleted for any reason, it stops here with everything intact.
2. **Files.** The app asks `list_my_account_files()` for every file in the person's own Storage folder and removes them through the Storage API, logged in as that person.
3. **The real thing.** The app calls `delete_my_account(false)`. In one transaction the database deletes every row that belongs to the person, then their profile, then their login. It refuses if any file is still in Storage.
4. **The phone.** Only after step 3 succeeds, the app logs out and wipes what it kept: the session, saved preferences, photos waiting to upload, cached images, and the push registration.

Because step 3 is one transaction, the database is never half deleted: it is all there or all gone. The one in-between state is "photos removed, account still there", which can only happen if step 2 is interrupted partway or step 3 fails after it. The app says so, and trying again finishes the job.

### Accounts that use Sign in with Apple

Apple wants its token revoked when such an account goes (guideline 5.1.1(v), [TN3194](https://developer.apple.com/documentation/technotes/tn3194-handling-account-deletions-and-revoking-tokens-for-sign-in-with-apple)). It happens between tapping **Delete my account** and step 1:

1. Apple's own sheet comes up. Its answer carries a one-time code. Asking at that moment means Lore never stores a token of Apple's.
2. The app sends the code to the `apple-revoke` Edge Function as the signed-in person. The function checks the login token, swaps the code with Apple, checks that the Apple Account is the one on this Lore account, and revokes.
3. The delete goes on as above.

**Which client ID.** Apple ties a code to the bundle that showed the sheet. Deleting only happens in the full app, so it is always `com.noahbutler.LoreApp`, also for an account made in the clip. The clip's own ID would be refused (`invalid_client` or `invalid_grant`). The function has the ID built in and ignores any the request sends. The two App IDs should be grouped (docs/app-clip.md, step 1.2), so that Lore is one entry on the person's Apple Account. Apple doesn't document whether revoking for one bundle also ends another's token, so test it once: after deleting an account made in the clip, Lore should be gone from Settings → your name → Sign in with Apple.

**If it doesn't work** (sheet closed, Apple down, function not deployed), nothing is deleted yet. "Delete without Apple?" says how to take Lore off by hand in iOS Settings and offers the delete. That is what Apple asks for when there is no token: still delete, and point the person to the manual way. Offline, it says there is no connection, as before.

If the revoke worked and the delete then fails, the account is still there and Continue with Apple still opens it.

This one is an Edge Function, unlike the delete itself, because it needs a private key. It holds Supabase's service key only to check who is asking.

### Why a database function and not an Edge Function

Both were allowed. The function is the simpler and safer of the two here:

- **It can't touch anyone else.** It takes no user id. It reads the caller from their login token (`auth.uid()`), so the worst a stolen or forged call can do is delete the caller's own account. An Edge Function would have to hold the service-role key, which can delete anybody, and one bug in it would be far more expensive.
- **All or nothing.** A function runs in one transaction. An Edge Function makes separate calls, and a crash halfway leaves half an account.
- **Nothing new to deploy or keep secret.** Noah pastes one SQL file, the same as every other migration. No function deploy, no secrets, no new accounts, no cost. The service-role key isn't used anywhere.
- **It tests itself.** The migration runs the function against the real tables (as a user id nobody has) before it commits. If the tables aren't what the function expects, the paste fails and nothing is installed.

The one thing SQL can't do is delete Storage files: removing a `storage.objects` row leaves the file itself behind, and newer Supabase projects refuse the delete. So the app removes the files through the Storage API, as the person, limited by policy to their own folder. The function then checks they are really gone before it deletes anything.

## What is deleted

Everything is looked up by the person's user id.

| What | Where |
|---|---|
| Their nights | `nights` |
| The stops on those nights | `stops` |
| Photo rows for those nights and stops | `night_photos` |
| The photo files, saved share cards and every avatar they ever uploaded | Storage buckets `night-photos`, `night-cards`, `avatars`, inside the folder named with their user id |
| Tags on their nights, tags they made, and tags of them on other people's nights | `night_tags` |
| Who they follow, and everyone's follow of them | `follows` |
| Their saved places and nights | `want_to_do` |
| Their push tokens | `device_tokens` |
| The record of who invited them, and the records of who they invited | `invites` |
| Their profile: username, phone, bio, taste tags, invite code | `users` |
| Their login: email, password, sessions | `auth.users` (Supabase removes the sessions and refresh tokens with it) |
| Anything in a table added later, if it follows the naming rule below | e.g. `app_errors`, likes, comments |

**The naming rule.** The function finds tables by column name, so it doesn't need editing for every new feature:

- a `user_id` column: rows with the person's id are deleted,
- a `night_id` column: rows on the person's nights are deleted (other people's likes or comments on those nights, for example),
- a `stop_id` column: rows on the person's stops are deleted.

`night_tags`, `night_photos`, `want_to_do` and `device_tokens` are covered by that rule, whether or not their migrations have been applied yet. Likes, comments and `app_errors` are not on `main` today; they will be covered when they arrive if they use those column names. See [When a table is added](#when-a-table-is-added).

## What is not deleted

- **Other people's accounts and nights.** Someone who was invited by the deleted person keeps their account. A friend's night that named them in the free-text "Who with?" still says so.
- **Other people's saved items.** If a friend saved one of the deleted person's nights to their own list, that row is the friend's and stays. The night it came from is gone.
- **Anything already outside Lore.** Share cards sent to a group chat, screenshots, photos in someone's camera roll, notifications already delivered.
- **Supabase's own backups and logs.** Backups keep a copy until they age out on Supabase's schedule. Lore has no way to edit them.
- **Files outside the person's own folder.** The app has only ever uploaded into `<user id>/…`, so there shouldn't be any.

Things to know:

- **Their invite code stops working** the moment the account is deleted. Someone who signs up from an old link of theirs still gets an account, but it isn't connected to anyone.
- **The email address is free again.** They can sign up from scratch, with no invite code. Nothing carries over.
- **An already-issued login token stays valid for up to an hour.** Supabase can't recall a token once it is issued. The app throws its copy away at once. Someone who had copied their own token out of the app beforehand could, until it expires, still do what any logged-in person can (search usernames, add a follow). It can't bring the account or anything in it back. A follow added that way would be a stray row pointing at an id that no longer exists; leftover check 1 finds it.

## What Noah needs to do

### 1. Run the SQL

1. Open the Supabase dashboard → **SQL Editor** → **New query**.
2. Open `supabase/migrations/20261208090000_delete_account.sql`, copy the **whole file**, and paste it in.
3. Click **Run**. If Supabase warns that the query has a destructive operation, confirm it. The file drops and re-creates two Storage policies of its own and nothing else. It deletes no data.

**What you should see:** `Success. No rows returned`.

If you see an error instead, **nothing was installed** (the file is one transaction). Copy the message to Ben. The likely ones:

| Message contains | Meaning |
|---|---|
| `is missing; this migration expects it` | One of the six core tables has a different name. |
| `is missing or is not a uuid` | An id column on a core table isn't the type the function relies on. |
| `Run this as postgres` | The editor's role was changed. Set it back to `postgres` and run again. |
| `column … does not exist` or `operator does not exist` | A table isn't shaped the way the function expects. The built-in self-test caught it. |
| `Self-test …` | The self-test couldn't run. Nothing is wrong with the data. |

It is safe to run the file again at any time.

### 2. Check it

Paste and run each of these.

```sql
-- A. The two functions exist, with the right guard rails.
select p.proname as function_name,
       p.prosecdef as security_definer,
       p.proconfig as settings,
       has_function_privilege('authenticated', p.oid, 'execute') as logged_in_can_run,
       has_function_privilege('anon', p.oid, 'execute') as anonymous_can_run
from pg_proc p
where p.pronamespace = 'public'::regnamespace
  and p.proname in ('delete_my_account', 'list_my_account_files')
order by 1;
```

You should see two rows. On both: `security_definer` is `true`, `settings` includes `search_path=pg_catalog, public, pg_temp`, `logged_in_can_run` is `true`, and `anonymous_can_run` is `false`.

```sql
-- B. The two Storage policies exist.
select policyname, cmd, roles
from pg_policies
where schemaname = 'storage' and tablename = 'objects'
  and policyname like 'lore_account_files_%'
order by 1;
```

You should see `lore_account_files_delete_own` (DELETE) and `lore_account_files_select_own` (SELECT), both for `{authenticated}`.

```sql
-- C. It refuses anyone who isn't logged in. The SQL editor isn't.
select public.delete_my_account(true);
```

You should see the error `Not signed in.` That is the right answer.

### 3. Try it with a throwaway account

Use an account you don't care about. **Never test this on your own account. There is no undo.**

1. Get your invite code, so the throwaway has an invite record to delete (sign-up itself needs no code). Run this with your own username and copy the code:
   ```sql
   select username, invite_code from public.users where username = 'YOUR_USERNAME';
   ```
2. On the phone, with the app (a build from this branch) logged out, open `https://loreapplication.github.io/Lore/invite.html?code=YOUR_CODE` and tap **Open in Lore**. **Sign up** with a spare email address and the username `deleteme`.
3. Give the account something to delete:
   - change its photo (Profile → pencil),
   - log a night with at least one stop and one photo,
   - save a place (Profile → Want to try),
   - follow someone (Find Friends).
4. Find its id. Copy the `id` value:
   ```sql
   select id, username from public.users where username = 'deleteme';
   ```
5. Run the two **leftover checks** below, with that id pasted in. This is the "before": several rows show numbers above 0.
6. In the app: Profile → gear (Settings) → **Delete account** → **Continue →** → type `deleteme` → **Delete my account**. You should land on the login screen within a few seconds.
7. Run the two leftover checks again. This is the "after" (expected results are under each query).
8. Try to log in as the throwaway. You should get "Invalid login credentials".
9. Log in as yourself. If you followed `deleteme`, that follow is gone and its night is not in your feed.

**Leftover check 1: rows.** Replace `PASTE-USER-ID-HERE` (once) and run.

```sql
select c.relname as table_name, a.attname as column_name,
       (xpath('/row/n/text()',
              query_to_xml(format('select count(*) as n from public.%I where %I::text = %L',
                                  c.relname, a.attname, 'PASTE-USER-ID-HERE'),
                           false, true, '')))[1]::text::int as rows_left
from pg_class c
join pg_attribute a on a.attrelid = c.oid
where c.relnamespace = 'public'::regnamespace
  and c.relkind = 'r'
  and a.attnum > 0 and not a.attisdropped
  and (a.attname in ('user_id', 'follower_id', 'following_id', 'invitee_id',
                     'inviter_id', 'tagged_user_id', 'tagged_by')
       or (c.relname = 'users' and a.attname = 'id'))
order by 1, 2;
```

After the delete, **every `rows_left` is 0**.

**Leftover check 2: login, files, strays.** Replace `PASTE-USER-ID-HERE` (twice) and run.

```sql
select 'login' as what, count(*) as left_over
from auth.users where id::text = 'PASTE-USER-ID-HERE'
union all
select 'files in Storage', count(*)
from storage.objects where (storage.foldername(name))[1] = 'PASTE-USER-ID-HERE'
union all
select 'stops with no night', count(*)
from public.stops s where not exists (select 1 from public.nights n where n.id = s.night_id)
union all
select 'photos with no night', count(*)
from public.night_photos p where not exists (select 1 from public.nights n where n.id = p.night_id);
```

After the delete, `login` and `files in Storage` are **0**. The last two rows count strays across the whole database, so compare them with the "before": they must **not have gone up**.

Also worth one look: Storage → `night-photos` → there is no longer a folder named with that id.

## If it fails in the app

The person sees one of these. Nothing is ever deleted from the phone unless the server finished.

| The app says | What happened | What to do |
|---|---|---|
| "Deleting accounts isn't switched on yet. Nothing was deleted." | The SQL from step 1 hasn't been run. | Run it. |
| "Your session has expired. Log out, log back in, then try again." | The login token was too old and couldn't be renewed. | They log in again and retry. |
| "No connection. Nothing was deleted. Try again." | Offline before anything started. | Retry. |
| "Couldn't delete your account, so nothing was deleted. Try again." | The dry run failed. Usually a new table points at users and blocks the delete. | See [When a table is added](#when-a-table-is-added). The exact reason is in Supabase → Logs → Postgres. |
| "Couldn't delete all your photos, so your account is still here. Try again." | Storage refused to remove some files, or a photo was still uploading. | Retry once. If it repeats, run check B above: the two policies must exist. |
| "…Some photos are gone, but your account is still here. Try again…" | The connection dropped, or the server failed, while files were being removed or just after. The app also says this when a removal request got no clear answer, so it never claims nothing was deleted when something might have been. | Retry. It picks up where it stopped. |
| "Lost the connection at the last step, so Lore can't tell yet whether your account was deleted. Try again when you're back online." | The reply to the final call never arrived, and the app couldn't reach the server to check. The account is either fully deleted or fully intact. | Retry once online. If it was already deleted, the retry just finishes clearing the phone. |
| "Some photos are still uploading. Give them a moment, then try again." | A stop photo upload was running when they tapped the button. Nothing was started. | Wait a few seconds and retry. |

## When a table is added

Any new table that stores something about a person should either use a `user_id` / `night_id` / `stop_id` column, or have a foreign key with `on delete cascade`. Either way account deletion keeps working with no change here.

To see every table that points at a user, a night or a stop, and what happens to its rows on delete:

```sql
select c.conrelid::regclass as table_name,
       a.attname as column_name,
       c.confrelid::regclass as points_at,
       case c.confdeltype when 'c' then 'cascade' when 'n' then 'set null'
                          when 'a' then 'no action' when 'r' then 'restrict'
                          else c.confdeltype::text end as on_delete
from pg_constraint c
join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
where c.contype = 'f'
  and c.confrelid in ('public.users'::regclass, 'auth.users'::regclass,
                      'public.nights'::regclass, 'public.stops'::regclass)
order by 1, 2;
```

A row is fine when its `column_name` is `user_id`, `night_id` or `stop_id`, or one of the columns the function names itself (`follower_id`, `following_id`, `invitee_id`, `inviter_id`, `tagged_user_id`, `tagged_by`), or when `on_delete` is `cascade` or `set null`.

A row that is none of those (**`no action` or `restrict` on some other column**) will block account deletion for anyone who has rows in that table. It fails safely: the dry run catches it, nothing is deleted, and the person sees "Couldn't delete your account, so nothing was deleted." Tell Ben, and the table gets added to `delete_my_account`.

A column that holds a user id with **no** foreign key and a different name is invisible to both the function and this query. Rows there would be left behind. Don't create one.

## Deleting an account for someone

If someone asks you to delete their account and can't do it in the app:

1. Find their id: `select id, username from public.users where username = 'THEIR_USERNAME';`
2. In the dashboard → Storage, open each of `avatars`, `night-photos` and `night-cards`, and delete the folder named with that id, if there is one.
3. Run this with the id pasted in. It is the same function the app calls, acting as that person. **Check the id twice. There is no undo.**
   ```sql
   begin;
   select set_config('request.jwt.claims',
                     '{"sub":"PASTE-USER-ID-HERE","role":"authenticated"}', true);
   select public.delete_my_account(false);
   commit;
   ```
   If it answers `This account still has … file(s) in Storage`, step 2 missed some. Nothing was deleted. Remove them and run it again.

If they sign in with Apple, also tell them to take Lore off in iOS Settings → their name → Sign in with Apple: nothing here can revoke it without their code.

Don't delete the user from Authentication → Users instead. That removes the login and may leave their nights, photos and files behind.

## Undo

This removes the feature from the database. It can't bring back an account that was already deleted.

```sql
begin;
drop function if exists public.delete_my_account(boolean);
drop function if exists public.list_my_account_files();
drop policy if exists lore_account_files_select_own on storage.objects;
drop policy if exists lore_account_files_delete_own on storage.objects;
notify pgrst, 'reload schema';
commit;
```

The app keeps working. The button goes back to "Deleting accounts isn't switched on yet."

## Not verified

- **The SQL had not been run** against any database when this was written. It has been applied to the live database since (see Status above). There is no local Postgres on the machine that wrote it, and applying SQL is Noah's step. The migration's self-test is the first real run: it either passes or stops the paste with nothing installed.
- **The delete has not been tried end to end**, for the same reason. Step 3 above is that test.
- **The Swift compiles** (`xcodebuild … build` for the iOS Simulator passed). The screens have not been looked at in a running app.
- **Only this branch was read.** Tables that exist on other branches (likes and comments, crash reporting) could not be checked. They are covered if they follow the naming rule above; run the query in [When a table is added](#when-a-table-is-added) after those merge.
