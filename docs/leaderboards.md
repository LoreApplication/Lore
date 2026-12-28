# Friend leaderboard (CB-37)

A leaderboard of you and the people you follow. It is not a global board: nobody you don't follow is ever on it.

**Status:** restored on Profile v2. The board is monthly. The sort and its tests live in the `LoreCore` package (see Files below).

## SQL for Noah

**No SQL.** There is no migration for this feature. The board is built from tables the app already reads for the feed, and the existing rules already allow those reads:

| What it reads | Table | Who allows it |
|---|---|---|
| Who you follow | `follows` (your own rows only) | `follows_select_own` in `20261208050000_rls_policies.sql` |
| Names and avatars | `public_profiles` (falls back to `users` on a database without that view) | the same file |
| Whose night each one is, its score, and its date | `nights` (`id`, `user_id`, `score`, `date`) | `nights_select_visible`, plus the block rules in `20261208091000_report_block.sql` |

The timestamp `20261208130000` was set aside for a migration. It is not used.

## Where it is

Your Profile → **Friend leaderboard**, the row directly under Year in review. It opens as a sheet.

The row only shows once you follow at least 3 people (`ProfileUnlocks.leaderboardFollowing` in `Packages/LoreCore/Sources/LoreCore/ProfileUnlocks.swift`). Profile loads the count with `fetchFollowedIds()` and keeps the row hidden until it has loaded. There is no "locked" placeholder.

Year in review has its own unlock (10 nights in one year). The leaderboard does not wait for that: if Year in review is still hidden, the leaderboard row sits where that card would have been.

## Who is on the board

- **You.** You are always on the board, marked "you", even with no nights logged this month.
- **Everyone you follow.** These are the same people whose nights are in your feed: the rows in `follows` where you are the follower.
- **Not:** people who follow you but whom you don't follow, people you have blocked (a block also ends the follow on the server), accounts that have been deleted, or anyone else.
- **Pending follow requests** live in `follow_requests` and do not count. Only accepted follows in `follows` put someone on the board, the same list the feed uses (`SupabaseAPI.fetchFollowedIds()`).

If you follow nobody, there is no board. The sheet says "Follow a few friends and their nights show up here." and has a **Find friends** button. It never shows made-up standings. (The old `LeaderboardCard` in `FeedView.swift`, which had fake people on it, has been removed.)

If you follow people but nobody has a night this month, the sheet still lists the board and says "No nights logged in [month] yet."

## How it sorts

Two boards. A chip at the top switches between them. Both count **this calendar month only**, on the phone's time zone. A night dated in another month does not count.

### Nights logged (the default)

- The number of nights each person has logged this month.
- Most nights first.
- Anyone with no nights this month is listed at the bottom with a "—" instead of a place.

### Avg night

- The average of each person's night scores this month, to one decimal, the same way scores are shown everywhere else.
- Highest average first. The number is a `ScorePill` in the Loved / Fine / Meh color.
- **It takes 10 ranked nights to place.** That is `RankingConfig.minRankedBeforeScores`, the same number that unlocks your own scores. Below that a score mostly reflects the bucket (one Loved night scores 10.0), so averaging a couple of them would put a single good night at the top. People with fewer than 10 scored nights this month are listed at the bottom with a "—".
- **Locked until your own scores unlock.** The app hides night scores until you have ranked 10 nights yourself. Until then this board shows "Rank N more nights to unlock scores" instead of the standings, the same hint used on your own lists.

### On both boards

- People level on the number share a place, and the next place is skipped (1, 2, 2, 4). Level people are listed by name.
- First place gets an accent trophy, second a grey one, and third a faint one. From fourth place down the row shows "#4", "#5", and so on.

## Where the numbers come from

- Counted from the server, not from this phone. A night you have just logged counts once it has saved to Supabase.
- Your own nights count only for you. Nights you were tagged on don't count toward your total.
- `score` is the number saved with each night when it was ranked. A night that was never ranked counts toward **Nights logged** but not toward **Avg night**.
- `date` is the night's stored day. Only nights whose `yyyy-MM` matches this month are counted.

## Files

| File | What it holds |
|---|---|
| `Packages/LoreCore/Sources/LoreCore/Leaderboard.swift` | The sort (`Leaderboard.standings`), the monthly filter, the totals, and the row type `SBLeaderboardNight` |
| `LoreApp/Leaderboard.swift` | `LeaderboardModel`, which loads them and keeps this month |
| `LoreApp/Views/FriendLeaderboardView.swift` | The sheet and its rows |
| `LoreApp/Views/ProfileView.swift` | The Profile v2 row under Year in review that opens it |
| `LoreApp/SupabaseAPI.swift` | `fetchLeaderboardProfiles` and `fetchLeaderboardNights`, at the end of the file |
| `Packages/LoreCore/Tests/LoreCoreTests/LeaderboardTests.swift` | Tests for the sort, ties, the 10-night threshold, the monthly filter, and that you stay on the board (`swift test --package-path Packages/LoreCore`) |

## Limits

- The nights are fetched in pages of 1,000 (owner, score and date). If there are more than 100 pages (100,000 nights) in all, the fetch gives up with "Couldn't load the leaderboard", so it never shows a board that stopped counting partway.
- If a refresh fails, the last board that loaded stays on screen with a note and a **Try again** link: under the chips, or above **Find friends** when you follow nobody yet.
- The first load shows the leaderboard loading state. A first-load failure says so and offers Try again.

## "Top x% in NYC"

The city rank is separate from this board. It still comes from `my_city_rank()` / `friend_city_rank(uuid)`, with the same `city_rank_min_users` floor (20) and NYC-only counting. Profile reloads your rank after a night is saved, edited, or has its visibility changed. A tap on your own city tile explains the band, that it covers NYC only, and that it stays hidden until at least 20 people have a public night there.
