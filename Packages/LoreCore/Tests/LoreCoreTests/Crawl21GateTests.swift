import XCTest
@testable import LoreCore

/// "I'm 21 or older": a tap, kept as a time. Never a birthday. And room for Apple's Declared Age
/// Range to answer instead, later. docs/universe/bar-crawls.md, section 5.6, rule 1.
final class Crawl21GateTests: XCTestCase {

    private typealias S = CrawlSeed

    private func plan(asks21: Bool) -> CrawlPlan {
        var plan = S.westVillage
        plan.asks21 = asks21
        return plan
    }

    func testAskedAndNotConfirmed() {
        XCTAssertEqual(Crawl21Gate.standing(asks21: true, confirmed: false), .needsTap)
        XCTAssertFalse(Crawl21Gate.passes(asks21: true, confirmed: false))
        XCTAssertTrue(Crawl21Gate.needsTap(plan: plan(asks21: true), mine: nil))
    }

    func testConfirmed() {
        XCTAssertEqual(Crawl21Gate.standing(asks21: true, confirmed: true), .confirmed)
        XCTAssertTrue(Crawl21Gate.passes(asks21: true, confirmed: true))
    }

    func testACrawlThatDoesntAsk() {
        XCTAssertEqual(Crawl21Gate.standing(asks21: false, confirmed: false), .notAsked)
        XCTAssertTrue(Crawl21Gate.passes(asks21: false, confirmed: false))
        XCTAssertFalse(Crawl21Gate.needsTap(plan: plan(asks21: false), mine: nil))
        XCTAssertEqual(Crawl21Gate.standing(asks21: false, confirmed: false, ageBandLowerBound: 18), .notAsked,
                       "a band changes nothing where nothing's asked")
    }

    func testABandOf21AndUpPassesWithoutTheTap() {
        XCTAssertEqual(Crawl21Gate.standing(asks21: true, confirmed: false, ageBandLowerBound: 21), .confirmed)
        XCTAssertTrue(Crawl21Gate.passes(asks21: true, confirmed: false, ageBandLowerBound: 25))
        XCTAssertFalse(Crawl21Gate.needsTap(plan: plan(asks21: true), mine: nil, ageBandLowerBound: 21))
    }

    func testABandOf18To20Doesnt() {
        for lower in [13, 16, 18, 19, 20] {
            XCTAssertEqual(Crawl21Gate.standing(asks21: true, confirmed: false, ageBandLowerBound: lower), .needsTap, "\(lower)")
            XCTAssertTrue(Crawl21Gate.needsTap(plan: plan(asks21: true), mine: nil, ageBandLowerBound: lower), "\(lower)")
        }
        // The tap still answers for someone whose band is too low to: the band never takes a yes back.
        XCTAssertTrue(Crawl21Gate.passes(asks21: true, confirmed: true, ageBandLowerBound: 18))
        XCTAssertEqual(Crawl21Gate.age, 21)
    }

    func testAYesGivenEarlierOnTheSameCrawlIsKept() {
        let said = S.at(9, 14)
        let left = CrawlRSVP(person: S.sam, status: .left, order: 2, confirmed21At: said)
        XCTAssertFalse(Crawl21Gate.needsTap(plan: plan(asks21: true), mine: left), "back after leaving: not asked twice")
        let never = CrawlRSVP(person: S.sam, status: .left, order: 2)
        XCTAssertTrue(Crawl21Gate.needsTap(plan: plan(asks21: true), mine: never))
    }

    func testWhatIsKeptIsATimeAndNeverABirthday() {
        let now = S.at(10, 12), earlier = S.at(9, 14)
        XCTAssertEqual(Crawl21Gate.confirmedAt(asks21: true, earlier: nil, now: now), now)
        XCTAssertEqual(Crawl21Gate.confirmedAt(asks21: true, earlier: earlier, now: now), earlier, "the first yes")
        XCTAssertNil(Crawl21Gate.confirmedAt(asks21: false, earlier: nil, now: now), "nothing asked, nothing kept")
        // The RSVP has nowhere to keep a birthday or an age: a yes is a time.
        let rsvp = CrawlRSVP(person: S.sam, status: .going, order: 2, confirmed21At: now)
        let keys = Set(Mirror(reflecting: rsvp).children.compactMap(\.label))
        XCTAssertEqual(keys, ["person", "status", "order", "confirmed21At", "via", "moveNotes"])
        let json = String(decoding: try! JSONEncoder().encode(rsvp), as: UTF8.self).lowercased()
        for word in ["birth", "dob", "age\""] { XCTAssertFalse(json.contains(word), word) }
    }
}
