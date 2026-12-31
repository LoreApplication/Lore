import Foundation
import XCTest
@testable import LoreCore

/// Sign-up that ends on one night (`SimpleStart`), on a fixed clock in New York. Made-up nights.
final class SimpleStartTests: XCTestCase {
    private let ny: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func at(_ day: Int, _ hour: Int) -> Date {
        ny.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func night(_ date: String, photos: [Int]) -> SuggestedNight {
        SuggestedNight(date: date, stops: photos.enumerated().map { i, count in
            SuggestedStop(id: "\(date)-\(i)", arrivedAt: Date(timeIntervalSince1970: 0), photoCount: count,
                          timeZone: ny.timeZone)
        })
    }

    private func walk(_ events: [SimpleStart.Event], from page: SimpleStart.Page = .photos) -> [SimpleStart.Page] {
        var at = page
        return events.map { event in
            at = SimpleStart.next(after: at, event)
            return at
        }
    }

    // MARK: The best night

    func testMostPlacesThenMostPhotosThenMostRecent() {
        let nights = [night("2026-12-29", photos: [40]), night("2026-12-19", photos: [2, 1, 1]),
                      night("2026-12-10", photos: [3, 3]), night("2026-11-27", photos: [3, 3]),
                      night("2026-11-20", photos: [9, 1])]
        XCTAssertEqual(SimpleStart.bestFirst(nights).map(\.date),
                       ["2026-12-19", "2026-11-20", "2026-12-10", "2026-11-27", "2026-12-29"])
        XCTAssertEqual(SimpleStart.bestFirst(nights.reversed()).map(\.date),
                       SimpleStart.bestFirst(nights).map(\.date), "the order they come in doesn't matter")
        XCTAssertEqual(SimpleStart.bestFirst([]), [])
    }

    func testTheCardTakesAPhotoFromEachPlaceFirst() {
        XCTAssertEqual(SimpleStart.cardPhotos([["a1", "a2"], ["b1"], ["c1"], ["d1"]]), ["a1", "b1", "c1"])
        XCTAssertEqual(SimpleStart.cardPhotos([["a1", "a2", "a3"], []]), ["a1", "a2", "a3"])
        XCTAssertEqual(SimpleStart.cardPhotos([["a1", "a1"]]), ["a1"])
        XCTAssertEqual(SimpleStart.cardPhotos([]), [])
    }

    // MARK: The pages

    func testAPhotoNightIsFivePages() {
        XCTAssertEqual(walk([.looks, .add, .ranked, .finish]), [.found, .rank, .card, .done])
    }

    func testNoPhotosYesEndsTheSameWay() {
        XCTAssertEqual(walk([.noPhotos, .wentOut(true), .add, .ranked, .finish]),
                       [.last, .place, .rank, .card, .done])
    }

    func testNoPhotosNoFindsFriends() {
        XCTAssertEqual(walk([.noPhotos, .wentOut(false), .finish]), [.last, .friends, .done])
    }

    func testNothingFoundOrAllPassedOnAsksAboutLastNightUnlessThatWasOneOfThem() {
        XCTAssertEqual(walk([.looks, .noNight(askedLastNight: false)]), [.found, .last])
        XCTAssertEqual(walk([.looks, .noNight(askedLastNight: true)]), [.found, .friends])
        XCTAssertEqual(walk([.back], from: .place), [.last])
    }

    func testAStrayTapChangesNothing() {
        XCTAssertEqual(walk([.ranked, .finish, .wentOut(true), .add]), [.photos, .photos, .photos, .photos])
        XCTAssertEqual(walk([.add, .looks], from: .card), [.card, .card])
        XCTAssertEqual(walk([.looks, .finish], from: .done), [.done, .done])
    }

    // MARK: Closed partway, and accounts from before

    func testEverySavedPageLeadsSomewhere() {
        let expected: [SimpleStart.Page: SimpleStart.Page] = [
            .photos: .photos, .found: .photos, .rank: .photos, .last: .last, .place: .last,
            .friends: .friends, .card: .done, .done: .done]
        for (saved, start) in expected {
            XCTAssertEqual(SimpleStart.start(saved: saved.rawValue, oldStage: nil), start, "\(saved)")
        }
        XCTAssertEqual(SimpleStart.start(saved: nil, oldStage: nil), .photos)
        XCTAssertEqual(SimpleStart.start(saved: "something else", oldStage: nil), .photos)
    }

    /// Halfway through the old sign-up when Lore updated.
    func testAnOldStepGoesOnFromTheNearestPage() {
        for (old, start) in [("style", SimpleStart.Page.photos), ("nights", .photos),
                             ("follow", .friends), ("permissions", .friends), ("?", .photos)] {
            XCTAssertEqual(SimpleStart.start(saved: nil, oldStage: old), start, old)
        }
        XCTAssertEqual(SimpleStart.start(saved: "last", oldStage: "permissions"), .last, "this one's page wins")
    }

    // MARK: Last night, and notifications

    func testLastNightIsTheLastOneThatIsOver() {
        XCTAssertEqual(SimpleStart.lastNight(now: at(30, 12), calendar: ny), "2026-12-29")
        XCTAssertEqual(SimpleStart.lastNight(now: at(30, 23), calendar: ny), "2026-12-29")
        XCTAssertEqual(SimpleStart.lastNight(now: at(31, 1), calendar: ny), "2026-12-29", "tonight isn't over")
        XCTAssertEqual(SimpleStart.lastNight(now: at(31, 8), calendar: ny), "2026-12-30")
    }

    func testNotificationsAreAskedOnANightOutOnce() {
        func asks(_ hour: Int, notAsked: Bool = true, before: Bool = false) -> Bool {
            NightOutAsk.asks(notAsked: notAsked, askedBefore: before, now: at(30, hour), calendar: ny)
        }
        XCTAssertTrue(asks(22))
        XCTAssertTrue(asks(1))
        XCTAssertFalse(asks(12), "not in the day")
        XCTAssertFalse(asks(22, notAsked: false), "iOS has its answer")
        XCTAssertFalse(asks(22, before: true), "once")
    }

    // MARK: Words

    func testTheWords() {
        XCTAssertEqual(SimpleStartCopy.whoSees(.anyone), "People who follow you will see it.")
        XCTAssertEqual(SimpleStartCopy.whoSees(.approved), "Only people you approve will see it.")
        XCTAssertEqual(SimpleStartCopy.day("2026-12-19"), "sat, dec 19")
        XCTAssertEqual(SimpleStartCopy.saved("2026-12-19"), "saved · sat, dec 19")
        XCTAssertTrue(SimpleStartCopy.photosLine.contains("stay on your phone unless you add them"))
        // Right before iOS's prompts: Continue, and the page says no is fine rather than offer a way past.
        XCTAssertEqual(SimpleStartCopy.photosAction, "Continue")
        XCTAssertEqual(SimpleStartCopy.friendsAction, "Continue")
        XCTAssertTrue(SimpleStartCopy.photosLine.hasSuffix(SimpleStartCopy.noIsFine))
    }
}
