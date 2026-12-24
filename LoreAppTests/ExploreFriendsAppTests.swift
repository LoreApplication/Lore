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
        XCTAssertEqual(l.people.map(\.title), ["First snow on St. Marks", "Dinner at Lucien, then Attaboy"],
                       "the list has the ones before the row's")
    }

    func testOneFriendWithOneNight() {
        let l = lists(ExploreModel(friendRoutes: ScreenshotHarness.demoOneNight))
        XCTAssertEqual(l.browse.first?.kind, .friend)
        XCTAssertGreaterThan(l.browse.count, 1, "suggested nights follow it")
        XCTAssertEqual(l.latest.window, .lastNight)
        XCTAssertEqual(l.places.count, 2)
    }

    func testNobodyYet() {
        let explore = ExploreModel()
        XCTAssertTrue(lists(explore).browse.isEmpty, "not before the first load is over")
        explore.chooseLead()
        let l = lists(explore)
        XCTAssertFalse(l.browse.isEmpty, "a brand-new account has nights to open")
        XCTAssertTrue(l.browse.allSatisfy { $0.kind == .pick })
        XCTAssertTrue(l.places.isEmpty)
        XCTAssertTrue(l.people.isEmpty)
        for stop in l.browse.flatMap(\.stops) {
            XCTAssertTrue(ExploreHome.manhattan.reach.includes(stop.coordinate), stop.name)
        }
        XCTAssertFalse(ExploreShelves.make(catalog: explore.nearbyRecommendations, area: "West Village").isEmpty)
    }

    func testABlockedFriendLeavesTheCardsAndThePlaces() throws {
        let explore = ExploreModel(friendRoutes: ScreenshotHarness.demoExploreNights)
        let ava = try XCTUnwrap(lists(explore).lead?.ownerId)
        explore.removeBlocked([ava.lowercased()])
        let l = lists(explore)
        XCTAssertFalse(l.browse.contains { $0.ownerId == ava })
        XCTAssertFalse(l.places.contains { $0.friends.contains { $0.id == ava.lowercased() } })
    }

    // MARK: The small cards

    /// More than one at a glance: the next card's picture shows too.
    func testTheNextCardsPictureShows() {
        let card = ExploreView.compactCardWidth(accessibility: false)
        for panel: CGFloat in [375, 393, 440] {
            let next = panel - Theme.spaceLG - card - Theme.spaceMD - Theme.spaceSM
            XCTAssertGreaterThanOrEqual(next, ExploreView.cardPhotoSide * 0.8, "\(panel)")
        }
        XCTAssertLessThan(card, 320 - Theme.spaceLG, "the smallest phone fits one")
    }

    /// Noah liked the old low sheet, about 30% of the screen: the handle, the title and its line, one row
    /// of cards and the room under them.
    func testTheLowPanelLeavesTheMap() {
        let sheet = ExplorePanelHandle.height + 27 + Theme.spaceXS + 16 + Theme.spaceMD
            + ExploreView.cardPhotoSide + 2 * Theme.spaceSM + ExploreView.peekBottomRoom
        for total: CGFloat in [531, 634, 700, 760] {
            XCTAssertLessThanOrEqual(sheet, total * 0.42, "\(total)")
            XCTAssertLessThan(sheet, ExploreView.peekCap(total: total, accessibility: false, topBar: 70), "nothing is cut off")
            XCTAssertTrue(ExploreView.showsPins(total: total, sheet: sheet, topBar: 70), "\(total)")
        }
        XCTAssertLessThanOrEqual(sheet, 700 * 0.32)
    }

    /// The Map button is beside the search bar, never over the list, and leaves the bar its word.
    func testTheMapButtonLeavesRoomForTheSearchBar() {
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
            let button = XLLayoutProbe.fittingSize(ExploreMapButton {}.fixedSize(), width: 288, size: size)
            XCTAssertGreaterThanOrEqual(button.height, 44)
            XCTAssertLessThanOrEqual(button.width, 130, "\(size)")
        }
    }

    // MARK: The list's cards

    private func card(_ route: ExploreRoute) -> some View {
        ExploreNightCard(content: .explore(route: route, scoreVisible: true), route: route,
                         face: NightCardFace(key: "u-sam", name: "Sam"))
            .frame(width: ExploreView.nightCardWidth)
    }

    func testAListCardKeepsItsWidthWithALongNameAndGrowsForItsWords() {
        let long = night(title: "The one where we said one drink and closed four bars on Bleecker Street",
                         name: "Bartholomew-Alexander Featherstonehaugh", with: "Maximiliana, Bartholomew and Christabelle")
        let pick = ExploreRoute(id: "p", kind: .pick, title: "Jazz, then a late plate", stops: night().stops)
        let crowd = ExploreRoute(id: "c", kind: .crowd, title: "Dinner, then a bar", stops: night().stops,
                                 note: "10+ people did this one this month")
        for route in [night(), long, night(name: nil, with: nil, date: nil), pick, crowd] {
            let size = XLLayoutProbe.fittingSize(card(route), width: ExploreView.nightCardWidth, size: .xxxLarge)
            XCTAssertLessThanOrEqual(size.width, ExploreView.nightCardWidth + 1, route.title)
            XCTAssertGreaterThan(size.height, ExploreView.nightCardWidth * 0.75, "the cover and the words")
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

    /// A row is as tall as its first card, so a fuller night further along must not be taller.
    func testEveryNightCardInARowIsOneHeight() {
        func height(_ title: String, _ stops: [String], with: String? = nil) -> CGFloat {
            let placed = stops.map { ExploreStop(name: $0, coordinate: ExploreCoordinate(latitude: 40.73, longitude: -74.0)) }
            let route = ExploreRoute(id: "friend:" + title, kind: .friend, nightId: title, ownerId: "sam", ownerUsername: "sam",
                                     title: title, nightDate: "2026-12-19", stops: placed, withLine: with)
            let content = NightCardContent.explore(route: route, scoreVisible: false)
            let face = NightCardFace(key: "sam", name: "Sam")
            let card = ExploreNightCard(content: content, route: route, face: face)
            return XLLayoutProbe.fittingSize(card, width: 320, size: .large).height
        }
        let short = height("Smalls", ["Smalls"])
        let names = ["Dante", "Bar Pisellino", "Employees Only", "Smalls", "Little Branch", "Katana Kitten", "Bar Goto",
                     "Joe's Pub", "Joe's Pizza"]
        let full = height("The night we started at Dante and ended up on a rooftop", names, with: "Jake, Maya, Ben and Ava")
        XCTAssertEqual(short, full, accuracy: 1)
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
