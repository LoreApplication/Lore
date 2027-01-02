import SwiftUI
import LoreCore

/// Where joining goes on a crawl's page: the cap, the waitlist, the 21 and over tap, asking to join.
/// Part 2's page places this; Part 3 fills it in. Until then it draws nothing.
struct CrawlRSVPMount: View {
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
