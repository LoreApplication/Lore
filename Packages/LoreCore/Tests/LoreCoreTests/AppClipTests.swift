import XCTest
@testable import LoreCore

/// The App Clip's logic (AppClip.swift): the invocation URL, the night the server sends, the claim
/// rule (tagged people claim at once, anyone else asks), the words and the hand-off. Offline.
final class AppClipTests: XCTestCase {
    let night = "0de00000-0000-4000-8000-000000000001"
    let claim = "0123456789abcdef0123456789abcdef"
    let share = "fedcba9876543210fedcba9876543210"
    let base = "https://loreapplication.github.io/Lore/invite.html"

    private func url(_ s: String, file: StaticString = #filePath, line: UInt = #line) throws -> URL {
        try XCTUnwrap(URL(string: s), file: file, line: line)
    }

    // MARK: The link

    func testShareLinkOpensTheNightWithItsToken() throws {
        let link = try XCTUnwrap(ClipLink.parse(url("\(base)?night=\(night.uppercased())&code=ab12cd&s=\(share.uppercased())")))
        XCTAssertEqual(link.nightId, night)
        XCTAssertEqual(link.shareToken, share)
        XCTAssertNil(link.claimToken)
        XCTAssertEqual(link.inviteCode, "AB12CD")
        XCTAssertEqual(link.kind, .shared)
    }

    func testPersonalInviteIsAnAddedNight() throws {
        let link = try XCTUnwrap(ClipLink.parse(url("\(base)?code=AB12CD&t=\(claim)#from=Noah&title=WV%20Holiday%20Bar%20Crawl")))
        XCTAssertEqual(link.claimToken, claim)
        XCTAssertNil(link.nightId)
        XCTAssertEqual(link.kind, .added)
        XCTAssertEqual(link.preview.from, "Noah")
        XCTAssertEqual(link.preview.title, "WV Holiday Bar Crawl")
    }

    func testShortPathAndTrailingSlashWork() throws {
        XCTAssertNotNil(ClipLink.parse(try url("https://loreapplication.github.io/Lore/invite?night=\(night)")))
        XCTAssertNotNil(ClipLink.parse(try url("https://loreapplication.github.io/Lore/invite/?night=\(night)")))
        XCTAssertNotNil(ClipLink.parse(try url("https://LoreApplication.GitHub.io/Lore/invite.html?night=\(night)")))
    }

    func testOtherAddressesOpenNothing() throws {
        for s in ["http://loreapplication.github.io/Lore/invite.html?night=\(night)",
                  "https://evil.example/Lore/invite.html?night=\(night)",
                  "https://loreapplication.github.io/Lore/reset-password.html?night=\(night)",
                  "https://loreapplication.github.io:8443/Lore/invite.html?night=\(night)",
                  "https://loreapplication.github.io/Lore/invite.html?code=AB12CD",
                  "https://loreapplication.github.io/Lore/invite.html?night=1%20or%201",
                  "lore://night/\(night)"] {
            XCTAssertNil(ClipLink.parse(try url(s)), s)
        }
    }

    func testMalformedTokensAreDropped() throws {
        let link = try XCTUnwrap(ClipLink.parse(url("\(base)?night=\(night)&s=nothex&t=123")))
        XCTAssertNil(link.shareToken)
        XCTAssertNil(link.claimToken)
        XCTAssertEqual(link.kind, .shared)
    }

