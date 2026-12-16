import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Ben's review of #278 (bug bash), four UI fixes:
/// - the "Top x% in NYC" row went away after a Profile visit offline (`fetchMyCityRank`),
/// - Edit profile's Save wrote the old photo over one still uploading from the photo viewer,
/// - ranks of 100+ were cut off at the largest text sizes in the night list (`NightRowRank`),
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

    /// Change photo from the viewer, then Edit profile and Save while the upload is still going:
    /// the Save waits and writes the new photo, not the old one over it.
    func testSaveWhileThePhotoIsUploadingSavesTheNewPhoto() async throws {
        let patches = Patches()
        let profileRow = #"[{"id":"\#(uid)","username":"tester","display_name":"Dante","bio":null,"#
            + #""avatar_url":"\#(oldPhoto)","taste_tags":["Dive bars"]}]"#
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            let method = rq.httpMethod ?? "GET"
            if path.hasPrefix("/storage/v1/object/avatars/") {
                // A slow upload: Save is tapped while this is still in flight.
                Thread.sleep(forTimeInterval: 0.8)
                return (200, #"{"Key":"avatars/x.jpg"}"#)
            }
            if path == "/rest/v1/users" {
                if method == "GET" { return (200, profileRow) }
                patches.add(Self.jsonBody(rq))
                return (204, "")
            }
            return (204, "")
        }

        let model = ProfileModel()
        await model.load()
        XCTAssertEqual(model.avatarUrl, oldPhoto)
        model.displayName = "Dante at Bar Pisellino"

        let change = Task { await model.changeAvatar(image()) }
        var waited = 0
        while model.pendingAvatar == nil && waited < 200 {
            try await Task.sleep(nanoseconds: 10_000_000)
            waited += 1
        }
        XCTAssertNotNil(model.pendingAvatar, "The new photo is still uploading when Save is tapped.")

        let error = await model.save()
        XCTAssertNil(error)
        await change.value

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
        // And the last write to avatar_url is the new photo.
        let lastAvatarWrite = patches.all.last(where: { $0["avatar_url"] != nil })
        let lastAvatar = lastAvatarWrite?["avatar_url"] as? String
        XCTAssertEqual(lastAvatar, newPhoto)
    }

    /// With no photo change going, Save doesn't wait for anything.
    func testSaveWithNoPhotoChangeGoesStraightOut() async {
        let patches = Patches()
        let profileRow = #"[{"id":"\#(uid)","username":"tester","display_name":"Dante","bio":null,"#
            + #""avatar_url":"\#(oldPhoto)","taste_tags":[]}]"#
        StubNetwork.start { rq in
            if rq.url?.path == "/rest/v1/users" {
                if rq.httpMethod == "GET" { return (200, profileRow) }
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

    // MARK: Ranks of 100+ at the largest text sizes

    private let sizes: [DynamicTypeSize] = [.large, .xLarge, .xxxLarge, .accessibility1,
                                            .accessibility3, .accessibility5]

    private func fitted<V: View>(_ view: V, _ size: DynamicTypeSize) -> CGSize {
        UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
            .sizeThatFits(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
    }

    /// The rank column is never narrower than its number, so "128" or "1000" isn't cut off or
    /// shrunk. Before, the column was at most 40 pt wide.
    func testThreeAndFourDigitRanksFitAtEveryTextSize() {
        for size in sizes {
            for rank in [100, 128, 999, 1000] {
                let column = fitted(NightRowRank(rank: rank, minWidth: 40), size).width
                let number = fitted(Text("\(rank)").font(Theme.meta.monospacedDigit()).fixedSize(), size).width
                XCTAssertGreaterThanOrEqual(column + 0.5, number, "#\(rank) at \(size)")
            }
        }
        let ax5 = fitted(NightRowRank(rank: 128, minWidth: 40), .accessibility5).width
        XCTAssertGreaterThan(ax5, 40, "At AX5 the column grows past the old 40 pt cap.")
    }

    /// One- and two-digit ranks share one column width at each size, so the titles line up.
    func testOneAndTwoDigitRanksLineUp() {
        for size in sizes {
            let one = fitted(NightRowRank(rank: 7, minWidth: 24), size).width
            let two = fitted(NightRowRank(rank: 42, minWidth: 24), size).width
            let none = fitted(NightRowRank(rank: nil, minWidth: 24), size).width
            XCTAssertEqual(one, two, accuracy: 0.5, "\(size)")
            XCTAssertEqual(none, two, accuracy: 0.5, "No rank keeps the column's width at \(size)")
        }
        // At the standard size the column is the 24 pt it always was.
        XCTAssertEqual(fitted(NightRowRank(rank: 7, minWidth: 24), .large).width, 24, accuracy: 0.5)
    }

    // MARK: Share editor tile captions

    /// At the standard size the caption is the 10.5 pt it always was (same height as the old
    /// fixed font), so the standard-size editor looks the same.
    func testTileCaptionIsUnchangedAtTheStandardSize() {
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

    /// A longer stop name takes a second line instead of being cut to a few letters.
    func testLongTileCaptionWrapsToTwoLines() {
        let one = fitted(ShareCardEditor.tileCaption("Bar"), .xxxLarge).height
        let long = fitted(ShareCardEditor.tileCaption("Employees Only West Village"), .xxxLarge).height
        XCTAssertGreaterThan(long, one * 1.5)
        XCTAssertLessThan(long, one * 2.6, "At most two lines.")
    }
}
