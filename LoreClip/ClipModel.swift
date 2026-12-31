import Foundation
import SwiftUI
import AuthenticationServices
import LoreCore

/// The App Clip's one flow (AppClip.swift in LoreCore has the rules): the night with its one-tap
/// take, then Continue with Apple, then "Your take is in." or "Asked Noah.". "Which one are you?" is
/// only behind "Not Sam?".
@MainActor
final class ClipModel: ObservableObject {
    enum Step: Equatable {
        /// Opened with no link (from the App Library, say).
        case waiting
        case loading
        case unavailable
        /// An "Invite friends" link: no night in it, so there's only who it's from and the app.
        case invite(PlainInvite)
        /// The night couldn't be asked for (no connection): "Try again".
        case offline
        case night
        case whichOne
        case take
        /// One button (`ClipInvite`): your name and Apple.
        case name
        /// On the night: "How was the night?"
        case rank
        case done(ClipTakeResult)
    }

    @Published private(set) var step: Step = .waiting
    @Published private(set) var link: ClipLink?
    @Published private(set) var night: ClipNight?
    /// The night came from the server (not just the link's preview), so it can be claimed or asked.
    @Published private(set) var nightIsLive = false
    @Published var choice: ClipChoice?
    @Published var gut: ClipGut?
    @Published var favorite: String?
    @Published private(set) var busy = false
    @Published var problem: String?
    /// The 18+ check's dialog, for a brand-new account (AgeGate, as in the app's sign-up).
    @Published var ageDialog: AgeGateDialog?
    /// Set once the take is in, or on a plain invite: LoreClipApp shows "Get the full app" (SKOverlay), once.
    @Published private(set) var offerFullApp = false

    private let server: ClipServer
    private var nonce: String?
    private let appleName = ClipAppleName()
    private var ageAnswer: CheckedContinuation<AgeGateChoice, Never>?
    /// The night being asked for, so a tap while it's out waits for it instead of asking twice.
    private var loading: (link: ClipLink, task: Task<Void, Never>)?
    /// A gut was tapped before the server's night was in.
    @Published private(set) var starting = false

    /// The night first, with one button (`ClipInviteScreens.swift`).
    let isInvite: Bool
    /// What their friends call them, for a new account. Filled in from the name the owner added.
    @Published var name = ""
    /// The account that is on the night, or asking, while it is ranked.
    private var account: (session: ClipSession, username: String)?

    init(server: ClipServer = ClipAPI(), isInvite: Bool = LaunchFlags.inviteIsTheNight) {
        self.server = server
        self.isInvite = isInvite
    }

    // MARK: Opening

    func open(_ url: URL) async {
        guard let parsed = ClipLink.parse(url) else {
            guard link == nil else { return }
            if InviteLink.parse(url) != nil, let invite = PlainInvite.from(url) {
                step = .invite(invite)
                offerFullApp = true
            } else {
                step = .unavailable
            }
            return
        }
        guard ClipRules.loads(parsed, open: link, nightIsLive: nightIsLive) else { return }
        if parsed == link {
            await retry()
            return
        }
        link = parsed
        choice = nil
        gut = nil
        favorite = nil
        nightIsLive = false
        starting = false
        offerFullApp = false
        name = ""
        account = nil
        // The link's own preview first, so the night shows at once; the server's answer replaces it.
        night = ClipNight.fromPreview(parsed)
        step = night == nil ? .loading : .night
        await load()
    }

    /// "Try again", or the same link opened again before its night came.
    func retry() async {
        if step == .offline || step == .unavailable { step = .loading }
        await load()
    }

    func load() async {
        guard let link else { return }
        if let loading, loading.link == link {
            await loading.task.value
            return
        }
        let task = Task { await fetch(link) }
        loading = (link, task)
        await task.value
        if loading?.link == link { loading = nil }
    }

