import XCTest
@testable import LoreCore

/// The stored-value reader behind night photo and share card links (security audit H1): new
/// rows hold an object path, older rows a full public URL, and both must still display.
final class StorageObjectRefTests: XCTestCase {

    private let base = "https://example.supabase.co"
    private let uid = "11111111-1111-4111-8111-111111111111"
    private let night = "22222222-2222-4222-8222-222222222222"

    // MARK: Photos

    func testOldPublicPhotoURLReadsAsPath() {
        let stored = "\(base)/storage/v1/object/public/night-photos/\(uid)/\(night)/1700000000_1234.jpg"
        XCTAssertEqual(StorageObjectRef.path(stored, bucket: "night-photos"),
                       "\(uid)/\(night)/1700000000_1234.jpg")
    }

    func testSignedPhotoURLDropsTheToken() {
        let stored = "\(base)/storage/v1/object/sign/night-photos/\(uid)/\(night)/a.jpg?token=abc.def"
        XCTAssertEqual(StorageObjectRef.path(stored, bucket: "night-photos"), "\(uid)/\(night)/a.jpg")
    }

    func testAuthenticatedAndPlainObjectURLsRead() {
        XCTAssertEqual(StorageObjectRef.path("\(base)/storage/v1/object/authenticated/night-photos/a/b.jpg",
                                             bucket: "night-photos"), "a/b.jpg")
        XCTAssertEqual(StorageObjectRef.path("\(base)/storage/v1/object/night-photos/a/b.jpg",
                                             bucket: "night-photos"), "a/b.jpg")
    }

    func testBarePathIsItself() {
        let stored = "\(uid)/\(night)/stop/photo.jpg"
        XCTAssertEqual(StorageObjectRef.path(stored, bucket: "night-photos"), stored)
    }

    func testBucketPrefixedAndSlashedPathsRead() {
        XCTAssertEqual(StorageObjectRef.path("night-photos/\(uid)/x.jpg", bucket: "night-photos"), "\(uid)/x.jpg")
        XCTAssertEqual(StorageObjectRef.path("//night-photos/\(uid)/x.jpg", bucket: "night-photos"), "\(uid)/x.jpg")
        XCTAssertEqual(StorageObjectRef.path("/\(uid)/x.jpg", bucket: "night-photos"), "\(uid)/x.jpg")
    }

    func testURLInAnotherBucketOrSiteIsNotAPhoto() {
        XCTAssertNil(StorageObjectRef.path("\(base)/storage/v1/object/public/avatars/\(uid)/a.jpg",
                                           bucket: "night-photos"))
        XCTAssertNil(StorageObjectRef.path("https://elsewhere.example/a.jpg", bucket: "night-photos"))
        XCTAssertNil(StorageObjectRef.path("", bucket: "night-photos"))
        XCTAssertNil(StorageObjectRef.path("\(base)/storage/v1/object/public/night-photos/", bucket: "night-photos"))
    }

    // MARK: Cards

    func testCardValuesReadTheSameWays() {
        let path = "\(uid)/\(night)/card_1700000000.jpg"
        for stored in ["\(base)/storage/v1/object/public/night-cards/\(path)",
                       "\(base)/storage/v1/object/sign/night-cards/\(path)?token=t",
                       path,
                       "night-cards/\(path)"] {
            XCTAssertEqual(StorageObjectRef.path(stored, bucket: "night-cards"), path, stored)
        }
        // A photo URL is not a card.
        XCTAssertNil(StorageObjectRef.path("\(base)/storage/v1/object/public/night-photos/\(path)",
                                           bucket: "night-cards"))
    }

    func testPublicURLFallback() {
        XCTAssertEqual(StorageObjectRef.publicURL("a/b.jpg", bucket: "night-cards", base: base),
                       "\(base)/storage/v1/object/public/night-cards/a/b.jpg")
        let old = "\(base)/storage/v1/object/public/night-photos/a/b.jpg"
        XCTAssertEqual(StorageObjectRef.publicURL(old, bucket: "night-photos", base: base), old)
    }

    /// A photo that couldn't be signed: still known as the same file, never a public link, and signed
    /// again like any other.
    func testAnUnsignedLinkNamesTheFileAndIsNeverPublic() {
        let p = "\(uid)/\(night)/a.jpg"
        for bucket in StorageObjectRef.privateBuckets {
            for stored in [p, "\(base)/storage/v1/object/public/\(bucket)/\(p)",
                           "\(base)/storage/v1/object/sign/\(bucket)/\(p)?token=t"] {
                let link = StorageObjectRef.unsignedURL(stored, bucket: bucket, base: base)
                XCTAssertFalse(link.contains("/public/"), link)
                XCTAssertFalse(link.contains("token"), link)
                XCTAssertEqual(StorageObjectRef.ownedPath(link, bucket: bucket, base: base), p)
                XCTAssertEqual(PhotoCacheKey(url: link, base: base), PhotoCacheKey(bucket: bucket, path: p))
                XCTAssertTrue(SignedLinkRefresh.isResignable(link, base: base))
                XCTAssertEqual(StorageObjectRef.unsignedURL(link, bucket: bucket, base: base), link)
            }
        }
    }

