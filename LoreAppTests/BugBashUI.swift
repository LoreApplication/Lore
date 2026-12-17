import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

// Bug bash harness, part 2: drive real screens in a real window.
//
// Each screen is a UIHostingController in its own key window, phone sized (393 x 852 pt,
// light), like ScreenSnapshotTests on the UI preview branch. Buttons are pressed through the
// accessibility tree (`accessibilityActivate()`, what VoiceOver's double tap does), text is
// typed into the UITextField behind a SwiftUI TextField with `insertText`, and every step can
// write a PNG. Findings and step logs go to BugBash/report.json and report.md next to the PNGs.

enum BB {
    static let phone = CGSize(width: 393, height: 852)

    static let outDir: URL = {
        var url = URL(fileURLWithPath: #filePath)
        url.deleteLastPathComponent()   // BugBashUI.swift
        url.deleteLastPathComponent()   // LoreAppTests
        return url.appendingPathComponent("BugBash", isDirectory: true)
    }()

    static func spin(_ t: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }

    /// Runs the main run loop until `cond` is true or `timeout` passes. True if it came true.
    @discardableResult
    static func wait(_ timeout: TimeInterval = 6, _ cond: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if cond() { return true }
            spin(0.05)
        }
        return cond()
    }

    /// SwiftUI only builds its accessibility tree while the accessibility runtime is on.
    static let accessibilityOn: Bool = {
        guard let handle = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let symbol = dlsym(handle, "_AXSApplicationAccessibilitySetEnabled") else { return false }
        typealias SetEnabled = @convention(c) (Int32) -> Void
        unsafeBitCast(symbol, to: SetEnabled.self)(1)
        return true
    }()
}

final class BBSizeBox: ObservableObject { @Published var size: DynamicTypeSize = .large }
final class BBFlag: ObservableObject { @Published var on = true }

struct BBRoot: View {
    @ObservedObject var box: BBSizeBox
    let content: AnyView
    var body: some View { content.environment(\.dynamicTypeSize, box.size) }
}

struct BBElement {
    let label: String
    let value: String
    let frame: CGRect
    let traits: UIAccessibilityTraits
    let object: NSObject
    var isButton: Bool { traits.contains(.button) || traits.contains(.link) }
}

enum BBTap: String { case ok, notFound = "not found", disabled, failed = "activate returned false" }

@MainActor
final class BBScreen {
    let window: UIWindow
    let host: UIHostingController<BBRoot>
    let box: BBSizeBox
    private var closed = false