    private func fetch(_ link: ClipLink) async {
        do {
            let answer = try await server.night(for: link)
            // Another link was opened meanwhile: this night isn't the one on screen.
            guard self.link == link else { return }
            if let answer {
                night = answer
                nightIsLive = true
                if step == .loading || step == .unavailable || step == .offline { step = .night }
                choice = choice ?? ClipRules.preselected(answer)
                // Said on the web page already: straight to their name.
                if isInvite, link.saidThere, step == .night, inviteButton == .wasThere { goOn() }
            } else {
                night = nil
                step = .unavailable
            }
        } catch {
            guard self.link == link else { return }
            if night == nil { step = .offline }
        }
    }

    // MARK: Moving through it

    /// One of the three gut buttons on the night: that's the take. Signing in comes after it.
    func startTake(_ picked: ClipGut) {
        gut = picked
        guard let night else { return }
        guard nightIsLive else {
            // Only the link's own preview so far: wait for the night, then go on.
            guard !starting, let link else { return }
            starting = true
            Task {
                await load()
                // Another link was opened meanwhile, and `open` cleared this tap.
                guard self.link == link else { return }
                starting = false
                guard step == .night, let picked = gut else { return }
                if nightIsLive { startTake(picked) } else { problem = ClipAPIError.offline.errorDescription }
            }
            return
        }
        choice = choice ?? ClipRules.startingChoice(night)
        step = choice == nil ? .whichOne : .take
    }

    // MARK: One button (`ClipInvite`)

    var inviteButton: ClipInvite.Button {
        guard let night, let link else { return .none }
        return ClipInvite.button(night, link: link, isLive: nightIsLive)
    }

    var nameIsFromOwner: Bool {
        guard let night else { return false }
        let given = ClipInvite.startingName(choice, night: night)
        return !given.isEmpty && given == name
    }

    /// The night's one button. Before the server's night is in, it waits for it and does nothing else:
    /// what it says may change, so it is tapped again then.
    func goOn() {
        guard let night, let link else { return }
        guard nightIsLive else {
            guard !starting else { return }
            let tapped = inviteButton
            starting = true
            Task {
                await load()
                guard self.link == link else { return }
                starting = false
                guard step == .night else { return }
                if !nightIsLive { problem = ClipAPIError.offline.errorDescription } else if inviteButton == tapped { goOn() }
            }
            return
        }
        switch inviteButton {
        case .wasThere: choice = ClipRules.preselected(night)
        case .ask: choice = .ask
        case .none: return ClipOverlay.present()
        }
        name = ClipInvite.startingName(choice, night: night)
        step = .name
    }

    /// Signed in with Apple on the name page: a new account is made, then the spot is claimed, or the
    /// owner is asked. On the night, it asks how it was; asked, that's all.
    private func join(idToken: String, nonce: String, givenName: String?, familyName: String?) async {
        guard !busy, let night, let link, nightIsLive, step == .name else { return }
        let req = request
        guard req != .none else {
            problem = ClipCopy.unavailable
            return
        }
        busy = true
        defer { busy = false }
        do {
            let typed = ClipInvite.accountName(typed: name, given: givenName, family: familyName)
            guard let made = try await signIn(idToken: idToken, nonce: nonce, displayName: typed ?? "",
                                              usernameBase: ClipUsername.base(givenName: typed, familyName: nil),
                                              link: link) else { return }
            let result: ClipTakeResult?
            if case let .claim(token) = req {
                result = try await server.claim(made.session, token: token)
            } else if let share = link.shareToken {
                result = try await server.ask(made.session, shareToken: share)
            } else if night.claimTagId == nil, let token = link.claimToken,
                      try await server.claim(made.session, token: token) == .claimed {
                // Their own link, used before: they're on it.
                result = .claimed
            } else {
                // Someone else's personal link: the ask goes with their take (`clip_add_take`).
                result = nil
            }
            guard self.link == link else {
                if let result, result.isOnNight { handOff(made, night: night.id, gut: nil) }
                return
            }
            account = made
            switch result.map(ClipInvite.next) ?? .rank {
            case .rank:
                // Kept now, so the app has the night even if they stop here.
                if let result, result.isOnNight {
                    handOff(made, night: night.id, gut: nil)
                    if choice == .ask { choice = nil }
                }
                withAnimation(.easeOut(duration: 0.35)) { step = .rank }
            case .asked:
                ClipHandoffStore.save(made.session, username: made.username, nightId: nil)
                finish(.asked)
            case let .failed(line):
                problem = line
            }
        } catch {
            guard self.link == link else { return }
            problem = (error as? LocalizedError)?.errorDescription ?? ClipAPIError.offline.errorDescription
        }
    }

