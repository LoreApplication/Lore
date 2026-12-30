import XCTest
@testable import LoreCore

// What's New (docs/whats-new.md): versions, the rules for when the popup shows, the store, and
// the catalog's checks.

// MARK: - Versions

final class AppVersionTests: XCTestCase {
    func testParsesOneToThreeNumbers() {
        XCTAssertEqual(AppVersion("2"), AppVersion(2, 0, 0))
        XCTAssertEqual(AppVersion("2.1"), AppVersion(2, 1, 0))
        XCTAssertEqual(AppVersion("2.1.3"), AppVersion(2, 1, 3))
        XCTAssertEqual(AppVersion(" 1.0\n"), AppVersion(1, 0, 0), "spaces around it are ignored")
        XCTAssertEqual(AppVersion("10.20.30"), AppVersion(10, 20, 30))
        XCTAssertEqual(AppVersion("01.02"), AppVersion(1, 2, 0), "leading zeros read as numbers")
    }

    func testMissingPartsAreZero() {
        XCTAssertEqual(AppVersion("2"), AppVersion("2.0"))
        XCTAssertEqual(AppVersion("2.0"), AppVersion("2.0.0"))
        XCTAssertFalse(AppVersion("2.0")! < AppVersion("2.0.0")!)
    }

    func testRejectsAnythingElse() {
        for bad in ["", " ", "v2.0", "2.0-beta", "2.0b1", "2..0", ".2", "2.", "2.0.0.1", "-1.0", "+1.0",
                    "1.a", "1. 0", "1,0", "２.0", "1234567.0", "2.0 (45)", "latest"] {
            XCTAssertNil(AppVersion(bad), "\"\(bad)\" should not parse")
        }
    }

    func testComparesPartsAsNumbers() {
        XCTAssertLessThan(AppVersion("1.9")!, AppVersion("1.10")!)
        XCTAssertLessThan(AppVersion("1.0")!, AppVersion("1.0.1")!)
        XCTAssertLessThan(AppVersion("1.0.1")!, AppVersion("1.1")!)
        XCTAssertLessThan(AppVersion("1.1")!, AppVersion("2.0")!)
        XCTAssertLessThan(AppVersion("9.9.9")!, AppVersion("10.0")!)
        XCTAssertGreaterThan(AppVersion("2.0.10")!, AppVersion("2.0.9")!)
        let sorted = ["2.0", "1.10", "1.9.1", "1.0", "1.9"].compactMap(AppVersion.init).sorted()
        XCTAssertEqual(sorted.map(\.description), ["1.0", "1.9", "1.9.1", "1.10", "2.0"])
    }

    func testDescriptionDropsAZeroPatch() {
        XCTAssertEqual(AppVersion("2")?.description, "2.0")
        XCTAssertEqual(AppVersion("2.0.0")?.description, "2.0")
        XCTAssertEqual(AppVersion("2.0.1")?.description, "2.0.1")
    }

    func testNegativeNumbersAreClampedInCode() {
        XCTAssertEqual(AppVersion(-1, -2, -3), AppVersion(0, 0, 0))
    }
}

// MARK: - The rules

final class WhatsNewDecisionTests: XCTestCase {
    static func feature(_ n: Int) -> WhatsNewFeature {
        WhatsNewFeature(symbol: "sparkles", headline: "Highlight \(n)", detail: "One short sentence about it.")
    }
    static func release(_ id: String, _ version: String) -> WhatsNewRelease {
        WhatsNewRelease(id: id, version: version, title: "What's new in Lore",
                        subtitle: "A few things we built.", features: (1...3).map(feature))
    }
    static let v2 = release("lore-2.0", "2.0")
    static let v3 = release("lore-3.0", "3.0")
    static let catalog = [v2, v3]

    static let open = WhatsNewGate(signedIn: true, onboardingDone: true, appActive: true, somethingPresented: false)
    static let signedOut = WhatsNewGate(signedIn: false, onboardingDone: false, appActive: true, somethingPresented: false)
    static let onboarding = WhatsNewGate(signedIn: true, onboardingDone: false, appActive: true, somethingPresented: false)
    static let sheetUp = WhatsNewGate(signedIn: true, onboardingDone: true, appActive: true, somethingPresented: true)
    static let background = WhatsNewGate(signedIn: true, onboardingDone: true, appActive: false, somethingPresented: false)

    private func decide(_ state: WhatsNewState?, _ version: String, _ releases: [WhatsNewRelease] = catalog,
                        _ gate: WhatsNewGate = open) -> WhatsNewDecision {
        whatsNewDecision(state: state, currentVersion: version, releases: releases, gate: gate)
    }

    // Gate

    func testGateIsOpenOnlyWhenEverythingIsCalm() {
        XCTAssertTrue(Self.open.isOpen)
        XCTAssertFalse(Self.signedOut.isOpen)
        XCTAssertFalse(Self.onboarding.isOpen)
        XCTAssertFalse(Self.sheetUp.isOpen)
        XCTAssertFalse(Self.background.isOpen)
    }

    // v1.0 ships with nothing

    func testLaunchVersionWithAnEmptyCatalogShowsNothing() {
        XCTAssertEqual(decide(nil, "1.0", []), .save(WhatsNewState(lastSeenVersion: "1.0")))
        XCTAssertEqual(decide(WhatsNewState(lastSeenVersion: "1.0"), "1.0", []), .nothing)
        XCTAssertEqual(decide(WhatsNewState(lastSeenVersion: "1.0"), "1.0.1", []),
                       .save(WhatsNewState(lastSeenVersion: "1.0.1")))
    }

