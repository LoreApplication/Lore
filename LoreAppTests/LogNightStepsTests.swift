import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Adding a night in three short screens (`LaunchFlags.nightInSteps`): what each asks, what holds it up,
/// and that nothing entered is lost between them. The one page has its own tests, with `inSteps: false`.
@MainActor
final class LogNightStepsTests: XCTestCase {
    private final class Box: ObservableObject {
        @Published var flow = FlowState()
        @Published var memory = LogNightMemory()
        @Published var closed = false
    }

    private struct Page: View {
        @ObservedObject var box: Box
        var draft = LogDraftSession(store: nil)
        var faces: [WhoFaceSuggestion]? = LogNightStepsTests.faces
        var sky = true
        var body: some View {
            LogNightView(flow: $box.flow, auth: AuthModel(), draft: draft, onClose: { box.closed = true }, animatesIn: false,
                         memory: $box.memory, whoFaces: box.flow.onlyMe ? nil : faces, inSteps: true, skyBuilds: sky)
        }
    }

    private static let ava = SBFriend(id: "ava", username: "ava", displayName: "Ava", avatarUrl: nil)
    private static let faces = [WhoFaceSuggestion(person: WhoPastPerson(name: "Ava", friend: ava, nights: 3, lastDate: "2026-12-05"))]

    private func box(stops: Int = 0, title: String = "", onlyMe: Bool = false) -> Box {
        let b = Box()
        b.flow.date = "2026-12-12"
        b.flow.title = title
        b.flow.onlyMe = onlyMe
        b.flow.stops = [StopDraft(tmpId: "t1", name: "Dante", category: .dinner, area: "West Village", timeMinutes: 19 * 60),
                        StopDraft(tmpId: "t2", name: "Smalls", category: .club, area: "West Village", timeMinutes: 23 * 60)]
            .prefix(stops).map { $0 }
        return b
    }

    private func labels(_ root: UIView) -> [String] { ScreenElements.labels(ScreenElements.elements(in: root)) }

    private func tap(_ label: String, _ root: UIView, file: StaticString = #filePath, line: UInt = #line) throws {
        let button = try XCTUnwrap(ScreenElements.button(label, in: ScreenElements.elements(in: root)),
                                   "no \(label): \(labels(root))", file: file, line: line)
        XCTAssertFalse(button.accessibilityTraits.contains(.notEnabled), "\(label) is never grey", file: file, line: line)
        XCTAssertTrue(button.accessibilityActivate(), file: file, line: line)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    }

    private func onScreen(_ page: Page, size: DynamicTypeSize = .large, _ body: (UIView) throws -> Void) throws {
        try ScreenElements.onScreen(XLLayoutProbe.flowPage(page), size: size, height: 2_400, body)
    }

    /// As on the one page (QuietLogFormTests): Rank with no name asks for one and takes nobody off an Only me
    /// night. With a name it goes, with nobody on it, and who was there is kept for the way back.
    func testRankWithoutANameKeepsWhoYouAdded() throws {
        let b = box(stops: 2, onlyMe: true)
        b.flow.tagged = [Self.ava]
        b.flow.person = "Leo"
        b.memory.step = .name
        try onScreen(Page(box: b)) { root in try tap(LogNightView.rankTitle, root) }
        XCTAssertNotEqual(b.flow.phase, "rank", "it asks for a name first")
        XCTAssertEqual(b.flow.tagged, [Self.ava])
        XCTAssertEqual(b.flow.person, "Leo")
        b.flow.title = "WV Holiday Bar Crawl"
        try onScreen(Page(box: b)) { root in try tap(LogNightView.rankTitle, root) }
        XCTAssertEqual(b.flow.phase, "rank")
        XCTAssertEqual(b.flow.tagged, [], "nobody is on an Only me night")
        XCTAssertEqual(b.memory.peopleOff, WhoPeople(person: "Leo", tagged: [Self.ava]), "kept for the way back")
    }

