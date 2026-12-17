import XCTest
@testable import LoreCore

/// Security audit L4: `night_photos.url` and `nights.card_url` took any URL. The app now only
/// loads values that point into our own Storage (`ownedPath`), and only writes values the
/// database's `lore_private.storage_ref_ok` accepts (`isStorableRef`, the same rule).
final class StorageRefL4Tests: XCTestCase {

    private let base = "https://uuvmkntzriiwnrqbjdtg.supabase.co"
    private let uid = "11111111-1111-4111-8111-111111111111"
    private let night = "22222222-2222-4222-8222-222222222222"
    private let stop = "33333333-3333-4333-8333-333333333333"

    // MARK: ownedPath: what the app will load

    func testOurPathsAndURLsAreOwned() {
        let p = "\(uid)/\(night)/a.jpg"
        XCTAssertEqual(StorageObjectRef.ownedPath(p, bucket: "night-photos", base: base), p)
        XCTAssertEqual(StorageObjectRef.ownedPath("\(base)/storage/v1/object/public/night-photos/\(p)",
                                                  bucket: "night-photos", base: base), p)
        XCTAssertEqual(StorageObjectRef.ownedPath("\(base)/storage/v1/object/sign/night-photos/\(p)?token=x.y",
                                                  bucket: "night-photos", base: base), p)
        // The host is compared without case.
        XCTAssertEqual(StorageObjectRef.ownedPath("https://UUVMKNTZRIIWNRQBJDTG.supabase.co/storage/v1/object/public/night-photos/\(p)",
                                                  bucket: "night-photos", base: base), p)
        // Older rows: seconds plus four digits, and upper case night folders.
        let old = "\(uid)/\(night.uppercased())/1700000000_1234.jpg"
        XCTAssertEqual(StorageObjectRef.ownedPath(old, bucket: "night-photos", base: base), old)
    }

    func testAnotherHostIsNeverOwnedEvenWithOurPath() {
        let p = "\(uid)/\(night)/a.jpg"
        for stored in ["https://evil.example/storage/v1/object/public/night-photos/\(p)",
                       "https://uuvmkntzriiwnrqbjdtg.supabase.co.evil.example/storage/v1/object/public/night-photos/\(p)",
                       "http://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/night-photos/\(p)",
                       "https://user@uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/night-photos/\(p)",
                       "https://uuvmkntzriiwnrqbjdtg.supabase.co:8443/storage/v1/object/public/night-photos/\(p)",
                       "https://tracker.example/pixel.gif",
                       "javascript://alert(1)",
                       "file:///etc/passwd"] {
            XCTAssertNil(StorageObjectRef.ownedPath(stored, bucket: "night-photos", base: base), stored)
            XCTAssertNil(StorageObjectRef.ownedPublicURL(stored, bucket: "night-photos", base: base), stored)
        }
    }

    func testOddPathsAreNotOwned() {
        for stored in ["", "a.jpg", "\(uid)/../\(night)/a.jpg", "\(uid)/./a.jpg", "\(uid)//a.jpg",
                       "\(uid)/\(night)/a b.jpg", "\(uid)/\(night)/a%2F..jpg", "\(uid)/\(night)/a.jpg?x=1#y",
                       "\(uid)/\(night)/ä.jpg", "\(uid)\\\(night)\\a.jpg"] {
            XCTAssertNil(StorageObjectRef.ownedPath(stored, bucket: "night-photos", base: base), stored)
        }
    }

    func testAnotherBucketIsNotOwned() {
        let avatar = "\(base)/storage/v1/object/public/avatars/\(uid)/avatar_1.jpg"
        XCTAssertNil(StorageObjectRef.ownedPath(avatar, bucket: "night-photos", base: base))
        let card = "\(base)/storage/v1/object/public/night-cards/\(uid)/\(night)/card_1.jpg"
        XCTAssertNil(StorageObjectRef.ownedPath(card, bucket: "night-photos", base: base))
        XCTAssertEqual(StorageObjectRef.ownedPath(card, bucket: "night-cards", base: base), "\(uid)/\(night)/card_1.jpg")
    }

    func testOwnedPublicURLIsAlwaysOurs() {
        let p = "\(uid)/\(night)/a.jpg"
        XCTAssertEqual(StorageObjectRef.ownedPublicURL(p, bucket: "night-photos", base: base),
                       "\(base)/storage/v1/object/public/night-photos/\(p)")
        XCTAssertEqual(StorageObjectRef.ownedPublicURL("\(base)/storage/v1/object/sign/night-photos/\(p)?token=t",
                                                       bucket: "night-photos", base: base),
                       "\(base)/storage/v1/object/public/night-photos/\(p)")
    }

    // MARK: isStorableRef: what the app (and the database) will write

    private func storable(_ stored: String, bucket: String = "night-photos",
                          uid: String? = nil, night: String? = nil) -> Bool {
        StorageObjectRef.isStorableRef(stored, bucket: bucket, uid: uid ?? self.uid,
                                       nightId: night ?? self.night, base: base)
    }

