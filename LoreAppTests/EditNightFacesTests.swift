import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Photos added in Edit night are checked for faces as they are while logging: two or more, with nobody on
/// the night, and its "Who was there?" row and the screen it opens ask who they were. Once. Offline, with a
/// stand-in for Vision.
@MainActor
final class EditNightFacesTests: XCTestCase {
    private var session: TestSession!
    private let night = "3c3c3c3c-3333-4333-8333-333333333333"
    private let dante = "4c4c4c4c-3333-4333-8333-333333333333"
    private let smalls = "5c5c5c5c-3333-4333-8333-333333333333"
    private let friendsNight = "6c6c6c6c-3333-4333-8333-333333333333"
    private let sam = SBFriend(id: "55555555-5555-4555-8555-555555555555", username: "sam.k", displayName: "Sam", avatarUrl: nil)

    private let facesRow = "\(FacesAsk.title) \(UntaggedNight.action)"
    private let plainRow = "Who was there? \(UntaggedNight.action)"

    override func setUp() async throws {
        session = .signedIn("77777777-7777-4777-8777-777777777777")
        OwnNightVisibility.shared.setForTesting([:])
        StubNetwork.start { _ in (200, "[]") }
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        OwnNightVisibility.shared.setForTesting([:])
        RankedCopies.forget(source: friendsNight, copy: night)
        session.end()
    }

    // MARK: Stand-ins

    /// Counts the photos it's given, and remembers whether it was ever asked on the main thread.
    private final class Eyes: @unchecked Sendable {
        private let lock = NSLock()
        private var seen = 0, onMain = false
        var looks: Int { lock.withLock { seen } }
        var lookedOnMain: Bool { lock.withLock { onMain } }
        func looked() { lock.withLock { seen += 1; onMain = onMain || Thread.isMainThread } }
    }
    private struct CannotLook: Error {}

    private func finder(_ eyes: Eyes, faces: Int = 0, fails: Bool = false) -> NightFaceFinder {
        NightFaceFinder(count: { _ in
            eyes.looked()
            if fails { throw CannotLook() }
            return faces
        })
    }

    private func photo() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { ctx in
            UIColor.gray.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    private func savedModel(person: String = "") -> AppModel {
        let model = AppModel()
        model.isSignedIn = { false }
        var db = emptyDatabase()
        db.evenings[night] = Evening(id: night, title: "WV Holiday Bar Crawl", person: person, date: "2026-12-12",
                                     stopIds: [dante, smalls])
        db.items[dante] = Venue(id: dante, name: "Dante", category: .dinner, eveningId: night, bucket: .loved, timeMinutes: 19 * 60)
        db.items[smalls] = Venue(id: smalls, name: "Smalls", category: .club, eveningId: night, bucket: .loved, timeMinutes: 22 * 60)
        db.eveningRank = [night]
        model.db = db
        return model
    }

    // MARK: Reading the screen

    private func spin(_ time: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(time)) }

    /// Done as soon as it's true. The limit is for a slow Mac, where a sheet alone can take over eight seconds.
    private func wait(_ done: () -> Bool) {
        let deadline = Date().addingTimeInterval(45)
        while !done() && Date() < deadline { spin(0.05) }
    }

    private func labels(_ root: UIView) -> [String] { ScreenElements.labels(ScreenElements.elements(in: root)) }

    private func sheet(over root: UIView) -> UIView? { root.window?.rootViewController?.presentedViewController?.view }

    private func tap(_ label: String, in root: UIView) throws {
        let button = try XCTUnwrap(ScreenElements.button(label, in: ScreenElements.elements(in: root)), "\(labels(root))")
        XCTAssertTrue(button.accessibilityActivate())
    }

    /// Opens "Who was there?" from the row and returns the words at its top, then cancels.
    private func whatTheSheetAsks(_ row: String, in root: UIView) throws -> [String] {
        root.window?.makeKey()
        try tap(row, in: root)
        let titles = [FacesAsk.title, "Who was there?"]
        wait { sheet(over: root).map { labels($0).contains(where: titles.contains) } ?? false }
        // Still on its way up, a slow Mac can lose the Cancel.
        wait { root.window?.rootViewController?.presentedViewController?.isBeingPresented != true }
        let open = try XCTUnwrap(sheet(over: root), "the row opened nothing")
        let asked = labels(open).filter(titles.contains)
        try tap("Cancel", in: open)
        wait { sheet(over: root) == nil }
        XCTAssertNil(sheet(over: root))
        return asked
    }

