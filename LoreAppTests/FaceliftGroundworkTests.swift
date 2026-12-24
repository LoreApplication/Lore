import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The facelift groundwork in the app (LoreApp/Facelift): the bundled fonts register, the haptics
/// switch defaults on and turns everything off, the grain tile builds, and the pieces render.
/// No screen uses any of it yet. Offline: nothing here reaches Supabase.
@MainActor
final class FaceliftGroundworkTests: XCTestCase {

    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "FaceliftGroundworkTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    /// Info.plist's UIAppFonts lists the four files and each one's PostScript name loads.
    func testBundledFontsRegister() {
        for name in Facelift.FontName.all {
            XCTAssertTrue(Facelift.FontName.isAvailable(name), "\(name) isn't registered")
        }
        let listed = Bundle.main.object(forInfoDictionaryKey: "UIAppFonts") as? [String] ?? []
        // The facelift's screens added Gelasio SemiBold (upright) and Syne ExtraBold.
        XCTAssertEqual(Set(listed), ["Gelasio-Italic.ttf", "Gelasio-SemiBoldItalic.ttf",
                                     "DMMono-Regular.ttf", "DMMono-Medium.ttf",
                                     "Gelasio-SemiBold.ttf", "Syne-ExtraBold.ttf",
                                     "PlayfairDisplay-BoldItalic.ttf", "CaveatBrush-Regular.ttf"])
        for file in listed {
            XCTAssertNotNil(Bundle.main.url(forResource: file, withExtension: nil), "\(file) isn't in the bundle")
        }
    }

    /// The fonts' OFL licenses ship with them.
    func testFontLicensesShip() {
        for file in ["Gelasio-OFL", "DMMono-OFL", "Syne-OFL", "PlayfairDisplay-OFL", "CaveatBrush-OFL"] {
            let url = Bundle.main.url(forResource: file, withExtension: "txt")
            XCTAssertNotNil(url, "\(file).txt isn't in the bundle")
            let text = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
            XCTAssertTrue(text.contains("SIL Open Font License"), file)
        }
    }

    func testHapticsSwitchDefaultsOnAndTurnsOff() {
        XCTAssertTrue(FaceliftHaptics.userEnabled(defaults))
        defaults.set(false, forKey: FaceliftHaptics.enabledKey)
        XCTAssertFalse(FaceliftHaptics.userEnabled(defaults))
        XCTAssertFalse(FaceliftHaptics.isEnabled(defaults), "off means nothing plays")
        defaults.set(true, forKey: FaceliftHaptics.enabledKey)
        XCTAssertTrue(FaceliftHaptics.userEnabled(defaults))
    }

    func testImpactStylesMapOneToOne() {
        XCTAssertEqual(FaceliftHaptics.uiStyle(.light), .light)
        XCTAssertEqual(FaceliftHaptics.uiStyle(.medium), .medium)
        XCTAssertEqual(FaceliftHaptics.uiStyle(.heavy), .heavy)
        XCTAssertEqual(FaceliftHaptics.uiStyle(.soft), .soft)
        XCTAssertEqual(FaceliftHaptics.uiStyle(.rigid), .rigid)
    }

    /// Playing a moment never crashes, whether or not the simulator has haptics.
    func testPlayingIsSafeOnTheSimulator() {
        FaceliftHaptics.play(.tab)
        FaceliftHaptics.play(.reveal(intensity: 0.8))
    }

    func testPiecesRenderInBothModes() {
        for scheme in [ColorScheme.dark, .light] {
            let view = VStack {
                MatteFace(id: "u-1", name: "Ben Wilson")
                MatteFace(id: nil, name: "", size: 56)
                GlowDot()
                Button("Post") {}.buttonStyle(.gradientPill)
            }
            .padding()
            .background(Facelift.Colors.background)
            .environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            XCTAssertNotNil(renderer.uiImage, "\(scheme)")
        }
    }

    /// The pill is at least 44 pt tall, even with a one-word label.
    func testGradientPillMeetsTheMinimumTarget() {
        let host = UIHostingController(rootView: Button("Go") {}.buttonStyle(.gradientPill))
        let size = host.sizeThatFits(in: CGSize(width: 400, height: 400))
        XCTAssertGreaterThanOrEqual(size.height, Facelift.minTarget)
        XCTAssertGreaterThanOrEqual(size.width, Facelift.minTarget)
    }
}
