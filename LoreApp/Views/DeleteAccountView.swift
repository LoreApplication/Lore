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
    /// The icon column in the list of what goes. Grows with the text so the icons line up and
    /// none is clipped at the larger sizes.
    @ScaledMetric(relativeTo: .body) private var iconColumn: CGFloat = 24

    /// `previewConfirming` and `previewTyped` are for the UI preview's screenshots: they open on
    /// the confirm step with the username already typed. The app always starts on the first step
    /// with nothing typed.
    init(auth: AuthModel, isPresented: Binding<Bool>, previewConfirming: Bool = false, previewTyped: String = "") {
        self.auth = auth
        _isPresented = isPresented
        _confirming = State(initialValue: previewConfirming)
        _typed = State(initialValue: previewTyped)
    }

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
        // Once the delete has started, the sheet stays until the server answers.
        .interactiveDismissDisabled(deleting)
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
    }

    private func deleteAccount() {
        guard typedMatches, !deleting else { return }
        error = nil
        deleting = true
        Task {
            let problem = await auth.deleteAccount()
            // On success the app is already back on the login screen and this sheet went with it.
            deleting = false
            error = problem
            if problem == nil { isPresented = false }
        }
    }
}
