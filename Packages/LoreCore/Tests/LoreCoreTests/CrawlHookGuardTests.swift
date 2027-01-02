import Foundation
import XCTest

/// Bar crawls live in new files. The only edits to existing files are the five small hooks and one
/// project-file entry that Part 1 added, each behind `CrawlSwitch.isOn(…)`, and none of them in a
/// file Noah has claimed. This keeps that true (docs/universe/bar-crawls.md, section 7). It reads the
/// repo's files, like `ScreenshotTourTests`, so it stays offline.
final class CrawlHookGuardTests: XCTestCase {

    private static let repoRoot: URL = {
        var url = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
        for _ in 0..<5 { url.deleteLastPathComponent() }   // LoreCoreTests, Tests, LoreCore, Packages, repo
        return url
    }()

    private func text(_ path: String) throws -> String {
        guard let text = try? String(contentsOf: Self.repoRoot.appendingPathComponent(path), encoding: .utf8) else {
            throw XCTSkip("\(path) not reachable from this test run")
        }
        return text
    }

    /// The Swift files under a folder, as paths from the repo root.
    private func swiftFiles(under folder: String) -> [String] {
        let base = Self.repoRoot.appendingPathComponent(folder)
        guard let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else { return [] }
        let root = Self.repoRoot.path.hasSuffix("/") ? Self.repoRoot.path : Self.repoRoot.path + "/"
        var out: [String] = []
        for case let url as URL in walker where url.pathExtension == "swift" {
            let path = url.resolvingSymlinksInPath().path
            out.append(path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path)
        }
        return out.sorted()
    }

    // MARK: The lists

    /// The three Swift files with a hook, and how many of their lines name a crawl type. Part 1
    /// landed every one: a later part that needs another has to change this number on purpose.
    static let hooked: [(path: String, lines: Int)] = [
        ("LoreApp/LoreApp.swift", 4),
        ("LoreApp/Views/ExploreView.swift", 1),
        ("LoreApp/Views/AddFlow.swift", 2),
    ]

    /// The hooks themselves, as written.
    static let hooks: [(path: String, says: String)] = [
        ("LoreApp/LoreApp.swift", "} else if CrawlSwitch.isOn(.planning), let link = CrawlLink.parse(url) {"),
        ("LoreApp/LoreApp.swift", "CrawlRouter.shared.open(link)"),
        ("LoreApp/LoreApp.swift", ".modifier(CrawlLinkHost(isOn: CrawlSwitch.isOn(.planning)))"),
        ("LoreApp/LoreApp.swift", "case let name where CrawlShot.screens.contains(name): CrawlShot(name: name)"),
        ("LoreApp/Views/ExploreView.swift", "if CrawlSwitch.isOn(.planning) { CrawlExploreSection() }"),
        ("LoreApp/Views/AddFlow.swift", "if prefill == nil, CrawlSwitch.isOn(.recap), store.restorableDraft == nil,"),
        ("LoreApp/Views/AddFlow.swift", "let seed = CrawlMorning.seed(for: auth.prefillNightDate ?? start.date) {"),
    ]

    /// Noah's files: never edited, in any part.
    static let noahs = [
        "LoreApp/Views/NightBriefCard.swift",
        "LoreApp/Views/FeedView.swift", "LoreApp/Views/NightPhotoCard.swift", "LoreApp/Views/FeedMixViews.swift",
        "LoreApp/Views/NightSocial.swift",
        "LoreApp/Views/NightPhotosSection.swift", "LoreApp/Views/EditProfileView.swift",
        "LoreApp/Views/NightView.swift", "LoreApp/RootView.swift",
        "LoreApp/Views/NightRecapView.swift", "LoreApp/Views/OverlapViews.swift", "LoreApp/Views/SharedRouteView.swift",
        "LoreApp/Views/ProfileParts.swift", "LoreApp/Views/ProfileV2View.swift", "LoreApp/Views/NightsView.swift",
        "LoreApp/Views/ProfileGalleryView.swift", "LoreApp/Views/ProfileView.swift", "LoreApp/Views/FriendProfileView.swift",
    ]

