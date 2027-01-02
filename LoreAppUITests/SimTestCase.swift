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
    /// The fake server keeps its tables between this test's launches (`LORE_FAKE_STATE_FILE`),
    /// so one launch can be the inviter's phone and the next a friend's fresh install.
    var keepsServerState = false
    /// The next launch is the same phone opened again: what Lore keeps for opening offline stays.
    var keepsPhone = false
    private(set) var outDir = URL(fileURLWithPath: NSTemporaryDirectory())
    private(set) var controlDir = URL(fileURLWithPath: NSTemporaryDirectory())
    private var shotCount = 0
    private var stepStart = Date()
    private var lastAlertCheck = Date.distantPast
    /// This test's first launch has taken back the permissions an earlier test was given.
    private var forgotPermissions = false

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

    /// The text size of the current launch (a journey can launch larger than the cell).
    private(set) var launchedTextSize = SimTestCase.textSize
    var isLargeText: Bool { launchedTextSize.hasPrefix("ax") }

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
            describeScreen("at failure")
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
        launchedTextSize = textSize ?? Self.textSize
        var args = ["-LoreFakeServer", scenario, "-settings.appearance", Self.appearance]
        if let category = Self.contentSizeCategory(textSize ?? Self.textSize) {
            args += ["-UIPreferredContentSizeCategoryName", category]
        }
        app.launchArguments = args + extraArguments
        app.launchEnvironment["LORE_FAKE_CONTROL_DIR"] = controlDir.path
        app.launchEnvironment["LORE_SIM_OUT"] = outDir.path
        if keepsServerState {
            app.launchEnvironment["LORE_FAKE_STATE_FILE"] = controlDir.appendingPathComponent("server-state.json").path
        }
        if keepsPhone { app.launchEnvironment["LORE_FAKE_KEEP_PHONE"] = "1" }
        forgetPermissionsIfDenying()
        app.launch()
        log("launch scenario=\(scenario) args=\(app.launchArguments.joined(separator: " "))")
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60), "The app didn't come up")
        handleSystemAlerts(force: true)
    }

    /// iOS keeps its answers for as long as the app is installed, so a permission an earlier test
    /// allowed on this simulator was still on here, and nothing was denied. A test that says no starts
    /// from a phone that hasn't been asked. (A relaunch keeps this test's own answers.)
    private func forgetPermissionsIfDenying() {
        guard !allowsPermissions, !forgotPermissions else { return }
        forgotPermissions = true
        for resource in [XCUIProtectedResource.contacts, .photos, .location] {
            app.resetAuthorizationStatus(for: resource)
        }
        log("contacts, photos and location: not asked yet")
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
        probe(name)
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
        // Also into the xcodebuild output, so the CI job log says what happened without the
        // results branch: the last steps and what was on screen.
        let steps = (try? String(contentsOf: outDir.appendingPathComponent("steps.log"), encoding: .utf8)) ?? ""
        print("---- \(name) failed: \(message)\n---- last steps:\n"
              + steps.split(separator: "\n").suffix(60).joined(separator: "\n"))
        describeScreen("at failure (printed)", limit: 60)
        if let screen = (try? String(contentsOf: outDir.appendingPathComponent("steps.log"), encoding: .utf8))?
            .components(separatedBy: "screen (at failure (printed)):").last {
            print("---- screen:" + screen.prefix(6000))
        }
        XCTFail(message, file: file, line: line)
        // continueAfterFailure is false, so XCTFail stops the test; this is never reached.
        fatalError(message)
    }

    // MARK: System alerts

    /// Answers an iOS permission alert if one is up: allow or deny, as `allowsPermissions` says.
    @discardableResult
    func handleSystemAlerts(force: Bool = false) -> Bool {
        // Every query costs an accessibility snapshot; springboard needn't be asked every loop.
        guard force || Date().timeIntervalSince(lastAlertCheck) > 3 else { return false }
        lastAlertCheck = Date()
        // SpringBoard is the simulator's, not Lore's, and can stop answering for over a minute (Apple
        // Maps opening, chaos-101 on Dec 25 2026). `exists` fails the test then; `snapshot` says so.
        guard (try? springboard.snapshot()) != nil else {
            log("SpringBoard isn't answering: no alerts to answer now")
            return false
        }
        // Most prompts are springboard alerts; since iOS 18 the contacts prompt is its own process.
        var alert = springboard.alerts.firstMatch
        if !alert.exists {
            let contactsPrompt = XCUIApplication(bundleIdentifier: "com.apple.ContactsUI.LimitedAccessPromptView")
            alert = contactsPrompt.alerts.firstMatch
        }
        guard alert.exists else { return answerContactsPage() }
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

    /// iOS 18's second contacts page, after "Continue": a page, not an alert, asking whether to
    /// share every contact or pick some. It covers the app, so nothing under it can be tapped.
    private func answerContactsPage() -> Bool {
        guard allowsPermissions else { return false }
        let page = XCUIApplication(bundleIdentifier: "com.apple.ContactsUI.LimitedAccessPromptView")
        let all = NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", "Share All", "Allow Full")
        for host in [page, springboard] {
            let shareAll = host.buttons.matching(all).firstMatch
            guard shareAll.exists else { continue }
            let label = shareAll.label
            shareAll.tap()
            log("contacts page: tapped \(label)")
            return true
        }
        return false
    }

    // MARK: First run

    /// Sign-up after the account, the short way: no photos, not out last night, no contacts, to the tabs, or
    /// to `ending` when something opens over them.
    func walkFirstRun(shots: String, ending: XCUIElement? = nil) {
        wait(button("start.findNight"), "your photos", timeout: 40)
        shot(shots)
        let end = Date().addingTimeInterval(180)
        let steps = ["start.findNight", "start.notNow", "start.pass", "start.no", "start.friends", "start.openLore"]
        while Date() < end {
            if handleSystemAlerts(force: true) { continue }
            if let ending, ending.exists { return }
            // Going there: the tabs show for a moment first.
            if ending == nil, button("tab.feed").exists, button("tab.feed").isHittable { return }
            if let next = steps.map({ button($0) }).first(where: isThereAndEnabled) {
                tap(next, "a first-run step")
            }
            Thread.sleep(forTimeInterval: 0.6)
        }
        // The last step's tap can use up the time by itself on a slow machine: where it led still counts
        // (run 52447244939 was on the tabs when it failed).
        if let ending, ending.exists { return }
        if ending == nil, button("tab.feed").waitForExistence(timeout: 5), button("tab.feed").isHittable { return }
        // In the failure itself, as the job's log is often all there is to read.
        let onScreen = app.staticTexts.allElementsBoundByIndex.prefix(8).map(\.label).joined(separator: " | ")
        // Asking a prompt that has closed for its buttons fails the test with that instead of this.
        let prompt = XCUIApplication(bundleIdentifier: "com.apple.ContactsUI.LimitedAccessPromptView")
        let asked = prompt.state == .notRunning ? "closed"
            : prompt.buttons.allElementsBoundByIndex.prefix(6).map(\.label).joined(separator: " | ")
        XCTFail("First run never reached the tabs. On screen: \(onScreen). Contacts page: \(asked)")
    }

    // MARK: Finding things

    /// An element of any type whose identifier or label is `text`. Prefer `button` (cheaper).
    func element(_ text: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ OR label == %@", text, text)).firstMatch
    }

    func button(_ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", text, text)).firstMatch
    }

    /// Reactions: opens the first react button on screen, picks a star by its spoken name, and waits for the card to say it's yours. Fails if the save
    /// didn't stick ("Couldn't save your reaction").
    enum Star: String { case supernova = "Supernova" }

    func react(_ star: Star, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        // Monday to Wednesday the weekend recap leads. At large text it fills the screen, and the
        // lazy feed hasn't built the first card's react button yet.
        // A card with its map is tall: one swipe can carry its button past the top, so any card's will do.
        let all = app.buttons.matching(identifier: "feed.react")
        func onScreen() -> XCUIElement? {
            all.allElementsBoundByIndex.first { $0.isHittable }
        }
        var found = onScreen()
        for _ in 0..<30 where found == nil {
            app.swipeUp(velocity: .slow)
            found = onScreen()
        }
        let reactButton = found ?? button("feed.react")
        tap(reactButton, what, file: file, line: line)
        tap(app.buttons[star.rawValue].firstMatch, star.rawValue, file: file, line: line)
        _ = wait(app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", "feed.react",
                                              "Your reaction: \(star.rawValue)")).firstMatch,
             "the reaction to stick", file: file, line: line)
        XCTAssertFalse(text(containing: "Couldn't save your reaction").exists, "the reaction saved", file: file, line: line)
    }

    func buttonStarting(_ prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// Any element whose label contains `text` (case-insensitive).
    func text(containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
    }

    /// A text field, secure field or text view by its accessibility label, identifier or placeholder.
    func field(_ name: String, timeout: TimeInterval = 30) -> XCUIElement {
        let types: [XCUIElement.ElementType] = [.textField, .secureTextField, .textView, .searchField]
        let predicate = NSPredicate(format: "elementType IN %@ AND (identifier == %@ OR label == %@)",
                                    types.map { NSNumber(value: $0.rawValue) }, name, name)
        let hit = app.descendants(matching: .any).matching(predicate).firstMatch
        return wait(hit, "field \"\(name)\"", timeout: timeout)
    }

    /// The same field, without waiting for it (to ask whether it's on screen yet).
    func fieldIfThere(_ name: String) -> XCUIElement {
        let types: [XCUIElement.ElementType] = [.textField, .secureTextField, .textView, .searchField]
        let predicate = NSPredicate(format: "elementType IN %@ AND (identifier == %@ OR label == %@)",
                                    types.map { NSNumber(value: $0.rawValue) }, name, name)
        return app.descendants(matching: .any).matching(predicate).firstMatch
    }

    /// Waits for `element`, answering permission alerts meanwhile.
    @discardableResult
    func wait(_ element: XCUIElement, _ what: String? = nil, timeout: TimeInterval = 20,
              file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let started = Date()
        let deadline = started.addingTimeInterval(timeout)
        while Date() < deadline {
            if element.waitForExistence(timeout: min(4, max(0.5, deadline.timeIntervalSinceNow))) {
                noteSlow(started, "found \(what ?? element.description)")
                return element
            }
            handleSystemAlerts()
        }
        if handleSystemAlerts(force: true), element.waitForExistence(timeout: 5) { return element }
        fail("Timed out after \(Int(timeout)) s waiting for \(what ?? element.description)", file: file, line: line)
    }

    /// Logs anything that took over 5 s: on a fast machine each step is well under a second, so
    /// these lines show where the app (or the simulator) was slow.
    func noteSlow(_ started: Date, _ what: String) {
        let took = Date().timeIntervalSince(started)
        if took > 5 { log(String(format: "slow: %.1f s %@", took, what)) }
    }

    /// One accessibility snapshot: how long the app took to answer and how many elements it has.
    @discardableResult
    func probe(_ what: String) -> Int {
        let started = Date()
        guard let root = try? app.snapshot() else {
            log("probe \(what): no snapshot")
            return 0
        }
        var count = 0
        func walk(_ node: XCUIElementSnapshot) {
            count += 1
            for child in node.children { walk(child) }
        }
        walk(root)
        log(String(format: "probe %@: %d elements, snapshot %.1f s", what, count, Date().timeIntervalSince(started)))
        return count
    }

    /// Logs what is on screen (type, identifier, label) from one snapshot, for failure reports.
    func describeScreen(_ why: String, limit: Int = 80) {
        guard app.state == .runningForeground, let root = try? app.snapshot() else {
            log("screen (\(why)): app not answering, state \(app.state.rawValue)")
            return
        }
        var lines: [String] = []
        func walk(_ node: XCUIElementSnapshot) {
            if lines.count >= limit { return }
            if node.elementType == .keyboard {
                // Not its keys, but where it is: it can cover a button.
                lines.append("  keyboard @\(Int(node.frame.minX)),\(Int(node.frame.minY))")
                return
            }
            if !node.label.isEmpty || !node.identifier.isEmpty {
                lines.append("  \(node.elementType.rawValue) id=\(node.identifier) \"\(node.label)\" @\(Int(node.frame.minX)),\(Int(node.frame.minY))")
            }
            for child in node.children { walk(child) }
        }
        walk(root)
        log("screen (\(why)):\n" + lines.joined(separator: "\n"))
    }

    /// Identifiers and labels of the buttons on screen now, from one snapshot.
    func buttonNames() -> Set<String> {
        guard let root = try? app.snapshot() else { return [] }
        var names = Set<String>()
        func walk(_ node: XCUIElementSnapshot) {
            if node.elementType == .button {
                if !node.identifier.isEmpty { names.insert(node.identifier) }
                if !node.label.isEmpty { names.insert(node.label) }
            }
            for child in node.children { walk(child) }
        }
        walk(root)
        return names
    }

    /// On screen and enabled, from one look. `exists && isEnabled` is two, and `isEnabled` fails the
    /// test when the button goes away between them, as a first-run step does when iOS's answer moves
    /// it on by itself.
    func isThereAndEnabled(_ element: XCUIElement) -> Bool {
        guard element.exists, let now = try? element.snapshot() else { return false }
        return now.isEnabled
    }

    func exists(_ element: XCUIElement, within timeout: TimeInterval) -> Bool {
        element.waitForExistence(timeout: timeout)
    }

    /// Makes `element` tappable if it isn't: scrolls the content up a little, or by just what it
    /// needs (`dragIntoView`), then puts the keyboard away. XCTest's own tap also
    /// scrolls an element inside a scroll view into view, so a tap after this usually lands.
    /// `above`: it's near the top of the page. Far off screen an element can have no frame ({inf, inf}),
    /// so nothing says which way it is, and swiping up only went further from it.
    func reveal(_ element: XCUIElement, above: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        wait(element, file: file, line: line)
        if element.isHittable { return }
        let started = Date()
        defer { noteSlow(started, "scrolling to \(element.description)") }
        // At accessibility sizes one feed card can be four screens tall.
        let swipes = isLargeText ? 14 : 5
        for i in 0..<swipes {
            if above, i <= swipes / 2, element.frame.isEmpty {
                app.swipeDown(velocity: isLargeText ? .default : .slow)
            } else if !dragIntoView(element) {
                app.swipeUp(velocity: isLargeText ? .default : .slow)
            }
            // The faster swipe at large text keeps the list moving for a moment, and a tap on a
            // moving list only stops it: let it settle before calling the element tappable.
            if isLargeText { Thread.sleep(forTimeInterval: 0.8) }
            if element.isHittable, element.frame.midY > shownArea().area.minY {
                log("revealed \(element.description) after \(i + 1) swipes")
                return
            }
        }
        if app.keyboards.firstMatch.exists { dismissKeyboard() }
    }

    /// Where content shows: under the navigation bars, over the keyboard. XCTest calls a button under a
    /// see-through navigation bar hittable, and the tap lands on the bar.
    private func shownArea() -> (area: CGRect, keyboardUp: Bool, fields: [CGRect]) {
        let screen = app.frame
        var top: CGFloat = 60
        var bottom = screen.maxY - 100
        var keyboardUp = false
        var fields: [CGRect] = []
        func walk(_ node: XCUIElementSnapshot) {
            switch node.elementType {
            case .keyboard:
                keyboardUp = true
                // The suggestions bar is on top of the keys.
                bottom = min(bottom, node.frame.minY - 50)
            case .navigationBar:
                top = max(top, node.frame.maxY)
            case .textField, .secureTextField, .textView, .searchField:
                fields.append(node.frame)
            default:
                for child in node.children { walk(child) }
            }
        }
        if let root = try? app.snapshot() { walk(root) }
        // The slim profile card sits over the top of the page: a drag that starts on it goes
        // back to the top and never moves the tabs.
        let pin = app.buttons["profile.header.pinned"]
        if pin.exists { top = max(top, pin.frame.maxY + 8) }
        return (CGRect(x: 0, y: top, width: screen.width, height: max(0, bottom - top)), keyboardUp, fields)
    }

    /// Drags an element to the middle of what shows, by as much as that needs and without a flick (slow:
    /// a faster drag coasts on after it lifts, however long it holds still first). For
    /// where `swipeUp` can't: an element a swipe threw past the top or left under the navigation bar
    /// (another one only takes it further), and any element while the keyboard is up (a swipe that
    /// starts on the field being typed in moves its cursor and scrolls nothing, and one that starts
    /// beside it throws a short page past the button). False otherwise.
    private func dragIntoView(_ element: XCUIElement) -> Bool {
        let frame = element.frame
        let (area, keyboardUp, fields) = shownArea()
        guard !frame.isEmpty, area.height > 160,
              keyboardUp || frame.midY < area.minY + area.height * 0.4 else { return false }
        let wanted = area.midY - frame.midY
        // From the end with the most room, clear of any field.
        let spots = stride(from: area.minY + 20, through: area.maxY - 20, by: 20)
            .filter { y in !fields.contains { $0.insetBy(dx: 0, dy: -10).contains(CGPoint(x: area.midX, y: y)) } }
        guard let from = wanted > 0 ? spots.first : spots.last else { return false }
        let to = min(area.maxY - 10, max(area.minY + 10, from + wanted))
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: area.midX, dy: from))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: area.midX, dy: to)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        log("dragged from \(Int(from)) to \(Int(to)): it was at \(Int(frame.midY)), and \(Int(area.minY)) to \(Int(area.maxY)) shows")
        return true
    }

    func tap(_ element: XCUIElement, _ what: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        reveal(element, file: file, line: line)
        // Read the name before tapping: the tap may take the element away.
        let name = what ?? (element.label.isEmpty ? element.identifier : element.label)
        element.tap()
        log("tap \(name)")
    }

    /// For controls that animate in (the ranking cards): waits a moment for the transition to end
    /// instead of scrolling, then taps the middle of the control.
    func tapWhenSettled(_ element: XCUIElement, _ what: String) {
        wait(element)
        for _ in 0..<6 where !element.isHittable { Thread.sleep(forTimeInterval: 0.5) }
        if element.isHittable {
            element.tap()
        } else {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            log("(coordinate tap: not hittable after 3 s)")
        }
        log("tap \(what)")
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
        // A page that just closed may be taking it away already: then there's no key left to tap.
        if app.keyboards.firstMatch.waitForNonExistence(timeout: 1) { return }
        for key in ["Done", "done", "Return", "return"] where app.keyboards.buttons[key].exists {
            app.keyboards.buttons[key].tap()
            // Gone before anything else looks: a second call found it half away and tapped a key that had left.
            _ = app.keyboards.firstMatch.waitForNonExistence(timeout: 3)
            return
        }
        app.swipeDown(velocity: .fast)
    }

    // MARK: App steps every journey uses

    func goToTab(_ tab: String) {
        // Scrolled down, the nav folds to the sun and the tab you're on (OrbitCollapse): open it.
        if !button("tab.\(tab)").exists {
            let folded = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@",
                                                          "tab.", "all tabs")).firstMatch
            if folded.exists { tap(folded, "open the folded nav") }
        }
        tap(button("tab.\(tab)"), "tab \(tab)")
    }

    /// Scrolls up until `element` is on screen. For lazy lists, where a row far down isn't in the
    /// accessibility tree until it scrolls near the screen, so `wait` alone can't find it.
    func scrollTo(_ element: XCUIElement, _ what: String, swipes: Int = 16,
                  file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<swipes {
            if element.exists && element.isHittable { return }
            app.swipeUp(velocity: .slow)
        }
        wait(element, what, timeout: 5, file: file, line: line)
    }

    /// A night's row in Profile's "Your nights" list ("Number 2, Rooftop and ramen, …"). The #1
    /// night has no row: it is the card above the list (`profileHeroCard`).
    func profileNightRow(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "Number ", title)).firstMatch
    }

    /// Profile's "Your #1 night" card, if it is the night titled `title` ("#1 night of 9. Offline night. …").
    func profileHeroCard(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "#1 night of", title)).firstMatch
    }

    /// Profile v2: scrolls until the Nights tab can be tapped. It waits on Nights itself: at
    /// accessibility sizes the tabs stack, and Gallery (the bottom one) clears the slim header
    /// card while Nights is still under it. Nights below the middle of the screen is further down
    /// the page; otherwise it is above, or under that card. No sheet may be open (a swipe down
    /// would close it).
    func scrollToProfileNightsTab() {
        let nights = button("Nights")
        for _ in 0..<16 {
            if nightsTabIsTappable(nights) { return }
            let frame = nights.exists ? nights.frame : .zero
            if !nights.exists || frame.isEmpty || frame.midY > app.frame.midY {
                app.swipeUp(velocity: .slow)
            } else {
                // Under the slim card, or just above the fold: pull the page down from the
                // middle, clear of the card (a drag that starts on the card only taps it).
                pullProfilePageDown()
            }
        }
    }

    /// Nights is on screen, hittable, and not under the slim profile card.
    private func nightsTabIsTappable(_ nights: XCUIElement) -> Bool {
        guard nights.exists, nights.isHittable else { return false }
        let pin = app.buttons["profile.header.pinned"]
        guard pin.exists else { return true }
        return nights.frame.minY >= pin.frame.maxY - 1
    }

    /// Scrolls Profile back up a little, from below the slim header card.
    private func pullProfilePageDown() {
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let midX = app.frame.midX
        let from = app.frame.height * 0.48
        let to = min(app.frame.height * 0.72, from + 160)
        origin.withOffset(CGVector(dx: midX, dy: from))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: midX, dy: to)),
                   withVelocity: .slow, thenHoldForDuration: 0.25)
        log("pulled Profile down so Nights clears the slim header")
    }

    /// From Profile: opens Edit night on the night titled `title`. The #1 night is the card at the
    /// top: it opens the night's page, whose ••• has Edit night too. Every other night is a row in
    /// Your nights below it, with Edit night on a long press (NightsView `simpleRows`).
    func editNightFromProfile(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        // Profile v2 (People · Nights · Gallery): the #1 card ("#1 all time, <month>: <title>"), a
        // Lately card or the calendar's day ("<date>: <title>"); each opens the night's page.
        let gallery = app.buttons.matching(NSPredicate(format: "label == %@", "Gallery")).firstMatch
        if exists(gallery, within: 3) {
            // To the tabs, then down the page as the tap needs.
            scrollToProfileNightsTab()
            tap(button("Nights"), "Profile's Nights tab", file: file, line: line)
            let day = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                                       ": ", title)).firstMatch
            // At large text the tabs pin over a third of the screen: not a card whose middle is behind them.
            if isLargeText {
                wait(day, "\(title) on the Nights tab", file: file, line: line)
                bringClearOfProfileHeader(day, file: file, line: line)
            }
            tap(day, "\(title) on the Nights tab", file: file, line: line)
            tap(wait(button("More"), "the night page's •••", file: file, line: line), "•••", file: file, line: line)
            tap(button("Edit night"), "Edit night on \(title)", file: file, line: line)
            return
        }
        let hero = profileHeroCard(title)
        if exists(hero, within: 5) {
            // Back up to the card (a swipe down here scrolls Profile; no sheet is open).
            for _ in 0..<12 where !hero.isHittable { app.swipeDown(velocity: .fast) }
            tap(hero, "the #1 night's card (\(title))", file: file, line: line)
            tap(wait(button("More"), "the night page's •••", file: file, line: line), "•••", file: file, line: line)
            tap(button("Edit night"), "Edit night on \(title)", file: file, line: line)
            return
        }
        let row = profileNightRow(title)
        scrollTo(row, "\(title) in Your nights", file: file, line: line)
        row.press(forDuration: 1.2)
        log("long press \(title)")
        tap(button("Edit night"), "Edit night on \(title)", file: file, line: line)
    }

    /// From Profile, the night's own page: the #1 card, or its row in Your nights. On Profile v2
    /// (People · Nights · Gallery) the Nights tab's #1 card, a Lately card or the calendar's day
    /// ("Dec 17, 2026: West Village crawl") opens it.
    /// At accessibility sizes XCTest can call a partly covered card hittable while its middle is
    /// under Profile's pinned header. Tapping that header goes back to the top of Profile.
    private func clearProfileHeader(for night: XCUIElement) {
        wait(night, "the night on Profile's Nights")
        let origin = app.coordinate(withNormalizedOffset: .zero)
        for attempt in 0...8 {
            let frame = night.frame
            let valid = !frame.isEmpty && frame.midY.isFinite
            var top: CGFloat = 60
            let pin = app.buttons["profile.header.pinned"]
            if pin.exists { top = max(top, pin.frame.maxY + 8) }
            // People, Nights and Gallery stack at accessibility sizes and stick under the header.
            let gallery = app.buttons.matching(NSPredicate(format: "label == %@", "Gallery")).firstMatch
            if gallery.exists {
                let g = gallery.frame
                if !g.isEmpty && g.maxY.isFinite && g.maxY < app.frame.midY {
                    top = max(top, g.maxY + 8)
                }
            }
            let bottom = app.frame.maxY - 164
            if valid && frame.midY > top && frame.midY < bottom {
                log("the night's middle clears Profile's header: \(Int(frame.midY))")
                return
            }
            if attempt == 8 { break }
            let down = valid && frame.midY <= top
            let from = app.frame.height * (down ? 0.48 : 0.70)
            let wanted = valid ? abs((top + bottom) / 2 - frame.midY) : 160
            let move = max(80, min(200, wanted))
            let to = from + (down ? move : -move)
            origin.withOffset(CGVector(dx: app.frame.midX, dy: from))
                .press(forDuration: 0.05,
                       thenDragTo: origin.withOffset(CGVector(dx: app.frame.midX, dy: to)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
            Thread.sleep(forTimeInterval: 0.8)
        }
        fail("The night's middle stayed under Profile's header or navigation")
    }

    func openNightFromProfile(_ title: String, clearingHeader: Bool = false) {
        let gallery = app.buttons.matching(NSPredicate(format: "label == %@", "Gallery")).firstMatch
        if exists(gallery, within: 3) {
            scrollToProfileNightsTab()
            tap(button("Nights"), "Profile's Nights tab")
            let day = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                                       ": ", title)).firstMatch
            if clearingHeader { clearProfileHeader(for: day) }
            tap(day, "\(title) on Profile's Nights")
            return
        }
        let hero = profileHeroCard(title)
        if exists(hero, within: 5) {
            for _ in 0..<12 where !hero.isHittable { app.swipeDown(velocity: .fast) }
            tap(hero, "the #1 night's card (\(title))")
            return
        }
        let row = profileNightRow(title)
        scrollTo(row, "\(title) in Your nights")
        tap(row, "\(title) in Your nights")
    }

    /// The three short screens of adding a night: where you went, who was there, its name.
    enum NightStep: Int { case places = 1, people, name }

    /// The one that's up. Nil anywhere else.
    private func nightStep() -> NightStep? {
        if fieldIfThere("night.name").exists { return .name }
        if button("who.search").exists { return .people }
        return button("log.addAStop").exists ? .places : nil
    }

    /// Goes there with Next and Back, as a person would.
    func goToNightStep(_ step: NightStep, file: StaticString = #filePath, line: UInt = #line) {
        dismissKeyboard()
        for _ in 0..<4 {
            let deadline = Date().addingTimeInterval(20)
            var up = nightStep()
            while up == nil && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.5)
                up = nightStep()
            }
            guard let up else { break }
            if up == step { return }
            let next = up.rawValue < step.rawValue
            let way = button(next ? "log.next" : "Back")
            reveal(way, above: !next, file: file, line: line)
            tapWhenSettled(way, next ? "Next" : "Back")
        }
        fail("Never got to step \(step.rawValue) of adding a night", file: file, line: line)
    }

    /// Names the night, on its own screen.
    func nameNight(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        goToNightStep(.name, file: file, line: line)
        type(name, into: field("night.name"))
        dismissKeyboard()
    }

    /// Rank it, on the last screen. While a stop's place is still being looked up it says so and stays.
    func tapRankIt(file: StaticString = #filePath, line: UInt = #line) {
        goToNightStep(.name, file: file, line: line)
        let rank = button("Rank it")
        reveal(rank, file: file, line: line)
        let deadline = Date().addingTimeInterval(20)
        repeat {
            tapWhenSettled(rank, "Rank it")
            Thread.sleep(forTimeInterval: 1)
        } while rank.exists && Date() < deadline
        XCTAssertFalse(rank.exists, "Rank it didn't go on to ranking", file: file, line: line)
    }

    /// Adds a typed stop on the first screen.
    func addStop(_ name: String) {
        // Log a night v2: the search is in "Add a place".
        if !exists(fieldIfThere("log.stopSearch"), within: 2) {
            goToNightStep(.places)
            tap(wait(button("log.addAStop"), "Add a place"), "Add a place")
        }
        let search = field("log.stopSearch")
        type(name, into: search)
        // The + names what the box holds ("Add Dante as a stop"). On a slow runner the keyboard can
        // lose the last keys while the suggestions appear (run 50242428411 added "Da"), so type it
        // again into the cleared box before adding. The stop must still be exactly `name`.
        let add = app.buttons.matching(NSPredicate(format: "label == %@", "Add \(name) as a stop")).firstMatch
        if !exists(add, within: 3) {
            log("search box doesn't hold \"\(name)\" yet; typing it again")
            type(name, into: search, clearing: true)
        }
        tap(wait(add, "+ for \(name) in the search box"), "add stop \(name)")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "Stop ", name)).firstMatch
        wait(row, "stop \(name) on the night")
    }

    /// Answers ranking the way someone with opinions does: a gut take on each stop and the night,
    /// then picks between two nights, until `isDone` says so (given the buttons on screen).
    /// One snapshot per answer. Works on both ranking UIs: a logged night's (RankFun.swift: gut
    /// takes, the showdown, face-offs, with nothing to tap between places) and the
    /// bucket-then-compare one (RevealStep.swift: suggested past nights, re-rank). Both carry the
    /// same `rank.bucket.*` / `rank.compare.*` identifiers.
    func rankUntil(_ isDone: (Set<String>) -> Bool, timeout: TimeInterval = 240, preferNew: Bool = true) {
        let deadline = Date().addingTimeInterval(timeout)
        var answers = 0
        while Date() < deadline {
            let names = buttonNames()
            if isDone(names) {
                log("ranking done after \(answers) answers")
                return
            }
            if names.contains("rank.bucket.loved") {
                let pick = answers % 4 == 3 ? "rank.bucket.fine" : "rank.bucket.loved"
                // The snapshot can catch the last card on its way out: let the transition end,
                // and if the card is gone, look again.
                Thread.sleep(forTimeInterval: 0.6)
                guard exists(button(pick), within: 3) else { continue }
                tapWhenSettled(button(pick), "gut take \(pick)")
                answers += 1
            } else if names.contains("rank.compare.new") && names.contains("rank.compare.other") {
                let pick = (preferNew || answers % 3 == 0) ? "rank.compare.new" : "rank.compare.other"
                Thread.sleep(forTimeInterval: 0.6)
                guard exists(button(pick), within: 3) else { continue }
                tapWhenSettled(button(pick), "compare \(pick)")
                answers += 1
            } else {
                handleSystemAlerts()
                Thread.sleep(forTimeInterval: 1)
            }
        }
        fail("Ranking didn't finish within \(Int(timeout)) s")
    }

    /// The add flow after the details: ranking, then the one page after it.
    func rankAndReveal(file: StaticString = #filePath, line: UInt = #line) -> String {
        goToNightStep(.name, file: file, line: line)
        // A night isn't ranked without a name (Dec 28 2026).
        let name = field("night.name")
        let value = name.value as? String ?? ""
        if value.isEmpty || value == "Type a name" { type("A night out", into: name) }
        dismissKeyboard()
        tapRankIt(file: file, line: line)
        rankUntil({ $0.contains("reveal.done") })
        let rank = wait(element("reveal.rank"), "the reveal's rank")
        log("reveal: \(rank.label)")
        return rank.label
    }

    /// Done on the page after ranking: it closes the flow. The night's page asked who was there, so nothing
    /// asks again; a new tier of your web can have its own page first.
    func closeReveal(file: StaticString = #filePath, line: UInt = #line) {
        let done = wait(button("reveal.done"), "the page after ranking", timeout: 20, file: file, line: line)
        reveal(done, file: file, line: line)
        tap(done, "Done on the page after ranking", file: file, line: line)
        closeRankMoment(file: file, line: line)
        XCTAssertFalse(button("who.done").exists, "Who was there? was on the night's page", file: file, line: line)
        if exists(button("always.continue"), within: 3) { passAlwaysPage(file: file, line: line) }
    }

    /// The page about Always and motion, once ever, after the first night (`AlwaysLocationPage`). Its
    /// Continue closes the flow and brings iOS's prompts up over the app one after the other, so both
    /// are answered here, or the next tap would land on a prompt. Ends after a few quiet seconds: iOS
    /// may ask only one, or neither.
    func passAlwaysPage(file: StaticString = #filePath, line: UInt = #line) {
        tap(button("always.continue"), "Continue on the page about Always", file: file, line: line)
        let end = Date().addingTimeInterval(25)
        var quietSince = Date()
        while Date() < end, Date().timeIntervalSince(quietSince) < 5 {
            if handleSystemAlerts(force: true) { quietSince = Date() }
            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    /// Launch 1.1: a new tier of your web (#363, "It\u{2019}s a table now") shows once, on its own
    /// page after the one after ranking, with one Done. Most nights have none.
    func closeRankMoment(file: StaticString = #filePath, line: UInt = #line) {
        let done = button("moment.done")
        if exists(done, within: 4) {
            tap(done, "Done on the new tier's page", file: file, line: line)
        }
    }

    /// Find, on "Who was there?", the second screen: the full search (people you follow, past nights,
    /// contacts). Its Save or Cancel comes back to the page.
    /// Already on the search (a second person added in a row): nothing to open.
    func openWhoSearch(file: StaticString = #filePath, line: UInt = #line) {
        if exists(fieldIfThere("Search people"), within: 2) { return }
        goToNightStep(.people, file: file, line: line)
        let search = wait(button("who.search"), "Find", timeout: 20, file: file, line: line)
        reveal(search, file: file, line: line)
        tap(search, "Find", file: file, line: line)
        _ = field("Search people")
    }
}
