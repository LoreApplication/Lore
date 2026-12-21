import XCTest
@testable import LoreCore

/// The Gallery tab (Launch 1.1, Option A): months under small labels, a tight square grid, and a
/// full-screen viewer with the night's name, its date and a link to the night.
final class GalleryRevampTests: XCTestCase {
    private let en = Locale(identifier: "en_US")

    private func photo(_ url: String, night: String = "n1", date: String = "2026-12-12",
                       title: String = "WV Holiday Bar Crawl") -> GalleryPhoto {
        GalleryPhoto(url: url, nightId: night, date: date, title: title)
    }

    // MARK: Photos

    func testDedupedDropsBlankLinksAndRepeats() {
        let photos = [photo("a"), photo(""), photo("  "), photo("b"), photo("a", night: "n2")]
        XCTAssertEqual(GalleryLayout.deduped(photos).map(\.url), ["a", "b"])
        XCTAssertEqual(GalleryLayout.deduped(photos).first?.nightId, "n1", "the first one wins")
        XCTAssertEqual(GalleryLayout.deduped([]), [])
    }

    // MARK: Sections

    func testMonthKeyOnlyForRealStoredDates() {
        XCTAssertEqual(GalleryLayout.monthKey("2026-12-09"), "2026-12")
        XCTAssertNil(GalleryLayout.monthKey(""))
        XCTAssertNil(GalleryLayout.monthKey("Dec 9"))
        XCTAssertNil(GalleryLayout.monthKey("2026-13-40"), "not a day on the calendar")
        XCTAssertNil(GalleryLayout.monthKey("2026-12-09T22:00:00Z"))
    }

    func testMonthTitle() {
        XCTAssertEqual(GalleryLayout.monthTitle("2026-12", locale: en), "December 2026")
        XCTAssertEqual(GalleryLayout.monthTitle("2025-01", locale: en), "January 2025")
        XCTAssertEqual(GalleryLayout.monthTitle("2026-13", locale: en), "2026-13", "unchanged when it isn't a month")
        XCTAssertEqual(GalleryLayout.monthTitle("soon", locale: en), "soon")
    }

    func testSectionsGroupByMonthNewestFirstInTheOrderGiven() {
        let photos = profileGallery([
            GalleryNight(nightId: "nov", date: "2026-11-20", title: "Friendsgiving", photoURLs: ["n1", "n2"]),
            GalleryNight(nightId: "dec2", date: "2026-12-19", title: "Solstice", photoURLs: ["s1"]),
            GalleryNight(nightId: "dec1", date: "2026-12-05", title: "First snow", photoURLs: ["f1", "f2"]),
        ])
        let sections = GalleryLayout.sections(photos, locale: en)
        XCTAssertEqual(sections.map(\.id), ["2026-12", "2026-11"])
        XCTAssertEqual(sections.map(\.title), ["December 2026", "November 2026"])
        XCTAssertEqual(sections[0].photos.map(\.url), ["s1", "f1", "f2"])
        XCTAssertEqual(sections[0].nightCount, 2)
        XCTAssertEqual(sections[0].countLabel, "3 photos")
        XCTAssertEqual(sections[0].spoken, "December 2026, 3 photos")
        XCTAssertEqual(sections[1].countLabel, "2 photos")
        XCTAssertEqual(GalleryLayout.flattened(sections).map(\.url), ["s1", "f1", "f2", "n1", "n2"])
    }

    func testAMonthThatComesBackJoinsItsFirstSection() {
        // Not what `profileGallery` gives, but a section id must never repeat (ForEach ids).
        let photos = [photo("a", date: "2026-12-12"), photo("b", date: "2026-11-01"), photo("c", date: "2026-12-01")]
        let sections = GalleryLayout.sections(photos, locale: en)
        XCTAssertEqual(sections.map(\.id), ["2026-12", "2026-11"])
        XCTAssertEqual(sections[0].photos.map(\.url), ["a", "c"])
        XCTAssertEqual(Set(sections.map(\.id)).count, sections.count)
    }

    func testUndatedPhotosGoLastUnderTheirOwnLabel() {
        let photos = [photo("x", night: "old", date: ""), photo("a", date: "2026-12-12"),
                      photo("y", night: "odd", date: "last spring")]
        let sections = GalleryLayout.sections(photos, locale: en)
        XCTAssertEqual(sections.map(\.id), ["2026-12", GalleryLayout.undatedKey])
        XCTAssertEqual(sections.last?.title, "Undated")
        XCTAssertEqual(sections.last?.photos.map(\.url), ["x", "y"])
        XCTAssertEqual(sections.last?.countLabel, "2 photos")
    }

