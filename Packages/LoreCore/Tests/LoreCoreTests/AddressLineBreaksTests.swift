import XCTest
@testable import LoreCore

/// Regression tests for preview round 11 (login-error-wrong-password-xl): at accessibility sizes
/// the email field wrapped at whatever character filled the line, "maya.f@email.co" / "m",
/// leaving one letter alone. Lines now end after "@" or "." (and "_" or "-" in the username),
/// and never leave a single character on a line. Widths here are monospaced: `columns`
/// characters fit on a line.
final class AddressLineBreaksTests: XCTestCase {

    private func lines(_ text: String, columns: Int) -> [String] {
        let chars = Array(text)
        return AddressLineBreaks.lines(chars, fits: { $0.count <= columns }).map { String(chars[$0]) }
    }

    func testEmailBreaksAfterTheAt() {
        // Round 11: 15 columns held "maya.f@email.co" and left "m" alone.
        XCTAssertEqual(lines("maya.f@email.com", columns: 15), ["maya.f@", "email.com"])
        XCTAssertEqual(lines("maya.f@email.com", columns: 12), ["maya.f@", "email.com"])
        XCTAssertEqual(lines("dana@example.com", columns: 15), ["dana@", "example.com"])
    }

    func testTheAtWinsOverAGreedierDot() {
        // "maya.f@email." fits 13 columns, but "maya.f@" / "email.com" reads as an address.
        XCTAssertEqual(lines("maya.f@email.com", columns: 13), ["maya.f@", "email.com"])
    }

    func testFitsOnOneLine() {
        XCTAssertEqual(lines("maya.f@email.com", columns: 16), ["maya.f@email.com"])
        XCTAssertEqual(lines("maya_f", columns: 20), ["maya_f"])
        XCTAssertEqual(lines("", columns: 10), [])
    }

    func testDotsAndUsernamePunctuationBreakBeforeTheAt() {
        XCTAssertEqual(lines("maya.fernandez-whitaker@longcompanyname.com", columns: 15),
                       ["maya.fernandez-", "whitaker@", "longcompanyname", ".com"])
        XCTAssertEqual(lines("maya_fernandez", columns: 8), ["maya_", "fernand", "ez"])
    }

    /// "-" and "_" are break points only in the username: a domain's hyphen stays put.
    func testHyphenInTheDomainIsNotABreak() {
        XCTAssertEqual(lines("a@my-domain.com", columns: 6), ["a@", "my-dom", "ain.", "com"])
    }

    /// A piece wider than the line breaks between characters, inside that piece only.
    func testLongPieceFallsBackToCharacters() {
        XCTAssertEqual(lines("maya.f@longcompanyname.com", columns: 10), ["maya.f@", "longcompan", "yname.com"])
    }

    func testNoSingleCharacterLine() {
        XCTAssertEqual(lines("abcdefghijk", columns: 10), ["abcdefghi", "jk"])
        for text in ["maya.f@email.com", "dana@example.com", "maya.fernandez-whitaker@longcompanyname.com",
                     "abcdefghijk", "a@b.co", "maya_f", "(555) 555-5555", "x.y@z.com"] {
            for columns in 4...20 {
                let got = lines(text, columns: columns)
                XCTAssertFalse(got.contains { $0.count == 1 }, "\(text) at \(columns): \(got)")
            }
        }
    }

    /// Trailing spaces hang past the line's end, so "maya.f@email.com " wraps like the address.
    func testTrailingSpaceHangs() {
        XCTAssertEqual(lines("maya.f@email.com ", columns: 15), ["maya.f@", "email.com "])
        XCTAssertEqual(lines("maya.f@email.com ", columns: 16), ["maya.f@email.com "])
    }

    /// Only line ends are chosen: the lines joined are the value, with nothing added.
    func testNothingIsAdded() {
        for text in ["maya.f@email.com", "dana@example.com", "maya.fernandez-whitaker@longcompanyname.com",
                     "(555) 555-5555", "maya_f", "maya.f@email.com "] {
            for columns in 3...20 {
                let got = lines(text, columns: columns)
                XCTAssertEqual(got.joined(), text)
                XCTAssertFalse(got.joined().contains("-") && !text.contains("-"))
            }
        }
    }
}
