# Popular spots

A new account has no spots, so there is nothing to rank against. Noah's side proposed a first-run screen, "Been to any of these?", that shows popular places nearby (`mockups/rank-fun/` on `claude/handoff`). This is the data for it.

**Status:** the migration `supabase/migrations/20261213210000_popular_spots.sql` is **not applied**. The app has the call, `SupabaseAPI.fetchPopularSpots`, but no screen uses it yet. Until the migration is applied it returns an empty list.

## What it returns

`popular_spots(p_lat, p_lng, p_limit)` returns up to 12 places (30 at most) within 25 km, the most logged first: name, area, category and coordinates to 4 decimals.

The coordinate can be the phone's or a chosen city's. The app sends it to two decimals, about 1 km, so the server isn't told exactly where someone is.

## Privacy rules

| Rule | Why |
|---|---|
| At least 5 different people, not counting you | One person's habits can't show. Ten logs by one person count once. |
| `algo_params.popular_spots_min_people` can raise the 5, never lower it | That table comes with PR #201. Without it, the minimum is 5. |
| Private ("Only me") nights never count, including a private copy of a friend's night | They're for their owner alone. |
| Nights on private accounts never count, even if you follow the account | They're for followers, and this list goes to strangers. |
| People you blocked, or who blocked you, don't count | Neither of you should see traces of the other. |
| `users.share_in_trends` off means your nights don't count | The column is in a held migration. The function honors it once it exists. |
| No names, ids, dates or counts are returned | The order is the only hint of how many. |

Only signed-in users can call it. They still can't read the tables behind it.

**Place names can be typed by hand.** If five public accounts all type the same name for someone's rooftop and Apple Maps matches it to a nearby place, that name could show up. The 5-person minimum is the only protection against that.

## Before a screen uses it

- **Privacy policy.** It says your nights and their stops are shown only to followers. Add a line such as: "Places that at least five people with public accounts have logged can be suggested to other people on Lore, without names or numbers." Update the published page too. It should also say that an approximate location is sent to Lore for this.
- **Onboarding imports** (`ben/onboarding-imports`). Show the grid only when the import finds nothing, or is skipped.
- **Ranking.** A picked spot has no night, and today every stop belongs to one. Noah's notes list what the ranking engine needs (`source = seed`).
- **Few results.** At launch many areas won't have five people on the same place. The screen needs a fallback, such as a hand-picked list per city.
- **Neighborhoods.** `stops.area` holds "Brooklyn, NY", not "Williamsburg" as in the mockup. The app would have to save the neighborhood first.
