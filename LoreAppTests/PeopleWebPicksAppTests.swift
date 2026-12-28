import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The People web picks on the app side (PeopleWebView.swift): the turn's clock stops and starts
/// without a jump, names are measured once per change, and the screenshot fixtures give Sam a
/// face from your latest night together. Offline: nothing loads.
final class PeopleWebPicksAppTests: XCTestCase {

    // MARK: - The turn's clock

    func testClockOnlyCountsWhileTurning() {
        let start = Date(timeIntervalSince1970: 1_000)
        var clock = PeopleOrbitClock()
        XCTAssertEqual(clock.elapsed(at: start), 0)
        clock.set(running: true, now: start)
        XCTAssertEqual(clock.elapsed(at: start.addingTimeInterval(10)), 10, accuracy: 0.0001)
        // A card opens at 10 s: every face stays where it was, however long it's open.
        clock.set(running: false, now: start.addingTimeInterval(10))
        XCTAssertEqual(clock.elapsed(at: start.addingTimeInterval(500)), 10, accuracy: 0.0001)
        // Closed at 500 s: it carries on from 10, not from 500.
        clock.set(running: true, now: start.addingTimeInterval(500))
        XCTAssertEqual(clock.elapsed(at: start.addingTimeInterval(505)), 15, accuracy: 0.0001)
        // Asking to run while running changes nothing; a clock never goes backwards.
        clock.set(running: true, now: start.addingTimeInterval(505))
        XCTAssertEqual(clock.elapsed(at: start.addingTimeInterval(506)), 16, accuracy: 0.0001)
        XCTAssertEqual(clock.elapsed(at: start.addingTimeInterval(400)), 10, accuracy: 0.0001)
    }

    // MARK: - Names, measured

    private func row(_ id: String, _ name: String, _ nights: Int, kind: PeopleRowKind = .lore) -> PeopleRow {
        PeopleRow(id: id, userId: kind == .notOnLore ? nil : id, name: name, kind: kind, nightsTogether: nights)
    }

    func testNamesAreMeasuredWithTheirCounts() throws {
        let memory = PeopleWebFrameMemory()
        let people = [row("u-ben", "Ben Wilson", 12), row("u-nina", "Nina", 1),
                      row("name:maya", "Maya", 3, kind: .notOnLore)]
        let own = memory.labels(for: people, isOwn: true, privateCount: 0, typeSize: .large)
        let ben = try XCTUnwrap(own.first { $0.id == "u-ben" })
        let nina = try XCTUnwrap(own.first { $0.id == "u-nina" })
        let maya = try XCTUnwrap(own.first { $0.id == "name:maya" })
        XCTAssertGreaterThan(ben.width, nina.width, "\"Ben 12\" is wider than \"Nina\"")
        XCTAssertGreaterThan(ben.height, 0)
        // The fonts the web draws with (`.lab`): the name in the system sans 12.5 semibold, the
        // count in DM Mono 11 four points after it, and "Invite" under the name at 11.5. Each line
        // is its font's line height, rounded up.
        let traits = UITraitCollection(preferredContentSizeCategory: .large)
        let metrics = UIFontMetrics(forTextStyle: .caption1)
        let nameFont = metrics.scaledFont(for: .systemFont(ofSize: 12.5, weight: .semibold), compatibleWith: traits)
        let inviteFont = metrics.scaledFont(for: .systemFont(ofSize: 11.5, weight: .semibold), compatibleWith: traits)
        let countFont = metrics.scaledFont(for: UIFont(name: Facelift.FontName.mono, size: 11)
                                           ?? .monospacedSystemFont(ofSize: 11, weight: .regular), compatibleWith: traits)
        func width(_ s: String, _ f: UIFont) -> Double { Double(ceil((s as NSString).size(withAttributes: [.font: f]).width)) }
        XCTAssertEqual(ben.height, Double(ceil(nameFont.lineHeight)), accuracy: 0.01)
        XCTAssertEqual(maya.height, Double(ceil(nameFont.lineHeight) + ceil(inviteFont.lineHeight)), accuracy: 0.01,
                       "Maya over Invite: a name line and a smaller Invite line")
        XCTAssertGreaterThan(maya.height, ben.height, "two lines take more room than one")
        // The name and the count sit side by side, never on top of each other: the label is at
        // least as wide as both with the gap between.
        XCTAssertGreaterThanOrEqual(ben.width, width("Ben", nameFont) + 4 + width("12", countFont))
        XCTAssertTrue(maya.roomy)
        XCTAssertNil(own.first { $0.id == PeopleWebLabels.privateCaptionId })

        // Someone else's web: no counts, and the private bubble's caption.
        let theirs = memory.labels(for: people, isOwn: false, privateCount: 3, typeSize: .large)
        XCTAssertLessThan(try XCTUnwrap(theirs.first { $0.id == "u-ben" }).width, ben.width)
        XCTAssertNotNil(theirs.first { $0.id == PeopleWebLabels.privateCaptionId })
    }

    func testNamesStopGrowingPastXXLarge() {
        let memory = PeopleWebFrameMemory()
        let people = [row("u-ben", "Ben", 12)]
        let xxl = memory.labels(for: people, isOwn: true, privateCount: 0, typeSize: .xxLarge)
        let huge = memory.labels(for: people, isOwn: true, privateCount: 0, typeSize: .accessibility5)
        XCTAssertEqual(xxl, huge, "the web caps its names at xxLarge")
        let small = memory.labels(for: people, isOwn: true, privateCount: 0, typeSize: .small)
        XCTAssertLessThan(small[0].width, xxl[0].width)
    }

    // MARK: - A friend's shared web

