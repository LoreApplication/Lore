import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// New-user empty states (Dec 17): each block fits the phone at accessibility XL text, and the
/// Gallery only offers "Log a night" on your own profile.
@MainActor
final class EmptyStateViewsTests: XCTestCase {
    private let phoneWidth: CGFloat = 393

    func testEveryEmptyStateFitsThePhoneAtXL() {
        let blocks: [(copy: EmptyStateCopy, screen: StateScreen)] = [
            (EmptyStates.profileNights, .nights), (EmptyStates.profileGallery, .gallery), (EmptyStates.activity, .activity),
        ]
        for (copy, screen) in blocks {
            let size = XLLayoutProbe.fittingSize(EmptyStateBlock(copy: copy, screen: screen), width: phoneWidth)
            XCTAssertLessThanOrEqual(size.width, phoneWidth + 1, copy.line)
            XCTAssertGreaterThan(size.height, 44, "\(copy.line): the line and a 44pt button")
        }
    }

    func testGalleryEmptyStateIsOwnOnly() {
        // Someone else's empty Gallery keeps its plain line: nothing for you to log there.
        let friend = ProfileGalleryView(photos: [], isOwn: false, onOpen: { _ in })
        XCTAssertNil(friend.onLogNight)
        let own = ProfileGalleryView(photos: [], isOwn: true, onOpen: { _ in }, onLogNight: {})
        XCTAssertNotNil(own.onLogNight)
        XCTAssertGreaterThan(XLLayoutProbe.fittingSize(own, width: phoneWidth).height,
                             XLLayoutProbe.fittingSize(friend, width: phoneWidth).height,
                             "your own empty Gallery has its button")
    }
}
