# Tonight: discover nights, then send one to your people

> Example people and nights follow [`mockups/EXAMPLES.md`](../EXAMPLES.md): never "Priya" or "Tacos and a long walk", and use vivid, specific night names.


**Status:** mockups only. No app code, PR, migration or Slack post. This is a proposal for Noah and Ben to decide on together.

Noah's ask: "a bunch of people (global and friends) had these spots in their night last night or last weekend... with a map or a suggested night tonight and who you want to hang out with".

## Contact sheets
| Sheet | What it shows |
|---|---|
| `sheet-0-rounds.png` | Round 1 → Round 2 → final (Round 3) of the Plan sheet |
| `sheet-1-feed-and-plan.png` | Feed Tonight card · Plan sheet top · Swap a stop · Plan sheet scrolled |
| `sheet-2-dark.png` | The same screens in dark, plus the plan as a friend sees it in the app |
| `sheet-3-send.png` | Share sheet · web link (no app) · friend's in-app card · next morning's draft · share and web in dark |
| `sheet-4-cold-start.png` | No friends or no local data: the "Popular on Lore" fallback, light and dark |
| `sheet-5-nye.png` | New Year's Eve: "Where at midnight?", light and dark |

Single screens are next to the sheets (393×852 @3x). Each screen has a `-dark` twin except `plan-swap`, `feed-morning` and the two round screens.

