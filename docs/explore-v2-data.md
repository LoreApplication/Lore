# Explore v2 data

Four read-only RPCs for the Explore map: popular spots, heat, crowd routes and trends. Each returns **no rows** until enough real people are behind an answer, then starts by itself. There is no flag and no app release.

The app asks for the first three only, always for `month` (since Dec 23 2026: Explore has no time tabs). `trend_lines` is on the server but not asked for.

**Status: not applied.** Migration: `supabase/migrations/20261214045056_explore_v2_data.sql`. Tests: `supabase/tests/explore_v2.sql`. Ben applies it by hand. Until then, a call fails as a missing function; treat that as empty, as `Err.isMissingFunction` does for the other RPCs.

Call them as a signed-in user: `POST /rest/v1/rpc/<name>` with the parameters as JSON. Send the coordinate rounded to 2 decimals. It isn't stored. No user, or a coordinate off the map, gets `[]`.

## Windows

`p_window` is one of these, always in New York time. Anything else is an error (`22023`).

| Value | Covers |
|---|---|
| `tonight` | 5 PM to 7 AM. Until 7 AM it's still last night, as in the app. From 7 AM it's the coming evening, so it's empty until that evening's nights are 3 hours old. |
| `weekend` | Friday 6 PM to Monday 6 AM: the one in progress, else the last one. |
| `month` | Today and the 30 days before it, from midnight. |

## `popular_spots(p_lat, p_lng, p_limit = 12, p_window = null)`

Places within 25 km, busiest bucket first: 12 or more people, then 6 or more, then the rest. Inside a bucket the nearest comes first, then by name. So the order isn't a ranking by people; don't number the places. `p_limit` is at most 30. With no `p_window` it covers all time, for the first-run grid. The three-argument call from `ben/popular-spots` still works.

**Starts at:** 3 different people at the same place, on at least 2 outings (see "Friend groups").

```json
{"name": "Westlight", "area": "Brooklyn, NY", "category": "Drinks", "latitude": 40.722, "longitude": -73.957}
```

`area` can be null: it's free text, so it's returned only when 2 of the people counted wrote the same one. The coordinate has 3 decimals, so a `placeKey` built from it doesn't match the key of a logged stop (4 decimals). If the first-run grid needs to match them, look the place up in MapKit by name when it's picked.

## `heat_cells(p_lat, p_lng, p_window, p_radius_km = 10, p_limit = 300)`

Squares of about 500 m, strongest first. The squares are fixed on the map. The radius is at most 25 km and `p_limit` at most 500.

**Starts at:** 3 different people in the same square, on at least 2 outings.

```json
{"latitude": 40.718, "longitude": -73.957, "strength": 2}
```

The coordinate is the square's centre. `strength` is 1 (3 or more people), 2 (6 or more) or 3 (12 or more).

## `hot_routes(p_lat, p_lng, p_window, p_radius_km = 10, p_limit = 10)`

2 to 4 stops that different people did back to back in one night. Busiest bucket first. The first stop returned is inside the radius (at most 25 km). A stop that was left out never affects that. `p_limit` is at most 30.

**Starts at:** 3 different people on the same stops in the same order, on at least 2 different dates and 2 outings (see "Friend groups"). The first and last stop are dropped unless 5 people went to that place in the window. So 3 people on four stops give the middle two, and 3 people on three stops give nothing. `tonight` always returns `[]`.

```json
{
  "stops": [
    {"name": "Lilia", "area": "Brooklyn, NY", "category": "Dinner", "latitude": 40.718, "longitude": -73.952},
    {"name": "Union Pool", "area": "Brooklyn, NY", "category": "Drinks", "latitude": 40.715, "longitude": -73.952}
  ],
  "people_bucket": "3+"
}
```

`stops` is in order. A stop's `area` can be null, as in `popular_spots`. `people_bucket` is `3+`, `10+` or `20+`. A piece of a longer route isn't listed on its own unless it's in a busier bucket.

## `trend_lines(p_lat, p_lng, p_limit = 6)`

What is rising within 25 km, strongest first. The centre is first rounded to 0.1 degree, so the circle can sit about 7 km away from the point you send. `p_limit` is at most 20.

```json
{"period": "week", "kind": "category", "label": "Club", "direction": "up", "strength": 2}
```

| Column | Values |
|---|---|
| `period` | `week`: the last 7 days against the 7 before. `month`: the last 30 against the 30 before. |
| `kind` | `category` (Dinner, Drinks, Club, Activity, Coffee) or `area` |
| `label` | The category, or the area as the app stores it ("Brooklyn, NY") |
| `direction` | `up`, or `new` when fewer than 3 people went in the period before |
| `strength` | For `up`: 1 (up 15%), 2 (up 50%) or 3 (doubled). `new` is always 3. |

**Starts at:** 20 different people and 40 nights around you, in **both** periods compared. A night and its "Rank it too" copies are one night. Then a line needs 5 people behind it. `up` compares shares (people who went to clubs / everyone out), so a busy week doesn't lift every line, and also needs 3 more people than before.

