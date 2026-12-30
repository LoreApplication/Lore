import XCTest
@testable import LoreCore

/// The invite loop's pure rules (InviteLoop.swift): usual people, overlap suggestions, the share
/// link, claim and ask rules, expiry, once per night, tokens, and the Instagram Story keys.
/// Example people are Sam, Ava, Jake and Jules. Offline: no network, no Supabase.
final class InviteLoopTests: XCTestCase {

    static let sam = SBFriend(id: "00000000-0000-4000-8000-00000000005a", username: "sampark",
                              displayName: "Sam Park", avatarUrl: nil)
    static let ava = SBFriend(id: "00000000-0000-4000-8000-0000000000a1", username: "avab",
                              displayName: "Ava Brooks", avatarUrl: nil)
    static let jake = SBFriend(id: "00000000-0000-4000-8000-0000000000e1", username: "jake",
                               displayName: "Jake", avatarUrl: nil)

    private func night(_ id: String, _ date: String, person: String = "") -> Evening {
        Evening(id: id, title: "Night \(id)", person: person, date: date, stopIds: [])
    }

    private func tags(_ friends: SBFriend...) -> [NightTag] { friends.map { NightTag(friend: $0, stopId: nil) } }

    // MARK: Usual people

    func testUsualPeopleAreWhoWasOnYourLatestNights() throws {
        let nights = [night("n1", "2026-12-12"), night("n2", "2026-12-05"), night("n3", "2026-11-28"),
                      night("new", "2026-12-19")]
        let t: [String: [NightTag]] = ["n1": tags(Self.sam, Self.ava), "n2": tags(Self.sam, Self.ava),
                                       "n3": tags(Self.sam, Self.ava, Self.jake)]
        let s = try XCTUnwrap(UsualPeople.suggestion(evenings: nights, nightTags: t, excludingNight: "new",
                                                     nightDate: "2026-12-19", onNight: WhoPeople(person: "", tagged: [])))
        // Same count and recency: by name.
        XCTAssertEqual(s.firstNames, ["Ava", "Sam"], "Jake was on only one of them")
        XCTAssertEqual(s.title, "Ava and Sam again?")
        XCTAssertEqual(s.detail, "your last 3 nights out")
        XCTAssertEqual(s.addTitle, "Add both")
        XCTAssertEqual(s.addLabel(added: false), "Add Ava and Sam")
        XCTAssertTrue(s.notOnLore.isEmpty)
    }

    func testNamesFromTheWithTextCountAndAreOfferedASend() throws {
        let nights = [night("n1", "2026-12-12", person: "Sam"), night("n2", "2026-12-05", person: "Sam")]
        let t: [String: [NightTag]] = ["n1": tags(Self.ava), "n2": tags(Self.ava)]
        let s = try XCTUnwrap(UsualPeople.suggestion(evenings: nights, nightTags: t, excludingNight: nil,
                                                     nightDate: "2026-12-19", onNight: WhoPeople(person: "", tagged: [])))
        XCTAssertEqual(Set(s.firstNames), ["Sam", "Ava"])
        XCTAssertEqual(s.notOnLore.map(\.name), ["Sam"], "Sam isn't on Lore: a quiet Send")
        XCTAssertEqual(notOnLoreSendLine(["Sam"]), "Sam isn't on Lore yet. Send the night and they can add their side.")
        XCTAssertEqual(notOnLoreSendLine(["Sam Park", "Jules"]),
                       "Sam and Jules aren't on Lore yet. Send the night and they can add their side.")
    }

    func testANewUserGetsNoUsualPeople() {
        XCTAssertNil(UsualPeople.suggestion(evenings: [night("new", "2026-12-19")], nightTags: [:],
                                            excludingNight: "new", nightDate: "2026-12-19",
                                            onNight: WhoPeople(person: "", tagged: [])))
        // One past night with Sam isn't "usual" yet.
        XCTAssertNil(UsualPeople.suggestion(evenings: [night("n1", "2026-12-12")], nightTags: ["n1": tags(Self.sam)],
                                            excludingNight: nil, nightDate: "2026-12-19",
                                            onNight: WhoPeople(person: "", tagged: [])))
    }

