import XCTest
@testable import LoreCore

/// The night's top photos taking turns, and the one card in the feed that moves.
final class NightTurnsTests: XCTestCase {
    func testTheFirstThreePhotosTakeTurnsCoverFirst() {
        XCTAssertEqual(NightTurns.photos(["cover", "b", "c", "d"]), ["cover", "b", "c"])
        XCTAssertEqual(NightTurns.photos(["cover"]), ["cover"])
        XCTAssertEqual(NightTurns.photos([]), [])
    }

    func testThePicksTakeTurnsInTheirOrderAndNothingElseDoes() {
        XCTAssertEqual(NightTurns.photos(["a", "b", "c", "d"], picked: ["d", "b"]), ["d", "b"])
        XCTAssertEqual(NightTurns.photos(["a", "b", "c", "d"], picked: ["b"]), ["a", "b", "c"], "one is only the cover")
        XCTAssertEqual(NightTurns.photos(["a", "b", "c"], picked: ["gone", "b"]), ["a", "b", "c"])
    }

    func testATapNumbersAPhotoAndAnotherTakesItOff() {
        XCTAssertEqual(NightTurns.toggled("b", in: ["a"]), ["a", "b"])
        XCTAssertEqual(NightTurns.toggled("a", in: ["a", "b", "c"]), ["b", "c"], "the rest move up")
        XCTAssertEqual(NightTurns.toggled("d", in: ["a", "b", "c"]), ["a", "b", "c"], "three is all there is room for")
    }

    func testTheCoverLeadsThePicks() {
        let photos = ["P1", "p2", "p3", "p4"].map { NightPhotoRef(id: $0, url: "url-\($0.lowercased())") }
        func picked(_ chosen: String?, _ picks: [String]) -> [String] {
            NightCover.picked(in: photos, chosen: chosen, picks: picks).map(\.url)
        }
        XCTAssertEqual(picked("p3", ["p3", "p1", "p2"]), ["url-p3", "url-p1", "url-p2"])
        XCTAssertEqual(picked("p2", ["p3", "p1", "p2"]), ["url-p2", "url-p3", "url-p1"], "Set as cover moved it up")
        XCTAssertEqual(picked("p4", ["p3", "p1", "p2"]), ["url-p4", "url-p3", "url-p1"], "a cover that wasn't a pick")
        XCTAssertEqual(picked("p3", ["p3", "gone"]), [], "one left isn't a set")
        XCTAssertEqual(picked("p3", []), [], "only a cover: the night picks for itself")
    }

    func testTheyGoRoundAndOnePhotoStays() {
        XCTAssertEqual(NightTurns.next(after: 0, of: 3), 1)
        XCTAssertEqual(NightTurns.next(after: 2, of: 3), 0)
        XCTAssertEqual(NightTurns.next(after: 5, of: 2), 0, "photos taken off meanwhile")
        XCTAssertNil(NightTurns.next(after: 0, of: 1))
        XCTAssertNil(NightTurns.next(after: 0, of: 0))
    }

    func testAnyOneReasonHoldsItStill() {
        XCTAssertTrue(NightTurns.moves(inSight: true, still: false, reduceMotion: false, lowPower: false, voiceOver: false))
        XCTAssertFalse(NightTurns.moves(inSight: false, still: false, reduceMotion: false, lowPower: false, voiceOver: false))
        XCTAssertFalse(NightTurns.moves(inSight: true, still: true, reduceMotion: false, lowPower: false, voiceOver: false))
        XCTAssertFalse(NightTurns.moves(inSight: true, still: false, reduceMotion: true, lowPower: false, voiceOver: false))
        XCTAssertFalse(NightTurns.moves(inSight: true, still: false, reduceMotion: false, lowPower: true, voiceOver: false))
        XCTAssertFalse(NightTurns.moves(inSight: true, still: false, reduceMotion: false, lowPower: false, voiceOver: true))
    }

    func testOnlyACardWellOnTheScreenCounts() {
        XCTAssertEqual(NightTurns.distance(top: 276, bottom: 576, screen: 852), 0)
        XCTAssertNil(NightTurns.distance(top: 700, bottom: 1000, screen: 852), "half of it is below the fold")
        XCTAssertNil(NightTurns.distance(top: -200, bottom: 100, screen: 852))
        XCTAssertNil(NightTurns.distance(top: 0, bottom: 0, screen: 852))
        XCTAssertNotNil(NightTurns.distance(top: -100, bottom: 1000, screen: 852), "large text: taller than the screen")
    }

    func testTheCardNearestTheMiddleMovesAndKeepsItsTurnOnATie() {
        XCTAssertEqual(NightTurns.nearest(["a": 240, "b": 48, "c": 120]), "b")
        XCTAssertEqual(NightTurns.nearest(["a": 48, "b": 48], current: "b"), "b")
        XCTAssertEqual(NightTurns.nearest(["a": 48, "b": 48], current: "gone"), "a")
        XCTAssertNil(NightTurns.nearest([:]))
    }
}