    func testOneQuestionOnEachScreenAndBackKeepsEverything() throws {
        for size in [DynamicTypeSize.large, .accessibility3] {
            let b = box(stops: 2)
            try onScreen(Page(box: b), size: size) { root in
                var said = labels(root)
                XCTAssertTrue(said.contains("Where did you go?"), "\(size): \(said)")
                XCTAssertTrue(said.contains { $0.hasSuffix("1 of 3") }, "\(said)")
                XCTAssertTrue(said.contains("Close"), "\(said)")
                XCTAssertFalse(said.contains("Who was there?") || said.contains("Name the night"), "\(said)")

                try tap("Next", root)
                said = labels(root)
                XCTAssertTrue(said.contains("Who was there?"), "\(size): \(said)")
                XCTAssertFalse(said.contains("Where did you go?"), "\(said)")
                XCTAssertNotNil(ScreenElements.button("Just me", in: ScreenElements.elements(in: root)), "nobody yet: \(said)")
                try tap(Self.faces[0].label(added: false), root)
                XCTAssertEqual(b.flow.tagged, [Self.ava])

                try tap("Next", root)
                said = labels(root)
                XCTAssertTrue(said.contains { $0.hasSuffix("3 of 3") }, "\(size): \(said)")
                let names = NightNameChips.suggestions(autoName: "", date: b.flow.date, areas: b.flow.stops.map(\.area),
                                                       categories: b.flow.stops.map(\.category))
                XCTAssertTrue(said.contains(try XCTUnwrap(names.first)), "names to pick show without a tap: \(said)")
                b.flow.title = "WV Holiday Bar Crawl"

                try tap("Back", root)
                try tap("Back", root)
                XCTAssertTrue(labels(root).contains { $0.hasPrefix("Stop 1: Dante") }, "\(labels(root))")
            }
            XCTAssertEqual(b.flow.title, "WV Holiday Bar Crawl")
            XCTAssertEqual(b.flow.stops.count, 2)
            XCTAssertEqual(b.flow.tagged, [Self.ava])
            XCTAssertEqual(b.flow.phase, "log")
        }
    }

    /// No grey button with a line under it: the line comes with a tap too soon, and goes once it's answered.
    func testAButtonTappedTooSoonSaysWhatsMissing() throws {
        let b = box()
        try onScreen(Page(box: b)) { root in
            XCTAssertFalse(labels(root).contains("Add a place first"), "nothing before a tap: \(labels(root))")
            try tap("Next", root)
            XCTAssertTrue(labels(root).contains("Add a place first"), "\(labels(root))")
            XCTAssertTrue(labels(root).contains("Where did you go?"), "it stays")
            b.flow.stops = box(stops: 1).flow.stops
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            XCTAssertFalse(labels(root).contains("Add a place first"), "\(labels(root))")
            try tap("Next", root)
            try tap("Just me", root)

            XCTAssertFalse(labels(root).contains(NightName.prompt), "asked once: \(labels(root))")
            try tap("Rank it", root)
            XCTAssertTrue(labels(root).contains(NightName.prompt), "\(labels(root))")
            XCTAssertEqual(b.flow.phase, "log", "a night isn't ranked without a name")

            b.flow.title = "WV Holiday Bar Crawl"
            b.flow.stops[0].pending = true
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            try tap("Rank it", root)
            XCTAssertTrue(labels(root).contains("Finding the place…"), "\(labels(root))")
            XCTAssertEqual(b.flow.phase, "log")
            b.flow.stops[0].pending = false
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            try tap("Rank it", root)
        }
        XCTAssertEqual(b.flow.phase, "rank")
    }

    /// Nobody is on an Only me night: it isn't asked who was there, either way it became one.
    func testAnOnlyMeNightSkipsWhoWasThere() throws {
        let b = box(stops: 1, title: "WV Holiday Bar Crawl", onlyMe: true)
        try onScreen(Page(box: b)) { root in
            XCTAssertTrue(labels(root).contains { $0.hasSuffix("1 of 2") }, "\(labels(root))")
            try tap("Next", root)
            XCTAssertTrue(labels(root).contains("Name the night"), "\(labels(root))")
            try tap("Only me", root)
            XCTAssertFalse(b.flow.onlyMe)
            try tap("Back", root)
            XCTAssertTrue(labels(root).contains("Who was there?"), "shared again, so it's asked: \(labels(root))")
        }
        XCTAssertTrue(b.memory.askedWho)
    }

    func testTheDateIsOnePillThatOpensTheChoices() throws {
        let b = box(stops: 1)
        try onScreen(Page(box: b)) { root in
            let pill = try XCTUnwrap(ScreenElements.button("When", in: ScreenElements.elements(in: root)), "\(labels(root))")
            XCTAssertGreaterThanOrEqual(pill.accessibilityFrame.height, 43.5)
            XCTAssertFalse(labels(root).contains("Another night"), "\(labels(root))")
            try tap("When", root)
            XCTAssertTrue(labels(root).contains("Another night"), "\(labels(root))")
            try tap("Last night", root)
            XCTAssertFalse(labels(root).contains("Another night"), "a pick puts them away: \(labels(root))")
        }
        XCTAssertNotEqual(b.flow.date, "2026-12-12")
    }

