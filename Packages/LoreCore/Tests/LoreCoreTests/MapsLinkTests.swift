import Foundation
import XCTest
@testable import LoreCore

/// One place shared from Apple Maps or Google Maps: reading its link, a pasted share text, and
/// Lore's own lore://save link.
final class MapsLinkTests: XCTestCase {

    private func parse(_ s: String) -> SharedMapsPlace? { MapsLink.parse(URL(string: s)!) }

    // MARK: Apple Maps

    func testAppleMapsShareLink() throws {
        let place = try XCTUnwrap(parse("https://maps.apple.com/?address=79-81%20MacDougal%20St,%20New%20York,%20NY%2010012&auid=123&ll=40.7302,-74.0006&lsp=9902&q=Dante"))
        XCTAssertEqual(place.source, .apple)
        XCTAssertEqual(place.name, "Dante")
        XCTAssertEqual(place.address, "79-81 MacDougal St, New York, NY 10012")
        XCTAssertEqual(place.latitude ?? 0, 40.7302, accuracy: 0.00001)
        XCTAssertEqual(place.longitude ?? 0, -74.0006, accuracy: 0.00001)
        XCTAssertFalse(place.needsResolving)
    }

    func testAppleMapsNewerPlaceLink() throws {
        let place = try XCTUnwrap(parse("https://maps.apple.com/place?place-id=I6F&address=52+Grove+St&coordinate=40.7329,-74.0031&name=Bar+Pisellino"))
        XCTAssertEqual(place.name, "Bar Pisellino")
        XCTAssertEqual(place.address, "52 Grove St")
        XCTAssertEqual(place.latitude ?? 0, 40.7329, accuracy: 0.00001)
    }

    func testAppleMapsQueryWithAddressAndCoordinatesOnly() throws {
        let named = try XCTUnwrap(parse("https://maps.apple.com/?q=Attaboy,%20134%20Eldridge%20St"))
        XCTAssertEqual(named.name, "Attaboy")
        XCTAssertEqual(named.address, "134 Eldridge St")
        let pin = try XCTUnwrap(parse("https://maps.apple.com/?q=40.7195,-73.9897"))
        XCTAssertNil(pin.name)
        XCTAssertEqual(pin.latitude ?? 0, 40.7195, accuracy: 0.00001)
        XCTAssertNil(parse("https://maps.apple.com/"), "nothing to save")
    }

    // MARK: Google Maps

    func testGooglePlaceLinkPrefersThePlacesOwnSpot() throws {
        let place = try XCTUnwrap(parse("https://www.google.com/maps/place/Katz%27s+Delicatessen/@40.7222,-73.9876,17z/data=!3m1!4b1!4m6!3m5!1s0x0:0x1!8m2!3d40.7223!4d-73.9874"))
        XCTAssertEqual(place.source, .google)
        XCTAssertEqual(place.name, "Katz's Delicatessen")
        XCTAssertEqual(place.latitude ?? 0, 40.7223, accuracy: 0.00001)
        XCTAssertEqual(place.longitude ?? 0, -73.9874, accuracy: 0.00001)
    }

    func testGooglePlaceNameWithAddressAndMapCentreOnly() throws {
        let place = try XCTUnwrap(parse("https://www.google.com/maps/place/Lucali,+575+Henry+St,+Brooklyn,+NY+11231/@40.6807,-74.0003,17z"))
        XCTAssertEqual(place.name, "Lucali")
        XCTAssertEqual(place.address, "575 Henry St, Brooklyn, NY 11231")
        XCTAssertEqual(place.latitude ?? 0, 40.6807, accuracy: 0.00001)
    }

    func testGoogleSearchAndQueryLinks() throws {
        XCTAssertEqual(parse("https://www.google.com/maps/search/?api=1&query=Employees%20Only")?.name, "Employees Only")
        XCTAssertEqual(parse("https://maps.google.com/?q=Le+Dive")?.name, "Le Dive")
        XCTAssertEqual(parse("https://www.google.co.uk/maps/place/Dishoom")?.name, "Dishoom")
        XCTAssertEqual(parse("https://www.google.com/maps?q=Clover+Club")?.name, "Clover Club")
        // A cid alone names nothing but is still a Google place (Saved Places.json uses these).
        let cid = try XCTUnwrap(parse("http://maps.google.com/?cid=55555"))
        XCTAssertNil(cid.name)
        XCTAssertNil(parse("https://www.google.com/search?q=Dante"), "a web search isn't a Maps link")
        XCTAssertNil(parse("https://example.com/maps/place/Dante"))
    }

