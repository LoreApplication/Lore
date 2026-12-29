import XCTest
@testable import LoreCore

/// Profile v2's People tab as a layered web (PeopleWeb.swift): which ring, how big, where each face
/// lands, "More" past your closest 15, the private bubble, and the card's words.
final class PeopleWebTests: XCTestCase {

    // MARK: - Helpers

    private func lore(_ name: String, _ nights: Int, last: String? = nil, title: String? = nil) -> PeopleRow {
        PeopleRow(id: "u-" + name.lowercased(), userId: "u-" + name.lowercased(), username: name.lowercased(),
                  name: name, kind: .lore, nightsTogether: nights, lastNightAt: last, lastNightTitle: title)
    }

    private func locked(_ name: String, _ nights: Int) -> PeopleRow {
        PeopleRow(id: "u-" + name.lowercased(), userId: "u-" + name.lowercased(), name: name,
                  kind: .privateAccount, nightsTogether: nights)
    }

    private func named(_ name: String, _ nights: Int, invited: Bool = false) -> PeopleRow {
        PeopleRow(id: "name:" + name.lowercased(), userId: nil, name: name, kind: .notOnLore,
                  nightsTogether: nights, invited: invited)
    }

    /// "Web-8": Ben 12, Jake 7, Sam 4, Ava 3, Theo (private) 2, Nina 1, Maya and Leo not on Lore.
    private var eight: [PeopleRow] {
        [named("Leo", 1, invited: true), lore("Nina", 1), lore("Sam", 4), locked("Theo", 2),
         lore("Ben", 12, title: "WV Holiday Bar Crawl"), named("Maya", 3), lore("Ava", 3), lore("Jake", 7)]
    }

    /// About 40 people, as "Web-40" (Maya and Leo are not on Lore).
    private var forty: [PeopleRow] {
        var people = [lore("Ben", 12), lore("Jake", 7), lore("Sam", 5)]
        people += [lore("Ava", 4), lore("Theo", 4), locked("Nina", 3), lore("Omar", 3), lore("Zoe", 2),
                   lore("Eli", 2), lore("Ivy", 2), locked("Max", 2), lore("Rae", 2)]
        for i in 0..<26 { people.append(lore("Pal\(i)", 1)) }
        people += [named("Maya", 3), named("Leo", 1)]
        return people
    }

    // MARK: - Bug bash: a zero width crashed (Int(NaN))

    func testAZeroOrBadWidthDoesNotCrash() {
        XCTAssertTrue(PeopleWeb.layout(people: [], privateCount: 0, width: 0).nodes.isEmpty)
        _ = PeopleWeb.layout(people: forty, privateCount: 2, width: 0)
        _ = PeopleWeb.layout(people: eight, privateCount: 0, width: -10)
        _ = PeopleWeb.layout(people: eight, privateCount: 0, width: .nan)
        _ = PeopleWeb.layout(people: eight, privateCount: 0, width: .infinity)
    }

    func testWhoFitsDoesNotDependOnWidth() {
        let wide = PeopleWeb.layout(people: forty, privateCount: 2, width: 440)
        let narrow = PeopleWeb.layout(people: forty, privateCount: 2, width: 300)
        XCTAssertEqual(wide.nodes.map(\.id), narrow.nodes.map(\.id))
    }

    private func angle(_ p: CirclePoint, around c: CirclePoint) -> Double {
        atan2(p.y - c.y, p.x - c.x) * 180 / .pi
    }

    // MARK: - Rings and sizes

