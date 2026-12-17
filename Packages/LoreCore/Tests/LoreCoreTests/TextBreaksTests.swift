import XCTest
@testable import LoreCore

/// `TextBreaks.wrappable` marks where a username or email may wrap (zero-width spaces), so
/// at large text sizes it breaks at "_", ".", "@" instead of being hyphenated mid-word.
final class TextBreaksTests: XCTestCase {

    private let z = "\u{200B}"

    func testUsernameBreaksAfterUnderscore() {
        XCTAssertEqual(TextBreaks.wrappable("@alexandra_montgomery"), "@alexandra_\(z)montgomery")
        XCTAssertEqual(TextBreaks.wrappable("maya_fernandez_okonkwo"),
                       "maya_\(z)fernandez_\(z)okonkwo")
    }

    func testEmailBreaksAfterAtAndDots() {
        XCTAssertEqual(TextBreaks.wrappable("maya.fernandez@example.com"),
                       "maya.\(z)fernandez@\(z)example.\(z)com")
    }

    func testNamePartsAreWordsSplitAfterHyphens() {
        XCTAssertEqual(TextBreaks.nameParts("Alexandra Montgomery-Whitfield"),
                       ["Alexandra", "Montgomery-", "Whitfield"])
        XCTAssertEqual(TextBreaks.nameParts("  Maya  "), ["Maya"])
        XCTAssertEqual(TextBreaks.nameParts("Sam -"), ["Sam", "-"])
        XCTAssertEqual(TextBreaks.nameParts(" "), [])
    }

    func testLeadingAndTrailingSeparatorsDontBreak() {
        // "@" alone on a line would read as a stray symbol.
        XCTAssertEqual(TextBreaks.wrappable("@sam"), "@sam")
        XCTAssertEqual(TextBreaks.wrappable("sam_"), "sam_")
        XCTAssertEqual(TextBreaks.wrappable("_sam"), "_sam")
    }

    func testRunOfSeparatorsBreaksOnceAfterTheLast() {
        XCTAssertEqual(TextBreaks.wrappable("a__b"), "a__\(z)b")
        XCTAssertEqual(TextBreaks.wrappable("first.last@x.io"), "first.\(z)last@\(z)x.\(z)io")
    }

    func testShortTextAndSentencesAreUnchanged() {
        XCTAssertEqual(TextBreaks.wrappable(""), "")
        XCTAssertEqual(TextBreaks.wrappable("@riley · 2d"), "@riley · 2d")
        XCTAssertEqual(TextBreaks.wrappable("jordan"), "jordan")
        // A run of exactly `longRun` characters stays whole.
        XCTAssertEqual(TextBreaks.wrappable("montgomery"), "montgomery")
    }

    func testLongRunWithoutSeparatorsMayBreakAnywhere() {
        let name = "supercalifragilistic"
        let out = TextBreaks.wrappable(name)
        XCTAssertEqual(out, name.map(String.init).joined(separator: z))
        XCTAssertFalse(out.hasPrefix(z))
        XCTAssertFalse(out.hasSuffix(z))
    }

    func testOnlyZeroWidthSpacesAreAddedNeverAHyphen() {
        let samples = ["@alexandra_montgomery", "maya.fernandez@example.com", "a-b_c.d@e+f",
                       "@maya_with_a_really_long_username_here", "Jordan Reyes-Castillo", "ñandú_ü.é",
                       "👋🏽_emoji.handle"]
        for s in samples {
            let out = TextBreaks.wrappable(s)
            XCTAssertEqual(TextBreaks.plain(out), s, s)
            XCTAssertEqual(out.filter { $0 == "-" }.count, s.filter { $0 == "-" }.count, s)
        }
    }

    func testWrappingTwiceAddsNothing() {
        let once = TextBreaks.wrappable("maya.fernandez@example.com")
        XCTAssertEqual(TextBreaks.wrappable(once), once)
    }

    // MARK: Contrast

    func testContrastEndpoints() {
        XCTAssertEqual(Contrast.ratio(hex: 0x000000, 0xFFFFFF), 21, accuracy: 0.01)
        XCTAssertEqual(Contrast.ratio(hex: 0xFFFFFF, 0x000000), 21, accuracy: 0.01)
        XCTAssertEqual(Contrast.ratio(hex: 0x6F675F, 0x6F675F), 1, accuracy: 0.0001)
    }

    func testContrastMatchesStyleGuideFigures() {
        // docs/style-guide.md: text on background about 18.0:1 (light), textSecondary on
        // background about 5.5:1 (light), now that the light page is white.
        XCTAssertEqual(Contrast.ratio(hex: 0x1A1614, 0xFFFFFF), 18.0, accuracy: 0.1)
        XCTAssertEqual(Contrast.ratio(hex: 0x6F675F, 0xFFFFFF), 5.5, accuracy: 0.1)
    }
}
