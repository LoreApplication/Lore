import XCTest
@testable import LoreCore

/// A visit and how the phone was moving during it: a stop, or just passing (VisitMotionFilter.swift).
final class VisitMotionFilterTests: XCTestCase {
    private let cal: Calendar = storedDayCalendar(timeZone: TimeZone(identifier: "America/New_York")!)
    /// Minutes after 9 PM on Saturday, December 5.
    private func m(_ minutes: Double) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 21))!.addingTimeInterval(minutes * 60)
    }
    private func sample(_ minutes: Double, _ kind: MotionSample.Kind, _ confidence: MotionSample.Confidence = .high) -> MotionSample {
        MotionSample(startsAt: m(minutes), kind: kind, confidence: confidence)
    }
    private func read(_ minutes: Double, _ samples: [MotionSample]) -> VisitReading {
        VisitMotionFilter.read(arrival: m(0), departure: m(minutes), samples: samples)
    }

    func testStill45MinutesIsAStop() {
        let r = read(45, [sample(-5, .walking), sample(0, .stationary), sample(20, .walking), sample(22, .stationary), sample(45, .walking)])
        XCTAssertEqual(r, VisitReading(verdict: .stopped, dwellMinutes: 45, confidence: .high))
        XCTAssertTrue(r.isStop)
    }

    func testWalkingPastIsNot() {
        let r = read(12, [sample(0, .walking), sample(5, .stationary), sample(7, .walking)])
        XCTAssertEqual(r, VisitReading(verdict: .walkedPast, dwellMinutes: 12, confidence: .high))
        XCTAssertFalse(r.isStop)
        XCTAssertEqual(read(12, [sample(0, .walking), sample(3, .stationary), sample(9, .walking)]).verdict, .stopped,
                       "a six minute pause for a slice is a stop")
    }

    func testRidingThroughIsNot() {
        XCTAssertEqual(read(20, [sample(0, .automotive), sample(6, .stationary), sample(9, .automotive)]),
                       VisitReading(verdict: .rodePast, dwellMinutes: 20, confidence: .high))
        XCTAssertEqual(read(10, [sample(0, .cycling)]).verdict, .rodePast)
        XCTAssertEqual(read(40, [sample(0, .stationary), sample(25, .automotive)]).verdict, .stopped, "25 minutes, then a cab")
    }

    func testAVeryShortStopIsNot() {
        XCTAssertEqual(read(3, [sample(0, .stationary)]), VisitReading(verdict: .tooShort, dwellMinutes: 3, confidence: .high))
        XCTAssertEqual(read(3, []).verdict, .tooShort, "with or without motion")
        XCTAssertEqual(read(-10, []).dwellMinutes, 0)
    }

    func testMissingOrVagueMotionGoesByDuration() {
        let byDuration = VisitReading(verdict: .durationOnly, dwellMinutes: 30, confidence: .low)
        XCTAssertEqual(read(30, []), byDuration, "no permission, or too long ago")
        XCTAssertEqual(read(30, [sample(0, .automotive, .low)]), byDuration, "a guess at driving drops nothing")
        XCTAssertEqual(read(30, [sample(20, .automotive)]), byDuration, "it only covers the last third")
        XCTAssertTrue(byDuration.isStop)
    }

    func testUnknownActivityHasNoSay() {
        XCTAssertEqual(read(30, [sample(0, .unknown)]).verdict, .durationOnly)
        XCTAssertEqual(read(30, [sample(0, .unknown), sample(10, .stationary)]).verdict, .stopped)
        XCTAssertEqual(read(30, [sample(0, .unknown), sample(10, .automotive)]).verdict, .rodePast)
    }

    func testALongVisitIsNeverDropped() {
        XCTAssertEqual(read(150, [sample(0, .walking)]), VisitReading(verdict: .stopped, dwellMinutes: 150, confidence: .medium),
                       "dancing reads as walking")
        XCTAssertTrue(read(90, [sample(0, .automotive)]).isStop, "a boat reads as a car")
    }

    func testSamplesInAnyOrder() {
        let samples = [sample(0, .automotive), sample(6, .stationary), sample(9, .automotive)]
        XCTAssertEqual(read(20, samples.reversed()), read(20, samples))
    }

    // MARK: The night

    private let bar = (lat: 40.7331, lon: -74.0040), street = (lat: 40.7431, lon: -74.0040)

    func testARideNeverBecomesAStopInTheDraft() {
        let visits = [DraftVisit(arrival: m(0), departure: m(90), latitude: bar.lat, longitude: bar.lon),
                      DraftVisit(arrival: m(95), departure: m(110), latitude: street.lat, longitude: street.lon)]
        // Three photos from the cab, all at the same red light.
        let photos = (0..<3).map { DraftPhoto(id: "cab-\($0)", takenAt: m(100 + Double($0)), latitude: street.lat, longitude: street.lon) }
        let samples = [sample(0, .stationary), sample(90, .automotive), sample(115, .walking), sample(125, .stationary)]
        func stops(_ samples: [MotionSample]) -> [DraftStop] {
            NightDraftRules.candidateStops(visits: VisitMotionFilter.leavingOutPassing(visits, samples: samples),
                                           photos: VisitMotionFilter.unplacingRides(photos, samples: samples),
                                           nightDate: "2026-12-05", now: m(14 * 60), calendar: cal)
        }
        XCTAssertEqual(stops([]).count, 2, "without motion, as before")
        let kept = stops(samples)
        XCTAssertEqual(kept.map(\.latitude), [bar.lat])
        XCTAssertEqual(kept.first?.dwell, 90 * 60, "Core Location's own arrival and departure")
        XCTAssertEqual(kept.first?.photoIds, ["cab-0", "cab-1", "cab-2"], "the photos go with the nearest stop in time")
    }

    func testAVisitStillGoingAndOneFromAnotherDayStay() {
        let going = DraftVisit(arrival: m(0), departure: nil, latitude: bar.lat, longitude: bar.lon)
        let lastWeek = DraftVisit(arrival: m(-7 * 1440), departure: m(-7 * 1440 + 30), latitude: bar.lat, longitude: bar.lon)
        XCTAssertEqual(VisitMotionFilter.leavingOutPassing([lastWeek, going], samples: [sample(0, .automotive), sample(30, .walking)]),
                       [lastWeek, going])
    }

    func testPhotosFromARideMakeNoPastNight() {
        let photos = [10.0, 11, 12, 40, 45].map {
            ImportPhoto(id: "\($0)", takenAt: m($0), latitude: $0 < 30 ? street.lat : bar.lat, longitude: bar.lon)
        }
        let ride = [sample(5, .automotive), sample(20, .walking), sample(35, .stationary)]
        XCTAssertEqual(photoStops(photos).count, 2)
        XCTAssertEqual(photoStops(VisitMotionFilter.leavingOutRides(photos, samples: ride)).map(\.photoIds), [["40.0", "45.0"]])
        XCTAssertEqual(VisitMotionFilter.leavingOutRides(photos, samples: []), photos)
        XCTAssertEqual(VisitMotionFilter.rides([sample(5, .automotive), sample(6, .walking)]), [], "a one minute blip")
        XCTAssertEqual(VisitMotionFilter.rides([sample(5, .automotive, .low), sample(30, .walking)]), [])
    }
}
