import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): what the five hooks in existing files call.
// Each hook sits behind `CrawlSwitch.isOn(…)`, which is false in everything that ships, so none
// of this is reached. docs/universe/bar-crawls.md, section 7 lists the hooks; `CrawlHookGuardTests`
// keeps the list true.
//
// Part 1 lands the hooks and these stand-ins. Part 2 fills in the section, the link host and the router.

// MARK: - Explore

/// Explore's crawl rows, under "Plan a night": "Plan a crawl", and a row for each crawl you host
/// or are on. Draws nothing until Part 2.
///
/// Hooked in ExploreView.swift: `if CrawlSwitch.isOn(.planning) { CrawlExploreSection() }`.
struct CrawlExploreSection: View {
    var body: some View {
        EmptyView()
    }
}

// MARK: - A crawl's link

/// The crawl a link asked for, until its page can open it. Holds the link and opens nothing until Part 2.
///
/// Hooked in LoreApp.swift's `openIncoming(_:)`, after the plan link's branch.
final class CrawlRouter: ObservableObject {
    static let shared = CrawlRouter()

    @Published var link: CrawlLink?

    func open(_ link: CrawlLink) {
        self.link = link
    }
}

/// The crawl's presenter, at the app's root beside `.onOpenURL`: RootView.swift gets no hook at all.
/// With the switch off it is the content, untouched. With it on it draws what sits over the tab bar
/// while a crawl you're on is under way (`CrawlLiveMount.overTabBar`, nothing until Part 4), and
/// from Part 2 it opens the page of the crawl `CrawlRouter` holds.
///
/// Hooked in LoreApp.swift: `.modifier(CrawlLinkHost(isOn: CrawlSwitch.isOn(.planning)))`.
struct CrawlLinkHost: ViewModifier {
    let isOn: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isOn {
            content.overlay(alignment: .bottom) {
                if CrawlSwitch.isOn(.live) { CrawlLiveMount.overTabBar() }
            }
        } else {
            content
        }
    }
}

// MARK: - The morning after

/// The crawl that last night's log opens filled in from.
///
/// Hooked in AddFlow.swift's `AddFlowView.init`, after the block for a plan of your own: a crawl you
/// went on wins over a plan of your own for the same evening.
enum CrawlMorning {
    /// The crawl you were going on whose evening was `nightDate`, once it's over, as what the log
    /// opens with. Nil until Part 5, which fills in `CrawlRecapMount.morningSeed(for:)` in its own file.
    static func seed(for nightDate: String) -> CrawlNightSeed? {
        CrawlRecapMount.morningSeed(for: nightDate)
    }
}