    init<V: View>(_ view: V, height: CGFloat = BB.phone.height) {
        _ = BB.accessibilityOn
        let b = BBSizeBox()
        box = b
        host = UIHostingController(rootView: BBRoot(box: b, content: AnyView(view)))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: BB.phone.width, height: height)
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        BB.spin(0.8)
    }

    func close() {
        guard !closed else { return }
        closed = true
        window.endEditing(true)
        if host.presentedViewController != nil { host.dismiss(animated: false) }
        BB.spin(0.2)
        window.isHidden = true
        window.rootViewController = nil
    }

    // MARK: Reading

    private var topController: UIViewController {
        var top: UIViewController = host
        while let p = top.presentedViewController, !p.isBeingDismissed { top = p }
        return top
    }

    var isPresentingSomething: Bool { host.presentedViewController != nil }

    /// Leaf accessibility elements with a label or value. `all` walks the whole window;
    /// otherwise only the topmost presented screen (a sheet or dialog in front).
    func elements(all: Bool = false) -> [BBElement] {
        var out: [BBElement] = []
        func visit(_ o: NSObject, _ depth: Int) {
            guard depth < 90 else { return }
            if let v = o as? UIView, v.isHidden || v.alpha < 0.01 { return }
            if let kids = o.accessibilityElements as? [NSObject], !kids.isEmpty {
                for k in kids { visit(k, depth + 1) }
                return
            }
            let n = o.accessibilityElementCount()
            if n != NSNotFound, n > 0 {
                for i in 0..<n { if let k = o.accessibilityElement(at: i) as? NSObject { visit(k, depth + 1) } }
                return
            }
            if let v = o as? UIView, !v.isAccessibilityElement {
                for s in v.subviews { visit(s, depth + 1) }
                return
            }
            let label = (o.accessibilityLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let value = (o.accessibilityValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !label.isEmpty || !value.isEmpty {
                out.append(BBElement(label: label, value: value, frame: o.accessibilityFrame,
                                     traits: o.accessibilityTraits, object: o))
            }
        }
        let top = topController
        visit(all || top === host ? window : (top.view ?? window), 0)
        return out
    }

    /// Every label and value on screen, plus the text in text fields.
    func texts() -> [String] {
        elements(all: true).flatMap { [$0.label, $0.value] }.filter { !$0.isEmpty }
            + textInputs(all: true).compactMap { ($0 as? UITextField)?.text ?? ($0 as? UITextView)?.text }
    }

    /// Whether `text` is anywhere on screen, scrolling down to look when it isn't in view.
    /// The scroll position is put back afterwards.
    func has(_ text: String) -> Bool {
        if texts().contains(where: { $0.contains(text) }) { return true }
        let saved = scrollViews().map { ($0, $0.contentOffset) }
        guard !saved.isEmpty else { return false }
        let found = scrollUntil { self.texts().contains { $0.contains(text) } }
        for (sv, o) in saved { sv.setContentOffset(o, animated: false) }
        BB.spin(0.1)
        return found
    }

    /// The first labels on screen, for a finding's "actual".
    func summary(_ max: Int = 30) -> String {
        var seen = Set<String>()
        let labels = texts().filter { seen.insert($0).inserted }
        return "Screen shows: " + labels.prefix(max).map { "\"\($0)\"" }.joined(separator: ", ")
    }

    func isDisabled(_ label: String) -> Bool? {
        guard let e = find(label, exact: true).first ?? find(label, exact: false).first else { return nil }
        return e.traits.contains(.notEnabled)
    }

    private func find(_ label: String, exact: Bool) -> [BBElement] {
        var els = elements()
        if !els.contains(where: { $0.label.contains(label) }) { els = elements(all: true) }
        let exactHits = els.filter { $0.label == label }
        let prefixHits = els.filter { $0.label != label && $0.label.hasPrefix(label) }
        let containsHits = els.filter { !$0.label.hasPrefix(label) && $0.label.contains(label) }
        let hits = exact ? exactHits : exactHits + prefixHits + containsHits
        return hits.filter { $0.isButton } + hits.filter { !$0.isButton }
    }

    // MARK: Acting

    @discardableResult
    func tap(_ label: String, exact: Bool = false, index: Int = 0) -> BBTap {
        if tapAlertAction(label) { return .ok }
        var hits = find(label, exact: exact)
        if hits.count <= index, scrollUntil({ self.find(label, exact: exact).count > index }) {
            hits = find(label, exact: exact)
        }
        guard hits.count > index else { return .notFound }
        let r = activate(hits[index])
        if r != .ok, tapAlertAction(label) { return .ok }
        return r
    }

    @discardableResult
    func tap(where match: (BBElement) -> Bool) -> BBTap {
        var hit = elements().first(where: match) ?? elements(all: true).first(where: match)
        if hit == nil, scrollUntil({ self.elements().contains(where: match) }) { hit = elements().first(where: match) }
        guard let found = hit else { return .notFound }
        return activate(found)
    }

    /// A confirmation dialog or alert in front: runs the action with this title the way a tap
    /// would (UIAlertController actions don't always answer accessibilityActivate in tests).
    func tapAlertAction(_ title: String) -> Bool {
        guard let alert = topController as? UIAlertController,
              let action = alert.actions.first(where: { $0.title == title }) else { return false }
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        guard let block = action.value(forKey: "handler") else { return false }
        let handler = unsafeBitCast(block as AnyObject, to: Handler.self)
        alert.dismiss(animated: false) { handler(action) }
        BB.spin(0.6)
        return true
    }

    /// Vertical scroll views on the front screen that have content below their edge.
    private func scrollViews() -> [UIScrollView] {
        var out: [UIScrollView] = []
        func visit(_ v: UIView) {
            if v.isHidden { return }
            if let sv = v as? UIScrollView, sv.contentSize.height > sv.bounds.height + 1,
               sv.contentSize.width <= sv.bounds.width + 1 { out.append(sv) }
            v.subviews.forEach(visit)
        }
        visit(topController.view ?? window)
        return out
    }

    /// Scrolls each scroll view down a page at a time until `cond` holds. Leaves it there.
    @discardableResult
    func scrollUntil(_ cond: () -> Bool) -> Bool {
        for sv in scrollViews() {
            let maxY = max(0, sv.contentSize.height + sv.adjustedContentInset.bottom - sv.bounds.height)
            var y = -sv.adjustedContentInset.top
            sv.setContentOffset(CGPoint(x: 0, y: y), animated: false)
            BB.spin(0.2)
            if cond() { return true }
            while y < maxY {
                y = min(maxY, y + sv.bounds.height * 0.7)
                sv.setContentOffset(CGPoint(x: 0, y: y), animated: false)
                BB.spin(0.25)
                if cond() { return true }
            }
            sv.setContentOffset(CGPoint(x: 0, y: -sv.adjustedContentInset.top), animated: false)
            BB.spin(0.1)
        }
        return false
    }

    func scrollToTop() {
        for sv in scrollViews() { sv.setContentOffset(CGPoint(x: 0, y: -sv.adjustedContentInset.top), animated: false) }
        BB.spin(0.2)
    }

    private func activate(_ e: BBElement) -> BBTap {
        if e.traits.contains(.notEnabled) { return .disabled }
        var ok = e.object.accessibilityActivate()
        if !ok, let c = e.object as? UIControl { c.sendActions(for: .touchUpInside); ok = true }
        BB.spin(0.5)
        return ok ? .ok : .failed
    }

    func textInputs(all: Bool = false) -> [UIView] {
        var out: [UIView] = []
        func visit(_ v: UIView) {
            if v.isHidden { return }
            if v is UITextField || v is UITextView { out.append(v); return }
            v.subviews.forEach(visit)
        }
        let top = topController
        visit(all || top === host ? window : (top.view ?? window))
        return out.sorted { $0.convert($0.bounds, to: nil).minY < $1.convert($1.bounds, to: nil).minY }
    }

    /// The field whose placeholder or accessibility label contains `key`. "#secure" is the first
    /// secure field; "#n" (a number) is the n-th field from the top.
    func field(_ key: String) -> UIView? {
        let fields = textInputs()
        if key == "#secure" { return fields.first { ($0 as? UITextField)?.isSecureTextEntry == true } }
        if key.hasPrefix("#"), let n = Int(key.dropFirst()) { return fields.indices.contains(n) ? fields[n] : nil }
        if let direct = fields.first(where: { v in
            let tf = v as? UITextField
            let ph = tf?.placeholder ?? tf?.attributedPlaceholder?.string ?? ""
            return (!ph.isEmpty && ph.contains(key)) || (v.accessibilityLabel ?? "").contains(key)
        }) { return direct }
        // AppTextField draws its placeholder itself (prompt: Text("")) and puts the placeholder
        // on the SwiftUI accessibility node: find that node, then the text view under it.
        let nodes = elements().filter { $0.label.contains(key) || $0.value.contains(key) }
        for node in nodes {
            let c = CGPoint(x: node.frame.midX, y: node.frame.midY)
            let frames = fields.map { ($0, $0.convert($0.bounds, to: nil)) }
            if let hit = frames.first(where: { $0.1.insetBy(dx: -4, dy: -8).contains(c) }) { return hit.0 }
            if let near = frames.min(by: { abs($0.1.midY - c.y) < abs($1.1.midY - c.y) }), abs(near.1.midY - c.y) < 40 {
                return near.0
            }
        }
        return nil
    }

    func fieldText(_ key: String) -> String? {
        guard let v = field(key) else { return nil }
        return (v as? UITextField)?.text ?? (v as? UITextView)?.text
    }

    /// Replaces the field's text the way the keyboard would. True when the field shows `text` after.
    @discardableResult
    func type(_ text: String, into key: String) -> Bool {
        guard let v = field(key) else { return false }
        window.makeKey()
        if let tf = v as? UITextField {
            _ = tf.becomeFirstResponder()
            BB.spin(0.15)
            if let r = tf.textRange(from: tf.beginningOfDocument, to: tf.endOfDocument) { tf.selectedTextRange = r }
            if !(tf.text ?? "").isEmpty { tf.deleteBackward() }
            tf.insertText(text)
            tf.sendActions(for: .editingChanged)
            BB.spin(0.3)
            _ = tf.resignFirstResponder()
            BB.spin(0.2)
            return tf.text == text
        }
        if let tv = v as? UITextView {
            _ = tv.becomeFirstResponder()
            BB.spin(0.15)
            tv.selectAll(nil)
            if !(tv.text ?? "").isEmpty { tv.deleteBackward() }
            tv.insertText(text)
            BB.spin(0.3)
            _ = tv.resignFirstResponder()
            return tv.text == text
        }
        return false
    }

    // MARK: Pictures

    @discardableResult
    func snapshot(_ name: String) -> String {
        BB.spin(0.3)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let safe = String(name.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "-" })
        let file = "\(safe).png"
        try? FileManager.default.createDirectory(at: BB.outDir, withIntermediateDirectories: true)
        if let png = image.pngData() { try? png.write(to: BB.outDir.appendingPathComponent(file)) }
        BBReport.shared.screenshots.append(file)
        return file
    }

    /// The same screen at accessibility text size 3 (AX3), then back to standard.
    @discardableResult
    func snapshotAX3(_ name: String) -> String {
        box.size = .accessibility3
        BB.spin(0.9)
        let file = snapshot(name + "-ax3")
        box.size = .large
        BB.spin(0.6)
        return file
    }
}

