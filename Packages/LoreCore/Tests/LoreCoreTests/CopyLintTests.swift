import Foundation
import XCTest
import LoreCore

/// The copy side of docs/emotion-guardrails.md, enforced. Every string literal in the app's
/// copy is checked against phrases that guilt, pressure, exclude or call someone out:
/// - Swift under `LoreApp/`, `LoreClip/` (the App Clip), `LoreShare/` (the share extension), `LoreWidget/` and
///   `Packages/LoreCore/Sources/` (LoreCore holds a lot of copy)
/// - the push templates in `supabase/functions/push-notify/` (not `_test.ts`)
/// - any Localizable files (`.strings`, `.xcstrings`, `.stringsdict`) under `LoreApp/`
///
/// Comments are skipped, so a comment can say what not to write. It reads the source files from
/// the repo, so it runs with `swift test` on a Mac (as CI does): no network, no app, no simulator.
final class CopyLintTests: XCTestCase {

    // MARK: - The lists

    /// Phrases Lore's copy never says (docs/emotion-guardrails.md). Matched case-insensitively
    /// against each string literal, with curly apostrophes read as straight ones. Add freely.
    /// Removing one means changing the guardrails doc first. For a phrase that's fine in one
    /// place, add an `allowlist` entry with the reason instead.
    static let bannedPhrases: [String] = [
        // Streaks: gentle momentum. A miss resets silently, and a streak never threatens.
        "lose your streak", "lost your streak", "streak is about to", "streak ends", "your streak will",
        // Notifications and logging: no nagging, no homework.
        "you missed", "haven't logged", "you haven't",
        // Feed, map and Tonight: no envy, FOMO or pressure.
        "everyone is out", "everyone's out", "everyone else is", "don't miss", "miss out", "missing out",
        "only you", "last chance", "before it's too late", "falling behind",
        // Who was there: untagging is silent, and nobody is told they weren't tagged.
        "removed you", "untagged you", "you weren't tagged", "nobody tagged you",
        // Shared nights: invite people to add their side, never scold them for not having.
        "yours is missing", "side is missing",
        // The invite loop (Dec 19): no guilt and no counts of who's waiting on someone's take.
        "haven't added", "everyone's waiting", "everyone is waiting",
        // An ask that was ignored is never told.
        "ignored your", "declined your request",
    ]

    /// One justified exception to `bannedPhrases`.
    struct Exception {
        /// The file, from the repo root ("LoreApp/Views/OverlapViews.swift").
        let file: String
        /// The banned phrase it is allowed to contain, as written in `bannedPhrases`.
        let phrase: String
        /// A piece of the literal, so the exception covers that one string and no other.
        let literal: String
        /// Why it doesn't do what the phrase usually does. Required.
        let reason: String
        /// The open PR that adds the literal. Until that PR merges, the entry may match nothing in
        /// this tree; once it has merged, drop this and the entry is checked like any other.
        var pendingPR: Int? = nil
    }

