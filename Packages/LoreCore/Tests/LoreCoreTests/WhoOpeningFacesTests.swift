import XCTest
@testable import LoreCore

/// "Who was there?" opens with the right faces; the search finds contacts as fast as you type; the
/// contacts row shows only when it helps.
final class WhoOpeningFacesTests: XCTestCase {
    private func friend(_ id: String, _ name: String) -> SBFriend {
        SBFriend(id: id, username: id, displayName: name, avatarUrl: nil)
    }
    private func past(_ name: String, _ friend: SBFriend? = nil, nights: Int) -> WhoPastPerson {
        WhoPastPerson(name: name, friend: friend, nights: nights, lastDate: "2026-12-12")
    }
    private var sam: SBFriend { friend("sam", "Sam") }
    private var jake: SBFriend { friend("jake", "Jake") }
    private var maya: SBFriend { friend("maya", "Maya Fields") }
    private var ben: SBFriend { friend("ben", "Ben Wilson") }
    private let atSmalls = OverlapFriendSuggestion(friendId: "jake", name: "Jake", avatarUrl: nil, placeName: "Smalls",
                                                   timeMinutes: 80)
    private let nobody = WhoPeople(person: "", tagged: [])

    // MARK: The faces

    /// On the night's own page a tap puts someone on it and a second takes them off, account or name.
    func testAFaceTogglesOnAndOff() {
        let faces = [WhoFaceSuggestion(friend: sam), WhoFaceSuggestion(person: past("Leo", nights: 2))]
        var people = nobody
        faces.forEach { people.toggle($0) }
        XCTAssertEqual(people.tagged, [sam])
        XCTAssertEqual(people.pending, ["Leo"])
        XCTAssertTrue(faces.allSatisfy { $0.isOn(people) })
        faces.forEach { people.toggle($0) }
        XCTAssertEqual(people, nobody)
    }

    func testUsualThenOverlapThenContactsOnLoreThenAnyoneElse() {
        let faces = whoOpeningFaces(planJoiners: [ben], usual: [past("Sam", sam, nights: 3), past("Dev", nights: 2)],
                                    overlap: [atSmalls], contactsOnLore: [maya, sam],
                                    past: [past("Sam", sam, nights: 3), past("Leo", nights: 1)])
        XCTAssertEqual(faces.map(\.person.name), ["Ben Wilson", "Sam", "Dev", "Jake", "Maya Fields", "Leo"])
        XCTAssertEqual(faces.map(\.caption), ["joined your plan", nil, nil, "at Smalls too", "@maya", nil],
                       "someone here because of a number says whose account it is")
    }

    func testANewAccountStartsFromItsContactsOnLore() {
        let faces = whoOpeningFaces(usual: [], overlap: [], contactsOnLore: [maya, ben], past: [])
        XCTAssertEqual(faces.map(\.id), ["lore:maya", "lore:ben"])
    }

    func testSomeoneUsualWhoWasAtAStopShowsOnceAndSaysSo() {
        let faces = whoOpeningFaces(usual: [past("Jake", jake, nights: 4)], overlap: [atSmalls], contactsOnLore: [jake], past: [])
        XCTAssertEqual(faces.count, 1)
        XCTAssertEqual(faces.first?.caption, "at Smalls too")
    }

    func testBlockedPeopleNeverShow() {
        let faces = whoOpeningFaces(planJoiners: [ben], usual: [past("Sam", sam, nights: 3), past("Jake", nights: 2)],
                                    overlap: [atSmalls], contactsOnLore: [maya], past: [past("Sam", sam, nights: 3)],
                                    blockedIds: ["BEN", "sam", "jake", "maya"])
        XCTAssertTrue(faces.isEmpty, "nor a blocked account's name: \(faces)")
    }

    func testCappedAtTwoRows() {
        let many = (0..<20).map { friend("u\($0)", "P \($0)") }
        XCTAssertEqual(whoOpeningFaces(usual: [], overlap: [], contactsOnLore: many, past: []).count, 8)
    }

    func testEveryoneOnTheNightShowsOnceAndLit() {
        let faces = whoOpeningFaces(usual: [past("Sam", sam, nights: 3), past("Maya Fields", nights: 2)], overlap: [],
                                    contactsOnLore: [], past: [])
        let night = WhoPeople(person: "Sam, Maya Fields and Dev", tagged: [sam, maya])
        let shown = whoFacesWithNight(faces, people: night)
        XCTAssertEqual(shown.map(\.id), ["lore:sam", "lore:maya", "name:dev"], "Maya is the account, not the name too")
        XCTAssertTrue(shown.allSatisfy { $0.isOn(night) })
        XCTAssertEqual(shown.first?.label(added: true), "Sam, on Lore, added. Remove")
        XCTAssertEqual(shown.last?.label(added: false), "Dev, not on Lore yet, add")
        XCTAssertTrue(whoFacesToAdd(faces, people: night).isEmpty)
    }

