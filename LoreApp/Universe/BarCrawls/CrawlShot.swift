import SwiftUI
import LoreCore

#if DEBUG
/// `crawl-…` screens for the screenshot harness: the made-up world (`CrawlSeed`), no session, no
/// network, a fixed New York clock. The twin of `PlanShot`.
///
/// Each part lists its own screens in its own file (`CrawlPlanShots`, `CrawlRSVPShots`,
/// `CrawlLiveShots`, `CrawlRecapShots`), every list empty until its part. They're shot by naming
/// them in `SCREENS=…`; scripts/ci-screenshots.sh's own tour isn't edited.
///
/// Hooked in LoreApp.swift's `ScreenshotHarness`, Debug only.
struct CrawlShot: View {
    static let screens = CrawlPlanShots.names + CrawlRSVPShots.names + CrawlLiveShots.names + CrawlRecapShots.names

    let name: String

    /// The shots' calendar: the crawls' own time zone.
    static let ny = CrawlSeed.calendar

    /// A `-dark` screen sets its own color scheme, as `PlanShot` does.
    static func isDark(_ name: String) -> Bool { name.hasSuffix("-dark") }

    var body: some View {
        content
            .environment(\.colorScheme, Self.isDark(name) ? .dark : .light)
            .preferredColorScheme(Self.isDark(name) ? .dark : .light)
    }

    @ViewBuilder private var content: some View {
        if CrawlPlanShots.names.contains(name) {
            CrawlPlanShots.screen(name)
        } else if CrawlRSVPShots.names.contains(name) {
            CrawlRSVPShots.screen(name)
        } else if CrawlLiveShots.names.contains(name) {
            CrawlLiveShots.screen(name)
        } else if CrawlRecapShots.names.contains(name) {
            CrawlRecapShots.screen(name)
        }
    }
}
#endif
