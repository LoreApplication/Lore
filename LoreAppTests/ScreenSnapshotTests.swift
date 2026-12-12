import XCTest
import SwiftUI
import UIKit
import UserNotifications
import CoreLocation
import LoreCore
@testable import LoreApp

/// Screenshots of the new screens, so they can be reviewed without a Mac. Each screen is drawn in
/// a real window (so text fields, pickers and scroll views render) at iPhone 15 size (393 x 852 pt)
/// in light mode, dark mode, and accessibility XL text (light; full-length, with a dashed line at
/// the bottom of the first screen). PNGs go to `Screens/` at the repo
/// root as `<screen>-<light|dark|xl>.png` (CI uploads them as the "Screens" artifact) and are
/// attached to the test result.
///
/// Every screen uses in-memory fixtures; nothing here goes over the network. Screens whose data
/// only comes from the server (Compare, Profile's Get started card, the empty Feed) are drawn from
/// the same subviews the screen uses, filled with fixtures.
///
/// Each XL shot is checked (`XLScreenCheck`): nothing wider than the screen, nothing drawn over a
/// scroll view's content, no overlapping elements, no label laid out one word per line, no word
/// broken mid-word. No shot may be mostly blank. Failures name the screen.
@MainActor
final class ScreenSnapshotTests: XCTestCase {

    private static let outDir: URL = {
        var url = URL(fileURLWithPath: #filePath)
        url.deleteLastPathComponent()   // ScreenSnapshotTests.swift
        url.deleteLastPathComponent()   // LoreAppTests
        return url.appendingPathComponent("Screens", isDirectory: true)
    }()

    /// iPhone 15 (and 16) points.
    private static let phone = CGSize(width: 393, height: 852)

    private let variants: [(style: UIUserInterfaceStyle, size: DynamicTypeSize, name: String)] = [
        (.light, .large, "light"),
        (.dark, .large, "dark"),
        (.light, .accessibility3, "xl"),   // Settings > Accessibility > Larger Text: AX XL
    ]

    // MARK: Helpers

    /// A flow screen as the add flow shows it: 18pt padding on the page background.
    private func flowPage<V: View>(_ view: V) -> some View {
        view.padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.background)
    }

