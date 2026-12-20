import XCTest
import LoreCore

/// The simpler share editor: one strip, a tap adds or takes off, a star marks the Main photo.
final class ShareEditorStripTests: XCTestCase {
    func testAPhotoOffTheCardHasNoMark() {
        XCTAssertEqual(ShareEditorStrip.mark(position: nil), .off)
        XCTAssertEqual(ShareEditorStrip.mark(position: -1), .off)
    }

    /// #216: the first frame is the Main photo (the chosen cover leads the card).
    func testTheFirstFrameIsTheMainPhoto() {
        XCTAssertEqual(ShareEditorStrip.mark(position: 0), .main)
        XCTAssertEqual(ShareEditorStrip.mark(position: 1), .frame(2))
        XCTAssertEqual(ShareEditorStrip.mark(position: 3), .frame(4))
    }

    func testOnlyAPickedPhotoThatIsntMainHasAStarButton() {
        XCTAssertFalse(ShareEditorStrip.starMakesMain(.off))
        XCTAssertFalse(ShareEditorStrip.starMakesMain(.main))
        XCTAssertTrue(ShareEditorStrip.starMakesMain(.frame(2)))
    }

    func testVoiceOverSaysWhereThePhotoIs() {
        XCTAssertEqual(ShareEditorStrip.spokenState(.off), "Not on the card")
        XCTAssertEqual(ShareEditorStrip.spokenState(.main), "On the card, Main photo")
        XCTAssertEqual(ShareEditorStrip.spokenState(.frame(3)), "On the card, frame 3")
    }

    func testOneStripNightPhotosThenLibraryEachOnce() {
        XCTAssertEqual(ShareEditorStrip.order(nightPhotos: ["a", "b", "a"], libraryPhotos: ["library:2", "library:1", "b"]),
                       ["a", "b", "library:2", "library:1"])
        XCTAssertEqual(ShareEditorStrip.order(nightPhotos: [], libraryPhotos: []), [])
    }

    func testTheLibraryNoteWaitsForALibraryPhoto() {
        XCTAssertFalse(ShareEditorStrip.showsLibraryNote(libraryCount: 0))
        XCTAssertTrue(ShareEditorStrip.showsLibraryNote(libraryCount: 1))
    }

    /// Short helper text instead of the long paragraph: one line, no "arrows" (they're in Options).
    func testTheHelperIsOneShortLine() {
        let line = ShareEditorStrip.helpLead + "★" + ShareEditorStrip.helpTail
        XCTAssertLessThanOrEqual(line.count, 70)
        XCTAssertFalse(line.lowercased().contains("arrow"))
        XCTAssertFalse(ShareEditorStrip.helpSpoken.contains("★"))
        XCTAssertEqual(ShareEditorStrip.optionsTitle, "Options")
    }
}
