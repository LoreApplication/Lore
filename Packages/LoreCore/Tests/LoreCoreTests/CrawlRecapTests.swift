import XCTest
@testable import LoreCore

/// The morning after on the crawl's own page: when the recap is open and for whom, everyone's
/// take (and whose gut is never said), the crawl's favorite, the roll and its limits.
/// docs/universe/bar-crawls.md, section 5.8, Part 5.
final class CrawlRecapTests: XCTestCase {

    private typealias S = CrawlSeed
    private typealias Rules = CrawlRecapRules

    private let morning = CrawlSeed.Moment.morningAfter.date
    private let id = CrawlSeed.westVillageId
    private var world: CrawlWorld { S.world(at: .morningAfter) }

    private func recap(for person: CrawlPerson, in world: CrawlWorld? = nil, plan: CrawlPlan = CrawlSeed.westVillage,
                       now: Date? = nil, rule: CrawlOrganizerView = CrawlVisibility.organizerOfABarsCrawlSees) -> CrawlRecap? {
        CrawlRecap.make(of: plan, in: world ?? self.world, for: .person(person.id), now: now ?? morning, onABarsCrawl: rule)
    }

    /// One action through the rules, kept in the world, as the store does it.
    @discardableResult
    private func apply(_ action: CrawlRecapAction, to world: inout CrawlWorld, plan: CrawlPlan = CrawlSeed.westVillage,
                       now: Date? = nil) -> CrawlRecapOutcome {
        let result = Rules.apply(action, to: world.recapBook(of: plan.id), plan: plan, roster: world.roster(of: plan.id),
                                 live: world.live[plan.id], now: now ?? morning)
        if result.outcome == .done { world.setRecapBook(result.book, of: plan.id) }
        return result.outcome
    }

    private func photo(_ n: Int, by person: CrawlPerson, at stopId: String? = "s1", minute: Int = 0) -> CrawlPhoto {
        CrawlPhoto(id: "p\(n)", personId: person.id, stopId: stopId, takenAt: S.at(16, 20, 0).addingTimeInterval(Double(minute) * 60),
                   ref: "file-\(n)")
    }

    // MARK: When it's open, and for whom

    func testTheRecapOpensWhenTheNightIsOverAndGoesWithThePlan() {
        func open(_ time: Date) -> Bool { Rules.isOpen(S.westVillage, live: S.world(now: time).live[id], now: time) }
        XCTAssertFalse(open(S.Moment.weekBefore.date))
        XCTAssertFalse(open(S.Moment.atStopTwo.date), "stop 2 of 4")
        XCTAssertFalse(open(S.at(17, 1, 9)))
        XCTAssertTrue(open(S.at(17, 1, 10)), "the host's \"That's the night\"")
        XCTAssertTrue(open(morning))
        XCTAssertTrue(open(S.at(18, 19, 59)))
        XCTAssertFalse(open(S.at(18, 20, 0)), "two days after it started, it's gone")
        // By the clock, with no tap from the host.
        XCTAssertFalse(Rules.isOpen(S.westVillage, live: nil, now: S.at(17, 2, 44)))
        XCTAssertTrue(Rules.isOpen(S.westVillage, live: nil, now: S.at(17, 2, 45)))
        // Called off: there was no night.
        var off = S.westVillage
        off.cancelledAt = S.at(16, 12)
        XCTAssertFalse(Rules.isOpen(off, live: world.live[id], now: morning))
        XCTAssertNil(CrawlRecap.make(of: off, in: world, for: .person(S.noah.id), now: morning))
    }

