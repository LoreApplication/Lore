import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// Regression tests: on a real iPhone (iOS 26) the "When" date pill on the logging screen
/// couldn't be tapped, so a night's date couldn't be changed. The pill was a plain label with a
/// compact `DatePicker` laid over it at near-zero opacity, and the device sent the taps nowhere.
/// The pill became a real button that opens a calendar in a sheet, and is now the last of the dates at
/// the top (`LNNightChoices`).
///
/// Before the fix there is no "When" button with the hint "Changes the night's date", so
/// `testPillIsAButtonVoiceOverCanRead` and `testTappingThePillOpensACalendar` fail.
///
/// SwiftUI builds no accessibility tree in unit tests unless the app's accessibility runtime is
/// on, so the hosted tests switch it on (as `PasswordFieldAccessibilityLabelTests` does) and press
/// the pill the way VoiceOver does, with `accessibilityActivate()`.
@MainActor
final class DatePillTapTests: XCTestCase {

    // MARK: The picker's date and range

    private final class Box {
        var flow = FlowState()
    }

    private func flowBinding(_ box: Box) -> Binding<FlowState> {
        Binding(get: { box.flow }, set: { box.flow = $0 })
    }

    private func noon(daysAgo: Int) -> Date {
        let cal = Calendar.current
        let today = cal.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        return cal.date(byAdding: .day, value: -daysAgo, to: today)!
    }

    /// The pill's binding reads the stored day and writes a picked day back as "yyyy-MM-dd".
    func testSelectionRoundTripsTheStoredDay() {
        let box = Box()
        box.flow.date = "2026-12-06"
        let selection = NightDate.selection(flowBinding(box).date)
        XCTAssertEqual(isoString(selection.wrappedValue), "2026-12-06")

        let picked = noon(daysAgo: 3)
        selection.wrappedValue = picked
        XCTAssertEqual(box.flow.date, isoString(picked))
        XCTAssertEqual(isoString(selection.wrappedValue), isoString(picked))
    }

    /// No date yet (or one that doesn't read) shows today rather than crashing or showing 1970.
    func testEmptyStoredDayShowsToday() {
        let box = Box()
        box.flow.date = ""
        XCTAssertEqual(isoString(NightDate.selection(flowBinding(box).date).wrappedValue), isoString(Date()))
    }

    /// A night out can't be in the future: today and earlier are pickable, tomorrow isn't.
    func testFutureDatesAreExcluded() {
        let now = noon(daysAgo: 0)
        let range = NightDate.pickable(now: now)
        XCTAssertTrue(range.contains(now))
        XCTAssertTrue(range.contains(noon(daysAgo: 1)))
        XCTAssertTrue(range.contains(noon(daysAgo: 400)))
        XCTAssertFalse(range.contains(Calendar.current.date(byAdding: .day, value: 1, to: now)!))
        XCTAssertFalse(range.contains(now.addingTimeInterval(1)))
    }

    // MARK: On screen

    /// Turns on the accessibility runtime so SwiftUI builds accessibility elements.
    private static func enableAccessibility() throws {
        let handle = try XCTUnwrap(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
                                   "accessibility runtime not available")
        let symbol = try XCTUnwrap(dlsym(handle, "_AXSApplicationAccessibilitySetEnabled"),
                                   "accessibility switch not available")
        typealias SetEnabled = @convention(c) (Int32) -> Void
        unsafeBitCast(symbol, to: SetEnabled.self)(1)
    }

    /// Every accessibility object under `root`, containers and leaves.
    private func accessibilityObjects(_ root: NSObject) -> [NSObject] {
        var out: [NSObject] = []
        func visit(_ object: NSObject, depth: Int) {
            guard depth < 80 else { return }
            out.append(object)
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
            if let view = object as? UIView {
                for sub in view.subviews where !sub.isHidden { visit(sub, depth: depth + 1) }
            }
        }
        visit(root, depth: 0)
        return out
    }

