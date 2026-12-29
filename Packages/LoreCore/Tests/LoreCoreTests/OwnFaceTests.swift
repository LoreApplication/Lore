import XCTest
@testable import LoreCore

final class OwnFaceTests: XCTestCase {
    func testThePlusIsOnlyForALetterThatIsKnownToHaveNoPhoto() {
        XCTAssertTrue(OwnFace.asksForPhoto(isKnown: true, url: nil, hasPhotoOnPhone: false))
        XCTAssertTrue(OwnFace.asksForPhoto(isKnown: true, url: " ", hasPhotoOnPhone: false))
        XCTAssertFalse(OwnFace.asksForPhoto(isKnown: false, url: nil, hasPhotoOnPhone: false), "it may have one")
        XCTAssertFalse(OwnFace.asksForPhoto(isKnown: true, url: "https://example.com/me.jpg", hasPhotoOnPhone: false))
        XCTAssertFalse(OwnFace.asksForPhoto(isKnown: true, url: nil, hasPhotoOnPhone: true), "it's on its way")
        XCTAssertFalse(OwnFace.asksForPhoto(isKnown: true, url: nil, hasPhotoOnPhone: false, tapIsFree: false))
    }

    func testOnlyAFileStorageWillNeverTakeIsGivenUpOn() {
        XCTAssertTrue(OwnFace.isRefusedForGood(status: 413))
        for status in [400, 401, 408, 429, 500, 503] { XCTAssertFalse(OwnFace.isRefusedForGood(status: status)) }
    }

    func testTheRowOpensThePickerOnlyWhenJustThePhotoIsMissing() {
        XCTAssertEqual(ProfileMissing(displayName: "Sam Lee", hasPhoto: false)?.opensPicker, true)
        XCTAssertEqual(ProfileMissing(displayName: "Sam", hasPhoto: false)?.opensPicker, false)
        XCTAssertEqual(ProfileMissing(displayName: "Sam", hasPhoto: true)?.opensPicker, false)
    }

    func testTheSignUpWords() {
        XCTAssertEqual(FirstRunCopy.photoAction(hasPhoto: false, failed: false), "Add a photo")
        XCTAssertEqual(FirstRunCopy.photoAction(hasPhoto: true, failed: false), "Change photo")
        XCTAssertTrue(FirstRunCopy.photoAction(hasPhoto: true, failed: true).contains("Try again"))
    }
}
