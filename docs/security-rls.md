# Locking down the database (RLS)

Migration: `supabase/migrations/20261208050000_rls_policies.sql`
App changes: `LoreApp/SupabaseAPI.swift` (same PR)

## Why

The anon key ships inside the app, so anyone can extract it. Before this change, that key could:

- read every user's phone number and invite code,
- turn any invite code into the inviter's user id (`inviter_for_code`),
- read every night, stop and photo, and
- write rows as other users.

Invite codes were a name prefix plus four digits. That is only 10,000 possibilities per prefix, so a script could find valid codes in minutes.

## What each rule protects

**Every public table** has row level security switched on. If a table isn't listed below, the app gets no access to it. Nothing reads or writes it until someone adds a rule on purpose.

**users**
- Anonymous visitors (no login) can't read or write anything.
- You can read only your own row. Your phone and invite code are still visible to you.
- You can create only your own row, and only with `id`, `username`, `phone` and `invite_code`. The server replaces the invite code (see "Invite codes" below).
- You can edit only `display_name`, `bio`, `taste_tags` and `avatar_url` on your own row. You can't write your phone, username or invite code: the phone goes through `set_my_phone` and the username through `change_username` (20261229110000, once applied), which hold the rules, and the invite code never changes.

**public_profiles** (new view)
- Logged-in users can see `id`, `username`, `display_name` and `avatar_url` for every user, and nothing else. Search and feed author names use this view. Anonymous visitors can't read it.

**nights / stops / night_photos**
- You can read a night when it's yours, when you follow its owner, or when you're tagged on it (once friend-tagging exists). One function, `can_see_night`, decides this.
- You can create and edit only your own nights, and you can't move a night to another user. Nobody can delete from the table directly.
- Four functions, once `20261215171341_leave_delete_night.sql` is applied. None of them says anything about a night that isn't there, is private or blocked, or that you were never on: the answer is the same for all of those.
  - `delete_night(id)` deletes your own night and everything on it. Friends' own nights stay, unlinked from it.
  - `leave_night(id)` removes your tags from someone else's night and unlinks your own night there. Until you rejoin, nothing puts you back: a tag from the owner is skipped without an error (as a tag across a block is), an invite link for the night answers `invalid`, and no stop of yours is linked with that night again.
  - `rejoin_night(id)` puts your tags, your copy and your links back. Only you can do it, and only while the night is public, there is no block, and you can see the owner's account.
  - `my_left_nights()` lists the nights you left and could rejoin now. Nobody else can read who left a night.
- After you leave a night, you can read it only if you follow its owner, as any follower can. Your likes and comments on it stay, and you can always read and delete your own. The owner's typed "with" text isn't changed, so it can still name you.
- You can add stops and photos only to your own nights. Stops and photos can't be edited or deleted from the app.

**follows**
- You can follow, unfollow and list only your own follows. You can't follow yourself, and you can't list who follows other people.
- Suggested follows (`suggested_follows`, migration `20261213235415_engagement_core.sql`) show a count of mutual friends, and 1 mutual friend is enough to be suggested ("1 mutual friend"). The count never names anyone, but if you have only one friend who could link you to that person, "1 mutual friend" tells you that a follow exists between them. Private accounts you don't follow are left out of the count, so their follows and followers never show up this way. Ben chose this on Dec 13 over requiring 2 or more mutual friends.

**invites**
- The app has no direct access. `redeem_invite` writes the row on the server.