    func testItIsOnlyForPeopleWhoWereGoing() {
        for person in [S.noah, S.sam, S.ava, S.jo, S.leo, S.maya] { XCTAssertNotNil(recap(for: person), person.name) }
        for person in [S.ben, S.jordan] { XCTAssertNil(recap(for: person), "\(person.name) wasn't on it") }
        XCTAssertNil(CrawlRecap.make(of: S.westVillage, in: world, for: .signedOut, now: morning))
        // A bar gets a time and a number, and no recap at all: not its own crawl's either.
        XCTAssertNil(CrawlRecap.make(of: S.westVillage, in: world, for: .venue(S.juniperRoom.id), now: morning))
        let after = S.at(22, 10)
        XCTAssertNil(CrawlRecap.make(of: S.juniper, in: S.world(now: after), for: .venue(S.juniperRoom.id), now: after))
        XCTAssertNil(CrawlRecap.make(of: S.juniper, in: S.world(now: after), for: .venue(S.theLantern.id), now: after))
        // Someone who left has none.
        var changed = world
        let at = changed.rosters[id]!.rsvps.firstIndex { $0.person.id == S.leo.id }!
        changed.rosters[id]!.rsvps[at].status = .left
        XCTAssertNil(recap(for: S.leo, in: changed))
        XCTAssertNil(recap(for: S.noah, in: S.world(at: .atStopTwo), now: S.Moment.atStopTwo.date), "and nobody has one while it's on")
    }

    // MARK: Takes

    func testEveryonesTakeAsTheHostReadsIt() throws {
        let noahs = try XCTUnwrap(recap(for: S.noah))
        XCTAssertEqual(noahs.me, S.noah)
        XCTAssertTrue(noahs.isHost)
        XCTAssertEqual(noahs.mine, CrawlTake(personId: S.noah.id, gut: .loved, favoriteStopId: "s2"))
        XCTAssertEqual(noahs.sides, [
            CrawlRecap.Side(person: S.sam, lovedIt: true, favoriteStopId: "s4"),
            CrawlRecap.Side(person: S.ava, lovedIt: false, favoriteStopId: "s2"),
            CrawlRecap.Side(person: S.jo, lovedIt: false, favoriteStopId: nil),
        ], "in the order they joined; Leo and Maya haven't said")
        XCTAssertEqual(noahs.favorite?.place.name, "Dante")
        XCTAssertNil(noahs.myNightId)
        XCTAssertFalse(noahs.friendsOnly)
    }

    func testAFineOrAMehFromSomeoneElseNeverLeavesTheFunction() throws {
        // Ava said Fine and Jo said Meh. Nobody else is ever handed that.
        for viewer in [S.noah, S.sam, S.leo, S.maya] {
            let theirs = try XCTUnwrap(recap(for: viewer))
            for side in theirs.sides where side.person == S.ava || side.person == S.jo {
                XCTAssertFalse(side.lovedIt, "\(viewer.name) reading \(side.person.name)")
            }
            // A side has no gut to hold: only whether it was a Loved.
            let written = String(reflecting: theirs.sides).lowercased()
            XCTAssertFalse(written.contains("fine"), written)
            XCTAssertFalse(written.contains("meh"), written)
            XCTAssertFalse(theirs.sides.contains { $0.person == viewer }, "their own isn't among the others'")
        }
        // Their own is theirs to read, whatever it was.
        XCTAssertEqual(recap(for: S.ava)?.mine?.gut, .fine)
        XCTAssertEqual(recap(for: S.jo)?.mine?.gut, .meh)
        XCTAssertEqual(recap(for: S.ava)?.sides.map(\.person), [S.noah, S.sam, S.jo])
        XCTAssertEqual(recap(for: S.ava)?.sides.map(\.lovedIt), [true, true, false])
        XCTAssertNil(recap(for: S.maya)?.mine, "Maya hasn't said")
    }

