import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Small layout problems seen in the first-hour screenshots.
@MainActor
final class FirstHourLayoutTests: XCTestCase {

    private func width<V: View>(_ view: V, offered: CGFloat = 1000, size: DynamicTypeSize) -> CGFloat {
        XLLayoutProbe.fittingSize(view, width: offered, size: size).width
    }

    /// Regression: when "with Al" moved to the next line, the dot stayed behind after the name.
    func testBylineLeavesNoDotAfterTheNameWhenItWraps() {
        for size in [DynamicTypeSize.large, .accessibility3] {
            let name = width(Text("christopher").font(Theme.body).fontWeight(.bold), size: size)
            let whole = width(FeedByline(who: "christopher", person: "Al"), size: size)
            XCTAssertGreaterThan(whole, name * 1.2, "on one line with room: \(size)")
            // Room for the name and a dot, not for "with Al" after it.
            let wrapped = XLLayoutProbe.fittingSize(FeedByline(who: "christopher", person: "Al"),
                                                    width: name * 1.2, size: size)
            XCTAssertEqual(wrapped.width, name, accuracy: 1.5, "only the name on the first line: \(size)")
            XCTAssertGreaterThan(wrapped.height,
                                 XLLayoutProbe.fittingSize(FeedByline(who: "christopher", person: ""),
                                                           width: 1000, size: size).height * 1.5)
        }
    }

    /// Regression: the photo icon is wider than the calendar's, which pushed its title over.
    func testSourceIconsTakeTheSameWidth() {
        for size in [DynamicTypeSize.large, .xxxLarge] {
            XCTAssertEqual(width(ImportSourceIcon(name: "calendar"), size: size),
                           width(ImportSourceIcon(name: "photo"), size: size), accuracy: 0.1)
        }
    }

    /// Regression: an opened night's place name, kind and time kept their size at large text.
    func testOpenedNightStopGrowsWithTheText() {
        let venue = Venue(id: "s", name: "Westlight", category: .drinks, eveningId: "n", bucket: .fine,
                          subtype: "Bar", timeMinutes: 20 * 60)
        // The round 3 night page (#218) shows each stop as a NightPageStopRow.
        let row = NightPageStopRow(venue: venue, highlight: false)
            .fixedSize(horizontal: false, vertical: true)
        let standard = XLLayoutProbe.fittingSize(row, width: 357, size: .large)
        let xl = XLLayoutProbe.fittingSize(row, width: 357, size: .accessibility3)
        XCTAssertGreaterThan(xl.height, standard.height * 2)
        XCTAssertLessThanOrEqual(xl.width, 358)
    }

    /// Regression: the recap cut "Smalls Jazz Club" to "Smalls Jazz Cl…" at the normal text size.
    /// The round 3 night page (#218) shows each stop as a NightPageStopRow, whose kind of place
    /// is always on its own line under the name, so the name has the whole width: a name that
    /// fits stays on one line, and a name longer than the page wraps instead of being cut.
    func testOpenedNightStopShowsTheWholeName() {
        func height(_ name: String) -> CGFloat {
            let venue = Venue(id: "s", name: name, category: .activity, eveningId: "n", bucket: .loved,
                              subtype: "Music venue", area: "New York, NY", timeMinutes: 21 * 60)
            let row = NightPageStopRow(venue: venue, highlight: false)
                .fixedSize(horizontal: false, vertical: true)
            return XLLayoutProbe.fittingSize(row, width: 357, size: .large).height
        }
        let short = height("Dante")
        XCTAssertEqual(height("Smalls Jazz Club"), short, accuracy: 0.5, "a name that fits keeps one line")
        XCTAssertGreaterThan(height("The Metropolitan Museum of Art Roof Garden Bar"), short + 15,
                             "a name longer than the page wraps")
    }

    /// Regression: the log form's stop card broke a short two-word name mid-word ("Staye / d in",
    /// back when New Year's Eve offered a "Stayed in" stop) at the largest text, because the star
    /// and the X shared its line. A short name still stays on one line.
    func testShortStopNameStaysOnOneLineAtLargeText() {
        let width = XLLayoutProbe.phone.width - 2 * XLLayoutProbe.pagePadding
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            func height(_ name: String) -> CGFloat {
                let stop = StopDraft(tmpId: "t1", name: name, category: .other, timeMinutes: 21 * 60)
                return XLLayoutProbe.fittingSize(TimelineSection(stops: .constant([stop])), width: width, size: size).height
            }
            XCTAssertEqual(height("Le Bain"), height("A"), accuracy: 0.5, "\(size)")
        }
    }

    /// Regression: Profile's category names broke in the middle of a word at large text.
    func testCategoryNamesStayOnOneLine() {
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility3] {
            func height(_ label: String) -> CGFloat {
                XLLayoutProbe.fittingSize(StatBarRow(label: label, count: 12, maxCount: 12, fill: Theme.accent) {
                    Circle().frame(width: 9, height: 9)
                }, width: 300, size: size).height
            }
            for cat in Category.allCases {
                XCTAssertEqual(height(cat.label), height("A"), accuracy: 0.5, "\(cat.label) at \(size)")
            }
        }
    }

    /// Regression: the share and edit icons outgrew their 30pt circles and were cut off.
    func testNightCardIconsStayInTheirCircle() {
        for icon in ["square.and.arrow.up", "pencil"] {
            let size = XLLayoutProbe.fittingSize(NightCardIcon(systemName: icon), width: 300, size: .accessibility3)
            XCTAssertLessThanOrEqual(hypot(size.width, size.height), 30, icon)
        }
    }
}
