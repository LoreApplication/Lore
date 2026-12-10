import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// The layout checks `ScreenSnapshotTests` runs on each screenshot. SwiftUI builds no accessibility
/// tree in unit tests unless accessibility is switched on, and its Text is drawn without a UILabel,
/// so these read what can be measured: UIKit geometry (scroll views, their insets and content
/// sizes), the pixels of the rendered window, and SwiftUI's own text layout through
/// `XLLayoutProbe.fittingSize`.
@MainActor
enum XLScreenCheck {

    // MARK: Accessibility tree

    /// Turns on the app's accessibility runtime, which makes SwiftUI build accessibility elements
    /// (with labels and frames) for the views in a hosting controller, as VoiceOver would see them.
    /// Same switch the AccessibilitySnapshot library flips. Returns false if it isn't available.
    @discardableResult
    static func enableAccessibility() -> Bool {
        guard let handle = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let symbol = dlsym(handle, "_AXSApplicationAccessibilitySetEnabled") else { return false }
        typealias SetEnabled = @convention(c) (Int32) -> Void
        unsafeBitCast(symbol, to: SetEnabled.self)(1)
        return true
    }

    /// A leaf accessibility element: what it says and where it is, in window coordinates.
    struct Element {
        let label: String
        let frame: CGRect
        var traits: UIAccessibilityTraits = .none

        /// Whether the label is text drawn on screen at `frame` (a Text, a button's title, a
        /// link), so the text-wrap checks can measure it. An element made with
        /// `.accessibilityElement(children: .ignore)` and its own label (an empty photo frame
        /// read as "Frame 1 is empty" but showing only "1") or an image's label is spoken, not
        /// drawn, and its frame says nothing about how that label would wrap.
        var drawsItsLabel: Bool {
            !traits.intersection([.staticText, .button, .link, .header]).isEmpty
        }
    }

    /// Leaf accessibility elements under `root` that have a label and a frame. Containers are
    /// walked, not collected. Scroll content is clipped to its scroll view's frame on screen (an
    /// element half scrolled out reports its whole frame), and dropped when none of it is in view.
    /// `scrollFrames`: the frames of the screen's scroll views in window coordinates; a container
    /// node with one of these frames is that scroll view.
    static func elements(in root: UIView, scrollFrames: [CGRect] = []) -> [Element] {
        var out: [Element] = []
        func isScroll(_ frame: CGRect) -> Bool {
            scrollFrames.contains { abs($0.minX - frame.minX) < 1.5 && abs($0.minY - frame.minY) < 1.5
                && abs($0.width - frame.width) < 1.5 && abs($0.height - frame.height) < 1.5 }
        }
        /// The scroll frames around `object` through its accessibility containers.
        func containerClip(_ object: NSObject) -> CGRect? {
            var clip: CGRect? = nil
            var next = (object as? UIAccessibilityElement)?.accessibilityContainer as? NSObject
            var steps = 0
            while let container = next, steps < 60 {
                let frame = (container as? UIView).map { $0.convert($0.bounds, to: nil) } ?? container.accessibilityFrame
                if container is UIScrollView || isScroll(frame) { clip = clip.map { $0.intersection(frame) } ?? frame }
                next = (container as? UIAccessibilityElement)?.accessibilityContainer as? NSObject
                    ?? (container as? UIView)?.superview
                steps += 1
            }
            return clip
        }
        func visit(_ object: NSObject, depth: Int, clip: CGRect?) {
            guard depth < 60 else { return }
            var clip = clip
            if let scroll = object as? UIScrollView {
                let frame = scroll.convert(scroll.bounds, to: nil)
                clip = clip.map { $0.intersection(frame) } ?? frame
            } else if !(object is UIView), isScroll(object.accessibilityFrame) {
                clip = clip.map { $0.intersection(object.accessibilityFrame) } ?? object.accessibilityFrame
            }
            if let children = object.accessibilityElements as? [NSObject], !children.isEmpty {
                for child in children { visit(child, depth: depth + 1, clip: clip) }
                return
            }
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 {
                for i in 0..<count {
                    if let child = object.accessibilityElement(at: i) as? NSObject {
                        visit(child, depth: depth + 1, clip: clip)
                    }
                }
                return
            }
            if let view = object as? UIView, !view.isAccessibilityElement {
                for sub in view.subviews where !sub.isHidden && sub.alpha > 0.01 {
                    visit(sub, depth: depth + 1, clip: clip)
                }
                return
            }
            let label = (object.accessibilityLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            var frame = object.accessibilityFrame
            if let c = clip ?? containerClip(object) { frame = frame.intersection(c) }
            if !label.isEmpty, !frame.isNull, frame.width > 1, frame.height > 1 {
                out.append(Element(label: label, frame: frame, traits: object.accessibilityTraits))
            }
        }
        visit(root, depth: 0, clip: nil)
        return out
    }

    // MARK: Drawing

    /// The tallest window, in pixels, that a snapshot draws: past this the picture comes back all
    /// black (2,813pt at @3x is 8,439px; drawing it at a smaller scale doesn't help, because the
    /// window itself is drawn at the screen's scale first). `ScreenSnapshotTests` draws taller
    /// shots in tiles; the checks here skip their pixel tests on such a window.
    static let maxSnapshotPixels: CGFloat = 8_192

    static func displayScale(of window: UIWindow) -> CGFloat {
        window.traitCollection.displayScale > 0 ? window.traitCollection.displayScale : 3
    }

    /// Whether `window` is short enough to snapshot in one piece.
    static func canSnapshot(_ window: UIWindow) -> Bool {
        window.bounds.height * displayScale(of: window) <= maxSnapshotPixels
    }

    /// The window as drawn on screen (its whole hierarchy), at the screen's scale.
    static func snapshot(_ window: UIWindow, scale: CGFloat? = nil) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale ?? displayScale(of: window)
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }

