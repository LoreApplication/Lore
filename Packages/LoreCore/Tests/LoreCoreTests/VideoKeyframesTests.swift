import XCTest
@testable import LoreCore

/// Which frames of a clip Deepvision reads (VideoKeyframes.swift), Live Photos in a folder, and
/// how a video clip rides along in the morning draft: it says where and when like a photo, and is
/// never one of the photos that go on to the log flow.
final class VideoKeyframesTests: XCTestCase {
    // MARK: Where to look in a clip

    func testFramesAreSpreadAcrossAClipAwayFromItsEdges() {
        let times = VideoKeyframes.times(duration: 10)
        XCTAssertEqual(times.count, VideoKeyframes.candidates)
        XCTAssertEqual(times.first ?? 0, 0.8, accuracy: 0.000_001, "not the phone coming up")
        XCTAssertEqual(times.last ?? 0, 9.2, accuracy: 0.000_001, "nor going back in the pocket")
        XCTAssertEqual(times, times.sorted())
        XCTAssertEqual(Set(times).count, times.count)
        let step = times[1] - times[0]
        for (a, b) in zip(times, times.dropFirst()) { XCTAssertEqual(b - a, step, accuracy: 0.000_001, "evenly") }

        let three = VideoKeyframes.times(duration: 10, count: 3)
        XCTAssertEqual(three.count, 3)
        for (time, expected) in zip(three, [0.8, 5.0, 9.2]) { XCTAssertEqual(time, expected, accuracy: 0.000_001) }
        XCTAssertEqual(VideoKeyframes.times(duration: 10, count: 1), [5], "one look: the middle")
    }

    func testAVeryShortClipIsItsMiddleAndNoClipIsNothing() {
        XCTAssertEqual(VideoKeyframes.times(duration: 0.6), [0.3])
        XCTAssertEqual(VideoKeyframes.times(duration: 0), [])
        XCTAssertEqual(VideoKeyframes.times(duration: -3), [])
        XCTAssertEqual(VideoKeyframes.times(duration: .nan), [])
        XCTAssertEqual(VideoKeyframes.times(duration: .infinity), [])
        XCTAssertEqual(VideoKeyframes.times(duration: 10, count: 0), [])
        // A Live Photo's clip (about 3 s) still gets every look.
        XCTAssertEqual(VideoKeyframes.times(duration: 3).count, VideoKeyframes.candidates)
    }

    // MARK: Which frames to read

    func testTheSharpestFramesAreReadInTheOrderTheyCome() {
        XCTAssertEqual(VideoKeyframes.keep, 2)
        let frames: [(time: Double, sharpness: Double?)] = [(1, 5), (3, 9), (5, 7), (9, 3)]
        XCTAssertEqual(VideoKeyframes.sharpest(frames, duration: 10), [1, 2])
        XCTAssertEqual(VideoKeyframes.sharpest(frames, duration: 10, count: 1), [1])
        XCTAssertEqual(VideoKeyframes.sharpest(frames, duration: 10, count: 3), [0, 1, 2], "back in clip order")
        XCTAssertEqual(VideoKeyframes.sharpest(frames, duration: 10, count: 9), [0, 1, 2, 3], "no more than there are")
        XCTAssertEqual(VideoKeyframes.sharpest(frames, duration: 10, count: 0), [])
        XCTAssertEqual(VideoKeyframes.sharpest([], duration: 10), [])
    }

    func testTwoFramesOfTheSamePictureAreNotBothRead() {
        // The two sharpest are a quarter of a second apart: the same picture twice.
        let bunched: [(time: Double, sharpness: Double?)] = [(1, 5), (1.2, 9), (1.45, 8), (9, 3)]
        XCTAssertEqual(VideoKeyframes.sharpest(bunched, duration: 10), [1, 3], "the sharpest, and the sharpest far from it")
        // A clip with nothing far enough apart: the next sharpest fills in.
        let short: [(time: Double, sharpness: Double?)] = [(1, 5), (1.1, 9), (1.2, 8)]
        XCTAssertEqual(VideoKeyframes.sharpest(short, duration: 10), [1, 2])
        // Equally sharp: the earlier one.
        let even: [(time: Double, sharpness: Double?)] = [(1, 4), (5, 4), (9, 4)]
        XCTAssertEqual(VideoKeyframes.sharpest(even, duration: 10, count: 1), [0])
    }

