# People search + Fire: people and places you can reach

> Example people and nights follow [`mockups/EXAMPLES.md`](../EXAMPLES.md): never "Priya" or "Tacos and a long walk", and use vivid, specific night names.


These are mockups only: no app code and no PR. They're for Noah's ask to make browsing other people's profiles and nights a main reason to open Lore, and his follow-up for a **Fire** tab, the explore page where you see "trends and hot nights/places to go". Search and Fire are designed together, so they don't show the same things twice:

- **Search** finds a person, a night or a place.
- **Fire** is for browsing what's hot.
- **Every face** opens a profile.

iPhone 393×852 @3x, light and dark. The look matches #214 (round 3 profile and feed card): one 24 pt left edge, serif only for names and headlines, at most one accent action per screen. Gelasio stands in for New York and Inter stands in for SF.

## Update, rounds 7–9: one moment at a time, real NYC, the "Tonight" tab

Noah: "can we make them better?" These rounds address his critiques and the decisions that came with them. **Decided: the tab is Explore, with an outline compass** (it was Fire with a flame, which felt like Tinder; Tonight + moon was the interim default), and Activity uses a **bell**. File names still say `fire`.

### Sheets (replacing the R4–R6 versions)

| Sheet | Frames, left to right |
|---|---|
| `sheet-fire-map.png` | Resting map, dark (the hero) · Sam's route tapped · a crowd route (Weekend) · zoomed into Williamsburg · search on the map · resting map, light · route, light |
| `sheet-fire-map-states.png` | The three rotating moments (crown, rooftops, "on fire") · half · full · Weekend · Month |
| `sheet-fire-map-cold-start.png` | Today's data (Picks + your own nights) · a Pick tapped · brand new user · **Picks fading** as Williamsburg fills with real data · today, light |
| `sheet-fire-map-rounds.png` | R3 list · R4 · R5 · R6 · R7 · R8 · R9 (final) |
| `sheet-tabbar-options.png` | A: map + Search tab · B: map + Activity (bell), dark and light |
| `sheet-tab-name-options.png` | **Explore + compass (chosen)** · Tonight + moon (time control: Now · Weekend · Month) · Scene + sparkle · Out + moon and stars · Map + folded map |

### What changed

1. **One map moment at a time.** The moments rotate every few seconds: the crown on its block, the rooftop pulse, or "Williamsburg is on fire tonight". The peek sheet's serif line names the current moment, so the map needs no pill. The crown sits only on its block (Bedford & N 6th), and three small dots in the sheet show the rotation.
2. **Unmistakably NYC.** The shorelines come from approximate real coordinates and are drawn by hand.
   - The East River's bends (Corlears Hook, the Navy Yard and Wallabout Bay), Roosevelt Island, Governors Island and Newtown Creek.
   - The Williamsburg, Manhattan, Brooklyn and Queensboro bridges as thin lines.
   - Central Park, Washington Square, Tompkins, Union Square, McCarren, Domino and East River Park.
   - The grid's 29° tilt that breaks in the West Village and below Houston, a different grid in Brooklyn, and Broadway's diagonal.
   - No tiles and no map styles.
3. **Heat is light spilling along streets.** The heat colours only the street lines (an SVG mask) and adds a soft glow and a faint ambient wash, so a hot block looks lit rather than like a round blob.
4. **Copy in Lore's voice.**
   - "Tap the glow to see what's hot" is gone. The second line now names what's leading ("Westlight, Union Pool and Maison Premiere are leading").
   - The crowd card reads "A crowd favorite this week · Dinner, a bar, then over the bridge · 10+ people did this one this week". The privacy note is gone from the screen.
5. **Friends feel alive.**
   - Faces at route starts are 40 pt map pins.
   - A small "3 friends out tonight" face cluster sits under the search bar. It's built only from public nights already posted; there are no live locations. Tapping it fits their routes on screen.
