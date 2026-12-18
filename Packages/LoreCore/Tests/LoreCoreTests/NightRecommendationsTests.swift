import Foundation
import XCTest
import LoreCore

/// The bundled New York recommendations (Resources/nyc-recommendations.json) and the catalog's
/// filters. Offline: reads the file shipped in the package, never the network or Supabase.
final class NightRecommendationsTests: XCTestCase {

    private let catalog = NightRecommendationCatalog.newYork

    // MARK: - The bundled file

    func testBundledFileLoadsWithAHealthyCount() {
        XCTAssertEqual(catalog.city, "New York")
        XCTAssertGreaterThanOrEqual(catalog.all.count, 90)
        XCTAssertLessThanOrEqual(catalog.all.count, 120)
    }

    func testIdsAreUniqueSlugs() {
        let ids = catalog.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "duplicate ids")
        let slug = try! NSRegularExpression(pattern: "^[a-z0-9]+(-[a-z0-9]+)*$")
        for id in ids {
            let range = NSRange(id.startIndex..., in: id)
            XCTAssertNotNil(slug.firstMatch(in: id, range: range), "not a slug: \(id)")
        }
    }

    func testEveryFieldIsFilledAndBlurbsAreShort() {
        for rec in catalog.all {
            XCTAssertFalse(rec.name.isEmpty, rec.id)
            XCTAssertFalse(rec.neighborhood.isEmpty, rec.id)
            XCTAssertFalse(rec.address.isEmpty, rec.id)
            XCTAssertFalse(rec.collections.isEmpty, "\(rec.id) is on no shelf")
            XCTAssertEqual(Set(rec.collections).count, rec.collections.count, "\(rec.id) repeats a collection")
            XCTAssertFalse(rec.blurb.isEmpty, rec.id)
            XCTAssertLessThanOrEqual(rec.blurb.count, NightRecommendation.blurbLimit, "\(rec.id): \(rec.blurb)")
            XCTAssertFalse(rec.blurb.contains("\n"), rec.id)
        }
    }

    func testCoversEveryLaunchNeighborhood() {
        let required = ["West Village", "Greenwich Village", "East Village", "Lower East Side", "SoHo",
                        "Chelsea", "Flatiron", "FiDi", "Williamsburg", "Greenpoint", "Bushwick"]
        for hood in required {
            XCTAssertGreaterThanOrEqual(catalog.inNeighborhood(hood).count, 5, "too few in \(hood)")
        }
        XCTAssertEqual(Set(catalog.neighborhoods), Set(required), "unexpected neighborhood spelling")
    }

    func testEveryCollectionAndCategoryHasVenues() {
        XCTAssertEqual(catalog.nonEmptyCollections, NightRecommendation.Collection.allCases)
        for category in NightRecommendation.Category.allCases {
            XCTAssertFalse(catalog.inCategory(category).isEmpty, "no \(category)")
        }
    }

    func testIncludesTheAnchorBars() {
        let names = Set(catalog.all.map(\.name))
        for name in ["Dante", "Bar Pisellino", "Employees Only", "Attaboy", "Little Branch",
                     "Double Chicken Please", "The Up & Up", "Overstory", "Westlight"] {
            XCTAssertTrue(names.contains(name), "missing \(name)")
        }
    }

    /// No imagery or links ride along: the app fetches pictures at runtime.
    func testFileHasOnlyTheAgreedKeysAndNoImagery() throws {
        let url = try XCTUnwrap(NightRecommendationCatalog.newYorkResourceURL)
        let data = try Data(contentsOf: url)
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(root.keys), ["version", "city", "recommendations"])
        let rows = try XCTUnwrap(root["recommendations"] as? [[String: Any]])
        let allowed: Set<String> = ["id", "name", "neighbourhood", "address", "category", "collections", "blurb"]
        for row in rows {
            XCTAssertEqual(Set(row.keys), allowed, "\(row["id"] ?? "?") has other keys")
        }
        let text = try XCTUnwrap(String(data: data, encoding: .utf8)).lowercased()
        for banned in ["http", ".jpg", ".jpeg", ".png", ".webp", "logo", "priya", "tacos and a long walk"] {
            XCTAssertFalse(text.contains(banned), "file contains \(banned)")
        }
    }

    func testBlurbsMakeNoClaimsAboutCrowdsOrPeople() {
        // Honest by construction: a curated list can't know who is out tonight.
        let banned = ["everyone", "packed tonight", "right now", "people are", "your friends"]
        for rec in catalog.all {
            let blurb = rec.blurb.lowercased()
            for phrase in banned {
                XCTAssertFalse(blurb.contains(phrase), "\(rec.id): \(rec.blurb)")
            }
        }
    }

    // MARK: - Decoding and filters (fixture, independent of the bundled list)

    private let fixtureJSON = """
    {"version": 1, "city": "Testville", "recommendations": [
      {"id": "a", "name": "Bar A", "neighbourhood": "SoHo", "address": "1 Main St",
       "category": "cocktailBar", "collections": ["dateNight", "lateNight"], "blurb": "One"},
      {"id": "b", "name": "Café B", "neighbourhood": "Café Row", "address": "2 Main St",
       "category": "restaurant", "collections": ["cheapAndCheerful"], "blurb": "Two"},
      {"id": "c", "name": "Roof C", "neighbourhood": "SoHo", "address": "3 Main St",
       "category": "rooftop", "collections": ["rooftops", "dateNight"], "blurb": "Three"}
    ]}
    """

    private func fixture() throws -> NightRecommendationCatalog {
        try NightRecommendationCatalog.decode(Data(fixtureJSON.utf8))
    }

    func testDecodeMapsNeighbourhoodKey() throws {
        let cat = try fixture()
        XCTAssertEqual(cat.city, "Testville")
        XCTAssertEqual(cat.all.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(cat.all[0].neighborhood, "SoHo")
        XCTAssertEqual(cat.all[0].collections, [.dateNight, .lateNight])
    }

    func testFilterByCollectionKeepsFileOrder() throws {
        let cat = try fixture()
        XCTAssertEqual(cat.inCollection(.dateNight).map(\.id), ["a", "c"])
        XCTAssertEqual(cat.inCollection(.rooftops).map(\.id), ["c"])
        XCTAssertTrue(cat.inCollection(.classicNYC).isEmpty)
        XCTAssertEqual(cat.nonEmptyCollections, [.dateNight, .cheapAndCheerful, .lateNight, .rooftops])
    }

    func testFilterByNeighborhoodIgnoresCaseAndAccents() throws {
        let cat = try fixture()
        XCTAssertEqual(cat.inNeighborhood("soho").map(\.id), ["a", "c"])
        XCTAssertEqual(cat.inNeighborhood(" cafe row ").map(\.id), ["b"])
        XCTAssertTrue(cat.inNeighborhood("Bushwick").isEmpty)
        XCTAssertEqual(cat.neighborhoods, ["SoHo", "Café Row"])
    }

    func testFilterByCategoryAndLookupById() throws {
        let cat = try fixture()
        XCTAssertEqual(cat.inCategory(.restaurant).map(\.id), ["b"])
        XCTAssertTrue(cat.inCategory(.club).isEmpty)
        XCTAssertEqual(cat.recommendation(id: "c")?.name, "Roof C")
        XCTAssertNil(cat.recommendation(id: "zzz"))
    }

    func testUnknownCategoryFailsToDecode() {
        let bad = fixtureJSON.replacingOccurrences(of: "\"rooftop\"", with: "\"karaoke\"")
        XCTAssertThrowsError(try NightRecommendationCatalog.decode(Data(bad.utf8)))
    }

    func testRoundTripUsesNeighbourhoodKey() throws {
        let rec = NightRecommendation(id: "x", name: "X", neighborhood: "Chelsea", address: "9 Ave",
                                      category: .pub, collections: [.classicNYC], blurb: "b")
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(rec), encoding: .utf8))
        XCTAssertTrue(json.contains("\"neighbourhood\""))
        XCTAssertEqual(try JSONDecoder().decode(NightRecommendation.self, from: Data(json.utf8)), rec)
    }

    // MARK: - Map lookup and presentation

    func testMapSearchQueryPinsNameStreetAndCity() {
        let rec = catalog.recommendation(id: "diner")
        XCTAssertEqual(rec?.mapSearchQuery(), "Diner, 85 Broadway, New York, NY")
        XCTAssertEqual(rec?.mapSearchQuery(city: ""), "Diner, 85 Broadway")
    }

    func testEveryCategoryHasADistinctSymbolAndLabel() {
        let cases = NightRecommendation.Category.allCases
        XCTAssertEqual(Set(cases.map(\.symbolName)).count, cases.count)
        XCTAssertEqual(Set(cases.map(\.label)).count, cases.count)
        XCTAssertEqual(NightRecommendation.Category.wineBar.symbolName, "wineglass")
        XCTAssertEqual(NightRecommendation.Category.restaurant.symbolName, "fork.knife")
    }

    func testCollectionTitlesAreDistinctAndMakeNoLiveClaim() {
        let titles = NightRecommendation.Collection.allCases.map(\.title)
        XCTAssertEqual(Set(titles).count, titles.count)
        XCTAssertFalse(NightRecommendation.Collection.popularTonight.title.lowercased().contains("tonight"))
    }
}
