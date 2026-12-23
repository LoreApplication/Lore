#if DEBUG
import SwiftUI
import LoreCore

// Debug builds only: Hall of Fame, reactions and the feed's rank chip for PR screenshots
// (`-LoreShotScreen <name>`). Made-up nights and people (no "Priya", no "Tacos and a long walk"),
// drawn photos (`ProfileShots.photos`), no network, nothing saves. A `-dark` name is dark mode.
//
// - `hof-reveal-ask`(-dark): the reveal with the quiet "Hall of Fame?" card under the rank (the
//   mockup's dashed slot and Yes).
// - `hof-reveal-marked`(-dark): the same once it's in: the orb filled, "Hall of Fame", "On your
//   profile. Tap to undo.", the warm edge and glow.
// - `hof-reveal-full`(-dark): 2026 already holds 5 nights: "Your 2026 Hall of Fame is full", Swap one out.
// - `hof-swap`(-dark): the Make room sheet over the reveal with a full year.
// - `hof-night`(-dark): your night page: the orb over Sam's and Ben's faces, "Sam and Ben put
//   this in their Hall of Fame", "You did too", and Send to Sam, Ben and Maya.
// - `hof-profile`(-dark): your profile with the Hall of Fame shelf, over the calendar.
// - `hof-profile-friend`: Sam's profile with his Hall of Fame shelf.
// - `hof-card`: the share card with the orb and "Hall of Fame" on the ticket's stub, and
//   `hof-card-plain`, the same night's card without it ("Admit two").
// - `hof-feed`(-dark): friends' nights in the feed: the rank chip ("#4 · 8.9") on a top-10 night,
//   in dark glass on the cover, the score alone on a #14, faces and words for reactions, and
//   "maya and Jake put this in their Hall of Fame".
// - `hof-orbs`(-dark): the orb at every size it's drawn, still and breathing, on dark and light.

enum HallOfFameShots {
    static let screens = ["hof-reveal-ask", "hof-reveal-ask-dark", "hof-reveal-marked", "hof-reveal-marked-dark", "hof-reveal-full", "hof-reveal-full-dark",
                          "hof-swap", "hof-swap-dark", "hof-night", "hof-night-dark", "hof-profile", "hof-profile-dark",
                          "hof-profile-friend", "hof-card", "hof-card-plain", "hof-feed", "hof-feed-dark", "hof-orbs", "hof-orbs-dark"]

    static func base(_ name: String) -> String {
        name.hasSuffix("-dark") ? String(name.dropLast("-dark".count)) : name
    }

    static let revealNightId = "0de00000-0000-4000-8000-0000000f0f01"

    /// Five 2026 nights already in: the reveal's night makes six.
    static var fullYear: [HallOfFameMark] {
        ["2026-11-14", "2026-10-31", "2026-08-22", "2026-06-05", "2026-03-14"].enumerated().map { i, day in
            HallOfFameMark(nightId: "0de00000-0000-4000-8000-0000000f0e0\(i)", day: day)
        }
    }

    static let fullYearTitles = [
        "0de00000-0000-4000-8000-0000000f0e00": "Ade's 30th on the roof",
        "0de00000-0000-4000-8000-0000000f0e01": "Halloween",
        "0de00000-0000-4000-8000-0000000f0e02": "Karaoke till close",
        "0de00000-0000-4000-8000-0000000f0e03": "Jazz at Smalls",
        "0de00000-0000-4000-8000-0000000f0e04": "Dante after work",
    ]

    static var revealResult: RevealResult {
        var result = RevealShareShotScreen.result("share-card-reveal")
        result.nightId = revealNightId
        return result
    }

    static func revealResult(person: String) -> RevealResult {
        let r = revealResult
        var out = RevealResult(nightScore: r.nightScore, position: 1, total: r.total, aggregate: r.aggregate,
                               stops: r.stops, person: person, title: r.title, bucket: r.bucket,
                               showNightScore: r.showNightScore, showStopScores: r.showStopScores,
                               date: r.date, nightId: revealNightId, rankedNights: r.total)
        out.photos = r.photos
        return out
    }

    private static let sam = HallOfFamePerson(userId: NightPageShots.sam.id, name: "Sam", avatarURL: NightPageShots.sam.avatarUrl)
    private static let ben = HallOfFamePerson(userId: NightPageShots.ben.id, name: "Ben")

    static var nightFixture: NightPageFixture {
        var fixture = NightPageShots.screen("night-page").fixture
        fixture.hallOfFamePeople = [sam, ben]
        // No map tiles offline: the route card was a blank grey box.
        fixture.drawsMap = true
        return fixture
    }

