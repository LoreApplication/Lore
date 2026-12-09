import XCTest
@testable import LoreApp

/// A detected visit was never cleared, so the morning debrief came back every day with
/// "Looks like you were at …" for a visit from days or weeks ago. A visit now counts for a day.
final class PendingVisitTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_796_000_000)

    private func visit(hoursAgo: Double?) -> PendingVisit {
        PendingVisit(placeName: "Bar", area: nil, arrivalISO: "2026-12-08",
                     arrivedAt: hoursAgo.map { now.addingTimeInterval(-$0 * 3600) })
    }

    func testLastNightsVisitIsFresh() {
        XCTAssertTrue(visit(hoursAgo: 10).isFresh(now: now))
    }

    func testVisitJustUnderADayOldIsFresh() {
        XCTAssertTrue(visit(hoursAgo: 23.9).isFresh(now: now))
    }

    func testVisitADayOldIsStale() {
        XCTAssertFalse(visit(hoursAgo: 24).isFresh(now: now))
        XCTAssertFalse(visit(hoursAgo: 24 * 14).isFresh(now: now))
    }

    func testVisitWithoutArrivalTimeIsStale() {
        XCTAssertFalse(visit(hoursAgo: nil).isFresh(now: now))
    }

    /// Visits saved by earlier builds have no arrival time. They still decode, and count as stale.
    func testOldSavedVisitDecodesAsStale() throws {
        let old = Data(#"{"placeName":"Old Bar","area":"Brooklyn, NY","arrivalISO":"2026-11-01"}"#.utf8)
        let decoded = try JSONDecoder().decode(PendingVisit.self, from: old)
        XCTAssertEqual(decoded.placeName, "Old Bar")
        XCTAssertNil(decoded.arrivedAt)
        XCTAssertFalse(decoded.isFresh(now: now))
    }

    func testArrivalTimeSurvivesSaving() throws {
        let original = visit(hoursAgo: 3)
        let decoded = try JSONDecoder().decode(PendingVisit.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded.arrivedAt, original.arrivedAt)
        XCTAssertTrue(decoded.isFresh(now: now))
    }
}