6. **Light mode.** The palette is fixed (orange to coral to raspberry, lit streets on a warm white, blue water), so it no longer washes out. **Recommendation: the Tonight tab is always dark**, while the rest of the app follows the system setting:
   - It's a night map, and the heat reads as light.
   - The photo cards and faces pop on it.
   - It gives the tab its own mood, like Maps at night or a music player.

### Rounds 7–9

**R7: the new map and street light.** Still a crowd route on the resting map, small faces, the crown with a pill, and the old copy.

**R8:**
- Crowd routes are off the resting map.
- Bigger faces and the friends cluster.
- The copy is rewritten.

*Problem:* the moment still had a pill ("Rooftops up this week") on the map *and* a line in the sheet, saying the same thing twice and cut off at the edge.

**R9, final:** the moment is only a mark on the map (the crown or a pulse ring), and the sheet's line names it. What remains:
- the search bar
- the friends cluster
- your people's faces and routes
- the lit streets
- your dot
- one moment

### Thresholds (Noah: start at 3, keep everything in `algo_params`)

| What | Rule |
|---|---|
| Hot places and heat | **≥ 3 different people** per place or cell (was 5). Venues are public businesses. Public nights on public accounts only. A night counts once it's ≥ 3 h old. No homes. Opted-out users are left out. |
| Strangers' crowd routes | **≥ 3 people**, and **only shown the next day**: there are no crowd routes under *Now*, only Weekend and Month. **The first and last stops are dropped unless ≥ 5 people did them.** Never named, never with a face, counts bucketed (3+, 10+, 20+). Routes are more identifying than single places, because a sequence plus a time can point to a person, so they get the stricter rules. |
| Your people's routes | Only public nights already posted, as today. |
| Everything else | As before (trends ≥ 20 people and ≥ 40 nights). |

- **Tuning:** every number is a row in `algo_params` (`heat_min_people=3`, `route_min_people=3`, `route_endpoint_min_people=5`, `route_delay_hours`, `heat_min_age_hours=3`), so they can be raised as Lore grows.
- **Needs Ben's OK:** his `popular_spots` hard-codes a floor of 5, and `algo_params` can only *raise* it today. Lowering it to 3 is a change to his function.

### Picks (renamed from Lore picks)

- **Auto-generated** from well-known venues by category, neighborhood and time: for example a cocktail bar, then late-night food, then a music venue, with loose times ("Music around 9, dinner after 11").
- Labelled honestly: "A pick · suggested from well-known spots".
- **Never drawn as heat, never with a crowd count, never worded as if people went there.** On the map they are dotted gold routes.
- **They fade out module by module.** As soon as an area or module reaches its threshold with real data, the real layer replaces the Picks there (`q04`: Williamsburg glows for real, and the Picks elsewhere dim). Once every module has real data, Picks stop.
- **Data:** a small curated venue list per city (name, category, neighborhood, coordinates, typical hours), combined on the server or the phone by simple templates. No user data.

### Tab name

- **Chosen (Noah): Explore, with an outline compass**, filled neither on nor off, like the other glyphs. The time control reads **Tonight · This weekend · This month**. All the map sheets (`sheet-fire-map*`, `sheet-tabbar-options`) and the prototype use it.
- The options that were considered are kept on `sheet-tab-name-options.png`: Tonight + crescent moon (with the time control as Now · Weekend · Month), Scene + sparkle, Out + moon and stars, and Map + folded map.
- Alternatives on `sheet-tab-name-options.png`: Scene + sparkle, Out + moon and stars, Map + folded map.
- Activity uses a bell: outlined, filled when selected, with a small dot when there's something unread.

## Update, rounds 4–6: Fire is map-first, and a 5-slot tab bar

Noah on the list version of Fire (R1–R3 below): "make this wayyyy more interesting, I like the map layout". Fire is now **the map**. Search lives on Fire as a floating bar, and the tab bar has 5 slots so the + is centered.

### New sheets

