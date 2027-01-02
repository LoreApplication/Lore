import XCTest
@testable import LoreCore

/// The words of the morning after (`CrawlRecapCopy`, `CrawlRecapContent`): every line for each
/// person on the seed's first crawl, and the things they must never say: someone else's Fine or
/// Meh, a count of people, or anything posted for anyone.
/// docs/universe/bar-crawls.md, sections 3 and 5.8, Part 5.
final class CrawlRecapCopyTests: XCTestCase {

    private typealias S = CrawlSeed
    private typealias Copy = CrawlRecapCopy

    private let morning = CrawlSeed.Moment.morningAfter.date

    private func content(for person: CrawlPerson, in world: CrawlWorld? = nil, logIsFilled: Bool = false) throws -> CrawlRecapContent {
        let recap = try XCTUnwrap(CrawlRecap.make(of: S.westVillage, in: world ?? S.world(at: .morningAfter),
                                                  for: .person(person.id), now: morning))
        return CrawlRecapContent(recap, logIsFilled: logIsFilled)
    }

    /// Everything a person could read in one content.
    private func everyLine(_ c: CrawlRecapContent) -> [String] {
        var out = [c.ask, c.favoriteAsk, c.mine, c.favorite, c.logLine, c.rollEmpty, c.add, c.rollFull, c.whoSees, c.share].compactMap { $0 }
        out += c.guts.map(\.title) + c.stopChoices.map(\.name) + c.sides.map(\.text)
        out += c.sections.flatMap { [$0.title] + $0.tiles.flatMap { [$0.credit, $0.spoken, $0.note].compactMap { $0 } } }
        return out
    }

    // MARK: The lines

    func testTheWords() {
        XCTAssertEqual(Copy.kicker, "the morning after")
        XCTAssertEqual(Copy.ask, "How was the crawl?")
        XCTAssertEqual(Copy.favoriteAsk, "Favorite stop?")
        XCTAssertEqual(Copy.addYours, "Add yours")
        XCTAssertEqual(Copy.takeBack, "Take it back")
        XCTAssertEqual(Copy.share, "Share the recap")
        XCTAssertEqual(Copy.mine(.loved, favorite: "Dante"), "You loved it. Favorite: Dante")
        XCTAssertEqual(Copy.mine(.fine, favorite: nil), "You said it was fine.")
        XCTAssertEqual(Copy.mine(.meh, favorite: "Smalls"), "You said meh. Favorite: Smalls")
        XCTAssertEqual(Copy.side("Sam", lovedIt: true, favorite: "Dante"), "Sam loved it. Favorite: Dante")
        XCTAssertEqual(Copy.side("Sam", lovedIt: true, favorite: nil), "Sam loved it.")
        XCTAssertEqual(Copy.side("Ava", lovedIt: false, favorite: nil), "Ava added their side.")
        XCTAssertEqual(Copy.side("Ava", lovedIt: false, favorite: "Dante"), "Ava added their side. Favorite: Dante")
        XCTAssertEqual(Copy.credit(S.ava, isMine: false, stop: "Dante"), "Ava \u{00B7} Dante")
        XCTAssertEqual(Copy.credit(S.sam, isMine: false, stop: nil), "Sam", "a first name")
        XCTAssertEqual(Copy.credit(S.ava, isMine: true, stop: "Dante"), "Yours \u{00B7} Dante")
        XCTAssertEqual(Copy.creditSpoken(S.sam, isMine: false, stop: "Smalls"), "Photo by Sam, at Smalls")
        XCTAssertEqual(Copy.creditSpoken(S.sam, isMine: true, stop: nil), "Your photo, along the way")
        XCTAssertEqual(Copy.whoSeesRoll(S.westVillage), "People who went on the crawl see the roll.")
        XCTAssertEqual(Copy.whoSeesRoll(S.juniper), "Friends who went on the crawl see yours. The bars never do.")
        XCTAssertEqual(Copy.with("Noah and Sam"), "With Noah and Sam")
    }

