import XCTest
@testable import LoreCore

/// What three real nights of photos got wrong, as rules: one photo is a stop, the one from the
/// cab isn't; a hotel or a landmark is somewhere to go, an office filed as a restaurant isn't;
/// a clip counts like a photo; the morning after continues the night and no daytime photo
/// vanishes without a reason; and an unsure stop offers its top three places.
/// Made-up places around one corner of New York.
final class DeepvisionRealNightTests: XCTestCase {
    private typealias Spot = (lat: Double, lon: Double)
    private let newYork = TimeZone(identifier: "America/New_York")!
    private var calendar: Calendar { storedDayCalendar(timeZone: newYork) }
    private let door: Spot = (40.7331, -74.0040)

    private func east(_ meters: Double, north: Double = 0) -> Spot {
        (door.lat + north / 111_320, door.lon + meters / (111_320 * cos(door.lat * .pi / 180)))
    }
    /// New York time in December 2026.
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    private var now: Date { at(13, 12) }
    private func photo(_ id: String, _ date: Date, _ p: Spot, accuracy: Double? = 10, speed: Double? = nil,
                       isVideo: Bool = false) -> ImportPhoto {
        ImportPhoto(id: id, takenAt: date, latitude: p.lat, longitude: p.lon, accuracy: accuracy, speed: speed,
                    isVideo: isVideo)
    }
    private func place(_ name: String, _ category: LoreCore.Category, _ p: Spot, subtype: String? = nil) -> ImportPlace {
        ImportPlace(name: name, category: category, subtype: subtype, latitude: p.lat, longitude: p.lon)
    }
    private func suggest(_ photos: [ImportPhoto]) -> [SuggestedNight] {
        suggestNights(photos: photos, events: [], excludedDates: [], now: now, timeZone: newYork)
    }
    private func outcome(_ id: String, in outcomes: [PhotoOutcome]) -> PhotoOutcome? {
        outcomes.first { $0.photoId == id }
    }
    private func fix(accuracy: Double = 20) -> StopFix {
        StopFix(latitude: door.lat, longitude: door.lon, accuracy: accuracy)
    }

    // A night with one photo at each of three places, a kilometer or more apart.
    private var threePlaces: [ImportPhoto] {
        [photo("second", at(5, 22, 31), east(1500)), photo("first", at(5, 20, 6), door),
         photo("third", at(5, 23, 33), east(1500, north: 1200))]
    }

    // MARK: One photo is a stop

    func testOnePhotoIsAStop() {
        XCTAssertEqual(NightImportConfig.standard.minPhotosPerStop, 1)
        let found = photoStopsAndOutcomes([photo("a", at(5, 20), door)])
        XCTAssertEqual(found.stops.map(\.photoIds), [["a"]])
        XCTAssertEqual(found.stops.first?.arrivedAt, at(5, 20))
        XCTAssertEqual(found.outcomes.map(\.fate), [.stop])
        XCTAssertEqual(found.outcomes.first?.stopId, found.stops.first?.id)
    }

    func testOnePhotoAtEachOfThreePlacesIsThreeStopsInAnyOrder() {
        let found = photoStops(threePlaces)
        XCTAssertEqual(found.map(\.photoIds), [["first"], ["second"], ["third"]])
        XCTAssertEqual(photoStops(threePlaces.reversed()), found, "the order of the files doesn't matter")
        XCTAssertEqual(photoStops(threePlaces.shuffled()), found)
    }

    func testANightOfOnePhotoStopsIsSuggested() {
        let nights = suggest(threePlaces)
        XCTAssertEqual(nights.map(\.date), ["2026-12-05"])
        XCTAssertEqual(nights.first?.stops.map(\.photoIds), [["first"], ["second"], ["third"]])
    }

    func testOnePhotoAloneIsNoNightInTheLibraryButIsAStopInAFolder() {
        // A whole library is full of single evening photos that were no night out: a photo-only
        // night there needs two photos. A folder someone hands over is a night by definition.
        let one = [photo("a", at(5, 21), door)]
        XCTAssertEqual(NightImportConfig.standard.minPhotosPerNight, 2)
        XCTAssertTrue(suggest(one).isEmpty)
        XCTAssertEqual(DeepvisionNight.plan(photos: one, timeZone: newYork).stops.map(\.photoIds), [["a"]])
    }

    func testOnePhotoNextDoorIsStillTheSameStop() {
        // Splitting a stop into two neighbors still takes two photos on each side.
        XCTAssertEqual(NightImportConfig.standard.minPhotosPerNeighbor, 2)
        let found = photoStops([photo("a1", at(5, 21), door), photo("a2", at(5, 21, 20), east(6)),
                                photo("a3", at(5, 21, 40), east(-4)), photo("b", at(5, 21, 55), east(70))])
        XCTAssertEqual(found.map(\.photoIds), [["a1", "a2", "a3", "b"]])
    }

    // MARK: Moving is still no stop

    func testOnePhotoFromTheCabBetweenTwoPlacesIsNoStop() {
        // Two kilometers in twelve minutes, and a photo halfway: no time to have stopped there.
        let photos = [photo("a", at(5, 21), door), photo("cab", at(5, 21, 6), east(1000)),
                      photo("b", at(5, 21, 12), east(2000))]
        let found = photoStopsAndOutcomes(photos)
        XCTAssertEqual(found.stops.map(\.photoIds), [["a"], ["b"]])
        XCTAssertEqual(outcome("cab", in: found.outcomes)?.fate, .dropped)
        XCTAssertEqual(outcome("cab", in: found.outcomes)?.reason, .moving)
        XCTAssertEqual(photoStops(photos.reversed()).map(\.photoIds), [["a"], ["b"]])

        // The same three spots with an hour at each: three places.
        let slow = [photo("a", at(5, 20), door), photo("mid", at(5, 21), east(1000)), photo("b", at(5, 22), east(2000))]
        XCTAssertEqual(photoStops(slow).map(\.photoIds), [["a"], ["mid"], ["b"]])
    }

