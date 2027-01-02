# Bar crawls: draft SQL

**Drafts. Never applied, never copied into `supabase/migrations/`, and not read by CI.**

This folder is the written server twin of the local rules in `Packages/LoreCore/Sources/LoreCore/Crawl*.swift`.
The app on the `universe/bar-crawls` branch talks to a store on the phone (`LocalCrawlStore`) and to
nothing else; no build calls any function named here. The plan is `docs/universe/bar-crawls.md`,
section 6.

Why it exists: so the privacy rules have one reviewed place on each side (`CrawlVisibility` in Swift,
`crawl_page` here), and so whoever ships bar crawls later starts from something that has been read,
not from nothing.

## Rules for this folder

- Nothing here is run against Supabase. Not the project, not a branch of it.
- Nothing here moves to `supabase/migrations/`, `supabase/held/` or `supabase/tests/` until Ben says
  bar crawls are shipping. `CrawlHookGuardTests` fails if a file in those folders names a crawl table.
- Each file opens with the warning and the part that wrote it.
- Every function is `security definer` with `set search_path = ''`, revoked from `public`, and the
  file ends with a self-test block, as the plan migrations do.
- Each file sketches its pgTAP test as comments, so the tests exist in outline the day the schema
  graduates.
- Optional: a file can be parsed against a throwaway local Postgres. Never against Supabase.

## The shape

A crawl **is a `night_plans` row** with rows beside it. Its link is the plan's `share_token`, its
life is the plan's `expires_at` (2 days after it starts), and the existing cleanup deletes it, so
everything beside it goes `on delete cascade`.

## Reading order

| File | Part | What it adds |
| --- | --- | --- |
| `0001_crawls.sql` | 1 | `crawl_details`, `crawl_stops`; `crawl_page`, `save_crawl`, `cancel_crawl`, `set_crawl_host`. The note about `lore_private.can_join_plan`. |
| `0002_crawl_rsvps.sql` | 3 | `crawl_rsvps`; `crawl_ask`, `crawl_decide`, `crawl_leave`, `crawl_take_off`, `crawl_set_cap`, and `lore_private.crawl_move_up` under one lock per crawl. Replaces `crawl_page` with the one that knows people, and `set_crawl_host` with the one that won't change who hosts once anyone else is on the crawl. Holds the server's one place for the host-visibility rule on a bar's crawl, `lore_private.crawl_bar_organizer_sees_everyone()`. |
| `0003_crawl_live.sql` | 4 | The night itself: `crawl_live` (where the crawl is, once the host has tapped), `crawl_checkins` (a tap on "I'm here", never a location), `crawl_moves` (the host's "Time to move", one per walk; a row the page reads, nothing is sent) and `crawl_late` ("Running late", only ever the person's own); `crawl_live_act` for every tap, answering with one word, and `crawl_live_page`, the night for people going and only while it's on; `lore_private.crawl_moment`, `crawl_ends_at` and `crawl_seen_by`. Replaces nothing: `crawl_page` is 0002's still, and the bar's-crawl rule is asked of 0002's one place, not written again. |
| `0004_crawl_recap.sql` | 5 | The morning after: `crawl_takes` (Loved, Fine or Meh, and a favorite stop), `crawl_nights` (which night of their own each person saved; nothing here writes a night for anyone) and `crawl_roll` (a photo's place on the roll; the photo itself is a `night_photos` row added through `add_shared_night_photo`, untouched); `crawl_night_seed`, the caller's own seed for their log, which only reads; `crawl_recap_act` for every tap, answering with one word; and `crawl_recap`, which hands out someone else's take as "loved it" or not and never as a Fine or a Meh. Replaces nothing, and asks the bar's-crawl rule of 0002's one place through 0003's `crawl_seen_by`. |
| `0005_crawl_partners.sql` | 6 | Partner bars: a slot, a code, a time and a number. |

`0001` to `0004` exist so far. Each later part adds its own file and doesn't edit an earlier one,
except where this table says a function is replaced.

## The host-visibility rule on a bar's crawl

On a crawl hosted by a bar, the person who set it up sees what the bar sees: the friends they follow
by name, plus a headcount. Never who asked to join, and never the waitlist. It lives in one place on
each side, and the two change together:

- Swift: `CrawlVisibility.organizerOfABarsCrawlSees` (`.asTheBar`), in
  `Packages/LoreCore/Sources/LoreCore/CrawlVisibility.swift`.
- SQL: `lore_private.crawl_bar_organizer_sees_everyone()` (`false`), in `0002_crawl_rsvps.sql`,
  section 2. `crawl_page` asks it as `v_sees_all`, and the file's self-test fails if it isn't `false`.

## Before any of this ships

1. Ben and Noah answer G1 to G10 in `docs/universe/bar-crawls.md`, section 3.
2. `lore_private.can_join_plan` learns to refuse a plan that has `crawl_details` (see the note in
   `0001_crawls.sql`). That changes a live function, so it is a real, reviewed migration on that day.
   `0002_crawl_rsvps.sql` lists two more of the same kind at its top: a block ends each one's place
   on the other's crawls, and `save_crawl` reports a cap under who's going as a problem.
   `0003_crawl_live.sql` lists two for the earlier drafts: `save_crawl` keeps the route's order once
   the night has begun, and `crawl_page` lists people through `lore_private.crawl_seen_by`.
   `0004_crawl_recap.sql` lists one for a live path: the log's save tags a night saved from a crawl
   to the first one saved from it, so the crawl is one shared night and the roll has a night to
   hang on. It also says plainly where the server differs from the phone: a photo added to the roll
   is part of its owner's night, so it outlives the crawl. Ben and Noah should read that before
   anything ships.
3. `docs/privacy-policy.md` says what a crawl keeps and who sees it, before anything is applied.
4. The pgTAP outlines become real files in `supabase/tests/`.
