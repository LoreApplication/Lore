import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Two or more faces in a night's photos change what "Who was there?" says, and nothing else: it isn't asked more often,
/// nobody is put on the night, and an Only me night isn't looked at. Offline, with a stand-in for Vision.
@MainActor
final class FacesAskAppTests: XCTestCase {
    private var session: TestSession!
    private var folder: URL!
    private var models: [AppModel] = []
    private let night = "3b3b3b3b-3333-4333-8333-333333333333"
    private let sam = SBFriend(id: "55555555-5555-4555-8555-555555555555", username: "sam.k", displayName: "Sam", avatarUrl: nil)

    override func setUp() async throws {
        session = .signedIn("77777777-7777-4777-8777-777777777777")
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("faces-\(UUID().uuidString)", isDirectory: true)
        StubNetwork.start { _ in (200, "[]") }
    }

    override func tearDown() async throws {
        for model in models { await model.peopleWritesDoneForTesting() }
        models = []
        StubNetwork.stop()
        _ = NightTagQueue.shared.take(nightId: night)
        OwnNightVisibility.shared.setForTesting([:])
        try? FileManager.default.removeItem(at: folder)
        session.end()
    }

    // MARK: Stand-ins

    /// Counts what it's given, by picture, and remembers how it was asked.
    private final class Eyes: @unchecked Sendable {
        private let lock = NSLock()
        private var seen = 0, onMain = false
        var looks: Int { lock.withLock { seen } }
        var lookedOnMain: Bool { lock.withLock { onMain } }
        func looked() { lock.withLock { seen += 1; onMain = onMain || Thread.isMainThread } }
    }
    private struct CannotLook: Error {}

    private func finder(_ eyes: Eyes, faces: Int = 0, inOnly picture: UIImage? = nil, fails: Bool = false) -> NightFaceFinder {
        NightFaceFinder(count: { photo in
            eyes.looked()
            if fails { throw CannotLook() }
            if let picture { return photo === picture ? faces : 0 }
            return faces
        })
    }

