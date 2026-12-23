import SwiftUI
import LoreCore

// New Year's Eve: the feed's "Log your New Year's Eve" card and the "Our NYE, ranked" card.
// When each shows, and what it says, is decided in LoreCore (NewYearsEve.swift).

// MARK: - The card

/// Which New Year's Eve the card was closed for, and which one Lore has opened on, per account.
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

    private func openedKey(_ userId: String) -> String { "lore.nyeOpened.\(userId.lowercased())" }

    /// The night Lore has already opened on by itself (`newYearsEveToOpenOn`): once is enough.
    func openedNight(userId: String?) -> String? {
        userId.flatMap { defaults.string(forKey: openedKey($0)) }
    }

    func markOpened(night: String, userId: String?) {
        guard let userId else { return }
        defaults.set(night, forKey: openedKey(userId))
    }

    /// It couldn't come up after all.
    func forgetOpened(userId: String?) {
        guard let userId else { return }
        defaults.removeObject(forKey: openedKey(userId))
    }
}

/// The card at the top of the feed from January 1 to 7. It sits in the feed, not over it, so a
/// quiet night can simply be scrolled past.
struct NewYearsEvePromptCard: View {
    static let title = NewYearsEvePromptCopy.title

    var now: Date = NewYearsClock.now()
    let onLog: () -> Void
    let onRegularNight: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            HStack(alignment: .center, spacing: Theme.spaceSM) {
                Text(NewYearsEvePromptCopy.overline)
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
            Text(NewYearsEvePromptCopy.title(now: now, calendar: .current))
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(NewYearsEvePromptCopy.message)
                .font(Theme.body).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            PrimaryButton(title: NewYearsEvePromptCopy.logAction, action: onLog)
                .padding(.top, Theme.spaceXS)
            // Later in the week the plus is for that.
            if newYearsEveLastNight(now: now, calendar: .current) != nil {
                TextLinkButton(title: NewYearsEvePromptCopy.regularAction, action: onRegularNight)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, Theme.spaceLG)
        .padding(.vertical, Theme.spaceSM)
        .background(Theme.accentWash)
        .cornerRadius(Theme.radiusLG)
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
