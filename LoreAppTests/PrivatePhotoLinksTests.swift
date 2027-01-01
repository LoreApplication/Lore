import XCTest
import UIKit
import LoreCore
@testable import LoreApp

/// The live logs (Dec 31) had photos in private buckets asked for by public link. Only a signed link, or a
/// copy on this phone, shows one.
@MainActor
final class PrivatePhotoLinksTests: XCTestCase {
    private var session: TestSession!
    private var folder: URL!
    private let api = SupabaseAPI.shared
    private let uid = "77777777-7777-4777-8777-7777777777e1"
    private let night = "22222222-2222-4222-8222-2222222222e1"
    private var base: String { api.base }

    override func setUp() async throws {
        session = .signedIn(uid)
        api.clearSignedURLCache()
        PhotoLoader.forgetAll()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("PrivatePhotos-\(UUID().uuidString)")
        OfflineCopies.photos = PhotoDiskCache(root: folder)
    }

    override func tearDown() async throws {
        PhotoLoader.forgetAll()
        OfflineCopies.photos = nil
        session.end()
        StubNetwork.stop()
        api.clearSignedURLCache()
        try? FileManager.default.removeItem(at: folder)
    }

    private func jpeg() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).jpegData(withCompressionQuality: 1) { _ in }
    }

    /// Every download of a file, as opposed to a call that signs one.
    private var downloads: [String] {
        StubNetwork.requests.filter { $0.method == "GET" && $0.path.hasPrefix("/storage/") }.map(\.path)
    }

    func testNoPrivateBucketFallsBackToAPublicLink() async throws {
        StubNetwork.start { _ in (503, #"{"message":"storage down"}"#) }
        for bucket in ["night-photos", "night-cards", "venue-media"] {
            let path = "\(uid)/\(night)/a.jpg"
            let old = "\(base)/storage/v1/object/public/\(bucket)/\(path)"
            let links = await api.resolveSignedURLs([path, old], bucket: bucket)
            XCTAssertEqual(links.count, 2, "a failed sign call takes nothing off the screen")
            for link in links.values {
                XCTAssertFalse(link.contains("/object/public/"), link)
                let url = try XCTUnwrap(URL(string: link))
                do {
                    _ = try await PhotoLoader.data(url)
                    XCTFail("loaded \(link)")
                } catch {
                    XCTAssertEqual((error as? URLError)?.code, .userAuthenticationRequired)
                }
                XCTAssertTrue(api.signedImageFailed(link), "the screen signs it again")
            }
        }
        XCTAssertEqual(downloads, [])
    }

    /// Whatever hands it one, a public link to a private bucket never leaves the phone.
    func testThePhotoLoaderNeverSendsAPublicLinkToAPrivateBucket() async throws {
        StubNetwork.start { _ in (200, "") }
        for bucket in StorageObjectRef.privateBuckets {
            let url = try XCTUnwrap(URL(string: "\(base)/storage/v1/object/public/\(bucket)/\(uid)/\(night)/b.jpg"))
            do {
                _ = try await PhotoLoader.image(url)
                XCTFail("loaded \(url)")
            } catch {}
        }
        XCTAssertEqual(downloads, [])
        // Signed links and avatars go out as before.
        let sent = ["sign/night-photos/\(uid)/\(night)/b.jpg", "public/avatars/\(uid)/avatar_1.jpg"]
        for path in sent {
            let url = try XCTUnwrap(URL(string: "\(base)/storage/v1/object/\(path)"))
            _ = try? await PhotoLoader.data(url)
        }
        XCTAssertEqual(downloads, sent.map { "/storage/v1/object/\($0)" })
    }

    func testAPhotoOnThisPhoneStillShowsWhenItCantBeSigned() async throws {
        StubNetwork.start { _ in (503, "{}") }
        let path = "\(uid)/\(night)/kept.jpg"
        let photos = try XCTUnwrap(OfflineCopies.photos)
        let key = try XCTUnwrap(PhotoCacheKey(bucket: "night-photos", path: path))
        photos.store(jpeg(), for: key, account: uid, turn: photos.turn)
        let links = await api.resolveNightPhotoURLs([path])
        let link = try XCTUnwrap(links[path])
        let url = try XCTUnwrap(URL(string: link))
        _ = try await PhotoLoader.image(url)
        XCTAssertNotNil(PhotoLoader.inMemory(url))
        XCTAssertEqual(downloads, [])
    }
}
