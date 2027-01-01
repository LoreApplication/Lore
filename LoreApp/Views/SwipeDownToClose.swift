import LoreCore
import MapKit
import SwiftUI
import UIKit

// Swipe down to close a night or a photo that fills the screen (`LaunchFlags.swipeDownCloses`).
//
//   a night in a sheet      closes this way already, as every iPhone sheet does
//   a night over everything `.swipeDownClosesNight()` where it's opened
//   photos                  `.swipeDownClosesPhotos($pull)` in the viewer
//
// One UIKit pan does both: SwiftUI's own drag can't tell whether the page under it is scrolled to its top,
// and takes the sideways swipe between photos. The rules are LoreCore's (`SwipeDownClose`).

// MARK: - A night

/// A night's page follows the finger down from its top, and goes past a point or with a flick.
private struct SwipeDownClosesNight: ViewModifier {
    /// The page grew out of its card: iPhone moves that one itself, so this only closes it.
    let grows: Bool
    let onClose: (() -> Void)?
    @State private var held = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Before iOS 18 it comes up as any other page does.
    private var zooms: Bool {
        if #available(iOS 18.0, *) { return grows }
        return false
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    func body(content: Content) -> some View {
        content
            // Opaque under the page, so only what it uncovers shows the screen it came from.
            .background(Theme.background.ignoresSafeArea())
            .onPreferenceChange(SwipeDownHeldKey.self) { held = $0 }
            .background {
                SwipeDownPan(moves: zooms ? .nothing : .page(fades: reduceMotion), held: held, onClose: close)
            }
            .accessibilityAction(.escape, close)
            .modifier(ClearBehind(on: !zooms))
    }
}

/// The screen it came from shows behind it. Not for a page that grows out of its card.
struct ClearBehind: ViewModifier {
    let on: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if on { content.presentationBackground(.clear) } else { content }
    }
}

private struct SwipeDownHeldKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

extension View {
    /// On a night opened over the whole screen (never one in a sheet, which closes this way already).
    @ViewBuilder
    func swipeDownClosesNight(grows: Bool = false, onClose: (() -> Void)? = nil) -> some View {
        if LaunchFlags.swipeDownCloses {
            modifier(SwipeDownClosesNight(grows: grows, onClose: onClose))
        } else {
            self
        }
    }

    /// A swipe down doesn't close the page while this is true: something on it would be lost.
    func holdsSwipeDown(_ held: Bool) -> some View {
        preference(key: SwipeDownHeldKey.self, value: held)
    }
}

// MARK: - Photos

/// How far the photo has been pulled, and what that does to it and to what's around it.
struct PhotoPull: Equatable {
    var offset: CGSize = .zero
    /// Let go to close: it drops away and everything fades.
    var gone = false

    private var down: Double { Double(max(0, offset.height)) }

    /// The black behind it.
    var backdrop: Double { gone ? 0 : AvatarViewerGesture.backdropOpacity(translationY: down) }
    /// The count, Close, and what's under the photo.
    var words: Double { gone ? 0 : SwipeDownClose.wordsOpacity(distance: down) }
}

/// The photo itself: under the finger and a little smaller, or only fading with Reduce Motion.
private struct PulledPhoto: ViewModifier {
    let pull: PhotoPull
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(reduceMotion ? 1 : CGFloat(SwipeDownClose.scale(distance: Double(pull.offset.height))))
            .offset(reduceMotion ? .zero : pull.offset)
            .opacity(pull.gone ? 0 : reduceMotion ? pull.backdrop : 1)
    }
}

private struct SwipeDownClosesPhotos: ViewModifier {
    @Binding var pull: PhotoPull
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(!pull.gone)
            .background {
                SwipeDownPan(moves: .photo { pull.offset = $0 }, held: pull.gone, onClose: close, onBack: back)
            }
            .accessibilityAction(.escape) { dismiss() }
            .presentationBackground(.clear)
    }

    private func back() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85)) { pull.offset = .zero }
    }

    /// It keeps going the way it was pulled and fades, and then the viewer is simply not there.
    private func close() {
        withAnimation(.easeOut(duration: 0.2)) {
            pull.gone = true
            pull.offset.height += 160
        } completion: {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { dismiss() }
        }
    }
}

extension View {
    func pulled(_ pull: PhotoPull) -> some View { modifier(PulledPhoto(pull: pull)) }

    /// On a photo viewer that fills the screen. It draws itself from `pull`.
    @ViewBuilder
    func swipeDownClosesPhotos(_ pull: Binding<PhotoPull>) -> some View {
        if LaunchFlags.swipeDownCloses {
            modifier(SwipeDownClosesPhotos(pull: pull))
        } else {
            self
        }
    }
}

// MARK: - The pan

/// Puts one pan on the page that was opened over the screen, and takes it off with it.
struct SwipeDownPan: UIViewRepresentable {
    enum Moves {
        /// The whole page moves with the finger, or only fades.
        case page(fades: Bool)
        /// The viewer moves its own photo.
        case photo((CGSize) -> Void)
        case nothing
    }