    // Signed out

    func testSignedOutDoesNothingAndSavesNothing() {
        XCTAssertEqual(decide(nil, "2.0", Self.catalog, Self.signedOut), .nothing)
        XCTAssertEqual(decide(WhatsNewState(lastSeenVersion: "1.0"), "2.0", Self.catalog, Self.signedOut), .nothing)
    }

    func testUnreadableAppVersionDoesNothing() {
        XCTAssertEqual(decide(nil, "", Self.catalog), .nothing)
        XCTAssertEqual(decide(WhatsNewState(lastSeenVersion: "1.0"), "2.0-beta", Self.catalog), .nothing)
    }

    // Fresh installs and new accounts

    func testFreshInstallOnABigReleaseSkipsItsPopup() {
        // Installed 2.0 for the first time: 2.0 is marked seen, nothing shows.
        let decision = decide(nil, "2.0")
        XCTAssertEqual(decision, .save(WhatsNewState(lastSeenVersion: "2.0", seenReleaseIds: ["lore-2.0"])))
        guard case .save(let saved) = decision else { return XCTFail() }
        XCTAssertEqual(decide(saved, "2.0"), .nothing, "and never shows later")
        XCTAssertEqual(decide(saved, "2.0.1"), .save(WhatsNewState(lastSeenVersion: "2.0.1", seenReleaseIds: ["lore-2.0"])))
    }

    func testFreshInstallLaterOnSkipsEveryEarlierRelease() {
        XCTAssertEqual(decide(nil, "3.1"),
                       .save(WhatsNewState(lastSeenVersion: "3.1", seenReleaseIds: ["lore-2.0", "lore-3.0"])))
    }

    func testFreshInstallDoesNotMarkFutureReleasesSeen() {
        guard case .save(let saved) = decide(nil, "2.0") else { return XCTFail() }
        XCTAssertFalse(saved.seenReleaseIds.contains("lore-3.0"))
        // Updating to 3.0 later shows 3.0's popup.
        guard case .show(let r, _) = decide(saved, "3.0") else { return XCTFail("3.0 should show") }
        XCTAssertEqual(r, Self.v3)
    }

    func testBaselineIsSavedEvenDuringOnboarding() {
        // A brand-new account signs up on 2.0: recorded right away, while the intro is up.
        XCTAssertEqual(decide(nil, "2.0", Self.catalog, Self.onboarding),
                       .save(WhatsNewState(lastSeenVersion: "2.0", seenReleaseIds: ["lore-2.0"])))
        XCTAssertEqual(decide(nil, "2.0", Self.catalog, Self.sheetUp),
                       .save(WhatsNewState(lastSeenVersion: "2.0", seenReleaseIds: ["lore-2.0"])))
    }

    func testUnreadableSavedVersionStartsOverAsABaseline() {
        XCTAssertEqual(decide(WhatsNewState(lastSeenVersion: "garbage"), "2.0"),
                       .save(WhatsNewState(lastSeenVersion: "2.0", seenReleaseIds: ["lore-2.0"])))
        // Releases it had already seen stay seen.
        XCTAssertEqual(decide(WhatsNewState(lastSeenVersion: "", seenReleaseIds: ["lore-3.0"]), "2.0"),
                       .save(WhatsNewState(lastSeenVersion: "2.0", seenReleaseIds: ["lore-2.0", "lore-3.0"])))
    }

    // Small updates

    func testPatchWithNoEntryShowsNothingAndRecordsTheVersion() {
        let before = WhatsNewState(lastSeenVersion: "1.0")
        XCTAssertEqual(decide(before, "1.0.1"), .save(WhatsNewState(lastSeenVersion: "1.0.1")))
        XCTAssertEqual(decide(before, "1.4"), .save(WhatsNewState(lastSeenVersion: "1.4")),
                       "a minor update with no entry is quiet too")
    }

    func testPatchAfterABigReleaseDoesNotShowItAgain() {
        let after = WhatsNewState(lastSeenVersion: "2.0", seenReleaseIds: ["lore-2.0"])
        XCTAssertEqual(decide(after, "2.0.1"),
                       .save(WhatsNewState(lastSeenVersion: "2.0.1", seenReleaseIds: ["lore-2.0"])))
    }

    func testSameVersionAgainDoesNothing() {
        XCTAssertEqual(decide(WhatsNewState(lastSeenVersion: "1.0"), "1.0"), .nothing)
    }

    // Big updates

    func testMajorUpdateShowsItsPopup() {
        let before = WhatsNewState(lastSeenVersion: "1.0")
        XCTAssertEqual(decide(before, "2.0"),
                       .show(Self.v2, afterDismiss: WhatsNewState(lastSeenVersion: "2.0", seenReleaseIds: ["lore-2.0"])))
    }

    func testSkippingStraightToAPatchOfABigReleaseStillShowsIt() {
        // 1.0 to 2.0.2, never opening 2.0: 2.0's popup shows.
        let before = WhatsNewState(lastSeenVersion: "1.0")
        XCTAssertEqual(decide(before, "2.0.2"),
                       .show(Self.v2, afterDismiss: WhatsNewState(lastSeenVersion: "2.0.2", seenReleaseIds: ["lore-2.0"])))
    }