    func testAPhotoWhoseOwnFixSaysItWasRidingIsNoStop() {
        XCTAssertFalse(PhotoMotion.isRiding(speed: nil))
        XCTAssertFalse(PhotoMotion.isRiding(speed: -1), "the fix didn't say")
        XCTAssertFalse(PhotoMotion.isRiding(speed: 1.4), "walking")
        XCTAssertTrue(PhotoMotion.isRiding(speed: PhotoMotion.rideFixSpeed))
        XCTAssertTrue(PhotoMotion.isRiding(speed: 11))

        let photos = [photo("a", at(5, 20), door), photo("ride", at(5, 21), east(1500), speed: 9),
                      photo("b", at(5, 22), east(3000))]
        let found = photoStopsAndOutcomes(photos)
        XCTAssertEqual(found.stops.map(\.photoIds), [["a"], ["b"]])
        XCTAssertEqual(outcome("ride", in: found.outcomes)?.fate, .dropped)
        XCTAssertEqual(outcome("ride", in: found.outcomes)?.reason, .moving)

        let still = [photo("a", at(5, 20), door), photo("there", at(5, 21), east(1500), speed: 0.3),
                     photo("b", at(5, 22), east(3000))]
        XCTAssertEqual(photoStops(still).map(\.photoIds), [["a"], ["there"], ["b"]])
    }

    func testASeriesFromACabIsNoStop() {
        // A photo every minute, 400 m further each time.
        let cab = (0..<5).map { photo("c\($0)", at(5, 22, 10 + $0), east(400 + Double($0) * 400)) }
        let found = photoStopsAndOutcomes([photo("a", at(5, 22), door)] + cab + [photo("b", at(5, 22, 20), east(2600))])
        XCTAssertEqual(found.stops.map(\.photoIds), [["a"], ["b"]])
        XCTAssertEqual(Set(found.outcomes.filter { $0.fate == .dropped }.map(\.photoId)), Set(cab.map(\.id)))
        XCTAssertTrue(found.outcomes.filter { $0.fate == .dropped }.allSatisfy { $0.reason == .moving })
    }

    func testAPhotoDuringARideInTheMotionLogIsNoStop() {
        let photos = [photo("bar", at(5, 20, 30), door), photo("cab", at(5, 21, 10), east(1500))]
        let motion = [MotionSample(startsAt: at(5, 20), kind: .stationary), MotionSample(startsAt: at(5, 21, 2), kind: .automotive),
                      MotionSample(startsAt: at(5, 21, 25), kind: .stationary)]
        let plan = DeepvisionNight.plan(photos: photos, motion: motion, timeZone: newYork)
        XCTAssertEqual(plan.stops.map(\.photoIds), [["bar"]])
        XCTAssertEqual(outcome("cab", in: plan.outcomes)?.fate, .dropped)
        XCTAssertEqual(outcome("cab", in: plan.outcomes)?.reason, .inTransit)
        // Without the log there's nothing to say it was a ride: one photo is a stop.
        XCTAssertEqual(DeepvisionNight.plan(photos: photos, timeZone: newYork).stops.count, 2)
    }

    func testAPhotoWithNoRealLocationIsLeftOutWithAReason() {
        let vague = photo("vague", at(5, 21), east(1500), accuracy: 2000)
        let plan = DeepvisionNight.plan(photos: [photo("a", at(5, 20), door), vague], timeZone: newYork)
        XCTAssertEqual(plan.stops.map(\.photoIds), [["a"]])
        XCTAssertEqual(outcome("vague", in: plan.outcomes)?.reason, .vagueLocation)
        XCTAssertEqual(plan.outcomes.count, 2, "one outcome for every photo")
    }

    // MARK: Kinds of place

    func testOfficesAreReadFromTheWordsInTheirNames() {
        // Whatever category the map filed them under.
        XCTAssertEqual(PlaceKind.read(name: "Northside Property Management", category: .dinner), .office)
        XCTAssertEqual(PlaceKind.read(name: "Blue Door Concierge Service", category: .drinks), .office)
        XCTAssertEqual(PlaceKind.read(name: "Harbor Real Estate", category: .other), .office)
        XCTAssertEqual(PlaceKind.read(name: "Second Floor Coworking", category: .coffee), .office)
        XCTAssertEqual(PlaceKind.read(name: "Granite Holdings LLC", category: .dinner), .office)
        XCTAssertEqual(PlaceKind.read(name: "Riverbend Hospitality Group", category: .dinner), .business)
        XCTAssertEqual(PlaceKind.read(name: "Lantern Bar", category: .drinks), .usual)
        XCTAssertEqual(PlaceKind.read(name: "The Managers Arms", category: .drinks), .usual, "whole words only")
        XCTAssertTrue(PlaceKind.office.isNotAPlaceToGo)
        XCTAssertLessThan(PlaceKind.office.prior, PlaceKind.business.prior)
        XCTAssertLessThan(PlaceKind.business.prior, PlaceKind.usual.prior)
        XCTAssertLessThan(PlaceKind.quickBite.prior, PlaceKind.usual.prior)
    }

