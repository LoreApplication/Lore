import SwiftUI
import UIKit
import LoreCore

// Swiping the low panel's night cards: each stops in the middle, one a swipe, and as the finger lifts
// Explore sends the map to its night, so the two move together (Noah, Dec 24).

extension ExploreCardRow {
    /// The row as Explore draws it (`ExploreView.nightRow`).
    init(count: Int, card: CGFloat, viewport: CGFloat) {
        self.init(count: count, card: Double(card), spacing: Double(Theme.spaceMD), edge: Double(Theme.spaceLG),
                  viewport: Double(viewport))
    }
}

/// Whether a finger is what's moving the row.
@MainActor final class ExploreRowTouch {
    var isSwiping = false
}

/// Stops the row with a card in the middle, the next one along at most, and says which as the finger lifts.
struct ExploreCardSnap: ScrollTargetBehavior {
    let count: Int
    let card: CGFloat
    let touch: ExploreRowTouch
    let onLand: @MainActor (Int) -> Void

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let row = ExploreCardRow(count: count, card: card, viewport: context.containerSize.width)
        guard let i = row.index(from: Double(context.originalTarget.rect.minX), landing: Double(target.rect.minX)) else { return }
        target.rect.origin.x = CGFloat(row.offset(of: i))
        let touch = touch, onLand = onLand
        // After this layout: it changes what's on the map.
        Task { @MainActor in
            if touch.isSwiping { onLand(i) }
        }
    }
}

/// Inside the row: says where it stopped once a finger's swipe has fully settled. A row moved by
/// anything else (VoiceOver, a new list) says nothing.
struct ExploreRowSettleProbe: UIViewRepresentable {
    let touch: ExploreRowTouch
    /// How far the row is scrolled, and how wide it is on screen.
    let onSettle: (_ offset: CGFloat, _ viewport: CGFloat) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.touch = touch
        view.onSettle = onSettle
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) { view.onSettle = onSettle }

    static func dismantleUIView(_ view: ProbeView, coordinator: ()) { view.detach() }

    @MainActor
    final class ProbeView: UIView {
        var onSettle: ((CGFloat, CGFloat) -> Void)?
        var touch: ExploreRowTouch?
        private weak var row: UIScrollView?
        private var waiting = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard window != nil else { return }
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
            guard let found = ancestor as? UIScrollView else { return }
            found.panGestureRecognizer.addTarget(self, action: #selector(panned(_:)))
            // Into place, not coasting there.
            found.decelerationRate = .fast
            row = found
        }

        func detach() {
            row?.panGestureRecognizer.removeTarget(self, action: #selector(panned(_:)))
            row = nil
        }

        @objc private func panned(_ pan: UIPanGestureRecognizer) {
            if pan.state == .began { touch?.isSwiping = true }
            guard pan.state == .ended || pan.state == .cancelled, !waiting else { return }
            waiting = true
            check(last: nil)
        }

        /// Looks again every tenth of a second until the row is still.
        private func check(last: CGFloat?) {
            guard let row else {
                waiting = false
                return
            }
            let now = row.contentOffset.x
            if now == last, !row.isTracking, !row.isDecelerating {
                waiting = false
                touch?.isSwiping = false
                onSettle?(now + row.adjustedContentInset.left, row.bounds.width)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.check(last: now) }
        }
    }
}
