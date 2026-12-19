import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Feed, activity and people search fixes from the Dec 19 screenshot audit of #335. The numbers are
/// the audit's. (Activity's sections, issue 54, are in LoreCore's `ActivityInboxTests`.)
@MainActor
final class Audit335FeedTests: XCTestCase {

    private func profile(_ username: String, _ name: String) -> SBProfile {
        SBProfile(id: "0de00000-0000-4000-8000-0000000000d1", username: username, phone: nil, displayName: name,
                  bio: nil, avatarUrl: nil, tasteTags: nil, inviteCode: nil)
    }

    /// 135: "Bar / Pisellino" split over two lines though the whole name fit on the second.
    func testShortStopNamesStayTogetherInTheRoute() {
        XCTAssertEqual(FeedPostCard.routeText(["Dante", "Bar Pisellino"], large: false),
                       "Dante → Bar\u{00A0}Pisellino")
        let long = "Bar Pisellino and the Little Branch Back Room"
        XCTAssertEqual(FeedPostCard.routeText([long], large: false), long, "too long for one line: it may wrap")
        XCTAssertEqual(FeedPostCard.routeText(["Dante", "Bar Pisellino"], large: true),
                       "Dante → Bar Pisellino", "accessibility sizes need the break")
    }

    /// 60 and 141: "Following" was said beside the Following button too, and a wrapped line
    /// started with the dot.
    func testSearchLineHasTheReasonAndKeepsItsDotWithTheHandle() {
        let jordan = SearchPerson(id: "1", username: "jordanlee", displayName: "Jordan Lee",
                                  reason: "3 mutual friends")
        XCTAssertEqual(PeopleSearchView.personLine(jordan), "@jordanlee\u{00A0}· 3 mutual friends")
        XCTAssertEqual(PeopleSearchView.personLine(SearchPerson(id: "2", username: "mayaf")), "@mayaf")
    }

    /// 128: with a long name, "12m" took a line of its own though it fit beside the username.
    func testARequestsTimeSitsBesideAShortUsername() {
        let name = "Alexandra Montgomery-Whitfield of Greenwich Village"
        func height(_ username: String) -> CGFloat {
            let row = FollowRequestRow(
                request: FollowRequest(profile: profile(username, name), createdAt: "2026-12-12T20:00:00Z"),
                actions: RequestPill(title: "Accept", filled: true) {})
            return XLLayoutProbe.fittingSize(row, width: 345, size: .large).height
        }
        XCTAssertLessThan(height("alexmw"), height("alexandra.montgomery.whitfield.of.greenwich.village"))
    }

    #if DEBUG
    /// 202: the sample suggestions had Maya, whose night was already in the sample feed.
    func testSampleSuggestionsAreNotPeopleAlreadyInTheFeed() {
        let authors = Set(EngagementShots.posts.map(\.who))
        let suggested = Set(EngagementShots.suggestions.people.map(\.username))
        XCTAssertTrue(authors.isDisjoint(with: suggested), "\(authors.intersection(suggested))")
    }

    /// 200 and 203: the sample bar crawl is the same night, with the same stops, in every picture.
    func testSampleBarCrawlIsTheSameNightEverywhere() throws {
        let crawl = try XCTUnwrap(EngagementShots.posts.first { $0.title == "WV Holiday Bar Crawl" })
        XCTAssertEqual(crawl.stops.map(\.name), ["Dante", "Bar Pisellino", "Employees Only"])
        XCTAssertEqual(crawl.nightDate, "2026-12-12")
        let dumplings = try XCTUnwrap(EngagementShots.posts.first { $0.title == "Dumplings, then dancing" })
        XCTAssertEqual(dumplings.nightDate, "2026-12-11")
    }
    #endif
}
