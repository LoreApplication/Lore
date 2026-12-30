# Friend profiles, follow requests and private accounts (CB-36)

You can open someone else's profile, an account can be made private, and following a private account sends a request the owner accepts or declines.

**Status:** the code is merged to `main` (#43), and the migration is applied to the live database (it is in the live migration history read on Dec 9, 2026; see [migration-history-repair.md](migration-history-repair.md)). Without the SQL, the app still works: following is immediate for everyone as it is today, a friend's profile shows their name and photo only, and the Private account switch is greyed out and says "Couldn't load this setting. Open Profile again to retry."

Migration: `supabase/migrations/20261208120000_friend_profiles.sql`

## What people see

- **A friend's profile.** Tap a person's photo or name in the feed, in Find friends, in "Suggested for you", in Follow requests, or on a tag chip on a night. Their page shows name, @username, photo, bio, taste tags, a Follow button, and the nights you are allowed to see. Your own Profile tab is unchanged: it is still where you edit and change settings.
- **Private account.** Settings → Who can see what → **Private account** switch. On: new followers need your OK. Off: anyone can follow you straight away, as today.
- **Follow requests.** Settings → Who can see what → **Follow requests**, and Activity. "Asking to follow you" has Accept and Decline. "Sent by you" has Cancel. A number on the row says how many are waiting for you.
- **The Follow button has three states.** Follow → **Following** (public account) or **Requested** (private account). Tapping Requested takes the request back.

## Noah: what to run

0. **Apply PR #62 first** (and `report_block`, which is already live). This file refuses to run without #62.
1. Open the Supabase SQL editor for the Lore project. Open `supabase/migrations/20261208120000_friend_profiles.sql`, copy the **whole file**, paste it, and press Run. Run it as postgres, which is the editor's default.
2. It is one transaction. If anything fails, nothing changes; send Ben the red error text. "canceling statement due to lock timeout" only means the database was busy: run it again.
3. When it works, the result is a 11-row checklist. Read every line (next section).
4. It is safe to run again at any time.

### Reading the checklist

| # | Check | What you want |
|---|---|---|
| 1 | Private account setting (users.is_private) | `ok` |
| 2 | Follow requests table | `ok` |
| 3 | A private account's nights are hidden from non-followers | `ok` |
| 4 | A private account's stops are hidden from non-followers | `ok` |
| 5 | A private account's photos are hidden from non-followers | `ok` |
| 6 | A private account can't be followed without a request | `ok` |
| 7 | Only the Private account switch changes the setting | `ok` |
| 8 | A private account's photo files can't be signed by non-followers | `ok` |
| 9 | People can switch their account to private | `ok` |
| 10 | Night photo links | `ok`, or the NOTE below |
| 11 | Blocking someone also cancels waiting follow requests | `ok` |

What the other answers mean:

- **`MISSING: run this file again`** on any line: something didn't install. Run the file again. If it says the same thing, tell Ben.
- **`NOT ENFORCED: row level security is off on public.<table>`** on lines 3, 4 or 5: the rule is installed, but Postgres ignores rules on a table until row level security is switched on for it, and this file never switches it on for a table it didn't create. That switch is `supabase/migrations/20261208050000_rls_policies.sql` (see `docs/security-rls.md`). Apply that, then run this file again.
- **`NOT YET`** on line 9: it follows from lines 3 to 6. While any of them isn't `ok`, the database refuses to make an account private and the app says "Couldn't change your privacy setting. Try again." Nobody can be told they are private while they aren't. Everything else (friend profiles, following) works in the meantime.
- **`NOTE: the night-photos bucket is public`** on line 10: a photo's web link opens for anyone who has the link, private account or not. That is the "make night photos private" step in `docs/security-rls.md`, not part of this file. The rows that list a private account's photos are still hidden (line 5), so a non-follower has no way to learn the links from the app.

To see the checklist again later without re-running the file, copy the last query in the migration (everything under "9. The checklist") and run it on its own.

### If you ever re-run `20261208050000_rls_policies.sql`

That file drops every rule on `nights`, `stops` and `night_photos` when it runs, including the three from this file. **Run this file again straight after it.** Until you do, private accounts' nights are visible to their non-followers under whatever the other rules allow, and the checklist's line 9 goes back to NOT YET so nobody new can go private. The trigger that blocks following a private account is not a rule on those tables and survives either way.

## Verify a private account with two users

You need two accounts: **A** goes private, **B** is someone who does not follow A yet. A needs at least one night with a stop (a photo too, if you want to check photos).

### In the app

1. **A:** Profile → switch **Private account** on. It stays on. (If it flips back and says "Couldn't change your privacy setting. Try again.", checklist line 9 is not `ok`.)
2. **B:** Find friends → search for A → **Follow**. The button says **Requested**, not Following.
3. **B:** tap A's name. The page shows A's name, photo, bio and taste tags, a "Private account" line with a lock, and "Request sent. Their nights show up here once they accept." **No nights.** B's feed has none of A's nights either.
4. **A:** Profile → **Follow requests** shows 1. Open it: B is under "Asking to follow you".
5. **A:** tap **Accept**. B leaves the list.
6. **B:** open A's profile again. The button says **Following** and A's nights are there. Pull the feed to refresh: A's nights are in it.
7. **B:** on A's profile tap **Following** → the app asks "Unfollow @A?" and warns that A is private → **Unfollow**. A's nights are gone again.
8. **B:** tap **Follow** (Requested), then tap **Requested** to cancel. Or Profile → Follow requests → "Sent by you" → **Cancel**. A's Follow requests list is empty again.
9. **B:** tap **Follow** once more. **A:** Follow requests → **Decline**. B's button goes back to Follow the next time B opens the page. B is not told.
10. **Going public again.** B sends one more request. A switches **Private account** off. B is now following A without A accepting anything: going public accepts everyone who was waiting.

### In the SQL editor

This asks the database directly, as B, so it proves the rules and not just the screens. Nothing is saved: every block ends with `rollback`.

First get the two ids (run as you normally would):

```sql
select id, username, is_private from public.users where username in ('A_USERNAME', 'B_USERNAME');
```

Then, **while B's request is still waiting** (after step 2 above), replace `<A_ID>` and `<B_ID>` everywhere and run the whole block. The result is the one row from the last `select`.

```sql
begin;
-- Remember A's nights before stepping into B's shoes.
select set_config('lore.a_nights',
                  coalesce((select string_agg(id::text, ',') from public.nights where user_id = '<A_ID>'), ''), true);
select set_config('lore.a_night_count',
                  (select count(*)::text from public.nights where user_id = '<A_ID>'), true);
-- From here on, the database treats us as B using the app.
select set_config('request.jwt.claims', '{"sub":"<B_ID>","role":"authenticated"}', true);
set local role authenticated;
select
  current_setting('lore.a_night_count') as nights_a_has,
  (select count(*) from public.nights where user_id = '<A_ID>') as nights_b_sees,
  (select count(*) from public.stops
    where night_id::text = any (string_to_array(current_setting('lore.a_nights'), ','))) as stops_b_sees,
  (select count(*) from public.night_photos
    where night_id::text = any (string_to_array(current_setting('lore.a_nights'), ','))) as photos_b_sees,
  (select count(*) from public.follow_requests) as requests_b_sees,
  (select is_private from public.friend_profile('<A_ID>')) as a_is_private,
  (select i_requested from public.friend_profile('<A_ID>')) as b_has_asked;
rollback;
```

| When | nights_a_has | nights_b_sees | stops_b_sees | photos_b_sees | requests_b_sees | a_is_private | b_has_asked |
|---|---|---|---|---|---|---|---|
| B's request is waiting | 1 or more | **0** | **0** | **0** | 1 (B's own) | true | true |
| After A accepts | same | same as nights_a_has | A's stops | A's photos | 0 | true | false |
| After B unfollows | same | **0** | **0** | **0** | 0 | true | false |