    /// What a crawl's own code would leave behind. (The word "Crawl" alone can't be the test: the
    /// demo night "WV Holiday Bar Crawl" is already in several of Noah's files.)
    static let marks = ["CrawlSwitch", "CrawlGate", "CrawlCenter", "CrawlServices", "LaunchFlags.barCrawl"]

    /// Where CI reads SQL from (`supabase/ci/prepare.sh`, `db-tests.yml`).
    static let liveSQL = ["supabase/migrations", "supabase/held", "supabase/tests"]

    /// The commit the branch was cut from.
    static let branchPoint = "f817bb09f"

    // MARK: Reading a file

    /// A line names a crawl type: `CrawlLink`, `CrawlShot`, … Not "Bar Crawl" in a string.
    static func namesACrawlType(_ line: String) -> Bool {
        line.range(of: #"(^|[^A-Za-z0-9_])Crawl[A-Z][A-Za-z0-9_]*"#, options: .regularExpression) != nil
    }

    /// For each line, whether it's compiled only in Debug: inside `#if DEBUG`, and not its `#else`.
    static func debugOnly(_ lines: [String]) -> [Bool] {
        var stack: [Bool] = []   // one per open #if: is this branch Debug only?
        return lines.map { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("#if ") {
                stack.append(t == "#if DEBUG")
            } else if t.hasPrefix("#else") || t.hasPrefix("#elseif") {
                if !stack.isEmpty { stack[stack.count - 1] = false }
            } else if t.hasPrefix("#endif") {
                _ = stack.popLast()
            }
            return stack.contains(true)
        }
    }

    /// The lines that name a crawl type and aren't allowed to: not on, or within two lines after,
    /// a `CrawlSwitch.isOn(` check, and not the Debug harness's `CrawlShot` case.
    static func unguarded(in source: String) -> [String] {
        let lines = source.components(separatedBy: "\n")
        let debug = debugOnly(lines)
        return lines.indices.compactMap { i in
            guard namesACrawlType(lines[i]) else { return nil }
            if lines[max(0, i - 2)...i].contains(where: { $0.contains("CrawlSwitch.isOn(") }) { return nil }
            if debug[i], lines[i].contains("CrawlShot.screens.contains(name)") { return nil }
            return "\(i + 1): \(lines[i].trimmingCharacters(in: .whitespaces))"
        }
    }

    // MARK: The hooks

    func testEveryCrawlLineInAHookedFileIsBehindTheSwitch() throws {
        for file in Self.hooked {
            let source = try text(file.path)
            XCTAssertEqual(Self.unguarded(in: source), [], "\(file.path): a crawl type with no CrawlSwitch.isOn( beside it")
            let named = source.components(separatedBy: "\n").filter(Self.namesACrawlType)
            XCTAssertEqual(named.count, file.lines,
                           "\(file.path): Part 1 landed every hook. Another one is a decision, not a drive-by:\n"
                           + named.joined(separator: "\n"))
        }
    }

    func testTheHooksAreTheOnesInThePlan() throws {
        for hook in Self.hooks {
            let source = try text(hook.path)
            XCTAssertEqual(source.components(separatedBy: hook.says).count - 1, 1, "\(hook.path): \(hook.says)")
        }
    }

    func testTheScreenshotHookIsDebugOnly() throws {
        let lines = try text("LoreApp/LoreApp.swift").components(separatedBy: "\n")
        let debug = Self.debugOnly(lines)
        let at = try XCTUnwrap(lines.firstIndex { $0.contains("CrawlShot.screens.contains(name)") })
        XCTAssertTrue(debug[at], "the harness, and so the crawl's screens, are compiled out of Release")
    }

    func testTheGuardSeesAnUnguardedLine() {
        let source = """
            let a = "WV Holiday Bar Crawl"
            if CrawlSwitch.isOn(.planning),
               let link = CrawlLink.parse(url) {
                CrawlRouter.shared.open(link)
            }
            CrawlRouter.shared.open(link)
            #if DEBUG
            case let name where CrawlShot.screens.contains(name): CrawlShot(name: name)
            #else
            case let name where CrawlShot.screens.contains(name): CrawlShot(name: name)
            #endif
            let b = MyCrawlThing()
            """
        XCTAssertEqual(Self.unguarded(in: source), [
            "6: CrawlRouter.shared.open(link)",
            "10: case let name where CrawlShot.screens.contains(name): CrawlShot(name: name)",
        ])
        XCTAssertFalse(Self.namesACrawlType(#"Text("Next bar crawl")"#))
        XCTAssertFalse(Self.namesACrawlType(#"title: "WV Holiday Bar Crawl""#))
        XCTAssertTrue(Self.namesACrawlType("CrawlExploreSection()"))
        XCTAssertTrue(Self.namesACrawlType("    .modifier(CrawlLinkHost(isOn: true))"))
    }

    // MARK: Everyone else's files

    func testNoahsFilesKnowNothingOfCrawls() throws {
        XCTAssertEqual(Self.noahs.count, 18)
        for path in Self.noahs {
            let source = try text(path)
            for mark in Self.marks {
                XCTAssertFalse(source.contains(mark), "\(path) mentions \(mark): Noah's files are off limits")
            }
            XCTAssertEqual(source.components(separatedBy: "\n").filter(Self.namesACrawlType), [], "\(path) names a crawl type")
            XCTAssertFalse(Self.hooked.contains { $0.path == path }, "\(path) can't be a hooked file")
        }
    }

    func testNoOtherAppFileNamesACrawlType() throws {
        _ = try text("LoreApp/LoreApp.swift")   // skipped, not failed, when the app isn't reachable
        let hooked = Set(Self.hooked.map(\.path))
        var checked = 0
        for folder in ["LoreApp", "LoreClip", "LoreShare", "LoreWidget"] {
            for path in swiftFiles(under: folder) where !path.hasPrefix("LoreApp/Universe/") && !hooked.contains(path) {
                let source = try text(path)
                checked += 1
                XCTAssertEqual(source.components(separatedBy: "\n").filter(Self.namesACrawlType), [],
                               "\(path) names a crawl type: new code goes in LoreApp/Universe/BarCrawls")
                for mark in Self.marks { XCTAssertFalse(source.contains(mark), "\(path) mentions \(mark)") }
            }
        }
        XCTAssertGreaterThan(checked, 100, "the guard only means something if it reads the app")
    }

    func testTheExistingFlagsFileIsNotWhereCrawlFlagsLive() throws {
        let flags = try text("Packages/LoreCore/Sources/LoreCore/LaunchFlags.swift")
        XCTAssertFalse(flags.contains("barCrawl"), "crawl flags are an extension in their own file, so they never conflict")
        let own = try text("Packages/LoreCore/Sources/LoreCore/LaunchFlags+BarCrawls.swift")
        for flag in ["barCrawls", "barCrawlHosts", "barCrawlRSVP", "barCrawlLive", "barCrawlRecap"] {
            XCTAssertTrue(own.contains("static let \(flag) = false"), "\(flag) isn't off")
        }
        XCTAssertFalse(own.contains("= true"))
    }

    // MARK: The project file

    func testTheUniverseFolderIsOneSynchronizedFolderInTheAppTarget() throws {
        let project = try text("LoreApp.xcodeproj/project.pbxproj")
        // One synchronized folder, so later parts add app files with no project edits.
        XCTAssertEqual(project.components(separatedBy: "/* Universe */ = {").count - 1, 1)
        let group = try XCTUnwrap(project.range(of: "/* Universe */ = {"))
        let body = project[group.upperBound...].prefix(200)
        XCTAssertTrue(body.contains("isa = PBXFileSystemSynchronizedRootGroup;"))
        XCTAssertTrue(body.contains("path = Universe;"))
        // No crawl file is listed one by one.
        XCTAssertFalse(project.contains("BarCrawls"))
        XCTAssertEqual(project.components(separatedBy: "\n").filter(Self.namesACrawlType), [])
        // It's in the app target, and in no other.
        let app = try XCTUnwrap(project.range(of: "/* LoreApp */ = {\n\t\t\tisa = PBXNativeTarget;"))
        let target = project[app.upperBound...]
        let end = try XCTUnwrap(target.range(of: "\n\t\t};"))
        XCTAssertTrue(target[..<end.lowerBound].contains("/* Universe */,"), "LoreApp/Universe isn't built into the app")
        XCTAssertEqual(project.components(separatedBy: "/* Universe */,").count - 1, 2, "the LoreApp group, and the LoreApp target")
    }

    // MARK: The database

    func testNoCrawlSQLWhereCIReadsIt() throws {
        for folder in Self.liveSQL {
            let base = Self.repoRoot.appendingPathComponent(folder)
            guard let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else {
                throw XCTSkip("\(folder) not reachable from this test run")
            }
            var read = 0
            for case let url as URL in walker where !url.hasDirectoryPath {
                guard let source = try? String(contentsOf: url, encoding: .utf8) else { continue }
                read += 1
                XCTAssertFalse(source.contains("crawl_"), "\(folder)/\(url.lastPathComponent): crawl SQL is a draft, under supabase/drafts only")
                XCTAssertFalse(url.lastPathComponent.lowercased().contains("crawl"), "\(folder)/\(url.lastPathComponent)")
            }
            if folder == "supabase/migrations" { XCTAssertGreaterThan(read, 20) }
        }
    }

    func testTheDraftSQLSaysItIsADraft() throws {
        let folder = "supabase/drafts/universe/bar-crawls"
        let readme = try text("\(folder)/README.md")
        XCTAssertTrue(readme.contains("Never applied"), "the README says what the folder is")
        let base = Self.repoRoot.appendingPathComponent(folder)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: base.path))?.filter { $0.hasSuffix(".sql") }.sorted() ?? []
        XCTAssertTrue(files.contains("0001_crawls.sql"), "\(files)")
        for file in files {
            let source = try text("\(folder)/\(file)")
            let head = source.components(separatedBy: "\n").prefix(6).joined(separator: "\n")
            XCTAssertTrue(head.contains("DRAFT"), "\(file) doesn't open with the warning")
            XCTAssertTrue(head.contains("NEVER APPLIED"), "\(file) doesn't open with the warning")
            XCTAssertTrue(head.contains("Part "), "\(file) doesn't name the part that wrote it")
            XCTAssertTrue(source.contains("set search_path = ''"), "\(file): every function pins its search path")
        }
        // Nothing CI runs reads the drafts.
        for path in ["supabase/ci/prepare.sh", ".github/workflows/db-tests.yml"] {
            XCTAssertFalse(try text(path).contains("drafts"), "\(path) reads the drafts folder")
        }
    }

    // MARK: Against the commit the branch was cut from

    #if os(macOS)
    private func git(_ arguments: String...) -> (status: Int32, output: String)? { git(arguments) }

    /// The hand check at the end of every part (section 7), as a test: Noah's files and the live SQL
    /// folders are byte for byte what they were when the branch was cut. Once 1.1's own work has
    /// been merged in, the comparison is with where the two branches last met, since Noah's own
    /// changes arrive that way. Skipped where there's no history to compare with (a shallow clone).
    func testNoahsFilesAndTheLiveSQLAreAsTheyWereWhenTheBranchWasCut() throws {
        guard let found = git("rev-parse", "--verify", "--quiet", "\(Self.branchPoint)^{commit}"), found.status == 0 else {
            throw XCTSkip("no git history here to compare with")
        }
        var base = Self.branchPoint
        if let met = git("merge-base", "HEAD", "origin/wave11/final"), met.status == 0, !met.output.isEmpty,
           git("merge-base", "--is-ancestor", Self.branchPoint, met.output)?.status == 0 {
            base = met.output
        }
        let paths = Self.noahs + Self.liveSQL
        let changed = try XCTUnwrap(git(["diff", "--name-only", base, "--"] + paths))
        XCTAssertEqual(changed.status, 0)
        XCTAssertEqual(changed.output, "", "changed since \(base): these are off limits (docs/universe/bar-crawls.md, section 7)")
        // And nothing new dropped beside them that git isn't tracking yet.
        let untracked = try XCTUnwrap(git(["status", "--porcelain", "--"] + paths))
        XCTAssertEqual(untracked.output, "", "uncommitted changes in off-limits files")
    }

    /// Runs git in the repo. Nil when git can't be run here.
    private func git(_ arguments: [String]) -> (status: Int32, output: String)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["git", "-C", Self.repoRoot.path] + arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        do { try process.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
    #endif
}