    /// A scrolling page on the app background, for screens that scroll in the app.
    private func scrollPage<V: View>(_ view: V) -> some View {
        ScrollView { view.padding(Theme.spaceLG) }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.background)
    }

    /// A tab screen as RootView pushes it: inside a navigation stack with a large title.
    private func pushed<V: View>(_ title: String, _ view: V) -> some View {
        NavigationStack {
            ScrollView { view }
                .navigationTitle(title)
                .background(Theme.background)
        }
    }

    /// A part of a screen (a card, a banner, a row of controls) on the app background, drawn in a
    /// window as tall as it is, so the shot has no empty space under it.
    private func fitPage<V: View>(_ view: V) -> some View {
        view.padding(Theme.spaceLG)
            .frame(maxWidth: .infinity, alignment: .top)
            .background(Theme.background)
    }

    /// Draws `view` in each variant and writes the PNGs. `fit`: size the window to the view's
    /// height at that text size (for `fitPage` parts and tall pages) instead of a phone's height.
    /// At XL text the layout checks run (`XLScreenCheck`); in every variant the shot must not be
    /// mostly blank. Failures name the screen; the PNG is still written.
    /// `measure`: what to measure for `fit` when `view` wraps it in something that can't be
    /// measured (a NavigationStack). A fitted shot ignores the safe area, like a part of a screen.
    ///
    /// XL shots of whole screens are full-length: the screen is drawn at phone height first (the
    /// checks run there, where a pinned bar can cover content), then again in a window grown until
    /// no vertical scroll view has content left below its edge (the checks run again, on what was
    /// below the fold). The PNG is the full-length one, with a dashed "screen edge" line at phone
    /// height so the first screen is still visible. Light and dark stay phone-height.
    private func snap<V: View>(_ name: String, height: CGFloat = ScreenSnapshotTests.phone.height,
                               fit: Bool = false, measure: AnyView? = nil, settle: TimeInterval = 0.5,
                               _ view: V) throws {
        try FileManager.default.createDirectory(at: Self.outDir, withIntermediateDirectories: true)
        XCTAssertTrue(Self.accessibilityOn, "couldn't switch on the accessibility runtime")
        for v in variants {
            var windowHeight = height
            if fit {
                let needed = XLLayoutProbe.fittingSize(measure ?? AnyView(view), width: Self.phone.width,
                                                       size: v.size).height
                XCTAssertTrue(needed > 20 && needed < 6_000, "\(name)-\(v.name): can't size to content (\(needed))")
                if needed > 20 && needed < 6_000 { windowHeight = ceil(needed) }
            }
            var shot = render(view, variant: v, height: windowHeight, fit: fit, settle: settle)
            // At accessibility XL text: nothing wider than the screen, no button over scroll
            // content, no one-word-per-line labels, no words broken mid-word, no overlaps.
            // Checked before the window is torn down.
            var problems: [String] = []
            var elementCount = 0
            var textChecked = 0
            if v.name == "xl" {
                problems = XLScreenCheck.problems(in: shot.window, host: shot.host)
                elementCount = XLScreenCheck.elementCount(in: shot.window, host: shot.host)
                textChecked = XLScreenCheck.textChecked(in: shot.window, host: shot.host)
                if !fit {
                    // Full length: grow the window by what the scroll views still hold below their
                    // edge, until nothing is left below (a few rounds: growing can reveal more).
                    for _ in 0..<4 {
                        let extra = Self.verticalOverflow(in: shot.window, host: shot.host)
                        guard extra > 1, windowHeight < Self.maxShotHeight else { break }
                        windowHeight = min(ceil(windowHeight + extra), Self.maxShotHeight)
                        tearDown(shot)
                        shot = render(view, variant: v, height: windowHeight, fit: false, settle: settle)
                    }
                    if windowHeight > height + 1 {
                        let seen = problems
                        let below = XLScreenCheck.problems(in: shot.window, host: shot.host)
                        problems += below.filter { !seen.contains($0) }
                        elementCount = max(elementCount, XLScreenCheck.elementCount(in: shot.window, host: shot.host))
                        textChecked = max(textChecked, XLScreenCheck.textChecked(in: shot.window, host: shot.host))
                    }
                }
                problems = problems.filter { problem in !(Self.xlKnown[name] ?? []).contains { problem.contains($0) } }
            }
            tearDown(shot)
            XCTAssertTrue(problems.isEmpty, "\(name) at XL text: " + problems.prefix(10).joined(separator: "; "))

            var image = shot.image
            let renderFailed = XLScreenCheck.isAllOneColor(image)
            XCTAssertFalse(renderFailed, "\(name)-\(v.name).png: render failed (all black: nothing was drawn; "
                           + "\(Int(windowHeight))pt window at @\(image.scale)x). Not a layout gap.")
            let blank = renderFailed ? 0 : XLScreenCheck.blankFraction(image)
            print("XLREPORT \(name)-\(v.name) height=\(Int(windowHeight)) elements=\(elementCount) text=\(textChecked) "
                  + "blank=\(Int(blank * 100))% problems=\(problems.count)")
            for p in problems { print("XLREPORT   \(name)-\(v.name): \(p)") }
            if Self.blankByDesign[name] == nil {
                let limit = Self.blankAllowance[name]?.limit ?? 0.4
                XCTAssertLessThanOrEqual(blank, limit, "\(name)-\(v.name).png is \(Int(blank * 100))% blank "
                                         + "background below its content")
            }
            if !fit, windowHeight > Self.phone.height + 1 {
                image = Self.markScreenEdge(image, at: Self.phone.height)
            }

            let file = "\(name)-\(v.name).png"
            let png = try XCTUnwrap(image.pngData(), file)
            XCTAssertGreaterThan(png.count, 2_000, "\(file) looks empty")
            try png.write(to: Self.outDir.appendingPathComponent(file))
            let attachment = XCTAttachment(image: image)
            attachment.name = file
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    private struct Shot {
        let window: UIWindow
        let host: UIHostingController<AnyView>
        let image: UIImage
    }

    /// `view` in a real window `height` points tall, laid out, settled and drawn.
    private func render<V: View>(_ view: V, variant v: (style: UIUserInterfaceStyle, size: DynamicTypeSize, name: String),
                                 height: CGFloat, fit: Bool, settle: TimeInterval) -> Shot {
        let host = UIHostingController(rootView: AnyView(view.environment(\.dynamicTypeSize, v.size)))
        if fit { host.safeAreaRegions = [] }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: Self.phone.width, height: height)
        window.overrideUserInterfaceStyle = v.style
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(settle))
        let image: UIImage
        if XLScreenCheck.canSnapshot(window) {
            image = XLScreenCheck.snapshot(window)
        } else {
            // Too tall to draw in one piece (see `XLScreenCheck.maxSnapshotPixels`): say what a
            // one-piece drawing gives at lower scales, for the record, then draw it in tiles.
            for scale: CGFloat in [2, 1] {
                let one = XLScreenCheck.snapshot(window, scale: scale)
                print("XLREPORT   one-piece drawing of a \(Int(height))pt window at @\(Int(scale))x: "
                      + (XLScreenCheck.isAllOneColor(one) ? "all one colour (failed)" : "drew"))
            }
            image = tiledImage(view, variant: v, height: height, fit: fit, settle: settle,
                               safeArea: host.view.safeAreaInsets)
        }
        return Shot(window: window, host: host, image: image)
    }

    /// The tile height for `tiledImage`, in points: well under the snapshot limit at @3x.
    private static let tileHeight: CGFloat = 1_300

    /// `view` laid out exactly as in a `height`-point window (same width, same `safeArea`), drawn
    /// one `tileHeight` slice at a time and stitched at the screen's scale. Each slice is a
    /// tile-sized window showing the full-height hosting view shifted up; the hosting view's
    /// safe area is topped up (`additionalSafeAreaInsets`) to `safeArea` for every slice, so the
    /// layout never changes between slices.
    private func tiledImage<V: View>(_ view: V, variant v: (style: UIUserInterfaceStyle, size: DynamicTypeSize, name: String),
                                     height: CGFloat, fit: Bool, settle: TimeInterval,
                                     safeArea: UIEdgeInsets) -> UIImage {
        let host = UIHostingController(rootView: AnyView(view.environment(\.dynamicTypeSize, v.size)))
        if fit { host.safeAreaRegions = [] }
        let container = UIViewController()
        container.view.backgroundColor = .clear
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        let tile = min(Self.tileHeight, height)
        window.frame = CGRect(x: 0, y: 0, width: Self.phone.width, height: tile)
        window.overrideUserInterfaceStyle = v.style
        window.rootViewController = container
        window.isHidden = false
        container.addChild(host)
        container.view.addSubview(host.view)
        host.didMove(toParent: container)
        host.view.frame = CGRect(x: 0, y: 0, width: Self.phone.width, height: height)

        let format = UIGraphicsImageRendererFormat()
        format.scale = XLScreenCheck.displayScale(of: window)
        let size = CGSize(width: Self.phone.width, height: height)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            var offset: CGFloat = 0
            var first = true
            while offset < height {
                host.view.frame.origin.y = -offset
                host.view.layoutIfNeeded()
                let natural = host.view.safeAreaInsets
                let extra = host.additionalSafeAreaInsets
                host.additionalSafeAreaInsets = UIEdgeInsets(
                    top: max(0, safeArea.top - (natural.top - extra.top)), left: 0,
                    bottom: max(0, safeArea.bottom - (natural.bottom - extra.bottom)), right: 0)
                host.view.setNeedsLayout()
                host.view.layoutIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(first ? settle : 0.2))
                first = false
                let slice = CGRect(x: 0, y: offset, width: size.width, height: min(tile, height - offset))
                ctx.cgContext.saveGState()
                ctx.cgContext.clip(to: slice)
                _ = window.drawHierarchy(in: CGRect(x: 0, y: offset, width: size.width, height: tile),
                                         afterScreenUpdates: true)
                ctx.cgContext.restoreGState()
                offset += tile
            }
        }
        host.willMove(toParent: nil)
        host.view.removeFromSuperview()
        host.removeFromParent()
        window.isHidden = true
        window.rootViewController = nil
        return image
    }

    private func tearDown(_ shot: Shot) {
        shot.window.isHidden = true
        shot.window.rootViewController = nil
    }

    /// The tallest full-length shot, in points (about seven phone screens).
    private static let maxShotHeight: CGFloat = 6_000

    /// How much taller the window must be for every vertical scroll view to show all of its
    /// content: the most any of them holds below its bottom edge.
    private static func verticalOverflow(in window: UIWindow, host: UIViewController) -> CGFloat {
        let root = host.view ?? window
        var extra: CGFloat = 0
        for s in XLScreenCheck.scrollViews(in: root, window: window) where !s.isHorizontal {
            let view = s.view
            let inset = view.adjustedContentInset
            extra = max(extra, inset.top + view.contentSize.height + inset.bottom - view.bounds.height)
        }
        return extra
    }

    /// `image` with a gutter added on its right, marked with a dashed line and a "screen edge"
    /// label at `y` points (the bottom of a phone screen), so a reviewer sees what fits on the
    /// first screen. Nothing is drawn over the screen itself: in round 9 a line across the shot
    /// ran through "Sign up" and the label covered its last letters.
    static let screenEdgeGutter: CGFloat = 76

    static func markScreenEdge(_ image: UIImage, at y: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = false
        let gutter = screenEdgeGutter
        let size = CGSize(width: image.size.width + gutter, height: image.size.height)
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor(white: 0.5, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            image.draw(at: .zero)
            let cg = ctx.cgContext
            let ink = UIColor.systemPink
            let left = image.size.width
            cg.setStrokeColor(ink.cgColor)
            cg.setLineWidth(2 / image.scale)   // 2 pixels
            cg.setLineDash(phase: 0, lengths: [8, 5])
            cg.move(to: CGPoint(x: left, y: y))
            cg.addLine(to: CGPoint(x: size.width, y: y))
            cg.strokePath()
            let label = NSAttributedString(string: "screen\nedge", attributes: [
                .font: UIFont.systemFont(ofSize: 10, weight: .semibold),
                .foregroundColor: UIColor.white,
            ])
            let text = label.boundingRect(with: CGSize(width: gutter - 12, height: 100),
                                          options: [.usesLineFragmentOrigin], context: nil).size
            let box = CGRect(x: left + 4, y: y - text.height - 8,
                             width: text.width + 8, height: text.height + 4)
            ink.setFill()
            UIBezierPath(roundedRect: box, cornerRadius: 3).fill()
            label.draw(with: CGRect(x: box.minX + 4, y: box.minY + 2, width: text.width, height: text.height),
                       options: [.usesLineFragmentOrigin], context: nil)
        }
    }

    /// The screen-edge mark sits in its own gutter and leaves every pixel of the screen as drawn.
    func testScreenEdgeMarkLeavesTheScreenUntouched() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let screen = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 200), format: format).image { ctx in
            UIColor.blue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 200))
        }
        let marked = Self.markScreenEdge(screen, at: 100)
        XCTAssertEqual(marked.size.width, 100 + Self.screenEdgeGutter)
        XCTAssertEqual(marked.size.height, 200)
        let cg = try XCTUnwrap(marked.cgImage)
        let data = try XCTUnwrap(cg.dataProvider?.data as Data?)
        let bpr = cg.bytesPerRow, bpp = cg.bitsPerPixel / 8
        // Rows at, just above and below the edge, across the whole screen width: still blue.
        for y in [90, 99, 100, 101, 110] {
            for x in stride(from: 0, to: 100, by: 7) {
                let i = y * bpr + x * bpp
                let px = (data[i], data[i + 1], data[i + 2])
                let blueFirst = cg.bitmapInfo.contains(.byteOrder32Little)
                let (r, b) = blueFirst ? (px.2, px.0) : (px.0, px.2)
                XCTAssertTrue(r < 20 && b > 230, "pixel (\(x), \(y)) changed")
            }
        }
    }

    // MARK: Checks

    /// SwiftUI builds accessibility elements (labels and frames) only while this is on.
    private static let accessibilityOn = XLScreenCheck.enableAccessibility()

    /// Problems the XL check finds that are expected, by screen, matched by text. Empty: every
    /// screen must pass every check.
    private static let xlKnown: [String: [String]] = [:]

    /// Full screens whose empty space below the content is how the app shows them, so the
    /// "mostly blank" check doesn't apply. Parts of screens are drawn with `fit` instead.
    /// Screens that are short by design but still checked: the most of the shot, from the bottom
    /// up, that may be plain background (every other full screen: 40%). Raised per screen, with
    /// the reason, instead of raising the limit for every screen.
    private static let blankAllowance: [String: (limit: Double, why: String)] = [
        "friend-profile-blocked": (0.65, "a blocked profile has no nights: the header and the blocked note, then nothing"),
        "login-error-wrong-password": (0.45, "the sign-in form is short; with the error line it ends just past 60% of the screen"),
        "login-email-trailing-space": (0.5, "the sign-in form is short; without an error line it ends a little higher than login-error-wrong-password"),
        "friend-search-no-match": (0.55, "a search with no matches: the box, one no-results line and the invite row (no contacts on the test simulator)"),
        "rank-wait-loading": (0.8, "the rank step waiting for your nights: its header and a spinner, nothing to rank yet"),
        "rank-wait-loading-rank-it-too": (0.8, "the rank step waiting for your nights: its header and a spinner, nothing to rank yet"),
        "rank-wait-failed": (0.8, "the rank step after a failed load: its header, one caption and Try again"),
        "rank-wait-failed-rank-it-too": (0.8, "the rank step after a failed load: its header, one caption and Try again"),
        "spot-detail": (0.6, "a spot with three visits: header, three tiles and three rows"),
        "night-recap": (0.6, "a night with three stops"),
        "map-friend-night": (0.7, "a friend's night with three stops in a full-height sheet"),
        "want-to-try": (0.7, "four saved places"),
        "always-location-ask": (0.7, "a short sheet (a bit over half the screen in the app) drawn full height"),
        "places-map": (0.9, "map tiles may not load on the test simulator; the header, legend and callout are the subject"),
        "spot-detail-scores-locked": (0.6, "a spot with two visits: header, the visits tile and two rows; the numbers are hidden while locked"),
        "comments-own-night": (0.7, "three comments in a full-height sheet, composer at the bottom"),
        "comments-their-night": (0.7, "three comments in a full-height sheet, composer at the bottom"),
        "friend-profile-menu": (0.6, "a followed profile with no nights logged yet"),
        "friend-profile-own-no-menu": (0.7, "your own page from a link: header and bio, no nights in the fixture"),
        "follow-requests-menu": (0.7, "three requests in a full-height sheet"),
        "search-scores-locked": (0.6, "three nights and two places match"),
        "unfollow-confirm-private": (0.85, "the Suggested row at the top; the dialog sits at the bottom"),
        "unfollow-confirm-unknown": (0.85, "the Suggested row at the top; the dialog sits at the bottom"),
        "delete-account-confirm": (0.6, "Delete account's confirm step in a full-height sheet: a title, one sentence, the field and the button (57% blank in light and dark)"),
    ]

    private static let blankByDesign: [String: String] = [
        "search": "nothing typed yet: the hint sits at the top and results fill the rest",
        "year-in-review": "no nights in 2026 yet: the empty state is one line under the header",
        "login": "the sign-in form is short; the rest of the screen is empty by design",
        "follow-requests": "three requests in a full-height sheet",
        "friend-picker": "four friends in a full-height sheet",
        "report-sheet": "a short form in a full-height sheet",
    ]

    private func stop(_ name: String, _ category: LoreCore.Category, _ minutes: Int, area: String? = nil,
                      highlight: Bool = false) -> StopDraft {
        StopDraft(tmpId: IDGen.next(), name: name, category: category, highlight: highlight,
                  area: area, timeMinutes: minutes)
    }

    /// A stand-in photo: a soft two-tone gradient, so the share card's frames have something in them.
    private func photo(_ top: UIColor, _ bottom: UIColor) -> UIImage {
        let size = CGSize(width: 600, height: 800)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let colors = [top.cgColor, bottom.cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height),
                                             options: [])
        }
    }

    // MARK: Reveal (#106) and the first-night reveal (#126)

    func testRevealNewBestNight() throws {
        let result = RevealResult(
            nightScore: 9.4, position: 1, total: 12, aggregate: 8.8,
            stops: [], person: "Sam", title: "Tacos and a long walk", bucket: .loved,
            showNightScore: true, showStopScores: true,
            climb: RevealClimb(title: "Rooftop Fridays", wasPosition: 1, nowPosition: 2),
            date: "2026-12-06", nightId: "n", rankedNights: 12)
        try snap("reveal", flowPage(RevealStepView(result: result, onDone: {})))
    }

    func testRevealScoresLocked() throws {
        let result = RevealResult(
            nightScore: 6.1, position: 3, total: 4, aggregate: 6.0,
            stops: [], person: "", title: "Noah's Friday night", bucket: .fine,
            showNightScore: false, showStopScores: false,
            climb: RevealClimb(title: "Karaoke on 2nd Ave", wasPosition: 3, nowPosition: 4),
            date: "2026-12-05", nightId: "n", rankedNights: 4)
        try snap("reveal-scores-locked", flowPage(RevealStepView(result: result, onDone: {})))
    }

    func testRevealFirstNight() throws {
        let result = RevealResult(
            nightScore: 7.0, position: 1, total: 1, aggregate: 7.0,
            stops: [], person: "Maya", title: "Tacos and a long walk", bucket: .loved,
            showNightScore: false, showStopScores: false,
            climb: nil, date: "2026-12-08", nightId: "n", rankedNights: 1)
        try snap("reveal-first-night", flowPage(RevealStepView(result: result, onDone: {})))
    }

    // MARK: Logging and Who was there (#107)

    func testLogNightEmpty() throws {
        try snap("log-night-empty", flowPage(LogNightView(flow: .constant(FlowState()), auth: AuthModel(), onClose: {})))
    }

    func testLogNightWithStops() throws {
        var flow = FlowState()
        flow.date = "2026-12-06"
        flow.title = "Tacos and a long walk"
        flow.stops = [stop("Los Tacos No. 1", .dinner, 19 * 60 + 40, area: "Chelsea"),
                      stop("High Line", .activity, 21 * 60 + 15, area: "Chelsea"),
                      stop("Dante", .drinks, 22 * 60 + 30, area: "West Village", highlight: true)]
        try snap("log-night", flowPage(LogNightView(flow: .constant(flow), auth: AuthModel(), onClose: {})))
    }

    /// A real ranking session: "Tacos and a long walk" (two stops, with Sam on Dec 6) against an
    /// earlier Loved night, "Rooftop Fridays" (Nov 21). Both stops place without a comparison
    /// (nothing else in Dinner or Drinks), so the session is on the night when this returns.
    private func rankSession() -> RankSession {
        var db = emptyDatabase()
        db.items["w"] = Venue(id: "w", name: "Westlight", category: .drinks, eveningId: "old")
        db.evenings["old"] = Evening(id: "old", title: "Rooftop Fridays", person: "", date: "2026-11-21",
                                     stopIds: ["w"])
        db.eveningRank = ["old"]
        db.eveningBucket["old"] = .loved
        var flow = FlowState()
        flow.title = "Tacos and a long walk"
        flow.person = "Sam"
        flow.date = "2026-12-06"
        flow.stops = [stop("Los Tacos No. 1", .dinner, 19 * 60 + 40, area: "Chelsea"),
                      stop("Dante", .drinks, 22 * 60 + 30, area: "West Village", highlight: true)]
        let session = RankSession(flow: flow, db: db)
        session.beginSearch(.loved)   // Los Tacos No. 1
        session.beginSearch(.loved)   // Dante
        return session
    }

    /// The ranking step as `RankStepView` draws it (header, progress dots, then the card), from a
    /// real session. RankStepView builds its own session, so the step is assembled here from the
    /// same subviews and the same session values.
    private func rankStep<Card: View>(_ session: RankSession, _ card: Card) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: "How did it stack up?", sub: "Now the night as a whole", onClose: {})
            ProgressDots(done: session.progress.done, total: session.progress.total)
                .padding(.bottom, Theme.spaceLG)
            card
        }
    }

    func testRankTriageNight() throws {
        let session = rankSession()
        XCTAssertEqual(session.mode, "eveningTriage")
        let card = TriageCardView(name: session.flowTitle, isEvening: true, person: session.flowPerson,
                                  hint: "You've ranked the stops — but a night is more than its parts.",
                                  seed: session.seedBucket, onPick: { _ in })
        try snap("rank-triage-night", flowPage(rankStep(session, card)))
    }

    /// The night against an earlier one. The card subtitles come from the session, so they use the
    /// app's date format ("Dec 6, 2026 · with Sam").
    func testRankCompare() throws {
        let session = rankSession()
        session.beginSearch(.loved)   // the night: compared with "Rooftop Fridays"
        let cards = try XCTUnwrap(session.compareCards())
        XCTAssertEqual(cards.newCard.sub, "Dec 6, 2026 · with Sam")
        XCTAssertEqual(cards.oppCard.sub, "Nov 21, 2026")
        let card = CompareCardView(newCard: cards.newCard, oppCard: cards.oppCard, canUndo: session.canUndo,
                                   onChoose: { _ in })
        try snap("rank-compare", flowPage(rankStep(session, card)))
    }

    // MARK: The rank step before your nights load (#151, BB-6)

    /// What the add flow draws on the rank step until the library has loaded: `RankWaitView`
    /// with the gate `AppModel.rankGate` gives (`rankStepGate`, from LoreCore). A new night shows
    /// the back arrow (back to its details); "Rank it too" opens straight on ranking, so it shows
    /// the close button instead, as AddFlowView passes them.
    private func rankWait(loading: Bool, rankItToo: Bool) throws -> some View {
        let gate = rankStepGate(libraryLoaded: false, loadInFlight: loading, lastLoadFailed: !loading)
        XCTAssertEqual(gate, loading ? .loading : .failed)
        let tap: () -> Void = {}
        let back: (() -> Void)? = rankItToo ? nil : tap
        let close: (() -> Void)? = rankItToo ? tap : nil
        return flowPage(RankWaitView(gate: gate, onRetry: tap, onBack: back, onClose: close))
    }

    func testRankWaitLoading() throws {
        try snap("rank-wait-loading", rankWait(loading: true, rankItToo: false))
    }

    func testRankWaitFailed() throws {
        try snap("rank-wait-failed", rankWait(loading: false, rankItToo: false))
    }

    func testRankWaitLoadingRankItToo() throws {
        try snap("rank-wait-loading-rank-it-too", rankWait(loading: true, rankItToo: true))
    }

    func testRankWaitFailedRankItToo() throws {
        try snap("rank-wait-failed-rank-it-too", rankWait(loading: false, rankItToo: true))
    }

    func testWhoWasThere() throws {
        let friends = [SBFriend(id: "1", username: "sam", displayName: "Sam", avatarUrl: nil),
                       SBFriend(id: "2", username: "priya", displayName: "Priya", avatarUrl: nil)]
        let view = WhoWasThereView(person: .constant(""), tagged: .constant(friends),
                                   onSave: { _, _ in }, onSkip: {})
        try snap("who-was-there", flowPage(view))
    }

    // MARK: Weekly recap (#108)

    func testWeeklyRecapSheet() throws {
        let recap = WeeklyRecap(weekStart: "2026-11-30", weekEnd: "2026-12-06", nights: 3, stops: 7,
                                best: RecapBest(title: "Tacos and a long walk", position: 1, total: 12),
                                newSpots: ["Dante", "Lucien"], people: ["Sam", "Priya", "Jordan", "Mo"])
        try snap("weekly-recap", WeeklyRecapView(recap: recap, streak: 3, isPresented: .constant(true)))
    }

    func testWeeklyRecapBanner() throws {
        let recap = WeeklyRecap(weekStart: "2026-11-30", weekEnd: "2026-12-06", nights: 3, stops: 7,
                                best: nil, newSpots: [], people: [])
        try snap("weekly-recap-card", fit: true,
                 fitPage(WeeklyRecapBanner(recap: recap, onOpen: {}, onDismiss: {})))
    }

    // MARK: Compare with friends (#109)

    /// CompareView loads its rows from the server, so this is `CompareLayout` (the screen without
    /// the loading and sharing) filled with fixture rows, padded and backed as CompareView does:
    /// you, a friend who ranked it, and one who hasn't yet. The subtitle is built the way
    /// CompareView builds it (date, then who was there).
    func testCompareWithFriends() throws {
        let sides = [CompareSide(name: "noah", position: 1, bucket: .loved, isMe: true),
                     CompareSide(name: "Sam", position: 4, bucket: .fine, isMe: false),
                     CompareSide(name: "Priya", position: nil, bucket: nil, isMe: false)]
        let friends = sides.filter { !$0.isMe }.map(\.name)
        let subtitle = [formatDateLabel("2026-12-06"), "you and \(personFromNames(friends)) were there"]
            .joined(separator: " · ")
        XCTAssertTrue(compareCanShare(sides))
        let view = CompareLayout(title: "Tacos and a long walk", subtitle: subtitle, onClose: {}, onShare: {}) {
            CompareCards(sides: sides)
        }
        .padding(18)
        .background(Theme.background.ignoresSafeArea())
        try snap("compare-friends", view)
    }

    // MARK: Share card, one automatic layout (#121)

    private var shareData: ShareCardData {
        ShareCardData(title: "Tacos and a long walk", person: "Sam", score: 9.4,
                      // As every share call site builds it since #140: "Dec 6, 2026", with the year.
                      dateLabel: formatShareCardDate("2026-12-06"),
                      venues: [(name: "Los Tacos No. 1", category: .dinner),
                               (name: "High Line", category: .activity),
                               (name: "Dante", category: .drinks),
                               (name: "Lucien", category: .dinner)],
                      photoURLs: [])
    }

    private func shareCard(photos: Int) -> some View {
        let palette: [(UIColor, UIColor)] = [(.systemOrange, .systemPink), (.systemTeal, .systemIndigo),
                                             (.systemYellow, .systemRed), (.systemGreen, .systemBlue)]
        var images: [String: UIImage] = [:]
        var keys: [String] = []
        for i in 0..<photos {
            let key = "photo-\(i)"
            images[key] = photo(palette[i % palette.count].0, palette[i % palette.count].1)
            keys.append(key)
        }
        return ShareCardView(data: shareData, theme: .light, images: images, picked: keys)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
    }

    func testShareCardNoPhotos() throws { try snap("share-card-0-photos", shareCard(photos: 0)) }
    func testShareCardOnePhoto() throws { try snap("share-card-1-photo", shareCard(photos: 1)) }
    func testShareCardTwoPhotos() throws { try snap("share-card-2-photos", shareCard(photos: 2)) }
    func testShareCardFourPhotos() throws { try snap("share-card-4-photos", shareCard(photos: 4)) }

    /// The editor without the old Scatter / Stack / Column picker. No photo URLs, so it loads nothing.
    func testShareCardEditor() throws {
        try snap("share-editor", ShareCardEditor(nightId: nil, data: shareData, isPresented: .constant(true)))
    }

    /// The editor with three photos picked, so the order badge, the unpick X and the move arrows show.
    func testShareCardEditorPhotosPicked() throws {
        let palette: [(UIColor, UIColor)] = [(.systemOrange, .systemPink), (.systemTeal, .systemIndigo),
                                             (.systemYellow, .systemRed)]
        var images: [String: UIImage] = [:]
        var keys: [String] = []
        for (i, colors) in palette.enumerated() {
            let key = "preview-photo-\(i)"
            images[key] = photo(colors.0, colors.1)
            keys.append(key)
        }
        let base = shareData
        let data = ShareCardData(title: base.title, person: base.person, score: base.score,
                                 dateLabel: base.dateLabel, venues: base.venues, photoURLs: keys)
        try snap("share-editor-photos", settle: 1.0,
                 ShareCardEditor(nightId: nil, data: data, isPresented: .constant(true), previewImages: images))
    }

    // MARK: Onboarding (#124)

    func testOnboarding() throws {
        try snap("onboarding", OnboardingView(isPresented: .constant(true)))
    }

    // MARK: First five minutes: empty Nights, Feed and Spots (#126)

    func testNightsEmpty() throws {
        try snap("nights-empty", pushed("Nights", NightsView(model: AppModel())))
    }

    func testSpotsEmpty() throws {
        try snap("spots-empty", pushed("Spots", SpotsView(model: AppModel())))
    }

    /// FeedView loads who you follow from the server before it picks the empty state, so this is
    /// the first-run content it shows when you follow nobody, in its order.
    func testFeedEmpty() throws {
        let view = VStack(spacing: Theme.spaceMD) {
            FeedFirstRunCard(onSync: {}, onSearch: {})
            Text("WHAT YOUR FEED WILL LOOK LIKE")
                .font(Theme.caption).bold().foregroundColor(Theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, Theme.spaceSM)
            ExampleFeedPostCard()
            PrimaryButton(title: "Invite friends") {}
                .padding(.top, Theme.spaceSM)
        }
        try snap("feed-empty", scrollPage(view))
        // The page scrolls in the app; the whole page, in a window as tall as it is, shows the
        // example card and Invite friends, which sit below the fold of a phone-height shot.
        try snap("feed-empty-tall", fit: true, fitPage(view))
    }

    // MARK: Profile: Get started (#125) and badges (#131)

    /// The card waits for server counts in the app, so it's drawn here with fixture counts,
    /// above the empty stat tiles a new account sees.
    private func getStarted(nights: Int, ranked: Int, following: Int) -> some View {
        let profile = ProfileView(model: AppModel(), auth: AuthModel())
        let steps = getStartedSteps(nights: nights, rankedNights: ranked, following: following,
                                    unlockAt: RankingConfig.standard.minRankedBeforeScores)
        return fitPage(VStack(alignment: .leading, spacing: 0) {
            profile.getStartedCard(steps)
            profile.emptyStatTiles
        })
    }

    /// Profile's cards hold NavigationLinks, so they're drawn in a NavigationStack (bar hidden)
    /// in a window as tall as the cards.
    private func snapProfilePart<V: View>(_ name: String, _ page: V) throws {
        try snap(name, fit: true, measure: AnyView(page),
                 NavigationStack { page.toolbar(.hidden, for: .navigationBar) })
    }

    func testProfileGetStartedNew() throws {
        try snapProfilePart("profile-get-started", getStarted(nights: 0, ranked: 0, following: 0))
    }

    func testProfileGetStartedPartway() throws {
        try snapProfilePart("profile-get-started-partway", getStarted(nights: 1, ranked: 1, following: 2))
    }

    /// All 8 launch kinds, earned at a mix of tiers (Bronze to Diamond). Kinds below Bronze are
    /// hidden in the app, so a fixture has to earn every kind to show the whole shelf.
    func testProfileBadges() throws {
        let rows = [BadgeCatalog.progress(for: .explorer, value: 130),    // Diamond
                    BadgeCatalog.progress(for: .regular, value: 120),     // Platinum
                    BadgeCatalog.progress(for: .critic, value: 80),       // Gold
                    BadgeCatalog.progress(for: .bigNight, value: 10),     // Gold
                    BadgeCatalog.progress(for: .nightOwl, value: 6),      // Silver
                    BadgeCatalog.progress(for: .onARoll, value: 5),       // Silver
                    BadgeCatalog.progress(for: .crew, value: 1),          // Bronze
                    BadgeCatalog.progress(for: .storyteller, value: 3)]   // Bronze
        let view = ProfileBadgesSection(earned: BadgeShelf.earned(rows))
        try snap("profile-badges", fit: true, fitPage(view))
    }

    // MARK: Accessibility colors and tap targets (#111)

    /// Text-field outlines (`fieldBorder`), accent text on the lighter `accentWash`, and the
    /// 44pt back and close buttons in the step header.
    func testAccessibilityControls() throws {
        struct Page: View {
            @State var empty = ""
            @State var filled = "Friday at Mollie's"
            var body: some View {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    StepHeader(title: "Name your night", sub: "Step 1 of 3", onBack: {}, onClose: {})
                    FieldLabel(label: "Night name")
                    Text("Empty").font(Theme.caption).foregroundColor(Theme.textSecondary)
                    AppTextField(placeholder: "Friday night", text: $empty, label: "Night name, empty")
                    Text("Filled").font(Theme.caption).foregroundColor(Theme.textSecondary)
                    AppTextField(placeholder: "Friday night", text: $filled, label: "Night name, filled")
                    Text("See it →")
                        .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
                        .padding(Theme.spaceMD)
                        .background(Theme.accentWash)
                        .cornerRadius(Theme.radiusMD)
                }
            }
        }
        try snap("a11y-controls", fit: true, fitPage(Page()))
    }

    func testReportSheet() throws {
        try snap("report-sheet", ReportSheet(target: .user(id: "u1", name: "Sam"), isPresented: .constant(true)))
    }

    // MARK: Dynamic Type, part 1 (#113)

    func testSearch() throws {
        try snap("search", SearchView(model: AppModel(), isPresented: .constant(true)))
    }

    func testYearInReviewEmpty() throws {
        // The first load has finished (with no nights), so no spinner is left on screen.
        let history = ProfileStatsModel()
        history.finishLoadForPreview()
        try snap("year-in-review", YearInReviewView(model: AppModel(), history: history,
                                                    isPresented: .constant(true)))
    }

    // MARK: Year in review and leaderboard entries, shown once earned (#120)

    /// The two Profile entries that show only once earned, drawn together as they appear
    /// after the unlocks, with the stat tiles above them.
    func testProfileEarnedEntries() throws {
        let profile = ProfileView(model: AppModel(), auth: AuthModel())
        try snapProfilePart("profile-earned-entries", fitPage(VStack(alignment: .leading, spacing: 0) {
            profile.emptyStatTiles
            profile.yearCard([])
            profile.leaderboardCard
        }))
    }

    // MARK: "Out last night?" reminder (#123)

    /// The reminder is a local notification, so there's no in-app screen for it. This draws its
    /// real title and body (from `makeRequest`) on a lock-screen-style banner, above the in-app
    /// notification prompt whose copy now mentions it.
    func testLastNightReminder() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let elevenPM = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 23))!
        let request = try XCTUnwrap(LastNightReminderScheduler.makeRequest(
            now: elevenPM, calendar: calendar, loggedNightDates: []))
        // The prompt only shows once iOS says permission hasn't been asked yet.
        Task { await PushManager.shared.refresh() }
        RunLoop.main.run(until: Date().addingTimeInterval(1))

        let banner = HStack(alignment: .top, spacing: Theme.spaceMD) {
            RoundedRectangle(cornerRadius: 8).fill(Theme.accent).frame(width: 38, height: 38)
                .overlay(Text("L").font(.headline).foregroundColor(Theme.onAccent))
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(request.content.title).font(.subheadline).fontWeight(.semibold)
                    Spacer()
                    Text("11:00 AM").font(.footnote).foregroundColor(.secondary)
                }
                Text(request.content.body).font(.subheadline)
            }
        }
        .padding(Theme.spaceMD)
        .background(.regularMaterial)
        .cornerRadius(20)

        let view = VStack(alignment: .leading, spacing: Theme.spaceXL) {
            Text("NOTIFICATION (iOS banner, drawn for review)")
                .font(Theme.caption).bold().foregroundColor(Theme.textSecondary)
            banner
            Text("IN-APP PROMPT")
                .font(Theme.caption).bold().foregroundColor(Theme.textSecondary)
            NotificationPrompt()
        }
        try snap("last-night-reminder", fit: true, fitPage(view))
    }

    /// The morning debrief as it comes up when a fresh visit was detected last night and no night
    /// is logged yet: "Looks like you were at Dante." (`detectedPlace` is the visit's place name,
    /// as RootView passes it). The reminder banner it pairs with is `last-night-reminder`.
    func testMorningDebrief() throws {
        let visit = PendingVisit(placeName: "Dante", area: "West Village", arrivalISO: "2026-12-08T22:30:00Z",
                                 arrivedAt: Date().addingTimeInterval(-10 * 60 * 60))
        XCTAssertTrue(visit.isFresh())
        let auth = AuthModel()
        auth.currentUsername = "maya_f"
        try snap("morning-debrief", MorningDebriefView(model: AppModel(), auth: auth, isPresented: .constant(true),
                                                       detectedPlace: visit.placeName,
                                                       onEditNight: { _ in }, onStartNight: {}))
    }

    /// The morning debrief when last night is already logged: "Here's last night." with the
    /// night's card and its route (four stops, so the route line has to flow over several rows
    /// at large text, #123's RouteFlow). The night is dated yesterday, as the debrief looks for.
    func testMorningDebriefRecap() throws {
        let yesterday = isoString(Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date())
        var db = emptyDatabase()
        let stops: [(String, String, LoreCore.Category)] = [("s1", "Los Tacos No. 1", .dinner),
                                                            ("s2", "High Line", .activity),
                                                            ("s3", "Dante", .drinks),
                                                            ("s4", "Bar Pisellino", .drinks)]
        for (id, name, category) in stops {
            db.items[id] = Venue(id: id, name: name, category: category, eveningId: "n1")
        }
        db.evenings["n1"] = Evening(id: "n1", title: "Tacos and a long walk", person: "Sam", date: yesterday,
                                    stopIds: stops.map { $0.0 })
        db.eveningRank = ["n1"]
        db.eveningBucket["n1"] = .loved
        let model = AppModel()
        model.db = db
        let auth = AuthModel()
        auth.currentUsername = "maya_f"
        try snap("morning-debrief-recap", MorningDebriefView(model: model, auth: auth, isPresented: .constant(true),
                                                             onEditNight: { _ in }, onStartNight: {}))
    }

    // MARK: Dynamic Type, part 2 (#137)

    private let taggable = [
        SBFriend(id: "f1", username: "sam", displayName: "Sam", avatarUrl: nil),
        SBFriend(id: "f2", username: "priya_k", displayName: "Priya", avatarUrl: nil),
        SBFriend(id: "f3", username: "maya_fernandez_okonkwo", displayName: "Maya Fernández-Okonkwo",
                 avatarUrl: nil),
        SBFriend(id: "f4", username: "jordan", displayName: nil, avatarUrl: nil),
    ]

    private func profile(_ id: String, _ username: String, _ name: String?) -> SBProfile {
        SBProfile(id: id, username: username, phone: nil, displayName: name, bio: nil,
                  avatarUrl: nil, tasteTags: nil, inviteCode: nil)
    }

    /// Signed in as "maya_f" with an email on file, a public account with two requests waiting.
    func testSettings() throws {
        let auth = AuthModel()
        auth.currentUsername = "maya_f"
        let privacy = AccountPrivacyModel()
        privacy.fillForPreview(isPrivate: false, incoming: 2)
        try snap("settings", SettingsView(auth: auth, profile: ProfileModel(), privacy: privacy,
                                          isPresented: .constant(true),
                                          previewEmail: "maya.fernandez@example.com"))
    }

    /// The whole Settings screen in one tall shot, so Delete account (below the fold at standard
    /// size) shows in light and dark too.
    func testSettingsFullLength() throws {
        let auth = AuthModel()
        auth.currentUsername = "maya_f"
        let privacy = AccountPrivacyModel()
        privacy.fillForPreview(isPrivate: false, incoming: 2)
        try snap("settings-full-length", height: 1500,
                 SettingsView(auth: auth, profile: ProfileModel(), privacy: privacy,
                              isPresented: .constant(true), previewEmail: "maya.fernandez@example.com"))
    }

    func testLogin() throws {
        try snap("login", LoginView(auth: AuthModel()))
        try snap("login-signup", LoginView(auth: AuthModel(), startMode: .signUp))
    }

    // MARK: #116 edge fixes: rank column, long chip names, stored dates

    /// A night database for the Nights list: one night per (rank, title, stops), ranked in order,
    /// each stop a fixture venue.
    private func edgeNights(_ nights: [(title: String, stops: [(String, LoreCore.Category)])]) -> AppDatabase {
        var db = emptyDatabase()
        for (i, night) in nights.enumerated() {
            let id = "n\(i)"
            var stopIds: [String] = []
            for (j, stop) in night.stops.enumerated() {
                let sid = "\(id)s\(j)"
                db.items[sid] = Venue(id: sid, name: stop.0, category: stop.1, eveningId: id)
                stopIds.append(sid)
            }
            db.evenings[id] = Evening(id: id, title: night.title, person: i % 2 == 0 ? "Sam" : "",
                                      date: "2026-12-0\(6 - i % 5)", stopIds: stopIds)
            db.eveningRank.append(id)
            db.eveningBucket[id] = .loved
        }
        return db
    }

    /// Nights list cards at ranks #1, #2, #3, #12 and #105 (#116: the rank column is as wide as
    /// "#105", so every title starts at the same x, and all three trophies are rose). Cards as
    /// NightsView draws them, scores hidden.
    func testEdgeRankColumn() throws {
        let db = edgeNights([("Tacos and a long walk", [("Los Tacos No. 1", .dinner), ("Dante", .drinks)]),
                             ("Pizza and a movie", [("Joe's Pizza", .dinner)]),
                             ("Late dinner in Chinatown", [("Wo Hop", .dinner)]),
                             ("Rooftop Fridays", [("Westlight", .drinks)]),
                             ("Karaoke on 2nd Ave", [("Sing Sing", .activity), ("Lucien", .dinner)])])
        let ranks = [1, 2, 3, 12, 105]
        let view = VStack(spacing: 10) {
            ForEach(0..<ranks.count, id: \.self) { i in
                if let ev = db.evenings[db.eveningRank[i]] {
                    NightCard(ev: ev, rank: ranks[i], score: nil, db: db, fresh: false,
                              bucket: db.eveningBucket[ev.id], showScore: false)
                }
            }
        }
        try snap("edge-rank-column", fit: true, fitPage(view))
    }

    /// Stops with very long names (#116: a chip never runs past the row; later PRs wrap the name
    /// inside its chip), on a night card and on their own in a chip row.
    func testEdgeLongChips() throws {
        let db = edgeNights([("Birthday crawl", [
            ("The Long Island Bar & Restaurant on Atlantic Avenue", .drinks),
            ("Bemelmans Bar at The Carlyle, A Rosewood Hotel", .drinks),
            ("Joe's Pizza", .dinner),
            ("Brooklyn Bridge Park Pier 6 Uplands and Picnic Peninsula", .activity)])])
        let id = db.eveningRank[0]
        let ev = try XCTUnwrap(db.evenings[id])
        let view = VStack(alignment: .leading, spacing: Theme.spaceLG) {
            NightCard(ev: ev, rank: 3, score: nil, db: db, fresh: false, bucket: .loved, showScore: false)
            Text("CHIP ROW ON ITS OWN").font(Theme.caption).bold().foregroundColor(Theme.textSecondary)
            FlowChips(stopIds: ev.stopIds, db: db)
        }
        try snap("edge-long-chips", fit: true, fitPage(view))
    }

    /// #116 stores night dates as Gregorian yyyy-MM-dd whatever calendar the phone uses (a Thai
    /// phone used to store 2569). The test process can't switch the phone's calendar, so this
    /// page (drawn for review) shows one night's stored string and how the app labels it in a
    /// Gregorian, Buddhist and Japanese locale, from the real LoreCore functions.
    func testEdgeStoredDates() throws {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = .current
        let night = try XCTUnwrap(gregorian.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 21)))
        let stored = storedDayString(night)
        XCTAssertEqual(stored, "2026-12-06")
        XCTAssertEqual(storedDayString(try XCTUnwrap(storedDayDate(stored))), stored)
        let rows: [(String, String)] = [("en_US", "Gregorian"), ("th_TH@calendar=buddhist", "Buddhist (Thai)"),
                                        ("ja_JP@calendar=japanese", "Japanese")]
        let view = VStack(alignment: .leading, spacing: Theme.spaceMD) {
            Text("NIGHT DATES (drawn for review)").font(Theme.caption).bold().foregroundColor(Theme.textSecondary)
            Text("Stored: \(stored)").font(Theme.body).foregroundColor(Theme.text)
            ForEach(rows.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 2) {
                    Text(rows[i].1).font(Theme.caption).foregroundColor(Theme.textSecondary)
                    Text(formatDateLabel(stored, locale: Locale(identifier: rows[i].0)))
                        .font(Theme.body).foregroundColor(Theme.text)
                }
            }
        }
        try snap("edge-stored-dates", fit: true, fitPage(view))
    }

    // MARK: Auth and sign-up errors (#146, #147)

    /// Sign in with the wrong password: Auth's "Invalid login credentials" as #146 words it.
    func testLoginErrorWrongPassword() throws {
        let error = SupabaseAPI.errorMessage(
            path: "/auth/v1/token", status: 400,
            body: Data(#"{"code":400,"error_code":"invalid_credentials","msg":"Invalid login credentials"}"#.utf8))
        XCTAssertEqual(error, "That email and password don't match.")
        try snap("login-error-wrong-password", LoginView(auth: AuthModel(), previewEmail: "maya.f@email.com",
                                                         previewPassword: "hunter22", previewError: error))
    }

    /// Sign up with a five-character password: Auth's weak_password reply as #146 words it.
    func testSignupErrorShortPassword() throws {
        let error = SupabaseAPI.errorMessage(
            path: "/auth/v1/signup", status: 422,
            body: Data(#"{"code":422,"error_code":"weak_password","msg":"Password should be at least 6 characters."}"#.utf8))
        XCTAssertEqual(error, "Use at least 6 characters for your password.")
        try snap("signup-error-short-password", LoginView(auth: AuthModel(), startMode: .signUp,
                                                          previewEmail: "maya.f@email.com", previewUsername: "maya_f",
                                                          previewPassword: "hunt2", previewInviteCode: "SAM12345",
                                                          previewError: error))
    }

    /// The login was made but the invite or profile step failed (#147): nothing is kept on the
    /// phone and Sign up again finishes the account.
    func testSignupErrorUnfinished() throws {
        try snap("signup-error-unfinished", LoginView(auth: AuthModel(), startMode: .signUp,
                                                      previewEmail: "maya.f@email.com", previewUsername: "maya_f",
                                                      previewPassword: "hunter22", previewInviteCode: "SAM12345",
                                                      previewError: signUpUnfinishedMessage))
    }

    // MARK: A blocked profile (#148)

    func testFriendProfileBlocked() throws {
        let model = FriendProfileModel(ref: FriendRef(id: "r1"))
        model.fillBlockedForPreview(username: "riley")
        XCTAssertEqual(model.blockedText, "You blocked @riley.")
        try snap("friend-profile-blocked", NavigationStack { FriendProfileView(model: model) })
    }

    // MARK: Bug bash reshoots with fakes (BB-1 #147, BB-2 #146, BB-4 #148)

    /// Session keys a fake sign-in or sign-up writes. Emptied for the test, then put back.
    private static let sessionKeys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.invite", "sb.blocked"]

    /// Runs `body` with every request answered by `handler` (the `SignUpStub` seam: nothing leaves
    /// the simulator) and the session keys emptied, then puts the keys back. The stub stays up
    /// through `body`, snapshots included, and a moment after, so background work a sign-in
    /// starts (push refresh, error report flush) is answered by it too.
    private func withFakeServer(_ handler: @escaping (SignUpStub.Seen) -> (Int, String),
                                _ body: () async throws -> Void) async throws {
        var saved: [String: Any] = [:]
        for k in Self.sessionKeys {
            saved[k] = UserDefaults.standard.object(forKey: k)
            UserDefaults.standard.removeObject(forKey: k)
        }
        SignUpStub.start(handler)
        func restore() {
            SignUpStub.stop()
            for k in Self.sessionKeys {
                if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
                else { UserDefaults.standard.removeObject(forKey: k) }
            }
        }
        do {
            try await body()
            try await Task.sleep(nanoseconds: 500_000_000)
        } catch {
            restore()
            throw error
        }
        restore()
    }

    /// The email in a request's JSON body, as sent.
    nonisolated private static func sentEmail(_ r: SignUpStub.Seen) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: Data(r.body.utf8)) as? [String: Any] else { return nil }
        return json["email"] as? String
    }

    /// Supabase Auth refuses an address with a trailing space (no API version header shape).
    nonisolated private static let invalidEmailReply =
        (400, #"{"code":400,"error_code":"email_address_invalid","msg":"Unable to validate email address: invalid format"}"#)

    /// BB-1, first try: the connection drops after the login is made (at the invite step). Ben's
    /// bug bash showed "Something went wrong." here; the form now says nothing was saved and to
    /// tap Sign up again. The message is the one `AuthModel.signUp` returned from the fake server.
    func testSignupRetryFirstTryFails() async throws {
        let server = FakeSignUpServer()
        server.redeemReply = (0, "")
        try await withFakeServer({ server.handle($0) }) {
            let auth = AuthModel()
            let first = await auth.signUp(email: "dana@example.com", password: "hunter22", username: "dana",
                                          phone: nil, inviteCode: "MAYA2345")
            XCTAssertEqual(first, signUpUnfinishedMessage)
            XCTAssertTrue(server.loginExists, "the login was made before the drop")
            XCTAssertFalse(auth.isLoggedIn)
            try snap("signup-retry-1-failed", LoginView(auth: auth, startMode: .signUp,
                                                        previewEmail: "dana@example.com", previewUsername: "dana",
                                                        previewPassword: "hunter22", previewInviteCode: "MAYA2345",
                                                        previewError: first))
        }
    }

    /// BB-1, the retry: Sign up again with the same details finishes the half-made account
    /// (signs in to the login, redeems the invite, inserts the profile) and the app opens signed
    /// in. LoreApp then shows RootView, which opens onboarding on a first run; RootView itself
    /// starts server loads, so its onboarding cover is drawn directly here.
    func testSignupRetrySucceeds() async throws {
        let server = FakeSignUpServer()
        server.redeemReply = (0, "")
        try await withFakeServer({ server.handle($0) }) {
            let auth = AuthModel()
            _ = await auth.signUp(email: "dana@example.com", password: "hunter22", username: "dana",
                                  phone: nil, inviteCode: "MAYA2345")
            server.redeemReply = nil
            let second = await auth.signUp(email: "dana@example.com", password: "hunter22", username: "dana",
                                           phone: nil, inviteCode: "MAYA2345")
            XCTAssertNil(second, "the retry finishes the account (Ben saw 'Something went wrong.')")
            XCTAssertTrue(auth.isLoggedIn)
            XCTAssertEqual(auth.currentUsername, "dana")
            XCTAssertEqual(server.profileUsername, "dana")
            try snap("signup-retry-2-next", OnboardingView(isPresented: .constant(true)))
        }
    }

    /// BB-1, relaunch: a session stored by the old bug (a login with no profile) is signed out at
    /// launch (`signOutIfSignUpUnfinished`), and the login screen opens on the sign-up form with
    /// how to finish. Ben's bug bash opened onboarding in a profile-less account instead.
    func testSignupRelaunchUnfinished() async throws {
        let server = FakeSignUpServer()
        server.loginExists = true   // and no profile row
        try await withFakeServer({ server.handle($0) }) {
            UserDefaults.standard.set("old-access", forKey: "sb.access")
            UserDefaults.standard.set("old-refresh", forKey: "sb.refresh")
            UserDefaults.standard.set(FakeSignUpServer.uid, forKey: "sb.uid")
            UserDefaults.standard.set("dana", forKey: "sb.username")
            let auth = AuthModel()
            XCTAssertTrue(auth.isLoggedIn, "the stored session opens signed in until the check runs")
            await auth.signOutIfSignUpUnfinished()
            XCTAssertFalse(auth.isLoggedIn)
            let notice = try XCTUnwrap(auth.signUpNotice)
            XCTAssertEqual(notice, unfinishedSignUpNotice)
            // LoginView takes the notice on appear (and clears it), so each drawing gets its own
            // AuthModel holding the notice the launch check left.
            try snap("signup-relaunch-unfinished", LaunchLogin(notice: notice))
        }
    }

    /// LoginView as LoreApp shows it once signed out, with the AuthModel's sign-up notice set.
    private struct LaunchLogin: View {
        @StateObject private var auth: AuthModel
        init(notice: String) {
            _auth = StateObject(wrappedValue: {
                let auth = AuthModel()
                auth.signUpNotice = notice
                return auth
            }())
        }
        var body: some View { LoginView(auth: auth) }
    }

    /// Emails the fake Auth received, in order (the stub answers off the main thread).
    private final class SentEmails: @unchecked Sendable {
        private let lock = NSLock()
        private var emails: [String] = []
        func add(_ email: String) { lock.withLock { emails.append(email) } }
        var all: [String] { lock.withLock { emails } }
    }

    /// BB-2: "maya.f@email.com " (QuickType's trailing space) logs in. The fake Auth refuses an
    /// untrimmed address as Supabase does; the app sends it trimmed, so there is no error.
    func testLoginEmailTrailingSpace() async throws {
        let typed = "maya.f@email.com "
        let sent = SentEmails()
        try await withFakeServer({ r in
            switch (r.method, r.path) {
            case ("POST", "/auth/v1/token"):
                let email = Self.sentEmail(r) ?? ""
                sent.add(email)
                guard email == "maya.f@email.com" else { return Self.invalidEmailReply }
                return (200, FakeSignUpServer.session)
            case ("GET", "/rest/v1/users"):
                return (200, #"[{"username":"maya_f"}]"#)
            default:
                return (404, #"{"message":"no route"}"#)
            }
        }) {
            let auth = AuthModel()
            let error = await auth.signIn(email: typed, password: "hunter22")
            XCTAssertNil(error)
            XCTAssertEqual(sent.all, ["maya.f@email.com"])
            XCTAssertTrue(auth.isLoggedIn)
            try snap("login-email-trailing-space", LoginView(auth: AuthModel(), previewEmail: typed,
                                                             previewPassword: "hunter22", previewError: error))
        }
    }

    /// BB-2 on the sign-up form: the same address with its trailing space signs up, no error.
    func testSignupEmailTrailingSpace() async throws {
        let typed = "maya.f@email.com "
        let server = FakeSignUpServer()
        let sent = SentEmails()
        try await withFakeServer({ r in
            if r.method == "POST", r.path == "/auth/v1/signup" || r.path == "/auth/v1/token" {
                let email = Self.sentEmail(r) ?? ""
                sent.add(email)
                if email != "maya.f@email.com" { return Self.invalidEmailReply }
            }
            return server.handle(r)
        }) {
            let auth = AuthModel()
            let error = await auth.signUp(email: typed, password: "hunter22", username: "maya_f",
                                          phone: nil, inviteCode: "SAM12345")
            XCTAssertNil(error)
            XCTAssertEqual(sent.all, ["maya.f@email.com"])
            XCTAssertTrue(auth.isLoggedIn)
            try snap("signup-email-trailing-space", LoginView(auth: AuthModel(), startMode: .signUp,
                                                              previewEmail: typed, previewUsername: "maya_f",
                                                              previewPassword: "hunter22",
                                                              previewInviteCode: "SAM12345", previewError: error))
        }
    }

    /// A `public_profiles` stand-in that answers `username=ilike.<pattern>` as Postgres does:
    /// `*` (PostgREST's `%`) and `%` match any run, `_` any one character, `\` escapes the next.
    nonisolated private static func ilikeMatches(_ filter: String, _ username: String) -> Bool {
        guard filter.hasPrefix("ilike.") else { return false }
        var regex = "^"
        var escaped = false
        for ch in filter.dropFirst("ilike.".count) {
            if escaped { regex += NSRegularExpression.escapedPattern(for: String(ch)); escaped = false; continue }
            switch ch {
            case "\\": escaped = true
            case "*", "%": regex += ".*"
            case "_": regex += "."
            default: regex += NSRegularExpression.escapedPattern(for: String(ch))
            }
        }
        regex += "$"
        return username.range(of: regex, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// BB-4: searching "a_" found anyone with an "a" and one more letter (`_` was a wildcard).
    /// Against a fake search of Maya, Jordan and Sam it now finds no one, and Find Friends shows
    /// its no-results state. The results drawn are what `searchUsers("a_")` returned.
    func testFriendSearchUnderscore() async throws {
        let people = [("u1", "maya", "Maya"), ("u2", "jordan", "Jordan"), ("u3", "sam", "Sam")]
        func handle(_ r: SignUpStub.Seen) -> (Int, String) {
            guard r.method == "GET", r.path == "/rest/v1/public_profiles" else { return (404, #"{"message":"no route"}"#) }
            let raw = r.query.split(separator: "&").first { $0.hasPrefix("username=") }
                .map { String($0.dropFirst("username=".count)) } ?? ""
            let filter = raw.removingPercentEncoding ?? raw
            let rows = people.filter { Self.ilikeMatches(filter, $0.1) }
                .map { #"{"id":"\#($0.0)","username":"\#($0.1)","display_name":"\#($0.2)","avatar_url":null}"# }
            return (200, "[" + rows.joined(separator: ",") + "]")
        }
        // The fake is a fair ILIKE: the old unescaped pattern finds all three.
        XCTAssertEqual(people.filter { Self.ilikeMatches("ilike.*a_*", $0.1) }.count, 3)
        try await withFakeServer(handle) {
            UserDefaults.standard.set("access", forKey: "sb.access")
            UserDefaults.standard.set("11111111-1111-4111-8111-111111111111", forKey: "sb.uid")
            let am = try await SupabaseAPI.shared.searchUsers("am")
            XCTAssertEqual(am.map(\.username), ["sam"])
            let results = try await SupabaseAPI.shared.searchUsers("a_")
            XCTAssertEqual(results.map(\.username), [])
            try snap("friend-search-no-match", NavigationStack {
                FindFriendsView(previewQuery: "a_", previewResults: results)
                    .navigationTitle("Find Friends")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Done") {}.foregroundColor(Theme.accent)
                        }
                    }
            })
        }
    }

    func testDeleteAccount() throws {
        let auth = AuthModel()
        auth.currentUsername = "maya_f"
        try snap("delete-account", DeleteAccountView(auth: auth, isPresented: .constant(true)))
    }

    /// The confirm step with the username typed: the other one-value field #149 changed (Done key,
    /// `.disabled(deleting)`), which no shot covered.
    func testDeleteAccountConfirm() throws {
        let auth = AuthModel()
        auth.currentUsername = "maya_f"
        try snap("delete-account-confirm", settle: 1.2,
                 DeleteAccountView(auth: auth, isPresented: .constant(true),
                                   previewConfirming: true, previewTyped: "maya_f"))
    }

    func testFollowRequests() throws {
        let requests = FollowRequests(
            incoming: [FollowRequest(profile: profile("r1", "riley", "Riley"), createdAt: "2026-12-08T22:10:00Z"),
                       FollowRequest(profile: profile("r2", "alexandra_montgomery",
                                                      "Alexandra Montgomery-Whitfield"),
                                     createdAt: "2026-12-07T19:00:00Z")],
            sent: [FollowRequest(profile: profile("r3", "jordan_r", nil), createdAt: "2026-12-05T12:00:00Z")])
        try snap("follow-requests", FollowRequestsView(isPresented: .constant(true), preview: requests))
    }

    /// A private account that has asked to follow you: header, their request, bio, taste tags,
    /// and the locked note where their nights would be.
    func testFriendProfile() throws {
        let json = """
        {"id": "u3", "username": "jordan_r", "display_name": "Jordan Reyes-Castillo", "avatar_url": null,
         "bio": "Natural wine, late dinners, and any karaoke bar that stays open past two.",
         "taste_tags": ["Wine bars", "Karaoke", "Late dinners"], "is_private": true,
         "i_follow": false, "i_requested": false, "requested_me": true}
        """
        let loaded = try JSONDecoder().decode(SBFriendProfile.self, from: Data(json.utf8))
        let model = FriendProfileModel(ref: FriendRef(id: "u3"))
        model.fillForPreview(loaded)
        try snap("friend-profile", NavigationStack { FriendProfileView(model: model) })
    }

    func testFriendLeaderboard() throws {
        let people = [LeaderboardPerson(id: "me", username: "maya_f", displayName: "Maya", isMe: true),
                      LeaderboardPerson(id: "f1", username: "sam", displayName: "Sam"),
                      LeaderboardPerson(id: "f2", username: "alexandra_montgomery",
                                        displayName: "Alexandra Montgomery-Whitfield"),
                      LeaderboardPerson(id: "f3", username: "jordan")]
        let tallies = ["me": LeaderboardTally(nights: 23, scoredNights: 20, scoreSum: 150),
                       "f1": LeaderboardTally(nights: 41, scoredNights: 38, scoreSum: 270),
                       "f2": LeaderboardTally(nights: 148, scoredNights: 140, scoreSum: 1036),
                       "f3": LeaderboardTally(nights: 6, scoredNights: 6, scoreSum: 40)]
        let board = LeaderboardModel()
        board.fillForPreview(people: people, tallies: tallies)
        try snap("friend-leaderboard", FriendLeaderboardView(isPresented: .constant(true), scoresVisible: true,
                                                             nightsToUnlock: 0, board: board))
    }

    /// A night's read-only row of tagged friends. (#154 removed the old stop-tag and
    /// night-tag fields; friends are picked after the reveal in "Who was there?".)
    func testFriendTagging() throws {
        let view = VStack(alignment: .leading, spacing: Theme.spaceLG) {
            TaggedFriendsRow(friends: taggable, caption: "With")
        }
        try snap("friend-tagging", fit: true, fitPage(view))
    }

    func testFriendPicker() throws {
        try snap("friend-picker", FriendPicker(title: "Tag friends", selection: .constant([taggable[0]]),
                                               previewFriends: taggable))
    }

    /// Empty, two photos picked, and full (two of two).
    func testNightPhotos() throws {
        let two = [photo(.systemOrange, .systemPink), photo(.systemTeal, .systemIndigo)]
        let view = VStack(alignment: .leading, spacing: Theme.spaceXL) {
            NightPhotosSection(images: .constant([]), thumbSize: 72)
            NightPhotosSection(images: .constant(two), thumbSize: 72)
            NightPhotosSection(images: .constant(two), maxCount: 2, thumbSize: 72)
        }
        try snap("night-photos", fit: true, fitPage(view))
    }
}

// MARK: - #165: report/block menus, locked scores, invite without a code, private unfollow

/// Shots for #165 (BB-13/14/15/20/21). Ids are UUIDs and a fake session is signed in, so the ⋯
/// menus show (`ReportTarget.isActionable`); every request goes to the fake server, which answers
/// 404. An open ⋯ menu is system UI that can't be drawn from a window, so the shots show the ⋯
/// button; its items are "Report comment"/"Report account" and "Block @name" (red). The unfollow
/// dialog is drawn for real; "unfollow-confirm-items-static" is a stand-in kept as a fallback.
extension ScreenSnapshotTests {

    private static let me165 = "11111111-1111-4111-8111-111111111111"
    private static let riley165 = "22222222-2222-4222-8222-222222222201"
    private static let alexandra165 = "22222222-2222-4222-8222-222222222202"
    private static let jordan165 = "22222222-2222-4222-8222-222222222203"

    /// Signed in as `me165`, with every request answered 404 by the fake server.
    private func signedIn165(_ body: () async throws -> Void) async throws {
        try await withFakeServer({ _ in (404, #"{"message":"no route"}"#) }) {
            UserDefaults.standard.set("access", forKey: "sb.access")
            UserDefaults.standard.set("refresh", forKey: "sb.refresh")
            UserDefaults.standard.set(Self.me165, forKey: "sb.uid")
            UserDefaults.standard.set("maya_f", forKey: "sb.username")
            try await body()
        }
    }

    /// A stand-in for a menu or dialog that can't be drawn: a note saying so, then its items in
    /// the system's order and colours. `role` "destructive" draws red; "cancel" bold.
    private func staticItems(_ title: String?, message: String?,
                             _ items: [(label: String, icon: String?, role: String?)]) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Text("Stand-in: these are the items it shows. An open menu or dialog can't be captured.")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                if title != nil || message != nil {
                    VStack(spacing: 4) {
                        if let title {
                            Text(title).font(.footnote.weight(.semibold)).foregroundColor(.secondary)
                        }
                        if let message {
                            Text(message).font(.footnote).foregroundColor(.secondary)
                        }
                    }
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(Theme.spaceMD).frame(maxWidth: .infinity)
                    Divider()
                }
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    if i > 0 { Divider() }
                    HStack(alignment: .firstTextBaseline, spacing: Theme.spaceSM) {
                        // The label takes the row's width first; the icon sits at the end.
                        Text(item.label)
                            .fontWeight(item.role == "cancel" ? .semibold : .regular)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .layoutPriority(1)
                        if let icon = item.icon { Image(systemName: icon).fixedSize() }
                    }
                    .font(.body)
                    .foregroundColor(item.role == "destructive" ? .red : .primary)
                    .padding(.horizontal, Theme.spaceLG).padding(.vertical, 12)
                }
            }
            .background(Color(uiColor: .secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 13))
        }
    }

    private func comment165(_ n: Int, by userId: String, _ name: String, _ body: String,
                            hoursAgo: Double) -> SBNightComment {
        let when = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-hoursAgo * 3600))
        return SBNightComment(id: String(format: "33333333-3333-4333-8333-%012d", n), nightId: Self.nightId165,
                              userId: userId, body: body, createdAt: when, username: name)
    }

    private static let nightId165 = "44444444-4444-4444-8444-444444444444"

    private func commentsSheet165(nightOwner: String) -> some View {
        let post = FeedPost(id: Self.nightId165, who: "maya_f", initials: "M", when: "2h",
                            title: "Tacos, then the rooftop", person: "", score: 8.1, stops: [],
                            rankContext: "", comments: 3, ownerId: nightOwner)
        let comments = [
            comment165(1, by: Self.riley165, "riley", "The rooftop was packed but worth it.", hoursAgo: 3),
            comment165(2, by: Self.me165, "maya_f", "Next time we go before sunset.", hoursAgo: 2),
            comment165(3, by: Self.alexandra165, "alexandra_montgomery",
                       "Saving this one. Which taco place was it? The one on Fifth or the truck?", hoursAgo: 1),
        ]
        return NightCommentsView(post: .constant(post), isPresented: .constant(true), preview: comments)
    }

    /// BB-13 on your own night: someone else's comment has ⋯ and ✕ (you can delete any comment
    /// on your night); your own has ✕ only.
    func testCommentsOwnNight165() async throws {
        try await signedIn165 {
            try snap("comments-own-night", commentsSheet165(nightOwner: Self.me165))
        }
    }

    /// BB-13 on someone else's night: their comments have ⋯ only; yours has ✕ only.
    func testCommentsTheirNight165() async throws {
        try await signedIn165 {
            try snap("comments-their-night", commentsSheet165(nightOwner: Self.riley165))
        }
    }

    /// BB-14: ⋯ in a profile's toolbar, beside Done, as the profile sheet shows it.
    func testFriendProfileMenu165() async throws {
        let json = """
        {"id": "\(Self.jordan165)", "username": "jordan_r", "display_name": "Jordan Reyes-Castillo",
         "avatar_url": null, "bio": "Natural wine, late dinners, and any karaoke bar that stays open past two.",
         "taste_tags": ["Wine bars", "Karaoke"], "is_private": true,
         "i_follow": true, "i_requested": false, "requested_me": false}
        """
        let loaded = try JSONDecoder().decode(SBFriendProfile.self, from: Data(json.utf8))
        try await signedIn165 {
            let model = FriendProfileModel(ref: FriendRef(id: Self.jordan165))
            model.fillForPreview(loaded)
            XCTAssertNotNil(model.moderationTarget)
            try snap("friend-profile-menu", NavigationStack {
                FriendProfileView(model: model)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Done") {}.foregroundColor(Theme.accent)
                        }
                    }
            })
        }
    }

    /// Your own page from a profile link: no ⋯.
    func testFriendProfileOwnNoMenu165() async throws {
        let json = """
        {"id": "\(Self.me165)", "username": "maya_f", "display_name": "Maya Fernández",
         "avatar_url": null, "bio": "Rooftops and ramen.", "taste_tags": [], "is_private": false,
         "i_follow": false, "i_requested": false, "requested_me": false}
        """
        let loaded = try JSONDecoder().decode(SBFriendProfile.self, from: Data(json.utf8))
        try await signedIn165 {
            let model = FriendProfileModel(ref: FriendRef(id: Self.me165))
            model.fillForPreview(loaded)
            XCTAssertNil(model.moderationTarget)
            try snap("friend-profile-own-no-menu", NavigationStack {
                FriendProfileView(model: model)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Done") {}.foregroundColor(Theme.accent)
                        }
                    }
            })
        }
    }

    /// BB-14: ⋯ after Accept and Decline on incoming rows; a short name side by side, a long
    /// name stacked. Sent rows have no ⋯.
    func testFollowRequestsMenu165() async throws {
        let requests = FollowRequests(
            incoming: [FollowRequest(profile: profile(Self.riley165, "riley", "Riley"),
                                     createdAt: "2026-12-10T22:10:00Z"),
                       FollowRequest(profile: profile(Self.alexandra165, "alexandra_montgomery",
                                                      "Alexandra Montgomery-Whitfield"),
                                     createdAt: "2026-12-09T19:00:00Z")],
            sent: [FollowRequest(profile: profile(Self.jordan165, "jordan_r", nil),
                                 createdAt: "2026-12-07T12:00:00Z")])
        try await signedIn165 {
            try snap("follow-requests-menu", FollowRequestsView(isPresented: .constant(true), preview: requests))
        }
    }

    /// Three ranked nights at two bars: scores locked (10 needed) for nights and for stops.
    private func lockedModel165() -> AppModel {
        var db = emptyDatabase()
        let nights: [(String, String, String, Bucket, String, LoreCore.Category, String)] = [
            ("e1", "Tacos and a long walk", "2026-12-06", .loved, "Bar Pisellino", .drinks, "West Village"),
            ("e2", "Birthday at Bar Lucia", "2026-11-28", .fine, "Bar Lucia", .drinks, "East Village"),
            ("e3", "Late one after work", "2026-11-14", .meh, "Bar Pisellino", .drinks, "West Village"),
        ]
        for (id, title, date, bucket, place, cat, area) in nights {
            let stopId = "s-" + id
            db.evenings[id] = Evening(id: id, title: title, person: "Sam", date: date, stopIds: [stopId])
            db.items[stopId] = Venue(id: stopId, name: place, category: cat, eveningId: id, bucket: bucket,
                                     subtype: "Wine bar", area: area, price: 2)
            db.catRanks[cat, default: []].append(stopId)
            db.eveningRank.append(id)
            db.eveningBucket[id] = bucket
        }
        let model = AppModel()
        model.db = db
        return model
    }

    /// BB-15: Search with scores locked shows Loved it / It was fine / Not great, not numbers.
    func testSearchScoresLocked165() throws {
        let model = lockedModel165()
        XCTAssertFalse(model.nightScoresVisible)
        XCTAssertFalse(model.stopScoresVisible)
        try snap("search-scores-locked", settle: 0.8,
                 SearchView(model: model, isPresented: .constant(true), previewQuery: "bar"))
    }

    /// BB-15: a spot's page with stop scores locked: the visits tile only, band labels on visits.
    func testSpotDetailScoresLocked165() throws {
        let model = lockedModel165()
        let spot = try XCTUnwrap(model.db.items["s-e1"])
        try snap("spot-detail-scores-locked",
                 SpotDetailView(spot: spot, model: model, isPresented: .constant(true)))
    }

    /// BB-20: tapping Invite with no code. The Feed's buttons and line are private to FeedView, so
    /// they're drawn here as FeedView draws them (same views and modifiers), with the line under.
    func testFeedInviteNoCode165() throws {
        let errorLine = Text(inviteCodeMissingMessage)
            .font(Theme.caption).foregroundColor(Theme.accent)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        let following = VStack(spacing: Theme.spaceMD) {
            Button(action: {}) {
                HStack(spacing: Theme.spaceSM) {
                    Image(systemName: "envelope.fill").font(Theme.body)
                    Text("Invite friends to Lore").font(Theme.body).fontWeight(.semibold)
                    Spacer()
                    Image(systemName: "square.and.arrow.up").font(Theme.body)
                }
                .foregroundColor(Theme.onAccent)
                .padding(.horizontal, Theme.spaceLG).padding(.vertical, 14)
                .background(Theme.accent)
                .cornerRadius(Theme.radiusLG)
            }
            errorLine
            HStack {
                Spacer()
                HStack(spacing: 5) {
                    Image(systemName: "person.badge.plus").font(Theme.caption)
                    Text("Find Friends").font(Theme.caption).fontWeight(.semibold)
                }
                .foregroundColor(Theme.accent)
                .padding(.horizontal, Theme.spaceMD).padding(.vertical, 7)
                .background(Theme.accentWash).cornerRadius(Theme.radiusLG)
            }
        }
        try snap("feed-invite-no-code", fit: true, fitPage(following))

        let firstRun = VStack(spacing: Theme.spaceMD) {
            ExampleFeedPostCard()
            PrimaryButton(title: "Invite friends") {}
                .padding(.top, Theme.spaceSM)
            errorLine
        }
        try snap("feed-invite-no-code-first-run", fit: true, fitPage(firstRun))
    }

    private func suggested165() -> [SBProfile] {
        [profile(Self.riley165, "riley", "Riley"),
         profile(Self.alexandra165, "alexandra_montgomery", "Alexandra Montgomery-Whitfield"),
         profile(Self.jordan165, "jordan_r", "Jordan")]
    }

    /// The Suggested row at the top of a plain page (no scroll view: the dialog is meant to cover
    /// the bottom of the screen, which the XL check would read as a bar over scroll content).
    private func suggestedBehindDialog165() -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SuggestedRow(suggested: suggested165(), following: .constant([Self.jordan165]))
            Spacer(minLength: 0)
        }
        .padding(Theme.spaceLG)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.background)
    }

    /// BB-21: the real "Unfollow @name?" dialog over the Suggested row, for a private account.
    func testUnfollowConfirmPrivate165() async throws {
        let prompt = UnfollowPrompt(userId: Self.jordan165, username: "jordan_r", isPrivate: true)
        try await signedIn165 {
            try snap("unfollow-confirm-private", settle: 1.5,
                     suggestedBehindDialog165().unfollowConfirmation(.constant(prompt)) { _ in })
        }
    }

    /// The same when privacy couldn't be checked: it still asks, without claiming they're private.
    func testUnfollowConfirmUnknown165() async throws {
        let prompt = UnfollowPrompt(userId: Self.jordan165, username: "jordan_r", isPrivate: nil)
        try await signedIn165 {
            try snap("unfollow-confirm-unknown", settle: 1.5,
                     suggestedBehindDialog165().unfollowConfirmation(.constant(prompt)) { _ in })
        }
    }

    func testUnfollowConfirmStatic165() throws {
        try snap("unfollow-confirm-items-static", fit: true, fitPage(staticItems(
            "Unfollow @jordan_r?", message: unfollowConfirmMessage(isPrivate: true), [
                ("Unfollow", nil, "destructive"),
                ("Cancel", nil, "cancel"),
            ])))
    }

    /// BB-21: the Suggested row with the failure line, and each pill state, including a pill
    /// that's disabled while privacy is checked.
    func testSuggestedRowStates165() async throws {
        let people = suggested165()
        try await signedIn165 {
            let view = VStack(alignment: .leading, spacing: Theme.spaceLG) {
                SuggestedRow(suggested: people, following: .constant([Self.jordan165]),
                             previewFailure: followFailureMessage(URLError(.notConnectedToInternet)))
                Text("PILL STATES").font(Theme.caption).bold().foregroundColor(Theme.textSecondary)
                // Scrolls sideways like the real row: at accessibility sizes the cards grow with
                // the text, so two of them are wider than the screen.
                // At accessibility sizes the cards are as wide as the screen, so the harness stacks
                // them (as the real row does) instead of drawing two side by side.
                PillStateCards165(cards: [
                    SuggestedCard(user: people[0], state: .none) {},
                    SuggestedCard(user: people[1], state: .requested) {},
                ])
                PillStateCards165(cards: [
                    SuggestedCard(user: people[2], state: .following) {},
                    SuggestedCard(user: people[2], state: .following, busy: true) {},
                ])
                Text("Left: Following. Right: Following while privacy is checked (disabled).")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            try snap("suggested-row-states", fit: true, fitPage(view))
        }
    }
}

