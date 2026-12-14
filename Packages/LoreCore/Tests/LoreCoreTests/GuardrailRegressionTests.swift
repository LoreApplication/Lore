import Foundation
import XCTest

/// Regressions for the Dec 13 emotion audit (docs/emotion-audit-dec13.md, M1 to M5): no like
/// count on a feed card, no streak outside the reveal, and no friend leaderboard. Reads the
/// app's source from the repo, like `BadgeCatalogTests`, so it stays offline.
final class GuardrailRegressionTests: XCTestCase {

    private static let repoRoot: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }   // LoreCoreTests, Tests, LoreCore, Packages, repo
        return url
    }()

    /// The file's lines that aren't `//` comments.
    private func codeLines(_ path: String) throws -> [String] {
        let url = Self.repoRoot.appendingPathComponent(path)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw XCTSkip("\(path) not reachable from this test run")
        }
        return text.components(separatedBy: "\n").filter {
            !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//")
        }
    }

    /// M1: the feed card's heart shows your own like, never a number.
    func testFeedCardShowsNoLikeCount() throws {
        let lines = try codeLines("LoreApp/Views/NightSocial.swift")
        XCTAssertFalse(lines.contains { $0.contains("\\(post.likes)") }, "the feed card shows a like count")
    }

    /// M2 to M4: a streak shows only on the reveal, so no copy here mentions one.
    func testNoStreakCopyOnProfileRecapOrYearInReview() throws {
        for path in ["LoreApp/Views/ProfileView.swift", "LoreApp/Views/WeeklyRecapView.swift",
                     "LoreApp/Views/YearInReviewView.swift"] {
            let hits = try codeLines(path).filter { $0.contains("\"") && $0.lowercased().contains("streak") }
            XCTAssertTrue(hits.isEmpty, "\(path) shows a streak:\n" + hits.joined(separator: "\n"))
        }
    }

    /// M5: the friend leaderboard was cut on Dec 12.
    func testFriendLeaderboardIsGone() throws {
        let profile = try codeLines("LoreApp/Views/ProfileView.swift")
        XCTAssertFalse(profile.contains { $0.contains("Leaderboard") }, "Profile still opens the leaderboard")
        let view = Self.repoRoot.appendingPathComponent("LoreApp/Views/FriendLeaderboardView.swift")
        XCTAssertFalse(FileManager.default.fileExists(atPath: view.path), "FriendLeaderboardView.swift is back")
    }
}
