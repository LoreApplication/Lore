import XCTest
@testable import LoreCore

/// New-user empty states (Dec 17): which one the feed shows, and that every empty state is one
/// warm line with one existing action and nothing that guilts or counts.
final class EmptyStatesTests: XCTestCase {
    private let me = "me-id"
    private let sam = "SAM-ID"
    private let jess = "jess-id"

    // MARK: Feed

    func testFollowingNobodyWithNoNightsShowsTheExample() {
        XCTAssertEqual(feedEmptyState(isLoading: false, loadFailed: false, followedIds: [], nightOwnerIds: []),
                       .firstRun(showsExample: true))
    }

    func testFollowingNobodyWithYourOwnNightsDropsTheExampleSoYoursShow() {
        XCTAssertEqual(feedEmptyState(isLoading: false, loadFailed: false, followedIds: [], nightOwnerIds: [me, me]),
                       .firstRun(showsExample: false))
    }

    func testFollowingSomeoneWithNoNightsAnywhereAsksToInvite() {
        XCTAssertEqual(feedEmptyState(isLoading: false, loadFailed: false, followedIds: [sam], nightOwnerIds: []),
                       .invite)
    }

    func testOnlyYourOwnNightsStillAsksToInviteAndKeepsYourNights() {
        XCTAssertEqual(feedEmptyState(isLoading: false, loadFailed: false, followedIds: [sam, jess],
                                      nightOwnerIds: [me, nil]),
                       .invite)
    }

    /// Launch bug bash: a first page full of your own nights asked to invite friends
    /// though friends' nights were further down.
    func testAPageOfYourOwnNightsWithMoreToLoadDoesNotAskToInvite() {
        XCTAssertEqual(feedEmptyState(isLoading: false, loadFailed: false, followedIds: [sam],
                                      nightOwnerIds: [me, me, me], hasMore: true),
                       .none)
        XCTAssertEqual(feedEmptyState(isLoading: false, loadFailed: false, followedIds: [sam],
                                      nightOwnerIds: [me, me, me], hasMore: false),
                       .invite)
    }

    func testOneFriendNightIsAFeed() {
        // Ids compare case-insensitively: the server and the follow list don't agree on case.
        XCTAssertEqual(feedEmptyState(isLoading: false, loadFailed: false, followedIds: [sam],
                                      nightOwnerIds: [me, "sam-id"]),
                       .none)
    }

    func testLoadingOrAFailedLoadShowsNoEmptyState() {
        XCTAssertEqual(feedEmptyState(isLoading: true, loadFailed: false, followedIds: [], nightOwnerIds: []), .none)
        XCTAssertEqual(feedEmptyState(isLoading: false, loadFailed: true, followedIds: [], nightOwnerIds: []), .none)
        XCTAssertEqual(feedEmptyState(isLoading: true, loadFailed: false, followedIds: [sam], nightOwnerIds: []), .none)
        XCTAssertEqual(feedEmptyState(isLoading: false, loadFailed: true, followedIds: [sam], nightOwnerIds: []), .none)
    }

    // MARK: Copy

    private var all: [EmptyStateCopy] {
        [EmptyStates.profileNights, EmptyStates.profileGallery, EmptyStates.activity, EmptyStates.feedInvite]
    }

    func testEachEmptyStateHasItsAction() {
        XCTAssertEqual(EmptyStates.profileNights.action, .logNight)
        XCTAssertEqual(EmptyStates.profileGallery.action, .logNight)
        XCTAssertEqual(EmptyStates.activity.action, .inviteFriends)
        XCTAssertEqual(EmptyStates.feedInvite.action, .inviteFriends)
        XCTAssertEqual(EmptyStateAction.logNight.buttonTitle, "Log a night")
        XCTAssertEqual(EmptyStateAction.inviteFriends.buttonTitle, "Invite friends")
    }

    func testAnEmptyScreenSaysWhatToDoInPlainWords() {
        XCTAssertEqual(EmptyStates.feedInvite.line, "Invite the people you go out with to see their nights here.")
        XCTAssertEqual(EmptyStates.activity.line,
                       "When friends react to your nights, comment or add you to one, it shows up here.")
        XCTAssertEqual(StateScreen.saved.emptyLine, "Search for a place above and it lands here.")
        for screen in StateScreen.allCases {
            XCTAssertNil(screen.emptyLine.range(of: #"\b(web|sky|orbit|glow)\b"#, options: .regularExpression), screen.emptyLine)
        }
    }

    func testOneWarmSentenceWithNoCountsStreaksOrGuilt() {
        for copy in all {
            let line = copy.line
            XCTAssertTrue(line.hasSuffix("."), "\"\(line)\" is a sentence")
            XCTAssertEqual(line.filter { $0 == "." }.count, 1, "\"\(line)\" is one line, not two")
            XCTAssertFalse(line.contains("!"), "\"\(line)\": no exclamation points")
            XCTAssertNil(line.rangeOfCharacter(from: .decimalDigits), "\"\(line)\": no counts")
            for word in ["streak", "yet", "missing", "haven't", "nobody", "alone", "empty"] {
                XCTAssertFalse(line.lowercased().contains(word), "\"\(line)\" says \"\(word)\"")
            }
            XCTAssertFalse(copy.buttonTitle.hasSuffix("."), "buttons have no period")
        }
    }
}
