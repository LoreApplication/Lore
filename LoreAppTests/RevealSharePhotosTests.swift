import XCTest
import UIKit
import LoreCore
@testable import LoreApp

/// BB-40: the share card opened from the reveal had no photos, though the night's photos had been
/// picked and then uploaded. The reveal sent `photoURLs: []`. It now sends the photos still on the
/// phone (they upload a second or two after the night saves), each with its stop, and the date
/// with the year like every other share card (#140).
@MainActor
final class RevealSharePhotosTests: XCTestCase {

    /// A plain image of `width` points, so each photo can be told apart by identity.
    private func photo(_ width: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: 10), format: format).image { ctx in
            UIColor.systemPink.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: 10))
        }
    }

    /// Logged out of timeline order: the bar (11pm) first, then dinner (7pm). The session orders
    /// the stops along the night, so dinner is stop 0 on the card and the bar is stop 1.
    private func loggedNight() -> (flow: FlowState, bar: [UIImage], tacos: [UIImage], night: [UIImage]) {
        let bar = [photo(11), photo(12)]
        let tacos = [photo(21)]
        let night = [photo(31)]
        var flow = FlowState()
        flow.title = "WV Holiday Bar Crawl"
        flow.date = "2026-12-06"
        flow.stops = [
            StopDraft(tmpId: "t1", name: "Rooftop Bar", category: .drinks, timeMinutes: 23 * 60, photos: bar),
            StopDraft(tmpId: "t2", name: "Los Tacos No. 1", category: .dinner, timeMinutes: 19 * 60, photos: tacos)
        ]
        flow.photos = night
        return (flow, bar, tacos, night)
    }

    /// Ranks both stops and the night into empty buckets, so no comparison is asked.
    private func finishedResult(_ flow: FlowState) throws -> (RankSession, RevealResult) {
        let s = RankSession(flow: flow, db: emptyDatabase())
        s.beginSearch(.loved)   // stop 1
        s.beginSearch(.loved)   // stop 2
        s.beginSearch(.loved)   // the night
        XCTAssertTrue(s.finished)
        return (s, try XCTUnwrap(s.result))
    }

    /// What the rank step does when the session finishes: match the stops back to their drafts
    /// and keep their photos on the result.
    private func revealResultWithPhotos(_ flow: FlowState) throws -> RevealResult {
        let (session, finished) = try finishedResult(flow)
        var result = finished
        let matched = RankStepView.matchedStops(session, drafts: flow.stops)
        result.photos = revealPhotos(matched, nightPhotos: flow.photos)
        return result
    }

    func testRevealShareCardHasTheNightsPhotosWithTheirStops() throws {
        let night = loggedNight()
        let result = try revealResultWithPhotos(night.flow)
        let data = RevealStepView.shareData(for: result)

        XCTAssertEqual(data.venues.map { $0.name }, ["Los Tacos No. 1", "Rooftop Bar"])
        XCTAssertEqual(data.photoURLs.count, 4, "every photo picked while logging is on the card")
        XCTAssertEqual(Set(data.photoURLs).count, 4, "each photo has its own key")

        // Stop photos in stop order, then the night's other photo.
        let expected: [(UIImage, Int?)] = [(night.tacos[0], 0), (night.bar[0], 1), (night.bar[1], 1),
                                           (night.night[0], nil)]
        for (key, (image, stop)) in zip(data.photoURLs, expected) {
            XCTAssertTrue(data.localImages[key] === image, "\(key) is the picked image itself, no download")
            XCTAssertEqual(data.photoStops[key], stop, "\(key) keeps its stop")
        }
    }

    /// The last page shares this photo as it is, so it isn't one from a friend's home.
    func testTheDefaultCoverIsNotFromSomeonesPlace() throws {
        var flow = loggedNight().flow
        flow.stops[1].subtype = PrivatePlace.subtype   // dinner, the first stop, was at someone's place
        let data = RevealStepView.shareData(for: try revealResultWithPhotos(flow))
        let cover = try XCTUnwrap(data.coverURL)
        XCTAssertEqual(data.photoStops[cover], 1, "the bar's photo leads")
        XCTAssertEqual(data.photoURLs.first, cover)
    }

    /// The editor starts the card from these photos the way it does for downloaded ones, so the
    /// first picks are spread across the stops.
    func testStartingPicksSpreadAcrossTheStops() throws {
        let result = try revealResultWithPhotos(loggedNight().flow)
        let data = RevealStepView.shareData(for: result)
        let picks = CardPicks.starting(with: data.photoURLs.map { (id: $0, stop: data.photoStops[$0]) },
                                       cap: ShareCardView.maxPhotos)
        let pickedStops = Set(picks.ids.compactMap { data.photoStops[$0] })
        XCTAssertEqual(pickedStops, [0, 1], "both stops get a photo on the card")
        XCTAssertTrue(picks.ids.allSatisfy { data.localImages[$0] != nil })
    }

    func testRevealShareCardDateHasTheYear() throws {
        let result = try revealResultWithPhotos(loggedNight().flow)
        let data = RevealStepView.shareData(for: result)
        XCTAssertEqual(data.dateLabel, formatShareCardDate("2026-12-06"))
        XCTAssertTrue(data.dateLabel.contains("2026"), "got \(data.dateLabel)")
    }

    func testNightWithNoPhotosHasAnEmptyCard() throws {
        var flow = loggedNight().flow
        for i in flow.stops.indices { flow.stops[i].photos = [] }
        flow.photos = []
        let data = RevealStepView.shareData(for: try revealResultWithPhotos(flow))
        XCTAssertTrue(data.photoURLs.isEmpty)
        XCTAssertTrue(data.localImages.isEmpty)
    }

    /// A stop index the card has no stop for is left off, rather than captioned with the wrong stop.
    func testPhotoWithAStopTheCardDoesntHaveHasNoStop() throws {
        var result = try finishedResult(loggedNight().flow).1
        result.photos = [RevealPhoto(image: photo(5), stop: 7)]
        let data = RevealStepView.shareData(for: result)
        XCTAssertEqual(data.photoURLs.count, 1)
        XCTAssertNil(data.photoStops[data.photoURLs[0]])
    }

    /// Two identical stops: each draft is used once, so the photos stay with the stop they were
    /// picked for (the same matching that stages the uploads).
    func testIdenticalStopsDontShareTheirPhotos() {
        let pic = photo(40)
        let drafts = [
            StopDraft(tmpId: "a", name: "Joe's", category: .drinks, timeMinutes: 21 * 60, photos: [pic]),
            StopDraft(tmpId: "b", name: "Joe's", category: .drinks, timeMinutes: 21 * 60)
        ]
        let venues = [
            Venue(id: "v1", name: "Joe's", category: .drinks, eveningId: "n", timeMinutes: 21 * 60),
            Venue(id: "v2", name: "Joe's", category: .drinks, eveningId: "n", timeMinutes: 21 * 60)
        ]
        let photos = revealPhotos(draftsForStops(venues: venues, drafts: drafts, highlights: []), nightPhotos: [])
        XCTAssertEqual(photos.count, 1)
        XCTAssertTrue(photos[0].image === pic)
        XCTAssertEqual(photos[0].stop, 0)
    }
}

