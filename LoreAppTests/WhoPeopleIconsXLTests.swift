import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// "Who was there?" circles at accessibility sizes (CI screenshots who-people-xl and
/// who-contacts-xl, run 49042291954): the ✕ and the badge grew with the text while the circle
/// stayed 44 pt, so they covered it and the initials disappeared. The circle now grows too
/// (capped), and the ✕, badge and initials are sized from it.
final class WhoIconMetricsTests: XCTestCase {
    func testCircleIsNeverBelow44Points() {
        XCTAssertEqual(WhoIconMetrics.circleSize(scaled: 44), 44)
        XCTAssertEqual(WhoIconMetrics.circleSize(scaled: 36), 44, "small text sizes keep the 44 pt circle")
    }

    func testCircleGrowsWithTheTextAndIsCapped() {
        XCTAssertEqual(WhoIconMetrics.circleSize(scaled: 70), 70)
        XCTAssertEqual(WhoIconMetrics.circleSize(scaled: 103), 88, "AX3 would be about 103 pt")
        XCTAssertEqual(WhoIconMetrics.circleSize(scaled: 130), 88)
    }

    /// The ✕ and the badge sit in the circle's corners and leave its middle, where the initials
    /// are, clear at every size.
    func testRemoveAndBadgeStaySmallBesideTheCircle() {
        for circle: CGFloat in [44, 60, 88] {
            XCTAssertLessThanOrEqual(WhoIconMetrics.removeGlyphSize(circle: circle), circle * 0.4, "✕ at \(circle)")
            XCTAssertLessThanOrEqual(WhoIconMetrics.badgeSize(circle: circle), circle * 0.4, "badge at \(circle)")
            XCTAssertGreaterThanOrEqual(WhoIconMetrics.initialsSize(circle: circle), circle * 0.4,
                                        "initials at \(circle)")
        }
        XCTAssertEqual(WhoIconMetrics.removeGlyphSize(circle: 44), 17, "standard size is unchanged")
    }

    /// Standard text keeps the 64 pt columns; every column is wider than its circle and ✕, so
    /// the row wraps by whole columns instead of squeezing a circle.
    func testColumnsHoldTheCircleAtEverySize() {
        XCTAssertEqual(WhoIconMetrics.columnWidth(label: 64, circle: 44), 64)
        for (label, circle) in [(CGFloat(64), CGFloat(44)), (110, 70), (160, 88), (220, 88)] {
            let column = WhoIconMetrics.columnWidth(label: label, circle: circle)
            XCTAssertGreaterThan(column, circle + WhoIconMetrics.removeGlyphSize(circle: circle) * 0.35,
                                 "label \(label), circle \(circle)")
            XCTAssertLessThanOrEqual(column, 220)
        }
    }

    /// At AX3 the row of four people is laid out in more lines than at standard text.
    @MainActor
    func testRowWrapsToMoreLinesAtAccessibilitySizes() {
        let icons = ["Sam", "Jordan", "Priya Shah", "Dev"].map { WhoIcon(pending: $0) }
        let row = WhoIconRow(icons: icons, onRemove: { _ in })
        let width = XLLayoutProbe.phone.width - 2 * XLLayoutProbe.pagePadding
        let standard = XLLayoutProbe.fittingSize(row, width: width, size: .large)
        let xl = XLLayoutProbe.fittingSize(row, width: width, size: .accessibility3)
        XCTAssertLessThanOrEqual(standard.width, width + 0.5)
        XCTAssertLessThanOrEqual(xl.width, width + 0.5, "the row never runs past the screen")
        XCTAssertGreaterThanOrEqual(xl.height, 2 * WhoIconMetrics.maxCircle,
                                    "four 88 pt tiles two across take two lines")
    }
}

/// The invite badge is the same on every screen: the paper plane once their invite went out
/// (before the invite step or during it), the clock until then (CI screenshots who-people and
/// who-invite-batch showed Priya both ways).
final class BatchInviteBadgeTests: XCTestCase {
    private let priya = PendingPerson(name: "Priya Shah", phone: "+15552010001", invited: true)
    private let dev = PendingPerson(name: "Dev", phone: "+15552010002")

    func testSomeoneAlreadyInvitedShowsThePlane() {
        XCTAssertTrue(BatchInviteView.showsInvited(priya, result: nil))
        XCTAssertEqual(BatchInviteView.caption(priya, result: nil), "Invite sent")
    }

    func testSomeoneNotInvitedShowsTheClockUntilTheirTextGoes() {
        XCTAssertFalse(BatchInviteView.showsInvited(dev, result: nil))
        XCTAssertFalse(BatchInviteView.showsInvited(dev, result: .skipped))
        XCTAssertFalse(BatchInviteView.showsInvited(dev, result: .failed))
        XCTAssertTrue(BatchInviteView.showsInvited(dev, result: .sent))
        XCTAssertEqual(BatchInviteView.caption(dev, result: nil), "+1 (555) 201-0002")
        XCTAssertEqual(BatchInviteView.caption(dev, result: .sent), "Invite sent")
    }

    /// A name on its own has no number: their turn opens the share sheet with their link.
    func testANameOnItsOwnGetsALinkToShare() {
        let theo = PendingPerson(name: "Theo")
        XCTAssertEqual(BatchInviteView.caption(theo, result: nil), "Gets a link to share")
        XCTAssertEqual(BatchInviteView.caption(theo, result: .sent), "Invite sent")
    }

