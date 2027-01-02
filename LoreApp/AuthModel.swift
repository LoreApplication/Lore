import Foundation
import LoreCore

/// The sentence a login, sign-up, password or delete-account screen shows for a failure. Pure, so
/// it can be tested. Auth's own sentences (`SupabaseAPI.errorMessage`, BB-2) and the app's
/// (`DeleteAccountError`, sign-up messages) show as they are; offline is "No connection. Try again.";
/// anything raw ("HTTP 503", JSON, a decode error) is `fallback`.
func authFailureMessage(_ error: Error, fallback: String) -> String {
    if let e = error as? URLError { return e.code == .cancelled ? fallback : "No connection. Try again." }
    if let e = error as? DeleteAccountError { return e.localizedDescription }
    if let e = error as? SupabaseAPI.Err, let text = e.errorDescription, isPlainSentence(text) { return text }
    return fallback
}

/// True when a request ended because it was cancelled, which is how a sign-out stops one in flight.
/// On a signed-in screen that is not a failure to show: the screen it belonged to is gone (#298-16).
/// Signed-out screens (log in, sign up, reset email, new password) don't use it: no sign-out is
/// stopping their requests, so a cancelled one shows the screen's own "Couldn't …" sentence and
/// is never taken for success (#298 B2, B3).
func isStoppedBySignOut(_ error: Error) -> Bool {
    error is CancellationError || (error as? URLError)?.code == .cancelled
}

/// How `AuthModel.deleteAccount` ended. `stopped` (a request before the final delete was cancelled,
/// so nothing was deleted) is neither: nothing is shown, the screen doesn't close as if it worked,
/// and the account is not reported deleted. A cancel during the final delete is not `stopped`: that
/// delete may already have gone through, so it is `failed` with `DeleteAccountError.unconfirmed`'s
/// sentence.
enum DeleteAccountResult: Equatable {
    case deleted
    case failed(String)
    case stopped
}

final class AuthModel: ObservableObject {
    @Published var isLoggedIn: Bool = false
    @Published var currentUsername: String = ""
    /// Set when the app is opened via an invite link, so the signup form can prefill.
    @Published var pendingInviteCode: String = ""
    /// The night an invite link carries after its `#` ("Noah added you to …"), for sign-up.
    @Published var pendingInviteNight: InvitedNight? = nil
    /// The night a link asked for, until RootView can open it: after signing in when the link
    /// arrived signed out, or once whatever is on screen closes.
    /// Kept on the phone too (`HeldNight`): iOS can close Lore partway through first run.
    @Published var pendingNightId: String? = nil {
        didSet { if !restoringHeld { HeldNight().keep(pendingNightId, shareToken: pendingNightId.flatMap { shareToken(forNight: $0) }) } }
    }
    /// The plan a link asked to join (`PlanLink`), until RootView can join it: after signing in
    /// when the link arrived signed out, or once whatever is on screen closes. Kept on the phone as a
    /// night is. Not an empty one (a link cut short): that is only good for saying so now.
    @Published var pendingPlanToken: String? = nil {
        didSet {
            guard !restoringHeld else { return }
            HeldNight(slot: HeldNight.planSlot).keep(pendingPlanToken?.isEmpty == false ? pendingPlanToken : nil)
        }
    }
    /// Reading a held link back doesn't keep it again: each launch gave it another 24 hours, so an
    /// old one never ran out.
    private var restoringHeld = false
    /// Share tokens (`s`) that night links carried, by night id: whoever opened the owner's own
    /// share link can ask to be added (the invite loop). In memory; the one for the night
    /// that waits is kept with it (`HeldNight`).
    private(set) var nightShareTokens: [String: String] = [:]
    /// Nights a link opened, not a notification or a row in Activity: someone on one gets the night with
    /// "I was there" (`InvitedNightView`).
    private(set) var nightsFromLinks: Set<String> = []
    /// When set, the add-night flow prefills this date (yyyy-MM-dd) instead of today.
    @Published var prefillNightDate: String? = nil
    /// Set when a stored session turned out to have no profile (a sign-up that stopped
    /// partway). LoginView shows it on the sign-up form, once.
    @Published var signUpNotice: String? = nil
    /// "You were added to Friday at Trick Dog": an invite link's night was just claimed. Shown
    /// only when "Noah added you to a night" can't load the night (`AddedNightPresenter`).
    @Published var claimedNightNotice: String? = nil
    /// The night an invite link just claimed: "Noah added you to a night" opens on it.
    @Published var claimedNightId: String? = nil
    /// A friend's invite link opened by someone who has an account: RootView opens whoever sent it
    /// (`InviterHost`), after logging in when it arrived signed out. A new account follows them
    /// already (`redeem_invite`).
    @Published var pendingInvite: PlainInvite? = nil
    /// One line about an invite that couldn't be used, shown once (`InviterHost`).
    @Published var inviteNotice: String? = nil
    /// True while `claimPendingNight` runs, so it runs once at a time.
    private(set) var claimingNight = false
    /// The invite's night has been asked for since sign-in or launch.
    private(set) var hasAskedForNight = false
    /// Set when `claimPendingNight` is asked again while it runs (an invite link that lands
    /// while the launch claim is still waiting on the phone claim): the run goes once more
    /// instead of dropping the new link's claim until the next launch.
    private var claimAgain = false

    /// The app started before the phone's first unlock after a restart (iOS can launch it in the
    /// background then), so the session couldn't be read. "Not signed in" is then a guess, and
    /// `recheckStoredSession` asks again.
    private var sessionUnreadAtLaunch = false
    private var rejectedSessionObserver: NSObjectProtocol?
    private var usernameObserver: NSObjectProtocol?

