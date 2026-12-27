import XCTest
@testable import LoreCore

/// Explore's people-first search: ranking, matched letters, the server filter, your nights and
/// places, and Recent.
final class PeopleSearchTests: XCTestCase {
    private let sam = SearchPerson(id: "1", username: "samokafor", displayName: "Sam Okafor")
    private let samira = SearchPerson(id: "2", username: "samira.h", displayName: "Samira Haddad")
    private let samLee = SearchPerson(id: "3", username: "samlee", displayName: "Sam Lee")
    private let jeremy = SearchPerson(id: "4", username: "jbot", displayName: "Jérémy Okafor")
    private let nia = SearchPerson(id: "5", username: "niabrooks", displayName: "Nia Brooks")
    private let exact = SearchPerson(id: "6", username: "sam", displayName: nil)
    private let jordan = SearchPerson(id: "7", username: "jordan_r", displayName: "Jordan Reyes-Castillo")

    func testRealNameFindsWhatUsernameSearchCannot() {
        // "okafor" finds Jérémy Okafor (@jbot) by his real name.
        let found = PeopleSearch.rank([nia, jeremy, sam], query: "okafor")
        // Both match "okafor" as a word of the display name; then by name.
        XCTAssertEqual(found.map(\.username), ["jbot", "samokafor"])
        XCTAssertEqual(PeopleSearch.rank([jordan], query: "castillo").map(\.id), ["7"], "a hyphenated surname is a word")
        XCTAssertEqual(PeopleSearch.rank([jeremy], query: "jeremy").map(\.id), ["4"], "accents are folded")
    }

    func testExactUsernameThenPrefixThenNameThenContains() {
        let found = PeopleSearch.rank([samira, nia, samLee, sam, exact], query: "sam")
        // Within the username-prefix tier, by name: "Sam Lee" < "Sam Okafor" < "Samira Haddad".
        XCTAssertEqual(found.map(\.username), ["sam", "samlee", "samokafor", "samira.h"])
        XCTAssertEqual(PeopleSearch.matchTier(exact, query: "@SAM"), 0, "a leading @ and case don't matter")
        XCTAssertEqual(PeopleSearch.matchTier(nia, query: "brooks"), 2)
        XCTAssertEqual(PeopleSearch.matchTier(nia, query: "abro"), 3)
        XCTAssertEqual(PeopleSearch.matchTier(nia, query: "a bro"), 4)
        XCTAssertNil(PeopleSearch.matchTier(nia, query: "zz"))
        XCTAssertNil(PeopleSearch.matchTier(nia, query: "  "))
    }

    func testPeopleYouFollowComeFirstWithinATier() {
        let found = PeopleSearch.rank([samira, samLee, sam], query: "sa", following: ["3"])
        XCTAssertEqual(found.map(\.id), ["3", "1", "2"])
    }

    func testBlockedAndDuplicatesAreDropped() {
        let found = PeopleSearch.rank([sam, sam, samira], query: "sam", excluding: ["2"])
        XCTAssertEqual(found.map(\.id), ["1"])
    }

    func testHighlightMarksTheMatchedLetters() throws {
        let text = "Jérémy Okafor"
        let r = try XCTUnwrap(PeopleSearch.highlight(in: text, query: "okaf"))
        XCTAssertEqual(String(text[r]), "Okaf")
        let accent = try XCTUnwrap(PeopleSearch.highlight(in: text, query: "jere"))
        XCTAssertEqual(String(text[accent]), "Jéré")
        XCTAssertNil(PeopleSearch.highlight(in: text, query: ""))
        XCTAssertEqual(PeopleSearch.highlight(in: "@samokafor", query: "@sam").map { String("@samokafor"[$0]) }, "sam")
    }

