import XCTest
import SwiftUI
import MapKit
import UIKit
import LoreCore
@testable import LoreApp

/// The short night card, drawn: about two fit on a phone, nothing on it moves when a photo loads,
/// it fits its width at every text size, and VoiceOver can open the night and its photos. Offline.
@MainActor
final class NightBriefCardTests: XCTestCase {
    /// The feed's card on a 393 pt phone, and on a 375 pt one.
    private let widths: [CGFloat] = [381, 363]

    private let dante = NightBriefStop(name: "Dante", minutes: 20 * 60, area: "Greenwich Village",
                                       latitude: 40.7290, longitude: -74.0006)
    private let smalls = NightBriefStop(name: "Smalls", minutes: 80, area: "West Village",
                                        latitude: 40.7344, longitude: -74.0027)

    private func night(title: String = "Last call at Smalls", date: String? = "2026-12-19", stops: [NightBriefStop]? = nil,
                       photos: [String] = ["file:///nonexistent.png"]) -> NightBrief {
        NightBrief(id: "n", title: title, who: "maya", person: "Sam and Ava", nightDate: date, stops: stops ?? [dante, smalls],
                   photos: photos, score: NightSkyV4Score(text: "9.1", caption: "score", isNumber: true, spoken: "Score 9.1"))
    }

    private func fit(_ night: NightBrief, width: CGFloat = 381, _ text: DynamicTypeSize = .large) -> CGSize {
        XLLayoutProbe.fittingSize(NightBriefCard(night: night, face: NightCardFace(key: "maya", name: "maya")),
                                  width: width, size: text)
    }

    // MARK: The map

    func testAMapIsMadeOnceAndAFailedOneIsAskedForAgain() async throws {
        let pins = night().pins
        let size = CGSize(width: 126, height: 150)
        let wanted = try XCTUnwrap(NightBriefMapImages.Wanted(pins: pins, size: size, foot: 32, scale: 3))
        XCTAssertNil(NightBriefMapImages.Wanted(pins: [], size: size, foot: 32, scale: 3))
        XCTAssertNil(NightBriefMapImages.Wanted(pins: pins, size: .zero, foot: 32, scale: 3))
        let rect = wanted.mapRect
        for pin in pins {
            let at = MKMapPoint(CLLocationCoordinate2D(latitude: pin.latitude, longitude: pin.longitude))
            XCTAssertTrue(rect.contains(at), "every stop is on it")
        }

        let maps = NightBriefMapImages()
        var asked = 0
        var online = false
        maps.make = { _ in
            asked += 1
            return online ? UIImage() : nil
        }
        let offline = await maps.image(wanted)
        XCTAssertNil(offline)
        online = true
        let first = await maps.image(wanted)
        let again = await maps.image(wanted)
        XCTAssertNotNil(first)
        XCTAssertTrue(first === again && maps.ready(wanted) === first)
        XCTAssertEqual(asked, 2, "not a third time")
    }

    /// A flick through a long feed asked Apple for every map it passed.
    func testACardFlickedPastNeverAsksForItsMap() async throws {
        let wanted = try XCTUnwrap(NightBriefMapImages.Wanted(pins: night().pins, size: CGSize(width: 126, height: 150),
                                                              foot: 32, scale: 3))
        let maps = NightBriefMapImages()
        var asked = 0
        maps.make = { _ in
            asked += 1
            return UIImage()
        }
        let passed = Task { await maps.image(wanted) }
        passed.cancel()
        let missed = await passed.value
        XCTAssertNil(missed)
        XCTAssertEqual(asked, 0)
        let stayed = await maps.image(wanted)
        XCTAssertNotNil(stayed)
        XCTAssertEqual(asked, 1)
    }

    func testAboutTwoFitOnAPhone() {
        for width in widths {
            XCTAssertLessThan(fit(night(), width: width).height, 310, "\(width)")
            XCTAssertLessThan(fit(night(photos: []), width: width).height, 310, "\(width)")
        }
    }

    /// A tile is as tall before its photo arrives as after, and a second photo in the map's place
    /// changes nothing either.
    func testTheHeightDoesNotDependOnWhatLoads() {
        let base = fit(night()).height
        XCTAssertEqual(fit(night(photos: ["file:///a.png", "file:///b.png"])).height, base, accuracy: 1)
        XCTAssertEqual(fit(night(stops: [NightBriefStop(name: "Dante")], photos: ["file:///a.png", "file:///b.png"])).height,
                       base, accuracy: 1)
    }

