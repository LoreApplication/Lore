import XCTest
import LoreCore
@testable import LoreApp

/// The share cards of the January 1 pack and "A year ago tonight" go straight to the share sheet, so
/// they lead with the cover their owner chose, and never with a photo from someone's place.
@MainActor
final class HallOfFameMomentCardTests: XCTestCase {
    private let nightId = "d1d1d1d1-0000-4000-8000-000000000001"

    private func model() -> AppModel {
        let m = AppModel()
        m.db = emptyDatabase()
        m.db.evenings[nightId] = Evening(id: nightId, title: "WV Holiday Bar Crawl", person: "Ben", date: "2026-12-06",
                                         stopIds: ["home", "bar"])
        m.db.items["home"] = Venue(id: "home", name: "Sam's place", category: .drinks, eveningId: nightId,
                                   subtype: PrivatePlace.subtype, timeMinutes: 20 * 60)
        m.db.items["bar"] = Venue(id: "bar", name: "Dante", category: .drinks, eveningId: nightId, timeMinutes: 22 * 60)
        return m
    }

    /// The first photo of the night was taken at someone's place.
    private var index: NightPhotoIndex {
        var i = NightPhotoIndex()
        i.photosLoaded = true
        i.byNight[nightId] = ["home.jpg", "bar.jpg", "bar2.jpg"]
        i.byStop = ["home": ["home.jpg"], "bar": ["bar.jpg", "bar2.jpg"]]
        i.refsByNight[nightId] = [NightPhotoRef(id: "p1", url: "home.jpg", stopId: "s1"),
                                  NightPhotoRef(id: "p2", url: "bar.jpg", stopId: "s2"),
                                  NightPhotoRef(id: "p3", url: "bar2.jpg", stopId: "s2")]
        return i
    }

    func testTheCardLeadsWithAPhotoFromAPublicStop() throws {
        let data = try XCTUnwrap(HallOfFameMomentData.shareData(nightId, model: model(), index: index, chosenCover: nil))
        XCTAssertEqual(data.photoURLs.first, "bar.jpg")
        XCTAssertEqual(data.coverURL, "bar.jpg")
        XCTAssertTrue(data.hallOfFame)
        XCTAssertEqual(data.photoStops["home.jpg"], 0, "its stop is known, so it's kept off the small prints too")
        XCTAssertEqual(data.venues.first?.name, privatePlaceLabel(area: nil))
    }

    func testTheCoverYouChoseLeads() throws {
        let data = try XCTUnwrap(HallOfFameMomentData.shareData(nightId, model: model(), index: index, chosenCover: "p3"))
        XCTAssertEqual(data.photoURLs.first, "bar2.jpg")
        let home = try XCTUnwrap(HallOfFameMomentData.shareData(nightId, model: model(), index: index, chosenCover: "p1"))
        XCTAssertEqual(home.photoURLs.first, "home.jpg", "you picked it")
    }

    func testWithNoAnswerThePhotosOnScreenAreKept() throws {
        let data = try XCTUnwrap(HallOfFameMomentData.shareData(nightId, model: model(), index: NightPhotoIndex(),
                                                                chosenCover: nil, shown: ["seen.jpg"]))
        XCTAssertEqual(data.photoURLs, ["seen.jpg"])
    }
}