    /// Noah, Dec 29: no fixed counts (it was 5+, 2 to 4 and 1). A ring is a share of your most nights.
    func testRingsAreRelativeToYourOwnPeople() {
        XCTAssertEqual(PeopleWeb.closeness(nights: 7, most: 14), 0.5)
        XCTAssertEqual(PeopleWeb.closeness(nights: 0, most: 14), 0)
        XCTAssertEqual(PeopleWeb.closeness(nights: 0, most: 0), 0)
        XCTAssertEqual(PeopleRing.forCloseness(1), .inner)
        XCTAssertEqual(PeopleRing.forCloseness(0.6), .inner)
        XCTAssertEqual(PeopleRing.forCloseness(0.59), .middle)
        XCTAssertEqual(PeopleRing.forCloseness(0.25), .middle)
        XCTAssertEqual(PeopleRing.forCloseness(0.24), .outer)
        XCTAssertEqual(PeopleRing.forCloseness(0), .outer)
        // Two nights is close when the most is two, and far when it is twenty.
        XCTAssertEqual(PeopleWeb.rings(["a": 2, "b": 1])["a"], .inner)
        XCTAssertEqual(PeopleWeb.rings(["a": 20, "b": 2])["b"], .outer)
        XCTAssertTrue(named("Maya", 9).isLocked)
        XCTAssertTrue(locked("Theo", 2).isLocked)
        XCTAssertFalse(lore("Ben", 2).isLocked)
        XCTAssertEqual(lore("Ben Wilson", 2).firstName, "Ben")
    }

    /// A face grows with closeness, on its ring and from ring to ring.
    func testFaceGrowsWithCloseness() {
        var last = PeopleWeb.noNightsDiameter
        for i in 1...100 {
            let c = Double(i) / 100
            let d = PeopleWeb.diameter(closeness: c, ring: .forCloseness(c))
            XCTAssertGreaterThan(d, last, "closeness \(c)")
            last = d
        }
        XCTAssertEqual(PeopleWeb.diameter(closeness: 1, ring: .inner), PeopleWeb.maxDiameter)
        XCTAssertEqual(PeopleWeb.diameter(closeness: 0, ring: .outer), PeopleWeb.noNightsDiameter)
    }

    func testFullRingsSpillOutwardAndTiesStayTogether() {
        let room = [7, 13, 17]
        // Tied: one ring, the nearest that holds everyone.
        XCTAssertEqual(PeopleWeb.assignRings(nights: Array(repeating: 3, count: 5), room: room), Array(repeating: .inner, count: 5))
        XCTAssertEqual(PeopleWeb.assignRings(nights: Array(repeating: 1, count: 10), room: room), Array(repeating: .middle, count: 10))
        XCTAssertEqual(PeopleWeb.assignRings(nights: Array(repeating: 1, count: 15), room: room), Array(repeating: .outer, count: 15))
        // Nine belong on the inner ring, which holds seven.
        XCTAssertEqual(PeopleWeb.assignRings(nights: Array(stride(from: 20, to: 11, by: -1)), room: room),
                       Array(repeating: .inner, count: 7) + [.middle, .middle])
        // A tie that doesn't fit goes out together.
        XCTAssertEqual(PeopleWeb.assignRings(nights: [10, 9, 8, 8, 8], room: [4, 13, 17]), [.inner, .inner, .middle, .middle, .middle])
        // Unless someone would lose their place: then it splits.
        XCTAssertEqual(PeopleWeb.assignRings(nights: [4, 3, 3, 3], room: [2, 1, 1]), [.inner, .inner, .middle, .outer])
        XCTAssertEqual(PeopleWeb.assignRings(nights: [50, 1, 1, 1], room: room), [.inner, .outer, .outer, .outer])
        XCTAssertEqual(PeopleWeb.assignRings(nights: [0, 0], room: room), [.outer, .outer])
        XCTAssertEqual(PeopleWeb.assignRings(nights: [], room: room), [])
    }

    func testWebOrderIsMostNightsFirst() {
        XCTAssertEqual(PeopleWeb.ordered(eight).map(\.name), ["Ben", "Jake", "Sam", "Ava", "Maya", "Theo", "Nina", "Leo"])
    }

    // MARK: - Layout