    func testTheHostsMorningAfter() throws {
        let c = try content(for: S.noah)
        XCTAssertNil(c.ask, "he's said")
        XCTAssertEqual(c.mine, "You loved it. Favorite: Dante")
        XCTAssertEqual(c.guts.map(\.title), ["Loved", "Fine", "Meh"])
        XCTAssertEqual(c.guts.map(\.isPicked), [true, false, false])
        XCTAssertEqual(c.favoriteAsk, "Favorite stop?")
        XCTAssertEqual(c.stopChoices.map(\.name), ["Bar Pisellino", "Dante", "Employees Only", "Smalls"])
        XCTAssertEqual(c.stopChoices.map(\.isPicked), [false, true, false, false])
        XCTAssertEqual(c.sides.map(\.text), ["Sam loved it. Favorite: Smalls", "Ava added their side. Favorite: Dante", "Jo added their side."])
        XCTAssertEqual(c.sides.map(\.person), [S.sam, S.ava, S.jo])
        XCTAssertEqual(c.favorite, "Dante")
        XCTAssertNil(c.logLine)
        XCTAssertEqual(c.sections.map(\.title), ["Bar Pisellino", "Dante", "Employees Only", "Smalls", "Along the way"])
        XCTAssertEqual(c.sections.map(\.number), [1, 2, 3, 4, nil])
        XCTAssertEqual(c.sections.map { $0.tiles.map(\.credit) }, [
            ["Yours \u{00B7} Bar Pisellino", "Ava \u{00B7} Bar Pisellino"], ["Jo \u{00B7} Dante"], ["Yours \u{00B7} Employees Only"],
            ["Sam \u{00B7} Smalls"], ["Ava"],
        ])
        XCTAssertEqual(c.tiles.map(\.ref), ["crawl-seed-pisellino", "crawl-seed-spritz", "crawl-seed-dante", "crawl-seed-neon",
                                            "crawl-seed-jazz", "crawl-seed-street"], "the order the pager swipes through")
        XCTAssertTrue(c.tiles.allSatisfy(\.canHide), "the host can hide any of them")
        XCTAssertTrue(c.tiles.allSatisfy { $0.note == nil })
        XCTAssertNil(c.rollEmpty)
        XCTAssertEqual(c.add, "Add yours")
        XCTAssertNil(c.rollFull)
        XCTAssertEqual(c.whoSees, "People who went on the crawl see the roll.")
        XCTAssertEqual(c.share, "Share the recap")
    }

    func testSomeoneWhoHasNotSaidIsAsked() throws {
        let c = try content(for: S.maya, logIsFilled: true)
        XCTAssertEqual(c.ask, "How was the crawl?")
        XCTAssertEqual(c.guts.map(\.isPicked), [false, false, false])
        XCTAssertNil(c.favoriteAsk, "how it was comes first")
        XCTAssertNil(c.mine)
        XCTAssertEqual(c.sides.map(\.text), ["Noah loved it. Favorite: Dante", "Sam loved it. Favorite: Smalls",
                                             "Ava added their side. Favorite: Dante", "Jo added their side."])
        XCTAssertEqual(c.logLine, "Your log has last night filled in, there to change. Nothing is posted until you save it.")
        XCTAssertTrue(c.tiles.allSatisfy { !$0.canHide && !$0.isMine }, "none of them is hers, and she isn't the host")
        XCTAssertNil(try content(for: S.maya).logLine, "only said when the log would open filled in")
    }

    func testYourOwnFineIsYoursToRead() throws {
        XCTAssertEqual(try content(for: S.ava).mine, "You said it was fine. Favorite: Dante")
        XCTAssertEqual(try content(for: S.jo).mine, "You said meh.")
        XCTAssertEqual(try content(for: S.ava).guts.map(\.isPicked), [false, true, false])
        XCTAssertEqual(try content(for: S.jo).stopChoices.map(\.isPicked), [false, false, false, false])
    }

    func testNobodyElsesFineOrMehIsEverSaid() throws {
        // Ava said Fine and Jo said Meh. Nobody else reads either word about them.
        for viewer in [S.noah, S.sam, S.leo, S.maya] {
            let c = try content(for: viewer)
            for side in c.sides where side.person == S.ava || side.person == S.jo {
                XCTAssertTrue(side.text.contains("added their side"), side.text)
                let said = side.text.lowercased()
                for word in ["fine", "meh", "loved", "didn't", "not great"] { XCTAssertFalse(said.contains(word), side.text) }
            }
        }
        // The only places the three words are: the viewer's own buttons, and their own line.
        for viewer in [S.noah, S.sam, S.ava, S.jo, S.leo, S.maya] {
            let c = try content(for: viewer)
            let others = (c.sides.map(\.text) + [c.favorite, c.whoSees].compactMap { $0 }).joined(separator: " | ").lowercased()
            XCTAssertFalse(others.contains("fine"), others)
            XCTAssertFalse(others.contains("meh"), others)
        }
    }

    func testTheSavedNightLine() throws {
        var world = S.world(at: .morningAfter)
        world.nights[S.westVillageId] = [CrawlSavedNight(personId: S.maya.id, nightId: "n1", savedAt: morning)]
        XCTAssertEqual(try content(for: S.maya, in: world, logIsFilled: true).logLine, "Your night is saved.")
        XCTAssertEqual(try content(for: S.noah, in: world).sides.last?.text, "Maya added their side.")
        XCTAssertNil(try content(for: S.noah, in: world).logLine)
    }

    // MARK: The roll's edges

    func testAnEmptyRollAndAFullOne() throws {
        var world = S.world(at: .morningAfter)
        world.photos[S.westVillageId] = []
        let empty = try content(for: S.maya, in: world)
        XCTAssertEqual(empty.rollEmpty, "No photos yet.")
        XCTAssertEqual(empty.sections, [])
        XCTAssertEqual(empty.add, "Add yours")
        world.photos[S.westVillageId] = (1...CrawlRules.photosEach).map {
            CrawlPhoto(id: "p\($0)", personId: S.maya.id, stopId: "s1", takenAt: S.at(16, 20, 5), ref: "file-\($0)")
        }
        let full = try content(for: S.maya, in: world)
        XCTAssertNil(full.add)
        XCTAssertEqual(full.rollFull, "Thirty photos each is as many as the roll takes.")
        XCTAssertEqual(CrawlRules.photosEach, 30, "the line says thirty")
        XCTAssertEqual(try content(for: S.noah, in: world).add, "Add yours", "it's each")
    }