    private func photo() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { ctx in
            UIColor.gray.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    private func looked(_ ask: NightFacesAsk, _ photos: [UIImage], offered: Bool = true, onNight: Int = 0) async -> Bool {
        await ask.run(ask.look(photos, offered: offered, onNight: onNight))
        return ask.shows
    }

    private func ask(_ finder: NightFaceFinder) -> NightFacesAsk { NightFacesAsk(finder: finder, settle: 0) }

    // MARK: Looking

    func testFacesInAnyStopsPhotosAskWhoTheyWere() async {
        let eyes = Eyes(), group = photo()
        let shows = await looked(ask(finder(eyes, faces: 3, inOnly: group)), [photo(), photo(), group, photo()])
        XCTAssertTrue(shows)
        XCTAssertEqual(eyes.looks, 3, "it stops at the first photo with enough faces in it")
        XCTAssertFalse(eyes.lookedOnMain, "never on the main thread")
    }

    func testOneFaceKeepsThePlainQuestionAndTwoFacesGiveTheNewWords() throws {
        for faces in [1, 2] {
            let shown = Shown(), eyes = Eyes()
            try onScreen(ranked(photos: [photo()]), savedModel(), finder(eyes, faces: faces), shown: shown) { root in
                waitForTheLook(eyes)
                try openTheQuestion(in: root)
                let seen = labels(root)
                XCTAssertEqual(seen.contains(FacesAsk.title), faces == 2, "face count: " + String(faces) + ", " + String(describing: seen))
                XCTAssertEqual(seen.contains("Who was there?"), faces == 1, "face count: " + String(faces) + ", " + String(describing: seen))
            }
        }
    }

    func testNoFacesNoPhotosAndAFailureLeaveTheUsualQuestion() async {
        let none = Eyes(), empty = Eyes(), broken = Eyes()
        let withoutFaces = await looked(ask(finder(none)), [photo(), photo()])
        XCTAssertFalse(withoutFaces)
        XCTAssertEqual(none.looks, 2)
        let withoutPhotos = await looked(ask(finder(empty, faces: 2)), [])
        XCTAssertFalse(withoutPhotos)
        XCTAssertEqual(empty.looks, 0)
        let failed = await looked(ask(finder(broken, fails: true)), [photo(), photo()])
        XCTAssertFalse(failed)
        XCTAssertEqual(broken.looks, 2, "one photo it can't read doesn't stop the next")
    }

    /// The real one, on a picture of nobody. Where Vision can't run it's the same answer.
    func testThePhonesOwnLookFindsNobodyInAPlainPicture() async {
        let faces = await NightFaceFinder().faces(in: [photo(), UIImage()])
        XCTAssertEqual(faces, 0)
    }

    func testANightWithPeopleOrOnlyMeIsNeverLookedAt() async {
        let eyes = Eyes()
        let ask = ask(finder(eyes, faces: 2))
        let withPeople = await looked(ask, [photo()], onNight: 1)
        let onlyMe = await looked(ask, [photo()], offered: false)
        XCTAssertFalse(withPeople)
        XCTAssertFalse(onlyMe)
        XCTAssertEqual(eyes.looks, 0)
    }

    /// Photos added later are looked at, and taking the one with faces off takes the words with it.
    func testPhotosAddedAndTakenOffLater() async {
        let eyes = Eyes(), group = photo(), room = photo()
        let ask = ask(finder(eyes, faces: 2, inOnly: group))
        let before = await looked(ask, [room])
        let added = await looked(ask, [room, group])
        let takenOff = await looked(ask, [room])
        XCTAssertEqual([before, added, takenOff], [false, true, false])
    }

    /// Tagging someone keeps the words where they are; Only me takes them away at once.
    func testTheWordsStayWhileYouAnswerAndGoWithOnlyMe() async {
        let eyes = Eyes(), group = photo()
        let ask = ask(finder(eyes, faces: 2))
        let first = ask.look([group], offered: true, onNight: 0)
        await ask.run(first)
        XCTAssertEqual(ask.look([group], offered: true, onNight: 1), first, "nothing is looked at again")
        XCTAssertNotEqual(ask.look([photo()], offered: true, onNight: 1), first, "another photo is")
        let onlyMe = await looked(ask, [group], offered: false, onNight: 1)
        XCTAssertFalse(onlyMe)
    }

    func testALookThatWasCalledOffSaysNothing() async {
        let ask = ask(finder(Eyes(), faces: 2))
        let look = ask.look([photo()], offered: true, onNight: 0)
        let task = Task { await ask.run(look) }
        task.cancel()
        await task.value
        XCTAssertFalse(ask.shows)
    }

    // MARK: In the log flow

    private final class Shown: ObservableObject {
        @Published var presented = true
        @Published var logged = false
        /// False takes the flow off the screen, as its parent does when the sheet goes.
        @Published var mounted = true
        /// For the flow's `isPresented` to hold on to (see `FlowLife`).
        var life: FlowLife?
    }
    /// Fulfils `over` once nothing holds it. The flow's `isPresented` does, so the screen holds it while the flow is on
    /// it, and so does every task of the flow's that can still look at that: after `over`, none is left to ask.
    private final class FlowLife {
        private let over: XCTestExpectation
        init(_ over: XCTestExpectation) { self.over = over }
        deinit { over.fulfill() }
    }
    private struct Flow: View {
        @ObservedObject var shown: Shown
        let model: AppModel
        let prefill: FlowState
        let store: LogDraftStore
        let finder: NightFaceFinder
        var body: some View {
            if shown.mounted {
                let life = shown.life
                let presented = Binding(get: { [shown] in _ = life; return shown.presented },
                                        set: { [shown] in _ = life; shown.presented = $0 })
                AddFlowView(model: model, auth: AuthModel(), isPresented: presented, didLogNight: $shown.logged,
                            prefill: prefill, draftStore: store, faceFinder: finder)
            }
        }
    }

    private func savedModel(person: String = "") -> AppModel {
        let m = AppModel()
        m.isSignedIn = { false }
        var db = emptyDatabase()
        db.evenings[night] = Evening(id: night, title: "WV Holiday Bar Crawl", person: person, date: "2026-12-12", stopIds: [])
        db.eveningRank = [night]
        m.db = db
        models.append(m)
        return m
    }

    /// A drafted night, just ranked: two stops, the second with the photos.
    private func ranked(photos: [UIImage], person: String = "", onlyMe: Bool = false) -> FlowState {
        var flow = FlowState()
        flow.phase = "reveal"
        flow.title = "WV Holiday Bar Crawl"
        flow.date = "2026-12-12"
        flow.person = person
        flow.onlyMe = onlyMe
        flow.stops = [StopDraft(tmpId: "t1", name: "Dante", category: .dinner),
                      StopDraft(tmpId: "t2", name: "Smalls", category: .club)]
        flow.stops[1].photos = photos
        var result = RevealResult(nightScore: 8.6, position: 1, total: 1, aggregate: 8.6, stops: [], person: person,
                                  title: flow.title, bucket: .loved, showNightScore: false, showStopScores: false,
                                  date: flow.date)
        result.nightId = night
        flow.result = result
        return flow
    }

    private func onScreen(_ flow: FlowState, _ model: AppModel, _ finder: NightFaceFinder, shown: Shown,
                          _ body: (UIView) throws -> Void) throws {
        let uid = "77777777-7777-4777-8777-777777777777"
        try ScreenElements.onScreen(Flow(shown: shown, model: model, prefill: flow,
                                         store: LogDraftStore(folder: folder, ownerId: { uid }), finder: finder)) { root in
            try runUntil("the reveal") { button("Done", in: root) != nil }
            root.window?.makeKey()
            try body(root)
        }
    }

    /// Which question Done opens depends on the look, which a busy Mac can take seconds to get to.
    private func waitForTheLook(_ eyes: Eyes) {
        let giveUp = Date().addingTimeInterval(20)
        while eyes.looks == 0, Date() < giveUp { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        // The look has only started: its answer still has to come back to the main thread and redraw the page.
        RunLoop.main.run(until: Date().addingTimeInterval(2))
    }

    private func labels(_ root: UIView) -> [String] { ScreenElements.labels(ScreenElements.elements(in: root)) }

    /// Done on the reveal, which opens the question.
    private func openTheQuestion(in root: UIView) throws {
        try press("Done", in: root)
        try runUntil("the question") {
            button("Back to the reveal", in: root) != nil && button("Done", in: root) != nil
        }
    }

    private func goBackToTheReveal(in root: UIView) throws {
        try press("Back to the reveal", in: root)
        try runUntil("the reveal again") {
            button("Back to the reveal", in: root) == nil && button("Done", in: root) != nil
        }
    }

    /// The Done that ends the log.
    private func finish(_ shown: Shown, in root: UIView) throws {
        try press("Done", in: root)
        try runUntil("the end of the log") { !shown.presented }
    }

    /// What the flow was still sending has gone out: nothing more is asked for in 0.8 s.
    private func waitForTheLastRequest() {
        var before = -1
        for _ in 0..<40 where before != StubNetwork.requests.count {
            before = StubNetwork.requests.count
            RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        }
    }

    /// Done opens the one question there is, in the faces words. Done there, with nobody picked, ends the
    /// log: nobody was tagged and it never asks again.
    func testAfterRankingFacesChangeTheOneQuestionAndSkippingItEndsTheLog() throws {
        let shown = Shown(), model = savedModel(), eyes = Eyes()
        try onScreen(ranked(photos: [photo()]), model, finder(eyes, faces: 2), shown: shown) { root in
            waitForTheLook(eyes)
            try openTheQuestion(in: root)
            XCTAssertTrue(labels(root).contains(FacesAsk.title), "\(labels(root))")
            XCTAssertFalse(labels(root).contains("Who was there?"), "one question, not two: \(labels(root))")
            XCTAssertTrue(shown.presented)
            try finish(shown, in: root)
        }
        XCTAssertFalse(shown.presented)
        XCTAssertTrue(shown.logged)
        XCTAssertEqual(eyes.looks, 1)
        XCTAssertEqual(model.db.evenings[night]?.person, "", "nobody is put on it for you")
        XCTAssertTrue((model.db.nightTags[night] ?? []).isEmpty)
    }

    /// Back without answering: from then on it's the plain row, and Done ends the log.
    func testItIsAskedThisWayOnlyOnce() throws {
        let shown = Shown(), eyes = Eyes()
        try onScreen(ranked(photos: [photo()]), savedModel(), finder(eyes, faces: 2), shown: shown) { root in
            waitForTheLook(eyes)
            try openTheQuestion(in: root)
            try goBackToTheReveal(in: root)
            XCTAssertTrue(labels(root).contains { $0.contains("Who was there?") }, "\(labels(root))")
            XCTAssertFalse(labels(root).contains { $0.contains(FacesAsk.lead) }, "\(labels(root))")
            try finish(shown, in: root)
        }
        XCTAssertFalse(shown.presented)
    }

    func testWithoutFacesOrWhenItCannotLookItAsksAsBefore() throws {
        for fails in [false, true] {
            let shown = Shown(), eyes = Eyes()
            try onScreen(ranked(photos: [photo()]), savedModel(), finder(eyes, fails: fails), shown: shown) { root in
                waitForTheLook(eyes)
                try openTheQuestion(in: root)
                XCTAssertTrue(labels(root).contains("Who was there?"), "\(labels(root))")
                XCTAssertFalse(labels(root).contains(FacesAsk.title), "\(labels(root))")
            }
        }
    }

    func testANightWithPeopleAndAnOnlyMeNightAreNotAskedAbout() throws {
        for flow in [ranked(photos: [photo()], person: "Maya"), ranked(photos: [photo()], onlyMe: true)] {
            let shown = Shown(), eyes = Eyes()
            try onScreen(flow, savedModel(person: flow.person), finder(eyes, faces: 2), shown: shown) { root in
                // Long enough for a look to have started: it waits 0.3 s for the photos to stop coming.
                RunLoop.main.run(until: Date().addingTimeInterval(0.8))
                XCTAssertFalse(labels(root).contains { $0.contains(FacesAsk.lead) }, "\(labels(root))")
                try finish(shown, in: root)
            }
            XCTAssertFalse(shown.presented, "Done just ends it")
            XCTAssertEqual(eyes.looks, 0)
        }
    }

    // MARK: The other places it's asked

    func testTheNightsPageAsksInTheSamePlace() throws {
        for faces in [true, false] {
            let page = LogNightView(flow: .constant(FlowState()), auth: AuthModel(), onClose: {}, whoFaces: [], asksAboutFaces: faces, inSteps: false)
            try ScreenElements.read(XLLayoutProbe.flowPage(page)) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertEqual(labels.contains(FacesAsk.title), faces, "\(labels)")
                XCTAssertEqual(labels.contains("Who was there?"), !faces, "\(labels)")
            }
        }
        // An Only me night has nobody on it, whatever its photos show.
        let onlyMe = LogNightView(flow: .constant(FlowState()), auth: AuthModel(), onClose: {}, whoFaces: nil, asksAboutFaces: true, inSteps: false)
        try ScreenElements.read(XLLayoutProbe.flowPage(onlyMe)) { elements in
            XCTAssertFalse(ScreenElements.labels(elements).contains(FacesAsk.title))
        }
    }

    func testTheRowAfterRankingAndTheOneOnEditNight() throws {
        let reveal = RevealStepView(result: try XCTUnwrap(ranked(photos: []).result), onDone: {}, onWho: {},
                                    asksAboutFaces: true, animatesIn: false)
        try ScreenElements.read(reveal) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertTrue(labels.contains { $0.contains(FacesAsk.lead) && $0.contains(FacesAsk.question) }, "\(labels)")
        }
        try ScreenElements.read(WhoWasThereAskRow(hasPeople: false, faces: true) {}) { elements in
            XCTAssertEqual(ScreenElements.labels(elements), ["\(FacesAsk.title) Add people"])
        }
        try ScreenElements.read(WhoWasThereAskRow(hasPeople: true, faces: true) {}) { elements in
            XCTAssertEqual(ScreenElements.labels(elements), ["Anyone else? Add people"], "someone is on it now")
        }
    }

