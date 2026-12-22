import XCTest
@testable import LoreCore

/// The last four Low findings of the Launch 1.1 audit (96, 98, 99 and 103).
final class AuditLowItemsTests: XCTestCase {
    private let pages = ["a", "b", "c", "d", "e", "f", "g"]

    func testOnlyCardsNearTheOneInViewAreBuilt() {
        XCTAssertEqual(PeopleCarousel.building(around: "d", in: pages), ["b", "c", "d", "e", "f"])
        XCTAssertEqual(PeopleCarousel.building(around: "a", in: pages), ["a", "b", "c"])
        XCTAssertEqual(PeopleCarousel.building(around: "g", in: pages), ["e", "f", "g"])
        XCTAssertEqual(PeopleCarousel.building(around: "a", in: ["a"]), ["a"])
        XCTAssertEqual(PeopleCarousel.building(around: nil, in: pages), [])
        XCTAssertEqual(PeopleCarousel.building(around: "gone", in: pages), [])
    }

    private func shape(_ id: String, _ kind: PeopleRowKind = .lore, photo: Bool = false,
                       name: Int = 5, line: Int = 10) -> PeopleCarousel.CardShape {
        PeopleCarousel.CardShape(id: id, kind: kind, hasPhoto: photo, hasNights: true,
                                 nameLength: name, lineLength: line)
    }

    func testTheSizingCardsAreTheLongestOfEachLayout() {
        let cards = [shape("short"), shape("longName", name: 30), shape("longLine", line: 60),
                     shape("photo", photo: true), shape("invite", .notOnLore)]
        XCTAssertEqual(PeopleCarousel.sizers(cards), ["longName", "longLine", "photo", "invite"])
        XCTAssertEqual(PeopleCarousel.sizers([]), [])
    }

    func testTheSizingCardsStayFewHoweverManyPeople() {
        let cards = (0..<500).map { shape("p\($0)", photo: $0 % 2 == 0, name: $0 % 20, line: $0 % 33) }
        XCTAssertLessThanOrEqual(PeopleCarousel.sizers(cards).count, 4)
    }

    func testNewPhotosAreOnDiskUnderNewIds() async {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("AuditLowItemsTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let outbox = NightOutbox(root: root)
        let owner = "11111111-1111-1111-1111-111111111111"
        let photos = [Data([1, 2, 3]), Data([4, 5])]

        let written = await outbox.writeNewPhotos(photos, ownerId: owner)

        XCTAssertEqual(written.ownerId, owner)
        XCTAssertEqual(written.ids.count, 2)
        XCTAssertEqual(written.written, Set(written.ids))
        XCTAssertEqual(written.ids.map { outbox.photoData(OutboxPhoto(id: $0), ownerId: owner) }, photos)
    }

    func testPhotosThatCannotBeWrittenKeepTheirPlace() async throws {
        // A file where the outbox's folder should be: every write fails.
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("AuditLowItemsTests-\(UUID().uuidString)")
        try Data().write(to: root)
        defer { try? FileManager.default.removeItem(at: root) }

        let written = await NightOutbox(root: root)
            .writeNewPhotos([Data([1])], ownerId: "11111111-1111-1111-1111-111111111111")

        XCTAssertEqual(written.ids.count, 1)
        XCTAssertEqual(written.written, [])
    }

    func testAnUnknownArrivalNeverReplacesAKnownOne() {
        let good = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(visitMayReplace(savedArrival: good, with: .distantPast))
        XCTAssertFalse(visitMayReplace(savedArrival: good, with: nil))
        XCTAssertTrue(visitMayReplace(savedArrival: good, with: good.addingTimeInterval(60)))
        XCTAssertTrue(visitMayReplace(savedArrival: nil, with: good))
        XCTAssertTrue(visitMayReplace(savedArrival: .distantPast, with: good))
        XCTAssertTrue(visitMayReplace(savedArrival: nil, with: nil))
    }
}