    func testPeopleAlreadyOnTheNightAndOldOrLaterNightsAreLeftOut() {
        let nights = [night("n1", "2026-12-12"), night("n2", "2026-12-05"),
                      night("old1", "2025-06-01"), night("old2", "2025-05-01"),
                      night("later1", "2027-01-05"), night("later2", "2027-01-06")]
        let t: [String: [NightTag]] = ["n1": tags(Self.sam), "n2": tags(Self.sam),
                                       "old1": tags(Self.jake), "old2": tags(Self.jake),
                                       "later1": tags(Self.ava), "later2": tags(Self.ava)]
        XCTAssertNil(UsualPeople.suggestion(evenings: nights, nightTags: t, excludingNight: nil, nightDate: "2026-12-19",
                                            onNight: WhoPeople(person: "", tagged: [Self.sam])),
                     "Sam is on the night already; Jake's nights are too old; Ava's are after this one")
    }

    func testNotInARowReadsWithoutACount() throws {
        let nights = [night("n1", "2026-12-12"), night("n2", "2026-12-05"), night("n3", "2026-11-28")]
        let t: [String: [NightTag]] = ["n1": tags(Self.sam), "n3": tags(Self.sam)]
        let s = try XCTUnwrap(UsualPeople.suggestion(evenings: nights, nightTags: t, excludingNight: nil,
                                                     nightDate: "2026-12-19", onNight: WhoPeople(person: "", tagged: [])))
        XCTAssertEqual(s.title, "Sam again?")
        XCTAssertEqual(s.detail, "out with you lately")
        XCTAssertEqual(s.addTitle, "Add")
    }

    func testAtMostThreeMostOftenFirst() throws {
        let theo = SBFriend(id: "00000000-0000-4000-8000-0000000000c1", username: "theo", displayName: "Theo", avatarUrl: nil)
        let nights = (1...5).map { night("n\($0)", "2026-12-1\($0)") }
        var t: [String: [NightTag]] = [:]
        for n in nights { t[n.id] = tags(Self.sam, Self.ava, Self.jake, theo) }
        t["n1"] = tags(Self.ava, Self.jake, theo)   // Sam missed the oldest
        let s = try XCTUnwrap(UsualPeople.suggestion(evenings: nights, nightTags: t, excludingNight: nil,
                                                     nightDate: "2026-12-19", onNight: WhoPeople(person: "", tagged: [])))
        XCTAssertEqual(s.people.count, 3)
        XCTAssertFalse(s.firstNames.contains("Sam"), "Sam was on fewer of them")
        XCTAssertEqual(s.addTitle, "Add all")
    }

    // MARK: Overlap

    private func display(people: [OverlapPerson], stops: [OverlapStop]) -> SharedNightDisplay {
        SharedNightDisplay(meId: "me", title: "WV Holiday Bar Crawl", date: "2026-12-19", people: people,
                           anonymousCount: 0, stops: stops)
    }

    func testAFriendWhoLoggedAStopWithYouIsSuggested() {
        let d = display(people: [OverlapPerson(id: "me", name: "Noah", isMe: true),
                                 OverlapPerson(id: "jake", name: "Jake Moreno")],
                        stops: [OverlapStop(id: "1", name: "Bar Pisellino", timeMinutes: 21 * 60 + 10, peopleIds: ["me"]),
                                OverlapStop(id: "3", name: "Smalls", timeMinutes: 80, peopleIds: ["me", "jake"])])
        let s = overlapFriendSuggestions(d, taggedIds: [])
        XCTAssertEqual(s.map(\.title), ["Jake was at Smalls too"])
        XCTAssertEqual(s.first?.detail, "logged Smalls · about 1 AM")
        XCTAssertEqual(s.first?.addLabel(added: false), "Add Jake")
    }