    private func label(_ o: NSObject) -> String {
        (o.accessibilityLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The logging screen in a phone-sized key window, with `box.flow` as its state.
    private func hosted(_ box: Box, size: DynamicTypeSize = .large) -> (UIWindow, UIViewController) {
        let view = XLLayoutProbe.flowPage(LogNightView(flow: flowBinding(box), auth: AuthModel(), onClose: {}, inSteps: false))
            .environment(\.dynamicTypeSize, size)
        let host = UIHostingController(rootView: AnyView(view))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(origin: .zero, size: XLLayoutProbe.phone)
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        return (window, host)
    }

    private func close(_ window: UIWindow) {
        window.rootViewController?.presentedViewController?.dismiss(animated: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        window.isHidden = true
        window.rootViewController = nil
    }

    /// The button that opens the calendar ("Another night", which shows the date once it's from there).
    private func dateButton(in root: UIView) -> NSObject? {
        accessibilityObjects(root).first {
            label($0) == "Another night" && $0.accessibilityTraits.contains(.button)
                && ($0.accessibilityHint ?? "") == "Changes the night's date"
        }
    }

    /// VoiceOver reads "Another night, Dec 6, 2026, button" with the hint "Changes the night's date",
    /// at standard and accessibility text sizes.
    func testPillIsAButtonVoiceOverCanRead() throws {
        try Self.enableAccessibility()
        for size in [DynamicTypeSize.large, .accessibility3] {
            let box = Box()
            box.flow.date = "2026-12-06"
            let (window, host) = hosted(box, size: size)
            defer { close(window) }
            Until.spin { dateButton(in: host.view) != nil }
            let button = dateButton(in: host.view)
            XCTAssertNotNil(button, "\(size): no \"Another night\" button. Labels: \(accessibilityObjects(host.view).map(label(_:)).filter { !$0.isEmpty })")
            XCTAssertEqual(button?.accessibilityValue, "Dec 6, 2026", "\(size)")
            // Its frame is the pill's, not a speck: something you can actually tap.
            if let frame = button?.accessibilityFrame {
                XCTAssertGreaterThanOrEqual(frame.height, 30, "\(size): \(frame)")
                XCTAssertGreaterThanOrEqual(frame.width, 43.5, "\(size): \(frame)")
            }
        }
    }

    /// Pressing the pill opens a calendar (graphical picker, dates only, nothing after today), and
    /// picking a day there changes the night's date.
    func testTappingThePillOpensACalendar() throws {
        try Self.enableAccessibility()
        let box = Box()
        box.flow.date = isoString(noon(daysAgo: 5))  // not one of the quick dates
        let (window, host) = hosted(box)
        defer { close(window) }

        Until.spin { dateButton(in: host.view) != nil }
        let button = try XCTUnwrap(dateButton(in: host.view), "no \"Another night\" button")
        XCTAssertTrue(button.accessibilityActivate(), "the pill didn't respond to a press")
        func all(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(all) }
        Until.spin {
            guard let sheet = host.presentedViewController, !sheet.isBeingPresented else { return false }
            return all(sheet.view).contains { $0 is UIDatePicker }
        }

        let sheet = try XCTUnwrap(host.presentedViewController, "pressing the pill opened nothing")
        let picker = try XCTUnwrap(all(sheet.view).compactMap { $0 as? UIDatePicker }.first,
                                   "the sheet has no date picker")
        XCTAssertEqual(picker.datePickerMode, .date)
        XCTAssertEqual(picker.datePickerStyle, .inline, "expected the graphical calendar")
        let max = try XCTUnwrap(picker.maximumDate, "future dates can be picked")
        XCTAssertLessThanOrEqual(max, Date())
        XCTAssertEqual(isoString(max), isoString(Date()))

        let picked = noon(daysAgo: 2)
        picker.date = picked
        picker.sendActions(for: .valueChanged)
        Until.spin { box.flow.date == isoString(picked) }
        XCTAssertEqual(box.flow.date, isoString(picked), "picking a day didn't change the night's date")
    }
}
