import XCTest
import LoreCore
@testable import LoreApp

/// Offline sync, rebuilt on current main (replaces PR #119).
/// Bug 1: a night logged before the history loads must not be ranked against an empty list,
/// and the history arriving later must not wipe anything.
/// Bug 2: a night that fails to save must survive a relaunch and be sent again, once.
///
/// Everything runs against `FakeNightSyncServer`: no network. Waits between retries go through a
/// fake `sleep` that records the delay and either returns at once or waits until a kick
/// (reconnect) cuts it short, so no test depends on a real clock.
@MainActor
final class OfflineSyncAppTests: XCTestCase {
    private var dir: URL!
    private let owner = "11111111-1111-1111-1111-111111111111"
    private let friendsNight = "33333333-3333-4333-8333-333333333333"
    private let offline = URLError(.notConnectedToInternet)

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OfflineSyncAppTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: Bug 1: history not loaded yet

    /// Design call 1: a night logged before the history loads is held, opens as the one-screen
    /// log's draft once the history is in, and is ranked against the full list.
    func testHeldNightOpensAsTheLogScreensDraftThenRanksAgainstTheFullHistory() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.libraryErrors = [offline]
        let model = makeModel(server, sleep: SleepLog().untilKicked)

        // Offline at launch: the load fails and waits to retry.
        model.loadFromServer()
        await waitUntil { model.historyState == .failed(attempts: 1) }
        XCTAssertTrue(model.db.eveningRank.isEmpty)
        XCTAssertFalse(model.libraryLoaded)

        // The user logs a night anyway and taps Rank. It is held, not ranked against the empty list.
        var flow = newNightFlow()
        flow.stops[0].photos = [photo()]
        let id = model.holdNight(flow)
        XCTAssertEqual(model.heldNights.map { $0.id }, [id])
        XCTAssertTrue(model.db.eveningRank.isEmpty, "nothing ranked yet")
        XCTAssertTrue(model.pendingStore.nights.isEmpty, "nothing queued for the server yet")
        XCTAssertEqual(PendingWriteStore(directory: dir, ownerId: owner).held.map { $0.id }, [id],
                       "held on disk, so it survives the app closing")

        // Coming back online brings the history.
        model.connectivityChanged(online: false)
        model.connectivityChanged(online: true)
        await model.syncIdle()
        XCTAssertEqual(model.historyState, .loaded)
        XCTAssertEqual(model.db.eveningRank, ["a", "b"])

        // The held night opens on the one-screen log, as its draft, with its stops and photo.
        let draft = model.flowForHeld(try XCTUnwrap(model.heldNights.first))
        XCTAssertEqual(draft.phase, "log", "the one-screen log, not a separate flow")
        XCTAssertEqual(draft.heldNightId, id)
        XCTAssertEqual(draft.title, "New")
        XCTAssertEqual(draft.stops.map { $0.name }, ["Gamma"])
        XCTAssertEqual(draft.stops.first?.photos.count, 1, "its photo comes back from disk")

        // Rank this night: same id, placed among the earlier nights.
        var toRank = draft
        toRank.phase = "rank"
        let session = RankSession(flow: toRank, db: model.db)
        XCTAssertEqual(session.eveningId, id)
        rankAll(session)
        model.commit(session.work, addedId: session.eveningId)

        XCTAssertEqual(model.db.eveningRank, ["a", id, "b"], "placed among the earlier nights, not #1 of 1")
        XCTAssertEqual(model.db.eveningBucket["a"], .loved)
        XCTAssertEqual(model.db.eveningBucket["b"], .fine)
        XCTAssertEqual(model.db.evenings.count, 3)
        XCTAssertTrue(model.heldNights.isEmpty)