    func testShortLinksNeedResolving() throws {
        let short = try XCTUnwrap(parse("https://maps.app.goo.gl/AbCdEf123"))
        XCTAssertTrue(short.needsResolving)
        XCTAssertEqual(short.source, .google)
        XCTAssertNil(short.name)
        XCTAssertTrue(MapsLink.isShortLink(URL(string: "https://goo.gl/maps/xyz")!))
        XCTAssertFalse(MapsLink.isShortLink(URL(string: "https://goo.gl/other")!))
        XCTAssertTrue(try XCTUnwrap(parse("https://maps.apple/p/AbC.dEf")).needsResolving)
    }

    func testGooglePlaceIdFromCidAndFeatureId() {
        XCTAssertEqual(MapsLink.googlePlaceId("http://maps.google.com/?cid=55555"), "55555")
        XCTAssertEqual(MapsLink.googlePlaceId("https://www.google.com/maps/place/Lucali/data=!4m2!3m1!1s0x0:0xd903"), "55555")
        XCTAssertNil(MapsLink.googlePlaceId("https://www.google.com/maps/place/Lucali"))
        XCTAssertNil(MapsLink.googlePlaceId(nil))
    }

    // MARK: Pasted text and lore://save

    func testGoogleShareTextUsesTheFirstLineAsTheName() throws {
        let text = "Dante\n79-81 MacDougal St, New York, NY 10012\nhttps://maps.app.goo.gl/AbCdEf123"
        let place = try XCTUnwrap(MapsLink.find(inText: text))
        XCTAssertEqual(place.name, "Dante")
        XCTAssertTrue(place.needsResolving)
        XCTAssertNil(MapsLink.find(inText: "see you at 9"))
        XCTAssertEqual(MapsLink.find(inText: "  https://maps.apple.com/?q=Dante&ll=40.73,-74.0  ")?.name, "Dante")
    }

    func testLoreSaveLinkRoundTrip() throws {
        let maps = URL(string: "https://maps.apple.com/?q=Dante&ll=40.7302,-74.0006")!
        let save = try XCTUnwrap(MapsLink.saveLink(for: maps))
        XCTAssertEqual(save.scheme, "lore")
        XCTAssertEqual(save.host, "save")
        let place = try XCTUnwrap(MapsLink.incoming(save))
        XCTAssertEqual(place.name, "Dante")
        XCTAssertEqual(place.latitude ?? 0, 40.7302, accuracy: 0.00001)
    }

    func testLoreSaveWithNameAndCoordinate() throws {
        let place = try XCTUnwrap(MapsLink.incoming(URL(string: "lore://save?name=Bar%20Pisellino&ll=40.7329,-74.0031")!))
        XCTAssertEqual(place.displayName, "Bar Pisellino")
        XCTAssertEqual(place.longitude ?? 0, -74.0031, accuracy: 0.00001)
        XCTAssertNil(MapsLink.incoming(URL(string: "lore://save")!), "nothing to save")
        XCTAssertNil(MapsLink.incoming(URL(string: "lore://invite/ABC123")!), "an invite isn't a save")
        XCTAssertEqual(MapsLink.incoming(URL(string: "lore://save?url=https%3A%2F%2Fmaps.app.goo.gl%2FAbC&name=Dante")!)?.name,
                       "Dante", "a short link keeps the name it came with")
    }

    // MARK: What the share extension is handed

    func testSharedAppleMapsURL() throws {
        let maps = URL(string: "https://maps.apple.com/place?address=52+Grove+St&coordinate=40.7329,-74.0031&name=Bar+Pisellino")!
        let save = try XCTUnwrap(MapsLink.saveLink(sharedURLs: [maps], texts: []))
        XCTAssertEqual(save.scheme, "lore")
        let place = try XCTUnwrap(MapsLink.incoming(save))
        XCTAssertEqual(place.name, "Bar Pisellino")
        XCTAssertEqual(place.address, "52 Grove St")
    }

    func testSaveLinkKeepsPlusAndPercentInTheMapsLink() throws {
        let maps = URL(string: "https://www.google.com/maps/place/Katz%27s+Delicatessen/@40.7222,-73.9876,17z")!
        let save = try XCTUnwrap(MapsLink.saveLink(for: maps))
        XCTAssertFalse(save.absoluteString.contains("+"))
        let place = try XCTUnwrap(MapsLink.incoming(save))
        XCTAssertEqual(place.link, maps.absoluteString)
        XCTAssertEqual(place.name, "Katz's Delicatessen")
    }

