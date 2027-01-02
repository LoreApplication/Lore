import XCTest
@testable import LoreCore

/// The recap card's lines (`CrawlRecapCardContent`): the name, the day, the stops numbered in
/// order, how far it was on foot, who by first name, and the favorite. No score, no rank and no
/// count of people. docs/universe/bar-crawls.md, section 5.8, Part 5.
final class CrawlRecapCardTests: XCTestCase {

    private typealias S = CrawlSeed
    private typealias Card = CrawlRecapCardContent

    private let morning = CrawlSeed.Moment.morningAfter.date

    private func everyLine(_ card: Card) -> [String] {
        [card.kicker, card.title, card.day, card.distance, card.who, card.favorite, card.mark].compactMap { $0 } + card.stops.map(\.name)
    }

    // MARK: The lines

    func testTheCardForTheSeedsFirstCrawl() throws {
        let recap = try XCTUnwrap(CrawlRecap.make(of: S.westVillage, in: S.world(at: .morningAfter), for: .person(S.noah.id), now: morning))
        let card = Card(recap)
        XCTAssertEqual(card.kicker, "a bar crawl")
        XCTAssertEqual(card.title, "West Village Winter Crawl")
        XCTAssertEqual(card.day, "Saturday, January 16")
        XCTAssertEqual(card.stops, [Card.Stop(number: 1, name: "Bar Pisellino"), Card.Stop(number: 2, name: "Dante", isFavorite: true),
                                    Card.Stop(number: 3, name: "Employees Only"), Card.Stop(number: 4, name: "Smalls")])
        XCTAssertEqual(card.who, "Noah, Sam and others", "five were there: first names, and never how many")
        XCTAssertEqual(card.favorite, "Favorite: Dante")
        XCTAssertEqual(card.mark, "Lore")
        XCTAssertEqual(card.distance, CrawlCopy.distance(meters: S.westVillage.totalMeters))
        XCTAssertEqual(card.spoken, "West Village Winter Crawl. Saturday, January 16. 1. Bar Pisellino. 2. Dante. 3. Employees Only. "
                       + "4. Smalls. \(card.distance ?? ""). With Noah, Sam and others. Favorite: Dante.")
        // Maya's card puts her first: it's hers to share.
        let mayas = try XCTUnwrap(CrawlRecap.make(of: S.westVillage, in: S.world(at: .morningAfter), for: .person(S.maya.id), now: morning))
        XCTAssertEqual(Card(mayas).who, "Maya, Noah and others")
    }

    func testTheCardForThreeStopsAndForEight() {
        let three = Card(plan: S.birthday, there: [S.jo, S.noah], favorite: nil)
        XCTAssertEqual(three.title, "Jo's Birthday Crawl")
        XCTAssertEqual(three.day, "Friday, January 29")
        XCTAssertEqual(three.stops.map(\.number), [1, 2, 3])
        XCTAssertEqual(three.stops.map(\.name), ["Via Carota", "Dante", "Smalls"])
        XCTAssertEqual(three.stops.map(\.isFavorite), [false, false, false])
        XCTAssertEqual(three.who, "Jo and Noah")
        XCTAssertNil(three.favorite, "nobody picked one, so the card says nothing")
        XCTAssertFalse(three.spoken.contains("Favorite"))

        let eight = Card(plan: S.eightStop, there: [S.noah, S.sam, S.ava], favorite: S.eightStop.stops[7])
        XCTAssertEqual(eight.title, "East Village, All Eight")
        XCTAssertEqual(eight.day, "Saturday, February 6")
        XCTAssertEqual(eight.stops.map(\.number), Array(1...8))
        XCTAssertEqual(eight.stops.map(\.name), ["Joe's Pub", "Veselka", "Please Don't Tell", "Death & Co", "Amor y Amargo", "Lucien",
                                                 "Double Chicken Please", "Attaboy"])
        XCTAssertEqual(eight.stops.filter(\.isFavorite).map(\.name), ["Attaboy"])
        XCTAssertEqual(eight.who, "Noah, Sam and Ava", "three are named in full")
        XCTAssertEqual(eight.favorite, "Favorite: Attaboy")
    }

    func testABarsCrawlSaysWhoHostedIt() {
        let card = Card(plan: S.juniper, there: [S.sam, S.noah], favorite: S.juniper.stops[0])
        XCTAssertEqual(card.kicker, "Hosted by Juniper Room")
        XCTAssertEqual(card.day, "Thursday, January 21")
        XCTAssertEqual(card.stops.count, 5)
        XCTAssertEqual(card.who, "Sam and Noah")
    }

    // MARK: Long names