    func testTheFavoriteIsTheStopMostPeoplePickedTheEarlierOneOnATie() {
        let stops = S.westVillage.stops
        func take(_ person: CrawlPerson, _ stop: String?, _ gut: ClipGut = .loved) -> CrawlTake {
            CrawlTake(personId: person.id, gut: gut, favoriteStopId: stop)
        }
        XCTAssertNil(CrawlRecap.favorite(of: [], stops: stops))
        XCTAssertNil(CrawlRecap.favorite(of: [take(S.noah, nil), take(S.sam, nil)], stops: stops), "nobody picked one")
        XCTAssertEqual(CrawlRecap.favorite(of: [take(S.noah, "s3")], stops: stops)?.id, "s3")
        XCTAssertEqual(CrawlRecap.favorite(of: [take(S.noah, "s4"), take(S.sam, "s2")], stops: stops)?.id, "s2", "a tie: the earlier stop")
        XCTAssertEqual(CrawlRecap.favorite(of: [take(S.sam, "s2"), take(S.noah, "s4")], stops: stops)?.id, "s2", "whoever said first")
        XCTAssertEqual(CrawlRecap.favorite(of: [take(S.noah, "s4"), take(S.sam, "s2"), take(S.ava, "s4")], stops: stops)?.id, "s4")
        XCTAssertEqual(CrawlRecap.favorite(of: [take(S.noah, "s1", .meh), take(S.sam, "s1", .fine), take(S.ava, "s3")], stops: stops)?.id, "s1",
                       "a pick counts whatever the gut was")
        XCTAssertNil(CrawlRecap.favorite(of: [take(S.noah, "s9")], stops: stops), "a bar that isn't on the route")
        // The seed: Noah and Ava picked Dante, Sam picked Smalls.
        XCTAssertEqual(CrawlRecap.favorite(of: world.takes[id] ?? [], stops: stops)?.place.name, "Dante")
    }

    func testGivingATake() throws {
        var w = world
        // Maya says how it was, then picks a favorite, then changes her mind.
        XCTAssertEqual(apply(.give(CrawlTake(personId: S.maya.id, gut: .loved)), to: &w), .done)
        XCTAssertEqual(recap(for: S.maya, in: w)?.mine, CrawlTake(personId: S.maya.id, gut: .loved))
        XCTAssertEqual(apply(.give(CrawlTake(personId: S.maya.id, gut: .loved, favoriteStopId: "s4")), to: &w), .done)
        XCTAssertEqual(apply(.give(CrawlTake(personId: S.maya.id, gut: .loved, favoriteStopId: "s4")), to: &w), .unchanged)
        XCTAssertEqual(w.takes[id]?.filter { $0.personId == S.maya.id }.count, 1, "one take each: a second replaces the first")
        XCTAssertEqual(recap(for: S.noah, in: w)?.sides.last, CrawlRecap.Side(person: S.maya, lovedIt: true, favoriteStopId: "s4"))
        XCTAssertEqual(recap(for: S.noah, in: w)?.favorite?.id, "s2", "two each now, and Dante is earlier")
        XCTAssertEqual(apply(.give(CrawlTake(personId: S.maya.id, gut: .meh, favoriteStopId: "s4")), to: &w), .done)
        XCTAssertEqual(recap(for: S.noah, in: w)?.sides.last, CrawlRecap.Side(person: S.maya, lovedIt: false, favoriteStopId: "s4"))
        // A favorite is one of the crawl's own bars, or nothing.
        XCTAssertEqual(apply(.give(CrawlTake(personId: S.leo.id, gut: .fine, favoriteStopId: "s9")), to: &w), .done)
        XCTAssertEqual(w.takes[id]?.last, CrawlTake(personId: S.leo.id, gut: .fine, favoriteStopId: nil))
        // Not someone who was going; not before the night is over.
        XCTAssertEqual(apply(.give(CrawlTake(personId: S.ben.id, gut: .loved)), to: &w), .notOnIt)
        var tonight = S.world(at: .atStopTwo)
        XCTAssertEqual(apply(.give(CrawlTake(personId: S.maya.id, gut: .loved)), to: &tonight, now: S.Moment.atStopTwo.date), .notOpen)
        XCTAssertEqual(tonight, S.world(at: .atStopTwo))
        XCTAssertEqual(apply(.give(CrawlTake(personId: S.maya.id, gut: .loved)), to: &w, now: S.at(18, 20, 0)), .notOpen, "gone")
    }