    func testPatchesBetweenBigReleasesDontHideTheNextOne() {
        // 1.0 → 1.0.1 → 1.0.2 (quiet) → 2.0 (shows).
        var state = WhatsNewState(lastSeenVersion: "1.0")
        for v in ["1.0.1", "1.0.2"] {
            guard case .save(let s) = decide(state, v) else { return XCTFail(v) }
            state = s
        }
        guard case .show(let r, _) = decide(state, "2.0") else { return XCTFail() }
        XCTAssertEqual(r.id, "lore-2.0")
    }

    // Several versions at once

    func testMultiVersionJumpShowsOnlyTheNewestAndMarksOlderSeen() {
        let before = WhatsNewState(lastSeenVersion: "1.0")
        XCTAssertEqual(decide(before, "3.0"),
                       .show(Self.v3, afterDismiss: WhatsNewState(lastSeenVersion: "3.0",
                                                                  seenReleaseIds: ["lore-2.0", "lore-3.0"])))
    }

    func testJumpStopsAtTheVersionInstalled() {
        // 1.0 to 2.5: 2.0 is due, 3.0 isn't out yet.
        guard case .show(let r, let after) = decide(WhatsNewState(lastSeenVersion: "1.0"), "2.5") else { return XCTFail() }
        XCTAssertEqual(r, Self.v2)
        XCTAssertEqual(after.seenReleaseIds, ["lore-2.0"])
        XCTAssertEqual(after.lastSeenVersion, "2.5")
    }

    func testNewestIsPickedByVersionNotListOrder() {
        guard case .show(let r, _) = decide(WhatsNewState(lastSeenVersion: "1.0"), "3.0", [Self.v3, Self.v2]) else {
            return XCTFail()
        }
        XCTAssertEqual(r, Self.v3)
    }

    func testAReleaseAlreadySeenIsNotDueEvenIfNewerThanTheVersion() {
        // Seen ids win over the version (e.g. a saved state from before a version reset).
        let state = WhatsNewState(lastSeenVersion: "1.0", seenReleaseIds: ["lore-2.0", "lore-3.0"])
        XCTAssertEqual(decide(state, "3.0"),
                       .save(WhatsNewState(lastSeenVersion: "3.0", seenReleaseIds: ["lore-2.0", "lore-3.0"])))
    }

    func testReleaseWithAnUnreadableVersionNeverShows() {
        let broken = Self.release("lore-broken", "two")
        XCTAssertEqual(decide(WhatsNewState(lastSeenVersion: "1.0"), "9.0", [broken]),
                       .save(WhatsNewState(lastSeenVersion: "9.0")))
    }

    // Deferred, never dropped

    func testDueReleaseWaitsForACalmMomentWithoutSavingAnything() {
        let before = WhatsNewState(lastSeenVersion: "1.0")
        for gate in [Self.onboarding, Self.sheetUp, Self.background, Self.signedOut] {
            XCTAssertEqual(decide(before, "2.0", Self.catalog, gate), .nothing, "\(gate)")
        }
        // Still due once it's calm.
        guard case .show(let r, _) = decide(before, "2.0") else { return XCTFail() }
        XCTAssertEqual(r, Self.v2)
    }

    // Going back

    func testDowngradeShowsNothingAndNeverLowersTheVersion() {
        let state = WhatsNewState(lastSeenVersion: "3.0", seenReleaseIds: ["lore-3.0"])
        XCTAssertEqual(decide(state, "2.0"), .nothing)
        XCTAssertEqual(state.adding([], version: AppVersion(2, 0)).lastSeenVersion, "3.0")
    }

    func testSeenIdsStaySortedAndUnique() {
        let s = WhatsNewState(lastSeenVersion: "1.0", seenReleaseIds: ["b"]).adding(["a", "b", "a"], version: AppVersion(1))
        XCTAssertEqual(s.seenReleaseIds, ["a", "b"])
    }
}

// MARK: - Store and evaluator (what the app calls)

final class WhatsNewEvaluatorTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private let ann = "0DE00000-0000-4000-8000-0000000000A1"
    private let bo = "0de00000-0000-4000-8000-0000000000a2"

    override func setUp() {
        super.setUp()
        suite = "whats-new-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private var store: WhatsNewStore { WhatsNewStore(defaults: defaults) }
    private func app(_ version: String, _ releases: [WhatsNewRelease] = WhatsNewDecisionTests.catalog) -> WhatsNewEvaluator {
        WhatsNewEvaluator(store: store, currentVersion: version, releases: releases)
    }
    private let open = WhatsNewDecisionTests.open

    func testStoreRoundTripsAndKeysByLowercasedAccount() {
        let state = WhatsNewState(lastSeenVersion: "2.0", seenReleaseIds: ["lore-2.0"])
        store.save(state, userId: ann)
        XCTAssertEqual(store.state(userId: ann.lowercased()), state)
        XCTAssertEqual(WhatsNewStore.key(userId: ann), "lore.whatsNew.\(ann.lowercased())")
        XCTAssertNil(store.state(userId: bo))
    }

    func testCorruptSavedStateReadsAsNone() {
        defaults.set(Data("not json".utf8), forKey: WhatsNewStore.key(userId: ann))
        XCTAssertNil(store.state(userId: ann))
        defaults.set("a string", forKey: WhatsNewStore.key(userId: ann))
        XCTAssertNil(store.state(userId: ann))
    }

    func testFreshInstallThenUpdateThenDismissThenRelaunch() {
        // Day one on 1.0: nothing, baseline saved.
        XCTAssertNil(app("1.0").check(userId: ann, gate: open))
        XCTAssertEqual(store.state(userId: ann), WhatsNewState(lastSeenVersion: "1.0"))
        // A patch: nothing.
        XCTAssertNil(app("1.0.1").check(userId: ann, gate: open))
        XCTAssertEqual(store.state(userId: ann)?.lastSeenVersion, "1.0.1")
        // The big update: shows once.
        guard let shown = app("2.0").check(userId: ann, gate: open) else { return XCTFail("2.0 should show") }
        XCTAssertEqual(shown.release.id, "lore-2.0")
        XCTAssertEqual(shown.id, "lore-2.0")
        XCTAssertEqual(store.state(userId: ann)?.lastSeenVersion, "1.0.1", "nothing saved until it's closed")
        app("2.0").dismissed(shown, userId: ann)
        XCTAssertEqual(store.state(userId: ann), WhatsNewState(lastSeenVersion: "2.0", seenReleaseIds: ["lore-2.0"]))
        // Relaunch, foreground, a patch: never again.
        XCTAssertNil(app("2.0").check(userId: ann, gate: open))
        XCTAssertNil(app("2.0.1").check(userId: ann, gate: open))
        XCTAssertFalse(app("2.0.1").hasPending(userId: ann))
    }

    func testClosedBeforeDismissShowsAgainNextLaunch() {
        store.save(WhatsNewState(lastSeenVersion: "1.0"), userId: ann)
        XCTAssertNotNil(app("2.0").check(userId: ann, gate: open))
        // The app was killed with the sheet up: it wasn't closed, so it's still due.
        XCTAssertNotNil(app("2.0").check(userId: ann, gate: open))
    }

    func testMultiVersionJumpNeverStacks() {
        store.save(WhatsNewState(lastSeenVersion: "1.0"), userId: ann)
        guard let shown = app("3.0").check(userId: ann, gate: open) else { return XCTFail() }
        XCTAssertEqual(shown.release.id, "lore-3.0")
        app("3.0").dismissed(shown, userId: ann)
        XCTAssertNil(app("3.0").check(userId: ann, gate: open), "2.0's popup doesn't follow")
        XCTAssertEqual(store.state(userId: ann)?.seenReleaseIds, ["lore-2.0", "lore-3.0"])
    }

    func testSignedOutAndOnboardingWaitThenShow() {
        store.save(WhatsNewState(lastSeenVersion: "1.0"), userId: ann)
        XCTAssertNil(app("2.0").check(userId: nil, gate: WhatsNewDecisionTests.signedOut))
        XCTAssertNil(app("2.0").check(userId: ann, gate: WhatsNewDecisionTests.onboarding))
        XCTAssertNil(app("2.0").check(userId: ann, gate: WhatsNewDecisionTests.sheetUp))
        XCTAssertTrue(app("2.0").hasPending(userId: ann), "still due while it waits")
        XCTAssertEqual(store.state(userId: ann), WhatsNewState(lastSeenVersion: "1.0"), "waiting saves nothing")
        XCTAssertNotNil(app("2.0").check(userId: ann, gate: open))
    }

    func testEachAccountOnThePhoneIsTrackedSeparately() {
        // Ann used 1.0; Bo signs up on this phone after the 2.0 update.
        store.save(WhatsNewState(lastSeenVersion: "1.0"), userId: ann)
        XCTAssertNil(app("2.0").check(userId: bo, gate: open), "a new account never sees the version it started on")
        XCTAssertEqual(store.state(userId: bo), WhatsNewState(lastSeenVersion: "2.0", seenReleaseIds: ["lore-2.0"]))
        guard let shown = app("2.0").check(userId: ann, gate: open) else { return XCTFail("Ann had 1.0") }
        app("2.0").dismissed(shown, userId: ann)
        XCTAssertNil(app("2.0").check(userId: ann, gate: open))
    }

    func testDismissNeverLowersWhatIsSaved() {
        store.save(WhatsNewState(lastSeenVersion: "1.0"), userId: ann)
        guard let shown = app("2.0").check(userId: ann, gate: open) else { return XCTFail() }
        // Something newer was saved while the sheet was up.
        store.save(WhatsNewState(lastSeenVersion: "2.1", seenReleaseIds: ["other"]), userId: ann)
        app("2.0").dismissed(shown, userId: ann)
        XCTAssertEqual(store.state(userId: ann), WhatsNewState(lastSeenVersion: "2.1", seenReleaseIds: ["lore-2.0", "other"]))
    }

    func testDismissWithoutAnAccountSavesNothing() {
        store.save(WhatsNewState(lastSeenVersion: "1.0"), userId: ann)
        guard let shown = app("2.0").check(userId: ann, gate: open) else { return XCTFail() }
        app("2.0").dismissed(shown, userId: nil)
        app("2.0").dismissed(shown, userId: "")
        XCTAssertEqual(store.state(userId: ann), WhatsNewState(lastSeenVersion: "1.0"))
    }

    func testNoAccountOrEmptyIdDoesNothing() {
        XCTAssertNil(app("2.0").check(userId: nil, gate: open))
        XCTAssertNil(app("2.0").check(userId: "", gate: open))
        XCTAssertFalse(app("2.0").hasPending(userId: nil))
        XCTAssertTrue(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("lore.whatsNew") }.isEmpty)
    }

    func testHasPendingIsFalseForAFreshInstallAndSavesNothing() {
        XCTAssertFalse(app("2.0").hasPending(userId: ann))
        XCTAssertNil(store.state(userId: ann))
    }

    func testRecordVersionSavesABaselineButNeverConsumesADuePopup() {
        // A new account at launch, onboarding up: baseline saved.
        app("2.0").recordVersion(userId: bo)
        XCTAssertEqual(store.state(userId: bo), WhatsNewState(lastSeenVersion: "2.0", seenReleaseIds: ["lore-2.0"]))
        // An upgrader at launch: nothing saved, the popup stays due for the calm moment.
        store.save(WhatsNewState(lastSeenVersion: "1.0"), userId: ann)
        app("2.0").recordVersion(userId: ann)
        XCTAssertEqual(store.state(userId: ann), WhatsNewState(lastSeenVersion: "1.0"))
        XCTAssertTrue(app("2.0").hasPending(userId: ann))
        // A patch with nothing due: the version is recorded.
        app("1.0.1").recordVersion(userId: "0de00000-0000-4000-8000-0000000000a3")
        XCTAssertEqual(store.state(userId: "0de00000-0000-4000-8000-0000000000a3")?.lastSeenVersion, "1.0.1")
        app("2.0").recordVersion(userId: nil)
    }

    func testShippedCatalogAtLaunchShowsNothingToAnyone() {
        // The real catalog (empty for 1.0): a fresh install and an existing account both see nothing.
        let live = WhatsNewEvaluator(store: store, currentVersion: "1.0")
        XCTAssertNil(live.check(userId: ann, gate: open))
        XCTAssertNil(live.check(userId: ann, gate: open))
        XCTAssertFalse(live.hasPending(userId: ann))
    }
}