    func testWhatTheAppWritesIsStorable() {
        XCTAssertTrue(storable("\(uid)/\(night)/\(UUID().uuidString.lowercased()).jpg"))      // uploadNightPhoto
        XCTAssertTrue(storable("\(uid)/\(night)/\(stop)/\(UUID().uuidString).jpg"))           // stop photo
        XCTAssertTrue(storable("\(uid)/\(night.uppercased())/1700000000_1234.jpg"))            // older builds
        XCTAssertTrue(storable("\(base)/storage/v1/object/public/night-photos/\(uid)/\(night)/1700000000_1234.jpg"))
        XCTAssertTrue(storable(StorageObjectRef.newCardPath(uid: uid, nightId: night), bucket: "night-cards"))
        XCTAssertTrue(storable("\(base)/storage/v1/object/public/night-cards/\(uid)/\(night)/card_1700000000.jpg",
                               bucket: "night-cards"))
    }

    func testOtherValuesAreNotStorable() {
        let p = "\(uid)/\(night)/a.jpg"
        XCTAssertFalse(storable("https://evil.example/storage/v1/object/public/night-photos/\(p)"))
        XCTAssertFalse(storable("\(base)/storage/v1/object/sign/night-photos/\(p)?token=t"), "A signed link runs out.")
        XCTAssertFalse(storable("\(base)/storage/v1/object/public/night-photos/\(p)?x=1"))
        XCTAssertFalse(storable("\(base)/storage/v1/object/public/night-cards/\(p)"), "Wrong bucket.")
        XCTAssertFalse(storable("99999999-9999-4999-8999-999999999999/\(night)/a.jpg"), "Someone else's folder.")
        XCTAssertFalse(storable("\(uid)/99999999-9999-4999-8999-999999999999/a.jpg"), "Another night's folder.")
        XCTAssertFalse(storable("\(uid)/\(night)"))
        XCTAssertFalse(storable("\(uid)/\(night)/not-a-stop/a.jpg"))
        XCTAssertFalse(storable("\(uid)/\(night)/\(stop)/x/a.jpg"))
        XCTAssertFalse(storable("\(uid)/\(night)/\(stop)/a.jpg", bucket: "night-cards"), "Cards have no stop folder.")
        XCTAssertFalse(storable("\(uid)/\(night)/..jpg"))
        XCTAssertFalse(storable("\(uid)/\(night)/.hidden"))
        XCTAssertFalse(storable("\(uid)/\(night)/a b.jpg"))
        XCTAssertFalse(storable("\(uid)/\(night)/" + String(repeating: "a", count: 101)))
        XCTAssertFalse(storable("test/f1/1.jpg"))
        XCTAssertFalse(storable(""))
    }

    // MARK: SignedLinkRefresh

    func testAFailedSignRetriesSoon() {
        XCTAssertEqual(SignedLinkRefresh.nextReload(every: 20 * 60, signFailed: false), 20 * 60)
        XCTAssertEqual(SignedLinkRefresh.nextReload(every: 20 * 60, signFailed: true), 60)
        XCTAssertEqual(SignedLinkRefresh.nextReload(every: 5, signFailed: true), 5, "Never later than the timer.")
    }

    func testAFailedImageReloadsAtMostOncePerMinute() {
        let start = Date()
        XCTAssertFalse(SignedLinkRefresh.reloadsForFailedImage(lastLoadStarted: start, now: start.addingTimeInterval(10)))
        XCTAssertTrue(SignedLinkRefresh.reloadsForFailedImage(lastLoadStarted: start, now: start.addingTimeInterval(60)))
        XCTAssertTrue(SignedLinkRefresh.reloadsForFailedImage(lastLoadStarted: .distantPast, now: start))
    }

    func testOnlyOurNightPhotoAndCardLinksAreResignable() {
        let p = "\(uid)/\(night)/a.jpg"
        XCTAssertTrue(SignedLinkRefresh.isResignable("\(base)/storage/v1/object/sign/night-photos/\(p)?token=t", base: base))
        XCTAssertTrue(SignedLinkRefresh.isResignable("\(base)/storage/v1/object/public/night-photos/\(p)", base: base))
        XCTAssertTrue(SignedLinkRefresh.isResignable("\(base)/storage/v1/object/sign/night-cards/\(p)?token=t", base: base))
        XCTAssertFalse(SignedLinkRefresh.isResignable("\(base)/storage/v1/object/public/avatars/\(uid)/a.jpg", base: base))
        XCTAssertFalse(SignedLinkRefresh.isResignable("\(base).evil.example/storage/v1/object/sign/night-photos/\(p)", base: base))
        XCTAssertFalse(SignedLinkRefresh.isResignable("https://example.invalid/a.jpg", base: base))
    }
}