    /// Exceptions, each with its reason. Example (a privacy reassurance, not exclusion):
    ///
    ///     Exception(file: "LoreApp/Views/OverlapViews.swift", phrase: "only you",
    ///               literal: "Only you see its name",
    ///               reason: "Privacy reassurance about a private place, not a comparison with others."),
    ///
    /// An entry that no longer matches anything fails `testAllowlistEntriesAreUsedAndExplained`
    /// (unless its `pendingPR` hasn't merged yet).
    static let allowlist: [Exception] = [
        // "Only you can see this" (Engagement.swift, the Stayed in sheet) had an entry tagged
        // pendingPR 198. Stayed in left the app on Dec 19 (Noah: Lore is about nights out), so the
        // line is gone and so is its entry.
        // #205 has merged and overlapping nights is on (Dec 16), so this entry is checked like any
        // other: it must keep matching the line in OverlapViews.swift.
        Exception(file: "LoreApp/Views/OverlapViews.swift", phrase: "only you",
                  literal: "Only you see its name",
                  reason: "Privacy reassurance about a private place, not a comparison with others."),
        Exception(file: "Packages/LoreCore/Sources/LoreCore/WhoCanSee.swift", phrase: "only you",
                  literal: "Only you can see this.",
                  reason: "Who can see your own Only me night (Noah, Dec 28), said to its owner. It keeps the "
                      + "night private; it doesn't leave anyone out."),
        Exception(file: "Packages/LoreCore/Sources/LoreCore/WhoCanSee.swift", phrase: "only you",
                  literal: "Only you can make a link to your night",
                  reason: "Settings > Who can see what: nobody else can make a link to your night."),
        Exception(file: "Packages/LoreCore/Sources/LoreCore/PeopleList.swift", phrase: "only you",
                  literal: "Only you see this",
                  reason: "Privacy reassurance on the People tab's \"Not on Lore yet\" names (typed or "
                      + "invited, never shown to anyone else), not a comparison with others."),
        // The week's rhythm (Dec 19 mockup, approved as written): the draft night is private to you.
        Exception(file: "Packages/LoreCore/Sources/LoreCore/WeekRhythm.swift", phrase: "only you",
                  literal: "only you can see it",
                  reason: "Privacy reassurance on a draft night made from a plan (nobody else sees it), not a "
                      + "comparison with others."),
        // The feed's band label over friends' older nights the viewer hasn't scrolled past yet.
        Exception(file: "Packages/LoreCore/Sources/LoreCore/WeekRhythm.swift", phrase: "you haven't",
                  literal: "you haven't seen these",
                  reason: "Labels friends' older nights not yet seen in the feed; it isn't about logging, days "
                      + "away or anything missed."),
        Exception(file: "Packages/LoreCore/Sources/LoreCore/AppClip.swift", phrase: "only you",
                  literal: "your take · only you can see it",
                  reason: "Privacy reassurance on the App Clip's \"Asked Noah.\" card: the asker's take stays "
                      + "private until the owner adds them (Noah's claim rule, Dec 19). Not a comparison."),
        Exception(file: "Packages/LoreCore/Sources/LoreCore/AppClip.swift", phrase: "only you",
                  literal: "Until then it's only yours.",
                  reason: "Privacy reassurance under \"Asked Noah.\" in the App Clip: nothing about the asker "
                      + "shows until the owner adds them. Not a comparison with others."),
        // Reservations (universe/reservations, not for 1.1, behind LaunchFlags.reservationImport): the line
        // under a confirmation number on the review page (docs/universe/reservations.md, section 11).
        Exception(file: "Packages/LoreCore/Sources/LoreCore/ReservationCopy.swift", phrase: "only you",
                  literal: "Only you see this.",
                  reason: "Privacy reassurance under a reservation's confirmation number, which stays on the "
                      + "booker's phone and is never shown to friends (decision D3). Not a comparison with others."),
        // "Only you see their number" (WhoWasTherePeople.swift) had an entry tagged pendingPR 205.
        // That line left the app on Dec 13 (91d528ff, one search on Who was there), so with #205
        // merged the entry matched nothing and would fail testAllowlistEntriesAreUsedAndExplained.
        // If the line comes back, add it again with the same reason: "Privacy reassurance about a
        // friend's phone number, not a comparison with others."
    ]

    // MARK: - Tests

    func testNoGuiltOrPressurePhrasesInAppCopy() {
        var violations: [String] = []
        for file in Self.copyFiles {
            for literal in file.literals {
                let text = Self.normalized(literal.text)
                for phrase in Self.bannedPhrases where text.contains(Self.normalized(phrase)) {
                    if Self.exception(for: file.path, phrase: phrase, text: text) != nil { continue }
                    violations.append("\(file.path):\(literal.line): \"\(phrase)\" in \"\(literal.text)\"")
                }
            }
        }
        XCTAssertTrue(violations.isEmpty,
                      "Copy that breaks docs/emotion-guardrails.md. Reword it, or add an allowlist entry "
                      + "with a reason if it's a justified exception:\n" + violations.joined(separator: "\n"))
    }

