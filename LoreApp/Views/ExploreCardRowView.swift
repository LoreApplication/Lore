import SwiftUI
import UIKit
import LoreCore

// Swiping the low panel's night cards (Noah, Dec 23): each stops in the middle, and once it has,
// Explore moves the map to its night. The map never moves while the cards do.

extension ExploreCardRow {
    /// The row as Explore draws it (`ExploreView.nightRow`).
    init(count: Int, card: CGFloat, viewport: CGFloat) {
        self.init(count: count, card: Double(card), spacing: Double(Theme.spaceMD), edge: Double(Theme.spaceLG),
                  viewport: Double(viewport))
    }
}

/// Stops the row with a card in the middle.
struct ExploreCardSnap: ScrollTargetBehavior {
    let count: Int
    let card: CGFloat

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let row = ExploreCardRow(count: count, card: card, viewport: context.containerSize.width)
        guard let i = row.index(at: Double(target.rect.minX)) else { return }
        target.rect.origin.x = CGFloat(row.offset(of: i))
    }
}

/// Inside the row: says where it stopped once a finger's swipe has fully settled. A row moved by
/// anything else (VoiceOver, a new list) says nothing.
struct ExploreRowSettleProbe: UIViewRepresentable {
    /// How far the row is scrolled, and how wide it is on screen.
    let onSettle: (_ offset: CGFloat, _ viewport: CGFloat) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.onSettle = onSettle
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) { view.onSettle = onSettle }

    static func dismantleUIView(_ view: ProbeView, coordinator: ()) { view.detach() }

    @MainActor
    final class ProbeView: UIView {
        var onSettle: ((CGFloat, CGFloat) -> Void)?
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
            row = found
        }

        func detach() {
            row?.panGestureRecognizer.removeTarget(self, action: #selector(panned(_:)))
            row = nil
        }

        @objc private func panned(_ pan: UIPanGestureRecognizer) {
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
                onSettle?(now + row.adjustedContentInset.left, row.bounds.width)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.check(last: now) }
        }
    }
}
