import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// [DO NOT MERGE] #213's rank-fun R3 screens, for Ben's review: every screen of the capped,
/// fun ranking in light, dark, accessibility XL and XL dark, drawn from a RankSession driven
/// through the README's night ("Jazz at midnight, pizza at 3"). Climb and Saved are drawn at
/// the end of their entrance (`animatesIn: false`), so no capture lands mid-slide. PNGs go to
/// `Screens/` and the publish job puts them on `preview-screens/<run_id>`. Made-up data only.
@MainActor
final class ZZRankFunScreenshotTests: XCTestCase {
    private static let outDir: URL = {
        var url = URL(fileURLWithPath: #filePath)
        url.deleteLastPathComponent()
        url.deleteLastPathComponent()
        return url.appendingPathComponent("Screens", isDirectory: true)
    }()

    private let variants: [(style: UIUserInterfaceStyle, size: DynamicTypeSize, label: String, height: CGFloat)] = [
        (.light, .large, "light", 852), (.dark, .large, "dark", 852), (.light, .accessibility3, "xl", 2400),
        (.dark, .accessibility3, "xl-dark", 2400),
    ]

    private func snap<V: View>(_ name: String, settle: TimeInterval, _ make: () -> V) throws {
        for v in variants {
            let view = make()
                .environment(\.dynamicTypeSize, v.size)
                .environment(\.colorScheme, v.style == .dark ? .dark : .light)
            let host = UIHostingController(rootView: AnyView(view))
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
            window.frame = CGRect(x: 0, y: 0, width: 393, height: v.height)
            window.overrideUserInterfaceStyle = v.style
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
            window.isHidden = true
            window.rootViewController = nil
            let file = "\(name)-\(v.label).png"
            let png = try XCTUnwrap(image.pngData(), file)
            try png.write(to: Self.outDir.appendingPathComponent(file))
        }
    }

    // MARK: #213 rank-fun R3

    /// The R3 flow for a 3-stop night (Lucien, Dante, Insa), each screen as the session reaches
    /// it, then the cap-hit estimate and the static New #1 for Reduce Motion.
    func testRankFunScreens() throws {
        try FileManager.default.createDirectory(at: Self.outDir, withIntermediateDirectories: true)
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
                                  autoAdvance: false, reduceMotionOverride: reduceMotion, animatesIn: false)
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
        // Showdown B (#254): the best stop of the night, after the ranking.
        try flowShot("rank-best-stop", after: 11)
        try snap("rank-best-stop-won", settle: 0.8) { () -> AnyView in
            let s = self.rankSession(steps: 11)
            let stops = s.ranker!.stops.compactMap { s.work.items[$0.id] }
            return page(AnyView(VStack(alignment: .leading, spacing: 0) {
                RankProgressHeader(label: "The night", fraction: 1, onClose: {})
                RankBestStopView(stops: stops, images: s.stopImages, canUndo: true,
                                 onPick: { _ in }, onSkip: {}, onUndo: {},
                                 initialWinner: self.stopId(s, "Lucien"))
            }))
        }
        try snap("rank-best-stop-two", settle: 0.8) { () -> AnyView in
            let s = self.twoStopSession()
            s.climbs = []
            return page(AnyView(RankFunFlowView(session: s, onClose: {}, loadsPhotos: false)))
        }
        try snap("rank-saved", settle: 1.0) { () -> AnyView in
            let s = self.rankSession(steps: 12)
            var result = s.result!
            result.spotImages = s.stopImages
            return page(AnyView(RevealStepView(result: result, onDone: {}, animatesIn: false)))
        }
        // The first log: no history, so only tonight's showdown, then "Your first #1!".
        for (name, still) in [("rank-first-log", false), ("rank-first-log-reduce-motion", true)] {
            try snap(name, settle: 1.0) { () -> AnyView in
                let s = self.rankSession(steps: 4, empty: true)
                var result = s.result!
                result.spotImages = s.stopImages
                return page(AnyView(RevealStepView(result: result, onDone: {},
                                                   reduceMotionOverride: still ? true : nil, animatesIn: false)))
            }
        }
        try snap("rank-cap-estimate", settle: 0.8) { () -> AnyView in
            let s = self.capSession()
            let climb = s.climbs.last!
            return page(AnyView(VStack(alignment: .leading, spacing: 0) {
                RankProgressHeader(label: "Stop 1 of 1", fraction: 1, onClose: {})
                RankClimbView(climb: climb, images: s.stopImages, urls: [:], onDone: {}, autoAdvance: false, animatesIn: false)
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
            if steps > 3 { s.answerCompare(newIsBetter: true); s.skipBestStop() }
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
            { $0.pickBestStop(self.stopId($0, "Lucien")) }, // 12 Showdown B: Lucien made the night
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

    /// Showdown B, a mixed night with no showdown: Westlight (drinks), then Nom Wah (dinner), on a
    /// first log. Two gut takes, then the best stop of the night.
    private func twoStopSession() -> RankSession {
        var flow = FlowState()
        flow.title = "Rooftop at Westlight → late dumplings in Chinatown"
        flow.date = "2026-12-12"
        var westlight = StopDraft(tmpId: "two-t1", name: "Westlight", category: .drinks, area: "Williamsburg",
                                  timeMinutes: 21 * 60)
        westlight.photos = [bokeh(.systemPurple, UIColor(red: 0.08, green: 0.04, blue: 0.18, alpha: 1))]
        var nomWah = StopDraft(tmpId: "two-t2", name: "Nom Wah Tea Parlor", category: .dinner, area: "Chinatown",
                               timeMinutes: 30)
        nomWah.photos = [bokeh(.systemRed, UIColor(red: 0.2, green: 0.04, blue: 0.03, alpha: 1))]
        flow.stops = [westlight, nomWah]
        let s = RankSession(flow: flow, db: emptyDatabase())
        s.beginSearch(.loved)
        s.beginSearch(.loved)
        return s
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