    func testAFrameThatCouldNotBeMeasuredComesLast() {
        let frames: [(time: Double, sharpness: Double?)] = [(1, nil), (5, 2), (9, nil)]
        XCTAssertEqual(VideoKeyframes.sharpest(frames, duration: 10, count: 1), [1])
        XCTAssertEqual(VideoKeyframes.sharpest(frames, duration: 10), [0, 1])
        let unmeasured: [(time: Double, sharpness: Double?)] = [(1, nil), (5, nil)]
        XCTAssertEqual(VideoKeyframes.sharpest(unmeasured, duration: 10, count: 1), [0], "still something to read")
    }

    // MARK: Live Photos in a folder

    func testALivePhotoIsAPhotoAndAClipWithOneName() {
        let pairs = LivePhotoPairs.pairs(["IMG_0001.HEIC", "IMG_0001.MOV", "IMG_0002.mov", "img_0003.jpg", "IMG_0003.MP4",
                                          "IMG_0004.HEIC", "notes.txt", "IMG_0001.txt"])
        XCTAssertEqual(pairs, ["IMG_0001.MOV": "IMG_0001.HEIC", "IMG_0003.MP4": "img_0003.jpg"])
        XCTAssertEqual(LivePhotoPairs.pairs(["clip.mov", "clip.m4v"]), [:], "two clips aren't a Live Photo")
        XCTAssertEqual(LivePhotoPairs.pairs(["a.jpg", "a.heic"]), [:], "nor two photos")
        XCTAssertEqual(LivePhotoPairs.pairs([]), [:])
        // Two photos with the clip's name: the same one every time.
        XCTAssertEqual(LivePhotoPairs.pairs(["b.JPG", "b.heic", "b.mov"]), ["b.mov": "b.JPG"])
        XCTAssertEqual(LivePhotoPairs.pairs(["b.mov", "b.heic", "b.JPG"]), ["b.mov": "b.JPG"])
        // A long clip with a photo's name is a video that happens to share it: the harness checks.
        XCTAssertEqual(LivePhotoPairs.maxClipSeconds, 6)
    }

