#if DEBUG
import SwiftUI
import LoreCore

// Debug builds only: the People tab's screens for PR screenshots (`-LoreShotScreen <name>`), drawn
// as if `LaunchFlags.profileV2` were on. Made-up people, no network calls.
//
// - `people-web-8`: your web with 8 people ("Web-8"): Ben, Jake, Sam, Ava, Theo (private, a lock),
//   Nina, and Gwen and Leo (not on Lore: dashed, Invite). Ben's card is open over the page.
// - `people-web-40`: about 40 people ("Web-40"): your closest 15, "More" for the rest (no number),
//   "Ben 12" counts, Sam's face from your latest night together, and no name on a face.
// - `people-web-private-card`: the same web with a private account's card open ("Private
//   account", nothing more).
// - `people-web-sam-card`: Sam's card: no profile photo, so the photo from your latest night
//   together (WV Holiday Bar Crawl) is his face and the card's photo.
// - `people-list`: the same 8 as the list ("Web-List").
// - `people-list-empty`: a brand-new account: the web with just you, "Your people show up here"
//   and "Log a night".
// - `people-web-friend`: Sam's web ("Web-Friend"): You, Lore users only, and "+3 private".
// - `people-web-xl`: your 8 at an accessibility text size: it opens on the list ("Web-XL").
// - `people-web-follows`: no nights with anyone yet, 3 people you follow: three small faces on the
//   outer ring, Dana's card open ("No nights together yet", no See nights).

enum PeopleListShots {
    static let screens = ["people-web-8", "people-web-40", "people-list", "people-list-empty",
                          "people-web-friend", "people-web-xl", "people-web-follows",
                          "people-web-private-card", "people-web-sam-card",
                          // Your web grows with you: your profile at each tier (WebMomentViews.swift).
                          "web-tier-you-1", "web-tier-you-2", "web-tier-you-3", "web-tier-you-4", "web-tier-you-1-light"]

    private static func id(_ n: Int) -> String { String(format: "0de00000-0000-4000-8000-0000000d%04d", n) }

    private static func person(_ n: Int, _ name: String, _ nights: Int, last: String = "2026-11-21",
                               title: String? = nil, isPrivate: Bool = false) -> OwnLorePerson {
        OwnLorePerson(userId: id(n), username: name.lowercased(), displayName: name, nightsTogether: nights,
                      lastNightAt: last, isPrivate: isPrivate, lastNightTitle: title)
    }

    /// "Web-8".
    static var eight: OwnPeople {
        OwnPeople(userId: ProfileShots.rileyId, lore: [
            person(1, "Ben", 12, last: "2026-11-20", title: "Birthday at Bar Lucia"),
            OwnLorePerson(userId: ProfileShots.samId, username: "samokafor", displayName: "Sam Okafor",
                          nightsTogether: 9, lastNightAt: "2026-12-12", lastNightTitle: "WV Holiday Bar Crawl"),
            person(2, "Jake", 4, last: "2026-11-20", title: "Birthday at Bar Lucia"),
            person(3, "Ava", 3),
            person(4, "Theo", 2, isPrivate: true),
            person(5, "Nina", 1, title: "Employees Only"),
        ], notOnLore: [
            OwnNamedPerson(name: "Gwen", nightsTogether: 3, lastNightAt: "2026-11-20"),
            OwnNamedPerson(name: "Leo", nightsTogether: 1, lastNightAt: "2026-11-20", canResend: true,
                           inviteToken: "shot-token", inviteNightId: nil),
        ])
    }

