import Foundation
import XCTest

/// Bar crawls strain the guardrails more than most features (docs/universe/bar-crawls.md, section 3):
/// a cap, a waitlist, check-ins and a nudge are one careless line away from scarcity, blame or a
/// nagging push. So every crawl source file is read here, on top of `CopyLintTests`: each string
/// literal against the words a crawl must never say, and each file against the calls a crawl must
/// never make (a notification, a network request, the server).
final class CrawlCopyGuardTests: XCTestCase {

    // MARK: The lists

    /// The week's banned list (`WeekRhythmTests`), built from parts where the word itself is banned everywhere.
    static let pressure = ["cr" + "ew", "sti" + "cker", "disco", "don't miss", "last chance", "hurry", "right now", "out now",
                           "everyone's going", "you missed", "fomo", "before it's gone"]
    /// Room is a fact, said once ("Room for 12"). Never how many are left (G1).
    static let scarcity = ["spots left", "spot left", "left!", "almost full", "filling up", "selling out", "going fast"]
    /// Nobody is marked late by the clock, by the host or by not checking in (G4). A no is silent (G8).
    static let blame = ["you're late", "late again", "no-show", "no show", "didn't show", "stood you up",
                        "declined your request", "turned you down", "kicked"]
    /// Partner bars: no tickets, payment or drink deals (G9).
    static let deals = ["drink deal", "happy hour", "% off", "discount", "promo code", "buy a ticket", "cover charge"]

    static var banned: [String] { pressure + scarcity + blame + deals }

    /// A crawl file never schedules a notification (G3), never makes a request, and never reaches the server.
    static let forbiddenCalls = ["UNUserNotificationCenter", "UNNotificationRequest", "UNCalendarNotificationTrigger",
                                 "UNTimeIntervalNotificationTrigger", "registerForRemoteNotifications",
                                 "URLSession", "URLRequest(", "Supabase" + "API.", "Lore" + "API.", "CLLocationManager"]

    // MARK: The files

    private static let repoRoot: URL = {
        var url = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }()

    private static func swiftFiles(under folder: String, where keep: (String) -> Bool) -> [String] {
        let base = repoRoot.appendingPathComponent(folder)
        guard let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else { return [] }
        var out: [String] = []
        for case let url as URL in walker where url.pathExtension == "swift" && keep(url.lastPathComponent) {
            out.append(folder + "/" + url.resolvingSymlinksInPath().path.components(separatedBy: "/\(folder)/").last!)
        }
        return out.sorted()
    }