    func testUsualPeopleStayWhoeverIsOnTheNight() {
        let nights = ["2026-12-05", "2026-12-12"].map {
            Evening(id: $0, title: "Dante", person: "Sam and Ava", date: $0, stopIds: [])
        }
        let usual = UsualPeople.people(evenings: nights, nightTags: [:], excludingNight: nil, nightDate: "2026-12-19")
        XCTAssertEqual(usual.map(\.name), ["Ava", "Sam"])
    }

    // MARK: The contacts row

    func testTheRowShowsOnlyWithoutAccessAndOnAThinList() {
        func row(_ a: WhoContactsRow.Access, _ n: Int, searching: Bool = false) -> WhoContactsRow? {
            WhoContactsRow.row(access: a, showing: n, searching: searching)
        }
        XCTAssertEqual(row(.notAsked, 0), .ask)
        XCTAssertEqual(row(.refused, 2), .settings)
        XCTAssertNil(row(.notAsked, 3), "there are people to tap already")
        XCTAssertNil(row(.refused, 8, searching: true))
        XCTAssertNil(row(.on, 0, searching: true))
        XCTAssertNil(row(.limited, 0))
        XCTAssertEqual(row(.limited, 8, searching: true), .addMore)
        XCTAssertEqual(WhoContactsRow.ask.title, "Search your contacts too")
    }

    // MARK: Contacts in the search

    func testTheIndexMatchesAsBefore() {
        let cards = ["Jenna Park", "Alex Jensen", "Zoë Adams", "Bob", ""].enumerated().map {
            WhoContact(id: "c\($0.offset)", name: $0.element, phone: "(555) 201-000\($0.offset)")
        }
        let index = WhoContactIndex(cards)
        for q in ["je", "JEN", "zoe", "zoë a", "jenna p", "park", "b", "@je", " ", "x"] {
            XCTAssertEqual(Set(index.matches(q).map { $0.entry.contact.id }),
                           Set(cards.filter { whoMatch(q, name: $0.name) != nil }.map(\.id)), q)
        }
        XCTAssertEqual(index.matches("je").map { $0.entry.contact.name }, ["Jenna Park", "Alex Jensen"])
    }

    /// A card whose number is on Lore is the account, under the name you know them by.
    func testAContactOnLoreShowsAsTheAccountAndBlockedOnesNot() {
        let index = WhoContactIndex([WhoContact(id: "c1", name: "Benji", phone: "(555) 201-0001"),
                                     WhoContact(id: "c2", name: "Benny", phone: "(555) 201-0002")])
        let r = whoSearch("benj", friends: [], past: [], index: index, accounts: ["c1": ben], onNight: nobody)
        XCTAssertEqual(r.onLore, [ben])
        XCTAssertTrue(r.contacts.isEmpty)
        let blocked = whoSearch("ben", friends: [ben], past: [], index: index, accounts: ["c1": ben], onNight: nobody,
                                blockedIds: ["ben"])
        XCTAssertTrue(blocked.onLore.isEmpty)
        XCTAssertEqual(blocked.contacts.map(\.id), ["c2"], "nor their card")
    }

    func testSearchingFiveThousandContacts() {
        let index = WhoContactIndex((0..<5_000).map {
            WhoContact(id: "c\($0)", name: "Person\($0) Last\($0)", phone: "555201\(1000 + $0)")
        })
        XCTAssertEqual(index.count, 5_000)
        let r = whoSearch("person", friends: [], past: [], index: index, onNight: nobody)
        XCTAssertEqual(r.contacts.count, 20, "a screenful; typing more narrows it")
    }

    // MARK: Editing a saved night

    func testNamesTakenOffOrMatchedAreGone() {
        let before = WhoPeople(person: "Theo, Dev and Leo", tagged: [])
        let after = WhoPeople(person: "Theo Lam and dev", tagged: [friend("theo", "Theo Lam")])
        XCTAssertEqual(whoNamesGone(before: before, after: after), ["Theo", "Leo"])
    }

    func testANameThatArrivedMeanwhileStays() {
        let opened = WhoPeople(person: "Dev and Leo", tagged: [])
        let edited = WhoPeople(person: "Dev", tagged: [])
        XCTAssertEqual(whoKeepingArrivals(edited, opened: opened, current: "Dev, Leo and Nia").pending, ["Dev", "Nia"])
    }
}
