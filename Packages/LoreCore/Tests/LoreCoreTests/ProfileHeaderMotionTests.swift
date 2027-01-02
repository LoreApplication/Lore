import XCTest
@testable import LoreCore

/// The profile's header card dropping in, and its slim copy coming down over the page as you scroll.
final class ProfileHeaderMotionTests: XCTestCase {

    // MARK: The drop

    func testItDropsInUnlessReduceMotionIsOnOrTheScreenIsFixed() {
        XCTAssertEqual(ProfileHeaderMotion.entrance(reduceMotion: false), .drop)
        XCTAssertEqual(ProfileHeaderMotion.entrance(reduceMotion: true), .still)
        XCTAssertEqual(ProfileHeaderMotion.entrance(reduceMotion: false, plays: false), .still, "a screenshot")
        XCTAssertEqual(ProfileHeaderMotion.entrance(reduceMotion: true, plays: false), .still)
    }

    func testItStartsAboveTheScreenWhateverItsHeight() {
        for h in [120.0, 260, 340, 520] {
            let start = ProfileHeaderMotion.startOffset(tileHeight: h)
            XCTAssertLessThan(start, -h, "clear of the top edge at \(h) pt")
        }
        XCTAssertEqual(ProfileHeaderMotion.startOffset(tileHeight: nil), -(ProfileHeaderMotion.fallbackHeight + 24))
        // An unmeasured or nonsense height falls back to the usual one.
        for bad in [0.0, -5, .nan, .infinity] {
            XCTAssertEqual(ProfileHeaderMotion.startOffset(tileHeight: bad), ProfileHeaderMotion.startOffset(tileHeight: nil))
        }
    }

    func testTheDropEndsInPlaceAndReduceMotionIsAlwaysInPlace() {
        XCTAssertEqual(ProfileHeaderMotion.offset(dropped: true, entrance: .drop, tileHeight: 300), 0)
        XCTAssertLessThan(ProfileHeaderMotion.offset(dropped: false, entrance: .drop, tileHeight: 300), -300)
        // Reduce Motion: in place before, during and after: nothing ever moves.
        XCTAssertEqual(ProfileHeaderMotion.offset(dropped: false, entrance: .still, tileHeight: 300), 0)
        XCTAssertEqual(ProfileHeaderMotion.offset(dropped: true, entrance: .still, tileHeight: 300), 0)
    }

    // MARK: The slim card

    func testNothingShowsWhileTheTileIsOnScreen() {
        XCTAssertEqual(ProfileHeaderPin.progress(offset: 0, tileHeight: 300), 0)
        XCTAssertEqual(ProfileHeaderPin.progress(offset: -40, tileHeight: 300), 0, "pulled down past the top")
        XCTAssertEqual(ProfileHeaderPin.progress(offset: 100, tileHeight: 300), 0)
        XCTAssertFalse(ProfileHeaderPin.isShown(ProfileHeaderPin.progress(offset: 100, tileHeight: 300)))
        XCTAssertEqual(ProfileHeaderPin.progress(offset: nil, tileHeight: 300), 0)
        XCTAssertEqual(ProfileHeaderPin.progress(offset: .nan, tileHeight: 300), 0)
    }

    func testItComesInAsTheTileScrollsOutAndFollowsTheScrollBothWays() {
        let start = ProfileHeaderPin.start(tileHeight: 300)
        XCTAssertEqual(start, 300 - ProfileHeaderPin.tuck)
        let down = stride(from: start, through: start + ProfileHeaderPin.ramp, by: 8).map {
            ProfileHeaderPin.progress(offset: $0, tileHeight: 300)
        }
        XCTAssertEqual(down.first, 0)
        XCTAssertEqual(down.last!, 1, accuracy: 1e-9)
        XCTAssertEqual(down, down.sorted(), "never goes back while scrolling down")
        XCTAssertTrue(down.dropFirst().allSatisfy(ProfileHeaderPin.isShown))
        // Scrolling back up hides it again, by the same numbers: it is a function of where the
        // page is, not a picture taken once.
        XCTAssertEqual(ProfileHeaderPin.progress(offset: start + 28, tileHeight: 300), 0.5, accuracy: 1e-9)
        XCTAssertEqual(ProfileHeaderPin.progress(offset: start + 1000, tileHeight: 300), 1)
        XCTAssertEqual(ProfileHeaderPin.progress(offset: start - 1, tileHeight: 300), 0)
    }

