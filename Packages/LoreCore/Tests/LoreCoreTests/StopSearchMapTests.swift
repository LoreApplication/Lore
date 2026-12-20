import XCTest
@testable import LoreCore

/// Stop search's map: three places called "Dante" told apart by numbered pins, addresses and
/// distances (`StopSearchMapModel`).
final class StopSearchMapTests: XCTestCase {
    private let us = Locale(identifier: "en_US")
    private let de = Locale(identifier: "de_DE")

    /// MeasurementFormatter may put a no-break space between the number and the unit.
    private func plain(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
    }

    private let macDougal = StopSearchMapModel.Spot(name: "Dante", street: "79 MacDougal St",
                                                    neighborhood: "Greenwich Village", area: "New York, NY",
                                                    latitude: 40.7302, longitude: -74.0005)
    private let westVillage = StopSearchMapModel.Spot(name: "Dante", street: "551 Hudson St",
                                                      neighborhood: "West Village", area: "New York, NY",
                                                      latitude: 40.7360, longitude: -74.0060)
    private let noSpot = StopSearchMapModel.Spot(name: "Dante", street: "Somewhere", area: "New York, NY")
    private let brooklyn = StopSearchMapModel.Spot(name: "Dante", street: "10 Bedford Ave",
                                                   neighborhood: "Williamsburg", area: "Brooklyn, NY",
                                                   latitude: 40.7220, longitude: -73.9570)

    // MARK: Numbers

    func testNumbersCountOnlyRowsWithAPin() {
        let model = StopSearchMapModel(spots: [macDougal, noSpot, westVillage, brooklyn])
        XCTAssertEqual(model.numbers, [1, nil, 2, 3])
        XCTAssertEqual(model.pins.map(\.index), [0, 2, 3])
        XCTAssertEqual(model.pins.map(\.number), [1, 2, 3])
        XCTAssertEqual(model.number(at: 2), 2)
        XCTAssertNil(model.number(at: 1))
        XCTAssertNil(model.number(at: 9))
    }

    func testZeroZeroIsNotAPin() {
        let zero = StopSearchMapModel.Spot(name: "X", latitude: 0, longitude: 0)
        XCTAssertFalse(zero.isPinned)
        XCTAssertEqual(StopSearchMapModel(spots: [zero]).numbers, [nil])
    }

    // MARK: Pin and row selection

    func testTappingAPinSelectsItsRow() {
        var model = StopSearchMapModel(spots: [macDougal, westVillage, brooklyn])
        XCTAssertNil(model.selected)
        model.tapPin(1)
        XCTAssertEqual(model.selected, 1)
        XCTAssertTrue(model.isHighlighted(1))
        XCTAssertFalse(model.isHighlighted(0))
        XCTAssertEqual(model.selectedSpot?.street, "551 Hudson St")
        model.tapPin(2)
        XCTAssertEqual(model.selected, 2, "another pin moves the pick")
        model.tapPin(2)
        XCTAssertNil(model.selected, "the picked pin again puts it down")
    }

    func testARowWithNoPinCantBeSelected() {
        var model = StopSearchMapModel(spots: [noSpot, macDougal])
        model.tapPin(0)
        XCTAssertNil(model.selected)
        model.tapPin(7)
        XCTAssertNil(model.selected)
    }

    func testNewResultsClearThePick() {
        var model = StopSearchMapModel(spots: [macDougal, westVillage], selected: 1)
        XCTAssertEqual(model.selected, 1)
        model.update([macDougal, westVillage])
        XCTAssertEqual(model.selected, 1, "the same results keep the pick")
        model.update([brooklyn])
        XCTAssertNil(model.selected)
        model.tapPin(0)
        model.clearSelection()
        XCTAssertNil(model.selected)
    }

    // MARK: The row's second line

