# Deepvision test harness

A command-line tool that runs a folder of real night photos through Deepvision (V6), Lore's place
engine, on a Mac. No simulator, no app, no account. It shows which place Deepvision picks for each
stop, how sure it is, which hints it used, how long it took, and how it did against the truth.

It runs the same code the app runs: the stops come from `DeepvisionNight`, each place from
`matchStop`, which is `Deepvision.rank`, the one scorer every hint feeds
(`Packages/LoreCore/Sources/LoreCore/Deepvision.swift`).

## Run it

From the repo root:

```sh
swift run --package-path Packages/LoreCore DeepvisionHarness <photo-folder>
```

Try it on the made-up sample night that's checked in (drawn pictures, not real photos):

```sh
swift run --package-path Packages/LoreCore DeepvisionHarness Packages/LoreCore/Samples/deepvision-night
```

Add `--json report.json` to also write the report as JSON.

## What goes in

**Photos and video clips.** Every JPEG, HEIC, PNG or TIFF and every `.mov`, `.mp4` or `.m4v` in the
folder (not subfolders), in any order. The harness reads each file's own record: for a photo, with
ImageIO, when it was taken, latitude and longitude, how accurate the fix was (horizontal accuracy),
altitude and how fast the phone was going; for a clip, with AVFoundation, the QuickTime creation
date and location (the ISO 6709 text, with altitude) and its accuracy. A clip counts like a photo:
eight frames are pulled out across it, and its two sharpest are read for words and looked at for
the scene (the sharpest stands in for faces). A Live Photo copied off a phone is a photo and a
short clip with one name (`IMG_4021.HEIC` and `IMG_4021.MOV`, 6 seconds at most): the clip is the
same moment, so it isn't counted as media of its own, and its sharpest frames are read with the
photo. A file with no time can't say when it was, so it's left out, and the report lists it with
the reason. One with a time but no location joins the evening's stop it was taken at, or makes a
house party stop of its own (below). A file that's neither a photo nor a clip is left out too (the
fixtures below aside).

**What becomes a stop.**

- One photo or clip is enough for a stop, as long as the phone wasn't moving. Left out as moving:
  a run of photos from a walk or a cab, a lone photo taken on the way between two places with no
  time to have stopped, and a photo whose own fix says the phone was going faster than a walk.
  With `motion.json`, so is anything taken during a ride. A lone photo whose own fix says about
  7 km/h or more is left out too, and so is a stop of one or two photos that plainly show the
  inside of a vehicle (a dashboard, a seat). One that only might be a ride (a faint seat behind a
  face, with one other sign of a ride) is kept, capped at 30% confidence and marked
  "May have been taken on a ride".
- A night is 2 PM to 7 AM. A photo from the day after, before 2 PM and within 14 hours of the
  night's last photo, continues the night as a stop marked `NEXT DAY (daytime)` (or joins the
  night's stop, if it was taken at the same place). Any other daytime photo is left out, and
  daytime photos alone make no night. The report says which photos were daytime and what became
  of each.
- A photo or clip from the night's hours with a time but no location goes with the stop nearest in
  time, within 45 minutes. The rest group by time into a stop at someone's place (`Someone's place`,
  `DeepvisionConfig.defaultHousePartyLabel`), and so does a stop with no business near it. Google
  Places is never asked about either.
- Candidates are bars, restaurants, cafes and the like, music venues, theaters, arenas, event
  spaces, gyms and studios, bowling and other games, plus hotels, landmarks and places of worship.
  Offices, management companies, concierge services, nonprofits and networks, medical practices and
  other listings that aren't somewhere a night goes are never the pick and never an option,
  whatever category the map filed them under. Promoters and ticket sellers, which are filed at the
  venue's own address, rank below it (`PlaceKind`, read from the words in the name).
- Two things a lookup by kind can't find are asked for in fixed words (`DeepvisionWordSearch`,
  `DeepvisionMapLookup`; the app asks the same). Where there are fewer than 4 places to go, venues
  Apple gave no kind: "music venue" and "event space" when there's no bar, club or venue there,
  "gym" when there's no gym. And from 9 PM to 5 AM, "bar": a restaurant that answers is weighed
  nearly as the bar it is by then.

To keep the location in your photos, copy the originals off the phone: AirDrop with "All Photos
Data" on (Options, at the top of the share sheet), or Image Capture, or export "Unmodified
Original" from Photos on a Mac. Photos sent through Messages or most chat apps have their location
removed.

**Fixtures.** Optional JSON files, looked for in the photo folder by these names, or given by path.
A missing file means that hint is absent, exactly as when the app has no calendar access or Lore's
server has nothing to say.

| File | Option | What it stands in for |
| --- | --- | --- |
| `calendar.json` | `--calendar` | The phone's calendar (EventKit) |
| `venues.json` | `--venues` | The places nearby (Apple Maps) |
| `crowd.json` | `--crowd` | Lore's server: popular places, friends nearby, what they logged |
| `visits.json` | `--visits` | The phone's visits (CLVisit) |
| `motion.json` | `--motion` | How the phone was moving (Core Motion) |
| `ground-truth.json` or `truth.json` | `--truth` | Where each stop really was |

Times are written with their offset (`2026-12-05T21:30:00-05:00`) or as local time
(`2026-12-05 21:30`), read in `--timezone` or, without it, the zone the photos were taken in.

`calendar.json`: only `start` is required. An event with no `end` lasts two hours.

```json
[{"title": "Resy: Osteria Luna", "start": "2026-12-05T19:30:00-05:00", "end": "2026-12-05T21:00:00-05:00",
  "location": "Osteria Luna, 12 Sample St, New York, NY", "notes": "optional", "latitude": 40.729, "longitude": -74.001}]
