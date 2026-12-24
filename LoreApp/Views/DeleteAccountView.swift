import AuthenticationServices
import SwiftUI

/// Settings → Delete account, as a sheet. Two steps so it can't happen by accident: what goes,
/// then type your username. The server does the deleting (`AuthModel.deleteAccount`); this
/// screen only asks, and shows what the server said if it refused.
struct DeleteAccountView: View {
    @ObservedObject var auth: AuthModel
    @Binding var isPresented: Bool

    @State private var confirming = false
    @State private var typed = ""
    @State private var deleting = false
    @State private var error: String?
    /// Apple couldn't be told: asks whether to delete anyway.
    @State private var appleNotTold = false
    /// Apple's sheet comes from UIKit (`AppleCodeRequest`), not `@Environment(\.authorizationController)`:
    /// that value is new on every read, and this view also pushes a page, so the two redrew each other
    /// without end and froze the phone (Noah, Dec 23).
    @State private var appleSheet = AppleCodeRequest()
    /// Tests open on the second step.
    var opensConfirm = false
    /// The icon column in the list of what goes. Grows with the text so the icons line up and
    /// none is clipped at the larger sizes.
    @ScaledMetric(relativeTo: .body) private var iconColumn: CGFloat = 24

    private var username: String { auth.currentUsername.trimmingCharacters(in: .whitespaces) }

    /// What has to be typed. Every account has a username; "delete" covers one that somehow doesn't.
    private var confirmWord: String { username.isEmpty ? "delete" : username }

    private var typedMatches: Bool { Self.matches(typed: typed, word: confirmWord) }

    /// Ignores case, spaces around the word, and a leading "@".
    static func matches(typed: String, word: String) -> Bool {
        var t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("@") { t.removeFirst() }
        return !t.isEmpty && t.caseInsensitiveCompare(word) == .orderedSame
    }

    var body: some View {
        NavigationStack {
            warningStep
                .navigationDestination(isPresented: $confirming) { confirmStep }
        }
        .onAppear { if opensConfirm { confirming = true } }
        // Once the delete has started, the sheet stays until the server answers.
        .interactiveDismissDisabled(deleting)
        .failureHaptic(error)
    }

    // MARK: Step 1, what goes

    private var warningStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spaceLG) {
                Text("This is permanent")
                    .font(Theme.title).foregroundColor(Theme.text)
                Text("Deleting your account removes everything you've put into Lore, for you and for the friends who follow you.")
                    .font(Theme.body).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: Theme.spaceMD) {
                    lossRow("heart", "Every night you've logged, with its stops and rankings")
                    lossRow("photo", "Your photos and saved share cards")
                    lossRow("person.2", "Who you follow, who follows you, and tags of you in friends' nights")
                    lossRow("bookmark", "Places and nights you've saved to try")
                    lossRow("person", "Your profile, your username and your login")
                }
                .padding(Theme.spaceLG)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surface)
                .cornerRadius(Theme.radiusLG)
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))

                Text("There's no undo. Lore can't bring any of it back. Anything you've already shared outside Lore stays where you sent it.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                PrimaryButton(title: "Continue →") { confirming = true }
                    .padding(.top, Theme.spaceXS)
            }
            .padding(18)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Delete account")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("Cancel") { isPresented = false }.foregroundColor(Theme.textSecondary)
            }
        }
    }

    private func lossRow(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.spaceMD) {
            Image(systemName: icon)
                .font(Theme.body).foregroundColor(Theme.accent)
                .frame(width: iconColumn)
            Text(text)
                .font(Theme.body).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Step 2, type to confirm

    private var confirmStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spaceLG) {
                Text("Last check")
                    .font(Theme.title).foregroundColor(Theme.text)
                Text(username.isEmpty
                     ? "This deletes your account and everything in it, right away and for good."
                     : "This deletes @\(username) and everything in it, right away and for good.")
                    .font(Theme.body).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel(label: "Type \(confirmWord) to confirm")
                    AppTextField(placeholder: username.isEmpty ? "delete" : "Your username", text: $typed,
                                 singleLine: true, input: AppFieldInput.username.withDoneKey)
                        .disabled(deleting)
                }

                if deleting {
                    Text("Deleting your nights, photos and profile. Keep Lore open until it's done.")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let error = error {
                    Text(error)
                        .font(Theme.caption).foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }

                PrimaryButton(title: deleting ? "Deleting…" : "Delete my account",
                              disabled: deleting || !typedMatches) { deleteAccount() }
                    .padding(.top, Theme.spaceXS)
            }
            .padding(18)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Confirm")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(deleting)
        .alert("Delete without Apple?", isPresented: $appleNotTold) {
            Button("Delete my account", role: .destructive) { deleteAccount(tellApple: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Apple didn't confirm, so nothing was deleted yet. You can still delete your account. Then, to take Lore off your Apple Account, open Settings, tap your name, then Sign in with Apple, then Lore, and tap Delete.")
        }
    }

    private func deleteAccount(tellApple: Bool = true) {
        guard typedMatches, !deleting else { return }
        error = nil
        deleting = true
        Task {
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
            let result = await auth.deleteAccount()
            // On success the app is already back on the login screen and this sheet went with it.
            deleting = false
            switch result {
            case .deleted:
                error = nil
                isPresented = false
            case .failed(let problem):
                error = problem
            case .stopped:
                // Cancelled by a log out: nothing to show, and never closes as if it worked.
                error = nil
            }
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
