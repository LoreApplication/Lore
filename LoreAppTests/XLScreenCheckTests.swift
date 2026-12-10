import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// The XL check catches each kind of problem it claims to: each test draws a layout with one
/// problem at accessibility XL text and expects the check to name it, and draws the fixed
/// layout and expects nothing. Guards against a check that silently passes everything (the
/// first version walked an accessibility tree SwiftUI never built).
@MainActor
final class XLScreenCheckTests: XCTestCase {

    private var tall: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(0..<14, id: \.self) { i in
                Text("Row \(i): Tacos and a long walk").font(Theme.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func assertFinds(_ problems: [String], _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(problems.contains { $0.contains(text) }, "expected \"\(text)\" in \(problems)",
                      file: file, line: line)
    }

    func testFindsContentWiderThanTheScreen() {
        let wide = Text("Tacos").frame(width: 520).padding(18).fixedSize()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        assertFinds(XLScreenCheck.check(wide).problems, "wider than the 393pt screen")
        let fits = Text("Tacos").frame(width: 300).padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        XCTAssertEqual(XLScreenCheck.check(fits).problems, [])
    }

    func testFindsAButtonOverScrollContent() {
        let covered = ZStack(alignment: .bottom) {
            ScrollView { tall.padding(18) }
            PrimaryButton(title: "Rank this night") {}.padding(18)
        }
        .background(Theme.background)
        assertFinds(XLScreenCheck.check(covered).problems, "drawn over the scroll view")
        let below = VStack(spacing: 8) {
            ScrollView { tall.padding(18) }
            PrimaryButton(title: "Rank this night") {}.padding(18)
        }
        .background(Theme.background)
        XCTAssertFalse(XLScreenCheck.check(below).problems.contains { $0.contains("drawn over") },
                       "a button below the scroll view covers nothing")
    }

    func testFindsOneWordPerLineInASqueezedColumn() {
        let squeezed = HStack(alignment: .top, spacing: 8) {
            Text("Tacos and a long walk").font(Theme.title)
            Color.gray.frame(width: 200, height: 40)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background)
        assertFinds(XLScreenCheck.check(squeezed).problems, "one word per line")
        let roomy = Text("Tacos and a long walk").font(Theme.title).padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.background)
        XCTAssertFalse(XLScreenCheck.check(roomy).problems.contains { $0.contains("one word per line") })
    }

    /// A label that is only spoken (an element built with `children: .ignore`, like the share
    /// editor's empty photo frames, "Frame 1 is empty" over a visible "1") is not drawn text,
    /// so the text checks leave it alone. The same words drawn as a Text in the same column are
    /// still caught.
    func testSpokenOnlyLabelIsNotMeasuredAsText() {
        func column<V: View>(_ content: V) -> some View {
            HStack(alignment: .top, spacing: 8) {
                content
                Color.gray.frame(width: 240, height: 40)
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.background)
        }
        let drawn = Text("Frame 1 is empty").font(Theme.caption).frame(width: 82)
            .fixedSize(horizontal: false, vertical: true)
        assertFinds(XLScreenCheck.check(column(drawn)).problems, "one word per line")
        // Same frame as the drawn text (the words laid out in clear ink), but what shows is "1".
        let spoken = Text("Frame 1 is empty").font(Theme.caption).foregroundColor(.clear).frame(width: 82)
            .fixedSize(horizontal: false, vertical: true)
            .overlay { Text("1").font(.system(size: 13, weight: .semibold)) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Frame 1 is empty")
        let problems = XLScreenCheck.check(column(spoken)).problems
        XCTAssertFalse(problems.contains { $0.contains("one word per line") || $0.contains("mid-word") }, "\(problems)")
    }

    func testFindsAWordBrokenMidWord() {
        let narrow = Text("Unforgettable").font(Theme.display).frame(width: 150).padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.background)
        let problems = XLScreenCheck.check(narrow).problems
        XCTAssertTrue(problems.contains { $0.contains("mid-word") || $0.contains("hyphenated") }, "\(problems)")
    }

    func testFindsAMostlyBlankShot() {
        let short = Text("Tacos").padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.background)
        XCTAssertGreaterThan(XLScreenCheck.blankFraction(XLScreenCheck.check(short).image), 0.4)
        let full = tall.padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.background)
        XCTAssertLessThan(XLScreenCheck.blankFraction(XLScreenCheck.check(full).image), 0.4)
    }
}