    func testOverlapNeverSuggestsPrivateCopiesUntaggedOnlyTaggedOrBlockedPeople() {
        let d = display(people: [OverlapPerson(id: "me", name: "Noah", isMe: true),
                                 OverlapPerson(id: "jules", name: "Jules", isPrivateCopy: true),
                                 OverlapPerson(id: "ava", name: "Ava", hasOwnNight: false),
                                 OverlapPerson(id: "sam", name: "Sam"),
                                 OverlapPerson(id: "jake", name: "Jake"),
                                 OverlapPerson(id: "ben", name: "Ben")],
                        stops: [OverlapStop(id: "1", name: "Smalls", timeMinutes: 80,
                                            peopleIds: ["me", "jules", "ava", "sam", "jake"]),
                                OverlapStop(id: "2", name: "Home", peopleIds: ["me", "ben"], isPrivatePlace: true)])
        let s = overlapFriendSuggestions(d, taggedIds: ["SAM"], blockedIds: ["jake"])
        XCTAssertTrue(s.isEmpty, "private copy, tagged-only, already tagged, blocked, and a private place: \(s)")
    }

    func testAboutHour() {
        XCTAssertEqual(aboutHour(80), "1 AM")
        XCTAssertEqual(aboutHour(21 * 60 + 40), "10 PM")
        XCTAssertEqual(aboutHour(23 * 60 + 50), "midnight")
        XCTAssertEqual(aboutHour(12 * 60), "noon")
    }

    // MARK: Layout

    func testTheShareOptionIsBigOnlyWithNobodyToSuggest() {
        let first = WhoSuggestionLayout(faceCount: 0)
        XCTAssertTrue(first.isFirstTime)
        XCTAssertEqual(first.shareTitle, "Share the night")
        let back = WhoSuggestionLayout(faceCount: 3)
        XCTAssertFalse(back.isFirstTime)
        XCTAssertEqual(back.shareTitle, "Anyone else? Share the night")
        XCTAssertEqual(WhoSuggestionLayout.withLine(["Sam Park", "Ava", "Jake"]), "with Sam, Ava and Jake")
        XCTAssertNil(WhoSuggestionLayout.withLine([]))
    }

    // MARK: The share link

    func testTheShareLinkCarriesTheNightTheCodeAndTheShareToken() throws {
        let base = try XCTUnwrap(URL(string: "https://loreapplication.github.io/Lore/invite.html?night=6b1f0000-0000-4000-8000-000000000001#title=WV%20Holiday%20Bar%20Crawl&when=2026-12-19"))
        let token = "0123456789ABCDEF0123456789abcdef"
        let url = NightShareLink.url(nightLink: base, inviteCode: "noah9", shareToken: token)
        let s = url.absoluteString
        XCTAssertTrue(s.contains("night=6b1f0000-0000-4000-8000-000000000001"))
        XCTAssertTrue(s.contains("code=NOAH9"))
        XCTAssertTrue(s.contains("s=0123456789abcdef0123456789abcdef"))
        XCTAssertTrue(s.hasSuffix("#title=WV%20Holiday%20Bar%20Crawl&when=2026-12-19"), "the # part stays as it was: \(s)")
        XCTAssertEqual(NightShareLink.shareToken(from: url), "0123456789abcdef0123456789abcdef")
        XCTAssertEqual(NightLink.nightId(from: url), "6b1f0000-0000-4000-8000-000000000001", "still a night link")
        XCTAssertEqual(InviteLink.parse(url)?.code, "NOAH9", "and an invite the page and app already read")
    }

    // MARK: Text the link

