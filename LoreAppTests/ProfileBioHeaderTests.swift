import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// The bio belongs inside the colored header card, on your profile and on someone else's.
/// #407 moved it into `FaceliftProfileTile`, but those tests only drew the tile, not the page,
/// so a bio still drawn under the card would not have failed them.
@MainActor
final class ProfileBioHeaderTests: XCTestCase {

    private let shortBio = "Hello"
    private let longBio = "Natural wine, late dinners, and any karaoke bar that stays open past two, then one more stop if the night still has it."

    // MARK: Your profile

    func testOwnProfilePutsAShortBioInsideTheHeaderCard() throws {
        try assertOwnBioInsideCard(shortBio)
    }

    func testOwnProfilePutsALongBioInsideTheHeaderCard() throws {
        try assertOwnBioInsideCard(longBio)
    }

    func testOwnProfileWithNoBioLeavesNoBioLine() throws {
        try ScreenElements.read(ownPage(bio: ""), height: 1_600) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertNil(elements.first { $0.accessibilityLabel == shortBio }, "\(labels)")
            XCTAssertNotNil(ScreenElements.button("Edit profile", in: elements), "\(labels)")
        }
    }

    func testOwnProfileBioStaysInsideTheCardWhenTheTileHasNoStats() throws {
        try assertOwnBioInsideCard(shortBio, nightCount: 0, streak: 0)
    }

    // MARK: Someone else's profile

    func testFriendProfilePutsTheBioInsideTheHeaderCard() throws {
        try readFriendPage(bio: shortBio, height: 1_600) { elements in
            try assertBioInsideCard(bio: shortBio, name: "Sam Okafor", buttons: ["Following"], in: elements)
        }
    }

    func testFriendProfilePutsALongBioInsideTheHeaderCard() throws {
        try readFriendPage(bio: longBio, height: 1_800) { elements in
            try assertBioInsideCard(bio: longBio, name: "Sam Okafor", buttons: ["Following"], in: elements)
        }
    }

    func testFriendProfileWithNoBioLeavesNoBioLine() throws {
        try readFriendPage(bio: nil, height: 1_600) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertNil(elements.first { $0.accessibilityLabel == shortBio }, "\(labels)")
            XCTAssertNotNil(elements.first { $0.accessibilityLabel == "Sam Okafor" }, "\(labels)")
        }
    }

    /// Live profile: the bio often arrives after the header's first layout. It still has to land
    /// inside the card, under the name and above the buttons.
    func testABioThatArrivesAfterTheFirstLayoutStillSitsInsideTheCard() throws {
        let box = BioBox()
        try ScreenElements.onScreen(LateBioHarness(box: box), height: 800) { root in
            XCTAssertNil(ScreenElements.elements(in: root).first { $0.accessibilityLabel == self.shortBio })
            box.bio = self.shortBio
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            let elements = ScreenElements.elements(in: root)
            try assertBioInsideCard(bio: shortBio, name: "Ben Wilson",
                                    buttons: ["Following", "Edit profile"], in: elements)
        }
    }

    // MARK: Tile, including the drop wrapper the page uses

    func testTheDroppingTileKeepsTheBioInsideTheCard() throws {
        let tile = ProfileHeaderDropIn(visit: 0, plays: false) {
            FaceliftProfileTile(name: "Ben Wilson", username: "ben", stats: [], bio: self.shortBio) {
                FaceliftTileAvatar(initial: "B", photoURL: nil).frame(width: 48, height: 48)
            } actions: {
                EmptyView()
            } buttons: {
                FaceliftTilePill(title: "Following", hint: "") {}
                FaceliftTilePill(title: "Edit profile", hint: "") {}
            }
        }
        try ScreenElements.read(tile, height: 800) { elements in
            try assertBioInsideCard(bio: shortBio, name: "Ben Wilson",
                                    buttons: ["Following", "Edit profile"], in: elements)
        }
    }

    // MARK: Helpers

    private func assertOwnBioInsideCard(_ bio: String, nightCount: Int? = 24, streak: Int? = 5) throws {
        try ScreenElements.read(ownPage(bio: bio, nightCount: nightCount, streak: streak), height: 1_800) { elements in
            try assertBioInsideCard(bio: bio, name: "Riley Park",
                                    buttons: ["Following", "Edit profile"], in: elements)
        }
    }

    /// The bio sits under the name and above the header buttons, so it is in the card with them.
    /// A bio drawn under the card sits below those buttons, which is the phone screenshot.
    private func assertBioInsideCard(bio: String, name: String, buttons: [String],
                                     in elements: [NSObject],
                                     file: StaticString = #filePath, line: UInt = #line) throws {
        let labels = ScreenElements.labels(elements)
        let nameEl = try XCTUnwrap(elements.first { $0.accessibilityLabel == name }, "no \(name) in \(labels)",
                                   file: file, line: line)
        let bioEl = try XCTUnwrap(elements.first { $0.accessibilityLabel == bio }, "no bio in \(labels)",
                                  file: file, line: line)
        XCTAssertGreaterThanOrEqual(bioEl.accessibilityFrame.minY, nameEl.accessibilityFrame.maxY - 1,
                                    "bio is above the name", file: file, line: line)
        for title in buttons {
            let button = try XCTUnwrap(ScreenElements.button(title, in: elements), "no \(title) in \(labels)",
                                       file: file, line: line)
            XCTAssertLessThanOrEqual(bioEl.accessibilityFrame.maxY, button.accessibilityFrame.minY + 1,
                                     "bio sits below \(title), so it is outside the header card",
                                     file: file, line: line)
        }
        XCTAssertEqual(elements.filter { $0.accessibilityLabel == bio }.count, 1,
                       "the bio is drawn more than once", file: file, line: line)
    }

    private func ownPage(bio: String, nightCount: Int? = 24, streak: Int? = 5) -> some View {
        var fixture = ProfileShots.rileyFixture
        fixture.bio = bio
        fixture.tasteTags = []
        fixture.nightCount = nightCount
        fixture.currentStreak = streak
        fixture.v2 = ProfileV2Fixture(circle: .empty, myId: ProfileShots.rileyId, initialTab: .nights)
        return ProfileView(model: AppModel(), auth: AuthModel(),
                           profileTab: .constant(.nights), scrollRequest: .constant(nil),
                           headerSheet: .constant(nil), fixture: fixture)
            .environment(\.colorScheme, .dark)
    }

    /// Friend pages sometimes draw before accessibility is ready; wait until the name is there.
    private func readFriendPage(bio: String?, height: CGFloat,
                                _ body: ([NSObject]) throws -> Void) throws {
        try ScreenElements.onScreen(friendPage(bio: bio), height: height) { root in
            var elements = ScreenElements.elements(in: root)
            let deadline = Date().addingTimeInterval(3)
            while elements.first(where: { $0.accessibilityLabel == "Sam Okafor" }) == nil, Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                elements = ScreenElements.elements(in: root)
            }
            try body(elements)
        }
    }

    private func friendPage(bio: String?) -> some View {
        let json: [String: Any] = [
            "id": ProfileShots.samId, "username": "samokafor", "display_name": "Sam Okafor",
            "bio": bio.map { $0 as Any } ?? NSNull(), "i_follow": true,
        ]
        let data = (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
        let profile = try! JSONDecoder().decode(SBFriendProfile.self, from: data)
        let fixture = FriendProfileFixture(profile: profile, nights: ProfileShots.samFixture.nights)
        let v2 = ProfileV2Fixture(circle: .empty, myId: ProfileShots.rileyId, initialTab: .nights)
        return NavigationStack {
            FriendProfileView(ref: FriendRef(id: ProfileShots.samId, username: "samokafor"),
                              fixture: fixture, v2Fixture: v2)
        }
        .environment(\.colorScheme, .dark)
    }
}

@MainActor
private final class BioBox: ObservableObject {
    @Published var bio = ""
}

private struct LateBioHarness: View {
    @ObservedObject var box: BioBox

    var body: some View {
        ProfileHeaderDropIn(visit: 0, plays: false) {
            FaceliftProfileTile(name: "Ben Wilson", username: "ben", stats: [], bio: box.bio) {
                FaceliftTileAvatar(initial: "B", photoURL: nil).frame(width: 48, height: 48)
            } actions: {
                EmptyView()
            } buttons: {
                FaceliftTilePill(title: "Following", hint: "") {}
                FaceliftTilePill(title: "Edit profile", hint: "") {}
            }
        }
    }
}