    func testEightPeopleSitOnTheirRingsWithNames() throws {
        let layout = PeopleWeb.layout(people: eight, width: 353)
        XCTAssertEqual(layout.side, 353)
        XCTAssertEqual(layout.nodes.count, 8)
        XCTAssertTrue(layout.bubbles.isEmpty)
        XCTAssertTrue(layout.hiddenIds.isEmpty)
        for node in layout.nodes {
            XCTAssertEqual(node.center.distance(to: layout.center), PeopleWeb.ringRadii[node.ring.rawValue],
                           accuracy: 0.001, node.id)
            XCTAssertTrue(node.showsLabel, node.id)
        }
        let ben = try XCTUnwrap(layout.node("u-ben"))
        XCTAssertEqual(ben.ring, .inner)
        XCTAssertEqual(angle(ben.center, around: layout.center), -35, accuracy: 0.001)
        XCTAssertEqual(ben.diameter, 48)
        // Ben has 12: Jake's 7, Sam's 4 and the 3s are the middle, 2 and 1 the outer ring.
        XCTAssertEqual(layout.nodes.filter { $0.ring == .middle }.map(\.id), ["u-jake", "u-sam", "u-ava", "name:maya"])
        XCTAssertEqual(layout.nodes.filter { $0.ring == .outer }.map(\.id), ["u-theo", "u-nina", "name:leo"])
        // Someone not on Lore is as big as anyone with the same nights.
        XCTAssertEqual(layout.node("name:maya")?.diameter, layout.node("u-ava")?.diameter)
        XCTAssertEqual(layout.node("name:leo")?.diameter, layout.node("u-nina")?.diameter)
    }

    /// Ben and Noah, Dec 19: the web holds your closest 15 (`PeopleWebDensity.maxFaces`), and
    /// everyone else is behind "More". This replaces the old rule (12 on the outer ring, then 10
    /// faces without names and "+18"), which put a number on the size of the web.
    func testFortyPeopleShowTheClosestFifteenAndMore() throws {
        let layout = PeopleWeb.layout(people: forty, width: 353)
        XCTAssertEqual(layout.nodes.count, 15)
        XCTAssertEqual(layout.nodes.map(\.id), PeopleWeb.ordered(forty).prefix(15).map(\.id),
                       "the closest 15, in the web's order")
        XCTAssertTrue(layout.nodes.allSatisfy(\.showsLabel), "every face has a name")
        let more = try XCTUnwrap(layout.bubbles.first)
        XCTAssertEqual(more.kind, .more)
        XCTAssertTrue(layout.hasMore)
        XCTAssertEqual(layout.moreCount, 25)
        XCTAssertEqual(angle(more.center, around: layout.center), -90, accuracy: 0.001)
        // Nobody lost: drawn + behind "More" = everyone.
        XCTAssertEqual(layout.nodes.count + layout.hiddenIds.count, 40)
        XCTAssertEqual(Set(layout.nodes.map(\.id) + layout.hiddenIds).count, 40)
        XCTAssertNotNil(layout.node("u-ben"))
        XCTAssertNotNil(layout.node("name:maya"), "Maya has 3 nights")
        XCTAssertNil(layout.node("u-pal25"), "one-night people past the closest 15 are in the list")
    }

    func testFifteenOnTheOuterRingStillFitThenMore() {
        // Same nights and no dates, so the order falls back to the name: zero-padded, so P15 is
        // the 16th closest (with "P9" it sorted after "P15" as text).
        let people = (0..<15).map { lore(String(format: "P%02d", $0), 1) }
        let layout = PeopleWeb.layout(people: people, width: 353)
        XCTAssertEqual(layout.nodes.count, 15)
        XCTAssertTrue(layout.bubbles.isEmpty)
        XCTAssertFalse(layout.hasMore)
        let sixteen = PeopleWeb.layout(people: people + [lore("P15", 1)], width: 353)
        XCTAssertEqual(sixteen.nodes.count, 15)
        XCTAssertEqual(sixteen.bubbles.map(\.kind), [.more])
        XCTAssertEqual(sixteen.hiddenIds, ["u-p15"])
    }

    func testTheCapComesFromTheDensitySetting() {
        let people = (0..<30).map { lore("P\($0)", 1) }
        let twelve = PeopleWebDensity(maxFaces: 12, fadeStartNights: 10, fadeEndNights: 30, fadedOpacity: 0.4)
        XCTAssertEqual(PeopleWeb.layout(people: people, width: 353, density: twelve).nodes.count, 12)
        // Thirty tied people fill every ring; past what the three hold (37 with "More") the rest are behind it.
        let lots = PeopleWebDensity(maxFaces: 40, fadeStartNights: 10, fadeEndNights: 30, fadedOpacity: 0.4)
        XCTAssertEqual(PeopleWeb.layout(people: people, width: 353, density: lots).nodes.count, 30)
        let full = PeopleWeb.layout(people: people + (30..<40).map { lore("P\($0)", 1) }, width: 353, density: lots)
        XCTAssertEqual(full.nodes.count + full.bubbles.count, 37)
        XCTAssertEqual(full.nodes.count + full.hiddenIds.count, 40)
    }