        await model.syncIdle()
        XCTAssertEqual(server.saveCalls.map { $0.id }, [id])
        XCTAssertEqual(server.saveCalls.first?.rankIndex, 1)
        XCTAssertEqual(server.saveCalls.first?.stops.first?.categoryRank, 1, "after Alpha, before Beta")
        let ranks = try XCTUnwrap(server.rankSyncs.last)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: ranks.nights.map { ($0.id, $0.rankIndex) }),
                       ["a": 0, id: 1, "b": 2], "earlier nights keep their places on the server")
        XCTAssertTrue(model.pendingStore.nights.isEmpty)
        XCTAssertTrue(PendingWriteStore(directory: dir, ownerId: owner).held.isEmpty)
    }

    /// A held night is still there after a relaunch, as a draft for the new run.
    func testHeldNightSurvivesARelaunch() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.libraryErrors = [offline]
        let first = makeModel(server, sleep: SleepLog().untilKicked)
        let id = first.holdNight(newNightFlow())

        let second = makeModel(server, store: PendingWriteStore(directory: dir, ownerId: owner),
                               sleep: SleepLog().untilKicked)
        XCTAssertEqual(second.heldNights.map { $0.id }, [id])
        XCTAssertEqual(second.flowForHeld(try XCTUnwrap(second.heldNights.first)).stops.map { $0.name }, ["Gamma"])
    }

    func testFailedHistoryLoadRetriesWithGrowingWaitsUntilItWorks() async {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.libraryErrors = [offline, offline, offline]
        let sleeps = SleepLog()
        let model = makeModel(server, sleep: sleeps.immediately)

        model.loadFromServer()
        await model.syncIdle()

        XCTAssertEqual(server.fetchCount, 4)
        XCTAssertEqual(sleeps.delays, [2, 4, 8])
        XCTAssertEqual(model.historyState, .loaded)
        XCTAssertEqual(model.db.eveningRank, ["a", "b"])
        XCTAssertNil(model.syncMessage, "the 'couldn't load' line goes once the nights are in")
    }

    /// Design call 6: "Couldn't load your nights. …" shows once, not on every retry.
    func testLoadFailedBannerShowsOnceAcrossRetries() async {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.libraryErrors = [offline, offline, offline]
        let sleeps = SleepLog()
        let model = makeModel(server, sleep: sleeps.untilKicked)
        model.loadFromServer()
        await waitUntil { sleeps.delays.count == 1 }
        XCTAssertEqual(model.syncMessage, "Couldn't load your nights. No connection. Try again.")

        model.syncMessage = nil   // the user dismisses it
        model.retryNow()
        await waitUntil { sleeps.delays.count == 2 }
        XCTAssertEqual(model.historyState, .failed(attempts: 2))
        XCTAssertNil(model.syncMessage, "not shown again on a retry")
    }

    func testReconnectRetriesTheHistoryWithoutWaitingOutTheBackoff() async {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.libraryErrors = [offline]
        let sleeps = SleepLog()
        let model = makeModel(server, sleep: sleeps.untilKicked)

        model.connectivityChanged(online: true)   // online at launch: not a reconnect
        XCTAssertEqual(server.fetchCount, 0)
        model.loadFromServer()
        await waitUntil { sleeps.delays.count == 1 }
        XCTAssertEqual(model.historyState, .failed(attempts: 1))
        XCTAssertEqual(model.syncMessage?.hasPrefix("Couldn't load your nights"), true)

        model.connectivityChanged(online: false)
        model.connectivityChanged(online: true)
        await model.syncIdle()
        XCTAssertEqual(server.fetchCount, 2)
        XCTAssertEqual(model.historyState, .loaded)
    }

    /// Regression (found catching up with main): a load noted its account when its try started,
    /// not when it was asked for. Someone else signing in between made it fetch their nights into
    /// the old account's model.
    func testALoadIsForTheAccountSignedInWhenItWasAskedFor() async {
        let server = FakeNightSyncServer(owner: owner, library: history())
        let model = makeModel(server, sleep: SleepLog().untilKicked)
        model.loadFromServer()
        server.userId = "22222222-2222-4222-8222-222222222222"   // before the try has started
        await model.syncIdle()
        XCTAssertEqual(server.fetchCount, 0, "no fetch under the next account")
        XCTAssertFalse(model.libraryLoaded)
        XCTAssertTrue(model.db.evenings.isEmpty)
    }

    /// The same for a try that comes after a wait: the account changed during the backoff.
    func testARetryAfterTheAccountChangedFetchesNothing() async {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.libraryErrors = [offline]
        let model = makeModel(server, sleep: { _ in
            await MainActor.run { server.userId = "22222222-2222-4222-8222-222222222222" }
        })
        model.loadFromServer()
        await model.syncIdle()
        XCTAssertEqual(server.fetchCount, 1, "only the try made before the switch")
        XCTAssertFalse(model.libraryLoaded)
        XCTAssertTrue(model.db.evenings.isEmpty)
    }

    /// A night ranked in an earlier run that never reached the server is put back into the
    /// history when it loads, at its rank, alongside every earlier night. (The old guard against
    /// this, "no retry after a local change", is gone; see LibraryLoadRetryTests.)
    func testHistoryLoadMergesThePendingNightInsteadOfReplacing() async throws {
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        store.save(try pendingNight(rankedBetweenAAndB: "n-new"))
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.saveOutcomes = [.fail(offline)]
        let model = makeModel(server, store: store, sleep: SleepLog().untilKicked)

        model.loadFromServer()
        await waitUntil { model.historyState.isLoaded }
        XCTAssertEqual(model.db.eveningRank, ["a", "n-new", "b"])
        XCTAssertEqual(model.db.catRanks[.dinner], ["s-a", "n-new-s", "s-b"])
        XCTAssertEqual(model.db.evenings.count, 3)
    }

    func testPendingNightIsNotSentWhileTheHistoryHasNotLoaded() async throws {
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        store.save(try pendingNight(rankedBetweenAAndB: "n-new"))
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.libraryErrors = Array(repeating: offline, count: 10)   // stays offline
        let sleeps = SleepLog()
        let model = makeModel(server, store: store, sleep: sleeps.untilKicked)

        model.loadFromServer()
        await waitUntil { sleeps.delays.count == 1 }
        // Anything that asks for a save before the history is in (here a commit, which the add
        // flow never allows that early) still sends nothing.
        var early = emptyDatabase()
        early.evenings["early"] = Evening(id: "early", title: "E", person: "P", date: "2026-12-08", stopIds: [])
        early.eveningRank = ["early"]
        early.eveningBucket["early"] = .fine
        model.commit(early, addedId: "early")
        model.retryNow()
        await waitUntil { sleeps.delays.count == 2 }

        XCTAssertGreaterThanOrEqual(server.fetchCount, 2, "retryNow did try the history again")
        XCTAssertFalse(model.historyState.isLoaded)
        XCTAssertTrue(server.saveCalls.isEmpty)
        XCTAssertTrue(server.rankSyncs.isEmpty, "no rank positions sent against a missing history")
        XCTAssertEqual(store.nights.map { $0.id }, ["n-new", "early"], "both kept for later")
    }

    // MARK: Design call 5: one load state, with #125's deferred load

    /// A load that finishes while a ranking screen is open waits (it would be overwritten on
    /// Save) and is applied when the screen closes. It doesn't count as loaded before that, and
    /// no second load starts meanwhile.
    func testALoadFinishingDuringRankingIsAppliedWhenRankingEnds() async {
        let server = FakeNightSyncServer(owner: owner, library: history())
        let model = makeModel(server, sleep: SleepLog().untilKicked)

        model.rankingSessionStarted()
        model.loadFromServer()
        await waitUntil { server.fetchCount == 1 }
        await model.syncIdle()
        XCTAssertTrue(model.db.eveningRank.isEmpty, "held while the ranking screen is open")
        XCTAssertFalse(model.historyState.isLoaded)

        model.retryNow()   // e.g. the app came back to the front
        await model.syncIdle()
        XCTAssertEqual(server.fetchCount, 1, "the waiting result counts; no second load")

        model.rankingSessionEnded()
        XCTAssertEqual(model.db.eveningRank, ["a", "b"])
        XCTAssertEqual(model.historyState, .loaded)
    }

    /// Ranking ended with a save while the load result waited: the result is older than the
    /// save, so it is loaded again and merged. The new night isn't overwritten.
    func testASaveDuringTheDeferredLoadLoadsAgainAndKeepsTheNight() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.saveOutcomes = [.fail(offline)]
        let model = makeModel(server, sleep: SleepLog().untilKicked)

        model.rankingSessionStarted()
        model.loadFromServer()
        await waitUntil { server.fetchCount == 1 }
        await model.syncIdle()

        // The ranking screen saves a night (its copy was taken before the load arrived).
        var phone = emptyDatabase()
        phone.evenings["n-new"] = Evening(id: "n-new", title: "New", person: "Q", date: "2026-12-08",
                                          stopIds: ["n-new-s"])
        phone.items["n-new-s"] = Venue(id: "n-new-s", name: "Gamma", category: .dinner, eveningId: "n-new", bucket: .loved)
        phone.catRanks[.dinner] = ["n-new-s"]
        phone.eveningRank = ["n-new"]
        phone.eveningBucket["n-new"] = .loved
        model.commit(phone, addedId: "n-new")
        model.rankingSessionEnded()
        await waitUntil { model.historyState.isLoaded }

        XCTAssertEqual(server.fetchCount, 2, "loaded again instead of merging an older result")
        XCTAssertEqual(Set(model.db.eveningRank), ["a", "b", "n-new"], "nothing overwritten")
        XCTAssertNotNil(model.pendingStore.pendingNight(id: "n-new"))
    }

    // MARK: Bug 2: a failed save

    func testFailedSaveSurvivesARelaunchAndIsSentAgainThenRemoved() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.saveOutcomes = [.fail(offline)]
        let first = makeModel(server, sleep: SleepLog().untilKicked)
        first.loadFromServer()
        await waitUntil { first.historyState.isLoaded }

        let id = commitNewNight(first)
        await waitUntil { server.saveCalls.count == 1 && first.pendingStore.pendingNight(id: id)?.attempts == 1 }
        XCTAssertEqual(first.syncMessage,
                       "Couldn't save your night to the server yet. No connection. It's kept on this phone and Lore will keep trying.")

        // Relaunch: a new store reads the same file.
        let relaunchedStore = PendingWriteStore(directory: dir, ownerId: owner)
        let kept = try XCTUnwrap(relaunchedStore.pendingNight(id: id))
        XCTAssertEqual(kept.attempts, 1)
        XCTAssertEqual(kept.rankIndex, 1)
        XCTAssertEqual(kept.stops.count, 1)

        let second = makeModel(server, store: relaunchedStore, sleep: SleepLog().untilKicked)
        second.loadFromServer()
        await waitUntil { second.historyState.isLoaded }
        XCTAssertEqual(second.db.eveningRank, ["a", id, "b"], "shown in the history before it's even sent")
        await second.syncIdle()

        XCTAssertEqual(server.saveCalls.map { $0.id }, [id, id])
        XCTAssertEqual(server.nightsOnServer, [id])
        XCTAssertTrue(relaunchedStore.nights.isEmpty)
        XCTAssertTrue(PendingWriteStore(directory: dir, ownerId: owner).nights.isEmpty,
                      "removed from disk only after the server confirmed it")
    }

    /// Design call 6: the save-failed line shows on the first failure only.
    func testSaveFailedBannerShowsOnceForANight() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.saveOutcomes = [.fail(offline), .fail(offline), .fail(offline)]
        let sleeps = SleepLog()
        let model = makeModel(server, sleep: sleeps.untilKicked)
        model.loadFromServer()
        await waitUntil { model.historyState.isLoaded }

        let id = commitNewNight(model)
        await waitUntil { model.pendingStore.pendingNight(id: id)?.attempts == 1 }
        XCTAssertEqual(model.syncMessage?.hasPrefix("Couldn't save your night to the server yet"), true)
        model.syncMessage = nil
        model.retryNow()
        await waitUntil { model.pendingStore.pendingNight(id: id)?.attempts == 2 }
        XCTAssertNil(model.syncMessage, "later retries stay quiet")
    }

    /// The request reached the server but the reply was lost. The retry sends the same night and
    /// stop ids; the server keeps one copy (a 23505 on the repeat counts as saved).
    func testRetryAfterALostReplyDoesNotMakeASecondNight() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.saveOutcomes = [.savedButReplyLost]
        let sleeps = SleepLog()
        let model = makeModel(server, sleep: sleeps.immediately)
        model.loadFromServer()
        await waitUntil { model.historyState.isLoaded }

        let id = commitNewNight(model)
        await model.syncIdle()

        XCTAssertEqual(server.saveCalls.count, 2)
        XCTAssertEqual(server.saveCalls[0].id, server.saveCalls[1].id)
        XCTAssertEqual(server.saveCalls[0].stops.map { $0.id }, server.saveCalls[1].stops.map { $0.id })
        XCTAssertEqual(server.saveCalls[0].sendStarted, false)
        XCTAssertEqual(server.saveCalls[1].sendStarted, true, "sent as a repeat")
        XCTAssertEqual(server.followUps.map { $0.night.id }, [id], "and the landed copy is brought up to date")
        XCTAssertEqual(server.nightsOnServer, [id])
        XCTAssertEqual(sleeps.delays, [2])
        XCTAssertTrue(model.pendingStore.nights.isEmpty)

        // Nothing left to send: another reconnect sends nothing.
        model.connectivityChanged(online: false)
        model.connectivityChanged(online: true)
        await model.syncIdle()
        XCTAssertEqual(server.saveCalls.count, 2)
    }

    /// Regression: the rank positions sent once a pending night lands went out on their own,
    /// beside the queue Edit night saves and re-ranks use, so they could land before a write
    /// queued ahead of them and overwrite its newer ranks with older rows. Now the night's save
    /// and its rank positions wait their turn in that queue, as one job.
    func testASaveAndItsRankPositionsWaitForWritesQueuedBeforeThem() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        let edits = HeldEditServer()
        let model = makeModel(server, sleep: SleepLog().immediately)
        model.editNightServer = edits
        model.loadFromServer()
        await waitUntil { model.historyState.isLoaded }

        // An Edit night save on an earlier night is out when the new night is logged.
        model.updateNight(eveningId: "a", title: "A again", person: "P", date: "2026-11-01",
                          stops: [StopDraft(tmpId: "s-a", name: "Alpha", category: .dinner, timeMinutes: 20 * 60)])
        await waitUntil { edits.isHeld }
        let id = commitNewNight(model)
        for _ in 0..<20 { try? await Task.sleep(nanoseconds: 1_000_000) }
        XCTAssertTrue(server.saveCalls.isEmpty, "waits behind the Edit night save queued before it")
        XCTAssertTrue(server.rankSyncs.isEmpty)

        edits.release()
        await model.syncIdle()
        XCTAssertEqual(edits.calls, ["updateNight", "syncRankPositions"])
        XCTAssertEqual(server.saveCalls.map { $0.id }, [id])
        XCTAssertEqual(server.rankSyncs.count, 1)
        XCTAssertEqual(server.rankSyncs.first?.nights.map { $0.id }, ["a", id, "b"])
    }

    /// The other way round: an Edit night save made while a new night's save is out goes after
    /// that save and its rank positions, so the newer rows land last.
    func testAWriteMadeDuringASaveLandsAfterItsRankPositions() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        let edits = HeldEditServer()
        let model = makeModel(server, sleep: SleepLog().immediately)
        model.editNightServer = edits
        model.loadFromServer()
        await waitUntil { model.historyState.isLoaded }

        server.holdNextSave = true
        commitNewNight(model)
        await waitUntil { server.saveIsHeld }
        model.updateNight(eveningId: "a", title: "A again", person: "P", date: "2026-11-01",
                          stops: [StopDraft(tmpId: "s-a", name: "Alpha", category: .dinner, timeMinutes: 20 * 60)])
        for _ in 0..<20 { try? await Task.sleep(nanoseconds: 1_000_000) }
        XCTAssertFalse(edits.isHeld, "the edit waits for the save")

        server.releaseSave()
        await waitUntil { edits.isHeld }
        XCTAssertEqual(server.rankSyncs.count, 1, "the save's rank positions went first")
        edits.release()
        await model.syncIdle()
    }

    /// Two nights waiting: the first one's rank positions leave out the second, which isn't on the
    /// server yet, and its stops. The second's own save sends those.
    func testRankPositionsLeaveOutNightsStillWaiting() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        let model = makeModel(server, sleep: SleepLog().immediately)
        let first = commitNewNight(model)
        let second = commitNewNight(model)
        model.loadFromServer()
        await model.syncIdle()

        XCTAssertEqual(server.saveCalls.map { $0.id }, [first, second])
        let secondStops = Set(model.db.evenings[second]?.stopIds ?? [])
        XCTAssertEqual(secondStops.count, 1)
        XCTAssertFalse(server.rankSyncs[0].nights.contains { $0.id == second })
        XCTAssertFalse(server.rankSyncs[0].stops.contains { secondStops.contains($0.id) })
        XCTAssertEqual(Set(server.rankSyncs[1].nights.map { $0.id }), ["a", "b", first, second])
    }

    // MARK: Editing a held night

    /// Back on the log screen from the wait, every edit goes to the copy on the phone, so closing
    /// the app there loses nothing. Once it's thrown away, a late change doesn't bring it back.
    func testEditsToAHeldNightAreKeptOnDisk() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.libraryErrors = Array(repeating: offline, count: 10)
        let model = makeModel(server, sleep: SleepLog().untilKicked)
        var flow = newNightFlow()
        flow.stops[0].photos = [photo()]
        model.saveHeldEdits(flow)
        XCTAssertTrue(model.heldNights.isEmpty, "a night that isn't held isn't kept here")

        let id = model.holdNight(flow)
        flow.heldNightId = id
        flow.title = "Renamed"
        model.saveHeldEdits(flow)
        var onDisk = PendingWriteStore(directory: dir, ownerId: owner)
        XCTAssertEqual(onDisk.held.map(\.title), ["Renamed"])
        XCTAssertEqual(onDisk.heldPhotos(nightId: id, tmpId: flow.stops[0].tmpId).count, 1, "its photo is still there")

        // A second stop, with a photo, and the first one's photo taken off.
        var bar = StopDraft(tmpId: UUID().uuidString.lowercased(), name: "Bar", category: .drinks, timeMinutes: 22 * 60)
        bar.photos = [photo(), photo()]
        flow.stops[0].photos = []
        flow.stops.append(bar)
        model.saveHeldEdits(flow)
        onDisk = PendingWriteStore(directory: dir, ownerId: owner)
        XCTAssertEqual(onDisk.held.first?.stops.map(\.photoCount), [0, 2])
        XCTAssertEqual(onDisk.held.count, 1)

        model.discardHeld(id: id)
        flow.title = "Too late"
        model.saveHeldEdits(flow)
        XCTAssertTrue(PendingWriteStore(directory: dir, ownerId: owner).held.isEmpty)
    }

    /// The "Out last night?" reminder and the debrief ask about nights that aren't logged. A night
    /// kept on the phone, held or waiting for the server, is logged.
    func testNightsKeptOnThePhoneCountAsLogged() throws {
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        store.save(try pendingNight(rankedBetweenAAndB: "waiting"))
        let model = makeModel(FakeNightSyncServer(owner: owner, library: history()), store: store,
                              sleep: SleepLog().untilKicked)
        XCTAssertEqual(model.loggedEvenings.map(\.id), ["waiting"], "before the history is in")
        let held = model.holdNight(newNightFlow())
        XCTAssertEqual(Set(model.loggedEvenings.map(\.id)), ["waiting", held])
        XCTAssertTrue(model.loggedEvenings.allSatisfy { $0.loggedAt != nil })
    }

    func testRepeatedKicksNeverSendTheSameNightTwiceAtOnce() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        let model = makeModel(server, sleep: SleepLog().immediately)
        model.loadFromServer()
        await waitUntil { model.historyState.isLoaded }

        let id = commitNewNight(model)
        model.retryNow()
        model.retryNow()
        await model.syncIdle()
        XCTAssertEqual(server.saveCalls.map { $0.id }, [id])
        XCTAssertEqual(server.maxConcurrentSaves, 1)
        XCTAssertTrue(server.followUps.isEmpty, "a clean first save needs no follow-up writes")
    }

    /// Edit night on a night the server hasn't confirmed: the edit goes with the night's own
    /// save. Here the first send landed but its reply was lost, so the retry's insert changes
    /// nothing; the follow-up carries the new title and stops.
    func testEditingAPendingNightReachesTheServerEvenIfAnEarlierSendLanded() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.saveOutcomes = [.savedButReplyLost]
        let model = makeModel(server, sleep: SleepLog().untilKicked)
        let editServer = RecordingEditServer()
        model.editNightServer = editServer
        model.loadFromServer()
        await waitUntil { model.historyState.isLoaded }
        let id = commitNewNight(model)
        await waitUntil { model.pendingStore.pendingNight(id: id)?.attempts == 1 }

        let ev = try XCTUnwrap(model.db.evenings[id])
        let drafts = ev.stopIds.compactMap { sid -> StopDraft? in
            guard let v = model.db.items[sid] else { return nil }
            return StopDraft(tmpId: sid, name: v.name, category: v.category, timeMinutes: v.timeMinutes ?? 0)
        }
        model.updateNight(eveningId: id, title: "Renamed", person: ev.person, date: ev.date, stops: drafts)
        XCTAssertEqual(model.pendingStore.pendingNight(id: id)?.title, "Renamed", "kept on disk at once")
        await model.syncIdle()

        XCTAssertEqual(server.saveCalls.map { $0.title }, ["New", "Renamed"])
        XCTAssertEqual(server.followUps.map { $0.night.title }, ["Renamed"])
        XCTAssertEqual(server.followUps.first?.night.stops.map { $0.id }, ev.stopIds)
        XCTAssertTrue(editServer.calls.isEmpty, "no separate Edit night write that could land before the night")
        XCTAssertEqual(server.nightsOnServer, [id])
        XCTAssertTrue(model.pendingStore.nights.isEmpty)
    }

    /// Same as above, but the app closes before the retry. On relaunch the server's (older) copy
    /// comes back with the history; the phone's edit must win, or the retry re-reads the old
    /// copy from the database and the edit is gone.
    func testAnEditMadeAfterASendLandedSurvivesARelaunch() async throws {
        var night = try pendingNight(rankedBetweenAAndB: "n-new")
        // What the server got before the reply was lost.
        var landed = history()
        landed.evenings["n-new"] = Evening(id: "n-new", title: night.title, person: night.person,
                                           date: night.date, stopIds: ["n-new-s"])
        landed.items["n-new-s"] = Venue(id: "n-new-s", name: "Gamma", category: .dinner, eveningId: "n-new", bucket: .loved)
        landed.catRanks[.dinner] = ["s-a", "n-new-s", "s-b"]
        landed.eveningRank = ["a", "n-new", "b"]
        landed.eveningBucket["n-new"] = .loved
        // Renamed on the phone afterwards; that only went to disk.
        night.title = "Renamed"
        night.sendStarted = true
        night.attempts = 1
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        store.save(night)

        let server = FakeNightSyncServer(owner: owner, library: landed)
        let model = makeModel(server, store: store, sleep: SleepLog().untilKicked)
        model.loadFromServer()
        await model.syncIdle()

        XCTAssertEqual(model.db.evenings["n-new"]?.title, "Renamed")
        XCTAssertEqual(server.saveCalls.map { $0.title }, ["Renamed"])
        XCTAssertEqual(server.followUps.map { $0.night.title }, ["Renamed"], "the landed copy is brought up to date")
        XCTAssertEqual(model.db.eveningRank, ["a", "n-new", "b"])
        XCTAssertTrue(store.nights.isEmpty)
    }

    /// A stop tag is kept by stop id, so it still points at the right stop after an edit
    /// reorders the night before it's sent.
    func testStopTagsAreKeptByStopIdAtCommit() throws {
        let model = makeModel(FakeNightSyncServer(owner: owner, library: history()), sleep: SleepLog().untilKicked)
        let session = RankSession(flow: newNightFlow(), db: emptyDatabase())
        rankAll(session)
        let stopId = try XCTUnwrap(session.work.evenings[session.eveningId]?.stopIds.first)
        NightTagQueue.shared.stage([PendingNightTag(taggedUserId: "f1", stopIndex: nil),
                                    PendingNightTag(taggedUserId: "f2", stopIndex: 0),
                                    PendingNightTag(taggedUserId: "f3", stopIndex: 7)],
                                   nightId: session.eveningId)
        model.commit(session.work, addedId: session.eveningId)
        XCTAssertEqual(model.pendingStore.pendingNight(id: session.eveningId)?.tags,
                       [PendingTag(taggedUserId: "f1", stopId: nil), PendingTag(taggedUserId: "f2", stopId: stopId)])
    }

    // MARK: Design call 2: tags picked after the reveal

    /// A held night is ranked once the history is in; its save fails (still flaky). "Who was
    /// there?" after the reveal adds a person and a friend: both go on the pending night on disk,
    /// survive a relaunch, and are sent with the night.
    func testTagsPickedAfterTheRevealAreKeptOnAHeldNightAndSent() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.libraryErrors = [offline]
        server.saveOutcomes = [.fail(offline)]
        let first = makeModel(server, sleep: SleepLog().untilKicked)
        first.loadFromServer()
        await waitUntil { first.historyState == .failed(attempts: 1) }
        let id = first.holdNight(newNightFlow())
        first.retryNow()
        await waitUntil { first.historyState.isLoaded }

        var flow = first.flowForHeld(try XCTUnwrap(first.heldNights.first))
        flow.phase = "rank"
        let session = RankSession(flow: flow, db: first.db)
        rankAll(session)
        first.commit(session.work, addedId: session.eveningId)
        await waitUntil { first.pendingStore.pendingNight(id: id)?.attempts == 1 }

        // "Who was there?" after the reveal.
        let sam = SBFriend(id: "f-sam", username: "sam", displayName: "Sam", avatarUrl: nil)
        first.addPeople(nightId: id, person: "Sam and Jo", friends: [sam])
        XCTAssertEqual(first.db.nightTags[id]?.map { $0.friend.id }, ["f-sam"])
        XCTAssertEqual(first.db.evenings[id]?.person, "Sam and Jo")

        // Relaunch before it reaches the server: the tags are on disk with the night.
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        let kept = try XCTUnwrap(store.pendingNight(id: id))
        XCTAssertEqual(kept.tags, [PendingTag(taggedUserId: "f-sam", stopId: nil)])
        XCTAssertEqual(kept.person, "Sam and Jo")

        let second = makeModel(server, store: store, sleep: SleepLog().immediately)
        second.loadFromServer()
        await second.syncIdle()
        let sent = try XCTUnwrap(server.saveCalls.last)
        XCTAssertEqual(sent.id, id)
        XCTAssertEqual(sent.tags, [PendingTag(taggedUserId: "f-sam", stopId: nil)])
        XCTAssertEqual(sent.person, "Sam and Jo")
        XCTAssertTrue(store.nights.isEmpty)
    }

    /// "Who was there?" while the night's send is out: the send carried no tags, so the friend
    /// goes in the follow-up instead of being lost when the night is removed from the queue.
    func testATagPickedWhileTheSendIsOutGoesInTheFollowUp() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        let model = makeModel(server, sleep: SleepLog().untilKicked)
        model.loadFromServer()
        await waitUntil { model.historyState.isLoaded }
        server.holdNextSave = true
        let id = commitNewNight(model)
        await waitUntil { server.saveIsHeld }

        let sam = SBFriend(id: "f-sam", username: "sam", displayName: "Sam", avatarUrl: nil)
        model.addPeople(nightId: id, person: "", friends: [sam])
        server.releaseSave()
        await model.syncIdle()

        XCTAssertEqual(server.saveCalls.first?.tags, [])
        XCTAssertEqual(server.followUps.map { $0.newTags }, [[PendingTag(taggedUserId: "f-sam", stopId: nil)]])
        XCTAssertTrue(model.pendingStore.nights.isEmpty)
    }

    // MARK: Design call 4: "Rank it too" link

    /// A night started from "Rank it too" while the history was loading keeps its link to the
    /// friend's night through hold, relaunch, ranking and the send.
    func testRankItTooLinkSurvivesHoldAndSend() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.libraryErrors = [offline]
        let first = makeModel(server, sleep: SleepLog().untilKicked)
        first.loadFromServer()
        await waitUntil { first.historyState == .failed(attempts: 1) }
        var rankToo = newNightFlow()
        rankToo.phase = "rank"
        rankToo.taggedFromNightId = friendsNight
        let id = first.holdNight(rankToo)

        let store = PendingWriteStore(directory: dir, ownerId: owner)
        XCTAssertEqual(store.heldNight(id: id)?.taggedFromNightId, friendsNight, "on disk with the held night")

        let second = makeModel(server, store: store, sleep: SleepLog().immediately)
        second.loadFromServer()
        await waitUntil { second.historyState.isLoaded }
        let flow = second.flowForHeld(try XCTUnwrap(second.heldNights.first))
        XCTAssertEqual(flow.phase, "rank", "a Rank it too copy reopens on ranking: there is nothing to log")
        XCTAssertEqual(flow.taggedFromNightId, friendsNight)

        let session = RankSession(flow: flow, db: second.db)
        rankAll(session)
        second.commit(session.work, addedId: session.eveningId, taggedFromNightId: flow.taggedFromNightId)
        XCTAssertEqual(second.pendingStore.pendingNight(id: id)?.taggedFromNightId, friendsNight)
        await second.syncIdle()
        XCTAssertEqual(server.saveCalls.map { $0.taggedFromNightId }, [friendsNight])
        XCTAssertEqual(RankedCopies.copy(of: friendsNight), id)
        RankedCopies.forget(source: friendsNight, copy: id)
    }

    // MARK: A pending night's photos (BB-32)

    /// The photos used to wait in memory only: closing the app before the night saved lost them.
    /// A new store on the same folder has them, and they go up once the night has.
    func testAPendingNightsPhotosSurviveARelaunchAndUploadAfterTheNight() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.saveOutcomes = [.fail(offline)]
        let first = makeModel(server, sleep: SleepLog().untilKicked)
        first.loadFromServer()
        await waitUntil { first.historyState.isLoaded }
        let id = commitNewNight(first, photos: [photo(), photo()])
        await waitUntil { first.pendingStore.pendingNight(id: id)?.attempts == 1 }
        XCTAssertTrue(server.puts.isEmpty, "never before the night itself")

        // Relaunch.
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        XCTAssertEqual(store.photos.map(\.nightId), [id, id])
        let kept = store.photos.compactMap { store.photoData(id: $0.id) }
        XCTAssertEqual(kept.count, 2)
        XCTAssertNotNil(UIImage(data: kept[0]))

        let second = makeModel(server, store: store, sleep: SleepLog().untilKicked)
        second.loadFromServer()
        await second.syncIdle()
        XCTAssertEqual(server.nightsOnServer, [id])
        XCTAssertEqual(server.puts.map(\.jpeg), kept)
        XCTAssertEqual(server.photoRows.map(\.nightId), [id, id])
        XCTAssertFalse(store.hasUnsent)
        XCTAssertFalse(PendingWriteStore(directory: dir, ownerId: owner).hasUnsent, "gone from disk once uploaded")
        let left = (try? FileManager.default.subpathsOfDirectory(atPath: dir.appendingPathComponent("pending-photos").path)) ?? []
        XCTAssertFalse(left.contains { $0.hasSuffix(".jpg") }, "photo files left behind")
    }

    /// The photo's row landed but the reply was lost, then the app closed. The next run looks for
    /// the row instead of uploading again or adding a second one.
    func testAPhotoWhoseReplyWasLostIsNotAddedTwice() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.attachRepliesLost = [URLError(.networkConnectionLost)]
        let first = makeModel(server, sleep: SleepLog().untilKicked)
        first.loadFromServer()
        await waitUntil { first.historyState.isLoaded }
        let id = commitNewNight(first, photos: [photo()])
        await waitUntil { first.pendingStore.photos.first?.attempts == 1 }
        XCTAssertNil(first.pendingStore.pendingNight(id: id), "the night itself saved")

        let store = PendingWriteStore(directory: dir, ownerId: owner)
        XCTAssertNotNil(store.photos.first?.url)
        let second = makeModel(server, store: store, sleep: SleepLog().untilKicked)
        second.loadFromServer()
        await second.syncIdle()
        XCTAssertEqual(server.puts.count, 1)
        XCTAssertEqual(server.attachCalls.map(\.mayBeThere), [false, true])
        XCTAssertEqual(server.photoRows.count, 1)
        XCTAssertEqual(server.saveCalls.count, 1, "the night isn't sent again for its photo")
        XCTAssertFalse(store.hasUnsent)
    }

    /// Like an unsaved night's: said once, in plain words, then retried quietly until it works.
    func testPhotoUploadFailureShowsOnceAndKeepsTrying() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        server.putErrors = [offline, offline]
        let sleeps = SleepLog()
        let model = makeModel(server, sleep: sleeps.untilKicked)
        model.loadFromServer()
        await waitUntil { model.historyState.isLoaded }
        commitNewNight(model, photos: [photo()])
        await waitUntil { sleeps.delays.count == 1 }
        XCTAssertEqual(model.syncMessage,
                       "A photo of your night didn't upload yet. No connection. It's kept on this phone and Lore will keep trying.")
        model.syncMessage = nil
        model.retryNow()
        await waitUntil { sleeps.delays.count == 2 }
        XCTAssertNil(model.syncMessage, "not shown again on a retry")
        model.retryNow()
        await model.syncIdle()
        XCTAssertEqual(server.photoRows.count, 1)
        XCTAssertFalse(model.pendingStore.hasUnsent)
    }

    func testPhotoFailureWordsForSeveralPhotos() {
        XCTAssertEqual(AppModel.photosNotUploadedYetMessage(offline, count: 3),
                       "3 photos of your night didn't upload yet. No connection. They're kept on this phone and Lore will keep trying.")
    }

    // MARK: Log out while a send is out

    /// The same account logs straight back in while a send from before the log out is still
    /// waiting for its reply. That old send writes nothing more; the new session sends the night.
    func testASendFromBeforeALogOutLeavesTheNightToTheNextSession() async throws {
        let server = FakeNightSyncServer(owner: owner, library: history())
        let before = makeModel(server, sleep: SleepLog().untilKicked)
        before.loadFromServer()
        await waitUntil { before.historyState.isLoaded }
        server.holdNextSave = true
        let id = commitNewNight(before, photos: [photo()])
        await waitUntil { server.saveIsHeld }

        PendingWriteStore.close(directory: dir, ownerId: owner)   // what log out does
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        let after = makeModel(server, store: store, sleep: SleepLog().untilKicked)
        server.releaseSave()
        await before.syncIdle()
        before.retryNow()
        await before.syncIdle()
        XCTAssertTrue(server.rankSyncs.isEmpty, "the old session sends nothing more")
        XCTAssertTrue(server.puts.isEmpty)
        XCTAssertNotNil(store.pendingNight(id: id))
        XCTAssertNotNil(PendingWriteStore(directory: dir, ownerId: owner).pendingNight(id: id), "still on disk")

        after.loadFromServer()
        await after.syncIdle()
        XCTAssertEqual(server.nightsOnServer, [id], "one copy, though it was sent by both")
        XCTAssertEqual(server.photoRows.map(\.nightId), [id])
        XCTAssertFalse(store.hasUnsent)
    }

    // MARK: Helpers

    private func makeModel(_ server: FakeNightSyncServer, store: PendingWriteStore? = nil,
                           sleep: @escaping RetryLoop.Sleep) -> AppModel {
        AppModel(server: server, store: store ?? PendingWriteStore(directory: dir, ownerId: owner),
                 backoff: RetryBackoff(base: 2, cap: 300), sleep: sleep,
                 now: { Date(timeIntervalSince1970: 1_796_000_000) })
    }

    /// Two nights already on the server: a (Loved, Alpha), b (Fine, Beta).
    private func history() -> AppDatabase {
        var db = emptyDatabase()
        db.evenings["a"] = Evening(id: "a", title: "A", person: "P", date: "2026-11-01", stopIds: ["s-a"])
        db.evenings["b"] = Evening(id: "b", title: "B", person: "P", date: "2026-11-02", stopIds: ["s-b"])
        db.items["s-a"] = Venue(id: "s-a", name: "Alpha", category: .dinner, eveningId: "a", bucket: .loved)
        db.items["s-b"] = Venue(id: "s-b", name: "Beta", category: .dinner, eveningId: "b", bucket: .fine)
        db.catRanks[.dinner] = ["s-a", "s-b"]
        db.eveningRank = ["a", "b"]
        db.eveningBucket = ["a": .loved, "b": .fine]
        return db
    }

    private func newNightFlow() -> FlowState {
        var flow = FlowState()
        flow.title = "New"
        flow.date = "2026-12-08"
        flow.stops = [StopDraft(tmpId: UUID().uuidString.lowercased(), name: "Gamma", category: .dinner,
                                timeMinutes: 20 * 60)]
        return flow
    }

    private func photo() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format).image { ctx in
            UIColor.orange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    /// Loved every time, and the one it's compared with always wins: just below the other Loved ones.
    private func rankAll(_ session: RankSession) {
        for _ in 0..<50 where !session.finished {
            switch session.mode {
            case "compare": session.answerCompare(newIsBetter: false)
            default: session.beginSearch(.loved)
            }
        }
        XCTAssertTrue(session.finished)
    }

    @discardableResult
    private func commitNewNight(_ model: AppModel, photos: [UIImage] = []) -> String {
        var flow = newNightFlow()
        flow.phase = "rank"
        let session = RankSession(flow: flow, db: model.db)
        rankAll(session)
        model.commit(session.work, addedId: session.eveningId, pendingPhotos: photos)
        return session.eveningId
    }

    private func pendingNight(rankedBetweenAAndB id: String) throws -> PendingNight {
        var phone = history()
        phone.evenings[id] = Evening(id: id, title: "New", person: "Q", date: "2026-12-08", stopIds: ["\(id)-s"])
        phone.items["\(id)-s"] = Venue(id: "\(id)-s", name: "Gamma", category: .dinner, eveningId: id, bucket: .loved)
        phone.catRanks[.dinner] = ["s-a", "\(id)-s", "s-b"]
        phone.eveningRank = ["a", id, "b"]
        phone.eveningBucket[id] = .loved
        return try XCTUnwrap(PendingNight(nightId: id, in: phone, ownerId: owner, tags: [],
                                          createdAt: Date(timeIntervalSince1970: 1_795_000_000)))
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("condition never became true", file: file, line: line)
    }
}