    func testOnlyASignedLinkOpensAPrivateBucket() throws {
        func refused(_ link: String) throws -> Bool {
            StorageObjectRef.isUnsignedPrivate(try XCTUnwrap(URL(string: link)), base: base)
        }
        for bucket in ["night-photos", "night-cards", "venue-media"] {
            for kind in ["object/public/", "object/authenticated/", "object/", "render/image/public/"] {
                XCTAssertTrue(try refused("\(base)/storage/v1/\(kind)\(bucket)/a/b.jpg"), "\(kind)\(bucket)")
            }
            XCTAssertTrue(try refused("https://EXAMPLE.supabase.co/storage/v1/object/public/\(bucket)/a/b.jpg"))
            XCTAssertFalse(try refused("\(base)/storage/v1/object/sign/\(bucket)/a/b.jpg?token=t"))
            XCTAssertFalse(try refused("https://elsewhere.example/storage/v1/object/public/\(bucket)/a/b.jpg"))
        }
        XCTAssertFalse(try refused("\(base)/storage/v1/object/public/avatars/\(uid)/a.jpg"), "avatars are public")
        XCTAssertFalse(try refused("\(base)/storage/v1/object/public/avatars/night-photos/a.jpg"))
        XCTAssertFalse(try refused("\(base)/rest/v1/night_photos"))
    }

    func testAbsoluteSignedURL() {
        XCTAssertEqual(StorageObjectRef.absoluteURL("/object/sign/night-cards/a.jpg?token=t", base: base),
                       "\(base)/storage/v1/object/sign/night-cards/a.jpg?token=t")
        XCTAssertEqual(StorageObjectRef.absoluteURL("object/sign/x.jpg", base: base),
                       "\(base)/storage/v1/object/sign/x.jpg")
        XCTAssertEqual(StorageObjectRef.absoluteURL("/storage/v1/object/sign/x.jpg", base: base),
                       "\(base)/storage/v1/object/sign/x.jpg")
        XCTAssertEqual(StorageObjectRef.absoluteURL("https://cdn.example/x.jpg", base: base),
                       "https://cdn.example/x.jpg")
    }

    // MARK: New card names

    func testCardFileNameIsARandomUUID() throws {
        let path = StorageObjectRef.newCardPath(uid: uid, nightId: night.uppercased())
        let parts = path.split(separator: "/").map(String.init)
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts[0], uid)
        XCTAssertEqual(parts[1], night, "The night folder is the lowercased night id.")
        XCTAssertTrue(parts[2].hasPrefix("card_") && parts[2].hasSuffix(".jpg"))
        let idText = String(parts[2].dropFirst("card_".count).dropLast(".jpg".count))
        XCTAssertNotNil(UUID(uuidString: idText), "\(idText) should be a UUID, not a timestamp")
        XCTAssertNotEqual(path, StorageObjectRef.newCardPath(uid: uid, nightId: night),
                          "Two saves never share a name.")
    }

    func testCardPathUsesTheGivenID() {
        let id = UUID(uuidString: "ABCDEFAB-1234-4321-8888-000000000001")!
        XCTAssertEqual(StorageObjectRef.newCardPath(uid: uid, nightId: night, id: id),
                       "\(uid)/\(night)/card_abcdefab-1234-4321-8888-000000000001.jpg")
    }

    // MARK: Which old card gets deleted

    func testOldCardInThisNightsFolderIsReplaced() {
        let new = "\(uid)/\(night)/card_new.jpg"
        let oldURL = "\(base)/storage/v1/object/public/night-cards/\(uid)/\(night)/card_1700000000.jpg"
        XCTAssertEqual(StorageObjectRef.replacedCardPath(old: oldURL, new: new, uid: uid, nightId: night),
                       "\(uid)/\(night)/card_1700000000.jpg")
        XCTAssertEqual(StorageObjectRef.replacedCardPath(old: "\(uid)/\(night)/card_old.jpg", new: new,
                                                         uid: uid, nightId: night),
                       "\(uid)/\(night)/card_old.jpg")
    }

    func testOldCardWithUppercaseNightFolderIsStillReplacedByItsExactName() {
        let old = "\(uid)/\(night.uppercased())/card_1.jpg"
        XCTAssertEqual(StorageObjectRef.replacedCardPath(old: old, new: "\(uid)/\(night)/card_2.jpg",
                                                         uid: uid, nightId: night), old)
    }

    func testNothingElseIsEverDeleted() {
        let new = "\(uid)/\(night)/card_new.jpg"
        let other = "33333333-3333-4333-8333-333333333333"
        // No old card.
        XCTAssertNil(StorageObjectRef.replacedCardPath(old: nil, new: new, uid: uid, nightId: night))
        // The same file.
        XCTAssertNil(StorageObjectRef.replacedCardPath(old: new, new: new, uid: uid, nightId: night))
        // Someone else's folder, another night's folder.
        XCTAssertNil(StorageObjectRef.replacedCardPath(old: "\(other)/\(night)/card.jpg", new: new,
                                                       uid: uid, nightId: night))
        XCTAssertNil(StorageObjectRef.replacedCardPath(old: "\(uid)/\(other)/card.jpg", new: new,
                                                       uid: uid, nightId: night))
        // Not a card at all, or a URL somewhere else.
        XCTAssertNil(StorageObjectRef.replacedCardPath(
            old: "\(base)/storage/v1/object/public/night-photos/\(uid)/\(night)/p.jpg",
            new: new, uid: uid, nightId: night))
        XCTAssertNil(StorageObjectRef.replacedCardPath(old: "https://elsewhere.example/\(uid)/\(night)/c.jpg",
                                                       new: new, uid: uid, nightId: night))
        // The folder itself, or a path that climbs out of it.
        XCTAssertNil(StorageObjectRef.replacedCardPath(old: "\(uid)/\(night)", new: new, uid: uid, nightId: night))
        XCTAssertNil(StorageObjectRef.replacedCardPath(old: "\(uid)/\(night)/../x/card.jpg", new: new,
                                                       uid: uid, nightId: night))
        XCTAssertNil(StorageObjectRef.replacedCardPath(old: "", new: new, uid: uid, nightId: night))
    }
}