    /// Your nights with Sam from your own library: each night once, newest first, with who you
    /// tagged (names from their circle when it has them). Ids nobody has are skipped.
    func testSharedNightsFromYourLibrary() {
        let db = ProfileShots.rileyDatabase
        let members = [CircleMember(userId: ProfileShots.jordanId, username: "jordan_r", displayName: "Jordan R.",
                                    nightsTogether: 1, weight: 1)]
        let built = friendSharedNights(ids: ["n5", "N1", "n1", "missing"], posts: [], db: db, members: members,
                                       showScores: true)
        XCTAssertEqual(built.rows.map(\.id), ["n1", "n5"], "newest first, each once")
        XCTAssertEqual(built.nights.count, 2)
        let people = PeopleSharedWeb.people(on: built.nights, me: ProfileShots.rileyId, friend: ProfileShots.samId)
        XCTAssertEqual(people.map(\.id), [ProfileShots.jordanId], "Sam is the friend; Jordan came along on n5")
        XCTAssertEqual(people.first?.name, "Jordan R.", "the circle's name")
    }

    // MARK: - Opens on the web, the list a small button away (Noah and Ben, Dec 28)

    @MainActor private func own(_ people: OwnPeople, follows: [OwnLorePerson] = [], tier: WebTier) -> some View {
        OwnPeopleSection(model: OwnPeopleModel(userId: ProfileShots.rileyId, fixture: people, fixtureFollows: follows),
                         me: CircleOwner(id: ProfileShots.rileyId, firstName: "Riley", initial: "R", avatarURL: nil),
                         nights: [], tier: tier, onOpenProfile: { _ in }, onLogNight: {})
    }

    @MainActor private func friends(_ circle: CirclePayload) -> some View {
        FriendPeopleSection(circle: circle, loaded: true,
                            owner: CircleOwner(id: ProfileShots.samId, firstName: "Sam", initial: "S", avatarURL: nil),
                            myId: ProfileShots.rileyId, isPreview: true, onOpenProfile: { _ in }, onOpenOwnProfile: {})
    }

    @MainActor func testYoursAndTheirsOpenOnTheWebWithTheListButton() throws {
        for screen in [AnyView(own(PeopleListShots.one, tier: .twoOfYou)), AnyView(own(PeopleListShots.three, tier: .table)),
                       AnyView(own(PeopleListShots.eight, tier: .orbit)), AnyView(friends(PeopleListShots.samCircle))] {
            try ScreenElements.read(screen) { elements in
                XCTAssertNotNil(ScreenElements.button("List", in: elements), "\(ScreenElements.labels(elements))")
                XCTAssertNil(ScreenElements.button("Web", in: elements))
            }
        }
    }

    /// The names on the web stop growing at XXL, so the largest sizes open on the list instead.
    @MainActor func testAccessibilityTextOpensOnTheListWithTheWebAButtonAway() throws {
        for screen in [AnyView(own(PeopleListShots.eight, tier: .orbit)), AnyView(friends(PeopleListShots.samCircle))] {
            try ScreenElements.read(screen, size: .accessibility2) { elements in
                XCTAssertNotNil(ScreenElements.button("Web", in: elements), "\(ScreenElements.labels(elements))")
            }
        }
    }

    @MainActor func testWithNobodyThereIsALineNeverABlank() throws {
        let nobody = OwnPeople(userId: ProfileShots.rileyId, lore: [], notOnLore: [])
        try ScreenElements.read(own(nobody, tier: .twoOfYou)) { elements in
            XCTAssertTrue(ScreenElements.labels(elements).contains(PeopleListCopy.emptyTitle))
            XCTAssertNil(ScreenElements.button("List", in: elements), "nothing to list")
        }
        try ScreenElements.read(own(nobody, follows: PeopleListShots.threeFollows, tier: .twoOfYou)) { elements in
            XCTAssertTrue(ScreenElements.labels(elements).contains { $0.hasPrefix("Dana") }, "\(ScreenElements.labels(elements))")
        }
        try ScreenElements.read(friends(CirclePayload(userId: ProfileShots.samId, members: [], edges: [], privateCount: 0))) { elements in
            XCTAssertTrue(ScreenElements.labels(elements).contains(FriendProfileCopy.noPeople))
        }
    }

    // MARK: - Fonts

    /// The upright Gelasio the mockups use for numbers and names is bundled and loads.
    func testUprightGelasioIsBundled() {
        XCTAssertTrue(Facelift.FontName.isAvailable(Facelift.FontName.serifSemiBold))
        XCTAssertNotNil(Bundle.main.url(forResource: "Gelasio-SemiBold.ttf", withExtension: nil))
    }

    // MARK: - Screenshot fixtures

    /// Sam has no profile photo, and you tagged him on the WV Holiday Bar Crawl (n1), which has
    /// photos: his face is that night's cover.
    func testSamsFaceIsTheLatestNightTogether() {
        let db = ProfileShots.rileyDatabase
        let photos = ProfileShots.rileyFixture.photosByNight
        let grouped = PeopleFacePhoto.nightsByPerson(db.evenings.values.map { ev in
            (id: ev.id, date: ev.date, title: ev.title, tagged: (db.nightTags[ev.id] ?? []).map(\.friend.id))
        }, photos: photos)
        let sam = PeopleRow(id: ProfileShots.samId, userId: ProfileShots.samId, name: "Sam Okafor", kind: .lore,
                            nightsTogether: 4)
        let face = PeopleFacePhoto.face(for: sam, nights: grouped[ProfileShots.samId.lowercased()] ?? [])
        guard case .nightPhoto(let url, let nightId) = face else {
            return XCTFail("Sam should have a night photo face, got \(face)")
        }
        XCTAssertEqual(nightId, "n1")
        XCTAssertEqual(url, photos["n1"]?.first)
    }
}