**Functions the app calls**
- `code_is_valid(code)`: anyone can call it. It returns only yes or no, never a user id, and returns false on any error.
- `username_is_available(name)`: anyone can call it. An empty name returns false.
- `redeem_invite(code)`: logged-in users only. It runs right after signup, finds the inviter, records the invite, and makes the new user follow the inviter. The follow goes one way only. If the inviter's account is private it sends a follow request instead, and across a block it does neither (`20261228200000_invite_private_accounts.sql`).
- `match_contacts(phones)`: logged-in users only. Exact matches, at most 300 numbers, and numbers with fewer than 7 digits are ignored. It never returns anyone's stored phone number. Since 20261211180000 (BB-16) each row also has `matched_phone`, which is the caller's own input number that matched, as they sent it, so the app can leave that contact out of the invite list. It still answers "is this exact number registered?", so someone with an account can check whether a number they already know uses Lore. It doesn't reveal anything else about that person.
- `inviter_for_code` is deleted.

**Profile insert trigger**
- A profile can be created only if an invite row exists for that user, which means `redeem_invite` must already have succeeded.
- **Debug `LOREDEV` signups fail once this trigger exists.** The app skips `redeem_invite` for the dev code, so the profile insert is rejected. To test signups, use a real invite code.
- The same rule applies to profiles added from the dashboard. Insert the `invites` row first.

**Invite codes**
- Four-digit codes could be brute-forced. The trigger now ignores the code the app sends and writes a random 20-character code (about 100 bits). The app caches the code the server returns.
- Existing users keep their old short codes, which can still be guessed. To replace them, run this separately. Any code someone has already shared will stop working:
  ```sql
  update public.users
  set invite_code = upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 20))
  where length(invite_code) < 16;
  ```

**Storage**
- `avatars` and `night-photos`: a logged-in user can upload only inside a folder named with their own user id. Only avatars can be overwritten. Anonymous users can't upload.
- The migration drops write policies on those two buckets that allow anyone (`true`) or anonymous users. That includes catch-all policies with no bucket check, because those apply to every bucket. It also drops open read policies on `night-photos`. It lists anything it dropped or kept in NOTICE and WARNING lines. Policies for other buckets aren't dropped.
- Reading from `night-photos` is allowed for the folder owner, or for anyone who can see the night named by the second folder. A second folder that isn't a night id can only be read by its owner.
- **While the bucket is public, the read rule does nothing.** A public bucket serves every file to anyone with the URL and ignores read policies. See "make night photos private" below.

## What breaks for older app builds

After the migration runs, any build without this PR's Swift changes will:

- **show no author names in the feed.** The old feed query loads authors through `users(username)`, and that now returns only your own row. This is fixed once this PR's build is the one people have.
- fail every signup (`inviter_for_code` is gone and the profile insert needs an invite),
- return nothing from search and contact matching, and
- fail sign-in on a fresh login (it read `users` anonymously).

The new build needs the migration (it calls the new functions). Run the migration as close to the release as you can.

The feed's `user_id` filter is unchanged. Showing tagged nights in the feed is another branch.

## Before you apply: take a snapshot

The migration deletes the old `code_is_valid` and `inviter_for_code` and every old policy on these tables. **Their old definitions can't be recovered afterwards.** Run each query below in the SQL editor and save the results (download CSV) before you run the migration.

```sql
-- 1. Bodies of every function this migration drops or replaces
select p.oid::regprocedure as signature, pg_get_functiondef(p.oid) as definition
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in ('code_is_valid', 'inviter_for_code', 'redeem_invite',
                    'username_is_available', 'match_contacts', 'can_see_night',
                    'users_require_invite');

-- 2. Every policy on public tables and on storage.objects
select schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check
from pg_policies
where schemaname = 'public' or (schemaname = 'storage' and tablename = 'objects')
order by schemaname, tablename, policyname;

-- 3. Which tables had RLS on
select c.relname, c.relrowsecurity, c.relforcerowsecurity
from pg_class c
where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p')
order by c.relname;

-- 4. Table grants for the client roles
select table_name, grantee, privilege_type
from information_schema.role_table_grants
where table_schema = 'public' and grantee in ('anon', 'authenticated', 'PUBLIC')
order by table_name, grantee, privilege_type;

-- 5. Bucket settings
select id, public from storage.buckets;
```