/// The Nights tab's and the night recap's share cards spread the server's photos across the
/// stops with `NightPhotoIndex.shareCardPhotos` (the recap used to send no stops at all).
final class ShareCardPhotoIndexTests: XCTestCase {
    func testStopPhotosInTheCardsStopOrderThenTheNightsOthers() {
        var index = NightPhotoIndex()
        index.byStop = ["v1": ["a1", "a2"], "v2": ["b1"]]
        index.unattached = ["n": ["loose", "a1"]]
        // The card lists v2 first (the recap orders stops along the night's timeline).
        let card = index.shareCardPhotos(nightId: "n", stopIds: ["v2", "v1"])
        XCTAssertEqual(card.urls, ["b1", "a1", "a2", "loose"], "each photo once")
        XCTAssertEqual(card.stops, ["b1": 0, "a1": 1, "a2": 1])
    }

    func testNoStopRowsLeavesEveryPhotoWithoutAStop() {
        var index = NightPhotoIndex()
        index.unattached = ["n": ["p1", "p2"]]
        let card = index.shareCardPhotos(nightId: "n", stopIds: ["v1"])
        XCTAssertEqual(card.urls, ["p1", "p2"])
        XCTAssertTrue(card.stops.isEmpty)
    }
}

/// BB-41: Share on the share card showed nothing. The sheet is now presented from a `SharedImage`
/// item made in the same tap, so it always opens with the rendered image.
final class SharedImageTests: XCTestCase {
    func testNoRenderMeansNothingToPresent() {
        XCTAssertNil(SharedImage(nil))
    }

    func testTheSheetGetsTheRenderedImage() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }
        let shared = try XCTUnwrap(SharedImage(image))
        XCTAssertEqual(shared.items.count, 1)
        XCTAssertTrue((shared.items.first as? UIImage) === image)
    }

    /// Each tap is a new item, so sharing again presents the sheet again.
    func testEachShareIsANewItem() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }
        let first = try XCTUnwrap(SharedImage(image))
        let second = try XCTUnwrap(SharedImage(image))
        XCTAssertNotEqual(first.id, second.id)
    }
}
