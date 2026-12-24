import XCTest
@testable import LoreCore

/// App Review 1.2: what people write to each other goes through a filter before it's posted.
final class PostFilterTests: XCTestCase {

    /// Kept in ROT13 here too.
    private func word(_ s: String) -> String { PostFilter.rot13(s) }

    func testSlursAreTurnedAwayHoweverTheyAreSpelled() {
        for text in [word("snttbg"), "what a \(word("ergneq").uppercased())!", "\(word("puvax"))s",
                     "sam_\(word("fcvp"))_nyc", "f4gg0t", "k1ke", "just kill yourself", "Kill  Yourself."] {
            XCTAssertFalse(PostFilter.allows(text), text)
        }
        XCTAssertFalse(PostFilter.allows("Sam", nil, word("xvxr")), "any of them")
    }

    /// Swearing, places and names that contain one, and ordinary comments all go through.
    func testOrdinaryWordsGoThrough() {
        for text in ["", "That ferry.", "holy shit what a night", "Bar Pisellino was the right call",
                     "spicy margs at Employees Only", "Snigger all you like", "Pakistani food after Smalls", "Fagan's, 11 PM",
                     "you killed yourself laughing", "10/10, would go again", "@sam bring $20", "Señor Chang's"] {
            XCTAssertTrue(PostFilter.allows(text), text)
        }
        XCTAssertTrue(PostFilter.allows(nil, nil))
    }
}
