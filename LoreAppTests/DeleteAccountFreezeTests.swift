import AuthenticationServices
import SwiftUI
import XCTest
@testable import LoreApp

/// Noah's phone froze on the way to deleting an account (Dec 23). Both steps have to open and leave
/// the main thread free: a screen that redraws itself without end never lets a timer fire.
@MainActor
final class DeleteAccountFreezeTests: XCTestCase {
    /// How many times a 50 ms timer fires in two seconds with `view` on screen. A freeze never comes
    /// back, so after 30 seconds the test process stops itself and the run says which test it was.
    private func ticks<V: View>(_ view: V) -> Int {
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
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        timer.invalidate()
        window.isHidden = true
        window.rootViewController = nil
        flag.lock.lock(); flag.done = true; flag.lock.unlock()
        return count
    }

    func testTheFirstStepLeavesTheAppAwake() {
        XCTAssertGreaterThan(ticks(DeleteAccountView(auth: AuthModel(), isPresented: .constant(true))), 10)
    }

    func testTheConfirmStepLeavesTheAppAwake() {
        XCTAssertGreaterThan(ticks(DeleteAccountView(auth: AuthModel(), isPresented: .constant(true), opensConfirm: true)), 10)
    }

    /// The cause can't come back: a view that pushes a page must not also read Apple's controller from
    /// the environment.
    func testNoScreenReadsApplesControllerFromTheEnvironment() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("LoreApp")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
        for case let file as URL in files where file.pathExtension == "swift" {
            let code = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            XCTAssertFalse(code.contains { $0.contains("@Environment(\\.authorizationController)") }, file.lastPathComponent)
        }
    }

    /// For the log: how often a screen with the old pattern redraws in two seconds.
    func testPrintsHowOftenTheOldPatternRedraws() {
        OldPattern.draws = 0
        _ = ticks(OldPattern())
        print("OLD-PATTERN draws=\(OldPattern.draws)")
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

private struct OldPattern: View {
    @MainActor static var draws = 0
    @Environment(\.authorizationController) private var authorizationController
    @State private var pushed = false

    var body: some View {
        Self.draws += 1
        return Group {
            if Self.draws > 3_000 { Text("Stopped") } else {
                NavigationStack {
                    Button("Continue") { pushed = true }
                        .navigationDestination(isPresented: $pushed) { page }
                }
                .onAppear { pushed = true }
            }
        }
    }

    private var page: some View {
        Button("Delete") { Task { _ = try? await authorizationController.performRequest(ASAuthorizationAppleIDProvider().createRequest()) } }
    }
}