    /// Edit night itself, with photos picked on its stops.
    private func editNight(_ picked: [String: [UIImage]], _ model: AppModel, _ finder: NightFaceFinder,
                           _ body: (UIView) throws -> Void) throws {
        try ScreenElements.onScreen(EditNightView(eveningId: night, model: model, isPresented: .constant(true),
                                                  pickedPhotos: picked, faceFinder: finder), body)
    }

    // MARK: On Edit night

    /// The people on the photos are asked about on the row and on the screen it opens, and nobody is put on
    /// the night. The two faces are on two stops: they count together, as while logging.
    func testPhotosAddedToStopsAskWhoTheyWereOnTheRowAndTheScreenItOpens() throws {
        let eyes = Eyes(), model = savedModel()
        try editNight([dante: [photo()], smalls: [photo()]], model, finder(eyes, faces: 1)) { root in
            wait { labels(root).contains(facesRow) }
            XCTAssertTrue(labels(root).contains(facesRow), "\(labels(root))")
            XCTAssertFalse(labels(root).contains(plainRow), "one question, not two")
            XCTAssertEqual(try whatTheSheetAsks(facesRow, in: root), [FacesAsk.title])
        }
        XCTAssertEqual(eyes.looks, 2)
        XCTAssertFalse(eyes.lookedOnMain, "never on the main thread")
        XCTAssertEqual(model.db.evenings[night]?.person, "")
        XCTAssertTrue((model.db.nightTags[night] ?? []).isEmpty, "nobody is put on it for you")
        XCTAssertFalse(StubNetwork.requests.contains { $0.method != "GET" && $0.path.contains("night_tags") })
    }

    /// One face, none, or a phone that can't look: the usual words in both places.
    func testOneFaceNoFacesAndAFailureKeepTheUsualQuestion() throws {
        let one = Eyes(), none = Eyes(), broken = Eyes()
        for (eyes, finder) in [(one, finder(one, faces: 1)), (none, finder(none)), (broken, finder(broken, fails: true))] {
            try editNight([smalls: [photo()]], savedModel(), finder) { root in
                wait { eyes.looks == 1 }
                spin(0.3)
                XCTAssertEqual(eyes.looks, 1)
                XCTAssertTrue(labels(root).contains(plainRow), "\(labels(root))")
                XCTAssertFalse(labels(root).contains(facesRow), "\(labels(root))")
                XCTAssertEqual(try whatTheSheetAsks(plainRow, in: root), ["Who was there?"])
            }
        }
    }

    func testWithNoPhotosAddedNothingIsLookedAt() throws {
        let eyes = Eyes()
        try editNight([:], savedModel(), finder(eyes, faces: 2)) { root in
            spin(1)
            XCTAssertTrue(labels(root).contains(plainRow), "\(labels(root))")
        }
        XCTAssertEqual(eyes.looks, 0)
    }

    func testANightWithPeopleIsNotLookedAt() throws {
        let eyes = Eyes()
        try editNight([smalls: [photo()]], savedModel(person: "Maya"), finder(eyes, faces: 2)) { root in
            spin(1)
            XCTAssertTrue(labels(root).contains("Anyone else? \(UntaggedNight.action)"), "\(labels(root))")
            XCTAssertFalse(labels(root).contains { $0.contains(FacesAsk.lead) }, "\(labels(root))")
        }
        XCTAssertEqual(eyes.looks, 0)
    }

    func testAnOnlyMeNightIsNotLookedAtOrAskedAbout() throws {
        OwnNightVisibility.shared.setForTesting([night: true])
        let eyes = Eyes()
        try editNight([smalls: [photo()]], savedModel(), finder(eyes, faces: 2)) { root in
            spin(1)
            XCTAssertFalse(labels(root).contains(plainRow), "\(labels(root))")
            XCTAssertFalse(labels(root).contains(facesRow), "\(labels(root))")
        }
        XCTAssertEqual(eyes.looks, 0)
    }

    /// Ranking a friend's night never looks at your photos of it, and neither does editing your copy.
    func testYourCopyOfAFriendsNightIsNotLookedAt() throws {
        RankedCopies.record(source: friendsNight, copy: night)
        let eyes = Eyes()
        try editNight([smalls: [photo()]], savedModel(), finder(eyes, faces: 2)) { root in
            spin(1)
            XCTAssertFalse(labels(root).contains(facesRow), "\(labels(root))")
        }
        XCTAssertEqual(eyes.looks, 0)
    }

    // MARK: As photos come in

    private final class Added: ObservableObject {
        @Published var photos: [UIImage] = []
        @Published var tagged: [SBFriend] = []
    }
    private struct People: View {
        @ObservedObject var added: Added
        let model: AppModel
        let nightId: String
        let finder: NightFaceFinder
        var body: some View {
            EditNightPeople(model: model, nightId: nightId, tagged: added.tagged, tagsKnown: true,
                            newPhotos: added.photos, faceFinder: finder)
        }
    }

