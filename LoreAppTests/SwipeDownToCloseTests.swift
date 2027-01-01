import LoreCore
import MapKit
import SwiftUI
import XCTest
@testable import LoreApp

/// What a swipe down on a night or a photo may close (`SwipeDownToClose.swift`). The rules themselves are in
/// LoreCore's `SwipeDownCloseTests`.
@MainActor
final class SwipeDownToCloseTests: XCTestCase {
    private func scroller(content: CGSize, at y: CGFloat = 0) -> UIScrollView {
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.contentSize = content
        scroll.contentOffset.y = y
        return scroll
    }

    private func lets(_ views: UIView...) -> Bool {
        let page = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        for (outer, inner) in zip([page] + views, views) { outer.addSubview(inner) }
        return SwipeDownPanDriver.lets(views.last, in: page)
    }

    func testAPageAtItsTopLetsItAndOneFurtherDownScrolls() {
        let long = CGSize(width: 390, height: 3000)
        XCTAssertTrue(lets(scroller(content: long), UIView()))
        XCTAssertFalse(lets(scroller(content: long, at: 200), UIView()))
    }

    func testARowOfPhotosOnAPageDoesNotStopIt() {
        let long = CGSize(width: 390, height: 3000), row = CGSize(width: 1560, height: 800)
        XCTAssertTrue(lets(scroller(content: long), scroller(content: row), UIView()))
        XCTAssertFalse(lets(scroller(content: long, at: 200), scroller(content: row), UIView()))
    }

    func testAMapYouCanMoveAndWordsBeingTypedKeepTheirOwnDrags() {
        let map = MKMapView()
        XCTAssertFalse(lets(map))
        map.isScrollEnabled = false
        XCTAssertTrue(lets(map), "a map that's only a picture")
        XCTAssertFalse(lets(UITextView()))
        XCTAssertFalse(lets(UITextField()))
    }

    // MARK: Where it goes

    private func pans(_ view: UIView) -> Int {
        (view.gestureRecognizers ?? []).filter { $0.delegate is SwipeDownPanDriver }.count
    }

    private func spin(until done: () -> Bool) {
        let end = Date().addingTimeInterval(10)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }

    /// One pan on a page opened over the screen, none on the screen itself.
    func testItGoesOnThePageThatWasOpenedOnly() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let under = UIHostingController(rootView: Color.red.swipeDownClosesNight())
        window.rootViewController = under
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let night = UIHostingController(rootView: ScrollView { Text("WV Holiday Bar Crawl") }.swipeDownClosesNight())
        night.modalPresentationStyle = .overFullScreen
        under.present(night, animated: false)
        spin { self.pans(night.view) == 1 }
        XCTAssertEqual(pans(night.view), 1)
        XCTAssertEqual(pans(under.view), 0, "there's nothing under a tab to go back to")
        night.dismiss(animated: false)
    }

    // MARK: How a photo looks on the way

    func testAPulledPhotoUncoversTheScreenUnderIt() {
        var pull = PhotoPull()
        XCTAssertEqual(pull.backdrop, 1)
        XCTAssertEqual(pull.words, 1)
        pull.offset.height = 120
        XCTAssertLessThan(pull.backdrop, 1)
        XCTAssertEqual(pull.words, 0)
        pull.gone = true
        XCTAssertEqual(pull.backdrop, 0)
    }
}
