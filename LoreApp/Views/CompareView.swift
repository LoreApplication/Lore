import SwiftUI
import LoreCore

// Compare with friends: you and the friends who were there each ranked the same night.
// Approved mockup "Compare with friends" (Dec 9). Data: compare_night(p_night_id), which
// returns the owner's night and each tagged friend's linked copy (nights.tagged_from_night_id).

/// Your own rankings of nights friends tagged you in: original night id -> your copy's id.
/// A cache only: the server's `nights.tagged_from_night_id` is the source of truth, and
/// `refresh` rebuilds this from it each time your nights load (a new device or a reinstall
/// starts empty). Written right away when you rank, so the buttons are right while it saves.
enum RankedCopies {
    private static let key = "lore.rankedCopies"
    static var all: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:] }
        set {
            UserDefaults.standard.set(newValue, forKey: key)
            RankedCopiesObserver.shared.changed()
        }
    }
    /// Rebuilds the cache from your nights as the server returned them. `keepCopies`: copies
    /// saved or saving in this run, which the fetch may not have seen yet.
    static func refresh(serverNights: [RankedCopyLink], keepCopies: Set<String>) {
        let next = refreshedRankedCopies(cached: all, serverNights: serverNights, keepCopies: keepCopies)
        if next != all { all = next }
    }
    static func copy(of source: String) -> String? { all[source.lowercased()] }
    static func source(of copy: String) -> String? {
        all.first { $0.value.lowercased() == copy.lowercased() }?.key
    }
    static func record(source: String, copy: String) {
        var map = all
        map[source.lowercased()] = copy.lowercased()
        all = map
    }
    /// Forgets every record. Log out and delete account call this: the next account to sign in
    /// on this phone has its own rankings.
    static func removeAll() {
        UserDefaults.standard.removeObject(forKey: key)
        RankedCopiesObserver.shared.changed()
    }
    /// Drops the record, but only if it still points at `copy` (a later copy may have replaced it).
    static func forget(source: String, copy: String) {
        var map = all
        guard map[source.lowercased()] == copy.lowercased() else { return }
        map.removeValue(forKey: source.lowercased())
        all = map
    }
}

/// Views that read `RankedCopies` observe this, so they redraw when the cache changes
/// (for example when your nights finish loading on a new device).
final class RankedCopiesObserver: ObservableObject {
    static let shared = RankedCopiesObserver()
    @Published private(set) var version = 0
    func changed() {
        if Thread.isMainThread { version += 1 } else { DispatchQueue.main.async { self.version += 1 } }
    }
}

/// The night "Compare with friends" opens on, or nil to hide the button: the friend's night
/// this one was ranked from, else this night when it's on the server and has tags (server or local).
func compareSource(nightId: String, rankedFrom: String?, tagFetch: NightTagFetch,
                   localTags: [NightTag]) -> String? {
    if let rankedFrom { return rankedFrom }
    guard SupabaseAPI.isUUID(nightId),
          !tagFetch.friends(on: nightId, local: localTags).isEmpty else { return nil }
    return nightId
}

/// A feed card asks the root view to open the add flow for "Rank it too".
final class RankTooRouter: ObservableObject {
    static let shared = RankTooRouter()
    @Published var request: FeedPost? = nil
}

/// The root view opens ranking, and SwiftUI can't present it over a sheet: one that a friend's night can
/// be open over closes when ranking is asked for.
private struct ClosesForRanking: ViewModifier {
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.onReceive(RankTooRouter.shared.$request) { if $0 != nil { dismiss() } }
    }
}

extension View {
    /// On a sheet's own root view.
    func closesForRanking() -> some View { modifier(ClosesForRanking()) }
}

extension FlowState {
    /// Starts ranking a friend's night as your own: same title, date and stops, linked back to it.
    /// Goes straight to ranking; there is nothing to log.
    init(rankingTaggedNight post: FeedPost) {
        self.init()
        phase = "rank"
        nightOnly = LaunchFlags.inviteIsTheNight
        nightTake = nightOnly ? post.knownTake : nil
        title = post.title
        person = post.who == "someone" ? "" : post.who
        date = post.nightDate.map { String($0.prefix(10)) } ?? todayLabel()
        // Coordinates and area come along, so the copy's stops land on your map and in Spots.
        stops = post.stops.enumerated().map { i, s in
            StopDraft(tmpId: IDGen.next(), name: s.name, category: s.category, highlight: false,
                      subtype: s.subtype, area: s.area, timeMinutes: s.timeMinutes ?? defaultStopTime(i),
                      latitude: s.latitude, longitude: s.longitude)
        }
        taggedFromNightId = post.nightId
        taggedFrom = post
    }

