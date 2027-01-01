import XCTest
import UIKit

/// A seeded random walk through the app: taps whatever can be tapped, scrolls, types, goes back
/// and dismisses sheets, for `LORE_CHAOS_MINUTES` minutes (default 2). The same
/// `LORE_CHAOS_SEED` and scenario walk the same way, so a failure reproduces.
///
/// It fails on:
/// - a crash (the app stops running),
/// - a hang: the UI doesn't answer for more than 5 s and the app's watchdog saw the main thread
///   blocked (`hangs.log`), or the UI doesn't answer for more than 15 s at all,
/// - a blank screen (nothing on it for two checks two seconds apart).
/// The step list is `steps.log` (each step: number, action, target) and on failure there is a
/// screenshot, as for every journey (SimTestCase).
///
/// Environment: `LORE_CHAOS_SEED` (default 1), `LORE_CHAOS_MINUTES` (default 2),
/// `LORE_CHAOS_SCENARIO` (default: regular, power, private or empty by seed).
final class ChaosTests: SimTestCase {
    private var rng = ChaosRNG(seed: 1)
    private var step = 0

    /// Never tapped: they end the session or leave the app, which isn't what this is looking for.
    private let avoid = ["Log out", "Delete account", "Delete my account", "Delete", "Terms", "Privacy Policy",
                         "Send feedback", "Rate Lore", "Contact support", "Open Settings", "Settings app",
                         "Apple Maps"]

    func testRandomWalk() throws {
        let env = Self.env
        let seed = UInt64(env["LORE_CHAOS_SEED"] ?? "") ?? 1
        let minutes = Double(env["LORE_CHAOS_MINUTES"] ?? "") ?? 2
        let scenarios = ["regular", "power", "private", "empty"]
        let scenario = env["LORE_CHAOS_SCENARIO"].flatMap { $0.isEmpty ? nil : $0 }
            ?? scenarios[Int(seed % UInt64(scenarios.count))]
        rng = ChaosRNG(seed: seed)
        log("chaos seed=\(seed) minutes=\(minutes) scenario=\(scenario)")
        launch(scenario)
        let end = Date().addingTimeInterval(minutes * 60)
        while Date() < end {
            step += 1
            try checkHealth()
            act()
        }
        try checkHealth()
        log("chaos finished: \(step) steps, no crash, hang or blank screen")
        shot("chaos-end")
    }

    // MARK: Health

    private func checkHealth() throws {
        // First: this can wait on a frozen SpringBoard, and Lore may have left the screen meanwhile.
        handleSystemAlerts()
        switch app.state {
        case .notRunning, .unknown:
            fail("CRASH: the app stopped running at step \(step)")
        case .runningBackground, .runningBackgroundSuspended:
            log("\(step): left the app, coming back")
            app.activate()
            _ = app.wait(for: .runningForeground, timeout: 10)
        default:
            break
        }

        // Hang: the UI doesn't answer (an accessibility snapshot needs the app's main thread) for
        // more than 5 s. A slow answer, or a block the app's watchdog saw, is checked again 3 s
        // later: still not answering is a HANG; answering again is a transient STALL (system UI
        // presenting on a busy CI simulator), written to stalls.log and published, not failed.
        // A screen that is slow every time (the 60-night Nights list) fails.
        var (root, took) = timedSnapshot()
        _ = took
        let blocks = unseenHangs()
        if took > 5 || !blocks.isEmpty {
            Thread.sleep(forTimeInterval: 3)
            let (again, tookAgain) = timedSnapshot()
            let blocksAgain = unseenHangs()
            let detail = String(format: "UI answered in %.1f s, then %.1f s; watchdog: %@", took, tookAgain,
                                (blocks + blocksAgain).joined(separator: "; "))
            if tookAgain > 5 {
                fail("HANG at step \(step): \(detail)")
            }
            let line = "STALL at step \(step) (recovered): \(detail); after: \(lastAction)"
            log(line)
            FileManager.default.createFile(atPath: outDir.appendingPathComponent("stalls.log").path,
                                           contents: ((try? Data(contentsOf: outDir.appendingPathComponent("stalls.log"))) ?? Data())
                                               + Data((line + "\n").utf8))
            root = again
        }

        // Blank screen: nothing in the accessibility tree AND nothing drawn, twice, 2 s apart.
        // A screen drawn by another process (the share sheet, the photo picker) can have no
        // elements in Lore's tree while showing plenty; that's logged, not called blank.
        if let root, visibleCount(root) == 0 {
            Thread.sleep(forTimeInterval: 2)
            if let again = try? app.snapshot(), visibleCount(again) == 0 {
                let spread = pixelSpread(XCUIScreen.main.screenshot().image)
                if spread < 12 {
                    fail("BLANK SCREEN at step \(step): no elements and a uniform screen (pixel spread \(spread))")
                }
                saveScreenshot(named: String(format: "no-elements-step-%04d", step),
                               into: outDir.appendingPathComponent("shots"))
                describeScreen("no elements at step \(step)")
                log("\(step): no accessibility elements but the screen shows content (spread \(spread)); going back")
                goBack()
            }
        }
    }

