import SwiftUI
import LoreCore

/// The people on Edit night: their faces, and the row that opens "Who was there?", the same screen
/// as logging. A tap on someone who is only a name (an old night's "with" text) opens it to match
/// them to a friend or contact. That screen saves on its own, as Re-rank does here.
struct EditNightPeople: View {
    @ObservedObject var model: AppModel
    let nightId: String
    /// Lore accounts on the night (`AppModel.friendsOn`).
    let tagged: [SBFriend]
    /// Its tags have been asked for: the screen opens with everyone filled in.
    let tagsKnown: Bool
    var nightTitle: String = ""
    var preview: InviteNightPreview? = nil
    /// Photos picked here that aren't saved yet: two or more faces in them change what the row asks.
    var newPhotos: [UIImage]
    @StateObject private var facesAsk: NightFacesAsk
    /// "Who was there?" has been opened from the row while it asked about the faces: it's plain after that.
    @State private var askedAboutFaces = false

    struct Opening: Identifiable {
        let id = UUID()
        var matching: String? = nil
        /// Set as it opens, so the words never change while you're reading them.
        var asksAboutFaces = false
    }
    @State private var opening: Opening?
    /// Only me: nobody is asked about and no invite goes out, so only the faces are here.
    @ObservedObject private var visibility = OwnNightVisibility.shared
    /// Goes up when the screen closes: the invites under the faces are read again.
    @State private var edits = 0
    @ScaledMetric(relativeTo: .caption) private var labelWidth: CGFloat = 64
    @ScaledMetric(relativeTo: .body) private var scaledCircle: CGFloat = WhoIconMetrics.baseCircle

    /// `faceFinder` is the phone's Vision unless a test passes its own.
    init(model: AppModel, nightId: String, tagged: [SBFriend], tagsKnown: Bool, nightTitle: String = "",
         preview: InviteNightPreview? = nil, newPhotos: [UIImage] = [], faceFinder: NightFaceFinder = NightFaceFinder()) {
        self.model = model
        self.nightId = nightId
        self.tagged = tagged
        self.tagsKnown = tagsKnown
        self.nightTitle = nightTitle
        self.preview = preview
        self.newPhotos = newPhotos
        _facesAsk = StateObject(wrappedValue: NightFacesAsk(finder: faceFinder))
    }

    /// Photos are looked at as they are while logging: not on an Only me night, nor on your copy of a friend's.
    private var looksAtPhotos: Bool {
        !visibility.hidesSharing(nightId) && RankedCopies.source(of: nightId) == nil && tagsKnown && !askedAboutFaces
    }

    private var icons: [WhoIcon] {
        WhoPeople(person: model.db.evenings[nightId]?.person ?? "", tagged: tagged).icons()
    }

