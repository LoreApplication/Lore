import XCTest
@testable import LoreCore

/// The partner bar's page (docs/web/universe/reservations/partner.html) is a mock: made-up requests in
/// the page, and no way to reach anything. Its own test is `partner.test.mjs`, which needs Node. Node
/// isn't on every machine that works on this branch, so the guarantees that matter are here too, where
/// they always run: the page can't reach a network, and its words are `ReservationCopy`'s.
final class ReservationPartnerPageTests: XCTestCase {
    private static let path = "docs/web/universe/reservations/partner.html"

    private func page(file: StaticString = #filePath, line: UInt = #line) throws -> String {
        do {
            return try String(contentsOf: CopyLintTests.repoRoot.appendingPathComponent(Self.path), encoding: .utf8)
        } catch {
            XCTFail("couldn't read \(Self.path)", file: file, line: line)
            throw error
        }
    }

    /// The page's one script.
    private func script() throws -> String {
        let page = try page()
        let start = try XCTUnwrap(page.range(of: "<script>")), end = try XCTUnwrap(page.range(of: "</script>"))
        return String(page[start.upperBound..<end.lowerBound])
    }

    func testThePageCantReachANetwork() throws {
        let page = try page()
        XCTAssertGreaterThan(page.count, 2_000, "the page wasn't found")
        for word in ["fetch(", "XMLHttpRequest", "supabase", "http://", "https://"] {
            XCTAssertNil(page.range(of: word, options: .caseInsensitive), "\(Self.path) has \(word)")
        }
        // The other ways out of a page, and the ways to keep something.
        for word in ["WebSocket", "EventSource", "sendBeacon", "import(", "@import", "url(", "localStorage", "sessionStorage",
                     "indexedDB", "document.cookie", "navigator.", "service_role"] {
            XCTAssertNil(page.range(of: word, options: .caseInsensitive), "\(Self.path) has \(word)")
        }
        // One script, written in the page. No other file is loaded, and nothing leads anywhere.
        XCTAssertEqual(page.components(separatedBy: "<script").count - 1, 1)
        XCTAssertTrue(page.contains("<script>"), "a script with no attributes: no src")
        XCTAssertNil(page.range(of: #"<(iframe|img|link|form|a|video|audio|object|embed)\b"#, options: .regularExpression))
        XCTAssertNil(page.range(of: #"\b(src|href|action)\s*="#, options: .regularExpression))
        XCTAssertTrue(page.contains(#"name="robots" content="noindex""#))
    }

    func testNothingAGuestWroteIsWrittenAsMarkup() throws {
        let page = try page()
        for word in ["innerHTML", "outerHTML", "insertAdjacentHTML", "document.write", "eval(", "new Function"] {
            XCTAssertFalse(page.contains(word), word)
        }
        XCTAssertTrue(try script().contains("textContent"))
    }

    func testItsWordsAreReservationCopys() throws {
        let page = try page(), script = try script()
        func literal(_ text: String) -> String { "\"\(text)\"" }
        // Each status, in the bar's words, keyed by the state's own name.
        for status in ReservationRequestStatus.allCases {
            XCTAssertTrue(script.contains("\(status.rawValue): \(literal(ReservationCopy.deskStatus(status)))"),
                          "\(status): the page doesn't say \(ReservationCopy.deskStatus(status))")
        }
        // The bar's four answers.
        for (key, word) in [("confirm", ReservationCopy.deskConfirm), ("offer", ReservationCopy.deskOffer),
                            ("cantDo", ReservationCopy.deskCantDo), ("cancel", ReservationCopy.deskCancel),
                            ("title", ReservationCopy.deskTitle), ("sees", ReservationCopy.deskSees),
                            ("mock", ReservationCopy.deskMock), ("empty", ReservationCopy.deskEmpty)] {
            XCTAssertTrue(script.contains("\(key): \(literal(word))"), "\(key): the page doesn't say \(word)")
        }
        // What the page says before its script runs is the same.
        for word in [ReservationCopy.deskTitle, ReservationCopy.deskSees, ReservationCopy.deskMock, ReservationCopy.deskEmpty] {
            XCTAssertTrue(page.contains(">\(word)</"), word)
        }
        XCTAssertTrue(page.contains("<title>\(ReservationCopy.deskTitle)</title>"))
        XCTAssertTrue(script.contains(literal(ReservationCopy.table(for: 6).replacingOccurrences(of: "6", with: ""))),
                      "\"Table for \", as the app says it")
        // No status the app doesn't have.
        let statuses = String(script[try XCTUnwrap(script.range(of: #"status: \{[^}]*\}"#, options: .regularExpression))])
        XCTAssertEqual(statuses.components(separatedBy: ": \"").count - 1, ReservationRequestStatus.allCases.count)
    }

    /// Decision D2: the made-up rows have what `PartnerDeskRow` has, and nothing else.
    func testEveryMadeUpRowHasOnlyWhatABarIsHanded() throws {
        let script = try script()
        let fields = PartnerDeskRowTests.allowed
        let listed = String(script[try XCTUnwrap(script.range(of: #"var FIELDS = \[[^\]]*\]"#, options: .regularExpression))])
        for field in fields { XCTAssertTrue(listed.contains("\"\(field)\""), field) }
        XCTAssertEqual(listed.components(separatedBy: "\"").count - 1, fields.count * 2)

        let rows = script.components(separatedBy: "\n").filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("{ id: \"mock-") }
        XCTAssertGreaterThanOrEqual(rows.count, 5)
        let key = try NSRegularExpression(pattern: #"[{,] (\w+): "#)
        for row in rows {
            let found = key.matches(in: row, range: NSRange(row.startIndex..., in: row)).compactMap { match in
                Range(match.range(at: 1), in: row).map { String(row[$0]) }
            }
            XCTAssertEqual(Set(found), fields, row)
            XCTAssertEqual(found.count, fields.count, row)
        }
        // Every state a request can be in is one the page knows what a bar may do from.
        for status in ReservationRequestStatus.allCases {
            XCTAssertNotNil(script.range(of: #"\b\#(status.rawValue): \["#, options: .regularExpression), "\(status)")
        }
        // The bar's column of section 12's table, as the rules have it.
        XCTAssertTrue(script.contains(#"requested: ["confirm", "offer", "cantDo"]"#))
        XCTAssertTrue(script.contains(#"alternateOffered: ["offer", "cantDo"]"#))
        XCTAssertTrue(script.contains(#"confirmed: ["cancel"]"#))
        XCTAssertTrue(script.contains("cantDo: [], withdrawn: [], cancelledByVenue: [], expired: []"))
    }

    func testTheTestBesideItIsThere() throws {
        let test = try String(contentsOf: CopyLintTests.repoRoot.appendingPathComponent("docs/web/universe/reservations/partner.test.mjs"),
                              encoding: .utf8)
        XCTAssertTrue(test.contains("./partner.html"))
        XCTAssertTrue(test.contains("node:test"))
    }
}