// MARK: - Report

struct BBFinding: Codable {
    var id: String
    var flow: String
    var title: String
    var steps: [String]
    var expected: String
    var actual: String
    var screenshot: String?
    var severity: String
    /// How sure the harness is that this is an app bug and not a harness artifact.
    var realBugConfidence: String
    var note: String
}

struct BBStepLog: Codable {
    var flow: String
    var step: String
    var result: String
    var screenshot: String?
}

@MainActor
final class BBReport {
    static let shared = BBReport()
    var findings: [BBFinding] = []
    var steps: [BBStepLog] = []
    var harnessNotes: [String] = []
    var screenshots: [String] = []
    var flowsRun: [String] = []
    private var unhandledEarlier: [String] = []

    /// Picks up the report an earlier test process wrote, so a crash and relaunch (xcodebuild
    /// restarts the remaining tests) keeps what was found before it.
    private init() {
        let url = BB.outDir.appendingPathComponent("report.json")
        guard let data = try? Data(contentsOf: url), let old = try? JSONDecoder().decode(Out.self, from: data) else { return }
        findings = old.findings
        steps = old.steps
        harnessNotes = old.harnessNotes + ["(report continued in a new test process: the previous one ended early, see the step log)"]
        screenshots = old.screenshots
        flowsRun = old.flowsRun
        unhandledEarlier = old.unhandledByFake
    }

