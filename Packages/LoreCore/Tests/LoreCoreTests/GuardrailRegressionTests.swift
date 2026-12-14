import Foundation
import XCTest

/// Regressions for the Dec 13 emotion audit (docs/emotion-audit-dec13.md, M3 and M4), as Ben
/// decided on Dec 14: a streak shows on the reveal and the profile, never on the weekly recap,
/// its share image or Year in Review. Reads the app's source from the repo, like
/// `BadgeCatalogTests`, so it stays offline.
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

    func testNoStreakCopyOnTheRecapOrYearInReview() throws {
        for path in ["LoreApp/Views/WeeklyRecapView.swift", "LoreApp/Views/YearInReviewView.swift"] {
            let hits = try codeLines(path).filter { $0.contains("\"") && $0.lowercased().contains("streak") }
            XCTAssertTrue(hits.isEmpty, "\(path) shows a streak:\n" + hits.joined(separator: "\n"))
        }
    }
}
