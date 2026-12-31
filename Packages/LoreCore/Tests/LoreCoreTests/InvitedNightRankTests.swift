import XCTest
@testable import LoreCore

/// "A friend's invite is the night" (`LaunchFlags.inviteIsTheNight`): one tap and at most one face-off in
/// the app, one button in the App Clip, and "I was there" kept through an install.
final class InvitedNightRankTests: XCTestCase {
    private let token = "0123456789abcdef0123456789abcdef"
    private let share = "fedcba9876543210fedcba9876543210"
    private let page = "https://loreapplication.github.io/Lore/invite.html"
    private let nightId = "0de00000-0000-4000-8000-000000000001"

    // MARK: Ranking it

    private func ranker(_ nights: Int) -> LogRanker {
        LogRanker(stops: [], nightId: "new", lists: [:],
                  nights: (0..<nights).map { RankedItem(id: "n\($0)", bucket: .loved) }, caps: .invitedNight)
    }

    func testAFirstNightIsOneTap() {
        var r = ranker(0)
        XCTAssertEqual(r.step, .nightGut)
        r.gut(.loved)
        XCTAssertTrue(r.isDone)
        XCTAssertEqual(r.taps, 1)
        XCTAssertEqual(r.night?.position, 1)
        XCTAssertFalse(r.anyEstimated)
    }

    func testNoFaceOffWithNothingLikeItToCompare() {
        var r = ranker(5)
        r.gut(.meh)
        XCTAssertTrue(r.isDone)
        XCTAssertEqual(r.night?.position, 6)
    }

    func testAtMostOneFaceOffHoweverManyNights() {
        for count in [1, 2, 7, 60] {
            let answers: [(inout LogRanker) -> Void] = [{ $0.choose(newIsBetter: true) }, { $0.choose(newIsBetter: false) },
                                                        { $0.skip() }, { $0.tooTough() }]
            for answer in answers {
                var r = ranker(count)
                r.gut(.loved)
                guard case .night = r.step else { return XCTFail("\(count) nights: one face-off") }
                answer(&r)
                XCTAssertTrue(r.isDone, "\(count) nights")
                XCTAssertEqual(r.nights.count, count + 1)
            }
        }
    }

    func testAnOpenPlaceIsAnEstimateAndAWinAgainstTheOnlyOtherIsNumberOne() {
        var many = ranker(20)
        many.gut(.loved)
        many.choose(newIsBetter: true)
        XCTAssertEqual(many.night?.estimated, true)
        XCTAssertLessThan(many.night?.position ?? 99, 11, "above the one it beat")
        var one = ranker(1)
        one.gut(.loved)
        one.choose(newIsBetter: true)
        XCTAssertEqual(one.night, NightPlacement(index: 0, total: 2, bucket: .loved, estimated: false))
    }

    func testANightYouLogYourselfIsStillPlacedExactly() {
        var r = LogRanker(stops: [], nightId: "new", lists: [:], nights: (0..<20).map { RankedItem(id: "n\($0)", bucket: .loved) })
        r.gut(.loved)
        r.choose(newIsBetter: true)
        XCTAssertFalse(r.isDone)
    }

    // MARK: "I was there", through an install

    func testTheWebPagesAnswerComesAlong() throws {
        let pasted = try XCTUnwrap(InviteLink.parse(pasted: "\(page)?code=AB12CD&t=\(token)&was=1"))
        XCTAssertTrue(pasted.saidThere)
        XCTAssertTrue(InviteLink.saidThere(from: pasted.webURL), "handing it on keeps it")
        XCTAssertTrue(InviteLink.saidThere(from: try XCTUnwrap(URL(string: "lore://invite/AB12CD?t=\(token)&was=1"))))

        let suite = "InvitedNightRankTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let kept = DeferredInvite(defaults: defaults)
        kept.save(pasted)
        XCTAssertEqual(kept.current(), pasted)
        kept.save(InviteLink(code: "AB12CD", claimToken: token, nightId: nil))
        XCTAssertEqual(kept.current()?.saidThere, false, "a newer invite says it for itself")
        kept.clear()
        XCTAssertNil(kept.current())
    }

    func testItMeansNothingWithoutASpot() throws {
        for query in ["code=AB12CD&was=1", "night=\(nightId)&code=AB12CD&s=\(share)&was=1", "code=AB12CD&t=abc&was=1",
                      "code=AB12CD&t=\(token)&was=2", "code=AB12CD&t=\(token)"] {
            let url = try XCTUnwrap(URL(string: "\(page)?\(query)"))
            XCTAssertFalse(InviteLink.saidThere(from: url), query)
            XCTAssertEqual(InviteLink.parse(url)?.saidThere, false, query)
            XCTAssertNotEqual(ClipLink.parse(url)?.saidThere, true, query)
        }
    }

