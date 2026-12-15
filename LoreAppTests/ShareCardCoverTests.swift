import XCTest
import UIKit
import LoreCore
@testable import LoreApp

/// The share card's Main photo and the night's cover are one photo: every card opens with the
/// cover as Main (Nights, the night recap, the feed and the reveal), and choosing a Main in the
/// editor saves it as the cover on your own night. Offline: covers are saved through an injected
/// closure, nothing reaches Supabase.
@MainActor
final class ShareCardCoverTests: XCTestCase {

    private let owner = "c0c0c0c0-0000-4000-8000-000000000001"
    private let nightId = "c0c0c0c0-0000-4000-8000-0000000000a1"
    private let stopA = "c0c0c0c0-0000-4000-8000-0000000000b1"
    private let stopB = "c0c0c0c0-0000-4000-8000-0000000000b2"
    private let photo1 = "c0c0c0c0-0000-4000-8000-0000000000d1"
    private let photo2 = "c0c0c0c0-0000-4000-8000-0000000000d2"
    private let photo3 = "c0c0c0c0-0000-4000-8000-0000000000d3"
    private let photo4 = "c0c0c0c0-0000-4000-8000-0000000000d4"

    private func url(_ name: String) -> String {
        "https://example.invalid/storage/v1/object/public/night-photos/\(owner)/\(name).jpg"
    }

    // MARK: Your own night (Nights tab, night recap)

    /// Your night as `photoIndex(…, perStop: true, covers: true)` gives it: stop A (local "vA")
    /// with photo 1, stop B (local "vB") with photos 2 and 3, and photo 4 on the night itself.
    private func index(starB: Bool = false, refs: Bool = true) -> NightPhotoIndex {
        var index = NightPhotoIndex()
        index.byNight[nightId] = [url("one"), url("two"), url("three"), url("four")]
        index.byStop = ["vA": [url("one")], "vB": [url("two"), url("three")]]
        index.unattached[nightId] = [url("four")]
        if refs {
            index.refsByNight[nightId] = [
                NightPhotoRef(id: photo1, url: url("one"), stopId: stopA),
                NightPhotoRef(id: photo2, url: url("two"), stopId: stopB),
                NightPhotoRef(id: photo3, url: url("three"), stopId: stopB),
                NightPhotoRef(id: photo4, url: url("four"), stopId: nil),
            ]
        }
        if starB { index.starredStopIds[nightId] = [stopB] }
        return index
    }

    func testTheChosenCoverLeadsTheCardAndKeepsItsStop() {
        let card = index().shareCardPhotosCoverFirst(nightId: nightId, stopIds: ["vA", "vB"], chosen: photo3)
        XCTAssertEqual(card.cover, url("three"))
        XCTAssertEqual(card.urls, [url("three"), url("one"), url("two"), url("four")],
                       "the cover first, the rest in their usual order")
        XCTAssertEqual(card.stops[url("three")], 1, "the cover is still a photo of stop B")
        XCTAssertEqual(card.stops[url("one")], 0)
        XCTAssertNil(card.stops[url("four")])
    }

    func testWithNoChoiceTheStarredStopsFirstPhotoLeads() {
        let card = index(starB: true).shareCardPhotosCoverFirst(nightId: nightId, stopIds: ["vA", "vB"], chosen: nil)
        XCTAssertEqual(card.cover, url("two"))
        XCTAssertEqual(card.urls.first, url("two"))
    }

    func testWithNoChoiceAndNoStarTheOrderIsTodays() {
        let card = index().shareCardPhotosCoverFirst(nightId: nightId, stopIds: ["vA", "vB"], chosen: nil)
        XCTAssertEqual(card.cover, url("one"))
        XCTAssertEqual(card.urls, [url("one"), url("two"), url("three"), url("four")])
    }

    func testANightPhotoCanBeTheCover() {
        let card = index().shareCardPhotosCoverFirst(nightId: nightId, stopIds: ["vA", "vB"], chosen: photo4)
        XCTAssertEqual(card.urls.first, url("four"))
        XCTAssertEqual(card.cover, url("four"))
    }

    func testWithoutCoverRefsNothingMoves() {
        // `photoIndex` without `covers: true`, or before the photo ids came back.
        let card = index(refs: false).shareCardPhotosCoverFirst(nightId: nightId, stopIds: ["vA", "vB"], chosen: photo3)
        XCTAssertNil(card.cover)
        XCTAssertEqual(card.urls, [url("one"), url("two"), url("three"), url("four")])
    }