/// Records each wait the retry loops ask for.
private final class SleepLog {
    private let lock = NSLock()
    private var recorded: [TimeInterval] = []
    var delays: [TimeInterval] { lock.withLock { recorded } }

    private func record(_ d: TimeInterval) { lock.withLock { recorded.append(d) } }

    /// Doesn't wait at all.
    var immediately: RetryLoop.Sleep { { [self] d in record(d) } }
    /// Waits until a kick (reconnect, new work) cancels it. An hour otherwise, far past any test.
    var untilKicked: RetryLoop.Sleep {
        { [self] d in
            record(d)
            try await Task.sleep(nanoseconds: 3_600 * 1_000_000_000)
        }
    }
}

/// Edit night's server, recording any call (there should be none for a pending night).
private final class RecordingEditServer: EditNightServer {
    var calls: [String] = []
    func updateNight(id: String, title: String, person: String, date: String) async throws { calls.append("updateNight") }
    func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws { calls.append("saveEditedStops") }
    func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws { calls.append("syncRankPositions") }
    func saveRankedNewStop(_ params: AddStopWithRankParams) async throws { calls.append("saveRankedNewStop") }
    func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
}

/// Edit night's server, holding its first `updateNight` open until `release()`, so a write sits
/// in `AppModel`'s queue while something else happens.
@MainActor
private final class HeldEditServer: EditNightServer {
    private(set) var calls: [String] = []
    private(set) var isHeld = false
    private var held: CheckedContinuation<Void, Never>? = nil

