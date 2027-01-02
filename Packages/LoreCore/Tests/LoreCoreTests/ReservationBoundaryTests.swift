import Foundation
import XCTest
import LoreCore

/// The walls around the reservations feature (docs/universe/reservations.md, sections 14 to 16), as a
/// test. It reads the repo's source, the way `CopyLintTests` and `HydraBoundaryTests` do, so it covers
/// the app, which this package can't import. Offline: files on disk, and this checkout's own git history.
///
/// 1. Noah's files never mention a reservation, and no commit of this branch's own touches them.
/// 2. Nothing under `supabase/migrations/` mentions a reservation: the schema is drafts only.
/// 3. Every edit to a file that existed before sits beside the flag that gates it, and no other
///    existing app file names the feature at all.
final class ReservationBoundaryTests: XCTestCase {
    private static let root = CopyLintTests.repoRoot

    private static func source(_ path: String, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        do {
            return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        } catch {
            XCTFail("couldn't read \(path)", file: file, line: line)
            throw error
        }
    }

    // MARK: 1. Noah's files

    /// Section 15: the files this feature never edits.
    static let noahsFiles = [
        "LoreApp/Views/NightBriefCard.swift",
        // The feed card.
        "LoreApp/Views/FeedView.swift", "LoreApp/FeedData.swift", "LoreApp/Views/FeedMixViews.swift",
        // NightCommentsView.
        "LoreApp/Views/NightSocial.swift",
        // Photo viewers.
        "LoreApp/Views/NightPhotosSection.swift", "LoreApp/Views/EditProfileView.swift", "LoreApp/Views/NightPhotoCard.swift",
        "LoreApp/Views/ExplorePhotos.swift",
        // How night pages open.
        "LoreApp/Views/NightView.swift", "LoreApp/Views/ExploreView.swift",
        // The Share action on shared nights.
        "LoreApp/Views/SharedRouteView.swift", "LoreApp/Views/ShareCard.swift", "LoreApp/Views/ShareCardEditor.swift",
        "LoreApp/Views/ShareSheet.swift", "LoreApp/Views/NightRecapView.swift",
        // Night cards in profiles.
        "LoreApp/Views/NightsView.swift", "LoreApp/Views/ProfileParts.swift", "LoreApp/Views/ProfileV2View.swift",
        "LoreApp/Views/FriendProfileV2Parts.swift",
    ]

    func testNoahsFilesNeverMentionAReservation() throws {
        XCTAssertEqual(Self.noahsFiles.count, 20)
        for path in Self.noahsFiles {
            let text = try Self.source(path)
            XCTAssertFalse(text.isEmpty, "\(path) is empty: is the path still right?")
            XCTAssertNil(text.range(of: "reservation", options: .caseInsensitive),
                         "\(path) is one of Noah's files (docs/universe/reservations.md, section 15). Reservations never touch it.")
        }
    }

    /// `RootView.swift` holds how a night's page opens and is also where one hook goes (H6). Whatever
    /// is added there, the lines that open a night never name a reservation.
    func testTheLinesThatOpenANightNeverMentionAReservation() throws {
        let lines = try Self.source("LoreApp/RootView.swift").components(separatedBy: "\n")
        let opening = lines.filter { $0.contains("openNight") }
        XCTAssertFalse(opening.isEmpty, "openNight isn't in RootView.swift any more: point this test at where it went")
        for line in opening {
            XCTAssertNil(line.range(of: "reservation", options: .caseInsensitive), line)
        }
    }

    /// This branch's own commits, and whatever is uncommitted, leave Noah's files and the migrations
    /// alone. Commits that arrive by merging another branch aren't this branch's own. Skipped where
    /// there is no history to read (a shallow CI checkout) and on any branch that isn't a universe one.
    func testThisBranchsOwnCommitsLeaveNoahsFilesAndMigrationsAlone() throws {
        #if os(macOS)
        guard let branch = Self.git(["rev-parse", "--abbrev-ref", "HEAD"]), branch.hasPrefix("universe/") else {
            throw XCTSkip("not on a universe branch")
        }
        guard Self.git(["cat-file", "-e", Self.planBase + "^{commit}"]) != nil else {
            throw XCTSkip("the commit the plan was written against isn't in this checkout")
        }
        let paths = Self.noahsFiles + ["supabase/migrations", "supabase/held"]
        let touched = try XCTUnwrap(Self.git(["log", "--first-parent", "--no-merges", "--format=%h %s", Self.planBase + "..HEAD", "--"] + paths))
        XCTAssertEqual(touched, "", "commits on this branch that touch off-limits files")
        let dirty = try XCTUnwrap(Self.git(["status", "--porcelain", "--"] + paths))
        XCTAssertEqual(dirty, "", "uncommitted changes to off-limits files")
        #else
        throw XCTSkip("needs git on a Mac")
        #endif
    }