    func testDetailLineHasStreetNeighbourhoodAndDistance() {
        // About 300 m from 79 MacDougal St.
        let line = StopSearchMapModel.detailLine(macDougal, userLatitude: 40.7330, userLongitude: -74.0005, locale: us)
        XCTAssertEqual(plain(line), "79 MacDougal St · Greenwich Village · 0.2 mi")
    }

    func testDetailLineWithoutLocationHasNoDistance() {
        XCTAssertEqual(StopSearchMapModel.detailLine(macDougal, locale: us), "79 MacDougal St · Greenwich Village")
    }

    func testDetailLineFallsBackToTheCity() {
        let spot = StopSearchMapModel.Spot(name: "Dante", street: "79 MacDougal St", area: "New York, NY")
        XCTAssertEqual(StopSearchMapModel.detailLine(spot, locale: us), "79 MacDougal St · New York, NY")
    }

    func testDetailLineDropsMissingParts() {
        XCTAssertEqual(StopSearchMapModel.detailLine(.init(name: "Dante"), locale: us), "")
        XCTAssertEqual(StopSearchMapModel.detailLine(.init(name: "Dante", neighborhood: "SoHo"), locale: us), "SoHo")
        XCTAssertEqual(StopSearchMapModel.detailLine(.init(name: "Dante", street: "  ", area: "Paris"), locale: us),
                       "Paris")
        // A place with no map spot gets no distance even when we know where you are.
        XCTAssertEqual(StopSearchMapModel.detailLine(noSpot, userLatitude: 40.73, userLongitude: -74.0, locale: us),
                       "Somewhere · New York, NY")
    }

    func testDetailLineDoesNotRepeatAPart() {
        let spot = StopSearchMapModel.Spot(name: "Dante", street: "SoHo", neighborhood: "SoHo")
        XCTAssertEqual(StopSearchMapModel.detailLine(spot, locale: us), "SoHo")
    }

    // MARK: Distance

    func testMilesAndFeetInTheUS() {
        XCTAssertTrue(StopSearchMapModel.usesMiles(us))
        XCTAssertEqual(plain(StopSearchMapModel.distanceText(meters: 120, locale: us)), "400 ft")
        XCTAssertEqual(plain(StopSearchMapModel.distanceText(meters: 5, locale: us)), "50 ft")
        XCTAssertEqual(plain(StopSearchMapModel.distanceText(meters: 1609.344 * 2.34, locale: us)), "2.3 mi")
        XCTAssertEqual(plain(StopSearchMapModel.distanceText(meters: 1609.344 * 14.6, locale: us)), "15 mi")
    }

    func testKilometresAndMetresElsewhere() {
        XCTAssertFalse(StopSearchMapModel.usesMiles(de))
        XCTAssertEqual(plain(StopSearchMapModel.distanceText(meters: 347, locale: de)), "350 m")
        XCTAssertEqual(plain(StopSearchMapModel.distanceText(meters: 1240, locale: de)), "1,2 km")
        XCTAssertEqual(plain(StopSearchMapModel.distanceText(meters: 23_400, locale: de)), "23 km")
    }

    func testDistanceMeters() {
        // One degree of latitude is about 111 km.
        let d = StopSearchMapModel.distanceMeters(fromLatitude: 40, longitude: -74, toLatitude: 41, longitude: -74)
        XCTAssertEqual(d, 111_195, accuracy: 100)
    }

    // MARK: VoiceOver and the callout

    func testAccessibilityLabelReadsNumberNameAndDetail() {
        XCTAssertEqual(StopSearchMapModel.accessibilityLabel(number: 2, name: "Dante",
                                                             detail: "79 MacDougal St · Greenwich Village · 0.2 mi"),
                       "2, Dante, 79 MacDougal St, Greenwich Village, 0.2 mi")
        XCTAssertEqual(StopSearchMapModel.accessibilityLabel(number: nil, name: "Dante", detail: ""), "Dante")
    }

