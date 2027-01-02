import XCTest
@testable import LoreCore

/// The cases `WeekRhythmTests` has for `PlanLink`, for a crawl's link.
final class CrawlLinkTests: XCTestCase {

    private static let token = "0123456789abcdef0123456789abcdef"
    private static let crawlPage = "https://loreapplication.github.io/Lore/crawl.html"
    private static let planPage = "https://loreapplication.github.io/Lore/plan.html"

    private func crawlToken(_ s: String, file: StaticString = #filePath, line: UInt = #line) throws -> String? {
        CrawlLink.parse(try XCTUnwrap(URL(string: s), s, file: file, line: line))?.token
    }

    func testTheCrawlPageAndTheAppSchemeAreBothCrawlLinks() throws {
        let t = Self.token
        for s in ["\(Self.crawlPage)?t=\(t)",
                  "https://loreapplication.github.io/Lore/crawl?t=\(t)",
                  "https://loreapplication.github.io/Lore/crawl/?t=\(t)",
                  "HTTPS://LoreApplication.github.io/Lore/crawl.html?t=\(t)",
                  "\(Self.crawlPage)?utm=x&T=\(t)&t=second#top",
                  "lore://crawl?t=\(t)", "lore://crawl/?t=\(t)", "LORE://CRAWL?t=\(t)"] {
            XCTAssertEqual(try crawlToken(s), t, s)
        }
    }

    func testACrawlTokenIsTrimmedAndLowercased() throws {
        let t = Self.token
        XCTAssertEqual(try crawlToken("\(Self.crawlPage)?t=\(t.uppercased())"), t)
        XCTAssertEqual(try crawlToken("lore://crawl?t=%20\(t.uppercased())%0A"), t)
        XCTAssertEqual(CrawlLink(token: " \(t.uppercased())\n"), CrawlLink(token: t))
    }

    func testACrawlLinkNeedsAWholeToken() throws {
        let bad = ["", String(Self.token.dropLast()), Self.token + "0", "g" + Self.token.dropFirst(),
                   "01234567-89ab-cdef-0123-456789abcdef"]
        for t in bad {
            XCTAssertNil(CrawlLink(token: t), t)
            XCTAssertNil(try crawlToken("\(Self.crawlPage)?t=\(t)"), t)
            XCTAssertNil(try crawlToken("lore://crawl?t=\(t)"), t)
        }
        XCTAssertNil(try crawlToken(Self.crawlPage))
        XCTAssertNil(try crawlToken("\(Self.crawlPage)?t"))
        XCTAssertNil(try crawlToken("\(Self.crawlPage)?code=\(Self.token)"))
    }

    func testOnlyLoresOwnCrawlPageIsACrawlLink() throws {
        let q = "?t=\(Self.token)"
        for s in ["https://example.com/Lore/crawl.html", "https://loreapplication.github.io.example.com/Lore/crawl.html",
                  "https://loreapplication.github.io/Lore/invite.html", "https://loreapplication.github.io/crawl.html",
                  "https://loreapplication.github.io/Lore/crawl.html/more", "https://loreapplication.github.io/lore/crawl.html",
                  "http://loreapplication.github.io/Lore/crawl.html", "ftp://loreapplication.github.io/Lore/crawl.html",
                  "https://loreapplication.github.io:443/Lore/crawl.html", "https://me@loreapplication.github.io/Lore/crawl.html",
                  "https://me:pw@loreapplication.github.io/Lore/crawl.html",
                  "lore://invite", "lore://crawl/more", "lore://crawl:80", "lore://me@crawl",
                  "lore://loreapplication.github.io/Lore/crawl.html", "https://crawl"] {
            XCTAssertNil(try crawlToken(s + q), s)
        }
        // And a crawl link is never read as an invite.
        XCTAssertNil(InviteLink.parse(try XCTUnwrap(URL(string: Self.crawlPage + q))))
    }

    func testACrawlLinkCutShortIsStillACrawlLink() throws {
        for s in [Self.crawlPage, "\(Self.crawlPage)?t=0123", "lore://crawl", "lore://crawl?t="] {
            let url = try XCTUnwrap(URL(string: s))
            XCTAssertTrue(CrawlLink.isCrawlLink(url), s)
            XCTAssertNil(CrawlLink.parse(url), s)
        }
        XCTAssertFalse(CrawlLink.isCrawlLink(try XCTUnwrap(URL(string: "lore://invite/ABC123"))))
        XCTAssertFalse(CrawlLink.isCrawlLink(try XCTUnwrap(URL(string: "https://example.com/Lore/crawl.html"))))
    }

    func testAPlanLinkIsNotACrawlLinkAndTheOtherWayRound() throws {
        let q = "?t=\(Self.token)"
        for s in [Self.planPage + q, "https://loreapplication.github.io/Lore/plan\(q)", "lore://plan\(q)"] {
            let url = try XCTUnwrap(URL(string: s))
            XCTAssertNotNil(PlanLink.parse(url), s)
            XCTAssertFalse(CrawlLink.isCrawlLink(url), s)
            XCTAssertNil(CrawlLink.parse(url), s)
        }
        for s in [Self.crawlPage + q, "https://loreapplication.github.io/Lore/crawl\(q)", "lore://crawl\(q)"] {
            let url = try XCTUnwrap(URL(string: s))
            XCTAssertNotNil(CrawlLink.parse(url), s)
            XCTAssertFalse(PlanLink.isPlanLink(url), s)
            XCTAssertNil(PlanLink.parse(url), s)
        }
    }

    func testTheCrawlsWebAddressCarriesOnlyTheToken() throws {
        let link = try XCTUnwrap(CrawlLink.parse(try XCTUnwrap(URL(string: "lore://crawl?t=\(Self.token.uppercased())&title=x"))))
        XCTAssertEqual(link.urlString, "\(Self.crawlPage)?t=\(Self.token)")
        XCTAssertEqual(link.webURL.absoluteString, link.urlString)
        XCTAssertEqual(CrawlLink.parse(link.webURL), link)
        XCTAssertEqual(link.appURL.absoluteString, "lore://crawl?t=\(Self.token)")
        XCTAssertEqual(CrawlLink.parse(link.appURL), link)
    }

    func testAnIdWithoutItsDashesIsAToken() {
        XCTAssertEqual(CrawlLink.token(fromId: "0DE00000-0000-4000-8000-00000000002A"), "0de0000000004000800000000000002a")
        XCTAssertNil(CrawlLink.token(fromId: "not an id"))
        XCTAssertNil(CrawlLink.token(fromId: "0de00000-0000-4000-8000"))
    }
}
