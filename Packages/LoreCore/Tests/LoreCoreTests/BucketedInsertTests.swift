import XCTest
@testable import LoreCore

/// A night kept on the phone goes back into the list at its old rank, but never splits a bucket.
final class BucketedInsertTests: XCTestCase {
    private let list: [Bucket?] = [.loved, .loved, .fine, .fine, .meh]

    func testKeepsItsPlaceWhenTheBucketsAllow() {
        XCTAssertEqual(bucketedInsertIndex(preferred: 1, bucket: .loved, in: list), 1)
        XCTAssertEqual(bucketedInsertIndex(preferred: 3, bucket: .fine, in: list), 3)
    }

    func testMovesToTheEdgeOfItsBucket() {
        XCTAssertEqual(bucketedInsertIndex(preferred: 4, bucket: .loved, in: list), 2,
                       "a loved night goes before the first fine one")
        XCTAssertEqual(bucketedInsertIndex(preferred: 0, bucket: .meh, in: list), 4,
                       "a meh night goes after every fine one")
        XCTAssertEqual(bucketedInsertIndex(preferred: 0, bucket: .fine, in: list), 2)
        XCTAssertEqual(bucketedInsertIndex(preferred: 99, bucket: .meh, in: list), 5)
    }

    func testEmptyListAndUnrankedItems() {
        XCTAssertEqual(bucketedInsertIndex(preferred: 3, bucket: .fine, in: []), 0)
        XCTAssertEqual(bucketedInsertIndex(preferred: 3, bucket: .loved, in: [.loved, nil, nil]), 1,
                       "unranked items count as worse than any bucket")
        XCTAssertEqual(bucketedInsertIndex(preferred: -2, bucket: .loved, in: list), 0)
    }
}