    /// Feed cards: a friend's #4 (chip), a friend's #14 (score only), and one in its owner's Hall of Fame.
    static var feedPosts: [FeedPost] {
        func post(_ n: Int, who: String, owner: String, title: String, person: String, score: Double, rank: Int,
                  photo: String, stops: [String], date: String) -> FeedPost {
            var p = FeedPost(id: "0de00000-0000-4000-8000-0000000f0d0\(n)", who: who, initials: String(who.prefix(1)).uppercased(),
                             when: "\(n * 3)h", dateLabel: formatDateLabel(date), title: title, person: person,
                             score: score,
                             stops: stops.map { FeedStop(name: $0, category: .drinks, subtype: nil, highlight: false, repeatCount: 1) },
                             photoURLs: ProfileShots.photos[photo].map { [$0] } ?? [],
                             rankContext: "", comments: n, ownerId: owner, nightDate: date,
                             nightId: "0de00000-0000-4000-8000-0000000f0d0\(n)")
            p.rankPosition = rank
            p.coverURL = p.photoURLs.first
            return p
        }
        let maya = "0de00000-0000-4000-8000-0000000f0c01", jake = "0de00000-0000-4000-8000-0000000f0c02"
        let leo = "0de00000-0000-4000-8000-0000000f0c03", nia = "0de00000-0000-4000-8000-0000000f0c04"
        var a = post(1, who: "maya", owner: maya, title: "WV Holiday Bar Crawl", person: "Ben, Jake",
                     score: 9.6, rank: 1, photo: "pisellino", stops: ["Dante", "Bar Pisellino", "Employees Only"],
                     date: "2026-12-18")
        a.hallOfFame = true
        a.hallOfFamePeople = [HallOfFamePerson(userId: maya, name: "Maya"), HallOfFamePerson(userId: jake, name: "Jake")]
        a.reactions = [NightReaction(userId: jake, name: "Jake", kind: .legendary),
                       NightReaction(userId: leo, name: "Leo", kind: .next),
                       NightReaction(userId: nia, name: "Nia", kind: .legendary)]
        var b = post(2, who: "jake", owner: jake, title: "Jazz, then a late slice", person: "Leo", score: 8.9, rank: 4,
                     photo: "lucien", stops: ["Smalls", "Joe's Pizza"], date: "2026-12-16")
        b.reactions = [NightReaction(userId: nia, name: "Nia", kind: .next)]
        let c = post(3, who: "leo", owner: leo, title: "Dumplings, then dancing", person: "", score: 7.8, rank: 14,
                     photo: "neon", stops: ["Nom Wah", "Le Bain"], date: "2026-12-12")
        return [a, b, c]
    }
}

/// One `hof-…` screen. `ScreenshotHarness` opens it for `HallOfFameShots.screens`.
struct HallOfFameShotScreen: View {
    let name: String
    @ObservedObject var auth: AuthModel
    @StateObject private var model = AppModel()
    @State private var ready = false
    @State private var tab: ProfileTab = .nights
    @State private var scroll: ProfileScrollRequest? = nil
    @State private var headerSheet: ProfileHeaderSheet? = nil

