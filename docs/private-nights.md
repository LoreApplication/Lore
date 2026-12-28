# Private nights ("Only me")

A night can be switched to **Only me**. Then only its owner can see it, and everything under it. Nobody else can: not followers, not friends tagged on it, not anyone without a login.

**Status: applied.** The migration `supabase/migrations/20261210205340_private_nights.sql` is live.

## What the app writes

| | |
|---|---|
| Table | `nights` |
| Column | `visibility` (text, never null) |
| Values | `'public'` (the default) or `'private'`. Anything else is refused with error `23514`. |
| Switch on | `PATCH /rest/v1/nights?id=eq.<night id>` with `{"visibility":"private"}` |
| Switch off | the same with `{"visibility":"public"}` |
| Saving a new night | Send nothing and it's public. Send `"visibility":"private"` to save it private from the start. The app does, when Only me is chosen while logging. |

- Only the night's owner can change it. A PATCH from anyone else changes 0 rows.
- Every existing night is `'public'`, so nothing changes for anyone until an owner flips the switch.
- Feed reads use `select=*`, so they will now include a `visibility` field. Swift's `Codable` ignores keys it doesn't know, so older builds are fine.

## What the app does

**Where it is.** One toggle, "Only me": in the ••• on your own night (feed card and page, night page, your nights) and on Edit night. While logging, one switch under the stops, there from the start. Off, and shared, by default. The line beside it says who can see the night the way the switch is now. Your night's page has the same line, and a tap on it asks to switch. The rules behind the words: [who-can-see-what.md](who-can-see-what.md).

**Before it switches** it asks once. Going private names the friends tagged, and says when friends' takes or photos are on it. Going shared says who will see it. Offline, it says the same without names.

**Never private on a guess** (`NightPrivacy`, `AppModel.setOnlyMe`, `OwnNightVisibility`). The bug that must not happen is a night that is shared while the app shows a lock.

- A night chosen private while logging says so in its first insert, so no push or feed row ever goes out. The draft, the morning draft of the same night, the night outbox and every retry keep the choice. If the server can't take it that way, the night waits on the phone. It is never sent again without it.
- "Rank it too" goes through `save_ranked_copy`, which has no visibility. An Only me copy is inserted as its own row instead.
- A saved night shows "Switching…" until the server answers, then the lock or an error. If the reply is lost, the app asks the server. If sharing timed out, or the server can't be asked, it counts as shared.
- A shared night still waiting to save can be asked for as Only me. It reads "Only me once it saves", with no lock: an earlier try may have landed. The retry makes the row private before anything else goes on it.
- A night that is waiting to save as Only me can't be shared until it has saved.
- Your nights load with their `visibility`. The server's answer wins over anything older on the phone.

**The lock** is by the date wherever your own private night is drawn. It comes from your own nights only, so nobody else's screen can have one.

**What goes away** while a night is private, waiting to be, or switching: Share, "Send to Ben and Jake", Try this night, "Who was there?" and "Anyone else?", invites and their links, who ranked what, and the shared-night section. Logging one ends on the reveal. It all comes back when the night is shared.

**Yours to see, not to send.** Your own counts, ranks, Year in review, Hall of Fame, On this day, place pages and Explore still have it. The weekly recap shows it to you and leaves it out of the image it shares. It is never in a plan, in an invite's text, in Activity's prompts, or in the crowd data about places.

Taking someone off a private night waits until it is shared again: Edit night shows its people, but doesn't open them.

