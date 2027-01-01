import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// "Add your side" begins with your photos from the night: found and picked already, sent only by the
/// button that says so, kept once, and yours on your copy. Offline.
@MainActor
final class SidePhotosTests: XCTestCase {
    private var session: TestSession!
    private let me = "11111111-1111-4111-8111-111111111111"
    private let sam = "52525252-5252-4252-8252-525252525252"
    private let night = "61616161-6161-4161-8161-616161616161"
    private let copy = "62626262-6262-4262-8262-626262626262"

    override func setUp() async throws {
        session = .signedIn(me)
        RankedCopies.removeAll()
        NightAddFinder.shared.removeAll()
    }

    override func tearDown() async throws {
        RankedCopies.removeAll()
        NightAddFinder.shared.removeAll()
        session.end()
    }

    private final class Library: ImportPhotoReading {
        private(set) var access: ImportAccess
        private let after: ImportAccess
        private let count: Int

        init(access: ImportAccess, after: ImportAccess = .allowed, count: Int = 0) {
            self.access = access
            self.after = after
            self.count = count
        }

        func requestAccess() async -> ImportAccess {
            access = after
            return after
        }

        func photos(from start: Date, to end: Date) async -> [ImportPhoto] {
            (0..<count).map { ImportPhoto(id: "p\($0)", takenAt: start.addingTimeInterval(Double($0 + 1) * 600), latitude: 0, longitude: 0) }
        }
    }