    func testAllowlistEntriesAreUsedAndExplained() {
        for entry in Self.allowlist {
            XCTAssertTrue(Self.bannedPhrases.contains(entry.phrase),
                          "\(entry.file): \"\(entry.phrase)\" isn't in bannedPhrases")
            XCTAssertGreaterThanOrEqual(entry.reason.trimmingCharacters(in: .whitespaces).count, 10,
                                        "\(entry.file): an exception needs a real reason")
            let used = Self.copyFiles.contains { file in
                file.path == entry.file && file.literals.contains {
                    Self.normalized($0.text).contains(Self.normalized(entry.phrase))
                        && Self.normalized($0.text).contains(Self.normalized(entry.literal))
                }
            }
            // An entry for an open PR matches nothing until that PR merges.
            if !used, entry.pendingPR != nil { continue }
            XCTAssertTrue(used, "\(entry.file): no literal with \"\(entry.literal)\" uses \"\(entry.phrase)\" any "
                          + "more. Remove the allowlist entry.")
        }
    }

    /// Profile: self-expression, not a popularity contest. No follower or following count on
    /// any profile view: no literal says "follower(s)", and no literal interpolates a follow count.
    func testProfileViewsShowNoFollowerCount() {
        let profileFiles = Self.copyFiles.filter {
            ($0.path.hasPrefix("LoreApp/Views/") || $0.path.hasPrefix("Packages/LoreCore/Sources/"))
                && ($0.path as NSString).lastPathComponent.contains("Profile")
        }
        let names = Set(profileFiles.map { ($0.path as NSString).lastPathComponent })
        XCTAssertTrue(names.isSuperset(of: ["ProfileView.swift", "FriendProfileView.swift"]),
                      "profile views not found: \(names.sorted())")
        var violations: [String] = []
        for file in profileFiles {
            for literal in file.literals {
                if literal.text.range(of: #"\bfollowers?\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
                    violations.append("\(file.path):\(literal.line): \"\(literal.text)\"")
                }
                for code in literal.interpolations
                where code.range(of: #"follow\w*count|count\w*follow|followers"#,
                                 options: [.regularExpression, .caseInsensitive]) != nil {
                    violations.append("\(file.path):\(literal.line): shows \\(\(code))")
                }
            }
        }
        XCTAssertTrue(violations.isEmpty, "Follower counts on a profile (docs/emotion-guardrails.md, Profile):\n"
                      + violations.joined(separator: "\n"))
    }

    /// #335 finding 63: private accounts are always on, so nothing in the app says they aren't
    /// ("Private accounts aren't switched on yet."). What they do or don't show up in is fine to say.
    func testNothingSaysPrivateAccountsAreOff() {
        let off = #"\bprivate accounts? (aren't|isn't|are not|is not|not) ((switched|turned) )?(on|available|supported|enabled|ready|live|here)\b"#
        for line in ["private accounts aren't switched on yet.", "private accounts aren't available yet.",
                     "private account isn't turned on."] {
            XCTAssertNotNil(line.range(of: off, options: .regularExpression), line)
        }
        XCTAssertNil("private accounts aren't listed.".range(of: off, options: .regularExpression))
        var violations: [String] = []
        for file in Self.copyFiles {
            for literal in file.literals
            where Self.normalized(literal.text).range(of: off, options: .regularExpression) != nil {
                violations.append("\(file.path):\(literal.line): \"\(literal.text)\"")
            }
        }
        XCTAssertTrue(violations.isEmpty, "Private accounts are always on:\n" + violations.joined(separator: "\n"))
    }

