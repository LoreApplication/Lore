import SwiftUI
import LoreCore

// The weekly recap: a card on Nights for last Monday-to-Sunday week, a sheet with the
// shareable recap card, and Share. Approved mockup "Weekly recap card" (Dec 9).

/// Weeks whose recap card was closed, by week start, so each week shows until closed once.
/// Kept per signed-in user, like the other per-account flags: logging out doesn't clear
/// UserDefaults, so a shared key would let one account hide the card for another.
enum WeeklyRecapStore {
    /// Nil when nobody is signed in: then nothing is dismissed and nothing is saved.
    static func key(userId: String?) -> String? {
        guard let userId, !userId.isEmpty else { return nil }
        return "lore.weeklyRecap.dismissed.\(userId)"
    }
    static func isDismissed(_ weekStart: String, userId: String? = SupabaseAPI.shared.userId,
                            defaults: UserDefaults = .standard) -> Bool {
        guard let key = key(userId: userId) else { return false }
        return (defaults.stringArray(forKey: key) ?? []).contains(weekStart)
    }
    static func dismiss(_ weekStart: String, userId: String? = SupabaseAPI.shared.userId,
                        defaults: UserDefaults = .standard) {
        guard let key = key(userId: userId) else { return }
        var weeks = defaults.stringArray(forKey: key) ?? []
        guard !weeks.contains(weekStart) else { return }
        weeks.append(weekStart)
        defaults.set(Array(weeks.suffix(20)), forKey: key)
    }
}

extension AppModel {
    /// Last full week's recap, with tagged friends counted as people. Nil when that week had no nights.
    /// `today` is the night it is now (`currentNightDate`), so until 7 AM on Monday Sunday's night
    /// is still going and the week it ends isn't recapped yet.
    func lastWeekRecap(today: String = currentNightDate(now: Date(), calendar: .current)) -> WeeklyRecap? {
        let tagged = db.nightTags.mapValues { tags in tags.map { $0.friend.shownName } }
        return weeklyRecap(db: db, today: today, extraPeople: tagged)
    }

    /// Weeks in a row with a night as of the recap's last day, in the recap's own Monday-to-Sunday
    /// weeks (`recapWeekStreak`). It used the phone's weeks (Sunday-first in the US) and counted the
    /// week still going, so a recap of one week could say "2-week streak" (BB-37). A week kept by a
    /// night in ("Stayed in") keeps the streak going without adding to it.
    func recapStreak(for recap: WeeklyRecap, nightsInDates: [String] = NightsInStore.dates()) -> Int {
        recapWeekStreak(nightDates: db.evenings.values.map(\.date), nightsInDates: nightsInDates,
                        weekEnd: recap.weekEnd)
    }
}

/// The card at the top of Nights.
struct WeeklyRecapBanner: View {
    let recap: WeeklyRecap
    let onOpen: () -> Void
    let onDismiss: () -> Void

    /// The link's words. The arrow is not a separate view: it is an SF Symbol concatenated into the
    /// same Text after a no-break space, so it wraps with "recap" instead of dropping onto a line of
    /// its own at large text.
    static let openWords = "See your recap"
    static let arrowSymbol = "arrow.right"
    static var openLabel: Text {
        Text(openWords + "\u{00A0}") + Text(Image(systemName: arrowSymbol))
    }

    /// The close button's tap area: Apple's 44pt minimum.
    static let closeHitSize: CGFloat = 44
    /// The room the close button takes in the header row: the old 32pt button's width, so the
    /// x sits where it did. The extra 6pt each side of its tap area spills into the card's padding.
    static let closeLayoutWidth: CGFloat = 32
    /// The header row is at least as tall as the close button's tap area, so that area never
    /// reaches the headline or "See your recap" below it (a tap there would hide the card).
    static let headerMinHeight: CGFloat = closeHitSize
    /// How far the header row moves up into the card's top padding, to keep the card compact.
    /// Less than the padding, so the tap area stays inside the card.
    static let headerLift: CGFloat = Theme.spaceSM