    func testItFitsItsWidthAtEveryTextSize() {
        let long = night(title: "The longest holiday bar crawl the West Village has ever seen")
        for width in widths {
            for text in [DynamicTypeSize.large, .xxxLarge, .accessibility1, .accessibility3, .accessibility5] {
                XCTAssertLessThanOrEqual(fit(night(), width: width, text).width, width + 1, "\(width) \(text)")
                XCTAssertLessThanOrEqual(fit(long, width: width, text).width, width + 1, "\(width) \(text)")
            }
        }
        XCTAssertGreaterThan(fit(night(), .accessibility3).height, fit(night()).height, "the words grow")
    }

    func testEveryKindOfNightDraws() {
        let nowhere = [NightBriefStop(name: "Sam's place", subtype: PrivatePlace.subtype)]
        let nights = [night(), night(photos: []), night(stops: [smalls]), night(stops: nowhere, photos: []),
                      night(stops: [], photos: []), night(date: nil), night(date: nil, stops: nowhere, photos: [])]
        for scheme in [ColorScheme.light, .dark] {
            for (i, night) in nights.enumerated() {
                let card = NightBriefCard(night: night).environment(\.colorScheme, scheme).frame(width: 381)
                XCTAssertNotNil(ImageRenderer(content: card).uiImage, "\(i) \(scheme)")
            }
        }
    }