    /// Ben's Dec 14 call (docs/emotion-guardrails.md): the friend leaderboard and the "Top x% in
    /// NYC" rank are allowed. Streak copy is allowed on the profile, the reveal, the weekly recap
    /// and Year in Review (Ben, Dec 17 2026). The banned list must never block that copy, and
    /// the guardrail doc must keep saying so.
    func testLeaderboardRankAndStreakCopyIsAllowed() throws {
        let allowed = ["Friend leaderboard", "Top 12% in NYC", "You're in the top 5% of nights out in NYC",
                       "3-week streak", "Week streak", "Longest weekly streak", "Weeks in a row",
                       "Most nights in a month"]
        for line in allowed {
            let text = Self.normalized(line)
            for phrase in Self.bannedPhrases {
                XCTAssertFalse(text.contains(phrase), "\"\(line)\" is allowed copy but matches \"\(phrase)\"")
            }
        }
        let doc = try String(contentsOf: Self.repoRoot.appendingPathComponent("docs/emotion-guardrails.md"), encoding: .utf8)
        XCTAssertTrue(doc.contains("friend leaderboard"), "the guardrail doc must say the leaderboard stays")
        XCTAssertTrue(doc.contains("Top x% in NYC"), "the guardrail doc must mention the NYC percentile rank")
        XCTAssertTrue(doc.contains("New data type"), "the guardrail doc must require flagging new data types")
        XCTAssertFalse(doc.lowercased().contains("data farm"), "the data-farm rule was dropped on Dec 14")
        XCTAssertFalse(doc.lowercased().contains("no hidden data collection"), "the hidden-collection rule was dropped on Dec 14")
    }

    /// Words Lore's copy never uses, matched as whole words (case-insensitive): Noah's rules that
    /// "crew" is cringy (Dec 12; the badge is "Good company" since Dec 19), that mockups and copy
    /// never use "Priya" or "Tacos and a long walk" (Dec 13), and Ben's call that stickers are
    /// off-brand (Dec 19: Hall of Fame has the orb, reactions are faces and words).
    static let bannedWords: [String] = ["crew", "crews", "priya", "tacos and a long walk", "sticker", "stickers"]

    /// A literal that may contain a banned word because it isn't copy: (file, the exact literal, why).
    static let bannedWordExceptions: [(file: String, literal: String, reason: String)] = [
        ("Packages/LoreCore/Sources/LoreCore/Badges.swift", "crew",
         "The server's badge kind key (badge_tiers.kind), never shown: the badge reads \"Good company\"."),
    ]

    func testNoBannedWordsInAppCopy() {
        var violations: [String] = []
        for file in Self.copyFiles {
            for literal in file.literals {
                let text = Self.normalized(literal.text)
                for word in Self.bannedWords where Self.containsWord(word, in: text) {
                    if Self.bannedWordExceptions.contains(where: { $0.file == file.path && $0.literal == literal.text }) {
                        continue
                    }
                    violations.append("\(file.path):\(literal.line): \"\(word)\" in \"\(literal.text)\"")
                }
            }
        }
        XCTAssertTrue(violations.isEmpty, "Banned words in app copy:\n" + violations.joined(separator: "\n"))
    }