| Sheet | Frames, left to right |
|---|---|
| `sheet-fire-map.png` | Peek (dark, the hero) · a friend's route tapped · a crowd route tapped (no names) · zoomed into Williamsburg (venue pins, your own scores) · search typed on the map · peek (light) · route (light) |
| `sheet-fire-map-states.png` | Sheet positions: peek · half · full. Time control: Tonight · This weekend · This month (the heat moves). Then half (light). |
| `sheet-fire-map-cold-start.png` | Today's data (Lore picks drawn as gold routes, your own nights as thin lines) · a Lore pick tapped · brand new user · today (light) |
| `sheet-fire-map-rounds.png` | R3 (the list) · R4 · R5 · R6 (final) |
| `sheet-tabbar-options.png` | **A:** Fire map, then the Search tab · **B:** Fire map with the search bar, then Activity (dark and light) |

### Fire, final (R6)

- **The page is a dark, moody map** of Manhattan below Midtown, the East River and North Brooklyn. It's drawn by hand: no tiles, no map style, nothing branded. Light mode exists, but dark is the hero.
- **Heat:** hot places glow as soft pools, so a neighborhood lights up ("Williamsburg is on fire tonight"). Zooming in turns the pools into venue pins with names. Your own spots show your score, as in the profile's Map of places.
- **Routes, not places** (the same idea as Tonight):
  - Your people's public nights are rose lines, with the person's avatar at the first stop.
  - Crowd routes are dotted amber lines. They are never named and never shown with a face.
  - Tapping a route lights it up with numbered stops 1–2–3 and dims the rest. The bottom card then shows the night (title, who, score, stops) and one accent action, **Try this night**: #214's share. It's an idea, not a plan.
- **One floating search bar** ("Search people, places, nights"). It opens the same people-first search over the map: Recent and People you may know before typing, then People / Your nights / Places. The header magnifiers from R3 are gone.
- **Sheet:** peek / half / full.
  - **Peek:** the time control plus one serif line ("Williamsburg is on fire tonight").
  - **Half:** Hot right now cards, then Your people out.
  - **Full:** the list (Hot right now ranked, Your people out, This week).
- **Time:** **Tonight · This weekend · This month** sits in the sheet's header, not floating, and the heat animates between them.
- **Map moments instead of trend cards:** one pulsing label ("Rooftops up this week", or "Greenpoint is new this month").
- **One playful thing:** the weekly **♛ Hottest block** crown on the map. The "city pulse" meter was cut in R6.

**Why a full-screen map with a bottom card works here when Tonight R3 rejected it:** Tonight is for *sending*. Who and Send had to stay visible, and a drag hid them. Fire is for *browsing*: there's nothing to finish, the map *is* the content, and the one action (Try this night) appears only after you tap a route.

### Rounds 4–6 ("way more interesting, still simple and beautiful")

**R4: map-first, everything on.**
- Heat for the weekend, 3 friend routes, a crowd route and a Lore pick, all numbered.
- Two pulse labels, the crown, a floating Tonight/Weekend/Month control, an "NYC pulse" meter, 3 floating map buttons (locate, list, people), and the sheet at half.

*Problems:* 9 floating pieces, numbered pins everywhere so nothing reads, and three playful ideas competing (pulse, crown, trends).

**R5: layers by zoom.**
- Numbers only on a tapped route.
- Venue pins only when zoomed.
- The floating buttons are gone, and the sheet starts at peek.

*Problems:* still 3 floating pieces (search, time control, pulse meter), and the peek line was a stat ("2 of your people are out · 3 hot routes").

**R6: final.**
- **One floating piece** (search). The time control moved into the sheet header.
- The pulse meter is cut, and only the crown stays.
- The peek is one serif line.
- Your avatar sits only on your people's routes.
- Crowd routes are dotted and never named.

Floating chrome went **9 → 3 → 1**. The resting map has no accent action besides the +; Try this night appears only once a route is picked.

### Tab bar: two options with 5 slots and the + centered

