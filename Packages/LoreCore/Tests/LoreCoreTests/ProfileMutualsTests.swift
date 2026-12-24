import XCTest
@testable import LoreCore

/// Mockups 6A/6B (mutuals line) and 8A/8B/8C (Top % on a friend): the words, and that every
/// "no" on a friend's Top % looks the same.
final class ProfileMutualsTests: XCTestCase {
    private func person(_ id: String, _ name: String?, username: String = "") -> MutualPerson {
        MutualPerson(userId: id, username: username.isEmpty ? (name ?? "").lowercased() : username,
                     displayName: name, nightsWithYou: 2, nightsWithThem: 3)
    }

    private func mutuals(_ people: [MutualPerson], total: Int? = nil) -> ProfileMutuals {
        ProfileMutuals(userId: "ben", people: people, total: total ?? people.count)
    }

    private lazy var jake = person("j", "Jake Moreno")
    private lazy var sam = person("s", "Sam Ortiz")
    private lazy var maya = person("m", "Maya Chen")
    private lazy var leo = person("l", "Leo Park")

    // MARK: Line

    func testNobodyInCommonHidesTheLine() {
        XCTAssertNil(ProfileMutualsCopy.line(friendFirstName: "Ben", mutuals: .empty))
        XCTAssertNil(ProfileMutualsCopy.lineText(friendFirstName: "Ben", mutuals: mutuals([], total: 4)))
    }

    func testOnePerson() {
        XCTAssertEqual(ProfileMutualsCopy.lineText(friendFirstName: "Ben", mutuals: mutuals([jake])),
                       "You and Ben both go out with Jake")
    }

    func testTwoPeopleMatchTheMockup() {
        XCTAssertEqual(ProfileMutualsCopy.lineText(friendFirstName: "Ben", mutuals: mutuals([jake, sam])),
                       "You and Ben both go out with Jake and Sam")
    }

    func testThreeIsOneOther() {
        XCTAssertEqual(ProfileMutualsCopy.lineText(friendFirstName: "Ben", mutuals: mutuals([jake, sam, maya])),
                       "You and Ben both go out with Jake, Sam and 1 other")
    }

    func testFourIsTwoOthers() {
        XCTAssertEqual(ProfileMutualsCopy.lineText(friendFirstName: "Ben", mutuals: mutuals([jake, sam, maya, leo])),
                       "You and Ben both go out with Jake, Sam and 2 others")
    }

    /// "Others" counts everyone who qualifies, not only the people the server sent.
    func testOthersCountsTheTotal() {
        XCTAssertEqual(ProfileMutualsCopy.lineText(friendFirstName: "Ben", mutuals: mutuals([jake, sam], total: 7)),
                       "You and Ben both go out with Jake, Sam and 5 others")
        XCTAssertEqual(ProfileMutualsCopy.lineText(friendFirstName: "Ben", mutuals: mutuals([jake], total: 2)),
                       "You and Ben both go out with Jake and 1 other")
    }

    func testOnlyTheNamesAreMarkedForBold() {
        let parts = ProfileMutualsCopy.line(friendFirstName: "Ben", mutuals: mutuals([jake, sam, maya])) ?? []
        XCTAssertEqual(parts.filter(\.isName).map(\.text), ["Jake", "Sam"])
    }

    func testFirstNameAndInitial() {
        XCTAssertEqual(jake.firstName, "Jake")
        XCTAssertEqual(jake.initial, "J")
        let noName = person("x", nil, username: "leo_p")
        XCTAssertEqual(noName.firstName, "leo_p")
        XCTAssertEqual(noName.initial, "L")
        let blank = MutualPerson(userId: "y", username: "", nightsWithYou: 1, nightsWithThem: 1)
        XCTAssertEqual(blank.firstName, "Someone")
        XCTAssertEqual(blank.initial, "S")
    }

    func testSheetCopy() {
        XCTAssertEqual(ProfileMutualsCopy.sheetTitle(friendFirstName: "Ben"), "You and Ben both go out with")
        XCTAssertEqual(ProfileMutualsCopy.rowSubtitle(friendFirstName: "Ben"), "In your circle and Ben\u{2019}s")
        XCTAssertTrue(ProfileMutualsCopy.sheetFootnote.contains("Private accounts aren\u{2019}t listed"))
        XCTAssertNil(ProfileMutualsCopy.moreLine(mutuals([jake, sam])))
        XCTAssertEqual(ProfileMutualsCopy.moreLine(mutuals([jake, sam], total: 5)), "And 3 more")
    }

    /// The app asks for as many as the server gives (it clamps to 1...10).
    func testFetchLimitIsTheServersMost() {
        XCTAssertEqual(ProfileMutualsCopy.fetchLimit, 10)
        XCTAssertGreaterThanOrEqual(ProfileMutualsCopy.fetchLimit, ProfileMutualsCopy.namedLimit)
    }

    // MARK: Top % on a friend

    func testAnsweredTierShows() {
        XCTAssertEqual(friendCityRankShown(.answered(.top5)), .top5)
    }

    /// Turned off, too few nights, below the top half, or no answer: all the same, nothing.
    func testEveryNoLooksTheSame() {
        XCTAssertNil(friendCityRankShown(.answered(nil)))
        XCTAssertNil(friendCityRankShown(.failed))
        for body in ["[]", #"[{"bucket": null}]"#, #"[{"bucket": 3}]"#, "<html></html>"] {
            XCTAssertNil(friendCityRankShown(cityRankFetch(fromRPCBody: Data(body.utf8))), body)
        }
        XCTAssertEqual(friendCityRankShown(cityRankFetch(fromRPCBody: Data(#"[{"bucket": 2}]"#.utf8))), .top2)
    }

    func testTopPercentSheetCopyIsInTheirTerms() {
        XCTAssertEqual(FriendCityRankCopy.title(.top5), "Top 5% in NYC")
        XCTAssertEqual(FriendCityRankCopy.headline(firstName: "Ben"),
                       "Ben has logged more nights out in NYC than most people on Lore.")
        XCTAssertFalse(FriendCityRankCopy.headline(firstName: "Ben").lowercased().contains("you"))
        XCTAssertTrue(FriendCityRankCopy.explainer.contains("rough band, not a ranking"))
        XCTAssertTrue(FriendCityRankCopy.explainer.contains("Anyone can turn theirs off"))
        XCTAssertTrue(FriendCityRankCopy.explainer.contains("Settings, under Anonymous trends"), "where the switch is")
        XCTAssertEqual(FriendCityRankCopy.accessibilityLabel(.top1), "Top 1 percent in NYC")
    }
}