    func release() {
        isHeld = false
        held?.resume()
        held = nil
    }

    func updateNight(id: String, title: String, person: String, date: String) async throws {
        calls.append("updateNight")
        await withCheckedContinuation { c in
            held = c
            isHeld = true
        }
    }
    func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws { calls.append("saveEditedStops") }
    func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws { calls.append("syncRankPositions") }
    func saveRankedNewStop(_ params: AddStopWithRankParams) async throws { calls.append("saveRankedNewStop") }
    func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
}

/// Stands in for Supabase. The history comes from `library`; `savePendingNight` keeps one copy
/// per night id, as the real save does (a row already there comes back 23505 and counts as
/// saved; the requests that do that are checked in `PendingNightRequestTests`). Main-actor
/// isolated, like the tests that read it, so nothing races.
@MainActor
private final class FakeNightSyncServer: NightSyncServer {
    enum SaveOutcome {
        case ok
        case fail(Error)
        /// The night lands but the reply never arrives.
        case savedButReplyLost
    }

    /// Who is signed in. Tests change it to switch accounts, on the main thread only.
    nonisolated(unsafe) var userId: String?
    var library: AppDatabase
    /// Thrown by the next fetches, in order; after that the library comes back.
    var libraryErrors: [Error] = []
    /// What the next saves do, in order; after that they succeed.
    var saveOutcomes: [SaveOutcome] = []
    /// Holds the next save open until `releaseSave()`.
    var holdNextSave = false

