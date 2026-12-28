import Foundation

// "Who can follow you?" at sign-up (Dec 28 2026): sending the answer, and what the page may say about it.
// Nobody may ever believe they're private while anyone can follow them. "People you approve" counts only
// once the server has been asked again and says so. The view is the app's FirstRunFollowView.swift.

// MARK: - Private, until the server says so

/// "People you approve" picked and not yet confirmed, on this phone per account. Written before anything
/// is sent, so closing Lore halfway leaves it to be sent again.
public struct UnsavedPrivateChoice {
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func key(_ userId: String) -> String { "lore.followRule.unsavedPrivate.\(userId.lowercased())" }

    private func askedKey(_ userId: String) -> String { "lore.followRule.asked.\(userId.lowercased())" }

    public func keep(_ userId: String) {
        defaults.set(true, forKey: key(userId))
        defaults.set(true, forKey: askedKey(userId))
    }
    public func forget(_ userId: String) { defaults.removeObject(forKey: key(userId)) }
    public func waits(_ userId: String) -> Bool { defaults.bool(forKey: key(userId)) }
    /// Picked at some point, saved or not: the account may be private, so a new one isn't taken to be open.
    public func wasAsked(_ userId: String) -> Bool { defaults.bool(forKey: askedKey(userId)) }
}

/// Sends the answer to "Who can follow you?" and keeps at "People you approve" until it's on the server:
/// on each step after, when Lore opens or comes forward, and when the connection is back.
/// The other way is never retried: an old "Anyone" must not open an account up later.
@MainActor
public final class FollowRuleSaving {

    /// "People you approve" was picked and isn't known to be saved, for the account signed in.
    public private(set) var isWaiting = false
    /// `isWaiting` changed.
    public var onChange: () -> Void = {}
    /// `set_account_private`.
    public var save: (Bool) async throws -> Bool
    /// Whether the account is private, as the server has it. Nil: it doesn't say.
    public var read: () async throws -> Bool?
    public var userId: () -> String?
    public var unsaved: UnsavedPrivateChoice

    /// One write at a time, in the order they were asked for: an "Anyone" that was slow can't land after a
    /// newer "People you approve".
    private var last: Task<Bool, Never>?
    private var queued = 0
    /// Goes up with every choice, so an older "Anyone" still in line is dropped.
    private var choices = 0
    /// The account the server last said is private.
    private var confirmed: String?

    public init(save: @escaping (Bool) async throws -> Bool, read: @escaping () async throws -> Bool?,
                userId: @escaping () -> String?, unsaved: UnsavedPrivateChoice = UnsavedPrivateChoice()) {
        self.save = save
        self.read = read
        self.userId = userId
        self.unsaved = unsaved
    }

    /// Reads what waits for whoever is signed in now.
    public func refresh() {
        let waits = userId().map(unsaved.waits) ?? false
        guard waits != isWaiting else { return }
        isWaiting = waits
        onChange()
    }

    /// True only when the server, asked after the change, says the account is private.
    public func makePrivate() async -> Bool {
        guard let me = userId() else { return false }
        unsaved.keep(me)
        choices += 1
        refresh()
        return await inTurn { await self.sendPrivate(for: me) }
    }

    /// Tries again when there's something to try and nothing on its way.
    public func retry() async {
        refresh()
        guard isWaiting, queued == 0, let me = userId() else { return }
        _ = await inTurn { await self.sendPrivate(for: me) }
    }

    /// Doing it twice changes nothing, so a lost answer is safe to send again.
    private func sendPrivate(for me: String) async -> Bool {
        guard userId() == me else { return false }
        // The one before this one saved it.
        guard unsaved.waits(me) else { return confirmed == me }
        // Even when this fails: the change may have landed and only its answer been lost.
        _ = try? await save(true)
        guard userId() == me, let now = try? await read(), now == true, userId() == me else { return false }
        confirmed = me
        unsaved.forget(me)
        return true
    }

    /// Back to "Anyone on Lore", picked by hand. True when the server says so.
    public func makeOpen() async -> Bool {
        guard let me = userId() else { return false }
        unsaved.forget(me)
        choices += 1
        refresh()
        let choice = choices
        return await inTurn {
            guard self.userId() == me, self.choices == choice else { return false }
            self.confirmed = nil
            _ = try? await self.save(false)
            guard self.userId() == me, let now = try? await self.read() else { return false }
            return now == false
        }
    }

