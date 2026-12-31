import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// The round 3 night page: where the ••• opens Edit night, and the screenshot nights showing what
/// the mockup asks for (Halloween is "your #1 of 24", "You, Sam, Ben and Maya", "Top 3 for all four
/// of you"; no verdict without the data; no people line on a solo night). Offline: made-up data only.
final class NightPageTests: XCTestCase {

    func testEditNightOpensOnThePartThePageNamed() {
        XCTAssertNil(EditNightFocus.details.anchor, "Edit night in the ••• opens at the top")
        XCTAssertEqual(EditNightFocus.addStop.anchor, EditNightFocus.addStopAnchor)
        XCTAssertEqual(EditNightFocus.photos.anchor, EditNightFocus.stopsAnchor,
                       "photos are added per stop, so Add yours opens on the stops")
        XCTAssertNotEqual(EditNightFocus.addStopAnchor, EditNightFocus.stopsAnchor)
    }

    func testMenuGlyphsAreSet() {
        for item in NightPageMenuItem.allCases {
            XCTAssertFalse(item.systemImage.isEmpty, item.rawValue)
        }
    }

    /// Share while it waits for the photos: the same circle, so nothing in the bar moves.
    @MainActor
    func testABusyCircleKeepsItsSize() {
        for busy in [false, true] {
            let host = UIHostingController(rootView: FaceliftCircle(symbol: "square.and.arrow.up", glass: true, busy: busy))
            XCTAssertEqual(host.sizeThatFits(in: CGSize(width: 390, height: 844)), CGSize(width: 44, height: 44), "\(busy)")
        }
    }

    #if DEBUG
    /// The lines keep a no-break space before each "·" (and in "2 more"); compared as plain spaces.
    private func plain(_ s: String?) -> String? { s?.replacingOccurrences(of: "\u{00A0}", with: " ") }

    private func people(_ nightId: String, _ fixture: NightPageFixture, in db: AppDatabase) -> NightPeople {
        nightPeople(tagged: fixture.tagged.map { (name: $0.displayName ?? "", username: $0.username) },
                    withText: db.evenings[nightId]?.person ?? "")
    }

    func testHalloweenMatchesTheMockup() throws {
        let db = NightPageShots.database
        let shown = NightPageShots.screen("night-page")
        XCTAssertEqual(shown.nightId, NightPageShots.halloweenId)
        let position = try XCTUnwrap(db.eveningRank.firstIndex(of: shown.nightId)) + 1
        let meta = nightPageMeta(date: db.evenings[shown.nightId]?.date ?? "", stopCount: 4, position: position,
                                 total: db.eveningRank.count, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(plain(meta.full), "Sat, Oct 31 · 4 stops · your #1 of 24")
        XCTAssertEqual(plain(people(shown.nightId, shown.fixture, in: db).line), "You, Sam, Ben and Maya")
        XCTAssertEqual(nightVerdictLine(shown.fixture.sides), "Top 3 for all four of you")
        XCTAssertEqual(nightPageMenuItems(onServer: true, photoCount: shown.fixture.photos.count,
                                          coversAvailable: true, rerankEnabled: true),
                       NightPageMenuItem.allCases)
    }

    func testScrolledScreensScrollAndTheTopOneDoesNot() {
        XCTAssertNil(NightPageShots.screen("night-page").fixture.scrollTo)
        XCTAssertEqual(NightPageShots.screen("night-page-scrolled").fixture.scrollTo, NightPageAnchor.route)
        XCTAssertEqual(NightPageShots.screen("night-page-comments").fixture.scrollTo, NightPageAnchor.comments)
    }

    func testTaggedNightHasPeopleButNoVerdict() {
        let db = NightPageShots.database
        let shown = NightPageShots.screen("night-page-tagged")
        XCTAssertEqual(plain(people(shown.nightId, shown.fixture, in: db).line), "You, Sam, Jess and 2 more")
        XCTAssertNil(nightVerdictLine(shown.fixture.sides), "Sam hasn't ranked it")
    }

    func testSoloNightHasNoPeopleLine() {
        let db = NightPageShots.database
        let shown = NightPageShots.screen("night-page-solo")
        XCTAssertNil(people(shown.nightId, shown.fixture, in: db).line)
        XCTAssertNil(nightVerdictLine(shown.fixture.sides))
        XCTAssertEqual(db.eveningRank.firstIndex(of: shown.nightId), 4, "#5 of 24")
    }

    /// With no photo, or one (the cover), there was no grid and so nowhere on the page to add any.
    @MainActor
    func testANightWithNoOrOnePhotoOffersToAddThem() throws {
        let model = AppModel()
        model.db = NightPageShots.database
        for (screen, photos) in [("night-page-tagged", 0), ("night-page-solo", 1), ("night-page", 2)] {
            let shown = NightPageShots.screen(screen)
            if photos < 2 { XCTAssertEqual(shown.fixture.photos.count, photos, screen) }
            try ScreenElements.read(NightRecapView(eveningId: shown.nightId, model: model, isPresented: .constant(true),
                                                   fixture: shown.fixture), height: 6_000) { elements in
                let add = ScreenElements.button("Add photos", in: elements)
                // Two or more are in a grid, which has its own Add yours.
                XCTAssertEqual(add != nil, photos < 2, "\(screen): \(ScreenElements.labels(elements))")
                if let add { XCTAssertGreaterThanOrEqual(add.accessibilityFrame.height, 43.5, screen) }
            }
        }
    }
    #endif
}
