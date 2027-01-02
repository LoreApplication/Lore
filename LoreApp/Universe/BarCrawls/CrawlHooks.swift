import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): what the five hooks in existing files call.
// Each hook sits behind `CrawlSwitch.isOn(…)`, which is false in everything that ships, so none
// of this is reached. docs/universe/bar-crawls.md, section 7 lists the hooks; `CrawlHookGuardTests`
// keeps the list true.
//
// Part 1 landed the hooks. Part 2 filled in the section, the link host and the router: what they
// draw is in CrawlExploreRows.swift and CrawlPageView.swift. Each one checks the switch again for
// itself, so with the shipping flags it draws nothing even if something were to make it.

// MARK: - Explore

/// Explore's crawl rows, under "Plan a night": "Plan a crawl", and a row for each crawl you host
/// or are on. A row opens the crawl's page.
///
/// Hooked in ExploreView.swift: `if CrawlSwitch.isOn(.planning) { CrawlExploreSection() }`.
struct CrawlExploreSection: View {
    /// Off in everything that ships: then this is nothing, and the list of crawls is never read.
    var isOn = CrawlSwitch.isOn(.planning)

    var body: some View {
        if isOn { CrawlExploreList() }
    }
}

/// The section itself, once the switch is on: Your crawls, read from the store on this phone.
private struct CrawlExploreList: View {
    @ObservedObject private var center = CrawlCenter.shared
    @State private var open: CrawlSnapshot?

    var body: some View {
        CrawlExploreRows(crawls: center.crawls, canMake: CrawlServices.me() != nil, onOpen: { open = $0 })
            .task { await center.refresh() }
            .fullScreenCover(item: $open, onDismiss: { Task { await center.refresh() } }) { crawl in
                CrawlPageView(snapshot: crawl, center: center, refreshes: true, onClose: { open = nil })
            }
    }
}

// MARK: - A crawl's link

/// The crawl a link asked for, until its page has opened it.
///
/// Hooked in LoreApp.swift's `openIncoming(_:)`, after the plan link's branch.
final class CrawlRouter: ObservableObject {
    static let shared = CrawlRouter()

    @Published var link: CrawlLink?

    func open(_ link: CrawlLink) {
        self.link = link
    }

    /// The page has closed.
    func close() {
        link = nil
    }
}

/// The crawl's presenter, at the app's root beside `.onOpenURL`: RootView.swift gets no hook at all.
/// With the switch off it is the content, untouched. With it on it opens the page of the crawl
/// `CrawlRouter` holds, and draws what sits over the tab bar while a crawl you're on is under way
/// (`CrawlLiveMount.overTabBar`, nothing until Part 4).
///
/// Hooked in LoreApp.swift: `.modifier(CrawlLinkHost(isOn: CrawlSwitch.isOn(.planning)))`.
struct CrawlLinkHost: ViewModifier {
    let isOn: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isOn {
            content
                .overlay(alignment: .bottom) {
                    if CrawlSwitch.isOn(.live) { CrawlLiveMount.overTabBar() }
                }
                .modifier(CrawlLinkPresenter())
                // The seeds the log opens with the morning after, read ahead (Part 5). Nothing with its flag off.
                .task { await CrawlRecapMount.atLaunch() }
        } else {
            content
        }
    }
}

/// Opens the crawl a link asked for, over whatever the app is showing.
private struct CrawlLinkPresenter: ViewModifier {
    @ObservedObject private var router = CrawlRouter.shared

    private struct Opened: Identifiable {
        let link: CrawlLink
        var id: String { link.token }
    }

    func body(content: Content) -> some View {
        content.fullScreenCover(item: Binding(get: { router.link.map(Opened.init) }, set: { if $0 == nil { router.close() } })) { opened in
            CrawlLinkPage(link: opened.link, onClose: { router.close() })
        }
    }
}

/// A crawl from its link: the only way in for someone who isn't on it. What it shows is what that
/// person may see (`CrawlVisibility`); a link that opens nothing says so in one line.
struct CrawlLinkPage: View {
    let link: CrawlLink
    var center: CrawlCenter = .shared
    let onClose: () -> Void

    private enum Found {
        case looking
        case crawl(CrawlSnapshot)
        case nothing
    }

    @State private var found = Found.looking

    var body: some View {
        Group {
            switch found {
            case .looking:
                CrawlPageView.ground.ignoresSafeArea()
            case .crawl(let snapshot):
                CrawlPageView(snapshot: snapshot, center: center, onClose: onClose)
            case .nothing:
                VStack(spacing: 18) {
                    Text(CrawlCopy.notACrawl).font(WeekType.serif(28, .title)).foregroundColor(WeekDark.text)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    WeekPill(title: CrawlCopy.close, fill: Color.white.opacity(0.14), ink: .white, action: onClose)
                }
                .padding(28)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(CrawlPageView.ground.ignoresSafeArea())
                .environment(\.colorScheme, .dark)
            }
        }
        .task {
            if let snapshot = await center.open(link) { found = .crawl(snapshot) } else { found = .nothing }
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
    /// opens with. Part 5 filled in `CrawlRecapMount.morningSeed(for:)` in its own file; it's nil
    /// with the recap switch off, and the log then opens as it does today.
    static func seed(for nightDate: String) -> CrawlNightSeed? {
        CrawlRecapMount.morningSeed(for: nightDate)
    }
}
