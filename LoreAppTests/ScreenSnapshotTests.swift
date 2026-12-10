import XCTest
import SwiftUI
import UIKit
import UserNotifications
import LoreCore
@testable import LoreApp

/// Screenshots of the new screens, so they can be reviewed without a Mac. Each screen is drawn in
/// a real window (so text fields, pickers and scroll views render) at iPhone 15 size (393 x 852 pt)
/// in light mode, dark mode, and accessibility XL text (light). PNGs go to `Screens/` at the repo
/// root as `<screen>-<light|dark|xl>.png` (CI uploads them as the "Screens" artifact) and are
/// attached to the test result.
///
/// Every screen uses in-memory fixtures; nothing here goes over the network. Screens whose data
/// only comes from the server (Compare, Profile's Get started card, the empty Feed) are drawn from
/// the same subviews the screen uses, filled with fixtures.
///
/// The assertions only check that each screen drew something; reviewing the pictures is the point.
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

    private func snap<V: View>(_ name: String, height: CGFloat = ScreenSnapshotTests.phone.height,
                               settle: TimeInterval = 0.5, _ view: V) throws {
        try FileManager.default.createDirectory(at: Self.outDir, withIntermediateDirectories: true)
        for v in variants {
            let host = UIHostingController(rootView: AnyView(view.environment(\.dynamicTypeSize, v.size)))
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
            window.frame = CGRect(x: 0, y: 0, width: Self.phone.width, height: height)
            window.overrideUserInterfaceStyle = v.style
            window.rootViewController = host
            window.isHidden = false
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(settle))
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            // At accessibility XL text, the reviewed screens must not overlap, spill sideways or cut off.
            // Checked before the window is torn down; the PNG below is still written when it fails.
            let problems = (v.name == "xl" && Self.xlChecked.contains(name)) ? xlProblems(in: window) : []
            if v.name == "xl" { diagnose(name, window) }
            window.isHidden = true
            window.rootViewController = nil
            XCTAssertTrue(problems.isEmpty, "\(name) at XL text: " + problems.prefix(8).joined(separator: "; "))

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


    // MARK: XL layout checks

    override class func setUp() {
        super.setUp()
        if let handle = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW) {
            for symbol in ["_AXSApplicationAccessibilitySetEnabled", "_AXSSetAutomationEnabled"] {
                if let fn = dlsym(handle, symbol) {
                    typealias SetEnabled = @convention(c) (Int32) -> Void
                    unsafeBitCast(fn, to: SetEnabled.self)(1)
                    print("XLDIAG enabled \(symbol)")
                }
            }
        } else {
            print("XLDIAG no libAccessibility")
        }
    }

    private func diagnose(_ name: String, _ window: UIWindow) {
        let elements = xlElements(in: window.rootViewController?.view ?? window)
        print("XLDIAG \(name) elements=\(elements.count) " + elements.prefix(6).map { "\"\($0.label.prefix(24))\"@\($0.frame.integral)" }.joined(separator: " "))
        var classes: [String: Int] = [:]
        var scrolls: [String] = []
        func walk(_ v: UIView) {
            classes[String(describing: type(of: v)), default: 0] += 1
            if let s = v as? UIScrollView {
                scrolls.append("\(s.convert(s.bounds, to: window).integral) cs=\(s.contentSize) inset=\(s.adjustedContentInset) bh=\(s.alwaysBounceHorizontal) bv=\(s.alwaysBounceVertical)")
            }
            v.subviews.forEach(walk)
        }
        walk(window)
        print("XLDIAG \(name) fit=\(String(describing: (window.rootViewController as? UIHostingController<AnyView>)?.sizeThatFits(in: CGSize(width: 393, height: CGFloat.greatestFiniteMagnitude)))) safe=\(window.safeAreaInsets) scrolls=\(scrolls)")
        if name == "reveal" || name == "compare-friends" {
            print("XLDIAG \(name) classes=\(classes)")
        }
    }

    /// Screens Ben's #134 reviews flagged at XL text. At accessibility XL each must have no
    /// overlapping elements, nothing pushed past the screen's side edges, and no label cut off.
    private static let xlChecked: Set<String> = [
        "reveal", "reveal-scores-locked", "reveal-first-night", "weekly-recap", "weekly-recap-card",
        "last-night-reminder", "onboarding", "log-night", "log-night-empty", "rank-triage-night",
        "rank-compare", "who-was-there", "compare-friends", "share-card-2-photos", "share-card-4-photos",
        "share-editor", "nights-empty", "spots-empty", "feed-empty", "profile-get-started",
        "profile-get-started-partway", "profile-badges", "profile-earned-entries", "year-in-review",
        "a11y-controls", "search",
        // Dynamic Type part 2 (#137)
        "settings", "login", "login-signup", "delete-account", "follow-requests", "friend-profile",
        "friend-leaderboard", "friend-tagging", "friend-picker", "night-photos",
    ]

    /// A leaf accessibility element: what it says and where it is, in window coordinates.
    private struct XLElement { let label: String; let frame: CGRect }

    /// Walks the view tree and SwiftUI's accessibility elements, collecting leaf elements that have
    /// a frame on screen. Containers (elements that hold other elements) are walked, not collected.
    private func xlElements(in root: UIView) -> [XLElement] {
        var out: [XLElement] = []
        func visit(_ object: NSObject, depth: Int) {
            guard depth < 40 else { return }
            if let children = object.accessibilityElements as? [NSObject], !children.isEmpty {
                for child in children { visit(child, depth: depth + 1) }
                return
            }
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 {
                for i in 0..<count {
                    if let child = object.accessibilityElement(at: i) as? NSObject { visit(child, depth: depth + 1) }
                }
                return
            }
            if let view = object as? UIView, !view.isAccessibilityElement {
                for sub in view.subviews where !sub.isHidden && sub.alpha > 0.01 { visit(sub, depth: depth + 1) }
                return
            }
            let label = (object.accessibilityLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let frame = object.accessibilityFrame
            if !label.isEmpty, frame.width > 1, frame.height > 1 { out.append(XLElement(label: label, frame: frame)) }
        }
        visit(root, depth: 0)
        return out
    }

    /// Problems at XL text: partial overlaps between elements, elements past the left or right edge,
    /// and UILabels whose text needs more room than they have. Elements that sit fully inside
    /// another (a label inside its card) are fine. Vertical overflow is fine: screens scroll.
    /// SwiftUI draws most Text itself, so a clipped SwiftUI Text shows up here only as an overlap
    /// or an off-screen frame, not as a "cut off" label.
    private func xlProblems(in window: UIWindow) -> [String] {
        var problems: [String] = []
        let bounds = window.bounds
        let elements = xlElements(in: window.rootViewController?.view ?? window)
            .filter { $0.frame.maxY > 0 && $0.frame.minY < bounds.height }
        for e in elements where e.frame.minX < -1 || e.frame.maxX > bounds.width + 1 {
            problems.append("off the side of the screen: \"\(e.label.prefix(40))\" \(e.frame.integral)")
        }
        for (i, a) in elements.enumerated() {
            for b in elements[(i + 1)...] {
                let overlap = a.frame.intersection(b.frame)
                guard !overlap.isNull, overlap.width > 2, overlap.height > 2 else { continue }
                // One inside the other (within a point) is a container and its content.
                if a.frame.insetBy(dx: -1, dy: -1).contains(b.frame) { continue }
                if b.frame.insetBy(dx: -1, dy: -1).contains(a.frame) { continue }
                problems.append("overlap: \"\(a.label.prefix(30))\" \(a.frame.integral) and \"\(b.label.prefix(30))\" \(b.frame.integral)")
            }
        }
        func scanLabels(_ view: UIView) {
            if let label = view as? UILabel, let text = label.text, !text.isEmpty, label.bounds.width > 1,
               label.numberOfLines == 0 {
                let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
                if needed.height > label.bounds.height + 1 {
                    problems.append("label cut off: \"\(text.prefix(40))\"")
                }
            }
            view.subviews.forEach(scanLabels)
        }
        scanLabels(window)
        return problems
    }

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

    func testRankTriageNight() throws {
        let view = VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: "How did it stack up?", sub: "Now the night as a whole")
            TriageCardView(name: "Tacos and a long walk", isEvening: true, person: "Sam",
                           hint: "You've ranked the stops — but a night is more than its parts.",
                           seed: .loved, onPick: { _ in })
        }
        try snap("rank-triage-night", flowPage(view))
    }

    func testRankCompare() throws {
        let new = CardData(title: "Tacos and a long walk", sub: "Dec 6 · with Sam", isNight: true,
                           stops: [("Los Tacos No. 1", .dinner, false), ("Dante", .drinks, true)])
        let old = CardData(title: "Rooftop Fridays", sub: "Nov 21", isNight: true,
                           stops: [("Westlight", .drinks, false)])
        let view = VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: "How did it stack up?", sub: "Now the night as a whole")
            CompareCardView(newCard: new, oppCard: old, canUndo: true, onChoose: { _ in })
        }
        try snap("rank-compare", flowPage(view))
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
        let view = VStack { WeeklyRecapBanner(recap: recap, onOpen: {}, onDismiss: {}) }
            .padding(Theme.spaceLG)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.background)
        try snap("weekly-recap-card", view)
    }

    // MARK: Compare with friends (#109)

    /// CompareView loads its rows from the server, so this is its header and cards (the same
    /// subviews it shows once loaded): you, a friend who ranked it, and one who hasn't yet.
    func testCompareWithFriends() throws {
        let sides = [CompareSide(name: "noah", position: 1, bucket: .loved, isMe: true),
                     CompareSide(name: "Sam", position: 4, bucket: .fine, isMe: false),
                     CompareSide(name: "Priya", position: nil, bucket: nil, isMe: false)]
        let view = VStack(spacing: Theme.spaceSM) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    StepHeader(title: "Tacos and a long walk", sub: "Dec 6 · you and Sam and Priya were there",
                               onClose: {})
                    CompareCards(sides: sides)
                }
            }
            PrimaryButton(title: "Share the comparison") {}
        }
        try snap("compare-friends", flowPage(view))
    }

    // MARK: Share card, one automatic layout (#121)

    private var shareData: ShareCardData {
        ShareCardData(title: "Tacos and a long walk", person: "Sam", score: 9.4, dateLabel: "Dec 6",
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
        // The page scrolls in the app; a tall render shows the example card and Invite friends,
        // which sit below the fold of a single phone-height shot at XL text.
        try snap("feed-empty-tall", height: 2400, scrollPage(view))
    }

    // MARK: Profile: Get started (#125) and badges (#131)

    /// The card waits for server counts in the app, so it's drawn here with fixture counts,
    /// above the empty stat tiles a new account sees.
    private func getStarted(nights: Int, ranked: Int, following: Int) -> some View {
        let profile = ProfileView(model: AppModel(), auth: AuthModel())
        let steps = getStartedSteps(nights: nights, rankedNights: ranked, following: following,
                                    unlockAt: RankingConfig.standard.minRankedBeforeScores)
        let page = scrollPage(VStack(alignment: .leading, spacing: 0) {
            profile.getStartedCard(steps)
            profile.emptyStatTiles
        })
        return NavigationStack { page }
    }

    func testProfileGetStartedNew() throws {
        try snap("profile-get-started", getStarted(nights: 0, ranked: 0, following: 0))
    }

    func testProfileGetStartedPartway() throws {
        try snap("profile-get-started-partway", getStarted(nights: 1, ranked: 1, following: 2))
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
        try snap("profile-badges", scrollPage(view))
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
        try snap("a11y-controls", flowPage(Page()))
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
        let view = scrollPage(VStack(alignment: .leading, spacing: 0) {
            profile.emptyStatTiles
            profile.yearCard([])
            profile.leaderboardCard
        })
        try snap("profile-earned-entries", NavigationStack { view })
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
        try snap("last-night-reminder", scrollPage(view))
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

    func testLogin() throws {
        try snap("login", LoginView(auth: AuthModel()))
        try snap("login-signup", LoginView(auth: AuthModel(), startMode: .signUp))
    }

    func testDeleteAccount() throws {
        let auth = AuthModel()
        auth.currentUsername = "maya_f"
        try snap("delete-account", DeleteAccountView(auth: auth, isPresented: .constant(true)))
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

    /// The tag controls: the night's tagged chips with Tag more, a night's read-only row,
    /// and a stop's control with and without a friend.
    func testFriendTagging() throws {
        let view = VStack(alignment: .leading, spacing: Theme.spaceLG) {
            FieldLabel(label: "Tagged on the night")
            NightTagsField(tagged: .constant(Array(taggable.prefix(3))))
            NightTagsField(tagged: .constant([]))
            TaggedFriendsRow(friends: taggable, caption: "With")
            StopTagControl(tagged: .constant(taggable[2]), onPick: {})
            StopTagControl(tagged: .constant(nil), onPick: {})
        }
        try snap("friend-tagging", scrollPage(view))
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
        try snap("night-photos", scrollPage(view))
    }
}