// MARK: - The catalog

final class WhatsNewCatalogTests: XCTestCase {
    private typealias T = WhatsNewDecisionTests

    func testShippedCatalogHasNoProblems() {
        XCTAssertEqual(WhatsNewCatalog.problems(in: WhatsNewCatalog.releases), [],
                       "Fix the entry in WhatsNewCatalog.releases (Packages/LoreCore/Sources/LoreCore/WhatsNew.swift)")
    }

    func testLaunchVersionHasNoPopup() {
        // 1.0 is the first App Store version: nothing to tell anyone about.
        let launch = AppVersion(1, 0)
        XCTAssertTrue(WhatsNewCatalog.releases.allSatisfy { ($0.appVersion ?? launch) > launch })
    }

    func testSampleIsValidAndNeverShips() {
        XCTAssertEqual(WhatsNewCatalog.problems(in: [WhatsNewCatalog.sample]).filter { !$0.contains("made-up test sample") }, [])
        XCTAssertFalse(WhatsNewCatalog.releases.contains { $0.id == WhatsNewCatalog.sample.id })
        XCTAssertEqual(WhatsNewCatalog.preview, WhatsNewCatalog.releases.last ?? WhatsNewCatalog.lore11Draft)
    }

    func testCatchesADuplicateId() {
        let p = WhatsNewCatalog.problems(in: [T.v2, T.release("lore-2.0", "3.0")])
        XCTAssertTrue(p.contains { $0.contains("used twice") }, "\(p)")
    }

    func testCatchesABadId() {
        for id in ["", "Lore 2.0", "LORE-2", "lore_2"] {
            let p = WhatsNewCatalog.problems(in: [T.release(id, "2.0")])
            XCTAssertTrue(p.contains { $0.contains("lowercase letters") }, "\(id): \(p)")
        }
    }

    func testCatchesTheSampleInTheCatalog() {
        let p = WhatsNewCatalog.problems(in: [WhatsNewCatalog.sample])
        XCTAssertTrue(p.contains { $0.contains("made-up test sample") }, "\(p)")
    }

    func testCatchesABadVersion() {
        let p = WhatsNewCatalog.problems(in: [T.release("lore-2", "2.0 beta")])
        XCTAssertTrue(p.contains { $0.contains("isn't a version") }, "\(p)")
    }

    func testCatchesOutOfOrderOrRepeatedVersions() {
        XCTAssertTrue(WhatsNewCatalog.problems(in: [T.v3, T.v2]).contains { $0.contains("must be newer") })
        XCTAssertTrue(WhatsNewCatalog.problems(in: [T.v2, T.release("lore-2.0-again", "2.0.0")])
            .contains { $0.contains("must be newer") })
        XCTAssertEqual(WhatsNewCatalog.problems(in: [T.v2, T.v3]), [])
    }

    func testCatchesTooFewOrTooManyHighlights() {
        func with(_ n: Int) -> WhatsNewRelease {
            WhatsNewRelease(id: "lore-2.0", version: "2.0", title: "What's new", subtitle: "Things.",
                            features: (0..<n).map(T.feature))
        }
        XCTAssertFalse(WhatsNewCatalog.problems(in: [with(2)]).isEmpty)
        XCTAssertEqual(WhatsNewCatalog.problems(in: [with(3)]), [])
        XCTAssertEqual(WhatsNewCatalog.problems(in: [with(5)]), [])
        XCTAssertTrue(WhatsNewCatalog.problems(in: [with(6)]).contains { $0.contains("6 highlights") })
    }

