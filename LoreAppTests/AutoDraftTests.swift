import XCTest
import SwiftUI
import UIKit
import Photos
import LoreCore
@testable import LoreApp

/// "The night writes itself": the morning draft in the debrief (`AutoDraftModel`), on fixture
/// visits, photos and places (`FixtureNightDraftSources`). No Core Location, PhotoKit or MapKit.
@MainActor
final class AutoDraftTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private let night = "2026-12-12"

    private func at(_ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: mi))!
    }

    private let leBain = (lat: 40.7410, lon: -74.0080)
    private let pacha = (lat: 40.7630, lon: -73.9970)
    private let home = (lat: 40.7200, lon: -73.9500)
    private let grill = (lat: 40.7350, lon: -74.0300)

    private func north(_ p: (lat: Double, lon: Double), _ meters: Double) -> (lat: Double, lon: Double) {
        (p.lat + meters / 111_320, p.lon)
    }

    private func visit(_ p: (lat: Double, lon: Double), _ from: Date, _ to: Date?) -> DraftVisit {
        DraftVisit(arrival: from, departure: to, latitude: p.lat, longitude: p.lon)
    }

    private func place(_ name: String, _ category: LoreCore.Category, _ p: (lat: Double, lon: Double)) -> DraftPlaceCandidate {
        DraftPlaceCandidate(name: name, category: category, latitude: p.lat, longitude: p.lon, area: "New York, NY")
    }

    /// A short dinner (18 minutes, "Were you here?"), Le Bain, Pacha, then home.
    private var visits: [DraftVisit] {
        [visit(grill, at(12, 22, 5), at(12, 22, 23)),
         visit(leBain, at(12, 22, 58), at(13, 0, 55)),
         visit(pacha, at(13, 1, 8), at(13, 3, 40)),
         visit(home, at(13, 4, 20), nil)]
    }

    private var photos: [DraftPhoto] {
        (0..<6).map { DraftPhoto(id: "bain-\($0)", takenAt: at(12, 23, 10 + $0 * 5),
                                 latitude: leBain.lat, longitude: leBain.lon) }
        + (0..<8).map { DraftPhoto(id: "pacha-\($0)", takenAt: at(13, 1, 30).addingTimeInterval(Double($0) * 600),
                                   latitude: pacha.lat, longitude: pacha.lon) }
    }

    private var places: [DraftPlaceCandidate] {
        [place("The Standard Grill", .dinner, north(grill, 20)),
         place("Le Bain", .club, north(leBain, 25)),
         place("The Standard, High Line", .other, leBain),
         place("Pacha", .club, north(pacha, 30))]
    }

    private var images: [String: UIImage] {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { ctx in
            UIColor.systemPink.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        return Dictionary(uniqueKeysWithValues: photos.map { ($0.id, image) })
    }

    private func sources(visits: [DraftVisit]? = nil, photoAccess: DraftPhotoAccess = .allowed,
                         grants: DraftPhotoAccess = .allowed, places: [DraftPlaceCandidate]? = nil) -> FixtureNightDraftSources {
        FixtureNightDraftSources(visits: visits ?? self.visits, photos: photos, photoAccess: photoAccess,
                                 grants: grants, places: places ?? self.places, images: images)
    }

    private func model(_ sources: FixtureNightDraftSources) -> AutoDraftModel {
        AutoDraftModel(nightDate: night, sources: sources, calendar: calendar, now: { self.at(13, 10, 42) })
    }

    // MARK: Building the draft

    func testSaturdayNightDraftsItself() async {
        let draft = model(sources())
        await draft.build()
        XCTAssertEqual(draft.phase, .ready)
        XCTAssertEqual(draft.stops.map(\.name), ["The Standard Grill", "Le Bain", "Pacha"])
        XCTAssertEqual(draft.stops.map(\.isSure), [false, true, true], "18 minutes at dinner: Were you here?")
        XCTAssertEqual(draft.summary, "Le Bain 11 PM → Pacha 1:10 AM · 14 photos")
        XCTAssertEqual(draft.sourceLine, "Sat, Dec 12 · from your phone's visits and photos")
        XCTAssertEqual(draft.stops[1].alternatives.map(\.name), ["The Standard, High Line"])
        XCTAssertEqual(draft.meta(of: draft.stops[1]), "Club · 1 h 57 min · 6 photos")
        XCTAssertEqual(draft.thumbnails.count, AutoDraftModel.stripCount + 1, "every square the strip can show is loaded")
    }

    func testOnlyShortOrUnmatchedStopsFallBackToThePlainPrompt() async {
        // Only the 18-minute dinner, and nowhere matched for anything else.
        let draft = model(sources(visits: [visit(grill, at(12, 22, 5), at(12, 22, 23))], photoAccess: .denied))
        await draft.build()
        XCTAssertEqual(draft.phase, .nothing)
        let unmatched = model(sources(places: []))
        await unmatched.build()
        XCTAssertEqual(unmatched.phase, .nothing, "no place matched: nothing is sure enough to offer")
    }

    func testWithoutLocationOrPhotosThereIsNoDraft() async {
        let none = sources(visits: [], photoAccess: .denied)
        XCTAssertFalse(AutoDraftModel.hasMaterial(nightDate: night, sources: none, calendar: calendar,
                                                  now: at(13, 10)))
        let draft = model(none)
        await draft.build()
        XCTAssertEqual(draft.phase, .nothing)
    }

    func testPhotosAloneCanDraftTheNight() async {
        let photosOnly = sources(visits: [])
        XCTAssertTrue(AutoDraftModel.hasMaterial(nightDate: night, sources: photosOnly, calendar: calendar,
                                                 now: at(13, 10)))
        let draft = model(photosOnly)
        await draft.build()
        XCTAssertEqual(draft.phase, .ready)
        XCTAssertEqual(draft.stops.map(\.name), ["Le Bain", "Pacha"])
        XCTAssertEqual(draft.sourceLine, "Sat, Dec 12 · from your photos")
    }

    func testAStopWithNoPlaceGetsItsStreetAndAsks() async {
        // A long stay at a friend's apartment: no place nearby, so it's dashed with the street.
        let friend = (lat: 40.7500, lon: -73.9800)
        let draft = model(sources(visits: visits + [visit(friend, at(12, 19), at(12, 21))]))
        await draft.build()
        XCTAssertEqual(draft.stops.first?.name, "W 13th St")
        XCTAssertEqual(draft.stops.first?.isSure, false)
        XCTAssertEqual(draft.stops.first?.category, .other)
    }

    // MARK: Photos, asked in context

    func testPhotosAreAskedForOnTheDraftAndThenUsed() async {
        let src = sources(photoAccess: .notAsked)
        let draft = model(src)
        await draft.build()
        XCTAssertEqual(draft.photoAccess, .notAsked, "the card shows the photo ask")
        XCTAssertEqual(draft.photoIds, [], "no photos read before access")
        XCTAssertEqual(src.photoAsks, 0, "building the draft never shows iOS's prompt by itself")

        await draft.allowPhotos()
        XCTAssertEqual(src.photoAsks, 1)
        XCTAssertEqual(draft.photoAccess, .allowed)
        XCTAssertEqual(draft.photoIds.count, 14)
    }

    func testDeniedPhotosKeepTheVisitsDraft() async {
        let src = sources(photoAccess: .notAsked, grants: .denied)
        let draft = model(src)
        await draft.build()
        await draft.allowPhotos()
        XCTAssertEqual(draft.photoAccess, .denied)
        XCTAssertEqual(draft.phase, .ready)
        XCTAssertEqual(draft.summary, "Le Bain 11 PM → Pacha 1:10 AM")
    }

    func testPhotoLibraryStatusMapping() {
        XCTAssertEqual(DeviceNightDraftSources.access(.notDetermined), .notAsked)
        XCTAssertEqual(DeviceNightDraftSources.access(.authorized), .allowed)
        XCTAssertEqual(DeviceNightDraftSources.access(.limited), .allowed, "limited access works too")
        XCTAssertEqual(DeviceNightDraftSources.access(.denied), .denied)
        XCTAssertEqual(DeviceNightDraftSources.access(.restricted), .denied)
    }

    // MARK: Editing on the card

    func testWereYouHereYesKeepsTheStopAndNoTakesItOff() async {
        let draft = model(sources())
        await draft.build()
        XCTAssertEqual(draft.includedStops.map(\.name), ["Le Bain", "Pacha"])
        draft.answer("draft-0", wasThere: true)
        XCTAssertEqual(draft.includedStops.map(\.name), ["The Standard Grill", "Le Bain", "Pacha"])
        XCTAssertEqual(draft.summary, "The Standard Grill 10:05 PM → Le Bain 11 PM → Pacha 1:10 AM · 14 photos")

        let other = model(sources())
        await other.build()
        other.answer("draft-0", wasThere: false)
        XCTAssertEqual(other.stops.map(\.name), ["Le Bain", "Pacha"])
    }

    func testChangeFixesAWrongMatch() async {
        let draft = model(sources())
        await draft.build()
        let bain = draft.stops[1]
        draft.change(bain.id, to: bain.alternatives[0])
        XCTAssertEqual(draft.stops[1].name, "The Standard, High Line")
        XCTAssertEqual(draft.stops[1].category, .other)
        XCTAssertEqual(draft.stops[1].alternatives.map(\.name), ["Le Bain"], "the old match can be picked back")
        XCTAssertTrue(draft.stops[1].included)
        XCTAssertEqual(draft.stops[1].photoIds.count, 6, "the photos stay with the stop")
    }

    func testRemoveTakesAStopOff() async {
        let draft = model(sources())
        await draft.build()
        draft.remove("draft-2")
        XCTAssertEqual(draft.includedStops.map(\.name), ["Le Bain"])
        XCTAssertEqual(draft.summary, "Le Bain 11 PM · 6 photos")
    }

    // MARK: Into the log flow

    func testReviewAndPostFillsInNewNightOut() async throws {
        let draft = model(sources())
        await draft.build()
        let made = await draft.makeFlow()
        let flow = try XCTUnwrap(made)
        XCTAssertEqual(flow.phase, "log", "it opens on the log screen, like +")
        XCTAssertEqual(flow.date, night)
        XCTAssertEqual(flow.title, "Le Bain, then Pacha")
        XCTAssertEqual(flow.stops.map(\.name), ["Le Bain", "Pacha"], "the unanswered short stop stays out")
        XCTAssertEqual(flow.stops.map(\.timeMinutes), [23 * 60, 70])
        XCTAssertEqual(flow.stops.map(\.category), [.club, .club])
        XCTAssertEqual(flow.stops.map { $0.photos.count }, [6, 6], "at most 6 photos a stop")
        XCTAssertEqual(flow.stops.map(\.pending), [false, false], "no lookup left to wait for")
        XCTAssertEqual(flow.stops[0].latitude ?? 0, 40.7410 + 25 / 111_320, accuracy: 0.00001)
        XCTAssertNil(flow.taggedFromNightId)
        XCTAssertTrue(LogDraftSession.keepsDraft(flow), "the filled-in night autosaves like any new night")
        XCTAssertFalse(draft.opening)
    }

    func testNothingLeftMeansNoFlow() async {
        let draft = model(sources())
        await draft.build()
        draft.remove("draft-1")
        draft.remove("draft-2")
        let flow = await draft.makeFlow()
        XCTAssertNil(flow, "only the unanswered short stop is left")
    }

    // MARK: The visit log

    func testVisitsAreLoggedOnlyWhileSignedInAndClearedAtLogOut() {
        let location = LocationManager.shared
        let realSignedIn = location.isSignedIn
        defer {
            location.isSignedIn = realSignedIn
            location.clearPending()
        }
        location.clearPending()
        location.isSignedIn = { false }
        location.logVisit(latitude: leBain.lat, longitude: leBain.lon, arrival: at(12, 23), departure: nil)
        XCTAssertEqual(location.visitLog, [], "signed out: dropped")

        location.isSignedIn = { true }
        location.logVisit(latitude: leBain.lat, longitude: leBain.lon, arrival: Date().addingTimeInterval(-3600),
                          departure: nil)
        location.logVisit(latitude: leBain.lat, longitude: leBain.lon, arrival: Date().addingTimeInterval(-3590),
                          departure: Date())
        XCTAssertEqual(location.visitLog.count, 1, "arrival, then departure: one visit")
        XCTAssertNotNil(location.visitLog.first?.departure)
        location.logVisit(latitude: pacha.lat, longitude: pacha.lon, arrival: .distantPast, departure: Date())
        XCTAssertEqual(location.visitLog.count, 1, "a visit with no known arrival is dropped")

        location.clearPending()
        XCTAssertEqual(location.visitLog, [], "log out forgets the visits")
    }

    // MARK: Layout

    /// The draft scrolls at the largest text sizes instead of cutting text off, like the rest of
    /// the debrief (#123).
    func testDraftScrollsAtAccessibilitySizes() {
        let auth = AuthModel()
        auth.currentUsername = "maya_f"
        let view = MorningDebriefView(model: AppModel(), auth: auth, isPresented: .constant(true),
                                      onEditNight: { _ in }, onStartNight: {}, draft: AutoDraftShots.draft())
            .environment(\.dynamicTypeSize, .accessibility5)
        let host = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        var heights: [CGFloat] = []
        func walk(_ v: UIView) {
            if let s = v as? UIScrollView, !(s is UITextView), s.bounds.height > 1,
               s.contentSize.width <= s.bounds.width + 1 {
                heights.append(s.contentSize.height)
            }
            v.subviews.forEach(walk)
        }
        walk(host.view)
        window.isHidden = true
        window.rootViewController = nil
        XCTAssertGreaterThan(heights.max() ?? 0, 852, "the whole draft is there to scroll to")
    }

    /// Regression (first screenshot run): the photo strip's fixed 64pt (88pt at XL) tiles made
    /// the card wider than the screen, so at accessibility sizes every line was cut off at both
    /// edges. The card now fits the screen's column at every text size.
    func testTheDraftCardFitsTheScreenWidth() {
        let column: CGFloat = 393 - 2 * Theme.spaceXL
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5] {
            for draft in [AutoDraftShots.draft(), AutoDraftShots.draft(photoAccess: .notAsked, withPhotos: false)] {
                let card = VStack(alignment: .leading, spacing: 0) {
                    NightDraftCard(draft: draft, onReview: { _ in }, onNotANightOut: {}, onLogMyself: {},
                                   fallback: { EmptyView() })
                }
                .environment(\.dynamicTypeSize, size)
                let fitted = UIHostingController(rootView: card)
                    .sizeThatFits(in: CGSize(width: column, height: .greatestFiniteMagnitude))
                XCTAssertLessThanOrEqual(fitted.width, column + 0.5, "\(size): the card is wider than the screen")
            }
        }
    }

    func testPhotoStripSquares() {
        XCTAssertTrue(AutoDraftModel.stripTiles(photoCount: 14, accessibilitySize: false) == (4, 10, 0))
        XCTAssertTrue(AutoDraftModel.stripTiles(photoCount: 5, accessibilitySize: false) == (5, 0, 0))
        XCTAssertTrue(AutoDraftModel.stripTiles(photoCount: 2, accessibilitySize: false) == (2, 0, 3),
                      "a few photos keep their size, with empty squares after them")
        XCTAssertTrue(AutoDraftModel.stripTiles(photoCount: 14, accessibilitySize: true) == (2, 12, 0))
        XCTAssertTrue(AutoDraftModel.stripTiles(photoCount: 3, accessibilitySize: true) == (3, 0, 0))
    }

    func testScreenshotFixturesMatchTheBrief() async {
        let draft = AutoDraftShots.draft()
        XCTAssertEqual(draft.phase, .ready)
        XCTAssertEqual(draft.includedStops.map(\.name), ["Le Bain", "Pacha"])
        XCTAssertEqual(draft.photoIds.count, 14)
        XCTAssertEqual(AutoDraftShots.fallback().phase, .nothing)
        XCTAssertEqual(AutoDraftShots.flow.stops.map(\.name), ["Le Bain", "Pacha"])
    }
}