    var body: some View {
        let icons = self.icons
        let isHidden = visibility.hidesSharing(nightId)
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            FieldLabel(label: "People")
            if !icons.isEmpty {
                WrapHStack(spacing: Theme.spaceSM) {
                    ForEach(icons) { icon in tile(icon) }
                }
                if !isHidden, icons.contains(where: { !$0.isOnLore }) {
                    Text(WhoMatchCopy.hint).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !isHidden {
                let asks = facesAsk.shows && looksAtPhotos && icons.isEmpty
                WhoWasThereAskRow(hasPeople: !icons.isEmpty, faces: asks) {
                    opening = Opening(asksAboutFaces: asks)
                    if asks { askedAboutFaces = true }
                }
            }
            // People who haven't joined yet: their invite.
            if isServerUUID(nightId), !isHidden {
                PendingInvitesSection(nightId: nightId, nightTitle: nightTitle, preview: preview).id(edits)
            }
        }
        .disabled(!tagsKnown)
        .looksForFaces(facesAsk, in: newPhotos, offered: looksAtPhotos, onNight: icons.count)
        .sheet(item: $opening, onDismiss: { edits += 1 }) { opened in
            WhoWasThereSheet(model: model, nightId: nightId, tagged: tagged, matching: opened.matching,
                             asksAboutFaces: opened.asksAboutFaces,
                             isPresented: Binding(get: { opening != nil }, set: { if !$0 { opening = nil } }))
        }
    }

    /// Someone on Lore opens their profile, as their chip did; a name opens the match.
    @ViewBuilder private func tile(_ icon: WhoIcon) -> some View {
        switch icon.kind {
        case .lore(let friend):
            ProfileLink(ref: FriendRef(friend)) { face(icon) }
                .accessibilityLabel("\(icon.name), on Lore")
        case .pending:
            Button { opening = Opening(matching: icon.name) } label: { face(icon) }
                .buttonStyle(.plain)
                .accessibilityLabel("\(icon.name), not on Lore yet")
                .accessibilityHint("Matches this name to a friend or contact")
                .disabled(visibility.hidesSharing(nightId))
        }
    }

    private func face(_ icon: WhoIcon) -> some View {
        let circle = WhoIconMetrics.circleSize(scaled: scaledCircle)
        return VStack(alignment: .leading, spacing: Theme.spaceXS) {
            PersonCircle(icon: icon, size: circle, showsBadge: false)
            Text(icon.shortName).font(Theme.caption).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: circle)
        }
        .frame(width: WhoIconMetrics.columnWidth(label: labelWidth, circle: circle), alignment: .leading)
        .contentShape(Rectangle())
    }
}

#if DEBUG
// MARK: - Screenshots

enum WhoPeopleShots {
    static let screens = ["who-match", "who-contact-match", "who-contact-match-dark", "who-contacts-ask", "who-contacts-limited", "edit-night-people",
                          "edit-night-people-dark", "edit-night-faces-dark", "edit-night-added-faces-dark", "edit-night-who-faces-dark", "who-page-faces-dark"]
    static let nightId = "shot-people"
    static let sam = SBFriend(id: "0de00000-0000-4000-8000-0000000000b1", username: "samokafor",
                              displayName: "Sam Okafor", avatarUrl: nil)
    /// The same night with nobody on it, and a stop to add photos to.
    static var untagged: AppDatabase {
        var db = emptyDatabase()
        db.evenings[nightId] = Evening(id: nightId, title: "WV Holiday Bar Crawl", person: "",
                                       date: "2026-12-12", stopIds: ["shot-dante"])
        db.items["shot-dante"] = Venue(id: "shot-dante", name: "Dante", category: .dinner, eveningId: nightId,
                                       bucket: .loved, timeMinutes: 19 * 60)
        return db
    }
    static let theo = SBFriend(id: "0de00000-0000-4000-8000-0000000000c3", username: "theol",
                               displayName: "Theo Lam", avatarUrl: nil)

    /// A night from before faces: Sam is on Lore, Theo and Dev are only names.
    static var database: AppDatabase {
        var db = emptyDatabase()
        db.evenings[nightId] = Evening(id: nightId, title: "WV Holiday Bar Crawl", person: "Sam Okafor, Theo and Dev",
                                       date: "2026-12-12", stopIds: [])
        db.nightTags[nightId] = [NightTag(friend: sam, stopId: nil)]
        return db
    }
}

/// Made-up people only: no contacts are read and nothing is sent.
struct WhoPeopleShotScreen: View {
    let name: String
    @StateObject private var model = AppModel()
    @State private var person = "Sam Okafor, Theo and Dev"
    @State private var tagged = [WhoPeopleShots.sam]
    @State private var nobody = ""
    @State private var none: [SBFriend] = []