If the "waiting" row shows anything other than 0 for nights, stops or photos, stop and tell Ben, and look at checklist lines 3 to 5.

Two more, to prove B can't get in by the side door. Run each block on its own. Each **should fail** with the error shown; that is the pass.

```sql
-- B tries to follow A directly, skipping the request.
begin;
select set_config('request.jwt.claims', '{"sub":"<B_ID>","role":"authenticated"}', true);
set local role authenticated;
insert into public.follows (follower_id, following_id) values ('<B_ID>', '<A_ID>');
-- ERROR: This account is private. Send a follow request instead.
rollback;
```

```sql
-- B tries to write a request row by hand, or approve their own.
begin;
select set_config('request.jwt.claims', '{"sub":"<B_ID>","role":"authenticated"}', true);
set local role authenticated;
insert into public.follow_requests (requester_id, target_id) values ('<A_ID>', '<B_ID>');
-- ERROR: permission denied for table follow_requests
rollback;
```

After an error the editor may leave the transaction open. Run `rollback;` on its own before the next block.

## What a pending request is not allowed to see

Someone whose request is still waiting has no follow, so the database treats them exactly like a stranger. They **cannot** see, in the app or by asking the database directly:

- the private account's nights (titles, dates, scores, notes, who-with)
- the stops on those nights (places, order, ranks, coordinates)
- the photos on those nights or stops, or get a signed link to the photo files
- the tags, likes and comments on those nights (those were already limited to the owner and followers)
- the private account's nights in their feed
- anyone else's follow requests. They see only the one they sent.

