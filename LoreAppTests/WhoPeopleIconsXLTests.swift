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

    /// At AX3 the row of four people and "+" is laid out in more lines than at standard text.
    @MainActor
    func testRowWrapsToMoreLinesAtAccessibilitySizes() {
        let icons = ["Sam", "Jordan", "Priya Shah", "Dev"].map { WhoIcon(pending: $0) }
        let row = WhoIconRow(icons: icons, onRemove: { _ in }) { EmptyView() }
        let width = XLLayoutProbe.phone.width - 2 * XLLayoutProbe.pagePadding
        let standard = XLLayoutProbe.fittingSize(row, width: width, size: .large)
        let xl = XLLayoutProbe.fittingSize(row, width: width, size: .accessibility3)
        XCTAssertLessThanOrEqual(standard.width, width + 0.5)
        XCTAssertLessThanOrEqual(xl.width, width + 0.5, "the row never runs past the screen")
        XCTAssertGreaterThanOrEqual(xl.height, 3 * WhoIconMetrics.maxCircle,
                                    "five 88 pt tiles two across take three lines")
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

/// "Add by phone number" was too wide to sit centred beside Cancel, so the bar pushed it right
/// (CI screenshot who-phone). No sheet title is wider than "Add someone", which centres at XL.
final class AddPersonSheetTitleTests: XCTestCase {
    private func width(_ s: String) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 17, weight: .semibold)]).width
    }

    func testEveryTitleFitsCentredBesideCancel() {
        let limit = width("Add someone") * 1.04
        let stages: [AddPersonStage] = [.name, .searching, .options(contactsOff: false), .phone,
                                        .qr(link: "https://example.com")]
        for stage in stages {
            let title = AddPersonSheet.title(for: stage)
            XCTAssertLessThanOrEqual(width(title), limit, "\(title) is too wide to centre")
        }
    }

    func testPhoneStageTitle() {
        XCTAssertEqual(AddPersonSheet.title(for: .phone), "Add a number")
    }
}
