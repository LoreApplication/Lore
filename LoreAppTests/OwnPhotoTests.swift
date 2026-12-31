import XCTest
import UIKit
import LoreCore
@testable import LoreApp

/// The photo picked at sign-up or on a night's page: it shows at once, waits on the phone through a
/// failed upload, and never replaces one the profile already has. Nothing leaves the test.
@MainActor
final class OwnPhotoTests: XCTestCase {
    private let uid = "91919191-9191-4191-8191-919191919191"
    private var session: TestSession!
    private var folder: URL!

    override func setUp() async throws {
        session = .signedIn(uid)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("OwnPhoto-\(UUID().uuidString)")
        OfflineCopies.store = SavedCopies(root: folder)
    }

    override func tearDown() async throws {
        OfflineCopies.clear()
        OfflineCopies.store = nil
        StubNetwork.stop()
        try? FileManager.default.removeItem(at: folder)
        session.end()
    }

    private func image() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.systemPink.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    private var waits: Bool { OfflineCopies.load(SavedOwnPhoto.self, .ownPhoto)?.jpeg != nil }

    /// A store whose server takes everything; tests change what it needs to.
    private func store() -> OwnPhoto {
        let store = OwnPhoto()
        store.upload = { _ in "new.jpg" }
        store.save = { $0 }
        store.discard = { _ in }
        store.fetch = { nil }
        return store
    }

    func testAPhotoPickedOfflineShowsAndIsSentAfterLoreOpensAgain() async {
        let offline = store()
        offline.upload = { _ in throw URLError(.notConnectedToInternet) }
        await offline.keep(image(), for: uid)
        XCTAssertNotNil(offline.image)
        XCTAssertTrue(waits)

        let next = store()
        var sent = 0
        next.upload = { _ in sent += 1; return "new.jpg" }
        await next.send()
        await next.send()
        XCTAssertEqual(sent, 1, "once")
        XCTAssertNotNil(next.image, "it stays on screen")
        XCTAssertEqual(next.url, "new.jpg")
        XCTAssertFalse(waits)
    }

    func testAFailedSaveTriesAgain() async {
        let s = store()
        s.save = { _ in throw URLError(.timedOut) }
        await s.keep(image(), for: uid)
        XCTAssertTrue(waits)
        s.save = { $0 }
        await s.send()
        XCTAssertFalse(waits)
    }

    func testAPhotoTheProfileAlreadyHasStays() async {
        let s = store()
        var gone: [String] = []
        s.save = { _ in "mine.jpg" }
        s.discard = { gone.append($0) }
        await s.keep(image(), for: uid)
        XCTAssertEqual(s.url, "mine.jpg")
        XCTAssertNil(s.image)
        XCTAssertEqual(gone, ["new.jpg"])
        XCTAssertFalse(waits)
    }

    /// Changed in Edit profile while the sign-up one was still uploading.
    func testAnotherChangeMeanwhileWins() async {
        let s = store()
        var saved = 0
        s.upload = { [unowned s] _ in s.drop(); return "new.jpg" }
        s.save = { saved += 1; return $0 }
        await s.keep(image(), for: uid)
        XCTAssertEqual(saved, 0)
        XCTAssertNil(s.image)
        XCTAssertFalse(waits)
    }

    func testAFileStorageNeverTakesIsNotSentForever() async {
        let s = store()
        s.upload = { _ in throw StorageUploadError(status: 413) }
        await s.keep(image(), for: uid)
        XCTAssertFalse(waits)
        XCTAssertNil(s.image, "nobody else would see it")
    }

    func testItIsNeverAnotherAccounts() async {
        let s = store()
        await s.keep(image(), for: "someone-else")
        XCTAssertNil(s.image)
        XCTAssertFalse(waits)
        await s.keep(image(), for: uid)
        s.currentUser = { "someone-else" }
        XCTAssertNil(s.image)
        XCTAssertNil(s.url)
        XCTAssertFalse(s.isMissing, "not known for them")
    }

    func testThePlusWaitsUntilTheProfileIsKnown() async {
        let s = store()
        s.fetch = { throw URLError(.notConnectedToInternet) }
        await s.learn()
        XCTAssertFalse(s.isMissing)
        s.fetch = { nil }
        await s.learn()
        XCTAssertTrue(s.isMissing)
        await s.keep(image(), for: uid)
        XCTAssertFalse(s.isMissing)
    }

    // MARK: Edit profile

    /// Remove photo, then Cancel, used to erase a photo that hadn't uploaded: it never came back.
    func testCancelInEditProfileKeepsAPhotoStillWaiting() async {
        let s = store()
        s.upload = { _ in throw URLError(.notConnectedToInternet) }
        await s.keep(image(), for: uid)
        let profile = ProfileModel(ownPhoto: s)
        profile.beginEditing()
        profile.removeAvatar()
        XCTAssertNil(profile.photoOnPhone, "the initial shows at once")
        profile.cancelEditing()
        XCTAssertNotNil(profile.photoOnPhone)
        XCTAssertTrue(waits, "and it's still sent later")

        profile.beginEditing()
        profile.removeAvatar()
        profile.endEditing()
        XCTAssertNil(profile.photoOnPhone)
        XCTAssertFalse(waits, "Save makes it so")
    }

    /// It reached the server while Edit profile had it off: Save has to take it off there too.
    func testAPhotoThatArrivesWhileItIsTakenOff() async {
        let profile = ProfileModel(ownPhoto: store())
        profile.beginEditing()
        profile.removeAvatar()
        profile.ownPhotoArrived("new.jpg")
        XCTAssertNil(profile.avatarUrl)
        profile.cancelEditing()
        XCTAssertEqual(profile.avatarUrl, "new.jpg")
    }

    // MARK: Sign-up

    func testSignUpHandsThePhotoOverOnceItHasLoaded() async throws {
        let s = store()
        let data = try XCTUnwrap(image().jpegData(compressionQuality: 0.8))
        let picker = SignUpPhoto()
        picker.pick {
            try? await Task.sleep(nanoseconds: 50_000_000)
            return data
        }
        XCTAssertTrue(picker.isLoading)
        XCTAssertFalse(waits, "nothing is written before there's an account")
        await picker.handOver(to: s).value
        XCTAssertNotNil(s.image)
        XCTAssertEqual(s.url, "new.jpg")
    }

    func testSignUpWithoutAPhotoSendsNothing() async {
        let s = store()
        var sent = 0
        s.upload = { _ in sent += 1; return "new.jpg" }
        let picker = SignUpPhoto()
        await picker.handOver(to: s).value
        picker.pick { nil }
        await picker.handOver(to: s).value
        XCTAssertTrue(picker.failed)
        XCTAssertEqual(sent, 0)
    }

    /// Regression guard: only a profile with no photo takes it.
    func testTheServerIsAskedToFillOnlyAnEmptyPhoto() async throws {
        SignUpStub.start { _ in (200, "[]") }
        defer { SignUpStub.stop() }
        let url = try await SupabaseAPI.shared.setAvatarUrlIfNone("new.jpg")
        XCTAssertEqual(url, "new.jpg")
        let write = try XCTUnwrap(SignUpStub.requests.first { $0.method == "PATCH" && $0.path == "/rest/v1/users" })
        XCTAssertTrue(write.query.contains("avatar_url=is.null"))
    }
}