    func testOnlyYourOwnSavedSharedNightOffersTheLink() {
        let night = "6b1f0000-0000-4000-8000-000000000001"
        func offered(_ id: String, own: Bool = true, copy: Bool = false, saved: Bool = true, hidden: Bool = false) -> Bool {
            TextNightLink.isOffered(nightId: id, isOwnNight: own, isFriendsNightCopy: copy, isSaved: saved,
                                    hidesSharing: hidden)
        }
        XCTAssertTrue(offered(night))
        XCTAssertFalse(offered("local-123"), "no server id")
        XCTAssertFalse(offered(""))
        XCTAssertFalse(offered(night, own: false), "a friend's night")
        XCTAssertFalse(offered(night, copy: true), "your copy of a friend's night")
        XCTAssertFalse(offered(night, saved: false), "still on its way to the server")
        XCTAssertFalse(offered(night, hidden: true), "Only me")
    }

    func testBadTokensAndCodesAreLeftOut() throws {
        let base = try XCTUnwrap(URL(string: "https://loreapplication.github.io/Lore/invite.html?night=6b1f0000-0000-4000-8000-000000000001"))
        let url = NightShareLink.url(nightLink: base, inviteCode: "bad code!", shareToken: "nope")
        XCTAssertEqual(url, base)
        XCTAssertNil(NightShareLink.shareToken(from: base))
        XCTAssertNil(NightShareLink.shareToken(from: try XCTUnwrap(URL(string: "lore://night/x?s=zz"))))
        XCTAssertEqual(NightShareLink.shareToken(from: try XCTUnwrap(URL(string: "lore://night/x?s=0123456789abcdef0123456789abcdef"))),
                       "0123456789abcdef0123456789abcdef")
    }

    // MARK: Claim and ask rules

    func testTaggedPeopleClaimTheirSpotAndOnlyALinkCanAsk() {
        let token = "0123456789abcdef0123456789abcdef"
        XCTAssertEqual(NightAskRules.viewerState(viewerId: "SAM", ownerId: "noah", taggedIds: ["sam"],
                                                 shareToken: nil, asked: false), .onNight)
        XCTAssertEqual(NightAskRules.viewerState(viewerId: "noah", ownerId: "NOAH", taggedIds: [],
                                                 shareToken: token, asked: false), .owner)
        XCTAssertEqual(NightAskRules.viewerState(viewerId: "jules", ownerId: "noah", taggedIds: ["sam"],
                                                 shareToken: token, asked: false), .canAsk)
        XCTAssertEqual(NightAskRules.viewerState(viewerId: "jules", ownerId: "noah", taggedIds: [],
                                                 shareToken: nil, asked: false), .nothing,
                       "No share link, no ask")
        XCTAssertEqual(NightAskRules.viewerState(viewerId: "jules", ownerId: "noah", taggedIds: [],
                                                 shareToken: "not-a-token", asked: false), .nothing)
        XCTAssertEqual(NightAskRules.viewerState(viewerId: "jules", ownerId: "noah", taggedIds: [],
                                                 shareToken: token, asked: true), .asked, "Once per night")
        XCTAssertEqual(NightAskRules.viewerState(viewerId: nil, ownerId: "noah", taggedIds: [],
                                                 shareToken: token, asked: false), .nothing)
    }

    private func ask(_ id: String, asker: String = "jules", night: String = "n1", hoursAgo: Double,
                     now: Date, via: NightShareLink.Via? = .story) -> NightAsk {
        NightAsk(id: id, nightId: night, nightTitle: "WV Holiday Bar Crawl", askerId: asker, askerUsername: asker,
                 askerDisplayName: asker == "jules" ? "Jules Mercer" : nil, via: via,
                 createdAt: now.addingTimeInterval(-hoursAgo * 3600))
    }

