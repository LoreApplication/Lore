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
        // More nights: nearer and bigger, each at their own distance.
        XCTAssertEqual(l.nodes[0].center.distance(to: l.center), 64, accuracy: 0.001)
        XCTAssertEqual(l.nodes[0].diameter, 50, accuracy: 0.001)
        XCTAssertEqual(l.nodes[1].center.distance(to: l.center), 78, accuracy: 0.001)
        XCTAssertEqual(l.nodes[2].center.distance(to: l.center), 82, accuracy: 0.001)
        XCTAssertEqual(l.nodes[2].diameter, 35.6, accuracy: 0.001)
        XCTAssertEqual(l.nodes[0].angle, -60, accuracy: 0.001)
        XCTAssertEqual(l.drawnHeight, 2 * (84 + 17 + 16), accuracy: 0.001)
        XCTAssertEqual(PeopleWeb.drawnRings(.table), 0)
    }

    /// Noah, Dec 29: everyone was at one distance (128) whatever their nights.
    func testYourOrbitPutsWhoYouGoOutWithMostClosest() {
        let people = (1...8).map { row("P\($0)", $0) }
        let l = PeopleWeb.layout(people: people, tier: .orbit, width: 377)
        XCTAssertEqual(l.nodes.map(\.id), (1...8).reversed().map { "u:p\($0)" })
        XCTAssertEqual(l.nodes.map(\.ring), [.inner, .inner, .inner, .inner, .middle, .middle, .middle, .outer])
        for n in l.nodes {
            XCTAssertEqual(n.center.distance(to: l.center), PeopleWeb.orbitRadii[n.ring.rawValue], accuracy: 0.001)
        }
        XCTAssertEqual(l.visibleRings, [0, 1, 2])
        XCTAssertEqual(PeopleWeb.drawnRings(.orbit), 3)
        XCTAssertEqual(PeopleWeb.drawnRings(.sky), 3)
        XCTAssertEqual(l.drawnHeight, 348, accuracy: 0.001, "as tall as it was")
        // Faces turn clockwise, 240 s a turn.
        let moved = l.turned(at: 60)
        XCTAssertEqual(moved.nodes[0].angle, l.nodes[0].angle + 90, accuracy: 0.001)
        // Too narrow for its size: smaller, never off the edges.
        let narrow = PeopleWeb.layout(people: people, tier: .orbit, width: 280)
        for n in narrow.nodes {
            XCTAssertGreaterThanOrEqual(n.center.x - n.diameter / 2, 0)
            XCTAssertLessThanOrEqual(n.center.x + n.diameter / 2, 280)
        }
        XCTAssertEqual(narrow.drawnHeight, 348, accuracy: 0.001)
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

    func testYourOrbitArrives() throws {
        let before = web([person("Sam", 10), person("Ava", 4), person("Jake", 3), person("Theo", 2)])
        let m = try XCTUnwrap(WebMoment.make(before: before, tonight: tonight(["Sam", "Ben"]), date: "2026-12-19", seen: 2))
        XCTAssertEqual(m.kind, .newTier(.orbit))
        XCTAssertEqual(m.title, "It\u{2019}s an orbit now")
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
        // Ava has 2 of Sam's 5 nights, then 3 of 5.
        let before = web([person("Sam", 5), person("Ava", 2), person("Jake", 2), person("Theo", 1), person("Nina", 1)])
        let m = try XCTUnwrap(WebMoment.make(before: before, tonight: tonight(["Ava"]), date: "2026-12-19", seen: 3))
        XCTAssertEqual(m.kind, .movedCloser)
        XCTAssertEqual(m.title, "Ava moved closer")
        XCTAssertEqual(m.subtitle, "You and Ava: 3 nights")
        // Sam was closest already: there's nowhere nearer to go.
        XCTAssertEqual(WebMoment.make(before: before, tonight: tonight(["Sam"]), date: "2026-12-19", seen: 3)?.kind, .same)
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
        XCTAssertEqual(PeopleWebCopy.tierCaption(.table, privateCount: 3), "closer means more nights together\nand 3 private")
    }

    func testARingShowsOnlyWithSomeoneOnIt() {
        func rings(_ people: [PeopleRow], privateCount: Int = 0) -> [Int] {
            PeopleWeb.layout(people: people, privateCount: privateCount, width: 390).visibleRings
        }
        XCTAssertEqual(rings([]), [])
        XCTAssertEqual(rings([row("Ava", 1)]), [0], "the only one is the closest")
        XCTAssertEqual(rings([row("Ava", 1), row("Sam", 6)]), [0, 2])
        XCTAssertEqual(rings([row("Ava", 1), row("Sam", 6), row("Jess", 3)]), [0, 1, 2])
        XCTAssertEqual(rings([row("Sam", 6)], privateCount: 2), [0, 2])
        XCTAssertEqual(PeopleWeb.layout(people: (0..<5).map { row("P\($0)", 2) }, tier: .orbit, width: 390).visibleRings, [0])
        XCTAssertEqual(PeopleWeb.layout(people: [row("Ava", 1), row("Sam", 2)], tier: .table, width: 390).visibleRings, [])
    }

    // MARK: Closer and bigger for more nights, at every size (Noah, Dec 29)

    private func circles(_ l: PeopleWebLayout) -> [(id: String, center: CirclePoint, radius: Double)] {
        l.nodes.map { ($0.id, $0.center, $0.diameter / 2) } + l.bubbles.map { ("bubble", $0.center, $0.diameter / 2) }
    }

    /// Nobody is nearer or bigger than someone with more nights; the same nights, the same size and
    /// distance unless a full ring split them; nothing touches, still or at any moment of a turn.
    func testMoreNightsIsNeverFartherNorSmallerAndNothingTouches() {
        var seed: UInt64 = 29
        func next(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(n))
        }
        var groups: [(tier: WebTier, nights: [Int])] = [
            (.table, [14, 1]), (.table, [2, 2, 2, 2]), (.table, [50, 1, 1, 1]), (.table, [1]), (.orbit, [1]),
            (.orbit, [50, 1, 1, 1, 1]), (.orbit, Array(repeating: 1, count: 14)), (.orbit, [14, 9, 5, 4, 2, 2, 1, 1]),
            (.sky, [50, 1, 1, 1]), (.sky, Array(repeating: 3, count: 15)), (.sky, Array(repeating: 1, count: 60)),
            (.sky, [9] + Array(repeating: 8, count: 14)), (.sky, [0, 0, 0]),
        ]
        for i in 0..<240 {
            let tier: WebTier = [.table, .orbit, .sky][i % 3]
            let count = tier == .table ? 2 + next(3) : tier == .orbit ? 5 + next(10) : 1 + next(40)
            let most = [2, 5, 12, 60][next(4)]
            groups.append((tier, (0..<count).map { _ in tier == .sky ? next(most + 1) : 1 + next(most) }))
        }
        for (tier, nights) in groups {
            let kinds: [PeopleRowKind] = [.lore, .lore, .privateAccount, .notOnLore]
            let people = nights.enumerated().map { i, n in row("P\(i)", n, kind: n == 0 ? .lore : kinds[next(4)]) }
            let count = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0.nightsTogether) })
            let locked = Set(people.filter(\.isLocked).map(\.id))
            let l = tier == .sky ? PeopleWeb.layout(people: people, privateCount: next(3), width: 377)
                : PeopleWeb.layout(people: people, tier: tier, width: 377)
            let context = "\(tier) \(nights)"
            XCTAssertEqual(l.nodes.count + l.hiddenIds.count, people.count, context)
            XCTAssertEqual(l.nodes.count, min(people.count, 15), "only the 16th on is behind More: \(context)")
            for (a, b) in zip(l.nodes, l.nodes.dropFirst()) {
                let da = a.center.distance(to: l.center), db = b.center.distance(to: l.center)
                XCTAssertGreaterThanOrEqual(count[a.id]!, count[b.id]!, context)
                XCTAssertLessThanOrEqual(da, db + 1e-6, context)
                XCTAssertGreaterThanOrEqual(a.diameter, b.diameter - 1e-6, context)
                if count[a.id] == count[b.id] {
                    XCTAssertEqual(da, db, accuracy: 1e-6, "tied: \(context)")
                    XCTAssertEqual(a.diameter, b.diameter, accuracy: 1e-6, "tied: \(context)")
                }
            }
            if let far = l.nodes.last, count[far.id] == 0 {
                XCTAssertEqual(far.ring, .outer)
                XCTAssertEqual(far.diameter, PeopleWeb.noNightsDiameter * l.scale, accuracy: 1e-6)
            }
            // The rings drift past each other: a face meets its neighbours over many turns.
            for t in [0] + (tier == .sky ? Array(stride(from: 13.0, through: 2600, by: 97)) : Array(stride(from: 15.0, through: 300, by: 45))) {
                let now = l.turned(at: t)
                let all = circles(now)
                for (i, a) in all.enumerated() {
                    // You, with the gradient ring 6 pt out.
                    XCTAssertGreaterThan(a.center.distance(to: now.center), a.radius + 29 * l.scale + 6, "\(context) t=\(t)")
                    for b in all[(i + 1)...] {
                        XCTAssertGreaterThan(a.center.distance(to: b.center), a.radius + b.radius + 1, "\(context) t=\(t)")
                    }
                }
                for n in now.nodes where t > 0 && locked.contains(n.id) {
                    let lock = PeopleWeb.badgeCenter(center: n.center, diameter: n.diameter, scale: l.scale,
                                                     webCenter: now.center, turning: true)
                    for c in all where c.id != n.id {
                        XCTAssertGreaterThan(lock.distance(to: c.center), PeopleWeb.badgeDiameter / 2 * l.scale + c.radius,
                                             "a lock on a face: \(context) t=\(t)")
                    }
                }
            }
        }
    }

    func testNoahsPeopleSpreadOutByNights() {
        let l = PeopleWeb.layout(people: [row("Sam", 14), row("Ava", 9), row("Jo", 5), row("Mia", 4), row("Leo", 2),
                                          row("Max", 2), row("Zoe", 1), row("Kai", 1)], tier: .orbit, width: 377)
        XCTAssertEqual(l.nodes.map(\.ring), [.inner, .inner, .middle, .middle, .outer, .outer, .outer, .outer])
        XCTAssertGreaterThan(l.nodes[0].diameter, l.nodes[1].diameter)
        // Every name shows, and none runs into the ring round you.
        let names = l.nodes.map { PeopleLabelInput(id: $0.id, width: 45, height: 15) }
        let spots = PeopleWebLabels.place(names, on: l, locked: [], turning: false, height: l.drawnHeight)
        for (n, name) in zip(l.nodes, names) {
            guard let spot = spots[n.id], !spot.hidden else { XCTFail("no room for \(n.id)"); continue }
            let box = PeopleWebLabels.rect(for: name, side: spot.side, center: n.center, diameter: n.diameter,
                                           scale: l.scale, hasBadge: false).0
            XCTAssertFalse(box.touches(l.center, radius: 29 + 6), n.id)
        }
    }

    func testAZeroOrBadWidthIsSafeAtEverySize() {
        let people = [row("Sam", 9), row("Ava", 2), row("Jo", 1), row("Mia", 1), row("Leo", 1)]
        for tier in WebTier.allCases {
            for width in [0.0, -4, .nan, .infinity] {
                let l = PeopleWeb.layout(people: people, tier: tier, width: width).turned(at: 20)
                XCTAssertTrue(l.nodes.allSatisfy { $0.center.x.isFinite && $0.center.y.isFinite && $0.diameter.isFinite })
                XCTAssertTrue(l.drawnHeight.isFinite)
            }
        }
    }
}
