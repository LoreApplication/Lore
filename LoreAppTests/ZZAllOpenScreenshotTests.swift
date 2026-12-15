import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// [DO NOT MERGE] Screenshots of every open Noah-side UI PR, for Ben's review: #179 (date pill),
/// #183 and #200 (Who was there), #184 (white light mode), #185 (share card), #187 (wordmark) and
/// #191 (profile). Each screen is drawn in a real window at iPhone size in light, dark and
/// accessibility XL text (a taller window), the same way as #199. PNGs go to `Screens/` at the
/// repo root as `<screen>-<light|dark|xl>.png`; CI uploads them and publishes them to
/// `preview-screens/<run_id>`. Fake data only, nothing over the network.
///
/// Named `ZZ…` so it runs after every other test class: the harness screens write a few
/// screenshot-only defaults (no first-run intro) and the shared profile snapshot.
@MainActor
final class ZZAllOpenScreenshotTests: XCTestCase {
    private static let outDir: URL = {
        var url = URL(fileURLWithPath: #filePath)
        url.deleteLastPathComponent()
        url.deleteLastPathComponent()
        return url.appendingPathComponent("Screens", isDirectory: true)
    }()

    private let variants: [(style: UIUserInterfaceStyle, size: DynamicTypeSize, label: String, height: CGFloat)] = [
        (.light, .large, "light", 852), (.dark, .large, "dark", 852), (.light, .accessibility3, "xl", 2400),
    ]
    /// Dark at XL too, for the "Who was there?" screens (#200 audit, Dec 13).
    private var withDarkXL: [(style: UIUserInterfaceStyle, size: DynamicTypeSize, label: String, height: CGFloat)] {
        variants + [(.dark, .accessibility3, "xl-dark", 2400)]
    }

    func testAllOpenScreens() throws {
        try FileManager.default.createDirectory(at: Self.outDir, withIntermediateDirectories: true)
        defer { ScreenshotHarness.screen = nil }

        // #187 header wordmark, #184 Feed: the real tabs on the feed, after New night out closes.
        try harness("log-empty-close", settle: 5.0)

        // #183 and #200: Who was there.
        for name in ["who", "who-search", "who-add", "who-selected", "who-contacts", "who-invite-batch"] {
            try harness(name, settle: 1.0, variants: withDarkXL)
        }

        // #244: name-only people (one Theo, linked once, asked when he joins).
        for name in ["name-only-search", "name-only-first", "name-only-link", "name-only-linked",
                     "name-only-ask", "name-only-ask-sheet", "name-only-joined"] {
            try harness(name, settle: name == "name-only-ask-sheet" ? 4.0 : 1.0, variants: withDarkXL)
        }

        // #191: the profile redesign (the dark variant covers `profile-own-top-dark`).
        for name in ProfileShots.screens where !name.hasSuffix("-dark") {
            try harness(name, settle: name.contains("friend") || name.contains("scrolled") ? 2.5 : 1.5)
        }

        // #185: the share card (0, 1, 2 and 4 photos; locked score, long title, many stops) and
        // the editor with the reveal's photos on the phone (#180).
        for count in [0, 1, 2, 4] {
            let (keys, images) = photos(count)
            let data = cardData(keys: keys, images: images)
            try snap("share-card-\(count)-photos", settle: 0.8) { self.card(data, keys: keys, images: images) }
        }
        do {
            let (keys, images) = photos(4, cool: true)
            let data = cardData(keys: keys, images: images, locked: true, long: true)
            try snap("share-card-4-cool-locked-long", settle: 0.8) { self.card(data, keys: keys, images: images) }
            let empty = cardData(keys: [], images: [:], locked: true, long: true)
            try snap("share-card-0-locked-long", settle: 0.8) { self.card(empty, keys: [], images: [:]) }
        }
        do {
            let editorData = RevealStepView.shareData(for: revealResult(photos: 3))
            try snap("share-editor", settle: 2.5) {
                ShareCardEditor(nightId: nil, data: editorData, isPresented: .constant(true))
            }
        }

        // #179: the date row on the logging screen, and the calendar it opens.
        try snap("log-date-row", settle: 0.8) { self.logNight() }
        try snap("log-date-picker", settle: 2.0) {
            self.logNight()
                .sheet(isPresented: .constant(true)) { NightDateSheet(date: .constant("2026-12-06")) }
        }

        // #213: ranking inside logging, capped and fun (mockups/rank-fun R3).
        try rankFunShots()

        // #246: 18+ at sign up. Apple's own age range sheet is system UI and can't be drawn here.
        try ageGateShots()

        // #241 (Ben's Dec 14 picks): the profile's stats with streaks and "Top 5% in NYC", the
        // friend leaderboard, the weekly recap with no streak, and Year in review's new tile.
        try guardrailShots()

        // #184: Nights, Settings and the reveal.
        try snap("nights", settle: 1.0) { self.nights() }
        try snap("settings", settle: 1.0) { self.settings() }
        try snap("reveal", settle: 1.0) {
            RevealStepView(result: self.revealResult(photos: 2), onDone: {})
                .padding(18)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(Theme.background)
        }
    }

    // MARK: Drawing

    /// A `ScreenshotHarness` screen, as `-LoreShotScreen <name>` opens it.
    private func harness(_ name: String, settle: TimeInterval,
                         variants: [(style: UIUserInterfaceStyle, size: DynamicTypeSize, label: String, height: CGFloat)]? = nil) throws {
        try snap(name, settle: settle, variants: variants, before: {
            // The made-up feed only shows while the harness says this screen is on.
            ScreenshotHarness.screen = name == "log-empty-close" ? name : nil
        }) {
            ScreenshotHarness(screen: name, auth: AuthModel())
        }
        ScreenshotHarness.screen = nil
    }

    private func snap<V: View>(_ name: String, settle: TimeInterval,
                               variants: [(style: UIUserInterfaceStyle, size: DynamicTypeSize, label: String, height: CGFloat)]? = nil,
                               before: () -> Void = {}, _ make: () -> V) throws {
        for v in variants ?? self.variants {
            before()
            let view = make()
                .environment(\.dynamicTypeSize, v.size)
                .environment(\.colorScheme, v.style == .dark ? .dark : .light)
            let host = UIHostingController(rootView: AnyView(view))
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
            window.frame = CGRect(x: 0, y: 0, width: 393, height: v.height)
            window.overrideUserInterfaceStyle = v.style
            // Sheets don't inherit the SwiftUI environment above, so set XL text on the window's
            // traits too (AX3 is accessibilityExtraLarge): presented screens then draw at XL.
            if v.size.isAccessibilitySize {
                window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
            }
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(settle))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            host.dismiss(animated: false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            window.isHidden = true
            window.rootViewController = nil
            let file = "\(name)-\(v.label).png"
            let png = try XCTUnwrap(image.pngData(), file)
            try png.write(to: Self.outDir.appendingPathComponent(file))
            let attachment = XCTAttachment(image: image)
            attachment.name = file
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    // MARK: Fixtures (made up)

    /// The profile redesign's made-up nights (#191's Riley) in the Nights list.
    private func nights() -> some View {
        let model = AppModel()
        model.db = ProfileShots.rileyDatabase
        return NavigationStack {
            ScrollView { NightsView(model: model, showsWeekRecap: false) }
                .background(Theme.background)
                .navigationTitle("Nights")
        }
    }

    /// Settings, signed out but with a username, so nothing is fetched.
    private func settings() -> some View {
        let auth = AuthModel()
        auth.currentUsername = "maya_f"
        return SettingsView(model: AppModel(), auth: auth, profile: ProfileModel(), privacy: AccountPrivacyModel(),
                            isPresented: .constant(true))
    }

    private func logNight() -> some View {
        var flow = FlowState()
        flow.date = "2026-12-06"
        flow.title = "Tacos and a long walk"
        flow.stops = [StopDraft(tmpId: "shot-1", name: "Los Tacos No. 1", category: .dinner, area: "Chelsea",
                                timeMinutes: 19 * 60 + 40),
                      StopDraft(tmpId: "shot-2", name: "Dante", category: .drinks, highlight: true,
                                area: "West Village", timeMinutes: 22 * 60 + 30)]
        return LogNightView(flow: .constant(flow), auth: AuthModel(), onClose: {})
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.background)
    }

    private func card(_ data: ShareCardData, keys: [String], images: [String: UIImage]) -> some View {
        let backdrop = keys.first.flatMap { images[$0] }.flatMap { NightBackdrop.make(from: $0) }
        return ZStack {
            Theme.background.ignoresSafeArea()
            ShareCardView(data: data, images: images, picked: keys, backdrop: backdrop)
        }
    }

    private func cardData(keys: [String], images: [String: UIImage], locked: Bool = false,
                          long: Bool = false) -> ShareCardData {
        var venues: [(name: String, category: LoreCore.Category, timeMinutes: Int?)] = [
            (name: "Los Tacos No. 1", category: .dinner, timeMinutes: 19 * 60 + 40),
            (name: "High Line", category: .activity, timeMinutes: 21 * 60 + 15),
            (name: "Dante", category: .drinks, timeMinutes: 22 * 60 + 30),
            (name: "Lucien", category: .dinner, timeMinutes: nil),
        ]
        if long {
            venues += [(name: "Smalls Jazz Club", category: .activity, timeMinutes: 23 * 60 + 45),
                       (name: "Joe's Pizza", category: .dinner, timeMinutes: 1 * 60 + 10),
                       (name: "Bar Pisellino", category: .drinks, timeMinutes: 2 * 60)]
        }
        var stops: [String: Int] = [:]
        for (i, key) in keys.enumerated() where i < venues.count { stops[key] = i }
        return ShareCardData(
            title: long ? "The night we tried every bar on Bleecker Street and still ended up at the diner"
                        : "Tacos and a long walk",
            person: "Sam", score: locked ? nil : 9.4,
            dateLabel: formatShareCardDate("2026-12-06"),
            venues: venues, photoURLs: keys, photoStops: stops,
            bandLabel: locked ? "Loved it" : nil, localImages: images, nightDate: "2026-12-06")
    }

    private func revealResult(photos count: Int) -> RevealResult {
        var result = RevealResult(
            nightScore: 9.4, position: 1, total: 12, aggregate: 8.8,
            stops: [RevealStopInfo(name: "Los Tacos No. 1", category: .dinner, subtype: nil, score: 9.1,
                                   highlight: false, bucket: .loved, timeMinutes: 19 * 60 + 40),
                    RevealStopInfo(name: "High Line", category: .activity, subtype: nil, score: 8.4,
                                   highlight: false, bucket: .loved, timeMinutes: 21 * 60 + 15),
                    RevealStopInfo(name: "Dante", category: .drinks, subtype: nil, score: 9.6,
                                   highlight: true, bucket: .loved, timeMinutes: 22 * 60 + 30)],
            person: "Sam", title: "Tacos and a long walk", bucket: .loved,
            showNightScore: true, showStopScores: true,
            climb: RevealClimb(title: "Rooftop Fridays", wasPosition: 1, nowPosition: 2),
            date: "2026-12-06", nightId: "n", rankedNights: 12)
        let (keys, images) = photos(count)
        result.photos = keys.enumerated().compactMap { i, key in
            images[key].map { RevealPhoto(image: $0, stop: i % 3) }
        }
        return result
    }

    /// Stand-in photos: a two-tone gradient with a light "lamp" and a dark block, so the blurred
    /// background has something to work with. Warm by default, cool on request.
    private func photos(_ count: Int, cool: Bool = false) -> ([String], [String: UIImage]) {
        let warm: [(UIColor, UIColor)] = [(.systemOrange, .systemPink), (.systemYellow, .systemRed),
                                          (.systemPink, .systemPurple), (.systemRed, .systemBrown)]
        let cold: [(UIColor, UIColor)] = [(.systemTeal, .systemIndigo), (.systemBlue, .systemGreen),
                                          (.systemCyan, .systemBlue), (.systemMint, .systemIndigo)]
        let palette = cool ? cold : warm
        var keys: [String] = []
        var images: [String: UIImage] = [:]
        for i in 0..<count {
            let key = "local:shot-\(cool ? "cool" : "warm")-\(i)"
            keys.append(key)
            images[key] = photo(palette[i % palette.count].0, palette[i % palette.count].1)
        }
        return (keys, images)
    }

    private func photo(_ top: UIColor, _ bottom: UIColor) -> UIImage {
        let size = CGSize(width: 600, height: 800)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let colors = [top.cgColor, bottom.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height),
                                                 options: [])
            }
            UIColor.white.withAlphaComponent(0.85).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 380, y: 90, width: 120, height: 120))
            UIColor.black.withAlphaComponent(0.45).setFill()
            ctx.cgContext.fill(CGRect(x: 60, y: 520, width: 260, height: 220))
        }
    }

    // MARK: #213 rank-fun R3

    /// The R3 flow for a 3-stop night (Lucien, Dante, Insa), each screen as the session reaches
    /// it, then the cap-hit estimate and the static New #1 for Reduce Motion.
    /// #246: the sign-up form (where Apple's sheet opens on Sign up), Lore's card after a first
    /// decline, the "Are you 18 or older?" fallback, and the under-18 line.
    private func ageGateShots() throws {
        func signUp(notice: String? = nil) -> AuthModel {
            let auth = AuthModel()
            auth.pendingInviteCode = "NIGHTOWL"
            auth.signUpNotice = notice
            return auth
        }
        try snap("age-signup", settle: 1.0) { LoginView(auth: signUp()) }
        try snap("age-declined-ask-again", settle: 1.0) {
            LoginView(auth: signUp()).overlay { AgeGateDialogView(dialog: .askAgain, onChoose: { _ in }) }
        }
        try snap("age-fallback-confirm", settle: 1.0) {
            LoginView(auth: signUp()).overlay { AgeGateDialogView(dialog: .confirm, onChoose: { _ in }) }
        }
        try snap("age-under-18", settle: 1.0) { LoginView(auth: signUp(notice: AgeGate.under18Message)) }
    }

    // MARK: #241

    private func guardrailShots() throws {
        // Main's profile stats as #241 draws them (this branch's ProfileView is #191's): six tiles
        // with the two streak tiles, the city rank row (fake bucket: Top 5%), and the
        // leaderboard entry.
        try snap("guardrail-profile-rank", settle: 0.8) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    StatRow {
                        StatCard(icon: "heart", label: "Nights logged", value: "24")
                        StatCard(icon: "mappin", label: "Spots ranked", value: "61")
                    }
                    StatRow {
                        StatCard(icon: "chart.line.uptrend.xyaxis", label: "Avg night", value: "7.8", accent: true)
                        StatCard(icon: "trophy", label: "Top night", value: "9.4", sub: "Rooftop and ramen")
                    }
                    StatRow {
                        StatCard(icon: "flame", label: "Weeks in a row", value: "5")
                        StatCard(icon: "flame", label: "Longest weekly streak", value: "8")
                    }
                    CityRankRow(bucket: .top5)
                    HStack(spacing: Theme.spaceSM) {
                        Image(systemName: "trophy").foregroundColor(Theme.accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Friend leaderboard")
                                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                            Text("See who's logged the most nights")
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                    }
                    .padding(Theme.spaceMD)
                    .background(Theme.surface)
                    .cornerRadius(Theme.radiusMD)
                    .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.border, lineWidth: 1))
                    .padding(.top, 4)
                }
                .padding(.horizontal, 16).padding(.top, 60)
            }
            .background(Theme.background)
        }

        try snap("guardrail-leaderboard", settle: 1.0) {
            FriendLeaderboardView(isPresented: .constant(true), scoresVisible: true, nightsToUnlock: 0,
                                  board: self.previewBoard())
        }

        let recap = WeeklyRecap(weekStart: "2026-11-30", weekEnd: "2026-12-06", nights: 3, stops: 7,
                                best: RecapBest(title: "Rooftop and ramen", position: 1, total: 12),
                                newSpots: ["Dante", "Lucien"], people: ["Sam", "Maya", "Jordan", "Mo"])
        try snap("guardrail-weekly-recap", settle: 0.8) {
            WeeklyRecapView(recap: recap, streak: 3, isPresented: .constant(true))
        }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let review = YearReview(year: 2026, nights: self.yearNights(cal), now: Date(), calendar: cal)
        try snap("guardrail-year-in-review", settle: 0.8) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    YearReviewContent(review: review, calendar: cal, showScores: true)
                }
                .padding(18).padding(.top, 40)
            }
            .background(Theme.background)
        }
    }

    private func previewBoard() -> LeaderboardModel {
        let people = [LeaderboardPerson(id: "me", username: "riley", displayName: "Riley", isMe: true),
                      LeaderboardPerson(id: "f1", username: "sam", displayName: "Sam"),
                      LeaderboardPerson(id: "f2", username: "maya_f", displayName: "Maya"),
                      LeaderboardPerson(id: "f3", username: "jordan")]
        let tallies = ["me": LeaderboardTally(nights: 24, scoredNights: 20, scoreSum: 156),
                       "f1": LeaderboardTally(nights: 41, scoredNights: 38, scoreSum: 270),
                       "f2": LeaderboardTally(nights: 17, scoredNights: 15, scoreSum: 108),
                       "f3": LeaderboardTally(nights: 6, scoredNights: 6, scoreSum: 40)]
        let board = LeaderboardModel()
        board.fillForPreview(people: people, tallies: tallies)
        return board
    }

    /// 24 nights across 2026, two or three a month, for Year in review.
    private func yearNights(_ cal: Calendar) -> [StatNight] {
        (0..<24).map { i in
            let month = i % 12 + 1
            let day = i < 12 ? 6 : 20
            let date = String(format: "2026-%02d-%02d", month, day)
            let stop = StatStop(name: i % 2 == 0 ? "Dante" : "Lucien", category: .dinner, subtype: nil,
                                area: "West Village", highlight: i % 3 == 0, score: nil)
            return StatNight(id: "y\(i)", nightId: "y\(i)", title: "Night \(i + 1)", person: "",
                             date: date, day: cal.date(from: DateComponents(year: 2026, month: month, day: day)),
                             score: 6 + Double(i % 4), stops: [stop])
        }
    }

    private func rankFunShots() throws {
        let page: (AnyView) -> AnyView = { view in
            AnyView(view.padding(18)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(Theme.background))
        }
        func flowShot(_ name: String, after steps: Int) throws {
            try snap(name, settle: 0.8) { () -> AnyView in
                let s = self.rankSession(steps: steps)
                s.climbs = []
                return page(AnyView(RankFunFlowView(session: s, onClose: {}, loadsPhotos: false)))
            }
        }
        func climbShot(_ name: String, after steps: Int, stop: Int, reduceMotion: Bool? = nil) throws {
            try snap(name, settle: 0.8) { () -> AnyView in
                let s = self.rankSession(steps: steps)
                let climb = s.climbs.last!
                return page(AnyView(VStack(alignment: .leading, spacing: 0) {
                    RankProgressHeader(label: "Stop \(stop) of 3", fraction: Double(stop) / 3, onClose: {})
                    RankClimbView(climb: climb, images: s.stopImages, urls: [:], onDone: {},
                                  autoAdvance: false, reduceMotionOverride: reduceMotion)
                }))
            }
        }
        try flowShot("rank-gut", after: 0)
        try flowShot("rank-gut-drawn", after: 2)
        try flowShot("rank-showdown", after: 3)
        try snap("rank-showdown-won", settle: 0.8) { () -> AnyView in
            let s = self.rankSession(steps: 3)
            let dante = s.work.items[self.stopId(s, "Dante")]!
            let insa = s.work.items[self.stopId(s, "Insa")]!
            return page(AnyView(VStack(alignment: .leading, spacing: 0) {
                RankProgressHeader(label: "Tonight's spots", fraction: 1, onClose: {})
                RankShowdownView(left: dante, right: insa, bucket: .loved, images: s.stopImages, canUndo: true,
                                 onPick: { _ in }, onSkip: {}, onTooTough: {}, onUndo: {},
                                 initialWinnerIsRight: true)
            }))
        }
        try flowShot("rank-compare", after: 7)
        try climbShot("rank-climb", after: 8, stop: 2)
        try climbShot("rank-climb-new1", after: 9, stop: 3)
        try climbShot("rank-new1-reduce-motion", after: 9, stop: 3, reduceMotion: true)
        try flowShot("rank-night", after: 9)
        try snap("rank-saved", settle: 1.0) { () -> AnyView in
            let s = self.rankSession(steps: 12)
            var result = s.result!
            result.spotImages = s.stopImages
            return page(AnyView(RevealStepView(result: result, onDone: {})))
        }
        // The first log: no history, so only tonight's showdown, then "Your first #1!".
        for (name, still) in [("rank-first-log", false), ("rank-first-log-reduce-motion", true)] {
            try snap(name, settle: 1.0) { () -> AnyView in
                let s = self.rankSession(steps: 4, empty: true)
                var result = s.result!
                result.spotImages = s.stopImages
                return page(AnyView(RevealStepView(result: result, onDone: {},
                                                   reduceMotionOverride: still ? true : nil)))
            }
        }
        try snap("rank-cap-estimate", settle: 0.8) { () -> AnyView in
            let s = self.capSession()
            let climb = s.climbs.last!
            return page(AnyView(VStack(alignment: .leading, spacing: 0) {
                RankProgressHeader(label: "Stop 1 of 1", fraction: 1, onClose: {})
                RankClimbView(climb: climb, images: s.stopImages, urls: [:], onDone: {}, autoAdvance: false)
            }))
        }
    }

    private func stopId(_ s: RankSession, _ name: String) -> String {
        (s.work.evenings[s.eveningId]?.stopIds ?? []).first { s.work.items[$0]?.name == name } ?? ""
    }

    /// The README's night (named "Jazz at midnight, pizza at 3" here): Lucien (Good), Dante and Insa (Loved it). Insa takes the showdown,
    /// Lucien lands under Joe's Pizza, Dante lands #2, Insa is the new #1, and the night lands
    /// #2 after 2 face-offs: 11 taps.
    private func rankSession(steps: Int, empty: Bool = false) -> RankSession {
        if empty {
            // The first log: the same night with no history. Gut takes, then the showdown.
            let s = RankSession(flow: rankFlow(), db: emptyDatabase())
            s.beginSearch(.fine); s.beginSearch(.loved); s.beginSearch(.loved)
            if steps > 3 { s.answerCompare(newIsBetter: true) }
            return s
        }
        var db = emptyDatabase()
        let night0 = "shot-n0"
        func add(_ id: String, _ name: String, _ cat: LoreCore.Category, _ bucket: Bucket, area: String) {
            db.items[id] = Venue(id: id, name: name, category: cat, eveningId: night0, bucket: bucket, area: area)
            db.catRanks[cat, default: []].append(id)
        }
        add("shot-pisellino", "Bar Pisellino", .drinks, .loved, area: "West Village")
        add("shot-attaboy", "Attaboy", .drinks, .loved, area: "Lower East Side")
        add("shot-smalls", "Smalls Jazz Club", .drinks, .loved, area: "West Village")
        add("shot-oldtown", "Old Town Bar", .drinks, .fine, area: "Flatiron")
        add("shot-hagi", "Sake Bar Hagi", .drinks, .meh, area: "Midtown")
        add("shot-lostacos", "Los Tacos No. 1", .dinner, .loved, area: "Chelsea")
        add("shot-carota", "Via Carota", .dinner, .loved, area: "West Village")
        add("shot-joes", "Joe's Pizza", .dinner, .fine, area: "Greenwich Village")
        add("shot-highline", "High Line Cafe", .dinner, .fine, area: "Chelsea")
        add("shot-nomwah", "Nom Wah", .dinner, .meh, area: "Chinatown")
        let nights: [(String, String, Bucket)] = [
            ("Rooftop till sunrise", "2026-12-06", .loved), ("Oysters, then a secret disco", "2026-11-27", .loved),
            ("Karaoke for Kemi", "2026-12-01", .fine), ("Birthday that ended on a ferry", "2026-11-24", .fine),
            ("Jazz till 2", "2026-11-17", .fine), ("Rain, one beer, home", "2026-11-10", .meh)]
        for (i, n) in nights.enumerated() {
            let id = i == 0 ? night0 : "shot-n\(i)"
            db.evenings[id] = Evening(id: id, title: n.0, person: "", date: n.1,
                                      stopIds: i == 0 ? Array(db.items.keys).sorted() : [])
            db.eveningRank.append(id)
            db.eveningBucket[id] = n.2
        }
        let flow = rankFlow()

        let s = RankSession(flow: flow, db: db)
        s.stopImages["shot-pisellino"] = bokeh(.systemYellow, UIColor(red: 0.15, green: 0.12, blue: 0.02, alpha: 1))
        s.stopImages["shot-attaboy"] = bokeh(.systemOrange, UIColor(red: 0.18, green: 0.06, blue: 0.02, alpha: 1))
        s.stopImages["shot-smalls"] = bokeh(.systemBlue, UIColor(red: 0.03, green: 0.04, blue: 0.12, alpha: 1))
        s.stopImages["shot-n1"] = bokeh(.systemOrange, UIColor(red: 0.22, green: 0.1, blue: 0.03, alpha: 1))

        let actions: [(RankSession) -> Void] = [
            { $0.beginSearch(.fine) },               // 1 Lucien: Good
            { $0.beginSearch(.loved) },              // 2 Dante: Loved it
            { $0.beginSearch(.loved) },              // 3 Insa: Loved it -> showdown
            { $0.answerCompare(newIsBetter: true) }, // 4 Insa takes it
            { $0.answerCompare(newIsBetter: true) }, // 5 Lucien beats High Line Cafe
            { $0.answerCompare(newIsBetter: false) },// 6 ...not Joe's Pizza
            { $0.answerCompare(newIsBetter: true) }, // 7 Dante beats Attaboy
            { $0.answerCompare(newIsBetter: false) },// 8 ...not Bar Pisellino: #2
            { $0.answerCompare(newIsBetter: true) }, // 9 Insa beats Bar Pisellino: New #1
            { $0.answerCompare(newIsBetter: true) }, // 10 tonight beats Oysters, then a secret disco
            { $0.answerCompare(newIsBetter: false) },// 11 ...not Rooftop till sunrise: #2
        ]
        for a in actions.prefix(steps) { a(s) }
        return s
    }

    /// Tonight: Lucien (dinner, photo), Dante (drinks, photo), Insa (drinks, no photo).
    private func rankFlow() -> FlowState {
        var flow = FlowState()
        flow.title = "Jazz at midnight, pizza at 3"
        flow.date = "2026-12-12"
        var lucien = StopDraft(tmpId: "shot-t1", name: "Lucien", category: .dinner, area: "East Village",
                               timeMinutes: 19 * 60 + 30)
        lucien.photos = [bokeh(.systemPink, UIColor(red: 0.25, green: 0.05, blue: 0.1, alpha: 1))]
        var dante = StopDraft(tmpId: "shot-t2", name: "Dante", category: .drinks, area: "West Village",
                              timeMinutes: 22 * 60)
        dante.photos = [bokeh(.systemOrange, UIColor(red: 0.2, green: 0.08, blue: 0.02, alpha: 1))]
        let insa = StopDraft(tmpId: "shot-t3", name: "Insa", category: .drinks, area: "Gowanus",
                             timeMinutes: 23 * 60 + 45)
        flow.stops = [lucien, dante, insa]
        return flow
    }

    /// One stop against 60 drinks spots, 3 face-offs: the cap leaves a window, so it's estimated.
    private func capSession() -> RankSession {
        var db = emptyDatabase()
        let names = ["Bar Pisellino", "Attaboy", "Dead Rabbit", "Employees Only", "Please Don't Tell",
                     "Death & Co", "Katana Kitten", "Double Chicken Please", "Bemelmans", "Clover Club",
                     "Smalls Jazz Club", "Bar Goto", "Little Branch", "Mace", "Amor y Amargo"]
        db.evenings["cap-n"] = Evening(id: "cap-n", title: "Before", person: "", date: "2026-11-01", stopIds: [])
        for i in 0..<60 {
            let id = "cap-\(i)"
            db.items[id] = Venue(id: id, name: i < names.count ? names[i] : "Bar \(i + 1)", category: .drinks,
                                 eveningId: "cap-n", bucket: .loved)
            db.catRanks[.drinks, default: []].append(id)
        }
        var flow = FlowState()
        flow.title = "Last call at Smalls"
        flow.date = "2026-12-12"
        var dante = StopDraft(tmpId: "cap-t", name: "Dante", category: .drinks, timeMinutes: 22 * 60)
        dante.photos = [bokeh(.systemOrange, UIColor(red: 0.2, green: 0.08, blue: 0.02, alpha: 1))]
        flow.stops = [dante]
        let s = RankSession(flow: flow, db: db)
        s.stopImages["cap-10"] = bokeh(.systemBlue, UIColor(red: 0.03, green: 0.04, blue: 0.12, alpha: 1))
        s.stopImages["cap-11"] = bokeh(.systemYellow, UIColor(red: 0.15, green: 0.12, blue: 0.02, alpha: 1))
        s.beginSearch(.loved)
        s.answerCompare(newIsBetter: true)
        s.answerCompare(newIsBetter: true)
        s.answerCompare(newIsBetter: false)
        return s
    }

    /// A stand-in night-out photo: a dark gradient with soft light spots.
    private func bokeh(_ light: UIColor, _ dark: UIColor) -> UIImage {
        let size = CGSize(width: 600, height: 800)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let colors = [light.withAlphaComponent(0.85).cgColor, dark.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(gradient, start: CGPoint(x: 300, y: 0), end: CGPoint(x: 300, y: 800),
                                                 options: [])
            }
            var seed: UInt64 = 42
            for _ in 0..<26 {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let x = CGFloat((seed >> 33) % 600)
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let y = CGFloat((seed >> 33) % 560)
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let r = CGFloat(20 + (seed >> 33) % 50)
                UIColor.white.withAlphaComponent(0.10 + CGFloat((seed >> 40) % 20) / 100).setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
        }
    }
}