    func testShareCoverControlKnowsThePhotosUnderTheCardsKeys() throws {
        // The recap's card uses signed URLs; the control has to find the photo by that key.
        let signed: (String) -> String = { $0 + "?token=x" }
        let control = try XCTUnwrap(index(starB: true).shareCoverControl(nightId: nightId, url: signed))
        XCTAssertEqual(control.nightId, nightId)
        XCTAssertEqual(control.photoId(for: url("three") + "?token=x"), photo3)
        XCTAssertNil(control.photoId(for: url("three")), "the stored URL isn't the card's key")
        XCTAssertTrue(control.isCover(url("two") + "?token=x", chosen: nil), "starred stop's first photo")
        XCTAssertNil(index(refs: false).shareCoverControl(nightId: nightId), "no photo ids, no control")
    }

    // MARK: The editor's starting picks

    func testTheCoverStartsAsMain() {
        let photos: [(id: String, stop: Int?)] = [("a1", 0), ("a2", 0), ("b1", 1), ("b2", 1), ("n1", nil)]
        let picks = CardPicks.starting(with: photos, cap: 4, main: "b2")
        XCTAssertEqual(picks.main, "b2")
        XCTAssertEqual(picks.ids, ["b2", "a1", "b1", "a2"], "the rest still spread across the stops")
    }

    func testAMainThatIsntOnTheCardIsIgnored() {
        let photos: [(id: String, stop: Int?)] = [("a1", 0), ("b1", 1)]
        XCTAssertEqual(CardPicks.starting(with: photos, cap: 4, main: "gone").ids, ["a1", "b1"])
        XCTAssertEqual(CardPicks.starting(with: photos, cap: 4, main: nil).ids, ["a1", "b1"])
    }

    func testTheCoverIsOnAFullCard() {
        // Five stop-0 photos and the cover last: a cap of 4 would have left it off.
        let photos: [(id: String, stop: Int?)] = [("a1", 0), ("a2", 0), ("a3", 0), ("a4", 0), ("n1", nil)]
        let picks = CardPicks.starting(with: photos, cap: 4, main: "n1")
        XCTAssertEqual(picks.ids, ["n1", "a1", "a2", "a3"])
    }

    // MARK: Choosing Main saves the cover

    private func control(viewer: String?) -> NightCoverControl {
        NightCoverControl(nightId: nightId, viewerId: viewer, ownerId: owner,
                          photos: [NightPhotoRef(id: photo1, url: url("one"), stopId: stopA),
                                   NightPhotoRef(id: photo2, url: url("two"), stopId: stopB)],
                          starredStopIds: [])
    }

    func testMainOnYourOwnNightBecomesTheCover() {
        XCTAssertEqual(ShareCardEditor.coverPhotoId(forMain: url("two"), control: control(viewer: owner),
                                                    chosen: nil, available: true), photo2)
    }

    func testMainIsntSavedWhenItShouldntBe() {
        let mine = control(viewer: owner)
        XCTAssertNil(ShareCardEditor.coverPhotoId(forMain: "library:0", control: mine, chosen: nil, available: true),
                     "a library photo isn't a night photo")
        XCTAssertNil(ShareCardEditor.coverPhotoId(forMain: url("two"),
                                                  control: control(viewer: "c0c0c0c0-0000-4000-8000-000000000999"),
                                                  chosen: nil, available: true), "someone else's night")
        XCTAssertNil(ShareCardEditor.coverPhotoId(forMain: url("two"), control: nil, chosen: nil, available: true),
                     "the feed and the reveal pass no control")
        XCTAssertNil(ShareCardEditor.coverPhotoId(forMain: url("one"), control: mine, chosen: nil, available: true),
                     "already the cover (the first photo, by default)")
        XCTAssertNil(ShareCardEditor.coverPhotoId(forMain: url("two"), control: mine, chosen: photo2, available: true),
                     "already the chosen cover")
        XCTAssertNil(ShareCardEditor.coverPhotoId(forMain: url("nope"), control: mine, chosen: nil, available: true),
                     "a photo with no id")
        XCTAssertNil(ShareCardEditor.coverPhotoId(forMain: url("two"), control: mine, chosen: nil, available: false),
                     "covers aren't on the server yet (#210 not applied)")
    }

    private final class Saves: @unchecked Sendable {
        var photoIds: [String] = []
    }

    func testTheSavedMainShowsAsTheCover() async {
        let saved = Saves()
        let store = NightCoverStore(save: { _, photo in saved.photoIds.append(photo) }, fetch: { _ in [:] },
                                    columnMissing: { false })
        let mine = control(viewer: owner)
        let photoId = ShareCardEditor.coverPhotoId(forMain: url("two"), control: mine,
                                                   chosen: store.chosen(for: nightId), available: store.available)
        XCTAssertEqual(photoId, photo2)
        let ok = await store.setCover(nightId: nightId, photoId: photo2)
        XCTAssertTrue(ok)
        XCTAssertEqual(saved.photoIds, [photo2])
        XCTAssertEqual(store.chosen(for: nightId), photo2)
        XCTAssertTrue(mine.isCover(url("two"), chosen: store.chosen(for: nightId)),
                      "the hero, the cards and the pager now show it")
    }

