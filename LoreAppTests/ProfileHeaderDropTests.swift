import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// Regression (Ben, Dec 24 2026): the profile picture showed up at its destination instead of
/// falling with the header card. The photo arrives (AsyncImage, or the profile's first load)
/// while the card is already falling, and has to join it where it is.
@MainActor
final class ProfileHeaderDropTests: XCTestCase {

    private final class Photo: ObservableObject {
        @Published var image: UIImage?
    }

    private static let discSide: CGFloat = 46
    private static let photoSide: CGFloat = 40

    /// The real tile in the real drop. The disc is there from the start; the photo comes later.
    private struct Harness: View {
        @ObservedObject var photo: Photo
        private let discSide = ProfileHeaderDropTests.discSide
        private let photoSide = ProfileHeaderDropTests.photoSide

        init(photo: Photo) { self.photo = photo }

        var body: some View {
            ScrollView {
                ProfileHeaderDropIn(visit: 0, still: false) {
                    FaceliftProfileTile(name: "Riley", username: "riley", stats: []) {
                        ZStack {
                            Color.black.frame(width: discSide, height: discSide)
                            if let image = photo.image {
                                Image(uiImage: image).resizable().frame(width: photoSide, height: photoSide)
                            }
                        }
                    } actions: { EmptyView() } buttons: { EmptyView() }
                }
            }
            .environment(\.faceliftReduceMotion, false)
        }
    }

    /// The middle, on screen, of the layer `side` points square.
    private func midY(side: CGFloat, in root: CALayer) -> CGFloat? {
        func all(_ l: CALayer) -> [CALayer] { [l] + (l.sublayers ?? []).flatMap(all) }
        return all(root).first { abs($0.bounds.width - side) < 0.1 && abs($0.bounds.height - side) < 0.1 }
            .map { $0.convert(CGPoint(x: $0.bounds.midX, y: $0.bounds.midY), to: root).y }
    }

    func testAPhotoArrivingMidDropFallsWithTheCard() throws { try run(photoFromStart: false) }

    func testAPhotoAlreadyThereFallsWithTheCard() throws { try run(photoFromStart: true) }

    private func run(photoFromStart: Bool) throws {
        let photo = Photo()
        let host = UIHostingController(rootView: Harness(photo: photo))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 800)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        let image0 = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        if photoFromStart { photo.image = image0 }
        host.view.layoutIfNeeded()

        let root: CALayer = host.view.layer
        let image = image0
        var discs: [CGFloat] = []
        var gaps: [CGFloat] = []
        let end = Date().addingTimeInterval(1.5)
        while Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.008))
            guard let disc = midY(side: Self.discSide, in: root) else { continue }
            discs.append(disc)
            // The card has begun to fall: the photo lands now.
            if !photoFromStart, photo.image == nil, disc > discs[0] + 1 { photo.image = image }
            if let picture = midY(side: Self.photoSide, in: root) { gaps.append(picture - disc) }
        }
        let first = try XCTUnwrap(discs.first), last = try XCTUnwrap(discs.last)
        XCTAssertGreaterThan(last - first, 50, "the card fell")
        XCTAssertGreaterThan(gaps.count, 5, "the photo was on the card as it fell")
        XCTAssertLessThan(gaps.map(abs).max() ?? 0, 1, "the photo moves with the card")
    }
}