    // MARK: Badge checks belong to the flow that started them

    private var badgeChecks: Int {
        StubNetwork.requests.filter { $0.path == "/rest/v1/rpc/my_badge_progress" }.count
    }

    /// Gives the screen and the flow's tasks their turns on the main run loop until `ready`. Nothing is decided by how
    /// long that takes: the limit is only when to give up.
    private func runUntil(_ what: String, _ ready: () -> Bool) throws {
        let giveUp = Date().addingTimeInterval(30)
        while !ready() {
            _ = try XCTUnwrap(Date() < giveUp ? true : nil, "never got to \(what)")
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
    }

    private func button(_ label: String, in root: UIView) -> NSObject? {
        ScreenElements.button(label, in: ScreenElements.elements(in: root))
    }

    /// As soon as `label` is there, with nothing waited for afterwards.
    private func press(_ label: String, in root: UIView) throws {
        try runUntil("the \(label) button") { button(label, in: root) != nil }
        XCTAssertTrue(try XCTUnwrap(button(label, in: root)).accessibilityActivate())
    }

    /// Not an `async` test: from inside one, running the run loop can't start the flow's main actor tasks, so they all
    /// waited until the screen was gone, and one could ask before the flow had been told it went.
    func testBadgeChecksStopWhenTheFlowClosesOrGoesAway() throws {
        for close in [true, false] {
            // Leaving with tonight's first check still to come, and with it made and the second still to come.
            for checkedTonight in [false, true] {
                try leaveTheReveal(close: close, checkedTonight: checkedTonight)
            }
        }
    }

    private func leaveTheReveal(close: Bool, checkedTonight: Bool) throws {
        let how = "closed: \(close), after tonight's first check: \(checkedTonight)"
        let opening = XCTestExpectation(description: "asked as it opened (\(how))")
        opening.assertForOverFulfill = false
        // The one as it opened, and tonight's.
        let tonight = XCTestExpectation(description: "asked for tonight's badges (\(how))")
        tonight.expectedFulfillmentCount = 2
        tonight.assertForOverFulfill = false
        StubNetwork.start { request in
            if request.url?.path == "/rest/v1/rpc/my_badge_progress" {
                opening.fulfill()
                tonight.fulfill()
            }
            return (200, "[]")
        }
        let over = XCTestExpectation(description: "nothing of the flow's is left running (\(how))")
        let shown = Shown()
        shown.life = FlowLife(over)
        let uid = "77777777-7777-4777-8777-777777777777"
        let flow = Flow(shown: shown, model: savedModel(), prefill: ranked(photos: [photo()]),
                        store: LogDraftStore(folder: folder, ownerId: { uid }), finder: finder(Eyes(), faces: 2))
        try ScreenElements.onScreen(flow) { root in
            wait(for: [opening], timeout: 30)
            root.window?.makeKey()
            try press("Done", in: root)
            try press("Back to the reveal", in: root)
            // Coming back to the reveal is what starts tonight's checks.
            try runUntil("the reveal again") {
                button("Back to the reveal", in: root) == nil && button("Done", in: root) != nil
            }
            if checkedTonight { wait(for: [tonight], timeout: 30) }
            if close {
                try press("Done", in: root)
                XCTAssertFalse(shown.presented, how)
            }
            let asked = badgeChecks
            shown.life = nil
            shown.mounted = false
            // A check that was left running would ask first, and only then let go.
            wait(for: [over], timeout: 30)
            XCTAssertEqual(badgeChecks, asked, "no badge request after leaving (\(how))")
        }
    }

    func testRevealChecksForBadgesWhileOpen() throws {
        let shown = Shown()
        try onScreen(ranked(photos: [photo()]), savedModel(), finder(Eyes(), faces: 2), shown: shown) { root in
            try openTheQuestion(in: root)
            try goBackToTheReveal(in: root)
            let before = badgeChecks
            Until.spin(limit: 30) { badgeChecks > before }
            XCTAssertGreaterThan(badgeChecks, before, "the open reveal still checks for new badges")
        }
    }

    // MARK: What leaves the phone

    func testLookingSendsAndKeepsNothing() async {
        // A screen from an earlier test can still be loading its own things: wait until that's over.
        var before = -1
        for _ in 0..<40 where before != StubNetwork.requests.count {
            before = StubNetwork.requests.count
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        let defaults = Set(UserDefaults.standard.dictionaryRepresentation().keys)
        _ = await looked(ask(finder(Eyes(), faces: 4)), [photo()])
        XCTAssertEqual(StubNetwork.requests.count, before, "\(StubNetwork.requests.map(\.path))")
        let added = Set(UserDefaults.standard.dictionaryRepresentation().keys).subtracting(defaults)
        XCTAssertFalse(added.contains { $0.lowercased().contains("face") }, "\(added)")
    }

    /// How many faces there were ends as a yes or no: the object the screens hold has no number in it.
    func testOnlyAYesOrNoComesOutOfALook() async {
        let ask = ask(finder(Eyes(), faces: 4))
        let shows = await looked(ask, [photo()])
        XCTAssertTrue(shows)
        let kept = Mirror(reflecting: ask).children
        XCTAssertEqual(kept.compactMap(\.label).sorted(), ["_shows", "finder", "settle"])
        XCTAssertFalse(kept.contains { $0.value is Int }, "\(kept.map(\.label))")
    }

    /// The same night ranked and finished with a crowd in its photos and with nobody: the same requests go out,
    /// nothing is waiting to be told to Lore's places data, and nothing on the phone or in a request says "face".
    func testARankedNightSendsTheSameWhateverTheCount() throws {
        var sent: [[String]] = []
        for faces in [0, 7] {
            StubNetwork.start { _ in (200, "[]") }
            let shown = Shown(), model = savedModel(), eyes = Eyes(), waiting = DeepvisionFeedbackOutbox.shared.heldCount
            try onScreen(ranked(photos: [photo()]), model, finder(eyes, faces: faces), shown: shown) { root in
                waitForTheLook(eyes)
                try openTheQuestion(in: root)
                XCTAssertEqual(labels(root).contains(FacesAsk.title), faces > 0, "\(labels(root))")
                try finish(shown, in: root)
                waitForTheLastRequest()
            }
            XCTAssertEqual(eyes.looks, 1, "it did look")
            XCTAssertTrue(shown.logged)
            XCTAssertEqual(DeepvisionFeedbackOutbox.shared.heldCount, waiting)
            let requests = StubNetwork.requests
            for one in requests {
                let whole = "\(one.path) \(one.query) \(String(decoding: one.body ?? Data(), as: UTF8.self))".lowercased()
                XCTAssertFalse(whole.contains("face"), whole)
            }
            sent.append(Set(requests.map { "\($0.method) \($0.path)" }).sorted())
            let saved = String(describing: model.db.evenings[night]).lowercased()
            XCTAssertFalse(saved.contains("face"), saved)
            for case let file as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) ?? .init()
            where file.pathExtension == "json" {
                XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).lowercased().contains("face"), file.lastPathComponent)
            }
        }
        XCTAssertEqual(sent[0], sent[1])
    }

    /// Tagging from it is the usual save: who was there, and never who can see the night or the account.
    func testTaggingChangesNobodysPrivacy() async {
        let model = savedModel()
        let privacy = model.db.evenings[night]?.privacy
        _ = model.addPeople(nightId: night, person: "Sam", friends: [sam], replacing: WhoSaved(person: ""))
        await model.peopleWritesDoneForTesting()
        XCTAssertEqual(model.db.evenings[night]?.privacy, privacy)
        XCTAssertEqual((model.db.nightTags[night] ?? []).map(\.friend.id), [sam.id])
        for sent in StubNetwork.requests where sent.method != "GET" {
            let body = String(decoding: sent.body ?? Data(), as: UTF8.self).lowercased()
            XCTAssertFalse(body.contains("privacy") || body.contains("is_private") || body.contains("face"), "\(sent.path): \(body)")
        }
    }
}