    /// True when every sampled pixel is the same colour: a snapshot that drew nothing.
    static func isAllOneColor(_ image: UIImage) -> Bool {
        guard let px = Pixels(image), px.width > 0, px.height > 0 else { return true }
        let ref = px.color(0, 0)
        for y in stride(from: 0, to: px.height, by: max(1, px.height / 200)) {
            if !px.rowIsFlat(y, x0: 0, x1: px.width, ref: ref, tolerance: 2) { return false }
        }
        return true
    }

    // MARK: The checks

    /// Every problem found on a screen drawn in `window` at accessibility XL text.
    /// `allowedOverDrawn`: screens whose design floats something over their scroll view on purpose.
    static func problems(in window: UIWindow, host: UIViewController) -> [String] {
        var problems: [String] = []
        let bounds = window.bounds
        let root = host.view ?? window

        // (a) Wider than the screen.
        if let hosting = host as? UIHostingController<AnyView> {
            let fit = hosting.sizeThatFits(in: CGSize(width: bounds.width, height: bounds.height))
            if fit.width > bounds.width + 1 {
                problems.append("content is \(Int(fit.width))pt wide, wider than the \(Int(bounds.width))pt screen")
            }
        }
        let scrolls = scrollViews(in: root, window: window)
        for s in scrolls where !s.isHorizontal && s.view.contentSize.width > s.view.bounds.width + 1 {
            problems.append("scroll content is \(Int(s.view.contentSize.width))pt wide in a "
                            + "\(Int(s.view.bounds.width))pt scroll view: it spills sideways")
        }
        for (name, frame) in uikitContent(in: root, window: window)
        where frame.minX < -1 || frame.maxX > bounds.width + 1 {
            problems.append("\(name) runs off the side of the screen \(frame.integral)")
        }

        // (b) Something drawn over a scroll view's content: a pinned button or bar.
        problems += Self.overDrawn(scrolls, window: window)

        // Accessibility elements: off the side, overlapping, and (c, d) how their text wraps.
        let found = Self.elements(in: root, scrollFrames: scrolls.map(\.frame))
            .filter { $0.frame.maxY > 0 && $0.frame.minY < bounds.height }
        for e in found where e.frame.minX < -1 || e.frame.maxX > bounds.width + 1 {
            problems.append("off the side of the screen: \"\(e.label.prefix(40))\" \(e.frame.integral)")
        }
        for (i, a) in found.enumerated() {
            for b in found[(i + 1)...] {
                let overlap = a.frame.intersection(b.frame)
                guard !overlap.isNull, overlap.width > 2, overlap.height > 2 else { continue }
                // One inside the other (within a point) is a container and its content.
                if a.frame.insetBy(dx: -1, dy: -1).contains(b.frame) { continue }
                if b.frame.insetBy(dx: -1, dy: -1).contains(a.frame) { continue }
                // The date pill is drawn over a see-through system date picker, on purpose.
                if a.label == "Date Picker" || b.label == "Date Picker" { continue }
                problems.append("overlap: \"\(a.label.prefix(30))\" \(a.frame.integral) and "
                                + "\"\(b.label.prefix(30))\" \(b.frame.integral)")
            }
        }
        for e in found where e.drawsItsLabel {
            problems += TextWrap.problems(label: e.label, frame: e.frame)
        }
        // Empty text fields: their placeholder, in the field's font at the field's width.
        let fields = placeholderFields(in: root, window: window, elements: found)
        if !fields.isEmpty {
            // Too tall to draw in one piece: no pixels, so every placeholder is checked as wrapped.
            let px = canSnapshot(window) ? Pixels(snapshot(window)) : nil
            for field in fields {
                let below = px.map { drawnBelow(field.frame, in: $0) } ?? .greatestFiniteMagnitude
                problems += TextWrap.placeholderProblems(field.text, width: field.width, font: field.font,
                                                         drawnBelow: below)
            }
        }

        // UILabels that need more room than they have.
        func scanLabels(_ view: UIView) {
            if let label = view as? UILabel, let text = label.text, !text.isEmpty, label.bounds.width > 1,
               label.numberOfLines == 0, !view.isHiddenOnScreen {
                let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
                if needed.height > label.bounds.height + 1 {
                    problems.append("label cut off: \"\(text.prefix(40))\"")
                }
            }
            view.subviews.forEach(scanLabels)
        }
        scanLabels(root)
        return problems
    }