    struct Out: Codable {
        var generatedAt: String
        var flowsRun: [String]
        var findings: [BBFinding]
        var harnessNotes: [String]
        var unhandledByFake: [String]
        var screenshots: [String]
        var steps: [BBStepLog]
    }

    func write() {
        try? FileManager.default.createDirectory(at: BB.outDir, withIntermediateDirectories: true)
        let out = Out(generatedAt: ISO8601DateFormatter().string(from: Date()), flowsRun: flowsRun, findings: findings,
                      harnessNotes: harnessNotes, unhandledByFake: Array(Set(BBFake.shared.unhandledSnapshot + unhandledEarlier)).sorted(),
                      screenshots: screenshots, steps: steps)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(out) { try? data.write(to: BB.outDir.appendingPathComponent("report.json")) }

        var md = "# Lore bug bash report\n\nGenerated \(out.generatedAt). Flows run: \(flowsRun.joined(separator: ", ")).\n\n"
        md += "Every request went to the in-memory fake backend (BugBashFakeBackend.swift); nothing reached Supabase.\n\n"
        md += "## Findings (\(findings.count))\n\n"
        for f in findings {
            md += "### \(f.id): \(f.title)\n\n- Flow: \(f.flow)\n- Severity guess: \(f.severity)\n- Real-bug confidence: \(f.realBugConfidence)\n"
            if let s = f.screenshot { md += "- Screenshot: `\(s)`\n" }
            md += "- Steps:\n" + f.steps.enumerated().map { "  \($0.offset + 1). \($0.element)" }.joined(separator: "\n") + "\n"
            md += "- Expected: \(f.expected)\n- Actual: \(f.actual)\n"
            if !f.note.isEmpty { md += "- Note: \(f.note)\n" }
            md += "\n"
        }
        md += "## Harness notes (\(harnessNotes.count))\n\n" + harnessNotes.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
        md += "## Requests the fake didn't know\n\n" + out.unhandledByFake.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
        md += "## Step log\n\n| Flow | Step | Result | Screenshot |\n|---|---|---|---|\n"
        for s in steps {
            let step = s.step.replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ")
            md += "| \(s.flow) | \(step) | \(s.result) | \(s.screenshot ?? "") |\n"
        }
        try? md.write(to: BB.outDir.appendingPathComponent("report.md"), atomically: true, encoding: .utf8)
    }
}