    func testSectionsKeepEveryPhotoOnceAndAddNone() {
        let photos = [photo("a"), photo("a"), photo(""), photo("b", date: "2025-03-01"), photo("c", date: "")]
        let flat = GalleryLayout.flattened(GalleryLayout.sections(photos, locale: en))
        XCTAssertEqual(Set(flat.map(\.url)), ["a", "b", "c"])
        XCTAssertEqual(flat.count, 3)
        XCTAssertTrue(GalleryLayout.sections([], locale: en).isEmpty)
    }

    func testMonthLabelsOnlyWithMoreThanOneSection() {
        let one = GalleryLayout.sections([photo("a"), photo("b")], locale: en)
        XCTAssertFalse(GalleryLayout.showsSectionLabels(one))
        let two = GalleryLayout.sections([photo("a"), photo("b", date: "2026-11-02")], locale: en)
        XCTAssertTrue(GalleryLayout.showsSectionLabels(two))
        XCTAssertFalse(GalleryLayout.showsSectionLabels([]))
    }

    func testPhotoCount() {
        XCTAssertEqual(GalleryLayout.photoCount(1), "1 photo")
        XCTAssertEqual(GalleryLayout.photoCount(14), "14 photos")
        XCTAssertEqual(GalleryLayout.photoCount(0), "0 photos")
        XCTAssertEqual(GalleryLayout.photoCount(-3), "0 photos")
    }

    // MARK: Grid

    func testColumns() {
        XCTAssertEqual(GalleryLayout.columns(accessibilitySize: false), 3)
        XCTAssertEqual(GalleryLayout.columns(accessibilitySize: true), 2)
    }

    func testTileSideFillsTheWidthExactly() {
        for width in [320.0, 375, 393, 430] {
            for columns in [2, 3] {
                let side = GalleryLayout.tileSide(width: width, columns: columns)
                let used = side * Double(columns) + GalleryLayout.spacing * Double(columns - 1)
                    + 2 * GalleryLayout.screenEdge
                XCTAssertEqual(used, width, accuracy: 0.001)
                XCTAssertGreaterThanOrEqual(side, 44, "every photo is a full tap target")
            }
        }
    }

    func testTileSideNeverNegativeOrNaN() {
        XCTAssertEqual(GalleryLayout.tileSide(width: 0, columns: 3), 0)
        XCTAssertEqual(GalleryLayout.tileSide(width: 393, columns: 0), 0)
        XCTAssertEqual(GalleryLayout.tileSide(width: .nan, columns: 3), 0)
        XCTAssertEqual(GalleryLayout.tileSide(width: .infinity, columns: 3), 0)
    }

    func testGridSitsWhereTheNightCardsDo() {
        XCTAssertEqual(GalleryLayout.screenEdge, SpruceCard.screenEdge)
        XCTAssertLessThanOrEqual(GalleryLayout.cornerRadius, 10, "subtle corners")
        XCTAssertEqual(GalleryLayout.placeholderCount(columns: 3), 9)
        XCTAssertEqual(GalleryLayout.placeholderCount(columns: 2), 6)
        XCTAssertEqual(GalleryLayout.placeholderCount(columns: -1), 0)
    }

    // MARK: Viewer

    func testClampedIndex() {
        XCTAssertEqual(GalleryLayout.clampedIndex(-4, count: 5), 0)
        XCTAssertEqual(GalleryLayout.clampedIndex(2, count: 5), 2)
        XCTAssertEqual(GalleryLayout.clampedIndex(9, count: 5), 4)
        XCTAssertEqual(GalleryLayout.clampedIndex(3, count: 0), 0)
    }

    func testViewerLoadsOnlyThePageAndItsNeighbours() {
        XCTAssertTrue(GalleryLayout.loadsPage(4, current: 4))
        XCTAssertTrue(GalleryLayout.loadsPage(3, current: 4))
        XCTAssertTrue(GalleryLayout.loadsPage(5, current: 4))
        XCTAssertFalse(GalleryLayout.loadsPage(2, current: 4))
        XCTAssertFalse(GalleryLayout.loadsPage(6, current: 4))
        XCTAssertEqual((0..<200).filter { GalleryLayout.loadsPage($0, current: 100) }.count, 3)
    }

    func testStartIndexIsTheTappedPhoto() {
        let photos = [photo("a"), photo("b"), photo("c")]
        XCTAssertEqual(GalleryLayout.startIndex(of: photos[2], in: photos), 2)
        XCTAssertEqual(GalleryLayout.startIndex(of: photo("gone"), in: photos), 0)
        XCTAssertEqual(GalleryLayout.startIndex(of: photos[0], in: []), 0)
    }

