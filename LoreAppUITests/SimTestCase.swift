import XCTest
import UIKit

/// Shared by every simulator journey and the chaos test: launches the app on the fake server
/// (`-LoreFakeServer <scenario>`), finds things the way a person would (by what they say), deals
/// with iOS permission alerts, scrolls to what's off screen, and keeps a step log and screenshots.
///
/// Settings come from the environment, which CI sets with `TEST_RUNNER_<NAME>`:
/// - `LORE_APPEARANCE`: `light` (default) or `dark`.
/// - `LORE_TEXT_SIZE`: `default`, `ax-xl` (Accessibility XL) or `ax-xxxl` (the largest).
/// - `LORE_CELL`: a name for this device/appearance/size, used in the output folder.
/// - `LORE_SIM_OUT`: where results go (default: `SimResults/` at the repo root).
///
/// Each test writes `<out>/<cell>/<Test>/`: `steps.log`, `shots/NN-name.jpg` at key steps, and on
/// failure `failure.jpg` plus an empty `FAILED` file. The app adds `app-errors.jsonl` (what it
/// reported to `app_errors`) and `hangs.log` (main thread blocked > 5 s) there too.
class SimTestCase: XCTestCase {
    var app = XCUIApplication()
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    /// How a person answers iOS permission alerts in this test.
    var allowsPermissions = true
    private(set) var outDir = URL(fileURLWithPath: NSTemporaryDirectory())
    private(set) var controlDir = URL(fileURLWithPath: NSTemporaryDirectory())
    private var shotCount = 0
    private var stepStart = Date()

    static var env: [String: String] { ProcessInfo.processInfo.environment }
    static var appearance: String { env["LORE_APPEARANCE"].flatMap { $0.isEmpty ? nil : $0 } ?? "light" }
    static var textSize: String { env["LORE_TEXT_SIZE"].flatMap { $0.isEmpty ? nil : $0 } ?? "default" }
    static var cell: String {
        env["LORE_CELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "local-\(appearance)-\(textSize)"
    }

    static var resultsRoot: URL {
        if let p = env["LORE_SIM_OUT"], !p.isEmpty { return URL(fileURLWithPath: p, isDirectory: true) }
        var url = URL(fileURLWithPath: #filePath)
        url.deleteLastPathComponent()
        url.deleteLastPathComponent()
        return url.appendingPathComponent("SimResults", isDirectory: true)
    }

    static func contentSizeCategory(_ size: String) -> String? {
        switch size {
        case "ax-xl": return "UICTContentSizeCategoryAccessibilityXL"
        case "ax-xxxl": return "UICTContentSizeCategoryAccessibilityXXXL"
        case "xxxl": return "UICTContentSizeCategoryXXXL"
        default: return nil
        }
    }

    var isLargeText: Bool { Self.textSize.hasPrefix("ax") }

    // MARK: Lifecycle

    override func setUpWithError() throws {
        continueAfterFailure = false
        let testName = name.replacingOccurrences(of: "-[", with: "")
            .replacingOccurrences(of: "]", with: "")
            .replacingOccurrences(of: " ", with: ".")
        outDir = Self.resultsRoot.appendingPathComponent(Self.cell, isDirectory: true)
            .appendingPathComponent(testName, isDirectory: true)
        try? FileManager.default.removeItem(at: outDir)
        try FileManager.default.createDirectory(at: outDir.appendingPathComponent("shots"),
                                                withIntermediateDirectories: true)
        controlDir = outDir.appendingPathComponent("control", isDirectory: true)
        try FileManager.default.createDirectory(at: controlDir, withIntermediateDirectories: true)
        log("start \(testName) cell=\(Self.cell)")
    }

    override func tearDownWithError() throws {
        let failed = (testRun?.failureCount ?? 0) > 0 || (testRun?.unexpectedExceptionCount ?? 0) > 0
        if failed {
            saveScreenshot(named: "failure", into: outDir)
            FileManager.default.createFile(atPath: outDir.appendingPathComponent("FAILED").path, contents: Data())
            log("FAILED")
        }
        let errors = outDir.appendingPathComponent("app-errors.jsonl")
        if let text = try? String(contentsOf: errors, encoding: .utf8) {
            log("app_errors reported by the app: \(text.split(separator: "\n").count)")
        }
        let hangs = outDir.appendingPathComponent("hangs.log")
        if let text = try? String(contentsOf: hangs, encoding: .utf8), !text.isEmpty {
            log("hangs: \(text)")
        }
        try? FileManager.default.removeItem(at: controlDir)
        app.terminate()
    }

    /// Starts the app on the fake server with a scenario's data.
    func launch(_ scenario: String, textSize: String? = nil, extraArguments: [String] = []) {
        app = XCUIApplication()
        var args = ["-LoreFakeServer", scenario, "-settings.appearance", Self.appearance]
        if let category = Self.contentSizeCategory(textSize ?? Self.textSize) {
            args += ["-UIPreferredContentSizeCategoryName", category]
        }
        app.launchArguments = args + extraArguments
        app.launchEnvironment["LORE_FAKE_CONTROL_DIR"] = controlDir.path
        app.launchEnvironment["LORE_SIM_OUT"] = outDir.path
        app.launch()
        log("launch scenario=\(scenario) args=\(app.launchArguments.joined(separator: " "))")
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "The app didn't come up")
        handleSystemAlerts()
    }

    // MARK: Fake server control

    /// The phone loses its connection (every request fails), or gets it back.
    func setOffline(_ offline: Bool) {
        let flag = controlDir.appendingPathComponent("offline")
        if offline {
            FileManager.default.createFile(atPath: flag.path, contents: Data("1".utf8))
        } else {
            try? FileManager.default.removeItem(at: flag)
        }
        log(offline ? "network: OFFLINE" : "network: online")
    }

    // MARK: Step log and screenshots

    func log(_ line: String) {
        let elapsed = String(format: "%7.1f", Date().timeIntervalSince(stepStart))
        let text = "\(elapsed)s \(line)\n"
        let url = outDir.appendingPathComponent("steps.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? Data(text.utf8).write(to: url)
        }
    }

    /// A screenshot at a key step: attached to the test and saved as `shots/NN-name.jpg`.
    func shot(_ name: String) {
        shotCount += 1
        saveScreenshot(named: String(format: "%02d-%@", shotCount, name),
                       into: outDir.appendingPathComponent("shots"))
    }

    func saveScreenshot(named name: String, into dir: URL) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let data = Self.smallJPEG(screenshot.image) {
            try? data.write(to: dir.appendingPathComponent("\(name).jpg"))
        }
        log("screenshot \(name)")
    }