    private struct Pictures: ImportPhotoImages {
        func thumbnail(_ id: String) async -> UIImage? { nil }
        func image(_ id: String) async -> UIImage? { UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in } }
    }

    private var post: FeedPost {
        FeedPost(id: night, who: "sam", initials: "S", when: "2h", title: "WV Holiday Bar Crawl", person: "", score: 8, stops: [],
                 rankContext: "", comments: 0, ownerId: sam, nightDate: "2026-12-12", nightId: night)
    }

    private func model(_ library: Library, mine: Bool? = false, uploads: FriendNightPhotos? = nil) -> NightAddModel {
        NightAddModel(library: library, images: Pictures(), visits: { [] },
                      uploads: uploads ?? FriendNightPhotos(send: { _, _, id, _ in "https://x/\(id)" }, undo: { _, _ in }),
                      fetchMine: { _, _ in
                          guard let mine else { throw URLError(.notConnectedToInternet) }
                          return (mine, nil)
                      })
    }

    private func settle(until done: () -> Bool) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(20)) }
    }

    private func page(_ model: NightAddModel, onNext: @escaping () -> Void = {}) -> SidePhotosPage {
        SidePhotosPage(post: post, thenRanks: true, model: model, onNext: onNext, onClose: {})
    }

    // MARK: The page

    func testWhatThePageShows() {
        func shows(_ offered: Int, _ access: ImportAccess, looked: Bool = true, mine: Bool? = false) -> SidePhotosPage.Shows {
            SidePhotosPage.shows(offered: offered, access: access, hasLooked: looked, hasMine: mine)
        }
        XCTAssertEqual(shows(6, .allowed), .photos)
        XCTAssertEqual(shows(2, .denied), .photos, "the ones you chose yourself")
        XCTAssertEqual(shows(0, .allowed, looked: false), .looking)
        XCTAssertEqual(shows(0, .allowed), .none)
        XCTAssertEqual(shows(0, .limited), .none)
        XCTAssertEqual(shows(0, .notAsked), .ask)
        XCTAssertEqual(shows(0, .notAsked, mine: nil), .looking, "it may be skipped yet")
        XCTAssertEqual(shows(0, .denied), .none, "a no isn't asked about again")
    }

    func testFoundAndPickedBeforeAnythingIsSent() async throws {
        let uploads = FriendNightPhotos(send: { _, _, id, _ in "https://x/\(id)" }, undo: { _, _ in })
        let model = model(Library(access: .allowed, count: 6), uploads: uploads)
        model.start(post)
        await settle { model.hasLooked }
        try ScreenElements.read(page(model)) { elements in
            XCTAssertNotNil(ScreenElements.button("Add 6 photos and rank", in: elements))
            XCTAssertNotNil(ScreenElements.button("Photo 6 of 6", in: elements))
        }
        XCTAssertTrue(uploads.items.isEmpty)
        model.toggle("p2")
        await model.add(to: night, room: 30)
        XCTAssertEqual(model.lastAdded.count, 5, "the page after ranking has them")
        await settle { uploads.items.isEmpty }
        XCTAssertEqual(uploads.landed[night]?.count, 5)
        XCTAssertEqual(model.hasMine, true)
    }

    func testNoAccessYetAsksOnceAndCanBeSkipped() async throws {
        let model = model(Library(access: .notAsked, after: .denied))
        model.start(post)
        await settle { model.hasMine != nil }
        try ScreenElements.read(page(model)) { elements in
            for title in ["Find my photos", "Choose them myself", "Skip"] {
                XCTAssertNotNil(ScreenElements.button(title, in: elements), title)
            }
        }
        await model.ask(for: post)
        XCTAssertEqual(model.access, .denied)
        XCTAssertTrue(model.hasLooked)
        try ScreenElements.read(page(model)) { elements in
            XCTAssertNil(ScreenElements.button("Find my photos", in: elements))
            XCTAssertNotNil(ScreenElements.button("Choose photos", in: elements))
            XCTAssertNotNil(ScreenElements.button("Rank it", in: elements))
        }
    }

    func testOnesYouChooseJoinTheOthers() async {
        let model = model(Library(access: .limited, count: 2))
        model.start(post)
        await settle { model.hasLooked }
        XCTAssertFalse(model.offersOnPage, "the night's page waits for the whole library")
        model.choose(UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in })
        XCTAssertEqual(model.picked(room: 30).count, 3)
        XCTAssertEqual(model.offered(room: 2).count, 2)
        XCTAssertEqual(model.offered(room: 2).last, model.chosen.first, "a chosen one always has its place")
    }

    // MARK: Skipping it

    func testItIsSkippedWhenYoursAreOnTheNight() async {
        let finder = NightAddFinder.shared
        let already = model(Library(access: .allowed, count: 6), mine: true)
        already.start(post)
        let asksAlready = await finder.asks(night, already, oneButton: false)
        XCTAssertFalse(asksAlready)

        let offline = model(Library(access: .allowed, count: 6), mine: nil)
        offline.start(post)
        let asksOffline = await finder.asks(night, offline, oneButton: false)
        XCTAssertTrue(asksOffline)

        // Answered on the way to "Rank it too": once, then it asks as ever.
        finder.answer(night.uppercased())
        let straightAfter = await finder.asks(night, offline, oneButton: false)
        let nextTime = await finder.asks(night, offline, oneButton: false)
        XCTAssertFalse(straightAfter)
        XCTAssertTrue(nextTime)
        let oneButton = await finder.asks(night, offline, oneButton: true)
        XCTAssertFalse(oneButton, "\"I was there\" goes straight to the night: photos come later")
    }

    /// Added with the photo picker, then "Rank it too": the same photos were offered, picked, all over again.
    func testItIsSkippedOnceYouveAddedSomeWithThePicker() async {
        let model = model(Library(access: .allowed, count: 6))
        model.start(post)
        let before = await NightAddFinder.shared.asks(night, model, oneButton: false)
        XCTAssertTrue(before)
        // None could be read: nothing was added, so it still asks.
        await model.add(1, to: night) { _ in nil }
        let unread = await NightAddFinder.shared.asks(night, model, oneButton: false)
        XCTAssertTrue(unread)
        await model.add(1, to: night) { _ in await Pictures().image("p") }
        let after = await NightAddFinder.shared.asks(night, model, oneButton: false)
        XCTAssertFalse(after)
    }

    func testAPhotoOfYoursOnTheCardNeedsNoAsking() {
        var post = post
        post.friendPhotoURLs = ["\(me)/\(night)/a.jpg"]
        let model = model(Library(access: .allowed, count: 6))
        model.start(post)
        XCTAssertEqual(model.hasMine, true)
    }

    func testRankingTheirNightKeepsTheNightForThePage() {
        let flow = FlowState(rankingTaggedNight: post)
        XCTAssertEqual(flow.phase, "rank", "the page is only put first once it's known you have none on it")
        XCTAssertEqual(flow.taggedFrom?.nightId, night)
        XCTAssertTrue(flow.photos.isEmpty, "never uploaded again to your copy")
    }

    // MARK: Yours on your copy

    func testRowsYouAddedToTheirNightAreYourCopys() {
        func row(_ nightId: String, _ owner: String, _ name: String, id: String) -> SBNightPhotoRow {
            SBNightPhotoRow(nightId: nightId, url: "\(owner)/\(nightId)/\(name).jpg", stopId: nil, id: id)
        }
        let rows = [row(night, sam, "a", id: "1"), row(night, me, "b", id: "2"), row(copy, me, "c", id: "3")]
        let out = SupabaseAPI.withPhotosAdded(rows, copyOf: [night: copy], by: me)
        XCTAssertEqual(out.map(\.url), ["\(me)/\(copy)/c.jpg", "\(me)/\(night)/b.jpg"])
        XCTAssertEqual(out.map(\.nightId), [copy, copy])
        XCTAssertEqual(out.map(\.id), ["3", nil], "no id: it can't be the copy's chosen cover")
        XCTAssertEqual(SupabaseAPI.withPhotosAdded(rows, copyOf: [:], by: me).count, 3)
    }

    func testYourCopysCardLeadsWithThem() {
        var nights = [SBNight(id: copy, userId: me, title: "WV Holiday Bar Crawl", person: "", date: "2026-12-12", score: 8,
                              createdAt: "2026-12-13T16:00:00Z", stops: [], users: nil, nightPhotos: [], nightTags: nil)]
        SupabaseAPI.fillFeed(&nights, profiles: [:], covers: .init(), links: [:], friendPhotos: [copy: ["sams"]],
                             addedPhotos: [copy: ["mine"]])
        let post = nights[0].toFeedPost()
        XCTAssertEqual(post.ownPhotosCoverFirst, ["mine"])
        XCTAssertEqual(post.photosCoverFirst, ["mine", "sams"])
        XCTAssertEqual(post.coverURL, "mine")
    }

    // MARK: Before the tap

    func testTheSheetSaysWhatThereIs() async throws {
        let found = model(Library(access: .allowed, count: 6))
        found.start(post)
        await settle { found.hasLooked }
        func labels(_ side: NightAddModel) throws -> [String] {
            var out: [String] = []
            let sheet = AddedNightSheet(night: AddedNightShots.demo,
                                        takes: NightTakesService(load: { _ in .unavailable }, add: { _, _, _ in .onNight }),
                                        meId: { [me] in me }, side: side, onAddYours: {}, onLater: {})
            try ScreenElements.read(sheet) { out = ScreenElements.labels($0) }
            return out
        }
        let known = try labels(found)
        XCTAssertTrue(known.contains("You have 6 photos from this night"), "\(known)")
        XCTAssertTrue(known.contains("I was there"))
        let unknown = try labels(model(Library(access: .notAsked)))
        XCTAssertTrue(unknown.contains("Add your photos and where it ranks for you"), "\(unknown)")
    }
}