    func testHotelsLandmarksAndPlacesOfWorshipAreSomewhereToGo() {
        XCTAssertEqual(PlaceKind.read(name: "The Marlow", category: .other, subtype: PlaceKind.hotelSubtype), .hotel)
        XCTAssertEqual(PlaceKind.read(name: "Marlow Tower", category: .activity, subtype: PlaceKind.landmarkSubtype), .landmark)
        XCTAssertEqual(PlaceKind.read(name: "Old Stone Cathedral", category: .activity, subtype: PlaceKind.landmarkSubtype),
                       .worship, "a landmark that's a church")
        XCTAssertEqual(PlaceKind.read(name: "Old Stone Church", category: .other, subtype: PlaceKind.worshipSubtype), .worship)
        XCTAssertEqual(PlaceKind.read(name: "Harbor Hotel", category: .other), .hotel, "by its name, when the map says nothing")
        // What the map says a place is wins over an office word in its name.
        XCTAssertEqual(PlaceKind.read(name: "Parish Associates Inc. Chapel", category: .other, subtype: PlaceKind.worshipSubtype),
                       .worship)
        for kind in [PlaceKind.hotel, .landmark, .worship] {
            XCTAssertTrue(kind.isVisitable)
            XCTAssertFalse(kind.isNotAPlaceToGo)
            XCTAssertNotNil(kind.label)
            XCTAssertNotNil(kind.timeFit(hour: 22), "its own hours, not a restaurant's")
        }
        XCTAssertEqual(PlaceKind.hotel.label, "Hotel")
        XCTAssertNil(PlaceKind.usual.label)
        XCTAssertNil(PlaceKind.usual.timeFit(hour: 22), "a bar or a restaurant goes by its category")
        // A landmark in daylight, a bar at night.
        XCTAssertGreaterThan(PlaceKind.landmark.timeFit(hour: 10)!, PlaceKind.landmark.timeFit(hour: 23)!)
        XCTAssertGreaterThan(PlaceKind.worship.timeFit(hour: 10)!, PlaceKind.worship.timeFit(hour: 2)!)
    }

    func testAnOfficeFiledAsARestaurantNeverBeatsTheBarDownTheBlock() throws {
        let office = place("Northside Property Management", .dinner, east(4))
        let concierge = place("Blue Door Concierge Service", .drinks, east(-6))
        let bar = place("Lantern Bar", .drinks, east(45))
        let ranking = Deepvision.rank([office, concierge, bar], at: fix(), hour: 22, radius: 150, allowsOther: false)
        XCTAssertEqual(ranking.offered.map(\.place.name), ["Lantern Bar"])
        XCTAssertEqual(ranking.options().map(\.place.name), ["Lantern Bar"], "and it's no one-tap choice either")
        XCTAssertEqual(ranking.guesses.count, 3, "still scored, for the report")

        let stop = try XCTUnwrap(photoStops([photo("a", at(5, 22), door)]).first)
        let match = try XCTUnwrap(matchStop(stop, candidates: [office, concierge, bar]))
        XCTAssertEqual(match.place.name, "Lantern Bar")
        XCTAssertEqual(match.alternatives, [])

        // Nothing but offices nearby: no guess at all, not a wrong one.
        XCTAssertNil(matchStop(stop, candidates: [office, concierge]))
        XCTAssertNil(Deepvision.rank([office], at: fix(), hour: 22, radius: 150, allowsOther: false).verdict)
    }

    func testAnOfficeASignNamesIsStillOffered() {
        // The words on the wall in the photo say where it was, office or not.
        let office = place("Northside Property Management", .dinner, east(4))
        let bar = place("Lantern Bar", .drinks, east(45))
        let signals = DeepvisionSignals(photoText: [["NORTHSIDE PROPERTY MANAGEMENT"]])
        let ranking = Deepvision.rank([office, bar], at: fix(), hour: 22, signals: signals, radius: 150, allowsOther: false)
        XCTAssertEqual(ranking.offered.first?.place.name, "Northside Property Management")
    }

    func testAHotelIsACandidateAndWinsWhenThePhotoWasTakenThere() throws {
        // "Other" places are left out of a night's guesses, except the kinds people go to.
        let hotel = place("The Marlow", .other, east(15), subtype: PlaceKind.hotelSubtype)
        let office = place("Marlow Management", .dinner, east(15))
        let bank = place("Corner Bank", .other, east(5))
        let far = place("Lantern Bar", .drinks, east(90))
        let ranking = Deepvision.rank([office, bank, far, hotel], at: fix(), hour: 20, radius: 150, allowsOther: false)
        XCTAssertEqual(ranking.offered.map(\.place.name), ["The Marlow", "Lantern Bar"])
        let stop = try XCTUnwrap(photoStops([photo("a", at(5, 20), door)]).first)
        let match = try XCTUnwrap(matchStop(stop, candidates: [office, bank, far, hotel]))
        XCTAssertEqual(match.place.name, "The Marlow")
        XCTAssertEqual(match.place.category, .other, "a hotel isn't Dinner")
        XCTAssertEqual(match.place.kind.label, "Hotel")
    }

    func testABarNextToAHotelStillWinsAtNight() {
        // A hotel is plausible at any hour and never the likeliest: it doesn't crowd out the bar.
        let hotel = place("The Marlow", .other, east(20), subtype: PlaceKind.hotelSubtype)
        let bar = place("Lantern Bar", .drinks, east(-20))
        let ranking = Deepvision.rank([hotel, bar], at: fix(), hour: 23, radius: 150, allowsOther: false)
        XCTAssertEqual(ranking.offered.map(\.place.name), ["Lantern Bar", "The Marlow"])
    }

    func testALandmarkByDayAndABarByNight() {
        let cathedral = place("Old Stone Cathedral", .activity, east(55), subtype: PlaceKind.landmarkSubtype)
        let bar = place("Lantern Bar", .drinks, east(-45))
        func first(_ hour: Int) -> String? {
            Deepvision.rank([cathedral, bar], at: fix(), hour: hour, radius: 150, allowsOther: false).offered.first?.place.name
        }
        XCTAssertEqual(first(10), "Old Stone Cathedral", "a big building's pin is in its middle: 55 m is at its door")
        XCTAssertEqual(first(1), "Lantern Bar")
        XCTAssertGreaterThan(PlaceKind.worship.pinMeters, PlaceKind.usual.pinMeters)
        XCTAssertEqual(PlaceKind.hotel.pinMeters, PlaceKind.usual.pinMeters)
    }

