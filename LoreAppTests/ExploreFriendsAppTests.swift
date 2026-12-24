import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Explore in each of its states (Noah, Dec 23): many friends, one friend with one night, nobody, no
/// photos, a long name and accessibility text. The rules are in LoreCore's ExploreFriendsTests.
/// Offline: fixtures only.
@MainActor
final class ExploreFriendsAppTests: XCTestCase {
    private func lists(_ explore: ExploreModel) -> ExploreRouteLists {
        let app = AppModel()
        app.db = AppDatabase()
        explore.leadStore = ExploreLeadStore(defaults: nil)
        explore.look(at: ExploreHome.manhattan.reach)
        return ExploreListsCache().lists(ExploreListsCache.key(model: app, explore: explore), model: app, explore: explore)
    }

    private func night(title: String = "WV Holiday Bar Crawl", name: String? = "Sam Okafor", with: String? = "Maya",
                       date: String? = "2026-12-12") -> ExploreRoute {
        func stop(_ name: String, _ lat: Double, _ lng: Double) -> ExploreStop {
            ExploreStop(name: name, coordinate: ExploreCoordinate(latitude: lat, longitude: lng))
        }
        return ExploreRoute(id: "friend:n", kind: .friend, nightId: "n", ownerId: "u-sam", ownerDisplayName: name, title: title,
                            nightDate: date,
                            stops: [stop("Dante", 40.7296, -74.0006), stop("Bar Pisellino", 40.7330, -74.0034),
                                    stop("Employees Only", 40.7334, -74.0061)], withLine: with)
    }

    private func hex(_ v: UInt32) -> (Double, Double, Double) {
        (Double(v >> 16 & 0xFF), Double(v >> 8 & 0xFF), Double(v & 0xFF))
    }

    // MARK: What each state holds

    func testManyFriends() {
        let l = lists(ExploreModel(friendRoutes: ScreenshotHarness.demoExploreNights))
        XCTAssertEqual(l.latest.window, .lastNight)
        XCTAssertEqual(l.lead?.ownerShortName, "Ava", "her #2 night leads")
        XCTAssertFalse(l.browse.contains { $0.title == "Rooftop till sunrise" }, "Williamsburg is out of the area")
        XCTAssertEqual(l.places.first?.name, "Dante")
        XCTAssertEqual(l.places.first?.line, "Ava and Sam have been")
    }

    func testOneFriendWithOneNight() {
        let l = lists(ExploreModel(friendRoutes: ScreenshotHarness.demoOneNight))
        XCTAssertEqual(l.browse.count, 1)
        XCTAssertEqual(l.latest.window, .lastNight)
        XCTAssertEqual(l.places.count, 2)
    }

    func testNobodyYet() {
        let l = lists(ExploreModel())
        XCTAssertTrue(l.browse.isEmpty)
        XCTAssertTrue(l.places.isEmpty)
        XCTAssertNil(l.lead)
    }

    func testABlockedFriendLeavesTheCardsAndThePlaces() throws {
        let explore = ExploreModel(friendRoutes: ScreenshotHarness.demoExploreNights)
        let ava = try XCTUnwrap(lists(explore).lead?.ownerId)
        explore.removeBlocked([ava.lowercased()])
        let l = lists(explore)
        XCTAssertFalse(l.browse.contains { $0.ownerId == ava })
        XCTAssertFalse(l.places.contains { $0.friends.contains { $0.id == ava.lowercased() } })
    }

    // MARK: The big card

    func testTheCardIsNearlyThePanelWithTheNextOnePeeking() {
        for panel: CGFloat in [320, 375, 393, 440] {
            let card = ExploreView.cardWidth(panel: panel, count: 3)
            XCTAssertGreaterThan(card, panel * 0.8)
            let peek = panel - Theme.spaceLG - card - Theme.spaceMD
            XCTAssertGreaterThanOrEqual(peek, 20, "the next card shows")
            XCTAssertEqual(ExploreView.cardWidth(panel: panel, count: 1), panel - 2 * Theme.spaceLG, "one night fills it")
        }
    }

    /// The low panel leaves room for the map and its pins on every phone.
    func testTheLowPanelLeavesTheMap() {
        for total: CGFloat in [500, 600, 690, 760] {
            let card = 154 + ExploreView.cardPicture(total: total, accessibility: false)
            XCTAssertLessThanOrEqual(card, total * 0.5)
            let tallest = ExploreView.peekCap(total: total, accessibility: false, topBar: 70)
            XCTAssertTrue(ExploreView.showsPins(total: total, sheet: tallest, topBar: 70), "\(total)")
        }
    }