    /// The number of accessibility elements on screen, for the report.
    static func elementCount(in window: UIWindow, host: UIViewController) -> Int {
        let root = host.view ?? window
        return Self.elements(in: root, scrollFrames: scrollViews(in: root, window: window).map(\.frame)).count
    }

    /// Draws `view` at accessibility XL text in a phone-sized window (as `ScreenSnapshotTests`
    /// does) and returns what the checks find, with the picture. For the checks' own tests.
    static func check<V: View>(_ view: V, height: CGFloat = XLLayoutProbe.phone.height)
        -> (problems: [String], image: UIImage) {
        enableAccessibility()
        let host = UIHostingController(rootView: AnyView(view.environment(\.dynamicTypeSize, .accessibility3)))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: XLLayoutProbe.phone.width, height: height)
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let image = snapshot(window)
        let found = problems(in: window, host: host)
        window.isHidden = true
        window.rootViewController = nil
        return (found, image)
    }

    /// How many of the screen's accessibility elements are plain text whose font the text checks
    /// could identify (and so check), for the report.
    static func textChecked(in window: UIWindow, host: UIViewController) -> Int {
        let root = host.view ?? window
        return Self.elements(in: root, scrollFrames: scrollViews(in: root, window: window).map(\.frame))
            .filter { $0.drawsItsLabel && TextWrap.identify(label: $0.label, frame: $0.frame) != nil }.count
    }

    // MARK: Text field placeholders

    /// An empty text field's placeholder as drawn: its text, the width it wraps in and the font.
    struct PlaceholderField {
        let text: String
        let width: CGFloat
        let font: UIFont
        let frame: CGRect
    }

    /// Empty, on-screen text fields (UITextField and UITextView under SwiftUI's TextField) whose
    /// placeholder SwiftUI draws: an empty UIKit prompt, with the placeholder drawn as a Text the
    /// width of the field and hidden from VoiceOver (AppTextField's `WrappingPlaceholder`). Its text
    /// comes from the field's accessibility label, which AppTextField sets to the placeholder
    /// unless the caller passes its own `label:`. The width is the field's width; the font is the
    /// field's font, which the placeholder Text shares. Fields with UIKit's own placeholder are
    /// left out: UIKit draws it on one line and never wraps it.
    static func placeholderFields(in root: UIView, window: UIWindow, elements: [Element]) -> [PlaceholderField] {
        var out: [PlaceholderField] = []
        let bounds = window.bounds
        func visit(_ v: UIView) {
            guard !v.isHidden, v.alpha > 0.01 else { return }
            var text: String? = nil
            var font: UIFont? = nil
            var system: String? = nil
            if let field = v as? UITextField {
                text = field.text
                font = field.font
                system = field.attributedPlaceholder?.string ?? field.placeholder
            } else if let view = v as? UITextView, view.isEditable {
                text = view.text
                font = view.font
            }
            if let font, (text ?? "").isEmpty, v.bounds.width > 20 {
                let frame = v.convert(v.bounds, to: window)
                if frame.maxY > 0, frame.minY < bounds.height {
                    let fromLabel = (v.accessibilityLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let fromElement = elements.first { e in
                        !e.drawsItsLabel && frame.insetBy(dx: -2, dy: -2).contains(CGPoint(x: e.frame.midX, y: e.frame.midY))
                    }?.label ?? ""
                    let placeholder = (system ?? "").isEmpty
                        ? ([fromLabel, fromElement].first { !$0.isEmpty } ?? "") : ""
                    var width = v.bounds.width
                    if let view = v as? UITextView {
                        width -= view.textContainerInset.left + view.textContainerInset.right
                            + 2 * view.textContainer.lineFragmentPadding
                    }
                    if !placeholder.isEmpty {
                        out.append(PlaceholderField(text: placeholder, width: width, font: font, frame: frame))
                    }
                }
            }
            v.subviews.forEach(visit)
        }
        visit(root)
        return out
    }

    /// How far below a text field the box around it reaches, in points: read down the column
    /// just left of the field (inside the box's padding) until the colour changes (the box's
    /// border). A placeholder that wrapped onto more lines grows the box by those lines; one kept
    /// on one line (scaled down, `singleLine`) leaves only the padding.
    static func drawnBelow(_ field: CGRect, in px: Pixels) -> CGFloat {
        let s = px.scale
        let x = Int((field.minX - 4) * s)
        let yMid = Int(field.midY * s)
        guard x >= 0, x < px.width, yMid >= 0, yMid < px.height else { return .greatestFiniteMagnitude }
        let ref = px.color(x, yMid)
        var y = Int(field.maxY * s) + 1
        let limit = min(px.height, Int((field.maxY + 300) * s))
        while y < limit {
            let c = px.color(x, y)
            if abs(c.r - ref.r) > 12 || abs(c.g - ref.g) > 12 || abs(c.b - ref.b) > 12 { break }
            y += 1
        }
        return CGFloat(y) / s - field.maxY
    }

    // MARK: Scroll views

    struct ScrollInfo {
        let view: UIScrollView
        let frame: CGRect
        var isHorizontal: Bool {
            if view.alwaysBounceHorizontal != view.alwaysBounceVertical { return view.alwaysBounceHorizontal }
            return view.contentSize.width > view.bounds.width + 1
                && view.contentSize.height <= view.bounds.height + 1
        }
    }

    static func scrollViews(in root: UIView, window: UIWindow) -> [ScrollInfo] {
        var found: [ScrollInfo] = []
        func visit(_ v: UIView) {
            guard !v.isHidden, v.alpha > 0.01 else { return }
            if let s = v as? UIScrollView, s.bounds.height > 1, s.bounds.width > 1, !(s is UITextView) {
                found.append(ScrollInfo(view: s, frame: s.convert(s.bounds, to: window)))
            }
            v.subviews.forEach(visit)
        }
        visit(root)
        return found
    }

    /// UIKit views that draw content (text fields, text views, labels, images), with their
    /// frames in the window, leaving out the navigation bar's own views and anything inside a
    /// horizontal scroller (which is meant to run past the edge).
    static func uikitContent(in root: UIView, window: UIWindow) -> [(String, CGRect)] {
        var out: [(String, CGRect)] = []
        func visit(_ v: UIView) {
            guard !v.isHidden, v.alpha > 0.01 else { return }
            if v is UINavigationBar || v is UITabBar || v is UIToolbar { return }
            if let s = v as? UIScrollView, ScrollInfo(view: s, frame: .zero).isHorizontal { return }
            if v is UITextField || v is UITextView || v is UILabel || v is UIImageView,
               v.bounds.width > 1, v.bounds.height > 1 {
                out.append((String(describing: type(of: v)), v.convert(v.bounds, to: window)))
            }
            v.subviews.forEach(visit)
        }
        visit(root)
        return out
    }

    /// (b) Draws the window with each tall vertical scroll view hidden. Whatever is left inside the
    /// scroll view's frame (below its top inset, where a navigation bar sits) is drawn over or
    /// under its content: a pinned button, a bar, a floating control. It is a problem where the
    /// scroll view's content reaches down to it.
    static func overDrawn(_ scrolls: [ScrollInfo], window: UIWindow) -> [String] {
        var problems: [String] = []
        let bounds = window.bounds
        let mains = scrolls.filter {
            !$0.isHorizontal && $0.frame.height >= 120 && $0.frame.width >= 200
        }
        // Navigation bars (with their search fields) sit over the top of a scroll view by design.
        var navBottom: CGFloat = 0
        func findBars(_ v: UIView) {
            if v is UINavigationBar, !v.isHidden { navBottom = max(navBottom, v.convert(v.bounds, to: window).maxY) }
            v.subviews.forEach(findBars)
        }
        findBars(window)
        // A window too tall to draw in one piece can't be read here; the phone-height drawing of
        // the same screen (where a pinned bar would cover content) is checked instead.
        guard canSnapshot(window) else { return problems }
        for s in mains {
            let view = s.view
            let top = max(s.frame.minY + view.adjustedContentInset.top, navBottom, 0)
            let bottom = min(s.frame.maxY, bounds.height)
            guard bottom - top > 20 else { continue }
            let wasHidden = view.isHidden
            view.isHidden = true
            let image = snapshot(window)
            view.isHidden = wasHidden
            guard let px = Pixels(image) else { continue }
            let region = CGRect(x: s.frame.minX + 1, y: top + 1, width: s.frame.width - 2, height: bottom - top - 2)
            // A band touching the top edge is the bar above's edge or shadow, not something over content.
            let bands = px.busyBands(in: region, minHeight: 8)
                .filter { !($0.lowerBound <= region.minY + 2 && $0.upperBound - $0.lowerBound <= 12) }
            // Where the content ends on screen at the current offset.
            let contentBottom = s.frame.minY - view.contentOffset.y + view.contentSize.height
            for band in bands where band.lowerBound < contentBottom {
                problems.append("something is drawn over the scroll view's content at y \(Int(band.lowerBound))"
                                + "–\(Int(band.upperBound)) (scroll view \(s.frame.integral), content "
                                + "\(Int(view.contentSize.height))pt tall, bottom inset "
                                + "\(Int(view.adjustedContentInset.bottom))): a pinned button or bar covers it")
            }
        }
        return problems
    }

    // MARK: (e) Mostly blank

    /// The share of the shot, from the bottom up, that is one flat background colour.
    static func blankFraction(_ image: UIImage) -> Double {
        guard let px = Pixels(image) else { return 0 }
        let ref = px.color(2, px.height - 1)
        var y = px.height - 1
        while y >= 0, px.rowIsFlat(y, x0: 0, x1: px.width, ref: ref, tolerance: 3) { y -= 1 }
        return Double(px.height - 1 - y) / Double(px.height)
    }
}

