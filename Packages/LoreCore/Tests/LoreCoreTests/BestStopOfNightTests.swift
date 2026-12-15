import XCTest
@testable import LoreCore

/// Showdown B: the best stop of the night is a per-night highlight, offered only with 2+ stops.
final class BestStopOfNightTests: XCTestCase {

    func testOfferedOnlyWithTwoOrMoreStops() {
        XCTAssertFalse(BestStopOfNight.isOffered(stopCount: 0))
        XCTAssertFalse(BestStopOfNight.isOffered(stopCount: 1), "a single-stop night skips the moment")
        XCTAssertTrue(BestStopOfNight.isOffered(stopCount: 2))
        XCTAssertTrue(BestStopOfNight.isOffered(stopCount: 5))
    }

    /// The pick is the night's only highlight; other nights keep theirs.
    func testPickingLeavesOneHighlightOnTheNightAndOthersAlone() {
        // "Rooftop at Westlight → late dumplings in Chinatown", plus last week's Smalls.
        let night = ["westlight", "nom-wah", "brooklyn-bowl"]
        let before: Set<String> = ["smalls-last-week", "brooklyn-bowl"]
        let after = BestStopOfNight.highlights(before, picking: "nom-wah", nightStopIds: night)
        XCTAssertEqual(after, ["smalls-last-week", "nom-wah"])
        // Picking again moves it.
        XCTAssertEqual(BestStopOfNight.highlights(after, picking: "westlight", nightStopIds: night),
                       ["smalls-last-week", "westlight"])
    }

    func testAPickFromAnotherNightChangesNothing() {
        let before: Set<String> = ["smalls-last-week"]
        XCTAssertEqual(BestStopOfNight.highlights(before, picking: "smalls-last-week",
                                                  nightStopIds: ["westlight", "nom-wah"]), before)
        XCTAssertEqual(BestStopOfNight.highlights([], picking: "nowhere", nightStopIds: ["westlight", "nom-wah"]), [])
    }

    /// A highlight never moves a rank: picking changes neither a list's order nor its scores.
    func testPickingChangesNoRankOrSpotScore() {
        var db = emptyDatabase()
        db.evenings["n"] = Evening(id: "n", title: "Rooftop at Westlight → late dumplings in Chinatown",
                                   person: "", date: "2026-12-12", stopIds: ["westlight", "nom-wah"])
        db.items["westlight"] = Venue(id: "westlight", name: "Westlight", category: .drinks, eveningId: "n", bucket: .loved)
        db.items["attaboy"] = Venue(id: "attaboy", name: "Attaboy", category: .drinks, eveningId: "n", bucket: .loved)
        db.items["nom-wah"] = Venue(id: "nom-wah", name: "Nom Wah Tea Parlor", category: .dinner, eveningId: "n", bucket: .fine)
        db.catRanks[.drinks] = ["attaboy", "westlight"]
        db.catRanks[.dinner] = ["nom-wah"]
        db.eveningRank = ["n"]
        db.eveningBucket["n"] = .loved
        var picked = db
        picked.highlights = BestStopOfNight.highlights(db.highlights, picking: "nom-wah",
                                                       nightStopIds: db.evenings["n"]!.stopIds)
        XCTAssertEqual(picked.catRanks, db.catRanks)
        XCTAssertEqual(venueScoresFor(picked), venueScoresFor(db))
        XCTAssertEqual(eveningScoresFor(picked), eveningScoresFor(db))
        XCTAssertEqual(picked.eveningRank, db.eveningRank)
    }

    func testCopy() {
        XCTAssertEqual(RankFunCopy.bestStopTitle, "Which stop made the night?")
        XCTAssertEqual(RankFunCopy.bestStopTag, "Best of the night")
    }
}