```

`venues.json`: the candidates. Without this file the harness asks Apple Maps, the way the app does
(needs a network connection; `--no-maps` turns that off).

```json
[{"name": "Osteria Luna", "category": "Dinner", "latitude": 40.72898, "longitude": -74.001, "address": "12 Sample St, New York"}]
```

`crowd.json`: one entry per spot, in the shape the `deepvision_signals` server call answers in,
plus the spot it's for (a stop within 150 m uses it, or within `radius` when the entry gives one).

```json
[{"latitude": 40.73259, "longitude": -74.00301,
  "crowd": [{"name": "The Velvet Fox", "category": "Drinks", "latitude": 40.732, "longitude": -74.003, "strength": 3, "friends": 2}],
  "friends": [{"user_id": "…", "username": "sam", "display_name": "Sam", "at_venue": true}],
  "venue": {"name": "The Velvet Fox", "people": 2, "confident": true, "weight": 4}}]
```

`visits.json` and `motion.json`:

```json
[{"arrival": "2026-12-05T23:28:00-05:00", "departure": "2026-12-06T01:06:00-05:00", "latitude": 40.73607, "longitude": -74.006, "accuracy": 25}]
```

```json
[{"at": "2026-12-05T21:05:00-05:00", "kind": "automotive"}, {"at": "2026-12-05T21:20:00-05:00", "kind": "stationary"}]
```

Kinds: `stationary`, `walking`, `running`, `cycling`, `automotive`, `unknown`. Each lasts until the next.

`ground-truth.json`: the venue names in the order of the night, or with times to line them up.

```json
["Osteria Luna", "The Velvet Fox", "Night Owl Club"]
```

```json
[{"venue": "Osteria Luna", "time": "2026-12-05T20:00:00-05:00"}]
```

## What comes out

```
Deepvision: 3 stops from 11 photos in 4.22 s

1. Osteria Luna (Dinner)
   12 Sample St, New York
   7:30 PM – 9:00 PM · confidence 100% (locked) · 4 photos
   Signals: GPS: yes · OCR text: yes · Calendar match: yes · Crowd/Friends: no · Co-location: no · Motion/Visit: no · Altitude: no · Scene: no · Sequence/Dwell: yes · Open hours: no
   Ground truth: Osteria Luna: RIGHT