    func testListingsThatShareOneBuildingPinGiveWayToAPlaceWithItsOwn() {
        // Tenants the map can't place all get the building's pin. Three or more at one point is a
        // directory, not a door; one of them isn't likelier for being a few meters nearer.
        let pin = east(12)
        let tenants = ["Suite Kitchen", "Lobby Cafe", "Tenant Grill"].map { place($0, .dinner, pin) }
        let own = place("Lantern Bar", .dinner, east(-22))
        let ranking = Deepvision.rank(tenants + [own], at: fix(), hour: 21, radius: 150, allowsOther: false)
        XCTAssertEqual(ranking.offered.first?.place.name, "Lantern Bar")
        XCTAssertLessThan(ranking.guesses.first { $0.place.name == "Lobby Cafe" }?.parts[.kind] ?? 0, 0)
        // Two at one pin (a restaurant and its bar) is ordinary.
        let pair = Deepvision.rank(Array(tenants.prefix(2)) + [own], at: fix(), hour: 21, radius: 150, allowsOther: false)
        XCTAssertEqual(pair.guesses.first { $0.place.name == "Lobby Cafe" }?.parts[.kind] ?? 0, 0)
        XCTAssertNotEqual(pair.offered.first?.place.name, "Lantern Bar", "and the nearer pin wins as usual")
    }

    func testAFrozenYogurtCounterRanksBelowTheRestaurantBesideIt() {
        XCTAssertEqual(PlaceKind.read(name: "Polar Frozen Yogurt", category: .dinner), .quickBite)
        XCTAssertEqual(PlaceKind.read(name: "Village Smoke and Deli", category: .dinner), .quickBite)
        let yogurt = place("Polar Frozen Yogurt", .dinner, east(21))
        let restaurant = place("Trattoria Nove", .dinner, east(-24))
        let ranking = Deepvision.rank([yogurt, restaurant], at: fix(), hour: 22, radius: 150, allowsOther: false)
        XCTAssertEqual(ranking.offered.map(\.place.name), ["Trattoria Nove", "Polar Frozen Yogurt"])
    }

    // MARK: Video clips

    func testAClipsLocationIsReadFromItsISO6709Text() throws {
        let iPhone = try XCTUnwrap(VideoFileMetadata.location(iso6709: "+40.7331-074.0040-017.855/"))
        XCTAssertEqual(iPhone.latitude, 40.7331, accuracy: 0.00001)
        XCTAssertEqual(iPhone.longitude, -74.0040, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(iPhone.altitude), -17.855, accuracy: 0.001)
        let flat = try XCTUnwrap(VideoFileMetadata.location(iso6709: "-33.8568+151.2153/"))
        XCTAssertEqual(flat.latitude, -33.8568, accuracy: 0.00001)
        XCTAssertEqual(flat.longitude, 151.2153, accuracy: 0.00001)
        XCTAssertNil(flat.altitude)
        // Degrees and minutes, and degrees, minutes and seconds.
        let minutes = try XCTUnwrap(VideoFileMetadata.location(iso6709: "+4043.986-07400.240/"))
        XCTAssertEqual(minutes.latitude, 40.7331, accuracy: 0.0001)
        XCTAssertEqual(minutes.longitude, -74.0040, accuracy: 0.0001)
        let seconds = try XCTUnwrap(VideoFileMetadata.location(iso6709: "+404359.2-0740014.4+12/"))
        XCTAssertEqual(seconds.latitude, 40.7331, accuracy: 0.0001)
        XCTAssertEqual(seconds.longitude, -74.0040, accuracy: 0.0001)
        XCTAssertEqual(seconds.altitude, 12)
        for bad in ["", "/", "north", "+40.7331", "+95.0-073.9/", "+40.0-190.0/", "+0.0+0.0/"] {
            XCTAssertNil(VideoFileMetadata.location(iso6709: bad), bad)
        }
    }

    func testAClipsMetadataBecomesAPhotoOfTheNight() throws {
        let taken = try XCTUnwrap(VideoFileMetadata.date("2026-12-05T23:53:14-0500"))
        XCTAssertEqual(taken, ISO8601DateFormatter().date(from: "2026-12-06T04:53:14Z"))
        XCTAssertEqual(VideoFileMetadata.date("2026-12-06T04:53:14Z"), taken)
        XCTAssertNil(VideoFileMetadata.date("last night"))

        // The file's own date (when it was copied) is wrong: the clip's creation date wins.
        let copied = at(12, 9)
        let clip = VideoFileMetadata.parse(location: "+40.7331-074.0040-017.855/", creationDate: "2026-12-05T23:53:14-0500",
                                           fallbackDate: copied, horizontalAccuracy: 11.25)
        XCTAssertTrue(clip.isVideo)
        XCTAssertEqual(clip.takenAt, taken)
        XCTAssertEqual(try XCTUnwrap(clip.latitude), 40.7331, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(clip.accuracy), 11.25, accuracy: 0.01)
        XCTAssertNotNil(clip.altitude)
        let asPhoto = try XCTUnwrap(clip.importPhoto(id: "clip.mov"))
        XCTAssertTrue(asPhoto.isVideo)
        XCTAssertEqual(asPhoto.takenAt, taken)

        // No creation date in the clip: the fallback. No location: nothing to place.
        XCTAssertEqual(VideoFileMetadata.parse(location: "+40.7331-074.0040/", creationDate: nil, fallbackDate: copied).takenAt, copied)
        let nowhere = VideoFileMetadata.parse(location: nil, creationDate: "2026-12-05T23:53:14-0500")
        XCTAssertNil(nowhere.latitude)
        XCTAssertNil(nowhere.importPhoto(id: "nowhere.mp4"))
        XCTAssertNil(VideoFileMetadata.parse(location: "+40.7-073.9/", creationDate: nil, horizontalAccuracy: -1).accuracy)
    }

