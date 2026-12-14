import XCTest
@testable import LoreCore

/// The shared night page's contributions: decoding `shared_night_contributions`, who is labelled,
/// when "Add yours" shows, the line's rules, where an added stop goes on the route, and removing.
final class NightContributionsTests: XCTestCase {
    private func plain(_ s: String) -> String { s.replacingOccurrences(of: "\u{00A0}", with: " ") }

    private let json = """
    {"night_id":"n1","owner_id":"OWNER","role":"tagged","owner_line":null,
     "photos":[{"id":"p1","url":"https://x/1.jpg","stop_id":null,"user_id":"owner","name":"Riley Owner","mine":false,"can_remove":false,"created_at":"2026-11-01T01:00:00Z"},
               {"id":"p2","url":"https://x/2.jpg","user_id":"me","name":"Sam Okafor","mine":true,"can_remove":true}],
     "lines":[{"id":"l1","user_id":"ben","name":"Ben Ito","body":"the cab driver who sang ABBA","mine":false,"can_remove":false}],
     "stops":[{"id":"s1","user_id":"ben","name":"Ben Ito","place":"Joe's Pizza","area":"Greenwich Village","time_minutes":150,"mine":false,"can_remove":false}],
     "nudgeable":2}
    """

    func testDecodesTheServersShape() throws {
        let c = try JSONDecoder().decode(NightContributions.self, from: Data(json.utf8))
        XCTAssertEqual(c.nightId, "n1")
        XCTAssertEqual(c.role, .tagged)
        XCTAssertNil(c.ownerLine)
        XCTAssertEqual(c.photos.map(\.id), ["p1", "p2"])
        XCTAssertNil(c.photos[1].stopId)
        XCTAssertEqual(c.contributedPhotos.map(\.id), ["p2"], "owner ids compare case-insensitively")
        XCTAssertEqual(c.lines.first?.body, "the cab driver who sang ABBA")
        XCTAssertEqual(c.stops.first?.timeMinutes, 150)
        XCTAssertEqual(c.nudgeable, 2)
        XCTAssertTrue(c.iHaveAdded)
        XCTAssertEqual(c.photosLeft, nightContributionPhotoMax - 1)
    }