    // MARK: The roll

    func testTheRollIsByStopThenByTimeEachWithWhoseItIs() throws {
        let noahs = try XCTUnwrap(recap(for: S.noah))
        XCTAssertEqual(noahs.roll.map(\.stop?.place.name), ["Bar Pisellino", "Dante", "Employees Only", "Smalls", nil])
        XCTAssertEqual(noahs.roll.map(\.number), [1, 2, 3, 4, nil])
        XCTAssertEqual(noahs.roll.map { $0.tiles.map(\.owner.firstName) }, [["Noah", "Ava"], ["Jo"], ["Noah"], ["Sam"], ["Ava"]])
        XCTAssertEqual(noahs.roll.map { $0.tiles.map(\.isMine) }, [[true, false], [false], [true], [false], [false]])
        XCTAssertEqual(noahs.roll.last?.id, "along-the-way")
        XCTAssertEqual(noahs.tiles.count, 6)
        XCTAssertEqual(noahs.photosLeft, 28)
        XCTAssertEqual(recap(for: S.maya)?.photosLeft, 30)

        // The order is the rule's, whatever order they were added in.
        let stops = S.westVillage.stops
        let mixed = [photo(1, by: S.noah, at: "s3", minute: 5), photo(2, by: S.sam, at: nil, minute: 1), photo(3, by: S.ava, at: "s1", minute: 9),
                     photo(4, by: S.jo, at: "s1", minute: 2), photo(5, by: S.leo, at: "s9", minute: 0), photo(6, by: S.noah, at: "s1", minute: 2)]
        let rolled = CrawlRecap.roll(photos: mixed, stops: stops)
        XCTAssertEqual(rolled.map(\.stop?.id), ["s1", "s3", nil], "a bar with no photos isn't listed")
        XCTAssertEqual(rolled.map { $0.photos.map(\.id) }, [["p4", "p6", "p3"], ["p1"], ["p5", "p2"]],
                       "by time, then by id; a bar that isn't on the route is along the way")
        XCTAssertEqual(CrawlRecap.roll(photos: mixed.reversed(), stops: stops).map { $0.photos.map(\.id) }, rolled.map { $0.photos.map(\.id) })
        XCTAssertTrue(CrawlRecap.roll(photos: [], stops: stops).isEmpty)
    }

    func testThirtyPhotosEachAndNoMore() {
        var w = world
        XCTAssertEqual(Rules.photosLeft(for: S.noah.id, in: w.photos[id] ?? []), 28, "Noah has two on it already")
        for n in 1...28 { XCTAssertEqual(apply(.addPhoto(photo(n, by: S.noah)), to: &w), .done, "\(n)") }
        XCTAssertEqual(Rules.photosLeft(for: S.noah.id, in: w.photos[id] ?? []), 0)
        XCTAssertEqual(apply(.addPhoto(photo(29, by: S.noah)), to: &w), .rollFull)
        XCTAssertEqual(w.photos[id]?.filter { $0.personId == S.noah.id }.count, CrawlRules.photosEach)
        XCTAssertEqual(recap(for: S.noah, in: w)?.photosLeft, 0)
        // It's each, not all: Maya still has hers.
        XCTAssertEqual(apply(.addPhoto(photo(100, by: S.maya)), to: &w), .done)
        XCTAssertEqual(recap(for: S.maya, in: w)?.photosLeft, 29)
        // Taking one back makes room for one.
        XCTAssertEqual(apply(.takeBack(photoId: "p1", by: S.noah.id), to: &w), .done)
        XCTAssertEqual(apply(.addPhoto(photo(29, by: S.noah)), to: &w), .done)
        XCTAssertEqual(apply(.addPhoto(photo(30, by: S.noah)), to: &w), .rollFull)
    }