Also run these two checks:

```sql
-- invites.invitee_id and follows.follower_id must NOT reference public.users.
-- redeem_invite runs before the profile row exists. If invitee_id references
-- public.users, every signup fails. If follower_id does, the inviter follow is
-- skipped (logged as a warning).
select conrelid::regclass as tbl, conname, pg_get_constraintdef(oid)
from pg_constraint
where contype = 'f' and conrelid in ('public.invites'::regclass, 'public.follows'::regclass);

-- invite_code must hold 20 characters.
select data_type, character_maximum_length
from information_schema.columns
where table_schema = 'public' and table_name = 'users' and column_name = 'invite_code';
```

## How to apply

1. Take the snapshot above.
2. Open the Supabase dashboard, go to the SQL editor, paste the whole migration file, and run it. It runs as one transaction, so if any statement fails, nothing changes.
3. Read the output for `NOTICE` and `WARNING` lines. They list storage policies that were dropped or kept, and tables with policies this file doesn't manage.
4. The file can safely be run again. **Re-run it after friend-tagging creates `night_tags`.** That adds the tag rule (only the night's owner can tag), and tagged users can then read the night.
5. A re-run keeps the block rules from `20261208091000_report_block.sql` (see `docs/report-block.md`). A copy of this file from before that change drops them; if you run an old copy, run the report-and-block file again afterwards.

### Separate manual step: make night photos private

`supabase/migrations/20261217220000_night_photos_bucket_private.sql`, by hand, in the SQL editor as postgres. Tests: `supabase/tests/night_photos_bucket_private.sql`. Avatars stay public; `night-cards` is private already.

The app asks for signed links that last an hour, signs them again while a screen is open, and leaves out a photo Storage won't sign. Builds made from main after #159 (merged Dec 17 2026) sign on every screen, so the step works before or after they are installed. Older ones load photos outside the feed (those from before Dec 9, the feed too) by public link, and show grey tiles there afterwards. The App Clip gets its cover from `clip-night`, which signs it. The web pages, notifications and the share extension show no night photos.

**1. Check the read rules first.** Both queries only read. All six rows must say `ok`:

```sql
select w.name,
       case when p.policyname is null then 'MISSING'
            when p.permissive <> w.kind then 'WRONG KIND'
            else 'ok' end as status
from (values
  ('lore_night_photos_select',                'PERMISSIVE'),
  ('lore_blocks_hide_night_photos',           'RESTRICTIVE'),   -- 20261208091000
  ('lore_private_accounts_hide_night_photos', 'RESTRICTIVE'),   -- 20261208120000
  ('lore_private_nights_hide_files',          'RESTRICTIVE'),   -- 20261210205340
  ('lore_private_nights_hide_files_anon',     'RESTRICTIVE'),   -- 20261210205340
  ('lore_night_owner_hides_night_photos',     'RESTRICTIVE')    -- 20261217230000
) as w(name, kind)
left join pg_policies p
  on p.schemaname = 'storage' and p.tablename = 'objects' and p.policyname = w.name;
```

If one is missing, stop and apply the migration named beside it (`lore_night_photos_select` is from `20261208050000`; don't re-run that file, create only that policy from it).

This lists every other rule that lets someone read files. None may cover `night-photos`, beyond a person's own folder:

```sql
select policyname, cmd, roles, qual from pg_policies
where schemaname = 'storage' and tablename = 'objects'
  and permissive = 'PERMISSIVE' and cmd in ('SELECT', 'ALL')
  and policyname <> 'lore_night_photos_select';
```

**2. Run the migration file.**

**3. Check it.** `select id, public from storage.buckets;` says `night-photos` false, `night-cards` false, `avatars` true, and any other bucket is one you know. Then, in the app: your own photos, a friend's, a new upload, Share. A photo's old public link with `?check=1` on the end answers with an error in a signed-out browser. (Without it, a cached copy can answer for a while.)

**Undo:** `update storage.buckets set public = true where id = 'night-photos';`. No file, row or rule changes either way.

**What a signed link doesn't do:** one already handed out works until its hour is up, even if the night goes private meanwhile.

## How to test

Use the SQL editor. Replace the ids with real ones: A is a user, B is someone A follows, C is someone A does not follow. Each block ends with `rollback`, so nothing is saved.

```sql
-- Anonymous visitor
begin;
set local role anon;
select public.code_is_valid('NOT-A-CODE');        -- false
select public.username_is_available('');          -- false
select public.username_is_available('someone_new_123'); -- true
select * from public.users;                        -- ERROR: permission denied
rollback;

-- Logged in as A
begin;
select set_config('request.jwt.claims', '{"sub":"<A_ID>","role":"authenticated"}', true);
set local role authenticated;
select id, phone, invite_code from public.users;   -- only A's row
select count(*) from public.public_profiles;       -- everyone
select count(*) from public.nights where user_id = '<B_ID>';  -- B's nights
select count(*) from public.nights where user_id = '<C_ID>';  -- 0
select public.can_see_night('<A_NIGHT_ID>');       -- true
select public.can_see_night('<C_NIGHT_ID>');       -- false
select * from public.match_contacts(array['<B_PHONE>', '123']); -- B, without B's stored phone (matched_phone is the '<B_PHONE>' sent)
select * from public.invites;                      -- ERROR: permission denied
rollback;

-- Logged in as A: writes that must fail (run one at a time; each error ends the block)
begin;
select set_config('request.jwt.claims', '{"sub":"<A_ID>","role":"authenticated"}', true);
set local role authenticated;
insert into public.follows (follower_id, following_id) values ('<A_ID>', '<A_ID>');  -- violates policy
-- update public.users set phone = '1' where id = '<A_ID>';                         -- permission denied
-- update public.nights set user_id = '<B_ID>' where id = '<A_NIGHT_ID>';           -- violates policy
-- insert into public.stops (night_id, name, category, highlight) values ('<C_NIGHT_ID>', 'x', 'food', false); -- violates policy
rollback;
```

In the app (new build):

1. Sign up with a friend's real code. The profile is created, you follow the friend, and your invite code is 20 characters.
2. Sign up with a made-up code. You get an error.
3. Sign out, then sign in again.
4. In the feed, author names and photos show.
5. Search and contact suggestions work and show no phone numbers.
6. Post a night with stops and photos, then change your avatar.
7. Make the bucket private (manual step above) and check that feed photos still load.
8. Try a Debug signup with `LOREDEV`. It fails, which is expected.

## Rollback

**Rolling back reopens the data.** Anyone holding the anon key could again read every phone number and invite code and write as other users. Do it only to get the app working again, and plan to re-apply.

The old function bodies and old policies can't be restored from the migration. You need the snapshot you took. If you skipped it, they are gone.

```sql
begin;
drop trigger if exists users_require_invite on public.users;

-- Reopens these tables to everyone holding the anon key.
alter table public.users        disable row level security;
alter table public.invites      disable row level security;
alter table public.follows      disable row level security;
alter table public.nights       disable row level security;
alter table public.stops        disable row level security;
alter table public.night_photos disable row level security;
grant all on public.users, public.invites, public.follows,
             public.nights, public.stops, public.night_photos
  to anon, authenticated;
commit;
```

Then, from the snapshot:

- re-create the old `code_is_valid` and `inviter_for_code` (snapshot 1),
- re-create the old policies (snapshot 2), including the storage ones, and drop the `lore_*` storage policies,
- turn RLS back off for any other table that had it off before (snapshot 3), and
- set `storage.buckets.public` back if you changed it (snapshot 5).

If the new app build is live, keep `public_profiles`, `redeem_invite`, `username_is_available` and `match_contacts`, because the new app calls them.
