import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// The app's side of the New Year's Eve group pack: from the server's answers to the card, what it
/// remembers, and that it fits. When it's ready and its words are tested in LoreCore
/// (NewYearsPackTests).
@MainActor
final class NewYearsPackAppTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func january(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: 12))!
    }

    private func rows(_ json: String) throws -> [SBCompareRow] {
        try JSONDecoder().decode([SBCompareRow].self, from: Data(json.utf8))
    }

    private func row(_ id: String, _ name: String, night: String?, rank: Int?, owner: Bool = false) -> String {
        """
        {"user_id":"\(id)","username":"\(name.lowercased())","display_name":"\(name)","avatar_url":null,
         "night_id":\(night.map { "\"\($0)\"" } ?? "null"),"bucket":\(rank == nil ? "null" : "\"loved\""),
         "rank_index":\(rank.map(String.init) ?? "null"),"is_owner":\(owner),"status":"\(rank == nil ? "not_ranked" : "ranked")"}
        """
    }

    private func stop(_ id: String, _ name: String, _ order: Int, isPrivate: Bool = false) -> SBStopRow {
        SBStopRow(id: id, name: name, category: "bar", subtype: nil, area: nil, highlight: false, sortOrder: order,
                  timeMinutes: nil, latitude: nil, longitude: nil, placeKind: isPrivate ? "private" : "venue")
    }

    /// Sam's night, with you and Ava tagged on it.
    private func night(_ id: String = "N1", owner: String = "SAM", tagged: [String] = ["me", "AVA"],
                       photos: [SBPhotoRow] = []) -> SBNight {
        SBNight(id: id, userId: owner, title: "New Year's Eve", person: "", date: "2026-12-31", score: nil,
                createdAt: "2027-01-01T15:00:00Z",
                stops: [stop("s2", "Smalls", 1), stop("s1", "Dante", 0), stop("s3", "Sam's place", 2, isPrivate: true)],
                users: nil, nightPhotos: photos, nightTags: tagged.map { SBNightTag(taggedUserId: $0) })
    }

    private func everyone() throws -> [SBCompareRow] {
        try rows("[" + [row("sam", "Sam Rivera", night: "n1", rank: 0, owner: true),
                        row("ME", "Noah Kim", night: "n2", rank: 11),
                        row("ava", "Ava Chen", night: "n3", rank: 22)].joined(separator: ",") + "]")
    }

    private func pack(_ rows: [SBCompareRow], nights: [SBNight], day: Int = 2) -> NYEPackData? {
        NYEPackLoader.data(sourceNightId: "N1", nightDate: "2026-12-31", rows: rows, nights: nights, myId: "me",
                           now: january(day), calendar: calendar)
    }

    // MARK: From the server's answers

    func testTheAnswersBecomeThePack() throws {
        let data = try XCTUnwrap(pack(everyone(), nights: [night()]))
        XCTAssertEqual(data.id, "n1")
        XCTAssertEqual(data.pack.line, "Sam, Ava and you all added New Year's.")
        XCTAssertEqual(data.people.map(\.id), ["me", "sam", "ava"])
        XCTAssertEqual(data.people.map(\.name), ["You", "Sam", "Ava"])
        XCTAssertEqual(data.people.map(\.sentName), ["Noah", "Sam", "Ava"])
        // Your own place always shows; a friend's only in their top 10.
        XCTAssertEqual(data.people.map(\.rank), ["#12", "#1", ourNYEHiddenRank])
        XCTAssertEqual(data.places, "dante · smalls", "someone's place is never named")
        XCTAssertEqual(data.stopCount, 3)
    }

    /// `compare_night` can leave someone out (a private copy): "everyone" would be untrue.
    func testSomeoneTaggedButNotListedMeansNotEveryone() throws {
        let nights = [night(tagged: ["me", "ava", "jo"])]
        XCTAssertNil(pack(try everyone(), nights: nights, day: 7))
        let later = try XCTUnwrap(pack(try everyone(), nights: nights, day: 8))
        XCTAssertFalse(later.pack.everyone)
        XCTAssertEqual(later.pack.headline, "Your New Year's Eve")
        // Read without its tags: it can't tell, so it doesn't say so.
        var untold = night()
        untold.nightTags = nil
        XCTAssertNil(pack(try everyone(), nights: [untold]))
    }

    func testSomeoneWhoHasNotRankedIsNowhereOnIt() throws {
        let some = try rows("[" + [row("sam", "Sam", night: "n1", rank: 0, owner: true),
                                   row("me", "Noah", night: "n2", rank: 1),
                                   row("ava", "Ava", night: nil, rank: nil)].joined(separator: ",") + "]")
        XCTAssertNil(pack(some, nights: [night()], day: 7))
        let data = try XCTUnwrap(pack(some, nights: [night()], day: 8))
        XCTAssertEqual(data.people.map(\.name), ["You", "Sam"])
        XCTAssertFalse(data.pack.line.contains("Ava"))
    }

    func testNoPackWithoutTheNightItself() throws {
        XCTAssertNil(pack(try everyone(), nights: []))
        XCTAssertNil(pack(try everyone(), nights: [night("n3", owner: "ava")]))
    }

    func testPhotosComeFromEachSideAndPublicPlacesFirst() throws {
        let sams = night(photos: [SBPhotoRow(url: "party", stopId: "s3"), SBPhotoRow(url: "loose", stopId: nil),
                                  SBPhotoRow(url: "dante", stopId: "s1")])
        XCTAssertEqual(NYEPackLoader.photos(of: sams).first, "dante")
        var chosen = sams
        chosen.nightPhotos?[0].id = "p1"
        chosen.coverPhotoId = "p1"
        XCTAssertEqual(NYEPackLoader.photos(of: chosen).first, "party", "a cover its owner chose stays first")
        let mine = night("n2", owner: "me", photos: [SBPhotoRow(url: "mine", stopId: "s1")])
        let data = try XCTUnwrap(pack(everyone(), nights: [mine, sams]))
        XCTAssertEqual(data.photoURLs.count, 3)
        XCTAssertEqual(Array(data.photoURLs.prefix(2)), ["dante", "mine"])
    }

    // MARK: What it remembers

    func testOpenedOrClosedIsPerAccountAndNight() {
        let suite = "NewYearsPackAppTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = NYEPackStore(defaults: defaults)
        store.markDone("N1", userId: "A1")
        XCTAssertTrue(NYEPackStore(defaults: defaults).isDone("n1", userId: "a1"))
        XCTAssertFalse(store.isDone("n2", userId: "a1"))
        XCTAssertFalse(store.isDone("n1", userId: "b2"))
        store.markDone("n2", userId: "a1")
        XCTAssertTrue(store.isDone("n1", userId: "a1"))
        store.markDone("n1", userId: nil)
        XCTAssertFalse(store.isDone("n1", userId: nil))
    }

    /// Opening it keeps its card, to open it again. Only the X ends it.
    func testOpeningKeepsTheCard() {
        let suite = "NewYearsPackAppTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = NYEPackStore(defaults: defaults)
        store.markOpened("N1", userId: "A1")
        XCTAssertTrue(store.isOpened("n1", userId: "a1"))
        XCTAssertFalse(store.isDone("n1", userId: "a1"))
        XCTAssertFalse(store.isOpened("n1", userId: "b2"))
        XCTAssertTrue(NYEPackSlot.floats(opened: false, typeSize: .large))
        XCTAssertFalse(NYEPackSlot.floats(opened: true, typeSize: .large))
        XCTAssertFalse(NYEPackSlot.floats(opened: false, typeSize: .accessibility1))
    }

    /// The next account on this phone never sees the last one's pack.
    @MainActor
    func testLoggingOutLeavesNoPack() {
        let feed = NYEPackFeed.shared
        feed.open = NYEPackDemo.data
        feed.popupHeight = 120
        feed.clear()
        XCTAssertNil(feed.open)
        XCTAssertNil(feed.ready)
        XCTAssertFalse(feed.opened)
        XCTAssertEqual(feed.popupHeight, 0)
    }

    func testEveryoneIsUpWithinASecondOrSo() {
        for count in 1...12 { XCTAssertLessThanOrEqual(NYEOpening.betweenPeople(count) * Double(count), 1.11) }
        XCTAssertEqual(NYEOpening.eased(0), 0)
        XCTAssertEqual(NYEOpening.eased(1), 1, accuracy: 0.0001)
        XCTAssertEqual(NYEPackMotion.landed.angle, 0)
        XCTAssertEqual(NYEPackMotion.landed.pose, .landed)
    }

    // MARK: Drawing it

    private let many = NYEPackDemo.make(["Maximiliana_Featherstonehaugh": 2, "Sam": 1, "Ava": 14, "Jo": 9, "Lee": 3],
                                        order: ["Maximiliana_Featherstonehaugh", "Sam", "Ava", "Jo", "Lee"])

    /// 327 is an iPhone SE's card; every text size keeps to it and grows taller.
    func testTheCardsKeepToTheirWidthAtEveryTextSize() {
        for width in [CGFloat(272), 327] {
            for size in [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5] {
                for photos in 0...3 {
                    let images = NYEPackImages(photos: Array(NYEPackDemo.images.photos.prefix(photos)))
                    let card = XLLayoutProbe.fittingSize(NYEPackCard(data: many, images: images), width: width, size: size)
                    XCTAssertLessThanOrEqual(card.width, width + 0.5, "\(size), \(photos) photos")
                }
                let ask = NYEPackFeedCard(data: many, onOpen: {}, onDismiss: {})
                XCTAssertLessThanOrEqual(XLLayoutProbe.fittingSize(ask, width: width, size: size).width, width + 0.5, "\(size)")
            }
        }
    }

    func testTheImageThatIsSentDrawsWithAnyNumberOfPhotos() throws {
        for photos in 0...3 {
            let images = NYEPackImages(photos: Array(NYEPackDemo.images.photos.prefix(photos)))
            let image = try XCTUnwrap(NYEPackCard.image(data: many, images: images, scale: 1))
            XCTAssertEqual(image.size.width, 390, accuracy: 1)
            XCTAssertGreaterThan(image.size.height, 400)
        }
    }

    func testNothingShowsInTheFeedWithoutAPack() {
        XCTAssertEqual(XLLayoutProbe.fittingSize(NYEPackSlot(), width: 393, size: .large).height, 0, accuracy: 0.5)
        let popup = NYEPackPopup(model: AppModel(), visit: 0, isFront: true, isShowing: .constant(false))
        XCTAssertEqual(XLLayoutProbe.fittingSize(popup, width: 393, size: .large).height, 0, accuracy: 0.5)
    }
}