    init() {
        isLoggedIn = SupabaseAPI.shared.isLoggedIn
        currentUsername = SupabaseAPI.shared.storedUsername ?? ""
        sessionUnreadAtLaunch = !isLoggedIn && !SupabaseAPI.shared.vault.isReadable
        // Signed in from before this was kept: the next time this phone is signed out, it
        // opens on Log in.
        if isLoggedIn { AccountOnThisPhone().remember() }
        // A refresh the server refused (not an offline one) ends the session cleanly.
        rejectedSessionObserver = NotificationCenter.default.addObserver(
            forName: .loreSessionRejected, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.signOutAfterRejectedSession() }
        }
        // Changed in Edit profile, or found to have changed on another phone.
        usernameObserver = NotificationCenter.default.addObserver(
            forName: .loreUsernameChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isLoggedIn, let name = SupabaseAPI.shared.storedUsername else { return }
                self.currentUsername = name
            }
        }
        // A refused session's sign-out that a kill cut short: finish clearing this phone.
        if !isLoggedIn, UserDefaults.standard.bool(forKey: SupabaseAPI.signOutUnfinishedKey) {
            Task { @MainActor [weak self] in self?.finishInterruptedSignOut() }
        }
    }

    deinit {
        if let o = rejectedSessionObserver { NotificationCenter.default.removeObserver(o) }
        if let o = usernameObserver { NotificationCenter.default.removeObserver(o) }
    }

    /// The refresh token was refused. `SupabaseAPI` has already taken the session off the phone;
    /// this finishes signing out as log out does (this account's data, the push-token delete), so
    /// LoreApp shows sign-in.
    /// The refresh's background hold is let go only once this is done, so iOS can't suspend the
    /// app between the session leaving the phone and this account's data leaving it.
    /// Only a signed-in `AuthModel` takes the refused session; if none does, `SupabaseAPI` drops it
    /// and the hold after `refusalHoldLimit`.
    @MainActor
    func signOutAfterRejectedSession() {
        guard isLoggedIn else { return }
        let refused = SupabaseAPI.shared.takeRefusedSession()
        // logOut is async since #176 (it waits for the push-token delete).
        Task {
            await logOut(refused: refused)
            await SupabaseAPI.shared.releaseRefusalHold()
        }
    }

    /// Set while a deleted account is off the phone but its local data may not be yet. Sign-out
    /// uses `signOutUnfinishedKey` alone: that path keeps stop photos for the next sign-in.
    static let accountDeleteUnfinishedKey = "lore.accountDeleteUnfinished"

    /// A refused session came off the phone (`SupabaseAPI.endRefusedSession`) but this account's
    /// data didn't follow, because the app was killed before log out ran (#298 re-review, N1).
    /// Clears it now. The push-token row was noted for that account's next sign-in.
    /// A delete account a kill cut short finishes here too: that account's stop photos are erased,
    /// not set aside.
    @MainActor
    func finishInterruptedSignOut(outbox: NightOutbox = .shared) {
        guard UserDefaults.standard.bool(forKey: SupabaseAPI.signOutUnfinishedKey),
              !SupabaseAPI.shared.isLoggedIn else { return }
        // Whose data it is. As log out does, the stop photos of nights not saved yet go to the
        // outbox before the upload queue is emptied. A delete leaves no account to send them to.
        let owner = UserDefaults.standard.string(forKey: SupabaseAPI.signOutUnfinishedUserKey)
        // Delete account used to leave the user key unset. Treat that, and the delete flag, as
        // a delete so a kill mid-delete still erases this account's photos.
        let deletingAccount = UserDefaults.standard.bool(forKey: Self.accountDeleteUnfinishedKey) || owner == nil
        if deletingAccount {
            if let owner {
                outbox.removeAll(ownerId: owner)
                OverlapAddOutbox.shared.store?.removeAll(ownerId: owner)
            }
        } else if let owner {
            keepStopPhotos(in: outbox, ownerId: owner)
        }
        clearThisPhonesAccountData(of: owner, forGood: deletingAccount, keepsNewInvite: true)
        UserDefaults.standard.removeObject(forKey: SupabaseAPI.signOutUnfinishedKey)
        UserDefaults.standard.removeObject(forKey: SupabaseAPI.signOutUnfinishedUserKey)
        UserDefaults.standard.removeObject(forKey: Self.accountDeleteUnfinishedKey)
        UserDefaults.standard.synchronize()
    }

    /// When the app comes forward or the phone is unlocked: opens the signed-in app if the session
    /// couldn't be read at launch and can be now. Otherwise does nothing.
    @MainActor
    func recheckStoredSession() {
        guard sessionUnreadAtLaunch, SupabaseAPI.shared.vault.isReadable else { return }
        sessionUnreadAtLaunch = false
        guard !isLoggedIn, SupabaseAPI.shared.isLoggedIn else { return }
        currentUsername = SupabaseAPI.shared.storedUsername ?? ""
        isLoggedIn = true
        PushManager.shared.sessionDidStart()
        LocationManager.shared.sessionDidStart()
        // The launch claim ran while this looked signed out and did nothing: a night an invite
        // link held waits for this.
        Task { await self.claimPendingNight() }
    }

    /// A phone restored from a backup still has the last account's id and data, but not its
    /// tokens (they never leave a phone), so nobody is signed in and nobody logged out. When the
    /// next sign-in is someone else, that data goes, as it does at log out.
    @MainActor
    private func clearDataLeftBy(_ lastUserId: String?) {
        guard Self.isAccountSwitch(wasSignedIn: lastUserId != nil, previousUserId: lastUserId,
                                   newUserId: SupabaseAPI.shared.userId) else { return }
        clearThisPhonesAccountData(of: lastUserId, keepsNewInvite: true)
    }

    /// At launch: the friend's night or plan a link asked for before iOS closed Lore, if it never
    /// opened.
    func restoreHeldNight(_ held: HeldNight = HeldNight(), plan: HeldNight = HeldNight(slot: HeldNight.planSlot)) {
        restoringHeld = true
        defer { restoringHeld = false }
        if pendingPlanToken == nil, let token = plan.current() { pendingPlanToken = token }
        guard pendingNightId == nil, let night = held.current() else { return }
        if let token = held.shareToken() { nightShareTokens[night.lowercased()] = token }
        nightsFromLinks.insert(night.lowercased())
        pendingNightId = night
    }

    /// Keeps what an invite or night link carries until it can be used. A night link can carry an
    /// invite code too.
    func holdLink(_ url: URL) {
        // An invite is for whoever is signing up: signed in, its code and night card mean nothing
        // and would sit on the login screen after a log out.
        if !isLoggedIn {
            if let code = Invite.code(from: url) { pendingInviteCode = code }
            // A newer invite replaces the last one's card, even with no night to show: the
            // card must name the night that sign-up will claim (the newest token).
            if Invite.code(from: url) != nil || Invite.claimToken(from: url) != nil {
                pendingInviteNight = InvitedNight.from(url: url)
            }
        }
        // The newest link counts.
        pendingInvite = PlainInvite.from(url)
        if let night = NightLink.nightId(from: url) {
            if let token = NightShareLink.shareToken(from: url) { nightShareTokens[night] = token }
            nightsFromLinks.insert(night)
            pendingNightId = night
        }
    }

    /// The share token a link brought for this night, if any.
    func shareToken(forNight id: String) -> String? { nightShareTokens[id.lowercased()] }

    /// Signed in, or signed out: the last invite's code and card are used up, and a claim notice
    /// belongs to the account it was for.
    @MainActor
    private func forgetInviteState(includingNightLink: Bool) {
        pendingInviteCode = ""
        pendingInviteNight = nil
        if includingNightLink {
            pendingNightId = nil
            pendingPlanToken = nil
            prefillNightDate = nil
            claimedNightNotice = nil
            claimedNightId = nil
            pendingInvite = nil
            inviteNotice = nil
        }
    }

    @MainActor
    func signUp(email: String, password: String, username: String, phone: String?,
                inviteCode: String) async -> String? {
        sessionUnreadAtLaunch = false
        let lastUserId = SupabaseAPI.shared.userId
        do {
            try await SupabaseAPI.shared.signUp(email: email, password: password,
                                                username: username, phone: phone,
                                                inviteCode: inviteCode)
            pendingInvite = nil
            // A sign-up that found an already complete account signs in to it, under its own name.
            didSignIn(after: lastUserId, fallbackName: username)
            return nil
        } catch {
            // A cancelled sign-up is not a success either: no sign-out stops a signed-out screen's
            // request, so it gets the sentence too (#298 B2).
            return authFailureMessage(error, fallback: "Couldn't create your account. Try again.")
        }
    }

    /// Claims the night an invite link brought (`PendingClaimStore`), once someone is signed in.
    /// A claimed night shows "You were added to …". If the server can't be asked yet (offline,
    /// or `claim_pending_night_tag` isn't deployed), the token is kept for the next launch or
    /// sign-in, and nothing is shown.
    @MainActor
    func claimPendingNight(store: PendingClaimStore = PendingClaimStore(),
                           claim: NightClaimRunner.Claim? = nil,
                           claimByPhone: NightClaimRunner.ClaimByPhone? = nil) async {
        guard isLoggedIn else { return }
        // A link that arrives while a claim is out (a cold launch from the link: the launch
        // claim starts first, with nothing stored yet) is claimed straight after it, not dropped.
        if claimingNight { claimAgain = true; return }
        claimingNight = true
        defer { claimingNight = false; hasAskedForNight = true }
        repeat {
            claimAgain = false
            await claimPendingNightOnce(store: store, claim: claim, claimByPhone: claimByPhone)
        } while claimAgain && isLoggedIn
    }

    @MainActor
    private func claimPendingNightOnce(store: PendingClaimStore, claim: NightClaimRunner.Claim?,
                                       claimByPhone: NightClaimRunner.ClaimByPhone?) async {
        // The account the claim is for: a log out (and someone else's sign-in) during the network
        // calls must not hand this account's night notice to the next one.
        let account = SupabaseAPI.shared.userId
        let token = store.claimable(by: account)
        let result: NightClaimRunner.Outcome
        if let claim {
            result = await NightClaimRunner.run(store: store, claim: claim)
        } else {
            result = await NightClaimRunner.run(store: store)
        }
        // Then anything added by this account's verified number (no link needed). The link's
        // line wins when both claimed something: one alert at a time.
        let byPhone: NightClaimRunner.Outcome
        if let claimByPhone {
            byPhone = await NightClaimRunner.runByPhone(claim: claimByPhone)
        } else {
            byPhone = await NightClaimRunner.runByPhone()
        }
        guard isLoggedIn, account != nil, SupabaseAPI.shared.userId == account else { return }
        if case .claimed(let notice, let nightId) = result {
            SaidThereStore(defaults: store.defaults).claimed(token: token, night: nightId)
            claimedNightNotice = notice
            claimedNightId = nightId
        } else if case .claimed(let notice, let nightId) = byPhone {
            claimedNightNotice = notice
            claimedNightId = nightId
        }
        // Unless its number got them on a night all the same.
        if result == .refused, claimedNightNotice == nil { inviteNotice = InviteNotice.refused }
        // "Noah added you to a night" waits for first run to end, and iOS can close Lore before
        // then: the night is kept, so the next launch still ends on it.
        if let claimed = claimedNightId, !Onboarding.isDone { HeldNight().keep(claimed) }
    }

    @MainActor
    func signIn(email: String, password: String) async -> String? {
        sessionUnreadAtLaunch = false
        let lastUserId = SupabaseAPI.shared.userId
        do {
            try await SupabaseAPI.shared.signIn(email: email, password: password)
            didSignIn(after: lastUserId)
            return nil
        } catch {
            // A sign-in that fails after its session was stored also takes the last id with it.
            clearDataLeftBy(lastUserId)
            // Cancelled: still a sentence, never nothing (#298 B2).
            return authFailureMessage(error, fallback: "Couldn't log in. Try again.")
        }
    }

    /// The session is stored: opens the signed-in app. `lastUserId` is the account this phone had before.
    @MainActor
    private func didSignIn(after lastUserId: String?, fallbackName: String = "") {
        clearDataLeftBy(lastUserId)
        currentUsername = SupabaseAPI.shared.storedUsername ?? fallbackName
        isLoggedIn = true
        AccountOnThisPhone().remember()
        ErrorReporter.shared.flush()
        PushManager.shared.sessionDidStart()
        // Asks for location if the phone hasn't been asked, and starts visit detection when
        // it's allowed. Logging out or deleting the account stops it.
        LocationManager.shared.sessionDidStart()
        // A night someone added them to before they joined (the link's claim token).
        Task { await self.claimPendingNight() }
        // The invite that came through the App Store install has done its job.
        DeferredInvite().clear()
        forgetInviteState(includingNightLink: false)
    }

    // MARK: Sign in with Apple

    enum AppleSignInResult {
        case signedIn
        /// No profile yet: a username and the 18+ check come next, then `finishAppleSignUp`.
        case needsProfile(SupabaseAPI.AppleSignUp)
        case failed(String)
    }

    @MainActor
    func signInWithApple(idToken: String, nonce: String) async -> AppleSignInResult {
        sessionUnreadAtLaunch = false
        let lastUserId = SupabaseAPI.shared.userId
        do {
            if let held = try await SupabaseAPI.shared.signInWithApple(idToken: idToken, nonce: nonce) {
                return .needsProfile(held)
            }
            didSignIn(after: lastUserId)
            return .signedIn
        } catch {
            return .failed(authFailureMessage(error, fallback: appleSignInFailedMessage))
        }
    }

    /// Returns a sentence to show if it failed.
    @MainActor
    func finishAppleSignUp(_ held: SupabaseAPI.AppleSignUp, username: String, phone: String?,
                           inviteCode: String) async -> String? {
        let lastUserId = SupabaseAPI.shared.userId
        do {
            try await SupabaseAPI.shared.finishAppleSignUp(held, username: username, phone: phone,
                                                           inviteCode: inviteCode)
            pendingInvite = nil
            didSignIn(after: lastUserId, fallbackName: username)
            return nil
        } catch {
            return authFailureMessage(error, fallback: appleSignUpUnfinishedMessage)
        }
    }

    /// True while a password-reset link has opened the app and the new password isn't set yet.
    @Published var passwordRecoveryPending = false
    @Published var passwordRecoveryError: String?

    /// The last address a reset link was asked for, so "Send a new link" can fill it in. In memory
    /// only: never written to the phone.
    private(set) var lastResetEmail = ""

    /// Returns a sentence to show if the email couldn't be sent. Nil only when the server took the
    /// request: the screen reads nil as "we sent a reset link", so a cancelled request gets the
    /// sentence too (#298 B2).
    @MainActor
    func sendPasswordResetEmail(email: String) async -> String? {
        lastResetEmail = email
        do {
            try await SupabaseAPI.shared.sendPasswordResetEmail(email: email)
            return nil
        } catch {
            return authFailureMessage(error, fallback: "Couldn't send the reset email. Try again.")
        }
    }

    static let resetLinkExpired = "That reset link has expired or was already used. Ask for a new one."
    static let resetLinkFailed = "That reset link didn't work. Ask for a new one."
    static let resetLinkNotFromHere = "Reset links only work once, on the phone that asked for them. Ask for a new one."
    static let resetLinkOffline = "No connection. Try again when you're back online."
    static let resetLinkServerTrouble = "Couldn't check that reset link. Try again in a minute."

    /// The code of the reset link being checked, or behind the open new-password sheet. The same
    /// link arriving again (a double tap) is then not a new link.
    private var resetCodeInHand: String?
    /// The code of a link that got no answer (offline, server trouble), for the sheet's Try again.
    /// The email's link can't be opened a second time: Supabase uses it up on the first tap, when
    /// it makes this code.
    @Published private(set) var resetCodeToRetry: String?
    /// "Send a new link" was tapped under a link that can't work any more: the sheet shows "Reset
    /// password" instead. Ends when a link comes in, working or not, or the sheet closes.
    @Published private(set) var askingForNewResetLink = false
    /// Counts Cancels, so a check still out when the sheet was cancelled doesn't bring it back.
    private var recoveryCancels = 0

    #if DEBUG
    /// ScreenshotHarness only: puts up the new-password sheet the way a reset link leaves it,
    /// with no network. `linkProblem` nil is a link that worked (the two password fields);
    /// otherwise the sheet shows that sentence, with Try again when there is a `retryCode`.
    @MainActor
    func showPasswordRecoveryForScreenshot(linkProblem: String?, retryCode: String? = nil) {
        if let linkProblem {
            showResetLinkProblem(linkProblem, retry: retryCode)
        } else {
            resetCodeToRetry = nil
            passwordRecoveryError = nil
            passwordRecoveryPending = true
        }
    }
    #endif

    /// Handles the Universal Link in a reset email, `https://…/reset-password.html?code=…`.
    /// A link that fails leaves the stored session, and so `isLoggedIn`, as they were.
    @MainActor
    func handlePasswordResetLink(_ url: URL) async {
        switch PasswordResetLink.parse(url) {
        case .ignore: return
        case .expired:
            // Tapping the email's link again after a check that got no answer ends up here. The
            // code from the first tap is the one that can still work.
            if resetCodeToRetry != nil { await retryPasswordResetLink() }
            else { showResetLinkProblem(Self.resetLinkExpired) }
        case .rejected: showResetLinkProblem(Self.resetLinkFailed)
        case .code(let code): await openPasswordRecovery(code: code)
        case .emailChange(let failed): await emailLinkOpened(failed: failed)
        }
    }

    /// One line about a new email's link, shown once over whatever is on screen (LoreApp).
    @Published var emailNotice: String?
    /// Goes up with each one, so Settings reads the email again.
    @Published private(set) var emailLinksOpened = 0

    /// The link that confirms a new email. Supabase has already made the change (or refused it) by the
    /// time it opens Lore: this only asks how the account logs in now, and says so.
    @MainActor
    private func emailLinkOpened(failed: Bool) async {
        let account = isLoggedIn ? (try? await SupabaseAPI.shared.fetchAccountLogIn()) ?? nil : nil
        emailLinksOpened += 1
        emailNotice = EmailChange.linkNotice(failed: failed, signedIn: isLoggedIn, account: account)
    }

    /// Try again on the new-password sheet, after a link that couldn't be checked.
    @MainActor
    func retryPasswordResetLink() async {
        guard let code = resetCodeToRetry else { return }
        await openPasswordRecovery(code: code)
    }

    @MainActor
    private func openPasswordRecovery(code: String) async {
        guard code != resetCodeInHand else { return }
        resetCodeInHand = code
        let cancels = recoveryCancels
        do {
            try await SupabaseAPI.shared.beginPasswordRecovery(code: code)
            guard cancels == recoveryCancels else {
                SupabaseAPI.shared.discardPasswordRecovery()
                return
            }
            resetCodeToRetry = nil
            askingForNewResetLink = false
            passwordRecoveryError = nil
            passwordRecoveryPending = true
        } catch {
            guard cancels == recoveryCancels else { return }
            if resetCodeInHand == code { resetCodeInHand = nil }
            switch error as? SupabaseAPI.PasswordRecoveryError {
            case .notRequestedHere: showResetLinkProblem(Self.resetLinkNotFromHere)
            case .offline: showResetLinkProblem(Self.resetLinkOffline, retry: code)
            case .serverTrouble: showResetLinkProblem(Self.resetLinkServerTrouble, retry: code)
            case .refused, nil: showResetLinkProblem(Self.resetLinkExpired)
            }
        }
    }

    /// Says why a link didn't work, unless a working one already has the new-password sheet up:
    /// a stray link mustn't take that away. `retry` is the code to offer Try again for.
    @MainActor
    private func showResetLinkProblem(_ message: String, retry code: String? = nil) {
        if passwordRecoveryPending, passwordRecoveryError == nil { return }
        resetCodeToRetry = code
        askingForNewResetLink = false
        passwordRecoveryError = message
        passwordRecoveryPending = true
    }

    /// "Send a new link" on the new-password sheet, after a link that can't be tried again.
    @MainActor
    func askForNewResetLink() {
        guard passwordRecoveryError != nil, resetCodeToRetry == nil else { return }
        askingForNewResetLink = true
    }

    /// Cancel on the new-password sheet. Drops the reset session only: someone who was signed in
    /// stays signed in, and someone who wasn't stays on the login screen.
    @MainActor
    func cancelPasswordRecovery() {
        SupabaseAPI.shared.discardPasswordRecovery()
        recoveryCancels += 1
        resetCodeInHand = nil
        resetCodeToRetry = nil
        askingForNewResetLink = false
        passwordRecoveryError = nil
        passwordRecoveryPending = false
    }

    /// Bumped when the signed-in account changes without a log out in between (a reset link for
    /// another account). LoreApp keys RootView on it, so the new account gets a new AppModel
    /// instead of the last account's nights and queued saves.
    @Published private(set) var accountSwitches = 0

    /// True when signing in as `newUserId` replaces a different signed-in account.
    static func isAccountSwitch(wasSignedIn: Bool, previousUserId: String?, newUserId: String?) -> Bool {
        wasSignedIn && previousUserId?.lowercased() != newUserId?.lowercased()
    }

    /// Sets the new password and signs in. Returns a sentence to show if it failed, including when
    /// the request was cancelled: the sheet stays up, so nil there was a silent dead end (#298 B3).
    @MainActor
    func setNewPassword(_ password: String) async -> String? {
        let api = SupabaseAPI.shared
        let wasSignedIn = isLoggedIn
        let previousUserId = api.userId
        // For the failure path below, where the stored session is already gone.
        let previousToken = api.accessToken
        // The link was for another account, so the signed-in one's data is already cleared.
        var switchedAccount = false
        do {
            try await api.setNewPassword(password) { resetUserId in
                // A link for another account: end the signed-in one first, as log out does,
                // while its session is still stored. The same account keeps everything.
                guard Self.isAccountSwitch(wasSignedIn: wasSignedIn, previousUserId: previousUserId,
                                           newUserId: resetUserId) else { return }
                switchedAccount = true
                await PushManager.shared.sessionWillEnd()
                if let uid = previousUserId { NightOutbox.shared.removeHeldEdits(ownerId: uid) }
                self.clearThisPhonesAccountData(of: previousUserId)
                // The last account's open links and claim notice go too, as at log out.
                self.nightShareTokens = [:]
                self.forgetOpenRequests()
                self.forgetInviteState(includingNightLink: true)
            }
            passwordRecoveryPending = false
            resetCodeInHand = nil
            sessionUnreadAtLaunch = false
            if !wasSignedIn { clearDataLeftBy(previousUserId) }
            currentUsername = api.storedUsername ?? ""
            isLoggedIn = true
            AccountOnThisPhone().remember()
            if Self.isAccountSwitch(wasSignedIn: wasSignedIn, previousUserId: previousUserId,
                                    newUserId: api.userId) {
                accountSwitches += 1
                // Anything the last account's screens kept while its session was still stored.
                OfflineCopies.clear()
            }
            ErrorReporter.shared.flush()
            PushManager.shared.sessionDidStart()
            LocationManager.shared.sessionDidStart()
            // Signing in through a reset is a sign-in: claim the night an invite link held, and
            // the App Store invite is used up, as after log in and sign-up.
            Task { await self.claimPendingNight() }
            DeferredInvite().clear()
            forgetInviteState(includingNightLink: false)
            return nil
        } catch {
            if !wasSignedIn {
                // Nobody to sign out. As in `signIn`: a refused password changes nothing here, and
                // only a sign-in that failed after its session was stored takes the last id along.
                clearDataLeftBy(previousUserId)
            } else if !api.isLoggedIn {
                // If the password was set but the sign-in after it failed, the stored session is
                // gone. Clean up as log out does and go back to the login screen rather than stay
                // half signed in. Push gets the old token, since the stored one is gone.
                await PushManager.shared.sessionWillEnd(bearer: previousToken)
                // The new password was set; only the sign-in after it failed. What this same account
                // was logging stays for its next sign-in: it's saved with the account's id and only
                // ever opens for it.
                clearThisPhonesAccountData(of: previousUserId, keepsDrafts: !switchedAccount)
                nightShareTokens = [:]
                forgetOpenRequests()
                forgetInviteState(includingNightLink: true)
                isLoggedIn = false
                currentUsername = ""
            }
            return authFailureMessage(error, fallback: "Couldn't set your new password. Try again.")
        }
    }

    /// At launch. A stored session whose account has no `users` row was left by a sign-up that
    /// stopped partway (before the fix that stores the session only once the profile exists).
    /// Opening the app with it shows a broken, profile-less account, so sign out instead and
    /// ask for the same email and password on the sign-up form, which finishes the account.
    /// Does nothing when the check can't tell (offline, server trouble).
    @MainActor
    func signOutIfSignUpUnfinished() async {
        guard isLoggedIn, let uid = SupabaseAPI.shared.userId,
              await SupabaseAPI.shared.storedSessionHasProfile() == false,
              // Still the same account (a refresh may have changed the token, not the user).
              isLoggedIn, SupabaseAPI.shared.userId == uid,
              let token = SupabaseAPI.shared.accessToken else { return }
        signUpNotice = unfinishedSignUpNotice
        // Finishing the sign-up should still get them the night their invite link brought.
        let claimToken = PendingClaimStore().current()
        let inviteCode = pendingInviteCode, inviteNight = pendingInviteNight
        let linkedNight = pendingNightId, shareTokens = nightShareTokens, linkedPlan = pendingPlanToken
        // Log out also ends the session on the server, with its newest access token (renewed in
        // memory if the push-token delete or the server log out needed it; finding 8). It
        // returns nil only if it couldn't take the session: end this one here instead.
        let cleared = await logOut()
        if let claimToken { PendingClaimStore().save(claimToken) }
        // Same person, back on the sign-up form: their link's code and night stay filled in.
        pendingInviteCode = inviteCode
        pendingInviteNight = inviteNight
        // And the night link they opened: it opens once the account is finished.
        nightShareTokens = shareTokens
        pendingNightId = linkedNight
        pendingPlanToken = linkedPlan
        if cleared == nil { await SupabaseAPI.shared.revokeSession(token) }
    }

    /// True while log out clears this phone, so a second call doesn't start another.
    private var loggingOut = false

    /// How long log out waits for the server log out (best effort). Tests shorten it.
    static var serverLogOutTimeout: TimeInterval = 3

    /// Clears the stored session and this account's data on the phone first, before anything goes
    /// over the network, so a force-quit at any point leaves the phone signed out, and shows the
    /// signed-out screen at once. Then, with the session held in memory: deletes this phone's
    /// push token on the server (a few seconds at most; the session is refreshed if it has
    /// expired, so the row isn't left behind and the phone doesn't keep getting this account's
    /// pushes, BB-38), and ends the session on the server (best effort, a few seconds at most).
    /// `refused` is the session a refused refresh already took off the phone
    /// (`signOutAfterRejectedSession`): its access token is used once more, for the push-token
    /// delete only, and never refreshed or sent to the server log out (Auth already ended it).
    /// Returns the newest access token of the session it took (nil when a log out was already
    /// running, or there was no session).
    @MainActor
    @discardableResult
    func logOut(refused: SupabaseAPI.EndingSession? = nil) async -> String? {
        guard !loggingOut else { return nil }
        loggingOut = true
        // First, and written through: waiting for the push delete with the session still stored
        // meant a force-quit in those seconds opened the app signed in again.
        let taken = SupabaseAPI.shared.takeSessionForLogOut()
        let ending = taken ?? refused
        // A password reset asked for on this phone goes with the session: its link mustn't work
        // for the next person to use the phone.
        SupabaseAPI.shared.resetVerifiers.clear()
        // New nights not on the server yet stay in the night outbox for this account (they go
        // when it signs in again), and so do their stop photos, copied out of the upload queue
        // that is emptied below. The session is already off the phone, so the account comes
        // from the session log out took (or the one a refused refresh took).
        if let uid = ending?.userId {
            keepStopPhotos(in: NightOutbox.shared, ownerId: uid)
            // An edit held for a conflict doesn't wait past a log out.
            NightOutbox.shared.removeHeldEdits(ownerId: uid)
        }
        // Unlike delete account, log out doesn't wait for photo uploads: a pass still running stops,
        // and unsent photos wait on the phone for this account to sign in again.
        clearThisPhonesAccountData(of: ending?.userId)
        // A link opened while signed in is held here too (`holdLink`). Its claim token went with
        // the rest above; its code and night must not prefill the next person's sign-up with
        // "Sign up and get the night" for a night that was never theirs (delete account clears
        // the same three).
        pendingInviteCode = ""
        pendingInviteNight = nil
        pendingNightId = nil
        pendingPlanToken = nil
        nightShareTokens = [:]
        forgetOpenRequests()
        // A refused session's sign-out is no longer unfinished (`finishInterruptedSignOut`).
        UserDefaults.standard.removeObject(forKey: SupabaseAPI.signOutUnfinishedKey)
        UserDefaults.standard.removeObject(forKey: SupabaseAPI.signOutUnfinishedUserKey)
        // Written through too (finding 11): a force-quit next must not bring this data back.
        UserDefaults.standard.synchronize()
        // Signed out on screen now, before the network steps below (finding 9): no signed-in
        // screen stays usable, and writing, while they run. LoreApp shows sign-in on this.
        isLoggedIn = false
        currentUsername = ""
        // The last account's invite code, night card and claim notice: the login screen must not
        // open on a filled-in Sign up for the next person.
        forgetInviteState(includingNightLink: true)
        loggingOut = false
        await PushManager.shared.sessionWillEnd(ending: ending)
        guard let taken else { return nil }
        let revoke = Task { await SupabaseAPI.shared.endServerSession(taken) }
        _ = await awaitTask(revoke, within: Self.serverLogOutTimeout)
        return taken.accessToken
    }

    /// What this phone keeps for the signed-in account that the next person to sign in here must
    /// not get. Log out and delete account both run it, after the session is cleared, so the two
    /// can't drift apart again. `owner` is the account that is leaving; `forGood`: it was deleted, so
    /// nothing waits for it. `keepsNewInvite`: it clears what an earlier account left, so an invite
    /// link opened since, signed out, stays for the person signing in. `keepsDrafts`: the same person is
    /// about to sign in again, so what they were logging stays (each draft names its account).
    @MainActor
    private func clearThisPhonesAccountData(of owner: String? = nil, forGood: Bool = false,
                                            keepsNewInvite: Bool = false, keepsDrafts: Bool = false) {
        // Photos still waiting to upload leave the queue. An upload pass that is still running
        // checks the queue before each request, so it sends nothing more.
        if forGood {
            StopPhotoUploads.shared.removeAll()
            if let owner { StopPhotoUploads.shared.forgetKept(ownerId: owner) }
            // A find-by-number choice still waiting has no account to go to.
            if let owner { FindableByNumberSaver.forget(userId: owner) }
        } else {
            StopPhotoUploads.shared.setAside(fallbackOwner: owner)
        }
        // The ones on their way to a friend's night stop. Those on the phone are set aside below.
        FriendNightPhotos.shared.removeAll()
        NightAddFinder.shared.removeAll()
        if !keepsDrafts {
            // A half-logged night on New night out, and its photos.
            LogDraftStore.shared.clear()
            // What was changed on last night's morning draft.
            NightDraftEditStore().clear()
        }
        // Visit detection, and a detected visit waiting for the morning debrief (it names this
        // account's place).
        LocationManager.shared.stopMonitoring()
        LocationManager.shared.clearPending()
        // This account's rankings of nights friends tagged it in (Compare with friends).
        RankedCopies.removeAll()
        // Answers about a stop's place waiting for a night to be kept (Deepvision's feedback).
        DeepvisionFeedbackOutbox.shared.removeAll()
        // What this account's session asked about the places near its stops (Deepvision's closer
        // look), and whether its budget for the day was spent.
        DeepvisionPlaces.forgetSession()
        // The covers this account chose for its nights.
        NightCoverStore.shared.removeAll()
        // Which of its nights are Only me.
        OwnNightVisibility.shared.reset()
        // The friends' nights this account left.
        LeftNightsStore.shared.removeAll()
        // An "Out last night?" reminder waiting to fire: it is about this account's night.
        LastNightReminderScheduler.cancel()
        // Tonight's photo nudge, and the nights kept on the phone for it.
        EveningNudgeScheduler.cancel()
        // "A year ago tonight", and the Hall of Fame nights kept on the phone for it.
        OnThisDayScheduler.cancel()
        // Photos and avatars the image loader kept. The cache is large; don't leave this
        // account's photos for the next person.
        URLCache.shared.removeAllCachedResponses()
        // The last library, feed, friends' nights and photos, kept for opening Lore offline. Photos waiting
        // for a friend's night are set aside for this account, as its stop photos are.
        OfflineCopies.clear(deleted: forGood, owner: owner)
        // The feed's night photos that Explore's cards lead with.
        ExplorePhotoIndex.shared.clear()
        // The New Year's Eve pack: its friends' names, ranks and faces.
        NYEPackFeed.shared.clear()
        // The feed's nights that Explore's week sections read.
        WeekNightIndex.shared.clear()
        // Friends' nights and photos kept for the place pages and Lists.
        PlaceNightsStore.shared.clear()
        VenueStore.shared.clear()
        // The friends' nights this account has scrolled past, and what was on them.
        WeekSeenStore.shared.clear()
        SeenAgainStore.shared.clear()
        ExploreLeadStore.shared.clear()
        // The nights that have drawn themselves on their maps.
        DrawnNightsStore.shared.clear()
        // The plans you sent and joined.
        WeekPlans.shared.clear()
        // ReservationFlags.launch is all off in every build (universe/reservations). With one on: the tables
        // kept on this phone, their confirmation numbers in the Keychain, and any reminder set for one.
        if ReservationFlags.launch.any {
            ReservationReminderScheduler.cancelAll()
            Reservations.shared.clear()
        }
        // The nights and plans the Home Screen widget draws.
        HomeWidget.clear()
        // A place shared from Maps that was still waiting to be shown.
        MapsSaveRouter.shared.request = nil
        // An invite link's unclaimed night: it was for whoever opened the link, not the next
        // person to sign in here.
        if !(keepsNewInvite && PendingClaimStore().waitsForNextSignIn) {
            PendingClaimStore().clear()
            SaidThereStore().clear()
        }
        // The "Top x% in NYC" kept for an offline Profile.
        CityRankMemory.removeAll()
        // Activity's rows and the bell's dot: they are this account's.
        ActivityModel.shared.reset()
        ActivityPromptsModel.shared.reset()
    }

    /// What this account tapped that hadn't opened yet (a push, "Rank it too", "Log a night with …",
    /// a place from Maps): it must not open in the next account. Not part of
    /// `clearThisPhonesAccountData`, which also runs as someone signs in, when a link they opened
    /// signed out is still waiting for them.
    @MainActor
    private func forgetOpenRequests() {
        PushManager.shared.pendingRoute = nil
        RankTooRouter.shared.request = nil
        LogNightWithRouter.shared.request = nil
        MapsSaveRouter.shared.request = nil
        OwnProfileRouter.shared.request = nil
        EngagementRouter.shared.logNight = nil
        OnThisDayRouter.shared.nightId = nil
        PlanPageRouter.shared.planId = nil
    }

    /// After delete account wiped every preference: what a new install gets once isn't due again.
    /// Without the first, the next signed-out launch looked at the pasteboard and brought up iOS's
    /// paste prompt over a web address that has nothing to do with Lore. Without the second, the
    /// 7-second intro played the moment the account was gone.
    static func markNotANewInstall(defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: DeferredInvite.checkedKey)
        defaults.set(true, forKey: FirstRunIntroStore.key)
    }

    enum AppleRevocation: Equatable {
        /// Apple has taken Lore off their Apple Account, or this account never used Apple.
        case done
        /// It didn't work (the sheet was closed, Apple or the server said no). The person can still
        /// delete, and is told how to take Lore off themselves, as Apple asks (TN3194).
        case notDone
        /// Offline: nothing can be deleted now.
        case failed(String)
    }

    /// The step before `deleteAccount`, for someone who signs in with Apple. `askForCode` shows
    /// Apple's sheet and returns its one-time code, so Lore never has to keep a token of Apple's.
    @MainActor
    func revokeApple(askForCode: @MainActor () async -> String?) async -> AppleRevocation {
        // While photos upload, `deleteAccount` says to wait: no point asking Apple first.
        guard SupabaseAPI.shared.usesApple, StopPhotoUploads.shared.busyNights.isEmpty else { return .done }
        guard let code = await askForCode() else { return .notDone }
        do {
            return try await SupabaseAPI.shared.revokeApple(code: code) ? .done : .notDone
        } catch {
            return .failed(authFailureMessage(error, fallback: "Couldn't delete your account. Try again."))
        }
    }

    /// Deletes the account for good, then clears this phone and returns to the login screen.
    /// `failed` carries a sentence to show: nothing on this phone has changed and the person is
    /// still logged in. `stopped` means a request before the final delete was cancelled (a log
    /// out), so nothing was deleted: it shows nothing and never counts as deleted. A cancel during
    /// the final delete can't tell whether it went through, so it is `failed` with the "can't tell
    /// yet" sentence (`DeleteAccountError.unconfirmed`), never `stopped` or `deleted`.
    ///
    /// `closeSheets` runs once the account and its session are gone, before anything on screen
    /// changes: Settings and the delete page are sheets on the signed-in app, so they close before
    /// the login screen takes its place, never under them.
    @MainActor
    func deleteAccount(closeSheets: @MainActor () async -> Void = {}) async -> DeleteAccountResult {
        // A photo that lands in Storage after the account is gone would be left behind.
        guard StopPhotoUploads.shared.busyNights.isEmpty else {
            return .failed("Some photos are still uploading. Give them a moment, then try again.")
        }
        do {
            try await SupabaseAPI.shared.deleteAccount()
        } catch {
            if isStoppedBySignOut(error) || (error as? DeleteAccountError) == .stopped { return .stopped }
            return .failed(authFailureMessage(error, fallback: "Couldn't delete your account. Try again."))
        }

        // The account no longer exists. Nothing below can fail, so the phone is never left
        // half cleared.
        // Nights this account logged that never reached the server: there is no account to
        // send them to now. (Log out keeps them for when the account signs in again.)
        // The same for friends' stops added to its nights (overlapping nights).
        let deletedId = SupabaseAPI.shared.userId
        if let uid = deletedId {
            NightOutbox.shared.removeAll(ownerId: uid)
            OverlapAddOutbox.shared.store?.removeAll(ownerId: uid)
        }
        // Push first: it reads the stored device token and session before they go.
        await PushManager.shared.sessionWillEnd()
        SupabaseAPI.shared.clearSession()
        SupabaseAPI.shared.resetVerifiers.clear()
        // Closed by iOS or the person while the sheets close: the next launch clears the rest
        // (`finishInterruptedSignOut`). Goes with every other preference below. The user key and
        // the delete flag tell that finish to erase this account's stop photos, not set them aside.
        UserDefaults.standard.set(true, forKey: SupabaseAPI.signOutUnfinishedKey)
        if let deletedId {
            UserDefaults.standard.set(deletedId, forKey: SupabaseAPI.signOutUnfinishedUserKey)
        }
        UserDefaults.standard.set(true, forKey: Self.accountDeleteUnfinishedKey)
        UserDefaults.standard.synchronize()
        await closeSheets()
        // Unsent photos, the half-logged night, the pending visit, visit detection, the compare
        // cache, the last-night reminder, the image cache.
        clearThisPhonesAccountData(of: deletedId, forGood: true)
        // Every preference Lore has saved on this phone (onboarding seen, prompts dismissed,
        // sort order, the last debrief date), including keys added after this was written.
        // Except that iOS has asked for Always: it never asks twice, and "Always allow" did nothing.
        let askedAlways = AlwaysLocationAskStore().systemPromptShown
        if let domain = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: domain)
        }
        if askedAlways { AlwaysLocationAskStore().markSystemPromptShown() }
        UserDefaults.standard.removeObject(forKey: SupabaseAPI.signOutUnfinishedKey)
        Self.markNotANewInstall()
        pendingInviteCode = ""
        pendingInviteNight = nil
        pendingNightId = nil
        pendingPlanToken = nil
        nightShareTokens = [:]
        forgetOpenRequests()
        // The night link, its claim notice and any date to log go too: the next account to sign in
        // here must not be told it was added to this one's night.
        forgetInviteState(includingNightLink: true)
        // LoreApp swaps RootView for LoginView on this, which also drops the in-memory
        // nights, profile and lists that RootView owned.
        isLoggedIn = false
        currentUsername = ""
        return .deleted
    }
}

