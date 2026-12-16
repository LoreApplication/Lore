import XCTest
@testable import LoreCore

/// Ben's review of #297 (fixes from #278): the night list's rank column, the share editor's tile
/// captions, and Edit profile's controls while a photo or the profile is saving.
final class UIFixes278CoreTests: XCTestCase {

    // MARK: Rank column

    func testDigits() {
        XCTAssertEqual(NightRankColumn.digits(nil), 0)
        XCTAssertEqual(NightRankColumn.digits(7), 1)
        XCTAssertEqual(NightRankColumn.digits(42), 2)
        XCTAssertEqual(NightRankColumn.digits(128), 3)
        XCTAssertEqual(NightRankColumn.digits(1000), 4)
    }

    /// The column holds at least two digits, and the list's widest rank.
    func testTemplateFollowsTheWidestRank() {
        XCTAssertEqual(NightRankColumn.template(widestRank: nil), "00")
        XCTAssertEqual(NightRankColumn.template(widestRank: 3), "00")
        XCTAssertEqual(NightRankColumn.template(widestRank: 99), "00")
        XCTAssertEqual(NightRankColumn.template(widestRank: 100), "000")
        XCTAssertEqual(NightRankColumn.template(widestRank: 1234), "0000")
        XCTAssertEqual(NightRankColumn.templateDigits(widestRank: 512), 3)
    }

    /// Never narrower than main's column, and wider when the digits need it. Main's column was
    /// the minimum alone (at most 40 pt): at AX5 three digits need about 90 pt.
    func testWidthIsTheMinimumOrTheDigitsWhicheverIsMore() {
        XCTAssertEqual(NightRankColumn.width(minimum: 24, templateWidth: 18.2), 24)
        XCTAssertEqual(NightRankColumn.width(minimum: 40, templateWidth: 87.3), 88)
        XCTAssertGreaterThan(NightRankColumn.width(minimum: 40, templateWidth: 87.3), 40, "main's cap")
    }

    // MARK: Tile caption

    func testCaptionKeepsItsSizeWhenTheLongestWordFits() {
        XCTAssertEqual(TileCaptionSize.pointSize(scaled: 10.5, longestWordWidth: 52, tileWidth: 76, floor: 10.5), 10.5)
        XCTAssertEqual(TileCaptionSize.pointSize(scaled: 19, longestWordWidth: 69, tileWidth: 76, floor: 10.5), 19)
    }

    /// A word UIKit measures as an exact fit still shrinks, because SwiftUI draws it a few
    /// percent wider (the noah-mac failure: 76 pt measured, 77.3 pt drawn).
    func testAWordMeasuredAsAnExactFitStillShrinks() {
        let size = TileCaptionSize.pointSize(scaled: 19, longestWordWidth: 76, tileWidth: 76, floor: 10.5)
        XCTAssertLessThan(size, 19)
        XCTAssertLessThanOrEqual(76 * size / 19 * 1.04, 76, "fits even if drawn 4% wider than measured")
    }

    /// "Employees" too wide at the cap: the caption shrinks just enough that it fits on one line.
    func testCaptionShrinksSoALongWordDoesNotBreak() {
        let size = TileCaptionSize.pointSize(scaled: 19, longestWordWidth: 95, tileWidth: 76, floor: 10.5)
        XCTAssertLessThan(size, 19)
        XCTAssertLessThanOrEqual(95 * size / 19 * 1.04, 76, "fits even if drawn 4% wider than measured")
        XCTAssertGreaterThan(size, 10.5)
    }

    func testCaptionNeverGoesBelowTheFloor() {
        XCTAssertEqual(TileCaptionSize.pointSize(scaled: 12, longestWordWidth: 400, tileWidth: 76, floor: 10.5), 10.5)
    }

    func testLongestWord() {
        XCTAssertEqual(TileCaptionSize.longestWord("Employees Only"), "Employees")
        XCTAssertEqual(TileCaptionSize.longestWord("Bar Pisellino"), "Pisellino")
        XCTAssertEqual(TileCaptionSize.longestWord("Dante"), "Dante")
        XCTAssertEqual(TileCaptionSize.longestWord(""), "")
    }

    // MARK: Edit profile while saving

    private func status(saving: Bool = false, uploading: Bool = false, inFlight: Bool = false) -> EditProfileStatus {
        EditProfileStatus(savingProfile: saving, uploadingHere: uploading, photoChangeInFlight: inFlight)
    }

    func testIdle() {
        let idle = status()
        XCTAssertEqual(idle.saveTitle, "Save profile")
        XCTAssertFalse(idle.saveDisabled)
        XCTAssertTrue(idle.canCancel)
        XCTAssertFalse(idle.showsSpinner)
        XCTAssertFalse(idle.pickerDisabled)
        XCTAssertEqual(idle.photoLine, "Change photo")
        XCTAssertEqual(idle.cameraLabel, "Change photo")
        XCTAssertNil(idle.announcement)
    }

    /// A viewer photo still saving: spinner, the waiting line, VoiceOver told, no second pick,
    /// and Save stays available (it waits for the photo).
    func testAPhotoFromTheViewerStillSaving() {
        let waiting = status(inFlight: true)
        XCTAssertTrue(waiting.showsSpinner)
        XCTAssertEqual(waiting.photoLine, "Saving your new photo…")
        XCTAssertEqual(waiting.cameraLabel, "Saving your new photo")
        XCTAssertEqual(waiting.announcement, "Saving your new photo")
        XCTAssertTrue(waiting.pickerDisabled)
        XCTAssertFalse(waiting.saveDisabled, "Save waits for the photo instead of refusing")
        XCTAssertTrue(waiting.canCancel)
    }

    /// Save tapped while that photo saves: Cancel and swipe-down are off until it's done, so a
    /// Cancel can't put the fields back under a save that then reports success.
    func testSavingWaitsWithCancelOff() {
        let saving = status(saving: true, inFlight: true)
        XCTAssertEqual(saving.saveTitle, "Saving…")
        XCTAssertTrue(saving.saveDisabled)
        XCTAssertFalse(saving.canCancel)
        XCTAssertTrue(saving.pickerDisabled)
        XCTAssertFalse(status(saving: true).canCancel)
    }

    func testThisSheetsOwnUploadBlocksSave() {
        let uploading = status(uploading: true)
        XCTAssertTrue(uploading.saveDisabled)
        XCTAssertTrue(uploading.showsSpinner)
        XCTAssertTrue(uploading.canCancel)
        XCTAssertEqual(uploading.photoLine, "Change photo")
    }
}
