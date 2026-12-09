# Friend leaderboard (CB-37)

A leaderboard of you and the people you follow. It is not a global board: nobody you don't follow is ever on it.

**Status:** merged to `main` (#49). The sort and its tests moved into the `LoreCore` package in #89 (see Files below). When this was written, nobody had tapped through it in a simulator.

## SQL for Noah

**No SQL.** There is no migration for this feature. The board is built from tables the app already reads for the feed, and the existing rules already allow those reads:

| What it reads | Table | Who allows it |
|---|---|---|
| Who you follow | `follows` (your own rows only) | `follows_select_own` in `20261208050000_rls_policies.sql` |
| Names and avatars | `public_profiles` (falls back to `users` on a database without that view) | the same file |
| Whose night each one is, and its score | `nights` (`id`, `user_id`, `score` only) | `nights_select_visible`, plus the block rules in `20261208091000_report_block.sql` |

The timestamp `20261208130000` was set aside for a migration. It is not used.

## Where it is

Profile → **Friend leaderboard**, the row under "Map of places". It opens as a sheet.

The row only shows once you follow at least 3 people (`ProfileUnlocks.leaderboardFollowing` in `Packages/LoreCore/Sources/LoreCore/ProfileUnlocks.swift`). Profile loads the count with `fetchFollowedIds()` and keeps the row hidden until it has loaded. There is no "locked" placeholder.

## Who is on the board

- **You.** You are always on the board, marked "you", even with no nights logged.
- **Everyone you follow.** These are the same people whose nights are in your feed: the rows in `follows` where you are the follower.
- **Not:** people who follow you but whom you don't follow, people you have blocked (a block also ends the follow on the server), accounts that have been deleted, or anyone else.
- **Private accounts and follow requests** do not exist on this branch's base, so every follow counts. If they are added later, `SupabaseAPI.fetchFollowedIds()` has to return only accepted follows. The feed and this board both read that function, so fixing it there fixes both.

If you follow nobody, there is no board. The sheet says "No friends on the board yet. Follow a few to see how your nights stack up." and has a **Find friends** button. It never shows made-up standings. (The old `LeaderboardCard` in `FeedView.swift` had fake people on it. It is still hidden and is not used here.)

## How it sorts

Two boards. A chip at the top switches between them.

### Nights logged (the default)

- The number of nights each person has logged, all time.
- Most nights first.
- Anyone with no nights is listed at the bottom with a "—" instead of a place.

### Avg night

- The average of each person's night scores, all time, to one decimal, the same way scores are shown everywhere else.
- Highest average first. The number is a `ScorePill` in the Loved / Fine / Meh color.
- **It takes 10 ranked nights to place.** That is `RankingConfig.minRankedBeforeScores`, the same number that unlocks your own scores. Below that a score mostly reflects the bucket (one Loved night scores 10.0), so averaging a couple of them would put a single good night at the top. People with fewer than 10 scored nights are listed at the bottom with a "—".
- **Locked until your own scores unlock.** The app hides night scores until you have ranked 10 nights yourself. Until then this board shows "Rank N more nights to unlock scores" instead of the standings, the same hint used on your own lists.

### On both boards

- People level on the number share a place, and the next place is skipped (1, 2, 2, 4). Level people are listed by name.
- First place gets an accent trophy, second a grey one, and third a faint one. From fourth place down the row shows "#4", "#5", and so on.

## Where the numbers come from

- Counted from the server, not from this phone. A night you have just logged counts once it has saved to Supabase.
- Your own nights count only for you. Nights you were tagged on don't count toward your total.
- `score` is the number saved with each night when it was ranked. A night that was never ranked counts toward **Nights logged** but not toward **Avg night**.

## Files

| File | What it holds |
|---|---|
| `Packages/LoreCore/Sources/LoreCore/Leaderboard.swift` | The sort (`Leaderboard.standings`), the totals, and the row type `SBLeaderboardNight` |
| `LoreApp/Leaderboard.swift` | `LeaderboardModel`, which loads them |
| `LoreApp/Views/FriendLeaderboardView.swift` | The sheet and its rows |
| `LoreApp/Views/ProfileView.swift` | The Profile row that opens it |
| `LoreApp/SupabaseAPI.swift` | `fetchLeaderboardProfiles` and `fetchLeaderboardNights`, at the end of the file |
| `Packages/LoreCore/Tests/LoreCoreTests/LeaderboardTests.swift` | Tests for the sort, ties, the 10-night threshold, and that you stay on the board (`swift test --package-path Packages/LoreCore`) |

## Limits

- The nights are fetched in pages of 1,000 (owner and score only). If there are more than 100 pages (100,000 nights) in all, the fetch gives up with "Couldn't load the leaderboard", so it never shows a board that stopped counting partway.
- If a refresh fails, the last board that loaded stays on screen with a note and a **Try again** link: under the chips, or above **Find friends** when you follow nobody yet.