    /// "How was the night?", in one tap.
    func rate(_ picked: ClipGut) async {
        guard !busy, step == .rank, let night, let link, let account else { return }
        busy = true
        gut = picked
        defer { busy = false }
        let asks = choice != nil && isAsking
        do {
            let result = try await server.addTake(account.session, night: night.id, gut: picked, favoriteStop: nil,
                                                  claimToken: link.claimToken, shareToken: link.shareToken, ask: asks)
            if let failure = result.failure {
                gut = nil
                problem = failure
                return
            }
            if result.isOnNight { handOff(account, night: night.id, gut: picked) }
            else { ClipHandoffStore.save(account.session, username: account.username, nightId: nil) }
            guard self.link == link else { return }
            finish(result)
        } catch {
            guard self.link == link else { return }
            gut = nil
            problem = (error as? LocalizedError)?.errorDescription ?? ClipAPIError.offline.errorDescription
        }
    }

    private func finish(_ result: ClipTakeResult) {
        withAnimation(.easeOut(duration: 0.35)) { step = .done(result) }
        offerFullApp = true
    }

    private func handOff(_ made: (session: ClipSession, username: String), night: String, gut: ClipGut?) {
        ClipHandoffStore.save(made.session, username: made.username, nightId: night, saidThere: true, gut: gut)
    }

    func pick(_ c: ClipChoice) { choice = c }

    /// "Not Sam?": someone else opened Sam's link. With one button they can only ask, and nobody else the
    /// owner tagged is named to them.
    func changeWho() {
        guard isInvite else { return step = .whichOne }
        choice = .ask
        name = ""
    }

    /// "Continue" / "Ask Noah": back to the take, with what was tapped kept.
    func confirmWhichOne() {
        guard choice != nil else { return }
        step = .take
    }

    func back() {
        switch step {
        case .whichOne: step = choice == nil ? .night : .take
        case .take, .name: step = .night
        default: break
        }
    }

    var request: ClipRequest {
        guard let night, let link, let choice else { return .none }
        return ClipRules.request(for: choice, night: night, link: link)
    }

    var isAsking: Bool { request == .ask }

    var canSignIn: Bool {
        night != nil && !busy && ClipRules.canSave(gut: gut)
    }

    // MARK: Sign in with Apple, then the take

    /// The Apple request: name and email, and a nonce Supabase checks against the identity token.
    func prepare(_ request: ASAuthorizationAppleIDRequest) {
        nonce = AppleSignIn.prepare(request)
    }

    func finishApple(_ result: Result<ASAuthorization, Error>) async {
        switch AppleSignIn.read(result) {
        case .cancelled:
            return
        case .failed:
            problem = ClipAPIError.signIn.errorDescription
        case let .answer(answer):
            guard let nonce else {
                problem = ClipAPIError.signIn.errorDescription
                return
            }
            // Apple gives the name only the first time: a try that then failed lost it for good.
            let name = appleName.name(given: answer.givenName, family: answer.familyName)
            await submit(idToken: answer.idToken, nonce: nonce, givenName: name.given, familyName: name.family)
        }
    }