    func testANightPickedUpAgainOpensOnItsFirstQuestionWithNoAnswer() throws {
        XCTAssertEqual(LogNightStep.firstUnfinished(stops: 0, asksPeople: true, hasPeople: true), .places)
        XCTAssertEqual(LogNightStep.firstUnfinished(stops: 1, asksPeople: true, hasPeople: false), .people)
        XCTAssertEqual(LogNightStep.firstUnfinished(stops: 1, asksPeople: false, hasPeople: false), .name)
        XCTAssertEqual(LogNightStep.firstUnfinished(stops: 1, asksPeople: true, hasPeople: true), .name)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("steps-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LogDraftStore(folder: folder, ownerId: { "me" })
        var typed = box(stops: 1).flow
        typed.tagged = [Self.ava]
        XCTAssertTrue(store.save(typed))
        let b = Box()
        try onScreen(Page(box: b, draft: LogDraftSession(store: store))) { root in
            let said = labels(root)
            XCTAssertTrue(said.contains("Name the night"), "\(said)")
            XCTAssertTrue(said.contains(LogDraftSession.restoredNote.lowercased()), "\(said)")
        }
        XCTAssertEqual(b.flow.stops.map(\.name), ["Dante"])
    }

    /// Finish later is one tap from any of them.
    func testTheXIsOnEveryScreen() throws {
        for sky in [true, false] {
            for step in LogNightStep.allCases {
                let b = box(stops: 1)
                b.memory.step = step
                try onScreen(Page(box: b, sky: sky)) { root in
                    XCTAssertEqual(labels(root).contains("Back"), step != .places, "\(step): \(labels(root))")
                    b.flow = box().flow   // Nothing on it, so there's nothing to ask about.
                    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                    try tap("Close", root)
                }
                XCTAssertTrue(b.closed, "\(step), sky \(sky)")
            }
        }
    }

    /// One thing to VoiceOver, on every screen: the places, who was there and the name.
    func testTheSkySaysWhatsOnTheNight() throws {
        let b = box()
        try onScreen(Page(box: b)) { root in
            b.flow.stops = box(stops: 2).flow.stops.reversed()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            XCTAssertTrue(labels(root).contains("Dante, Smalls"), "in the night's order: \(labels(root))")
            try tap("Next", root)
            try tap(Self.faces[0].label(added: false), root)
            XCTAssertTrue(labels(root).contains("Dante, Smalls. Ava"), "\(labels(root))")
            try tap("Next", root)
            b.flow.title = "WV Holiday Bar Crawl"
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            XCTAssertTrue(labels(root).contains("Dante, Smalls. Ava. WV Holiday Bar Crawl"), "\(labels(root))")
            try tap("Rank it", root)
        }
        XCTAssertGreaterThan(b.memory.skyHeight, 0, "it leaves with the night")
    }

    /// At the accessibility sizes, and with the flag off, the steps are as they were.
    func testWithoutTheSkyTheStepsAreAsTheyWere() throws {
        for (sky, size) in [(false, DynamicTypeSize.large), (true, .accessibility3)] {
            let b = box(stops: 2, title: "WV Holiday Bar Crawl")
            try onScreen(Page(box: b, sky: sky), size: size) { root in
                XCTAssertFalse(labels(root).contains { $0.hasPrefix("Dante, Smalls") }, "\(size): \(labels(root))")
                XCTAssertTrue(labels(root).contains { $0.hasPrefix("Stop 1: Dante") }, "\(size): \(labels(root))")
                try tap("Next", root)
                try tap("Just me", root)
                try tap("Rank it", root)
            }
            XCTAssertEqual(b.flow.phase, "rank")
            XCTAssertEqual(b.memory.skyHeight, 0)
        }
    }

    func testNobodyIsOnTheSkyOfAnOnlyMeNight() {
        var flow = box(stops: 2, title: "Late one", onlyMe: true).flow
        flow.tagged = [Self.ava]
        XCTAssertEqual(LogNightSkyNight(flow).spoken, "Dante, Smalls. Late one")
        XCTAssertEqual(LogNightSkyNight(flow, shown: 1).places.map(\.name), ["Dante"], "one at a time from the photos")
    }

    /// "No photos from Wed, Dec 30." isn't worth a line here. Which photos Lore can see still is.
    func testADayWithNoPhotosSaysNothing() throws {
        for (limited, says) in [(false, false), (true, true)] {
            let view = LNPhotoSuggestions(date: "2026-12-12", access: .allowed, limited: limited, phase: .nothing(.noPhotos),
                                          suggestions: [], skipsNoPhotos: true, onAdd: { _ in })
            try ScreenElements.read(VStack { Text("Page"); view }) { elements in
                XCTAssertEqual(ScreenElements.labels(elements).count > 1, says, "\(ScreenElements.labels(elements))")
            }
        }
    }

    /// "Mol-liebuching-er" took three lines.
    func testALongNameUnderAFaceStaysOnOneLine() {
        func height(_ name: String) -> CGFloat {
            let face = WhoFaceSuggestion(person: WhoPastPerson(name: name, friend: nil, nights: 1, lastDate: "2026-12-05"))
            let host = UIHostingController(rootView: WhoToggleFace(face: face, on: false, action: {}).frame(width: 64))
            return host.sizeThatFits(in: CGSize(width: 64, height: 1_000)).height
        }
        XCTAssertEqual(height("maximilianbartholomew"), height("Sam"), accuracy: 0.5)
    }
}