    private(set) var fetchCount = 0
    private(set) var saveCalls: [PendingNight] = []
    private(set) var followUps: [(night: PendingNight, newTags: [PendingTag])] = []
    private(set) var rankSyncs: [(nights: [NightRankRow], stops: [StopRankRow])] = []
    private(set) var nightsOnServer: [String] = []
    private(set) var maxConcurrentSaves = 0
    private(set) var saveIsHeld = false
    private var savesRunning = 0
    private var held: CheckedContinuation<Void, Never>? = nil

    init(owner: String, library: AppDatabase) {
        userId = owner
        self.library = library
    }

    func releaseSave() {
        held?.resume()
        held = nil
    }

    func fetchMyLibrary() async throws -> MyLibrary {
        fetchCount += 1
        if !libraryErrors.isEmpty { throw libraryErrors.removeFirst() }
        return MyLibrary(db: library, rankingColumnsAvailable: true)
    }

    func savePendingNight(_ night: PendingNight) async throws -> [String] {
        saveCalls.append(night)
        savesRunning += 1
        maxConcurrentSaves = max(maxConcurrentSaves, savesRunning)
        defer { savesRunning -= 1 }
        if holdNextSave {
            holdNextSave = false
            await withCheckedContinuation { c in
                held = c
                saveIsHeld = true
            }
        }
        await Task.yield()
        let outcome = saveOutcomes.isEmpty ? .ok : saveOutcomes.removeFirst()
        switch outcome {
        case .fail(let error):
            throw error
        case .savedButReplyLost:
            insertOnce(night.id)
            throw URLError(.networkConnectionLost)
        case .ok:
            insertOnce(night.id)
            return []
        }
    }