    func testAtLeastThreeHighlightsAreForEveryoneAndAtMostFiveInAll() {
        func with(everyone: Int, conditional: Int) -> WhatsNewRelease {
            let limited = (0..<conditional).map { n in
                WhatsNewFeature(symbol: "sparkles", headline: "Patch \(n)", detail: "One short sentence.",
                                onlyIfLastSeenBelow: "1.0.1")
            }
            return WhatsNewRelease(id: "lore-2.0", version: "2.0", title: "What's new", subtitle: "Things.",
                                   features: (0..<everyone).map(T.feature) + limited)
        }
        XCTAssertEqual(WhatsNewCatalog.problems(in: [with(everyone: 3, conditional: 2)]), [])
        for (everyone, conditional) in [(2, 1), (2, 3), (0, 3)] {
            let p = WhatsNewCatalog.problems(in: [with(everyone: everyone, conditional: conditional)])
            XCTAssertTrue(p.contains { $0.contains("only \(everyone) highlights are for everyone") },
                          "\(everyone) + \(conditional): \(p)")
        }
        XCTAssertTrue(WhatsNewCatalog.problems(in: [with(everyone: 3, conditional: 3)])
            .contains { $0.contains("6 highlights") }, "conditional ones count toward the five")
    }

    func testCatchesAConditionThatIsNotAVersion() {
        let odd = WhatsNewFeature(symbol: "sparkles", headline: "Patch", detail: "One short sentence.",
                                  onlyIfLastSeenBelow: "1.0.1 beta")
        let release = WhatsNewRelease(id: "lore-2.0", version: "2.0", title: "What's new", subtitle: "Things.",
                                      features: (0..<3).map(T.feature) + [odd])
        let p = WhatsNewCatalog.problems(in: [release])
        XCTAssertTrue(p.contains { $0.contains("highlight 4's condition") }, "\(p)")
        XCTAssertFalse(odd.isShown(lastSeen: AppVersion(1, 0)), "and it never shows")
    }

    func testCatchesLongEmptyOrBrokenCopy() {
        let long = String(repeating: "a", count: 200)
        let good = T.feature(1)
        let bad = WhatsNewRelease(id: "lore-2.0", version: "2.0", title: long, subtitle: " ", features: [
            good, good,
            WhatsNewFeature(symbol: "", headline: long, detail: "Line one\nline two"),
            WhatsNewFeature(symbol: "map pin", headline: "Ok", detail: ""),
        ])
        let p = WhatsNewCatalog.problems(in: [bad])
        for expected in ["the title is 200 characters", "the subtitle is empty", "highlight 3 needs an SF Symbol",
                         "highlight 3's headline is 200", "highlight 3's description has a line break",
                         "highlight 4 needs an SF Symbol", "highlight 4's description is empty"] {
            XCTAssertTrue(p.contains { $0.contains(expected) }, "missing \"\(expected)\" in \(p)")
        }
    }
}

// MARK: - 1.1