private extension UIView {
    var isHiddenOnScreen: Bool {
        var v: UIView? = self
        while let view = v {
            if view.isHidden || view.alpha < 0.01 { return true }
            v = view.superview
        }
        return false
    }
}

// MARK: - Pixels

/// An RGBA copy of a rendered image, for row-by-row checks. Coordinates in points.
struct Pixels {
    let width: Int
    let height: Int
    let scale: CGFloat
    private let data: [UInt8]

    init?(_ image: UIImage) {
        guard let cg = image.cgImage else { return nil }
        let w = cg.width, h = cg.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        width = w
        height = h
        scale = image.scale
        data = buffer
    }

    typealias RGB = (r: Int, g: Int, b: Int)

    func color(_ x: Int, _ y: Int) -> RGB {
        let i = (y * width + x) * 4
        return (Int(data[i]), Int(data[i + 1]), Int(data[i + 2]))
    }

    private func close(_ a: RGB, _ b: RGB, _ tolerance: Int) -> Bool {
        abs(a.r - b.r) <= tolerance && abs(a.g - b.g) <= tolerance && abs(a.b - b.b) <= tolerance
    }

    /// True when every pixel of row `y` between `x0` and `x1` (pixels) is within `tolerance` of `ref`.
    func rowIsFlat(_ y: Int, x0: Int, x1: Int, ref: RGB, tolerance: Int) -> Bool {
        for x in max(x0, 0)..<min(x1, width) where !close(color(x, y), ref, tolerance) { return false }
        return true
    }

