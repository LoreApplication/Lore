# Server-side badges (draft migration, not applied)

Migration: `supabase/migrations/20261209191952_server_badges.sql`. Ben reviews and applies it. Ben OK'd server-side badges in #tasklist on Dec 9.

The server decides when a badge is earned and saves it. Phones read badges and live progress. Friends can see each other's badges.

## Tables and functions

| Object | What it does |
| --- | --- |
| `badge_tiers (kind, tier, threshold)` | Thresholds for 16 kinds x 5 tiers (Bronze, Silver, Gold, Platinum, Diamond). Tuning is an UPDATE. Signed-in users can read it. |
| `user_badges (user_id, kind, tier, earned_at)` | One row per tier earned. Never revoked, so deleting a night does not take a badge back. Readable by the owner and by anyone who may view the profile (private accounts respected, blocks respected). No client writes. |
| `my_badge_progress()` | Caller's current value, tier held and next threshold for every kind. |
| `refresh_my_badges()` | Recomputes the caller's badges (backfill, pull to refresh). |
| triggers | Statement-level after insert/update on `nights` and `stops`, after insert on `night_tags`, `night_photos` and `follows`. A failure only raises a warning, so a night always saves. |

## What each kind counts

regular: nights. critic: stops with a rank bucket. explorer: distinct `stops.area`. on_a_roll: longest run of consecutive weeks with a night (weeks start Monday, by SQL date). night_owl: stops before 5 AM. crew (shown as "Good company"): distinct friends you tagged. loyal: most distinct months one spot was logged. big_night: nights with 5+ stops. storyteller: nights with a photo. weekend_warrior: Fri/Sat nights. weeknight_hero: Mon-Thu nights. early_bird: stops from 5 AM to before noon (time_minutes 300 to 719). plus_one: nights a friend tagged you in. day_tripper: stops with coordinates outside a rough NYC box (lat 40.49-40.92, lng -74.27 to -73.68). trailblazer: spots you logged before any friend, with a friend logging it later. tastemaker: friend-and-spot pairs where a friend logged a spot after you.

"Friend" means linked by a follow in either direction, minus blocks. A spot is its lower-cased name plus coordinates rounded to 4 places, like `placeKey` in LoreCore.

## Open points for Ben and Noah

- Thresholds for kinds the mockup PDF shows only in part are my best reading (Regular, Critic, Explorer, On a roll match the PDF). The table is data, so they can change after apply.
- Night dates are free text. Only a leading `yyyy-MM-dd` counts for weekday and streak kinds.
- No app UI is in this PR. The phone calls `my_badge_progress()` once the badge design is signed off.

## Checked

Applied to a scratch local Postgres 16 with stub tables (not the live project): runs twice without error, a bad date string does not break a save, per-kind numbers matched hand counts, anon is refused, signed-in users cannot write `user_badges`. Run the read-only checks at the bottom of the migration after applying.
