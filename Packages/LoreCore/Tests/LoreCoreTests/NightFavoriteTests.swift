import XCTest
@testable import LoreCore

final class NightFavoriteTests: XCTestCase {
    private let stops = ["Dante", "Bar Pisellino", "Smalls"]
    private func pick(_ user: String, _ stop: String) -> NightFavorite.Pick { .init(userId: user, stop: stop) }
    private func of(_ picks: [NightFavorite.Pick], people: Int, allKnown: Bool = true) -> String? {
        NightFavorite.of(stops: stops, picks: picks, people: people, allKnown: allKnown)?.line
    }

    func testEveryoneOnlyWhenEveryoneOnTheNightPickedIt() {
        let two = [pick("a", "Smalls"), pick("b", "smalls ")]
        XCTAssertEqual(of(two, people: 2), "Everyone's favorite: Smalls")
        XCTAssertEqual(of(two, people: 3), "The night's favorite: Smalls", "someone hasn't said")
        XCTAssertEqual(of(two, people: 2, allKnown: false), "The night's favorite: Smalls", "someone can't be read")
        XCTAssertEqual(of(two + [pick("c", "Dante")], people: 3), "The night's favorite: Smalls")
    }

    func testAnEvenSplitIsInTheNightsOrder() {
        XCTAssertEqual(of([pick("a", "Smalls"), pick("b", "Dante")], people: 2), "Split between Dante and Smalls")
        XCTAssertEqual(of([pick("a", "Smalls"), pick("b", "Dante"), pick("c", "Smalls"), pick("d", "Dante")], people: 5),
                       "Split between Dante and Smalls")
    }

    func testTooLittleSaysNothing() {
        XCTAssertNil(of([], people: 3))
        XCTAssertNil(of([pick("a", "Smalls")], people: 2), "one person isn't agreement")
        XCTAssertNil(of([pick("a", "Smalls"), pick("a", "Smalls")], people: 2), "nor is one person twice")
        XCTAssertNil(of([pick("a", "Smalls"), pick("b", "Dante"), pick("c", "Bar Pisellino")], people: 3))
        XCTAssertNil(of([pick("a", "Smalls"), pick("b", "A place not on this night")], people: 2))
        XCTAssertNil(NightFavorite.of(stops: ["Smalls"], picks: [pick("a", "Smalls"), pick("b", "Smalls")],
                                      people: 2, allKnown: true), "one stop is no choice")
    }

    /// Two level at the top with a third pick elsewhere isn't a split between the two.
    func testASplitCoversEveryPick() {
        XCTAssertNil(of([pick("a", "Smalls"), pick("b", "Smalls"), pick("c", "Dante"), pick("d", "Dante"),
                         pick("e", "Bar Pisellino")], people: 5))
    }

    func testAPickIsTheOneStarElseTheTake() {
        let picks = NightFavorite.picks(
            copies: [("A", "N1"), ("b", "n2"), ("c", "n3")],
            stars: [.init(nightId: "n1", stop: "Smalls"), .init(nightId: "N2", stop: "Dante"),
                    .init(nightId: "n2", stop: "Smalls")],
            takes: [pick("a", "Dante"), pick("b", "Bar Pisellino"), pick("d", "Smalls")])
        XCTAssertEqual(picks, [pick("a", "Smalls"), pick("b", "Bar Pisellino"), pick("d", "Smalls")],
                       "a's star wins over their take; b starred two, so the take speaks; c gave nothing")
    }

    func testPeopleWhoArentOnLoreAreNeverSpokenFor() {
        XCTAssertTrue(NightFavorite.namesOnlyAccounts("Sam and Ava", others: 2))
        XCTAssertTrue(NightFavorite.namesOnlyAccounts("", others: 1))
        XCTAssertFalse(NightFavorite.namesOnlyAccounts("Sam, Ava and Jo", others: 2))
        XCTAssertFalse(NightFavorite.namesOnlyAccounts("Sam, Ava and 2 more", others: 4))
        XCTAssertFalse(NightFavorite.namesOnlyAccounts(nil, others: 2))
    }
}