    var body: some View {
        switch name {
        case "who-match":
            WhoWasThereView(person: $person, tagged: $tagged, onSave: { _, _, _ in }, onSkip: {},
                            nightTitle: "WV Holiday Bar Crawl", matching: "Theo", skipTitle: "Cancel",
                            friends: [WhoPeopleShots.sam, WhoPeopleShots.theo],
                            contacts: [WhoContact(id: "c1", name: "Theo Park", phone: "(555) 201-0144")])
                .padding(18)
        case "who-contact-match", "who-contact-match-dark":
            // Jo's card has a number that is on an account you don't follow.
            WhoWasThereView(person: $nobody, tagged: $none, onSave: { _, _, _ in }, onSkip: {},
                            nightTitle: "WV Holiday Bar Crawl",
                            contactResults: [ContactPickResult(
                                contact: PickedContact(id: "c2", givenName: "Jo", phones: ["(555) 201-0145"]),
                                outcome: .confirm(SBFriend(id: "0de00000-0000-4000-8000-0000000000d4", username: "jo_r",
                                                           displayName: "Jo Reyes", avatarUrl: nil), name: "Jo"))],
                            book: WhoContactBook(fixed: []), friends: [WhoPeopleShots.sam])
                .padding(18)
                .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
        case "who-contacts-ask", "who-contacts-limited":
            WhoWasThereView(person: $nobody, tagged: $none, onSave: { _, _, _ in }, onSkip: {},
                            nightTitle: "WV Holiday Bar Crawl",
                            book: WhoContactBook(fixed: [], access: name == "who-contacts-ask" ? .notDetermined : .limited),
                            friends: [WhoPeopleShots.sam])
                .padding(18)
        case "who-page-faces-dark":
            // The night's own page, its photos with two or more faces in them and nobody on it yet.
            LogNightView(flow: .constant(LogNightShotScreen.flow(named: false)), auth: AuthModel(), onClose: {}, animatesIn: false,
                         clock: { Date(timeIntervalSince1970: 1797782400) },
                         whoFaces: ["Ava", "Leo", "Mia", "Jo"].map(ShareEndShotScreen.face), asksAboutFaces: true)
                .preferredColorScheme(.dark)
        case "edit-night-faces-dark":
            // Edit night's row once photos with faces are added to a night with nobody on it, over the usual one.
            VStack(alignment: .leading, spacing: Theme.spaceXL) {
                WhoWasThereAskRow(hasPeople: false, faces: true) {}
                WhoWasThereAskRow(hasPeople: false) {}
                Spacer()
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background.ignoresSafeArea())
            .preferredColorScheme(.dark)
        case "edit-night-added-faces-dark":
            // Edit night itself, a photo with two faces in it just added to its stop.
            editNight(of: WhoPeopleShots.untagged, picked: ["shot-dante": [ScreenshotHarness.placeholderPhoto(.systemOrange, "fork.knife")]])
                .preferredColorScheme(.dark)
        case "edit-night-who-faces-dark":
            // The screen its row opens then.
            WhoWasThereView(person: $nobody, tagged: $none, onSave: { _, _, _ in }, onSkip: {},
                            nightTitle: "WV Holiday Bar Crawl",
                            planJoiners: [WhoPeopleShots.sam, WhoPeopleShots.theo], skipTitle: "Cancel",
                            book: WhoContactBook(fixed: []), friends: [WhoPeopleShots.sam, WhoPeopleShots.theo],
                            asksAboutFaces: true)
                .padding(18)
                .background(Theme.background.ignoresSafeArea())
                .preferredColorScheme(.dark)
        default:
            editNight(of: WhoPeopleShots.database).preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
        }
    }

    /// The night first: Edit night reads its fields as it appears.
    @ViewBuilder private func editNight(of db: AppDatabase, picked: [String: [UIImage]] = [:]) -> some View {
        if model.db.evenings[WhoPeopleShots.nightId] != nil {
            EditNightView(eveningId: WhoPeopleShots.nightId, model: model, isPresented: .constant(true),
                          pickedPhotos: picked, faceFinder: NightFaceFinder(count: { _ in 2 }))
        } else {
            Color.clear.onAppear { model.db = db }
        }
    }
}
#endif