    /// At most 780 px wide, so a run's screenshots stay small enough to keep in git.
    static func smallJPEG(_ image: UIImage) -> Data? {
        let widthPx = image.size.width * image.scale
        let factor = min(1, 780 / max(widthPx, 1))
        let size = CGSize(width: (widthPx * factor).rounded(), height: (image.size.height * image.scale * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return small.jpegData(compressionQuality: 0.6)
    }

    /// Fails the test with a screenshot and the step log already on disk.
    func fail(_ message: String, file: StaticString = #filePath, line: UInt = #line) -> Never {
        log("FAIL: \(message)")
        XCTFail(message, file: file, line: line)
        // continueAfterFailure is false, so XCTFail stops the test; this is never reached.
        fatalError(message)
    }

    // MARK: System alerts

    /// Answers an iOS permission alert if one is up: allow or deny, as `allowsPermissions` says.
    @discardableResult
    func handleSystemAlerts() -> Bool {
        let alert = springboard.alerts.firstMatch
        guard alert.exists else { return false }
        let labels = alert.buttons.allElementsBoundByIndex.map(\.label)
        let allow = ["Allow While Using App", "Allow", "OK", "Continue", "Allow Full Access", "Share All Contacts"]
        let deny = ["Don\u{2019}t Allow", "Don't Allow", "Not Now", "Cancel"]
        let wanted = allowsPermissions ? allow + deny : deny + allow
        let title = alert.label
        for candidate in wanted where labels.contains(candidate) {
            alert.buttons[candidate].tap()
            log("system alert \"\(title)\": tapped \(candidate)")
            return true
        }
        if let any = alert.buttons.allElementsBoundByIndex.last {
            log("system alert \"\(title)\": tapped \(any.label)")
            any.tap()
            return true
        }
        return false
    }

    // MARK: Finding things

    /// An element of any type whose identifier or label is `text`.
    func element(_ text: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ OR label == %@", text, text)).firstMatch
    }

    func button(_ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", text, text)).firstMatch
    }

    func buttonStarting(_ prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// Any element whose label contains `text` (case-insensitive).
    func text(containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
    }

    /// A text field, secure field or text view by its accessibility label, identifier or placeholder.
    func field(_ name: String, timeout: TimeInterval = 15) -> XCUIElement {
        let predicate = NSPredicate(format: "identifier == %@ OR label == %@ OR placeholderValue == %@", name, name, name)
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for query in [app.textFields, app.secureTextFields, app.textViews, app.searchFields] {
                let hit = query.matching(predicate).firstMatch
                if hit.exists { return hit }
            }
            handleSystemAlerts()
            Thread.sleep(forTimeInterval: 0.3)
        } while Date() < deadline
        fail("No field called \"\(name)\"")
    }

    /// Waits for `element`, answering permission alerts meanwhile.
    @discardableResult
    func wait(_ element: XCUIElement, _ what: String? = nil, timeout: TimeInterval = 20,
              file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists { return element }
            if handleSystemAlerts() { continue }
            _ = element.waitForExistence(timeout: 1)
        }
        if element.exists { return element }
        fail("Timed out after \(Int(timeout)) s waiting for \(what ?? element.description)", file: file, line: line)
    }

    func exists(_ element: XCUIElement, within timeout: TimeInterval) -> Bool {
        element.waitForExistence(timeout: timeout)
    }

    /// Scrolls the frontmost scroll view until `element` can be tapped (up first, then back down).
    func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        wait(element, file: file, line: line)
        if element.isHittable { return }
        let scroller = app.scrollViews.firstMatch.exists ? app.scrollViews.firstMatch : app
        for _ in 0..<10 where !element.isHittable {
            scroller.swipeUp(velocity: .slow)
        }
        for _ in 0..<14 where !element.isHittable {
            scroller.swipeDown(velocity: .slow)
        }
        if !element.isHittable {
            fail("\(element.description) never became tappable", file: file, line: line)
        }
    }