    private var base: String { HallOfFameShots.base(name) }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if ready { content }
        }
        .onAppear(perform: setUp)
    }

    @ViewBuilder private var content: some View {
        switch base {
        case "hof-reveal-ask", "hof-reveal-marked", "hof-reveal-full":
            reveal
        case "hof-swap":
            // Over the screen it opens from: the reveal with a full year.
            reveal.sheet(isPresented: .constant(true)) {
                HallOfFameSwapSheet(year: 2026, nights: HallOfFameShots.fullYear,
                                    titleFor: { HallOfFameShots.fullYearTitles[$0] }, onSwap: { _ in })
            }
        case "hof-night":
            NightRecapView(eveningId: NightPageShots.halloweenId, model: model, isPresented: .constant(true),
                           fixture: HallOfFameShots.nightFixture)
        case "hof-profile":
            VStack(spacing: 0) {
                HeaderView(tab: .profile, followRequests: 0)
                ProfileView(model: model, auth: auth, profileTab: $tab, scrollRequest: $scroll,
                            headerSheet: $headerSheet, fixture: ProfileV2Shots.ownFixture(tab: .nights))
                TabBarView(tab: .profile, onTab: { _ in }, onAdd: {})
            }
            // The shelf sits just over the calendar, far below the fold: scroll it into view.
            // An `@<page>` shot does its own scrolling.
            // Again every half second for 5 s: one scroll can miss a slow start. Each is
            // measured from the page's end, so repeats don't add up. `wait_for` in ci-screenshots.sh allows 7 s.
            .task {
                guard ScreenshotHarness.page == 1 else { return }
                for _ in 0..<10 {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    ShotPage.scroll(upFromEnd: 300)
                }
            }
        case "hof-profile-friend":
            NavigationStack {
                FriendProfileView(ref: FriendRef(id: ProfileShots.samId, username: "samokafor"),
                                  fixture: ProfileShots.samFixture, v2Fixture: friendFixture)
                    .environment(\.nightScoresVisible, true)
            }
        case "hof-card", "hof-card-plain":
            card(hallOfFame: base == "hof-card")
        case "hof-feed":
            // As RootView draws Feed: header, the cards, the tab bar.
            FeedCardsShot(posts: HallOfFameShots.feedPosts, initial: "R")
        default:
            orbs
        }
    }

    /// The reveal edge to edge, as the add flow shows it.
    private var reveal: some View {
        RevealStepView(result: HallOfFameShots.revealResult(person: "Ben, Jake"), onDone: {},
                       nightTitle: { HallOfFameShots.fullYearTitles[$0] }, animatesIn: false)
    }

    private var friendFixture: ProfileV2Fixture {
        var v2 = ProfileV2Shots.friendFixture
        v2.friendHallOfFame = [
            SBHallOfFameNight(id: "0de00000-0000-4000-8000-00000000d001", date: "2026-11-14", title: "Ade's 30th on the roof"),
            SBHallOfFameNight(id: "0de00000-0000-4000-8000-00000000d002", date: "2026-12-05", title: "Karaoke for Kemi"),
        ]
        return v2
    }

    private func card(hallOfFame: Bool) -> some View {
        var data = RevealStepView.shareData(for: HallOfFameShots.revealResult(person: "Ben, Jake"))
        data.hallOfFame = hallOfFame
        let main = data.photoURLs.first.flatMap { data.localImages[$0] }
        return ShareCardView(data: data, images: data.localImages, backdrop: main.flatMap(NightBackdrop.make(from:)))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The orb at each size, still and breathing, on the page's ground and on a light card.
    private var orbs: some View {
        VStack(spacing: Theme.spaceXL) {
            HallOfFameTitle(orbSize: 30, font: HallOfFameFont.italic(22, relativeTo: .title3, semibold: true))
            HStack(spacing: Theme.spaceLG) {
                ForEach([22, 30, 44, 52, 72], id: \.self) { size in HallOfFameOrb(size: CGFloat(size)) }
            }
            HStack(spacing: Theme.spaceLG) {
                ForEach([22, 30, 44, 52, 72], id: \.self) { size in HallOfFameOrb(size: CGFloat(size), breathes: false) }
            }
            HStack(spacing: Theme.spaceLG) {
                HallOfFameOrb(size: 52, filled: false)
                HallOfFameOrb(size: 52)
            }
            HStack(spacing: Theme.spaceLG) {
                ForEach([30, 52], id: \.self) { size in HallOfFameOrb(size: CGFloat(size)) }
                HallOfFameTitle()
            }
            .padding(Theme.spaceLG)
            .background(Color.white)
            .environment(\.colorScheme, .light)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG))
            HStack(spacing: Theme.spaceLG) {
                ForEach([30, 52], id: \.self) { size in HallOfFameOrb(size: CGFloat(size)) }
                HallOfFameTitle(color: .white)
            }
            .padding(Theme.spaceLG)
            .background(Color(hex: "141312"))
            .environment(\.colorScheme, .dark)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG))
        }
        .padding(Theme.pageEdge)
    }

    private func setUp() {
        switch base {
        case "hof-reveal-ask":
            HallOfFameStore.shared.setForScreenshots([])
        case "hof-reveal-marked":
            HallOfFameStore.shared.setForScreenshots([HallOfFameMark(nightId: HallOfFameShots.revealNightId, day: "2026-12-12")])
        case "hof-reveal-full", "hof-swap":
            HallOfFameStore.shared.setForScreenshots(HallOfFameShots.fullYear)
        case "hof-night":
            model.db = NightPageShots.database
            HallOfFameStore.shared.setForScreenshots([HallOfFameMark(nightId: NightPageShots.halloweenId, day: "2026-10-31")])
        case "hof-profile":
            let db = ProfileShots.rileyDatabase
            model.db = db
            MyNightsSnapshot.shared.db = db
            MyNightsSnapshot.shared.userId = ProfileShots.rileyId
            MyNightsSnapshot.shared.initial = "R"
            TopNightVisibilityStore.shared.setForScreenshots(true)
            // Three of Riley's nights, newest first on the shelf.
            let marks = db.eveningRank.prefix(4).dropFirst().compactMap { id in
                db.evenings[id].map { HallOfFameMark(nightId: id, day: $0.date) }
            }
            HallOfFameStore.shared.setForScreenshots(Array(marks))
        default:
            HallOfFameStore.shared.setForScreenshots([])
        }
        ready = true
    }
}
#endif