    /// The commit docs/universe/reservations.md was written against.
    private static let planBase = "f817bb09f"

    #if os(macOS)
    /// `git` in this checkout: what it printed, or nil when it failed or isn't there. Reads only.
    private static func git(_ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["git", "-C", root.path] + arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        do { try process.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    #endif

    // MARK: 2. No database changes

    func testNoMigrationMentionsAReservation() {
        for folder in ["supabase/migrations", "supabase/held", "supabase/tests"] {
            let files = CopyLintTests.files(under: folder, extensions: ["sql"])
            if folder == "supabase/migrations" { XCTAssertGreaterThan(files.count, 50, "the migrations weren't found") }
            for path in files {
                guard let text = try? Self.source(path) else { continue }
                XCTAssertNil(text.range(of: "reservation", options: .caseInsensitive),
                             "\(path): the reservations schema is drafts only, under supabase/drafts/universe/reservations/")
            }
        }
    }

    func testEveryDraftSaysItIsADraftAndKeepsNoPrivateDetail() throws {
        let folder = "supabase/drafts/universe/reservations"
        let drafts = CopyLintTests.files(under: folder, extensions: ["sql"])
        XCTAssertTrue(drafts.contains(folder + "/01_reservations.sql"), "\(drafts)")
        for path in drafts {
            let text = try Self.source(path)
            XCTAssertTrue(text.hasPrefix("-- DRAFT. Not a migration. Never apply. See docs/universe/reservations.md.\n"), path)
            // Decision D3: the number, the manage link and the name on the booking never reach the server.
            XCTAssertNil(text.range(of: #"confirmation_(number|code|no)|manage_(url|link)|name_on_booking|booking_name"#,
                                    options: [.regularExpression, .caseInsensitive]), "\(path) has a column for a private detail")
            // Never anon on anything here. Comments are set aside first: they say "never anon".
            let statements = text.components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("--") }.joined(separator: "\n")
            XCTAssertNil(statements.range(of: #"\bgrant\b[^;]*\bto\b[^;]*\banon\b"#, options: [.regularExpression, .caseInsensitive]),
                         "\(path) grants something to anon")
        }
        let readme = try Self.source(folder + "/README.md")
        XCTAssertTrue(readme.contains("Never apply"))
        for file in ["01_reservations.sql", "02_reservation_group.sql", "03_reservation_requests.sql", "04_partner_desk.sql",
                     "05_retention.sql"] {
            XCTAssertTrue(readme.contains(file), "the README doesn't list \(file)")
        }
        // The draft's limits are LoreCore's.
        let table = try Self.source(folder + "/01_reservations.sql")
        XCTAssertTrue(table.contains("party_size between 1 and \(ReservationRules.maxParty)"))
        XCTAssertTrue(table.contains("char_length(notes) <= \(ReservationRules.maxNotes)"))
        XCTAssertTrue(table.contains("char_length(btrim(venue_name)) between 1 and \(ReservationRules.maxVenueName)"))
        let providers = ReservationProvider.allCases.map { "'\($0.rawValue)'" }.joined(separator: ", ")
        XCTAssertTrue(table.contains("provider in (\(providers))"), providers)
        XCTAssertTrue(table.contains("revoke all on table public.reservations from public, anon, authenticated;"))
        XCTAssertTrue(table.contains("enable row level security"))
    }

    /// Section 16: the clean-up is a draft like the rest. It deletes 30 days after a table's time,
    /// covers all that Parts 4 and 5 added, schedules nothing, and nobody signed in can run it.
    func testTheRetentionDraftCleansEverythingAndSchedulesNothing() throws {
        let folder = "supabase/drafts/universe/reservations"
        let text = try Self.source(folder + "/05_retention.sql")
        let statements = text.components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("--") }.joined(separator: "\n")
        XCTAssertTrue(statements.contains("interval '30 days'"), "section 16: 30 days after its time")
        for table in ["public.reservations", "public.reservation_requests", "public.reservation_slots", "lore_private.desk_calls"] {
            XCTAssertNotNil(statements.range(of: "delete from \(table)"), "the clean-up leaves \(table) alone")
        }
        // Changes, who has seen what, and a request's history go with their row, by the drafts' own cascades.
        let group = try Self.source(folder + "/02_reservation_group.sql")
        XCTAssertEqual(group.components(separatedBy: "references public.reservations (id) on delete cascade").count - 1, 2)
        let requests = try Self.source(folder + "/03_reservation_requests.sql")
        XCTAssertTrue(requests.contains("references public.reservation_requests (id) on delete cascade"))
        // A draft never schedules itself. Turning it on is a decision made with the migration.
        XCTAssertNil(statements.range(of: #"cron\s*\.\s*schedule"#, options: [.regularExpression, .caseInsensitive]),
                     "the draft schedules a job")
        XCTAssertTrue(statements.contains("security definer"))
        XCTAssertTrue(statements.contains("set search_path = ''"))
        XCTAssertTrue(statements.contains("revoke all on function lore_private.clean_up_reservations() from public, anon, authenticated;"))
        XCTAssertNil(statements.range(of: #"\bgrant\b"#, options: [.regularExpression, .caseInsensitive]),
                     "nobody is granted the clean-up: only the database's own job would run it")
        let test = try Self.source(folder + "/tests/retention.sql")
        XCTAssertTrue(test.contains("NOT RUN"), "the draft test says plainly that it has never been run")
        // The note on mail that arrives by itself is a note: it has no SQL to apply and nothing is built from it.
        let mail = try Self.source(folder + "/inbound-email.md")
        XCTAssertTrue(mail.contains("Not built"))
        XCTAssertNil(mail.range(of: #"create\s+(table|function|policy)"#, options: [.regularExpression, .caseInsensitive]))
        XCTAssertTrue(try Self.source(folder + "/README.md").contains("inbound-email.md"))
    }

    // MARK: 2b. Nothing leaves the phone

    /// How a network call is written in this app. The first three are section 17's own list.
    static let networkWords = ["SupabaseAPI.shared.call", "URLSession", "URLRequest", "SupabaseAPI", ".dataTask(", "WKWebView",
                               "NWConnection", "import Network", "import WebKit", "CFNetwork", "AsyncImage"]
    /// The one thing a reservation file may ask of the app's server object: who is signed in. That is
    /// read from memory and sends nothing.
    static let whoIsSignedIn = "SupabaseAPI.shared.userId"

    /// The network words in `source`, with the lines (numbered from 1) they are on.
    static func networkLines(in source: String) -> [String] {
        source.components(separatedBy: "\n").enumerated().flatMap { i, line -> [String] in
            let read = line.replacingOccurrences(of: whoIsSignedIn, with: "")
            return networkWords.filter { read.contains($0) }.map { "\(i + 1): \($0)" }
        }
    }

    func testTheNetworkCheckCatchesACall() {
        XCTAssertEqual(Self.networkLines(in: "let me = SupabaseAPI.shared.userId\nlet n = 1"), [])
        XCTAssertEqual(Self.networkLines(in: "let a = 1\n_ = try await SupabaseAPI.shared.call(\"rpc/x\")"),
                       ["2: SupabaseAPI.shared.call", "2: SupabaseAPI"])
        XCTAssertEqual(Self.networkLines(in: "let (data, _) = try await URLSession.shared.data(for: URLRequest(url: url))"),
                       ["1: URLSession", "1: URLRequest"])
        XCTAssertEqual(Self.networkLines(in: "SupabaseAPI.shared.userId; SupabaseAPI.shared.makeURL(\"x\")"), ["1: SupabaseAPI"])
        XCTAssertEqual(Self.networkLines(in: "import Network"), ["1: import Network"])
        XCTAssertEqual(Self.networkLines(in: "AsyncImage(url: photo)"), ["1: AsyncImage"])
    }

    /// Section 17: nothing leaves the phone in this phase. No file of this feature, in the app, the
    /// share sheet or LoreCore, has a network call in it, and where an existing file was given a hook,
    /// the hook's own lines have none either.
    func testNoReservationFileReachesTheNetwork() throws {
        var files: [String] = []
        for folder in ["LoreApp", "LoreShare", "LoreClip", "LoreWidget"] {
            files += CopyLintTests.files(under: folder, extensions: ["swift"]).filter {
                ($0 as NSString).lastPathComponent.range(of: "reservation", options: .caseInsensitive) != nil
            }
        }
        XCTAssertEqual(Set(files), Set(Self.appFiles), "the feature's app files")
        let core = CopyLintTests.files(under: "Packages/LoreCore/Sources/LoreCore", extensions: ["swift"]).filter {
            let name = ($0 as NSString).lastPathComponent
            return name.hasPrefix("Reservation") || ["ResyConnector.swift", "OpenTableConnector.swift", "SevenRoomsConnector.swift",
                                                     "TockConnector.swift"].contains(name)
        }
        XCTAssertEqual(core.count, 15, "\(core)")
        for path in files + core {
            XCTAssertEqual(Self.networkLines(in: try Self.source(path)), [],
                           "\(path) reaches the network. Nothing leaves the phone in this phase (docs/universe/reservations.md, section 17).")
        }
        // The hooks: a line in an existing file that names a reservation sends nothing itself.
        for path in Self.hooks.keys.sorted() {
            let named = try Self.source(path).components(separatedBy: "\n")
                .filter { $0.range(of: "reservation", options: .caseInsensitive) != nil }
            XCTAssertFalse(named.isEmpty, "\(path) has no hook any more: take it out of the list")
            XCTAssertEqual(Self.networkLines(in: named.joined(separator: "\n")), [], "\(path): a hook line reaches the network")
        }
        // The partner page's own check is `ReservationPartnerPageTests`; no Edge Function names the feature.
        for path in CopyLintTests.files(under: "supabase/functions", extensions: ["ts"]) {
            guard let text = try? Self.source(path) else { continue }
            XCTAssertNil(text.range(of: "reservation", options: .caseInsensitive), "\(path): nothing on the server knows a reservation")
        }
    }

    // MARK: 3. Hooks

    /// Section 14: the existing files this feature may edit, and a word that names each one's flag.
    /// `reservationImportSheet` (H6) names `reservationImport`: the modifier hands its content back
    /// untouched when the flag is off.
    static let hooks: [String: [String]] = [
        "LoreShare/ShareViewController.swift": ["reservationImport"],                    // H4
        "LoreApp/LoreApp.swift": ["reservationImport"],                                  // H3 (Debug only), H5
        "LoreApp/RootView.swift": ["reservationImport"],                                 // H6
        "LoreApp/Views/WeekRhythmExplore.swift": ["reservationImport"],                  // H7
        "LoreApp/Views/AddFlow.swift": ["reservationImport"],                            // H8
        "LoreApp/Views/PlanInviteView.swift": ["reservationOnPlans"],                    // H9
        "LoreApp/PushNotifications.swift": ["reservationReminders"],                     // H10
        "LoreApp/AuthModel.swift": ["ReservationFlags.launch"],                          // H11
        "LoreApp/Views/PlacePageView.swift": ["reservationRequests"],                    // H12
    ]

    /// A Debug-only name that needs no flag: the screenshot screens (H3).
    static let debugOnly = "ReservationShot"
    /// How many lines above a line its flag may be: "in a block that names its flag".
    static let blockReach = 8

    /// The lines of `source` (numbered from 1) that mention a reservation with no flag on the line or in
    /// the block above it. A line that names only the Debug screens passes inside `#if DEBUG`.
    static func ungatedLines(in source: String, flags: [String]) -> [Int] {
        let lines = source.components(separatedBy: "\n")
        var debug: [Bool] = []
        var out: [Int] = []
        for (i, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#if ") {
                debug.append(trimmed.contains("DEBUG") && !trimmed.contains("!DEBUG"))
            } else if trimmed.hasPrefix("#else") {
                if !debug.isEmpty { debug[debug.count - 1] = false }
            } else if trimmed.hasPrefix("#endif") {
                if !debug.isEmpty { debug.removeLast() }
            }
            guard line.range(of: "reservation", options: .caseInsensitive) != nil else { continue }
            let block = lines[max(0, i - blockReach)...i]
            if block.contains(where: { l in flags.contains { l.contains($0) } }) { continue }
            if debug.contains(true), line.contains(debugOnly),
               line.replacingOccurrences(of: debugOnly, with: "").range(of: "reservation", options: .caseInsensitive) == nil {
                continue
            }
            // A comment line that only says what the Debug screens are.
            if debug.contains(true), trimmed.hasPrefix("//"), lines.indices.contains(i + 1), lines[i + 1].contains(debugOnly) { continue }
            out.append(i + 1)
        }
        return out
    }

    func testTheHookCheckCatchesAnUngatedLine() {
        let gated = """
        if LaunchFlags.reservationImport {
            ReservationRows()
        }
        """
        XCTAssertEqual(Self.ungatedLines(in: gated, flags: ["reservationImport"]), [])
        XCTAssertEqual(Self.ungatedLines(in: "    ReservationRows()\n", flags: ["reservationImport"]), [1])
        XCTAssertEqual(Self.ungatedLines(in: "if LaunchFlags.reservationOnPlans { ReservationRows() }", flags: ["reservationImport"]), [1],
                       "another flag isn't this hook's flag")
        XCTAssertEqual(Self.ungatedLines(in: ".mapsSaveSheet(isBusy: busy)\n.reservationImportSheet(isBusy: busy)", flags: ["reservationImport"]), [])
        // Too far below its flag is not "in its block".
        let far = "if LaunchFlags.reservationImport {}\n" + String(repeating: "\n", count: Self.blockReach + 1) + "Reservations.shared.clear()"
        XCTAssertEqual(Self.ungatedLines(in: far, flags: ["reservationImport"]), [Self.blockReach + 3])
        // The Debug screens need no flag, but only inside #if DEBUG, and only they do.
        let harness = """
        #if DEBUG
        // Reservations: Debug-only screens.
        case let name where ReservationShot.screens.contains(name): ReservationShot(name: name)
        #endif
        case let name where ReservationShot.screens.contains(name): ReservationShot(name: name)
        """
        XCTAssertEqual(Self.ungatedLines(in: harness, flags: ["reservationImport"]), [5])
        XCTAssertEqual(Self.ungatedLines(in: "#if DEBUG\nReservationShot(name: n); Reservations.shared.clear()\n#endif", flags: ["x"]), [2])
        XCTAssertEqual(Self.ungatedLines(in: "#if DEBUG\n#else\nReservationShot(name: n)\n#endif", flags: ["x"]), [3])
        XCTAssertEqual(Self.ungatedLines(in: "let a = 1\nlet b = 2", flags: ["x"]), [])
    }

    func testEveryHookSitsBesideItsFlag() throws {
        for (path, flags) in Self.hooks.sorted(by: { $0.key < $1.key }) {
            let bad = Self.ungatedLines(in: try Self.source(path), flags: flags)
            XCTAssertEqual(bad, [], "\(path): these lines mention a reservation away from \(flags.joined(separator: " or ")) "
                           + "(docs/universe/reservations.md, section 14)")
        }
    }

    /// "These are the only edits to files that exist today": no other app, share-sheet, clip or widget
    /// file names the feature. New files are named `Reservation…`.
    func testNoOtherExistingFileNamesTheFeature() throws {
        var checked = 0
        for folder in ["LoreApp", "LoreShare", "LoreClip", "LoreWidget"] {
            for path in CopyLintTests.files(under: folder, extensions: ["swift"]) {
                let name = (path as NSString).lastPathComponent
                if name.hasPrefix("Reservation") || Self.hooks[path] != nil { continue }
                checked += 1
                let text = try Self.source(path)
                XCTAssertNil(text.range(of: "reservation", options: .caseInsensitive),
                             "\(path) mentions a reservation but isn't one of the hooks in docs/universe/reservations.md, section 14")
            }
        }
        XCTAssertGreaterThan(checked, 100, "the app's files weren't found")
    }

    // MARK: H1: the flags

    func testTheFourFlagsAreInTheFileAndOff() throws {
        let flags = try Self.source("Packages/LoreCore/Sources/LoreCore/LaunchFlags.swift")
        for name in ["reservationImport", "reservationOnPlans", "reservationReminders", "reservationRequests"] {
            XCTAssertEqual(flags.components(separatedBy: "public static let \(name) = false\n").count - 1, 1, name)
            XCTAssertFalse(flags.contains("\(name) = true"), "\(name) is not for 1.1")
        }
        XCTAssertEqual(flags.components(separatedBy: "public static let reservation").count - 1, 4)
        // The value the feature reads is made of exactly those four.
        XCTAssertEqual(ReservationFlags.launch, ReservationFlags(importing: LaunchFlags.reservationImport,
                                                                 onPlans: LaunchFlags.reservationOnPlans,
                                                                 reminders: LaunchFlags.reservationReminders,
                                                                 requests: LaunchFlags.reservationRequests))
    }

    // MARK: H2: the project file

    /// The six app files, registered once, so no later part edits project.pbxproj.
    static let appFiles = [
        "LoreApp/ReservationsModel.swift", "LoreApp/ReservationReminders.swift",
        "LoreApp/Views/ReservationImportViews.swift", "LoreApp/Views/ReservationPlanViews.swift",
        "LoreApp/Views/ReservationRequestViews.swift", "LoreApp/Views/ReservationShots.swift",
    ]

    func testTheSixAppFilesAreRegisteredOnceEach() throws {
        let project = try Self.source("LoreApp.xcodeproj/project.pbxproj")
        func count(_ text: String) -> Int { project.components(separatedBy: text).count - 1 }
        for (i, path) in Self.appFiles.enumerated() {
            let name = (path as NSString).lastPathComponent
            let build = String(format: "2E5E7A01%016d", i + 1), reference = String(format: "2E5E7A02%016d", i + 1)
            XCTAssertTrue(FileManager.default.fileExists(atPath: Self.root.appendingPathComponent(path).path), "\(path) isn't there")
            XCTAssertEqual(count("\(build) /* \(name) in Sources */ = {isa = PBXBuildFile; fileRef = \(reference) /* \(name) */; };"), 1, name)
            XCTAssertEqual(count("\(reference) /* \(name) */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = \(name); sourceTree = \"<group>\"; };"), 1, name)
            XCTAssertEqual(count("\t\t\t\t\(reference) /* \(name) */,\n"), 1, "\(name): once in its group")
            XCTAssertEqual(count("\t\t\t\t\(build) /* \(name) in Sources */,\n"), 1, "\(name): once in the app's Sources")
            XCTAssertEqual(count(name), 6, "\(name): four entries, named six times")
        }
        XCTAssertEqual(count("2E5E7A0"), 6 * 5, "no other entry uses the reservations prefix")
        // Every Swift file the feature has in the app is one of the six.
        let onDisk = CopyLintTests.files(under: "LoreApp", extensions: ["swift"]).filter {
            ($0 as NSString).lastPathComponent.hasPrefix("Reservation")
        }
        XCTAssertEqual(Set(onDisk), Set(Self.appFiles), "a new app file needs registering: LoreApp/ isn't a synchronized folder")
        // The app target's Sources phase is the one they are in.
        let phases = project.components(separatedBy: "isa = PBXSourcesBuildPhase;").dropFirst()
            .map { $0.components(separatedBy: "};")[0] }
        XCTAssertGreaterThanOrEqual(phases.count, 2)
        let holding = phases.filter { $0.contains("2E5E7A01") }
        XCTAssertEqual(holding.count, 1)
        XCTAssertTrue(holding.first?.contains("PlanInviteView.swift in Sources") ?? false,
                      "the stubs are in the same target as PlanInviteView.swift")
    }

    // MARK: H3: the harness

    func testTheHarnessDrawsReservationScreensOnlyInDebug() throws {
        let app = try Self.source("LoreApp/LoreApp.swift")
        let line = "case let name where ReservationShot.screens.contains(name): ReservationShot(name: name)"
        XCTAssertEqual(app.components(separatedBy: line).count - 1, 1)
        for path in ["LoreApp/Views/ReservationShots.swift", "LoreApp/Views/ReservationImportViews.swift",
                     "LoreApp/Views/ReservationPlanViews.swift", "LoreApp/Views/ReservationRequestViews.swift"] {
            let text = try Self.source(path)
            let shots = try XCTUnwrap(text.range(of: #"(enum|struct) Reservation\w*Shots?\b"#, options: .regularExpression), path)
            let guardLine = try XCTUnwrap(text.range(of: "\n#if DEBUG\n"), path)
            XCTAssertLessThan(guardLine.lowerBound, shots.lowerBound, "\(path): its screens are Debug only")
            XCTAssertTrue(text.hasSuffix("#endif\n"), "\(path): the Debug part runs to the end of the file")
        }
        // Shot by name, not on every PR: the default tour is unchanged until a flag is about to turn on.
        let script = try Self.source("scripts/ci-screenshots.sh")
        XCTAssertNil(script.range(of: "reservation", options: .caseInsensitive))
    }
}
