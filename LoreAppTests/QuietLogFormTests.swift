import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// A quieter New night out (the effortless-logging proposal, B2): the stops hint no longer talks
/// about a star, the name you give it comes first, each stop has one "Photos" link (no "0/6"), and its time is a dot on the night from the start.
@MainActor
final class QuietLogFormTests: XCTestCase {

    private func stops() -> [StopDraft] {
        [StopDraft(tmpId: "t1", name: "Dante", category: .dinner, area: "West Village", timeMinutes: 19 * 60),
         StopDraft(tmpId: "t2", name: "Bar Pisellino", category: .drinks, area: "West Village", timeMinutes: 20 * 60 + 30),
         StopDraft(tmpId: "t3", name: "Employees Only", category: .drinks, area: "West Village", timeMinutes: 22 * 60)]
    }

    func testTheStopsHintNoLongerMentionsAStar() {
        XCTAssertEqual(LogNightView.stopsHint, "Add them in the order you went.")
        XCTAssertFalse(LogNightView.stopsHint.contains("Star"))
    }

    func testQuietCardsShowTheTimeAndOnePhotosLink() throws {
        let quiet = TimelineSection(stops: .constant(stops()), quiet: true).padding()
        try ScreenElements.read(quiet) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertEqual(labels.filter { $0 == "Add photos" }.count, 3, "one Photos link a stop: \(labels)")
            // No tap to get to it: the time is one adjustable element a stop, with no − or +.
            let times = elements.filter { $0.accessibilityTraits.contains(.adjustable) }.compactMap(\.accessibilityLabel)
            XCTAssertEqual(times, ["Dante time", "Bar Pisellino time", "Employees Only time"], "\(labels)")
            XCTAssertFalse(labels.contains { $0.hasPrefix("Move ") }, "\(labels)")
            XCTAssertFalse(labels.contains { $0.hasSuffix("/6") }, "no photo count: \(labels)")
        }
        // Edit night has the same time control, and keeps its photo row.
        let full = TimelineSection(stops: .constant(stops())).padding()
        try ScreenElements.read(full) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertTrue(labels.contains("Dante time"), "\(labels)")
            XCTAssertTrue(labels.contains("0/6"), "\(labels)")
        }
    }

    /// The night's name comes first on its page (Dec 29), over who was there and the places. Its suggestions
    /// show only while it's being changed.
    func testTheNameComesFirstWithItsChipsWhileNaming() throws {
        var flow = FlowState()
        flow.date = "2026-12-12"
        flow.stops = stops()
        let auth = AuthModel()
        auth.currentUsername = "noah"
        let view = XLLayoutProbe.flowPage(LogNightView(flow: .constant(flow), auth: auth, onClose: {}, inSteps: false))
        try ScreenElements.onScreen(view, height: 2_400) { root in
            let elements = ScreenElements.elements(in: root)
            let labels = ScreenElements.labels(elements)
            let name = try XCTUnwrap(elements.first { $0.accessibilityLabel == "Name the night" }, "\(labels)")
            let firstStop = try XCTUnwrap(elements.first { ($0.accessibilityLabel ?? "").hasPrefix("Stop 1: Dante") },
                                          "\(labels)")
            XCTAssertLessThan(name.accessibilityFrame.minY, firstStop.accessibilityFrame.minY, "over the places")
            XCTAssertFalse(labels.contains("WV Holiday Bar Crawl"), "a chip before anyone's naming: \(labels)")
            let pencil = try XCTUnwrap(ScreenElements.button("Type a name", in: elements), "the pencil: \(labels)")
            root.window?.makeKey()
            XCTAssertTrue(pencil.accessibilityActivate())
            Until.spin { ScreenElements.labels(ScreenElements.elements(in: root)).contains("WV Holiday Bar Crawl") }
            let naming = ScreenElements.labels(ScreenElements.elements(in: root))
            XCTAssertTrue(naming.contains("WV Holiday Bar Crawl"), "a name chip: \(naming)")
        }
        // Nothing picked: no default name is generated, and Rank stays off until one is typed.
        XCTAssertFalse(NightName.isNamed(flow.title))
        XCTAssertEqual(NightNameChips.suggestions(autoName: "", date: flow.date,
                                                  areas: flow.stops.map(\.area),
                                                  categories: flow.stops.map(\.category)).first,
                       "WV Holiday Bar Crawl")
        try ScreenElements.read(view) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertTrue(labels.contains(NightName.prompt), "\(labels)")
            let rank = try XCTUnwrap(ScreenElements.button(LogNightView.rankTitle, in: elements), "\(labels)")
            XCTAssertTrue(rank.accessibilityTraits.contains(.notEnabled), "Rank waits for a name: \(labels)")
        }
    }

    /// Grey, Rank it says what it's waiting for. Ready, it says nothing.
    func testRankSaysWhyItIsOff() throws {
        var lookingUp = stops()
        lookingUp[2].pending = true
        for (stops, line) in [([], "Add a place first"), (lookingUp, "Finding the place…"), (self.stops(), nil)] {
            var flow = FlowState()
            flow.title = "WV Holiday Bar Crawl"   // Without a name it's off too, and the field says why.
            flow.date = "2026-12-12"
            flow.stops = stops
            for size in [DynamicTypeSize.large, .accessibility3] {
                let view = XLLayoutProbe.flowPage(LogNightView(flow: .constant(flow), auth: AuthModel(), onClose: {}, inSteps: false))
                try ScreenElements.read(view, size: size, height: 3_000) { elements in
                    let labels = ScreenElements.labels(elements)
                    let rank = try XCTUnwrap(ScreenElements.button("Rank it", in: elements), "\(labels)")
                    XCTAssertEqual(rank.accessibilityTraits.contains(.notEnabled), line != nil, "\(line ?? "ready") \(size)")
                    let said = labels.filter { ["Add a place first", "Finding the place…", "Getting your photos…"].contains($0) }
                    XCTAssertEqual(said, line.map { [$0] } ?? [], "\(size): \(labels)")
                }
            }
        }
    }

    /// Noah, Dec 24: it wasn't clear a night can be named. The field and its pencil are there before
    /// the first stop too, on screen and big enough to tap.
    func testTheNameCanBeTypedBeforeAndAfterTheFirstStop() throws {
        for withStops in [false, true] {
            var flow = FlowState()
            flow.date = "2026-12-12"
            flow.stops = withStops ? stops() : []
            let view = XLLayoutProbe.flowPage(LogNightView(flow: .constant(flow), auth: AuthModel(), onClose: {}, inSteps: false))
            try ScreenElements.read(view) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertTrue(labels.contains("Name the night"), "stops: \(withStops): the field: \(labels)")
                let pencil = try XCTUnwrap(ScreenElements.button("Type a name", in: elements), "\(labels)")
                XCTAssertGreaterThanOrEqual(pencil.accessibilityFrame.height, 43.5)
                XCTAssertLessThanOrEqual(pencil.accessibilityFrame.maxX, XLLayoutProbe.phone.width,
                                         "stops: \(withStops): the pencil is off the screen")
            }
        }
    }

    /// One page (Noah, Dec 29 2026): a tap on a face puts them on the night, Find is there for anyone else,
    /// and an Only me night (no faces) doesn't ask.
    func testWhoWasThereIsOnThePage() throws {
        final class Box: ObservableObject { @Published var flow = FlowState() }
        struct Page: View {
            @ObservedObject var box: Box
            let faces: [WhoFaceSuggestion]?
            var body: some View { LogNightView(flow: $box.flow, auth: AuthModel(), onClose: {}, whoFaces: faces, inSteps: false) }
        }
        let ava = SBFriend(id: "ava", username: "ava", displayName: "Ava", avatarUrl: nil)
        let faces = [WhoFaceSuggestion(person: WhoPastPerson(name: "Ava", friend: ava, nights: 3, lastDate: "2026-12-05")),
                     WhoFaceSuggestion(person: WhoPastPerson(name: "Leo", friend: nil, nights: 2, lastDate: "2026-12-05"))]
        let box = Box()
        box.flow.date = "2026-12-19"
        try ScreenElements.read(XLLayoutProbe.flowPage(Page(box: box, faces: faces))) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertTrue(labels.contains("Who was there?"), "\(labels)")
            XCTAssertNotNil(ScreenElements.button("Search for someone", in: elements), "\(labels)")
            for (i, face) in faces.enumerated() {
                let button = try XCTUnwrap(ScreenElements.button(face.label(added: false), in: elements), "\(labels)")
                XCTAssertGreaterThanOrEqual(button.accessibilityFrame.height, 43.5)
                XCTAssertTrue(button.accessibilityActivate())
                Until.spin { box.flow.tagged.count + WhoPeople(person: box.flow.person, tagged: box.flow.tagged).pending.count > i }
            }
        }
        XCTAssertEqual(box.flow.tagged, [ava])
        XCTAssertEqual(WhoPeople(person: box.flow.person, tagged: box.flow.tagged).pending, ["Leo"])
        try ScreenElements.read(XLLayoutProbe.flowPage(Page(box: Box(), faces: nil))) { elements in
            XCTAssertFalse(ScreenElements.labels(elements).contains("Who was there?"))
        }
    }

    /// Only me on, Rank with no name (it asks for one), Only me off again: the people you added are still on.
    func testRankWithoutANameKeepsWhoYouAdded() throws {
        final class Box: ObservableObject { @Published var flow = FlowState() }
        struct Page: View {
            @ObservedObject var box: Box
            var body: some View { LogNightView(flow: $box.flow, auth: AuthModel(), onClose: {}, inSteps: false) }
        }
        let ava = SBFriend(id: "ava", username: "ava", displayName: "Ava", avatarUrl: nil)
        let box = Box()
        box.flow.date = "2026-12-19"
        box.flow.stops = stops()
        box.flow.tagged = [ava]
        box.flow.person = "Leo"
        box.flow.onlyMe = true
        func rank(enabled: Bool = true) throws {
            try ScreenElements.read(XLLayoutProbe.flowPage(Page(box: box))) { elements in
                let button = try XCTUnwrap(ScreenElements.button(LogNightView.rankTitle, in: elements), "\(ScreenElements.labels(elements))")
                // With no name, Rank is off until one is typed (#444), so it can't be tapped.
                XCTAssertEqual(button.accessibilityActivate(), enabled)
                if enabled { Until.spin { box.flow.phase == "rank" } }
                // Off, nothing happens: time enough for it to have.
                else { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
            }
        }
        try rank(enabled: false)
        XCTAssertNotEqual(box.flow.phase, "rank", "it asks for a name first")
        XCTAssertEqual(box.flow.tagged, [ava])
        XCTAssertEqual(box.flow.person, "Leo")
        box.flow.title = "WV Holiday Bar Crawl"
        try rank()
        XCTAssertEqual(box.flow.phase, "rank")
        XCTAssertEqual(box.flow.tagged, [], "nobody is on an Only me night")
    }

    /// A best guess ("Smalls?") never blocks Rank: the screen's button is on with one standing.
    func testABestGuessLeavesRankOn() throws {
        var flow = FlowState()
        flow.date = "2026-12-19"
        flow.title = "Smalls"
        var smalls = StopDraft(tmpId: "g1", name: "Smalls", category: .club, timeMinutes: 80)
        smalls.bestGuess = true
        flow.stops = [StopDraft(tmpId: "g0", name: "Bar Pisellino", category: .drinks, timeMinutes: 21 * 60 + 10), smalls]
        let view = XLLayoutProbe.flowPage(LogNightView(flow: .constant(flow), auth: AuthModel(), onClose: {}, inSteps: false))
        try ScreenElements.read(view) { elements in
            let rank = try XCTUnwrap(ScreenElements.button(LogNightView.rankTitle, in: elements),
                                     "\(ScreenElements.labels(elements))")
            XCTAssertFalse(rank.accessibilityTraits.contains(.notEnabled), "Smalls? doesn't hold up Rank")
            XCTAssertTrue(ScreenElements.labels(elements).contains { $0.contains("best guess Smalls") })
        }
    }
}