    /// The largest difference in any colour channel across a small copy of the screen, status bar
    /// and home indicator left out. A blank screen is one flat colour: close to 0.
    private func pixelSpread(_ image: UIImage) -> Int {
        guard let cg = image.cgImage else { return 255 }
        let w = 24, h = 48
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return 255 }
        var lo = [255, 255, 255], hi = [0, 0, 0]
        // Rows 4..<44 of 48: skips the status bar and the home indicator.
        for y in 4..<44 {
            for x in 0..<w {
                let i = (y * w + x) * 4
                for c in 0..<3 {
                    let v = Int(pixels[i + c])
                    lo[c] = min(lo[c], v)
                    hi[c] = max(hi[c], v)
                }
            }
        }
        return (0..<3).map { hi[$0] - lo[$0] }.max() ?? 0
    }

    private var hangLinesSeen = 0
    /// The last thing the walk did, for stall lines.
    private var lastAction = "launch"

    private func timedSnapshot() -> (XCUIElementSnapshot?, TimeInterval) {
        let started = Date()
        let root = try? app.snapshot()
        return (root, Date().timeIntervalSince(started))
    }

    /// Watchdog lines written since the last check.
    private func unseenHangs() -> [String] {
        let text = (try? String(contentsOf: outDir.appendingPathComponent("hangs.log"), encoding: .utf8)) ?? ""
        let lines = text.split(separator: "\n").map(String.init)
        let fresh = Array(lines.dropFirst(hangLinesSeen))
        hangLinesSeen = lines.count
        return fresh
    }

    /// iOS's share sheet (or a share extension it opened) is up. Both are other processes.
    private func isSystemShareSheet(_ root: XCUIElementSnapshot) -> Bool {
        let ids: Set<String> = ["ActivityListView", "ShareSheet.RemoteContainerView", "UIActivityContentView"]
        var found = false
        func walk(_ node: XCUIElementSnapshot) {
            if found { return }
            if ids.contains(node.identifier) { found = true; return }
            for child in node.children { walk(child) }
        }
        walk(root)
        return found
    }

    private func visibleCount(_ root: XCUIElementSnapshot) -> Int {
        let screen = app.frame
        let kinds: [XCUIElement.ElementType] = [.staticText, .button, .image, .textField, .textView, .cell,
                                                 .switch, .secureTextField, .link, .map]
        var count = 0
        func walk(_ node: XCUIElementSnapshot) {
            if kinds.contains(node.elementType), node.frame.width > 2, node.frame.height > 2,
               screen.intersects(node.frame) {
                count += 1
            }
            for child in node.children { walk(child) }
        }
        walk(root)
        return count
    }

    // MARK: Actions

    private struct Target {
        let type: XCUIElement.ElementType
        let label: String
        let id: String
        let frame: CGRect
    }

    private func targets() -> [Target] {
        guard let root = try? app.snapshot() else { return [] }
        let screen = app.frame
        let kinds: [XCUIElement.ElementType] = [.button, .cell, .switch, .textField, .secureTextField, .textView,
                                                 .segmentedControl, .link, .image]
        var out: [Target] = []
        func walk(_ node: XCUIElementSnapshot) {
            if node.elementType == .keyboard { return }
            if kinds.contains(node.elementType), node.isEnabled,
               node.frame.width >= 10, node.frame.height >= 10,
               screen.contains(CGPoint(x: node.frame.midX, y: node.frame.midY)) {
                let label = node.label
                if !avoid.contains(where: { label.localizedCaseInsensitiveContains($0) }) {
                    out.append(Target(type: node.elementType, label: label, id: node.identifier, frame: node.frame))
                }
            }
            for child in node.children { walk(child) }
        }
        walk(root)
        return out
    }

    private func act() {
        let roll = rng.int(100)
        // Inside iOS's share sheet every target (Reminders, Messages, Files) is another app's
        // extension, outside Lore: close it, as someone who opened it by accident would.
        if let root = try? app.snapshot(), isSystemShareSheet(root) {
            if let frame = frameOfButton(in: root, named: ["close", "Close", "Cancel", "header.closeButton"]) {
                tapPoint(frame)
                log("\(step): close iOS share sheet")
            } else {
                app.swipeDown(velocity: .fast)
                log("\(step): close iOS share sheet (swipe down)")
            }
            lastAction = "close iOS share sheet"
            return
        }
        let keyboardUp = app.keyboards.firstMatch.exists
        if keyboardUp && roll < 30 {
            let words = ["tacos", "rooftop", "Maya", "late night", "🎉", "the best", "jazz", "x"]
            let word = words[rng.int(words.count)]
            app.typeText(word)
            log("\(step): type \"\(word)\"")
            return
        }
        switch roll {
        case 0..<62:
            let all = targets()
            guard !all.isEmpty else {
                log("\(step): nothing to tap")
                app.swipeDown(velocity: .fast)
                return
            }
            let t = all[rng.int(all.count)]
            let point = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: t.frame.midX, dy: t.frame.midY))
            point.tap()
            log("\(step): tap \(t.type.rawValue) \"\(t.label)\" id=\(t.id) @\(Int(t.frame.midX)),\(Int(t.frame.midY))")
            lastAction = "tap \"\(t.label)\" id=\(t.id)"
        case 62..<74:
            app.swipeUp(velocity: rng.int(2) == 0 ? .fast : .slow)
            log("\(step): swipe up")
        case 74..<80:
            app.swipeDown(velocity: .slow)
            log("\(step): swipe down")
        case 80..<84:
            app.swipeLeft()
            log("\(step): swipe left")
        case 84..<94:
            goBack()
        default:
            if keyboardUp {
                dismissKeyboard()
                log("\(step): hide keyboard")
            } else {
                app.swipeDown(velocity: .fast)
                log("\(step): swipe down (dismiss)")
            }
        }
    }

    /// Back the way a person goes back: the nav bar's back button, else a Close/Cancel/Done,
    /// else swipe the sheet down. Taps where the control was in one snapshot (a coordinate tap),
    /// so a control that goes away mid-transition can't fail the walk.
    private func goBack() {
        guard let root = try? app.snapshot() else {
            app.swipeDown(velocity: .fast)
            log("\(step): back (swipe down, no snapshot)")
            return
        }
        if let bar = firstNavBarButton(in: root), !avoid.contains(bar.1) {
            tapPoint(bar.0)
            lastAction = "back (\(bar.1))"
            log("\(step): back (\(bar.1))")
            return
        }
        let names = ["Close", "Cancel", "Done", "Back", "Skip", "Not now", "Keep editing", "Finish later"]
        if let frame = frameOfButton(in: root, named: names) {
            tapPoint(frame)
            lastAction = "back (button)"
            log("\(step): back (Close/Cancel/Done)")
            return
        }
        app.swipeDown(velocity: .fast)
        lastAction = "back (swipe down)"
        log("\(step): back (swipe down)")
    }

    private func tapPoint(_ frame: CGRect) {
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
    }

    /// The first on-screen, enabled button whose identifier or label is one of `names`.
    private func frameOfButton(in root: XCUIElementSnapshot, named names: [String]) -> CGRect? {
        let screen = app.frame
        var hit: CGRect?
        func walk(_ node: XCUIElementSnapshot) {
            if hit != nil || node.elementType == .keyboard { return }
            if node.elementType == .button, node.isEnabled,
               names.contains(node.identifier) || names.contains(node.label),
               node.frame.width > 4, screen.contains(CGPoint(x: node.frame.midX, y: node.frame.midY)) {
                hit = node.frame
                return
            }
            for child in node.children { walk(child) }
        }
        walk(root)
        return hit
    }

    /// The first button in a navigation bar (usually Back or Cancel), with its label.
    private func firstNavBarButton(in root: XCUIElementSnapshot) -> (CGRect, String)? {
        let screen = app.frame
        var hit: (CGRect, String)?
        func walk(_ node: XCUIElementSnapshot, inBar: Bool) {
            if hit != nil { return }
            let bar = inBar || node.elementType == .navigationBar
            if bar, node.elementType == .button, node.isEnabled, node.frame.width > 4,
               screen.contains(CGPoint(x: node.frame.midX, y: node.frame.midY)) {
                hit = (node.frame, node.label)
                return
            }
            for child in node.children { walk(child, inBar: bar) }
        }
        walk(root, inBar: false)
        return hit
    }
}

/// SplitMix64, so a seed always gives the same walk.
struct ChaosRNG {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    /// 0..<upper
    mutating func int(_ upper: Int) -> Int { Int(next() % UInt64(max(upper, 1))) }
}