    func testPreviewReadsTheNightLinkFormat() throws {
        let s = "\(base)?night=\(night)#title=WV%20Holiday%20Bar%20Crawl&when=2026-12-19&with=Noah&with=Ava&others=1"
            + "&stop=Bar%20Pisellino~21:10~40.7330,-74.0033&stop=Employees%20Only~23:05&stop=Smalls~01:20~40.7344,-74.0027"
            + "&stop=Tilde%7EBar&stop=Pier~~40.5000,-74.0000"
        let p = try XCTUnwrap(ClipLink.parse(url(s))).preview
        XCTAssertEqual(p.title, "WV Holiday Bar Crawl")
        XCTAssertEqual(p.date, "2026-12-19")
        XCTAssertEqual(p.with, ["Noah", "Ava"])
        XCTAssertEqual(p.stops.map(\.name), ["Bar Pisellino", "Employees Only", "Smalls", "Tilde~Bar", "Pier"])
        XCTAssertEqual(p.stops.map(\.timeMinutes), [1270, 1385, 80, nil, nil])
        XCTAssertEqual(p.stops[0].latitude, 40.7330)
        XCTAssertNil(p.stops[1].latitude)
        XCTAssertEqual(p.stops[4].longitude, -74.0)
    }

    func testPreviewIgnoresJunk() throws {
        let p = try XCTUnwrap(ClipLink.parse(url("\(base)?night=\(night)#when=yesterday&stop=X~99:99~200,0&title=&junk")))
            .preview
        XCTAssertNil(p.date)
        XCTAssertNil(p.title)
        XCTAssertEqual(p.stops, [ClipLinkPreview.Stop(name: "X")])
        XCTAssertTrue(p.isEmpty == false)
    }

    func testNightFromPreviewNeedsATitle() throws {
        let link = try XCTUnwrap(ClipLink.parse(url("\(base)?night=\(night)#title=Crawl&when=2026-12-19&stop=Smalls~01:20")))
        let n = try XCTUnwrap(ClipNight.fromPreview(link))
        XCTAssertEqual(n.title, "Crawl")
        XCTAssertFalse(n.canAsk)
        XCTAssertTrue(n.taggedNew.isEmpty)
        XCTAssertNil(ClipNight.fromPreview(try XCTUnwrap(ClipLink.parse(url("\(base)?night=\(night)")))))
    }

    // MARK: The server's night

    private func answer(claimTag: String? = nil, canAsk: Bool = true, tagged: String = """
        [{"id":"AAAA0000-0000-4000-8000-00000000000A","name":"Sam Park"},{"id":"bbbb0000-0000-4000-8000-00000000000b","name":"Dana"}]
        """) -> Data {
        let tag = claimTag.map { "\"\($0)\"" } ?? "null"
        return Data("""
        {"night":{"id":"\(night.uppercased())","title":"WV  Holiday Bar Crawl","date":"2026-12-19T00:00:00","area":"West Village",
          "owner_name":"Noah Butler","stops":[
            {"name":"Bar Pisellino","time_minutes":1270,"latitude":40.733,"longitude":-74.0033},
            {"name":"Dee's place","time_minutes":1330,"place_kind":"private","latitude":1,"longitude":2},
            {"name":"Smalls","time_minutes":80,"latitude":40.7344,"longitude":-74.0027}],
          "tagged_new":\(tagged),"on_lore":["Ava Brooks"],"claim_tag_id":\(tag),"can_ask":\(canAsk),
          "cover_url":"https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/sign/night-photos/a.jpg?token=x"}}
        """.utf8)
    }

    func testDecodesTheNight() throws {
        let n = try XCTUnwrap(ClipNight.decodeAnswer(answer(claimTag: "AAAA0000-0000-4000-8000-00000000000A")))
        XCTAssertEqual(n.id, night)
        XCTAssertEqual(n.title, "WV Holiday Bar Crawl")
        XCTAssertEqual(n.date, "2026-12-19")
        XCTAssertEqual(n.area, "West Village")
        XCTAssertEqual(n.ownerName, "Noah")
        XCTAssertEqual(n.stops.map(\.name), ["Bar Pisellino", "A private place", "Smalls"])
        XCTAssertNil(n.stops[1].latitude, "a private place never carries coordinates")
        XCTAssertEqual(n.taggedNew.map(\.name), ["Sam", "Dana"])
        XCTAssertEqual(n.taggedNew[0].id, "aaaa0000-0000-4000-8000-00000000000a")
        XCTAssertEqual(n.claimTagId, "aaaa0000-0000-4000-8000-00000000000a")
        XCTAssertEqual(n.onLore, ["Ava"])
        XCTAssertNotNil(n.coverURL)
    }