    /// "Who was there?" draws the same state from the same person.
    func testWhoWasThereAgreesWithTheInviteStep() {
        var people = WhoPeople(person: "", tagged: [])
        people.addPending(priya.name)
        people.addPending(dev.name)
        let icons = people.icons(invited: [priya.key])
        for (icon, person) in zip(icons, [priya, dev]) {
            XCTAssertEqual(icon.kind, .pending(invited: BatchInviteView.showsInvited(person, result: nil)), person.name)
        }
    }
}

/// The search field's prompt doesn't wrap, so at accessibility sizes it shrank to fit the long
/// one (CI screenshot who-selected-xl). There it is short instead.
final class WhoSearchFieldPromptTests: XCTestCase {
    func testTheShortPromptAtAccessibilitySizes() {
        XCTAssertEqual(WhoSearchField.placeholder(at: .large), "Search friends or type a name")
        XCTAssertEqual(WhoSearchField.placeholder(at: .xxxLarge), "Search friends or type a name")
        XCTAssertEqual(WhoSearchField.placeholder(at: .accessibility1), "Search or add")
        XCTAssertEqual(WhoSearchField.placeholder(at: .accessibility5), "Search or add")
    }
}

/// Ben's screenshot audit, Dec 13 (CI who-invite-batch-xl, who-contacts, who-search-xl).
final class WhoAuditDec13Tests: XCTestCase {
    /// The badge sat 0.2 of its size past the circle, so at XL it reached to within about 1 pt
    /// of "to share" and "Invite sent". It now stays inside the circle's bounds, and the text
    /// beside the circle keeps at least 8 pt from it at every size.
    func testBadgeStaysInsideTheCircleWithRoomBeforeTheText() {
        for circle: CGFloat in [44, 60, 88] {
            XCTAssertEqual(WhoIconMetrics.badgeOverhang(circle: circle), 0, "badge at \(circle)")
            XCTAssertLessThanOrEqual(WhoIconMetrics.badgeSize(circle: circle), circle, "badge fits at \(circle)")
            XCTAssertGreaterThanOrEqual(WhoIconMetrics.badgeToTextGap(circle: circle), 8, "gap at \(circle)")
        }
    }

    /// "Jordan / On Lore as @jordanlee" was a grey circle with a faint white J (1.6:1). It now
    /// uses the screen's circle: the initial in accent on the accent wash, which reads at AA.
    func testAContactOnLoreGetsTheScreensCircle() {
        let jordan = SBFriend(id: "0de00000-0000-4000-8000-0000000000b2", username: "jordanlee",
                              displayName: "Jordan", avatarUrl: nil)
        let result = ContactPickResult(contact: PickedContact(id: "c1", givenName: "Jordan", fullName: "Jordan Lee",
                                                              phones: ["555-0101"]),
                                       outcome: .tag(jordan, following: false))
        let icon = ContactPickRow.loreIcon(result)
        XCTAssertEqual(icon?.kind, .lore(jordan))
        XCTAssertEqual(icon?.initials, "J")
        for style in [UIUserInterfaceStyle.light, .dark] {
            func hex(_ c: Color) -> UInt32 {
                let ui = UIColor(c).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
                return byte(r) << 16 | byte(g) << 8 | byte(b)
            }
            XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(hex(Theme.accent), hex(Theme.accentWash)), 4.5,
                                        "initial on its circle, \(style == .dark ? "dark" : "light")")
        }
        let maya = ContactPickResult(contact: PickedContact(id: "c2", givenName: "Maya", fullName: "Maya Fields",
                                                            phones: ["555-0102"]),
                                     outcome: .invite(name: "Maya"))
        XCTAssertNil(ContactPickRow.loreIcon(maya), "not on Lore: no Lore circle")
    }

    /// At XL a number wrapped after its area code ("(555)" / "201-0011"). It now stays on one
    /// line: as tall as a one-line caption in a column as narrow as the XL rows'.
    @MainActor
    func testANumberStaysOnOneLineAtXL() {
        let oneLine = XLLayoutProbe.fittingSize(PhoneNumberText(number: "1"), width: 160).height
        for number in ["(555) 201-0011", "+1 (555) 201-0002"] {
            let size = XLLayoutProbe.fittingSize(PhoneNumberText(number: number), width: 160)
            XCTAssertLessThanOrEqual(size.height, oneLine + 0.5, number)
            XCTAssertLessThanOrEqual(size.width, 160.5, number)
        }
    }

    /// Only a number gets the one-line treatment on "Send the night to …".
    func testTheInviteStepKnowsWhenItsCaptionIsANumber() {
        XCTAssertTrue(BatchInviteView.captionIsNumber(PendingPerson(name: "Dev", phone: "+15552010002"), result: nil))
        XCTAssertFalse(BatchInviteView.captionIsNumber(PendingPerson(name: "Theo"), result: nil))
        XCTAssertFalse(BatchInviteView.captionIsNumber(PendingPerson(name: "Dev", phone: "+15552010002"), result: .sent))
        XCTAssertFalse(BatchInviteView.captionIsNumber(PendingPerson(name: "Priya", phone: "+15552010001", invited: true),
                                                       result: nil))
    }
}