    // MARK: The feed

    private func feedNight(cover: String?) throws -> FeedPost {
        let json: [String: Any] = [
            "id": nightId, "user_id": owner, "title": "Tacos and a long walk", "person": "Sam",
            "date": "2026-12-06", "score": 9.1, "created_at": "2026-12-07T02:00:00Z",
            "stops": [
                ["id": stopA, "name": "Los Tacos No. 1", "category": "Dinner", "highlight": false, "sort_order": 0],
                ["id": stopB, "name": "Dante", "category": "Drinks", "highlight": false, "sort_order": 1],
            ],
            "night_photos": [
                ["id": photo1, "url": url("one"), "stop_id": stopA],
                ["id": photo2, "url": url("two"), "stop_id": stopB],
                ["id": photo3, "url": url("three"), "stop_id": stopB],
            ],
        ]
        var night = try JSONDecoder().decode(SBNight.self, from: JSONSerialization.data(withJSONObject: json))
        night.coverPhotoId = cover
        return night.toFeedPost()
    }

    func testAFeedNightsCardOpensWithItsCover() throws {
        let data = FeedPostCard.shareData(for: try feedNight(cover: photo3), showScore: true)
        XCTAssertEqual(data.photoURLs, [url("three"), url("one"), url("two")])
        XCTAssertEqual(data.coverURL, url("three"))
        XCTAssertEqual(data.photoStops[url("three")], 1)
    }

    func testAFeedNightWithNoChoiceKeepsTodaysOrder() throws {
        let data = FeedPostCard.shareData(for: try feedNight(cover: nil), showScore: true)
        XCTAssertEqual(data.photoURLs, [url("one"), url("two"), url("three")])
        XCTAssertEqual(data.coverURL, url("one"))
    }

    // MARK: The reveal

    private func image(_ width: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: 10), format: format).image { ctx in
            UIColor.systemPink.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: 10))
        }
    }

    /// Ranks the night into an empty library (no comparisons) and puts the picked photos on the
    /// result, as the rank step does.
    private func revealData(starBar: Bool) throws -> (data: ShareCardData, tacos: UIImage, bar: UIImage) {
        let tacos = image(21), bar = image(11)
        var flow = FlowState()
        flow.title = "Tacos and a long walk"
        flow.date = "2026-12-06"
        flow.stops = [
            StopDraft(tmpId: "t1", name: "Los Tacos No. 1", category: .dinner, timeMinutes: 19 * 60, photos: [tacos]),
            StopDraft(tmpId: "t2", name: "Rooftop Bar", category: .drinks, timeMinutes: 23 * 60, photos: [bar]),
        ]
        flow.stops[1].highlight = starBar
        let session = RankSession(flow: flow, db: emptyDatabase())
        var guardCount = 0
        while !session.finished && guardCount < 10 {
            session.beginSearch(.loved)
            guardCount += 1
        }
        var result = try XCTUnwrap(session.result)
        result.photos = revealPhotos(RankStepView.matchedStops(session, drafts: flow.stops), nightPhotos: [])
        // Logging no longer stars a stop (#213, rank-fun R3: no best-stop star), but older nights
        // keep their stars, so the card's rule still matters: star the bar on the result instead.
        if starBar {
            result = RevealResult(
                nightScore: result.nightScore, position: result.position, total: result.total,
                aggregate: result.aggregate,
                stops: result.stops.map { s in
                    RevealStopInfo(name: s.name, category: s.category, subtype: s.subtype, score: s.score,
                                   highlight: s.name == "Rooftop Bar", bucket: s.bucket, timeMinutes: s.timeMinutes)
                },
                person: result.person, title: result.title, bucket: result.bucket,
                showNightScore: result.showNightScore, showStopScores: result.showStopScores,
                climb: result.climb, date: result.date, nightId: result.nightId,
                rankedNights: result.rankedNights, photos: result.photos)
        }
        return (RevealStepView.shareData(for: result), tacos, bar)
    }

    func testTheRevealsCardOpensWithTheStarredStopsPhoto() throws {
        let (data, _, bar) = try revealData(starBar: true)
        let first = try XCTUnwrap(data.photoURLs.first)
        XCTAssertTrue(data.localImages[first] === bar, "the starred stop's photo leads")
        XCTAssertEqual(data.coverURL, first)
        XCTAssertEqual(data.photoStops[first], 1)
    }

    func testTheRevealWithNoStarKeepsTheFirstPhoto() throws {
        let (data, tacos, _) = try revealData(starBar: false)
        let first = try XCTUnwrap(data.photoURLs.first)
        XCTAssertTrue(data.localImages[first] === tacos)
        XCTAssertEqual(data.coverURL, first)
    }
}