    func testBannedWordsMatchWholeWordsOnly() {
        XCTAssertTrue(Self.containsWord("crew", in: "tag your crew"))
        XCTAssertTrue(Self.containsWord("crew", in: "crew."))
        XCTAssertFalse(Self.containsWord("crew", in: "screwdriver"), "not inside another word")
        XCTAssertFalse(Self.containsWord("crew", in: "good company"))
        XCTAssertTrue(Self.containsWord("tacos and a long walk", in: "friday: tacos and a long walk"))
        // The rename: the badge is "Good company", and the old word is nowhere in its copy.
        XCTAssertFalse(Self.containsWord("crew", in: Self.normalized(BadgeKind.goodCompany.displayName)))
        for entry in Self.bannedWordExceptions {
            XCTAssertGreaterThanOrEqual(entry.reason.count, 10, "\(entry.file): an exception needs a reason")
            XCTAssertTrue(Self.literals(in: entry.file).contains { $0.text == entry.literal },
                          "\(entry.file): no literal \"\(entry.literal)\" any more. Remove the exception.")
        }
        // #362's checks, kept in Launch 1.1: any case, and the scanner hands the lint the literal itself.
        XCTAssertTrue(Self.containsWord("sticker", in: Self.normalized("Sticker")), "any case")
        let found = CopyLiteralScanner.literals(in: #"let a = "Add a Sticker""#)
        XCTAssertTrue(found.contains { Self.containsWord("sticker", in: Self.normalized($0.text)) })
    }

    static func containsWord(_ word: String, in text: String) -> Bool {
        let pattern = "(^|[^a-z0-9])" + NSRegularExpression.escapedPattern(for: word) + "($|[^a-z0-9])"
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The lint only means something if it reads the real copy.
    func testLintReadsTheAppCopy() {
        let paths = Set(Self.copyFiles.map(\.path))
        XCTAssertGreaterThan(paths.filter { $0.hasPrefix("LoreApp/") && $0.hasSuffix(".swift") }.count, 30)
        XCTAssertGreaterThan(paths.filter { $0.hasPrefix("Packages/LoreCore/Sources/") }.count, 10)
        XCTAssertTrue(paths.contains("supabase/functions/push-notify/lib.ts"))
        XCTAssertFalse(paths.contains { $0.hasSuffix("_test.ts") })
        XCTAssertTrue(Self.literals(in: "Packages/LoreCore/Sources/LoreCore/LastNightReminder.swift").contains { $0.text == "Out last night?" },
                      "the morning prompt's title wasn't found")
        XCTAssertTrue(Self.literals(in: "supabase/functions/push-notify/lib.ts")
                        .contains { $0.text.contains("tagged you in a night") },
                      "the tag push template wasn't found")
    }

    func testScannerReadsSwiftLiteralsAndSkipsComments() {
        let source = #"""
        // you haven't logged in a while (a comment: skipped)
        /* don't miss /* nested */ this either */
        let a = "Lose your streak"
        let b = "\(name) removed you from \(night.title)"
        let c = #"raw "quoted" \(notInterpolated) text"#
        let d = "Escaped \"quote\" and curly \u{2019} apostrophe"
        let e = """
            Line one
            Line two
            """
        let url = "https://example.com" // a URL isn't a comment
        """#
        let found = CopyLiteralScanner.literals(in: source)
        XCTAssertEqual(found.map(\.text), [
            "Lose your streak",
            "\u{FFFC} removed you from \u{FFFC}",
            #"raw "quoted" \(notInterpolated) text"#,
            "Escaped \"quote\" and curly \u{2019} apostrophe",
            "\n    Line one\n    Line two\n    ",
            "https://example.com",
        ])
        XCTAssertEqual(found[1].interpolations, ["name", "night.title"])
        XCTAssertEqual(found.map(\.line), [3, 4, 5, 6, 7, 11])
        XCTAssertEqual(Self.normalized(found[3].text), "escaped \"quote\" and curly ' apostrophe")
    }

    func testScannerFindsNestedLiteralsInsideInterpolation() {
        let found = CopyLiteralScanner.literals(in: #"Text("\(n == 1 ? "1 night" : "\(n) nights") out")"#)
        XCTAssertEqual(Set(found.map(\.text)), ["\u{FFFC} out", "1 night", "\u{FFFC} nights"])
    }

    func testScannerReadsTypeScriptTemplates() {
        let source = """
        // don't miss (a comment)
        const a = `${who(t)} tagged you in a night`;
        const b = 'single';
        const c = "double \\"escaped\\"";
        const d = `${x ? `nested ${y}` : "plain"} done`;
        """
        let found = CopyLiteralScanner.literals(in: source, typeScript: true)
        XCTAssertEqual(Set(found.map(\.text)), [
            "\u{FFFC} tagged you in a night", "single", "double \"escaped\"",
            "nested \u{FFFC}", "plain", "\u{FFFC} done",
        ])
    }

    // MARK: - Helpers

    struct CopyFile {
        let path: String
        let literals: [CopyLiteral]
    }

    /// Lowercased, with curly apostrophes as straight ones.
    static func normalized(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
    }

    static func exception(for path: String, phrase: String, text: String) -> Exception? {
        allowlist.first {
            $0.file == path && $0.phrase == phrase && text.contains(normalized($0.literal))
        }
    }

    /// The repo root: this file is Packages/LoreCore/Tests/LoreCoreTests/CopyLintTests.swift.
    static let repoRoot: URL = {
        var url = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }()

    static let copyFiles: [CopyFile] = {
        var paths = CopyLintTests.files(under: "LoreApp", extensions: ["swift", "strings", "xcstrings", "stringsdict"])
        paths += CopyLintTests.files(under: "LoreClip", extensions: ["swift", "strings", "xcstrings", "stringsdict"])
        paths += CopyLintTests.files(under: "LoreShare", extensions: ["swift", "strings", "xcstrings", "stringsdict"])
        paths += CopyLintTests.files(under: "LoreWidget", extensions: ["swift", "strings", "xcstrings", "stringsdict"])
        paths += CopyLintTests.files(under: "Packages/LoreCore/Sources", extensions: ["swift"])
        paths += CopyLintTests.files(under: "supabase/functions/push-notify", extensions: ["ts"])
            .filter { !$0.hasSuffix("_test.ts") }
        return paths.map { CopyFile(path: $0, literals: CopyLintTests.literals(in: $0)) }
    }()

    static func files(under folder: String, extensions: Set<String>) -> [String] {
        let base = repoRoot.appendingPathComponent(folder)
        guard let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else { return [] }
        let root = repoRoot.path.hasSuffix("/") ? repoRoot.path : repoRoot.path + "/"
        var out: [String] = []
        for case let url as URL in walker where extensions.contains(url.pathExtension) {
            let path = url.resolvingSymlinksInPath().path
            out.append(path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path)
        }
        return out.sorted()
    }

    /// The literals of one file. Swift and TypeScript are scanned; a Localizable file is read
    /// line by line (every line of it is copy or its key).
    static func literals(in path: String) -> [CopyLiteral] {
        let url = repoRoot.appendingPathComponent(path)
        guard let source = try? String(contentsOf: url, encoding: .utf8) else {
            XCTFail("couldn't read \(path)")
            return []
        }
        switch url.pathExtension {
        case "swift": return CopyLiteralScanner.literals(in: source)
        case "ts": return CopyLiteralScanner.literals(in: source, typeScript: true)
        default:
            return source.components(separatedBy: "\n").enumerated().map {
                CopyLiteral(line: $0.offset + 1, text: $0.element, interpolations: [])
            }
        }
    }
}

/// One string literal: where it starts, its text with each interpolation as U+FFFC (so a phrase
/// never matches across one), and the code of each interpolation.
struct CopyLiteral: Equatable {
    let line: Int
    let text: String
    let interpolations: [String]
}

/// Pulls the string literals out of Swift or TypeScript source and skips comments. Handles
/// Swift's multi-line and raw (`#"…"#`) strings and `\(…)` interpolation (literals inside it
/// are found too), and TypeScript's quotes and `${…}` templates. Not a full parser: enough
/// for the app's copy, which `testLintReadsTheAppCopy` checks.
struct CopyLiteralScanner {
    static let hole: Unicode.Scalar = "\u{FFFC}"

    private let s: [Unicode.Scalar]
    private let typeScript: Bool
    private var i = 0
    private var line = 1
    private var found: [CopyLiteral] = []

    static func literals(in source: String, typeScript: Bool = false) -> [CopyLiteral] {
        var scanner = CopyLiteralScanner(s: Array(source.unicodeScalars), typeScript: typeScript)
        scanner.scanCode(opener: nil, closer: nil)
        return scanner.found
    }

    private init(s: [Unicode.Scalar], typeScript: Bool) {
        self.s = s
        self.typeScript = typeScript
    }

    private func at(_ k: Int) -> Unicode.Scalar? { k < s.count ? s[k] : nil }

    private func hashesFollow(_ k: Int, _ hashes: Int) -> Bool {
        (0..<hashes).allSatisfy { at(k + $0) == "#" }
    }

    private static func string(_ scalars: ArraySlice<Unicode.Scalar>) -> String {
        String(String.UnicodeScalarView(scalars))
    }

    /// Code, until the `closer` that matches nothing opened here (the end of an interpolation),
    /// or the end of the source.
    private mutating func scanCode(opener: Unicode.Scalar?, closer: Unicode.Scalar?) {
        var depth = 0
        while i < s.count {
            let c = s[i]
            if c == "\n" { line += 1; i += 1; continue }
            if c == "/" && at(i + 1) == "/" {
                while i < s.count && s[i] != "\n" { i += 1 }
                continue
            }
            if c == "/" && at(i + 1) == "*" { skipBlockComment(); continue }
            if typeScript {
                if c == "\"" || c == "'" || c == "`" { scanTypeScriptString(quote: c); continue }
            } else if c == "#" || c == "\"" {
                var j = i
                var hashes = 0
                while j < s.count && s[j] == "#" { hashes += 1; j += 1 }
                if at(j) == "\"" {
                    i = j
                    scanSwiftString(hashes: hashes)
                } else {
                    i = max(j, i + 1)
                }
                continue
            }
            if let closer {
                if c == opener {
                    depth += 1
                } else if c == closer {
                    if depth == 0 { i += 1; return }
                    depth -= 1
                }
            }
            i += 1
        }
    }

    private mutating func skipBlockComment() {
        var depth = 0
        while i < s.count {
            if s[i] == "/" && at(i + 1) == "*" { depth += 1; i += 2; continue }
            if s[i] == "*" && at(i + 1) == "/" {
                depth -= 1
                i += 2
                if depth == 0 { return }
                continue
            }
            if s[i] == "\n" { line += 1 }
            i += 1
        }
    }

    /// A Swift string starting at `s[i]` (its first `"`), with `hashes` `#`s before it.
    private mutating func scanSwiftString(hashes: Int) {
        let startLine = line
        let multiLine = at(i + 1) == "\"" && at(i + 2) == "\""
        i += multiLine ? 3 : 1
        var text = String.UnicodeScalarView()
        var interpolations: [String] = []
        while i < s.count {
            let c = s[i]
            if multiLine {
                if c == "\"" && at(i + 1) == "\"" && at(i + 2) == "\"" && hashesFollow(i + 3, hashes) {
                    i += 3 + hashes
                    break
                }
            } else {
                if c == "\"" && hashesFollow(i + 1, hashes) {
                    i += 1 + hashes
                    break
                }
                if c == "\n" { break }
            }
            if c == "\\" && hashesFollow(i + 1, hashes), let e = at(i + 1 + hashes) {
                let k = i + 1 + hashes
                if e == "(" {
                    i = k + 1
                    let start = i
                    scanCode(opener: "(", closer: ")")
                    interpolations.append(Self.string(s[start..<max(start, i - 1)]))
                    text.append(Self.hole)
                    continue
                }
                if e == "u", at(k + 1) == "{", let end = ((k + 2)..<s.count).first(where: { s[$0] == "}" }) {
                    if let value = UInt32(Self.string(s[(k + 2)..<end]), radix: 16),
                       let scalar = Unicode.Scalar(value) {
                        text.append(scalar)
                    }
                    i = end + 1
                    continue
                }
                switch e {
                case "n": text.append("\n")
                case "t": text.append("\t")
                case "\n": line += 1
                default: text.append(e)
                }
                i = k + 1
                continue
            }
            if c == "\n" { line += 1 }
            text.append(c)
            i += 1
        }
        found.append(CopyLiteral(line: startLine, text: String(text), interpolations: interpolations))
    }

    /// A TypeScript string or template starting at `s[i]` (its opening `quote`).
    private mutating func scanTypeScriptString(quote: Unicode.Scalar) {
        let startLine = line
        i += 1
        var text = String.UnicodeScalarView()
        var interpolations: [String] = []
        while i < s.count {
            let c = s[i]
            if c == quote { i += 1; break }
            if c == "\n" && quote != "`" { break }
            if c == "\\", let e = at(i + 1) {
                if e == "\n" { line += 1 }
                text.append(e == "n" ? "\n" : e)
                i += 2
                continue
            }
            if quote == "`" && c == "$" && at(i + 1) == "{" {
                i += 2
                let start = i
                scanCode(opener: "{", closer: "}")
                interpolations.append(Self.string(s[start..<max(start, i - 1)]))
                text.append(Self.hole)
                continue
            }
            if c == "\n" { line += 1 }
            text.append(c)
            i += 1
        }
        found.append(CopyLiteral(line: startLine, text: String(text), interpolations: interpolations))
    }
}