    /// The most common colour in `rect` (points), sampled on a grid.
    func dominantColor(in rect: CGRect) -> RGB {
        var counts: [Int: Int] = [:]
        let x0 = Int(rect.minX * scale), x1 = Int(rect.maxX * scale)
        let y0 = Int(rect.minY * scale), y1 = Int(rect.maxY * scale)
        for y in stride(from: max(y0, 0), to: min(y1, height), by: 7) {
            for x in stride(from: max(x0, 0), to: min(x1, width), by: 7) {
                let c = color(x, y)
                counts[(c.r << 16) | (c.g << 8) | c.b, default: 0] += 1
            }
        }
        let key = counts.max { $0.value < $1.value }?.key ?? 0
        return ((key >> 16) & 0xff, (key >> 8) & 0xff, key & 0xff)
    }

    /// Bands of rows (in points) inside `rect` that aren't the rect's background colour,
    /// at least `minHeight` points tall. Gaps under 4pt join two bands.
    func busyBands(in rect: CGRect, minHeight: CGFloat) -> [ClosedRange<CGFloat>] {
        let ref = dominantColor(in: rect)
        let x0 = Int(rect.minX * scale), x1 = Int(rect.maxX * scale)
        let y0 = max(Int(rect.minY * scale), 0), y1 = min(Int(rect.maxY * scale), height)
        guard y1 > y0 else { return [] }
        var rows: [Int] = []
        for y in y0..<y1 where !rowIsFlat(y, x0: x0, x1: x1, ref: ref, tolerance: 8) { rows.append(y) }
        var bands: [ClosedRange<CGFloat>] = []
        var start: Int? = nil
        var last = -10_000
        let gap = Int(4 * scale)
        for y in rows {
            if let s = start, y - last > gap {
                bands.append(CGFloat(s) / scale...CGFloat(last + 1) / scale)
                start = y
            } else if start == nil {
                start = y
            }
            last = y
        }
        if let s = start { bands.append(CGFloat(s) / scale...CGFloat(last + 1) / scale) }
        return bands.filter { $0.upperBound - $0.lowerBound >= minHeight }
    }
}

