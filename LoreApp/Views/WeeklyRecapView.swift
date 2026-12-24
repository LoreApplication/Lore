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
        Self.recap(of: db, today: today)
    }

    /// The recap as Share sends it: without your Only me nights, and without their weeks in the
    /// streak. Nil when they were all that week had.
    func recapToShare(today: String = currentNightDate(now: Date(), calendar: .current)) -> WeeklyRecapShared? {
        let shared = db.withoutOnlyMe
        guard let recap = Self.recap(of: shared, today: today) else { return nil }
        return WeeklyRecapShared(recap: recap, streak: recapWeekStreak(nightDates: shared.evenings.values.map(\.date),
                                                                       weekEnd: recap.weekEnd))
    }

    private static func recap(of db: AppDatabase, today: String) -> WeeklyRecap? {
        let tagged = db.nightTags.mapValues { tags in tags.map { $0.friend.shownName } }
        return weeklyRecap(db: db, today: today, extraPeople: tagged)
    }

    /// Weeks in a row with a night out as of the recap's last day, in the recap's own
    /// Monday-to-Sunday weeks (`recapWeekStreak`), so a recap of one week never says "2-week streak"
    /// (BB-37). Counted exactly as on the reveal: from the nights in the library, nights out only.
    func recapStreak(for recap: WeeklyRecap) -> Int {
        recapWeekStreak(nightDates: db.evenings.values.map(\.date), weekEnd: recap.weekEnd)
    }
}

/// What the recap's Share sends.
struct WeeklyRecapShared: Equatable {
    let recap: WeeklyRecap
    let streak: Int
}

/// The card at the top of Nights.
struct WeeklyRecapBanner: View {
    let recap: WeeklyRecap
    /// Weeks in a row as of the recap's week (`AppModel.recapStreak(for:)`). From 2 weeks on the
    /// card shows the same "N-week streak" line as the recap (Ben, Dec 17 2026).
    var streak: Int? = nil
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
    /// With a streak line, it's read after the headline.
    static func openAccessibilityLabel(headline: String, streakLine: String? = nil) -> String {
        "Your week. \(headline). " + (streakLine.map { "\($0). " } ?? "") + openWords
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
                    if let streak, let line = WeeklyRecapCard.streakLine(streak) {
                        StreakLine(line: line, weeks: streak)
                    }
                    WeeklyRecapBanner.openLabel
                        .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityLabel(WeeklyRecapBanner.openAccessibilityLabel(
                headline: recap.headline, streakLine: WeeklyRecapCard.streakLine(streak)))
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

/// The recap itself. Shown in the sheet and rendered as the shared image. Its footer carries the
/// "N-week streak" line beside the Lore wordmark from 2 weeks on (Ben, Dec 17 2026;
/// docs/emotion-guardrails.md, Streak).
struct WeeklyRecapCard: View {
    let recap: WeeklyRecap
    /// Weeks in a row as of the recap's week (`AppModel.recapStreak(for:)`). Nil or under 2: no line.
    let streak: Int?
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The footer's streak line: "3-week streak" from 2 weeks on, the reveal's wording
    /// (`RankFunCopy.streak`). Nil below 2, so a single week never reads as a streak.
    static func streakLine(_ streak: Int?) -> String? {
        streak.flatMap { RankFunCopy.streak(weeks: $0) }
    }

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
            footer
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

    /// The Lore wordmark, with the streak line at the row's other end. The line wraps rather than
    /// being cut, and at accessibility sizes it goes under the wordmark so each gets the full width.
    @ViewBuilder
    private var footer: some View {
        let wordmark = Text("Lore").font(Theme.title).foregroundColor(Theme.text)
        if let streak, let line = Self.streakLine(streak) {
            let stacked = typeSize.isAccessibilitySize
            let streakText = StreakLine(line: line, weeks: streak, alignment: stacked ? .leading : .trailing)
            if stacked {
                VStack(alignment: .leading, spacing: Theme.spaceXS) { wordmark; streakText }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: Theme.spaceSM) {
                    wordmark
                    Spacer(minLength: 0)
                    streakText
                }
            }
        } else {
            wordmark
        }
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
    /// Shown in the card's footer from 2 weeks on (`WeeklyRecapCard.streakLine`).
    let streak: Int?
    @Binding var isPresented: Bool
    /// What Share sends (`AppModel.recapToShare`). Nil: nothing of the week is shared, so no Share.
    let toShare: WeeklyRecapShared?

    init(recap: WeeklyRecap, streak: Int?, isPresented: Binding<Bool>, toShare: WeeklyRecapShared?) {
        self.recap = recap
        self.streak = streak
        _isPresented = isPresented
        self.toShare = toShare
    }

    /// A week with no Only me night: what shows is what is sent.
    init(recap: WeeklyRecap, streak: Int?, isPresented: Binding<Bool>) {
        self.init(recap: recap, streak: streak, isPresented: isPresented,
                  toShare: WeeklyRecapShared(recap: recap, streak: streak ?? 0))
    }

    /// Set by Share; presents the share sheet with the rendered card.
    @State private var sharing: SharedImage? = nil
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // Normal text: the card on top and Share / Not now pinned under it. When they don't fit
        // (large accessibility text), everything scrolls together, so the buttons never cover
        // New spots, Out with or the streak line.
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
                .padding(.bottom, Theme.spaceXL)
            }
            .fadesAtBottom()
        }
        .padding(18)
        .background(Theme.background.ignoresSafeArea())
        .shareSheet($sharing)
    }

    private var recapContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: "Your week", sub: recap.weekLabel, onClose: { isPresented = false })
            WeeklyRecapCard(recap: recap, streak: streak)
        }
    }

    private var actionButtons: some View {
        VStack(spacing: Theme.spaceSM) {
            if let toShare {
                PrimaryButton(title: "Share") {
                    sharing = SharedImage(render(toShare))
                }
            }
            Button { isPresented = false } label: {
                Text("Not now").font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
                    .padding(.vertical, 10).frame(maxWidth: .infinity)
            }
        }
    }

    /// The card as an image, on the page background so its edges show in a story or chat.
    @MainActor
    private func render(_ shared: WeeklyRecapShared) -> UIImage? {
        Self.shareImage(recap: shared.recap, streak: shared.streak, colorScheme: colorScheme, scale: displayScale)
    }

    /// The shared image: the card 360pt wide at its full height, streak line included.
    @MainActor
    static func shareImage(recap: WeeklyRecap, streak: Int?, colorScheme: ColorScheme,
                           scale: CGFloat) -> UIImage? {
        let renderer = ImageRenderer(content: shareContent(recap: recap, streak: streak, colorScheme: colorScheme))
        renderer.scale = scale
        return renderer.uiImage
    }

    /// What the shared image draws, as a view of its own so tests can read it.
    static func shareContent(recap: WeeklyRecap, streak: Int?, colorScheme: ColorScheme) -> some View {
        WeeklyRecapCard(recap: recap, streak: streak)
            .frame(width: shareCardWidth)
            .padding(Theme.spaceXL)
            .background(Theme.background)
            .environment(\.colorScheme, colorScheme)
    }

    static let shareCardWidth: CGFloat = 360
}