    func testATallerTileKeepsItAwayLonger() {
        XCTAssertLessThan(ProfileHeaderPin.start(tileHeight: 260), ProfileHeaderPin.start(tileHeight: 400))
        XCTAssertGreaterThanOrEqual(ProfileHeaderPin.start(tileHeight: 20), 40, "never at the very top")
        XCTAssertEqual(ProfileHeaderPin.start(tileHeight: nil), ProfileHeaderMotion.fallbackHeight - ProfileHeaderPin.tuck)
    }

    func testTheCardSettlesIntoPlaceAndReduceMotionOnlyFades() {
        XCTAssertEqual(ProfileHeaderPin.yOffset(progress: 0, reduceMotion: false), -ProfileHeaderPin.slide)
        XCTAssertEqual(ProfileHeaderPin.yOffset(progress: 1, reduceMotion: false), 0)
        XCTAssertEqual(ProfileHeaderPin.yOffset(progress: 0.5, reduceMotion: false), -ProfileHeaderPin.slide / 2, accuracy: 1e-9)
        for p in [0.0, 0.3, 1] { XCTAssertEqual(ProfileHeaderPin.yOffset(progress: p, reduceMotion: true), 0) }
        XCTAssertEqual(ProfileHeaderPin.yOffset(progress: 7, reduceMotion: false), 0, "clamped")
    }

    func testTheStatsOnOneLine() {
        XCTAssertEqual(ProfileHeaderPin.statsLine([(value: "32", label: "nights"),
                                                   (value: "4", label: "weeks in a row")]),
                       "32 nights · 4 weeks in a row")
        XCTAssertEqual(ProfileHeaderPin.statsLine([(value: "1", label: "night")]), "1 night")
        XCTAssertEqual(ProfileHeaderPin.statsLine([]), "")
    }

    // PowerUserTests at ax-xl: after scrolling, Nights sat under the slim card and couldn't be tapped.
    func testTheTabsKeepRoomUnderTheSlimCard() {
        XCTAssertEqual(ProfileHeaderPin.tabClearance(shown: true, cardHeight: 72), 72)
        XCTAssertEqual(ProfileHeaderPin.tabClearance(shown: false, cardHeight: 72), 0, "the card is away")
        XCTAssertEqual(ProfileHeaderPin.tabClearance(shown: true, cardHeight: 0), 0, "not measured yet")
        XCTAssertEqual(ProfileHeaderPin.tabClearance(shown: true, cardHeight: .nan), 0)
    }

    // InvitedFriendJourneyTests at ax-xl: the nights showed through the pinned tabs.
    func testTheTabsArePinnedOnlyOnceTheyReachTheTop() {
        XCTAssertFalse(ProfileHeaderPin.isPinned(headerTop: 400), "in their place on the page")
        XCTAssertFalse(ProfileHeaderPin.isPinned(headerTop: 1))
        XCTAssertTrue(ProfileHeaderPin.isPinned(headerTop: 0), "stuck to the top")
        XCTAssertTrue(ProfileHeaderPin.isPinned(headerTop: 1.0 / 3.0), "a rounded pixel is still the top")
        XCTAssertTrue(ProfileHeaderPin.isPinned(headerTop: -20), "pushed off by the end of the page")
        XCTAssertFalse(ProfileHeaderPin.isPinned(headerTop: .nan), "not measured yet")
    }

    func testANightLandsInTheMiddleOfWhatShowsUnderTheTabsAtLargeText() {
        // As measured at ax-xl: a 637 pt page, 277 pt of slim card and stacked tabs, a 294 pt card.
        let page = 637.0, header = 277.0, card = 294.0
        let margin = ProfileHeaderPin.scrollMargin(headerHeight: header, largeText: true)
        // The card and its margin together sit in the middle of the page.
        let top = (page - (card + margin)) / 2 + margin
        XCTAssertGreaterThanOrEqual(top, header, "all of it is under the tabs' bottom edge")
        XCTAssertLessThanOrEqual(top + card, page)
        XCTAssertLessThan((page - card) / 2, header, "the middle of the whole page was behind them")
    }

    func testOtherTextSizesLandWhereTheyDid() {
        XCTAssertEqual(ProfileHeaderPin.scrollMargin(headerHeight: 114, largeText: false), 0)
        XCTAssertEqual(ProfileHeaderPin.scrollMargin(headerHeight: 0, largeText: true), 0, "not measured yet")
        XCTAssertEqual(ProfileHeaderPin.scrollMargin(headerHeight: .infinity, largeText: true), 0)
    }
}
