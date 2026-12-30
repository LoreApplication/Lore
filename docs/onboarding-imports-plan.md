# Onboarding imports: plan

A new Lore account starts empty, and scores don't show until 10 nights are ranked. Beli gets past this by suggesting places you've probably already been. Lore can do the same for nights: read the calendar and photo library on the phone, suggest likely past nights, and let the person keep or skip each one. A kept night is a normal night, with every stop ranked. It takes one gut take and at most two comparisons.

**Status:** phase 1 and the lighter ranking are built in the PR that adds this file, with Ben's answers from Dec 13. The app works without any database change. One migration, `20261214154032_batch_past_night_pushes.sql`, keeps a run of past nights from sending a push each. It is written but not applied.

## The flow

1. **Where it starts**
   - **Onboarding:** it comes up after "Find friends first" closes. "Log last night →" still goes straight to logging.
   - **Nights, while it's empty:** "Add past nights" under "Log last night →".
   - **Settings → Your nights → Add past nights**, at any time.
2. **Pick sources.** Calendar and Photos are separate rows with their own Continue button. Either one is enough. The iOS prompt appears only when its button is tapped.
3. **Scan.** On the phone. Only the spots of some evenings go out, to ask Apple Maps if they were a bar or a restaurant (see "What makes a night"). Suggestions start with the past 3 months and go further back only if few turn up (see "How far back").
4. **Review, one night at a time, newest first.** "Was this a night out?" (Noah's design A, the photo map). Under the title, the date and why it's suggested ("Saturday, Dec 5, 2026 · Mara's birthday · 9 photos"). Then a map of the night: a pin per stop, numbered like the list, joined by a dashed line in time order. A pin is one of the stop's photos (from the phone, never uploaded before Keep), or the place's category when it has none. Tapping a photo opens all the night's photos, that stop's first. No photos and no locations: no map. The map is hidden from VoiceOver; the list says the same, and a stop with photos has a "See photos" action. Under the map: "9 photos will be added · Choose". Then a card per stop: its number, name, "9:15 PM · 3 photos", and **Change**. The card is the whole editor (Noah, Dec 23 2026: "I guess those should just be one page"), and agreeing with all of it is one tap on the pinned button. On the card you can:
   - rename the night: its name is a headline over the map, and a tap edits it. The name of its calendar event is filled in, and the card says followers will see it. A night from photos alone gets the same default name as a logged night;
   - fix a stop Lore isn't sure of in one tap: its top three places are on the card. A sure stop is only its name, time and photos. On both, **Change** has the other places, **Someone's place** (`DeepvisionConfig.defaultHousePartyLabel`) and **Search**. A stop with no bar or restaurant near it is a house party already, and a night of nothing else isn't suggested;
   - open a stop with **Change**: "Was it one of these?" with the places nearby as buttons, **Search** (the logging screen's place search), its time, the stop's take ("Same take as the night" unless you give it its own, for the one bad bar on a great night), and **Remove**;
   - **Add a place** that has no photo, with Log a night's own "Anywhere else?" sheet. It goes on the night at its time, opened so the time can be set;
   - **"Anywhere in between?"**, a quiet dashed row in its place in the list, where 90 minutes or more pass between two stops (`nightGaps` in LoreCore; the two longest at most, never beside someone's place or into the morning after). It opens the same sheet with places near and between the two stops, and the place goes in at the middle of the gap. Its x puts it away for that night, and it goes once a place is added there;
   - keep the night to yourself with **Only me**;
   - choose the photos: every photo starts checked; **Choose** (or tapping a pin) opens them full screen, each with a check to take it out;
   - **Keep and rank →**, or **Not a night out** (it isn't suggested again).
5. **Rank.** One gut take for the night, then up to two comparisons, then the reveal (see "Ranking a past night"). Closing partway saves nothing and the card is still there. Changes on a card stay on the phone (`ImportEditStore`) until its night is kept or put away, so leaving the screen loses none of them.
6. **Next card**, until there are none. If older nights are left, the last screen offers "Look further back". Skipped nights don't come back unless you tap "Show skipped nights again". After the last card it also says "You can re-rank any night from Nights."

Nothing is kept in bulk. Each night needs a take, and only the person can give it.

## Ranking a past night

Ranked like a new night, ten three-stop nights are 40 gut takes plus comparisons. Ben chose a lighter way for past nights. Nights you log yourself are ranked as before.

1. **One gut take for the night:** Loved it, It was fine or Not great.
2. **Up to two "Which was better?" comparisons**, against other nights with the same take. With only one such night there is one comparison, and with none there are none.
3. **The stops copy the night's take.** Each lands in the middle of that group in its category, with no questions. A stop given its own take on the card keeps it.

**Rank every stop** is a link on the gut take step. It opens the full ranking: a take and comparisons for each stop, then the night. A take picked on the card is marked "your pick" on its stop.

Two comparisons can't place a night exactly in a long list. It goes in the middle of the places its answers leave open, so beating two nights doesn't make it your best ever. The same goes for copied stops: their group is yours, their place in it is a guess.

**Changing it later** works as for any night: press and hold it on Nights and tap Re-rank, or open Edit night, which has Re-rank for the night and for each stop. Re-ranking has no limit on comparisons. Re-ranking the night doesn't change its stops' takes.

The number 2 is `maxComparisonsPerImportedNight` in `RankingConfig`, next to the general `maxComparisonsPerInsert` (0, no limit). `RankSession.oneTake` runs the flow, and `placeStopInMiddle` in `LoreCore` places the stops.

## Sources

| | Calendar (EventKit) | Photos (PhotoKit) |
|---|---|---|
| Reads back | 24 months | 24 months |
| Reads | Event name, start, end, location, and the start of its notes (a booking often names its place there) | When and where each photo was taken, and the words in up to 2 photos per stop, the sharpest (below), plus how high up each photo was. The card shows the night's photos on the phone; the checked ones are read at full size and uploaded only after Keep, like photos added in New night out (up to 6 a stop). |
| Keeps | Events starting 2 PM to 4 AM with a place in the location field. One is a night by itself | Photos taken 2 PM to 7 AM, when they make a night ("What makes a night", below) |
| Leaves out | All-day, cancelled and declined events; birthday and subscribed calendars; video calls; street addresses (often someone's home); flights, hotel check-ins, medical and similar appointments | Screenshots, photos with no location or a vague one, and spots that look like home |

Night dates follow the rule the rest of the app uses: before 7 AM belongs to the night before (`nightAfterMidnightEndHour`). Times are read in the local time of where the photo or event was (`ImportTimeZones.swift`, the nearest of a list of cities), so 9 PM in Lisbon is an evening whatever time zone the phone is in now.

## How far back

The numbers are in one place, `NightImportConfig`. `NightLookback` does the stepping.

| Number | Now | What it does |
|---|---|---|
| `lookbackStepMonths` | 3 | Where it starts, and how much further each step goes |
| `enoughNights` | 5 | Fewer than this and it goes another step back by itself |
| `maxLookbackMonths` | 24 | It never goes past this |
| `maxNights` | 30 | Nights in one pass |

Only nights that get a card count as turned up. One whose places Apple Maps can't name doesn't. "Look further back" starts another pass from where the last one stopped.

## Permissions and privacy

- **Ask in context.** No prompt at launch. Each source is asked for by its own button, next to what it's for. Saying no to one leaves the other working. A source that is off links to iOS Settings.
- **Process on the device.** Filtering and clustering are plain Swift in `LoreCore`, with no network access. Signs in photos are read with Apple's Vision on the phone, and the words are dropped after the guess.
- **Nothing reaches Lore's server until the night is kept and ranked.** Then only what any logged night saves: name, date, stops and ranks. The name starts as the calendar event's, unless the person changes it. Photos and their locations are never saved or uploaded, and neither is any event that isn't kept.
- **Apple Maps names the places.** This is the one thing that leaves the phone before a night is kept. For the card on screen and up to two nights after it (so they're ready when you get there), Lore sends Apple the middle point of a group of photos, or the place and city named in the event. An event with no city is looked up around where the person was that day, or where they usually are. It doesn't send photos, times or event names, and it stops when the screen closes. The screen says so before asking for access. Place search and visit detection already use Apple Maps the same way.
- **Event names become the night's name** if it's kept. The card says so under the name, since followers see it.
- **Kept on the phone:** the dates of skipped nights, per account. Nothing else from the scan is stored.
- **Photo access** works with "Selected Photos" too; it just finds less.

`docs/privacy-policy.md` and `docs/app-store.md` are updated in this PR. The published privacy page (gh-pages) must be updated before this ships.

## Matching

All of this is in `NightImport.swift` in `LoreCore`. The numbers are in `NightImportConfig`.

**Photos into stops**
1. Drop photos outside night hours, or with accuracy worse than 200 m.
2. Group by night.
3. Find likely homes: a spot (150 m) with photos on at least 5 nights and at least 20% of all photo nights. Drop those photos.
4. Set aside photos taken on the way: walking or riding between the photos before and after, or a lone one blocks away from where you were minutes before and after (`PhotoMotion`). They make no stop, but stay with one they were taken beside.
5. Walk each night in time order. A photo within 120 m of the current group joins it; otherwise it starts a new group.
6. Cut a group where the photos moved next door: at least 40 m, and twice how vague the locations are, with 3 minutes or more without a photo and 2 photos or more on each side.
7. A group needs 2 photos to be a stop. Groups at the same spot become one stop, unless 3 hours passed between them: then it's another visit, guessed for its own hour. At most 6 stops a night, the ones with the most photos.

**What makes a night** (`photosMakeANight`), from photos alone. Two photos used to be enough, so a sandwich was a night out. Now it takes one of:
- **A few places:** photos at 2 or more places more than 120 m apart, at least one of them after 8 PM.
- **One place, late:** 3 or more photos there after 9 PM, with 30 minutes or more from the first to the last.
- **One photo somewhere you go at night** (Ben, Dec 27 2026): after 6 PM, at a bar, restaurant, club or concert venue. It has to be the nearest place Apple Maps knows, with its pin within 40 m, and the photo's location no vaguer than 65 m. The phone can't tell by itself, so the scan asks Apple Maps about the spots of evenings nothing else made a night: up to 24, newest first, for a few seconds (`NightFinds.settled`). Offline, those evenings aren't suggested, but one already found stays.

Home doesn't count, and neither does the office or another weekday habit: a spot (150 m) with daytime photos (7 AM to 5 PM) on at least 5 weekdays, at least 20% of the weekdays with any, and on more days than evenings there. Morning-after photos don't count either. Hours are the city's own. Once it's a night, everything from 2 PM is on it.

It applies to sign-up's found nights, "Rank a few" and Add past nights. Last night's draft and the test harness have their own rules. A found night saved before this that no longer counts just stops being suggested, and leaves "nights to rank". Logged and skipped nights are untouched.

**Calendar into stops.** Each event that passes the filters is a stop at its start time. If it has coordinates within 150 m of a photo stop on that night, the two become one.

**Stops into places**
- A photo stop takes the best place within 120 m, scored by distance plus how likely its category is at night (a bar or restaurant beats a cafe). In Manhattan several places fit, so the next four are offered under "Change place".
- The name on a sign, awning or menu settles which neighbor it was. `PhotoTextReader` (app) reads the sharpest 2 of a stop's photos (of up to 4 it measures), side by side, shrunk to 1280 px, for at most 0.8 seconds and only if they're on the phone already. The Vision call itself is `DeepvisionTextReader`, shared with the test harness (docs/deepvision-harness.md). `PlaceText` (`LoreCore`) compares the words with the names of the places nearby: ordinary words ("bar", "menu", "NYC") never match on their own. A place you picked there before still comes first.
- A calendar stop must match a place by name, in the event's city or near where the person was. If it doesn't, it is dropped rather than guessed.
- A place's area reads "Austin, TX" in the US and "Paris, France" elsewhere.
- Two stops that resolve to the same place become one.
- A night with no matched stops is passed over.

**Already logged.** A date with a logged night is never suggested.

## Data model

No new tables or columns. Kept nights go through `RankSession` and `AppModel.commit`, the same path as a logged night, so `syncNight` saves each stop together with its rank, a copied take included. Nothing marks a copied take as copied.

## Pushes and the feed

Past nights behave like new ones: followers see them in their feed. From 1.1, logging a night, new or past, sends followers no push (tagged friends still get theirs). A run of them must not take over.

**Feed (in the app).** The feed is newest saved first, so 20 past nights would be 20 in a row. `FeedPager` in `LoreCore` shows at most 2 in a row from one person while there are other people's nights to put between them, reading up to 3 pages at once to find some. No night is dropped. A night from another year shows its year.

The ranked feed on the server (`ranked_feed`, #201) has the same limit (`feed_author_spread`, `feed_max_run`). It goes by when a night was saved, not its date, so it covers past nights too. The app doesn't call it yet, which is why the app spreads the feed itself.

**Pushes (on the server).** This describes how it worked before 1.1. From 1.1, `20261229180000_only_push_when_something_to_do.sql` stops pushes for logging a night; the tag rules still apply. The `push_nights` trigger asks for a push for every new night, and SQL decides who gets it, so the app can't batch them. `20261214154032_batch_past_night_pushes.sql` does:
- A night counts as past when its date is 3 or more days before the day it was saved.
- A past night sends nothing if the same person saved another public night in the 6 hours before. So the first one is announced and the rest of the session is quiet.
- Tags work the same way, for each friend tagged.
- Last night's night always sends, even in the middle of a session.

Until that file is applied, every past night sends its own push wherever push webhooks are on.

## Phases

**Phase 1 (this PR).** Both sources, anywhere in the world, the review cards, one take per night with up to two comparisons, the three entry points, the spread feed, the push migration, tests.

**Phase 2**
- ~~Photo thumbnails on the card, and an offer to attach those photos to their stops.~~ Done: the photo map card, with every photo checked to add.
- A Get started row on Profile that opens imports.

**Phase 3**
- Places named in an event's title ("Dinner at Carbone") when the location is empty.
- Reservation emails or other sources, if people ask.

## Known limits

- Photo matches are guesses. A place is the nearest likely one, not a certain one, which is why the card lets you change it.
- The home rule can hide a bar you go to constantly, and can miss a home you rarely photograph.
- The city list behind local times is short. Near a time zone border a night can be an hour off.
- Apple limits how fast an app can look places up. Skipping very quickly can hit that; the card then offers Try again.

## Ben's answers (Dec 13)

1. **Pushes and the feed.** Same as new nights, but a bulk upload must not clog the feed, and pushes are batched.
2. **Where it shows.** After Find friends in onboarding, in Settings, and on an empty Nights.
3. **Trips count.** Suggest nights anywhere.
4. **Ranking effort.** One gut take per night plus up to two comparisons, with a Rank every stop link.
5. **Event names** are filled in as the night's name, and can be changed.
6. **How far back.** Start with 3 months, then 3 more for as long as fewer than 5 nights turn up, to 24 months or 30 nights.