    func testWhichFilesAreNightMedia() {
        XCTAssertEqual(HarnessMediaKind.of(fileName: "IMG_0001.HEIC"), .photo)
        XCTAssertEqual(HarnessMediaKind.of(fileName: "photo.jpeg"), .photo)
        XCTAssertEqual(HarnessMediaKind.of(fileName: "IMG_0002.MOV"), .video)
        XCTAssertEqual(HarnessMediaKind.of(fileName: "clip.mp4"), .video)
        XCTAssertEqual(HarnessMediaKind.of(fileName: "notes.pdf"), .other)
        XCTAssertEqual(HarnessMediaKind.of(fileName: "README"), .other)
        XCTAssertTrue(HarnessMediaKind.isFixture(fileName: "calendar.json"))
        XCTAssertFalse(HarnessMediaKind.isFixture(fileName: "IMG_0002.MOV"))
    }

    func testAClipAndAPhotoAtOnePlaceAreOneStop() {
        let clip = photo("clip.mov", at(5, 23, 53), door, isVideo: true)
        let found = photoStops([photo("first", at(5, 20), east(1500)), photo("after", at(6, 0, 8), east(8)), clip])
        XCTAssertEqual(found.map(\.photoIds), [["first"], ["clip.mov", "after"]])
        XCTAssertEqual(photoStops([clip]).map(\.photoIds), [["clip.mov"]], "a clip alone is a stop too")
    }

    // MARK: Daytime

    func testWhichPartOfANightAPhotoBelongsTo() {
        let config = NightImportConfig.standard
        func part(_ date: Date) -> NightPart { nightPart(of: date, calendar: calendar, config: config) }
        XCTAssertEqual(part(at(5, 17)), .night("2026-12-05"))
        XCTAssertEqual(part(at(5, 23, 59)), .night("2026-12-05"))
        XCTAssertEqual(part(at(6, 2)), .night("2026-12-05"), "after midnight is still last night")
        XCTAssertEqual(part(at(6, 6, 59)), .night("2026-12-05"))
        XCTAssertEqual(part(at(6, 7)), .morningAfter("2026-12-05"))
        XCTAssertEqual(part(at(6, 10)), .morningAfter("2026-12-05"))
        XCTAssertEqual(part(at(6, 12, 16)), .morningAfter("2026-12-05"))
        XCTAssertEqual(part(at(6, 13, 59)), .morningAfter("2026-12-05"))
        XCTAssertEqual(part(at(6, 14)), .night("2026-12-06"), "a matinee is part of its own day's night")
        XCTAssertEqual(part(at(6, 16, 59)), .night("2026-12-06"))
        XCTAssertEqual(config.eveningStartHour, 14)
        // With a night that starts later, mid-afternoon still belongs to none.
        var late = config
        late.eveningStartHour = 17
        XCTAssertEqual(nightPart(of: at(6, 14, 59), calendar: calendar, config: late), .morningAfter("2026-12-05"))
        XCTAssertEqual(nightPart(of: at(6, 15), calendar: calendar, config: late), .day)
        XCTAssertEqual(config.nextDayEndHour, 15)
    }

    func testTheMorningAfterContinuesTheNightAsANextDayStop() throws {
        let brunch = photo("brunch", at(6, 12, 16), east(900, north: 900))
        let nights = suggest(threePlaces + [brunch])
        XCTAssertEqual(nights.map(\.date), ["2026-12-05"], "one night, not a second one for the daytime photo")
        let stops = try XCTUnwrap(nights.first?.stops)
        XCTAssertEqual(stops.map(\.photoIds), [["first"], ["second"], ["third"], ["brunch"]])
        XCTAssertEqual(stops.map(\.isNextDay), [false, false, false, true])

        let made = nightPhotoStops(night: threePlaces, morningAfter: [brunch])
        XCTAssertEqual(outcome("brunch", in: made.outcomes)?.fate, .stop)
        XCTAssertEqual(outcome("brunch", in: made.outcomes)?.isDaytime, true)
        XCTAssertEqual(made.outcomes.count, 4)
    }

    func testAMorningPhotoBackWhereTheNightWasJoinsThatStop() {
        // Waking up where the night ended isn't another stop.
        let morning = photo("morning", at(6, 9), east(1500, north: 1210))
        let made = nightPhotoStops(night: threePlaces, morningAfter: [morning])
        XCTAssertEqual(made.stops.map(\.photoIds), [["first"], ["second"], ["third", "morning"]])
        XCTAssertFalse(made.stops.contains(where: \.isNextDay))
        XCTAssertEqual(made.stops.last?.arrivedAt, at(5, 23, 33), "it still starts when the night's photo was taken")
        XCTAssertEqual(outcome("morning", in: made.outcomes)?.fate, .merged)
        XCTAssertEqual(outcome("morning", in: made.outcomes)?.reason, .samePlace)
        XCTAssertEqual(outcome("morning", in: made.outcomes)?.stopId, made.stops.last?.id)
    }

    func testADaytimePhotoThatContinuesNoNightMakesNoNight() {
        // Lunch, on a day with no night before it: nothing.
        XCTAssertTrue(suggest([photo("lunch", at(6, 12, 30), door), photo("lunch2", at(6, 12, 40), door)]).isEmpty)
        // A lunchtime photo, and an earlier one, both too long after the night's last (it ended at 7:30 PM).
        let early = [photo("a", at(5, 18), door), photo("b", at(5, 19, 30), east(1500))]
        let late = photo("late", at(6, 13), east(900, north: 900))
        let afternoon = photo("afternoon", at(6, 13, 50), east(900, north: 900))
        let nights = suggest(early + [late, afternoon])
        XCTAssertEqual(nights.first?.stops.map(\.photoIds), [["a"], ["b"]])
        XCTAssertEqual(nights.count, 1)

        // And the folder's report says what happened to each of them.
        let plan = DeepvisionNight.plan(photos: early + [late, afternoon], timeZone: newYork)
        XCTAssertEqual(plan.stops.map(\.photoIds), [["a"], ["b"]])
        for id in ["late", "afternoon"] {
            let o = outcome(id, in: plan.outcomes)
            XCTAssertEqual(o?.fate, .dropped, id)
            XCTAssertEqual(o?.reason, .daytime, id)
            XCTAssertEqual(o?.isDaytime, true, id)
            XCTAssertNotNil(o?.note, "why: \(id)")
        }
        XCTAssertEqual(NightImportConfig.standard.nextDayMaxGapHours, 14)

        let alone = DeepvisionNight.plan(photos: [photo("lunch", at(6, 12, 30), door)], timeZone: newYork)
        XCTAssertEqual(alone.stops, [])
        XCTAssertEqual(alone.outcomes.map(\.reason), [.daytime])
        XCTAssertEqual(alone.outcomes.first?.note, "no night before it to continue")
    }

