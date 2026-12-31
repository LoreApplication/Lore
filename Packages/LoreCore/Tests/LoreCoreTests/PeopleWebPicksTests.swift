import XCTest
@testable import LoreCore

/// Ben and Noah's People web picks (PeopleWebPicks.swift): your closest 15 and the one-night fade,
/// the slow clockwise turn, names that keep clear of faces (the 40-person bug), faces from your
/// latest night together, counts under faces, and "You and Ben" newest first.
final class PeopleWebPicksTests: XCTestCase {

    // MARK: - Helpers

    private func lore(_ name: String, _ nights: Int, avatar: String? = nil) -> PeopleRow {
        PeopleRow(id: "u-" + name.lowercased(), userId: "u-" + name.lowercased(), username: name.lowercased(),
                  name: name, avatarUrl: avatar, kind: .lore, nightsTogether: nights)
    }

    private func locked(_ name: String, _ nights: Int) -> PeopleRow {
        PeopleRow(id: "u-" + name.lowercased(), userId: "u-" + name.lowercased(), name: name,
                  kind: .privateAccount, nightsTogether: nights)
    }

    private func named(_ name: String, _ nights: Int) -> PeopleRow {
        PeopleRow(id: "name:" + name.lowercased(), userId: nil, name: name, kind: .notOnLore, nightsTogether: nights)
    }

    private func you(_ nights: Int) -> PeopleRow {
        PeopleRow(id: "u-me", userId: "u-me", name: "You", kind: .you, nightsTogether: nights)
    }

    /// About 40 people, as "Web-40" (Maya and Leo are not on Lore).
    private var forty: [PeopleRow] {
        var people = [lore("Ben", 12), lore("Jake", 7), lore("Sam", 5)]
        people += [lore("Ava", 4), lore("Theo", 4), locked("Nina", 3), lore("Omar", 3), lore("Zoe", 2),
                   lore("Eli", 2), lore("Ivy", 2), locked("Max", 2), lore("Rae", 2)]
        let once = ["Kai", "Dev", "Gia", "Hal", "Uma", "Cal", "Fin", "Wes", "Ada", "Bo", "Cy", "Dot", "Ed",
                    "Flo", "Gus", "Ida", "Jo", "Kit", "Lou", "Mo", "Ned", "Ora", "Pat", "Quin", "Ros", "Tam"]
        people += once.map { lore($0, 1) }
        people += [named("Maya", 3), named("Leo", 1)]
        return people
    }

    /// "Web-8".
    private var eight: [PeopleRow] {
        [named("Leo", 1), lore("Nina", 1), lore("Sam", 4), locked("Theo", 2),
         lore("Ben", 12), named("Maya", 3), lore("Ava", 3), lore("Jake", 7)]
    }

    /// The size of a name at caption2, about as the app measures it.
    private func labels(for people: [PeopleRow], isOwn: Bool) -> [PeopleLabelInput] {
        people.map { row in
            let text = PeopleWebCopy.faceLabel(row, isOwn: isOwn)
            let roomy = row.kind == .notOnLore || row.isLocked
            return PeopleLabelInput(id: row.id, width: Double(text.count) * 6.4 + 2,
                                    height: row.kind == .notOnLore ? 26 : 13, roomy: roomy)
        }
    }

    private func height(_ layout: PeopleWebLayout) -> Double { layout.side + PeopleWeb.labelRoom * layout.scale }

    // MARK: - Density

    func testStandardDensity() {
        let d = PeopleWebDensity.standard
        XCTAssertEqual(d.maxFaces, 15)
        XCTAssertEqual(d.fadeStartNights, 10)
        XCTAssertEqual(d.fadeEndNights, 30)
        XCTAssertEqual(d.fadedOpacity, 0.4)
        XCTAssertEqual(PeopleWebDensity.keys, ["people_web_max_faces", "people_web_fade_start_nights",
                                               "people_web_fade_end_nights", "people_web_faded_opacity"])
    }

    func testDensityReadsAlgoParamsRows() {
        let json = #"[{"key":"people_web_max_faces","value":18},{"key":"people_web_fade_start_nights","value":"6"},"# +
            #"{"key":"people_web_fade_end_nights","value":20.4},{"key":"people_web_faded_opacity","value":0.5},"# +
            #"{"key":"feed_max_run","value":2}]"#
        let d = PeopleWebDensity.from(algoParamsResponse: Data(json.utf8))
        XCTAssertEqual(d, PeopleWebDensity(maxFaces: 18, fadeStartNights: 6, fadeEndNights: 20, fadedOpacity: 0.5))
    }