// MARK: - Text wrapping (c, d)

/// How a text label wraps at accessibility XL text, measured with SwiftUI's own text layout.
/// An accessibility element gives a label and a frame but not a font, so the font is found by
/// trying the app's text styles: the one whose layout of the label at the frame's width is the
/// frame's height. Elements no style explains (buttons with padding, mixed fonts, custom labels)
/// are skipped.
@MainActor
enum TextWrap {
    static let size = DynamicTypeSize.accessibility3

    /// The app's fonts (Theme) and the system text styles at the weights the app uses.
    static let fonts: [(name: String, font: Font)] = {
        var out: [(name: String, font: Font)] = [("Theme.display", Theme.display), ("Theme.title", Theme.title),
                                     ("Theme.score", Theme.score), ("Theme.body", Theme.body),
                                     ("Theme.caption", Theme.caption)]
        let styles: [(String, Font.TextStyle)] = [
            ("largeTitle", .largeTitle), ("title", .title), ("title2", .title2), ("title3", .title3),
            ("headline", .headline), ("body", .body), ("callout", .callout), ("subheadline", .subheadline),
            ("footnote", .footnote), ("caption", .caption), ("caption2", .caption2)]
        let weights: [(String, Font.Weight)] = [("regular", .regular), ("medium", .medium),
                                                ("semibold", .semibold), ("bold", .bold)]
        for (sn, style) in styles {
            for (wn, weight) in weights {
                out.append(("\(sn) \(wn)", .system(style, weight: weight)))
                out.append(("\(sn) \(wn) serif", .system(style, design: .serif, weight: weight)))
            }
        }
        return out
    }()