    /// Ranking a friend's night, with any extra stops from a night of yours that date merged in
    /// by time. Used when ranking is the fallback and you already logged more stops.
    init(rankingTaggedNight post: FeedPost, merging mine: [SharedNightJoinStop]) {
        self.init(rankingTaggedNight: post)
        guard !mine.isEmpty else { return }
        let creator = stops.map {
            SharedNightJoinStop(name: $0.name, timeMinutes: $0.timeMinutes, category: $0.category.rawValue,
                                area: $0.area, latitude: $0.latitude, longitude: $0.longitude, subtype: $0.subtype)
        }
        let merged = SharedNightJoin.merged(creator: creator, invitee: mine)
        stops = merged.enumerated().map { i, s in
            StopDraft(tmpId: IDGen.next(), name: s.name, category: Category(rawValue: s.category ?? "") ?? .other,
                      highlight: false, subtype: s.subtype, area: s.area,
                      timeMinutes: s.timeMinutes ?? defaultStopTime(i),
                      latitude: s.latitude, longitude: s.longitude)
        }
    }
}

struct CompareView: View {
    /// The original night (the owner's), whoever is looking.
    let sourceNightId: String
    let title: String
    let dateLabel: String
    /// The night's stored date ("yyyy-MM-dd"). A New Year's Eve shows as "Our NYE, ranked".
    var nightDate: String? = nil
    @Binding var isPresented: Bool
    /// Gets everyone's ranks. Tests pass their own, so they run offline.
    var fetch: (String) async throws -> [SBCompareRow] = { try await SupabaseAPI.shared.compareNight(nightId: $0) }

    @State private var sides: [CompareSide] = []
    @State private var loading = true
    @State private var loadError: String? = nil
    /// Set by Share; presents the share sheet with the rendered comparison.
    @State private var sharing: SharedImage? = nil
    /// A New Year's Eve's group pack, once it's ready with its pictures: its card takes the place of
    /// "Our NYE, ranked", here and on the image. Nil: everything as it was.
    @State private var pack: NYEPackData? = nil
    @State private var packImages = NYEPackImages()
    @State private var openPack: NYEPackData? = nil
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme

    private var me: CompareSide? { sides.first { $0.isMe } }
    private var friends: [CompareSide] { sides.filter { !$0.isMe } }

    var body: some View {
        CompareLayout(title: title, subtitle: subtitle,
                      shareTitle: pack != nil ? NewYearsPack.send
                          : ourNYEDate == nil ? "Share the comparison" : "Share the verdict",
                      onClose: { isPresented = false }, onShare: shareAction) {
            content
            rankYours
        }
        .loaderFades(loading && sides.isEmpty)
        .padding(18)
        .background(Theme.background.ignoresSafeArea())
        .task { await load() }
        .shareSheet($sharing)
        .fullScreenCover(item: $openPack) { data in
            NYEPackView(data: data, onOpened: { NYEPackStore().markOpened(data.id, userId: SupabaseAPI.shared.userId) })
        }
    }

    /// The night's date when it shows as "Our NYE, ranked", else nil (the usual cards).
    private var ourNYEDate: String? { showsOurNYE(nightDate: nightDate, sides: sides) ? nightDate : nil }

    /// Nil (no share button) until there's something to compare.
    private var shareAction: (() -> Void)? {
        // Your side of it is Only me: your rank isn't sent to anyone.
        let visibility = OwnNightVisibility.shared
        guard compareCanShare(sides), !visibility.hidesSharing(sourceNightId),
              !visibility.hidesSharing(RankedCopies.copy(of: sourceNightId)) else { return nil }
        return {
            sharing = SharedImage(render())
        }
    }

    private var subtitle: String {
        [dateLabel, compareWhoLine(sides)].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder private var content: some View {
        if loading && sides.isEmpty {
            ScreenLoading(screen: .night, padding: 40)
        } else if let loadError, sides.isEmpty {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                Text(compareLoadFailedText(loadError))
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                // While it loads again the spinner takes this place, so it can't be tapped twice.
                TextLinkButton(title: "Try again") { Task { await load() } }
            }
        } else if friends.isEmpty {
            Text("No one else has ranked this night yet. When a friend you tagged ranks it, you'll see both ranks here.")
                .font(Theme.body).foregroundColor(Theme.textSecondary)
        } else if let pack {
            NYEPackCard(data: pack, images: packImages)
            TextLinkButton(title: NewYearsPack.openAgain) { openPack = pack }
                .padding(.top, Theme.spaceSM)
        } else if let ourNYEDate {
            OurNYECard(sides: sides, nightDate: ourNYEDate)
        } else {
            CompareCards(sides: sides)
        }
    }

    /// You added your side and haven't ranked it: there's nothing of yours to compare until you do.
    @ViewBuilder private var rankYours: some View {
        if let app = OnlyMeHost.model, let copy = RankedCopies.copy(of: sourceNightId),
           YourSide.toRank(copy: copy, in: app.db) != nil {
            RankYourSideButton(model: app, nightDate: nightDate ?? "", copyId: { copy },
                               onClosed: { Task { await load() } })
                .padding(.top, Theme.spaceLG)
        }
    }

    private func load() async {
        loading = true
        do {
            let rows = try await fetch(sourceNightId)
            sides = compareSides(rows: compareSideRows(rows), myId: SupabaseAPI.shared.userId ?? "")
            loadError = nil
            loading = false
            await loadPack(rows)
        } catch {
            loadError = compareLoadFailedMessage(error)
        }
        loading = false
    }