    func testPosition() {
        XCTAssertEqual(GalleryLayout.position(index: 2, count: 128), "3 of 128")
        XCTAssertEqual(GalleryLayout.position(index: 500, count: 128), "128 of 128")
        XCTAssertEqual(GalleryLayout.position(index: 0, count: 1), "1 of 1")
        XCTAssertNil(GalleryLayout.position(index: 0, count: 0))
    }

    func testNightPosition() {
        let photos = [photo("a", night: "n1"), photo("b", night: "n1"), photo("c", night: "n2"),
                      photo("d", night: "n1")]
        XCTAssertEqual(GalleryLayout.nightPosition(at: 0, in: photos)?.position, 1)
        XCTAssertEqual(GalleryLayout.nightPosition(at: 3, in: photos)?.position, 3)
        XCTAssertEqual(GalleryLayout.nightPosition(at: 3, in: photos)?.total, 3)
        XCTAssertEqual(GalleryLayout.nightPosition(at: 2, in: photos)?.total, 1)
        XCTAssertNil(GalleryLayout.nightPosition(at: 4, in: photos))
        XCTAssertNil(GalleryLayout.nightPosition(at: -1, in: photos))
    }

    func testDateLine() {
        XCTAssertEqual(GalleryLayout.dateLine("2026-12-12", locale: en), "Sat, Dec 12, 2026")
        XCTAssertEqual(GalleryLayout.dateLine("2026-01-01", locale: en), "Thu, Jan 1, 2026")
        XCTAssertEqual(GalleryLayout.dateLine("", locale: en), "")
        XCTAssertEqual(GalleryLayout.dateLine("someday", locale: en), "")
    }

    func testCaptionNamesTheNightItsDateAndThePhotosPlace() {
        let photos = [photo("a"), photo("b"), photo("c", night: "n2", date: "2026-11-20", title: "Friendsgiving")]
        let first = GalleryLayout.caption(at: 1, in: photos, locale: en)
        XCTAssertEqual(first?.title, "WV Holiday Bar Crawl")
        XCTAssertEqual(first?.detail, "Sat, Dec 12, 2026 \u{00B7} 2 of 2")
        XCTAssertEqual(first?.spoken, "WV Holiday Bar Crawl, Sat, Dec 12, 2026, photo 2 of 2 from this night")
        let only = GalleryLayout.caption(at: 2, in: photos, locale: en)
        XCTAssertEqual(only?.title, "Friendsgiving")
        XCTAssertEqual(only?.detail, "Fri, Nov 20, 2026", "a night's only photo has no count")
        XCTAssertEqual(only?.spoken, "Friendsgiving, Fri, Nov 20, 2026")
    }

    func testCaptionWithoutATitleOrADate() {
        let photos = [photo("a", date: "", title: "  ")]
        let caption = GalleryLayout.caption(at: 0, in: photos, locale: en)
        XCTAssertEqual(caption?.title, "A night")
        XCTAssertEqual(caption?.detail, "")
        XCTAssertEqual(caption?.spoken, "A night")
        XCTAssertNil(GalleryLayout.caption(at: 1, in: photos, locale: en))
        XCTAssertNil(GalleryLayout.caption(at: 0, in: [], locale: en))
    }

    func testSpokenLabelIsTheGridsOldOne() {
        XCTAssertEqual(GalleryLayout.spokenLabel(photo("a"), locale: en),
                       "Photo from WV Holiday Bar Crawl, Dec 12, 2026")
        XCTAssertEqual(GalleryLayout.spokenLabel(photo("a", date: "", title: ""), locale: en), "Photo from a night")
    }

    func testNightLinkOnlyForAPhotoThatKnowsItsNight() {
        XCTAssertTrue(GalleryLayout.showsNightLink(photo("a")))
        XCTAssertFalse(GalleryLayout.showsNightLink(photo("a", night: "")))
        XCTAssertFalse(GalleryLayout.showsNightLink(photo("a", night: "  ")))
        XCTAssertEqual(GalleryLayout.nightLinkTitle, "See the night")
    }

    /// A stored date is a plain day: the month and the weekday don't move with the phone's zone.
    func testDatesDoNotShiftWithTheTimeZone() {
        let saved = NSTimeZone.default
        defer { NSTimeZone.default = saved }
        for id in ["Pacific/Kiritimati", "Pacific/Pago_Pago", "America/New_York"] {
            NSTimeZone.default = TimeZone(identifier: id) ?? saved
            XCTAssertEqual(GalleryLayout.monthKey("2026-12-01"), "2026-12", id)
            XCTAssertEqual(GalleryLayout.monthTitle("2026-12", locale: en), "December 2026", id)
            XCTAssertEqual(GalleryLayout.dateLine("2026-12-01", locale: en), "Tue, Dec 1, 2026", id)
        }
    }
}
