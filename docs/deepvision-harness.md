# Deepvision test harness

A command-line tool that runs a folder of real night photos through Deepvision, Lore's place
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

**Photos.** Every JPEG or HEIC in the folder (not subfolders). The harness reads each file's own
record with ImageIO: when it was taken, latitude and longitude, how accurate the fix was
(horizontal accuracy), and altitude. A photo with no location or no time can't say where the night
went, so it's left out and the report says how many were.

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
   Signals: GPS: yes · OCR text: yes · Calendar match: yes · Crowd/Friends: no · Co-location: no · Motion/Visit: no · Altitude: no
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

Then top-1 accuracy against the ground truth with each stop marked RIGHT or WRONG, the total time
and where it went, and notes on anything missing or unavailable. `--json` writes the same report
with every field (`stops`, `accuracy`, `latency`, `notes`).

## What runs on the Mac

- **Words (OCR)** and **faces** use Apple's Vision, on the Mac, offline. Only the sharpest two
  photos of each stop are read for words, all at once. If Vision can't run, the report says so and
  goes on without that hint. `--no-ocr` and `--no-faces` turn them off.
- **Faces** are only counted: "2 people in two or more photos". Apple has no public call for "is
  this the same person", so faces are compared with Vision's general picture print of each
  cut-out. Treat the count as rough.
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
--no-faces          Don't group the faces in the photos
--make-sample       Write the made-up sample night into <photo-folder>, and stop
-h, --help
```

## Privacy

Everything stays on the Mac. The one thing that leaves it is the Apple Maps lookup when there's no
`venues.json`: Apple gets a coordinate (or an event's place name), never a photo. Don't commit a
folder of real photos; keep them outside the repo.

## Where the code is

- `Packages/LoreCore/Sources/DeepvisionHarness`: the executable (files, timing, Apple Maps, the sample).
- `Packages/LoreCore/Sources/DeepvisionVision`: Vision and ImageIO (words, faces, sharpness, EXIF), shared with the app.
- `Packages/LoreCore/Sources/LoreCore/DeepvisionNight.swift`, `DeepvisionReport.swift`,
  `DeepvisionHarnessInput.swift`: the night's steps, the fixtures, the report, the options. Tested in
  `DeepvisionNightTests`, `DeepvisionReportTests`, `DeepvisionHarnessInputTests`, `DeepvisionVisionTests`.
