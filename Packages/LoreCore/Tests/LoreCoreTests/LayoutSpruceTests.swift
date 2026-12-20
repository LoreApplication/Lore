import XCTest
@testable import LoreCore

/// The layout spruce-ups (LayoutSpruce.swift): big lowercase titles, near edge-to-edge night
/// cards and the night page's "the details".
final class LayoutSpruceTests: XCTestCase {
    private let en = Locale(identifier: "en_US")

    // MARK: Big titles

    func testTitlesAreLowercase() {
        XCTAssertEqual(SpruceTitle.text("Lists"), "lists")
        XCTAssertEqual(SpruceTitle.text("Activity"), "activity")
        XCTAssertEqual(SpruceTitle.text("lists"), "lists")
        // Not the Turkish dotless i, whatever the phone's language.
        XCTAssertEqual(SpruceTitle.text("LISTS"), "lists")
    }

    func testTitleSizeFollowsDynamicTypeUpToTheCap() {
        XCTAssertEqual(SpruceTitle.pointSize(scaled: SpruceTitle.baseSize), SpruceTitle.baseSize)
        XCTAssertEqual(SpruceTitle.pointSize(scaled: 44), 44, "smaller text sizes shrink it")
        XCTAssertEqual(SpruceTitle.pointSize(scaled: 60), 60)
        XCTAssertEqual(SpruceTitle.pointSize(scaled: 140), SpruceTitle.maxSize, "accessibility sizes stop at the cap")
        XCTAssertEqual(SpruceTitle.pointSize(scaled: .nan), SpruceTitle.baseSize)
        XCTAssertEqual(SpruceTitle.pointSize(scaled: 0), SpruceTitle.baseSize)
        XCTAssertEqual(SpruceTitle.pointSize(scaled: .infinity), SpruceTitle.baseSize)
    }

    func testTitleIsBigAndCanStillFit() {
        XCTAssertGreaterThan(SpruceTitle.baseSize, 34, "bigger than the old 34 pt title")
        XCTAssertGreaterThanOrEqual(SpruceTitle.maxSize, SpruceTitle.baseSize)
        XCTAssertGreaterThan(SpruceTitle.minimumScale, 0)
        XCTAssertLessThan(SpruceTitle.minimumScale, 1)
    }

    // MARK: Night cards

    func testCardSitsSixPointsFromTheEdge() {
        XCTAssertEqual(SpruceCard.bleed(containerEdge: 24), 18, "the feed's 24 pt page edge")
        XCTAssertEqual(SpruceCard.bleed(containerEdge: 16), 10)
        XCTAssertEqual(SpruceCard.bleed(containerEdge: 6), 0)
        XCTAssertEqual(SpruceCard.bleed(containerEdge: 0), 0, "never pushed off the screen")
    }

    func testCoverIsConcentricWithTheCard() {
        XCTAssertEqual(SpruceCard.radius, 36)
        XCTAssertEqual(SpruceCard.coverRadius, 30)
        XCTAssertEqual(SpruceCard.inset + SpruceCard.textInset, 18, "text 18 pt in from the card's edge")
    }

    func testContentStaysInsideTheRoundCorners() {
        XCTAssertTrue(SpruceCard.cornerClears(padding: SpruceCard.rowPadding), "profile night cards")
        XCTAssertTrue(SpruceCard.cornerClears(padding: SpruceCard.inset + SpruceCard.textInset), "feed card text")
        XCTAssertTrue(SpruceCard.cornerClears(padding: SpruceCard.coverRadius, radius: SpruceCard.coverRadius))
        XCTAssertFalse(SpruceCard.cornerClears(padding: 6), "6 pt alone would clip a corner's content")
        XCTAssertTrue(SpruceCard.cornerClears(padding: 40))
    }

    // MARK: The details

    private func stop(_ name: String, _ area: String?, _ time: Int?, star: Bool = false) -> NightDetailStop {
        NightDetailStop(name: name, area: area, timeMinutes: time, highlight: star)
    }

    private func pairs(_ rows: [NightDetail]) -> [String] { rows.map { "\($0.question) \($0.answer)" } }

    func testAFullNightAnswersEveryQuestion() {
        let rows = NightDetails.rows(date: "2026-12-18", stops: [
            stop("Dante", "West Village", 20 * 60 + 40),
            stop("Bar Pisellino", "West Village", 22 * 60 + 30, star: true),
            stop("Employees Only", "West Village", 25 * 60 + 52),
        ], locale: en)
        XCTAssertEqual(pairs(rows), [
            "when? Fri, Dec 18", "where? West Village",
            "first stop? Dante", "last stop? Employees Only",
            "made the night? Bar Pisellino", "how many stops? 3",
            "out at? 8:40 PM", "wrapped at? 1:52 AM",
        ])
        XCTAssertEqual(rows.filter(\.isHighlight).map(\.answer), ["Bar Pisellino"])
    }

