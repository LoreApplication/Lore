# Report and block (CB-32)

People can report a night, a comment or an account, and block another account.

**Status:** the code is merged to `main` (#37), and the migration is applied to the live database (it is in the live migration history read on Dec 9, 2026; see [migration-history-repair.md](migration-history-repair.md)). Without the SQL, the app behaves as it did before, except that Report answers "Reporting isn't switched on yet." and Block answers "Blocking isn't switched on yet."

**Not verified:** when this was written, the app built, but nobody had tapped through it in a simulator, and the SQL had never been run against a database (there was none to run it on). It has been applied to the live database since (see Status above), but the two-account test below is still the check that it works. It has been reviewed several times by reading, which is not the same thing. The two-account test below is the first real run. Do it before telling anyone the feature is live.

## Contents

- [What people see](#what-people-see)
- [What a block does](#what-a-block-does)
- [Noah: switch it on](#noah-switch-it-on)
- [Get told when a report arrives](#get-told-when-a-report-arrives)
- [Noah: review reports](#noah-review-reports)
- [Noah: test with two accounts](#noah-test-with-two-accounts)
- [Things to know](#things-to-know)
- [For whoever adds comments](#for-whoever-adds-comments)
- [Undo](#undo)

## What people see

| Where | What is new |
|---|---|
| A friend's night in the feed | A "…" button next to Share with **Report night** and **Block @name**. |
| A friend's night opened from the map | The same "…" button beside the score. |
| A person in Find Friends (search results and contact suggestions) | A "…" button with **Report account** and **Block @name**. |
| A comment | Its "…" and a long press on the row: **Report comment** and **Block @name**. A block takes their comments off the thread at once. |
| Anyone's profile | A "…" at the top right: **Report account** and **Block @name**. A block switches the page to "You blocked @name." |
| Report | A sheet: pick Spam, Harassment, Inappropriate content or Something else, add a note if you want, **Send report**. While it sends, the button says "Sending…" with a spinner and the sheet can't be closed. If it fails, a box says "Your report wasn't sent." with the reason, and the button says **Try again**. Once it's in, the page shows a check and "Report sent", and offers **Block @name**, which asks "Block @name?" (Block or Cancel) before it blocks. |
| Block | A confirmation that says what blocking does. After it, that person's nights leave your feed and they leave Find Friends. |
| Profile → gear (Settings) → Privacy | **Blocked people**: everyone you've blocked, each with **Unblock**. |

The menu never shows on your own nights, on the sample cards a logged-out person sees, or on your own row.

## What a block does

It works both ways, whoever did the blocking:

- The two people stop following each other, and neither can follow the other again.
- Neither can tag the other on a night.
- Each one's nights, stops and photos are hidden from the other.
- Each one's tags, likes and comments are hidden from the other.
- A blocked person's tag, like or comment on the blocker's night is hidden from **everyone**, so it doesn't sit there for the blocker's friends to read while the blocker can't see it.
- Neither can like or comment on the other's nights.

The blocked person is not told. They can work it out, because following stops working.

**Unblocking** removes the block and brings hidden things back. It does **not** bring the follows back; each person has to follow again.

The app hides blocked people in its own queries, and the database enforces every rule above by itself. Someone using an old build, or calling the database directly with the key from the app, gets the same result.

## Noah: switch it on

File: `supabase/migrations/20261208091000_report_block.sql`

### 1. Before you start

- Run the other migrations first if you can. This one works without them, but it attaches rules to their tables, and it can only do that for tables that exist:
  - `20261208050000_rls_policies.sql` (turns on row level security; see `docs/security-rls.md`)
  - `20261208060000_night_tags.sql` (friend tags)
  - `20261208080000_night_likes_comments.sql` (likes and comments, when that PR is merged)
- If one of those isn't applied yet, run this file anyway, then **run it again** after you apply the other one. Running it twice is safe.
- Nothing here deletes data, and no existing rule is dropped or changed.

### 2. Run it

1. Open the Supabase dashboard for the project, then **SQL Editor**, then **New query**.
2. Open `supabase/migrations/20261208091000_report_block.sql`, copy the **whole file**, and paste it in.
3. Press **Run**. It runs as one transaction: if anything fails, nothing changes.

### 3. What you should see

A table with eleven rows. This is what "it worked" looks like:

| check | result |
|---|---|
| Blocks table | ok |
| Reports table | ok |
| Blocked people's nights are hidden | ok |
| Blocked people's stops are hidden | ok |
| Blocked people's photos are hidden | ok |
| Blocked people can't follow each other | ok |
| Blocked people's tags are hidden | ok |
| Blocked people can't tag each other | ok |
| Blocked people's likes are hidden | ok |
| Blocked people's comments are hidden | ok |
| Blocked people can't open each other's photo files | ok |

### 4. Reading the checklist

| The result says | It means | What to do |
|---|---|---|
| `ok` | The rule is in place and working. | Nothing. |
| `SKIPPED: public.… does not exist yet` | That table's migration hasn't been applied, so there was nothing to attach the rule to. | Apply that migration, then run this file again. Expected today for likes and comments. |
| `NOT ENFORCED: row level security is off on public.…` | The rule was added, but that table has no row level security yet, so the database isn't hiding anything on it. The app still hides blocked people on its own. | Apply `20261208050000_rls_policies.sql` (read `docs/security-rls.md` first), then run this file again. |
| `MISSING` | Something didn't get created. | Run the file again. If it still says MISSING, tell Ben and include the line. |

If you see a red error instead of a table, nothing was changed. If the error says `canceling statement due to lock timeout`, the database was busy for a moment: run the file again. For any other error, send Ben the text.

If the editor warns that the query has destructive operations, that is the `drop policy` and `drop trigger` lines. They only remove this file's own rules, so that a re-run can put them back. Confirm and run.

### 5. Check it any time

This is the checklist on its own. Run it whenever you want to confirm the rules are still there, for example after running any other migration.

```sql
with rules(ord, tbl, what, names) as (
  values
    (3, 'nights',         'Blocked people''s nights are hidden',   array['blocks_hide_nights']),
    (4, 'stops',          'Blocked people''s stops are hidden',    array['blocks_hide_stops']),
    (5, 'night_photos',   'Blocked people''s photos are hidden',   array['blocks_hide_night_photos']),
    (7, 'night_tags',     'Blocked people''s tags are hidden',     array['blocks_hide_night_tags']),
    (9, 'night_likes',    'Blocked people''s likes are hidden',    array['blocks_hide_night_likes', 'blocks_no_write_night_likes']),
    (10, 'night_comments', 'Blocked people''s comments are hidden', array['blocks_hide_night_comments', 'blocks_no_write_night_comments'])
)
select x."check", x.result
from (
  select 1 as ord, 'Blocks table' as "check",
         case when (select c.relrowsecurity from pg_class c where c.oid = to_regclass('public.blocks'))
              then 'ok' else 'MISSING: run this file again' end as result
  union all
  select 2, 'Reports table',
         case when (select c.relrowsecurity from pg_class c where c.oid = to_regclass('public.reports'))
              then 'ok' else 'MISSING: run this file again' end
  union all
  select r.ord, r.what,
         case
           when to_regclass('public.' || r.tbl) is null
             then 'SKIPPED: public.' || r.tbl || ' does not exist yet. Run this file again after its migration.'
           when (select count(*) from pg_policies p
                 where p.schemaname = 'public' and p.tablename = r.tbl
                   and p.policyname = any (r.names)) < cardinality(r.names)
             then 'MISSING: run this file again'
           when not (select c.relrowsecurity from pg_class c where c.oid = to_regclass('public.' || r.tbl))
             then 'NOT ENFORCED: row level security is off on public.' || r.tbl
                  || '. Apply 20261208050000_rls_policies.sql, then run this file again.'
           else 'ok'
         end
  from rules r
  union all
  select 6, 'Blocked people can''t follow each other',
         case when exists (select 1 from pg_trigger g
                           where g.tgrelid = to_regclass('public.follows')
                             and g.tgname = 'blocks_no_follow' and not g.tgisinternal)
              then 'ok' else 'MISSING: run this file again' end
  union all
  select 8, 'Blocked people can''t tag each other',
         case
           when to_regclass('public.night_tags') is null
             then 'SKIPPED: public.night_tags does not exist yet. Run this file again after its migration.'
           when exists (select 1 from pg_trigger g
                        where g.tgrelid = to_regclass('public.night_tags')
                          and g.tgname = 'blocks_no_tag' and not g.tgisinternal)
             then 'ok'
           else 'MISSING: run this file again'
         end
  union all
  select 11, 'Blocked people can''t open each other''s photo files',
         case when exists (select 1 from pg_policies p
                           where p.schemaname = 'storage' and p.tablename = 'objects'
                             and p.policyname = 'lore_blocks_hide_night_photos')
              then 'ok' else 'MISSING: the Storage rule was not added. Tell Ben.' end
) x
order by x.ord;
```

### 6. One setting to leave alone

The file creates a schema called `lore_private` for its yes/no helpers. In the dashboard under **Settings → API → Exposed schemas**, never add `lore_private`. While it is not on that list, nobody can call those helpers to ask "has X blocked Y?".

## Get told when a report arrives

The Terms and App Review were told reports are handled within 24 hours. This sends a push to the accounts you choose when a report is filed, and one reminder if it's still open after 20 hours. The push says "A report is waiting." or "A report has been waiting for more than 20 hours.", never who, what or how many. It isn't on until you do these steps, in this order.

1. **Check that pushes work for you.** Each account that will be told needs notifications on in Lore on its phone. `docs/push-notifications.md`, step 6, sends a test push.
2. **Apply the migration.** SQL Editor → New query → paste all of `supabase/migrations/20261229111000_report_alerts.sql` → Run. "Success. No rows returned" is what you want. A red error means nothing was changed.
3. **Redeploy the function**, from the repo folder on a computer with the Supabase CLI:

   ```sh
   supabase functions deploy push-notify --no-verify-jwt --project-ref uuvmkntzriiwnrqbjdtg
   ```
4. **Choose the accounts.** SQL Editor, with your real Lore usernames:

   ```sql
   insert into lore_private.report_alert_accounts (user_id)
   select id from public.users where username in ('NOAH_USERNAME', 'BEN_USERNAME')
   on conflict do nothing;

   -- Who is told, and on how many phones. 0 phones means that account hears nothing.
   select u.username, count(t.token) as phones
   from lore_private.report_alert_accounts a
   join public.users u on u.id = a.user_id
   left join public.device_tokens t on t.user_id = a.user_id
   group by u.username;
   ```
5. **Check it.** A report older than 20 hours is due for its reminder right away, so with one open:

   ```sql
   select lore_private.send_report_alerts();  -- true: something is due and push-notify was asked
   ```

   `false` the first time means nothing is due, no chosen account has a phone, or the `push_webhook_secret` in Vault is missing. After `true`, the push arrives in a few seconds. Run it again a minute later: `false` means it was sent and written down. Still `true` means Apple didn't take it for any phone; the reason is in Edge Functions → push-notify → Logs.
6. **Check the clock.** `select schedule, active from cron.job where jobname = 'report-alerts';` should answer one active row. Without it a new report still sends its push, but there is no second try and no reminder.

**What is waiting, oldest first, with its age:**

```sql
select * from lore_private.open_reports;
```

`late` is true past 24 hours. A report leaves the list when you change its `status` ("When you've dealt with one", below), and then it never sends anything.

**Stop telling someone:** `delete from lore_private.report_alert_accounts where user_id = (select id from public.users where username = 'NAME');`. Deleting an account takes it off too. **Stop all of it:** empty that table.

Good to know: at most one "A report is waiting." every 10 minutes, so a second report right after the first is told up to half an hour later. An account's five most recent phones are told. Only the SQL Editor and the service role can read or change who is told; the app can't.

## Noah: review reports

The app can send a report but can never read one, not even the sender's own. Reports are read in the dashboard.

### In the Table Editor

1. Dashboard → **Table Editor** → `reports`.
2. Sort by `created_at`, newest first. Filter `status` = `open` to see what's waiting.

| Column | What it is |
|---|---|
| `target_type` | `night`, `comment` or `user`: what was reported. |
| `reason` | `spam`, `harassment`, `inappropriate` or `other`. |
| `note` | What the reporter typed. Often empty. |
| `snapshot` | The night's title, or the comment's text, as it was when reported. It stays even if the night or comment is deleted later. |
| `target_user_id` | The account behind the reported thing. The database looks this up; the app can't fake it. |
| `reporter_id` | Who sent it. Empty if that person has since deleted their account. |
| `target_night_id`, `target_comment_id` | The night or comment, to look it up in `nights` or `night_comments`. |
| `status`, `reviewed_at`, `review_note` | Yours to fill in. The app can't touch them. |

### With names instead of ids

Once the alerts above are applied, `select * from lore_private.open_reports;` does this. Before that, paste this into the SQL Editor. It lists open reports with usernames, and how many reports each reported account has in total.

```sql
select r.created_at,
       r.target_type as what,
       r.reason,
       r.note,
       r.snapshot as title_or_comment,
       reported.username as reported_account,
       reporter.username as reported_by,
       (select count(*) from public.reports o
        where o.target_user_id = r.target_user_id) as reports_on_this_account,
       r.id as report_id,
       r.target_night_id,
       r.target_comment_id,
       r.target_user_id
from public.reports r
left join public.users reported on reported.id = r.target_user_id
left join public.users reporter on reporter.id = r.reporter_id
where r.status = 'open'
order by r.created_at desc;
```

### When you've dealt with one

In the Table Editor, change `status` on that row to `reviewed` (looked at), `actioned` (you did something about it) or `dismissed` (nothing to do), and put a line in `review_note`. Or with SQL, using the `report_id` from the query above:

```sql
update public.reports
set status = 'actioned', reviewed_at = now(), review_note = 'Removed the comment.'
where id = '<REPORT_ID>';
```

A person can have one open report per thing. Once you change the status, they can report it again.

### Acting on a report

This PR adds no tools for removing content or accounts; what to do is your call.

- **A comment** (once comments exist) is safe to remove by hand: `delete from public.night_comments where id = '<COMMENT_ID>';`
- **A night or an account** has stops, photos, tags and stored files hanging off it. Ask Ben before deleting those by hand.

### Limits on reporting

- One open report per person per thing. A second tap on Report is quietly accepted and adds nothing.
- 50 reports per person per day. After that the app says "You've sent a lot of reports today. Try again tomorrow."
- Nobody can report themselves.

## Noah: test with two accounts

You need two accounts, A and B. Two phones is easiest; one phone works if you log out and in.

**Set up**

1. A follows B, and B follows A (Feed → Find Friends).
2. A logs a night. B pulls down on the feed and sees it.

**Report**

3. On B: on A's night tap **…** → **Report night** → pick **Spam** → type a note → **Send report**. You should see a check and "Report sent". Tap **Block @A** there: it asks "Block @A?" first; tap **Cancel** and nothing is blocked. (Block from the menu in step 6.)
4. In the dashboard, Table Editor → `reports`: one new row. `target_type` is `night`, `snapshot` is the night's title, `status` is `open`.
5. On B: report the same night again. It says "Report sent." and the table still has one row.

**Block**

6. On B: on A's night tap **…** → **Block @A** → **Block**. A's night leaves B's feed.
7. On B: Profile → gear (Settings) → **Blocked people** shows A.
8. On B: Find Friends → search for A. A is not listed.
9. On A: pull down on the feed. B's nights are gone.
10. On A: Find Friends → search for B → **Follow**. A line says "Couldn't follow that account." and the button stays on Follow.
11. On A: start a new night and tap **Tag friends on Lore**. B is not in the list.
12. In the dashboard, Table Editor → `follows`: no row between A and B in either direction.

**Unblock**

13. On B: Profile → gear (Settings) → **Blocked people** → **Unblock**. The row goes.
14. On B: Find Friends → search for A → **Follow** works. A's night is back in B's feed after a pull down.

**The same checks in the SQL Editor**

Do these while B has A blocked (between steps 6 and 13). Replace `<A_ID>` and `<B_ID>` with the two user ids. Each block ends in `rollback`, so nothing is saved.

Run the three blocks **one at a time**: the editor shows one result per run. The first two each end in a single line of numbers.

```sql
-- 1. As B, who blocked A. Expect: nights_of_a_seen = 0, my_blocks = 1 or more.
begin;
select set_config('request.jwt.claims', '{"sub":"<B_ID>","role":"authenticated"}', true);
set local role authenticated;
select (select count(*) from public.nights where user_id = '<A_ID>') as nights_of_a_seen,
       (select count(*) from public.blocks) as my_blocks;
rollback;
```

```sql
-- 2. As A, who was blocked. Expect: nights_of_b_seen = 0, and my_blocks = 0
--    (A can't see that B blocked them; it is more than 0 only if A has blocked someone too).
begin;
select set_config('request.jwt.claims', '{"sub":"<A_ID>","role":"authenticated"}', true);
set local role authenticated;
select (select count(*) from public.nights where user_id = '<B_ID>') as nights_of_b_seen,
       (select count(*) from public.blocks) as my_blocks;
rollback;
```

```sql
-- 3. As A: things that must fail. As written it tries the follow; to try another,
--    put "--" in front of the insert and remove the "--" from one of the lines below it.
begin;
select set_config('request.jwt.claims', '{"sub":"<A_ID>","role":"authenticated"}', true);
set local role authenticated;
insert into public.follows (follower_id, following_id) values ('<A_ID>', '<B_ID>');   -- ERROR: You can't follow this account.
-- select * from public.reports;                                                      -- ERROR: permission denied
-- insert into public.blocks (blocker_id, blocked_id) values ('<B_ID>', '<A_ID>');    -- ERROR: violates row-level security policy
rollback;
```

If `nights_of_a_seen` or `nights_of_b_seen` is more than 0, the checklist will be saying `NOT ENFORCED` for nights: row level security is off there.

## Things to know

- **Search still shows the blocker to the blocked person.** If B blocks A, B no longer sees A anywhere. A can still find B's name and photo in Find Friends, but Follow fails and none of B's nights are visible. Hiding the profile from A as well means changing `public_profiles` and `match_contacts`, which belong to the security migration, so it was left out. Say if you want it.
- **Photo links.** The `night-photos` bucket is still public (see `docs/security-rls.md`), so anyone who already has a photo's link can open it, blocked or not. The rule this file adds for photo files starts to matter when that bucket is made private.
- **Deleted accounts.** Blocks go when either account is deleted. Reports stay: if the reporter deletes their account the report loses `reporter_id`, and if the reported person deletes theirs the report still holds their old id and the `snapshot` text. To clear reports about a deleted account: `delete from public.reports where target_user_id = '<USER_ID>';`
- **Re-running the security migration.** The copy of `20261208050000_rls_policies.sql` in this PR keeps the block rules when it is re-run. A copy from before this PR drops them. After running any migration, the checklist in step 5 tells you if they are still there; if not, run the report-and-block file again.
- **The feed's reaction pills and comment count** on live nights are not saved anywhere yet, so there is nothing of a blocked person's to hide there.
- **Old builds** don't have the menus, but the database rules apply to them too.

## For whoever adds comments

`ben/likes-comments` (merged in #20) added `night_comments` and a comment list. The database half of reporting and blocking comments is already here: `night_likes_comments` was applied to the live database before `report_block`, so the checklist line for comments should already read `ok` (if it doesn't, run the migration again). Reports with `target_type = 'comment'` then fill in the author, the night and the comment text by themselves.

In the app, two lines in the comment row and its loader:

```swift
// In the row, next to the comment: report it or block its author.
ModerationMenu(target: .comment(id: comment.id, authorId: comment.userId,
                                authorName: comment.username ?? ""),
               circled: false)

// After loading, for a block made a moment ago (the server already hides these).
comments = comments.filter { !SupabaseAPI.shared.isBlocked($0.userId) }
```

`ModerationMenu` hides itself on your own comments. The same one line works anywhere else a person or their content is shown: build a `ReportTarget` and pass it in.

## Undo

This removes the feature from the database: **every block and every report is deleted.** Export `reports` first if you want to keep them (Table Editor → `reports` → Export). The app goes back to answering "… isn't switched on yet."

```sql
-- The half-hourly look at open reports, if it was turned on.
select cron.unschedule(jobid) from cron.job where jobname = 'report-alerts';
drop function if exists public.push_targets_for_report_alert(), public.report_alert_sent(text, timestamptz);

begin;

-- If a table is busy, give up after five seconds instead of making the app wait.
set local lock_timeout = '5s';

drop policy if exists blocks_hide_nights on public.nights;
drop policy if exists blocks_hide_stops on public.stops;
drop policy if exists blocks_hide_night_photos on public.night_photos;
drop trigger if exists blocks_no_follow on public.follows;

-- The Storage rule. If the checklist said it was never added, there is nothing to remove.
do $$
begin
  drop policy if exists lore_blocks_hide_night_photos on storage.objects;
exception when insufficient_privilege then
  raise warning 'Could not remove the Storage rule (%).', sqlerrm;
end $$;

do $$
begin
  if to_regclass('public.night_tags') is not null then
    drop trigger if exists blocks_no_tag on public.night_tags;
    drop policy if exists blocks_hide_night_tags on public.night_tags;
  end if;
  if to_regclass('public.night_likes') is not null then
    drop policy if exists blocks_hide_night_likes on public.night_likes;
    drop policy if exists blocks_no_write_night_likes on public.night_likes;
  end if;
  if to_regclass('public.night_comments') is not null then
    drop policy if exists blocks_hide_night_comments on public.night_comments;
    drop policy if exists blocks_no_write_night_comments on public.night_comments;
  end if;
end $$;

drop table if exists public.blocks, public.reports;
drop schema if exists lore_private cascade;

notify pgrst, 'reload schema';
commit;
```

If it stops with `canceling statement due to lock timeout`, the database was busy for a moment and nothing was removed: run it again.

Follows that a block removed are not restored by this.
