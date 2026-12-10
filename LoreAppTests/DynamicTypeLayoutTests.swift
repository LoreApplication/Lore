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

    // MARK: Ben's review of #137 (from #134's snapshots)

    private let longName = "Alexandra Montgomery-Whitfield"

    private func sbProfile(_ id: String, _ username: String, _ name: String?) -> SBProfile {
        SBProfile(id: id, username: username, phone: nil, displayName: name, bio: nil,
                  avatarUrl: nil, tasteTags: nil, inviteCode: nil)
    }

    /// At the default size a long name no longer gets cut to "Alexandra M…": the row gives it
    /// the width and puts the number under it, so it's taller than a short name's row and
    /// still no wider than the screen.
    func testLeaderboardRowMakesRoomForALongNameAtDefaultSize() throws {
        let short = LeaderboardEntry(person: LeaderboardPerson(id: "a", username: "sam", displayName: "Sam"),
                                     rank: 2, nights: 41, average: 7.1)
        let long = LeaderboardEntry(person: LeaderboardPerson(id: "b", username: "alexandra_montgomery",
                                                              displayName: longName),
                                    rank: 3, nights: 148, average: 7.4)
        let shortRow = try XCTUnwrap(render(LeaderboardRow(entry: short, metric: .nights), at: .large))
        let longRow = try XCTUnwrap(render(LeaderboardRow(entry: long, metric: .nights), at: .large))
        XCTAssertGreaterThan(longRow.size.height, shortRow.size.height)
        XCTAssertLessThanOrEqual(longRow.size.width, width + 0.5)
    }

    /// Same for a follow request: with a long name the Accept/Decline pills go under the
    /// person instead of squeezing the name. A short one stays on one line.
    func testFollowRequestRowMakesRoomForALongName() throws {
        let pills = HStack {
            RequestPill(title: "Accept", filled: true) {}
            RequestPill(title: "Decline") {}
        }
        let short = FollowRequestRow(request: FollowRequest(profile: sbProfile("r1", "riley", "Riley"),
                                                            createdAt: "2026-12-08T22:10:00Z"),
                                     actions: pills)
        let long = FollowRequestRow(request: FollowRequest(profile: sbProfile("r2", "alexandra_montgomery",
                                                                             longName),
                                                           createdAt: "2026-12-07T19:00:00Z"),
                                    actions: pills)
        let shortRow = try XCTUnwrap(render(short, at: .large))
        let longRow = try XCTUnwrap(render(long, at: .large))
        XCTAssertGreaterThan(longRow.size.height, shortRow.size.height)
        for size in [DynamicTypeSize.large, .accessibility3, .accessibility5] {
            let image = try XCTUnwrap(render(long, at: size))
            XCTAssertLessThanOrEqual(image.size.width, width + 0.5, "\(size)")
        }
    }

    /// At the accessibility sizes the metric pills are a full-width list, one per line.
    func testLeaderboardMetricPickerIsAListAtAccessibilitySizes() throws {
        let picker = LeaderboardMetricPicker(metric: .constant(.nights))
        let (regular, large) = try sizes(picker)
        XCTAssertGreaterThan(large.height, regular.height * 2)
        XCTAssertLessThanOrEqual(large.width, width + 0.5)
    }

    /// A long @username wraps inside its chip at large sizes instead of ending in "…" or
    /// running off the edge.
    func testFriendChipWrapsALongUsername() throws {
        let short = FriendChip(friend: SBFriend(id: "a", username: "sam", displayName: nil, avatarUrl: nil))
        let long = FriendChip(friend: SBFriend(id: "b", username: "maya_fernandez_okonkwo_the_third",
                                               displayName: nil, avatarUrl: nil))
        let shortChip = try XCTUnwrap(render(short, at: .accessibility3))
        let longChip = try XCTUnwrap(render(long, at: .accessibility3))
        XCTAssertLessThanOrEqual(longChip.size.width, width + 0.5)
        XCTAssertGreaterThan(longChip.size.height, shortChip.size.height)
        let stop = StopTagControl(tagged: .constant(SBFriend(id: "b", username: "maya_fernandez_okonkwo_the_third",
                                                             displayName: nil, avatarUrl: nil)), onPick: {})
        let stopImage = try XCTUnwrap(render(stop, at: .accessibility3))
        XCTAssertLessThanOrEqual(stopImage.size.width, width + 0.5)
    }

    // MARK: Contrast

    private func rgb(_ color: Color, _ style: UIUserInterfaceStyle) -> (red: Double, green: Double, blue: Double) {
        let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b))
    }

    private func contrast(_ a: Color, _ b: Color, _ style: UIUserInterfaceStyle) -> Double {
        Contrast.ratio(rgb(a, style), rgb(b, style))
    }

    func testThemeColorsResolvePerMode() {
        // Guards the checks below: light and dark really resolve to different colors.
        let light = rgb(Theme.text, .light), dark = rgb(Theme.text, .dark)
        XCTAssertNotEqual(light.red, dark.red, accuracy: 0.1)
        XCTAssertEqual(contrast(Theme.text, Theme.background, .light), 15.6, accuracy: 0.2)
    }

    /// Every trophy, third place included, clears 3:1 (icons) on the page and on cards.
    func testTrophiesClearThreeToOne() throws {
        for rank in 1...3 {
            let ink = try XCTUnwrap(LeaderboardRow.trophyColor(rank: rank))
            for style in [UIUserInterfaceStyle.light, .dark] {
                for ground in [Theme.background, Theme.surface] {
                    XCTAssertGreaterThanOrEqual(contrast(ink, ground, style), 3,
                                                "trophy \(rank) in \(style == .dark ? "dark" : "light")")
                }
            }
        }
        XCTAssertNil(LeaderboardRow.trophyColor(rank: 4))
    }

    /// Accept and Decline (and Cancel) labels clear 4.5:1 on their pill in light and dark.
    func testRequestPillLabelsClearTextContrast() {
        for filled in [true, false] {
            for style in [UIUserInterfaceStyle.light, .dark] {
                let ratio = contrast(RequestPill.foreground(filled: filled), RequestPill.fill(filled: filled), style)
                XCTAssertGreaterThanOrEqual(ratio, 4.5,
                                            "\(filled ? "filled" : "quiet") pill in \(style == .dark ? "dark" : "light")")
            }
        }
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