    /// A crowded inner ring went straight to "More"; it fills the next ring out now.
    func testACrowdedInnerRingSpillsOntoTheNextRingNotMore() {
        let people = (0..<12).map { lore("Close\($0)", 40 - $0) }
        let layout = PeopleWeb.layout(people: people, width: 353)
        XCTAssertEqual(layout.nodes.count, 12)
        XCTAssertFalse(layout.hasMore)
        XCTAssertEqual(layout.nodes.map(\.ring), Array(repeating: .inner, count: 7) + Array(repeating: .middle, count: 5))
        XCTAssertEqual(layout.nodes.first?.id, "u-close0")
    }

    func testFriendsPrivatePeopleAreOneBubbleLastOnTheOuterRing() throws {
        let people = [lore("Jake", 6), lore("Sam", 4), lore("Zoe", 1), lore("Eli", 1)]
        let layout = PeopleWeb.layout(people: people, privateCount: 3, width: 353)
        XCTAssertEqual(layout.bubbles.count, 1)
        let bubble = try XCTUnwrap(layout.bubbles.first)
        XCTAssertEqual(bubble.kind, .privateAccounts)
        XCTAssertEqual(bubble.count, 3)
        XCTAssertEqual(bubble.center.distance(to: layout.center), PeopleWeb.ringRadii[2], accuracy: 0.001)
        XCTAssertEqual(layout.moreCount, 0)
        let onlyPrivate = PeopleWeb.layout(people: [], privateCount: 2, width: 353)
        XCTAssertTrue(onlyPrivate.nodes.isEmpty)
        XCTAssertEqual(onlyPrivate.bubbles.map(\.kind), [.privateAccounts])
    }

    func testEmptyWebHasNothingOnIt() {
        let layout = PeopleWeb.layout(people: [], width: 353)
        XCTAssertTrue(layout.nodes.isEmpty)
        XCTAssertTrue(layout.bubbles.isEmpty)
    }

    /// Regression: a GeometryReader can report width 0 on a first layout pass. The ring capacity
    /// was (2πr·scale) / (slot·scale) = 0 / 0 = NaN there, and Int(NaN) crashed the People tab.
    func testZeroOrBadWidthLaysOutWithoutCrashing() {
        for width in [0.0, -5, .nan] {
            let layout = PeopleWeb.layout(people: forty, privateCount: 2, width: width)
            XCTAssertEqual(layout.side, 0, "width \(width)")
            XCTAssertTrue(layout.nodes.allSatisfy { $0.center.x.isFinite && $0.center.y.isFinite })
            // The same people show (and the same spill into "+N") as at a real width.
            XCTAssertEqual(layout.hiddenIds, PeopleWeb.layout(people: forty, privateCount: 2, width: 353).hiddenIds)
        }
        XCTAssertTrue(PeopleWeb.layout(people: [], width: 0).nodes.isEmpty)
    }

    func testLayoutIsDeterministicAndScales() {
        XCTAssertEqual(PeopleWeb.layout(people: forty, width: 353),
                       PeopleWeb.layout(people: Array(forty.reversed()), width: 353))
        let small = PeopleWeb.layout(people: eight, width: 327)
        XCTAssertEqual(small.ringRadii[2], 150 * 327 / 353, accuracy: 0.001)
        XCTAssertEqual(small.centerDiameter, 54 * 327 / 353, accuracy: 0.001)
        XCTAssertEqual(small.node("u-ben")?.diameter ?? 0, 48 * 327 / 353, accuracy: 0.001)
    }