    private static var lineHeights: [String: CGFloat] = [:]
    private static var widths: [String: CGFloat] = [:]

    private static func measure(_ text: String, _ font: Font, width: CGFloat?) -> CGSize {
        if let width {
            return XLLayoutProbe.fittingSize(Text(text).font(font).fixedSize(horizontal: false, vertical: true),
                                             width: width, size: size)
        }
        return XLLayoutProbe.fittingSize(Text(text).font(font).fixedSize(), width: 10_000, size: size)
    }

    static func lineHeight(_ entry: (name: String, font: Font)) -> CGFloat {
        if let h = lineHeights[entry.name] { return h }
        let h = measure("Ag", entry.font, width: nil).height
        lineHeights[entry.name] = h
        return h
    }

    /// One line's width of `text` in `entry`'s font.
    static func lineWidth(_ text: String, _ entry: (name: String, font: Font)) -> CGFloat {
        let key = entry.name + "\u{1}" + text
        if let w = widths[key] { return w }
        let w = measure(text, entry.font, width: nil).width
        widths[key] = w
        return w
    }

    /// The font that lays `label` out at `frame`'s width to `frame`'s height, and the line count.
    static func identify(label: String, frame: CGRect) -> (entry: (name: String, font: Font), lines: Int)? {
        var tried = 0
        for entry in fonts {
            let lh = lineHeight(entry)
            guard lh > 1, lh <= frame.height + 1 else { continue }
            let ratio = frame.height / lh
            let lines = Int(ratio.rounded())
            guard lines >= 1, abs(ratio - CGFloat(lines)) < 0.2 else { continue }
            tried += 1
            if tried > 16 { break }
            let laid = measure(label, entry.font, width: frame.width)
            if abs(laid.height - frame.height) <= 2, laid.width <= frame.width + 1 {
                return (entry, max(1, Int((laid.height / lh).rounded())))
            }
        }
        return nil
    }

    /// The page width most screens give their content (393 minus 18pt each side).
    static let pageWidth: CGFloat = 357

    /// (c) one word per line and (d) words broken mid-word, for one label drawn in `frame`.
    /// A SwiftUI Text's frame hugs its longest line, so laying the label out at the frame's width
    /// gives the same lines. Breaking after a hyphen that is in the label ("Reyes-Castillo") is
    /// fine; breaking anywhere else inside a word is not.
    static func problems(label: String, frame: CGRect) -> [String] {
        // `.accessibilityElement(children: .combine)` joins its texts with ", ", so a text that
        // ends in a comma ("Good morning," over "maya_f") reads "Good morning,, maya_f". The
        // doubled comma isn't drawn; measuring it made "morning,," look wider than its line.
        let label = label.replacingOccurrences(of: ",,", with: ",")
        let words = label.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty, frame.width > 4, let found = identify(label: label, frame: frame) else { return [] }
        return problems(label: label, width: frame.width, found: found)
    }

