import SwiftUI
import LoreCore

/// Where the morning after goes on a crawl's page: everyone's take, the photo roll, the recap card.
/// Part 2's page places this; Part 5 fills it in. Until then it draws nothing.
struct CrawlRecapMount: View {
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

extension CrawlRecapMount {
    /// The crawl that last night's log opens filled in from, for `CrawlMorning.seed(for:)`
    /// (CrawlHooks.swift), which the log's hook calls. Part 5 fills this in here, in its own file, and
    /// edits nobody else's. Nil until then: the log opens as it does today.
    static func morningSeed(for nightDate: String) -> CrawlNightSeed? {
        nil
    }
}
