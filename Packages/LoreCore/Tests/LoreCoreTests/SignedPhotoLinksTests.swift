import XCTest
@testable import LoreCore

/// What a screen does with its photos after signing their links again.
final class SignedPhotoLinksTests: XCTestCase {
    private let base = "https://project.supabase.co"
    private func link(_ file: String, _ token: String) -> String {
        "\(base)/storage/v1/object/sign/night-photos/u/n/\(file)?token=\(token)"
    }

    func testANewLinkReplacesTheOldAndARefusedPhotoComesOff() {
        let a = link("a.jpg", "old"), b = link("b.jpg", "old")
        let links = SignedPhotoLinks(asked: [a, b], fresh: [a: link("a.jpg", "new")], base: base)
        XCTAssertEqual(links.link(for: a), link("a.jpg", "new"))
        XCTAssertNil(links.link(for: b))
        XCTAssertEqual(links.links(for: [b, a]), [link("a.jpg", "new")])
    }

    func testALinkNobodyAskedAboutStays() {
        let late = link("late.jpg", "old")
        XCTAssertEqual(SignedPhotoLinks(asked: [], fresh: [:], base: base).link(for: late), late)
        XCTAssertEqual(SignedPhotoLinks().links(for: [late]), [late])
    }

    func testAPhotoOnThePhoneIsNeverRefused() {
        let local = "file:///tmp/a.jpg"
        let links = SignedPhotoLinks(asked: [local], fresh: [:], base: base)
        XCTAssertTrue(links.refused.isEmpty)
        XCTAssertEqual(links.link(for: local), local)
    }

    /// The bucket's public link, from a sign call that failed earlier, is refused like a signed one.
    func testARefusedPublicLinkComesOffToo() {
        let open = "\(base)/storage/v1/object/public/night-photos/u/n/a.jpg"
        XCTAssertNil(SignedPhotoLinks(asked: [open], fresh: [:], base: base).link(for: open))
    }
}