/// What a password-reset link carries. Supabase adds a one-time `code` to the Universal Link's
/// query, or an error to the query and fragment. The code is only good with the verifier of
/// whoever asked for the reset (PKCE). For a reset asked for here, that never leaves this phone
/// until the code is swapped.
///
/// `lore://reset-password?code=…` is read too: it is the "Open Lore" button on the web page that
/// shows when iOS didn't open the app itself (docs/password-reset.md). Another app could catch
/// that link, but can't use the code of a reset Lore asked for: it has no verifier. (A code from
/// a reset that other app asked for itself is the risk left; see "What's still possible" there.)
///
/// A link carrying tokens is never used, whatever its scheme: those are what another app could
/// steal, or what somebody could send to get this phone into their account.
enum PasswordResetLink: Equatable {
    case code(String)
    /// The server says the link is too old or was already opened.
    case expired
    /// Another error, or a link of the old kind with tokens in it.
    case rejected
    /// Nothing to act on (the page opened without a code). The app does nothing.
    case ignore
    /// Not a reset: the link that confirms a new email (`SupabaseAPI.emailChangeRedirect`), which uses
    /// the same page. Its code is never used.
    case emailChange(failed: Bool)

    static let webLink = "https://loreapplication.github.io/Lore/reset-password.html"