    /// What VoiceOver reads for the open button: the eyebrow, the headline, then the link, as
    /// when "YOUR WEEK" was inside the button.
    static func openAccessibilityLabel(headline: String) -> String {
        "Your week. \(headline). \(openWords)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceXS) {
            // The close button sits in the header row, beside "YOUR WEEK", so the headline and
            // the link get the card's full width. In a column of its own it squeezed them, and at
            // XL "See your recap" broke onto two lines.
            HStack(alignment: .center, spacing: Theme.spaceSM) {
                Text("YOUR WEEK").font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onOpen)
                    // Read as part of the open button.
                    .accessibilityHidden(true)
                Button(action: onDismiss) {
                    Image(systemName: "xmark").font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .frame(width: Self.closeHitSize, height: Self.closeHitSize)
                        .contentShape(Rectangle())
                }
                // 44pt to tap, laid out 32pt wide; the extra width spills into the card's padding.
                .padding(.horizontal, -(Self.closeHitSize - Self.closeLayoutWidth) / 2)
                .accessibilityLabel("Hide last week's recap")
            }
            // Tall enough for the whole 44pt tap area, so it never overlaps the open button
            // below, at any text size. Lifted into the card's top padding to stay compact.
            .frame(minHeight: Self.headerMinHeight)
            .padding(.top, -Self.headerLift)

            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: Theme.spaceXS) {
                    Text(recap.headline).font(Theme.title).foregroundColor(Theme.text)
                        .multilineTextAlignment(.leading)
                    WeeklyRecapBanner.openLabel
                        .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityLabel(WeeklyRecapBanner.openAccessibilityLabel(headline: recap.headline))
            .accessibilityHint("Opens last week's recap")
            // Read before the close button, as when the close button came after it.
            .accessibilitySortPriority(1)
        }
        .accessibilityElement(children: .contain)
        .padding(Theme.spaceLG)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
    }
}

/// The recap itself. Shown in the sheet and rendered as the shared image.
struct WeeklyRecapCard: View {
    let recap: WeeklyRecap
    let streak: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                Text("YOUR WEEK IN NIGHTS").font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                Text(recap.headline).font(Theme.title).foregroundColor(Theme.text)
            }
            Rectangle().fill(Theme.border).frame(height: 1)
            if let best = recap.best {
                line(label: "Best night") {
                    Text(best.title).font(Theme.title).foregroundColor(Theme.text)
                    Text("#\(best.position) of \(best.total)").font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
            }
            if !recap.newSpots.isEmpty {
                line(label: recap.newSpots.count == 1 ? "New spot" : "New spots") {
                    Text(recapPeopleLine(recap.newSpots)).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                }
            }
            if !recap.people.isEmpty {
                line(label: "Out with") {
                    Text(recapPeopleLine(recap.people)).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                }
            }
            HStack {
                Text("Lore").font(Theme.title).foregroundColor(Theme.text)
                Spacer()
                if let streak, streak >= 2 {
                    Text("\(streak)-week streak").font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
            }
        }
        // Every line at its full height: squeezed for height (the sheet, large text), SwiftUI cut
        // the headline to "3 nights out, 7…" instead of wrapping it. The sheet scrolls instead.
        .fixedSize(horizontal: false, vertical: true)
        .padding(Theme.spaceLG)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
    }

    private func line<Content: View>(label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Theme.caption).foregroundColor(Theme.textSecondary)
            content()
        }
        .accessibilityElement(children: .combine)
    }
}

/// The sheet: the recap card, Share, Not now.
struct WeeklyRecapView: View {
    let recap: WeeklyRecap
    let streak: Int?
    @Binding var isPresented: Bool
    @State private var shareImage: UIImage? = nil
    @State private var sharing = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // Normal text: the card on top and Share / Not now pinned under it. When they don't fit
        // (large accessibility text), everything scrolls together, so the buttons never cover
        // New spots, Out with or the streak row.
        ViewThatFits(in: .vertical) {
            VStack(spacing: Theme.spaceSM) {
                recapContent
                Spacer(minLength: 0)
                actionButtons
            }
            ScrollView {
                VStack(spacing: Theme.spaceSM) {
                    recapContent
                    actionButtons
                }
                .padding(.bottom, Theme.spaceLG)
            }
        }
        .padding(18)
        .background(Theme.background.ignoresSafeArea())
        .sheet(isPresented: $sharing) {
            if let img = shareImage { ShareSheet(items: [img]) }
        }
    }

    private var recapContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: "Your week", sub: recap.weekLabel, onClose: { isPresented = false })
            WeeklyRecapCard(recap: recap, streak: streak)
        }
    }

    private var actionButtons: some View {
        VStack(spacing: Theme.spaceSM) {
            PrimaryButton(title: "Share") {
                shareImage = render()
                sharing = shareImage != nil
            }
            Button { isPresented = false } label: {
                Text("Not now").font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
                    .padding(.vertical, 10).frame(maxWidth: .infinity)
            }
        }
    }

    /// The card as an image, on the page background so its edges show in a story or chat.
    @MainActor
    private func render() -> UIImage? {
        Self.shareImage(recap: recap, streak: streak, colorScheme: colorScheme, scale: displayScale)
    }

    /// The shared image: the card 360pt wide at its full height.
    @MainActor
    static func shareImage(recap: WeeklyRecap, streak: Int?, colorScheme: ColorScheme,
                           scale: CGFloat) -> UIImage? {
        let content = WeeklyRecapCard(recap: recap, streak: streak)
            .frame(width: shareCardWidth)
            .padding(Theme.spaceXL)
            .background(Theme.background)
            .environment(\.colorScheme, colorScheme)
        let renderer = ImageRenderer(content: content)
        renderer.scale = scale
        return renderer.uiImage
    }

    static let shareCardWidth: CGFloat = 360
}
