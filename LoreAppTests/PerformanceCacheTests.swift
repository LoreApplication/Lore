import XCTest
import UIKit
import LoreCore
@testable import LoreApp

/// AppModel caches night and stop scores per database change. These check the cache
/// returns exactly what computing directly would, and never a stale answer.
final class PerformanceCacheTests: XCTestCase {

    private func nightsDB(rank: [String]) -> AppDatabase {
        var db = emptyDatabase()
        for id in ["n1", "n2", "n3"] {
            db.evenings[id] = Evening(id: id, title: id, person: "P", date: "2026-12-01", stopIds: [])
        }
        db.eveningRank = rank
        db.eveningBucket = ["n1": .loved, "n2": .loved, "n3": .fine]
        return db
    }

    func testCachedEveningScoresMatchDirectComputation() {
        let model = AppModel()
        model.db = nightsDB(rank: ["n1", "n2", "n3"])
        let direct = eveningScoresFor(model.db, config: .standard)
        XCTAssertEqual(model.eveningScores, direct)
        // A second read comes from the cache and is identical.
        XCTAssertEqual(model.eveningScores, direct)
    }

    func testChangingTheDatabaseRefreshesScores() {
        let model = AppModel()
        model.db = nightsDB(rank: ["n1", "n2", "n3"])
        let before = model.eveningScores
        // Swap the two Loved nights: n2 now outranks n1.
        model.db.eveningRank = ["n2", "n1", "n3"]
        let after = model.eveningScores
        XCTAssertEqual(after, eveningScoresFor(model.db, config: .standard))
        XCTAssertEqual(after["n2"], before["n1"])
        XCTAssertEqual(after["n1"], before["n2"])
    }

    func testCachedVenueScoresMatchDirectComputationAndRefresh() {
        let model = AppModel()
        var db = emptyDatabase()
        db.evenings["e"] = Evening(id: "e", title: "t", person: "p", date: "2026-12-01", stopIds: ["s1", "s2"])
        let cat = Category.allCases.first!
        db.items["s1"] = Venue(id: "s1", name: "A", category: cat, eveningId: "e", bucket: .loved)
        db.items["s2"] = Venue(id: "s2", name: "B", category: cat, eveningId: "e", bucket: .loved)
        db.catRanks[cat] = ["s1", "s2"]
        model.db = db
        XCTAssertEqual(model.venueScores, venueScoresFor(model.db, config: .standard))
        model.db.catRanks[cat] = ["s2", "s1"]
        XCTAssertEqual(model.venueScores, venueScoresFor(model.db, config: .standard))
    }

    func testEmptyDatabaseHasNoScores() {
        let model = AppModel()
        XCTAssertTrue(model.eveningScores.isEmpty)
        XCTAssertTrue(model.venueScores.isEmpty)
    }

    // MARK: Avatar downscale

    private func image(width: CGFloat, height: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
            .image { ctx in UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height)) }
    }

    func testLargeAvatarIsDownscaledToMaxPixelsKeepingAspect() {
        let out = image(width: 4032, height: 3024).preparedForUpload(maxPixels: SupabaseAPI.avatarMaxPixels)
        XCTAssertEqual(out.size.width * out.scale, 1024, accuracy: 1)
        XCTAssertEqual(out.size.height * out.scale, 768, accuracy: 1)
    }

    func testSmallAvatarIsNotUpscaled() {
        let out = image(width: 400, height: 300).preparedForUpload(maxPixels: SupabaseAPI.avatarMaxPixels)
        XCTAssertEqual(out.size.width * out.scale, 400, accuracy: 1)
        XCTAssertEqual(out.size.height * out.scale, 300, accuracy: 1)
    }
}