/// The 1.1 popup is a draft until the Version is bumped to 1.1. 1.0.1 has its own popup
/// (`WhatsNewLore101Tests`).
final class WhatsNewLore11Tests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private let existing = "0de00000-0000-4000-8000-0000000000b1"
    private let fresh = "0de00000-0000-4000-8000-0000000000b2"
    private let open = WhatsNewDecisionTests.open
    private static let lists = ["Your top 10, ranked", "Straight to the place"]
    private static let patch = ["Take a stop off", "Your bio, on your card"]

    /// The draft's words as they'd be registered: under the real id.
    private var registered: WhatsNewRelease {
        let d = WhatsNewCatalog.lore11Draft
        return WhatsNewRelease(id: "lore-1.1", version: d.version, title: d.title,
                               subtitle: d.subtitle, features: d.features)
    }

    override func setUp() {
        super.setUp()
        suite = "whats-new-11-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private var store: WhatsNewStore { WhatsNewStore(defaults: defaults) }

    /// `releases` nil: the shipped catalog, as the app builds its evaluator.
    private func app(_ version: String, _ releases: [WhatsNewRelease]? = nil) -> WhatsNewEvaluator {
        guard let releases else { return WhatsNewEvaluator(store: store, currentVersion: version) }
        return WhatsNewEvaluator(store: store, currentVersion: version, releases: releases)
    }

    private func assertNothing(_ version: String, _ releases: [WhatsNewRelease]?, _ userId: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(app(version, releases).hasPending(userId: userId), version, file: file, line: line)
        XCTAssertNil(app(version, releases).check(userId: userId, gate: open), version, file: file, line: line)
    }

    func testDraftNeverShips() {
        let draft = WhatsNewCatalog.lore11Draft
        XCTAssertFalse(WhatsNewCatalog.releases.contains { $0.id == draft.id })
        XCTAssertFalse(app("1.1").releases.contains { $0.id == draft.id }, "the app's rules never see it")
        XCTAssertTrue(WhatsNewCatalog.problems(in: [draft]).contains { $0.contains("unfinished 1.1 draft") },
                      "registering it as it stands fails the catalog test")
    }

    /// The one thing the catalog would say about it under its real id: it is a highlight short.
    private static func shortfall(_ id: String) -> String {
        "Release \"\(id)\": only 2 highlights are for everyone; at least 3 must be."
    }

    /// Wrong in two ways only: its id, and it still needs a third highlight for everyone.
    func testDraftCopyFitsTheSheet() {
        let other = WhatsNewCatalog.problems(in: [WhatsNewCatalog.lore11Draft])
            .filter { !$0.contains("unfinished 1.1 draft") }
        XCTAssertEqual(other, [Self.shortfall("lore-1.1-draft")])
        XCTAssertEqual(WhatsNewCatalog.lore11Draft.appVersion, AppVersion(1, 1))
        XCTAssertEqual(WhatsNewCatalog.lore11Draft.features.map(\.headline), Self.lists + Self.patch,
                       "four highlights, Lists first")
        XCTAssertEqual(WhatsNewCatalog.lore11Draft.features.map(\.onlyIfLastSeenBelow),
                       [nil, nil, "1.0.1", "1.0.1"])
        // No swiping and no count in them: a category can have fewer than ten places, or be the only one.
        XCTAssertEqual(WhatsNewCatalog.lore11Draft.features.prefix(2).map(\.detail),
                       ["Your top bars, restaurants and clubs on your Lists tab, with a map you can open up.",
                        "On your Lists tab, tap any spot in your top 10 to open it."])
    }

    func testNothingInTheCatalogIsDueBefore101() {
        // 1.0 is the first App Store version. 1.0.1 is the first with a popup.
        XCTAssertTrue(WhatsNewCatalog.releases.allSatisfy { ($0.appVersion ?? AppVersion(0)) >= AppVersion(1, 0, 1) })
    }

    func testNothingShowsOn10() {
        for releases in [nil, [registered]] as [[WhatsNewRelease]?] {
            defaults.removePersistentDomain(forName: suite)
            store.save(WhatsNewState(lastSeenVersion: "1.0"), userId: existing)
            assertNothing("1.0", releases, existing)
            defaults.removePersistentDomain(forName: suite)
            assertNothing("1.0", releases, fresh)
            assertNothing("1.0", releases, fresh)
        }
    }

    func testUpgradeFrom10Or101To11ShowsItOnce() {
        for path in [["1.0"], ["1.0.1"], ["1.0", "1.0.1"]] {
            defaults.removePersistentDomain(forName: suite)
            // The account's history, starting as a fresh install.
            for version in path { assertNothing(version, [registered], existing) }
            guard let shown = app("1.1", [registered]).check(userId: existing, gate: open) else {
                XCTFail("\(path) to 1.1 should show")
                continue
            }
            XCTAssertEqual(shown.release.id, "lore-1.1", "\(path)")
            app("1.1", [registered]).dismissed(shown, userId: existing)
            assertNothing("1.1", [registered], existing)
            assertNothing("1.1.1", [registered], existing)
        }
    }

    func testStraightFrom10To11SeesAllFour() {
        XCTAssertEqual(WhatsNewCatalog.problems(in: [registered]), [Self.shortfall("lore-1.1")])
        store.save(WhatsNewState(lastSeenVersion: "1.0"), userId: existing)
        // The launch records nothing while the popup is due, so it still knows they came from 1.0.
        app("1.1", [registered]).recordVersion(userId: existing)
        let shown = app("1.1", [registered]).check(userId: existing, gate: open)
        XCTAssertEqual(shown?.release.features.map(\.headline), Self.lists + Self.patch)
        XCTAssertEqual(shown?.release, registered)
    }

    func testFrom101To11SeesOnlyTheListsHighlights() {
        // Came through 1.0.1, or first installed it.
        for path in [["1.0", "1.0.1"], ["1.0.1"]] {
            defaults.removePersistentDomain(forName: suite)
            for version in path { app(version, [registered]).recordVersion(userId: existing) }
            let shown = app("1.1", [registered]).check(userId: existing, gate: open)
            XCTAssertEqual(shown?.release.features.map(\.headline), Self.lists, "\(path)")
            XCTAssertEqual(shown?.release.id, "lore-1.1", "\(path)")
            XCTAssertEqual(shown?.release.title, registered.title, "\(path)")
            XCTAssertEqual(shown?.release.subtitle, registered.subtitle, "\(path)")
        }
    }

    func testFreshInstallOn11SeesNothing() {
        assertNothing("1.1", [registered], fresh)
        assertNothing("1.1.1", [registered], fresh)
    }
}

// MARK: - 1.0.1