    // MARK: The App Clip

    private func night(mine: String? = "a", canAsk: Bool = true) -> ClipNight {
        ClipNight(id: nightId, title: "WV Holiday Bar Crawl", date: "2026-12-19", area: nil, ownerName: "Sam", stops: [],
                  taggedNew: [.init(id: "a", name: "Jo"), .init(id: "b", name: "Mia")], onLore: ["Ava"], claimTagId: mine,
                  canAsk: canAsk, coverURL: nil)
    }

    func testOnlySomeoneAddedSaysIWasThere() {
        let personal = ClipLink(nightId: nil, claimToken: token, shareToken: nil, inviteCode: nil)
        let shared = ClipLink(nightId: nightId, claimToken: nil, shareToken: share, inviteCode: nil)
        XCTAssertEqual(ClipInvite.button(night(), link: personal, isLive: true), .wasThere)
        XCTAssertEqual(ClipInvite.button(night(mine: nil), link: personal, isLive: true), .ask, "used by someone else")
        XCTAssertEqual(ClipInvite.button(night(), link: shared, isLive: true), .ask, "a share is never a claim")
        XCTAssertEqual(ClipInvite.button(night(mine: nil, canAsk: false), link: shared, isLive: true), .none)
        XCTAssertEqual(ClipInvite.button(night(mine: nil), link: personal, isLive: false), .wasThere)
        XCTAssertEqual(ClipInvite.button(night(mine: nil), link: shared, isLive: false), .ask)
    }

    func testTheServersAnswers() {
        func status(_ json: String) -> ClipTakeResult { ClipInvite.status(Data(json.utf8)) }
        XCTAssertEqual(status(#"[{"status":"claimed","night_id":"x","night_title":null}]"#), .claimed)
        XCTAssertEqual(status(#"[{"status":"asked","night_id":null}]"#), .asked)
        XCTAssertEqual(status(#"{"status":"on_night"}"#), .onNight)
        for bad in ["[]", "", "null", #"[{"status":"owner"}]"#, #"[{"status":null}]"#] { XCTAssertEqual(status(bad), .invalid, bad) }
        XCTAssertEqual(ClipInvite.next(.claimed), .rank)
        XCTAssertEqual(ClipInvite.next(.onNight), .rank)
        XCTAssertEqual(ClipInvite.next(.asked), .asked)
        XCTAssertEqual(ClipInvite.next(.invalid), .failed(ClipCopy.unavailable))
    }

    func testTheName() {
        XCTAssertEqual(ClipInvite.startingName(.person("a"), night: night()), "Jo")
        XCTAssertEqual(ClipInvite.startingName(.ask, night: night()), "", "never someone else's")
        XCTAssertEqual(ClipInvite.accountName(typed: " Jo  K ", given: "Joanna", family: "King"), "Jo K")
        XCTAssertEqual(ClipInvite.accountName(typed: " ", given: "Joanna", family: "King"), "Joanna King")
        XCTAssertNil(ClipInvite.accountName(typed: "", given: nil, family: nil))
    }

    func testTheWords() {
        XCTAssertEqual(ClipInvite.endDetail(owner: "Sam", onLore: ["Ava", "sam"], hasPhotos: true),
                       "With Sam and Ava. See their photos, and add yours, in Lore.")
        XCTAssertEqual(ClipInvite.endDetail(owner: "", onLore: [], hasPhotos: false), "Add your photos in Lore.")
        XCTAssertEqual(ClipInvite.askedDetail(owner: "Sam"), "If Sam adds you, the night is yours to rank.")
        XCTAssertEqual(ClipGut.allCases.map(ClipInvite.gutTitle), ["Loved it", "Good", "Meh"])
        XCTAssertEqual(NightAskRules.askButton(owner: "Sam Lee", invite: true), "Ask Sam to add you")
        XCTAssertEqual(NightAskRules.askButton(owner: nil, invite: true), "Ask to be added")
        XCTAssertEqual(NightAskRules.askButton(owner: "Sam", invite: false), "I was there")
    }

    func testTheHandOffSaysWhatWasAnswered() throws {
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        var h = ClipHandoff(accessToken: "a", refreshToken: "r", userId: "u", username: "jo", savedAt: now, nightId: nightId)
        let old = try XCTUnwrap(ClipHandoff.decode(try h.encoded(), now: now))
        XCTAssertNil(old.saidThere)
        XCTAssertNil(old.gut)
        h.saidThere = true
        h.gut = .fine
        XCTAssertEqual(ClipHandoff.decode(try h.encoded(), now: now), h)
    }
}