    func updateSavedNight(_ night: PendingNight, newTags: [PendingTag]) async throws -> [String] {
        followUps.append((night, newTags))
        return []
    }

    func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
        rankSyncs.append((nights, stops))
    }

    /// What the next photo row does: thrown, in order, after the row landed (its reply was lost).
    var attachRepliesLost: [Error] = []
    /// Thrown by the next photo uploads, in order.
    var putErrors: [Error] = []
    private(set) var puts: [(id: String, nightId: String, jpeg: Data)] = []
    private(set) var photoRows: [(url: String, nightId: String)] = []
    private(set) var attachCalls: [(url: String, mayBeThere: Bool)] = []

    func putNightPhoto(_ jpeg: Data, id: String, nightId: String) async throws -> String {
        if !putErrors.isEmpty { throw putErrors.removeFirst() }
        puts.append((id, nightId, jpeg))
        return "https://example.test/\(id).jpg"
    }

    func attachNightPhoto(url: String, nightId: String, mayBeThere: Bool) async throws {
        attachCalls.append((url, mayBeThere))
        if !(mayBeThere && photoRows.contains { $0.url == url }) { photoRows.append((url, nightId)) }
        if !attachRepliesLost.isEmpty { throw attachRepliesLost.removeFirst() }
    }

    private func insertOnce(_ id: String) {
        if !nightsOnServer.contains(id) { nightsOnServer.append(id) }
    }
}

