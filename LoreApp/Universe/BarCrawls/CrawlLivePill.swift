import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): the small pill over the tab bar while a crawl
// you're going on is under way. "Stop 2 of 4 · Dante"; a tap opens the crawl.
//
// It says where the crawl is, never where a person is (G2), and it isn't a feed card, a badge or
// a tab (G10): the feed's top spot is somebody else's. Behind the live switch, which is off in
// everything that ships. `CrawlLinkHost` (CrawlHooks.swift) draws it at the app's root through
// `CrawlLiveMount.overTabBar()`.

struct CrawlLivePill: View {
    let text: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Circle().fill(CrawlHostBadge.peach).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(text).scaledFont(size: 14.5, weight: .semibold).foregroundColor(.white)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundColor(WeekDark.label)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(minHeight: 44)
            .background(WeekDark.tile, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
            .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
            .contentShape(Capsule())
        }
        .buttonStyle(WeekPressStyle(scale: 0.96))
        .accessibilityHint(CrawlLiveCopy.pillHint)
        .accessibilityIdentifier("crawl.live.pill")
    }
}

/// The pill's place over the tab bar: the first of your crawls that's under way, if there is one.
/// With the live switch off it draws nothing, and the list of crawls is never read.
struct CrawlLivePillHost: View {
    var liveOn = CrawlSwitch.isOn(.live)
    var now: () -> Date = { CrawlServices.now() }
    @ObservedObject var center: CrawlCenter = .shared
    @State private var open: CrawlSnapshot?

    /// How far the pill sits above the bottom of the screen's safe area: clear of the whole tab
    /// bar. Its planets ride an arc that rises well past `TabBarClearance.bottom` (what a list
    /// leaves under its last row), so the pill goes over the bar's full height.
    static let lift = CGFloat(OrbitNav.heightAboveSafeArea) + 8

    /// The crawl the pill is for, and its words: one you host or are going on that has started and
    /// isn't over. Nil with the switch off, and for anyone waiting, asked or just holding the link.
    static func pick(from crawls: [CrawlSnapshot], now: Date, live: Bool) -> (snapshot: CrawlSnapshot, text: String)? {
        guard live else { return nil }
        for crawl in crawls {
            if let text = CrawlLiveContent(crawl, now: now, live: true).pill { return (crawl, text) }
        }
        return nil
    }

    var body: some View {
        if liveOn {
            // The plan's own times move it along with no taps from anyone, so it's read each minute.
            TimelineView(.everyMinute) { _ in
                if let found = Self.pick(from: center.crawls, now: now(), live: liveOn) {
                    CrawlLivePill(text: found.text) {
                        FaceliftHaptics.play(.open)
                        open = found.snapshot
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, Self.lift)
                }
            }
            .task { await center.refresh() }
            .fullScreenCover(item: $open, onDismiss: { Task { await center.refresh() } }) { crawl in
                CrawlPageView(snapshot: crawl, center: center, refreshes: true, onClose: { open = nil })
            }
        }
    }
}