    func testAddingAPhoto() {
        var w = world
        XCTAssertEqual(apply(.addPhoto(photo(1, by: S.maya, at: "s2")), to: &w), .done)
        XCTAssertEqual(apply(.addPhoto(photo(1, by: S.maya, at: "s2")), to: &w), .unchanged, "the same photo twice is one photo")
        XCTAssertEqual(apply(.addPhoto(photo(2, by: S.ben)), to: &w), .notOnIt)
        // A bar that isn't on the route: along the way. And it never arrives hidden.
        var odd = photo(3, by: S.maya, at: "s9")
        odd.hiddenAt = morning
        XCTAssertEqual(apply(.addPhoto(odd), to: &w), .done)
        XCTAssertEqual(w.photos[id]?.last, CrawlPhoto(id: "p3", personId: S.maya.id, stopId: nil, takenAt: odd.takenAt, ref: "file-3"))
        XCTAssertEqual(recap(for: S.noah, in: w)?.roll.map { $0.tiles.count }, [2, 2, 1, 1, 2])
        var tonight = S.world(at: .atStopTwo)
        XCTAssertEqual(apply(.addPhoto(photo(4, by: S.maya)), to: &tonight, now: S.Moment.atStopTwo.date), .notOpen,
                       "the roll opens with the recap")
    }

    func testOnlyYourOwnCanBeTakenBack() throws {
        var w = world
        let noahsFirst = try XCTUnwrap(w.photos[id]?.first { $0.personId == S.noah.id })
        XCTAssertEqual(apply(.takeBack(photoId: noahsFirst.id, by: S.sam.id), to: &w), .notYours)
        XCTAssertEqual(apply(.takeBack(photoId: noahsFirst.id, by: S.ben.id), to: &w), .notYours)
        XCTAssertEqual(w, world, "nothing changed")
        XCTAssertEqual(apply(.takeBack(photoId: noahsFirst.id.uppercased(), by: S.noah.id), to: &w), .done)
        XCTAssertEqual(w.photos[id]?.count, 5)
        XCTAssertEqual(apply(.takeBack(photoId: noahsFirst.id, by: S.noah.id), to: &w), .unchanged, "already gone")
        // The host can't take back someone else's either: hiding is the host's, taking back is the owner's.
        let jos = try XCTUnwrap(w.photos[id]?.first { $0.personId == S.jo.id })
        XCTAssertEqual(apply(.takeBack(photoId: jos.id, by: S.noah.id), to: &w), .notYours)
    }

    func testAHiddenPhotoIsOutOfTheRollAndStillItsOwners() throws {
        var w = world
        let jos = try XCTUnwrap(w.photos[id]?.first { $0.personId == S.jo.id })
        // Only the host hides.
        XCTAssertEqual(apply(.hide(photoId: jos.id, by: S.sam.id), to: &w), .notYours)
        XCTAssertEqual(apply(.hide(photoId: jos.id, by: S.jo.id), to: &w), .notYours)
        XCTAssertEqual(apply(.hide(photoId: jos.id, by: S.noah.id), to: &w), .done)
        XCTAssertEqual(apply(.hide(photoId: jos.id, by: S.noah.id), to: &w), .unchanged)
        XCTAssertEqual(apply(.hide(photoId: "nothing", by: S.noah.id), to: &w), .unchanged)
        XCTAssertEqual(w.photos[id]?.count, 6, "it's still kept")
        XCTAssertEqual(w.photos[id]?.first { $0.id == jos.id }?.hiddenAt, morning)
        // Out of the roll for everyone else, the host included.
        for viewer in [S.noah, S.sam, S.ava, S.maya] {
            let theirs = try XCTUnwrap(recap(for: viewer, in: w))
            XCTAssertFalse(theirs.tiles.contains { $0.id == jos.id }, viewer.name)
            XCTAssertEqual(theirs.roll.map(\.stop?.id), ["s1", "s3", "s4", nil], viewer.name)
        }
        // Still Jo's: there to see, counted as one of Jo's thirty, and Jo's to take back.
        let josRecap = try XCTUnwrap(recap(for: S.jo, in: w))
        XCTAssertEqual(josRecap.tiles.first { $0.id == jos.id }?.photo.isHidden, true)
        XCTAssertEqual(josRecap.photosLeft, 29)
        XCTAssertEqual(apply(.takeBack(photoId: jos.id, by: S.jo.id), to: &w), .done)
        XCTAssertEqual(w.photos[id]?.count, 5)
    }