    /// Only in the January after a New Year's Eve (`NewYearsPack`); no answer leaves the usual card.
    private func loadPack(_ rows: [SBCompareRow]) async {
        guard let found = try? await NYEPackLoader.find(sourceNightId: sourceNightId, nightDate: ourNYEDate, rows: rows)
        else {
            pack = nil
            return
        }
        let images = await NYEPackLoader.images(for: found)
        guard !Task.isCancelled else { return }
        packImages = images
        pack = found
    }

    @MainActor
    private func render() -> UIImage? {
        if let pack { return NYEPackCard.image(data: pack, images: packImages, scale: displayScale) }
        let content = VStack(alignment: .leading, spacing: Theme.spaceMD) {
            Text(title).font(Theme.title).foregroundColor(Theme.text)
            if let ourNYEDate {
                OurNYECard(sides: sides, nightDate: ourNYEDate, forSharing: true)
            } else {
                CompareCards(sides: sides)
            }
            Text("Lore").font(Theme.title).foregroundColor(Theme.text)
        }
        .frame(width: 360)
        .padding(Theme.spaceXL)
        .background(Theme.background)
        .environment(\.colorScheme, colorScheme)
        let renderer = ImageRenderer(content: content)
        renderer.scale = displayScale
        return renderer.uiImage
    }
}

/// The compare screen without the loading and sharing: header, content, and the share button.
/// Laid out by `ScreenWithActions`: at standard sizes the header and cards scroll above a button
/// bar; at accessibility sizes the button comes after the cards in the same scroll view.
struct CompareLayout<Content: View>: View {
    let title: String
    let subtitle: String
    let shareTitle: String
    var onClose: (() -> Void)?
    /// Nil hides the share button.
    var onShare: (() -> Void)?
    let content: Content

    init(title: String, subtitle: String, shareTitle: String = "Share the comparison",
         onClose: (() -> Void)? = nil, onShare: (() -> Void)? = nil,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.shareTitle = shareTitle
        self.onClose = onClose
        self.onShare = onShare
        self.content = content()
    }

    var body: some View {
        if let onShare {
            // Standard sizes: the button sits in a bar under the cards. Accessibility sizes: it
            // follows the cards inside the scroll view, so a pinned bar never cuts Sam's card.
            ScreenWithActions {
                page
            } actions: {
                PrimaryButton(title: shareTitle, action: onShare)
            }
        } else {
            ScrollView { page }
        }
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: title, sub: subtitle, onClose: onClose)
            content
        }
        .padding(.bottom, Theme.spaceLG)
    }
}

/// Two-column cards, you first, then one verdict line per friend. Cards in a row share a
/// height, a lone last card spans the row, and at accessibility text sizes each card gets its own row.
struct CompareCards: View {
    let sides: [CompareSide]
    @Environment(\.dynamicTypeSize) private var typeSize

    private var perRow: Int { typeSize.isAccessibilitySize ? 1 : 2 }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceLG) {
            Grid(horizontalSpacing: Theme.spaceMD, verticalSpacing: Theme.spaceMD) {
                ForEach(Array(compareRows(sides.count, perRow: perRow).enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(row, id: \.self) { i in
                            card(sides[i])
                                .frame(maxHeight: .infinity)
                                .gridCellColumns(row.count < perRow && sides.count > perRow ? perRow : 1)
                        }
                    }
                }
            }
            // One line per named friend; none for someone whose copy is private.
            ForEach(Array(compareVerdicts(sides).enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(Theme.body).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func card(_ side: CompareSide) -> some View {
        let label = side.bucket.map { band(for: $0) }
        return VStack(spacing: Theme.spaceXS) {
            Text(side.isMe ? "You" : side.name)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if side.isAnonymous {
                // Their copy is private: no name, no avatar, no place, no band.
                Text(compareAnonymousCaption)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            } else if side.hasRanked {
                Text(comparePositionLabel(side.position))
                    .font(side.position == nil ? Theme.body : Theme.display)
                    .foregroundColor(side.isMe ? Theme.accent : Theme.text)
                if let label {
                    Text(label.label).font(Theme.caption).fontWeight(.semibold).foregroundColor(label.color)
                }
            } else {
                // Tagged, but no rank yet: no place, no band.
                Text(compareNotRankedCaption(isMe: side.isMe))
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(Theme.spaceLG)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG)
            .stroke(side.isMe ? Theme.accent : Theme.border, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// What Compare shows when `compare_night` failed and nothing is on screen yet. Pure, so it can be tested.
func compareLoadFailedMessage(_ error: Error) -> String {
    "Couldn't load the comparison. \(plainMessage(error, fallback: "Try again."))"
}

/// That message as shown above the Try again button, which already says its closing "Try again.".
func compareLoadFailedText(_ message: String) -> String {
    let ending = " Try again."
    return message.hasSuffix(ending) ? String(message.dropLast(ending.count)) : message
}
