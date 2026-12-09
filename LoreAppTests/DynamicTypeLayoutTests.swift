import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Dynamic Type, part 2: every screen changed for large text still builds and draws at
/// `.accessibility3`, and the rows that are meant to grow or stack do. Offline and
/// snapshot-free: views are drawn with `ImageRenderer`, which runs no `.task` or `onAppear`,
/// so nothing here loads from the network.
@MainActor
final class DynamicTypeLayoutTests: XCTestCase {

    private let width: CGFloat = 390

    /// Draws `view` at a text size, offered `width` points. A view that needs more reports more,
    /// which is how the width checks catch a row pushed off screen. A nil height lets the view
    /// pick its own.
    private func render<V: View>(_ view: V, at size: DynamicTypeSize,
                                 height: CGFloat? = nil) -> UIImage? {
        let renderer = ImageRenderer(content: view.environment(\.dynamicTypeSize, size))
        renderer.proposedSize = ProposedViewSize(width: width, height: height)
        renderer.scale = 1
        return renderer.uiImage
    }

    /// Renders at the default size and at `.accessibility3` and returns both sizes.
    private func sizes<V: View>(_ view: V, file: StaticString = #filePath,
                                line: UInt = #line) throws -> (regular: CGSize, large: CGSize) {
        let regular = try XCTUnwrap(render(view, at: .large), "didn't draw at .large", file: file, line: line)
        let large = try XCTUnwrap(render(view, at: .accessibility3), "didn't draw at .accessibility3",
                                  file: file, line: line)
        XCTAssertGreaterThan(regular.size.height, 0, file: file, line: line)
        XCTAssertGreaterThan(large.size.height, 0, file: file, line: line)
        return (regular.size, large.size)
    }

    // MARK: Rows that grow or stack

    func testLeaderboardRowStacksAndStaysOnScreenAtAccessibilitySizes() throws {
        let person = LeaderboardPerson(id: "u1", username: "maya_with_a_long_username",
                                       displayName: "Maya Fernández-Okonkwo the Third", isMe: true)
        let entry = LeaderboardEntry(person: person, rank: 12, nights: 148, average: 7.4)
        for metric in LeaderboardMetric.allCases {
            let row = LeaderboardRow(entry: entry, metric: metric)
            let (regular, large) = try sizes(row)
            // Name, number and avatar each get their own line, so the row is taller.
            XCTAssertGreaterThan(large.height, regular.height * 1.5, "\(metric)")
            // And nothing pushes it wider than the screen.
            XCTAssertLessThanOrEqual(large.width, width + 0.5, "\(metric)")
        }
    }

    func testFriendChipAvatarGrowsWithText() throws {
        let friend = SBFriend(id: "u2", username: "sam", displayName: nil, avatarUrl: nil)
        let (regular, large) = try sizes(FriendChip(friend: friend).fixedSize())
        XCTAssertGreaterThan(large.height, regular.height)
    }

    func testPhotoTilesGrowWithTextUpToHalfAgain() throws {
        let section = NightPhotosSection(images: .constant([]), thumbSize: 72)
        let (regular, large) = try sizes(section)
        XCTAssertGreaterThan(large.height, regular.height)
        // The tile is capped at 1.5x; the header line above it grows too, but not past this.
        XCTAssertLessThan(large.height, regular.height * 4)
    }

    // MARK: Screens build at accessibility3

    func testChangedScreensDrawAtAccessibility3() {
        let auth = AuthModel()
        let profile = FriendRef(id: "u3", username: "jordan",
                                displayName: "Jordan, who has a very long display name indeed")
        let request = SBProfile(id: "u4", username: "riley", phone: nil, displayName: "Riley",
                                bio: nil, avatarUrl: nil, tasteTags: nil, inviteCode: nil)

        let screens: [(String, AnyView)] = [
            ("Settings", AnyView(SettingsView(auth: auth, profile: ProfileModel(),
                                              privacy: AccountPrivacyModel(),
                                              isPresented: .constant(true)))),
            ("Login", AnyView(LoginView(auth: auth))),
            ("Forgot password", AnyView(ForgotPasswordView(auth: auth, email: "a@example.com",
                                                           isPresented: .constant(true)))),
            ("Set new password", AnyView(SetNewPasswordView(auth: auth))),
            ("Delete account", AnyView(DeleteAccountView(auth: auth, isPresented: .constant(true)))),
            ("Follow requests", AnyView(FollowRequestsView(isPresented: .constant(true)))),
            ("Privacy section", AnyView(AccountPrivacySection(privacy: AccountPrivacyModel()))),
            ("Friend profile", AnyView(NavigationStack { FriendProfileView(ref: profile) })),
            ("Friend leaderboard", AnyView(FriendLeaderboardView(isPresented: .constant(true),
                                                                 scoresVisible: true,
                                                                 nightsToUnlock: 0))),
            ("Friend picker", AnyView(FriendPicker(title: "Tag friends", selection: .constant([])))),
            ("Tagged friends", AnyView(TaggedFriendsRow(
                friends: [SBFriend(id: request.id, username: request.username,
                                   displayName: request.displayName, avatarUrl: nil)],
                caption: "With"))),
            ("Photo pager", AnyView(PhotoPagerView(urls: [""], startIndex: 0))),
        ]
        for (name, screen) in screens {
            for size in [DynamicTypeSize.large, .accessibility3] {
                let image = render(screen, at: size, height: 844)
                XCTAssertNotNil(image, "\(name) didn't draw at \(size)")
                if let image {
                    XCTAssertGreaterThan(image.size.width, 0, "\(name) at \(size)")
                    XCTAssertGreaterThan(image.size.height, 0, "\(name) at \(size)")
                }
            }
        }
    }
}
