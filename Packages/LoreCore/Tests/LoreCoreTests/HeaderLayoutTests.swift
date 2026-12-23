import XCTest
@testable import LoreCore

/// Ben's Dec 22 review: Feed's header about 30% shorter, and a more compact profile banner that
/// holds Following and Edit profile.
final class HeaderLayoutTests: XCTestCase {

    private func ratio(_ a: UInt32, _ b: UInt32) -> Double { ColorMath.contrastRatio(a, b) }
    private func blend(_ top: UInt32, _ bottom: UInt32, _ alpha: Double) -> UInt32 {
        OnboardingBackdropSpec.blend(top, over: bottom, alpha: alpha)
    }

    // MARK: Feed

    func testFeedsHeaderIsAboutThirtyPercentShorter() {
        // 8 over a 58 pt wordmark, 2, a 12 pt date line, 12 under it.
        let before = 8 + 58 + 2 + 12 * FeedHeaderSpec.monoLine + 12
        XCTAssertEqual(FeedHeaderSpec.height / before, 0.70, accuracy: 0.03)
    }

    func testTheBellStaysAFullTapTargetAndFitsTheHeader() {
        XCTAssertGreaterThanOrEqual(FeedHeaderSpec.bell, 44)
        XCTAssertGreaterThanOrEqual(FeedHeaderSpec.height, FeedHeaderSpec.bell)
        XCTAssertEqual(FeedHeaderSpec.wordmark, FeedHeaderSpec.bell, "the wordmark and the bell balance")
    }

    func testTheWordmarkGrowsALittleWithTheText() {
        XCTAssertGreaterThan(FeedHeaderSpec.wordmarkMax, FeedHeaderSpec.wordmark)
        XCTAssertLessThan(FeedHeaderSpec.wordmarkMax, 58, "never back to its old size")
    }

    // MARK: Profile

    func testTheBannerIsShorterEvenWithTheButtonsInIt() {
        // 20, photo 48, 10, a 50 pt name, 2, handle 18, 22, stats, 30: with no buttons in it.
        let before = 20 + 48 + 10 + 50 * ProfileBannerSpec.nameLine + 2 + 18 + 22 + ProfileBannerSpec.statsRow + 30
        XCTAssertLessThan(ProfileBannerSpec.height, before * 0.92)
        XCTAssertGreaterThan(ProfileBannerSpec.height, before * 0.75, "only slightly shorter")
    }

    func testTheButtonsKeepAFullTapTarget() {
        XCTAssertEqual(ProfileBannerSpec.button + 2 * ProfileBannerSpec.buttonHitOutset, 44)
        // Stacked at big text, their tap areas meet and don't overlap.
        XCTAssertGreaterThanOrEqual(ProfileBannerSpec.buttonGap, 2 * ProfileBannerSpec.buttonHitOutset)
        // The tap area stays inside the banner.
        XCTAssertGreaterThan(ProfileBannerSpec.bottom, ProfileBannerSpec.buttonHitOutset)
    }

    func testTheChipFitsInTheGapsAroundTheStats() {
        XCTAssertLessThan(ProfileBannerSpec.chipVertical, ProfileBannerSpec.statsGap)
        // Clear of the buttons' tap area as well.
        XCTAssertLessThan(ProfileBannerSpec.chipVertical + ProfileBannerSpec.buttonHitOutset, ProfileBannerSpec.buttonsGap)
    }

    func testTheTextLinesUpWithTheBioUnderIt() {
        XCTAssertEqual(ProfileBannerSpec.outer + ProfileBannerSpec.inner, 24)
        XCTAssertGreaterThan(ProfileBannerSpec.topStrip, 0, "the banner keeps off the status bar")
    }

    /// The gradient is the same in light and dark mode, so this covers both.
    func testInkReadsAllOverTheBanner() {
        for ground in ProfileBannerSpec.groundStops {
            let name = String(format: "%06X", ground)
            let ink = FaceliftPalette.ink
            XCTAssertGreaterThanOrEqual(ratio(ink, ground), 4.5, "ink on \(name)")
            XCTAssertGreaterThanOrEqual(ratio(blend(ink, ground, ProfileBannerSpec.labelOpacity), ground), 4.5, "label on \(name)")
            let button = blend(0xFFFFFF, ground, ProfileBannerSpec.buttonFillOpacity)
            XCTAssertGreaterThanOrEqual(ratio(ink, button), 7, "button text on \(name)")
        }
    }

    /// The slim card waits until the buttons have all but gone under the top, so it never covers
    /// them while they can be tapped.
    func testTheSlimCardWaitsForTheButtons() {
        let start = ProfileHeaderPin.start(tileHeight: ProfileBannerSpec.height)
        let buttonsMiddle = ProfileBannerSpec.height - ProfileBannerSpec.bottom - ProfileBannerSpec.button / 2
        XCTAssertGreaterThan(start, buttonsMiddle)
        XCTAssertEqual(ProfileHeaderMotion.fallbackHeight, ProfileBannerSpec.height)
    }
}