    func testNullNightAndInsecureCover() throws {
        XCTAssertNil(try ClipNight.decodeAnswer(Data(#"{"night":null}"#.utf8)))
        let n = try XCTUnwrap(ClipNight.decodeAnswer(Data("""
            {"night":{"id":"\(night)","title":"T","date":"2026-12-19","owner_name":"","cover_url":"http://x/y.jpg"}}
            """.utf8)))
        XCTAssertNil(n.coverURL)
        XCTAssertFalse(n.canAsk)
        XCTAssertEqual(n.stops, [])
    }

    func testSkyMomentIsTheLastStopNextMorning() throws {
        let n = try XCTUnwrap(ClipNight.decodeAnswer(answer()))
        let m = try XCTUnwrap(n.skyMoment)
        XCTAssertEqual(m.stopName, "Smalls")
        XCTAssertEqual(m.latitude, 40.7344)
        XCTAssertEqual(m.date, ISO8601DateFormatter().date(from: "2026-12-20T06:20:00Z"))
    }

    // MARK: The claim rule

    private func link(_ q: String) throws -> ClipLink { try XCTUnwrap(ClipLink.parse(url("\(base)?\(q)"))) }

    func testTheTaggedPersonClaimsAtOnceWithTheirLink() throws {
        let n = try XCTUnwrap(ClipNight.decodeAnswer(answer(claimTag: "aaaa0000-0000-4000-8000-00000000000a")))
        let l = try link("code=AB12CD&t=\(claim)")
        XCTAssertEqual(ClipRules.preselected(n), .person("aaaa0000-0000-4000-8000-00000000000a"))
        XCTAssertEqual(ClipRules.request(for: .person("aaaa0000-0000-4000-8000-00000000000a"), night: n, link: l),
                       .claim(token: claim))
        XCTAssertEqual(ClipRules.continueTitle(for: .person("aaaa0000-0000-4000-8000-00000000000a"), night: n, link: l),
                       "Continue")
    }

    func testAnotherNameWithoutItsLinkBecomesAnAsk() throws {
        let n = try XCTUnwrap(ClipNight.decodeAnswer(answer(claimTag: "aaaa0000-0000-4000-8000-00000000000a")))
        let l = try link("code=AB12CD&t=\(claim)")
        XCTAssertEqual(ClipRules.request(for: .person("bbbb0000-0000-4000-8000-00000000000b"), night: n, link: l), .ask)
        XCTAssertEqual(ClipRules.continueTitle(for: .person("bbbb0000-0000-4000-8000-00000000000b"), night: n, link: l),
                       "Ask Noah")
    }

    func testFromAShareNobodyClaimsOnlyAsks() throws {
        let n = try XCTUnwrap(ClipNight.decodeAnswer(answer()))
        let l = try link("night=\(night)&s=\(share)")
        XCTAssertNil(ClipRules.preselected(n))
        XCTAssertEqual(ClipRules.request(for: .person("aaaa0000-0000-4000-8000-00000000000a"), night: n, link: l), .ask)
        XCTAssertEqual(ClipRules.request(for: .ask, night: n, link: l), .ask)
        XCTAssertEqual(ClipRules.continueTitle(for: .ask, night: n, link: l), "Ask Noah")
        XCTAssertEqual(ClipRules.continueTitle(for: nil, night: n, link: l), "Continue")
    }

    func testNoAskWhenTheLinkCantAsk() throws {
        let n = try XCTUnwrap(ClipNight.decodeAnswer(answer(canAsk: false)))
        let l = try link("night=\(night)&s=\(share)")
        XCTAssertEqual(ClipRules.request(for: .ask, night: n, link: l), .none)
        XCTAssertEqual(ClipRules.request(for: .person("aaaa0000-0000-4000-8000-00000000000a"), night: n, link: l), .none)
        XCTAssertFalse(ClipRules.rows(n).contains { $0.choice == .ask })
        // A night link with no token can't ask either, whatever the server said.
        let open = try XCTUnwrap(ClipNight.decodeAnswer(answer(canAsk: true)))
        XCTAssertEqual(ClipRules.request(for: .ask, night: open, link: try link("night=\(night)")), .none)
    }

    func testRowsPutTheLinksPersonFirstThenAsk() throws {
        let n = try XCTUnwrap(ClipNight.decodeAnswer(answer(claimTag: "bbbb0000-0000-4000-8000-00000000000b")))
        let rows = ClipRules.rows(n)
        XCTAssertEqual(rows.map(\.title), ["Dana", "Sam", "Ask Noah to add you"])
        XCTAssertEqual(rows.map(\.detail), ["noah tagged you as dana", "noah tagged you as sam", "nothing shows until noah adds you"])
        XCTAssertEqual(rows.map(\.initial), ["D", "S", nil])
    }

    func testRowsAreCapped() throws {
        let many = (0..<9).map { #"{"id":"cccc0000-0000-4000-8000-00000000000\#($0)","name":"P\#($0)"}"# }.joined(separator: ",")
        let n = try XCTUnwrap(ClipNight.decodeAnswer(answer(tagged: "[\(many)]")))
        XCTAssertEqual(n.taggedNew.count, ClipRules.maxRows)
    }

    /// One tap on the night is the take: nobody is asked who they are first. A personal link speaks
    /// for the person it was made for, a share asks the owner.
    func testATapOnTheNightKnowsWhoItSpeaksFor() throws {
        let sam = "aaaa0000-0000-4000-8000-00000000000a"
        let personal = try XCTUnwrap(ClipNight.decodeAnswer(answer(claimTag: sam)))
        XCTAssertEqual(ClipRules.startingChoice(personal), .person(sam))
        XCTAssertEqual(ClipRules.notYouTitle(for: .person(sam), night: personal), "Not Sam?")
        let shared = try XCTUnwrap(ClipNight.decodeAnswer(answer()))
        XCTAssertEqual(ClipRules.startingChoice(shared), .ask, "a share never claims a spot")
        XCTAssertEqual(ClipRules.request(for: .ask, night: shared, link: try link("night=\(night)&s=\(share)")), .ask)
        XCTAssertNil(ClipRules.notYouTitle(for: .ask, night: shared))
        let neither = try XCTUnwrap(ClipNight.decodeAnswer(answer(canAsk: false)))
        XCTAssertNil(ClipRules.startingChoice(neither))
        XCTAssertEqual(ClipCopy.takePrompt(.added), "How was it?")
        XCTAssertEqual(ClipCopy.takePrompt(.shared), "I was there. It was…")
    }

    func testTakeResults() {
        XCTAssertEqual(ClipTakeResult.parse(Data(#""claimed""#.utf8)), .claimed)
        XCTAssertEqual(ClipTakeResult.parse(Data("on_night".utf8)), .onNight)
        XCTAssertEqual(ClipTakeResult.parse(Data(#""asked""#.utf8)), .asked)
        XCTAssertEqual(ClipTakeResult.parse(Data(#""what""#.utf8)), .invalid)
        XCTAssertTrue(ClipTakeResult.asked.endsAsAsk)
        XCTAssertFalse(ClipTakeResult.claimed.endsAsAsk)
        XCTAssertNil(ClipTakeResult.onNight.failure)
        XCTAssertEqual(ClipTakeResult.invalid.failure, ClipCopy.unavailable)
    }

    // MARK: The words

    /// Continue with Apple can make an account, so the terms are agreed to there, as in the app's sign-up.
    func testTheTakeScreenLinksTheTermsAndPrivacyPolicy() {
        XCTAssertTrue(ClipCopy.terms.hasPrefix("By continuing, you agree to the "))
        XCTAssertTrue(ClipCopy.terms.contains("[Terms](https://loreapplication.github.io/Lore/terms.html)"))
        XCTAssertTrue(ClipCopy.terms.contains("[Privacy Policy](https://loreapplication.github.io/Lore/privacy.html)"))
    }

    func testTheMockupsWords() {
        XCTAssertEqual(ClipCopy.addedTitle(owner: "Noah"), "Noah added you to this night")
        XCTAssertEqual(ClipCopy.sharedDetail(owner: "Noah"), "noah shared this night")
        XCTAssertEqual(ClipCopy.whichDetail(owner: "Noah", canAsk: true),
                       "Noah tagged these people. Not on the list? Ask Noah to add you.")
        XCTAssertEqual(ClipCopy.whichDetail(owner: "Noah", canAsk: false), "Noah tagged these people.")
        XCTAssertEqual(ClipCopy.askNote(owner: "Noah"), "your take stays private until noah adds you")
        XCTAssertEqual(ClipCopy.askedTitle(owner: "Noah"), "Asked Noah.")
        XCTAssertEqual(ClipCopy.askedDetail(owner: "Noah"),
                       "If Noah adds you, your take goes on the night. Until then it's only yours.")
        XCTAssertEqual(ClipCopy.onLoreLine(["Ava Brooks"]), "Ava's already on Lore and adds theirs in the app.")
        XCTAssertEqual(ClipCopy.onLoreLine(["Ava", "Jake"]), "Ava and Jake are already on Lore and add theirs in the app.")
        XCTAssertNil(ClipCopy.onLoreLine([]))
        let done = ClipCopy.doneDetail(owner: "Noah", onLore: ["Ava", "noah"])
        XCTAssertEqual(done.text, "See how yours compares with Noah's and Ava's in Lore.")
        XCTAssertEqual(done.bold, ["Noah's", "Ava's"])
        XCTAssertEqual(ClipCopy.doneCardLine(date: "2026-12-19"), "your take · sat, dec 19")
        XCTAssertEqual(ClipGut.allCases.map(\.title), ["Loved", "Fine", "Meh"])
        XCTAssertEqual(ClipGut.allCases.map(\.detail), ["top of the night", "it was fine", "not great"])
    }

    func testWordsWithNoOwnerName() {
        XCTAssertEqual(ClipCopy.addedTitle(owner: ""), "You were added to this night")
        XCTAssertEqual(ClipCopy.askRow(owner: ""), "Ask to be added")
        XCTAssertEqual(ClipCopy.askedTitle(owner: ""), "Asked.")
        XCTAssertEqual(ClipCopy.doneDetail(owner: "", onLore: []).text, "See how yours compares in Lore.")
    }

    func testDatesAndTimes() {
        XCTAssertEqual(ClipDates.short("2026-12-19"), "Sat, Dec 19")
        XCTAssertEqual(ClipDates.nightLine("2026-12-19", stops: 3), "Sat, Dec 19 · 3 stops")
        XCTAssertEqual(ClipDates.nightLine("2026-12-19", stops: 1), "Sat, Dec 19 · 1 stop")
        XCTAssertEqual(ClipDates.nightLine("nope", stops: 2), "2 stops")
        XCTAssertEqual(ClipDates.clock(1270), "9:10 PM")
        XCTAssertEqual(ClipDates.clock(80), "1:20 AM")
        XCTAssertEqual(ClipDates.clock(5), "12:05 AM")
        XCTAssertEqual(ClipDates.clock(12 * 60), "12:00 PM")
    }

    // MARK: The hand-off and the username

    func testHandoffRoundTripsAndExpires() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let h = ClipHandoff(accessToken: "a", refreshToken: "r", userId: "u", username: "sam_park", savedAt: now)
        let data = try h.encoded()
        XCTAssertEqual(ClipHandoff.decode(data, now: now.addingTimeInterval(60)), h)
        XCTAssertNil(ClipHandoff.decode(data, now: now.addingTimeInterval(ClipHandoff.lifetime + 1)))
        XCTAssertNil(ClipHandoff.decode(data, now: now.addingTimeInterval(-3_600)), "saved in the future")
        XCTAssertNil(ClipHandoff.decode(Data("{}".utf8), now: now))
        let empty = ClipHandoff(accessToken: "a", refreshToken: "", userId: "u", username: "s", savedAt: now)
        XCTAssertNil(ClipHandoff.decode(try empty.encoded(), now: now))
        // The night rides along, and a hand-off written before it did still signs them in.
        let onNight = ClipHandoff(accessToken: "a", refreshToken: "r", userId: "u", username: "s", savedAt: now, nightId: night)
        XCTAssertEqual(ClipHandoff.decode(try onNight.encoded(), now: now)?.nightId, night)
        let old = Data(#"{"accessToken":"a","refreshToken":"r","userId":"u","username":"s","savedAt":1800000000}"#.utf8)
        XCTAssertNotNil(ClipHandoff.decode(old, now: now))
        XCTAssertNil(ClipHandoff.decode(old, now: now)?.nightId)
        XCTAssertTrue(ClipTakeResult.claimed.isOnNight)
        XCTAssertFalse(ClipTakeResult.asked.isOnNight, "an ask isn't their night yet")
    }

    func testUsernames() {
        XCTAssertEqual(ClipUsername.base(givenName: "Sam", familyName: "Park"), "sam_park")
        XCTAssertEqual(ClipUsername.base(givenName: "José", familyName: "Núñez-Ruiz"), "jose_nunez_ruiz")
        XCTAssertEqual(ClipUsername.base(givenName: nil, familyName: nil), "lore")
        XCTAssertEqual(ClipUsername.base(givenName: "李", familyName: nil), "lore")
        XCTAssertEqual(ClipUsername.base(givenName: "Bartholomew", familyName: "Featherstonehaugh"), "bartholomew_feat")
        let c = ClipUsername.candidates(base: "sam_park", seed: 42)
        XCTAssertEqual(c.count, 5)
        XCTAssertEqual(c[0], "sam_park")
        XCTAssertEqual(Set(c).count, c.count)
        XCTAssertTrue(c.dropFirst().allSatisfy { $0.hasPrefix("sam_park") && $0.count <= 20 })
        XCTAssertEqual(c, ClipUsername.candidates(base: "sam_park", seed: 42), "the same seed, the same names")
    }

    // MARK: December 23 bug bash

    private func clipNight(_ stops: [ClipNight.Stop]) -> ClipNight {
        ClipNight(id: night, title: "Crawl", date: "2026-12-19", area: nil, ownerName: "Noah", stops: stops,
                  taggedNew: [], onLore: [], claimTagId: nil, canAsk: true, coverURL: nil)
    }

    /// A night with only someone's place (or no stops) asked for a favorite that couldn't be picked,
    /// so the take could never be saved.
    func testANightWithNoPublicStopNeedsNoFavorite() {
        let party = clipNight([.init(name: "", isPrivatePlace: true)])
        XCTAssertEqual(ClipRules.favorites(party), [])
        // The favorite is optional on every night, so the gut take is all a save needs.
        XCTAssertTrue(ClipRules.canSave(gut: .loved))
        XCTAssertFalse(ClipRules.canSave(gut: nil), "still needs the gut take")

        let bars = clipNight([.init(name: "Smalls"), .init(name: "", isPrivatePlace: true), .init(name: "Dante"),
                              .init(name: "Smalls")])
        XCTAssertEqual(ClipRules.favorites(bars), ["Smalls", "Dante"], "a bar gone back to is one pick")
    }

    /// The same link opened again after the night failed to load did nothing.
    func testTheSameLinkLoadsAgainUntilItsNightIsThere() throws {
        let link = try XCTUnwrap(ClipLink.parse(url("\(base)?night=\(night)&s=\(share)")))
        let other = try XCTUnwrap(ClipLink.parse(url("\(base)?code=AB12CD&t=\(claim)")))
        XCTAssertTrue(ClipRules.loads(link, open: nil, nightIsLive: false))
        XCTAssertTrue(ClipRules.loads(link, open: link, nightIsLive: false))
        XCTAssertFalse(ClipRules.loads(link, open: link, nightIsLive: true), "not over a take being made")
        XCTAssertTrue(ClipRules.loads(other, open: link, nightIsLive: true))
    }

    /// `authenticated` may only insert these columns into `users` (20261208050000_rls_policies.sql).
    /// With `display_name` in it the server refused every new Clip account.
    func testANewAccountsRowNamesOnlyColumnsItMayInsert() {
        let row = ClipRules.newProfile(userId: "u1", username: "sam_park")
        XCTAssertEqual(Set(row.keys), ["id", "username", "invite_code"])
        XCTAssertEqual(row["id"], "u1")
        XCTAssertEqual(row["username"], "sam_park")
        XCTAssertNotEqual(row["invite_code"], ClipRules.newProfile(userId: "u1", username: "sam_park")["invite_code"])
    }

    func testTheDisplayNameIsOneLineAndShort() {
        XCTAssertEqual(ClipRules.displayName("  Sam \n Park "), "Sam Park")
        XCTAssertNil(ClipRules.displayName(nil))
        XCTAssertNil(ClipRules.displayName("  \n"))
        XCTAssertEqual(ClipRules.displayName(String(repeating: "a", count: 90))?.count, 60)
    }
}

/// Apple gives a name only the first time someone continues.
final class ClipAppleNameTests: XCTestCase {
    func testTheNameIsKeptUntilTheProfileIsMade() throws {
        let suite = "clip-name-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = ClipAppleName(defaults: defaults)
        XCTAssertNil(store.name(given: nil, family: nil).given)
        XCTAssertEqual(store.name(given: "Sam", family: nil).given, "Sam")
        let again = store.name(given: nil, family: "")
        XCTAssertEqual(again.given, "Sam", "the second try has it too")
        XCTAssertNil(again.family)
        store.forget()
        XCTAssertNil(store.name(given: nil, family: nil).given)
    }

    /// The site file iOS reads, against the pages docs/universal-links.md says open the app.
    func testTheSiteFileCoversEveryLink() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("docs/password-reset-site/apple-app-site-association")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let details = try XCTUnwrap((json["applinks"] as? [String: Any])?["details"] as? [[String: Any]])
        let paths = details.flatMap { $0["components"] as? [[String: Any]] ?? [] }.compactMap { $0["/"] as? String }
        XCTAssertEqual(Set(paths), ["/Lore/reset-password.html", "/Lore/invite*", "/Lore/plan*"])
    }
}

/// The night block's balanced title.
final class BalancedLinesTests: XCTestCase {
    /// Every character 15 points wide.
    private func width(_ s: String) -> Double { Double(s.count) * 15 }

    func testBalancesTwoLines() {
        // 20 characters is 300 points: too wide for 290, so two lines, as even as can be.
        XCTAssertEqual(BalancedLines.lines("WV Holiday Bar Crawl", maxWidth: 290, width: width),
                       ["WV Holiday", "Bar Crawl"])
        XCTAssertEqual(BalancedLines.greedy(["WV", "Holiday", "Bar", "Crawl"], 290, width), ["WV Holiday Bar", "Crawl"])
    }

    func testOneLineWhenItFits() {
        XCTAssertEqual(BalancedLines.lines("Smalls", maxWidth: 290, width: width), ["Smalls"])
        XCTAssertEqual(BalancedLines.lines("Late at Smalls", maxWidth: 290, width: width), ["Late at Smalls"])
        XCTAssertEqual(BalancedLines.lines("", maxWidth: 290, width: width), [])
    }

    func testThreeLinesAndALongWord() {
        let lines = BalancedLines.lines("One two three four five six seven eight", maxWidth: 200, width: width)
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines.allSatisfy { width($0) <= 200 })
        XCTAssertEqual(BalancedLines.lines("Supercalifragilistic bar", maxWidth: 100, width: width),
                       ["Supercalifragilistic", "bar"])
    }
}