…
Accuracy: top-1 100% (3 of 3 right)
Latency: total 4.22 s (photo metadata 0.03 s, Vision 4.17 s, place lookup 0.00 s, Deepvision 0.02 s)
```

For each stop, in order: the venue, its address, the time range, the confidence and what the app
would do with it (`locked`, `confident`, `likely`, or `ask`), and every hint:

- **yes**: it backed the pick.
- **no**: it wasn't there, or had nothing to say.
- **disagrees**: it named a different place. Confidence is capped and the decision is `ask`.
- **text found, no match** (OCR only): words were read in the photos but named none of the places.
- **seen, no match** (Scene only): the photos show a kind of scene, and it isn't the pick's kind.

Three of the hints are about kinds of place, never particular ones, and each is small next to a
sign, a plan or a good location:

- **Scene**: what the photos and the clips' frames look like, as seven general kinds (dining, bar,
  club, hotel room, exterior, vehicle, workout). It adds at most 0.6 to a place of the kind the
  photos look like (a sign adds 2.5; a gym in a photo of one gets up to 1.2, since nowhere else
  looks like it), and takes 0.3 from one they plainly aren't.
- **Sequence/Dwell**: how long the stay was and where it came in the night. A long stay early in
  the evening favors a restaurant, around midnight a bar, after midnight a club; a stay through
  the small hours, or a stop from the morning after, favors a hotel; a second sit-down dinner in
  one night counts against. At most 1 either way.
- **Open hours**: whether a place of that kind is usually open then (a coffee shop at 1 AM isn't).
  Today these are usual hours worked out on the Mac, with no key and no network. Usual hours
  are a guess, so they never count against a place a sign, a plan or your own correction names.
  In the app, a stop the guess can't call gets one closer look at its top three places' listed
  hours, from Lore's server and Google Places (`SupabasePlaceEnrichmentProvider`,
  `DeepvisionPlaceLookup.swift`). A harness run takes the same steps with a provider that has no
  closer look, so it never asks anyone.

Under the signals, a stop says what its photos look like and how long the stay is known to have
been, for example `Scene: Dining 82%, Bar 40% · Stay: at least 64 min (photos)` ("visit": the
phone's own record of the stay; "photos": at least as long as the photos span). The sample night's
pictures are drawn, so they show no scene.

Then where the stop was and what was read there:

```
   Location: accurate to 20 m · looked 80 m around: 21 places
   Words read (with a closer read): "IN CASE OF FIRE", "USE STAIRS UNLESS"
   Telling words: none (only what any sign says)
   Sign match: Dante (whole name, 100%, "DANTE")
