import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Ben's review of #278 (bug bash), four UI fixes:
/// - the "Top x% in NYC" row went away after a Profile visit offline (`fetchMyCityRank`),
/// - Edit profile's Save wrote the old photo over one still uploading from the photo viewer,
/// - ranks of 100+ were cut off at the largest text sizes in the night list
///   (`SimpleNightRow.rankColumnWidth`),
/// - the share editor's photo-tile stop captions were a fixed 10.5 pt (`ShareCardEditor.tileCaption`).
/// Network calls go to `StubNetwork` (SessionExpiryTests.swift); nothing leaves the test.
@MainActor
final class UIFixes278Tests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private var saved: [String: Any] = [:]
    private let uid = "27827827-8278-4278-8278-278278278278"
    private let oldPhoto = "https://example.com/storage/v1/object/public/avatars/old.jpg"

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("test-access", forKey: "sb.access")
        UserDefaults.standard.set("test-refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    // MARK: Top x% offline

    private func cityRank(status: Int, body: String) async -> CityRankFetch {
        StubNetwork.start { rq in
            if rq.url?.path == "/rest/v1/rpc/my_city_rank" { return (status, body) }
            return (204, "")
        }
        defer { StubNetwork.stop() }
        return await SupabaseAPI.shared.fetchMyCityRank()
    }

    func testCityRankReadsTheServersAnswer() async {
        let five = await cityRank(status: 200, body: #"[{"bucket":5}]"#)
        XCTAssertEqual(five, .answered(.top5))
        let none = await cityRank(status: 200, body: "[]")
        XCTAssertEqual(none, .answered(nil), "No bucket from the server hides the row.")
    }

    /// A captive portal's page with a 200 is no answer either, not "no bucket".
    func testAGarbageReplyIsAFailureNotNoRank() async {
        let portal = await cityRank(status: 200, body: "<html><body>Sign in to Wi-Fi</body></html>")
        XCTAssertEqual(portal, .failed)
        XCTAssertEqual(cityRankAfterLoad(portal, current: .top5), .top5)
    }

    /// An error reply is "no news", not "no rank", so Profile keeps the row it showed.
    func testAFailedCityRankLoadIsNotNoRank() async {
        let failed = await cityRank(status: 503, body: #"{"message":"upstream unavailable"}"#)
        XCTAssertEqual(failed, .failed)
        XCTAssertEqual(cityRankAfterLoad(failed, current: .top10), .top10)
    }

    // MARK: Edit profile saves a photo still uploading

    /// What PATCH /rest/v1/users received, as JSON objects, in order.
    private final class Patches: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [[String: Any]] = []
        func add(_ body: [String: Any]) { lock.withLock { list.append(body) } }
        var all: [[String: Any]] { lock.withLock { list } }
    }

    nonisolated private static func jsonBody(_ rq: URLRequest) -> [String: Any] {
        var data = rq.httpBody
        if data == nil, let stream = rq.httpBodyStream {
            stream.open()
            var buffer = Data()
            var chunk = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let n = stream.read(&chunk, maxLength: chunk.count)
                if n <= 0 { break }
                buffer.append(chunk, count: n)
            }
            stream.close()
            data = buffer
        }
        guard let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json
    }

    private func image() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    private var profileRow: String {
        #"[{"id":"\#(uid)","username":"tester","display_name":"Dante","bio":null,"#
            + #""avatar_url":"\#(oldPhoto)","taste_tags":["Dive bars"]}]"#
    }

    /// Storage holds its reply (on the stub's thread) until `gate` is signalled, then answers
    /// `storageStatus`. No sleeps: the test decides when the upload lands.
    private func stubSlowStorage(storageStatus: Int, gate: DispatchSemaphore,
                                 arrived: XCTestExpectation, patches: Patches) {
        let row = profileRow
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            let method = rq.httpMethod ?? "GET"
            if path.hasPrefix("/storage/v1/object/avatars/") {
                arrived.fulfill()
                _ = gate.wait(timeout: .now() + 10)
                return storageStatus < 400 ? (storageStatus, #"{"Key":"avatars/x.jpg"}"#)
                                           : (storageStatus, #"{"message":"nope"}"#)
            }
            if path == "/rest/v1/users" {
                if method == "GET" { return (200, row) }
                patches.add(Self.jsonBody(rq))
                return (204, "")
            }
            return (204, "")
        }
    }

    @MainActor private final class Flag { var on = false }

    /// Starts `model.save()` and returns once it is running (suspended inside, waiting). Both
    /// run on the main actor, so once the flag is seen the save has read the model.
    private func startSave(_ model: ProfileModel) async -> Task<String?, Never> {
        let started = Flag()
        let save = Task { () -> String? in
            started.on = true
            return await model.save()
        }
        while !started.on { await Task.yield() }
        return save
    }

    /// Change photo from the viewer, then Edit profile and Save while the upload is still going:
    /// the Save waits and writes the new photo, not the old one over it.
    func testSaveWhileThePhotoIsUploadingSavesTheNewPhoto() async throws {
        let patches = Patches()
        let gate = DispatchSemaphore(value: 0)
        let arrived = expectation(description: "avatar upload started")
        arrived.assertForOverFulfill = false
        stubSlowStorage(storageStatus: 200, gate: gate, arrived: arrived, patches: patches)

        let model = ProfileModel()
        await model.load()
        XCTAssertEqual(model.avatarUrl, oldPhoto)
        model.displayName = "Dante at Bar Pisellino"

        let change = Task { await model.changeAvatar(image()) }
        await fulfillment(of: [arrived], timeout: 10)
        XCTAssertNotNil(model.pendingAvatar, "The new photo is still uploading when Save is tapped.")
        XCTAssertTrue(model.isChangingAvatar)

        let save = await startSave(model)
        XCTAssertTrue(patches.all.filter { $0["display_name"] != nil }.isEmpty,
                      "Save is waiting: nothing written yet.")
        gate.signal()
        let error = await save.value
        await change.value
        XCTAssertNil(error)

        let newPhoto = try XCTUnwrap(model.avatarUrl)
        XCTAssertNotEqual(newPhoto, oldPhoto)
        XCTAssertTrue(newPhoto.contains("/storage/v1/object/public/avatars/\(uid)/"))
        XCTAssertNil(model.pendingAvatar)
        XCTAssertFalse(model.isChangingAvatar)

        // The profile save (the PATCH with the name) carries the new photo.
        let saves = patches.all.filter { $0["display_name"] != nil }
        XCTAssertEqual(saves.count, 1)
        XCTAssertEqual(saves.first?["display_name"] as? String, "Dante at Bar Pisellino")
        XCTAssertEqual(saves.first?["avatar_url"] as? String, newPhoto,
                       "Save waited for the upload and wrote the new photo, not the old one.")
        let lastAvatarWrite = patches.all.last(where: { $0["avatar_url"] != nil })
        XCTAssertEqual(lastAvatarWrite?["avatar_url"] as? String, newPhoto)
    }

    /// The upload Save waited for fails: Save reports the photo's error and writes nothing, the
    /// old photo is back, and a second Save goes through with it.
    func testSaveWaitingOnAFailedUploadReportsItAndSavesNothing() async throws {
        let patches = Patches()
        let gate = DispatchSemaphore(value: 0)
        let arrived = expectation(description: "avatar upload started")
        arrived.assertForOverFulfill = false
        stubSlowStorage(storageStatus: 500, gate: gate, arrived: arrived, patches: patches)

        let model = ProfileModel()
        await model.load()
        model.displayName = "Dante at Employees Only"

        let change = Task { await model.changeAvatar(image()) }
        await fulfillment(of: [arrived], timeout: 10)
        let save = await startSave(model)
        gate.signal()
        let error = await save.value
        await change.value

        let message = try XCTUnwrap(error, "Save says the photo didn't save instead of reporting success.")
        XCTAssertEqual(message, model.avatarChangeError)
        XCTAssertTrue(patches.all.isEmpty, "Nothing was written: no photo, no profile.")
        XCTAssertEqual(model.avatarUrl, oldPhoto, "The old photo is back.")
        XCTAssertNil(model.pendingAvatar)
        XCTAssertFalse(model.isChangingAvatar)

        // Save again: nothing in flight, so it saves the fields with the old photo.
        let again = await model.save()
        XCTAssertNil(again)
        XCTAssertEqual(patches.all.count, 1)
        XCTAssertEqual(patches.all.first?["display_name"] as? String, "Dante at Employees Only")
        XCTAssertEqual(patches.all.first?["avatar_url"] as? String, oldPhoto)
    }

    /// With no photo change going, Save doesn't wait for anything.
    func testSaveWithNoPhotoChangeGoesStraightOut() async {
        let patches = Patches()
        let row = profileRow
        StubNetwork.start { rq in
            if rq.url?.path == "/rest/v1/users" {
                if rq.httpMethod == "GET" { return (200, row) }
                patches.add(Self.jsonBody(rq))
                return (204, "")
            }
            return (204, "")
        }
        let model = ProfileModel()
        await model.load()
        XCTAssertFalse(model.isChangingAvatar)
        let error = await model.save()
        XCTAssertNil(error)
        XCTAssertEqual(patches.all.count, 1)
        XCTAssertEqual(patches.all.first?["avatar_url"] as? String, oldPhoto)
    }

    /// Edit profile's own photo upload, in a task cancelled when the sheet closes, doesn't change
    /// the photo when it lands afterwards.
    func testACancelledEditProfileUploadDoesNotSetThePhoto() async {
        let gate = DispatchSemaphore(value: 0)
        let arrived = expectation(description: "avatar upload started")
        arrived.assertForOverFulfill = false
        stubSlowStorage(storageStatus: 200, gate: gate, arrived: arrived, patches: Patches())
        let model = ProfileModel()
        await model.load()
        let upload = Task { _ = await model.uploadAvatar(image()) }
        await fulfillment(of: [arrived], timeout: 10)
        upload.cancel()
        gate.signal()
        await upload.value
        XCTAssertEqual(model.avatarUrl, oldPhoto)
    }

    // MARK: Ranks of 100+ at the largest text sizes

    private let sizes: [DynamicTypeSize] = [.large, .xLarge, .xxxLarge, .accessibility1,
                                            .accessibility3, .accessibility5]

    private func fitted<V: View>(_ view: V, _ size: DynamicTypeSize) -> CGSize {
        UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
            .sizeThatFits(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
    }

    /// The row's rank font, as SwiftUI draws it.
    private func rankTextWidth(_ rank: Int, _ size: DynamicTypeSize) -> CGFloat {
        fitted(Text("\(rank)").font(Theme.meta).fixedSize(), size).width
    }

    /// The column main used: the scaled 24 pt, at most 40. Its width at `size`.
    private func mainMinimum(_ size: DynamicTypeSize) -> CGFloat {
        min(Theme.scaledSize(24, relativeTo: .subheadline, at: size), 40)
    }

    /// Regression: the rank column holds the list's widest rank at every text size. Main's
    /// column (`mainMinimum`, 40 pt at most) is narrower than "128" at the accessibility sizes,
    /// so this fails on main's sizing.
    func testTheRankColumnHoldsThreeAndFourDigitRanksAtEveryTextSize() {
        for size in sizes {
            for rank in [100, 128, 999, 1000] {
                let column = SimpleNightRow.rankColumnWidth(widestRank: rank, minimum: mainMinimum(size), at: size)
                XCTAssertGreaterThanOrEqual(column + 0.5, rankTextWidth(rank, size), "#\(rank) at \(size)")
            }
        }
        XCTAssertLessThan(mainMinimum(.accessibility5) + 0.5, rankTextWidth(128, .accessibility5),
                          "Main's 40 pt column couldn't hold 128 at AX5 (why this was a bug).")
        XCTAssertGreaterThan(SimpleNightRow.rankColumnWidth(widestRank: 128, minimum: 40, at: .accessibility5), 40)
    }

    /// Every row in a list gets the same column (sized by the list's widest rank), so titles on
    /// rows 1–99 line up with rows 100+.
    func testEveryRowInAListGetsTheSameColumn() {
        for size in sizes {
            // The column comes from the list's widest rank, not the row's own, and holds every
            // rank in the list.
            let column = SimpleNightRow.rankColumnWidth(widestRank: 128, minimum: mainMinimum(size), at: size)
            for rank in [1, 7, 42, 99, 100, 128] {
                XCTAssertGreaterThanOrEqual(column + 0.5, rankTextWidth(rank, size), "#\(rank) at \(size)")
            }
            XCTAssertGreaterThanOrEqual(column + 0.5, rankTextWidth(888, size), "Any 3-digit rank, at \(size)")
        }
    }

    /// A list of 1–99 nights is exactly main's column at the standard size (24 pt), and at every
    /// size up to XXXL.
    func testOneAndTwoDigitListsKeepMainsColumn() {
        for size in [DynamicTypeSize.large, .xLarge, .xxxLarge] {
            for widest in [nil, 9, 42, 99] as [Int?] {
                XCTAssertEqual(SimpleNightRow.rankColumnWidth(widestRank: widest, minimum: mainMinimum(size), at: size),
                               mainMinimum(size), accuracy: 0.01, "widest \(String(describing: widest)) at \(size)")
            }
        }
        XCTAssertEqual(SimpleNightRow.rankColumnWidth(widestRank: 42, minimum: 24, at: .large), 24, accuracy: 0.01)
    }

    // MARK: Share editor tile captions

    /// At the standard size the caption is the 10.5 pt it always was, so the standard-size
    /// editor looks the same.
    func testTileCaptionIsUnchangedAtTheStandardSize() {
        XCTAssertEqual(ShareCardEditor.tileCaptionPointSize("Bar Pisellino", at: .large), 10.5, accuracy: 0.01)
        XCTAssertEqual(ShareCardEditor.tileCaptionPointSize("Employees Only", at: .large), 10.5, accuracy: 0.01)
        let caption = fitted(ShareCardEditor.tileCaption("Bar"), .large).height
        let old = fitted(Text("Bar").font(.system(size: 10.5, weight: .medium)), .large).height
        XCTAssertEqual(caption, old, accuracy: 0.5)
    }

    /// The stop caption under a photo tile grows with the text size, up to its limit.
    func testTileCaptionScalesWithTextSize() {
        func height(_ size: DynamicTypeSize) -> CGFloat {
            fitted(ShareCardEditor.tileCaption("Bar"), size).height
        }
        XCTAssertGreaterThan(height(.xLarge), height(.large))
        XCTAssertGreaterThan(height(.xxxLarge), height(.xLarge))
        XCTAssertGreaterThan(height(.accessibility1), height(.xxxLarge))
        // Capped for the 76 pt tile.
        XCTAssertEqual(ShareCardEditor.tileCaptionTypeSizeLimit, .accessibility1)
        XCTAssertEqual(height(.accessibility5), height(.accessibility1), accuracy: 0.5)
    }

    /// "Employees" fits the tile on one line at every size, so it never breaks mid-word.
    func testLongWordsFitTheTileWithoutBreaking() {
        for size in sizes {
            let point = ShareCardEditor.tileCaptionPointSize("Employees Only", at: size)
            let word = fitted(Text("Employees").font(.system(size: point, weight: .medium)).fixedSize(), size).width
            XCTAssertLessThanOrEqual(word, ShareCardEditor.tileWidth, "Employees at \(size)")
        }
        // Still bigger at the cap than at the standard size.
        XCTAssertGreaterThan(ShareCardEditor.tileCaptionPointSize("Employees Only", at: .accessibility1), 10.5)
    }

    /// A longer stop name takes a second line instead of being cut to a few letters.
    func testLongTileCaptionWrapsToTwoLines() {
        let one = fitted(ShareCardEditor.tileCaption("Bar"), .xxxLarge).height
        let long = fitted(ShareCardEditor.tileCaption("Employees Only West Village"), .xxxLarge).height
        XCTAssertGreaterThan(long, one * 1.5)
        XCTAssertLessThan(long, one * 2.6, "At most two lines.")
    }
}
