import XCTest
@testable import LoreCore

/// The profile photo: what a tap on it does, the viewer's buttons, the optimistic photo change
/// and the viewer's zoom and swipe-down rules.
final class AvatarTapTests: XCTestCase {
    private let photo = "https://example.com/avatars/u/avatar_1.jpg"

    // MARK: Tap

    func testOwnWithPhotoOpensTheViewerWithEditButtons() {
        XCTAssertEqual(avatarTapAction(isOwn: true, avatarURL: photo), .openViewer(canEdit: true))
    }

    func testOwnWithoutPhotoOpensThePicker() {
        XCTAssertEqual(avatarTapAction(isOwn: true, avatarURL: nil), .pickPhoto)
        XCTAssertEqual(avatarTapAction(isOwn: true, avatarURL: ""), .pickPhoto)
        XCTAssertEqual(avatarTapAction(isOwn: true, avatarURL: "  \n"), .pickPhoto)
    }

    func testFriendWithPhotoOpensTheViewerToLookOnly() {
        XCTAssertEqual(avatarTapAction(isOwn: false, avatarURL: photo), .openViewer(canEdit: false))
    }

    func testFriendWithoutPhotoDoesNothing() {
        XCTAssertEqual(avatarTapAction(isOwn: false, avatarURL: nil), .nothing)
        XCTAssertEqual(avatarTapAction(isOwn: false, avatarURL: ""), .nothing)
    }

    /// A photo just picked shows (optimistically) before it has a URL; tapping it opens it.
    func testAPendingPhotoCountsAsAPhoto() {
        XCTAssertEqual(avatarTapAction(isOwn: true, avatarURL: nil, pendingPhoto: true), .openViewer(canEdit: true))
    }

    func testHasPhoto() {
        XCTAssertTrue(avatarHasPhoto(photo))
        XCTAssertFalse(avatarHasPhoto(nil))
        XCTAssertFalse(avatarHasPhoto(""))
        XCTAssertFalse(avatarHasPhoto(" "))
    }

    func testAccessibility() {
        XCTAssertEqual(AvatarTapAction.openViewer(canEdit: true).accessibilityLabel, "Profile photo")
        XCTAssertEqual(AvatarTapAction.openViewer(canEdit: true).accessibilityHint, "Opens your photo")
        XCTAssertEqual(AvatarTapAction.openViewer(canEdit: false).accessibilityLabel, "Profile photo")
        XCTAssertEqual(AvatarTapAction.openViewer(canEdit: false).accessibilityHint, "Opens their photo")
        XCTAssertEqual(AvatarTapAction.pickPhoto.accessibilityLabel, "Profile photo")
        XCTAssertEqual(AvatarTapAction.pickPhoto.accessibilityHint, "Add a photo")
        XCTAssertNil(AvatarTapAction.nothing.accessibilityLabel)
        XCTAssertNil(AvatarTapAction.nothing.accessibilityHint)
    }

    // MARK: Viewer buttons

    func testViewerButtons() {
        XCTAssertEqual(AvatarViewerButton.buttons(canEdit: true), [.changePhoto, .editProfile])
        XCTAssertEqual(AvatarViewerButton.buttons(canEdit: true).map(\.title), ["Change photo", "Edit profile"])
        XCTAssertEqual(AvatarViewerButton.buttons(canEdit: false), [])
    }

    // MARK: Optimistic change

    func testASavedChangeShowsTheNewPhoto() {
        var tracker = AvatarChangeTracker()
        let token = tracker.begin()
        XCTAssertTrue(tracker.isLatest(token))
        XCTAssertEqual(tracker.settle(token, previous: nil, uploadedURL: photo), .saved(url: photo))
    }

