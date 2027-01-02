import SwiftUI
import LoreCore

/// Where the night itself goes on a crawl's page: the status card, "I'm here", "Time to move",
/// "Running late". Part 2's page places this; Part 4 fills it in. Until then it draws nothing.
struct CrawlLiveMount: View {
    let snapshot: CrawlSnapshot
    @ObservedObject var center: CrawlCenter

    init(snapshot: CrawlSnapshot, center: CrawlCenter) {
        self.snapshot = snapshot
        self.center = center
    }

    var body: some View {
        EmptyView()
    }
}

extension CrawlLiveMount {
    /// What sits over the tab bar while a crawl you're going on is under way: Part 4's small pill.
    /// `CrawlLinkHost` (CrawlHooks.swift) draws it at the app's root when the live flag is on, so
    /// Part 4 fills this in here, in its own file, and edits nobody else's. Nothing until then.
    @ViewBuilder
    static func overTabBar() -> some View {
        EmptyView()
    }
}