They **can** see what every signed-in person can see of any account: name, @username, photo, bio, taste tags, that the account is private, and that their own request is waiting. They can cancel it.

Sending a request gives no access at all. Only **Accept** does, or the owner switching back to public.

## Things worth knowing

- **Public accounts are untouched.** Following a public account is immediate, exactly as before. The new rules only ever narrow what a private account shows; for a public account they pass everything through, so every read that works today keeps working. A public account's nights are still shown to followers only: this does not open anyone's nights to non-followers.
- **Existing followers stay.** Going private does not remove anyone who already follows you. There is no "remove a follower" yet.
- **Tags don't open a private night.** If a private account tags you on a night and you don't follow them, you can't open that night. You'd have to follow them like anyone else.
- **Invite codes.** Someone who signs up with a private account's own invite code follows them straight away, as invites always have. Handing out your code is the OK.
- **Older builds.** An app build from before this change tries to follow directly. For a private account it gets "This account is private. Send a follow request instead." and no follow. Public accounts work as before.
- **Deleting an account** removes its follow requests in both directions (they are tied to the login and go with it). Nothing in `docs/delete-account.md` needs changing.
- **Never in the profile data:** phone, email, invite code.

## Two things that depend on other branches

- **PR #62 (`claude/db-review`) must be applied first.** The follows trigger from `20261208091000_report_block.sql` refuses any follow written while someone else is signed in. Accepting a request is exactly that: A writes "B follows A". Without #62, **Accept fails**, and so does switching a private account back to public while requests are waiting. #62 keeps the block check and drops only that identity check. This file now checks for it and stops with a plain message ("Apply PR #62 ... first") before changing anything.
- **Blocks.** `request_follow` refuses when either person has blocked the other, `friend_profile` returns no row in that case, blocking also deletes any waiting request between the two, and accepting or switching to public skips blocked people instead of failing.
- **Row level security on the main tables.** See NOT ENFORCED above. Private accounts only turn on once `20261208050000_rls_policies.sql` is live.

## Undo

This removes the feature from the database. **Every private account becomes public again and every waiting request is lost.** Follows that came from accepted requests stay. The app goes back to its "not switched on yet" behaviour by itself.

```sql
begin;
drop policy if exists private_accounts_hide_nights on public.nights;
drop policy if exists private_accounts_hide_stops on public.stops;
drop policy if exists private_accounts_hide_night_photos on public.night_photos;
drop policy if exists lore_private_accounts_hide_night_photos on storage.objects;
drop trigger if exists private_accounts_follow_gate on public.follows;
drop trigger if exists private_accounts_is_private_guard on public.users;
drop function if exists public.request_follow(uuid);
drop function if exists public.accept_follow_request(uuid);
drop function if exists public.set_account_private(boolean);
drop function if exists public.friend_profile(uuid);
drop function if exists public.friend_profiles_follows_gate();
drop function if exists public.friend_profiles_is_private_guard();
drop function if exists public.friend_profiles_enforced();
drop function if exists public.friend_profiles_can_view_night(uuid);
drop function if exists public.friend_profiles_can_view(uuid);
drop function if exists public.friend_profiles_is_private(uuid);
drop table if exists public.follow_requests;
alter table public.users drop column if exists is_private;
notify pgrst, 'reload schema';
commit;
```
