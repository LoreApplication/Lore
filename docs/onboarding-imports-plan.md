# Onboarding imports: plan

A new Lore account starts empty, and scores don't show until 10 nights are ranked. Beli gets past this by suggesting places you've probably already been. Lore can do the same for nights: read the calendar and photo library on the phone, suggest likely past nights, and let the person keep or skip each one. A kept night is a normal night, with every stop ranked.

**Status:** phase 1 is built in the PR that adds this file. It needs no database migration.

## The flow

1. **Where it starts**
   - **Onboarding:** a past-nights step. "Add past nights" on the intro screen opens it, and it also comes up after "Find friends first" closes. "Log last night →" still goes straight to logging.
   - **Settings → Your nights → Add past nights**, at any time.
2. **Pick sources.** Calendar and Photos are separate rows with their own Allow button. Either one is enough. The iOS prompt appears only when its button is tapped.
3. **Scan.** On the phone. Nothing is looked up or sent yet.
4. **Review, one night at a time, newest first.** The card shows the date, the stops with times, and why it's suggested ("6 photos", or the calendar event's name). On the card you can:
   - name the night (optional, same default name as a logged night);
   - change a stop to another place nearby, or remove it;
   - **Keep and rank →**, **Edit first** (opens New night out, filled in), or **Skip**.
5. **Rank.** Keep opens the existing rank step: your take on each stop, comparisons, then the night as a whole, then the reveal. Closing partway saves nothing and the card is still there.
6. **Next card**, until there are none. Skipped nights don't come back unless you tap "Show skipped nights again".

Nothing is kept in bulk. Every stop has to be ranked, and only the person can do that.

## Sources

| | Calendar (EventKit) | Photos (PhotoKit) |
|---|---|---|
| Looks at | Past 12 months | Past 12 months |
| Reads | Event name, start, end, location | When and where each photo was taken. Never the picture itself. |
| Keeps | Events starting 5 PM to 4 AM with a place in the location field | Photos taken 5 PM to 7 AM in the New York area |
| Leaves out | All-day, cancelled and declined events; birthday and subscribed calendars; video calls; street addresses (often someone's home); flights, medical and similar appointments | Screenshots, photos with no location or a vague one, and spots that look like home |

Night dates follow the rule the rest of the app uses: before 7 AM belongs to the night before (`nightAfterMidnightEndHour`). Times are read in New York time, because only New York places are kept, so a phone that is travelling doesn't shift the night.

## Permissions and privacy

- **Ask in context.** No prompt at launch. Each source is asked for by its own button, next to what it's for. Saying no to one leaves the other working. A source that is off links to iOS Settings.
- **Process on the device.** Filtering and clustering are plain Swift in `LoreCore`, with no network access.
- **Nothing reaches Lore's server until the night is kept and ranked.** Then only what any logged night saves: name, date, stops and ranks. Event names, photos and photo locations are never saved or uploaded.
- **Apple Maps names the places.** This is the one thing that leaves the phone before a night is kept. For the card on screen only, Lore sends Apple the middle point of a group of photos, or the place named in the event. It doesn't send photos, times or event names, and it doesn't look ahead to later cards. The screen says so before asking for access. Place search and visit detection already use Apple Maps the same way.
- **Event names are shown only as a reminder** on the card. They are not used as the night's name, because followers see that.
- **Kept on the phone:** the dates of skipped nights, per account. Nothing else from the scan is stored.
- **Photo access** works with "Selected Photos" too; it just finds less.

`docs/privacy-policy.md` and `docs/app-store.md` are updated in this PR. The published privacy page (gh-pages) must be updated before this ships.

## Matching

All of this is in `NightImport.swift` in `LoreCore`. The numbers are in `NightImportConfig`.

**Photos into stops**
1. Drop photos outside the New York area, outside night hours, or with accuracy worse than 200 m.
2. Group by night.
3. Find likely homes: a spot (150 m) with photos on at least 5 nights and at least 20% of all photo nights. Drop those photos.
4. Walk each night in time order. A photo within 120 m of the current group joins it; otherwise it starts a new group.
5. A group needs 2 photos to be a stop. Groups at the same spot become one stop. At most 6 stops a night, the ones with the most photos.

**Calendar into stops.** Each event that passes the filters is a stop at its start time. If it has coordinates within 150 m of a photo stop on that night, the two become one.

**Stops into places**
- A photo stop takes the best place within 120 m, scored by distance plus how likely its category is at night (a bar or restaurant beats a cafe). In Manhattan several places fit, so the next four are offered under "Change place".
- A calendar stop must match a New York place by name. If it doesn't, it is dropped rather than guessed.
- Two stops that resolve to the same place become one.
- A night with no matched stops is passed over.

**Already logged.** A date with a logged night is never suggested.

## Data model

**Phase 1: no change.** Kept nights go through `RankSession` and `AppModel.commit`, the same path as a logged night, so `syncNight` saves each stop together with its rank.

**Later (needs a migration, not written yet):** a way to mark a night as backfilled, for example `nights.source` (`logged`, `calendar`, `photos`). Two things need it:
- **Pushes.** Every insert into `nights` notifies followers once `20261209060000_push_webhooks.sql` is live. Keeping ten old nights would send ten.
- **The feed** sorts by when a night was saved, so a night from last March shows up at the top today.

Logging an old night by hand already does both. Imports make it more common.

## Phases

**Phase 1 (this PR).** Both sources, the review cards, ranking through the existing flow, the onboarding step, the Settings row, tests.

**Phase 2**
- Quiet backfills in pushes and the feed (the migration above).
- Photo thumbnails on the card, and an offer to attach those photos to their stops.
- A Get started row on Profile that opens imports.

**Phase 3**
- Places named in an event's title ("Dinner at Carbone") when the location is empty.
- Nights outside New York.
- Reservation emails or other sources, if people ask.

## Known limits

- Photo matches are guesses. A place is the nearest likely one, not a certain one, which is why the card lets you change it.
- The home rule can hide a bar you go to constantly, and can miss a home you rarely photograph.
- Apple limits how fast an app can look places up. Skipping very quickly can hit that; the card then offers Try again.

## Questions for Ben

1. **Pushes and the feed.** Should kept past nights skip follower pushes and stay out of the top of the feed? I'd do this before release.
2. **Onboarding placement.** Is a link on the intro plus a step after Find friends right, or should everyone see the past-nights step?
3. **New York only.** Is that right for suggestions, or should trips count?
4. **Ranking effort.** A three-stop night is at least four picks. Is that fine for a backfill, or should there be a lighter way to rank a past night?
5. **Event names.** They're shown on the card but not used as the night's name. Would you rather prefill it?
6. **How far back.** 12 months and 30 nights per pass. More?
