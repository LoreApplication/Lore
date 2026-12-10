import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// Large-text checks for the two screens in #123: the morning debrief and the notification
/// prompt that mentions the "Out last night?" reminder.
@MainActor
final class MorningDebriefXLTests: XCTestCase {
    private static let phone = CGSize(width: 393, height: 852)

    /// Lays `view` out at `size` text in a phone-sized window and returns the vertical scroll
    /// views it drew (frame in the window, content height), tallest first.
    private func scrollViews<V: View>(_ view: V, size: DynamicTypeSize) -> [(frame: CGRect, contentHeight: CGFloat)] {
        let host = UIHostingController(rootView: AnyView(view.environment(\.dynamicTypeSize, size)))
        let window = UIWindow(frame: CGRect(origin: .zero, size: Self.phone))
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        var found: [(frame: CGRect, contentHeight: CGFloat)] = []
        func visit(_ v: UIView) {
            if let s = v as? UIScrollView, !(s is UITextView), s.bounds.height > 1,
               s.contentSize.width <= s.bounds.width + 1 {
                found.append((s.convert(s.bounds, to: window), s.contentSize.height))
            }
            v.subviews.forEach(visit)
        }
        visit(host.view)
        window.isHidden = true
        window.rootViewController = nil
        return found.sorted { $0.frame.height > $1.frame.height }
    }

    private func debrief(username: String) -> MorningDebriefView {
        let auth = AuthModel()
        auth.currentUsername = username
        return MorningDebriefView(model: AppModel(), auth: auth, isPresented: .constant(true),
                                  detectedPlace: "Dante", onEditNight: { _ in }, onStartNight: {})
    }

    /// Regression (#123 XL review): the debrief was a fixed-height stack, so at accessibility
    /// sizes SwiftUI squeezed its text and cut it off ("Good morning, ma…", "Log it before…").
    /// It now scrolls: the copy keeps its full height and the screen scrolls instead.
    func testDebriefScrollsInsteadOfCuttingTextAtAccessibilitySizes() {
        for size in [DynamicTypeSize.accessibility3, .accessibility5] {
            let scrolls = scrollViews(debrief(username: "maya_f"), size: size)
            guard let main = scrolls.first else {
                XCTFail("\(size): the debrief has no scroll view, so its text is squeezed to fit the screen")
                continue
            }
            XCTAssertGreaterThan(main.frame.height, Self.phone.height / 2,
                                 "\(size): the scroll view should hold the whole debrief (\(main.frame))")
        }
        // At the largest size the content is taller than the screen: it gets its full height
        // (and scrolls) rather than being cut down to the screen.
        let ax5 = scrollViews(debrief(username: "maya_f"), size: .accessibility5)
        if let main = ax5.first {
            XCTAssertGreaterThan(main.contentHeight, main.frame.height,
                                 "AX5: the debrief's content should be taller than the screen, not squeezed into it")
        }
    }

    /// Standard text: the debrief still fits one screen, so nothing scrolls or moves.
    func testDebriefFitsOneScreenAtStandardSize() {
        let scrolls = scrollViews(debrief(username: "maya_f"), size: .large)
        guard let main = scrolls.first else {
            XCTFail("the debrief should draw its scroll view at standard text too")
            return
        }
        XCTAssertLessThanOrEqual(main.contentHeight, main.frame.height + 1,
                                 "at standard text the debrief should fit without scrolling")
    }

    /// Regression (#123 XL review): the prompt's body and footer used fixed 13.5pt and 11pt
    /// fonts, so they stayed small at XL. They now use a Theme text style, which scales.
    func testNotificationPromptCopyScalesWithDynamicType() {
        for copy in [NotificationPrompt.bodyCopy, NotificationPrompt.footerCopy] {
            let text = Text(copy).font(NotificationPrompt.textFont)
                .fixedSize(horizontal: false, vertical: true)
            let standard = UIHostingController(rootView: AnyView(text.environment(\.dynamicTypeSize, .large)))
                .sizeThatFits(in: CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
            let xl = UIHostingController(rootView: AnyView(text.environment(\.dynamicTypeSize, .accessibility3)))
                .sizeThatFits(in: CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
            XCTAssertGreaterThan(xl.height, standard.height * 1.5,
                                 "\"\(copy)\" should grow at XL text (\(standard.height) -> \(xl.height))")
        }
        // The button labels scale too.
        let button = Text("Turn on notifications").font(NotificationPrompt.buttonFont)
        let standard = UIHostingController(rootView: AnyView(button.environment(\.dynamicTypeSize, .large)))
            .sizeThatFits(in: CGSize(width: 1_000, height: 1_000))
        let xl = UIHostingController(rootView: AnyView(button.environment(\.dynamicTypeSize, .accessibility3)))
            .sizeThatFits(in: CGSize(width: 1_000, height: 1_000))
        XCTAssertGreaterThan(xl.height, standard.height * 1.5)
    }

    /// The two-line greeting is one VoiceOver element. Its label must read naturally,
    /// without the doubled comma `.combine` produced ("Good morning,, maya_f").
    func testGreetingLabelHasOneComma() {
        XCTAssertEqual(MorningDebriefView.greetingLabel(name: "maya_f"), "Good morning, maya_f")
        XCTAssertEqual(MorningDebriefView.greetingLabel(name: ""), "Good morning")
        XCTAssertFalse(MorningDebriefView.greetingLabel(name: "maya_f").contains(",,"))
    }

    /// At AX3 the display face split "Good morning," into one word per line; the greeting
    /// steps down to the title face at the accessibility sizes only.
    func testGreetingStepsDownToTitleFontAtAccessibilitySizes() {
        XCTAssertFalse(MorningDebriefView.greetingUsesTitleFont(at: .large))
        XCTAssertFalse(MorningDebriefView.greetingUsesTitleFont(at: .xxxLarge))
        XCTAssertTrue(MorningDebriefView.greetingUsesTitleFont(at: .accessibility1))
        XCTAssertTrue(MorningDebriefView.greetingUsesTitleFont(at: .accessibility5))
    }

    /// The last-resort first line must fit on one line in the title face at AX5 on the narrowest
    /// phone width (375pt minus the screen's 24pt margins). "Good morning," doesn't (385pt).
    func testShortGreetingFitsOneLineAtAX5() {
        let host = UIHostingController(rootView: Text(MorningDebriefView.greetingShortFirstLine).font(Theme.title)
            .environment(\.dynamicTypeSize, .accessibility5))
        let size = host.sizeThatFits(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        XCTAssertLessThanOrEqual(size.width, 375 - 48, "\"\(MorningDebriefView.greetingShortFirstLine)\" is \(size.width)pt wide at AX5")
    }
}