    func testDecodesAnEmptyOrOddReply() throws {
        let c = try JSONDecoder().decode(NightContributions.self,
                                         from: Data(#"{"night_id":"n","owner_id":"o","role":"someone"}"#.utf8))
        XCTAssertEqual(c.role, .viewer, "an unknown role can only read")
        XCTAssertTrue(c.photos.isEmpty && c.lines.isEmpty && c.stops.isEmpty)
        XCTAssertEqual(c.nudgeable, 0)
        XCTAssertFalse(c.iHaveAdded)
    }

    func testLabels() {
        XCTAssertEqual(contributorLabel(name: "Sam Okafor", mine: false), "Sam")
        XCTAssertEqual(contributorLabel(name: "Sam Okafor", mine: true), "You")
        XCTAssertEqual(contributorLabel(name: "  ", mine: false), "Someone")
        let line = NightContribLine(id: "l", userId: "b", name: "Ben Ito", body: "x")
        XCTAssertEqual(contributionLineAttribution(line), "\u{2014} Ben")
    }

    func testTheGridNamesPhotosOnlyWhenSeveralPeopleAdded() {
        let one = [NightContribPhoto(id: "1", url: "u", userId: "a", name: "A"),
                   NightContribPhoto(id: "2", url: "u", userId: "A", name: "A")]
        XCTAssertFalse(contributionGridShowsLabels(one))
        XCTAssertNil(contributionPhotoCountDetail(one))
        let two = one + [NightContribPhoto(id: "3", url: "u", userId: "b", name: "B")]
        XCTAssertTrue(contributionGridShowsLabels(two))
        XCTAssertEqual(contributionPhotoCountDetail(two), "from both of you")
        let four = two + [NightContribPhoto(id: "4", url: "u", userId: "c", name: "C"),
                          NightContribPhoto(id: "5", url: "u", userId: "d", name: "D")]
        XCTAssertEqual(contributionPhotoCountDetail(four), "from all 4")
    }

    func testAddYoursShowsToTaggedPeopleUntilTheyAddSomething() {
        let fresh = NightContributions(nightId: "n", ownerId: "o", role: .tagged)
        XCTAssertTrue(showsAddYours(fresh))
        let added = NightContributions(nightId: "n", ownerId: "o", role: .tagged,
                                       lines: [NightContribLine(id: "l", userId: "me", name: "Me", body: "x", mine: true)])
        XCTAssertFalse(showsAddYours(added))
        XCTAssertFalse(showsAddYours(NightContributions(nightId: "n", ownerId: "o", role: .owner)))
        XCTAssertFalse(showsAddYours(NightContributions(nightId: "n", ownerId: "o", role: .viewer)))
        XCTAssertFalse(showsAddYours(nil), "before the migration, or while loading: nothing")
        XCTAssertEqual(addYoursLine(fresh, ownerName: "Sam Okafor"), "Sam started it. What do you remember?")
        XCTAssertEqual(AddYoursItem.allCases.map(\.title), ["Photos", "Your line", "A stop we missed"])
        XCTAssertTrue(addYoursFootnote(ownerName: "Sam Okafor").contains("Sam can remove anything on it"))
    }

    /// The Add yours line invites; it never says your side is missing (docs/emotion-guardrails.md).
    func testAddYoursLineInvitesAndNeverSaysMissing() {
        let fresh = NightContributions(nightId: "n", ownerId: "o", role: .tagged)
        let others = NightContributions(nightId: "n", ownerId: "o", role: .tagged, lines: [
            NightContribLine(id: "a", userId: "sam", name: "Sam", body: "x", mine: false),
            NightContribLine(id: "b", userId: "ben", name: "Ben", body: "y", mine: false),
        ])
        XCTAssertEqual(addYoursLine(others, ownerName: "Sam Okafor"), "It's filling in. What do you remember?")
        XCTAssertEqual(addYoursLine(fresh, ownerName: ""), "What do you remember?")
        for line in [addYoursLine(fresh, ownerName: "Sam Okafor"), addYoursLine(fresh, ownerName: ""),
                     addYoursLine(others, ownerName: "Sam Okafor")] {
            XCTAssertFalse(line.lowercased().contains("missing"), line)
        }
    }

    func testTheLineIsOneLineAndCapped() {
        XCTAssertEqual(contributionLineTyped("a\nb"), "a b")
        XCTAssertEqual(contributionLineTyped(String(repeating: "x", count: 200)).count, nightContributionLineMax)
        XCTAssertEqual(contributionLineTyped(String(repeating: "🪩", count: 130)).count, 120, "an emoji is one character")
        XCTAssertEqual(contributionLineSaved("  the cab driver\nwho sang ABBA  "), "the cab driver who sang ABBA")
        XCTAssertNil(contributionLineSaved(" \n "))
        XCTAssertEqual(contributionLineCounter("hello"), "5/120")
    }

    func testStartersComeFromTheNightItself() {
        let s = contributionLineStarters(endMinutes: 3 * 60 + 5, stops: ["Lucien", "Insa"], friends: ["Ben"])
        XCTAssertEqual(s, ["Out until 3:05 AM because\u{2026}", "At Insa, \u{2026}", "Ben\u{2026}",
                           "Quote of the night: \u{201C}"])
        let early = contributionLineStarters(endMinutes: 23 * 60, stops: [], friends: [])
        XCTAssertEqual(early, ["Quote of the night: \u{201C}"], "an 11 PM end isn't a story")
        let afterSeven = contributionLineStarters(endMinutes: 7 * 60 + 30, stops: [], friends: [])
        XCTAssertEqual(afterSeven, ["Quote of the night: \u{201C}"], "7:30 AM is the next day, not the night")
    }

    func testAddedStopsGoOnTheRouteByTime() {
        let pizza = NightContribStop(id: "a1", userId: "b", name: "Ben", place: "Late Pizza", timeMinutes: 60)
        let drinks = NightContribStop(id: "a2", userId: "b", name: "Ben", place: "Bar", timeMinutes: 20 * 60)
        let somewhere = NightContribStop(id: "a3", userId: "b", name: "Ben", place: "Somewhere")
        // Lucien 7:30 PM, Dante 10 PM, Insa 11:45 PM, Joe's 2:30 AM.
        let own: [Int?] = [19 * 60 + 30, 22 * 60, 23 * 60 + 45, 150]
        XCTAssertEqual(sharedRoute(ownTimes: own, added: [somewhere, pizza, drinks]),
                       [.own(0), .added(drinks), .own(1), .own(2), .added(pizza), .own(3), .added(somewhere)])
        XCTAssertEqual(sharedRoute(ownTimes: own, added: []), [.own(0), .own(1), .own(2), .own(3)])
        let late = NightContribStop(id: "a4", userId: "b", name: "Ben", place: "Diner", timeMinutes: 5 * 60)
        XCTAssertEqual(sharedRoute(ownTimes: own, added: [late]).last, .added(late), "5 AM is after 2:30 AM")
        XCTAssertEqual(sharedRoute(ownTimes: [nil, 22 * 60], added: [drinks]), [.own(0), .added(drinks), .own(1)],
                       "an own stop with no time keeps its place")
    }

    func testAnAddedStopSaysWhoAddedIt() {
        let s = NightContribStop(id: "a", userId: "b", name: "Ben Ito", place: "Joe's Pizza",
                                 area: "Greenwich Village", timeMinutes: 150)
        XCTAssertEqual(plain(addedStopMeta(s)), "2:30 AM · Greenwich Village · Added by Ben")
        let mine = NightContribStop(id: "a", userId: "me", name: "Me", place: "X", mine: true)
        XCTAssertEqual(addedStopMeta(mine), "Added by you")
    }

    func testRemovingSaysWhatHappens() {
        let theirs = removeContributionPrompt(kind: .photo, authorName: "Sam Okafor", mine: false)
        XCTAssertEqual(theirs.title, "Remove Sam's photo?")
        XCTAssertEqual(theirs.message, "It goes from your night for everyone. Sam isn't told.")
        XCTAssertEqual(removeContributionPrompt(kind: .line, authorName: "x", mine: true).title, "Remove your line?")
        XCTAssertEqual(NightContributionKind.stop.rawValue, "stop", "remove_shared_night_contribution's p_kind")
    }

    func testErrorMessages() {
        XCTAssertTrue(contributionErrorMessage("photo_limit").contains("30"))
        XCTAssertTrue(contributionErrorMessage("ERROR: stop_limit").contains("10"))
        XCTAssertEqual(contributionErrorMessage("not_tagged_on_this_night"),
                       "You're no longer tagged on this night, so you can't add to it.")
        XCTAssertEqual(contributionErrorMessage("boom"), "Couldn't add it. Try again.")
    }
}
