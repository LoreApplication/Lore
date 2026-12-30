import XCTest
import LoreCore
@testable import LoreApp

/// `ranked_feed` sends photos without `night_photos.id`, so the chosen cover used to be lost on
/// feed cards. `SupabaseAPI.applyCoverPhotoIds` puts the id back by stored url.
final class RankedFeedCoverTests: XCTestCase {

    private let nightId = "5f0e8c2a-3b1d-4c8e-9f7a-2d6b1e4c9a01"
    private let ownerId = "a1b2c3d4-e5f6-4789-8abc-def012345678"
    private let coverId = "33333333-3333-4333-8333-333333333333"

    private func rankedNight() throws -> SBNight {
        try JSONDecoder().decode(SBNight.self, from: Data("""
        {"id":"\(nightId)","user_id":"\(ownerId)","title":"WV Holiday Bar Crawl","person":"P",
         "date":"2026-12-05","score":8.0,"created_at":"not a date",
         "night_photos":[{"url":"a.jpg","stop_id":null},{"url":"b.jpg","stop_id":null},
                         {"url":"c.jpg","stop_id":null}]}
        """.utf8))
    }

    func testChosenCoverIsUsedAfterTheIdIsFilledIn() throws {
        var nights = [try rankedNight()]
        nights[0].coverPhotoId = coverId
        XCTAssertEqual(nights[0].toFeedPost().coverURL, "a.jpg", "without ids the default cover wins")

        SupabaseAPI.applyCoverPhotoIds(&nights, urlById: [coverId: "c.jpg"])

        XCTAssertEqual(nights[0].nightPhotos?.map(\.id), [nil, nil, coverId])
        XCTAssertEqual(nights[0].toFeedPost().coverURL, "c.jpg")
    }

    func testNoMatchingUrlLeavesTheNightAlone() throws {
        var nights = [try rankedNight()]
        nights[0].coverPhotoId = coverId
        SupabaseAPI.applyCoverPhotoIds(&nights, urlById: [coverId: "gone.jpg"])
        XCTAssertEqual(nights[0].nightPhotos?.compactMap(\.id), [])
    }

    func testNightWithoutAChosenCoverIsUntouched() throws {
        var nights = [try rankedNight()]
        SupabaseAPI.applyCoverPhotoIds(&nights, urlById: [coverId: "c.jpg"])
        XCTAssertEqual(nights[0].nightPhotos?.compactMap(\.id), [])
    }

    /// The links are signed while the covers are asked for: the cover is still matched by stored url,
    /// and a photo with no link isn't shown.
    func testTheAnswersAreFilledInTogether() throws {
        var nights = [try rankedNight()]
        SupabaseAPI.fillFeed(&nights, profiles: [:],
                             covers: .init(chosen: [nightId: coverId], urlById: [coverId: "c.jpg"]),
                             links: ["a.jpg": "https://signed/a", "c.jpg": "https://signed/c"],
                             friendPhotos: [nightId: ["https://signed/theirs"]])
        XCTAssertEqual(nights[0].nightPhotos?.map(\.url), ["https://signed/a", "https://signed/c"])
        XCTAssertEqual(nights[0].friendPhotoURLs, ["https://signed/theirs"], "never among its own")
        XCTAssertEqual(nights[0].toFeedPost().coverURL, "https://signed/c")
    }

    func testAPartThatFailedLeavesTheRest() throws {
        var nights = [try rankedNight()]
        SupabaseAPI.fillFeed(&nights, profiles: [:], covers: .init(chosen: nil), links: ["b.jpg": "https://signed/b"])
        XCTAssertEqual(nights[0].nightPhotos?.map(\.url), ["https://signed/b"])
        XCTAssertNil(nights[0].coverPhotoId)
        XCTAssertEqual(nights[0].toFeedPost().coverURL, "https://signed/b", "the usual cover")
    }
}
