import XCTest
@testable import LoreCore

/// Regression tests for the December 22 launch audit.
final class LaunchAuditTests: XCTestCase {

    private func plain(_ s: String?) -> String? { s?.replacingOccurrences(of: "\u{00A0}", with: " ") }

    // MARK: Stored days

    func testStoredDayStringMatchesTheFormatterAcrossClockChanges() {
        for id in ["America/New_York", "America/Santiago", "Asia/Kolkata", "Pacific/Apia", "GMT"] {
            let zone = TimeZone(identifier: id)!
            let formatter = storedDayFormatter(timeZone: zone)
            // Every 7 hours for two years, through each zone's clock changes.
            for i in 0..<2_500 {
                let date = Date(timeIntervalSince1970: 1_767_225_600 + Double(i) * 7 * 3_600)
                XCTAssertEqual(storedDayString(date, timeZone: zone), formatter.string(from: date), id)
            }
        }
    }

    func testStoredDayDateReadsADayWithNoMidnight() throws {
        // Santiago's clocks go from 23:59 on September 5, 2026 to 1:00 on September 6.
        let santiago = TimeZone(identifier: "America/Santiago")!
        let day = try XCTUnwrap(storedDayDate("2026-09-06", timeZone: santiago))
        XCTAssertEqual(storedDayString(day, timeZone: santiago), "2026-09-06")
        XCTAssertEqual(storedDayCalendar(timeZone: santiago).component(.hour, from: day), 1)
    }

    func testStoredDayDateStillRefusesWhatIsNotADay() {
        let utc = TimeZone(identifier: "UTC")!
        for s in ["2026-02-30", "2026-13-01", "2026-00-10", "2026-12-00", "May 3", ""] {
            XCTAssertNil(storedDayDate(s, timeZone: utc), s)
        }
        XCTAssertNotNil(storedDayDate("2028-02-29", timeZone: utc))
    }

    func testDateLabelsFollowTheirLocaleAndZoneWhenFormattersAreKept() {
        // The same day in two locales, twice: a kept formatter is never handed to the other one.
        for _ in 0..<2 {
            XCTAssertEqual(formatDateLabel("2026-12-09", locale: Locale(identifier: "en_US")), "Dec 9")
            XCTAssertEqual(formatDateLabel("2026-12-09", locale: Locale(identifier: "es_ES")), "dic 9")
            XCTAssertEqual(formatShareCardDate("2026-12-09", locale: Locale(identifier: "en_US")), "Dec 9, 2026")
        }
        XCTAssertEqual(formatDateLabel("May 3"), "May 3")
        XCTAssertEqual(formatDateLabel("2026-12-9"), "2026-12-9")
    }

    // MARK: Google Maps import

    func testDedupeOfALongListReadsEachSpotOnce() {
        // 1,500 places, each saved on two lists. Reading every pair again took minutes.
        let one = (0..<1_500).map {
            SavedSpot(name: "Place \($0)", link: "https://maps.google.com/?cid=\($0 + 1)", list: nil)
        }
        let two = one.map { SavedSpot(name: $0.name, link: $0.link, list: "Want to go") }
        let start = Date()
        let out = MapsImportMatcher.dedupe(one + two)
        XCTAssertEqual(out.map(\.name), one.map(\.name))
        XCTAssertTrue(out.allSatisfy { $0.list == "Want to go" })
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
    }

    func testDedupeUsesWhatAMergedSpotPickedUp() {
        // The first save has no link; the second gives it one, which the third then matches.
        let out = MapsImportMatcher.dedupe([
            SavedSpot(name: "Lucali"),
            SavedSpot(name: "Lucali", link: "https://maps.google.com/?cid=55555"),
            SavedSpot(name: "Lucali Brooklyn", link: "https://maps.google.com/?cid=55555"),
        ])
        XCTAssertEqual(out.map(\.name), ["Lucali"])
    }

    func testZipWhoseDirectoryNumbersOverflowIsCorruptNotACrash() {
        func le<T: FixedWidthInteger>(_ v: T) -> [UInt8] { withUnsafeBytes(of: v.littleEndian) { Array($0) } }
        var bytes: [UInt8] = []
        // ZIP64 end record: size and offset that add up to more than a UInt64 holds.
        bytes += le(UInt32(0x0606_4b50)) + le(UInt64(44)) + le(UInt16(45)) + le(UInt16(45))
        bytes += le(UInt32(0)) + le(UInt32(0)) + le(UInt64(1)) + le(UInt64(1)) + le(UInt64.max) + le(UInt64.max)
        XCTAssertEqual(bytes.count, 56)
        // Its locator, pointing at byte 0.
        bytes += le(UInt32(0x0706_4b50)) + le(UInt32(0)) + le(UInt64(0)) + le(UInt32(1))
        // The end record, deferring to the ZIP64 one.
        bytes += le(UInt32(0x0605_4b50)) + le(UInt16(0)) + le(UInt16(0)) + le(UInt16.max) + le(UInt16.max)
        bytes += le(UInt32.max) + le(UInt32.max) + le(UInt16(0))
        XCTAssertThrowsError(try ZipArchive(data: Data(bytes))) { error in
            XCTAssertEqual(error as? ZipArchiveError, .corrupt)
        }
    }