    static func isResetLink(_ url: URL) -> Bool {
        let host = url.host?.lowercased()
        switch url.scheme?.lowercased() {
        case "lore": return host == "reset-password"
        case "https": return host == "loreapplication.github.io" && url.path == "/Lore/reset-password.html"
        default: return false
        }
    }

    static func parse(_ url: URL) -> PasswordResetLink {
        guard isResetLink(url) else { return .ignore }
        let query = items(url.query), fragment = items(url.fragment)
        func has(_ name: String) -> Bool { query[name] != nil || fragment[name] != nil }
        if has("access_token") || has("refresh_token") { return .rejected }
        if query["for"] == "email" {
            return .emailChange(failed: has("error") || has("error_code") || has("error_description"))
        }
        if has("error") || has("error_code") || has("error_description") {
            // Never the link's own sentence: anyone can write one.
            return (query["error_code"] ?? fragment["error_code"]) == "otp_expired" ? .expired : .rejected
        }
        guard let code = query["code"], !code.isEmpty else { return .ignore }
        return .code(code)
    }

    private static func items(_ part: String?) -> [String: String] {
        var out: [String: String] = [:]
        for pair in (part ?? "").split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            out[kv[0]] = kv.count == 2 ? (kv[1].removingPercentEncoding ?? kv[1]) : ""
        }
        return out
    }
}

/// The friend's night (or, in `planSlot`, the plan) someone came to Lore for, until it has opened.
/// On this phone, for a day.
struct HeldNight {
    static let key = "lore.heldNight"
    static let planSlot = "lore.heldPlan"
    var slot = HeldNight.key
    static let lasts: TimeInterval = 24 * 60 * 60
    var defaults: UserDefaults = .standard
    var now: () -> Date = Date.init

    /// Nil forgets it.
    func keep(_ nightId: String?, shareToken: String? = nil) {
        guard let nightId else { return defaults.removeObject(forKey: slot) }
        var held: [String: Any] = ["id": nightId, "at": now().timeIntervalSince1970]
        if let shareToken { held["token"] = shareToken }
        defaults.set(held, forKey: slot)
    }

    /// The share token its link carried ("Ask Noah to add you"), if any.
    func shareToken() -> String? { defaults.dictionary(forKey: slot)?["token"] as? String }

    func current() -> String? {
        guard let held = defaults.dictionary(forKey: slot), let id = held["id"] as? String,
              let at = held["at"] as? Double else { return nil }
        let age = now().timeIntervalSince1970 - at
        return age >= 0 && age < Self.lasts ? id : nil
    }
}
