import XCTest
@testable import LoreCore

/// What App Store Connect and the hand-off need the app and the App Clip to agree on (docs/app-clip.md).
final class AppClipPackagingTests: XCTestCase {
    private func root() throws -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("LoreClip").path) else {
            throw XCTSkip("The app's folders aren't reachable from this test run")
        }
        return root
    }

    private func entitlements(_ path: String) throws -> [String: Any] {
        let data = try Data(contentsOf: try root().appendingPathComponent(path))
        return try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    func testBothSignInWithAppleAndShareTheHandoffsGroup() throws {
        for path in ["LoreApp/LoreApp.entitlements", "LoreClip/LoreClip.entitlements"] {
            let all = try entitlements(path)
            XCTAssertEqual(all["com.apple.developer.applesignin"] as? [String], ["Default"], path)
            XCTAssertEqual(all["com.apple.security.application-groups"] as? [String], [ClipHandoff.appGroup], path)
        }
    }

    /// App Store Connect refuses a clip or an extension whose version or build isn't the app's.
    func testEveryTargetHasTheSameVersionAndBuild() throws {
        let project = try String(contentsOf: try root().appendingPathComponent("LoreApp.xcodeproj/project.pbxproj"),
                                 encoding: .utf8)
        for setting in ["MARKETING_VERSION = ", "CURRENT_PROJECT_VERSION = "] {
            let lines = project.components(separatedBy: .newlines).filter { $0.contains(setting) }
            XCTAssertGreaterThanOrEqual(lines.count, 6, setting)
            XCTAssertEqual(Set(lines.map { $0.trimmingCharacters(in: .whitespaces) }).count, 1, setting)
        }
    }
}
