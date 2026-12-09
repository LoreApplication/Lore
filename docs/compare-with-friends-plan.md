# Compare with friends: DB plan

**Status: applied (#93).** Applied to the live database on Dec 9, 2026 as migration `20261209143834` `compare_with_friends`, using the link-column design (`nights.tagged_from_night_id` plus `compare_night()`). SQL is in `supabase/migrations/20261209143834_compare_with_friends.sql`. The app must set `tagged_from_night_id` when a tagged friend logs their own version of a night.

## What the feature needs
Show how each person ranked a night they were both tagged in. Two users tagged on the same night can see each other's rank for it, and no one else can.

## Proposed read path
- One function, `compare_night(night_id)`, returns each participant's name, bucket (loved, fine, meh) and rank position.
- It answers only if the caller owns the night or is tagged on it. Anyone either side has blocked is left out. Anonymous callers get nothing.
- No existing policy or grant changes, so nothing that works today can break.

## Design decision (resolved)
Today only the owner has a ranking for a night. A tagged friend has no rank for it unless they log their own night. This design assumes the friend logs their own night and links it with a new column, `nights.tagged_from_night_id`. The app would set that link when a tagged person logs "their version". The link column was chosen. The other option, which wasn't taken:
1. **Link column (chosen).** Small DB change, client sets the link.
2. **Rank-on-tag table (not taken)** (`night_tag_ranks`): a tagged person ranks the owner's night directly, without logging a copy. Cleaner for users, more DB and client work.

## Not in this plan
No UI. The compare screen waits on Noah's OK of the design. No tests are possible in XCTest for the SQL; checks are listed at the end of the SQL file for Ben to run read-only after applying.
