import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// [DO NOT MERGE] Screenshots of #241 (Ben's Dec 14 picks) for review: Profile's stat tiles with
/// streaks and "Top 5% in NYC", the same with no rank (under the 20-person floor), the friend
/// leaderboard with and without the rank, the weekly recap and its share image without a streak,
/// and Year in review's new tile. Light, dark, XL and XL dark. PNGs go to `Screens/` as
/// `gr-<screen>-<variant>.png`. Made-up data only, nothing over the network.
@MainActor
final class ZZGuardrailScreenshotTests: XCTestCase {
    private static let outDir: URL = {
        var url = URL(fileURLWithPath: #filePath)
        url.deleteLastPathComponent()
        url.deleteLastPathComponent()
        return url.appendingPathComponent("Screens", isDirectory: true)
    }()

    private let variants: [(style: UIUserInterfaceStyle, size: DynamicTypeSize, label: String, height: CGFloat)] = [
        (.light, .large, "light", 852), (.dark, .large, "dark", 852), (.light, .accessibility3, "xl", 2400),
        (.dark, .accessibility3, "xl-dark", 2400),
    ]

    func testGuardrailScreens() throws {
        try FileManager.default.createDirectory(at: Self.outDir, withIntermediateDirectories: true)
        try snap("gr-profile-rank") { Self.profileStats(rank: .top5) }
        try snap("gr-profile-no-rank") { Self.profileStats(rank: nil) }
        try snap("gr-leaderboard-rank") {
            FriendLeaderboardView(isPresented: .constant(true), scoresVisible: true, nightsToUnlock: 0,
                                  cityRank: .top5, board: Self.board())
        }
        try snap("gr-leaderboard-no-rank") {
            FriendLeaderboardView(isPresented: .constant(true), scoresVisible: true, nightsToUnlock: 0,
                                  cityRank: nil, board: Self.board())
        }
        try snap("gr-weekly-recap") { WeeklyRecapView(recap: Self.recap, isPresented: .constant(true)) }
        try snap("gr-recap-share-image") { Self.shareImage() }
        try snap("gr-year-in-review") { Self.yearInReview() }
    }

    // MARK: Screens

    /// Profile's stat tiles as #241 draws them (with the streak tiles), the city rank row when
    /// there is a bucket, and the leaderboard entry under them.
    private static func profileStats(rank: CityRankBucket?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                StatRow {
                    StatCard(icon: "heart", label: "Nights logged", value: "24")
                    StatCard(icon: "mappin", label: "Spots ranked", value: "61")
                }
                StatRow {
                    StatCard(icon: "chart.line.uptrend.xyaxis", label: "Avg night", value: "7.8", accent: true)
                    StatCard(icon: "trophy", label: "Top night", value: "9.4", sub: "Rooftop and ramen")
                }
                StatRow {
                    StatCard(icon: "flame", label: "Weeks in a row", value: "5")
                    StatCard(icon: "flame", label: "Longest weekly streak", value: "8")
                }
                if let rank { CityRankRow(bucket: rank) }
                HStack(spacing: Theme.spaceSM) {
                    Image(systemName: "trophy").foregroundColor(Theme.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Friend leaderboard")
                            .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                        Text("See who's logged the most nights")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                }
                .padding(Theme.spaceMD)
                .background(Theme.surface)
                .cornerRadius(Theme.radiusMD)
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.border, lineWidth: 1))
                .padding(.top, 4)
            }
            .padding(.horizontal, 16).padding(.top, 60)
        }
        .background(Theme.background)
    }

    private static let recap = WeeklyRecap(weekStart: "2026-11-30", weekEnd: "2026-12-06", nights: 3, stops: 7,
                                           best: RecapBest(title: "Rooftop and ramen", position: 1, total: 12),
                                           newSpots: ["Dante", "Lucien"], people: ["Sam", "Maya", "Jordan", "Mo"])

    private static func shareImage() -> some View {
        let image = WeeklyRecapView.shareImage(recap: recap, colorScheme: .light, scale: 2)
        return ZStack {
            Theme.background
            if let image { Image(uiImage: image).resizable().scaledToFit().padding(16) }
        }
    }

    private static func yearInReview() -> some View {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let review = YearReview(year: 2026, nights: yearNights(cal), now: Date(), calendar: cal)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                YearReviewContent(review: review, calendar: cal, showScores: true)
            }
            .padding(18).padding(.top, 40)
        }
        .background(Theme.background)
    }

    private static func board() -> LeaderboardModel {
        let people = [LeaderboardPerson(id: "me", username: "riley", displayName: "Riley", isMe: true),
                      LeaderboardPerson(id: "f1", username: "sam", displayName: "Sam"),
                      LeaderboardPerson(id: "f2", username: "maya_f", displayName: "Maya"),
                      LeaderboardPerson(id: "f3", username: "jordan")]
        let tallies = ["me": LeaderboardTally(nights: 24, scoredNights: 20, scoreSum: 156),
                       "f1": LeaderboardTally(nights: 41, scoredNights: 38, scoreSum: 270),
                       "f2": LeaderboardTally(nights: 17, scoredNights: 15, scoreSum: 108),
                       "f3": LeaderboardTally(nights: 6, scoredNights: 6, scoreSum: 40)]
        let board = LeaderboardModel()
        board.fillForPreview(people: people, tallies: tallies)
        return board
    }

    /// 24 nights across 2026, two a month.
    private static func yearNights(_ cal: Calendar) -> [StatNight] {
        (0..<24).map { i in
            let month = i % 12 + 1
            let day = i < 12 ? 6 : 20
            let stop = StatStop(name: i % 2 == 0 ? "Dante" : "Lucien", category: .dinner, subtype: nil,
                                area: "West Village", highlight: i % 3 == 0, score: nil)
            return StatNight(id: "y\(i)", nightId: "y\(i)", title: "Night \(i + 1)", person: "",
                             date: String(format: "2026-%02d-%02d", month, day),
                             day: cal.date(from: DateComponents(year: 2026, month: month, day: day)),
                             score: 6 + Double(i % 4), stops: [stop])
        }
    }

    // MARK: Drawing

    private func snap<V: View>(_ name: String, _ make: () -> V) throws {
        for v in variants {
            let view = make()
                .environment(\.dynamicTypeSize, v.size)
                .environment(\.colorScheme, v.style == .dark ? .dark : .light)
            let host = UIHostingController(rootView: AnyView(view))
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
            window.frame = CGRect(x: 0, y: 0, width: 393, height: v.height)
            window.overrideUserInterfaceStyle = v.style
            if v.size.isAccessibilitySize {
                window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
            }
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(1.0))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            window.isHidden = true
            window.rootViewController = nil
            let file = "\(name)-\(v.label).png"
            let png = try XCTUnwrap(image.pngData(), file)
            try png.write(to: Self.outDir.appendingPathComponent(file))
        }
    }
}