/// 1.0.1 is the first update after 1.0, and the first with a What's New popup. People who had 1.0
/// see it once. A fresh install of 1.0.1, or a new account, sees nothing.
final class WhatsNewLore101Tests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private let existing = "0de00000-0000-4000-8000-0000000000c1"
    private let fresh = "0de00000-0000-4000-8000-0000000000c2"
    private let open = WhatsNewDecisionTests.open
    private static let headlines = [
        "Your top 10, ranked", "Text a night's link", "Change a stop's place",
        "Delete a saved photo", "Take a stop off",
    ]

    override func setUp() {
        super.setUp()
        suite = "whats-new-101-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private var store: WhatsNewStore { WhatsNewStore(defaults: defaults) }

    /// The shipped catalog, as the app builds its evaluator.
    private func app(_ version: String) -> WhatsNewEvaluator {
        WhatsNewEvaluator(store: store, currentVersion: version)
    }

    private func assertNothing(_ version: String, _ userId: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(app(version).hasPending(userId: userId), version, file: file, line: line)
        XCTAssertNil(app(version).check(userId: userId, gate: open), version, file: file, line: line)
    }

    func testCatalogRegisters101() {
        XCTAssertEqual(WhatsNewCatalog.problems(in: WhatsNewCatalog.releases), [])
        let r = WhatsNewCatalog.releases.first { $0.id == "lore-1.0.1" }
        XCTAssertEqual(r?.appVersion, AppVersion(1, 0, 1))
        XCTAssertEqual(r?.features.map(\.headline), Self.headlines)
        XCTAssertTrue(r?.features.allSatisfy { $0.onlyIfLastSeenBelow == nil } ?? false,
                      "everyone coming from 1.0 sees all five")
    }

    func testUpgradeFrom10ShowsItOnce() {
        // 1.0 saved this account's version when it opened (1.0 shipped the What's New tracking).
        store.save(WhatsNewState(lastSeenVersion: "1.0"), userId: existing)
        app("1.0.1").recordVersion(userId: existing)
        XCTAssertTrue(app("1.0.1").hasPending(userId: existing))
        guard let shown = app("1.0.1").check(userId: existing, gate: open) else {
            return XCTFail("1.0 to 1.0.1 should show the popup")
        }
        XCTAssertEqual(shown.release.id, "lore-1.0.1")
        XCTAssertEqual(shown.release.features.map(\.headline), Self.headlines)
        XCTAssertEqual(shown.release.appVersion?.description, "1.0.1")
        app("1.0.1").dismissed(shown, userId: existing)
        assertNothing("1.0.1", existing)
        // Opening again doesn't show it again, and 1.0.2 shows its own.
        assertNothing("1.0.1", existing)
        XCTAssertEqual(app("1.0.2").check(userId: existing, gate: open)?.release.id, "lore-1.0.2")
    }

    func testUpgradeWaitsForACalmMomentAndStaysDue() {
        store.save(WhatsNewState(lastSeenVersion: "1.0"), userId: existing)
        let busy = WhatsNewGate(signedIn: true, onboardingDone: true, appActive: true, somethingPresented: true)
        XCTAssertNil(app("1.0.1").check(userId: existing, gate: busy))
        XCTAssertNotNil(app("1.0.1").check(userId: existing, gate: open), "still due at the next calm moment")
    }

    func testFreshInstallOn101SeesNothing() {
        app("1.0.1").recordVersion(userId: fresh)
        assertNothing("1.0.1", fresh)
        assertNothing("1.0.1", fresh)
        XCTAssertEqual(store.state(userId: fresh)?.seenReleaseIds, ["lore-1.0.1"])
    }

    func testAccountThatAlreadyOpened101SeesNothing() {
        // A tester who opened a 1.0.1 build before this popup was added.
        store.save(WhatsNewState(lastSeenVersion: "1.0.1"), userId: existing)
        assertNothing("1.0.1", existing)
    }
}

// MARK: - 1.0.2

/// 1.0.2 is a small update with a popup of its own, for the New Year's Eve pack.
final class WhatsNewLore102Tests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private let person = "0de00000-0000-4000-8000-0000000000d1"
    private let open = WhatsNewDecisionTests.open

    override func setUp() {
        super.setUp()
        suite = "whats-new-102-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    /// The shipped catalog, as the app builds its evaluator.
    private func app(_ version: String) -> WhatsNewEvaluator {
        WhatsNewEvaluator(store: WhatsNewStore(defaults: defaults), currentVersion: version)
    }

    func testCatalogRegisters102() {
        let r = WhatsNewCatalog.releases.first { $0.id == "lore-1.0.2" }
        XCTAssertEqual(r?.appVersion, AppVersion(1, 0, 2))
        XCTAssertEqual(r?.title, "A New Year's Eve pack")
        XCTAssertEqual(r?.features.map(\.detail), [
            "When everyone adds New Year's Eve, your group gets a pack to open together.",
            "Friends' photos show on nights you share.",
            "The feed stays put when you come back to it.",
        ])
        XCTAssertTrue(r?.features.allSatisfy { $0.onlyIfLastSeenBelow == nil } ?? false)
        XCTAssertEqual(WhatsNewCatalog.preview.id, "lore-1.0.2")
    }

    /// Coming from 1.0 too: only this one, never 1.0.1's after it.
    func testUpgradeShowsItOnce() {
        for from in ["1.0", "1.0.1"] {
            defaults.removePersistentDomain(forName: suite)
            WhatsNewStore(defaults: defaults).save(WhatsNewState(lastSeenVersion: from), userId: person)
            app("1.0.2").recordVersion(userId: person)
            guard let shown = app("1.0.2").check(userId: person, gate: open) else {
                XCTFail("\(from) to 1.0.2 should show the popup")
                continue
            }
            XCTAssertEqual(shown.release.id, "lore-1.0.2", from)
            app("1.0.2").dismissed(shown, userId: person)
            XCTAssertFalse(app("1.0.2").hasPending(userId: person), from)
            XCTAssertNil(app("1.0.2").check(userId: person, gate: open), from)
        }
    }

    func testFreshInstallOn102SeesNothing() {
        app("1.0.2").recordVersion(userId: person)
        XCTAssertNil(app("1.0.2").check(userId: person, gate: open))
    }
}
