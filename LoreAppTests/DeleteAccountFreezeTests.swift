import SwiftUI
import XCTest
@testable import LoreApp

/// Noah's phone froze on the way to deleting an account (Dec 23). Its question and its moving page have to open and leave
/// the main thread free: a screen that redraws itself without end never lets a timer fire.
@MainActor
final class DeleteAccountFreezeTests: XCTestCase {
    /// How many times a 50 ms timer fires in `seconds` with `view` on screen. A freeze never comes
    /// back, so after 30 seconds the test process stops itself and the run says which test it was.
    private func ticks<V: View>(_ view: V, seconds: Double = 2) -> Int {
        let flag = DoneFlag()
        DispatchQueue.global().asyncAfter(deadline: .now() + 30) {
            flag.lock.lock(); defer { flag.lock.unlock() }
            if !flag.done { fatalError("Delete account froze the main thread") }
        }
        // On a sheet, as Settings shows it.
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.rootViewController = UIHostingController(rootView: SheetHost(content: view))
        window.isHidden = false
        var count = 0
        let timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in count += 1 }
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        timer.invalidate()
        window.isHidden = true
        window.rootViewController = nil
        flag.lock.lock(); flag.done = true; flag.lock.unlock()
        return count
    }

    func testTheFirstStepLeavesTheAppAwake() {
        XCTAssertGreaterThan(ticks(DeleteAccountView(auth: AuthModel(), isPresented: .constant(true))), 10)
    }

    func testThePageWhileItDeletesLeavesTheAppAwake() {
        XCTAssertGreaterThan(ticks(DeleteAccountView(auth: AuthModel(), isPresented: .constant(true), showsDeleting: true)), 10)
    }

    /// The moment the phone locked up: the page turning into the deleting one, on its sheet.
    func testGoingFromTheQuestionToDeletingLeavesTheAppAwake() {
        XCTAssertGreaterThan(ticks(SwapsToDeleting(), seconds: 3), 15)
    }
}

private final class DoneFlag: @unchecked Sendable {
    let lock = NSLock()
    var done = false
}

private struct SheetHost<Content: View>: View {
    let content: Content
    @State private var shown = false

    var body: some View {
        Color.black.sheet(isPresented: $shown) { content }.onAppear { shown = true }
    }
}

private struct SwapsToDeleting: View {
    @StateObject private var auth = AuthModel()
    @State private var deleting = false

    var body: some View {
        DeleteAccountView(auth: auth, isPresented: .constant(true), showsDeleting: deleting)
            .task {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                deleting = true
            }
    }
}
