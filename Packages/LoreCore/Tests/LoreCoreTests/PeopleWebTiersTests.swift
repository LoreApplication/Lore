import XCTest
@testable import LoreCore

/// "Your web grows with you" (PeopleWebTiers.swift): the tier lines, the high-water mark, the
/// profile's order at each tier, the importer's one moment, and the line after logging.
final class PeopleWebTiersTests: XCTestCase {

    private func row(_ name: String, _ nights: Int, kind: PeopleRowKind = .lore) -> PeopleRow {
        PeopleRow(id: "u:" + name.lowercased(), userId: kind == .notOnLore ? nil : name.lowercased(), name: name,
                  kind: kind, nightsTogether: nights, lastNightAt: "2026-12-12")
    }

    private func person(_ name: String, _ nights: Int, last: String = "2026-12-12") -> WebPerson {
        WebPerson(key: "u:" + name.lowercased(), name: name, nights: nights, lastDate: last, userId: name.lowercased())
    }

    private func web(_ list: [WebPerson]) -> [String: WebPerson] {
        Dictionary(list.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func tonight(_ names: [String]) -> [WebNightPerson] {
        names.map { WebNightPerson(key: "u:" + $0.lowercased(), name: $0, userId: $0.lowercased()) }
    }

    // MARK: Tier lines

    func testStandardTierLines() {
        let t = WebTierThresholds.standard
        XCTAssertEqual([t.table, t.orbit, t.sky], [2, 5, 15])
        XCTAssertEqual(t.tier(count: 0), .twoOfYou)
        XCTAssertEqual(t.tier(count: 1), .twoOfYou)
        XCTAssertEqual(t.tier(count: 2), .table)
        XCTAssertEqual(t.tier(count: 4), .table)
        XCTAssertEqual(t.tier(count: 5), .orbit)
        XCTAssertEqual(t.tier(count: 14), .orbit)
        XCTAssertEqual(t.tier(count: 15), .sky)
        XCTAssertEqual(t.tier(count: 400), .sky)
    }

    func testTierLinesComeFromAlgoParams() throws {
        let json = #"[{"key":"web_tier_2","value":3},{"key":"web_tier_3","value":"8"},{"key":"web_tier_4","value":20},{"key":"other","value":1}]"#
        let t = WebTierThresholds.from(algoParamsResponse: Data(json.utf8))
        XCTAssertEqual(t, WebTierThresholds(table: 3, orbit: 8, sky: 20))
        XCTAssertEqual(t.tier(count: 2), .twoOfYou)
        XCTAssertEqual(t.tier(count: 19), .orbit)
        XCTAssertEqual(WebTierThresholds.keys, ["web_tier_2", "web_tier_3", "web_tier_4"])
    }

    func testMissingOrBadRowsKeepTheAppDefaults() {
        XCTAssertEqual(WebTierThresholds.from(algoParamsResponse: Data("nope".utf8)), .standard)
        XCTAssertEqual(WebTierThresholds.from(algoParamsResponse: Data("[]".utf8)), .standard)
        let bools = #"[{"key":"web_tier_2","value":true}]"#
        XCTAssertEqual(WebTierThresholds.from(algoParamsResponse: Data(bools.utf8)), .standard)
        XCTAssertEqual(WebTierThresholds(algoParams: ["web_tier_3": .nan]), .standard)
    }

    func testTierLinesStayInOrder() {
        let t = WebTierThresholds(table: 9, orbit: 3, sky: 1)
        XCTAssertEqual([t.table, t.orbit, t.sky], [9, 10, 11])
        XCTAssertEqual(WebTierThresholds(table: 0, orbit: 5, sky: 15).table, 2)
    }

    func testTierCountsPeopleWithANightTogether() {
        let rows = [row("Sam", 3), row("Leo", 1, kind: .notOnLore), row("Theo", 2, kind: .privateAccount),
                    row("Dana", 0), row("You", 9, kind: .you), row("Sam", 3)]
        XCTAssertEqual(PeopleWeb.tierPeople(rows).map(\.name), ["Sam", "Leo", "Theo"])
        XCTAssertEqual(PeopleWeb.tier(people: rows), .table)
        XCTAssertEqual(PeopleWeb.tier(people: [row("Dana", 0)]), .twoOfYou)
    }

    func testTierWordsNeverCountOrLevel() {
        for tier in WebTier.allCases {
            for words in [tier.name, tier.arrivalLine ?? ""] {
                XCTAssertNil(words.rangeOfCharacter(from: .decimalDigits), words)
                XCTAssertFalse(words.lowercased().contains("level"), words)
                XCTAssertFalse(words.lowercased().contains("progress"), words)
            }
        }
        XCTAssertEqual(WebTier.allCases.map(\.name), ["Two of you", "Your table", "Your orbit", "Your sky"])
    }

    // MARK: Never back down

    func testShownTierNeverStepsBackDown() {
        XCTAssertEqual(WebTierMark.shown(computed: .twoOfYou, seen: 3), .orbit)
        XCTAssertEqual(WebTierMark.shown(computed: .sky, seen: 2), .sky)
        XCTAssertEqual(WebTierMark.shown(computed: .table, seen: nil), .table)
        XCTAssertEqual(WebTierMark.shown(computed: .table, seen: 9), .table, "a bad stored value is ignored")
    }

    func testTheMarkOnlyGoesUp() {
        XCTAssertEqual(WebTierMark.raised(nil, to: .table), 2)
        XCTAssertEqual(WebTierMark.raised(3, to: .table), 3)
        XCTAssertEqual(WebTierMark.raised(3, to: .sky), 4)
        XCTAssertEqual(WebTierMark.merged(local: 2, server: 4), 4)
        XCTAssertEqual(WebTierMark.merged(local: 3, server: nil), 3)
        XCTAssertEqual(WebTierMark.merged(local: nil, server: 1), 1)
        XCTAssertNil(WebTierMark.merged(local: nil, server: nil))
        XCTAssertEqual(WebTierMark.merged(local: 7, server: 2), 2)
    }

    func testAnUnlockShowsOnceAndOnlyTheLastTier() {
        XCTAssertEqual(WebTierMark.unlock(before: .twoOfYou, after: .table, seen: nil), .table)
        XCTAssertNil(WebTierMark.unlock(before: .twoOfYou, after: .table, seen: 2), "already seen")
        XCTAssertNil(WebTierMark.unlock(before: .orbit, after: .orbit, seen: nil))
        XCTAssertEqual(WebTierMark.unlock(before: .twoOfYou, after: .sky, seen: 1), .sky, "two tiers at once: the last")
        XCTAssertNil(WebTierMark.unlock(before: .table, after: .orbit, seen: 4))
    }

    // MARK: Profile order

    func testProfileOrderAtEachTier() {
        XCTAssertEqual(ProfileSectionOrder.sections(tier: .twoOfYou, hasPeople: true, hasNights: true),
                       [.topNight, .topTenList, .nights, .people])
        XCTAssertEqual(ProfileSectionOrder.sections(tier: .table, hasPeople: true, hasNights: true),
                       [.topNight, .topTenList, .people, .nights])
        XCTAssertEqual(ProfileSectionOrder.sections(tier: .orbit, hasPeople: true, hasNights: true),
                       [.topTenStrip, .people, .nights])
        XCTAssertEqual(ProfileSectionOrder.sections(tier: .sky, hasPeople: true, hasNights: true),
                       [.topTenStrip, .people, .nights])
    }

    func testNightsComeFirstAtEveryTier() {
        for tier in WebTier.allCases {
            let order = ProfileSectionOrder.sections(tier: tier, hasPeople: true, hasNights: true)
            XCTAssertNotEqual(order.first, .people, "\(tier)")
            XCTAssertTrue(order.first == .topNight || order.first == .topTenStrip, "\(tier)")
        }
    }

    func testABrandNewUserSeesNoPeople() {
        XCTAssertEqual(ProfileSectionOrder.sections(tier: .twoOfYou, hasPeople: false, hasNights: false), [.nights])
        XCTAssertEqual(ProfileSectionOrder.sections(tier: .twoOfYou, hasPeople: false, hasNights: true),
                       [.topNight, .topTenList, .nights])
        XCTAssertFalse(ProfileSectionOrder.sections(tier: .sky, hasPeople: false, hasNights: true).contains(.people))
    }

    // MARK: Layouts

    func testTwoOfYouIsTwoFacesAndALine() {
        let l = PeopleWeb.layout(people: [row("Sam", 9), row("Ava", 1), row("Dana", 0)], tier: .twoOfYou, width: 385)
        XCTAssertEqual(l.tier, .twoOfYou)
        XCTAssertEqual(l.nodes.map(\.id), ["u:sam"])
        XCTAssertEqual(l.center.x, 385 / 2 - 62, accuracy: 0.001)
        XCTAssertEqual(l.nodes[0].center.x, 385 / 2 + 62, accuracy: 0.001)
        XCTAssertEqual(l.nodes[0].center.y, l.center.y, accuracy: 0.001)
        XCTAssertEqual(l.nodes[0].diameter, 50, accuracy: 0.001)
        XCTAssertEqual(l.drawnHeight, 150, accuracy: 0.001)
        XCTAssertEqual(PeopleWeb.drawnRings(.twoOfYou), 0)
        XCTAssertEqual(l.turned(at: 500), l, "the pair stays still")
    }

    func testATableIsACloseClusterWithNoRing() {
        let l = PeopleWeb.layout(people: [row("Sam", 10), row("Ava", 3), row("Jake", 1), row("Dana", 0)],
                                 tier: .table, width: 345, pad: 16)
        XCTAssertEqual(l.nodes.map(\.id), ["u:sam", "u:ava", "u:jake"], "no one with no nights yet")
        for n in l.nodes {
            XCTAssertEqual(hypot(n.center.x - l.center.x, n.center.y - l.center.y), 66, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(n.diameter, 34)
            XCTAssertLessThanOrEqual(n.diameter, 50)
        }
        XCTAssertEqual(l.nodes[0].angle, -60, accuracy: 0.001)
        XCTAssertEqual(l.drawnHeight, 2 * (66 + 25 + 16), accuracy: 0.001)
        XCTAssertEqual(PeopleWeb.drawnRings(.table), 0)
    }

    func testYourOrbitIsOneRingFromTheTop() {
        let people = (1...8).map { row("P\($0)", $0) }
        let l = PeopleWeb.layout(people: people, tier: .orbit, width: 377)
        XCTAssertEqual(l.nodes.count, 8)
        XCTAssertEqual(l.nodes[0].id, "u:p8", "closest first, at the top")
        XCTAssertEqual(l.nodes[0].angle, -90, accuracy: 0.001)
        for n in l.nodes {
            XCTAssertEqual(hypot(n.center.x - l.center.x, n.center.y - l.center.y), 128, accuracy: 0.001)
            XCTAssertLessThanOrEqual(n.diameter, 44)
            XCTAssertGreaterThanOrEqual(n.diameter, 30)
        }
        XCTAssertEqual(PeopleWeb.drawnRings(.orbit), 1)
        XCTAssertEqual(PeopleWeb.drawnRings(.sky), 3)
        // Faces turn clockwise, 240 s a turn.
        let moved = l.turned(at: 60)
        XCTAssertEqual(moved.nodes[0].angle, -90 + 90, accuracy: 0.001)
    }

    func testYourSkyIsTodaysWeb() {
        let people = (1...20).map { row("P\($0)", $0 % 6 + 1) }
        XCTAssertEqual(PeopleWeb.layout(people: people, tier: .sky, width: 353),
                       PeopleWeb.layout(people: people, privateCount: 0, width: 353))
    }

    // MARK: After logging

    func testTheRankCountsUpIntoPlace() {
        XCTAssertEqual(RankMomentCopy.countSteps(position: 2, total: 14), [7, 6, 5, 4, 3, 2])
        XCTAssertEqual(RankMomentCopy.countSteps(position: 13, total: 14), [14, 13])
        XCTAssertEqual(RankMomentCopy.countSteps(position: 1, total: 1), [1])
        XCTAssertEqual(RankMomentCopy.detailLine(score: "9.4", justUnder: RankMomentCopy.justUnder("Summer Friday at Westlight")),
                       "9.4 · just under Summer Friday at Westlight")
        XCTAssertEqual(RankMomentCopy.detailLine(score: nil, justUnder: nil), nil)
        XCTAssertNil(RankMomentCopy.justUnder("  "))
        XCTAssertEqual(RankMomentCopy.savedLine(date: "2026-12-19"), "saved · Sat,\u{00A0}Dec\u{00A0}19")
        XCTAssertEqual(RankMomentCopy.neighbours(position: 3, total: 14), [2, 3, 4])
        XCTAssertEqual(RankMomentCopy.neighbours(position: 1, total: 1), [1])
    }

    func testANewTableArrives() throws {
        let m = try XCTUnwrap(WebMoment.make(before: web([person("Sam", 9)]), tonight: tonight(["Sam", "Jake"]),
                                             date: "2026-12-19", seen: 1))
        XCTAssertEqual(m.kind, .newTier(.table))
        XCTAssertEqual(m.title, "It\u{2019}s a table now")
        XCTAssertEqual(m.subtitle, "Jake joined you and Sam")
        XCTAssertTrue(m.isUnlock)
        XCTAssertEqual(m.tierBefore, .twoOfYou)
        XCTAssertEqual(m.tierAfter, .table)
        XCTAssertEqual(m.joinedKeys, ["u:jake"])
    }

    func testYourFirstRing() throws {
        let before = web([person("Sam", 10), person("Ava", 4), person("Jake", 3), person("Theo", 2)])
        let m = try XCTUnwrap(WebMoment.make(before: before, tonight: tonight(["Sam", "Ben"]), date: "2026-12-19", seen: 2))
        XCTAssertEqual(m.kind, .newTier(.orbit))
        XCTAssertEqual(m.title, "Your first ring")
        XCTAssertEqual(m.subtitle, "Ben joined, and everyone found a place around you")
    }

    func testYourWholeSky() throws {
        let before = web((1...14).map { person("P\($0)", 2) })
        let m = try XCTUnwrap(WebMoment.make(before: before, tonight: tonight(["Noor"]), date: "2026-12-19", seen: 3))
        XCTAssertEqual(m.kind, .newTier(.sky))
        XCTAssertEqual(m.title, "Your whole sky")
        XCTAssertEqual(m.subtitle, "Noor joined. Closer to the middle means more nights together")
    }

    func testAnUnlockAlreadySeenIsJustSomeoneJoining() throws {
        let m = try XCTUnwrap(WebMoment.make(before: web([person("Sam", 9)]), tonight: tonight(["Sam", "Jake"]),
                                             date: "2026-12-19", seen: 2))
        XCTAssertEqual(m.kind, .joined)
        XCTAssertEqual(m.title, "Jake joined your web")
        XCTAssertEqual(m.subtitle, "You and Sam: 10 nights")
    }

    func testSomeoneNewJoined() throws {
        let before = web([person("Sam", 11), person("Ava", 5), person("Ben", 4), person("Jake", 3), person("Nina", 2)])
        let m = try XCTUnwrap(WebMoment.make(before: before, tonight: tonight(["Sam", "Jules"]), date: "2026-12-19", seen: 3))
        XCTAssertEqual(m.kind, .joined)
        XCTAssertEqual(m.title, "Jules joined your web")
        XCTAssertEqual(m.subtitle, "You and Sam: 12 nights")
        XCTAssertFalse(m.isUnlock)
        let alone = try XCTUnwrap(WebMoment.make(before: before, tonight: tonight(["Jules", "Max"]), date: "2026-12-19", seen: 3))
        XCTAssertEqual(alone.title, "Jules and Max joined your web")
        XCTAssertNil(alone.subtitle)
    }

    func testAnotherOneWithOneFriend() throws {
        let m = try XCTUnwrap(WebMoment.make(before: web([person("Sam", 8)]), tonight: tonight(["Sam"]),
                                             date: "2026-12-19", seen: 1))
        XCTAssertEqual(m.kind, .same)
        XCTAssertEqual(m.title, "Another one with Sam")
        XCTAssertEqual(m.subtitle, "9 nights together")
        XCTAssertTrue(m.showsWeb)
        XCTAssertEqual(m.tonightKeys, ["u:sam"])
    }

    func testAnotherOneWithTheSamePeople() throws {
        let before = web([person("Sam", 12), person("Ben", 13), person("Ava", 2)])
        let m = try XCTUnwrap(WebMoment.make(before: before, tonight: tonight(["Sam", "Ben"]), date: "2026-12-19", seen: 2))
        XCTAssertEqual(m.kind, .same)
        XCTAssertEqual(m.title, "Another one with Sam and Ben")
        XCTAssertEqual(m.subtitle, "You and Ben: 14 nights")
    }

    func testSomeoneMovedCloserOnceThereAreRings() throws {
        let before = web([person("Sam", 4), person("Ava", 3), person("Jake", 2), person("Theo", 1), person("Nina", 1)])
        let m = try XCTUnwrap(WebMoment.make(before: before, tonight: tonight(["Sam"]), date: "2026-12-19", seen: 3))
        XCTAssertEqual(m.kind, .movedCloser)
        XCTAssertEqual(m.title, "Sam moved closer")
        XCTAssertEqual(m.subtitle, "You and Sam: 5 nights")
        // At a table there are no rings to move between: the same people again.
        let table = try XCTUnwrap(WebMoment.make(before: web([person("Sam", 1), person("Ava", 2)]), tonight: tonight(["Sam"]),
                                                 date: "2026-12-19", seen: 2))
        XCTAssertEqual(table.kind, .same)
        XCTAssertEqual(table.subtitle, "2 nights together")
    }

    func testASoloNightHasNoWeb() throws {
        let m = try XCTUnwrap(WebMoment.make(before: web([person("Sam", 9)]), tonight: [], date: "2026-12-19", seen: 1))
        XCTAssertEqual(m.kind, .solo)
        XCTAssertEqual(m.title, "A night of your own")
        XCTAssertEqual(m.subtitle, "Where it sits in your nights")
        XCTAssertFalse(m.showsWeb)
        XCTAssertEqual(m.tierAfter, .twoOfYou)
    }

    func testTheWebUnderTheRankNeverShrinks() throws {
        // Nights were deleted: one person left, but you'd reached your orbit.
        let m = try XCTUnwrap(WebMoment.make(before: web([person("Sam", 3)]), tonight: tonight(["Sam"]),
                                             date: "2026-12-19", seen: 3))
        XCTAssertEqual(m.tierBefore, .orbit)
        XCTAssertEqual(m.tierAfter, .orbit)
        XCTAssertEqual(m.markTier, .orbit)
    }

    func testNoMomentCopySaysStayedIn() throws {
        for names in [[], ["Sam"], ["Sam", "Jake"]] {
            let m = try XCTUnwrap(WebMoment.make(before: web([person("Sam", 2)]), tonight: tonight(names),
                                                 date: "2026-12-19", seen: nil))
            XCTAssertFalse((m.title + (m.subtitle ?? "")).lowercased().contains("stayed in"))
        }
    }

    func testNames() {
        XCTAssertEqual(WebMomentCopy.names([]), "")
        XCTAssertEqual(WebMomentCopy.names(["Sam"]), "Sam")
        XCTAssertEqual(WebMomentCopy.names(["Sam", "Ben"]), "Sam and Ben")
        XCTAssertEqual(WebMomentCopy.names(["Sam", "Ben", "Ava"]), "Sam, Ben and Ava")
        XCTAssertEqual(WebMomentCopy.names(["Sam", "Ben", "Ava", "Jo", "Max"]), "Sam, Ben, Ava and 2 more")
    }

    // MARK: Importers

    func testImportersGetNoUnlocks() {
        XCTAssertNil(WebMoment.make(before: web([person("Sam", 9)]), tonight: tonight(["Sam", "Jake"]),
                                    date: "2026-12-19", seen: nil, importing: true))
    }

    func testImportSetsTheTierDirectly() {
        XCTAssertEqual(WebTierMark.afterImport(computed: .sky, seen: nil), 4)
        XCTAssertEqual(WebTierMark.afterImport(computed: .table, seen: 3), 3)
        // Every tier under it counts as seen: nothing replays on the next night.
        XCTAssertNil(WebTierMark.unlock(before: .orbit, after: .sky, seen: WebTierMark.afterImport(computed: .sky, seen: nil)))
    }

    func testTheImportMomentShowsOnceAndIsSkippable() {
        XCTAssertTrue(WebImportMoment.shows(keptNights: 40, people: 25, alreadyShown: false))
        XCTAssertFalse(WebImportMoment.shows(keptNights: 40, people: 25, alreadyShown: true))
        XCTAssertFalse(WebImportMoment.shows(keptNights: 0, people: 25, alreadyShown: false))
        XCTAssertFalse(WebImportMoment.shows(keptNights: 3, people: 0, alreadyShown: false))
        XCTAssertEqual(WebImportMoment.title(nights: 40), "Your web, from 40 nights")
        XCTAssertEqual(WebImportMoment.title(nights: 1), "Your web, from 1 night")
        XCTAssertEqual(WebImportMoment.skip, "Skip")
        XCTAssertEqual(WebImportMoment.next, "Continue")
    }

    // MARK: Counting on the phone

    func testTallyCountsEachPersonOnceANight() {
        let sam = SBFriend(id: "SAM-ID", username: "sam", displayName: "Sam Okafor", avatarUrl: nil)
        let nights = [
            Evening(id: "n1", title: "WV Holiday Bar Crawl", person: "Sam Okafor and Leo", date: "2026-12-12", stopIds: []),
            Evening(id: "n2", title: "Dante", person: "", date: "2026-12-05", stopIds: []),
            Evening(id: "n3", title: "Bar Pisellino", person: "Leo", date: "2026-11-21", stopIds: []),
        ]
        let tags = ["n1": [NightTag(friend: sam, stopId: nil), NightTag(friend: sam, stopId: "s1")],
                    "n2": [NightTag(friend: sam, stopId: nil)]]
        let all = WebTally.people(evenings: nights, nightTags: tags)
        XCTAssertEqual(all["u:sam-id"]?.nights, 2)
        XCTAssertEqual(all["u:sam-id"]?.name, "Sam")
        XCTAssertEqual(all["u:sam-id"]?.lastDate, "2026-12-12")
        XCTAssertEqual(all["n:leo"]?.nights, 2)
        XCTAssertNil(all["n:leo"]?.userId)
        XCTAssertEqual(all.count, 2)
        let before = WebTally.people(evenings: nights, nightTags: tags, excluding: "N1")
        XCTAssertEqual(before["u:sam-id"]?.nights, 1)
        XCTAssertEqual(before["n:leo"]?.nights, 1)
    }

    // MARK: Someone else's web, and empty rings (Noah, Dec 24)

    func testSomeoneElsesWebGrowsWithTheirPeopleYouAmongThem() {
        let you = row("You", 1, kind: .you)
        func others(_ n: Int) -> [PeopleRow] { (0..<n).map { row("P\($0)", 1) } }
        XCTAssertEqual(PeopleWeb.friendTier(people: [you]), .twoOfYou)
        XCTAssertEqual(PeopleWeb.friendTier(people: [you] + others(1)), .table)
        XCTAssertEqual(PeopleWeb.friendTier(people: [you] + others(4)), .orbit)
        XCTAssertEqual(PeopleWeb.friendTier(people: [you] + others(14)), .sky)
        XCTAssertEqual(PeopleWeb.friendTier(people: []), .sky, "only private accounts: their bubble's ring")
        let pair = PeopleWeb.layout(people: [you], tier: .twoOfYou, width: 390, withYou: true)
        XCTAssertEqual(pair.nodes.map(\.id), [you.id])
        XCTAssertEqual(pair.visibleRings, [])
        XCTAssertTrue(PeopleWeb.layout(people: [you], tier: .twoOfYou, width: 390).nodes.isEmpty, "never on your own")
    }

    // MARK: People opens on the web (Noah and Ben, Dec 28)

    /// Your own web always has someone on it: with only follows, they go round the sky's outer ring.
    func testYourWebNeverDrawsYouAlone() {
        let follows = [row("Dana", 0), row("Omar", 0)]
        for tier in [WebTier.twoOfYou, .table, .orbit, .sky] {
            let drawn = PeopleWeb.ownTier(tier, people: follows)
            XCTAssertEqual(drawn, .sky)
            XCTAssertEqual(PeopleWeb.layout(people: follows, tier: drawn, width: 377).nodes.count, 2)
            XCTAssertEqual(PeopleWeb.ownTier(tier, people: follows + [row("Sam", 1)]), tier)
            XCTAssertFalse(PeopleWeb.layout(people: follows + [row("Sam", 1)], tier: tier, width: 377).nodes.isEmpty)
        }
    }

    func testTheSmallButtonSaysWhatItShows() {
        XCTAssertEqual(PeopleWebCopy.switchTitle(showsList: false), "List")
        XCTAssertEqual(PeopleWebCopy.switchTitle(showsList: true), "Web")
        XCTAssertEqual(PeopleWebCopy.tierCaption(.twoOfYou), "", "one face has nothing to compare with")
        XCTAssertEqual(PeopleWebCopy.tierCaption(.twoOfYou, privateCount: 2), "and 2 private")
        XCTAssertEqual(PeopleWebCopy.tierCaption(.table, privateCount: 3), "bigger faces, more nights together\nand 3 private")
    }

    func testARingShowsOnlyWithSomeoneOnIt() {
        func rings(_ people: [PeopleRow], privateCount: Int = 0) -> [Int] {
            PeopleWeb.layout(people: people, privateCount: privateCount, width: 390).visibleRings
        }
        XCTAssertEqual(rings([]), [])
        XCTAssertEqual(rings([row("Ava", 1)]), [2])
        XCTAssertEqual(rings([row("Ava", 1), row("Sam", 6)]), [0, 2])
        XCTAssertEqual(rings([row("Ava", 1), row("Sam", 6), row("Jess", 3)]), [0, 1, 2])
        XCTAssertEqual(rings([row("Sam", 6)], privateCount: 2), [0, 2])
        XCTAssertEqual(PeopleWeb.layout(people: (0..<5).map { row("P\($0)", 2) }, tier: .orbit, width: 390).visibleRings, [0])
        XCTAssertEqual(PeopleWeb.layout(people: [row("Ava", 1), row("Sam", 2)], tier: .table, width: 390).visibleRings, [])
    }
}