    /// "Web-40": 3 inner, 9 middle, 28 on the outer ring.
    static var forty: OwnPeople {
        var lore = [person(1, "Ben", 12, last: "2026-11-20", title: "Birthday at Bar Lucia"), person(2, "Jake", 7),
                    person(3, "Sam", 5), person(4, "Ava", 4), person(5, "Theo", 4),
                    person(6, "Nina", 3, isPrivate: true), person(7, "Omar", 3), person(8, "Zoe", 2),
                    person(9, "Eli", 2), person(10, "Ivy", 2), person(11, "Max", 2, isPrivate: true),
                    person(12, "Rae", 2)]
        let once = ["Kai", "Dev", "Gia", "Hal", "Uma", "Cal", "Fin", "Wes", "Ada", "Bo", "Cy", "Dot", "Ed",
                    "Flo", "Gus", "Ida", "Jo", "Kit", "Lou", "Mo", "Ned", "Ora", "Pat", "Quin", "Ros", "Tam"]
        for (i, name) in once.enumerated() {
            lore.append(person(20 + i, name, 1, last: String(format: "2026-%02d-15", 1 + i % 12)))
        }
        return OwnPeople(userId: ProfileShots.rileyId, lore: lore, notOnLore: [
            OwnNamedPerson(name: "Gwen", nightsTogether: 3),
            OwnNamedPerson(name: "Leo", nightsTogether: 1),
        ])
    }

    /// Two of you: one person with nights together.
    static var one: OwnPeople {
        OwnPeople(userId: ProfileShots.rileyId, lore: [
            OwnLorePerson(userId: ProfileShots.samId, username: "samokafor", displayName: "Sam Okafor",
                          nightsTogether: 9, lastNightAt: "2026-12-19", lastNightTitle: "WV Holiday Bar Crawl"),
        ], notOnLore: [])
    }

    /// Your table: three.
    static var three: OwnPeople {
        OwnPeople(userId: ProfileShots.rileyId, lore: [
            OwnLorePerson(userId: ProfileShots.samId, username: "samokafor", displayName: "Sam Okafor",
                          nightsTogether: 10, lastNightAt: "2026-12-19"),
            person(3, "Ava", 3), person(2, "Jake", 1),
        ], notOnLore: [])
    }

    /// Three people you follow, no nights with any of them yet (Dana is private: you follow her,
    /// so no lock).
    static var threeFollows: [OwnLorePerson] {
        [OwnLorePerson(userId: id(31), username: "dana", displayName: "Dana", nightsTogether: 0,
                       isPrivate: true, iFollow: true),
         OwnLorePerson(userId: id(32), username: "omar", displayName: "Omar", nightsTogether: 0, iFollow: true),
         OwnLorePerson(userId: id(33), username: "zoe", displayName: "Zoe", nightsTogether: 0, iFollow: true)]
    }

    /// Sam's people ("Web-Friend"), with you (Riley) in them and three private accounts.
    static var samCircle: CirclePayload {
        func m(_ n: Int, _ name: String, _ nights: Int, mutual: Bool = false) -> CircleMember {
            CircleMember(userId: id(n), username: name.lowercased(), displayName: name, nightsTogether: nights,
                         weight: nights, lastNightAt: "2026-11-21", isMutual: mutual)
        }
        return CirclePayload(userId: ProfileShots.samId, members: [
            CircleMember(userId: ProfileShots.rileyId, username: "rileypark", displayName: "Riley Park",
                         nightsTogether: 9, weight: 14, lastNightAt: "2026-12-12"),
            m(2, "Jake", 6, mutual: true), m(1, "Ben", 4, mutual: true), m(3, "Ava", 3), m(7, "Omar", 2),
            m(8, "Zoe", 1), m(9, "Eli", 1),
        ], edges: [], privateCount: 3)
    }
}

/// One People screenshot screen. `ScreenshotHarness` opens it for `PeopleListShots.screens`.
struct PeopleListShotScreen: View {
    let name: String
    @ObservedObject var auth: AuthModel
    @StateObject private var model = AppModel()
    @State private var tab: ProfileTab = .nights
    @State private var scroll: ProfileScrollRequest? = nil
    @State private var headerSheet: ProfileHeaderSheet? = nil
    @State private var showFriend = false

