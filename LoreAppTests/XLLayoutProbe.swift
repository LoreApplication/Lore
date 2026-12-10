import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// Renders a view in a real iPhone-sized window and reads back its accessibility elements, for
/// layout checks at large text sizes (Ben's XL rule: nothing covered by a bottom button, nothing
/// off the sides, no one-word-per-line stacks). Shared by the XL regression tests.
@MainActor
enum XLLayoutProbe {
    /// A leaf accessibility element: what it says and where it is, in window coordinates.
    struct Element {
        let label: String
        let frame: CGRect
    }

    /// iPhone 15 (and 16) points.
    static let phone = CGSize(width: 393, height: 852)

    /// Lays `view` out at `size` text in a phone-wide window `height` tall, lets it settle, and
    /// returns every labelled leaf accessibility element.
    static func elements<V: View>(_ view: V, size: DynamicTypeSize = .accessibility3,
                                  height: CGFloat = phone.height,
                                  settle: TimeInterval = 0.4) -> [Element] {
        let host = UIHostingController(rootView: AnyView(view.environment(\.dynamicTypeSize, size)))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: phone.width, height: height)
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(settle))
        let found = collect(host.view)
        window.isHidden = true
        window.rootViewController = nil
        return found
    }

    /// The flow screens' page: 18pt padding on the app background, content at the top.
    static func flowPage<V: View>(_ view: V) -> some View {
        view.padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.background)
    }

    private static func collect(_ root: UIView) -> [Element] {
        var out: [Element] = []
        func visit(_ object: NSObject, depth: Int) {
            guard depth < 40 else { return }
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
            if let view = object as? UIView, !view.isAccessibilityElement {
                for sub in view.subviews where !sub.isHidden && sub.alpha > 0.01 { visit(sub, depth: depth + 1) }
                return
            }
            let label = (object.accessibilityLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let frame = object.accessibilityFrame
            if !label.isEmpty, frame.width > 1, frame.height > 1 { out.append(Element(label: label, frame: frame)) }
        }
        visit(root, depth: 0)
        return out
    }

    /// The first element whose label starts with `prefix`.
    static func find(_ prefix: String, in elements: [Element]) -> Element? {
        elements.first { $0.label.hasPrefix(prefix) }
    }

    /// Elements that a bottom button (label starting with `button`) sits on top of: any other
    /// element whose frame crosses the button's by more than 2pt either way.
    static func covered(by button: String, in elements: [Element]) -> [String] {
        guard let b = find(button, in: elements) else { return ["no element labelled \"\(button)\""] }
        return elements.compactMap { e in
            guard e.label != b.label || e.frame != b.frame else { return nil }
            let overlap = e.frame.intersection(b.frame)
            guard !overlap.isNull, overlap.width > 2, overlap.height > 2 else { return nil }
            return "\"\(e.label.prefix(40))\" \(e.frame.integral) under \"\(button)\" \(b.frame.integral)"
        }
    }

    /// Elements past the left or right edge of the phone.
    static func offTheSides(_ elements: [Element]) -> [String] {
        elements.filter { $0.frame.minX < -1 || $0.frame.maxX > phone.width + 1 }
            .map { "\"\($0.label.prefix(40))\" \($0.frame.integral)" }
    }

    /// Text of three or more words squeezed into a narrow, tall column: one word per line.
    static func wordStacks(_ elements: [Element]) -> [String] {
        elements.filter { e in
            let words = e.label.split(whereSeparator: { $0 == " " || $0 == "\n" }).count
            return words >= 3 && e.frame.width < 160 && e.frame.height > 90
        }
        .map { "\"\($0.label.prefix(40))\" \($0.frame.integral)" }
    }
}
