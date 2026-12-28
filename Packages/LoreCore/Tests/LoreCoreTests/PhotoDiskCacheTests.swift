import XCTest
@testable import LoreCore

final class PhotoDiskCacheTests: XCTestCase {
    private let base = "https://lore.example.co"
    private let me = "77777777-7777-4777-8777-777777777777"
    private let sam = "88888888-8888-4888-8888-888888888888"
    private var root: URL!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("Photos-\(UUID().uuidString)")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func key(_ file: String, by owner: String? = nil) -> PhotoCacheKey {
        PhotoCacheKey(bucket: "night-photos", path: "\(owner ?? sam)/night/\(file).jpg")!
    }

    func testEveryLinkToAPhotoHasOneKeyAndNoToken() throws {
        let path = "night-photos/\(sam)/night/one.jpg"
        let first = try XCTUnwrap(PhotoCacheKey(url: "\(base)/storage/v1/object/sign/\(path)?token=aaa", base: base))
        XCTAssertEqual(first, PhotoCacheKey(url: "\(base)/storage/v1/object/sign/\(path)?token=bbb", base: base))
        XCTAssertEqual(first, PhotoCacheKey(url: "\(base)/storage/v1/object/public/\(path)", base: base))
        XCTAssertEqual(first, key("one"))
        XCTAssertEqual(first.path, path)
        XCTAssertEqual(first.owner, sam)
        XCTAssertNotNil(PhotoCacheKey(url: "\(base)/storage/v1/object/public/avatars/\(sam)/avatar_1.jpg", base: base))
        XCTAssertNil(PhotoCacheKey(url: "https://elsewhere.example.com/storage/v1/object/public/\(path)", base: base))
        XCTAssertNil(PhotoCacheKey(url: "file:///tmp/night-photos/a/b.jpg", base: base))
        XCTAssertNil(PhotoCacheKey(url: "\(base)/storage/v1/object/public/night-photos/../x/y.jpg", base: base))
    }

    func testKeptThroughARelaunchForItsAccountOnly() {
        let cache = PhotoDiskCache(root: root)
        cache.store(Data([1, 2, 3]), for: key("one"), account: me, turn: cache.turn)
        XCTAssertEqual(PhotoDiskCache(root: root).data(for: key("one"), account: me), Data([1, 2, 3]))
        XCTAssertNil(cache.data(for: key("one"), account: sam))
        XCTAssertNil(cache.data(for: key("two"), account: me))
    }

    func testTheOnesNotSeenForLongestGoFirst() {
        let cache = PhotoDiskCache(root: root, maxBytes: 100)
        let start = Date(timeIntervalSince1970: 1_000_000)
        for i in 0..<5 {
            cache.store(Data(repeating: 1, count: 20), for: key("p\(i)"), account: me, turn: cache.turn, now: start + Double(i))
        }
        XCTAssertNotNil(cache.data(for: key("p0"), account: me, now: start + 60), "looked at again")
        cache.store(Data(repeating: 1, count: 20), for: key("p5"), account: me, turn: cache.turn, now: start + 61)
        let left = (0..<6).filter { cache.data(for: key("p\($0)"), account: me) != nil }
        XCTAssertEqual(left, [0, 3, 4, 5])
    }

    /// Closed before the list of what was seen was written: the photos are found, and still counted.
    func testPhotosNotOnTheListStillCountAndGoFirst() {
        let before = PhotoDiskCache(root: root, maxBytes: 100)
        for i in 0..<4 {
            before.store(Data(repeating: 1, count: 20), for: key("old\(i)"), account: me, turn: before.turn)
        }
        let cache = PhotoDiskCache(root: root, maxBytes: 100)
        for i in 0..<2 {
            cache.store(Data(repeating: 1, count: 20), for: key("new\(i)"), account: me, turn: cache.turn)
        }
        XCTAssertEqual((0..<4).filter { cache.data(for: key("old\($0)"), account: me) != nil }.count, 2)
        XCTAssertEqual((0..<2).filter { cache.data(for: key("new\($0)"), account: me) != nil }.count, 2)
    }

    func testAPersonsPhotosGoAndSoDoesEverythingAtLogOut() {
        let cache = PhotoDiskCache(root: root)
        cache.store(Data([1]), for: key("one"), account: me, turn: cache.turn)
        cache.store(Data([2]), for: key("mine", by: me), account: me, turn: cache.turn)
        cache.removePerson(sam.uppercased(), account: me)
        XCTAssertNil(cache.data(for: key("one"), account: me))
        XCTAssertNotNil(cache.data(for: key("mine", by: me), account: me))
        cache.remove([key("mine", by: me)], account: me)
        XCTAssertNil(cache.data(for: key("mine", by: me), account: me))

        let turn = cache.turn
        cache.store(Data([1]), for: key("one"), account: me, turn: turn)
        cache.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        cache.store(Data([1]), for: key("late"), account: me, turn: turn)
        XCTAssertNil(cache.data(for: key("late"), account: me), "asked for before log out")
    }
}
