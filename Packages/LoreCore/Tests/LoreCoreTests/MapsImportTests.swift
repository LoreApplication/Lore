import Foundation
import XCTest
@testable import LoreCore

/// Maps import: reading the Google Takeout zip on the phone, parsing its saved places, matching
/// them to places Lore knows, dedupe, the Want to try card, and the result copy.
final class MapsImportTests: XCTestCase {

    private func sample(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "zip",
                                                  subdirectory: "Resources/MapsImport"))
        return try Data(contentsOf: url)
    }

    // MARK: Zip

    func testZipListsEntriesAndReadsDeflatedAndStored() throws {
        let archive = try ZipArchive(data: sample("sample-takeout"))
        let paths = archive.entries.map(\.path)
        XCTAssertEqual(paths, ["Takeout/Saved/Saved Places.json", "Takeout/Saved/Labeled places.json",
                               "Takeout/Saved/Want to go.csv"])
        let json = try XCTUnwrap(archive.entries.first { $0.fileName == "Saved Places.json" })
        XCTAssertEqual(json.compressionMethod, 8, "the sample's JSON is deflated")
        let csv = try XCTUnwrap(archive.entries.first { $0.fileName == "Want to go.csv" })
        XCTAssertEqual(csv.compressionMethod, 0, "the sample's CSV is stored")

        let jsonText = String(decoding: try archive.contents(of: json), as: UTF8.self)
        XCTAssertTrue(jsonText.contains("FeatureCollection"))
        XCTAssertEqual(UInt64(try archive.contents(of: json).count), json.uncompressedSize)
        let csvText = String(decoding: try archive.contents(of: csv), as: UTF8.self)
        XCTAssertTrue(csvText.contains("Employees Only"))
    }

    func testZip64ArchiveReads() throws {
        let archive = try ZipArchive(data: sample("sample-zip64"))
        let csv = try XCTUnwrap(archive.entries.first)
        XCTAssertEqual(csv.path, "Takeout/Saved/Want to go.csv")
        XCTAssertTrue(String(decoding: try archive.contents(of: csv), as: UTF8.self).hasPrefix("\u{FEFF}Title,Note,URL"))
    }

    func testNotAZipThrows() {
        XCTAssertThrowsError(try ZipArchive(data: Data("hello".utf8))) { error in
            XCTAssertEqual(error as? ZipArchiveError, .notAZip)
        }
        XCTAssertThrowsError(try GoogleTakeout.spots(fromFile: Data("hello".utf8), named: "x.zip")) { error in
            XCTAssertEqual(error as? MapsImportError, .unreadable)
        }
    }

    func testCorruptedBytesFailTheChecksum() throws {
        var bytes = try sample("sample-takeout")
        // Flip a byte inside the stored CSV's data (its text "Employees Only").
        let marker = Data("Employees Only".utf8)
        let range = try XCTUnwrap(bytes.range(of: marker))
        bytes[range.lowerBound] = UInt8(ascii: "X")
        let archive = try ZipArchive(data: bytes)
        let csv = try XCTUnwrap(archive.entries.first { $0.fileName == "Want to go.csv" })
        XCTAssertThrowsError(try archive.contents(of: csv)) { error in
            XCTAssertEqual(error as? ZipArchiveError, .checksumMismatch)
        }
    }

    func testCRC32KnownValue() {
        XCTAssertEqual(CRC32.checksum(Data("123456789".utf8)), 0xCBF43926)
    }

    // MARK: The sample Takeout download, end to end

    func testSampleTakeoutGivesEachSavedPlaceOnce() throws {
        let spots = try GoogleTakeout.spots(fromFile: sample("sample-takeout"), named: "takeout-20261220.zip")
        let names = spots.map(\.name)
        // Dante and Lucali are both starred and on Want to go: one entry each (same Google place
        // id). The dropped pin goes by its address. Labeled places (home) are never read.
        XCTAssertEqual(names, ["Dante", "Bar Pisellino", "Katz's Delicatessen",
                               "Grand St & Bushwick Ave, Brooklyn, NY 11211, United States",
                               "Lucali", "Joe's Pizza", "Employees Only"])
        XCTAssertFalse(names.contains("Home"))

        let dante = try XCTUnwrap(spots.first { $0.name == "Dante" })
        XCTAssertEqual(dante.latitude ?? 0, 40.7302, accuracy: 0.0001)
        XCTAssertEqual(dante.address, "79-81 MacDougal St, New York, NY 10012, United States")
        // Lucali's starred entry has no spot ([0, 0]); merged, it still has none, but keeps the list.
        let lucali = try XCTUnwrap(spots.first { $0.name == "Lucali" })
        XCTAssertNil(lucali.latitude)
        XCTAssertEqual(lucali.list, "Want to go")
        // Joe's Pizza: the place's own spot from the link's data, not the map's centre.
        let joes = try XCTUnwrap(spots.first { $0.name == "Joe's Pizza" })
        XCTAssertEqual(joes.latitude ?? 0, 40.7306, accuracy: 0.00001)
        XCTAssertEqual(joes.longitude ?? 0, -74.0022, accuracy: 0.00001)
    }

    func testEmptyDownloadSaysNothingFound() {
        XCTAssertThrowsError(try GoogleTakeout.spots(fromFile: Data("Title,Note,URL\r\n".utf8), named: "Empty.csv")) {
            XCTAssertEqual($0 as? MapsImportError, .nothingFound)
        }
        XCTAssertThrowsError(try GoogleTakeout.spots(fromFile: Data(), named: "notes.txt")) {
            XCTAssertEqual($0 as? MapsImportError, .unreadable)
        }
    }

    func testWhichFilesAreRead() {
        XCTAssertEqual(GoogleTakeout.kind(of: "Takeout/Maps (your places)/Saved Places.json"), .savedPlacesJSON)
        XCTAssertEqual(GoogleTakeout.kind(of: "Takeout/Saved/Favourite places.csv"), .listCSV)
        XCTAssertEqual(GoogleTakeout.kind(of: "Takeout/Gespeichert/Möchte ich hin.csv"), .listCSV)
        XCTAssertEqual(GoogleTakeout.kind(of: "Takeout/Maps/My labeled places/Labeled places.json"), .other)
        XCTAssertEqual(GoogleTakeout.kind(of: "Takeout/Maps (your places)/Reviews.json"), .other)
        XCTAssertEqual(GoogleTakeout.kind(of: "__MACOSX/Takeout/Saved/._Want to go.csv"), .other)
    }

    // MARK: JSON shapes

    func testOlderJSONShape() {
        let json = """
        {"type":"FeatureCollection","features":[{"type":"Feature",
          "geometry":{"type":"Point","coordinates":[-73.9897,40.7195]},
          "properties":{"Title":"Attaboy","Google Maps URL":"http://maps.google.com/?cid=42",
            "Location":{"Business Name":"Attaboy","Address":"134 Eldridge St, New York, NY 10002",
              "Geo Coordinates":{"Latitude":"40.7195","Longitude":"-73.9897"}}}}]}
        """
        let spots = GoogleTakeout.spotsFromSavedPlacesJSON(Data(json.utf8))
        XCTAssertEqual(spots, [SavedSpot(name: "Attaboy", address: "134 Eldridge St, New York, NY 10002",
                                         latitude: 40.7195, longitude: -73.9897,
                                         link: "http://maps.google.com/?cid=42")])
    }

    func testNewerJSONShapeAndGeoCoordinatesFallback() {
        let json = """
        {"type":"FeatureCollection","features":[
          {"type":"Feature","geometry":{"type":"Point","coordinates":[0,0]},
           "properties":{"google_maps_url":"https://www.google.com/maps/place/Lucali/@40.6807,-74.0003,17z",
             "location":{"name":"Lucali","address":"575 Henry St, Brooklyn, NY 11231"}}},
          {"type":"Feature","properties":{"Location":{"Business Name":"Clover Club",
             "Geo Coordinates":{"Latitude":40.6842,"Longitude":-73.9918}}}},
          {"type":"Feature","properties":{}}]}
        """
        let spots = GoogleTakeout.spotsFromSavedPlacesJSON(Data(json.utf8))
        XCTAssertEqual(spots.map(\.name), ["Lucali", "Clover Club"])
        XCTAssertEqual(spots[0].latitude ?? 0, 40.6807, accuracy: 0.0001, "[0, 0] falls back to the link's spot")
        XCTAssertEqual(spots[1].longitude ?? 0, -73.9918, accuracy: 0.0001)
        XCTAssertTrue(GoogleTakeout.spotsFromSavedPlacesJSON(Data("not json".utf8)).isEmpty)
    }

    // MARK: CSV

    func testCSVQuotesCommasNewlinesAndBOM() {
        let text = "\u{FEFF}Title,Note,URL\r\n\"Bemelmans Bar\",\"Piano, then \"\"one more\"\"\nlate\",https://www.google.com/maps/place/Bemelmans+Bar\r\n\r\nx,y,z"
        let rows = GoogleTakeout.csvRows(text)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0], ["Title", "Note", "URL"])
        XCTAssertEqual(rows[1][1], "Piano, then \"one more\"\nlate")
        XCTAssertEqual(rows[2], ["x", "y", "z"])
    }

    func testCSVRowsBecomeSpotsAndBlankRowsAreSkipped() {
        let text = """
        Title,Note,URL,Tags,Comment
        ,,,,
        Le Dive,,https://www.google.com/maps/place/Le+Dive/@40.7146,-73.9910,17z,,
        ,,https://www.google.com/maps/place/Ruby%27s+Cafe/data=!3d40.7210!4d-73.9970,,
        """
        let spots = GoogleTakeout.spotsFromCSV(text, list: "Want to go")
        XCTAssertEqual(spots.map(\.name), ["Le Dive", "Ruby's Cafe"])
        XCTAssertEqual(spots[0].list, "Want to go")
        XCTAssertEqual(spots[1].latitude ?? 0, 40.7210, accuracy: 0.00001)
        XCTAssertTrue(GoogleTakeout.spotsFromCSV("Name,Address\nx,y", list: nil).isEmpty, "not Google's columns")
    }

    // MARK: Matching

    func testNormalizedNames() {
        XCTAssertEqual(MapsImportMatcher.normalizedName("The Ten Bells"), "ten bells")
        XCTAssertEqual(MapsImportMatcher.normalizedName("Joe’s Pizza"), MapsImportMatcher.normalizedName("joes pizza"))
        XCTAssertEqual(MapsImportMatcher.normalizedName("Café Mogador"), "cafe mogador")
        XCTAssertEqual(MapsImportMatcher.normalizedName("Pig & Khao"), "pig and khao")
        XCTAssertEqual(MapsImportMatcher.normalizedName("The"), "the")
    }

    func testNamesAgree() {
        XCTAssertTrue(MapsImportMatcher.namesAgree("Dante", "Dante NYC"))
        XCTAssertTrue(MapsImportMatcher.namesAgree("Katz's Delicatessen", "Katzs Delicatessen"))
        XCTAssertFalse(MapsImportMatcher.namesAgree("Bar", "Bar Pisellino"), "a bare word is too short")
        XCTAssertFalse(MapsImportMatcher.namesAgree("Dante", "Bar Dante"), "the words have to start it")
    }

    func testMatchesNearbyKnownPlaceWithAgreeingName() {
        let spot = SavedSpot(name: "Dante", latitude: 40.7302, longitude: -74.0006)
        let known = [MapsKnownPlace(name: "Dante NYC", latitude: 40.7303, longitude: -74.0007),
                     MapsKnownPlace(name: "Dante", latitude: 40.7600, longitude: -73.9800)] // 4 km away
        XCTAssertEqual(MapsImportMatcher.bestMatch(for: spot, among: known)?.name, "Dante NYC")
    }

    func testExactNameWinsOverANearerPrefix() {
        let spot = SavedSpot(name: "Dante", latitude: 40.7302, longitude: -74.0006)
        let known = [MapsKnownPlace(name: "Dante West Village", latitude: 40.7302, longitude: -74.0006),
                     MapsKnownPlace(name: "Dante", latitude: 40.7310, longitude: -74.0010)]
        XCTAssertEqual(MapsImportMatcher.bestMatch(for: spot, among: known)?.name, "Dante")
    }

    func testWithoutCoordinatesOnlyTheSameNameMatches() {
        let spot = SavedSpot(name: "Employees Only")
        XCTAssertEqual(MapsImportMatcher.bestMatch(for: spot, among: [MapsKnownPlace(name: "employees only")])?.name,
                       "employees only")
        XCTAssertNil(MapsImportMatcher.bestMatch(for: spot, among: [MapsKnownPlace(name: "Employees Only Bar")]))
        XCTAssertNil(MapsImportMatcher.bestMatch(for: spot, among: []))
    }

    /// "Joe's Pizza" with no place could be any of its branches: it waits in Review.
    func testANameInSeveralPlacesIsNoMatchWithoutCoordinates() {
        let spot = SavedSpot(name: "Joe's Pizza")
        let carmine = MapsKnownPlace(name: "Joe's Pizza", latitude: 40.7305, longitude: -74.0021)
        let sameDoor = MapsKnownPlace(name: "Joes Pizza", latitude: 40.7306, longitude: -74.0022)
        let brooklyn = MapsKnownPlace(name: "Joe's Pizza", latitude: 40.7168, longitude: -73.9590)
        XCTAssertNil(MapsImportMatcher.bestMatch(for: spot, among: [carmine, brooklyn]))
        XCTAssertEqual(MapsImportMatcher.bestMatch(for: spot, among: [carmine, sameDoor]), carmine)
        XCTAssertEqual(MapsImportMatcher.bestMatch(for: SavedSpot(name: "Joe's Pizza", latitude: 40.7168, longitude: -73.9591),
                                                   among: [carmine, brooklyn]), brooklyn)
    }

    func testTheMiddleOfYourPlacesIsWhereToLook() throws {
        XCTAssertNil(MapsImportMatcher.middle(of: []))
        // One trip away doesn't move it.
        let m = try XCTUnwrap(MapsImportMatcher.middle(of: [(41.88, -87.63), (41.89, -87.64), (51.5, -0.12)]))
        XCTAssertEqual(m.latitude, 41.89)
        XCTAssertEqual(m.longitude, -87.63)
    }

    func testFarAwayOrDifferentNameIsNoMatch() {
        let spot = SavedSpot(name: "Lucali", latitude: 40.6807, longitude: -74.0003)
        XCTAssertNil(MapsImportMatcher.bestMatch(for: spot, among: [MapsKnownPlace(name: "Lucali", latitude: 25.79, longitude: -80.13)]))
        XCTAssertNil(MapsImportMatcher.bestMatch(for: spot, among: [MapsKnownPlace(name: "Ferdinando's", latitude: 40.6807, longitude: -74.0003)]))
    }

    // MARK: Dedupe and what's already in Want to try

    func testDedupeBySameGooglePlaceAndByNameAndSpot() {
        let a = SavedSpot(name: "Lucali", link: "http://maps.google.com/?cid=55555")
        let b = SavedSpot(name: "Lucali Brooklyn", latitude: 40.68, longitude: -74.0,
                          link: "https://www.google.com/maps/place/Lucali/data=!1s0x0:0xd903", list: "Pizza")
        let c = SavedSpot(name: "Joe's Pizza", latitude: 40.7306, longitude: -74.0022)
        let d = SavedSpot(name: "Joes Pizza", latitude: 40.7307, longitude: -74.0021)
        let e = SavedSpot(name: "Joe's Pizza", latitude: 40.6900, longitude: -73.9500) // another Joe's
        let out = MapsImportMatcher.dedupe([a, b, c, d, e])
        XCTAssertEqual(out.count, 3)
        XCTAssertEqual(out[0].name, "Lucali")
        XCTAssertEqual(out[0].latitude, 40.68, "filled in from the later save")
        XCTAssertEqual(out[0].list, "Pizza")
        XCTAssertEqual(out[2].latitude, 40.6900)
    }

    func testPlanDropsWhatsAlreadyInWantToTry() {
        let spots = [SavedSpot(name: "Dante", latitude: 40.7302, longitude: -74.0006),
                     SavedSpot(name: "The Ten Bells"),
                     SavedSpot(name: "Attaboy", latitude: 40.7195, longitude: -73.9897),
                     SavedSpot(name: "Attaboy", latitude: 40.7195, longitude: -73.9897)]
        let wantToTry = [MapsKnownPlace(name: "Ten Bells"),
                         MapsKnownPlace(name: "Dante NYC", latitude: 40.7302, longitude: -74.0006)]
        let plan = MapsImportMatcher.plan(spots, wantToTry: wantToTry)
        XCTAssertEqual(plan.toMatch.map(\.name), ["Attaboy"])
        XCTAssertEqual(plan.alreadySaved.map(\.name), ["Dante", "The Ten Bells"])
    }

    func testSpotIdIsStable() {
        XCTAssertEqual(SavedSpot(name: "Lucali", link: "http://maps.google.com/?cid=55555").id,
                       SavedSpot(name: "x", link: "https://www.google.com/maps/place/Lucali/data=!1s0x0:0xd903").id)
        XCTAssertEqual(SavedSpot(name: "The Ten Bells").id, SavedSpot(name: "ten bells").id)
    }

    func testSearchQueryAddsTheStreet() {
        XCTAssertEqual(MapsImportMatcher.searchQuery(for: SavedSpot(name: "Dante", address: "79-81 MacDougal St, New York")),
                       "Dante, 79-81 MacDougal St")
        XCTAssertEqual(MapsImportMatcher.searchQuery(for: SavedSpot(name: "Dante")), "Dante")
    }

    // MARK: The card and the copy

    func testCardShowsUntilClosedOrImported() {
        XCTAssertTrue(MapsImportCard.shows(dismissed: false, importDone: false))
        XCTAssertFalse(MapsImportCard.shows(dismissed: true, importDone: false))
        XCTAssertFalse(MapsImportCard.shows(dismissed: false, importDone: true))
    }

    func testCopyFromTheMockup() {
        XCTAssertEqual(MapsImportCopy.cardTitle, "Bring your saved spots")
        XCTAssertEqual(MapsImportCopy.cardText, "Move your Google Maps saves into Want to try. It only takes a few minutes.")
        XCTAssertEqual(MapsImportCopy.cardAction, "Import from Google Maps")
        XCTAssertEqual(MapsImportCopy.sheetTitle, "Bring your Google Maps saves")
        XCTAssertEqual(MapsImportCopy.steps.map(\.title), ["Open Google Takeout", "Export once", "Choose the download here"])
        XCTAssertEqual(GoogleTakeout.takeoutURL.host, "takeout.google.com")
    }

    func testResultCopy() {
        XCTAssertEqual(MapsImportCopy.resultTitle(added: 12), "12 spots added")
        XCTAssertEqual(MapsImportCopy.resultTitle(added: 1), "1 spot added")
        XCTAssertEqual(MapsImportCopy.resultDetail(added: 12, unmatched: 3),
                       "They're in Want to try. 3 had no match, so they're waiting in Review.")
        XCTAssertEqual(MapsImportCopy.resultDetail(added: 1, unmatched: 1),
                       "It's in Want to try. 1 had no match, so it's waiting in Review.")
        XCTAssertEqual(MapsImportCopy.resultDetail(added: 4, unmatched: 0), "They're in Want to try.")
        XCTAssertEqual(MapsImportCopy.resultDetail(added: 0, unmatched: 0), "Everything in it is already in Want to try.")
        XCTAssertEqual(MapsImportCopy.reviewAction(3), "Review 3")
    }
}