    func testAsksExpireAfterAboutAWeek() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(NightAskRules.isExpired(now.addingTimeInterval(-6.9 * 86_400), now: now))
        XCTAssertTrue(NightAskRules.isExpired(now.addingTimeInterval(-7 * 86_400), now: now))
        XCTAssertFalse(NightAskRules.isExpired(now.addingTimeInterval(120), now: now), "a clock a bit ahead is fresh")
        let rows = NightAskRules.inbox([ask("a", hoursAgo: 2, now: now), ask("old", asker: "ava", hoursAgo: 24 * 8, now: now)],
                                       now: now)
        XCTAssertEqual(rows.map(\.id), ["a"])
    }

    func testTheInboxIsOneRowPerPersonPerNightNewestFirstAndNoBlockedPeople() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let rows = NightAskRules.inbox([ask("a1", hoursAgo: 5, now: now), ask("a2", hoursAgo: 1, now: now),
                                        ask("b", asker: "ava", hoursAgo: 3, now: now),
                                        ask("c", asker: "jake", hoursAgo: 2, now: now)],
                                       now: now, blockedIds: ["JAKE"])
        XCTAssertEqual(rows.map(\.id), ["a2", "b"])
    }

    func testTheActivityRowIsQuietAndNamesTheNight() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let a = ask("a", hoursAgo: 2, now: now)
        XCTAssertEqual(NightAskRules.activityText(a), "Jules asked to be added to WV Holiday Bar Crawl")
        XCTAssertEqual(NightAskRules.activityDetail(a, now: now), "from your story · 2h")
        XCTAssertEqual(NightAskRules.addedLine(a), "Jules is on WV Holiday Bar Crawl.")
        XCTAssertEqual(NightAskRules.activityDetail(ask("m", hoursAgo: 2, now: now, via: nil), now: now), "2h")
    }

    func testAskCopyNeverSaysItWasIgnored() {
        XCTAssertEqual(NightAskRules.wasThere, "I was there")
        XCTAssertEqual(NightAskRules.askTitle(owner: "Noah Butler"), "Ask Noah to add you")
        XCTAssertEqual(NightAskRules.askedLine(.asked, owner: "Noah Butler"), "Asked Noah.")
        XCTAssertEqual(NightAskRules.askedLine(.onNight, owner: "Noah"), "You\u{2019}re on it already.")
        for closed in [NightAskRules.AskResult.own, .expired, .invalid] {
            XCTAssertEqual(NightAskRules.askedLine(closed, owner: "Noah"), "That night can\u{2019}t be joined.", "never why")
        }
        XCTAssertEqual(NightAskRules.sharedLine(owner: "Noah Butler"), "noah shared this night")
        XCTAssertEqual(NightAskRules.askedTitle(owner: "Noah"), "Asked Noah.")
        XCTAssertEqual(NightAskRules.askNote(owner: "Noah"), "This asks Noah to add you. Nothing about you shows on the night until then.")
        XCTAssertEqual(NightAskRules.askedNote(owner: nil), "If they add you, the night shows up on your Lore.")
        for line in [NightAskRules.askedNote(owner: "Noah"), NightAskRules.askedTitle(owner: "Noah")] {
            XCTAssertFalse(line.lowercased().contains("ignore"))
            XCTAssertFalse(line.lowercased().contains("declin"))
        }
        XCTAssertNil(NightAskRules.askFailure(.asked))
        XCTAssertNotNil(NightAskRules.askFailure(.invalid))
        XCTAssertEqual(NightAskRules.AskResult(rawValue: "on_night"), .onNight)
        XCTAssertEqual(NightAskRules.AnswerResult(rawValue: "gone"), .gone)
    }

    func testAsksDecodeFromTheServerAndSkipBadRows() throws {
        let json = """
        [{"id":"A1000000-0000-4000-8000-000000000001","night_id":"6B1F0000-0000-4000-8000-000000000001",
          "night_title":"WV Holiday Bar Crawl","asker_id":"00000000-0000-4000-8000-0000000000c3",
          "asker_username":"jules","asker_display_name":"Jules Mercer","asker_avatar_url":null,
          "via":"story","created_at":"2026-12-20T04:05:06.123456+00:00"},
         {"id":"x","night_id":"y","asker_id":"z","created_at":"not a time"}]
        """
        let asks = try NightAsk.decodeList(Data(json.utf8))
        XCTAssertEqual(asks.count, 1)
        XCTAssertEqual(asks.first?.askerName, "Jules")
        XCTAssertEqual(asks.first?.via, .story)
        XCTAssertEqual(asks.first?.nightId, "6b1f0000-0000-4000-8000-000000000001")
    }

    // MARK: Instagram Story

    func testTheStoryButtonNeedsAMetaAppId() {
        XCTAssertNil(StoryShare.url(appId: ""))
        XCTAssertNil(StoryShare.url(appId: "  "))
        XCTAssertNil(StoryShare.url(appId: nil))
        XCTAssertFalse(StoryShare.isOffered(appId: "", canOpen: { _ in true }), "hidden while the ID is empty")
        XCTAssertFalse(StoryShare.isOffered(appId: "123", canOpen: { _ in false }), "hidden without Instagram")
        XCTAssertTrue(StoryShare.isOffered(appId: "123", canOpen: { _ in true }))
        XCTAssertEqual(StoryShare.url(appId: "123")?.absoluteString, "instagram-stories://share?source_application=123")
    }

    func testTheStoryPasteboardItemHasTheStickerColoursAndLink() {
        let item = StoryShare.pasteboardItem(sticker: Data([1, 2]), topColor: "#2B190D", bottomColor: "#14100D",
                                             link: "https://loreapplication.github.io/Lore/invite.html?night=x")
        XCTAssertEqual(item[StoryShare.stickerKey] as? Data, Data([1, 2]))
        XCTAssertEqual(item[StoryShare.topColorKey] as? String, "#2B190D")
        XCTAssertEqual(item[StoryShare.bottomColorKey] as? String, "#14100D")
        XCTAssertEqual(item[StoryShare.plainTextKey] as? String, "https://loreapplication.github.io/Lore/invite.html?night=x")
        XCTAssertNotNil(item[StoryShare.urlKey])
        let noLink = StoryShare.pasteboardItem(sticker: Data(), topColor: "#000000", bottomColor: "#000000", link: nil)
        XCTAssertNil(noLink[StoryShare.plainTextKey])
        XCTAssertEqual(StoryShare.copiedHint,
                       "Link copied. Add it to your story as a link so friends who were there can add theirs.")
    }

    func testStoryColoursAreDarkHexShades() {
        XCTAssertEqual(StoryShare.hex(red: 1, green: 0, blue: 0.5), "#FF0080")
        XCTAssertEqual(StoryShare.hex(red: 2, green: -1, blue: .nan), "#FF0000")
        XCTAssertEqual(StoryShare.shade(red: 0.8, green: 0.4, blue: 0.2), StoryShare.hex(red: 0.22, green: 0.11, blue: 0.055))
        XCTAssertEqual(StoryShare.shade(red: 0.1, green: 0.05, blue: 0), StoryShare.hex(red: 0.1, green: 0.05, blue: 0),
                       "already dark stays")
        XCTAssertEqual(StoryShare.shade(red: 0, green: 0, blue: 0), StoryShare.defaultBottom)
    }

    // MARK: Labels

    func testTheNightLineReadsLikeTheMockup() {
        XCTAssertEqual(inviteDayLabel("2026-12-19"), "Sat, Dec 19")
        XCTAssertNil(inviteDayLabel("Dec 19"))
        XCTAssertEqual(inviteRankedLine(score: 9.1, date: "2026-12-19"), "ranked · 9.1 · Sat, Dec 19")
        XCTAssertEqual(inviteRankedLine(score: nil, date: "2026-12-19"), "ranked · Sat, Dec 19", "no score while hidden")
    }

    func testInviteCardDateLineNamesTheNeighborhood() {
        XCTAssertEqual(inviteCardDateLine(day: "Sat, Dec 19", area: "West Village"), "sat, dec 19 · west village")
        XCTAssertEqual(inviteCardDateLine(day: "Sat, Dec 19", area: "Brooklyn, NY"), "sat, dec 19 · brooklyn")
        XCTAssertEqual(inviteCardDateLine(day: "Sat, Dec 19", area: nil), "sat, dec 19")
        XCTAssertEqual(inviteCardDateLine(day: "Sat, Dec 19", area: ""), "sat, dec 19")
    }
}