    /// Signs in, and makes the profile of a new account. Nil when it isn't 18+: signed out again, and said.
    private func signIn(idToken: String, nonce: String, displayName: String, usernameBase: String,
                        link: ClipLink) async throws -> (session: ClipSession, username: String)? {
        let session = try await server.signInWithApple(idToken: idToken, nonce: nonce)
        var username = try await server.username(of: session)
        if username == nil {
            // A new account: Lore is 18+, asked the way the app's sign-up asks.
            let outcome = await AgeGate.run(kept: AgeBandStore().band, ask: { await ClipAgeRange.ask() },
                                            show: { await self.askAge($0) },
                                            keep: { AgeBandStore().keep($0) })
            guard outcome.passed else {
                await server.signOut(session)
                problem = outcome.message
                return nil
            }
            username = try await server.makeProfile(session, inviteCode: link.inviteCode, displayName: displayName,
                                                    usernameBase: usernameBase)
        }
        appleName.forget()
        return (session, username ?? "")
    }

    func submit(idToken: String, nonce: String, givenName: String?, familyName: String?) async {
        if isInvite {
            return await join(idToken: idToken, nonce: nonce, givenName: givenName, familyName: familyName)
        }
        // A second tap while the first is out would sign in and add the take twice.
        guard !busy, let night, let link, let gut, nightIsLive else { return }
        let req = request
        guard req != .none else {
            problem = ClipCopy.unavailable
            return
        }
        busy = true
        defer { busy = false }
        do {
            let display = [givenName, familyName].compactMap { $0 }.joined(separator: " ")
            guard let made = try await signIn(idToken: idToken, nonce: nonce, displayName: display,
                                              usernameBase: ClipUsername.base(givenName: givenName, familyName: familyName),
                                              link: link) else { return }
            let session = made.session, username = made.username
            let claim: String?
            if case let .claim(token) = req { claim = token } else { claim = link.claimToken }
            let result = try await server.addTake(session, night: night.id, gut: gut, favoriteStop: favorite,
                                                  claimToken: claim, shareToken: link.shareToken, ask: req == .ask)
            if let failure = result.failure {
                if self.link == link { problem = failure }
                return
            }
            // The take is in, whatever is on screen by now, so the app still opens signed in.
            ClipHandoffStore.save(session, username: username, nightId: result.isOnNight ? night.id : nil)
            // Another link was opened meanwhile: "Your take is in" isn't about its night.
            guard self.link == link else { return }
            withAnimation(.easeOut(duration: 0.35)) { step = .done(result) }
            offerFullApp = true
        } catch {
            guard self.link == link else { return }
            problem = (error as? LocalizedError)?.errorDescription ?? ClipAPIError.offline.errorDescription
        }
    }

    // MARK: The 18+ dialog

    private func askAge(_ dialog: AgeGateDialog) async -> AgeGateChoice {
        await withCheckedContinuation { c in
            ageAnswer = c
            ageDialog = dialog
        }
    }

    func answerAge(_ choice: AgeGateChoice) {
        ageDialog = nil
        ageAnswer?.resume(returning: choice)
        ageAnswer = nil
    }

    #if DEBUG
    /// Screenshots: a made-up night at one step, with no network.
    func show(_ night: ClipNight, link: ClipLink, step: Step, choice: ClipChoice?, gut: ClipGut?, favorite: String?) {
        self.link = link
        self.night = night
        self.nightIsLive = true
        self.choice = choice
        self.gut = gut
        self.favorite = favorite
        self.step = step
    }
    #endif
}

/// The hand-off to the full app (ClipHandoff in LoreCore): the session, in the App Group container
/// the clip and the app share. The app reads it once at launch and deletes it. Without the App Group
/// capability there's no container, and nothing is written.
enum ClipHandoffStore {
    static func save(_ session: ClipSession, username: String, nightId: String?, saidThere: Bool? = nil, gut: ClipGut? = nil) {
        guard !username.isEmpty,
              let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ClipHandoff.appGroup)
        else { return }
        var handoff = ClipHandoff(accessToken: session.accessToken, refreshToken: session.refreshToken,
                                  userId: session.userId, username: username, savedAt: Date(), nightId: nightId)
        handoff.saidThere = saidThere
        handoff.gut = gut
        guard let data = try? handoff.encoded() else { return }
        try? data.write(to: folder.appendingPathComponent(ClipHandoff.fileName),
                        options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