- **A. Feed · Fire · + · Search · Profile** (Noah's idea). Search is its own tab, so Fire has no floating bar (`t04`, `t05`).
- **B. Feed · Fire · + · Activity · Profile** (Instagram's old Home · Explore · + · Activity · Profile). Search is the floating bar on Fire's map. **Activity** is a new, calm inbox (`t02`):
  - Two groups: Today and This week.
  - One row per event: avatar, text, and a thumbnail (or one grey pill).
  - The events: follow requests, being added to a night, likes, comments, shared-night photos, the verdict ("Birthday that ended on a ferry is a top 3 night for all four of you"), "Rank yours?", and new followers.
  - A small dot on the tab when there's something new.
  - Today none of this exists in the app; these only arrive as push notifications.

**Recommendation: B.**
- Search is an action, not a destination, and Fire already carries the bar. A Search tab would be a second way into the same screen.
- Lore has no place to see who liked, tagged or added to your nights, and B gives it one.
- With A, the people-first search is one tap closer from the Feed. With B, you open it through Fire (one extra tap).

### Data needs for the map (read-only checks only, Dec 14)

| Layer | Data | Privacy rule | Computable today? |
|---|---|---|---|
| Heat (tonight / weekend / month) | Ben's `popular_spots` with time windows: `p_since` and `p_until`. Plus a `heat_cells(p_lat, p_lng, p_window)` aggregate: distinct people per ~500 m cell (geohash6), strength in 3 buckets | ≥ 5 different people per place or cell, ≥ 2 of them people you don't follow. Public nights on public accounts only. A night counts only once it's ≥ 3 h old (no "right now"). No homes (Tonight's rule: real POIs only; repeated overnight stops dropped). Opted-out users are left out. | **No.** Nothing reaches 5 people (8 users, 5 nights). The cold start shows the city mood instead. |
| Crowd routes | `hot_routes(p_lat, p_lng, p_window)`: Tonight's proposed `popular_routes` aggregate (ordered 2–4 stops), from the same pg_cron job | ≥ 5 people, ≥ 2 not followed, counts bucketed 5+/10+/20+, never named, no face | **No** (not built) |
| Your people's routes | Public nights of people you follow (`ranked_feed` and nights/stops with coordinates) | What you can already read. Private co-attendees are left out. | **Yes.** `ranked_feed` is live, and 8 of 10 stops have coordinates. |
| Your own nights (cold start) | On the device | Only you | **Yes** |
| Your scores on zoom | On the device (`PlacesMapView` data) | Only you | **Yes** |
| Lore picks | A bundled JSON per city (places and 2–3 stop routes) | Editorial | **Yes**, once someone writes it |
| Crown, pulse labels | Derived from the heat and trend aggregates | Same thresholds as Trends (≥ 20 people and ≥ 40 nights per window) | **No** |
| Activity (option B) | A new read-only `my_activity(p_limit)` RPC over existing tables: `night_likes`, `night_comments`, `night_tags`, `follows`, `follow_requests`, plus #227's contributions and verdict | The rows you already get as push | **Yes**, the tables exist. The RPC is new. |

**Code impact (adds to the estimate below):**
- `FireView` becomes a `MapKit` map with custom overlays (heat as an `MKOverlayRenderer` or SwiftUI `Canvas`, routes as `MapPolyline`) and a 3-detent sheet (`presentationDetents`).
- The search screen is presented from Fire's bar.
- `AppTab` gains `activity`, with a new `ActivityView` (B) or `search` (A). `HeaderView` drops the magnifier.
- The map style is Apple's own muted or dark `MapKit` style, recoloured. The drawing in these mockups only stands in for it.

## Sheets (rounds 1–3)

| Sheet | Frames, left to right |
|---|---|
| `sheet-people-search-flow.png` | Feed with the one magnifier · search before typing · "sam" · "okafor" (real-name match) · no results with invite · the profile you land on |
| `sheet-people-search-browse.png` | Before typing (Recent + People you may know) · after "Friends from your contacts" · cold start with 0 friends |
| `sheet-people-search-doors.png` | Feed byline: Sam and Kemi are doors · night page: the people row opens Who was there · the Who was there sheet · Sam's profile (#214) · private account, locked · private account, Requested |
| `sheet-people-search-dark.png` | Dark: before typing · results · cold start · night page · Who was there · private account |
| `sheet-people-search-rounds.png` | Search R1 · Search R2 · Search R3 (final) · Fire R1 · Fire R2 · Fire R3 (final) |
| `sheet-fire-tab.png` | Fire top · Fire scrolled (trends, Try this night) · **data sources marked for Ben** · Feed with the new tab bar |
| `sheet-fire-cold-start.png` | Today's data (about 8 users): your people's nights + Lore picks · brand-new user with 0 follows · "How Fire fills" (each module's data, threshold and fallback) |
| `sheet-fire-dark.png` | Dark: Fire top · scrolled · today's data · brand new · How Fire fills |
| `screens/*.jpg` | Every frame at 2x, light and dark |
| `src/` | The generator (`ps.py`, plus `p3base.py` and `p3_screens.py` from `cards-v2/round3`). It needs `/home/claude/lorework` and `/home/claude/cardwork/render2.py`. |

The dashed outlines and the black tips are mockup notes, not UI.

## The final flow

### Tab bar (superseded by the 5-slot options above)

**Feed · Fire · + · Profile.** There are four equal slots. The + stays the only accent control. Fire uses the flame glyph, outlined when the tab isn't selected and filled when it is. See open question N1 about where the + sits.

### Headers (superseded: B moves search to Fire's floating bar)

- Feed and Fire: "lore." plus **one grey magnifier**.
- Profile: "lore." plus the gear, unchanged.
- The magnifier opens the same search screen from both tabs.
- Nights → "Best first ▾" → Search opens it too.

### Search: one screen, people first

1. **Before you type:** two sections, **Recent** and **People you may know**.
   - Recent holds people, queries and places, and is kept on this phone. There's one "Clear" for the whole list and no × on each row.
   - People you may know comes from `suggested_follows` (#201). Each row has the reason under the handle ("4 mutual friends", "Out with Sam and Jess 2×", "Tagged you on Oysters, then a secret disco") and a grey Follow pill.
   - Under them is one quiet row: **Friends from your contacts**.
2. **Typing:** results come in three sections.
   - **People**, matched on real name *and* username, with up to 3 rows and "See all N people".
   - **Your nights**, as today: title, who you were with, stops.
   - **Places**, as today.
   - The matched letters are drawn in the accent. "okafor" finds Jérémy Okafor (@jbot), whom username-only search can't find.
3. **No results:** "No one called "Maddie" on Lore yet", then **Invite Maddie to Lore** (the invite link) and the contacts row. Invite only shows up where it helps.
4. **Contacts:** tapping the row runs today's private match.
   - The matches show inside search as two lists: **on Lore** (Follow) and **Not on Lore yet** (Invite in grey text).
   - "Matched privately. Lore never posts or keeps your contacts."
5. **Cold start (0 friends, no suggestions):**
   - Headline: "Find the people you go out with".
   - One accent button: **Check my contacts**.
   - One quiet row: **Invite friends to Lore**.

### Every name and face is a door

- **Feed card:** the author's avatar and name open their profile. That already works (`ProfileLink`). The name in "with Kemi" should do the same when Kemi is a tagged account; a name typed by hand stays plain text.
- **Night page:** tap the people row ("You, Sam, Ben and Maya") and the **Who was there** sheet opens.
  - Each person is one row: avatar, serif name, "@handle · ranked it #2", and the follow state.
  - Tapping a row opens the profile.
  - Today, the night page's "with" line is plain text and goes nowhere.
- **Private account** (as today in `LockedHero` and `FriendProfileView`):
  - The header shows the name, @handle, "🔒 Private account" and **Follow** (the screen's one accent action).
  - The frosted card shows a lock and the "?.?" ticket, with "Jordan's nights are private. Follow to ask. Their #1 night and the rest show up here once they accept." After you tap Follow, the pill reads **Requested** and the card says "Request sent. …".
  - New: one grey line when you share a night ("You were both on Oysters, then a secret disco"), because you can already see that night.
- The *logging* step "Who was there?" keeps tap = select. Opening profiles there would fight with tagging.

### Fire R3, the list version (superseded by the map, R6)

Fire opens on **"Hot this week"**, with the city as quiet text ("New York ▾"). The modules come in this order:

1. **Hot right now:** places most logged in the last 3 days.
   - Photo cards with the name and neighborhood. A place with no photo gets the drawn place card from rank-fun.
   - No counts and no badges. The order is the only signal.
2. **Hot nights:** **From your people** first (people you follow, then public friends of friends), then **Around New York**.
   - The rows use #214's night row: cover, serif title, "Sam · Thu · Noodle Bar → Song Room", score.
   - Every name is a door.
3. **Trends:** at most 2 plain lines, such as "Rooftops are up this week / More rooftop stops than last week in New York" and "Thursday is the new Friday". No percentages and no arrows.
4. **Try this night:** one card.
   - It's labelled "An idea, not a plan". It has a photo, a serif title ("A West Village Thursday"), the route and loose times.
   - Its one accent action, **Send to the group chat**, is #214's Try this night share: the iOS share sheet with "this, tonight? 👀" and the link.
   - No RSVP, no calendar and no plan object.

Fire shows the same night rows and place cards as Search and the profiles, so there's nothing new to learn.

## Privacy rules for Fire (aggregates only)

| Module | Counts only | Minimum before it shows |
|---|---|---|
| Hot right now | Public nights on public accounts, last 72 h. Not your own. Not anyone you blocked or who blocked you. Not anyone with `share_in_trends` off. | **≥ 5 different people** per place (Ben's `popular_spots` floor; `algo_params` can only raise it). Repeat logs by one person count once. |
| Hot nights, from your people | Nights you can already read today (RLS unchanged), plus public nights on public accounts of friends of friends | Nothing new is revealed. A friend of a friend's night also needs ≥ 2 likes. |
| Hot nights, around you | Public night, public account, within 25 km, last 7 days | **≥ 3 likes from ≥ 3 different people**, and the night is at least 12 h old, so it never says where someone is *right now* |
| Trends | Counts by category and by weekday for the city. **No place names, no people.** | **≥ 20 different people and ≥ 40 nights** in the city in *both* windows compared, and a change of ≥ 15 %. Shown as words, never as numbers. |
| Try this night | A route built from places, never a copy of one stranger's night with its times | Every stop passes the Hot right now rule, or is a Lore pick |

- **Always excluded:** private ("Only me") nights, every night on a private account (even if you follow it), blocked pairs, and opted-out users.
- **Location:** the phone sends its coordinate rounded to 2 decimals (about 1 km), or a city you pick. It isn't stored.
- **Before Fire ships:**
  - The privacy policy needs the line Ben drafted in `docs/popular-spots.md`.
  - The held `users.share_in_trends` migration should land, so people can opt out.

## Cold start (live today, read-only check, Dec 13)

Live today: 8 users, 5 nights, all of them public, 0 private accounts, 10 stops (8 with coordinates). No place reaches 5 people. `popular_spots` isn't applied. There is no `share_in_trends` and no city column. `suggested_follows`, `ranked_feed` and `who_was_there_suggestions` are live. `algo_params` exists.

**Fallback ladder:** your people → your city → **Lore picks** (a hand-picked list per city, always labelled "Picked by us while New York warms up").

- **Today** (`c01`):
  - Hot nights shows *From your people* only.
  - Hot right now becomes **Lore picks**.
  - Trends are hidden, with one honest line: "Hot places and trends show up once enough people log nights here."
  - Try this night is built from a Lore pick.
- **Brand new, 0 follows** (`c02`): Lore picks, a quiet **Find your friends** row (it opens Search) and a Lore pick Try this night.
- A module that can't fill disappears. Fire never shows an empty box or a zero.

## Rounds ("can it be better: simpler, more fun, fewer elements?")

### Search

**R1: port Find friends into search.**
- People / Nights / Places segments.
- A Find friends card with three pills (Sync contacts, Invite and Share code; two of them in the accent).
- People you may know with accent Follow pills and a × on each row.
- A Top nights carousel and a Popular spots slot.

*Problems:* 5 accent controls, two sets of controls (segments and sections), and the × repeated on every row. It's a dashboard, not a search.

**R2: one list.**
- The segments are gone; results are one list: People, then Your nights, then Places.
- Follow pills are grey, and the × is gone (a long press hides a suggestion).
- Contacts and invite became rows.

*Problems:* the empty state still has 5 blocks (contacts, invite, people, top nights, popular spots), and the top nights and spots repeat what Fire now does.

**R3: final.**
- Before typing, only Recent and People you may know show, plus one quiet contacts row.
- Invite appears only where it helps: no results, Not on Lore yet, cold start.
- Top nights and popular spots moved to Fire.
- Recent lost its × on each row (one Clear).
- The cold start got one accent button.

Counts on the empty state: buttons and pills (rows not counted) go **13 → 5 → 6**, blocks go **6 → 5 → 3**, and accent controls go **5 → 0 → 0**. R3 has one more Follow pill than R2 because a 4th suggestion now fits.

### Fire

**R1: dashboard.**
- Header with a pin, search and the gear.
- Tonight / This week / Month chips, and a heat map card with "Open map".
- A 2×2 grid with "23 logs" badges and bookmarks.
- A "+38% Rooftops ↑" card with share.

*Problems:* 3 header glyphs, 10+ controls, and counts that hint at how many people went where (a privacy leak at small numbers).

**R2: one column.**
- The chips and the map are gone, and there's one magnifier.
- Still there: "12 people" on cards, "+38%" trends, a flame on every heading, and Save / Send / Plan it on the idea.

*Problems:* the numbers, the flames everywhere, and "Plan it" goes against Noah's "ignite ideas, never set plans".

**R3: final.**
- No counts or percentages anywhere; the order and the words carry the meaning.
- The flame lives only in the tab bar.
- Trends are 2 plain lines.
- Try this night has one action (Send to the group chat) and is labelled "An idea, not a plan".
- Hot nights starts with your people.
- The cold-start ladder is added.

Counts on the first screen (tab bar not counted): buttons, pills and glyphs go **13 → 5 → 3**. Accent-coloured elements go **6 (4 count badges, a flame, a +38% chip) → 5 (3 flames, Send, Plan it) → 1 (Send to the group chat)**.

## What gets removed

- **The Find friends sheet** (`FindFriendsView` as a sheet) and its **"person.badge.plus" Find Friends pill** on the feed.
- **The big "Invite friends to Lore" accent button** above the feed (`inviteAndFindFriends`). Invite now lives in Search: no results, Not on Lore yet, cold start.
- `FeedFirstRunCard`'s two rows (Sync / Search by username) become one row, "Find your friends", which opens Search.
- The leaderboard's and onboarding's "Find friends" now open Search, with the contacts section showing.
- `SearchView`'s own-nights-only scope: it becomes the one search. The Nights "Best first ▾ → Search" entry opens it.
- Ben's popular spots slot in search, which moved to Fire.

## Code impact estimate (no code written)

| Area | Files | Size |
|---|---|---|
| Fire tab | `RootView.swift`: `AppTab { feed, fire, profile }`, a 4-slot tab bar, `HeaderView` with the magnifier on Feed and Fire. New `Views/FireView.swift`. | M |
| Fire logic | New LoreCore `Fire.swift`: which module shows, the fallback ladder and trend wording, all pure. Tests in `LoreCoreTests/FireTests.swift`. Lore picks as a bundled JSON per city. | S–M |
| Fire data | `SupabaseAPI`: `fetchPopularSpots(…since:)` (extends Ben's call), `fetchHotNights`, `fetchTrendLines`. Each returns empty until its migration is applied, like `fetchSuggestedFollows`. | S |
| One search | `SearchView.swift` rewritten as the unified search: people via `searchUsers`, suggestions via `fetchSuggestedFollows`, Recent in `UserDefaults` per account. The contacts and invite parts of `FindFriendsView.swift` are pulled out into a reusable section, and the sheet is deleted. | M |
| Real-name search | `SupabaseAPI.searchUsers`: `or=(username.ilike.*q*,display_name.ilike.*q*)` on `public_profiles` (it already has `display_name`). New filter builder plus escaping tests. | S |
| Entry points | `FeedView.swift` (remove `inviteAndFindFriends` and the Find friends sheet; first-run row → Search), `FriendLeaderboardView.swift`, `OnboardingView.swift` | S |
| Doors | `NightRecapView.swift`: the people row opens a new `WhoWasThereSheet` with `ProfileLink` rows. The tagged name in the feed byline gets a `ProfileLink`. Private profile: one "You were both on …" line in `FriendProfileView.swift`. | S |

**Database** (read-only checks only; nothing was written):
- **Search:** no change is needed. `public_profiles` (security invoker over `lore_private.public_profile_rows()`) already returns `display_name`. Only 1 of 8 users has one today, so the app must fall back to the username.
  - At scale, the view is a function scan, so ilike can't use an index. Later, a `search_profiles(q)` RPC with a `pg_trgm` GIN index on `users(username, display_name)` would fix that. `pg_trgm` isn't installed; `users` has only btree indexes on `id`, `username` and `invite_code`.
- **Fire:**
  1. Ben's `popular_spots` (not applied), plus an optional `p_since timestamptz default null`, so Fire's "Hot right now" and the first-run grid share **one metric and one 5-person floor** (instead of a parallel metric).
  2. New `hot_nights(p_lat, p_lng, p_limit)`.
  3. New `trend_lines(p_lat, p_lng)`, read from a small aggregate table filled by the `pg_cron` job pattern from #201.
  4. The held `users.share_in_trends` migration.
  5. The privacy policy line.

## Open questions

**For Noah**

1. **The +:** with 4 equal slots, the + sits right of center. Keep it there, or move logging into the Feed header and leave the tabs at Feed · Fire · Profile?
2. **Lore picks:** who writes the first New York list (about 12 places, 3 Try this night routes)? It's the only thing Fire can show at today's size.
3. **Follow pills** on People you may know: keep one-tap Follow, or make rows open the profile only (fewer buttons, one more tap)?
4. **The magnifier on Fire too** (same screen as on Feed), or only on Feed?
5. **The feed's trend cards** from the approved Dec 12 engagement mockups ("Trending in the West Village", "Popular on Lore") would repeat Fire. Should they move to Fire? Their rules also differ: those mockups let private nights feed trends at ≥ 3 people and public trends show at ≥ 2. Fire uses Ben's stricter floor (≥ 5 people, public nights on public accounts only). Pick one rule set for both.

**For Ben**

1. Is it OK to extend `popular_spots` with `p_since`, so Fire reuses your function and floor? A 72 h window will rarely reach 5 people at first, and the ladder handles that.
2. Who owns `hot_nights` and `trend_lines` (SQL, pgTAP, applying)? Are the thresholds above fine?
3. Real-name search: is the `or=` filter on `public_profiles` OK for now, with the trigram RPC later?
4. Your popular spots slot moved from Search to Fire, and the first-run grid stays yours. Does that split work with onboarding imports?

Nothing gets built until Ben OKs it.