    func testLongNamesAreCutNotShrunkAway() {
        var plan = S.westVillage
        plan.name = "The Very Long And Winding West Village Winter Crawl Of Nineteen Bars And One Diner"
        plan.stops[1].place.name = "Dante's Famous Negroni Fountain And Aperitivo Bar"
        let card = Card(plan: plan, there: [S.noah], favorite: plan.stops[1])
        XCTAssertEqual(card.title.count, Card.titleLimit)
        XCTAssertTrue(card.title.hasSuffix("\u{2026}"), card.title)
        XCTAssertTrue(card.title.hasPrefix("The Very Long And Winding West Village"))
        XCTAssertEqual(card.stops[1].name.count, Card.stopLimit)
        XCTAssertTrue(card.stops[1].name.hasSuffix("\u{2026}"))
        XCTAssertEqual(card.stops[0].name, "Bar Pisellino", "a short one is left alone")
        XCTAssertEqual(card.favorite, "Favorite: " + card.stops[1].name, "the same cut wherever it's said")
        // The rule itself.
        XCTAssertEqual(CrawlRecapCopy.cut("Dante", to: 26), "Dante")
        XCTAssertEqual(CrawlRecapCopy.cut("  Dante   Bar ", to: 26), "Dante Bar")
        XCTAssertEqual(CrawlRecapCopy.cut("abcdefghij", to: 10), "abcdefghij", "exactly the limit fits")
        XCTAssertEqual(CrawlRecapCopy.cut("abcdefghijk", to: 10), "abcdefghi\u{2026}")
        XCTAssertEqual(CrawlRecapCopy.cut("abcd efghijk", to: 6), "abcd\u{2026}", "no space left hanging before the dots")
    }

    // MARK: No score, no rank, no count of people

    func testTheCardHasNoScoreRankOrCountOfPeople() throws {
        let world = S.world(at: .morningAfter)
        for person in [S.noah, S.sam, S.ava, S.jo, S.leo, S.maya] {
            let recap = try XCTUnwrap(CrawlRecap.make(of: S.westVillage, in: world, for: .person(person.id), now: morning))
            let card = Card(recap)
            XCTAssertNil(card.who?.rangeOfCharacter(from: .decimalDigits), card.who ?? "")
            XCTAssertNil(card.favorite?.rangeOfCharacter(from: .decimalDigits), "a name, never how many picked it")
            let words = everyLine(card).joined(separator: " | ").lowercased()
            for word in ["score", "rank", "#", "people", "going", "loved", "fine", "meh", "rating", "stars", "best", "top"] {
                XCTAssertFalse(words.contains(word), "\(person.name): \"\(word)\" in \(words)")
            }
            XCTAssertEqual(card.who?.components(separatedBy: " and others").count, 2, "past three it's \"and others\"")
        }
        // Up to three are named; past that, never a number.
        XCTAssertNil(CrawlRecapCopy.who([]))
        XCTAssertEqual(CrawlRecapCopy.who([S.sam]), "Sam")
        XCTAssertEqual(CrawlRecapCopy.who([S.sam, S.jordan]), "Sam and Jordan", "first names")
        XCTAssertEqual(CrawlRecapCopy.who([S.sam, S.jordan, S.nia]), "Sam, Jordan and Nia")
        XCTAssertEqual(CrawlRecapCopy.who([S.sam, S.jordan, S.nia, S.theo]), "Sam, Jordan and others")
        XCTAssertEqual(CrawlRecapCopy.who(S.people), "Noah, Sam and others")
        XCTAssertNil(Card(plan: S.westVillage, there: [], favorite: nil).who)
    }

    // MARK: Miles, from the legs

    func testTheMilesComeFromTheWalksBetweenTheStops() {
        var plan = S.westVillage
        func leg(_ a: String, _ b: String, miles: Double) -> CrawlLeg {
            CrawlLeg(fromStopId: a, toStopId: b, meters: miles * CrawlCopy.metersPerMile, walkMinutes: 6, path: [], source: .maps)
        }
        plan.legs = [leg("s1", "s2", miles: 0.5), leg("s2", "s3", miles: 0.4), leg("s3", "s4", miles: 0.3)]
        XCTAssertEqual(Card(plan: plan, there: [S.noah], favorite: nil).distance, "1.2 miles on foot")
        plan.legs = [leg("s1", "s2", miles: 0.5), leg("s2", "s3", miles: 0.3), leg("s3", "s4", miles: 0.2)]
        XCTAssertEqual(Card(plan: plan, there: [S.noah], favorite: nil).distance, "1 mile on foot")
        // A walk that isn't known: the card says nothing rather than a part of it.
        plan.legs.removeLast()
        XCTAssertNil(Card(plan: plan, there: [S.noah], favorite: nil).distance)
        XCTAssertFalse(Card(plan: plan, there: [S.noah], favorite: nil).spoken.contains("on foot"))
        // And it's the same number the crawl's page says.
        let snapshot = CrawlSnapshot(plan: S.eightStop)
        XCTAssertEqual(Card(plan: S.eightStop, there: [], favorite: nil).distance, CrawlPageContent(snapshot, now: morning).distance)
        XCTAssertNotNil(Card(plan: S.eightStop, there: [], favorite: nil).distance)
    }

    // MARK: The day

    func testTheDayIsTheCrawlsOwnWhereverThePhoneIs() {
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        XCTAssertEqual(Card(plan: S.westVillage, there: [], favorite: nil).day, "Saturday, January 16")
        XCTAssertEqual(Card(plan: S.westVillage, there: [], favorite: nil, calendar: tokyo).day, "Sunday, January 17",
                       "only when a calendar is passed in")
    }
}
