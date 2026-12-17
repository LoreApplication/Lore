import XCTest
@testable import LoreCore

/// Explore v2: sharing a night to a group chat as "We should do this". Text only, offline.
final class ExploreV2ShareTests: XCTestCase {
    func testFlagIsOffAtLaunch() {
        XCTAssertFalse(LaunchFlags.exploreV2)
    }

    func testMessageNamesTheNightAndItsStops() {
        let m = TryThisNight.shouldDoMessage(title: "Rooftop till sunrise",
                                             stops: ["Westlight", "Maison Premiere", "Union Pool"],
                                             nightLink: nil, isPublic: true)
        XCTAssertEqual(m.text, "Rooftop till sunrise: Westlight → Maison Premiere → Union Pool. We should do this 🙌")
        XCTAssertNil(m.link)
    }

    func testBlankTitleAndStopsAreLeftOut() {
        XCTAssertEqual(TryThisNight.shouldDoMessage(title: "  ", stops: ["", " Union Pool "], nightLink: nil,
                                                    isPublic: true).text,
                       "Union Pool. We should do this 🙌")
        XCTAssertEqual(TryThisNight.shouldDoMessage(title: "Late one:", stops: [], nightLink: nil,
                                                    isPublic: true).text,
                       "Late one. We should do this 🙌")
        XCTAssertEqual(TryThisNight.shouldDoMessage(title: "", stops: [], nightLink: nil, isPublic: true).text,
                       TryThisNight.shouldDoLine)
    }

    func testNoteGoesOnItsOwnLine() {
        let m = TryThisNight.shouldDoMessage(title: "Pick", stops: ["A"], nightLink: nil, isPublic: true,
                                             note: "Music around 9")
        XCTAssertEqual(m.text, "Pick: A. We should do this 🙌\nMusic around 9")
    }

    func testLinkOnlyForAPublicNightOncePageIsLive() {
        let link = "https://example.org/invite.html?night=abc"
        XCTAssertEqual(TryThisNight.shouldDoMessage(title: "T", stops: ["A"], nightLink: link, isPublic: true,
                                                    nightPageIsLive: true).link, link)
        XCTAssertNil(TryThisNight.shouldDoMessage(title: "T", stops: ["A"], nightLink: link, isPublic: false,
                                                  nightPageIsLive: true).link)
        XCTAssertNil(TryThisNight.shouldDoMessage(title: "T", stops: ["A"], nightLink: link, isPublic: true,
                                                  nightPageIsLive: false).link)
    }

    func testNeverNamesThePersonOrAddsPressure() {
        let text = TryThisNight.shouldDoMessage(title: "Night", stops: ["A", "B"], nightLink: nil,
                                                isPublic: true).text.lowercased()
        for banned in ["don't miss", "last chance", "everyone's going", "tonight?"] {
            XCTAssertFalse(text.contains(banned))
        }
    }
}