## The final design (5 lines)
1. On Thursday to Saturday evenings and on NYE, the Feed's one prompt slot shows a **Tonight** card: a drawn map strip, "Out tonight?", and one line naming the best friend night ("Theo & Nia's #2 night, plus 2 routes...").
2. Tapping it opens **Tonight**, a sheet with the map as a header and a list of **routes, not places**. The first route is already picked and the map draws it. Each listed route is a friend's public night (named) or a route 5+ people did last weekend (never named).
3. The picked route opens up into its stops. **Swap** on a stop shows, in place, where people went next from the stop before, plus "Other" (the existing place search).
4. The footer is always visible. It holds **who**, with the 3 people you go out with most already ticked, and **one button: "Send to Sam, Jess and Maya"**. The button opens the iOS share sheet with the night link, and the plan also shows up as the Tonight card on those friends' feeds, with "I'm in".
5. The link opens on the web with no app (map, stops, who's in, "I'm in"). The "I'm in" taps pre-fill Who was there. The next morning the auto-draft already has the plan's stops and people: "Pasta, then jazz is ready".

With every default accepted, that is **2 taps from the Feed to the group chat**: the card, then Send.

## Rounds: what changed and why
**Round 1 (the starting concept, `round1.png`).** "Plan tonight" sheet with a list of popular routes, a separate map card, a "Who" chip row and "Send to the group". Save and Remix sit on every route.
- Problems: the map and the list said the same thing twice, and the map didn't show which route was which. Nothing was picked by default, so the button had nothing to send. Save on every row brought back Want to try. Remix (a random reshuffle) has nothing to do with your people. "14 people" is an exact count from a small user base. The routes were titled as strings of venue names, which read like a directions app.

**Round 2 (`round2.png`).** The map became the header and draws the selected route. One route card at a time in a swipeable carousel, with page dots. The first route is preselected. Swap moves onto the stops. Remix and Save are cut.
- Problems: a carousel hides 4 of 5 options, so people never see the friend nights. Swap opened its own screen, which made it a second search engine. "Who" sat in the scroll and dropped out of view. "Send to the group" didn't say who would get it. Sending only to the iOS share sheet meant that friends on Lore got nothing in the app and Lore never learned who said yes.

**Round 3, final (`plan-top.png` and the rest).**
- Vertical list. The picked route expands in place into its stops (the same route timeline as the night page). The others are one compact row each, so all 4 are visible on the first screen.
- Swap is inline: "After Via Carota, people went to" + 2–3 places + Other. No new screen.
- Who and Send are pinned in the footer. The button names the people.
- Send does two things with one tap: it opens the share sheet for the group chat, and it puts the plan on those friends' Tonight card. There is no new push kind; the text in the group chat is the ping.
- "I'm in" (app or web) becomes the night's pre-tag. It replaces the Who was there step for those people the next morning.
- Popular routes get a plain title from their kinds of stops ("Dinner, cocktails, a rooftop"). Friends' nights keep their own title.
- Counts are rounded down to 5+ / 10+ / 20+.
- One "do your #1 night again?" row (your own data) at the end. It also keeps the sheet useful for someone with nights but no friends yet.
- The feed card's chip moved to the right so it never covers the route. The NYE midnight stop is drawn in gold.

**Considered and cut:**
- A full-screen map with a bottom card (Apple Maps style). It looks fun, but who and Send end up behind a second drag.
- Remix/shuffle.
- Per-stop voting by the group. That is Partiful's job and the group chat already does it.
- A time picker. The route's usual times are shown, and the chat settles the time.
- A push to friends.
- "Area-only" routes for 3–4 people. They can't be sent, so they would be a dead end.

## What it replaces
| Cut | Why it can go |
|---|---|
| **Want to try**: the list sheet plus its 4 Save points (feed night Save, feed Save-a-stop, place-search bookmark, Spots/spot detail) | The job "remember a place for later" becomes "plan tonight". The feed card's bookmark is removed, and "Do this night" in the card's ··· menu opens Tonight with that route picked. |
| **#198 trending / popular / new-neighborhood / friends'-favorites hint cards** and the Anonymous trends setting | One Tonight card in the existing prompt slot covers it, built from routes and not venues. |
| **Profile "Map of places"** (Beli-style score map, `PlacesMapView`) | The MapKit code moves to the Tonight map: routes as lines with numbered stop pins. |

Net new surface: one feed card state (no new tab), one sheet, and one web page that reuses the invite page.

## Privacy rules
- **Other people's private nights never appear.** They may only add to a route's count, and only past the thresholds below.
- **Popular routes (private-inclusive aggregate):** a route (an ordered sequence of 2–4 venues on one night) counts distinct people.
  - It shows only when **≥5 people** did it, **≥2 of them people the viewer doesn't follow**, in the window (last Thu–Sun, falling back to 14 days).
  - At 5+, venues are named. The existing "neighborhood only at 3–4" tier is **not used for routes**, because an unnamed route can't be planned and would be a dead end.
  - Counts are bucketed (5+, 10+, 20+) and never name anyone.
- **Friends' nights:** only **public** nights of people you follow. A person is named only if their own copy is public. A private co-attendee is left out silently, not shown as "+1".
- **Popular on Lore (cold start):** built from public nights only, citywide, last 30 days, with no names.
- **No homes:** a stop is used only if it is a real place (MapKit POI). Custom or unnamed places, and any stop that looks like a home (a repeated overnight stop for the same user), are dropped. First and last stops are never drawn for unnamed places.
- **The plan link** can be read by anyone who has it, like the invite link. It shows the planner's first name, the stops and the first names of people who tapped "I'm in". Nothing else from anyone's profile.
- Blocked users never appear in routes, plans or "I'm in" lists, either way.

## Data needed (mostly Ben's side)
- **`popular_routes(area_geohash5, window)`**, precomputed in the existing pg_cron engagement job (Fri 3 PM and Sat 3 PM local, plus Dec 31 noon). It writes `popular_routes(area, window_start, stops jsonb[place_key, name, category, lat, lng, typical_time], people_bucket, non_followed_min_ok bool)`. The per-viewer "≥2 not followed" check runs in an RPC `tonight_routes(p_lat, p_lng)` that returns at most 3 rows. All thresholds live in `algo_params` (`route_min_people=5`, `route_min_nonfollowed=2`, `route_window_days=4`, `route_fallback_days=14`).
- **Friends' public nights** come from the existing `ranked_feed` / nights tables: the viewer's follows, public, last Thu–Sun, 2+ stops, with ranks.
- **Swap alternatives:** `route_next(place_key, area)`, the top 3 next stops after a place, from the same job with the same thresholds.
- **Plans:** reuse `nights` as a draft with `status = 'planned'` (or a small `night_plans(id, owner, date, stops jsonb, link_token)`). Use the #197 `pending_night_tags` link token for "I'm in" (web: first name only). Friends' Tonight cards read plans addressed to them. The morning auto-draft prefers a plan's stops when visits match them.
- **Your #1 night:** already on the device.
- **Map:** MapKit polylines between stop coordinates. Straight or arc lines, with no routing API call. The share preview image comes from `MKMapSnapshotter` on the device through `LPLinkMetadata`.

## Open questions
**For Noah**
1. Is the prompt budget "one card at a time" (the morning card until 4 PM, Tonight from 4 PM to 11 PM) or truly one a day? If it's one a day, a Saturday with a morning draft gets no Tonight card.
2. Should NYE start earlier? People plan NYE days ahead, so the card could show from Dec 28. Launch is NYE, so there is no "last NYE" data. The NYE routes come from the last two weekends, picked by which stop people were at around 12.
3. Cutting Want to try outright, or hiding it first (flag) for current users who saved places?
4. Copy check: "Out tonight?", "Plan it", "Send to Sam, Jess and Maya", "I'm in" / "Not tonight", "Where at midnight?".
5. Is "Do this night" in a friend's ··· menu enough, or should a friend night's page carry it too?

**For Ben**
1. Should a plan be a `nights` row with a status, or a separate `night_plans` table? Either way, RLS for link-token reads from the web page without a session.
2. Can the engagement job's per-night stop sequences be reused for `popular_routes`, and is geohash-5 the right area size for NYC (about 5 km)?
3. Does the auto-draft's visit matcher have a "prefer these planned places" hook, or does that need a new hook?
4. Can the web page (gh-pages, static) post "I'm in" to a Supabase RPC with only the link token? Rate limits and abuse need a look.
5. Should the share-sheet preview image come from MapKit snapshots on the device (no server)? This needs checking on a real phone: Messages should show the app-provided `LPLinkMetadata`.
