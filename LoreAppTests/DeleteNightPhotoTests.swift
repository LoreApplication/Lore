import XCTest
import LoreCore
@testable import LoreApp

/// "Delete photo" in the full-screen viewer, on your own night: the row goes, then its file. While the
/// row is still there the photo stays, and the viewer says so. Runs against `CoverStub`.
@MainActor
final class DeleteNightPhotoTests: XCTestCase {

    private var session: TestSession!
    private let uid = "d0d0d0d0-0000-4000-8000-000000000001"
    private let nightId = "d0d0d0d0-0000-4000-8000-0000000000a1"
    private let stopId = "d0d0d0d0-0000-4000-8000-0000000000b1"
    private let photoId = "d0d0d0d0-0000-4000-8000-0000000000d3"
    private let api = SupabaseAPI.shared
    private var path: String { "\(uid)/\(nightId)/\(stopId)/p1.jpg" }

    override func setUp() async throws {
        session = .signedIn(uid)
        CoverStub.start()
    }

    override func tearDown() async throws {
        CoverStub.stop()
        session.end()
    }

    /// The server: the photo's row, whether deleting it works, and whether another row has its file.
    private func serve(row: Bool = true, deletes: Bool = true, sharedFile: Bool = false,
                       storage: (Int, String) = (200, "[]")) {
        let found = #"[{"url":"\#(path)"}]"#
        CoverStub.reply = { s in
            switch (s.method, s.path) {
            case ("GET", "/rest/v1/night_photos"):
                // By id: the photo's own row. By url: any row left with its file.
                return (200, (s.query["id"] != nil ? row : sharedFile) ? found : "[]")
            case ("DELETE", "/rest/v1/night_photos"): return (200, deletes ? found : "[]")
            case ("DELETE", _): return storage
            default: return (200, "[]")
            }
        }
    }

    private var fileDeletes: [CoverStub.Seen] {
        CoverStub.requests.filter { $0.method == "DELETE" && $0.path == "/storage/v1/object/night-photos" }
    }
    private var rowDeletes: [CoverStub.Seen] {
        CoverStub.requests.filter { $0.method == "DELETE" && $0.path == "/rest/v1/night_photos" }
    }

    func testTheRowGoesThenItsFile() async throws {
        serve()
        try await api.deleteNightPhoto(nightId: nightId, photoId: photoId)
        XCTAssertEqual(rowDeletes.count, 1)
        XCTAssertEqual(rowDeletes.first?.query["id"], "eq.\(photoId)", "this photo only")
        XCTAssertEqual(rowDeletes.first?.query["night_id"], "eq.\(nightId)")
        XCTAssertEqual((fileDeletes.first?.body as? [String: Any])?["prefixes"] as? [String], [path])
        let deletes = CoverStub.requests.filter { $0.method == "DELETE" }.map(\.path)
        XCTAssertEqual(deletes, ["/rest/v1/night_photos", "/storage/v1/object/night-photos"])
    }

    /// Row level security lets nobody else delete it: PostgREST changes nothing and returns [].
    func testARowThatStaysIsAFailureAndKeepsTheFile() async {
        serve(deletes: false)
        do {
            try await api.deleteNightPhoto(nightId: nightId, photoId: photoId)
            XCTFail("expected a throw")
        } catch {
            XCTAssertEqual(error.localizedDescription, SupabaseAPI.photoNotDeleted)
        }
        XCTAssertTrue(fileDeletes.isEmpty)
    }

    /// Deleted on another phone, or a try whose reply was lost.
    func testAPhotoAlreadyGoneCountsAsDeleted() async throws {
        serve(row: false)
        try await api.deleteNightPhoto(nightId: nightId, photoId: photoId)
        XCTAssertTrue(rowDeletes.isEmpty)
        XCTAssertTrue(fileDeletes.isEmpty)
    }

    func testAFileAnotherRowShowsStays() async throws {
        serve(sharedFile: true)
        try await api.deleteNightPhoto(nightId: nightId, photoId: photoId)
        XCTAssertEqual(rowDeletes.count, 1)
        XCTAssertTrue(fileDeletes.isEmpty)
    }

    /// The photo is off the night either way.
    func testAFileThatCouldNotBeRemovedIsNotAFailure() async throws {
        serve(storage: (500, #"{"message":"boom"}"#))
        try await api.deleteNightPhoto(nightId: nightId, photoId: photoId)
        XCTAssertEqual(fileDeletes.count, 1)
    }

    func testOnlyFilesInYourOwnFolderForThatNight() {
        func own(_ s: String) -> String? { SupabaseAPI.ownNightPhotoPath(s, uid: uid, nightId: nightId) }
        XCTAssertEqual(own(path), path)
        XCTAssertEqual(own("\(uid)/\(nightId)/p1.jpg"), "\(uid)/\(nightId)/p1.jpg", "a photo of the whole night")
        XCTAssertNil(own("\(stopId)/\(nightId)/p1.jpg"), "someone else's folder")
        XCTAssertNil(own("\(uid)/\(stopId)/p1.jpg"), "another night")
        XCTAssertNil(own("\(uid)/\(nightId)"))
    }

    // MARK: The viewer

    func testAFailedDeleteKeepsThePhotoAndCanBeTriedAgain() async {
        struct Offline: Error {}
        var offline = true
        var asked: [[String]] = []
        let deletion = NightPhotoDeletion { night, photo in
            asked.append([night, photo])
            if offline { throw Offline() }
        }
        let told = expectation(forNotification: NightPhotoDeletion.deleted, object: nil)
        told.expectedFulfillmentCount = 1

        let first = await deletion.delete(photoId: photoId, nightId: nightId)
        XCTAssertFalse(first)
        XCTAssertEqual(deletion.failed, photoId)
        XCTAssertNil(deletion.deleting)

        offline = false
        let second = await deletion.delete(photoId: photoId, nightId: nightId)
        XCTAssertTrue(second)
        XCTAssertNil(deletion.failed)
        XCTAssertEqual(asked, [[nightId, photoId], [nightId, photoId]])
        await fulfillment(of: [told], timeout: 20)
    }

    /// The deleted cover: the starred stop's first photo takes its place, else the night's first.
    func testTheCoverFallsBackWhenItIsDeleted() {
        let left = [NightPhotoRef(id: "p1", url: "1"), NightPhotoRef(id: "p2", url: "2", stopId: "s")]
        XCTAssertEqual(NightCover.cover(in: left, chosen: photoId, starredStopIds: ["s"])?.id, "p2")
        XCTAssertEqual(NightCover.cover(in: left, chosen: photoId, starredStopIds: [])?.id, "p1")
    }
}
