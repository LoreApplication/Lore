import XCTest
@testable import LoreCore

/// The reply of `together_stats`, the friend profile's "Together" card numbers, and the taste
/// match worked out from it.
final class TogetherStatsTests: XCTestCase {

    private func stats(_ json: String) -> TogetherStatsRow? {
        togetherStats(fromRPCBody: Data(json.utf8))
    }

    // MARK: Decoding

    func testOneRowArrayDecodes() throws {
        let s = try XCTUnwrap(stats("""
        [{"nights_together":5,"matched_spots":4,"same_band_spots":3,
          "loved_together":["Cafe Rose","Trick Dog"]}]
        """))
        XCTAssertEqual(s.nightsTogether, 5)
        XCTAssertEqual(s.matchedSpots, 4)
        XCTAssertEqual(s.sameBandSpots, 3)
        XCTAssertEqual(s.lovedTogether, ["Cafe Rose", "Trick Dog"])
    }

    func testSingleObjectDecodes() {
        XCTAssertEqual(stats(#"{"nights_together":1,"matched_spots":0,"same_band_spots":0,"loved_together":[]}"#),
                       TogetherStatsRow(nightsTogether: 1, matchedSpots: 0, sameBandSpots: 0, lovedTogether: []))
    }

    func testZerosRowIsEmpty() {
        XCTAssertEqual(stats(#"[{"nights_together":0,"matched_spots":0,"same_band_spots":0,"loved_together":[]}]"#),
                       TogetherStatsRow.empty)
    }

    func testEmptyArrayIsEmpty() {
        XCTAssertEqual(stats("[]"), TogetherStatsRow.empty)
    }

    func testMissingOrNullLovedTogetherIsNoNames() {
        XCTAssertEqual(stats(#"[{"nights_together":2,"matched_spots":1,"same_band_spots":1}]"#)?.lovedTogether, [])
        XCTAssertEqual(stats(#"[{"nights_together":2,"matched_spots":1,"same_band_spots":1,"loved_together":null}]"#)?
                        .lovedTogether, [])
    }

    func testWrongShapesAreNil() {
        for raw in ["", "null", "true", "\"5\"", "{}", "[{}]",
                    #"[{"nights_together":"5","matched_spots":0,"same_band_spots":0}]"#,
                    #"[{"matched_spots":0,"same_band_spots":0}]"#,
                    #"[{"nights_together":1,"matched_spots":0,"same_band_spots":0},{"nights_together":2,"matched_spots":0,"same_band_spots":0}]"#] {
            XCTAssertNil(stats(raw), raw)
        }
    }

    func testDirectDecodeUsesSnakeCaseKeys() throws {
        let s = try JSONDecoder().decode(TogetherStatsRow.self, from: Data(
            #"{"nights_together":7,"matched_spots":10,"same_band_spots":6,"loved_together":["A","B","C"]}"#.utf8))
        XCTAssertEqual(s, TogetherStatsRow(nightsTogether: 7, matchedSpots: 10, sameBandSpots: 6,
                                        lovedTogether: ["A", "B", "C"]))
    }

    // MARK: Taste match

    private func match(matched: Int, same: Int) -> Double? {
        TogetherStatsRow(nightsTogether: 0, matchedSpots: matched, sameBandSpots: same, lovedTogether: []).tasteMatch
    }

    func testTasteMatchIsNilBelowThreeMatchedSpots() {
        XCTAssertNil(match(matched: 0, same: 0))
        XCTAssertNil(match(matched: 1, same: 1))
        XCTAssertNil(match(matched: 2, same: 2))
        XCTAssertEqual(TogetherStatsRow.minimumSpotsForTasteMatch, 3)
    }

    func testTasteMatchIsSameBandOverMatched() throws {
        XCTAssertEqual(try XCTUnwrap(match(matched: 3, same: 3)), 1.0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(match(matched: 3, same: 0)), 0.0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(match(matched: 4, same: 3)), 0.75, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(match(matched: 3, same: 2)), 2.0 / 3.0, accuracy: 1e-9)
    }

    func testTasteMatchStaysBetweenZeroAndOne() throws {
        // The server never sends these, but a bad row must not show 150% or -20%.
        XCTAssertEqual(try XCTUnwrap(match(matched: 4, same: 6)), 1.0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(match(matched: 5, same: -1)), 0.0, accuracy: 1e-9)
    }

    func testEmptyHasNoTasteMatch() {
        XCTAssertNil(TogetherStatsRow.empty.tasteMatch)
        XCTAssertEqual(TogetherStatsRow.empty.lovedTogether, [])
    }
}
