import SwiftUI
import LoreCore

// What's New: the one-time sheet after a big update. When it shows is decided in LoreCore
// (WhatsNew.swift: the catalog, the version rules, what each account has seen); RootView asks at
// calm moments and presents this sheet. How to add a release: docs/whats-new.md.

extension WhatsNewEvaluator {
    /// This build: the Version from Info.plist (`MARKETING_VERSION`, e.g. "1.0"), the releases in
    /// `WhatsNewCatalog`, and what's seen kept in `UserDefaults.standard`, per account.
    static var live: WhatsNewEvaluator {
        WhatsNewEvaluator(store: WhatsNewStore(), currentVersion: appShortVersion)
    }

    static var appShortVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}

/// The sheet: "LORE 2.0", the release's title and subtitle, its highlights (each an icon tile, a
/// headline and a sentence), and one Continue button. Same parts as onboarding and the location
/// ask: serif title, accent glyphs on the accent wash, the accent `PrimaryButton`.
///
/// Standard text: the highlights scroll above a pinned Continue. Accessibility sizes: Continue
/// follows the highlights inside the scroll view, so it never covers them (`ScreenWithActions`).
/// Continue and a swipe down both close it; either way it's marked seen.
struct WhatsNewView: View {
    static let doneAction = "Continue"
    /// Theme text styles, so the sheet follows Dynamic Type (`WhatsNewViewTests` checks).
    static let titleFont = Theme.display
    static let subtitleFont = Theme.body
    static let headlineFont = Theme.body.weight(.semibold)
    static let detailFont = Theme.meta

    /// "LORE 2.0" over the title.
    static func overline(_ release: WhatsNewRelease) -> String {
        "Lore \(release.appVersion?.description ?? release.version)".uppercased()
    }

    let release: WhatsNewRelease
    let onDone: () -> Void

    var body: some View {
        ScreenWithActions {
            VStack(alignment: .leading, spacing: 0) {
                Text(Self.overline(release))
                    .font(Theme.caption).fontWeight(.bold).tracking(1.2)
                    .foregroundColor(Theme.accent)
                    .padding(.top, Theme.spaceXL)
                Text(release.title)
                    .font(Self.titleFont).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, Theme.spaceXS)
                Text(release.subtitle)
                    .font(Self.subtitleFont).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.spaceSM)
                    .padding(.bottom, Theme.spaceXL)
                VStack(alignment: .leading, spacing: Theme.spaceXL) {
                    ForEach(release.features, id: \.self) { WhatsNewFeatureRow(feature: $0) }
                }
                .padding(.bottom, Theme.spaceLG)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } actions: {
            PrimaryButton(title: Self.doneAction, action: onDone)
                // ScreenWithActions puts 12pt above the bar; 4 more, as onboarding has.
                .padding(.top, Theme.spaceXS)
        }
        // A line scrolled off under the drag handle fades out instead of leaving specks: nothing at
        // all shows in the top half of the fade, where only the tails of letters were left. The
        // text starts `spaceXL` down, below it.
        .mask {
            VStack(spacing: 0) {
                LinearGradient(stops: [.init(color: .clear, location: 0.5), .init(color: .black, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: Theme.spaceXL)
                Rectangle()
            }
        }
        .padding(.horizontal, Theme.spaceXL)
        .padding(.vertical, Theme.spaceLG)
        .background(Theme.background.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

/// One highlight: an accent glyph on the accent wash, a headline and a sentence.
struct WhatsNewFeatureRow: View {
    let feature: WhatsNewFeature

    var body: some View {
        HStack(alignment: .top, spacing: Theme.spaceLG) {
            Image(systemName: feature.symbol)
                .font(Theme.body.weight(.semibold))
                // A fixed tile: the glyph stops growing at XL so it isn't clipped.
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .foregroundColor(Theme.accent)
                .frame(width: 40, height: 40)
                .background(Theme.accentWash)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                Text(feature.headline)
                    .font(WhatsNewView.headlineFont).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(feature.detail)
                    .font(WhatsNewView.detailFont).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
/// PR screenshots (`-LoreShotScreen whats-new`, `whats-new-dark`, `whats-new-end`): the sheet as it
/// opens over the feed's header and tab bar, showing `WhatsNewCatalog.preview`: the newest
/// registered release (1.0.2 now), or the unshipped 1.1 draft while there is none. `-end` starts scrolled to the
/// bottom, where Continue follows the highlights at XL text. No account, no network, nothing saved.
struct WhatsNewShot: View {
    static let screens = ["whats-new", "whats-new-dark", "whats-new-end"]

    /// Scrolled to the bottom (`whats-new-end`).
    var atEnd = false

    /// Dark for `whats-new-dark`, light for `whats-new`. In the registration domain, so nothing
    /// is saved on the phone.
    static func prepareAppearance() {
        guard let name = ScreenshotHarness.screen, screens.contains(name) else { return }
        let appearance: AppearancePreference = name.hasSuffix("-dark") ? .dark : .light
        UserDefaults.standard.register(defaults: [AppearancePreference.storageKey: appearance.rawValue])
    }

    @State private var shown: WhatsNewRelease? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            HeaderView(tab: .feed)
            Spacer()
            TabBarView(tab: .feed, onTab: { _ in }, onAdd: {})
        }
        .background(Theme.background.ignoresSafeArea())
        .sheet(item: $shown) { release in
            WhatsNewView(release: release) { shown = nil }
                // At standard text it all fits, and a bottom anchor only pushed it down the sheet.
                .defaultScrollAnchor(atEnd && typeSize.isAccessibilitySize ? .bottom : .top)
        }
        .onAppear { shown = WhatsNewCatalog.preview }
    }
}

#Preview("What's New") {
    WhatsNewView(release: WhatsNewCatalog.preview, onDone: {})
}
#endif