    func testMissingAnswersAreLeftOut() {
        let rows = NightDetails.rows(date: "", stops: [
            stop("Dante", nil, nil), stop("Insa", "  ", nil),
        ], locale: en)
        XCTAssertEqual(pairs(rows), ["first stop? Dante", "last stop? Insa", "how many stops? 2"],
                       "no date, area, star or times: no when, where, made the night or times")
    }

    func testOneStopIsAskedOnce() {
        let rows = NightDetails.rows(date: "2026-12-10", stops: [stop("Dante", "West Village", 21 * 60 + 40, star: true)],
                                     locale: en)
        XCTAssertEqual(pairs(rows), ["when? Thu, Dec 10", "where? West Village", "the stop? Dante", "out at? 9:40 PM"])
    }

    func testNoStopsAndNoDateIsEmpty() {
        XCTAssertEqual(NightDetails.rows(date: "", stops: [], locale: en), [])
        XCTAssertEqual(NightDetails.rows(date: "", stops: [stop("  ", "Soho", nil)], locale: en).map(\.kind), [.place])
    }

    func testWrappedAtNeedsALaterTime() {
        let same = NightDetails.rows(date: "", stops: [stop("A", nil, 21 * 60), stop("B", nil, 21 * 60)], locale: en)
        XCTAssertFalse(same.contains { $0.kind == .wrappedAt }, "the same time twice says nothing new")
        let one = NightDetails.rows(date: "", stops: [stop("A", nil, nil), stop("B", nil, 23 * 60)], locale: en)
        XCTAssertEqual(one.filter { [.outAt, .wrappedAt].contains($0.kind) }.map(\.answer), ["11 PM"],
                       "one timed stop is when you were out")
    }

    func testNeighbourhoodIsWhereMostStopsWere() {
        XCTAssertEqual(NightDetails.neighbourhood([
            stop("A", "East Village", nil), stop("B", "West Village", nil), stop("C", "west village ", nil),
        ]), "West Village")
        XCTAssertEqual(NightDetails.neighbourhood([
            stop("A", "Gowanus", nil), stop("B", "Chelsea", nil),
        ]), "Gowanus", "a tie goes to the earlier stop")
        XCTAssertNil(NightDetails.neighbourhood([stop("A", nil, nil), stop("B", "", nil)]))
    }

    func testTheFirstStarIsTheHighlight() {
        let rows = NightDetails.rows(date: "", stops: [
            stop("A", nil, nil, star: true), stop("B", nil, nil, star: true),
        ], locale: en)
        XCTAssertEqual(rows.first { $0.kind == .madeTheNight }?.answer, "A")
    }

    func testQuestionsAreLowercaseAndSpokenPlainly() {
        for kind in NightDetail.Kind.allCases {
            let row = NightDetail(kind: kind, answer: "Dante")
            XCTAssertEqual(row.question, row.question.lowercased(), kind.rawValue)
            XCTAssertTrue(row.question.hasSuffix("?"), kind.rawValue)
            XCTAssertFalse(row.spoken.contains("?"), "VoiceOver reads a label, not a question mark")
            XCTAssertTrue(row.spoken.contains("Dante"))
        }
        XCTAssertEqual(NightDetail(kind: .firstStop, answer: "Lucien").spoken, "First stop, Lucien")
        XCTAssertEqual(NightDetail(kind: .madeTheNight, answer: "Insa").spoken, "Made the night, Insa, the highlight")
        XCTAssertEqual(Set(NightDetail.Kind.allCases.map { NightDetail(kind: $0, answer: "").question }).count,
                       NightDetail.Kind.allCases.count, "every question is different")
    }

    func testDetailsAndCardTextReadOnTheCard() {
        // The details block and the night cards draw `text` and `textSecondary` on `surface`.
        for (fg, name) in [(Palette.text, "text"), (Palette.textSecondary, "textSecondary")] {
            XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(fg.light, Palette.surface.light), 4.5, "\(name), light")
            XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(fg.dark, Palette.surface.dark), 4.5, "\(name), dark")
        }
        // The highlight's star (`fine`) is a symbol beside text: 3:1.
        XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(Palette.fine.light, Palette.surface.light), 3)
        XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(Palette.fine.dark, Palette.surface.dark), 3)
    }
}
