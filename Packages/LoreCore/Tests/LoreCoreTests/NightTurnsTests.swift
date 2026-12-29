import XCTest
@testable import LoreCore

/// The night's top photos taking turns, and the one card in the feed that moves.
final class NightTurnsTests: XCTestCase {
    func testTheFirstThreePhotosTakeTurnsCoverFirst() {
        XCTAssertEqual(NightTurns.photos(["cover", "b", "c", "d"]), ["cover", "b", "c"])
        XCTAssertEqual(NightTurns.photos(["cover"]), ["cover"])
        XCTAssertEqual(NightTurns.photos([]), [])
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
