import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// The #335 screenshot audit's fixes on the log flow: "Who was there?", the invite step, the stop
/// cards and the morning draft. Offline, made-up people only.
@MainActor
final class Audit335LogTests: XCTestCase {

    private let pending = [PendingPerson(name: "Nia Brooks", phone: "(555) 201-0001", invited: true),
                           PendingPerson(name: "Dev", phone: "(555) 201-0002"),
                           PendingPerson(name: "Theo")]

    private var inviteStep: some View {
        XLLayoutProbe.flowPage(BatchInviteView(invitees: pending, nightTitle: "Karaoke for Kemi", onDone: {}))
    }

    /// 33 and 34: at accessibility sizes Save and Skip (and the invite step's buttons) were pinned
    /// over a third of the screen. They now follow the list, so it runs down to the page's edge; at
    /// standard sizes they stay pinned, and the list stops above both of them.
    func testButtonsFollowTheListOnlyAtAccessibilitySizes() throws {
        let screens: [(String, AnyView)] = [("the invite step", AnyView(inviteStep)),
                                            ("who was there", AnyView(FasterTaggingShot()))]
        for (name, screen) in screens {
            let pinned = try XCTUnwrap(XLLayoutProbe.scrollViews(screen, size: .large).first, name)
            let xl = try XCTUnwrap(XLLayoutProbe.scrollViews(screen, size: .accessibility3).first, name)
            // Two buttons of at least 44 pt.
            XCTAssertGreaterThan(xl.frame.maxY, pinned.frame.maxY + 88,
                                 "\(name): \(xl.frame) at XL, \(pinned.frame) at the standard size")
            XCTAssertGreaterThan(xl.contentHeight, xl.frame.height, "\(name): the buttons are there to scroll to")
        }
    }

    /// 106: a picked result's pin took more room than the others, so its text sat further right.
    func testAPickedPinTakesTheSameRoom() {
        for size in [DynamicTypeSize.large, .accessibility3] {
            let plain = XLLayoutProbe.fittingSize(StopSearchPin(number: 2), width: 200, size: size)
            let picked = XLLayoutProbe.fittingSize(StopSearchPin(number: 2, selected: true), width: 200, size: size)
            XCTAssertEqual(plain.width, picked.width, accuracy: 0.1, "\(size)")
            XCTAssertEqual(plain.height, picked.height, accuracy: 0.1, "\(size)")
        }
    }

    /// 101: the remove control keeps its name for VoiceOver when it's drawn as "✕ Remove".
    func testRemoveKeepsItsNameAtAccessibilitySizes() throws {
        let stop = StopDraft(tmpId: "t1", name: "Dante", category: .drinks, area: "West Village", timeMinutes: 21 * 60 + 15)
        let view = TimelineSection(stops: .constant([stop]), quiet: true).padding()
        for size in [DynamicTypeSize.large, .accessibility3] {
            try ScreenElements.read(view, size: size) { elements in
                XCTAssertNotNil(ScreenElements.button("Remove Dante", in: elements),
                                "\(size): \(ScreenElements.labels(elements))")
            }
        }
    }

    /// 109: the arrow is glued to the last word on screen; the link's name keeps a plain space.
    func testALinksArrowDoesntChangeItsName() throws {
        let view = TextLinkButton(title: "Compare your ranks →") {}.padding()
        try ScreenElements.read(view) { elements in
            XCTAssertNotNil(ScreenElements.button("Compare your ranks →", in: elements),
                            "\(ScreenElements.labels(elements))")
        }
    }
}