```

- **Location**: how vague the stop's location is (the median of its photos' accuracies; the stop's
  centre is their accuracy-weighted median, so one stray fix can't drag it), how far around it
  places were looked for, and how many came back. An ordinary place has to be within 1.5 times the
  accuracy, never less than 50 m; Apple Maps is asked 30 m further so a landmark or a cathedral,
  whose pin is in the middle of its block, is still found; never more than 200 m.
- **Words read**: the lines Vision read in the stop's sharpest photos, each once (the first 12 are
  shown, 40 are kept in the JSON as `textRead`). "With a closer read" means the first guess was
  unsure, so the same photos were read once more, bigger and for smaller letters, and the other
  way round when the first read looked mirrored (a selfie in a lift's mirror). "None, even with a
  closer read" means both reads came back empty.
- **Telling words** (`textWords`): the words that could tell a place apart, with what is on every
  door, menu and receipt left out ("bar", "menu", "NYC", "open", "exit", "restroom", "welcome",
  "kitchen", "drinks", "cocktails", "wine", "beer", "food", street words, days, times and numbers).
- **Words about the kind of place** (`textKinds`): "pizza", "ramen", "karaoke". They name no place,
  but one nearby with the same thing in its name gets up to 1.25, half a sign, and its usual hours
  don't count against it. A menu that names several kinds of kitchen shares that between them. Words
  a place calls itself ("tavern", "cafe") add at most 0.4, and what's on every wall ("bar", "wine",
  "beer") adds nothing.
- **Sign match** (`textMatches`): each nearby place the words name, surest first, how (the whole
  name, a handle or web address, part of the name, the first word of the name, or a mention in a
  line), how sure, and the line that says it. "Not the pick" marks a place the words name that the
  stop wasn't given to. A whole name adds 2.5 to that place's score; half a match adds half of
  it, enough to break a tie between neighbours and never enough to dispute the pick.

The words stay in the report on the Mac. The app reads them the same way and never keeps, logs or
sends them.

A pick about one accuracy or more from the photos, with nothing but the hour behind it, is never more
than 45% sure and is always asked about, even when it's the only place around.

Under each stop, its **top options**: the three likeliest places, best first, each with its
category or kind, address, distance from the photos and share of belief. When the stop's decision is
`ask` or `likely` the line reads "Not sure. Top 3 options (offered as one-tap choices)": those are
the choices the app shows on the card. In the JSON every stop has `topOptions`, sure or not.

Then top-1 and top-3 accuracy against the ground truth with each stop marked RIGHT or WRONG (and
where the truth ranked among the options), the total time and where it went, notes on anything
missing or unavailable, and **Photos and clips**: every file in the folder, when it was taken,
whether it was daytime, and what became of it (`stop`, `merged` into a stop it didn't make, or
`dropped`, with the reason: moving, in transit, too vague a location, daytime, no location,
unreadable, a Live Photo clip, or a file type that's skipped), with what the picture looks like and
how many frames of a clip were read. The notes begin with whether the scene hint ran and on how
much. `--json` writes the same report with every field (`stops`, `accuracy`, `latency`, `notes`,
`media`, `photoCount`, `videoCount`, `scene`).

## What runs on the Mac

- **Words (OCR)** use Apple's Vision, on the Mac, offline. Only the sharpest two
  photos of each stop are read for words, all at once (`VNRecognizeTextRequest`, the accurate
  recognizer, no language correction, shrunk to 1280 pixels). A stop that is still unsure after
  that, with no sign read, gets one closer read of the same two (2560 pixels, letters from under
  1% of the picture's height, and mirrored when the words look it). A stop that's sure, or already
  has a sign, never does, so the closer read costs a second or two a night. It comes before the
  app's closer look at listed hours: a sign that settles the stop means no server is asked. If
  Vision can't run, the report says so and goes on without that hint. `--no-ocr`
  turns it off.
- **The scene** uses Vision's picture classifier, on the Mac, offline, on up to four photos or
  clips per stop. A photo that would be a stop all by itself and is mostly faces is looked at again
  in halves, for the seat or dashboard behind a cab selfie. `--no-scene` turns it off.
- **Faces** aren't looked for. Up to V5 the harness grouped them ("2 people in two or more photos")
  and could mark a friend to tag as "(likely)" for it. Deepvision V6 isn't told about faces at all:
  the app's face count is Hydra V2's, a module of its own (`Packages/LoreCore/Sources/Hydra`), and
  `--no-faces` is gone with the grouping.
- **Vision's first call** loads its model. The note under the report gives the reading time apart
  from that one-time start-up; the phone pays it once per launch.
- **Altitude**: a photo file has no vertical accuracy (the photo library on the phone does). The
  harness takes it to be as good as the horizontal accuracy and never better than 3 m, so altitude
  only speaks up for a tight fix.

## Options

```
--calendar <file>   --venues <file>   --crowd <file>   --visits <file>   --motion <file>
--truth <file>      Where each stop really was
--json <file>       Also write the report as JSON
--timezone <name>   For times without an offset, e.g. America/New_York
--no-maps           Don't ask Apple Maps for places
--no-ocr            Don't read the words in the photos
--no-scene          Don't look at what the photos show (the scene hint)
--make-sample       Write the made-up sample night into <photo-folder>, and stop
-h, --help
```

## Privacy

Everything stays on the Mac. The one thing that leaves it is the Apple Maps lookup when there's no
`venues.json`: Apple gets a coordinate (or an event's place name), never a photo. Don't commit a
folder of real photos; keep them outside the repo.

## Where the code is

- `Packages/LoreCore/Sources/DeepvisionHarness`: the executable (files, timing, Apple Maps, the sample).
- `Packages/LoreCore/Sources/DeepvisionVision`: Vision, ImageIO and AVFoundation (words, sharpness, EXIF, clip
  metadata), and the kinds of place asked of Apple Maps (`DeepvisionMapKinds`), shared with the app.
- `Packages/LoreCore/Sources/LoreCore/DeepvisionNight.swift`, `DeepvisionReport.swift`,
  `DeepvisionHarnessInput.swift`: the night's steps, the fixtures, the report, the options. Tested in
  `DeepvisionNightTests`, `DeepvisionReportTests`, `DeepvisionHarnessInputTests`, `DeepvisionVisionTests`.
- `DeepvisionScene.swift` (the scene and the cab filter), `DeepvisionStay.swift` (sequence, dwell,
  open hours and the enrichment hook), `DeepvisionPlaceLookup.swift` (when a stop is worth a closer
  look at listed hours, and how sparingly it's asked), `VideoKeyframes.swift` (which frames of a clip to read) and
  `DeepvisionFeedback.swift` (what the person said a stop was; the harness never sends anything).
  Tested in `DeepvisionSceneTests`, `DeepvisionTransitTests`, `DeepvisionStayTests`,
  `DeepvisionPlaceLookupTests`, `VideoKeyframesTests`, `DeepvisionFeedbackTests`, `DeepvisionReportSceneTests`.
