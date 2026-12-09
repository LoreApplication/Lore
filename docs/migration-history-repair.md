# Migration history repair (issue #81)

**Status: applied (#92).** Applied to the live database on Dec 9, 2026 with one guarded SQL update of 22 rows instead of the script. The history now matches the files.

**Note:** migrations applied through the Supabase connector or MCP record the time they were applied, not the file version. Either use the CLI or fix the version row afterward.

## Problem
The live database recorded each migration under the time it was applied. The files in `supabase/migrations/` use their own version numbers. `supabase db push` would see no match and try to run every file again.

## What the fix does
`scripts/migration-repair.sh` only edits the history table (`supabase migration repair`). It runs no schema SQL and touches no data. Without `--yes` it prints the commands and runs nothing.

1. Marks the 22 live versions below as `reverted` (removes the mismatched rows).
2. Marks the same migrations as `applied` under their file-name versions.
3. `supabase migration list` should then show local and remote columns matching.

## Mapping (read from the live history on Dec 9)
| Live version | File version | Name |
|---|---|---|
| `20261209014948` | `20261208045900` | signup_fks_to_auth_users |
| `20261209015011` | `20261208033000` | night_photos_stop_id |
| `20261209015019` | `20261208040000` | want_to_do |
| `20261209015032` | `20261208043000` | rank_bucket_and_order |
| `20261209015143` | `20261208050000` | rls_policies |
| `20261209015939` | `20261208050100` | stops_owner_update_delete |
| `20261209015958` | `20261208060000` | night_tags |
| `20261209020014` | `20261208060001` | rls_policies_night_tags_section |
| `20261209020030` | `20261208070000` | stop_coordinates |
| `20261209020046` | `20261208070100` | device_tokens |
| `20261209020114` | `20261208080000` | night_likes_comments |
| `20261209020144` | `20261208090000` | delete_account |
| `20261209020149` | `20261208095000` | username_is_available |
| `20261209021623` | `20261208210000` | perf_fk_indexes_want_to_do_policies |
| `20261209024139` | `20261208091000` | report_block |
| `20261209030559` | `20261208082000` | app_errors |
| `20261209051042` | `20261209050000` | db_review_fixes |
| `20261209051059` | `20261209034500` | drop_loose_night_tags_insert_owner |
| `20261209051108` | `20261209040000` | storage_limits_and_grant_cleanup |
| `20261209051118` | `20261209070000` | consolidate_select_policies |
| `20261209051135` | `20261209080000` | live_security_fixes |
| `20261209051156` | `20261208120000` | friend_profiles |

## One file with no live row
`20261208213500_rotate_short_invite_codes.sql` has no row in the live history. Before marking it applied, Ben should check whether its change is live (it rotates short invite codes). If it is not, apply it by hand first. The script does not mark it applied.

## Order
Run this once, before anyone uses `supabase db push`. Keep applying new migrations by hand in the SQL editor until it is done. New migrations after it should use the file's version number when recorded.