    /// A newer choice in Settings takes over: nothing here is sent again, and what's on its way lands first.
    public func letGo() async {
        guard let me = userId() else { return }
        unsaved.forget(me)
        choices += 1
        refresh()
        _ = await last?.value
    }

    private func inTurn(_ work: @escaping @MainActor () async -> Bool) async -> Bool {
        let before = last
        queued += 1
        let task = Task { @MainActor () -> Bool in
            _ = await before?.value
            return await work()
        }
        last = task
        let done = await task.value
        queued -= 1
        refresh()
        return done
    }
}

// MARK: - The page

@MainActor
public final class FollowRulePage {
    public enum Phase: Equatable, Sendable { case picking, saving, notSaved(FollowRule) }

    /// Anything the page draws changed.
    public var onChange: () -> Void = {}
    /// Nil: an account from before, whose setting isn't known here yet.
    public private(set) var picked: FollowRule? { didSet { onChange() } }
    public private(set) var phase = Phase.picking { didSet { onChange() } }
    /// The setting couldn't be read, for an account that may have one.
    public private(set) var couldNotCheck = false { didSet { onChange() } }

    private let saver: FollowRuleSaving
    /// Made on this phone just now, so it's one anyone can follow.
    private let isNewAccount: Bool
    /// A page never waits on a slow answer longer than this.
    private let patience: Double
    /// What the server last said, or could have been told.
    private var mayBePrivate = false
    private var touched = false
    private var loaded = false

    public init(saver: FollowRuleSaving, isNewAccount madeHere: Bool, patience: Double = 8) {
        self.saver = saver
        let isNewAccount = madeHere && !(saver.userId().map(saver.unsaved.wasAsked) ?? false)
        self.isNewAccount = isNewAccount
        self.patience = patience
        saver.refresh()
        if saver.isWaiting {
            picked = .approved
            mayBePrivate = true
        } else {
            picked = isNewAccount ? .anyone : nil
        }
    }

    /// An account from before may be private already (a new phone): it opens on what it has.
    public func load() async {
        guard !loaded, !saver.isWaiting else { return }
        let answer = (try? await saver.read()) ?? nil
        loaded = answer != nil
        if answer == true { mayBePrivate = true }
        guard phase == .picking else { return }
        if let answer {
            couldNotCheck = false
            if !touched { picked = FollowRule(isPrivate: answer) }
        } else {
            couldNotCheck = !isNewAccount && !touched
        }
    }

    public func pick(_ rule: FollowRule) {
        guard phase != .saving else { return }
        touched = true
        couldNotCheck = false
        phase = .picking
        picked = rule
    }

    /// Continue, or Try again. True: on to the next step.
    public func goOn() async -> Bool {
        guard phase != .saving else { return false }
        // Nothing known, nothing picked: nothing changes.
        guard let picked else { return true }
        // What it is already. An older account whose setting couldn't be read may be private.
        if picked == .anyone, !mayBePrivate, loaded || isNewAccount { return true }
        if picked == .approved, !touched, mayBePrivate, !saver.isWaiting { return true }
        phase = .saving
        mayBePrivate = true
        let saver = saver
        let saved = await answered {
            if picked == .approved { return await saver.makePrivate() }
            return await saver.makeOpen()
        }
        if saved, picked == .anyone { mayBePrivate = false }
        phase = saved ? .picking : .notSaved(picked)
        return saved
    }

    /// The answer, or false once `patience` is up. The save itself goes on.
    private func answered(_ work: @escaping @MainActor () async -> Bool) async -> Bool {
        let reply = Reply()
        Task { @MainActor in reply.answer = await work() }
        let end = Date().addingTimeInterval(patience)
        while reply.answer == nil, Date() < end { try? await Task.sleep(nanoseconds: 50_000_000) }
        return reply.answer ?? false
    }

    @MainActor private final class Reply { var answer: Bool? }

    /// It landed while "This isn't saved yet" was up.
    public func saverChanged(isWaiting: Bool) {
        if !isWaiting, phase == .notSaved(.approved) { phase = .picking }
    }
}