    func testAPhotoGoesUnderTheBarThePlanHadTheCrawlAt() {
        let plan = S.westVillage
        XCTAssertNil(Rules.stopId(forPhotoAt: S.at(16, 19, 59), plan: plan), "before the first bar's time")
        XCTAssertEqual(Rules.stopId(forPhotoAt: S.at(16, 20, 0), plan: plan), "s1")
        XCTAssertEqual(Rules.stopId(forPhotoAt: S.at(16, 21, 14), plan: plan), "s1")
        XCTAssertEqual(Rules.stopId(forPhotoAt: S.at(16, 21, 35), plan: plan), "s2")
        XCTAssertEqual(Rules.stopId(forPhotoAt: S.at(16, 22, 50), plan: plan), "s3")
        XCTAssertEqual(Rules.stopId(forPhotoAt: S.at(17, 0, 20), plan: plan), "s4", "past midnight is still the last bar")
        XCTAssertNil(Rules.stopId(forPhotoAt: S.at(17, 2, 45), plan: plan), "once the night is over by the clock")
        XCTAssertNil(Rules.stopId(forPhotoAt: S.at(9, 12), plan: plan), "a photo from another week")
    }

    // MARK: Whose night is in

    func testTheCrawlKeepsWhichNightEachPersonSaved() throws {
        var w = world
        XCTAssertEqual(w.nights, [:], "nobody has a night until they save one themselves")
        XCTAssertEqual(apply(.savedNight(personId: S.leo.id, nightId: "night-leo"), to: &w), .done)
        XCTAssertEqual(apply(.savedNight(personId: S.leo.id, nightId: "night-leo"), to: &w), .unchanged)
        XCTAssertEqual(w.nights[id], [CrawlSavedNight(personId: S.leo.id, nightId: "night-leo", savedAt: morning)])
        // Leo said nothing about how it was: his side is in all the same, and that's all anyone reads.
        XCTAssertEqual(recap(for: S.noah, in: w)?.sides.last, CrawlRecap.Side(person: S.leo, lovedIt: false))
        XCTAssertEqual(recap(for: S.leo, in: w)?.myNightId, "night-leo")
        XCTAssertNil(recap(for: S.noah, in: w)?.myNightId, "a night's id is only ever its owner's to hold")
        // Saved again (they deleted it and logged it afresh): the newer one.
        XCTAssertEqual(apply(.savedNight(personId: S.leo.id, nightId: "night-leo-2"), to: &w), .done)
        XCTAssertEqual(w.nights[id]?.map(\.nightId), ["night-leo-2"])
        XCTAssertEqual(apply(.savedNight(personId: S.leo.id, nightId: "  "), to: &w), .unchanged)
        XCTAssertEqual(apply(.savedNight(personId: S.ben.id, nightId: "night-ben"), to: &w), .notOnIt)
        XCTAssertEqual(w.plans, world.plans, "and nothing here wrote a night for anyone: the crawl is as it was")
    }

    func testWhoWasThereIsWhoDidSomethingNeverWhoOnlySaidYes() throws {
        XCTAssertEqual(recap(for: S.noah)?.there, [S.noah, S.sam, S.ava, S.jo, S.leo], "Maya said yes and never tapped")
        XCTAssertEqual(recap(for: S.maya)?.there, [S.maya, S.noah, S.sam, S.ava, S.jo, S.leo], "the viewer first: it's their card")
        var w = world
        apply(.addPhoto(photo(1, by: S.maya)), to: &w)
        XCTAssertEqual(recap(for: S.noah, in: w)?.there, [S.noah, S.sam, S.ava, S.jo, S.leo, S.maya], "a photo says she was there")
    }