    func testSharedGoogleTextSendsTheNameWithAShortLink() throws {
        let text = "Dante + Friends\n79-81 MacDougal St\nhttps://maps.app.goo.gl/AbCdEf123"
        let save = try XCTUnwrap(MapsLink.saveLink(sharedURLs: [], texts: [text]))
        let place = try XCTUnwrap(MapsLink.incoming(save))
        XCTAssertEqual(place.name, "Dante + Friends")
        XCTAssertEqual(place.link, "https://maps.app.goo.gl/AbCdEf123")
        XCTAssertTrue(place.needsResolving)
    }

    func testSharedURLTakesItsNameFromTheTextBesideIt() throws {
        let short = URL(string: "https://maps.apple/p/AbC.dEf")!
        let save = try XCTUnwrap(MapsLink.saveLink(sharedURLs: [URL(string: "https://example.com")!, short],
                                                   texts: ["Attaboy"]))
        let place = try XCTUnwrap(MapsLink.incoming(save))
        XCTAssertEqual(place.name, "Attaboy")
        XCTAssertEqual(place.link, short.absoluteString)
    }

    func testSharedThingsThatAreNotMapsLinks() {
        XCTAssertNil(MapsLink.saveLink(sharedURLs: [], texts: []))
        XCTAssertNil(MapsLink.saveLink(sharedURLs: [URL(string: "https://example.com/bar")!], texts: ["see you at 9"]))
        XCTAssertNil(MapsLink.saveLink(sharedURLs: [URL(string: "lore://invite/ABC123")!], texts: []))
    }

    func testAPlusOrASlashInAGooglePlaceNameStays() throws {
        func name(_ path: String) throws -> String? {
            MapsLink.parse(try XCTUnwrap(URL(string: "https://www.google.com/maps/place/\(path)/@40.7222,-73.9876,17z")))?.name
        }
        XCTAssertEqual(try name("Dante+%2B+Friends"), "Dante + Friends")
        XCTAssertEqual(try name("Bar+1%2F2"), "Bar 1/2")
        XCTAssertEqual(try name("Agave+100%25"), "Agave 100%")
        XCTAssertEqual(try name("Caf%C3%A9+Mogador"), "Café Mogador")
    }

    func testTheFirstOfARepeatedQueryNameCountsHoweverItIsEncoded() throws {
        let url = try XCTUnwrap(URL(string: "lore://save?name=Dante&n%61me=Other&ll=40.73,-74.0"))
        XCTAssertEqual(MapsLink.incoming(url)?.name, "Dante")
    }

    func testAShareWithSeveralMapsLinksUsesTheOneThatNamesThePlace() throws {
        let short = URL(string: "https://maps.app.goo.gl/AbC")!
        let full = URL(string: "https://maps.apple.com/place?name=Attaboy&coordinate=40.72,-73.99")!
        let save = try XCTUnwrap(MapsLink.saveLink(sharedURLs: [short, full], texts: []))
        XCTAssertEqual(MapsLink.incoming(save)?.name, "Attaboy")
        let only = try XCTUnwrap(MapsLink.saveLink(sharedURLs: [short], texts: []))
        XCTAssertEqual(MapsLink.incoming(only)?.link, short.absoluteString)
    }

    func testALinkTypedWithoutHttpsIsNotThePlacesName() throws {
        let save = try XCTUnwrap(MapsLink.saveLink(sharedURLs: [], texts: ["maps.app.goo.gl/AbC\nAttaboy"]))
        XCTAssertEqual(MapsLink.incoming(save)?.name, "Attaboy")
        let bare = try XCTUnwrap(MapsLink.saveLink(sharedURLs: [], texts: ["maps.app.goo.gl/AbC"]))
        XCTAssertNil(MapsLink.incoming(bare)?.name)
    }

    func testCoordinatePairRules() {
        XCTAssertNotNil(MapsLink.coordinatePair("40.7,-74.0,17z"))
        XCTAssertNil(MapsLink.coordinatePair("0,0"))
        XCTAssertNil(MapsLink.coordinatePair("100,20"))
        XCTAssertNil(MapsLink.coordinatePair("Dante"))
        XCTAssertNil(MapsLink.coordinatePair("1, 2, Main St"))
    }
}
