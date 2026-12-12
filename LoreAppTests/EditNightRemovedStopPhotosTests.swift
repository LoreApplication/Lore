import XCTest
import LoreCore
@testable import LoreApp

/// BB-36: removing a stop in Edit Night also removes that stop's photos. `saveEditedStops` reads the
/// removed stops' photo rows before it deletes the stops, and afterwards deletes their Storage files,
/// but only files whose `night_photos` row is gone (the cascade migration,
/// 20261212170000_night_photos_stop_delete.sql). Before that migration the rows stay, so the files
/// stay too, and nothing about the photos ever fails the save.
///
/// Runs against `StubNetwork` (SessionExpiryTests.swift): nothing leaves the test.
@MainActor
final class EditNightRemovedStopPhotosTests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private var saved: [String: Any] = [:]
    private let uid = "88888888-8888-4888-8888-888888888888"
    private let otherUid = "99999999-9999-4999-8999-999999999999"
    private let nightId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
    private let otherNight = "abababab-abab-4bab-8bab-abababababab"
    private let kept = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
    private let removed = "cccccccc-cccc-4ccc-8ccc-cccccccccccc"

    /// One request the save sent.
    private struct Sent {
        let method: String
        let path: String
        let query: [String: String]
        let body: Any?
    }

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [Sent] = []
        func add(_ s: Sent) { lock.withLock { list.append(s) } }
        var all: [Sent] { lock.withLock { list } }
    }

    /// How the fake server answers. Everything not listed (stop patches, error reports) gets an
    /// empty success.
    private struct Server {
        /// Reply to the read of the removed stops' photos (`stop_id=in.(...)`).
        var stopPhotos: (Int, String)
        /// Reply to the check of which of the night's photo rows are left after the stop delete.
        var rowsLeft: (Int, String) = (200, "[]")
        var stopDelete: (Int, String) = (204, "")
        var storageDelete: (Int, String) = (200, "[]")
    }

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

    // MARK: Helpers

    /// A URLProtocol usually sees the body as a stream, not `httpBody`.
    nonisolated private static func body(of rq: URLRequest) -> Data? {
        if let data = rq.httpBody { return data }
        guard let stream = rq.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }

    private func photoURL(_ path: String) -> String {
        "https://example.supabase.co/storage/v1/object/public/night-photos/\(path)"
    }

    /// Two photos of the removed stop in the user's own folder.
    private var removedStopPaths: [String] {
        ["\(uid)/\(nightId)/\(removed)/p1.jpg", "\(uid)/\(nightId)/\(removed)/p2.jpg"]
    }

    private func rows(_ urls: [String]) -> String {
        let list = urls.map { ["url": $0] }
        let data = try! JSONSerialization.data(withJSONObject: list)
        return String(data: data, encoding: .utf8)!
    }

    private func stub(_ server: Server, log: Log) {
        let nightId = self.nightId, kept = self.kept, removed = self.removed
        StubNetwork.start { rq in
            let url = rq.url!
            let path = url.path
            let method = rq.httpMethod ?? "GET"
            var query: [String: String] = [:]
            for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
                query[item.name] = item.value ?? ""
            }
            let body = Self.body(of: rq).flatMap { try? JSONSerialization.jsonObject(with: $0) }
            log.add(Sent(method: method, path: path, query: query, body: body))

            switch (method, path) {
            case ("GET", "/rest/v1/stops"):
                return (200, """
                [{"id":"\(kept)","night_id":"\(nightId)","name":"Kept","sort_order":0},
                 {"id":"\(removed)","night_id":"\(nightId)","name":"Removed","sort_order":1}]
                """)
            case ("GET", "/rest/v1/night_photos"):
                return query["stop_id"] != nil ? server.stopPhotos : server.rowsLeft
            case ("DELETE", "/rest/v1/stops"):
                return server.stopDelete
            case ("DELETE", "/storage/v1/object/night-photos"):
                return server.storageDelete
            default:
                return (200, "[]")
            }
        }
    }

    /// The edit: the night keeps one stop; the other was removed in Edit Night.
    private func save() async throws {
        let keep = SyncStop(id: kept, name: "Kept", category: .drinks, subtype: nil, area: nil,
                            highlight: false, bucket: .loved, categoryRank: 0, timeMinutes: nil,
                            latitude: nil, longitude: nil)
        try await SupabaseAPI.shared.saveEditedStops(nightId: nightId, ordered: [keep])
    }

    private func index(_ sent: [Sent], _ method: String, _ path: String) -> Int? {
        sent.firstIndex { $0.method == method && $0.path == path }
    }

    private func storageDeletes(_ sent: [Sent]) -> [Sent] {
        sent.filter { $0.method == "DELETE" && $0.path.hasPrefix("/storage/v1/object") }
    }

    // MARK: Save flow

    /// The regression. Before BB-36 the stop was deleted and its photos were left on the night,
    /// with nothing deleting their files. Now: photos read first, then the stop deleted, then the
    /// files of the photos whose rows are gone removed from Storage, from the user's own folder.
    func testRemovingAStopDeletesItsPhotoFilesOnceTheirRowsAreGone() async throws {
        let log = Log()
        let urls = removedStopPaths.map(photoURL)
        stub(Server(stopPhotos: (200, rows(urls)), rowsLeft: (200, "[]")), log: log)

        try await save()

        let sent = log.all
        let read = try XCTUnwrap(sent.firstIndex {
            $0.method == "GET" && $0.path == "/rest/v1/night_photos" && $0.query["stop_id"] != nil
        }, "the removed stop's photos are read")
        let stopDelete = try XCTUnwrap(index(sent, "DELETE", "/rest/v1/stops"))
        let fileDelete = try XCTUnwrap(index(sent, "DELETE", "/storage/v1/object/night-photos"),
                                       "the removed stop's files are deleted")
        XCTAssertLessThan(read, stopDelete, "photos are read while their rows still name the stop")
        XCTAssertLessThan(stopDelete, fileDelete, "files go only after the stop is deleted")

        XCTAssertEqual(sent[read].query["stop_id"], "in.(\(removed))")
        XCTAssertEqual(sent[read].query["night_id"], "eq.\(nightId)")

        let deletes = storageDeletes(sent)
        XCTAssertEqual(deletes.count, 1)
        let prefixes = (deletes.first?.body as? [String: Any])?["prefixes"] as? [String]
        XCTAssertEqual(prefixes, removedStopPaths)
        for p in prefixes ?? [] {
            XCTAssertTrue(p.hasPrefix("\(uid)/"), "Storage RLS only allows the user's own folder: \(p)")
        }
    }

    /// Before the migration: deleting the stop leaves its photo rows (stop_id set to null), so
    /// their files must stay, or the night would show broken photos. The save still succeeds.
    func testRowsStillThereKeepsTheFilesAndTheSaveSucceeds() async throws {
        let log = Log()
        let urls = removedStopPaths.map(photoURL)
        stub(Server(stopPhotos: (200, rows(urls)), rowsLeft: (200, rows(urls))), log: log)

        try await save()

        XCTAssertNotNil(index(log.all, "DELETE", "/rest/v1/stops"))
        XCTAssertTrue(storageDeletes(log.all).isEmpty, "no file is deleted while its row is still on the night")
    }

    /// Only the rows that are gone have their files deleted.
    func testOnlyFilesWhoseRowsAreGoneAreDeleted() async throws {
        let log = Log()
        let urls = removedStopPaths.map(photoURL)
        stub(Server(stopPhotos: (200, rows(urls)), rowsLeft: (200, rows([urls[1]]))), log: log)

        try await save()

        let prefixes = (storageDeletes(log.all).first?.body as? [String: Any])?["prefixes"] as? [String]
        XCTAssertEqual(prefixes, [removedStopPaths[0]])
    }

    /// A failed Storage delete is logged, and doesn't fail the save.
    func testFailedFileDeleteDoesNotBlockTheSave() async throws {
        let log = Log()
        stub(Server(stopPhotos: (200, rows(removedStopPaths.map(photoURL))),
                    storageDelete: (500, #"{"statusCode":"500","error":"boom","message":"boom"}"#)),
             log: log)

        try await save()

        XCTAssertEqual(storageDeletes(log.all).count, 1)
    }

    /// The photo read fails (here 42703, a server without night_photos.stop_id): the stop is still
    /// deleted, the save succeeds, and no file is touched.
    func testFailedPhotoReadStillSavesAndTouchesNoFile() async throws {
        let log = Log()
        stub(Server(stopPhotos: (400, #"{"code":"42703","message":"column night_photos.stop_id does not exist"}"#)),
             log: log)

        try await save()

        XCTAssertNotNil(index(log.all, "DELETE", "/rest/v1/stops"))
        XCTAssertTrue(storageDeletes(log.all).isEmpty)
    }

    /// The check of which rows are left fails: files are kept (nothing confirms their rows are gone).
    func testFailedRowCheckKeepsTheFiles() async throws {
        let log = Log()
        stub(Server(stopPhotos: (200, rows(removedStopPaths.map(photoURL))),
                    rowsLeft: (503, #"{"code":"PGRST000","message":"down"}"#)),
             log: log)

        try await save()

        XCTAssertTrue(storageDeletes(log.all).isEmpty)
    }

    /// The stop delete fails: the save reports it as before, and the stop's files stay.
    func testFailedStopDeleteFailsTheSaveAndKeepsTheFiles() async {
        let log = Log()
        stub(Server(stopPhotos: (200, rows(removedStopPaths.map(photoURL))),
                    stopDelete: (500, #"{"code":"XX000","message":"boom"}"#)),
             log: log)

        do {
            try await save()
            XCTFail("The save must fail when the stop isn't deleted.")
        } catch let error as EditedStopsFailedError {
            XCTAssertEqual(error.localizedDescription, "Your stop changes didn't save. Try again.")
        } catch {
            XCTFail("Expected EditedStopsFailedError, got \(error)")
        }
        XCTAssertTrue(storageDeletes(log.all).isEmpty)
    }

    /// An edit that removes no stop doesn't read or delete any photo.
    func testNoRemovedStopTouchesNoPhoto() async throws {
        let log = Log()
        stub(Server(stopPhotos: (200, rows(removedStopPaths.map(photoURL)))), log: log)
        let keep = SyncStop(id: kept, name: "Kept", category: .drinks, subtype: nil, area: nil,
                            highlight: false, bucket: .loved, categoryRank: 0, timeMinutes: nil,
                            latitude: nil, longitude: nil)
        let stay = SyncStop(id: removed, name: "Removed", category: .dinner, subtype: nil, area: nil,
                            highlight: false, bucket: .fine, categoryRank: 0, timeMinutes: nil,
                            latitude: nil, longitude: nil)

        try await SupabaseAPI.shared.saveEditedStops(nightId: nightId, ordered: [keep, stay])

        XCTAssertFalse(log.all.contains { $0.path == "/rest/v1/night_photos" })
        XCTAssertNil(index(log.all, "DELETE", "/rest/v1/stops"))
        XCTAssertTrue(storageDeletes(log.all).isEmpty)
    }

    // MARK: Which paths may be deleted

    func testPathsAreOnlyRemovedStopsPhotosInTheUsersOwnFolder() {
        let api = SupabaseAPI.shared
        let mine = "\(uid)/\(nightId)/\(removed)/p1.jpg"
        let urls = [
            photoURL(mine),
            photoURL(mine),                                             // listed twice: once
            photoURL("\(uid)/\(nightId)/\(kept)/k.jpg"),                // a stop that stays
            photoURL("\(uid)/\(nightId)/whole-night.jpg"),              // a whole-night photo
            photoURL("\(otherUid)/\(nightId)/\(removed)/x.jpg"),        // someone else's folder
            photoURL("\(uid)/\(otherNight)/\(removed)/y.jpg"),          // another night
            photoURL("\(uid)/\(nightId)/\(removed)/a/b.jpg"),           // deeper than a stop photo
            photoURL("\(uid)/\(nightId)/\(removed)/.."),                // not a file
            "https://example.com/elsewhere/\(uid)/\(nightId)/\(removed)/z.jpg",  // not the bucket
            "\(uid)/\(nightId)/\(removed)/bare.jpg",                    // a stored bare path
            "https://example.supabase.co/storage/v1/object/sign/night-photos/\(uid)/\(nightId)/\(removed)/s.jpg?token=t"
        ]

        let paths = api.removedStopPhotoPaths(urls: urls, uid: uid, nightId: nightId.uppercased(),
                                              stopIds: [removed.uppercased()])

        XCTAssertEqual(paths, [mine,
                               "\(uid)/\(nightId)/\(removed)/bare.jpg",
                               "\(uid)/\(nightId)/\(removed)/s.jpg"])
    }

    func testNoRemovedStopsMeansNoPaths() {
        let paths = SupabaseAPI.shared.removedStopPhotoPaths(
            urls: [photoURL("\(uid)/\(nightId)/\(removed)/p1.jpg")], uid: uid, nightId: nightId, stopIds: [])
        XCTAssertTrue(paths.isEmpty)
    }
}