Making a night Only me never waits: it works while Lore is still showing the nights kept on the phone
from last time (every other change to a night waits for the server's library first). It writes only
that night's `visibility`, so nothing older on the phone can go over what the server has.

## What each person sees for a private night

| Who | Sees |
|---|---|
| The owner | Everything, as before: the night, stops, photos, tags, likes, comments, files, compare, badges. |
| A follower | Nothing. It isn't in the feed. Reading it by id returns 0 rows, and so do its stops, photos, tags, likes and comments. They can't like it or comment on it. |
| A friend tagged on it | Nothing, the same as a follower. This includes their own tag row on it. They get no push about the tag. |
| A stranger, or the app's key with nobody logged in | Nothing, as before. |
| The dashboard (`service_role`) | Everything. It bypasses row level security. |

Likes and comments left before the switch are still stored. Only the owner sees them while the night is private, and they come back if it goes public again.

## Every surface covered

| Surface | What stops a non-owner |
|---|---|
| `nights` | Restrictive rule `private_nights_hide_nights`: the night must be public, or yours. Covers anon too. |
| `stops` | `private_nights_hide_stops` |
| `night_photos` | `private_nights_hide_night_photos` |
| `night_tags` | `private_nights_hide_night_tags` |
| `night_likes` | `private_nights_hide_night_likes` for reads, `private_nights_no_write_night_likes` for new likes |
| `night_comments` | `private_nights_hide_night_comments` for reads, `private_nights_no_write_night_comments` for new comments |
| Feed (`nights?select=*,stops(*),night_photos(…),night_tags(…)`) | There is no feed view. The feed is a plain query, and each embedded table runs its own rules above. |
| Views | None reads the night tables. `public_profiles` reads `users` only. The migration refuses to run if a view that reads them without `security_invoker`, or a materialized view, ever appears. |
| `night_social_summary` | Runs as the caller, so it counts 0 likes and 0 comments. |
| `compare_night(uuid)` | Returns nothing unless the night is public or yours. A participant's own linked night that is private is left out for everyone else. |
| Storage, `night-photos` and `night-cards` (`<owner>/<night id>/…`) | Restrictive rule `lore_private_nights_hide_files`: other signed-in people can't list a private night's files or get a signed link to them. `lore_private_nights_hide_files_anon` gives anon no files in either bucket through the API. |
| Push (`push_targets_for_night`, `push_targets_for_tag`) | Return no devices for a private night, so `push-notify` sends nothing about it to anyone. |
| Badges (`lore_private.badge_metrics`) | A friend's private night doesn't count toward your Trailblazer, Tastemaker or Plus One. |
| Friend leaderboard | Built in the app from `nights` rows, so it follows the `nights` rule. A private night counts for its owner only. |

The child-table rules use one helper, `lore_private.night_hidden_from_caller(night_id)`. It is SECURITY DEFINER because it has to see that a night is private even when the caller can't read the night row. It takes no user id, uses `auth.uid()`, pins its `search_path`, and lives in `lore_private`, which the API doesn't expose. `authenticated` keeps its USAGE on `lore_private`.

## Known limits

- **Public photo links.** `night-cards` is private; `night-photos` is still a public bucket until `20261217220000_night_photos_bucket_private.sql` is applied. Until then, anyone who already has a file's `/object/public/…` link can still open it, private night or not, because public links skip row level security. The fix is the existing manual step in `docs/security-rls.md`: make `night-photos` private once the app uses signed links.
- **Pushes before the switch.** `push-notify` asks who to notify 8 seconds after a night is saved, and straight away after a tag is saved. A night that is saved public and then switched to private may already have gone to followers as "logged a night", with its title. Its tags will already have gone to the tagged friends as "tagged you". Choosing Only me while logging avoids both: the night's first save is private.
- **Likes and comments left before the switch.** While the night is private, their authors can't see them, so they can't remove them either. They reappear, removable again, if the night goes public. The owner can still delete comments on their night.
- **A gap in the ranks.** `rank_index` counts your private nights. If your #1 is private, a follower's best night of yours reads "#2". They can tell a night is missing, not which.
- **Places you confirmed.** The answers behind "Places you confirm or change" (`deepvision_feedback`) are never sent for a night saved as Only me. For a night switched later, the ones sent when it was saved stay.
- **Badges.** Your own private nights still count toward your own badges, and followers can see your badge tiers. A tier shows a count, never a night. If that's too much, it's a one-line change in `badge_metrics`.
- **Copies others already made.** A follower who saved the night to Want to try keeps their own row, with the title as it was. A share card someone already exported stays exported.
- **Yes/no helpers.** RPCs such as `can_see_night(uuid)` still answer `true` for a follower given a private night's id. They return no content, and every read of the night goes through the rules above.
- **Re-running other files.** Run this migration again straight after any of these is applied or re-run: `20261208050000_rls_policies.sql`, `20261209143834_compare_with_friends.sql`, `20261208070100_device_tokens.sql` or `20261209191952_server_badges.sql`. Each one would otherwise bring back its own version without the private-night check. The checklist at the end of the migration shows `OLD VERSION` or `SKIPPED` when that has happened.
- **The other `compare_night`.** #129 (`claude/compare-night-tagged`) adds `20261210220651_compare_night_tagged.sql`, applied after this migration. It is one combined function: this migration's private-night checks plus the tagged friends who haven't ranked yet. If it is live, running this migration again keeps it (section 5 is skipped), and checklist item 9 says `ok (combined version …)`. Before #129 is applied, item 9 says `ok (apply 20261210220651_compare_night_tagged.sql next …)`. The older `20261209194955` version has no private-night check: if that one is live, the migration stops before changing anything, and if it is applied after this one, item 9 shows `REPLACED`.

## Checking it

- The migration checks itself before it commits, then prints a checklist. Every line should say `ok`. `SKIPPED` means a feature's own migration isn't applied yet. `NOTE` on photo links is the public-bucket limit above.
- `supabase/tests/private_nights_audit.sql` is a pgTAP audit with an owner, a follower and a stranger. As the follower, the stranger and anon, it reads the private night through every table, RPC, view and Storage object and expects 0 rows. It also sweeps every table and view in `public` and `storage` for anything from the night. It checks that the owner still sees everything, and that the follower still sees a public night as before. Run it on a Supabase branch or a local copy of the schema, never on live. It ends in ROLLBACK.
