import XCTest
@testable import LoreCore

/// "Looks like you were out with people. Who were they?": the words of "Who was there?" when the night's
/// photos have faces in them.
final class FacesAskTests: XCTestCase {
    func testAsksOnlyWithFacesOnANightWithNobodyOnIt() {
        XCTAssertTrue(FacesAsk.asks(faces: 1, offered: true, onNight: 0))
        XCTAssertTrue(FacesAsk.asks(faces: 6, offered: true, onNight: 0))
        XCTAssertFalse(FacesAsk.asks(faces: 0, offered: true, onNight: 0), "no faces, no photos, or it couldn't look")
        XCTAssertFalse(FacesAsk.asks(faces: 3, offered: true, onNight: 1), "someone is on it already")
        XCTAssertFalse(FacesAsk.asks(faces: 3, offered: false, onNight: 0), "Only me, or a friend's night")
        XCTAssertFalse(FacesAsk.asks(faces: 3, offered: true, opened: true, onNight: 0), "asked already")
    }

    func testCopy() {
        XCTAssertEqual(FacesAsk.title, "Looks like you were out with people. Who were they?")
    }

    func testTheRowAfterRanking() {
        XCTAssertEqual(ShareEnding.who(person: "", faces: true), "Looks like you were out with people.")
        XCTAssertEqual(ShareEnding.whoSub(joinedPlan: [], faces: true), "Who were they?")
        XCTAssertEqual(ShareEnding.whoSub(joinedPlan: ["Ava"], faces: true), "Ava joined your plan")
        XCTAssertEqual(ShareEnding.who(person: "Sam", faces: true), "Anyone else?", "someone is on it")
        XCTAssertEqual(ShareEnding.who(person: "", faces: false), "Who was there?")
        XCTAssertEqual(ShareEnding.whoSub(joinedPlan: [], faces: false), "Add people")
    }
}