    func testServerFilterMatchesUsernameOrDisplayNameAndEscapes() {
        XCTAssertEqual(PeopleSearch.serverFilter("okafor"),
                       #"(username.ilike."*okafor*",display_name.ilike."*okafor*")"#)
        XCTAssertEqual(PeopleSearch.serverFilter(" @Sam Lee "),
                       #"(username.ilike."*Sam Lee*",display_name.ilike."*Sam Lee*")"#)
        // ILIKE wildcards are escaped, then the backslashes and quotes are escaped for PostgREST.
        XCTAssertEqual(PeopleSearch.serverFilter(#"a_b%c"#),
                       #"(username.ilike."*a\\_b\\%c*",display_name.ilike."*a\\_b\\%c*")"#)
        XCTAssertEqual(PeopleSearch.serverFilter(#"o"neil,(x)"#),
                       #"(username.ilike."*o\"neil,(x)*",display_name.ilike."*o\"neil,(x)*")"#)
        XCTAssertNil(PeopleSearch.serverFilter("***"))
        XCTAssertNil(PeopleSearch.serverFilter("@"))
    }

    func testPersonNameAndInitial() {
        XCTAssertEqual(exact.name, "sam")
        XCTAssertEqual(samira.name, "Samira Haddad")
        XCTAssertEqual(jeremy.initial, "J")
        XCTAssertEqual(SearchPerson(id: "x", username: "_99").initial, "9")
    }

    // MARK: Your nights and places

    func testNightsMatchTitleFirstThenPeopleAndStops() {
        let nights = [
            SearchNight(id: "a", title: "Last call at Smalls", person: "", date: "2026-12-01", stopNames: ["Smalls"]),
            SearchNight(id: "b", title: "Rooftop till sunrise", person: "Sam", date: "2026-12-06", stopNames: ["Westlight"]),
            SearchNight(id: "c", title: "Karaoke for Kemi", person: "Kemi", date: "2026-12-10", stopNames: ["Song Room"],
                        stopAreas: ["Koreatown"]),
            SearchNight(id: "d", title: "Sam's birthday", person: "", date: "2026-12-11", stopNames: []),
        ]
        XCTAssertEqual(LocalSearch.nights(nights, query: "sam").map(\.id), ["d", "b"])
        XCTAssertEqual(LocalSearch.nights(nights, query: "smalls").map(\.id), ["a"])
        XCTAssertEqual(LocalSearch.nights(nights, query: "korea").map(\.id), ["c"])
        XCTAssertEqual(LocalSearch.nights(nights, query: "o", limit: 2).count, 2)
        XCTAssertTrue(LocalSearch.nights(nights, query: "").isEmpty)
    }

    func testPlacesOnePerNamePrefixFirst() {
        let coord = ExploreCoordinate(latitude: 40.73, longitude: -73.98)
        let places = [
            SearchPlace(id: "1", name: "The Sampan Room", category: "Drinks"),
            SearchPlace(id: "2", name: "Sampan", category: "Dinner", area: "East Village", coordinate: coord),
            SearchPlace(id: "3", name: "sampan", category: "Dinner"),
            SearchPlace(id: "4", name: "Westlight", category: "Drinks", area: "Williamsburg"),
        ]
        XCTAssertEqual(LocalSearch.places(places, query: "sampan").map(\.id), ["2", "1"])
        XCTAssertEqual(LocalSearch.places(places, query: "williams").map(\.id), ["4"])
        XCTAssertEqual(places[1].metaLine, "Dinner · East Village · shows on the map")
        XCTAssertEqual(places[0].metaLine, "Drinks")
    }

    /// Typing a bar Explore shows found nothing, and offered to invite the bar.
    func testExploresOwnPlacesAreFound() {
        let spot = ExploreCoordinate(latitude: 40.7407, longitude: -74.0080)
        let night = ExploreRoute(id: "n", kind: .friend, ownerId: "sam", ownerDisplayName: "Sam", title: "Friday",
                                 nightDate: "2026-12-18", stops: [ExploreStop(name: "Le Bain", coordinate: spot)])
        let rec = NightRecommendation(id: "attaboy", name: "Attaboy", neighborhood: "Lower East Side", address: "134 Eldridge St",
                                      category: .cocktailBar, collections: [], blurb: "No menu.")
        let places = LocalSearch.explorePlaces(
            friends: ExploreFriendPlace.make([night], in: nil),
            popular: [.init(name: "Le Bain", coordinate: spot, area: "Meatpacking", category: "Drinks"),
                      .init(name: "Westlight", coordinate: spot, area: "Williamsburg", category: "Drinks")],
            picks: [rec])
        XCTAssertEqual(LocalSearch.places(places, query: "le bain").map(\.coordinate), [spot], "once, with its spot")
        XCTAssertEqual(LocalSearch.places(places, query: "westl").map(\.name), ["Westlight"])
        XCTAssertEqual(LocalSearch.places(places, query: "attaboy").first?.metaLine, "Cocktails · Lower East Side")
        XCTAssertEqual(LocalSearch.places(places, query: "smalls").map(\.area), ["West Village"], "Lore's own venues")
        XCTAssertEqual(Set(places.map(\.id)).count, places.count)
        // Yours come first, as yours.
        let mine = SearchPlace(id: "mine", name: "Le Bain", category: "Drinks")
        XCTAssertEqual(LocalSearch.places([mine] + places, query: "le bain").map(\.id), ["mine"])
    }

    // MARK: Recent

    func testRecentIsNewestFirstWithoutDuplicates() {
        var list: [RecentSearch] = []
        list = RecentSearches.adding(.query("rooftop"), to: list)
        list = RecentSearches.adding(.person(id: "1", username: "samokafor", displayName: "Sam Okafor", avatarURL: nil), to: list)
        list = RecentSearches.adding(.place(name: "Bar Pisellino", meta: "Place · West Village", latitude: nil, longitude: nil), to: list)
        list = RecentSearches.adding(.query("Rooftop"), to: list)
        XCTAssertEqual(list.map(\.id), ["query:rooftop", "place:bar pisellino", "person:1"])
        XCTAssertEqual(RecentSearches.adding(.query("r"), to: list), list, "a one-letter query isn't kept")
    }

    func testRecentKeepsAtMostEight() {
        var list: [RecentSearch] = []
        for i in 0..<12 { list = RecentSearches.adding(.query("query \(i)"), to: list) }
        XCTAssertEqual(list.count, RecentSearches.limit)
        XCTAssertEqual(list.first, .query("query 11"))
    }

    func testRecentRoundTripsAndDropsBlockedPeople() {
        let list: [RecentSearch] = [
            .person(id: "1", username: "samokafor", displayName: "Sam Okafor", avatarURL: "https://example.test/a.jpg"),
            .person(id: "2", username: "devp", displayName: nil, avatarURL: nil),
            .query("okafor"),
            .place(name: "Smalls", meta: "Place · West Village", latitude: 40.7346, longitude: -74.0027),
        ]
        XCTAssertEqual(RecentSearches.decode(RecentSearches.encode(list)), list)
        XCTAssertEqual(RecentSearches.decode(nil), [])
        XCTAssertEqual(RecentSearches.decode(Data("nope".utf8)), [])
        XCTAssertEqual(RecentSearches.removingBlocked(list, blocked: ["2"]).count, 3)
    }
}