    func testALivePhotoClipIsReportedWithItsPhotoNotAsMediaOfItsOwn() throws {
        XCTAssertEqual(PhotoOutcome.Reason.livePhoto.label, "Live Photo clip")
        let zone = TimeZone(identifier: "America/New_York")!
        let taken = storedDayCalendar(timeZone: zone).date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 21))!
        let media = [
            DeepvisionReport.Media(file: "IMG_0001.HEIC", takenAt: taken, timeZone: zone,
                                   outcome: PhotoOutcome(photoId: "IMG_0001.HEIC", fate: .dropped, note: "test"),
                                   scene: PhotoScene(photoId: "IMG_0001.HEIC", scores: [.bar: 0.66, .dining: 0.26]),
                                   frames: 2, livePhotoClip: "IMG_0001.MOV"),
            DeepvisionReport.Media(file: "IMG_0001.MOV", isVideo: true, takenAt: taken, timeZone: zone,
                                   outcome: PhotoOutcome(photoId: "IMG_0001.MOV", fate: .merged, reason: .livePhoto)),
            DeepvisionReport.Media(file: "IMG_0002.MOV", isVideo: true, takenAt: taken, timeZone: zone,
                                   outcome: PhotoOutcome(photoId: "IMG_0002.MOV", fate: .dropped, note: "test"), frames: 2),
        ]
        let report = DeepvisionReport([], photoCount: 2, media: media)
        XCTAssertEqual(report.videoCount, 1, "the Live Photo's clip isn't a video of the night")
        XCTAssertEqual(report.media[0].frames, 2)
        XCTAssertEqual(report.media[0].livePhotoClip, "IMG_0001.MOV")
        XCTAssertEqual(report.media[0].scene, "Bar 66%, Dining 26%")
        XCTAssertEqual(report.media[1].reason, "Live Photo clip")
        XCTAssertNil(report.media[1].frames, "none read: left out of the JSON")
        XCTAssertNil(report.media[1].scene)
        let text = report.text()
        XCTAssertTrue(text.contains("[2 frames of its Live Photo clip IMG_0001.MOV read; scene: Bar 66%, Dining 26%]"), text)
        XCTAssertTrue(text.contains("[2 frames read]"), text)
    }

    // MARK: Clips in the morning draft

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    /// Saturday night, Dec 12 2026.
    private let night = "2026-12-12"
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    private let barSpot = (lat: 40.7410, lon: -74.0080)
    private let clubSpot = (lat: 40.7630, lon: -73.9970)
    private func media(_ id: String, _ time: Date, _ spot: (lat: Double, lon: Double)?, video: Bool = false,
                       altitude: Double? = nil, speed: Double? = nil) -> DraftPhoto {
        DraftPhoto(id: id, takenAt: time, latitude: spot?.lat, longitude: spot?.lon, accuracy: 20,
                   altitude: altitude.map { PhotoAltitude(meters: $0, accuracy: 3) }, isVideo: video, speed: speed)
    }

    func testAClipCountsTowardAStopAndIsKeptApartFromItsPhotos() throws {
        XCTAssertFalse(media("p", at(12, 22), barSpot).isVideo, "a photo unless it says so")
        let taken = [media("p1", at(12, 22), barSpot), media("v1", at(12, 22, 20), barSpot, video: true),
                     media("p2", at(12, 22, 40), barSpot)]
        let stops = NightDraftRules.candidateStops(visits: [], photos: taken, nightDate: night, now: at(13, 9),
                                                   calendar: calendar)
        let stop = try XCTUnwrap(stops.first)
        XCTAssertEqual(stops.count, 1, "two photos and a clip are the three a photo stop takes")
        XCTAssertEqual(stop.source, .photos)
        XCTAssertEqual(stop.photoIds, ["p1", "p2"], "only photos go on to the log flow")
        XCTAssertEqual(stop.clipIds, ["v1"])
        XCTAssertEqual(stop.mediaIds, ["p1", "p2", "v1"], "what Deepvision reads: photos, then clips")
        XCTAssertEqual(stop.arrival, at(12, 22))
        XCTAssertEqual(stop.departure, at(12, 22, 40), "the clip's time counts like a photo's")
        XCTAssertFalse(NightDraftRules.pickPhotos(stop.photoIds).contains("v1"))

        // Two photos alone were never enough, and still aren't.
        let photosOnly = taken.filter { !$0.isVideo }
        XCTAssertEqual(NightDraftRules.candidateStops(visits: [], photos: photosOnly, nightDate: night, now: at(13, 9),
                                                      calendar: calendar), [])
    }

    func testAStopOfClipsAloneHasNoPhotosToCarry() throws {
        let clips = [media("v1", at(12, 23), clubSpot, video: true), media("v2", at(12, 23, 15), clubSpot, video: true),
                     media("v3", at(12, 23, 30), clubSpot, video: true)]
        let stops = NightDraftRules.candidateStops(visits: [], photos: clips, nightDate: night, now: at(13, 9),
                                                   calendar: calendar)
        let stop = try XCTUnwrap(stops.first)
        XCTAssertEqual(stop.photoIds, [])
        XCTAssertEqual(stop.clipIds, ["v1", "v2", "v3"])
        XCTAssertEqual(NightDraftRules.pickPhotos(stop.photoIds), [], "nothing is uploaded from it")
        XCTAssertTrue(NightDraftRules.hasDraftMaterial(stops), "the dance floor is still a stop")
        // Sure of it like any photo stop with a strong match: its clips are its media.
        let place = DraftPlaceCandidate(name: "Club A", category: .club, latitude: clubSpot.lat, longitude: clubSpot.lon)
        let match = try XCTUnwrap(NightDraftRules.pickVenue(for: stop, candidates: [place], calendar: calendar))
        XCTAssertTrue(NightDraftRules.isSure(stop, match: match))
    }

    func testClipsJoinAVisitAndAnUnlocatedClipGoesByItsTime() throws {
        let visit = DraftVisit(arrival: at(12, 22), departure: at(13, 0, 30), latitude: barSpot.lat, longitude: barSpot.lon)
        let taken = [media("p1", at(12, 22, 30), barSpot), media("v1", at(12, 23), barSpot, video: true),
                     media("v2", at(12, 23, 30), nil, video: true), media("p2", at(12, 23, 45), nil)]
        let stops = NightDraftRules.candidateStops(visits: [visit], photos: taken, nightDate: night, now: at(13, 9),
                                                   calendar: calendar)
        let stop = try XCTUnwrap(stops.first)
        XCTAssertEqual(stop.source, .visit)
        XCTAssertEqual(stop.photoIds, ["p1", "p2"])
        XCTAssertEqual(stop.clipIds, ["v1", "v2"], "oldest first")
    }

    func testMergingStopsKeepsTheirClipsAndARideKeepsAClipAClip() {
        let first = DraftStop(source: .photos, arrival: at(12, 22), departure: at(12, 22, 30), latitude: barSpot.lat,
                              longitude: barSpot.lon, photoIds: ["p1"], clipIds: ["v1"])
        let second = DraftStop(source: .photos, arrival: at(12, 22, 45), departure: at(12, 23), latitude: barSpot.lat,
                               longitude: barSpot.lon, photoIds: ["p2"], clipIds: ["v2"])
        let merged = NightDraftRules.merge([first, second])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged.first?.photoIds, ["p1", "p2"])
        XCTAssertEqual(merged.first?.clipIds, ["v1", "v2"])
        XCTAssertEqual(DraftStop(source: .photos, arrival: at(12, 22), departure: at(12, 22), latitude: 0, longitude: 0).clipIds, [])

        // Taken in a cab: it loses its place, keeps its time, and is still a clip.
        let ride = [MotionSample(startsAt: at(12, 21, 50), kind: .automotive), MotionSample(startsAt: at(12, 22, 30), kind: .stationary)]
        let unplaced = VisitMotionFilter.unplacingRides([media("v1", at(12, 22), barSpot, video: true)], samples: ride)
        XCTAssertEqual(unplaced.map(\.isVideo), [true])
        XCTAssertEqual(unplaced.map(\.hasLocation), [false])
    }

    func testAClipSaysHowHighAndHowFastLikeAPhoto() throws {
        let clip = media("v1", at(12, 22), barSpot, video: true, altitude: 42, speed: 0.4)
        XCTAssertEqual(clip.speed, 0.4)
        let height = try XCTUnwrap(LocatedAltitude(clip))
        XCTAssertEqual(height.photoId, "v1")
        XCTAssertEqual(height.altitude.meters, 42)
        // The clip is among the stop's media when its hints are gathered: it was there.
        let stop = DraftStop(source: .photos, arrival: at(12, 22), departure: at(12, 22), latitude: barSpot.lat,
                             longitude: barSpot.lon, clipIds: ["v1"])
        let signals = NightDraftRules.signals(for: stop, altitudes: [height], calendar: calendar)
        XCTAssertTrue(signals.witnessed, "a clip taken there is the phone being there")
    }
}