Word them without numbers, as in the mockups: "Clubs are up this week", "Greenpoint is new this month". **Areas are cities or boroughs today**, because `stops.area` holds "Brooklyn, NY". Saving `placemark.subLocality` in the app would give real neighborhoods with no change here. There is no rooftop category and no weekday trend ("Thursday is the new Friday").

## `city_pulse(p_lat, p_lng, p_limit = 30)` and `venue_goes_with(p_venue_id)`

Added for 1.1 in `supabase/migrations/20261228121000_venue_pages.sql` (not applied yet), with the same rows as `popular_spots` and everything under "What counts". Their minimums are hard floors: `algo_params` can raise them, never lower them, the 2 dates and 2 outings too.

- **`city_pulse`**: places within 2.5 km that at least 5 other people loved in the last 7 days, on 2 dates and 2 outings, each night 24 hours old, and only while there are 20 people and 40 nights within 25 km that week. The app asks with a neighborhood's middle and keeps the first 3 in that neighborhood.
- **`venue_goes_with`**: up to 3 places that at least 3 other people went right before, or right after, an active venue in the last month, on 2 dates and 2 outings, with 5 people at each of the two places.
- **`venue_month_total(p_venue_id, p_month)`** is for Lore only (`service_role`): see docs/venue-pilot.md.

## What counts

- **Different people, never logs.** You are never one of them, so 3 means 3 others.
- **Only public nights on public accounts.** Private accounts don't count, even if you follow them.
- **Blocks,** either way, take that person out for you.
- **`users.share_in_trends` off** takes that person out for everyone.
- Those three are checked on every call, so a change counts at once. So does deleting a whole night. A new, edited or deleted stop changes the answers at the next hourly refresh.
- **If the refresh stops running, the answers go empty after 48 hours.** They never go stale.
- **At least 3 hours old; 24 hours for routes.** This is counted in whole hours, so it can take up to an hour more. Age runs from the latest of: when the night was logged, when any stop was added, and the last stop's time. A stop's own time is the night's date plus `time_minutes`. A stop with no time counts as 8 PM.
- **Answers hold no ids, names of people, dates or counts.** Coordinates are rounded to 3 decimals (about 100 m).

## Friend groups

Three friends who rank the same night are 3 different people, but one night out isn't a crowd. So there is a second minimum:

- **Routes** need 2 different dates (New York time, and until 7 AM it's still the night before), and 2 outings.
- **Popular spots and heat** need 2 outings.

A night and its "Rank it too" copies are one outing. They are also one date, even when the night was logged at 1:30 AM and the copies the next day: a copy that keeps its original's date goes by when the original was logged.

**This is a cautious default that Ben hasn't decided on yet.** To turn it off for routes, set `route_min_dates` to 1 in `algo_params`; no new migration is needed. Popular spots and heat always need 2 outings (`20261228201000_numbers_and_homes.sql`).

It doesn't catch everything. Three friends who each log the same evening as their own night are 3 outings, so they can make a popular spot or heat, though usually not a route. They make a route only if their nights also fall on 2 dates, for example when one of them logs it the next day and leaves the date on that day. The same goes for copies whose original night was deleted. Trends need 40 nights, with copies counted once, and have no extra rule.

## No homes

A stop is left out when any of these is true:

- it has no coordinates, or is a private place (`place_kind`)
- its category is Other, which is what the app gives anything it can't place
- it has a name like "Home", "Sam's place", "House party" or "123 Main St"
- someone ended 3 or more nights there, until 10 different people have logged it. This one check reads every night, including private nights, private accounts and people who opted out. They can only hide a place, never add to one.

Some real places are lost this way: hotels, music venues and bowling alleys come back from Apple Maps as Other, a bar called "Rosie's Place" reads as a home, and a new favorite can wait until 10 people know it.

What can still get through: a home typed under an ordinary name with a category like Drinks, matched by Apple Maps to a place nearby, that 3 public accounts logged before anyone ended three nights there.

## Tuning

The numbers are rows in `algo_params`. The minimums can be raised there; a lower value is ignored. The one exception is `route_min_dates`, which can go down to 1 (off).

| Key | Value |
|---|---|
| `popular_min_people`, `heat_min_people`, `route_min_people` | 3 |
| `route_min_dates` (routes: dates, and outings) / `min_outings` (popular spots and heat) | 2 / 2 |
| `heat_min_age_hours` (popular spots, heat and trends) / `route_delay_hours` | 3 / 24 |
| `route_endpoint_min_people` | 5 |
| `heat_strength_2_people` / `heat_strength_3_people` (also the buckets `popular_spots` is sorted by) | 6 / 12 |
| `route_bucket_2_people` / `route_bucket_3_people` | 10 / 20 |
| `trend_min_people` / `trend_min_nights` / `trend_item_min_people` | 20 / 40 / 5 |
| `trend_min_rise` | 1.15 |
| `trend_strength_2_rise` / `trend_strength_3_rise` (no floor) | 1.5 / 2 |
| `explore_refresh_interval_minutes` | 60. After a change, run `select lore_private.schedule_explore_refresh();` |

pg_cron runs `lore_private.refresh_explore()` as the job `explore-v2-refresh`, with a 10 minute limit. It rebuilds two tables in `lore_private` that no app role can read.
