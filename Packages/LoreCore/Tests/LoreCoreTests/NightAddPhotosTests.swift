import XCTest
@testable import LoreCore

/// Your photos on a friend's night: which ones on the phone are from it, and what the page says.
final class NightAddPhotosTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }
    private let dante = ImportSpot(latitude: 40.7288, longitude: -74.0016)

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func photo(_ id: String, _ time: Date, _ spot: ImportSpot? = nil, isVideo: Bool = false) -> ImportPhoto {
        ImportPhoto(id: id, takenAt: time, latitude: spot?.latitude ?? 0, longitude: spot?.longitude ?? 0, isVideo: isVideo)
    }

    func testTheNightsHours() throws {
        let night = try XCTUnwrap(NightAddPhotos.window(date: "2026-12-12", loggedAt: at(13, 11), stopMinutes: [21 * 60, nil],
                                                        calendar: calendar))
        XCTAssertEqual(night, DateInterval(start: at(12, 18), end: at(13, 7)))
        let afternoon = NightAddPhotos.window(date: "2026-12-12", loggedAt: nil, stopMinutes: [15 * 60], calendar: calendar)
        XCTAssertEqual(afternoon?.start, at(12, 14))
        XCTAssertNil(NightAddPhotos.window(date: "soon", loggedAt: nil, stopMinutes: [], calendar: calendar))
    }

    /// Logged at 2 AM, it's dated the 13th and is the evening of the 12th: the next evening's photos aren't it.
    func testANightLoggedAfterMidnightIsTheEveningBefore() {
        let window = NightAddPhotos.window(date: "2026-12-13", loggedAt: at(13, 2), stopMinutes: [], calendar: calendar)
        XCTAssertEqual(window?.start, at(12, 18))
    }

    func testOnlyPhotosFromTheNight() {
        let window = DateInterval(start: at(12, 18), end: at(13, 7))
        let home = DraftVisit(arrival: at(12, 2), departure: at(12, 10), latitude: 40.7120, longitude: -73.9500)
        let photos = [
            photo("late", at(13, 1), dante), photo("early", at(12, 20), dante), photo("no spot", at(12, 22)),
            photo("lunch", at(12, 13), dante), photo("next morning", at(13, 7), dante), photo("clip", at(12, 21), dante, isVideo: true),
            photo("home", at(13, 3), ImportSpot(latitude: 40.7121, longitude: -73.9501)),
            photo("elsewhere", at(12, 23), ImportSpot(latitude: 40.95, longitude: -73.80)),
        ]
        XCTAssertEqual(NightAddPhotos.fromNight(photos, window: window, stops: [dante], homes: [home]), ["early", "no spot", "late"])
        // With a stop whose spot isn't known (someone's place), nothing can be called too far.
        XCTAssertEqual(NightAddPhotos.fromNight(photos, window: window, stops: [dante, nil], homes: [home]),
                       ["early", "no spot", "elsewhere", "late"])
        XCTAssertEqual(NightAddPhotos.fromNight([], window: window, stops: [], homes: []), [])
    }

    /// The creator logged one stop. The invitee's extra stop is farther than 3 km: its photo stays
    /// once that stop is among the ones the finder knows.
    func testPhotosFromTheInviteesExtraStopStayWhenThatStopIsKnown() {
        let window = DateInterval(start: at(12, 18), end: at(13, 7))
        let smalls = ImportSpot(latitude: 40.7259, longitude: -73.9944)
        let far = ImportSpot(latitude: 40.6782, longitude: -73.9442) // Bed-Stuy, past 3 km from Dante
        let photos = [photo("dante", at(12, 21), dante), photo("far", at(12, 23), far)]
        XCTAssertEqual(NightAddPhotos.fromNight(photos, window: window, stops: [dante], homes: []), ["dante"],
                       "only the creator's stop: the extra stop's photo is too far")
        XCTAssertEqual(NightAddPhotos.fromNight(photos, window: window, stops: [dante, far], homes: []),
                       ["dante", "far"], "the invitee's extra stop keeps its photo")
        XCTAssertEqual(NightAddPhotos.fromNight(photos, window: window, stops: [dante, smalls], homes: []),
                       ["dante"], "Smalls is close to Dante, so a Bed-Stuy photo is still too far")
    }

    func testTheWords() {
        XCTAssertEqual(NightAddPhotos.found(1, room: 30), "You have 1 photo from this night")
        XCTAssertEqual(NightAddPhotos.found(6, room: 30), "You have 6 photos from this night")
        XCTAssertEqual(NightAddPhotos.found(48, room: 30), "You have 48 photos from this night. You can add 30.")
        XCTAssertEqual(NightAddPhotos.add(6, of: 6), "Add them")
        XCTAssertEqual(NightAddPhotos.add(1, of: 1), "Add it")
        XCTAssertEqual(NightAddPhotos.add(4, of: 6), "Add 4")
        XCTAssertEqual(NightAddPhotos.notAdded(2, .offline), "No connection. 2 photos will be added once you're back online.")
        XCTAssertEqual(NightAddPhotos.gaveUp(1, .refused),
                       "1 photo couldn't be added to a friend's night. You're not on it any more, or can't see it.")
        XCTAssertEqual(NightAddPhotos.gaveUp(3, .full), "3 photos couldn't be added to a friend's night. You can add up to 30.")
        XCTAssertEqual([.offline, .failed, .refused, .full].map(\NightAddPhotos.Problem.canRetry), [true, true, false, false])
    }

    func testTakingAFriendsPhotoOffSaysWhatHappens() {
        XCTAssertEqual(NightAddPhotos.removeTheirsMessage("Ava"), "Ava's photo comes off your night. Ava isn't told.")
        XCTAssertEqual(NightAddPhotos.removeTheirsMessage(nil), "This photo comes off your night. Whoever added it isn't told.")
    }

    func testAddingYourSideSaysWhatTheButtonDoes() {
        XCTAssertEqual(NightAddPhotos.sideAction(6, thenRanks: true), "Add 6 photos and rank")
        XCTAssertEqual(NightAddPhotos.sideAction(1, thenRanks: true), "Add 1 photo and rank")
        XCTAssertEqual(NightAddPhotos.sideAction(0, thenRanks: true), "Rank it")
        XCTAssertEqual(NightAddPhotos.sideAction(6, thenRanks: false), "Add 6 photos")
        XCTAssertEqual(NightAddPhotos.sideAction(0, thenRanks: false), "Continue")
    }

    func testTheLineByAddYourSide() {
        XCTAssertEqual(NightAddPhotos.teaser(found: 6, hasMine: false, ranked: false), "You have 6 photos from this night")
        for none in [nil, 0] {
            XCTAssertEqual(NightAddPhotos.teaser(found: none, hasMine: false, ranked: false), "Add your photos and where it ranks for you")
        }
        XCTAssertEqual(NightAddPhotos.teaser(found: 6, hasMine: true, ranked: false), "Add where it ranks for you")
        XCTAssertNil(NightAddPhotos.teaser(found: 6, hasMine: true, ranked: true))
    }

    /// Ava added two to Sam's night while adding her side: they're hers on her copy, and Sam's friends' on his.
    func testWhatACopysOwnerAddedIsTheirsOnTheCopy() {
        let a = "\(sam)/n/a.jpg", b = "\(ava)/n/b.jpg", j = "54545454-5454-4454-8454-545454545454/n/j.jpg"
        let original = SharedNight(id: "n", ownerId: sam, sourceId: nil, isPrivate: false, stored: [a, b, j])
        let copy = SharedNight(id: "C", ownerId: ava.uppercased(), sourceId: "N", isPrivate: false, stored: [])
        let known = [original, copy]
        XCTAssertEqual(SharedNightPhotos.addedByOwner(for: known, known: known), ["c": [b]])
        XCTAssertEqual(SharedNightPhotos.others(for: known, known: known), ["n": [b, j], "c": [a, j]])
        XCTAssertEqual(SharedNightPhotos.addedByOwner(for: [copy], known: [copy]), [:], "the original can't be read")
        let hidden = SharedNight(id: "n", ownerId: sam, sourceId: nil, isPrivate: true, stored: [b])
        XCTAssertEqual(SharedNightPhotos.addedByOwner(for: [copy], known: [copy, hidden]), [:])
    }

    // MARK: Whose a photo is

    private let sam = "52525252-5252-4252-8252-525252525252"
    private let ava = "53535353-5353-4353-8353-535353535353"

    func testAPhotosFolderSaysWhoAddedIt() {
        XCTAssertEqual(StorageObjectRef.nightPhotoAdder("\(ava.uppercased())/n/a.jpg"), ava)
        XCTAssertEqual(StorageObjectRef.nightPhotoAdder("https://x.supabase.co/storage/v1/object/sign/night-photos/\(ava)/n/a.jpg?token=t"), ava)
        XCTAssertNil(StorageObjectRef.nightPhotoAdder("a.jpg"))
        XCTAssertTrue(StorageObjectRef.isNightPhoto("\(sam)/n/a.jpg", of: sam.uppercased()))
        XCTAssertFalse(StorageObjectRef.isNightPhoto("\(ava)/n/a.jpg", of: sam))
        XCTAssertTrue(StorageObjectRef.isNightPhoto("a.jpg", of: sam), "one that doesn't say is the night's own")
    }

    /// Ava's photo on Sam's night is among the others' there, on her copy and on Jo's. Never Sam's own.
    func testAFriendsPhotoOnTheNightIsTheOthers() {
        let a = "\(sam)/n/a.jpg", b = "\(ava)/n/b.jpg"
        let original = SharedNight(id: "n", ownerId: sam, sourceId: nil, isPrivate: false, stored: [b, a])
        XCTAssertEqual(original.photos, [a])
        XCTAssertEqual(original.guests, [b])
        let copy = SharedNight(id: "c", sourceId: "n", isPrivate: false, photos: ["mine"])
        XCTAssertEqual(SharedNightPhotos.others(for: [original, copy], known: [original, copy]), ["n": [b, "mine"], "c": [a, b]])
        XCTAssertEqual(SharedNightPhotos.originalsToLoad(for: [original]), [])
    }

    /// Sam's night is Only me now: he still sees what friends added, and it goes nowhere else.
    func testAnOnlyMeNightKeepsWhatFriendsAdded() {
        let b = "\(ava)/n/b.jpg"
        let original = SharedNight(id: "n", ownerId: sam, sourceId: nil, isPrivate: true, stored: [b])
        let copy = SharedNight(id: "c", sourceId: "n", isPrivate: false, photos: [])
        XCTAssertEqual(SharedNightPhotos.others(for: [original, copy], known: [original, copy]), ["n": [b]])
    }
}