    private var isEmpty: Bool { name == "people-list-empty" }

    private var fixture: ProfileFixture {
        if isEmpty {
            var dana = ProfileShots.danaFixture
            dana.v2 = ProfileV2Fixture(circle: .empty, people: .empty, myId: ProfileV2Shots.danaId, initialTab: .people)
            return dana
        }
        var riley = ProfileShots.rileyFixture
        var v2 = ProfileV2Fixture(circle: .empty, people: PeopleListShots.eight, myId: ProfileShots.rileyId,
                                  initialTab: .people)
        switch name {
        case "people-web-8":
            v2.peopleMode = .web
            v2.peopleSelection = "0de00000-0000-4000-8000-0000000d0001"   // Ben
        case "people-web-40":
            v2.people = PeopleListShots.forty
            v2.peopleMode = .web
        case "people-web-private-card":
            v2.people = PeopleListShots.forty
            v2.peopleMode = .web
            v2.peopleSelection = "0de00000-0000-4000-8000-0000000d0006"   // Nina, private
        case "people-web-sam-card":
            v2.peopleMode = .web
            v2.peopleSelection = ProfileShots.samId
        case "people-list":
            v2.peopleMode = .list
        case "web-tier-you-1", "web-tier-you-1-light":
            v2.people = PeopleListShots.one
        case "web-tier-you-2":
            v2.people = PeopleListShots.three
        case "web-tier-you-3":
            v2.peopleMode = .web
        case "web-tier-you-4":
            v2.people = PeopleListShots.forty
            v2.peopleMode = .web
        case "people-web-follows":
            v2.people = OwnPeople(userId: ProfileShots.rileyId, lore: [], notOnLore: [])
            v2.follows = PeopleListShots.threeFollows
            v2.peopleMode = .web
            v2.peopleSelection = "0de00000-0000-4000-8000-0000000d0031"   // Dana
        default:
            break   // people-web-xl: whatever the text size picks (the list)
        }
        riley.v2 = v2
        return riley
    }

    var body: some View {
        sized(
            ZStack {
                Theme.background.ignoresSafeArea()
                VStack(spacing: 0) {
                    HeaderView(tab: .profile, followRequests: 0)
                    ProfileView(model: model, auth: auth, profileTab: $tab, scrollRequest: $scroll,
                                headerSheet: $headerSheet, fixture: fixture)
                    TabBarView(tab: .profile, onTab: { _ in }, onAdd: {})
                }
            }
        )
        .sheet(isPresented: $showFriend) {
            NavigationStack {
                FriendProfileView(ref: FriendRef(id: ProfileShots.samId, username: "samokafor"),
                                  fixture: ProfileShots.samFixture,
                                  v2Fixture: ProfileV2Fixture(circle: PeopleListShots.samCircle, peopleMode: .web,
                                                              myId: ProfileShots.rileyId, initialTab: .people))
                    .environment(\.nightScoresVisible, model.nightScoresVisible)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Done") { showFriend = false }.foregroundColor(Theme.accent)
                        }
                    }
            }
        }
        .onAppear {
            let db = isEmpty ? emptyDatabase() : ProfileShots.rileyDatabase
            model.db = db
            MyNightsSnapshot.shared.db = db
            MyNightsSnapshot.shared.userId = ProfileShots.rileyId
            MyNightsSnapshot.shared.initial = "R"
            if name == "people-web-friend" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showFriend = true }
            }
        }
    }

    /// `people-web-xl` at an accessibility text size, whatever the simulator's.
    @ViewBuilder private func sized<Content: View>(_ content: Content) -> some View {
        if name.hasPrefix("web-tier-you") {
            // As the web tiers mockup draws them: dark, and one in light.
            content.preferredColorScheme(name.hasSuffix("-light") ? .light : .dark)
        } else if name == "people-web-xl" {
            content.dynamicTypeSize(.accessibility2)
        } else {
            content
        }
    }
}
#endif