    func testAFolderPlanKeepsTheMorningAfterAndAccountsForEveryPhoto() {
        let brunch = photo("brunch", at(6, 12, 16), east(900, north: 900))
        let cab = photo("cab", at(5, 22, 20), east(700), speed: 8)
        let plan = DeepvisionNight.plan(photos: [brunch, cab] + threePlaces, timeZone: newYork)
        XCTAssertEqual(plan.stops.map(\.photoIds), [["first"], ["second"], ["third"], ["brunch"]])
        XCTAssertEqual(plan.stops.map(\.isNextDay), [false, false, false, true])
        XCTAssertEqual(plan.outcomes.map(\.photoId), ["first", "cab", "second", "third", "brunch"], "in the order taken")
        XCTAssertEqual(plan.outcomes.map(\.fate), [.stop, .dropped, .stop, .stop, .stop])
        XCTAssertEqual(plan.outcomes.map(\.isDaytime), [false, false, false, false, true])
    }

    func testANextDayStopShowsItsRealTimeAndSortsLast() throws {
        let bar = place("Lantern Bar", .drinks, door)
        let night = MatchedStop(id: "1", place: bar, alternatives: [], arrivedAt: at(6, 1, 40), photoCount: 1,
                                eventTitle: nil, timeZone: newYork)
        let brunch = MatchedStop(id: "2", place: bar, alternatives: [], arrivedAt: at(6, 12, 16), photoCount: 1,
                                 eventTitle: nil, timeZone: newYork, isNextDay: true)
        XCTAssertEqual(brunch.clockMinutes(), 12 * 60 + 15, "what the card shows")
        XCTAssertEqual(night.clockMinutes(), 60 + 30)
        XCTAssertEqual(night.timeMinutes(), 60 + 30)
        // A stored night ends at 7 AM: the next-day stop takes its last slot, after every other stop.
        XCTAssertEqual(brunch.timeMinutes(), 6 * 60 + 45)
        XCTAssertLessThan(nightTimelineKey(night.timeMinutes()), nightTimelineKey(brunch.timeMinutes()))
    }