    // MARK: A bar's crawl

    func testOnABarsCrawlTheRecapIsFriendsOnly() throws {
        let after = S.at(22, 10)
        var w = S.world(now: after)
        for (n, person) in [S.noah, S.sam, S.jordan, S.nia].enumerated() {
            XCTAssertEqual(apply(.give(CrawlTake(personId: person.id, gut: .loved, favoriteStopId: n == 0 ? "s1" : "s5")), to: &w,
                                 plan: S.juniper, now: after), .done)
            XCTAssertEqual(apply(.addPhoto(CrawlPhoto(id: "j\(n)", personId: person.id, stopId: "s1", takenAt: S.at(21, 19, 10 + n),
                                                      ref: "file-j\(n)")), to: &w, plan: S.juniper, now: after), .done)
        }
        // Sam follows Noah and Ava: Jordan's and Nia's sides and photos are never handed to Sam.
        let sams = try XCTUnwrap(recap(for: S.sam, in: w, plan: S.juniper, now: after))
        XCTAssertTrue(sams.friendsOnly)
        XCTAssertEqual(sams.sides.map(\.person), [S.noah])
        XCTAssertEqual(sams.tiles.map(\.owner), [S.noah, S.sam])
        XCTAssertEqual(sams.there, [S.sam, S.noah])
        XCTAssertEqual(sams.favorite?.id, "s5", "the favorite is everyone's picks, as a name and nothing more")
        XCTAssertEqual(sams.plan.token, "", "and a guest never holds the link's code")
        let jordans = try XCTUnwrap(recap(for: S.jordan, in: w, plan: S.juniper, now: after))
        XCTAssertEqual(jordans.sides.map(\.person), [S.nia])
        XCTAssertEqual(jordans.tiles.map(\.owner), [S.jordan, S.nia])

        // Whoever set it up sees what the bar sees plus friends: the one value.
        XCTAssertEqual(CrawlVisibility.organizerOfABarsCrawlSees, .asTheBar)
        let noahs = try XCTUnwrap(recap(for: S.noah, in: w, plan: S.juniper, now: after))
        XCTAssertTrue(noahs.isHost)
        XCTAssertEqual(noahs.sides.map(\.person), [S.sam])
        XCTAssertEqual(noahs.tiles.map(\.owner), [S.noah, S.sam])
        let everyone = try XCTUnwrap(recap(for: S.noah, in: w, plan: S.juniper, now: after, rule: .everyone))
        XCTAssertEqual(everyone.sides.map(\.person), [S.sam, S.jordan, S.nia], "the other reading, one value away")
        XCTAssertEqual(everyone.tiles.map(\.owner), [S.noah, S.sam, S.jordan, S.nia])
        XCTAssertEqual(recap(for: S.sam, in: w, plan: S.juniper, now: after, rule: .everyone)?.sides.map(\.person), [S.noah],
                       "and it changes nothing for a guest")
    }

    // MARK: What the phone shows at once

