import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// The "Delete this night?" and "Leave this night?" questions. iOS's own dialog cut their text off
/// at the largest text sizes and showed no Cancel button.
@MainActor
final class QuestionSheetTests: XCTestCase {

    private let questions = [("Delete this night?", NightRecapView.deleteMessage, "Delete night"),
                             ("Leave this night?", LeaveNightConfirmation.message, "Leave")]
    private let sizes: [DynamicTypeSize] = [.large, .accessibility5]

    private func sheet(_ q: (String, String, String), onConfirm: @escaping () -> Void = {},
                       onCancel: @escaping () -> Void = {}) -> QuestionSheet {
        QuestionSheet(title: q.0, message: q.1, action: q.2, onConfirm: onConfirm, onCancel: onCancel)
    }

    func testBothQuestionsHaveAllTheirTextTheActionAndCancel() throws {
        for q in questions {
            for size in sizes {
                var confirmed = 0, cancelled = 0
                let view = sheet(q, onConfirm: { confirmed += 1 }, onCancel: { cancelled += 1 })
                try ScreenElements.read(view, size: size) { elements in
                    let labels = ScreenElements.labels(elements)
                    XCTAssertTrue(labels.contains(q.0), "\(q.0) \(size)")
                    XCTAssertTrue(labels.contains(q.1), "\(q.0) \(size)")
                    let cancel = try XCTUnwrap(ScreenElements.button("Cancel", in: elements), "\(q.0) \(size)")
                    _ = cancel.accessibilityActivate()
                    XCTAssertEqual([confirmed, cancelled], [0, 1], "\(q.0) \(size)")
                    let action = try XCTUnwrap(ScreenElements.button(q.2, in: elements), "\(q.0) \(size)")
                    _ = action.accessibilityActivate()
                    XCTAssertEqual([confirmed, cancelled], [1, 1], "\(q.0) \(size)")
                }
            }
        }
    }

    /// The text is never squeezed: the page is at least as tall as its words need, and when that is
    /// taller than the phone, the scroll view stops above the "More" bar.
    func testTextThatDoesNotFitScrollsAboveTheMoreBar() throws {
        for q in questions {
            for size in sizes {
                let scroll = try XCTUnwrap(XLLayoutProbe.scrollViews(sheet(q), size: size).first)
                let words = XLLayoutProbe.fittingSize(
                    Text(q.1).font(size.isAccessibilitySize ? Theme.caption : Theme.body),
                    width: XLLayoutProbe.phone.width - 36, size: size)
                XCTAssertGreaterThan(scroll.contentHeight, words.height + 88, "\(q.0) \(size): two buttons too")
                if scroll.contentHeight > XLLayoutProbe.phone.height - 20 {
                    XCTAssertLessThanOrEqual(scroll.frame.maxY, XLLayoutProbe.phone.height - 44, "\(q.0) \(size)")
                } else {
                    XCTAssertGreaterThan(scroll.frame.maxY, XLLayoutProbe.phone.height - 44,
                                         "\(q.0) \(size): no bar when it all fits")
                }
            }
        }
    }

    func testMoreShowsOnlyWhileSomethingIsBelow() {
        XCTAssertTrue(QuestionSheet.hasMore(contentEnd: 900, areaHeight: 700))
        XCTAssertFalse(QuestionSheet.hasMore(contentEnd: 700, areaHeight: 700), "scrolled to the end")
        XCTAssertFalse(QuestionSheet.hasMore(contentEnd: 400, areaHeight: 700), "it all fits")
        XCTAssertFalse(QuestionSheet.hasMore(contentEnd: 900, areaHeight: 0), "not laid out yet")
    }

    // MARK: Presented

    private struct Page: View {
        let onConfirm: () -> Void
        @State private var asking = true
        var body: some View {
            Color.clear.question("Delete this night?", message: NightRecapView.deleteMessage,
                                 action: "Delete night", isPresented: $asking, onConfirm: onConfirm)
        }
    }

    private func present(size: DynamicTypeSize = .large,
                         onConfirm: @escaping () -> Void = {}) throws -> (UIWindow, UIViewController) {
        // Turns on the accessibility runtime.
        try ScreenElements.read(Text("on")) { _ in }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let host = UIHostingController(rootView: Page(onConfirm: onConfirm).environment(\.dynamicTypeSize, size))
        let window = UIWindow(windowScene: scene)
        // A sheet takes its text size from the window, not from the page under it.
        if size == .accessibility5 {
            window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        }
        window.rootViewController = host
        window.makeKeyAndVisible()
        return (window, host)
    }

    private func wait(_ done: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !done() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }

    /// The "More" bar can show while the sheet is still opening. It must go once the sheet has grown
    /// to its text, and not keep covering Cancel.
    func testTheDeleteQuestionFitsAtTheLargestSizeOnceOpen() throws {
        let (window, host) = try present(size: .accessibility5)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func scroll() -> UIScrollView? {
            func find(_ v: UIView) -> UIScrollView? {
                if let s = v as? UIScrollView { return s }
                return v.subviews.lazy.compactMap(find).first
            }
            return host.presentedViewController.flatMap { find($0.view) }
        }
        func fits() -> Bool {
            scroll().map { $0.contentSize.height > 400 && $0.contentSize.height <= $0.bounds.height + 1 } ?? false
        }
        wait(fits)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let s = try XCTUnwrap(scroll())
        XCTAssertTrue(fits(), "content \(s.contentSize.height), room \(s.bounds.height)")
    }

    /// Shows the question, taps `label`, and says how often the action ran and if the sheet closed.
    private func answer(_ label: String) throws -> (ran: Int, closed: Bool) {
        var ran = 0
        let (window, host) = try present(onConfirm: { ran += 1 })
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func button() -> NSObject? {
            guard let sheet = host.presentedViewController?.view else { return nil }
            return ScreenElements.button(label, in: ScreenElements.elements(in: sheet))
        }
        wait { button() != nil }
        _ = try XCTUnwrap(button(), label).accessibilityActivate()
        wait { host.presentedViewController == nil }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        return (ran, host.presentedViewController == nil)
    }

    func testCancelClosesWithoutDoingAnything() throws {
        let result = try answer("Cancel")
        XCTAssertEqual(result.ran, 0)
        XCTAssertTrue(result.closed)
    }

    func testTheActionRunsOnceTheSheetHasClosed() throws {
        let result = try answer("Delete night")
        XCTAssertEqual(result.ran, 1)
        XCTAssertTrue(result.closed)
    }
}
