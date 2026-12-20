import SwiftUI
import LoreCore

// New Year's Eve: the Jan 1 "Log your New Year's Eve" prompt and the "Our NYE, ranked" card.
// When each shows, and what it says, is decided in LoreCore (NewYearsEve.swift).

// MARK: - The Jan 1 prompt

/// Where closing the prompt is remembered, per account: the New Year's Eve it was closed for.
/// `UserDefaults.standard` in the app; tests pass their own suite.
struct NewYearsEvePromptStore {
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func key(_ userId: String) -> String { "lore.nyePromptDismissed.\(userId.lowercased())" }

    func dismissedNight(userId: String?) -> String? {
        userId.flatMap { defaults.string(forKey: key($0)) }
    }

    func dismiss(night: String, userId: String?) {
        guard let userId else { return }
        defaults.set(night, forKey: key(userId))
    }
}

/// The card at the top of the feed on January 1. It sits in the feed, not over it, so a quiet
/// night can simply be scrolled past.
struct NewYearsEvePromptCard: View {
    static let overline = "JAN 1"
    static let title = "Log your New Year's Eve"
    static let message = "Big night or a quiet one. Stayed in still counts."
    static let logAction = "Log it"
    static let regularAction = "Log a regular night instead"

    let onLog: () -> Void
    let onRegularNight: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            HStack(alignment: .center, spacing: Theme.spaceSM) {
                Text(Self.overline)
                    .font(Theme.caption).bold().foregroundColor(Theme.accent)
                Spacer(minLength: Theme.spaceSM)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(Theme.caption).fontWeight(.semibold)
                        .foregroundColor(Theme.textSecondary)
                        // The glyph lines up with the card's padding; the tap area is 44pt.
                        .frame(width: 44, height: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Dismiss")
            }
            Text(Self.title)
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(Self.message)
                .font(Theme.body).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            PrimaryButton(title: Self.logAction, action: onLog)
                .padding(.top, Theme.spaceXS)
            TextLinkButton(title: Self.regularAction, action: onRegularNight)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, Theme.spaceLG)
        .padding(.vertical, Theme.spaceSM)
        .background(Theme.accentWash)
        .cornerRadius(Theme.radiusLG)
    }
}

extension StopDraft {
    static let stayedInName = "Stayed in"

    /// The one stop of a New Year's Eve at home. A night needs a stop to be ranked.
    static func stayedIn() -> StopDraft {
        StopDraft(tmpId: IDGen.next(), name: stayedInName, category: .other, timeMinutes: defaultStopTime(0))
    }
}

// MARK: - "Our NYE, ranked"

/// The shared verdict for a New Year's Eve: where each person who was there ranked the night.
/// The rank is big and the rating small (`compare_night` sends no scores).
struct OurNYECard: View {
    let sides: [CompareSide]
    /// The night, "yyyy-MM-dd".
    let nightDate: String
    /// The shared image: only people with a name and a rank (see `ourNYERows`).
    var forSharing: Bool = false
    @Environment(\.dynamicTypeSize) private var typeSize

    static let hiddenRankNote = "A friend's place shows only when it's in their top \(FriendRank.showMax)."

    private var rows: [OurNYERow] { ourNYERows(sides, forSharing: forSharing) }
    private var hidesARank: Bool { rows.contains { !$0.isMe && $0.rank == ourNYEHiddenRank } }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceLG) {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                Text("NEW YEAR'S EVE")
                    .font(Theme.caption).bold().foregroundColor(Theme.textSecondary)
                Text(ourNYETitle)
                    .font(Theme.display).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let years = ourNYEYears(nightDate) {
                    Text(years).font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    if i > 0 { Rectangle().fill(Theme.border).frame(height: 1) }
                    rowView(row)
                }
            }

            if let verdict = ourNYEVerdict(sides) {
                Text(verdict)
                    .font(Theme.title).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if hidesARank && !forSharing {
                Text(Self.hiddenRankNote)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.spaceLG)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.accent, lineWidth: 1))
    }

    /// Name on the left, rank on the right; stacked at accessibility text sizes, so a long name
    /// and a big rank each get the full width.
    private func rowView(_ row: OurNYERow) -> some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceXS))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.spaceMD))
        return layout {
            Text(row.name)
                .font(Theme.body).fontWeight(row.isAnonymous ? .regular : .semibold)
                .foregroundColor(row.isAnonymous ? Theme.textSecondary : Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if !stacked { Spacer(minLength: Theme.spaceSM) }
            VStack(alignment: stacked ? .leading : .trailing, spacing: 0) {
                if let rank = row.rank {
                    Text(rank)
                        .font(rank.hasPrefix("#") ? Theme.display : Theme.body)
                        .foregroundColor(row.isMe ? Theme.accent : Theme.text)
                }
                if let detail = row.detail {
                    Text(detail).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Theme.spaceMD)
        .accessibilityElement(children: .combine)
    }
}
