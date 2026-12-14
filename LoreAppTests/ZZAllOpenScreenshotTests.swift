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
        return SettingsView(auth: auth, profile: ProfileModel(), privacy: AccountPrivacyModel(),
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
}
