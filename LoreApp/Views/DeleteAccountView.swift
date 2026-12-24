import AuthenticationServices
import SwiftUI

/// Settings → Delete account, as a sheet: one page saying what goes, a last "are you sure", then a
/// moving page until the server answers. It used to be two pages and a username to type, and the
/// phone locked up as Delete was tapped, with the keyboard, the field, the back button and the
/// sheet all changing at once (Noah, Dec 23). Now the whole page swaps instead. The server does the
/// deleting (`AuthModel.deleteAccount`); this screen only asks, and says what came back.
struct DeleteAccountView: View {
    @ObservedObject var auth: AuthModel
    @Binding var isPresented: Bool
    /// Closes this page and Settings under it, once the account is gone.
    var closeSheets: @MainActor () async -> Void = {}
    /// Screenshots and tests: the page while it deletes. Nothing is asked of the server.
    var showsDeleting = false

    @State private var asking = false
    @State private var deleting = false
    @State private var error: String?
    /// Apple couldn't be told: asks whether to delete anyway.
    @State private var appleNotTold = false
    /// Apple's sheet comes from UIKit (`AppleCodeRequest`), so nothing Apple owns redraws this page.
    @State private var appleSheet = AppleCodeRequest()

    private var username: String { auth.currentUsername.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if deleting || showsDeleting {
                DeletingAccountPage()
            } else {
                question
            }
        }
        // Once the delete has started, the sheet stays until the server answers.
        .interactiveDismissDisabled(deleting)
        .failureHaptic(error)
        // On the whole page, not on the question: that goes as the delete starts, and what asks can't
        // go away under its own dialog.
        .confirmationDialog("This can't be undone.", isPresented: $asking, titleVisibility: .visible) {
            Button("Delete forever", role: .destructive) { deleteAccount() }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete without Apple?", isPresented: $appleNotTold) {
            Button("Delete my account", role: .destructive) { deleteAccount(tellApple: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Apple didn't confirm, so nothing was deleted yet. You can still delete your account. Then, to take Lore off your Apple Account, open Settings, tap your name, then Sign in with Apple, then Lore, and tap Delete.")
        }
    }

    private var question: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Cancel") { isPresented = false }
                    .foregroundColor(Theme.textSecondary)
                    .minTapTarget()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18).padding(.top, Theme.spaceSM)
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    Text(username.isEmpty ? "Delete your account?" : "Delete @\(username)?")
                        .font(Theme.title).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text("Your nights, stops, rankings, photos, saved places, follows, tags and login all go, for you and for your friends. There's no undo.")
                        .font(Theme.body).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let error {
                        Text(error)
                            .font(Theme.body).foregroundColor(Theme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            }
            PrimaryButton(title: "Delete my account") { asking = true }
                .padding(.horizontal, 18).padding(.bottom, Theme.spaceLG)
        }
    }

    private func deleteAccount(tellApple: Bool = true) {
        guard !deleting else { return }
        error = nil
        deleting = true
        Task {
            // The question has gone and the moving page is up before any work starts.
            try? await Task.sleep(nanoseconds: 400_000_000)
            if tellApple {
                switch await auth.revokeApple(askForCode: { await appleSheet.code() }) {
                case .done:
                    break
                case .notDone:
                    deleting = false
                    appleNotTold = true
                    return
                case .failed(let problem):
                    deleting = false
                    error = problem
                    return
                }
            }
            let result = await auth.deleteAccount(closeSheets: closeSheets)
            // The app is on the login screen, and this page went before it.
            if result == .deleted { return }
            deleting = false
            switch result {
            case .deleted:
                break
            case .failed(let problem):
                error = problem
            case .stopped:
                // Cancelled by a log out: nothing to show, and never closes as if it worked.
                error = nil
            }
        }
    }
}

/// While the account is deleted: the night drawing itself, and words that change if it takes a while,
/// so nobody takes it for a frozen phone.
private struct DeletingAccountPage: View {
    @State private var takesAWhile = false

    var body: some View {
        VStack(spacing: Theme.spaceMD) {
            RouteLoaderView(running: true)
            Text("Deleting your account")
                .font(Theme.title).foregroundColor(Theme.text)
                .multilineTextAlignment(.center)
            Text(takesAWhile ? "Still going. Lots of photos can take a minute." : "This takes a few seconds. Keep Lore open.")
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.spaceXL)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("delete.working")
        .task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if !Task.isCancelled { takesAWhile = true }
        }
    }
}

/// Apple's own sheet, for the one-time code that takes Lore off their Apple Account. Nil when it was
/// closed or didn't work.
@MainActor
final class AppleCodeRequest: NSObject, ASAuthorizationControllerDelegate,
                              ASAuthorizationControllerPresentationContextProviding {
    private var waiting: CheckedContinuation<String?, Never>?
    /// Kept while the sheet is up: nothing else holds on to it.
    private var controller: ASAuthorizationController?

    func code() async -> String? {
        guard waiting == nil else { return nil }
        return await withCheckedContinuation { continuation in
            waiting = continuation
            let controller = ASAuthorizationController(
                authorizationRequests: [ASAuthorizationAppleIDProvider().createRequest()])
            controller.delegate = self
            controller.presentationContextProvider = self
            self.controller = controller
            controller.performRequests()
        }
    }

    private func finish(_ code: String?) {
        controller = nil
        waiting?.resume(returning: code)
        waiting = nil
    }

    func authorizationController(controller: ASAuthorizationController,
                                 didCompleteWithAuthorization authorization: ASAuthorization) {
        let credential = authorization.credential as? ASAuthorizationAppleIDCredential
        finish(credential?.authorizationCode.flatMap { String(data: $0, encoding: .utf8) })
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        finish(nil)
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
}