    /// The same checks for an empty text field's placeholder, laid out in the field's `font` at
    /// the field's `width` (the placeholder wraps there). Problems start with "placeholder".
    /// `drawnBelow`: how far the field's box reaches below the field (see
    /// `XLScreenCheck.drawnBelow`). A placeholder that needs more than one line but left the box
    /// at under half a line was kept on one line on purpose (scaled down), so it isn't checked.
    static func placeholderProblems(_ placeholder: String, width: CGFloat, font: UIFont,
                                    drawnBelow: CGFloat = .greatestFiniteMagnitude) -> [String] {
        let label = placeholder.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, width > 4 else { return [] }
        let entry = (name: "field font \(font.fontName) \(Int(font.pointSize.rounded()))pt",
                     font: Font(font as CTFont))
        let lh = lineHeight(entry)
        guard lh > 1 else { return [] }
        let laid = measure(label, entry.font, width: width)
        let lines = max(1, Int((laid.height / lh).rounded()))
        if lines > 1, drawnBelow < lh * 0.5 { return [] }
        let shown = label.replacingOccurrences(of: "\u{200B}", with: "")
        return problems(label: label, width: width, found: (entry: entry, lines: lines))
            .map { "placeholder \"\(shown.prefix(40))\" in a \(Int(width))pt field: \($0)" }
    }

    /// (c) and (d) for `label` laid out in `found.lines` lines of `found.entry` at `width`.
    private static func problems(label: String, width: CGFloat,
                                 found: (entry: (name: String, font: Font), lines: Int)) -> [String] {
        let words = label.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return [] }
        var problems: [String] = []
        let lh = lineHeight(found.entry)
        // One word per line, when the column squeezed it: at the page's full width it would take
        // fewer lines. A label whose words are simply too long for the phone isn't flagged here.
        if words.count >= 2, Double(found.lines) > Double(words.count) / 1.5 {
            let roomy = Int((measure(label, found.entry.font, width: pageWidth).height / lh).rounded())
            if roomy < found.lines {
                problems.append("one word per line: \"\(label.prefix(50))\" takes \(found.lines) lines for "
                                + "\(words.count) words in a \(Int(width))pt column; at \(Int(pageWidth))pt it takes "
                                + "\(roomy) (\(found.entry.name))")
            }
        }
        // Pieces a line may break between: words, and the parts of a word after its own hyphens.
        let pieces: [[String]] = words.map { word in
            var parts: [String] = []
            var current = ""
            for ch in word {
                current.append(ch)
                if ch == "-" || ch == "\u{2010}" { parts.append(current); current = "" }
            }
            if !current.isEmpty { parts.append(current) }
            return parts
        }
        for part in pieces.joined() where part.count > 1 && lineWidth(part, found.entry) > width + 1 {
            problems.append("broken mid-word: \"\(part)\" is wider than its \(Int(width))pt line "
                            + "(\(found.entry.name)) in \"\(label.prefix(40))\"")
        }
        // Wrapping only at spaces and the label's own hyphens needs this many lines. Fewer means a
        // word was broken (hyphenated) somewhere else.
        var lines = 1
        var current = ""
        for (w, parts) in pieces.enumerated() {
            for (i, part) in parts.enumerated() {
                let joiner = (i == 0 && w > 0) ? " " : ""
                let candidate = current.isEmpty ? part : current + joiner + part
                if current.isEmpty || lineWidth(candidate, found.entry) <= width + 1 {
                    current = candidate
                } else {
                    lines += 1
                    current = part
                }
            }
        }
        if found.lines < lines {
            problems.append("hyphenated: \"\(label.prefix(50))\" fits in \(found.lines) lines only by breaking "
                            + "a word (whole words need \(lines)) at \(Int(width))pt (\(found.entry.name))")
        }
        return problems
    }
}