/// The requests the real `SupabaseAPI.savePendingNight` makes, answered offline by
/// `RecordingNetwork`: each ranked stop through `add_stop_with_rank` (design call 3), the
/// "Rank it too" link on the night (design call 4), 23505 counted as already saved on the night,
/// a stop and a tag (design call 7), and nothing sent for another account's night.
@MainActor
final class PendingNightRequestTests: XCTestCase {
    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private var saved: [String: Any] = [:]
    private let uid = "11111111-1111-4111-8111-111111111111"
    private let nightId = "44444444-4444-4444-8444-444444444444"
    private let stopId = "55555555-5555-4555-8555-555555555555"
    private let friendA = "66666666-6666-4666-8666-666666666666"
    private let friendB = "77777777-7777-4777-8777-777777777777"
    private let source = "99999999-9999-4999-8999-999999999990"
    private static let duplicate = #"{"code":"23505","message":"duplicate key value violates unique constraint"}"#

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("access", forKey: "sb.access")
        UserDefaults.standard.set("refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
    }

    override func tearDown() async throws {
        RecordingNetwork.stop()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    /// Every write succeeds; reads come back empty, and the RPC returns its saved row.
    private func startServer(duplicates: Set<String> = []) {
        let (night, stop) = (nightId, stopId)
        RecordingNetwork.start { rq in
            let path = rq.url?.path ?? ""
            switch (rq.httpMethod ?? "GET", path) {
            case ("POST", let p) where duplicates.contains(p):
                return (409, Self.duplicate)
            case ("POST", "/rest/v1/rpc/add_stop_with_rank"):
                return (200, #"[{"id":"\#(stop)","night_id":"\#(night)","bucket":"loved","category_rank":0,"sort_order":0}]"#)
            case ("GET", _):
                return (200, "[]")
            default:
                return (201, "")
            }
        }
    }

    private func night(sendStarted: Bool = false, owner: String? = nil) -> PendingNight {
        PendingNight(id: nightId, ownerId: owner ?? uid, title: "T", person: "P", date: "2026-12-08",
                     score: 8, bucket: .loved, rankIndex: 0,
                     stops: [PendingStop(id: stopId, name: "Spot", category: .drinks, timeMinutes: 1260,
                                         bucket: .loved, categoryRank: 0)],
                     tags: [PendingTag(taggedUserId: friendA, stopId: nil),
                            PendingTag(taggedUserId: friendB, stopId: stopId)],
                     taggedFromNightId: source,
                     createdAt: Date(timeIntervalSince1970: 1_796_000_000), sendStarted: sendStarted)
    }

    /// Design call 3: the stop goes through `add_stop_with_rank`, with its rank and the phone's
    /// id, never as a plain `stops` insert. Design call 4: the night carries the link.
    func testStopsGoThroughAddStopWithRankAndTheNightCarriesTheLink() async throws {
        startServer()
        let warnings = try await SupabaseAPI.shared.savePendingNight(night())
        XCTAssertEqual(warnings, [])

        let rpc = try XCTUnwrap(RecordingNetwork.jsonRows(path: "/rest/v1/rpc/add_stop_with_rank").first)
        XCTAssertEqual(rpc["p_stop_id"] as? String, stopId)
        XCTAssertEqual(rpc["p_night_id"] as? String, nightId)
        XCTAssertEqual(rpc["p_bucket"] as? String, "loved")
        XCTAssertEqual(rpc["p_category_rank"] as? Int, 0)
        XCTAssertTrue(RecordingNetwork.jsonRows(path: "/rest/v1/stops").isEmpty, "no plain stop insert")

        let nightRow = try XCTUnwrap(RecordingNetwork.jsonRows(path: "/rest/v1/nights").first)
        XCTAssertEqual(nightRow["id"] as? String, nightId)
        XCTAssertEqual(nightRow["tagged_from_night_id"] as? String, source)

        // A stop tag goes to the stop's own id, without asking the server for its sort order.
        let tags = RecordingNetwork.jsonRows(path: "/rest/v1/night_tags")
        XCTAssertEqual(tags.compactMap { $0["tagged_user_id"] as? String }, [friendA, friendB])
        XCTAssertEqual(tags.last?["stop_id"] as? String, stopId)
        XCTAssertFalse(RecordingNetwork.requests.contains { $0.method == "GET" && $0.path == "/rest/v1/stops" })
    }

    /// Design call 7: a re-send after a lost reply finds the night, the stop and the tags already
    /// there (23505). Each counts as saved: no error, no warning, nothing added twice.
    func testA23505ReplyCountsAsAlreadySaved() async throws {
        startServer(duplicates: ["/rest/v1/nights", "/rest/v1/rpc/add_stop_with_rank", "/rest/v1/night_tags"])
        let warnings = try await SupabaseAPI.shared.savePendingNight(night(sendStarted: true))
        XCTAssertEqual(warnings, [], "already there is saved, not a failure")
        XCTAssertEqual(RecordingNetwork.requests.filter { $0.path == "/rest/v1/nights" }.count, 1,
                       "the night insert isn't retried another way")
    }

    /// Only one of two tags landed last time: the batch is refused (23505), then sent one by one,
    /// so the other tag still lands and the one already there counts as saved.
    func testATagBatchRefusedFor23505IsSentOneByOne() async throws {
        let friend = friendA
        RecordingNetwork.start { rq in
            switch (rq.httpMethod ?? "GET", rq.url?.path ?? "") {
            case ("POST", "/rest/v1/night_tags"):
                let body = RecordingNetwork.bodyData(rq).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [[String: Any]]
                let hasA = body?.contains { $0["tagged_user_id"] as? String == friend } ?? false
                return hasA ? (409, Self.duplicate) : (201, "")
            case ("POST", "/rest/v1/rpc/add_stop_with_rank"):
                return (200, "[]")
            case ("GET", _):
                return (200, "[]")
            default:
                return (201, "")
            }
        }
        var n = night()
        n.tags = [PendingTag(taggedUserId: friendA, stopId: nil), PendingTag(taggedUserId: friendB, stopId: nil)]
        n.stops = []
        let warnings = try await SupabaseAPI.shared.savePendingNight(n)
        XCTAssertEqual(warnings, [])
        let posts = RecordingNetwork.requests.filter { $0.method == "POST" && $0.path == "/rest/v1/night_tags" }
        XCTAssertEqual(posts.count, 3, "the batch, then each tag on its own")
    }

    /// The same path when a tag (or an unranked stop) sent on its own is refused: the banner says
    /// so in plain words, never with the server's raw reply.
    func testOneByOneFailuresArePlain() async throws {
        let friend = friendA
        let stop = stopId
        RecordingNetwork.start { rq in
            let body = RecordingNetwork.bodyData(rq).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [[String: Any]]
            switch (rq.httpMethod ?? "GET", rq.url?.path ?? "") {
            case ("POST", "/rest/v1/night_tags"):
                return body?.contains { $0["tagged_user_id"] as? String == friend } == true ? (409, Self.duplicate) : (503, "")
            case ("POST", "/rest/v1/stops"):
                return body?.contains { $0["id"] as? String == stop } == true ? (409, Self.duplicate) : (503, "")
            case ("GET", _): return (200, "[]")
            default: return (201, "")
            }
        }
        var tagged = night()
        tagged.tags = [PendingTag(taggedUserId: friendA, stopId: nil), PendingTag(taggedUserId: friendB, stopId: nil)]
        tagged.stops = []
        let warnings = try await SupabaseAPI.shared.savePendingNight(tagged)
        XCTAssertEqual(warnings, ["Your night saved, but 1 tagged friend didn't. Try again."])

        var unranked = night()
        unranked.tags = []
        unranked.stops = [PendingStop(id: stopId, name: "One", category: .drinks),
                          PendingStop(id: friendB, name: "Two", category: .drinks)]
        do {
            _ = try await SupabaseAPI.shared.savePendingNight(unranked)
            XCTFail("should report the stop")
        } catch let e as NightSavedStopsFailedError {
            XCTAssertEqual(e.reason, "Try again.")
        }
    }

    /// Regression: the app closed after a night was ranked but before its first send started. Its
    /// photos came back marked as interrupted, `syncNight` only takes untried ones, and only a
    /// repeat send gave the rest another pass, so they stayed on the phone until a tap on Retry.
    func testPhotosInterruptedBeforeTheFirstSendUploadWithIt() async throws {
        startServer()
        let uploads = StopPhotoUploads.shared
        addTeardownBlock { @MainActor [nightId] in uploads.discard(nightId: nightId) }
        uploads.stage([StopPhotoGroup(localStopId: stopId, stopName: "Spot", sortOrder: 0, stopId: stopId,
                                      jpegs: [Data([0xFF, 0xD8, 0xFF, 0xD9])])], nightId: nightId)
        // What a relaunch makes of a photo that was still waiting.
        uploads.fail(uploads.pending(for: nightId), reason: "The upload was interrupted.")

        _ = try await SupabaseAPI.shared.savePendingNight(night(sendStarted: false))
        for _ in 0..<400 where !uploads.pending(for: nightId).isEmpty || uploads.isBusy(nightId) {
            try await Task.sleep(nanoseconds: 5_000_000)
        }

        XCTAssertTrue(uploads.pending(for: nightId).isEmpty, "still waiting for a tap on Retry")
        let row = try XCTUnwrap(RecordingNetwork.jsonRows(path: "/rest/v1/night_photos").first)
        XCTAssertEqual(row["night_id"] as? String, nightId)
        XCTAssertEqual(row["stop_id"] as? String, stopId)
    }

    /// A whole-night photo's object is named by its own id, so a repeat finds the first copy
    /// ("already exists" counts as uploaded), and its row is looked for before a second is added.
    func testAWholeNightPhotoSentAgainAddsNothingTwice() async throws {
        let api = SupabaseAPI.shared
        let photoId = "88888888-8888-4888-8888-888888888888"
        startServer()
        let url = try await api.putNightPhoto(Data([1]), id: photoId, nightId: nightId)
        try await api.attachNightPhoto(url: url, nightId: nightId, mayBeThere: false)
        XCTAssertTrue(url.hasSuffix("/night-photos/\(uid)/\(nightId)/\(photoId).jpg"), url)
        let row = try XCTUnwrap(RecordingNetwork.jsonRows(path: "/rest/v1/night_photos").first)
        XCTAssertEqual(row["url"] as? String, url)
        XCTAssertEqual(row["night_id"] as? String, nightId)
        XCTAssertNil(row["stop_id"], "a photo of the whole night")

        RecordingNetwork.start { rq in
            if rq.url?.path.hasPrefix("/storage/") == true {
                return (400, #"{"statusCode":"409","error":"Duplicate","message":"The resource already exists"}"#)
            }
            return rq.httpMethod == "GET" ? (200, #"[{"url":"\#(url)"}]"#) : (201, "")
        }
        let again = try await api.putNightPhoto(Data([1]), id: photoId, nightId: nightId)
        XCTAssertEqual(again, url)
        try await api.attachNightPhoto(url: url, nightId: nightId, mayBeThere: true)
        XCTAssertTrue(RecordingNetwork.jsonRows(path: "/rest/v1/night_photos").isEmpty, "its row is already there")
    }

    func testAnotherAccountsNightIsNotSent() async {
        startServer()
        do {
            _ = try await SupabaseAPI.shared.savePendingNight(night(owner: "99999999-9999-4999-8999-999999999999"))
            XCTFail("should refuse")
        } catch {}
        XCTAssertTrue(RecordingNetwork.requests.isEmpty)
    }

    /// The follow-up for a night the server already has: a stop it's missing goes through
    /// `add_stop_with_rank` (never a plain insert), then the details, then the new tags only.
    func testFollowUpAddsAMissingStopThroughAddStopWithRank() async throws {
        let (nid, stop) = (nightId, stopId)
        RecordingNetwork.start { rq in
            let rpcSent = RecordingNetwork.requests.contains { $0.path == "/rest/v1/rpc/add_stop_with_rank" }
            switch (rq.httpMethod ?? "GET", rq.url?.path ?? "") {
            case ("POST", "/rest/v1/rpc/add_stop_with_rank"):
                return (200, #"[{"id":"\#(stop)","night_id":"\#(nid)","bucket":"loved","category_rank":0,"sort_order":0}]"#)
            case ("GET", "/rest/v1/stops"):
                // Missing until the RPC adds it.
                return (200, rpcSent ? #"[{"id":"\#(stop)","night_id":"\#(nid)","name":"Spot","sort_order":0}]"# : "[]")
            case ("GET", _):
                return (200, "[]")
            default:
                return (201, "")
            }
        }
        let warnings = try await SupabaseAPI.shared.updateSavedNight(
            night(), newTags: [PendingTag(taggedUserId: friendB, stopId: stopId)])
        XCTAssertEqual(warnings, [])
        XCTAssertEqual(RecordingNetwork.jsonRows(path: "/rest/v1/rpc/add_stop_with_rank").first?["p_stop_id"] as? String,
                       stopId)
        XCTAssertTrue(RecordingNetwork.jsonRows(path: "/rest/v1/stops").isEmpty, "no plain stop insert")
        XCTAssertTrue(RecordingNetwork.requests.contains { $0.method == "PATCH" && $0.path == "/rest/v1/nights" })
        let tags = RecordingNetwork.jsonRows(path: "/rest/v1/night_tags")
        XCTAssertEqual(tags.compactMap { $0["tagged_user_id"] as? String }, [friendB], "only the new tag")
        XCTAssertEqual(tags.first?["stop_id"] as? String, stopId)
        // The stop it added can tick off the want-to-do list, like any other new stop.
        XCTAssertTrue(RecordingNetwork.requests.contains { $0.method == "GET" && $0.path == "/rest/v1/want_to_do" })
    }

    func testIsAlreadySavedIsOnly23505() {
        XCTAssertTrue(isAlreadySaved(SupabaseAPI.Err.http(status: 409, code: "23505", message: "dup")))
        XCTAssertFalse(isAlreadySaved(SupabaseAPI.Err.http(status: 409, code: "23503", message: "fk")))
        XCTAssertFalse(isAlreadySaved(URLError(.notConnectedToInternet)))
    }
}

/// Answers every request offline and records method, path, query, `Prefer` and JSON body.
final class RecordingNetwork: URLProtocol {
    struct Seen {
        let method: String
        let path: String
        let query: [String: String]
        let prefer: String?
        let body: Data?
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: ((URLRequest) -> (Int, String))?
    nonisolated(unsafe) private static var seen: [Seen] = []

    static func start(_ handler: @escaping (URLRequest) -> (Int, String)) {
        lock.withLock { self.handler = handler; seen = [] }
        URLProtocol.registerClass(RecordingNetwork.self)
    }

    static func stop() {
        URLProtocol.unregisterClass(RecordingNetwork.self)
        lock.withLock { handler = nil; seen = [] }
    }

    static var requests: [Seen] { lock.withLock { seen } }

    /// Every JSON row POSTed (or sent to an RPC) at `path`, across requests.
    static func jsonRows(path: String) -> [[String: Any]] {
        requests.filter { $0.method == "POST" && $0.path == path }.flatMap { r -> [[String: Any]] in
            guard let body = r.body, let json = try? JSONSerialization.jsonObject(with: body) else { return [] }
            if let rows = json as? [[String: Any]] { return rows }
            if let row = json as? [String: Any] { return [row] }
            return []
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var query: [String: String] = [:]
        for item in URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            query[item.name] = item.value
        }
        var copy = request
        let body = Self.bodyData(request)
        copy.httpBody = body
        let seen = Seen(method: request.httpMethod ?? "GET", path: request.url?.path ?? "", query: query,
                        prefer: request.value(forHTTPHeaderField: "Prefer"), body: body)
        let handler = Self.lock.withLock { () -> ((URLRequest) -> (Int, String))? in
            Self.seen.append(seen)
            return Self.handler
        }
        // Outside the lock, so a handler can look at the requests so far.
        let reply = handler?(copy) ?? (500, "")
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.0,
                                       httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// URLSession hands the body to a protocol as a stream, not `httpBody`.
    static func bodyData(_ request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }
}