    func testDensityFallsBackAndStaysInRange() {
        XCTAssertEqual(PeopleWebDensity.from(algoParamsResponse: Data("not json".utf8)), .standard)
        XCTAssertEqual(PeopleWebDensity.from(algoParamsResponse: Data("[]".utf8)), .standard)
        XCTAssertEqual(PeopleWebDensity.from(algoParamsResponse: Data(#"{"message":"no table"}"#.utf8)), .standard)
        // A true/false, a word or a missing value keeps the standard one.
        let junk = #"[{"key":"people_web_max_faces","value":true},{"key":"people_web_fade_start_nights","value":"lots"},"# +
            #"{"key":"people_web_faded_opacity"}]"#
        XCTAssertEqual(PeopleWebDensity.from(algoParamsResponse: Data(junk.utf8)), .standard)
        // Out of range: 5 to 40 faces, the fade ending after it starts, never fainter than 0.15.
        let wild = PeopleWebDensity(maxFaces: 500, fadeStartNights: -3, fadeEndNights: -9, fadedOpacity: 0)
        XCTAssertEqual(wild.maxFaces, 40)
        XCTAssertEqual(wild.fadeStartNights, 0)
        XCTAssertEqual(wild.fadeEndNights, 1)
        XCTAssertEqual(wild.fadedOpacity, 0.15)
        XCTAssertEqual(PeopleWebDensity(maxFaces: 1, fadeStartNights: 5, fadeEndNights: 5, fadedOpacity: .nan).maxFaces, 5)
        XCTAssertEqual(PeopleWebDensity(maxFaces: 1, fadeStartNights: 5, fadeEndNights: 5, fadedOpacity: .nan).fadedOpacity, 0.4)
    }

    func testOneNightPeopleFadeAsYouLogMore() {
        let d = PeopleWebDensity.standard
        let nina = lore("Nina", 1)
        XCTAssertEqual(d.opacity(for: nina, loggedNights: 0), 1)
        XCTAssertEqual(d.opacity(for: nina, loggedNights: 10), 1, "full strength until the fade starts")
        XCTAssertEqual(d.opacity(for: nina, loggedNights: 20), 0.7, accuracy: 0.0001)
        XCTAssertEqual(d.opacity(for: nina, loggedNights: 30), 0.4, accuracy: 0.0001)
        XCTAssertEqual(d.opacity(for: nina, loggedNights: 400), 0.4, accuracy: 0.0001, "never fainter than the floor")
        var last = 1.0
        for n in 0...60 {
            let o = d.opacity(for: nina, loggedNights: n)
            XCTAssertLessThanOrEqual(o, last)
            last = o
        }
        // Someone you follow with no nights yet fades the same way; not on Lore and private too.
        XCTAssertEqual(d.opacity(for: lore("Dana", 0), loggedNights: 30), 0.4, accuracy: 0.0001)
        XCTAssertEqual(d.opacity(for: named("Leo", 1), loggedNights: 30), 0.4, accuracy: 0.0001)
        XCTAssertEqual(d.opacity(for: locked("Theo", 1), loggedNights: 30), 0.4, accuracy: 0.0001)
    }

    func testTwoNightsOrMoreNeverFade() {
        let d = PeopleWebDensity.standard
        for nights in [2, 3, 5, 12, 80] {
            XCTAssertEqual(d.opacity(for: lore("Ben", nights), loggedNights: 1000), 1)
            XCTAssertEqual(d.opacity(for: named("Maya", nights), loggedNights: 1000), 1)
        }
    }

    /// On a friend's web, nobody ever appears faded to themselves.
    func testYouAreNeverFadedOnSomeoneElsesWeb() {
        let d = PeopleWebDensity(maxFaces: 15, fadeStartNights: 0, fadeEndNights: 1, fadedOpacity: 0.15)
        for nights in [0, 1, 2, 9] {
            for logged in [0, 5, 31, 10_000] {
                XCTAssertEqual(d.opacity(for: you(nights), loggedNights: logged), 1)
            }
        }
    }

    // MARK: - Orbit

    func testOrbitPeriodsAndDirection() {
        XCTAssertEqual(PeopleWebOrbit.periods, [260, 220, 190])
        XCTAssertEqual(PeopleWebOrbit.turn(ring: .inner, at: 65), 90, accuracy: 0.0001)
        XCTAssertEqual(PeopleWebOrbit.turn(ring: .middle, at: 55), 90, accuracy: 0.0001)
        XCTAssertEqual(PeopleWebOrbit.turn(ring: .outer, at: 95), 180, accuracy: 0.0001)
        XCTAssertEqual(PeopleWebOrbit.turn(ring: .inner, at: 260), 0, accuracy: 0.0001, "a full turn")
        XCTAssertEqual(PeopleWebOrbit.turn(ring: .inner, at: 0), 0)
        XCTAssertEqual(PeopleWebOrbit.turn(ring: .inner, at: -5), 0)
        XCTAssertEqual(PeopleWebOrbit.turn(ring: .inner, at: .nan), 0)
        XCTAssertEqual(PeopleWebOrbit.turn(ring: .inner, at: .infinity), 0)
    }

    /// Clockwise on screen: with y growing downward, a face at the top (-90°) moves right.
    func testEveryRingTurnsClockwise() throws {
        let base = PeopleWeb.layout(people: forty, width: 353)
        let later = base.turned(at: 10)
        for node in base.nodes {
            let moved = try XCTUnwrap(later.node(node.id))
            XCTAssertGreaterThan(moved.angle, node.angle, node.id)
            // The cross product of (start - centre) and (moved - centre) is positive: clockwise
            // in screen coordinates.
            let ax = node.center.x - base.center.x, ay = node.center.y - base.center.y
            let bx = moved.center.x - base.center.x, by = moved.center.y - base.center.y
            XCTAssertGreaterThan(ax * by - ay * bx, 0, node.id)
            XCTAssertEqual(moved.center.distance(to: base.center), base.ringRadii[node.ring.rawValue],
                           accuracy: 0.0001, "\(node.id) stays on its ring")
            XCTAssertEqual(moved.diameter, node.diameter)
        }
        XCTAssertEqual(later.bubbles.map(\.kind), base.bubbles.map(\.kind))
        XCTAssertEqual(later.hiddenIds, base.hiddenIds)
        XCTAssertEqual(base.turned(at: 0), base)
    }

    func testOrbitStopsForReduceMotionLowPowerVoiceOverAndAnOpenCard() {
        XCTAssertTrue(PeopleWebOrbit.isTurning(reduceMotion: false, lowPower: false, voiceOver: false, cardOpen: false))
        XCTAssertFalse(PeopleWebOrbit.isTurning(reduceMotion: true, lowPower: false, voiceOver: false, cardOpen: false))
        XCTAssertFalse(PeopleWebOrbit.isTurning(reduceMotion: false, lowPower: true, voiceOver: false, cardOpen: false))
        XCTAssertFalse(PeopleWebOrbit.isTurning(reduceMotion: false, lowPower: false, voiceOver: true, cardOpen: false))
        XCTAssertFalse(PeopleWebOrbit.isTurning(reduceMotion: false, lowPower: false, voiceOver: false, cardOpen: true))
    }

    /// Faces, bubbles and the middle never touch at any moment of the turn, on every width.
    func testNothingOverlapsWhileTurning() {
        var seed: UInt64 = 7
        func next(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(n))
        }
        for width in [300.0, 353, 420] {
            for count in [3, 8, 15, 40] {
                var people: [PeopleRow] = []
                for i in 0..<count {
                    let nights = [1, 1, 2, 3, 4, 5, 7, 12][next(8)]
                    people.append(next(5) == 0 ? named("N\(i)", nights) : lore("P\(i)", nights))
                }
                let base = PeopleWeb.layout(people: people, privateCount: next(3), width: width)
                for t in stride(from: 0.0, through: 600, by: 20) {
                    let l = base.turned(at: t)
                    var circles = l.nodes.map { ($0.id, $0.center, $0.diameter / 2) }
                    circles += l.bubbles.map { ("bubble", $0.center, $0.diameter / 2) }
                    for (i, a) in circles.enumerated() {
                        XCTAssertGreaterThanOrEqual(a.1.distance(to: l.center), a.2 + l.centerDiameter / 2)
                        for b in circles[(i + 1)...] {
                            XCTAssertGreaterThanOrEqual(a.1.distance(to: b.1), a.2 + b.2,
                                                        "\(a.0) touches \(b.0) at t=\(t), \(width), \(count)")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Names keep clear (the 40-person bug)

    /// Checks every placed name: inside the drawing, clear of every face, bubble, lock and the
    /// middle, and clear of every other name. Returns how many names showed.
    @discardableResult
    private func assertNamesClear(_ layout: PeopleWebLayout, _ spots: [String: PeopleLabelSpot],
                                  _ inputs: [PeopleLabelInput], locked: Set<String>, turning: Bool,
                                  _ context: String, edge: Double = 0, file: StaticString = #filePath, line: UInt = #line) -> Int {
        let byId = Dictionary(inputs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var rects: [(String, PeopleRect)] = []
        for node in layout.nodes {
            guard let spot = spots[node.id], !spot.hidden, let input = byId[node.id] else { continue }
            let (r, dx, dy) = PeopleWebLabels.rect(for: input, side: spot.side, center: node.center,
                                                   diameter: node.diameter, scale: layout.scale,
                                                   hasBadge: locked.contains(node.id))
            XCTAssertEqual(dx, spot.dx, accuracy: 0.0001, file: file, line: line)
            XCTAssertEqual(dy, spot.dy, accuracy: 0.0001, file: file, line: line)
            rects.append((node.id, r))
        }
        let badgeR = PeopleWeb.badgeDiameter * layout.scale / 2
        for (id, r) in rects {
            XCTAssertGreaterThanOrEqual(r.minX, -4 - edge, "\(id) off the left, \(context)", file: file, line: line)
            XCTAssertLessThanOrEqual(r.maxX, layout.side + 4 + edge, "\(id) off the right, \(context)", file: file, line: line)
            XCTAssertGreaterThanOrEqual(r.minY, -edge, "\(id) off the top, \(context)", file: file, line: line)
            XCTAssertLessThanOrEqual(r.maxY, height(layout) + edge, "\(id) off the bottom, \(context)", file: file, line: line)
            XCTAssertFalse(r.touches(layout.center, radius: layout.centerDiameter / 2), "\(id) on the middle, \(context)",
                           file: file, line: line)
            for node in layout.nodes where node.id != id {
                XCTAssertFalse(r.touches(node.center, radius: node.diameter / 2),
                               "\(id)'s name covers \(node.id)'s face, \(context)", file: file, line: line)
                if locked.contains(node.id) {
                    let b = PeopleWeb.badgeCenter(center: node.center, diameter: node.diameter, scale: layout.scale,
                                                  webCenter: layout.center, turning: turning)
                    XCTAssertFalse(r.touches(b, radius: badgeR), "\(id)'s name covers a lock, \(context)",
                                   file: file, line: line)
                }
            }
            for bubble in layout.bubbles {
                XCTAssertFalse(r.touches(bubble.center, radius: bubble.diameter / 2),
                               "\(id)'s name covers a bubble, \(context)", file: file, line: line)
            }
            for (other, o) in rects where other != id {
                XCTAssertFalse(r.intersects(o), "\(id)'s name overlaps \(other)'s, \(context)", file: file, line: line)
            }
        }
        return rects.count
    }

    /// Regression: with about 40 people every name sat under its face, so names on the inner ring
    /// ran into the middle ring's faces. Now no name touches a face or another name, at any
    /// moment of a long turn, and nearly every name shows.
    func testFortyPeopleNamesNeverOverlapFacesWhileTurning() {
        let base = PeopleWeb.layout(people: forty, width: 353)
        let inputs = labels(for: forty, isOwn: true)
        let locked = Set(forty.filter(\.isLocked).map(\.id))
        var previous: [String: PeopleLabelSide] = [:]
        var shown = 0, frames = 0
        for t in stride(from: 0.0, through: 1200, by: 3) {
            let l = base.turned(at: t)
            let spots = PeopleWebLabels.place(inputs, on: l, locked: locked, turning: true, height: height(l),
                                              previous: previous)
            XCTAssertEqual(Set(spots.keys), Set(l.nodes.map(\.id)), "every face gets a spot")
            shown += assertNamesClear(l, spots, inputs, locked: locked, turning: true, "t=\(t)")
            previous = spots.mapValues(\.side)
            frames += 1
        }
        XCTAssertGreaterThan(Double(shown) / Double(frames * base.nodes.count), 0.9, "nearly every name shows")
    }

    /// Without the cap (all 40 on the web, as before), names still never overlap: a name with no
    /// room steps out instead.
    func testEvenAnUncappedWebNeverOverlaps() {
        let all = PeopleWebDensity(maxFaces: 40, fadeStartNights: 10, fadeEndNights: 30, fadedOpacity: 0.4)
        for width in [300.0, 353, 420] {
            let base = PeopleWeb.layout(people: forty, privateCount: 2, width: width, density: all)
            let inputs = labels(for: forty, isOwn: true)
            let locked = Set(forty.filter(\.isLocked).map(\.id))
            for t in stride(from: 0.0, through: 300, by: 15) {
                let l = base.turned(at: t)
                let spots = PeopleWebLabels.place(inputs, on: l, locked: locked, turning: true, height: height(l))
                assertNamesClear(l, spots, inputs, locked: locked, turning: true, "\(width) t=\(t)")
            }
        }
    }

    /// The names are placed four times a second, not every frame. Between two looks, at 60 frames a
    /// second, no name reaches a face or another name.
    func testNamesPlacedFourTimesASecondKeepClearBetweenLooks() {
        let base = PeopleWeb.layout(people: forty, width: 353)
        let inputs = labels(for: forty, isOwn: true)
        let locked = Set(forty.filter(\.isLocked).map(\.id))
        var ticks = PeopleWebLabelTicks()
        var looks = 0
        var before: [String: PeopleLabelSpot] = [:]
        for frame in 0..<3600 {
            let t = Double(frame) / 60
            let spots = ticks.spots(inputs, on: base, at: t, locked: locked, turning: true)
            if spots != before { looks += 1; before = spots }
            if frame % 7 == 0 {
                // Half a point over the drawing's edge between looks: nothing there cuts it off.
                assertNamesClear(base.turned(at: t), spots, inputs, locked: locked, turning: true, "t=\(t)", edge: 0.5)
            }
        }
        XCTAssertLessThanOrEqual(looks, 241, "at most four times a second")
    }

    /// The same sides as looking every frame would keep: a name doesn't hop back and forth.
    func testANameDoesNotFlipBackAndForthBetweenLooks() {
        let base = PeopleWeb.layout(people: eight, width: 353)
        let inputs = labels(for: eight, isOwn: true)
        let locked = Set(eight.filter(\.isLocked).map(\.id))
        var ticks = PeopleWebLabelTicks()
        var sides: [String: PeopleLabelSide] = [:]
        var changed: [String: Double] = [:]
        for step in 0..<1040 {
            let t = Double(step) * PeopleWebLabelTicks.interval
            let now = ticks.spots(inputs, on: base, at: t, locked: locked, turning: true).mapValues(\.side)
            for (id, side) in now where sides[id] != nil && sides[id] != side {
                if let last = changed[id] { XCTAssertGreaterThan(t - last, 0.5, "\(id) hopped at \(t)") }
                changed[id] = t
            }
            sides = now
        }
    }

    func testNewPeopleAreLookedAtAtOnceAndAStillWebOnlyOnce() {
        let first = PeopleWeb.layout(people: [lore("Ben", 12)], width: 353)
        let more = PeopleWeb.layout(people: eight, width: 353)
        let inputs = labels(for: eight, isOwn: true)
        var ticks = PeopleWebLabelTicks()
        XCTAssertEqual(Set(ticks.spots(inputs, on: first, at: 1, locked: [], turning: true).keys), ["u-ben"])
        XCTAssertEqual(ticks.spots(inputs, on: more, at: 1.01, locked: [], turning: true).count, 8,
                       "the same quarter second, but new people")
        // Still: where `place` puts them on the web as it is, whatever the time says.
        var still = PeopleWebLabelTicks()
        let placed = PeopleWebLabels.place(inputs, on: more, locked: [], turning: false, height: more.drawnHeight)
        XCTAssertEqual(still.spots(inputs, on: more, at: 0, locked: [], turning: false), placed)
        XCTAssertEqual(still.spots(inputs, on: more, at: .nan, locked: [], turning: false), placed)
    }

    func testEightNamesAllShowWhenStill() {
        let layout = PeopleWeb.layout(people: eight, width: 353)
        let inputs = labels(for: eight, isOwn: true)
        let locked = Set(eight.filter(\.isLocked).map(\.id))
        let spots = PeopleWebLabels.place(inputs, on: layout, locked: locked, turning: false, height: height(layout))
        XCTAssertEqual(assertNamesClear(layout, spots, inputs, locked: locked, turning: false, "still"), 8)
    }

    func testANameKeepsItsSideWhileItCan() {
        let layout = PeopleWeb.layout(people: eight, width: 353)
        let inputs = labels(for: eight, isOwn: true)
        let first = PeopleWebLabels.place(inputs, on: layout, locked: [], turning: false, height: height(layout))
        XCTAssertEqual(first["u-ben"]?.side, .above, "below, it would run into the ring round you")
        XCTAssertEqual(first["u-nina"]?.side, .below)
        // Told it was above last time, and above is clear: it stays there.
        let kept = PeopleWebLabels.place(inputs, on: layout, locked: [], turning: false, height: height(layout),
                                         previous: ["u-nina": .above])
        XCTAssertEqual(kept["u-nina"]?.side, .above)
        XCTAssertEqual(kept["u-nina"]?.hidden, false)
    }

    func testANameWithNoRoomStepsOut() {
        // A name far too wide for anywhere on the web.
        let layout = PeopleWeb.layout(people: [lore("Ben", 12)], width: 353)
        let wide = [PeopleLabelInput(id: "u-ben", width: 2000, height: 13)]
        let spot = PeopleWebLabels.place(wide, on: layout, locked: [], turning: false, height: height(layout))["u-ben"]
        XCTAssertEqual(spot?.hidden, true)
    }

    /// A friend's "+3 private" has its "private" caption placed like a name, clear of faces.
    func testThePrivateCaptionKeepsClearToo() throws {
        let people = [lore("Jake", 6), lore("Sam", 4), lore("Zoe", 1), lore("Eli", 1)]
        let base = PeopleWeb.layout(people: people, privateCount: 3, width: 353)
        let caption = PeopleLabelInput(id: PeopleWebLabels.privateCaptionId, width: 40, height: 13, roomy: true)
        let inputs = labels(for: people, isOwn: false) + [caption]
        for t in stride(from: 0.0, through: 380, by: 10) {
            let l = base.turned(at: t)
            let spots = PeopleWebLabels.place(inputs, on: l, locked: [], turning: true, height: height(l))
            let spot = try XCTUnwrap(spots[PeopleWebLabels.privateCaptionId])
            XCTAssertFalse(spot.hidden, "t=\(t)")
            let bubble = try XCTUnwrap(l.bubbles.first { $0.kind == .privateAccounts })
            let (r, _, _) = PeopleWebLabels.rect(for: caption, side: spot.side, center: bubble.center,
                                                 diameter: bubble.diameter, scale: l.scale, hasBadge: true)
            for node in l.nodes {
                XCTAssertFalse(r.touches(node.center, radius: node.diameter / 2), "t=\(t) covers \(node.id)")
            }
            assertNamesClear(l, spots, inputs, locked: [], turning: true, "t=\(t)")
        }
    }

    func testRectTouches() {
        let r = PeopleRect(minX: 0, minY: 0, maxX: 10, maxY: 10)
        XCTAssertTrue(r.touches(CirclePoint(x: 15, y: 5), radius: 6))
        XCTAssertFalse(r.touches(CirclePoint(x: 15, y: 5), radius: 4))
        XCTAssertTrue(r.intersects(PeopleRect(minX: 9, minY: 9, maxX: 20, maxY: 20)))
        XCTAssertFalse(r.intersects(PeopleRect(minX: 10, minY: 0, maxX: 20, maxY: 10)), "edges touching is clear")
    }

    func testALockRidesAheadOfItsFaceWhileTurning() {
        let webCenter = CirclePoint(x: 0, y: 0)
        let face = CirclePoint(x: 150, y: 0)   // on the right of the middle
        let still = PeopleWeb.badgeCenter(center: face, diameter: 22.5, scale: 1, webCenter: webCenter, turning: false)
        XCTAssertEqual(still, PeopleWeb.badgeCenter(center: face, diameter: 22.5))
        let riding = PeopleWeb.badgeCenter(center: face, diameter: 22.5, scale: 1, webCenter: webCenter, turning: true)
        // Ahead (clockwise is +y here), and only a little outward: it stays near its own ring.
        XCTAssertGreaterThan(riding.y, face.y)
        XCTAssertLessThan(abs(riding.distance(to: webCenter) - 150), 8)
    }

    // MARK: - Faces without a profile photo

    private func night(_ id: String, _ date: String, photo: String?) -> PeopleNightPhoto {
        PeopleNightPhoto(nightId: id, date: date, title: "Night \(id)", photoURL: photo)
    }

    func testAProfilePhotoAlwaysWins() {
        let nights = [night("n1", "2026-12-12", photo: "https://x/n1.jpg")]
        XCTAssertEqual(PeopleFacePhoto.face(for: lore("Ben", 3, avatar: "https://x/ben.jpg"), nights: nights),
                       .avatar("https://x/ben.jpg"))
    }

    func testNoProfilePhotoUsesTheLatestNightTogetherWithAPhoto() {
        let nights = [night("old", "2026-10-01", photo: "https://x/old.jpg"),
                      night("latest", "2026-12-12", photo: nil),
                      night("recent", "2026-11-20", photo: "https://x/recent.jpg")]
        XCTAssertEqual(PeopleFacePhoto.face(for: lore("Sam", 3), nights: nights),
                       .nightPhoto(url: "https://x/recent.jpg", nightId: "recent"))
        XCTAssertEqual(PeopleFacePhoto.face(for: lore("Sam", 3, avatar: "  "), nights: nights),
                       .nightPhoto(url: "https://x/recent.jpg", nightId: "recent"), "a blank photo link is no photo")
        XCTAssertEqual(PeopleFacePhoto.face(for: you(3), nights: nights),
                       .nightPhoto(url: "https://x/recent.jpg", nightId: "recent"))
        XCTAssertEqual(PeopleFacePhoto.newest(nights)?.nightId, "latest")
    }

    func testNoPhotoAnywhereFallsBackToTheInitial() {
        XCTAssertEqual(PeopleFacePhoto.face(for: lore("Sam", 3), nights: []), .initial)
        XCTAssertEqual(PeopleFacePhoto.face(for: lore("Sam", 3), nights: [night("n1", "2026-12-12", photo: nil)]),
                       .initial)
        XCTAssertEqual(PeopleFacePhoto.face(for: lore("Sam", 3), nights: [night("n1", "2026-12-12", photo: " ")]),
                       .initial)
    }

    func testPrivateAndNotOnLoreKeepTheirOwnFaces() {
        let nights = [night("n1", "2026-12-12", photo: "https://x/n1.jpg")]
        XCTAssertEqual(PeopleFacePhoto.face(for: locked("Theo", 2), nights: nights), .initial)
        XCTAssertEqual(PeopleFacePhoto.face(for: named("Maya", 3), nights: nights), .initial)
    }

    func testNightsByPersonGroupsByWhoWasTagged() {
        let grouped = PeopleFacePhoto.nightsByPerson([
            (id: "n1", date: "2026-12-06", title: "WV Holiday Bar Crawl", tagged: ["U-SAM", "u-jordan", "u-sam"]),
            (id: "n2", date: "2026-11-21", title: "Birthday", tagged: []),
            (id: "n5", date: "2026-09-25", title: "Karaoke", tagged: ["u-sam", ""]),
        ], photos: ["n1": ["https://x/dante.jpg", "https://x/tacos.jpg"], "n5": []])
        XCTAssertEqual(grouped["u-sam"]?.map(\.nightId), ["n1", "n5"], "each night once per person")
        XCTAssertEqual(grouped["u-sam"]?.first?.photoURL, "https://x/dante.jpg", "the night's cover")
        XCTAssertNil(grouped["u-sam"]?.last?.photoURL)
        XCTAssertEqual(grouped["u-jordan"]?.count, 1)
        XCTAssertNil(grouped[""])
        XCTAssertEqual(PeopleFacePhoto.face(for: lore("Sam", 2), nights: grouped["u-sam"] ?? []),
                       .nightPhoto(url: "https://x/dante.jpg", nightId: "n1"))
    }

    // MARK: - Counts under faces

    func testCountsShowOnYourOwnWebFromTwoNights() {
        XCTAssertEqual(PeopleWebCopy.countMinNights, 2)
        XCTAssertEqual(PeopleWebCopy.faceLabel(lore("Ben Wilson", 12), isOwn: true), "Ben 12")
        XCTAssertEqual(PeopleWebCopy.faceLabel(lore("Theo", 2), isOwn: true), "Theo 2")
        XCTAssertEqual(PeopleWebCopy.faceLabel(locked("Theo", 2), isOwn: true), "Theo 2")
        XCTAssertEqual(PeopleWebCopy.faceLabel(lore("Nina", 1), isOwn: true), "Nina", "one night: no count")
        XCTAssertEqual(PeopleWebCopy.faceLabel(lore("Dana", 0), isOwn: true), "Dana")
        XCTAssertEqual(PeopleWebCopy.faceLabel(named("Maya", 3), isOwn: true), "Maya", "not on Lore: Invite instead")
        XCTAssertNil(PeopleWebCopy.faceCount(lore("Ben", 12), isOwn: false), "never on someone else's web")
        XCTAssertEqual(PeopleWebCopy.faceLabel(lore("Ben", 12), isOwn: false), "Ben")
        XCTAssertEqual(PeopleWebCopy.faceLabel(you(12), isOwn: false), "You")
    }

    func testVoiceOverReadsNameAndNights() {
        XCTAssertEqual(PeopleListCopy.accessibilityLabel(lore("Sam", 12)), "Sam, 12 nights together")
        XCTAssertEqual(PeopleListCopy.accessibilityLabel(lore("Nina", 1)), "Nina, 1 night together")
    }

    func testCardWords() {
        XCTAssertEqual(PeopleWebCopy.viewProfile, "View full profile")
        XCTAssertEqual(PeopleWebCopy.inviteLine(named("Maya", 3)), "Invite")
        let rae = PeopleRow(id: "name:rae", userId: nil, name: "Rae", kind: .notOnLore, nightsTogether: 1, invited: true)
        XCTAssertEqual(PeopleWebCopy.inviteLine(rae), "invited")
        XCTAssertEqual(PeopleWebCopy.photoCaption(night("n1", "2026-12-12", photo: "x")), "From Night n1 · Dec 12")
        XCTAssertEqual(PeopleWebCopy.photoCaption(PeopleNightPhoto(nightId: "n", date: "", title: "Dante", photoURL: "x")),
                       "From Dante")
        XCTAssertEqual(PeopleWebCopy.photoCaption(PeopleNightPhoto(nightId: "n", date: "2026-01-03", photoURL: "x")),
                       "From Jan 3")
        XCTAssertNil(PeopleWebCopy.photoCaption(PeopleNightPhoto(nightId: "n", date: "", title: " ", photoURL: "x")))
    }

    // MARK: - A friend's profile: your shared web

    private func sp(_ name: String) -> PeopleSharedPerson {
        PeopleSharedPerson(id: "u-" + name.lowercased(), name: name + " Surname", username: name.lowercased())
    }

    func testSharedWebCountsWhoCameAlongOnYourNightsTogether() {
        let me = PeopleSharedPerson(id: "U-ME", name: "Maya")
        let sam = PeopleSharedPerson(id: "u-sam", name: "Sam Park")
        let nights = [
            PeopleSharedNight(id: "n1", people: [me, sam, sp("Ben"), sp("Jake"), sp("Ben")]),
            PeopleSharedNight(id: "n2", people: [sp("Ben"), sp("Ava")]),
            PeopleSharedNight(id: "N1", people: [sp("Ben")]),   // the same night again: counts once
            PeopleSharedNight(id: "n3", people: [sp("Ben"), PeopleSharedPerson(id: "", name: "Nobody")]),
        ]
        let rows = PeopleSharedWeb.people(on: nights, me: "u-me", friend: "U-SAM")
        XCTAssertEqual(rows.map(\.id), ["u-ben", "u-ava", "u-jake"], "most nights first, then by name")
        XCTAssertEqual(rows.map(\.nightsTogether), [3, 1, 1])
        XCTAssertTrue(rows.allSatisfy { $0.kind == .lore })
        XCTAssertFalse(rows.contains { $0.id.lowercased() == "u-me" || $0.id.lowercased() == "u-sam" },
                       "never you or the friend")
        XCTAssertEqual(rows.first?.name, "Ben Surname")
        XCTAssertTrue(PeopleSharedWeb.people(on: [], me: nil, friend: "u-sam").isEmpty)
    }

    func testNoNightsYetPutsThePeopleYouShareOnTheMiddleRingApart() throws {
        let mutuals = [lore("Ben", 0), lore("Jake", 0)]
        let layout = PeopleSharedWeb.apartLayout(people: mutuals, width: 340)
        XCTAssertEqual(layout.nodes.count, 2)
        for node in layout.nodes {
            XCTAssertEqual(node.ring, .middle)
            XCTAssertEqual(node.center.distance(to: layout.center), layout.ringRadii[1], accuracy: 0.001)
            XCTAssertEqual(node.diameter, 40 * layout.scale, accuracy: 0.001)
        }
        XCTAssertEqual(layout.nodes.first?.angle ?? 0, -100, accuracy: 0.001, "from the middle ring's start")
        // The two of you, apart, stay clear of the middle ring's faces.
        let pair = PeopleSharedWeb.pairCenters(center: layout.center, scale: layout.scale, apart: true)
        let r = PeopleSharedWeb.pairFaceDiameter * layout.scale / 2
        for node in layout.nodes {
            XCTAssertGreaterThan(node.center.distance(to: pair.you), r + node.diameter / 2)
            XCTAssertGreaterThan(node.center.distance(to: pair.them), r + node.diameter / 2)
        }
        let many = PeopleSharedWeb.apartLayout(people: (0..<30).map { lore("M\($0)", 0) }, width: 340)
        XCTAssertLessThan(many.nodes.count, 30, "as many as fit with their names")
        XCTAssertEqual(many.nodes.count + many.hiddenIds.count, 30)
    }

    func testThePairSitsOverlappingOrApart() {
        let c = CirclePoint(x: 100, y: 100)
        let together = PeopleSharedWeb.pairCenters(center: c, scale: 1, apart: false)
        XCTAssertEqual(together.you, CirclePoint(x: 89, y: 89))
        XCTAssertEqual(together.them, CirclePoint(x: 111, y: 111))
        XCTAssertLessThan(together.you.distance(to: together.them), PeopleSharedWeb.pairFaceDiameter, "they overlap")
        let apart = PeopleSharedWeb.pairCenters(center: c, scale: 1, apart: true)
        XCTAssertEqual(apart.you, CirclePoint(x: 65, y: 100))
        XCTAssertEqual(apart.them, CirclePoint(x: 135, y: 100))
        XCTAssertGreaterThan(apart.you.distance(to: apart.them), PeopleSharedWeb.pairFaceDiameter, "a gap between")
    }

    func testSharedWebWords() {
        XCTAssertEqual(PeopleSharedCopy.kicker(friendFirstName: "Sam", nights: 12), "you & sam")
        XCTAssertEqual(PeopleSharedCopy.kicker(friendFirstName: "Dana", nights: 0), "you & dana · no nights yet")
        XCTAssertEqual(PeopleSharedCopy.title(nights: 12), "12 nights together")
        XCTAssertEqual(PeopleSharedCopy.title(nights: 1), "1 night together")
        XCTAssertEqual(PeopleSharedCopy.zeroTitle(mutualFirstNames: ["Ben", "Jake"]), "You both go out with Ben and Jake")
        XCTAssertEqual(PeopleSharedCopy.zeroTitle(mutualFirstNames: []), "No nights together yet")
        XCTAssertEqual(PeopleSharedCopy.andList(["Ben"]), "Ben")
        XCTAssertEqual(PeopleSharedCopy.andList(["Ben", "Jake", "Ava"]), "Ben, Jake and Ava")
        XCTAssertEqual(PeopleSharedCopy.andList(["Ben", "Jake", "Ava", "Eli", " "]), "Ben, Jake, Ava and more")
        XCTAssertEqual(PeopleSharedCopy.zeroBody(friendFirstName: "Dana"), "Your nights with Dana will show up here.")
        XCTAssertEqual(PeopleSharedCopy.logWith(friendFirstName: "Dana"), "Add a night with Dana")
        XCTAssertEqual(PeopleSharedCopy.firstWith(friendFirstName: "Jules", date: "2026-12-19"), "Dec 19 · your first with Jules")
        XCTAssertEqual(PeopleSharedCopy.firstWith(friendFirstName: "Jules", date: nil), "your first with Jules")
        XCTAssertEqual(PeopleSharedCopy.accessibilityLabel(lore("Ben", 6), friendFirstName: "Sam", apart: false),
                       "Ben, 6 nights with you and Sam")
        XCTAssertEqual(PeopleSharedCopy.accessibilityLabel(lore("Ben", 0), friendFirstName: "Dana", apart: true), "Ben")
        XCTAssertEqual(PeopleSharedCopy.centerLabel(friendFirstName: "Sam", nights: 12), "You and Sam, 12 nights together")
        XCTAssertEqual(PeopleSharedCopy.centerLabel(friendFirstName: "Dana", nights: 0), "You and Dana, no nights together yet")
        XCTAssertEqual(PeopleSharedCopy.tileLabel(title: "WV Holiday Bar Crawl", date: "2026-12-19", score: "9.1"),
                       "WV Holiday Bar Crawl, Dec 19, you scored it 9.1")
        XCTAssertEqual(PeopleSharedCopy.tileLabel(title: "", date: nil, score: nil), "A night out")
        XCTAssertEqual(PeopleSharedCopy.topNightsTitle(friendFirstName: "Sam"), "Sam\u{2019}s top nights")
    }

    // MARK: - You and Ben, newest first

    func testNightsTogetherNewestFirst() {
        let briefs: [(id: String, date: String)] = [
            ("a", "2026-10-01"), ("b", "2026-12-12"), ("c", ""), ("d", "2026-12-12T23:00:00Z"), ("e", "2026-11-20"),
        ]
        XCTAssertEqual(PeopleNightsOrder.newestFirst(briefs, date: { $0.date }).map { $0.id }, ["b", "d", "e", "a", "c"],
                       "newest first; the same day keeps its order; no date last")
        XCTAssertEqual(PeopleNightsOrder.newestFirst([(id: String, date: String)](), date: { $0.date }).count, 0)
    }
}