    /// Large text used to push the card's last line under the nav bar on a small phone (531 pt is an
    /// iPhone SE's map). The words' room at each size, and the title's, as they scale.
    func testLargeTextKeepsTheCardInTheLowPanel() {
        for (words, title): (CGFloat, CGFloat) in [(154, 39), (182, 45), (196, 48)] {
            for total: CGFloat in [531, 634, 700] {
                let picture = ExploreView.cardPicture(total: total, accessibility: false, words: words)
                XCTAssertGreaterThanOrEqual(picture, 60, "the fade's room")
                let cardEnds = ExplorePanelHandle.height + title + Theme.spaceMD + words + picture
                XCTAssertLessThanOrEqual(cardEnds - Theme.spaceLG, ExploreView.peekCap(total: total, accessibility: false, topBar: 70),
                                         "\(words) at \(total)")
            }
        }
    }

    /// The Map button is beside the search bar, never over the list, and leaves the bar its word.
    func testTheMapButtonLeavesRoomForTheSearchBar() {
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
            let button = XLLayoutProbe.fittingSize(ExploreMapButton {}.fixedSize(), width: 288, size: size)
            XCTAssertGreaterThanOrEqual(button.height, 44)
            XCTAssertLessThanOrEqual(button.width, 130, "\(size)")
        }
    }

    func testANightWithNoPhotoHasItsOwnSky() {
        XCTAssertNotNil(ExploreNightPicture.moment(of: night()))
        XCTAssertNil(ExploreNightPicture.moment(of: night(date: nil)), "the star trails stand in")
        XCTAssertNil(ExplorePhotoIndex().cover(nightId: "n"))
    }

    func testTheCardHoldsItsSizeWithALongNameAndGrowsForLargeText() {
        let long = night(title: "The one where we said one drink and closed four bars on Bleecker Street",
                         name: "Bartholomew-Alexander Featherstonehaugh", with: "Maximiliana, Bartholomew and Christabelle")
        for route in [night(), long, night(name: nil, with: nil, date: nil)] {
            let card = ExploreNightCard(route: route, now: Date(), height: 270)
            let standard = XLLayoutProbe.fittingSize(card, width: 337, size: .large)
            XCTAssertEqual(standard.height, 270, accuracy: 1, "every card in the row is the same height")
            XCTAssertLessThanOrEqual(standard.width, 338)
        }
        let large = XLLayoutProbe.fittingSize(ExploreNightCard(route: long, now: Date(), height: 270).fixedSize(horizontal: false, vertical: true),
                                              width: 337, size: .accessibility3)
        XCTAssertGreaterThan(large.height, 270, "nothing is cut at the accessibility sizes")
        XCTAssertLessThanOrEqual(large.width, 338)
    }

    /// The words stay readable on a white photo.
    func testTheWordsReadOnAnyPhoto() {
        let shade = hex(NightSkyInk.textShadow)
        func mixed(_ c: Double) -> UInt32 { UInt32((c * ExploreNightCard.shadeTop + 255 * (1 - ExploreNightCard.shadeTop)).rounded()) }
        let behind = mixed(shade.0) << 16 | mixed(shade.1) << 8 | mixed(shade.2)
        for ink in [NightSkyInk.title, NightSkyInk.route] {
            XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(ink, behind), 4.5)
        }
    }

    // MARK: The rows

    func testTheRowsAreBigEnoughToTapAndFit() throws {
        let place = try XCTUnwrap(lists(ExploreModel(friendRoutes: ScreenshotHarness.demoExploreNights)).places.first)
        for size in [DynamicTypeSize.large, .accessibility3] {
            let row = XLLayoutProbe.fittingSize(ExploreFriendPlaceRow(place: place) {}, width: 320, size: size)
            XCTAssertGreaterThanOrEqual(row.height, 44)
            XCTAssertLessThanOrEqual(row.width, 320.5)
        }
        let spot = ExploreSuggestion(place: WeekPlace(name: "Bar Pisellino", area: "West Village"), type: .wineBar)
        XCTAssertGreaterThanOrEqual(XLLayoutProbe.fittingSize(ExploreSuggestionCard(spot: spot) {}, width: 320, size: .large).height, 44)
    }

    // MARK: The keyboard

    /// The nav bar stays behind the keyboard, so the results make their own room: only what's covered,
    /// and none in a sheet, which iOS has already shortened.
    func testAListClearsTheKeyboardByWhatItCovers() {
        XCTAssertEqual(KeyboardRoom.covered(bottom: 740, keyboardTop: 516), 224)
        XCTAssertEqual(KeyboardRoom.covered(bottom: 516, keyboardTop: 516), 0, "a sheet: iOS made the room")
        XCTAssertEqual(KeyboardRoom.covered(bottom: 740, keyboardTop: 852), 0, "a hardware keyboard")
        XCTAssertEqual(KeyboardRoom.covered(bottom: 740, keyboardTop: nil), 0)
    }
}