    func testVoiceOverOpensTheNightAndThePhotos() throws {
        let card = NightBriefCard(night: night(photos: ["file:///a.png", "file:///b.png"]), onOpen: {}, onPhotos: { _ in })
        try ScreenElements.read(card) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertNotNil(ScreenElements.button("Last call at Smalls", in: elements), "\(labels)")
            XCTAssertNotNil(ScreenElements.button("Photos, 2", in: elements), "\(labels)")
            XCTAssertTrue(labels.contains("Score 9.1"), "\(labels)")
            XCTAssertTrue(labels.contains("Dante, then Smalls"), "\(labels)")
        }
    }

    // MARK: Swiping through the photos

    private func feedCard(_ count: Int) -> some View {
        NightBriefCard(night: night(photos: (0..<count).map { "file:///\($0).png" }), onOpen: {}, onPhotos: { _ in },
                       bigPhoto: true) { EmptyView() }
    }

    func testVoiceOverGoesThroughEveryPhotoOfABigCard() throws {
        try XCTSkipUnless(LaunchFlags.feedPhotoSwipe)
        try ScreenElements.onScreen(feedCard(5)) { root in
            @MainActor func photo() throws -> NSObject {
                let all = ScreenElements.elements(in: root)
                return try XCTUnwrap(all.first { $0.accessibilityLabel == "Photo" })
            }
            @MainActor func wait(_ value: String) throws {
                let end = Date().addingTimeInterval(20)
                while try photo().accessibilityValue != value, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
                let shown = try photo().accessibilityValue
                XCTAssertEqual(shown, value)
            }
            try wait("1 of 5")
            for value in ["2 of 5", "3 of 5", "4 of 5", "5 of 5", "5 of 5"] {
                try photo().accessibilityIncrement()
                try wait(value)
            }
            try photo().accessibilityDecrement()
            try wait("4 of 5")
        }
    }

    func testOnePhotoHasNothingToSwipe() throws {
        try ScreenElements.onScreen(feedCard(1)) { root in
            let photo = try XCTUnwrap(ScreenElements.elements(in: root).first { $0.accessibilityLabel == "Photo" })
            XCTAssertTrue((photo.accessibilityValue ?? "").isEmpty)
        }
        XCTAssertEqual(XLLayoutProbe.fittingSize(feedCard(1), width: 381, size: .large).height,
                       XLLayoutProbe.fittingSize(feedCard(5), width: 381, size: .large).height, accuracy: 1)
    }

    /// A night in a profile is the feed's card: the same height with the same night, big photo and map and all.
    func testANightInAProfileIsTheFeedsCard() throws {
        func height(_ card: some View) -> CGFloat { XLLayoutProbe.fittingSize(card, width: 381, size: .large).height }
        for night in [night(), night(photos: []), night(stops: []), night(photos: ["file:///a.png", "file:///b.png"])] {
            let profile = RankedNightCard(night: night, rank: 1, onOpen: {}) { EmptyView() }
            let feed = NightBriefCard(night: night, bigPhoto: LaunchFlags.bigFeedPhotos) { EmptyView() }
            XCTAssertEqual(height(profile), height(feed) + nightCardPadding - CGFloat(SpruceCard.inset), accuracy: 1)
        }
        guard LaunchFlags.feedPhotoSwipe else { return }
        let card = RankedNightCard(night: night(photos: ["file:///a.png", "file:///b.png"]), rank: 4, onOpen: {}) { Text("under") }
        try ScreenElements.read(card) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertEqual(elements.first { $0.accessibilityLabel == "Photo" }?.accessibilityValue, "1 of 2", "\(labels)")
            XCTAssertTrue(labels.contains("Rank 4") && labels.contains("under"), "\(labels)")
        }
    }

    /// The drag is listened for on the list, and only while its card is there.
    func testTheSwipeLivesOnTheListAndLeavesWithItsCard() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let list = UIScrollView(frame: window.bounds), view = SidewaysPan.ProbeView()
        let before = list.gestureRecognizers?.count ?? 0
        window.addSubview(list)
        list.addSubview(view)
        XCTAssertTrue(view.pan?.view === list)
        XCTAssertFalse(view.isUserInteractionEnabled, "taps and stars never meet it")
        let pan = try XCTUnwrap(view.pan)
        XCTAssertTrue(view.gestureRecognizer(pan, shouldBeRequiredToFailBy: list.panGestureRecognizer))
        XCTAssertFalse(view.gestureRecognizer(pan, shouldBeRequiredToFailBy: UIScreenEdgePanGestureRecognizer()))
        XCTAssertTrue(view.gestureRecognizer(pan, shouldRequireFailureOf: UIScreenEdgePanGestureRecognizer()))
        XCTAssertFalse(view.gestureRecognizerShouldBegin(pan), "a finger that hasn't moved is no swipe")
        view.removeFromSuperview()
        XCTAssertNil(view.pan)
        XCTAssertEqual(list.gestureRecognizers?.count ?? 0, before)
    }

    // MARK: The card that moves

    func testOnlyTheCardTheFeedRestsOnMoves() async throws {
        let stage = NightCardStage()
        stage.report("above", 240)
        stage.report("middle", 24)
        XCTAssertNil(stage.active, "not while it scrolls")
        try await Task.sleep(for: .seconds(NightTurns.settle + 0.3))
        XCTAssertEqual(stage.active, "middle")
        stage.report("middle", nil)
        XCTAssertNil(stage.active, "off the screen it stops at once")
        try await Task.sleep(for: .seconds(NightTurns.settle + 0.3))
        XCTAssertEqual(stage.active, "above")
    }

    // MARK: From the app's nights

    func testAFeedPostKeepsItsRankBadgeAndItsCover() {
        var post = FeedPost(id: "p", who: "maya", initials: "M", when: "10h", title: "Dante", person: "Sam", score: 8.9,
                            stops: [FeedStop(name: "Dante", category: .drinks, subtype: nil, highlight: false, repeatCount: 0,
                                             latitude: 40.729, longitude: -74.0006),
                                    FeedStop(name: "Sam's place", category: .other, subtype: PrivatePlace.subtype,
                                             highlight: false, repeatCount: 0, latitude: 40.7, longitude: -73.9)],
                            photoURLs: ["a", "b"], rankContext: "", comments: 0, ownerId: "maya-id", nightDate: "2026-12-19")
        post.coverURL = "b"
        post.rankPosition = 4
        let brief = NightBrief(post: post, showScore: true)
        XCTAssertEqual(brief.photos, ["b", "a"])
        XCTAssertEqual(brief.score?.caption, "their #4")
        XCTAssertEqual(brief.pins.map(\.number), [1])
        post.rankPosition = 14
        XCTAssertEqual(NightBrief(post: post, showScore: true).score?.caption, "score", "only a top 10 place shows")
    }

    func testYourOwnNightIsInThePagesOrder() {
        func stop(_ name: String, _ minutes: Int) -> Venue {
            Venue(id: name, name: name, category: .drinks, eveningId: "n", timeMinutes: minutes)
        }
        let ev = Evening(id: "n", title: "Last call", person: "Sam", date: "2026-12-19", stopIds: ["Smalls", "Dante"])
        let brief = NightBrief(own: ev, stops: [stop("Smalls", 80), stop("Dante", 20 * 60)], photos: [],
                               pill: ScorePillContent.night(score: 9.1, bucket: .loved, scoresVisible: true))
        XCTAssertEqual(brief.stops.map(\.name), ["Dante", "Smalls"], "1:20 AM is after 8 PM")
        XCTAssertEqual(brief.company, "With Sam")
        XCTAssertEqual(brief.score?.text, "9.1")
        XCTAssertNil(NightBrief(own: ev, stops: [], photos: [],
                                pill: ScorePillContent.night(score: nil, bucket: nil, scoresVisible: true)).score)
    }
}