    func testAFailedChangeRollsBackToThePhotoBefore() {
        var tracker = AvatarChangeTracker()
        let token = tracker.begin()
        XCTAssertEqual(tracker.settle(token, previous: "old", uploadedURL: nil), .rolledBack(to: "old"))
        XCTAssertEqual(tracker.settle(token, previous: nil, uploadedURL: nil), .rolledBack(to: nil))
        // An empty URL back from the server isn't a photo.
        XCTAssertEqual(tracker.settle(token, previous: "old", uploadedURL: ""), .rolledBack(to: "old"))
    }

    /// Two photos picked quickly: the first one finishing (either way) leaves the second alone.
    func testAnOlderChangeFinishingLateIsIgnored() {
        var tracker = AvatarChangeTracker()
        let first = tracker.begin()
        let second = tracker.begin()
        XCTAssertFalse(tracker.isLatest(first))
        XCTAssertEqual(tracker.settle(first, previous: "old", uploadedURL: nil), .superseded)
        XCTAssertEqual(tracker.settle(first, previous: "old", uploadedURL: photo), .superseded)
        XCTAssertEqual(tracker.settle(second, previous: "old", uploadedURL: photo), .saved(url: photo))
    }

    // MARK: Viewer gestures

    func testZoomIsClamped() {
        XCTAssertEqual(AvatarViewerGesture.clampedZoom(0.4), 1)
        XCTAssertEqual(AvatarViewerGesture.clampedZoom(2), 2)
        XCTAssertEqual(AvatarViewerGesture.clampedZoom(9), 4)
        XCTAssertEqual(AvatarViewerGesture.clampedZoom(.nan), 1)
        XCTAssertEqual(AvatarViewerGesture.clampedZoom(.infinity), 1)
    }

    func testSwipeDownCloses() {
        XCTAssertTrue(AvatarViewerGesture.shouldDismiss(translationY: 130, predictedEndY: 140, zoom: 1))
        // A quick flick that hasn't gone far yet.
        XCTAssertTrue(AvatarViewerGesture.shouldDismiss(translationY: 40, predictedEndY: 300, zoom: 1))
        // Too short and too slow.
        XCTAssertFalse(AvatarViewerGesture.shouldDismiss(translationY: 60, predictedEndY: 90, zoom: 1))
        // Upward never closes.
        XCTAssertFalse(AvatarViewerGesture.shouldDismiss(translationY: -200, predictedEndY: -400, zoom: 1))
        // Zoomed in, a drag pans instead.
        XCTAssertFalse(AvatarViewerGesture.shouldDismiss(translationY: 300, predictedEndY: 500, zoom: 2))
    }

    func testBackdropFadesAsYouPull() {
        XCTAssertEqual(AvatarViewerGesture.backdropOpacity(translationY: 0), 1)
        XCTAssertEqual(AvatarViewerGesture.backdropOpacity(translationY: -50), 1)
        XCTAssertEqual(AvatarViewerGesture.backdropOpacity(translationY: 100), 0.8, accuracy: 0.0001)
        XCTAssertEqual(AvatarViewerGesture.backdropOpacity(translationY: 1000), 0.4)
    }

    func testDoubleTapTogglesZoom() {
        XCTAssertEqual(AvatarViewerGesture.doubleTapTarget(from: 1), AvatarViewerGesture.doubleTapZoom)
        XCTAssertEqual(AvatarViewerGesture.doubleTapTarget(from: 3), 1)
    }

    func testPanStaysOnThePhoto() {
        XCTAssertEqual(AvatarViewerGesture.maxPan(zoom: 1, length: 400), 0)
        XCTAssertEqual(AvatarViewerGesture.maxPan(zoom: 2, length: 400), 200)
        XCTAssertEqual(AvatarViewerGesture.clampedPan(500, zoom: 2, length: 400), 200)
        XCTAssertEqual(AvatarViewerGesture.clampedPan(-500, zoom: 2, length: 400), -200)
        XCTAssertEqual(AvatarViewerGesture.clampedPan(50, zoom: 2, length: 400), 50)
        XCTAssertEqual(AvatarViewerGesture.clampedPan(50, zoom: 1, length: 400), 0)
    }
}
