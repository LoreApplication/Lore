import SwiftUI
import LoreCore

// First-open tips: a small card the first time someone new opens each main place. When each shows,
// and the words, are LoreCore's `FirstTips`.
//
// Each page has its own `FirstTipSlot`, which draws nothing unless its tip is up. A tap puts it away,
// and so does going somewhere else.

@MainActor
final class FirstTipsStore: ObservableObject {
    static let shared = FirstTipsStore()

    /// The one tip that's up.
    @Published private(set) var showing: FirstTip?
    /// The feed is what they're looking at (`FirstTips.feedIsInSight`).
    @Published private(set) var feedInSight = false

    private let defaults: UserDefaults
    private var userId: String?
    @Published private var record: FirstTipsRecord?
    /// On screen since they got here: leaving counts as having seen it.
    private var drawn: FirstTip?
    private var tab: AppTab = .feed
    private var covered = true
    private var isLogging = false
    private var feedIsFree = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The signed-in account, and how many nights it has (nil until that's known). The first count
    /// settles whether it gets tips.
    func open(userId: String?, nightCount: Int?) {
        if userId != self.userId {
            self.userId = userId
            drawn = nil
            record = FirstTipsRecord.key(userId: userId).flatMap { defaults.data(forKey: $0) }
                .flatMap { try? JSONDecoder().decode(FirstTipsRecord.self, from: $0) }
        }
        if record == nil, let nightCount, FirstTipsRecord.key(userId: userId) != nil {
            record = FirstTipsRecord(nightCount: nightCount)
            save()
        }
        refresh()
    }

    /// Where they are now.
    func show(tab: AppTab, covered: Bool, isLogging: Bool) {
        self.tab = tab
        self.covered = covered
        self.isLogging = isLogging
        let inSight = FirstTips.feedIsInSight(tab: tab, isLogging: isLogging, covered: covered)
        if feedInSight != inSight { feedInSight = inSight }
        if let drawn, drawn != FirstTips.place(tab: tab, isLogging: isLogging) { markSeen(drawn) }
        refresh()
    }

    /// Whether anything on the feed goes before its tip (`FirstTips.feedIsFree`).
    func feed(isFree: Bool) {
        feedIsFree = isFree
        refresh()
    }

    /// Whether this account gets tips is known.
    var isKnown: Bool { record != nil }
    /// The feed's tip is still to come.
    var wantsFeed: Bool { record?.isDue(.feed) ?? false }

    func wasDrawn(_ tip: FirstTip) {
        if showing == tip { drawn = tip }
    }

    /// Tapped, or the page was used.
    func close(_ tip: FirstTip) {
        guard showing == tip else { return }
        markSeen(tip)
        refresh()
    }

    private func markSeen(_ tip: FirstTip) {
        drawn = nil
        record?.markSeen(tip)
        save()
    }

    private func refresh() {
        let next = FirstTips.showing(tab: tab, isLogging: isLogging, covered: covered, feedIsFree: feedIsFree,
                                     record: record)
        if showing != next { showing = next }
    }

    private func save() {
        guard let key = FirstTipsRecord.key(userId: userId), let record,
              let data = try? JSONEncoder().encode(record) else { return }
        defaults.set(data, forKey: key)
    }
}

// MARK: - RootView's side

/// Tells the store who's signed in and where they are.
struct FirstTipsHost: ViewModifier {
    @ObservedObject var model: AppModel
    let tab: AppTab
    /// Something other than logging is over the tabs, or about to be.
    let covered: Bool
    let isLogging: Bool

    private struct Now: Equatable {
        let nights: Int?
        let tab: AppTab
        let covered: Bool
        let isLogging: Bool
    }

    private var now: Now {
        Now(nights: model.serverLibraryApplied ? model.db.evenings.count : nil,
            tab: tab, covered: covered, isLogging: isLogging)
    }

    func body(content: Content) -> some View {
        content.onChange(of: now, initial: true) { _, now in
            let store = FirstTipsStore.shared
            // The account first: leaving a page is written down for whoever is signed in.
            store.open(userId: SupabaseAPI.shared.userId, nightCount: now.nights)
            store.show(tab: now.tab, covered: now.covered, isLogging: now.isLogging)
        }
    }
}

// MARK: - The card

/// Where a page's tip goes. Nothing unless it's up.
struct FirstTipSlot: View {
    let tip: FirstTip
    @ObservedObject private var store = FirstTipsStore.shared

    init(_ tip: FirstTip) { self.tip = tip }

    var body: some View {
        if store.showing == tip {
            FirstTipCard(tip: tip) {
                FaceliftHaptics.play(.chip)
                withAnimation(.easeOut(duration: 0.25)) { store.close(tip) }
            }
            .onAppear { store.wasDrawn(tip) }
            // A fade and nothing else, so Reduce Motion needs no version of its own.
            .transition(.opacity)
        }
    }
}

/// One line and an X. The whole card closes it.
struct FirstTipCard: View {
    let tip: FirstTip
    let onClose: () -> Void

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 24, style: .continuous) }

    var body: some View {
        Button(action: onClose) {
            HStack(alignment: .top, spacing: 10) {
                Text(tip.line)
                    .font(Facelift.Fonts.card(17, relativeTo: .headline)).foregroundColor(PermStyle.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "xmark")
                    .font(.system(.footnote, weight: .semibold)).foregroundColor(PermStyle.text2)
                    .padding(.top, 3)
            }
            .padding(.horizontal, 18).padding(.vertical, 15)
            .background(shape.fill(PermStyle.card))
            .overlay(shape.strokeBorder(PermStyle.glassline))
            .contentShape(shape)
        }
        .buttonStyle(PermPress(scale: 0.98))
        .accessibilityLabel(tip.line)
        .accessibilityHint("Closes this tip")
        .accessibilityIdentifier("tip.\(tip.rawValue)")
    }
}

#if DEBUG
// MARK: - Screenshots (`tips`, light and dark)

/// `tips`: every tip's card, one under the other.
struct FirstTipsShot: View {
    static let screens = ["tips", "tips-dark"]

    let name: String

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.spaceMD) {
                ForEach(FirstTip.allCases, id: \.self) { FirstTipCard(tip: $0, onClose: {}) }
            }
            .padding(Theme.pageEdge)
        }
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
    }
}
#endif
