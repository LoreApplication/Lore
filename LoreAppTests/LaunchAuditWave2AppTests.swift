import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Regression tests for the second pass over the December 22 launch audit, app side. Offline: fakes
/// and `StubNetwork` only. The rules themselves are in LoreCore's LaunchAuditWave2Tests.
@MainActor
final class LaunchAuditWave2AppTests: XCTestCase {
    private var session: TestSession!
    private let uid = "66666666-6666-4666-8666-666666666666"
    private let suite = "LaunchAuditWave2AppTests"

    override func setUp() async throws {
        session = .signedIn(uid)
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        session.end()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    // MARK: #2 and #36, Explore's lists

    func testExploreRebuildsItsListsOnlyWhenSomethingChanged() {
        let model = AppModel()
        var db = AppDatabase()
        db.evenings["e1"] = Evening(id: "e1", title: "Smalls", person: "", date: "2026-11-02", stopIds: ["v1"])
        db.items["v1"] = Venue(id: "v1", name: "Smalls", category: .activity, eveningId: "e1",
                               latitude: 40.7346, longitude: -74.0027)
        model.db = db
        let explore = ExploreModel()
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        explore.now = { now }
        let cache = ExploreListsCache()
        func lists() -> ExploreRouteLists {
            cache.lists(ExploreListsCache.key(model: model, explore: explore, center: nil, near: nil),
                        model: model, explore: explore)
        }

        // The sheet dragged: many redraws, nothing new.
        for _ in 0..<60 { XCTAssertEqual(lists().own.map(\.id), ["mine:e1"]) }
        XCTAssertEqual(cache.builds.lists, 1)
        XCTAssertEqual(cache.builds.own, 1)

        // Another window: the lists change, your own nights' routes don't.
        explore.choose(.month)
        _ = lists()
        XCTAssertEqual(cache.builds.lists, 2)
        XCTAssertEqual(cache.builds.own, 1)

        // A renamed night shows at once.
        model.db.evenings["e1"]?.title = "Late set at Smalls"
        XCTAssertEqual(lists().own.map(\.title), ["Late set at Smalls"])
        XCTAssertEqual(cache.builds.own, 2)
    }

    // MARK: #27, photos read off the main thread

    func testTheCheckForADraftNeverReadsPhotosOnTheMainThread() async {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let taken = calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 23))!
        let morning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 10))!
        let photos = (0..<6).map {
            DraftPhoto(id: "p\($0)", takenAt: taken.addingTimeInterval(Double($0) * 300), latitude: 40.7410, longitude: -74.0080)
        }
        let sources = FixtureNightDraftSources(photos: photos)
        let defaults = UserDefaults(suiteName: suite)!
        let dismissals = NightDraftDismissalStore(defaults: defaults)
        func offered() async -> Bool {
            await AutoDraftModel.hasMaterialAsync(nightDate: "2026-12-12", sources: sources, calendar: calendar,
                                                  now: morning, dismissals: dismissals)
        }
        let first = await offered()
        XCTAssertTrue(first)
        XCTAssertEqual(sources.backgroundPhotoReads, 1, "once for the whole check")
        XCTAssertEqual(sources.blockingPhotoReads, 0)

        // "Not a night out" still holds, and is still checked without a read on the main thread.
        dismissals.dismiss(nightDate: "2026-12-12", sources: sources, calendar: calendar, now: morning)
        let before = sources.blockingPhotoReads
        let second = await offered()
        XCTAssertFalse(second)
        XCTAssertEqual(sources.blockingPhotoReads, before)
    }

    // MARK: #28, photos encoded off the main thread

    private func photo(_ color: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30), format: format).image { ctx in
            color.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        }
    }

    private func draftFolder() -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wave2-draft-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func flow(_ photos: [UIImage]) -> FlowState {
        var flow = FlowState()
        flow.date = "2026-12-10"
        flow.title = "Friday dinner"
        flow.stops = [StopDraft(tmpId: IDGen.next(), name: "Dante", category: .drinks, timeMinutes: 20 * 60, photos: photos)]
        return flow
    }

    func testAPhotoIsEncodedOnceAndAheadOfTime() async {
        let image = photo(.orange)
        XCTAssertEqual(UploadJPEGs.missing([image]).count, 1)
        await UploadJPEGs.encode([image])
        XCTAssertTrue(UploadJPEGs.missing([image]).isEmpty)
        XCTAssertEqual(image.uploadJPEG(), image.uploadJPEG())
        XCTAssertNotNil(image.uploadJPEG().flatMap(UIImage.init(data:)))
        // A photo that can't be encoded is asked once, not forever.
        let empty = UIImage()
        await UploadJPEGs.encode([empty])
        XCTAssertNil(empty.uploadJPEG())
        XCTAssertTrue(UploadJPEGs.missing([empty]).isEmpty)
    }

    func testTheDraftSavesWordsAtOnceAndPhotosOnceEncoded() async throws {
        let store = LogDraftStore(folder: draftFolder(), ownerId: { "user-a" })
        let draft = LogDraftSession(store: store, encodesInBackground: true)
        var form = FlowState()
        form.date = "2026-12-10"
        draft.begin(&form, prefillDate: nil)

        draft.flowChanged(flow([photo(.orange)]))
        XCTAssertEqual(store.savedDraft()?.title, "Friday dinner")
        XCTAssertEqual(store.savedDraft()?.stops.first?.photoFiles, [], "the photo is still being encoded")

        // Another photo picked, and the name changed, before the first one is done.
        var later = flow([photo(.blue), photo(.green)])
        later.title = "Friday dinner, again"
        draft.flowChanged(later)
        await draft.encoding?.value

        let saved = try XCTUnwrap(store.savedDraft())
        XCTAssertEqual(saved.title, "Friday dinner, again")
        XCTAssertEqual(saved.stops.first?.photoFiles.count, 2)
        XCTAssertEqual(store.photoFiles().count, 2)
    }

    func testDiscardingWhileAPhotoEncodesLeavesNothingBehind() async {
        let folder = draftFolder()
        let draft = LogDraftSession(store: LogDraftStore(folder: folder, ownerId: { "user-a" }), encodesInBackground: true)
        var form = FlowState()
        form.date = "2026-12-10"
        draft.begin(&form, prefillDate: nil)
        draft.flowChanged(flow([photo(.orange)]))
        let encoding = draft.encoding
        draft.discard()
        await encoding?.value
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    // MARK: #11, a late profile load

    private let row = #"[{"id":"66666666-6666-4666-8666-666666666666","username":"tester","display_name":"Loaded Name","bio":"Loaded bio","taste_tags":["Brunch"]}]"#

    func testALateProfileLoadKeepsWhatWasTyped() async {
        let row = self.row
        StubNetwork.start { rq in rq.url?.path == "/rest/v1/users" ? (200, row) : (500, "") }
        let m = ProfileModel()
        m.beginEditing()
        m.displayName = "Typed Name"
        m.tasteTags = ["Dancing"]
        await m.load()

        XCTAssertTrue(m.loaded)
        XCTAssertEqual(m.displayName, "Typed Name")
        XCTAssertEqual(m.bio, "Loaded bio", "not touched, so it fills in")
        XCTAssertEqual(m.tasteTags, ["Brunch", "Dancing"], "Save must not drop the tags that hadn't loaded")

        m.cancelEditing()
        XCTAssertEqual(m.displayName, "Loaded Name")
        XCTAssertEqual(m.tasteTags, ["Brunch"])
    }

    /// Profile and Edit profile each load. The slower answer used to land over an edit.
    func testASecondProfileLoadLandingLaterChangesNothing() async {
        let row = self.row
        StubNetwork.start { rq in
            guard rq.url?.path == "/rest/v1/users" else { return (500, "") }
            if StubNetwork.requests.count > 1 { Thread.sleep(forTimeInterval: 0.4) }
            return (200, row)
        }
        let m = ProfileModel()
        let first = Task { await m.load() }
        let second = Task { await m.load() }
        for _ in 0..<300 where !m.loaded { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(m.loaded)
        m.beginEditing()
        m.displayName = "Typed Name"
        await first.value
        await second.value
        XCTAssertEqual(m.displayName, "Typed Name")
        XCTAssertEqual(StubNetwork.requests.filter { $0.path == "/rest/v1/users" }.count, 2)
    }

    // MARK: #22, stopping a Maps import

    @MainActor
    private final class NoPlaces: ImportPlaceSearching {
        private(set) var asked = 0
        var onAsk: (Int) -> Void = { _ in }
        func places(nearLatitude latitude: Double, longitude: Double) async throws -> [ImportPlace] { [] }
        func places(named name: String, city: String?, near: ImportSpot?) async throws -> [ImportPlace] {
            asked += 1
            onAsk(asked)
            return []
        }
    }

    private let spots = ["Zebra Lantern", "Purple Harbor", "Velvet Anchor"].map { SavedSpot(name: $0) }

    func testStoppingAnImportKeepsTheRestInReview() async {
        StubNetwork.start { _ in (200, "[]") }
        let store = MapsImportStore(defaults: UserDefaults(suiteName: suite)!, userId: uid)
        let places = NoPlaces()
        let model = MapsImportModel(store: store, lookup: places, lookupSpacing: 0)
        var keptAtTheFirstLookup = 0
        places.onAsk = { n in
            if n == 1 { keptAtTheFirstLookup = store.review.count }
            if n == 2 { model.stop() }
        }
        let spots = self.spots
        model.start { await $0.run(spots) }
        await model.finished()

        XCTAssertEqual(keptAtTheFirstLookup, 3, "in Review from the start, so quitting loses none")
        XCTAssertEqual(places.asked, 2, "nothing is looked up after Stop")
        XCTAssertEqual(model.phase, .stopped(added: 0, waiting: 3))
        XCTAssertEqual(store.review.map(\.name), spots.map(\.name))
        XCTAssertEqual(store.reviewCount, 3)
        XCTAssertFalse(model.stopping)
    }

    func testAnImportLeftAloneEndsAsBefore() async {
        StubNetwork.start { _ in (200, "[]") }
        let store = MapsImportStore(defaults: UserDefaults(suiteName: suite)!, userId: uid)
        let model = MapsImportModel(store: store, lookup: NoPlaces(), lookupSpacing: 0)
        await model.run(spots)
        XCTAssertEqual(model.phase, .result(added: 0, unmatched: 3))
        XCTAssertEqual(model.review.count, 3)
        XCTAssertTrue(store.importDone)
        for spot in spots { model.skip(spot) }
        XCTAssertEqual(store.reviewCount, 0)
    }

    // MARK: #30, Want to try

    func testWantToTrySortsOnlyWhenTheListOrTheSortChanges() {
        func place(_ id: String, _ name: String, _ day: String, done: Bool = false) -> SBWantToTry {
            SBWantToTry(id: id, userId: "u", placeName: name, placeId: nil, lat: nil, lng: nil, note: nil,
                        sourceNightId: nil, createdAt: "2026-12-\(day)T10:00:00Z",
                        doneAt: done ? "2026-12-20T10:00:00Z" : nil)
        }
        let model = WantToTryModel()
        model.items = [place("a", "Bar B", "01"), place("b", "Bar A", "02"), place("c", "Bar C", "03", done: true)]
        for _ in 0..<40 {
            XCTAssertEqual(model.openItems(sortedBy: .added).map(\.id), ["b", "a"])
            XCTAssertEqual(model.doneItems(sortedBy: .added).map(\.id), ["c"])
        }
        XCTAssertEqual(model.sortPasses, 1)
        XCTAssertEqual(model.openItems(sortedBy: .name).map(\.id), ["b", "a"])
        XCTAssertEqual(model.sortPasses, 2)
        model.items.removeAll { $0.id == "b" }
        XCTAssertEqual(model.openItems(sortedBy: .added).map(\.id), ["a"], "never a stale list")
    }

    // MARK: #9, the reveal's rank row

    func testTheRankRowStaysOnScreenAtTheLargestText() throws {
        for position in [1, 128] {
            var result = RevealResult(
                nightScore: 9.4, position: position, total: 240, aggregate: 8.8,
                stops: [], person: "Sam", title: "WV Holiday Bar Crawl", bucket: .loved,
                showNightScore: true, showStopScores: true, climb: nil, date: "2026-12-06")
            result.stopCount = 3
            for size in [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5] {
                try ScreenElements.read(RevealStepView(result: result, onDone: {}), size: size, height: 3_000) { elements in
                    let rank = try XCTUnwrap(elements.first { ($0.accessibilityLabel ?? "").contains("of your 240 nights") },
                                             "\(ScreenElements.labels(elements))")
                    XCTAssertGreaterThanOrEqual(rank.accessibilityFrame.minX, -0.5, "#\(position) at \(size)")
                    XCTAssertLessThanOrEqual(rank.accessibilityFrame.maxX, XLLayoutProbe.phone.width + 0.5, "#\(position) at \(size)")
                }
            }
        }
    }
}