    // MARK: Who was there

    func testTaggedPeopleBehindAShortenedNameAreNotCountedTwice() {
        let tagged = [(name: "Sam Lee", username: "sam"), (name: "Nia Cho", username: "nia"),
                      (name: "Ava Brooks", username: "ava"), (name: "Ben Ito", username: "ben")]
        let saved = personFromNames(tagged.map(\.name))
        XCTAssertEqual(saved, "Sam Lee, Nia Cho and 2 more")
        XCTAssertEqual(plain(nightPeople(tagged: tagged, withText: saved).line), "You, Sam, Nia, Ava and Ben")
        // Someone typed who isn't tagged: the count is theirs.
        XCTAssertEqual(nightPeople(tagged: tagged, withText: "Jess +3").extra, 3)
        // Only some of the people behind the count are tagged.
        XCTAssertEqual(nightPeople(tagged: Array(tagged.prefix(3)), withText: saved).extra, 1)
        XCTAssertEqual(nightPeople(tagged: Array(tagged.prefix(2)), withText: "+2").extra, 2)
    }

    func testPlusThreeMoreIsThreePeople() {
        XCTAssertEqual(plain(nightPeople(tagged: [], withText: "Sam +3 more").line), "You, Sam and 3 more")
        XCTAssertEqual(peopleNames(fromWithText: "Sam +3 more"), ["Sam"])
        XCTAssertEqual(peopleNames(fromWithText: "Sam +3 Moreno"), ["Sam", "Moreno"])
        XCTAssertEqual(unnamedCount(in: "\(Int.max) more, \(Int.max) more"), Int.max, "never overflows")
    }

    func testRecapNamesEachTaggedPersonOnce() {
        func recap(_ names: [String]) -> [String]? {
            let ev = Evening(id: "a", title: "a", person: personFromNames(names), date: "2026-12-01", stopIds: [])
            let db = AppDatabase(evenings: ["a": ev])
            return weeklyRecap(db: db, today: "2026-12-09", extraPeople: ["a": names])?.people
        }
        XCTAssertEqual(recap(["Sam Lee", "Nia Cho"]), ["Sam Lee", "Nia Cho"])
        XCTAssertEqual(recap(["Sam Lee", "Nia Cho", "Ava Brooks", "Ben Ito"]),
                       ["Sam Lee", "Nia Cho", "Ava Brooks", "Ben Ito"])
    }

    // MARK: Covers

    func testTwoFailedCoverTapsGoBackToTheSavedCover() throws {
        var choices = CoverChoices(saved: ["n1": "p-a"])
        let first = try XCTUnwrap(choices.begin(nightId: "n1", photoId: "p-b"))
        let second = try XCTUnwrap(choices.begin(nightId: "n1", photoId: "p-c"))
        choices.finish(first, saved: false)
        choices.finish(second, saved: false)
        XCTAssertEqual(choices.chosen(for: "n1"), "p-a", "p-b never saved")
    }

    func testAnEarlierTapThatSavesAfterTheNewerOneFailedIsTheCover() throws {
        var choices = CoverChoices(saved: ["n1": "p-a"])
        let first = try XCTUnwrap(choices.begin(nightId: "n1", photoId: "p-b"))
        let second = try XCTUnwrap(choices.begin(nightId: "n1", photoId: "p-c"))
        choices.finish(second, saved: false)
        choices.finish(first, saved: true)
        XCTAssertEqual(choices.chosen(for: "n1"), "p-b")
        XCTAssertEqual(choices.confirmed["n1"], "p-b")
    }

    // MARK: Server numbers

    func testAHugeServerNumberKeepsTheStandardWeb() {
        let web = PeopleWebDensity(algoParams: [PeopleWebDensity.maxFacesKey: 1e30,
                                                PeopleWebDensity.fadeStartKey: -1e30])
        XCTAssertEqual(web.maxFaces, PeopleWebDensity.standard.maxFaces)
        XCTAssertEqual(web.fadeStartNights, PeopleWebDensity.standard.fadeStartNights)
    }
}