    func testCalloutLine() {
        XCTAssertEqual(StopSearchMapModel.calloutLine(macDougal), "Dante · 79 MacDougal St")
        XCTAssertEqual(StopSearchMapModel.calloutLine(.init(name: "Dante", neighborhood: "SoHo")), "Dante · SoHo")
        XCTAssertEqual(StopSearchMapModel.calloutLine(.init(name: "Dante")), "Dante")
    }

    // MARK: When the map shows

    func testMapHidesAtAccessibilitySizesAndWithVoiceOver() {
        let model = StopSearchMapModel(spots: [macDougal])
        XCTAssertTrue(model.showsMap(accessibilitySize: false, voiceOver: false))
        XCTAssertFalse(model.showsMap(accessibilitySize: true, voiceOver: false))
        XCTAssertFalse(model.showsMap(accessibilitySize: false, voiceOver: true))
        XCTAssertFalse(StopSearchMapModel(spots: [noSpot]).showsMap(accessibilitySize: false, voiceOver: false),
                       "no pins, no map")
    }

    // MARK: Framing

    func testRegionFitsThePinsAndYouWhenNear() throws {
        let model = StopSearchMapModel(spots: [macDougal, westVillage])
        XCTAssertNil(StopSearchMapModel(spots: [noSpot]).region())
        let pinsOnly = try XCTUnwrap(model.region())
        // You, a little south of both: the frame stretches down to you.
        let withYou = try XCTUnwrap(model.region(userLatitude: 40.7200, userLongitude: -74.0030))
        XCTAssertLessThan(withYou.centerLatitude, pinsOnly.centerLatitude)
        XCTAssertGreaterThan(withYou.latitudeDelta, pinsOnly.latitudeDelta)
        // You, in Los Angeles: the frame stays on the pins.
        let far = try XCTUnwrap(model.region(userLatitude: 34.05, userLongitude: -118.24))
        XCTAssertEqual(far, pinsOnly)
    }

    /// #335 audit, 37: the picked pin's callout, at the top of the map, covered a pin.
    func testRegionKeepsRoomAtTheTopForTheCallout() throws {
        let model = StopSearchMapModel(spots: [macDougal, westVillage, brooklyn])
        let plainRegion = try XCTUnwrap(model.region())
        let inset = StopSearchMapModel.calloutInset
        let roomy = try XCTUnwrap(model.region(topInset: inset))
        let top = roomy.centerLatitude + roomy.latitudeDelta / 2
        for pin in model.pins {
            let fromTop = (top - pin.latitude) / roomy.latitudeDelta
            XCTAssertGreaterThan(fromTop, inset, "pin \(pin.number) is under the callout")
            XCTAssertLessThan(fromTop, 1)
        }
        XCTAssertEqual(roomy.centerLatitude - roomy.latitudeDelta / 2,
                       plainRegion.centerLatitude - plainRegion.latitudeDelta / 2, accuracy: 0.000001,
                       "the bottom edge doesn't move")
        XCTAssertEqual(roomy.longitudeDelta, plainRegion.longitudeDelta)
        XCTAssertNil(StopSearchMapModel(spots: [noSpot]).region(topInset: inset))
    }

    /// #335 audit, 107: at large text the address broke as "551 / Hudson St ·".
    func testWrappingLineKeepsNumbersAndDotsTogether() {
        let parts = StopSearchMapModel.detailParts(macDougal, locale: us)
        XCTAssertEqual(parts, ["79 MacDougal St", "Greenwich Village"])
        XCTAssertEqual(StopSearchMapModel.wrappingLine(parts), "79\u{00A0}MacDougal St\u{00A0}· Greenwich Village")
        XCTAssertEqual(StopSearchMapModel.unsplit("0.2 mi"), "0.2\u{00A0}mi")
        XCTAssertEqual(StopSearchMapModel.unsplit("SoHo"), "SoHo")
        XCTAssertEqual(StopSearchMapModel.wrappingLine([]), "")
    }
}
