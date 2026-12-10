import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// Layout checks at large text sizes (Ben's XL rule) that work in unit tests. SwiftUI builds no
/// accessibility tree here, so these read UIKit geometry instead: the frames of the scroll views
/// a screen draws, and the size a view asks for at a given width.
@MainActor
enum XLLayoutProbe {
    /// iPhone 15 (and 16) points.
    static let phone = CGSize(width: 393, height: 852)
    /// The flow screens' padding (see `flowPage`).
    static let pagePadding: CGFloat = 18

    /// A scroll view as drawn: its frame in window coordinates and how tall its content is.
    struct Scroll {
        let frame: CGRect
        let contentHeight: CGFloat
        let bottomInset: CGFloat
    }

    /// The flow screens' page: 18pt padding on the app background, content at the top.
    static func flowPage<V: View>(_ view: V) -> some View {
        view.padding(pagePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.background)
    }

    /// Lays `view` out at `size` text in a phone-sized window, lets it settle, and returns the
    /// vertical scroll views it drew, tallest first.
    static func scrollViews<V: View>(_ view: V, size: DynamicTypeSize, settle: TimeInterval = 0.4) -> [Scroll] {
        let host = UIHostingController(rootView: AnyView(view.environment(\.dynamicTypeSize, size)))
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 393, height: 852)))
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(settle))
        var found: [Scroll] = []
        func visit(_ v: UIView) {
            if let s = v as? UIScrollView, s.bounds.height > 1, s.contentSize.width <= s.bounds.width + 1 {
                found.append(Scroll(frame: s.convert(s.bounds, to: window),
                                    contentHeight: s.contentSize.height,
                                    bottomInset: s.adjustedContentInset.bottom))
            }
            v.subviews.forEach(visit)
        }
        visit(host.view)
        window.isHidden = true
        window.rootViewController = nil
        return found.sorted { $0.frame.height > $1.frame.height }
    }

    /// The size `view` asks for when offered `width` (and unlimited height) at `size` text.
    static func fittingSize<V: View>(_ view: V, width: CGFloat, size: DynamicTypeSize = .accessibility3) -> CGSize {
        let host = UIHostingController(rootView: AnyView(view.environment(\.dynamicTypeSize, size)))
        return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
    }

    /// Asserts the screen's main scroll view stops above a bottom button area at least
    /// `buttonArea` tall, and pads nothing under it: the button is drawn below the scroll view,
    /// never on top of its content.
    static func assertButtonsBelowScroll<V: View>(_ view: V, size: DynamicTypeSize, buttonArea: CGFloat = 44,
                                               _ message: String, file: StaticString = #filePath,
                                               line: UInt = #line) {
        guard let main = scrollViews(view, size: size).first else {
            XCTFail("\(message): no scroll view", file: file, line: line)
            return
        }
        let pageBottom = phone.height - pagePadding
        XCTAssertLessThanOrEqual(main.frame.maxY, pageBottom - buttonArea,
                                 "\(message): the scroll view runs under the button (\(main.frame))",
                                 file: file, line: line)
        XCTAssertLessThan(main.bottomInset, 1, "\(message): content is inset under a pinned bar",
                          file: file, line: line)
    }
}