/// One flow's running record: the steps taken so far, screenshots, checks and findings.
@MainActor
final class BBFlow {
    let name: String
    private(set) var steps: [String] = []
    private var shotCount = 0
    private(set) var lastShot: String?

    init(_ name: String) {
        self.name = name
        BBReport.shared.flowsRun.append(name)
        BBReport.shared.write()
    }

    func step(_ s: String) {
        steps.append(s)
        BBReport.shared.steps.append(BBStepLog(flow: name, step: s, result: "done", screenshot: nil))
    }

    @discardableResult
    func shot(_ s: BBScreen, _ label: String, ax3: Bool = false) -> String {
        shotCount += 1
        let base = "\(name)-\(String(format: "%02d", shotCount))-\(label)"
        let file = s.snapshot(base)
        lastShot = file
        var log = "Screenshot \(file)"
        if ax3 { log += ", " + s.snapshotAX3(base) }
        BBReport.shared.steps.append(BBStepLog(flow: name, step: log, result: "shot", screenshot: file))
        return file
    }

    /// Records a check. A failed one becomes a finding with the steps so far.
    @discardableResult
    func expect(_ ok: Bool, _ title: String, expected: String, actual: String, severity: String = "medium",
                confidence: String = "high", note: String = "", shot: String? = nil) -> Bool {
        BBReport.shared.steps.append(BBStepLog(flow: name, step: "Check: \(title)", result: ok ? "ok" : "FINDING",
                                               screenshot: shot ?? lastShot))
        if !ok {
            let id = "BB-\(String(format: "%02d", BBReport.shared.findings.count + 1))"
            BBReport.shared.findings.append(BBFinding(id: id, flow: name, title: title, steps: steps, expected: expected,
                                                      actual: actual, screenshot: shot ?? lastShot, severity: severity,
                                                      realBugConfidence: confidence, note: note))
            BBReport.shared.write()
        }
        return ok
    }

    func harness(_ note: String) {
        BBReport.shared.harnessNotes.append("[\(name)] \(note)")
        BBReport.shared.steps.append(BBStepLog(flow: name, step: "Harness: \(note)", result: "harness", screenshot: nil))
        BBReport.shared.write()
    }

    @discardableResult
    func tap(_ s: BBScreen, _ label: String, exact: Bool = false, index: Int = 0) -> Bool {
        step("Tap \"\(label)\"")
        let r = s.tap(label, exact: exact, index: index)
        if r != .ok { harness("couldn't tap \"\(label)\" (\(r.rawValue)). \(s.summary(20))") }
        return r == .ok
    }

    @discardableResult
    func type(_ s: BBScreen, _ text: String, into key: String, what: String) -> Bool {
        step("Type \"\(text)\" into \(what)")
        let ok = s.type(text, into: key)
        if !ok { harness("couldn't type into \(what) (field \"\(key)\" \(s.field(key) == nil ? "not found" : "didn't take the text"))") }
        return ok
    }
}
