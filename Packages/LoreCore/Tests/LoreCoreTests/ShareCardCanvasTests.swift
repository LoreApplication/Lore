import XCTest
@testable import LoreCore

/// Regression: Done, at the top right of the add flow's last page, did nothing on a night with
/// photos. The share card under it draws its vignette far past its edges; `.clipped()` hid that
/// part, but it still took the taps meant for Done.
final class ShareCardCanvasTests: XCTestCase {
    func testTheCardIsNineBySixteen() {
        XCTAssertEqual(ShareCardCanvas.size.width * 16, ShareCardCanvas.size.height * 9)
    }

    /// The same vignette as before the fix, so the shared image hasn't changed.
    func testTheVignetteIsWhereTheCardDrewIt() {
        XCTAssertEqual(ShareCardCanvas.vignette.width, 864, accuracy: 0.001)
        XCTAssertEqual(ShareCardCanvas.vignette.height, 1152, accuracy: 0.001)
        XCTAssertEqual(ShareCardCanvas.vignette.midX, 180, accuracy: 0.001)
        XCTAssertEqual(ShareCardCanvas.vignette.midY, 352, accuracy: 0.001)
    }

    /// Why the card can't take taps: scaled to even half its size, the vignette still covers the
    /// whole 44 pt row above it (8 + 12 pt away), from one side of the page to the other.
    func testTheVignetteReachesOverTheRowAboveTheCard() {
        let scale = 0.5
        XCTAssertGreaterThan(-ShareCardCanvas.vignette.minY * scale, 44 + 8 + 12)
        XCTAssertGreaterThan(ShareCardCanvas.vignette.width * scale, 393)
        XCTAssertFalse(ShareCardCanvas.takesTaps)
    }
}

#if canImport(AppKit)
import AppKit
import SwiftUI

/// The same rule with real clicks through SwiftUI's own hit testing: the add flow's last page as
/// `ShareEndView` lays it out (the card, Anyone else? and Share, then Done), and as it was with Done
/// at the top, around a card with the app's own vignette
/// and tap rule (`ShareCardCanvas`). The app's page needs the simulator; its journeys are in
/// LoreAppUITests.
@MainActor
final class ShareEndDoneTapTests: XCTestCase {
    private struct Page: View {
        let hasPhotos: Bool
        let cardTakesTaps: Bool
        /// The page before Dec 23, where the bug was: Done over the card, Share under it.
        let doneOnTop: Bool
        let onDone: () -> Void
        let onShare: () -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("#2 of your nights")
                    Spacer(minLength: 8)
                    if doneOnTop { button("Done", width: 76, height: 44, action: onDone) }
                }
                .frame(height: 44)
                GeometryReader { geo in
                    let size = ShareCardCanvas.size
                    let scale = min(geo.size.width / size.width, geo.size.height / size.height)
                    card
                        .scaleEffect(scale)
                        .frame(width: size.width * scale, height: size.height * scale)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                        .frame(width: geo.size.width, height: geo.size.height)
                }
                .padding(.vertical, 8)
                if doneOnTop {
                    button("Share", width: nil, height: 56, action: onShare)
                } else {
                    HStack {
                        Spacer(minLength: 0)
                        button("Share", width: 76, height: 44, action: onShare)
                    }
                    button("Done", width: nil, height: 56, action: onDone)
                }
            }
            .padding(EdgeInsets(top: 6, leading: 16, bottom: 8, trailing: 16))
        }

        private var card: some View {
            ZStack {
                Color.black
                if hasPhotos {
                    EllipticalGradient(colors: [.clear, .black.opacity(0.65)])
                        .frame(width: ShareCardCanvas.vignette.width, height: ShareCardCanvas.vignette.height)
                        .position(x: ShareCardCanvas.vignette.midX, y: ShareCardCanvas.vignette.midY)
                }
            }
            .frame(width: ShareCardCanvas.size.width, height: ShareCardCanvas.size.height)
            .clipped()
            .allowsHitTesting(cardTakesTaps)
        }

        private func button(_ title: String, width: CGFloat?, height: CGFloat, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Text(title).frame(width: width, height: height).frame(maxWidth: width == nil ? .infinity : nil)
                    .background(Capsule().fill(.gray))
            }
            .buttonStyle(.plain)
        }
    }

    /// Clicks the middle of Done, then of Share, and counts what each heard.
    private func click(hasPhotos: Bool, cardTakesTaps: Bool = ShareCardCanvas.takesTaps,
                       doneOnTop: Bool = false, page: CGSize) throws -> (done: Int, share: Int) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        var done = 0, share = 0
        let host = NSHostingView(rootView: Page(hasPhotos: hasPhotos, cardTakesTaps: cardTakesTaps, doneOnTop: doneOnTop,
                                                onDone: { done += 1 }, onShare: { share += 1 }))
        host.frame = CGRect(origin: .zero, size: page)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))

        func tap(_ x: CGFloat, fromTop y: CGFloat) throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: x, y: page.height - y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                app.sendEvent(event)
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
        }
        // The small button on the right: at the top before, now just over the big one.
        try tap(page.width - 16 - 38, fromTop: doneOnTop ? 6 + 22 : page.height - 8 - 56 - 12 - 22)
        try tap(page.width / 2, fromTop: page.height - 8 - 28)
        return (done, share)
    }

    /// iPhone 15, 15 Pro Max and SE, inside the sheet.
    private let pages = [CGSize(width: 393, height: 759), CGSize(width: 430, height: 839), CGSize(width: 375, height: 647)]

    private func assertDoneWorks(line: UInt = #line) throws {
        for page in pages {
            for hasPhotos in [true, false] {
                let heard = try click(hasPhotos: hasPhotos, page: page)
                XCTAssertEqual(heard.done, 1, "Done, photos: \(hasPhotos), \(page)", line: line)
                XCTAssertEqual(heard.share, 1, "Share, photos: \(hasPhotos), \(page)", line: line)
            }
        }
        XCTAssertEqual(ShareEnding.afterShareCard, .close, line: line)
    }

    /// Onboarding's first night: Done closes the page, and Add past nights comes next.
    func testDoneWorksOnAnOnboardingNight() throws {
        try assertDoneWorks()
        XCTAssertEqual(OnboardingPath.next(pastNightsPending: true), .pastNights)
    }

    /// Any other new night ends on the same page: Done closes it, and nothing of onboarding follows.
    func testDoneWorksOnARegularNight() throws {
        try assertDoneWorks()
        XCTAssertEqual(OnboardingPath.next(pastNightsPending: false), .alwaysAsk)
    }

    /// The bug itself, so these clicks are known to catch it: with Done over the card, a card that takes taps swallows Done
    /// on a night with photos, while Share, drawn after the card, still works.
    func testACardThatTookTapsSwallowedDone() throws {
        for page in pages {
            let heard = try click(hasPhotos: true, cardTakesTaps: true, doneOnTop: true, page: page)
            XCTAssertEqual(heard.done, 0, "\(page)")
            XCTAssertEqual(heard.share, 1, "\(page)")
        }
    }
}
#endif