    let moves: Moves
    let held: Bool
    let onClose: () -> Void
    var onBack: () -> Void = {}

    func makeCoordinator() -> SwipeDownPanDriver { SwipeDownPanDriver(self) }

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.driver = context.coordinator
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) { context.coordinator.wants = self }

    static func dismantleUIView(_ probe: Probe, coordinator: SwipeDownPanDriver) { coordinator.detach() }

    /// Finds the page it's on once it's on screen.
    final class Probe: UIView {
        weak var driver: SwipeDownPanDriver?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, let page = openedPage else { return }
            driver?.attach(to: page)
        }

        /// The outermost controller of what was presented. Nil on a tab's own screen, which has nothing to close.
        private var openedPage: UIViewController? {
            var responder: UIResponder? = self
            while let next = responder, !(next is UIViewController) { responder = next.next }
            guard var page = responder as? UIViewController else { return nil }
            while let parent = page.parent { page = parent }
            return page.presentingViewController == nil ? nil : page
        }
    }
}

@MainActor
final class SwipeDownPanDriver: NSObject, UIGestureRecognizerDelegate {
    var wants: SwipeDownPan
    private(set) weak var page: UIViewController?
    private(set) lazy var pan: UIPanGestureRecognizer = {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        return pan
    }()

    init(_ wants: SwipeDownPan) { self.wants = wants }

    func attach(to page: UIViewController) {
        guard self.page !== page else { return }
        detach()
        self.page = page
        page.view.addGestureRecognizer(pan)
    }

    func detach() {
        pan.view?.removeGestureRecognizer(pan)
        page = nil
    }

    private var movesSomething: Bool {
        if case .nothing = wants.moves { return false }
        return true
    }

    // MARK: When

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let page, let view = page.view else { return false }
        let velocity = pan.velocity(in: view)
        let touched = view.hitTest(pan.location(in: view), with: nil)
        // `isModalInPresentation`: the page's own `interactiveDismissDisabled`.
        let held = wants.held || page.isModalInPresentation || page.presentedViewController != nil || page.isBeingDismissed
        return SwipeDownClose.begins(velocityX: Double(velocity.x), velocityY: Double(velocity.y),
                                     atTop: Self.lets(touched, in: view), held: held)
    }

    /// Everything that scrolls from the touch up to the page is at its top, and it isn't on a map you can
    /// move or words being typed.
    static func lets(_ touched: UIView?, in page: UIView) -> Bool {
        var view = touched
        while let current = view, current !== page {
            if let map = current as? MKMapView, map.isScrollEnabled { return false }
            if current is UITextField { return false }
            if let text = current as? UITextView, text.isEditable { return false }
            if let scroll = current as? UIScrollView,
               !SwipeDownClose.isAtTop(offset: Double(scroll.contentOffset.y), topInset: Double(scroll.adjustedContentInset.top),
                                       content: Double(scroll.contentSize.height), height: Double(scroll.bounds.height)) {
                return false
            }
            view = current.superview
        }
        return true
    }

    /// The page's own scrolling waits to hear it isn't this. Sideways or further down, it hears at once.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        movesSomething && other is UIPanGestureRecognizer && other.view is UIScrollView
    }

    /// Beside iPhone's own way of closing a page that grew out of its card.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        !movesSomething
    }

    // MARK: Moving

    @objc private func panned() {
        guard let view = page?.view else { return }
        let moved = pan.translation(in: view.superview)
        switch pan.state {
        case .began, .changed:
            move(view, CGSize(width: moved.x, height: max(0, moved.y)))
        case .ended:
            let down = Double(pan.velocity(in: view.superview).y)
            if SwipeDownClose.closes(distance: Double(moved.y), velocity: down) { close() } else { back(view) }
        case .cancelled, .failed:
            back(view)
        default:
            break
        }
    }

    private func move(_ view: UIView, _ by: CGSize) {
        switch wants.moves {
        case .page(fades: true):
            view.alpha = CGFloat(AvatarViewerGesture.backdropOpacity(translationY: Double(by.height)))
        case .page(fades: false):
            view.layer.cornerRadius = 38
            view.layer.cornerCurve = .continuous
            view.layer.masksToBounds = true
            view.transform = CGAffineTransform(translationX: 0, y: by.height)
        case .photo(let moved):
            moved(by)
        case .nothing:
            break
        }
    }

    private func close() {
        // iPhone is closing it already.
        guard let page, !page.isBeingDismissed, page.view.window != nil else { return }
        wants.onClose()
    }

    private func back(_ view: UIView) {
        wants.onBack()
        guard case .page(let fades) = wants.moves else { return }
        UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0,
                       options: [.allowUserInteraction, .beginFromCurrentState]) {
            view.alpha = 1
            if !fades { view.transform = .identity }
        } completion: { done in
            guard done else { return }
            view.layer.cornerRadius = 0
            view.layer.masksToBounds = false
        }
    }
}