    /// LoreCore's crawl files (`Crawl….swift`, `LocalCrawlStore+….swift`, `LaunchFlags+BarCrawls.swift`).
    static let coreFiles = swiftFiles(under: "Packages/LoreCore/Sources/LoreCore") { $0.contains("Crawl") }
    /// Everything the app adds for the universe lives in one folder.
    static let appFiles = swiftFiles(under: "LoreApp/Universe") { _ in true }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.repoRoot.appendingPathComponent(path), encoding: .utf8)
    }

    private static func normalized(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{2018}", with: "'")
    }

    // MARK: Tests

    func testTheGuardReadsTheCrawlFiles() throws {
        guard FileManager.default.fileExists(atPath: Self.repoRoot.appendingPathComponent("LoreApp/LoreApp.swift").path) else {
            throw XCTSkip("the app isn't reachable from this test run")
        }
        for name in ["LaunchFlags+BarCrawls.swift", "CrawlGate.swift", "CrawlModels.swift", "CrawlDraft.swift", "CrawlRoute.swift",
                     "CrawlLink.swift", "CrawlVisibility.swift", "CrawlStore.swift", "CrawlSeed.swift",
                     "CrawlPageContent.swift", "CrawlHostRules.swift", "CrawlCopy.swift",
                     "CrawlRSVPEngine.swift", "Crawl21Gate.swift", "CrawlRSVPCopy.swift", "LocalCrawlStore+RSVP.swift",
                     "CrawlLiveEngine.swift", "CrawlMoveRules.swift", "CrawlLiveCopy.swift", "LocalCrawlStore+Live.swift",
                     "CrawlConversion.swift", "CrawlRecap.swift", "CrawlRecapCopy.swift", "LocalCrawlStore+Recap.swift"] {
            XCTAssertTrue(Self.coreFiles.contains("Packages/LoreCore/Sources/LoreCore/\(name)"), "\(name) isn't read")
        }
        for name in ["CrawlServices.swift", "CrawlCenter.swift", "CrawlHooks.swift", "CrawlMorningFill.swift", "CrawlShot.swift",
                     "CrawlRSVPMount.swift", "CrawlLiveMount.swift", "CrawlRecapMount.swift",
                     "CrawlPlanShots.swift", "CrawlRSVPShots.swift", "CrawlLiveShots.swift", "CrawlRecapShots.swift",
                     "CrawlMakerModel.swift", "CrawlMakerView.swift", "CrawlStopSheet.swift", "CrawlHostPicker.swift",
                     "CrawlHostBadge.swift", "CrawlRouteMapView.swift", "MapKitCrawlRouteEstimator.swift", "CrawlPageView.swift",
                     "CrawlExploreRows.swift",
                     "CrawlCenter+RSVP.swift", "CrawlJoinBar.swift", "Crawl21Sheet.swift", "CrawlRosterSheet.swift",
                     "CrawlCapSheet.swift",
                     "CrawlCenter+Live.swift", "CrawlLiveCard.swift", "CrawlLiveView.swift", "CrawlHostControls.swift",
                     "CrawlLateButton.swift", "CrawlMoveBanner.swift", "CrawlLivePill.swift",
                     "CrawlCenter+Recap.swift", "CrawlRecapView.swift", "CrawlTakeRow.swift", "CrawlPhotoRollView.swift",
                     "CrawlPhotoFiles.swift", "CrawlRecapCardView.swift"] {
            XCTAssertTrue(Self.appFiles.contains("LoreApp/Universe/BarCrawls/\(name)"), "\(name) isn't read")
        }
        // The seed is full of strings, so the lint has something to read.
        let seed = CopyLiteralScanner.literals(in: try source("Packages/LoreCore/Sources/LoreCore/CrawlSeed.swift")).map(\.text)
        XCTAssertTrue(seed.contains("West Village Winter Crawl"))
        XCTAssertTrue(seed.contains("Juniper Room"))
    }

    func testNoCrawlCopyPressuresCountsDownBlamesOrSellsADeal() throws {
        var found: [String] = []
        for path in Self.coreFiles + Self.appFiles {
            for literal in CopyLiteralScanner.literals(in: try source(path)) {
                let text = Self.normalized(literal.text)
                for phrase in Self.banned where text.contains(phrase) {
                    found.append("\(path):\(literal.line): \"\(phrase)\" in \"\(literal.text)\"")
                }
            }
        }
        XCTAssertEqual(found, [], "Crawl copy that breaks docs/emotion-guardrails.md:\n" + found.joined(separator: "\n"))
    }

    func testNoCrawlCopyHasEmoji() throws {
        for path in Self.coreFiles + Self.appFiles {
            for literal in CopyLiteralScanner.literals(in: try source(path)) {
                XCTAssertFalse(literal.text.unicodeScalars.contains { $0.properties.isEmojiPresentation },
                               "\(path):\(literal.line): \"\(literal.text)\"")
            }
        }
    }

    func testNoCrawlFileNotifiesOrReachesAServer() throws {
        for path in Self.coreFiles + Self.appFiles {
            let text = try source(path)
            for call in Self.forbiddenCalls {
                XCTAssertFalse(text.contains(call), "\(path) uses \(call): crawls stay on the device, and send no notification")
            }
            for line in text.components(separatedBy: "\n") {
                let code = line.trimmingCharacters(in: .whitespaces)
                XCTAssertFalse(code.hasPrefix("import UserNotifications") || code.hasPrefix("import CoreLocation"),
                               "\(path): \(code). A check-in is a tap, and a move is a banner")
            }
        }
    }

    func testTheGuardSeesWhatItIsFor() {
        let source = #"""
        // 3 spots left! (a comment: skipped)
        let a = "Only 3 spots left"
        let b = "Hurry, \(name)"
        let c = "You\u{2019}re late"
        let d = "Room for 12"
        let e = "If a spot opens, you're in."
        let f = "Sam will meet you at Dante"
        """#
        let hits = CopyLiteralScanner.literals(in: source).filter { literal in
            Self.banned.contains { Self.normalized(literal.text).contains($0) }
        }.map(\.text)
        XCTAssertEqual(hits, ["Only 3 spots left", "Hurry, \u{FFFC}", "You\u{2019}re late"])
        XCTAssertFalse(Self.banned.contains(""), "an empty phrase would match everything")
        XCTAssertEqual(Set(Self.banned).count, Self.banned.count)
        XCTAssertEqual(Self.banned, Self.banned.map(Self.normalized), "the list is matched lowercased")
    }
}