    func testTheReportListsEveryFileAndFlagsTheNextDayStop() throws {
        let brunch = photo("brunch.heic", at(6, 12, 16), east(900, north: 900))
        let clip = photo("clip.mov", at(5, 22, 40), east(1505), isVideo: true)
        let all = threePlaces + [brunch, clip]
        let plan = DeepvisionNight.plan(photos: all, timeZone: newYork)
        XCTAssertEqual(plan.stops.map(\.photoIds), [["first"], ["second", "clip.mov"], ["third"], ["brunch.heic"]])
        let resolved = plan.stops.map { DeepvisionNight.resolve($0, candidates: []) }
        var media = all.map { p in
            DeepvisionReport.Media(file: p.id, isVideo: p.isVideo, takenAt: p.takenAt, timeZone: newYork,
                                   outcome: plan.outcomes.first { $0.photoId == p.id }!)
        }
        media.append(DeepvisionReport.Media(file: "nowhere.mp4", isVideo: true, outcome:
            PhotoOutcome(photoId: "nowhere.mp4", fate: .dropped, reason: .noLocation)))
        media.append(DeepvisionReport.Media(file: "notes.pdf", isMedia: false, outcome:
            PhotoOutcome(photoId: "notes.pdf", fate: .dropped, reason: .skippedFileType)))
        let report = DeepvisionReport(resolved, photoCount: 5, media: media)

        XCTAssertEqual(report.videoCount, 1, "the clip that was read; not the one with no location")
        XCTAssertEqual(report.stops.map(\.nextDay), [false, false, false, true])
        XCTAssertEqual(report.media.count, 7, "every file")
        let line = try XCTUnwrap(report.media.first { $0.file == "brunch.heic" })
        XCTAssertTrue(line.daytime)
        XCTAssertEqual(line.outcome, "stop")
        XCTAssertEqual(line.stop, 4)
        XCTAssertEqual(report.media.first { $0.file == "clip.mov" }?.kind, "video")
        XCTAssertEqual(report.media.first { $0.file == "clip.mov" }?.stop, 2)
        XCTAssertEqual(report.media.first { $0.file == "nowhere.mp4" }?.outcome, "dropped")
        XCTAssertEqual(report.media.first { $0.file == "nowhere.mp4" }?.reason, PhotoOutcome.Reason.noLocation.label)
        XCTAssertEqual(report.media.first { $0.file == "notes.pdf" }?.kind, "other")
        XCTAssertEqual(report.media.first { $0.file == "notes.pdf" }?.reason, PhotoOutcome.Reason.skippedFileType.label)

        let text = report.text()
        XCTAssertTrue(text.contains("4 photos and 1 video"), text)
        XCTAssertTrue(text.contains("NEXT DAY (daytime)"), text)
        XCTAssertTrue(text.contains("Photos and clips (every file, and what became of it):"), text)
        for file in ["first", "second", "third", "brunch.heic", "clip.mov", "nowhere.mp4", "notes.pdf"] {
            XCTAssertTrue(text.contains(file), file)
        }
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: report.json()) as? [String: Any])
        XCTAssertEqual((object["media"] as? [[String: Any]])?.count, 7)
        XCTAssertEqual((object["stops"] as? [[String: Any]])?.last?["nextDay"] as? Bool, true)
    }

    func testEveryReasonAPhotoIsLeftOutHasWords() {
        let reasons: [PhotoOutcome.Reason] = [.moving, .inTransit, .vagueLocation, .daytime, .tooFewPhotos, .samePlace,
                                              .noLocation, .unreadable, .skippedFileType]
        XCTAssertEqual(Set(reasons.map(\.label)).count, reasons.count)
        XCTAssertFalse(reasons.contains { $0.label.isEmpty })
    }

    // MARK: Top three when unsure

    // Four restaurants on one block, none of them clearly the one.
    private var block: [ImportPlace] {
        [place("Trattoria Nove", .dinner, east(24)), place("Handroll Counter", .dinner, east(-20)),
         place("Bistro Vert", .dinner, east(6, north: 30)), place("Noodle Room", .dinner, east(-10, north: -38))]
    }

    func testAnUnsureStopOffersItsTopThree() throws {
        let stop = try XCTUnwrap(photoStops([photo("a", at(5, 22, 31), door, accuracy: 22)]).first)
        var match = try XCTUnwrap(matchStop(stop, candidates: block))
        XCTAssertEqual(Deepvision.optionCount, 3)
        XCTAssertTrue(match.isUnsure, "four doors inside the photo's own blur")
        XCTAssertEqual(match.topOptions.count, 3)
        XCTAssertEqual(match.unsureOptions, match.topOptions)
        XCTAssertEqual(match.topOptions.first?.place, match.place, "the guess is the first choice")
        XCTAssertEqual(match.topOptions.map(\.place.name), ["Handroll Counter", "Trattoria Nove", "Bistro Vert"])
        // Best first, each with how far it is and how likely.
        let confidences = match.topOptions.compactMap(\.confidence)
        XCTAssertEqual(confidences.count, 3)
        XCTAssertEqual(confidences, confidences.sorted(by: >))
        XCTAssertEqual(try XCTUnwrap(match.topOptions[1].distance), 24, accuracy: 1)
        XCTAssertNotNil(match.topOptions[1].score)
        XCTAssertLessThan(confidences.reduce(0, +), 1.0001)

        // One tap on the second choice: it's the place, and there's nothing left to ask.
        let second = match.topOptions[1].place
        match.choose(second)
        XCTAssertEqual(match.place, second)
        XCTAssertTrue(match.pickedByHand)
        XCTAssertFalse(match.isUnsure)
        XCTAssertEqual(match.unsureOptions, [])
        XCTAssertTrue(match.alternatives.contains { $0.name == "Handroll Counter" }, "the old guess is still one tap away")
    }

    func testTappingTheGuessItselfConfirmsIt() throws {
        let stop = try XCTUnwrap(photoStops([photo("a", at(5, 22, 31), door, accuracy: 22)]).first)
        var match = try XCTUnwrap(matchStop(stop, candidates: block))
        let guess = match.place, alternatives = match.alternatives
        match.choose(guess)
        XCTAssertEqual(match.place, guess)
        XCTAssertEqual(match.alternatives, alternatives)
        XCTAssertEqual(match.unsureOptions, [])
    }

    func testASureStopHasOptionsForTheReportButOffersNone() throws {
        // The sign in the photo names the place: nothing to ask.
        let stop = try XCTUnwrap(photoStops([photo("a", at(5, 22, 31), door, accuracy: 8),
                                             photo("b", at(5, 22, 40), door, accuracy: 8)]).first)
        let clues = DeepvisionSignals(photoText: [["TRATTORIA NOVE"], ["Trattoria Nove", "est. 1998"]])
        let match = try XCTUnwrap(matchStop(stop, candidates: block, clues: clues))
        XCTAssertEqual(match.place.name, "Trattoria Nove")
        XCTAssertFalse(match.isUnsure)
        XCTAssertEqual(match.unsureOptions, [])
        XCTAssertEqual(match.topOptions.first?.place.name, "Trattoria Nove")
        XCTAssertEqual(match.topOptions.count, 3)
    }

    func testOnePlaceNearbyIsNothingToChooseBetween() throws {
        let stop = try XCTUnwrap(photoStops([photo("a", at(5, 22, 31), door, accuracy: 40)]).first)
        let match = try XCTUnwrap(matchStop(stop, candidates: [place("Trattoria Nove", .dinner, east(60))]))
        XCTAssertEqual(match.topOptions.count, 1)
        XCTAssertEqual(match.unsureOptions, [])
    }

    func testOptionsNameEachPlaceOnceAndSkipOffices() {
        let twice = block + [place("Handroll Counter", .dinner, east(-22)), place("Vert Holdings LLC", .dinner, east(2))]
        let ranking = Deepvision.rank(twice, at: fix(accuracy: 22), hour: 22, radius: 150, allowsOther: false)
        XCTAssertEqual(ranking.options().map(\.place.name), ["Handroll Counter", "Trattoria Nove", "Bistro Vert"])
        XCTAssertEqual(ranking.options(2).count, 2)
        XCTAssertEqual(ranking.options(0), [])
        XCTAssertEqual(ranking.options(leading: block[2]).map(\.place.name), ["Bistro Vert", "Handroll Counter", "Trattoria Nove"],
                       "the pick first, when the calendar named it")
    }

    func testAChoiceSaysWhatKindOfPlaceAndHowFar() {
        let us = Locale(identifier: "en_US"), france = Locale(identifier: "fr_FR")
        let bar = DeepvisionOption(place: place("Lantern Bar", .drinks, door), distance: 46, score: -1, confidence: 0.2)
        XCTAssertEqual(bar.kindLabel, "Drinks")
        XCTAssertEqual(bar.detail(locale: us), "Drinks · 150 ft")
        // Meters where the phone uses them (French puts its own kind of space before the unit).
        XCTAssertTrue(bar.detail(locale: france).hasPrefix("Drinks · 50"), bar.detail(locale: france))
        XCTAssertTrue(bar.detail(locale: france).hasSuffix("m"), bar.detail(locale: france))
        XCTAssertEqual(bar.spokenLabel(locale: us), "Lantern Bar, Drinks, 150 ft away")
        let hotel = DeepvisionOption(place: place("The Marlow", .other, door, subtype: PlaceKind.hotelSubtype), distance: 21)
        XCTAssertEqual(hotel.detail(locale: us), "Hotel · 50 ft", "its kind, not \"Other\"")
        let named = DeepvisionOption(place: place("Lantern Bar", .drinks, door))
        XCTAssertEqual(named.detail(locale: us), "Drinks", "an event with only a name has no distance")
        XCTAssertEqual(named.spokenLabel(locale: us), "Lantern Bar, Drinks")
    }

    func testWhichVerdictsAreUnsure() {
        func verdict(_ decision: DeepvisionVerdict.Decision) -> DeepvisionVerdict {
            DeepvisionVerdict(confidence: 0.5, decision: decision, fired: [.gps])
        }
        XCTAssertTrue(verdict(.ask).isUnsure)
        XCTAssertTrue(verdict(.likely).isUnsure, "likely isn't locked or confident")
        XCTAssertFalse(verdict(.confident).isUnsure)
        XCTAssertFalse(verdict(.locked).isUnsure)
    }

    func testTheMorningDraftOffersTopThreeWhenItIsUnsure() throws {
        let candidates = block.map {
            DraftPlaceCandidate(name: $0.name, category: $0.category, latitude: $0.latitude, longitude: $0.longitude)
        }
        // A vague visit, far enough from every door that none is a strong match.
        let vague = DraftStop(source: .visit, arrival: at(5, 22), departure: at(5, 23), latitude: east(0, north: 150).lat,
                              longitude: east(0, north: 150).lon, accuracy: 60)
        let match = try XCTUnwrap(NightDraftRules.pickVenue(for: vague, candidates: candidates, calendar: calendar))
        XCTAssertFalse(match.isStrong)
        XCTAssertTrue(match.isUnsure)
        XCTAssertEqual(match.topOptions.count, 3)
        XCTAssertEqual(match.topOptions.first?.place, match.place)
        XCTAssertEqual(match.unsureOptions, match.topOptions)

        // Standing at the door for an hour: strong, so nothing is asked.
        let close = DraftStop(source: .visit, arrival: at(5, 22), departure: at(5, 23), latitude: east(24).lat,
                              longitude: east(24).lon, accuracy: 8)
        let sure = try XCTUnwrap(NightDraftRules.pickVenue(for: close, candidates: candidates, calendar: calendar))
        XCTAssertEqual(sure.place.name, "Trattoria Nove")
        XCTAssertTrue(sure.isStrong)
        XCTAssertEqual(sure.unsureOptions, [])
        XCTAssertFalse(sure.topOptions.isEmpty)
    }

    func testTheReportListsTopOptionsForEveryStop() throws {
        let venues = block.map {
            DeepvisionVenue(name: $0.name, category: "Dinner", latitude: $0.latitude, longitude: $0.longitude,
                            address: "\($0.name) St")
        } + [DeepvisionVenue(name: "The Marlow", category: "Other", latitude: east(40).lat, longitude: east(40).lon,
                             kind: PlaceKind.hotelSubtype)]
        let plan = DeepvisionNight.plan(photos: [photo("a", at(5, 22, 31), door, accuracy: 22)], timeZone: newYork)
        let resolved = plan.stops.map { DeepvisionNight.resolve($0, candidates: venues) }
        XCTAssertEqual(resolved.first?.isUnsure, true)
        XCTAssertEqual(resolved.first?.topOptions.count, 3)
        XCTAssertEqual(resolved.first?.topOptions.first?.venue.name, resolved.first?.venue?.name)

        let report = DeepvisionReport(resolved, photoCount: 1, truth: [DeepvisionTruth(venue: "Trattoria Nove")])
        let stop = try XCTUnwrap(report.stops.first)
        XCTAssertTrue(stop.unsure)
        XCTAssertEqual(stop.topOptions.map(\.rank), [1, 2, 3])
        XCTAssertEqual(stop.topOptions.map(\.name), ["Handroll Counter", "Trattoria Nove", "Bistro Vert"])
        XCTAssertEqual(stop.topOptions[1].category, "Dinner")
        XCTAssertEqual(stop.topOptions[1].address, "Trattoria Nove St")
        XCTAssertEqual(stop.topOptions[1].distanceMeters, 24)
        XCTAssertNotNil(stop.topOptions[1].confidence)
        XCTAssertNotNil(stop.topOptions[1].score)
        // Wrong at first guess, right within the three choices.
        XCTAssertEqual(stop.correct, false)
        XCTAssertEqual(stop.truthRank, 2)
        XCTAssertEqual(report.accuracy?.top1, 0)
        XCTAssertEqual(report.accuracy?.top3, 1)

        let text = report.text()
        XCTAssertTrue(text.contains("Not sure. Top 3 options (offered as one-tap choices):"), text)
        XCTAssertTrue(text.contains("2. Trattoria Nove · Dinner · Trattoria Nove St · 24 m"), text)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: report.json()) as? [String: Any])
        let options = try XCTUnwrap((object["stops"] as? [[String: Any]])?.first?["topOptions"] as? [[String: Any]])
        XCTAssertEqual(options.map { $0["name"] as? String }, ["Handroll Counter", "Trattoria Nove", "Bistro Vert"])
        XCTAssertEqual(options.first?["rank"] as? Int, 1)
    }
}