/// The two cards of a pill-state row: side by side at standard sizes, one per line at accessibility sizes.
private struct PillStateCards165: View {
    let cards: [SuggestedCard]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if SuggestedRow.stacksVertically(at: typeSize) {
            VStack(spacing: 10) { ForEach(cards.indices, id: \.self) { cards[$0] } }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) { ForEach(cards.indices, id: \.self) { cards[$0] } }
            }
        }
    }
}

// MARK: - #169 (type, contrast, targets) and #170 (Always location ask)

/// Shots for #169 and #170. Requests go to the fake server, which answers 404, with nobody
/// signed in. Accent-coloured text (the new BE3753) shows in every light shot.
extension ScreenSnapshotTests {

    /// Nobody signed in; every request answered 404.
    private func offline169(_ body: () async throws -> Void) async throws {
        try await withFakeServer({ _ in (404, #"{"message":"no route"}"#) }) { try await body() }
    }

    /// Ten ranked nights (scores unlocked); Bar Pisellino visited on three of them.
    private func unlockedModel169() -> AppModel {
        var db = emptyDatabase()
        let titles = ["Tacos and a long walk", "Birthday at Bar Lucia", "Late one after work", "Rooftop and ramen",
                      "Museum, then martinis", "Karaoke until two", "Dumplings with the team", "Jazz on a Tuesday",
                      "Pizza and a movie", "Wine flight in the Village"]
        let buckets: [Bucket] = [.loved, .loved, .fine, .loved, .fine, .meh, .fine, .loved, .meh, .fine]
        let places = ["Bar Pisellino", "Bar Lucia", "Bar Pisellino", "Ippudo", "Bemelmans", "Sing Sing",
                      "Joe's Shanghai", "Smalls", "Joe's Pizza", "Bar Pisellino"]
        for i in 0..<10 {
            let id = "n\(i)", stopId = "st\(i)"
            let cat: LoreCore.Category = places[i].hasPrefix("Bar") || places[i] == "Bemelmans" ? .drinks : .dinner
            db.evenings[id] = Evening(id: id, title: titles[i], person: i % 2 == 0 ? "Sam" : "Maya",
                                      date: String(format: "2026-11-%02d", 28 - i * 2), stopIds: [stopId])
            db.items[stopId] = Venue(id: stopId, name: places[i], category: cat, eveningId: id, bucket: buckets[i],
                                     subtype: cat == .drinks ? "Wine bar" : "Restaurant", area: "West Village", price: 2)
            db.catRanks[cat, default: []].append(stopId)
            db.eveningRank.append(id)
            db.eveningBucket[id] = buckets[i]
        }
        // Two more stops on the first night, one a highlight, for the recap.
        db.items["st0b"] = Venue(id: "st0b", name: "Los Tacos No. 1", category: .dinner, eveningId: "n0",
                                 bucket: .loved, subtype: "Tacos", area: "Chelsea", price: 1, timeMinutes: 19 * 60 + 30)
        db.items["st0c"] = Venue(id: "st0c", name: "The High Line", category: .activity, eveningId: "n0",
                                 bucket: .fine, subtype: "Walk", area: "Chelsea", timeMinutes: 21 * 60)
        db.catRanks[.dinner, default: []].insert("st0b", at: 0)
        db.catRanks[.activity, default: []].append("st0c")
        db.evenings["n0"]?.stopIds = ["st0b", "st0c", "st0"]
        db.highlights = ["st0b"]
        let model = AppModel()
        model.db = db
        return model
    }

    /// #169: a spot with scores unlocked: three tiles, stacked at accessibility sizes.
    func testSpotDetail169() throws {
        let model = unlockedModel169()
        XCTAssertTrue(model.stopScoresVisible)
        let spot = try XCTUnwrap(model.db.items["st0"])
        try snap("spot-detail", SpotDetailView(spot: spot, model: model, isPresented: .constant(true)))
    }

    /// #169: a night's recap with three stops, one a highlight.
    func testNightRecap169() async throws {
        let model = unlockedModel169()
        // The harness gives the recap two photo addresses directly, so the gallery shows its tiles
        // without asking a server. The downloads are refused (no network), so each tile is the
        // plain placeholder, not a spinner.
        NightRecapView.previewPhotoURLs = ["https://photos.invalid/a.jpg", "https://photos.invalid/b.jpg"]
        defer { NightRecapView.previewPhotoURLs = nil }
        try snap("night-recap", settle: 2.5,
                 NightRecapView(eveningId: "n0", model: model, isPresented: .constant(true)))
    }

    private func mapNight169(_ id: String, owner: String?, title: String, score: Double,
                             stops: [(String, String, String?, Bool, Double, Double)]) throws -> SBNight {
        let stopJSON = stops.enumerated().map { (i, s) -> String in
            let subtype = s.2.map { "\"\($0)\"" } ?? "null"
            return """
            {"id": "s\(id)\(i)", "name": "\(s.0)", "category": "\(s.1)", "subtype": \(subtype), "area": "West Village",
             "highlight": \(s.3), "sort_order": \(i), "time_minutes": \(1200 + i * 60), "latitude": \(s.4), "longitude": \(s.5)}
            """
        }.joined(separator: ",")
        let users = owner.map { #"{"username": "\#($0)", "avatar_url": null}"# } ?? "null"
        let json = """
        {"id": "\(id)", "user_id": "u-\(owner ?? "me")", "title": "\(title)", "person": "Sam", "date": "2026-12-06",
         "score": \(score), "created_at": "2026-12-07T10:00:00Z", "stops": [\(stopJSON)], "users": \(users)}
        """
        return try JSONDecoder().decode(SBNight.self, from: Data(json.utf8))
    }

    private func mapPins169() throws -> [PlacePin] {
        let a = try mapNight169("m1", owner: nil, title: "Tacos and a long walk", score: 8.7,
                                stops: [("Bar Pisellino", "Drinks", "Wine bar", true, 40.7336, -74.0027)])
        let b = try mapNight169("m2", owner: nil, title: "Late one after work", score: 6.4,
                                stops: [("Joe's Pizza", "Dinner", "Pizza", false, 40.7306, -73.9890)])
        let c = try mapNight169("m3", owner: nil, title: "Quiet Tuesday", score: 3.9,
                                stops: [("Smalls", "Activity", "Jazz club", false, 40.7212, -73.9968)])
        return [
            PlacePin(id: "p1", name: "Bar Pisellino", category: .drinks,
                     coordinate: .init(latitude: 40.7336, longitude: -74.0027), visits: 3, bestScore: 8.7, bestNight: a),
            PlacePin(id: "p2", name: "Joe's Pizza", category: .dinner,
                     coordinate: .init(latitude: 40.7306, longitude: -73.9890), visits: 1, bestScore: 6.4, bestNight: b),
            // About 1.5 km from the other two, so no two markers overlap at any text size.
            PlacePin(id: "p3", name: "Smalls", category: .activity,
                     coordinate: .init(latitude: 40.7212, longitude: -73.9968), visits: 1, bestScore: 3.9, bestNight: c),
        ]
    }

    /// #169: Places with its header and legend, and the selected pin's callout. Map tiles may not
    /// load on the test simulator; the header, legend and callout are what changed.
    func testPlacesMap169() async throws {
        let pins = try mapPins169()
        try await offline169 {
            // The first map drawn in the run has no tiles yet: the light shot (drawn first) came out
            // a blank grid while dark and XL, drawn after it, had tiles. Draw it once, wait for the
            // tiles to load, and throw that away; the shots then start with the tiles cached.
            tearDown(render(PlacesMapView(model: AppModel(), isPresented: .constant(true),
                                          previewPins: pins, previewSelected: "p1"),
                            variant: variants[0], height: Self.phone.height, fit: false, settle: 12.0))
            try snap("places-map", settle: 8.0,
                     PlacesMapView(model: AppModel(), isPresented: .constant(true),
                                   previewPins: pins, previewSelected: "p1"))
        }
    }

    /// #169: the callouts on their own, one per band colour, so the score text contrast is clear.
    func testPlaceCallouts169() throws {
        let pins = try mapPins169()
        let view = VStack(spacing: Theme.spaceMD) {
            ForEach(pins) { pin in PlaceCallout(pin: pin, showsOwner: false) {} }
        }
        try snap("place-callouts", fit: true, fitPage(view))
    }

    /// #169: a friend's night opened from the map.
    func testFriendNightSheet169() async throws {
        let night = try mapNight169("m4", owner: "riley", title: "Rooftop and ramen", score: 8.2, stops: [
            ("Ippudo", "Dinner", "Ramen", false, 40.73, -73.99),
            ("Westlight", "Drinks", "Cocktail bar with a long name and a view", true, 40.72, -73.95),
            ("Brooklyn Bowl", "Activity", nil, false, 40.72, -73.96),
        ])
        try await offline169 {
            try snap("map-friend-night", ServerNightSheet(night: night))
        }
    }

    /// #169: Edit / new night timeline rows: the star, the ✕ and the time stepper.
    func testTimeline169() throws {
        var stops = [stop("Los Tacos No. 1", .dinner, 19 * 60 + 30, area: "Chelsea", highlight: true),
                     stop("Bar Pisellino", .drinks, 21 * 60, area: "West Village"),
                     stop("Smalls", .activity, 23 * 60 + 15, area: "West Village")]
        stops[1].subtype = "Wine bar"
        try snap("timeline-rows", fit: true, fitPage(TimelineSection(stops: .constant(stops))))
    }

    /// #169: Want to Try rows with their ⋯ (now a 44pt target).
    func testWantToTry169() throws {
        let rows: [(id: String, name: String, note: String?, done: String?)] = [
            ("w1", "Bar Pisellino", "Their negroni", nil), ("w2", "Via Carota", nil, nil),
            ("w3", "Smalls Jazz Club, the late set", nil, nil), ("w4", "Joe's Pizza", nil, "2026-12-01T10:00:00Z")]
        var parts: [String] = []
        for (i, r) in rows.enumerated() {
            let note = r.note.map { "\"\($0)\"" } ?? "null"
            let done = r.done.map { "\"\($0)\"" } ?? "null"
            parts.append("""
            {"id": "\(r.id)", "user_id": "u1", "place_name": "\(r.name)", "place_id": null, "lat": null, "lng": null,
             "note": \(note), "source_night_id": null, "created_at": "2026-12-0\(i + 2)T10:00:00Z", "done_at": \(done)}
            """)
        }
        let json = "[" + parts.joined(separator: ",") + "]"
        let items = try JSONDecoder().decode([SBWantToTry].self, from: Data(json.utf8))
        try snap("want-to-try", settle: 0.8, WantToTryView(isPresented: .constant(true), previewItems: items))
    }

    /// #169: Spots rows with the Save control (its target is 44pt now).
    func testSpotsRows169() async throws {
        let model = unlockedModel169()
        try await offline169 {
            try snap("spots-rows", settle: 0.8, pushed("Spots", SpotsView(model: model)))
        }
    }

    /// #169: a feed card's stop line. The save menu's target grew to 44pt, so the line is about
    /// 44pt tall instead of 22: the one visible layout shift.
    func testFeedCardStopLine169() throws {
        let post = FeedPost(id: "f169", who: "riley", initials: "R", when: "2h", dateLabel: "Dec 6",
                            title: "Rooftop and ramen", person: "Sam", score: 8.2,
                            stops: [FeedStop(name: "Ippudo", category: .dinner, subtype: "Ramen", highlight: false, repeatCount: 1),
                                    FeedStop(name: "Westlight", category: .drinks, subtype: "Cocktail bar", highlight: true, repeatCount: 1),
                                    FeedStop(name: "Brooklyn Bowl", category: .activity, subtype: nil, highlight: false, repeatCount: 2)],
                            rankContext: "", comments: 0)
        try snap("feed-card-stop-line", fit: true, fitPage(FeedPostCard(post: .constant(post), showScore: true)))
    }

    /// #169: the photo retry banner, whose warning line is `Theme.warning` now (light mode).
    func testPhotoRetryBanner169() throws {
        let nightId = "preview-169-retry"
        let uploads = StopPhotoUploads.shared
        uploads.discard(nightId: nightId)
        defer { uploads.discard(nightId: nightId) }
        let jpeg = try XCTUnwrap(photo(.systemOrange, .systemPink).jpegData(compressionQuality: 0.5))
        uploads.stage([StopPhotoGroup(localStopId: "st1", stopName: "Bar Pisellino", sortOrder: 0, jpegs: [jpeg, jpeg])],
                      nightId: nightId)
        let batch = uploads.claim(nightId: nightId)
        XCTAssertEqual(batch.count, 2)
        uploads.fail(batch, reason: "No connection. Your photos are saved on this phone.")
        uploads.release(nightId: nightId)
        try snap("photo-retry-banner", fit: true, fitPage(StopPhotoRetryBanner(nightId: nightId)))
    }

    /// #170: "Let Lore notice your nights out", before iOS's Always prompt.
    func testAlwaysLocationAsk170() throws {
        try snap("always-location-ask", AlwaysLocationAskView(onContinue: {}, onNotNow: {}))
    }
}