    /// Photos finish loading after the screen is up, one by one, and can be taken off again.
    func testPhotosThatArriveLaterAreLookedAtAndTakingThemOffTakesTheWordsAway() throws {
        let added = Added(), eyes = Eyes()
        try ScreenElements.onScreen(People(added: added, model: savedModel(), nightId: night, finder: finder(eyes, faces: 1))) { root in
            XCTAssertTrue(labels(root).contains(plainRow), "\(labels(root))")
            added.photos.append(photo())
            wait { eyes.looks == 1 }
            spin(0.3)
            XCTAssertTrue(labels(root).contains(plainRow), "one face so far: \(labels(root))")
            added.photos.append(photo())
            wait { labels(root).contains(facesRow) }
            XCTAssertTrue(labels(root).contains(facesRow), "\(labels(root))")
            added.photos.removeLast()
            wait { labels(root).contains(plainRow) }
            XCTAssertTrue(labels(root).contains(plainRow), "\(labels(root))")
        }
    }

    /// Asked, and closed without an answer: it's the plain question from then on, whatever is added next.
    func testItAsksThisWayOnlyOnce() throws {
        let added = Added(), eyes = Eyes(), model = savedModel()
        added.photos = [photo()]
        try ScreenElements.onScreen(People(added: added, model: model, nightId: night, finder: finder(eyes, faces: 2))) { root in
            wait { labels(root).contains(facesRow) }
            XCTAssertEqual(try whatTheSheetAsks(facesRow, in: root), [FacesAsk.title])
            wait { labels(root).contains(plainRow) }
            added.photos.append(photo())
            spin(1)
            XCTAssertTrue(labels(root).contains(plainRow), "\(labels(root))")
            XCTAssertFalse(labels(root).contains(facesRow), "\(labels(root))")
            XCTAssertEqual(try whatTheSheetAsks(plainRow, in: root), ["Who was there?"])
        }
        XCTAssertEqual(eyes.looks, 1, "photos added after it asked aren't looked at")
        XCTAssertEqual(model.db.evenings[night]?.person, "")
    }

    /// Opening the plain question first doesn't use it up: faces added after that are still asked about.
    func testOpeningThePlainQuestionBeforeAddingPhotosDoesNotCount() throws {
        let added = Added()
        try ScreenElements.onScreen(People(added: added, model: savedModel(), nightId: night, finder: finder(Eyes(), faces: 2))) { root in
            XCTAssertEqual(try whatTheSheetAsks(plainRow, in: root), ["Who was there?"])
            added.photos = [photo()]
            wait { labels(root).contains(facesRow) }
            XCTAssertTrue(labels(root).contains(facesRow), "\(labels(root))")
        }
    }

    /// Someone on the night, or Only me, takes the words away.
    func testTaggingSomeoneOrOnlyMeTakesTheWordsAway() throws {
        let added = Added()
        added.photos = [photo()]
        try ScreenElements.onScreen(People(added: added, model: savedModel(), nightId: night, finder: finder(Eyes(), faces: 2))) { root in
            wait { labels(root).contains(facesRow) }
            XCTAssertTrue(labels(root).contains(facesRow), "\(labels(root))")
            added.tagged = [sam]
            wait { !labels(root).contains(facesRow) }
            XCTAssertTrue(labels(root).contains("Anyone else? \(UntaggedNight.action)"), "\(labels(root))")
            added.tagged = []
            OwnNightVisibility.shared.setForTesting([night: true])
            spin(0.5)
            XCTAssertFalse(labels(root).contains(facesRow), "\(labels(root))")
            XCTAssertFalse(labels(root).contains(plainRow), "\(labels(root))")
        }
    }

    // MARK: What leaves the phone

    func testNothingAboutTheFacesIsSentOrKept() throws {
        let before = Set(UserDefaults.standard.dictionaryRepresentation().keys)
        try editNight([smalls: [photo()]], savedModel(), finder(Eyes(), faces: 4)) { root in
            wait { labels(root).contains(facesRow) }
            XCTAssertTrue(labels(root).contains(facesRow), "\(labels(root))")
        }
        for sent in StubNetwork.requests {
            let text = sent.path + String(decoding: sent.body ?? Data(), as: UTF8.self)
            XCTAssertFalse(text.lowercased().contains("face"), text)
        }
        let kept = Set(UserDefaults.standard.dictionaryRepresentation().keys).subtracting(before)
        XCTAssertFalse(kept.contains { $0.lowercased().contains("face") }, "\(kept)")
    }
}
