import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// Reads a screen the way VoiceOver does, so a test can find a button by its label and tap it.
@MainActor
enum ScreenElements {
    /// Turns on the accessibility runtime, so SwiftUI builds accessibility elements in a test.
    private static func enableAccessibility() throws {
        let handle = try XCTUnwrap(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW))
        let symbol = try XCTUnwrap(dlsym(handle, "_AXSApplicationAccessibilitySetEnabled"))
        typealias SetEnabled = @convention(c) (Int32) -> Void
        unsafeBitCast(symbol, to: SetEnabled.self)(1)
    }

    /// Draws `view` and runs `body` with every labelled accessibility element on it.
    static func read<V: View>(_ view: V, size: DynamicTypeSize = .large, height: CGFloat = 1_600,
                              _ body: ([NSObject]) throws -> Void) throws {
        try onScreen(view, size: size, height: height) { try body(elements(in: $0)) }
    }

    /// Draws `view` and runs `body` with what's on screen, to read again after something changes.
    static func onScreen<V: View>(_ view: V, size: DynamicTypeSize = .large, height: CGFloat = 1_600,
                                  _ body: (UIView) throws -> Void) throws {
        try enableAccessibility()
        let host = UIHostingController(rootView: AnyView(view.environment(\.dynamicTypeSize, size)))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: XLLayoutProbe.phone.width, height: height)
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try body(host.view)
    }

    /// Every labelled accessibility element under `root`.
    static func elements(in root: NSObject) -> [NSObject] {
        var found: [NSObject] = []
        func visit(_ object: NSObject, depth: Int) {
            guard depth < 80 else { return }
            if !(object.accessibilityLabel ?? "").isEmpty { found.append(object) }
            if let children = object.accessibilityElements as? [NSObject], !children.isEmpty {
                children.forEach { visit($0, depth: depth + 1) }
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
        return found
    }

    static func button(_ label: String, in elements: [NSObject]) -> NSObject? {
        elements.first { $0.accessibilityLabel == label && $0.accessibilityTraits.contains(.button) }
    }

    static func labels(_ elements: [NSObject]) -> [String] { elements.compactMap(\.accessibilityLabel) }
}
