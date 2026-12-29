import XCTest
import LoreCore

/// When the New Year's Eve group pack is ready, and that everything it says is true.
final class NewYearsPackTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private let eve = "2026-12-31"
    private let me = CompareSide(name: "noah", position: 2, bucket: .loved, isMe: true)
    private let meUnranked = CompareSide(name: "noah", position: nil, bucket: nil, isMe: true)
    private func friend(_ name: String, _ position: Int? = 1) -> CompareSide {
        CompareSide(name: name, position: position, bucket: position == nil ? nil : .loved, isMe: false)
    }

    private func pack(_ sides: [CompareSide], on day: Int = 2, date: String? = "2026-12-31",
                      complete: Bool = true, done: Bool = false) -> NewYearsPack? {
        NewYearsPack.ready(now: at(2027, 1, day), calendar: calendar, nightDate: date, sides: sides,
                           sidesAreComplete: complete, done: done)
    }

    // MARK: When

    func testOnlyInTheJanuaryAfterTheNight() {
        let sides = [me, friend("Sam")]
        func ready(_ now: Date) -> Bool {
            NewYearsPack.ready(now: now, calendar: calendar, nightDate: eve, sides: sides) != nil
        }
        XCTAssertFalse(ready(at(2026, 12, 31, 23, 59)))
        XCTAssertTrue(ready(at(2027, 1, 1, 0, 0)))
        XCTAssertTrue(ready(at(2027, 1, 31, 23, 59)))
        XCTAssertFalse(ready(at(2027, 2, 1, 0, 0)))
        XCTAssertFalse(ready(at(2028, 1, 2)), "last year's night")
        XCTAssertEqual(NewYearsPack.eve(now: at(2027, 1, 31), calendar: calendar), eve)
        XCTAssertNil(NewYearsPack.eve(now: at(2027, 2, 1), calendar: calendar))
        XCTAssertNil(NewYearsPack.eve(now: at(2026, 12, 31), calendar: calendar))
    }

    func testAPhoneOnAnotherCalendarReadsTheSameJanuary() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = calendar.timeZone
        XCTAssertEqual(NewYearsPack.eve(now: at(2027, 1, 5), calendar: buddhist), eve)
    }

    func testOnlyForANewYearsEve() {
        XCTAssertNil(pack([me, friend("Sam")], date: "2026-12-30"))
        XCTAssertNil(pack([me, friend("Sam")], date: "2027-01-01"))
        XCTAssertNil(pack([me, friend("Sam")], date: nil))
    }

    func testItNeedsYouAndAFriendToHaveRanked() {
        XCTAssertNil(pack([me]))
        XCTAssertNil(pack([]))
        XCTAssertNil(pack([meUnranked, friend("Sam")], on: 20))
        XCTAssertNil(pack([friend("Sam"), friend("Ava")], on: 20), "you aren't on it")
        XCTAssertNil(pack([me, friend("Sam", nil)], on: 20))
        XCTAssertNil(pack([me, .anonymous], on: 20))
    }

    func testWithSomeoneStillToRankItWaitsUntilJanuary8() {
        for sides in [[me, friend("Sam"), friend("Jo", nil)], [me, friend("Sam"), .anonymous]] {
            XCTAssertNil(pack(sides, on: 7))
            XCTAssertEqual(pack(sides, on: 8)?.everyone, false)
        }
        XCTAssertNil(pack([me, friend("Sam")], on: 7, complete: false))
        XCTAssertEqual(pack([me, friend("Sam")], on: 8, complete: false)?.everyone, false)
    }

    func testOnceOpenedOrClosedThereIsNoCard() {
        XCTAssertNil(pack([me, friend("Sam")], done: true))
    }

    // MARK: Words

    func testEveryoneIn() throws {
        let four = try XCTUnwrap(pack([me, friend("Sam"), friend("Ava"), friend("Jo")]))
        XCTAssertEqual(four.headline, "Everyone's in")
        XCTAssertEqual(four.line, "Sam, Ava, Jo and you all added New Year's.")
        XCTAssertEqual(four.countLine, "four of you, one night")
        XCTAssertEqual(four.years, "2026 → 2027")
        let two = try XCTUnwrap(pack([me, friend("Sam")]))
        XCTAssertEqual(two.line, "Sam and you both added New Year's.")
        XCTAssertEqual(two.countLine, "two of you, one night")
    }

    /// Someone who hasn't ranked, or keeps theirs private, is never named, counted or hinted at.
    func testNobodyIsToldWhoIsMissing() throws {
        let some = try XCTUnwrap(pack([me, friend("Sam"), friend("Ava"), friend("Jo", nil), .anonymous], on: 8))
        XCTAssertEqual(some.headline, "Your New Year's Eve")
        XCTAssertEqual(some.line, "Sam, Ava and you added New Year's.")
        XCTAssertEqual(some.countLine, "one night, ranked by three of you")
        XCTAssertEqual(some.count, 3)
        for text in [some.headline, some.line, some.countLine, NewYearsPack.cardTitle] {
            for word in ["Jo", "Everyone", " all ", "private", "else", "yet", "waiting"] {
                XCTAssertFalse(text.contains(word), "\(text) says \(word)")
            }
        }
    }

    func testManyPeople() throws {
        let names = ["Sam", "Ava", "Jo", "Lee", "Mia", "Max"]
        func line(_ n: Int) throws -> String { try XCTUnwrap(pack([me] + names.prefix(n).map { friend($0) })).line }
        XCTAssertEqual(try line(4), "Sam, Ava, Jo, Lee and you all added New Year's.")
        XCTAssertEqual(try line(5), "You, Sam, Ava, Jo and 2 others all added New Year's.")
        XCTAssertEqual(try line(6), "You, Sam, Ava, Jo and 3 others all added New Year's.")
        let some = try XCTUnwrap(pack([me] + names.map { friend($0) } + [.anonymous], on: 9))
        XCTAssertEqual(some.line, "You, Sam, Ava, Jo and 3 others added New Year's.")
        let twelve = try XCTUnwrap(pack([me] + (1...11).map { friend("P\($0)") }))
        XCTAssertEqual(twelve.countLine, "12 of you, one night")
    }

    func testFirstNamesUnlessTwoPeopleShareOne() throws {
        XCTAssertEqual(NewYearsPack.firstNames(["Sam Rivera", "Ava Chen", "jo_k"]), ["Sam", "Ava", "jo_k"])
        XCTAssertEqual(NewYearsPack.firstNames(["Sam Rivera", "sam Lee", "Ava Chen"]), ["Sam Rivera", "sam Lee", "Ava"])
        XCTAssertEqual(try XCTUnwrap(pack([me, friend(" ")])).line, "You and a friend both added New Year's.")
        XCTAssertEqual(try XCTUnwrap(pack([me, friend("Sam"), friend("")])).line,
                       "You, Sam and 1 other all added New Year's.")
        XCTAssertEqual(try XCTUnwrap(pack([me, friend(""), friend("")])).line, "You and 2 others all added New Year's.")
    }

    // MARK: The card

    func testSomeonesPlaceIsNeverNamed() {
        XCTAssertEqual(NewYearsPack.placesLine([("Dante", false), ("Sam's place", true), ("Smalls", false),
                                                ("dante ", false)]), "dante · smalls")
        XCTAssertNil(NewYearsPack.placesLine([("Sam's place", true)]))
        XCTAssertNil(NewYearsPack.placesLine([]))
        XCTAssertEqual(NewYearsPack.placesLine((1...7).map { ("Bar \($0)", false) }),
                       "bar 1 · bar 2 · bar 3 · bar 4 · bar 5 · 2 more")
        XCTAssertEqual(NewYearsPack.placesLine((1...6).map { ("Bar \($0)", false) }),
                       "bar 1 · bar 2 · bar 3 · bar 4 · bar 5 · bar 6")
    }

    func testPhotosComeFromEachSideInTurn() {
        XCTAssertEqual(NewYearsPack.photos([["a", "b", "c"], ["d"], []]), ["a", "d", "b"])
        XCTAssertEqual(NewYearsPack.photos([["a", "b", "c", "e"]]), ["a", "b", "c"])
        XCTAssertEqual(NewYearsPack.photos([["a"], ["a", "b"]]), ["a", "b"])
        XCTAssertEqual(NewYearsPack.photos([]), [])
    }

    func testOneStarPerStop() {
        for n in 2...20 {
            let stars = NewYearsPack.route(stops: n)
            XCTAssertEqual(stars.count, n)
            XCTAssertEqual(stars.first?.x, 0)
            XCTAssertEqual(stars.last?.x, 1)
            XCTAssertTrue(stars.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
        }
        XCTAssertEqual(NewYearsPack.route(stops: 1).count, 1)
        XCTAssertEqual(NewYearsPack.route(stops: 0).count, 1)
    }

    func testNoFaceSitsAloneInARow() {
        for n in 2...12 {
            let last = n % NewYearsPack.facesPerRow(n)
            XCTAssertNotEqual(last, 1, "\(n)")
        }
    }
}