    func testWhatIsShownAtOnceIsWhatTheRulesThenSay() throws {
        var w = world
        let mayas = try XCTUnwrap(recap(for: S.maya))
        // A take.
        let take = CrawlTake(personId: S.maya.id, gut: .fine, favoriteStopId: "s3")
        apply(.give(take), to: &w)
        XCTAssertEqual(mayas.after(.give(take), now: morning), recap(for: S.maya, in: w))
        // A photo.
        let added = photo(1, by: S.maya, at: "s2", minute: 100)
        let shown = mayas.after(.give(take), now: morning).after(.addPhoto(added), now: morning)
        apply(.addPhoto(added), to: &w)
        let kept = try XCTUnwrap(recap(for: S.maya, in: w))
        XCTAssertEqual(shown.roll, kept.roll)
        XCTAssertEqual(shown.photosLeft, 29)
        XCTAssertEqual(Set(shown.tiles.map(\.id)), Set(kept.tiles.map(\.id)))
        // Taking it back.
        let back = shown.after(.takeBack(photoId: "p1", by: S.maya.id), now: morning)
        apply(.takeBack(photoId: "p1", by: S.maya.id), to: &w)
        XCTAssertEqual(back.roll, recap(for: S.maya, in: w)?.roll)
        XCTAssertEqual(back.photosLeft, 30)
        // A saved night.
        XCTAssertEqual(mayas.after(.savedNight(personId: S.maya.id, nightId: "n1"), now: morning).myNightId, "n1")

        // What isn't theirs to do shows nothing.
        let noahsFirst = try XCTUnwrap(world.photos[id]?.first)
        XCTAssertEqual(mayas.after(.takeBack(photoId: noahsFirst.id, by: S.maya.id), now: morning), mayas)
        XCTAssertEqual(mayas.after(.hide(photoId: noahsFirst.id, by: S.maya.id), now: morning), mayas, "only the host hides")
        XCTAssertEqual(mayas.after(.give(CrawlTake(personId: S.noah.id, gut: .meh)), now: morning), mayas, "nobody speaks for someone else")

        // The host hides Jo's: gone from his roll at once. His own stays in front of him, marked.
        let noahs = try XCTUnwrap(recap(for: S.noah))
        let jos = try XCTUnwrap(world.photos[id]?.first { $0.personId == S.jo.id })
        var hidden = world
        apply(.hide(photoId: jos.id, by: S.noah.id), to: &hidden)
        XCTAssertEqual(noahs.after(.hide(photoId: jos.id, by: S.noah.id), now: morning), recap(for: S.noah, in: hidden))
        apply(.hide(photoId: noahsFirst.id, by: S.noah.id), to: &hidden)
        XCTAssertEqual(noahs.after(.hide(photoId: jos.id, by: S.noah.id), now: morning).after(.hide(photoId: noahsFirst.id, by: S.noah.id), now: morning),
                       recap(for: S.noah, in: hidden))
    }

    func testAFirstPickShowsAsTheFavoriteUntilTheStoreAnswers() throws {
        var w = world
        w.takes[id] = []
        let mayas = try XCTUnwrap(recap(for: S.maya, in: w))
        XCTAssertNil(mayas.favorite)
        XCTAssertEqual(mayas.after(.give(CrawlTake(personId: S.maya.id, gut: .loved, favoriteStopId: "s4")), now: morning).favorite?.id, "s4")
        // With picks already in, the phone doesn't guess: it can't see how many picked what.
        let seeded = try XCTUnwrap(recap(for: S.maya))
        XCTAssertEqual(seeded.after(.give(CrawlTake(personId: S.maya.id, gut: .loved, favoriteStopId: "s4")), now: morning).favorite?.id, "s2")
    }

    // MARK: It goes with the plan

    func testARecapGoesWithItsPlan() {
        var w = world
        w.forgetGoneRecaps(now: S.at(18, 19, 59))
        XCTAssertEqual(w, world, "a minute short of two days after it started")
        w.forgetGoneRecaps(now: S.at(18, 20, 0))
        XCTAssertNil(w.photos[id])
        XCTAssertNil(w.takes[id])
        // One whose plan is missing altogether goes too.
        w.photos["nothing"] = [photo(1, by: S.noah)]
        w.nights["nothing"] = [CrawlSavedNight(personId: S.noah.id, nightId: "n", savedAt: morning)]
        w.forgetGoneRecaps(now: morning)
        XCTAssertNil(w.photos["nothing"])
        XCTAssertNil(w.nights["nothing"])
    }
}
