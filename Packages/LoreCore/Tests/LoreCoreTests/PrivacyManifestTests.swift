import XCTest

/// Each target's PrivacyInfo.xcprivacy against its own code: an API on Apple's "required reason" list
/// that a target uses but doesn't declare gets the upload refused.
final class PrivacyManifestTests: XCTestCase {
    /// What to look for, and the category it belongs to.
    private static let uses: [(code: String, category: String)] = [
        ("UserDefaults", "NSPrivacyAccessedAPICategoryUserDefaults"),
        ("@AppStorage", "NSPrivacyAccessedAPICategoryUserDefaults"),
        ("systemUptime", "NSPrivacyAccessedAPICategorySystemBootTime"),
        ("mach_absolute_time", "NSPrivacyAccessedAPICategorySystemBootTime"),
        ("attributesOfItem(", "NSPrivacyAccessedAPICategoryFileTimestamp"),
        ("contentModificationDateKey", "NSPrivacyAccessedAPICategoryFileTimestamp"),
        ("creationDateKey", "NSPrivacyAccessedAPICategoryFileTimestamp"),
        ("volumeAvailableCapacity", "NSPrivacyAccessedAPICategoryDiskSpace"),
        ("systemFreeSize", "NSPrivacyAccessedAPICategoryDiskSpace"),
        ("activeInputModes", "NSPrivacyAccessedAPICategoryActiveKeyboards"),
    ]

    func testEveryRequiredReasonAPIIsDeclared() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("LoreApp").path) else {
            throw XCTSkip("The app's folders aren't reachable from this test run")
        }
        // LoreCore is linked into all three.
        let shared = try used(in: root.appendingPathComponent("Packages/LoreCore/Sources/LoreCore"))
        for target in ["LoreApp", "LoreClip", "LoreShare"] {
            let folder = root.appendingPathComponent(target)
            let data = try Data(contentsOf: folder.appendingPathComponent("PrivacyInfo.xcprivacy"))
            let plist = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
            let apis = try XCTUnwrap(plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
            let declared = Set(apis.compactMap { $0["NSPrivacyAccessedAPIType"] as? String })
            XCTAssertEqual(try used(in: folder).union(shared).subtracting(declared), [], "\(target) uses these undeclared")
            for api in apis {
                XCTAssertFalse((api["NSPrivacyAccessedAPITypeReasons"] as? [String] ?? []).isEmpty, "\(target): no reason")
            }
        }
    }

    /// The categories the Swift files under `folder` use, comment lines aside.
    private func used(in folder: URL) throws -> Set<String> {
        let files = try XCTUnwrap(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
        var found = Set<String>()
        for case let file as URL in files where file.pathExtension == "swift" {
            let code = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
                .filter { !$0.drop(while: { $0 == " " }).hasPrefix("//") }
            for (text, category) in Self.uses where code.contains(where: { $0.contains(text) }) {
                found.insert(category)
            }
        }
        return found
    }
}