    func tap(_ element: XCUIElement, _ what: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        reveal(element, file: file, line: line)
        element.tap()
        log("tap \(what ?? (element.label.isEmpty ? element.identifier : element.label))")
    }

    func tap(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(button(text), text, file: file, line: line)
    }

    /// Types into a field the way a person does: tap it, then type.
    func type(_ text: String, into field: XCUIElement, clearing: Bool = false) {
        tap(field, "field \(field.label)")
        if !app.keyboards.firstMatch.waitForExistence(timeout: 3) { field.tap() }
        if clearing, let current = field.value as? String, !current.isEmpty,
           current != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2))
        }
        field.typeText(text)
        log("type \"\(text)\"")
    }

    func dismissKeyboard() {
        guard app.keyboards.firstMatch.exists else { return }
        for key in ["Done", "done", "Return", "return"] where app.keyboards.buttons[key].exists {
            app.keyboards.buttons[key].tap()
            return
        }
        app.swipeDown(velocity: .fast)
    }

    // MARK: App steps every journey uses

    func goToTab(_ tab: String) {
        tap(element("tab.\(tab)"), "tab \(tab)")
    }

    /// Adds a typed stop on New night out.
    func addStop(_ name: String) {
        let search = field("log.stopSearch")
        type(name, into: search)
        tap(button("log.addStop"), "add stop \(name)")
        wait(app.staticTexts[name], "stop \(name) on the timeline")
    }

    /// Answers ranking the way someone with opinions does: a gut take on each stop and the night,
    /// then picks between two nights, until `done` shows (the reveal's Done, or a closed re-rank).
    func rankUntil(_ isDone: () -> Bool, timeout: TimeInterval = 120, preferNew: Bool = true) {
        let deadline = Date().addingTimeInterval(timeout)
        var answers = 0
        while Date() < deadline {
            if isDone() {
                log("ranking done after \(answers) answers")
                return
            }
            handleSystemAlerts()
            let loved = button("rank.bucket.loved")
            let fine = button("rank.bucket.fine")
            let newCard = button("rank.compare.new")
            let otherCard = button("rank.compare.other")
            if loved.exists {
                let pick = answers % 4 == 3 ? fine : loved
                tap(pick, "gut take \(pick.identifier)")
                answers += 1
            } else if newCard.exists && otherCard.exists {
                let pick = (preferNew || answers % 3 == 0) ? newCard : otherCard
                tap(pick, "compare \(pick.identifier)")
                answers += 1
            } else {
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        fail("Ranking didn't finish within \(Int(timeout)) s")
    }

    /// The whole add flow after the details: rank, the reveal, and "Who was there?".
    func rankAndReveal(file: StaticString = #filePath, line: UInt = #line) -> String {
        tap(button("Rank this night →"), "Rank this night", file: file, line: line)
        let done = button("reveal.done")
        rankUntil({ done.exists })
        let rank = wait(element("reveal.rank"), "the reveal's rank")
        log("reveal: \(rank.label)")
        return rank.label
    }
}
