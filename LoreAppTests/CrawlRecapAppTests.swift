import SwiftUI
import ImageIO
import XCTest
import LoreCore
@testable import LoreApp

/// Part 5 in the app: the morning after through `CrawlCenter` and `CrawlRecapModel`. With a fixed
/// clock and the made-up world the morning after its first crawl: a take shows at once and goes
/// back when the store throws; a photo added is a file in the crawl's folder and a row in the roll,
/// and taking it back removes both; the card renders at 1080 by 1920; signing out empties the
/// folder; and with the recap switch off the mount draws nothing. Offline: a `LocalCrawlStore` in
/// memory, `FailingCrawlStore` for the store that can't be reached, a folder in tmp, and no session.
@MainActor
final class CrawlRecapAppTests: XCTestCase {

    private typealias S = CrawlSeed

    /// Sunday Jan 17 2027, 10:30 AM in New York: the first crawl was last night.
    private let morning = CrawlSeed.Moment.morningAfter.date
    private let id = CrawlSeed.westVillageId

    /// Holds whoever waits until it's opened, and counts who has arrived.
    private actor Gate {
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private var isOpen = false
        private(set) var arrivals = 0

        func wait() async {
            arrivals += 1
            if isOpen { return }
            await withCheckedContinuation { waiting.append($0) }
        }

        func open() {
            isOpen = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    /// The morning after's door, waiting at a gate before it changes anything in the store behind it.
    private struct Held: CrawlRecapStoring {
        let gate: Gate
        let inner: any CrawlRecapStoring

        func recap(_ action: CrawlRecapAction, crawlId: String) async throws -> CrawlRecapOutcome {
            await gate.wait()
            return try await inner.recap(action, crawlId: crawlId)
        }

        func recap(crawlId: String, for viewer: CrawlViewer) async throws -> CrawlRecap? {
            try await inner.recap(crawlId: crawlId, for: viewer)
        }

        func nightSeeds(for viewer: CrawlViewer) async throws -> [CrawlNightSeed] { try await inner.nightSeeds(for: viewer) }
    }

    private func arrived(at gate: Gate, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<2000 {
            if await gate.arrivals > 0 { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("the store was never asked", file: file, line: line)
    }

    private func local(_ world: CrawlWorld? = nil) -> LocalCrawlStore {
        let morning = self.morning
        return LocalCrawlStore(world: world ?? S.world(at: .morningAfter), now: { morning }, makeId: CrawlSerialIds().maker)
    }

    /// A folder of its own in tmp, gone when the test is.
    private func folder(_ test: String = #function) -> CrawlPhotoFiles {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("crawl-recap-\(UUID().uuidString)/photos")
        addTeardownBlock { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        return CrawlPhotoFiles(folder: url)
    }

    private func recap(as person: CrawlPerson, in world: CrawlWorld? = nil) throws -> CrawlRecap {
        try XCTUnwrap(CrawlRecap.make(of: S.westVillage, in: world ?? S.world(at: .morningAfter), for: .person(person.id), now: morning))
    }

    private func model(_ store: any CrawlRecapStoring, as person: CrawlPerson, shown: CrawlRecap? = nil,
                       files: CrawlPhotoFiles? = nil, mornings: CrawlMorningSeeds = CrawlMorningSeeds()) -> CrawlRecapModel {
        let morning = self.morning
        var next = 0
        return CrawlRecapModel(crawlId: id, center: CrawlCenter(plans: { FailingCrawlStore() }, viewer: { .person(person.id) }),
                               recap: shown, store: { store }, me: { person }, now: { morning }, files: files ?? folder(),
                               mornings: mornings, makeId: {
            next += 1
            return "photo-\(next)"
        })
    }

    /// A picture the way a phone hands one over: a small JPEG.
    private func picture(_ color: UIColor = .systemTeal, side: CGFloat = 64) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }.jpegData(compressionQuality: 0.9) ?? Data()
    }

    private func seen(as person: CrawlPerson, at time: Date) throws -> CrawlSnapshot {
        try XCTUnwrap(CrawlVisibility.snapshot(of: S.westVillage, in: S.world(now: time), for: .person(person.id), now: time))
    }

    private func size<V: View>(_ view: V) -> CGSize { XLLayoutProbe.fittingSize(view, width: 393, size: .large) }

    /// The height a view adds to a column that already has a line in it (`CrawlHooksAppTests.added`).
    private func added<V: View>(_ view: V) -> CGFloat {
        let line = Text("Plan a night").padding(20)
        return size(VStack(spacing: 0) { line; view }).height - size(VStack(spacing: 0) { line }).height
    }

    private func mount(as person: CrawlPerson, at time: Date, recapOn: Bool, shown: CrawlRecap?) throws -> CrawlRecapMount {
        CrawlRecapMount(snapshot: try seen(as: person, at: time), center: CrawlCenter(plans: { FailingCrawlStore() }, viewer: { .signedOut }),
                        recapOn: recapOn, now: { time }, me: { person }, store: { FailingCrawlStore() }, files: folder(),
                        recap: shown, logIsFilled: { _ in false })
    }

    // MARK: The doors

    func testTheDoorsOpenOntoThePhonesOwnStoreAndFolder() {
        XCTAssertTrue((CrawlServices.recaps as? LocalCrawlStore) === CrawlServices.local)
        XCTAssertFalse(CrawlSwitch.isOn(.recap))
        XCTAssertEqual(CrawlPhotoFiles.folderPath, "universe-bar-crawls/photos", "Application Support/universe-bar-crawls/photos/")
        XCTAssertTrue(CrawlServices.photoFiles.folder.path.contains("universe-bar-crawls-tests"),
                      "under tests the phone's own folder is left alone")
    }

    // MARK: What the page says

    func testTheWordsOfTheMorningAfter() throws {
        let sams = CrawlRecapMount.content(try recap(as: S.sam))
        XCTAssertNil(sams.ask, "Sam has said")
        XCTAssertEqual(sams.mine, "You loved it. Favorite: Smalls")
        XCTAssertEqual(sams.sides.map(\.text), ["Noah loved it. Favorite: Dante", "Ava added their side. Favorite: Dante", "Jo added their side."])
        XCTAssertEqual(sams.favorite, "Dante")
        XCTAssertEqual(sams.share, "Share the recap")
        XCTAssertEqual(sams.sections.map(\.title), ["Bar Pisellino", "Dante", "Employees Only", "Smalls", "Along the way"])
        XCTAssertEqual(sams.add, "Add yours")

        let mayas = CrawlRecapMount.content(try recap(as: S.maya))
        XCTAssertEqual(mayas.ask, "How was the crawl?")
        XCTAssertNil(mayas.mine)
        XCTAssertNil(mayas.favoriteAsk, "the favorite comes after how it was")

        // Nobody's Fine or Meh is anywhere on someone else's page, and nothing counts anyone.
        for content in [sams, mayas] {
            let lines = content.sides.map(\.text) + [content.favorite, content.mine, content.whoSees, content.logLine].compactMap { $0 }
                + content.tiles.flatMap { [$0.credit, $0.spoken] }
            for line in lines {
                XCTAssertFalse(line.localizedCaseInsensitiveContains("fine"), line)
                XCTAssertFalse(line.localizedCaseInsensitiveContains("meh"), line)
                XCTAssertNil(line.rangeOfCharacter(from: .decimalDigits), "\(line): no counts")
            }
        }
    }

    // MARK: A take

    func testATakeShowsAtOnceAndIsKept() async throws {
        let store = local()
        let gate = Gate()
        let model = model(Held(gate: gate, inner: store), as: S.maya)
        await model.load()
        XCTAssertNotNil(model.recap)
        XCTAssertNil(model.recap?.mine)

        let giving = Task { await model.give(.loved, favoriteStopId: "s3") }
        await arrived(at: gate)
        // The store hasn't answered, and the page already says it.
        XCTAssertEqual(model.recap?.mine?.gut, .loved)
        XCTAssertEqual(model.recap?.mine?.favoriteStopId, "s3")
        XCTAssertTrue(model.working)
        let kept = await store.world.takes[id] ?? []
        XCTAssertFalse(kept.contains { $0.personId == S.maya.id }, "not in the store yet")

        await gate.open()
        let outcome = await giving.value
        XCTAssertEqual(outcome, .done)
        XCTAssertFalse(model.working)
        XCTAssertNil(model.problem)
        XCTAssertEqual(model.recap?.mine?.gut, .loved)
        let after = await store.world.takes[id] ?? []
        XCTAssertEqual(after.first { $0.personId == S.maya.id }?.favoriteStopId, "s3")
        XCTAssertEqual(CrawlRecapMount.content(try XCTUnwrap(model.recap)).mine, "You loved it. Favorite: Employees Only")

        // Changing it replaces it: one take each.
        let changed = await model.give(.fine, favoriteStopId: nil)
        XCTAssertEqual(changed, .done)
        let last = await store.world.takes[id] ?? []
        XCTAssertEqual(last.filter { $0.personId == S.maya.id }.map(\.gut), [.fine])
        XCTAssertEqual(CrawlRecapMount.content(try XCTUnwrap(model.recap)).mine, "You said it was fine.")
    }

    func testATakeGoesBackWhenTheStoreFails() async throws {
        let gate = Gate()
        let before = try recap(as: S.maya)
        let model = model(Held(gate: gate, inner: FailingCrawlStore()), as: S.maya, shown: before)

        let giving = Task { await model.give(.meh, favoriteStopId: nil) }
        await arrived(at: gate)
        XCTAssertEqual(model.recap?.mine?.gut, .meh, "shown at once")
        await gate.open()
        let outcome = await giving.value
        XCTAssertNil(outcome)
        XCTAssertEqual(model.recap, before, "and put back as it was")
        XCTAssertNil(model.recap?.mine)
        XCTAssertEqual(model.problem, CrawlRecapCopy.failed)
        XCTAssertFalse(model.working)
    }

    func testTheTakeOfSomeoneWhoWasntGoingIsntTaken() async throws {
        let store = local()
        let stranger = CrawlPerson(id: "9f9f9f9f-0000-4000-8000-000000000009", name: "Pat", username: "pat")
        let model = model(store, as: stranger)
        await model.load()
        XCTAssertNil(model.recap, "the morning after is for people who went")
        let outcome = await model.give(.loved, favoriteStopId: nil)
        XCTAssertNil(outcome, "with nothing shown there's nothing to tap")
        let takes = await store.world.takes[id] ?? []
        XCTAssertFalse(takes.contains { $0.personId == stranger.id })
    }

    // MARK: The roll

    func testAPhotoAddedIsAFileAndARowAndTakingItBackRemovesBoth() async throws {
        let store = local()
        let files = folder()
        let model = model(store, as: S.maya, files: files)
        await model.load()
        XCTAssertEqual(files.refs(in: id), [])
        let tilesBefore = try XCTUnwrap(model.recap).tiles.count

        await model.add([picture()])
        XCTAssertNil(model.problem)
        let refs = files.refs(in: id)
        XCTAssertEqual(refs.count, 1, "a file in the crawl's own folder")
        let ref = try XCTUnwrap(refs.first)
        XCTAssertTrue(CrawlPhotoFiles.isFile(ref))
        XCTAssertTrue(try XCTUnwrap(files.url(for: ref)).path.hasPrefix(files.folder.path), "and nowhere else")
        XCTAssertNotNil(files.image(for: ref, maxSide: 120))
        let mine = try XCTUnwrap(model.recap?.tiles.first { $0.isMine })
        XCTAssertEqual(mine.photo.ref, ref, "and a row in the roll")
        XCTAssertEqual(model.recap?.tiles.count, tilesBefore + 1)
        let kept = await store.world.photos[id] ?? []
        XCTAssertEqual(kept.filter { $0.personId == S.maya.id }.map(\.ref), [ref])
        // A picture that doesn't say when it was taken goes along the way, credited to you.
        let content = CrawlRecapMount.content(try XCTUnwrap(model.recap))
        XCTAssertEqual(content.sections.last?.title, "Along the way")
        XCTAssertEqual(content.tiles.first { $0.isMine }?.credit, CrawlRecapCopy.credit(S.maya, isMine: true, stop: nil))

        await model.takeBack(mine.id)
        XCTAssertNil(model.problem)
        XCTAssertEqual(files.refs(in: id), [], "the file is gone")
        XCTAssertFalse(files.exists(ref))
        XCTAssertEqual(model.recap?.tiles.count, tilesBefore, "and so is the row")
        let after = await store.world.photos[id] ?? []
        XCTAssertFalse(after.contains { $0.personId == S.maya.id })
    }

    func testAPhotoTheStoreDoesntTakeLeavesNoFile() async throws {
        let files = folder()
        let before = try recap(as: S.maya)
        let model = model(FailingCrawlStore(), as: S.maya, shown: before, files: files)
        await model.add([picture()])
        XCTAssertEqual(files.refs(in: id), [])
        XCTAssertEqual(model.recap, before)
        XCTAssertEqual(model.problem, CrawlRecapCopy.failed)
    }

    func testSomethingThatIsntAPictureIsntAdded() async throws {
        let store = local()
        let files = folder()
        let model = model(store, as: S.maya, files: files)
        await model.load()
        await model.add([Data("not a picture".utf8)])
        XCTAssertEqual(model.problem, CrawlRecapCopy.photoFailed)
        XCTAssertEqual(files.refs(in: id), [])
        let kept = await store.world.photos[id] ?? []
        XCTAssertFalse(kept.contains { $0.personId == S.maya.id })
    }

    func testThirtyEachAndNoMore() async throws {
        var world = S.world(at: .morningAfter)
        let full = (1...CrawlRules.photosEach).map {
            CrawlPhoto(id: "maya-\($0)", personId: S.maya.id, stopId: "s1", takenAt: S.at(16, 20, 30), ref: "crawl-seed-spritz")
        }
        world.photos[id, default: []].append(contentsOf: full)
        let store = local(world)
        let files = folder()
        let model = model(store, as: S.maya, files: files)
        await model.load()
        XCTAssertEqual(model.recap?.photosLeft, 0)
        let content = CrawlRecapMount.content(try XCTUnwrap(model.recap))
        XCTAssertNil(content.add, "no way in at thirty")
        XCTAssertEqual(content.rollFull, CrawlRecapCopy.rollFull)
        // And if a tap got through anyway, the store's rule holds and no file is left.
        await model.add([picture(), picture(.systemPink)])
        XCTAssertEqual(model.problem, CrawlRecapCopy.rollFull)
        XCTAssertEqual(files.refs(in: id), [])
        let kept = await store.world.photos[id] ?? []
        XCTAssertEqual(kept.filter { $0.personId == S.maya.id }.count, CrawlRules.photosEach)
    }

    func testOnlyYourOwnComesBackAndTheHostCanHide() async throws {
        let store = local()
        let files = folder()
        // Maya can't take back Jo's photo: there's no tile of her own with that id to tap, and the store says no.
        let jos = try XCTUnwrap(S.world(at: .morningAfter).photos[id]?.first { $0.personId == S.jo.id })
        let mayas = model(store, as: S.maya, files: files)
        await mayas.load()
        let refused = await mayas.act(.takeBack(photoId: jos.id, by: S.maya.id))
        XCTAssertEqual(refused, .notYours)
        XCTAssertTrue(try XCTUnwrap(mayas.recap).tiles.contains { $0.id == jos.id }, "still on the roll")
        XCTAssertFalse(CrawlRecapMount.content(try XCTUnwrap(mayas.recap)).tiles.contains { $0.canHide }, "hiding is the host's")

        // Noah hosts: it leaves the roll for everyone but Jo.
        let noahs = model(store, as: S.noah, files: files)
        await noahs.load()
        XCTAssertTrue(CrawlRecapMount.content(try XCTUnwrap(noahs.recap)).tiles.contains { $0.id == jos.id && $0.canHide })
        await noahs.hide(jos.id)
        XCTAssertNil(noahs.problem)
        XCTAssertFalse(try XCTUnwrap(noahs.recap).tiles.contains { $0.id == jos.id })
        await mayas.load()
        XCTAssertFalse(try XCTUnwrap(mayas.recap).tiles.contains { $0.id == jos.id })
        let josOwn = model(store, as: S.jo, files: files)
        await josOwn.load()
        let tile = try XCTUnwrap(CrawlRecapMount.content(try XCTUnwrap(josOwn.recap)).tiles.first { $0.id == jos.id }, "still its owner's")
        XCTAssertEqual(tile.note, CrawlRecapCopy.offTheRoll)
    }

    func testAPhotoFromACrawlThatsGoneIsClearedAsTheAppOpens() async throws {
        let files = folder()
        let ref = try files.save(picture(), crawlId: id, photoId: "kept")
        let other = try files.save(picture(), crawlId: "some-crawl-long-gone", photoId: "old")
        let morningStore = local()
        await CrawlRecapMount.atLaunch(recapOn: true, store: morningStore, recaps: morningStore, files: files,
                                       mornings: CrawlMorningSeeds(), viewer: .person(S.maya.id))
        XCTAssertTrue(files.exists(ref), "the crawl is still here, and so is its roll")
        XCTAssertFalse(files.exists(other))

        // Two days after it started, the crawl is gone and its roll goes with it.
        let later = S.at(19, 12)
        let laterStore = LocalCrawlStore(world: S.world(at: .morningAfter), now: { later })
        await CrawlRecapMount.atLaunch(recapOn: false, store: laterStore, recaps: laterStore, files: files,
                                       mornings: CrawlMorningSeeds(), viewer: .person(S.maya.id))
        XCTAssertTrue(files.exists(ref), "nothing is touched with the switch off")
        await CrawlRecapMount.atLaunch(recapOn: true, store: laterStore, recaps: laterStore, files: files,
                                       mornings: CrawlMorningSeeds(), viewer: .person(S.maya.id))
        XCTAssertFalse(files.exists(ref))
        let world = await laterStore.world
        XCTAssertNil(world.photos[id])
        XCTAssertNil(world.takes[id])
    }

    // MARK: What a picked photo becomes

    func testAPickedPhotoIsMadeSmallerAndKeepsOnlyThePicture() throws {
        let ready = try XCTUnwrap(CrawlPhotoImport.prepare(picture(side: 600), timeZone: S.timeZone, maxPixels: 200))
        let image = try XCTUnwrap(UIImage(data: ready.data))
        XCTAssertLessThanOrEqual(max(image.size.width * image.scale, image.size.height * image.scale), 200)
        XCTAssertNil(ready.takenAt, "a picture that doesn't say when it was taken")
        XCTAssertNil(CrawlPhotoImport.prepare(Data("nope".utf8), timeZone: S.timeZone))
        // No place is kept: the copy has no GPS of its own.
        let source = try XCTUnwrap(CGImageSourceCreateWithData(ready.data as CFData, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        XCTAssertNil(properties?[kCGImagePropertyGPSDictionary])
    }

    func testTheCamerasTimeIsReadInTheCrawlsOwnZone() {
        XCTAssertEqual(CrawlPhotoImport.takenAt(exif: "2027:01:16 21:35:00", offset: nil, timeZone: S.timeZone), S.at(16, 21, 35))
        XCTAssertEqual(CrawlPhotoImport.takenAt(exif: "2027:01:16 21:35:00", offset: "-05:00", timeZone: TimeZone(identifier: "UTC")!),
                       S.at(16, 21, 35), "its own offset wins")
        XCTAssertNil(CrawlPhotoImport.takenAt(exif: "last night", offset: nil, timeZone: S.timeZone))
        // And the plan says which bar that was.
        XCTAssertEqual(CrawlRecapRules.stopId(forPhotoAt: S.at(16, 21, 35), plan: S.westVillage), "s2")
    }

    func testARefNeverLeavesTheFolder() throws {
        let files = folder()
        XCTAssertFalse(CrawlPhotoFiles.isFile("crawl-seed-dante"), "a seed asset is a drawn tile")
        XCTAssertFalse(CrawlPhotoFiles.isFile("../secrets.jpg"))
        XCTAssertFalse(CrawlPhotoFiles.isFile("a/../../b.jpg"))
        XCTAssertFalse(CrawlPhotoFiles.isFile("a/b.png"))
        XCTAssertNil(files.url(for: "../../etc/passwd"))
        XCTAssertNil(files.image(for: "crawl-seed-dante", maxSide: 100))
        let ref = try files.save(picture(), crawlId: "../Up/And Out", photoId: "A/../B")
        XCTAssertTrue(CrawlPhotoFiles.isFile(ref), ref)
        XCTAssertTrue(try XCTUnwrap(files.url(for: ref)).standardizedFileURL.path.hasPrefix(files.folder.standardizedFileURL.path))
    }

    // MARK: The card

    func testTheCardRendersAt1080By1920() throws {
        let recap = try recap(as: S.noah)
        let card = CrawlRecapCardContent(recap)
        let image = try XCTUnwrap(CrawlRecapCardView.render(card, look: recap.plan.look))
        XCTAssertEqual(image.size.width * image.scale, 1080, accuracy: 0.5)
        XCTAssertEqual(image.size.height * image.scale, 1920, accuracy: 0.5)
        XCTAssertEqual(image.cgImage?.width, 1080)
        XCTAssertEqual(image.cgImage?.height, 1920)
        XCTAssertNotNil(SharedImage(image), "ready for the share sheet")
        // Eight bars and the longest names still make the same card.
        let eight = CrawlRecapCardContent(plan: S.eightStop, there: [S.noah, S.sam, S.ava, S.jo, S.leo], favorite: S.eightStop.stops.last)
        XCTAssertEqual(eight.stops.count, 8)
        let tall = try XCTUnwrap(CrawlRecapCardView.render(eight, look: S.eightStop.look))
        XCTAssertEqual(tall.cgImage?.width, 1080)
        XCTAssertEqual(tall.cgImage?.height, 1920)
    }

    // MARK: Signing out

    func testSigningOutEmptiesTheFolder() async throws {
        let files = folder()
        let ref = try files.save(picture(), crawlId: id, photoId: "mine")
        XCTAssertTrue(files.exists(ref))
        let held = CrawlMorningSeeds()
        held.keep(CrawlConversion.seeds(for: S.sam.id, in: S.world(at: .morningAfter), now: morning))
        XCTAssertFalse(held.seeds.isEmpty)
        let name = "crawl-recap-seen-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        let world = FileManager.default.temporaryDirectory.appendingPathComponent("crawl-recap-world-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: world) }
        let store = local()

        await CrawlServices.signedOut(store: store, file: CrawlWorldFile(url: world.appendingPathComponent(CrawlWorldFile.name)),
                                      seen: CrawlSeenPlaces(defaults: defaults), photos: files, mornings: held)
        XCTAssertFalse(files.exists(ref))
        XCTAssertEqual(files.refs(in: id), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.folder.path), "the folder itself is gone")
        XCTAssertEqual(held.seeds, [], "and the log has nothing to open with")
        let after = await store.world
        XCTAssertEqual(after, .empty)
    }

    // MARK: The mount

    func testWithTheRecapSwitchOffTheMountDrawsNothing() throws {
        let shown = try recap(as: S.noah)
        XCTAssertEqual(added(try mount(as: S.noah, at: morning, recapOn: false, shown: shown)), 0)
        XCTAssertEqual(added(try mount(as: S.noah, at: morning, recapOn: false, shown: nil)), 0)
    }

    func testTheMountDrawsTheMorningAfterOnlyOnceThereIsOne() throws {
        let tonight = S.Moment.atStopTwo.date
        XCTAssertNil(CrawlRecap.make(of: S.westVillage, in: S.world(now: tonight), for: .person(S.noah.id), now: tonight),
                     "the night is still going")
        XCTAssertEqual(added(try mount(as: S.noah, at: tonight, recapOn: true, shown: nil)), 0)
        XCTAssertEqual(added(try mount(as: S.noah, at: morning, recapOn: true, shown: nil)), 0, "nothing until it's been read")
        XCTAssertGreaterThan(added(try mount(as: S.noah, at: morning, recapOn: true, shown: try recap(as: S.noah))), 300)
        XCTAssertGreaterThan(added(try mount(as: S.maya, at: morning, recapOn: true, shown: try recap(as: S.maya))), 300)
    }

    func testTheBiggestTextMakesItTallerNotCut() throws {
        let shown = try recap(as: S.sam)
        func height(_ size: DynamicTypeSize) throws -> CGFloat {
            XLLayoutProbe.fittingSize(try mount(as: S.sam, at: morning, recapOn: true, shown: shown), width: 393, size: size).height
        }
        XCTAssertGreaterThan(try height(.accessibility3), try height(.large))
    }
}