    /// No two faces or bubbles overlap, none overlaps the middle, and every face stays in the
    /// square: every phone width, from nobody to 80 people.
    func testNothingOverlapsAndEverythingFits() {
        var seed: UInt64 = 42
        func next(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(n))
        }
        for width in [300.0, 327, 345, 353, 369, 392, 420] {
            for count in [0, 1, 2, 3, 5, 8, 13, 20, 40, 80] {
                var people: [PeopleRow] = []
                for i in 0..<count {
                    let nights = [1, 1, 1, 2, 3, 4, 5, 7, 12, 30][next(10)]
                    switch next(6) {
                    case 0: people.append(named("N\(i)", nights))
                    case 1: people.append(locked("L\(i)", nights))
                    default: people.append(lore("P\(i)", nights))
                    }
                }
                let layout = PeopleWeb.layout(people: people, privateCount: next(3), width: width)
                var circles = layout.nodes.map { ($0.id, $0.center, $0.diameter / 2) }
                circles += layout.bubbles.map { ("bubble", $0.center, $0.diameter / 2) }
                for (i, a) in circles.enumerated() {
                    XCTAssertGreaterThanOrEqual(a.1.distance(to: layout.center), a.2 + layout.centerDiameter / 2,
                                                "\(a.0) overlaps the middle at \(width) with \(count)")
                    XCTAssertGreaterThanOrEqual(a.1.x - a.2, 0, "\(a.0) off the left at \(width)")
                    XCTAssertLessThanOrEqual(a.1.x + a.2, layout.side, "\(a.0) off the right at \(width)")
                    XCTAssertGreaterThanOrEqual(a.1.y - a.2, 0, "\(a.0) off the top at \(width)")
                    XCTAssertLessThanOrEqual(a.1.y + a.2, layout.side, "\(a.0) off the bottom at \(width)")
                    for b in circles[(i + 1)...] {
                        XCTAssertGreaterThanOrEqual(a.1.distance(to: b.1), a.2 + b.2,
                                                    "\(a.0) overlaps \(b.0) at \(width) with \(count)")
                    }
                }
                XCTAssertEqual(layout.nodes.count + layout.hiddenIds.count, PeopleWeb.ordered(people).count)
            }
        }
    }

    func testLockBadgeSitsOnTheLowerRightEdge() throws {
        let layout = PeopleWeb.layout(people: eight, width: 353)
        let theo = try XCTUnwrap(layout.node("u-theo"))
        let badge = PeopleWeb.badgeCenter(for: theo)
        XCTAssertGreaterThan(badge.x, theo.center.x)
        XCTAssertGreaterThan(badge.y, theo.center.y)
        XCTAssertLessThan(badge.distance(to: theo.center), theo.diameter / 2 + PeopleWeb.badgeDiameter / 2)
    }

    /// Audit #335, 171: the lock on "+3 private" sat on the word under it.
    func testWordsUnderAFaceClearItsLock() {
        XCTAssertEqual(PeopleWeb.captionOffset(diameter: 30, locked: false), 25, accuracy: 0.001)
        for (diameter, lines) in [(PeopleWeb.bubbleDiameter, 1), (33, 2),
                                  (PeopleWeb.minDiameter, 1), (PeopleWeb.maxDiameter, 1)] {
            for scale in [0.85, 1, 1.2] {
                let d = diameter * scale
                let badge = PeopleWeb.badgeCenter(center: CirclePoint(x: 0, y: 0), diameter: d, scale: scale)
                let caption = PeopleWeb.captionOffset(diameter: d, locked: true, lines: lines, scale: scale)
                let halfHeight = (lines > 1 ? 13.0 : 6.5) * scale
                XCTAssertGreaterThanOrEqual(caption - halfHeight, badge.y + PeopleWeb.badgeDiameter / 2 * scale,
                                            "\(diameter) at \(scale)")
            }
        }
        // The lowest words still fit in the room under the square.
        let lowest = PeopleWeb.ringRadii[2] + 13
            + PeopleWeb.captionOffset(diameter: 27, locked: true, lines: 2)
        XCTAssertLessThanOrEqual(lowest, PeopleWeb.referenceSide / 2 + PeopleWeb.labelRoom)
    }

    /// Audit #335, 173: Jake's name sat against Omar on Sam's web. On webs of a usual size no name
    /// touches a face or a name on another ring.
    func testNamesClearTheFacesOnTheNextRing() {
        let sams = [lore("You", 12), lore("Jake", 6), lore("Ben", 4), lore("Ava", 3), lore("Omar", 2),
                    lore("Zoe", 1), lore("Eli", 1)]
        for (label, people, privateCount) in [("Sam's web", sams, 3), ("Web-8", eight, 0)] {
            let byId = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) })
            let layout = PeopleWeb.layout(people: people, privateCount: privateCount, width: 353)
            let spots = layout.nodes.map { node -> (PeopleWebNode, PeopleWebSpot) in
                let row = byId[node.id]
                return (node, PeopleWebSpot(center: node.center, diameter: node.diameter,
                                            locked: row?.isLocked ?? false,
                                            lines: row?.kind == .notOnLore ? 2 : 1, scale: layout.scale))
            }
            for (i, a) in spots.enumerated() {
                for b in spots[(i + 1)...] where a.0.ring != b.0.ring {
                    XCTAssertGreaterThan(a.1.room(to: b.1), 0, "\(label): \(a.0.id) and \(b.0.id)")
                }
            }
        }
    }

    // MARK: - Words

    func testCardLines() {
        XCTAssertEqual(PeopleWebCopy.cardLine(lore("Ben", 12, last: "2026-12-12", title: "WV Holiday Bar Crawl"),
                                              isOwn: true, ownerFirstName: "Noah"),
                       "12 nights together · last: WV Holiday Bar Crawl")
        XCTAssertEqual(PeopleWebCopy.cardLine(lore("Ben", 12, last: "2026-12-12"), isOwn: true, ownerFirstName: "Noah"),
                       "12 nights together · last: Dec 12")
        XCTAssertEqual(PeopleWebCopy.cardLine(lore("Nina", 1), isOwn: true, ownerFirstName: "Noah"), "1 night together")
        // A private account: those two words and nothing more.
        XCTAssertEqual(PeopleWebCopy.cardLine(locked("Nina", 3), isOwn: true, ownerFirstName: "Noah"), "Private account")
        XCTAssertEqual(PeopleWebCopy.cardLine(named("Maya", 3), isOwn: true, ownerFirstName: "Noah"),
                       "Not on Lore yet · 3 nights")
        XCTAssertEqual(PeopleWebCopy.cardLine(named("Leo", 1, invited: true), isOwn: true, ownerFirstName: "Noah"),
                       "Not on Lore yet · invited")
        XCTAssertEqual(PeopleWebCopy.cardLine(lore("Jake", 7), isOwn: false, ownerFirstName: "Ben"), "7 nights with Ben")
        let you = PeopleRow(id: "u-noah", userId: "u-noah", name: "You", kind: .you, nightsTogether: 12)
        XCTAssertEqual(PeopleWebCopy.cardLine(you, isOwn: false, ownerFirstName: "Ben"), "12 nights together")
        XCTAssertEqual(PeopleWebCopy.privateCardLine(3), "3 people here keep their profile private")
        XCTAssertEqual(PeopleWebCopy.privateCardLine(1), "1 person here keeps their profile private")
    }

    func testHeadingsBubblesAndKey() {
        XCTAssertEqual(PeopleWebCopy.subheading(isOwn: true, showsList: false), "Closer means more nights together")
        XCTAssertEqual(PeopleWebCopy.subheading(isOwn: true, showsList: true), "Closest first")
        XCTAssertEqual(PeopleWebCopy.subheading(isOwn: false, showsList: false), "Who they\u{2019}re tagged with")
        // No number for the size of a web, on screen or read aloud.
        XCTAssertEqual(PeopleWebCopy.moreCaption, "More")
        XCTAssertEqual(PeopleWebCopy.moreLabel, "More people, opens the list")
        XCTAssertFalse(PeopleWebCopy.moreLabel.contains(where: \.isNumber))
    }

    func testShortDate() {
        XCTAssertEqual(PeopleWebCopy.shortDate("2026-12-12"), "Dec 12")
        XCTAssertEqual(PeopleWebCopy.shortDate("2026-01-03T22:00:00Z"), "Jan 3")
        XCTAssertNil(PeopleWebCopy.shortDate("junk"))
        XCTAssertNil(PeopleWebCopy.shortDate(nil))
        XCTAssertNil(PeopleWebCopy.shortDate("2026-13-01"))
    }
}