    func testAHiddenPhotoSaysSoOnlyToItsOwner() throws {
        var world = S.world(at: .morningAfter)
        let at = try XCTUnwrap(world.photos[S.westVillageId]?.firstIndex { $0.personId == S.jo.id })
        world.photos[S.westVillageId]?[at].hiddenAt = morning
        let jos = try content(for: S.jo, in: world)
        XCTAssertEqual(jos.sections.map(\.title), ["Bar Pisellino", "Dante", "Employees Only", "Smalls", "Along the way"])
        XCTAssertEqual(jos.sections[1].tiles.map(\.note), ["Off the roll, and still yours."])
        XCTAssertEqual(jos.sections[1].tiles.map(\.credit), ["Yours \u{00B7} Dante"])
        for viewer in [S.noah, S.maya] {
            let theirs = try content(for: viewer, in: world)
            XCTAssertEqual(theirs.sections.map(\.title), ["Bar Pisellino", "Employees Only", "Smalls", "Along the way"])
            XCTAssertTrue(theirs.tiles.allSatisfy { $0.note == nil })
        }
        // The host's own, hidden by the host: nothing more to hide.
        let mine = try XCTUnwrap(world.photos[S.westVillageId]?.firstIndex { $0.personId == S.noah.id })
        world.photos[S.westVillageId]?[mine].hiddenAt = morning
        let noahs = try content(for: S.noah, in: world)
        XCTAssertEqual(noahs.tiles.first?.note, "Off the roll, and still yours.")
        XCTAssertEqual(noahs.tiles.first?.canHide, false)
    }

    // MARK: What it never says

    func testNothingAGuestReadsCountsPeople() throws {
        for viewer in [S.noah, S.sam, S.ava, S.jo, S.leo, S.maya] {
            let c = try content(for: viewer, logIsFilled: true)
            for line in everyLine(c) {
                XCTAssertNil(line.rangeOfCharacter(from: .decimalDigits), "\(viewer.name): \(line)")
            }
        }
    }

    func testNothingSaysANightWasPostedOrRankedForAnyone() throws {
        var lines = [Copy.kicker, Copy.failed, Copy.logWaiting, Copy.nightSaved, Copy.ask, Copy.favoriteAsk, Copy.change, Copy.done,
                     Copy.takesKicker, Copy.crawlFavoriteKicker, Copy.rollKicker, Copy.addYours, Copy.adding, Copy.rollEmpty,
                     Copy.alongTheWay, Copy.yours, Copy.takeBack, Copy.hide, Copy.hideTitle, Copy.hideMessage, Copy.keep, Copy.offTheRoll,
                     Copy.rollFull, Copy.photoFailed, Copy.close, Copy.photoHint, Copy.share, Copy.cardKicker, Copy.cardMark, Copy.shareFailed]
        for viewer in [S.noah, S.maya] { lines += everyLine(try content(for: viewer, logIsFilled: true)) }
        let words = lines.joined(separator: " | ").lowercased()
        for word in ["posted for you", "we posted", "we saved", "tagged", "score", "rank", "#1", "winner", "worst", "didn't come",
                     "no-show", "missed", "hurry", "last chance", "removed by", "the host hid", "reported"] {
            XCTAssertFalse(words.contains(word), "\"\(word)\" in the recap's words")
        }
        XCTAssertTrue(Copy.logWaiting.contains("Nothing is posted until you save it"), "the page says whose move it is (G7)")
        XCTAssertFalse(Copy.offTheRoll.lowercased().contains("host"), "a hidden photo is said quietly, and blames nobody")
        for line in lines {
            XCTAssertFalse(line.unicodeScalars.contains { $0.properties.isEmojiPresentation }, line)
        }
    }

    func testEveryStateHasItsLines() throws {
        for viewer in [S.noah, S.sam, S.ava, S.jo, S.leo, S.maya] {
            let c = try content(for: viewer)
            XCTAssertEqual(c.ask == nil, c.mine != nil, "\(viewer.name): asked, or read back")
            XCTAssertEqual(c.favoriteAsk == nil, c.mine == nil, viewer.name)
            XCTAssertEqual(c.guts.count, 3)
            XCTAssertEqual(c.stopChoices.count, 4)
            XCTAssertEqual(c.add == nil, c.rollFull != nil, viewer.name)
            XCTAssertFalse(c.whoSees.isEmpty)
            XCTAssertEqual(c.tiles.count, 6)
            XCTAssertEqual(Set(c.tiles.map(\.id)).count, 6)
            XCTAssertTrue(c.tiles.allSatisfy { !$0.spoken.isEmpty && !$0.credit.isEmpty })
        }
    }
}
