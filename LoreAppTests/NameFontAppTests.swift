import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Make it yours: the name font on your profile header. Glam is the facelift's own name font, so
/// nobody's header changes until they pick another.
final class NameFontAppTests: XCTestCase {
    func testGlamIsExactlyTheHeadersNameFont() {
        XCTAssertEqual(Facelift.Fonts.name(.glam, size: 50, relativeTo: .largeTitle), FaceliftProfileHeader.nameFont)
    }

    func testThePickerReadsThisAccountsKey() {
        if let key = NameFontStore.key(userId: SupabaseAPI.shared.userId) {
            XCTAssertEqual(NameFontPicker.storageKey, key)
        } else {
            XCTAssertEqual(NameFontPicker.storageKey, "lore.nameFont.signedOut")
        }
    }
}
