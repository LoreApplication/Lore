import XCTest
@testable import LoreCore

/// A new night has no default name: blank or whitespace can't be saved, and nothing
/// builds "Noah's Friday night" for it.
final class NightNameTests: XCTestCase {
    func testABlankOrWhitespaceNameCannotBeSaved() {
        for blank in ["", " ", "   ", "\n", " \n\t ", "\u{00A0}"] {
            XCTAssertFalse(NightName.isNamed(blank), "saved blank: \(blank.debugDescription)")
            XCTAssertEqual(NightName.saved(blank), "")
        }
    }

    func testATypedNameIsKeptTrimmed() {
        XCTAssertTrue(NightName.isNamed("  Smalls  "))
        XCTAssertEqual(NightName.saved("  Smalls  "), "Smalls")
        XCTAssertEqual(NightName.saved("Two\nbars"), "Two bars")
        XCTAssertTrue(NightName.isNamed("Noah's Friday night"), "an existing generated name stays as stored")
    }

    func testThePromptAndPlaceholderAreHintsNotADefaultName() {
        XCTAssertEqual(NightName.prompt, "Give this night a name")
        XCTAssertEqual(NightName.placeholder, "Type a name")
        XCTAssertFalse(NightName.prompt.contains("'s "), "the prompt is not a generated night name")
        XCTAssertFalse(NightName.placeholder.contains("'s "), "the placeholder is not a generated night name")
    }

    func testNameChipsDoNotInventADefaultNightName() {
        let chips = NightNameChips.suggestions(autoName: "", date: "2026-12-19",
                                               areas: ["West Village"], categories: [.drinks, .drinks])
        XCTAssertFalse(chips.contains(where: { $0.contains("'s ") && $0.hasSuffix(" night") }),
                       "chips: \(chips)")
        XCTAssertFalse(chips.contains(""), "an empty auto name is left out")
        XCTAssertEqual(chips.first, "WV Holiday Bar Crawl")
    }
}
