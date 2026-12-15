import XCTest
import LoreCore
@testable import LoreApp

/// The shared night page and the group verdict in the app: the contributions model (with made-up
/// server calls, offline), how the page behaves before the migration is applied, the nudge's push
/// routing and mute actions, the reveal's once-per-night store, and the screenshot nights matching
/// the mockups. No network, no Supabase.
@MainActor
final class SharedNightPageTests: XCTestCase {
    private struct Boom: Error {}

    /// Calls that record what they were asked and answer as told.
    private final class Fake {
        var loaded: NightContributions? = NightContributions(nightId: "n1", ownerId: "o", role: .tagged)
        var loadError: Error? = nil
        var loads: [String] = []
        var photos = 0
        var photoError: Error? = nil
        var lines: [String] = []
        var stops: [(String, String?, Int?)] = []
        var removed: [(NightContributionKind, String, String?)] = []
        var removeAnswer = true
        var nudges = 0
        var nudgeAnswer = 2
        var mutes: [(String?, Bool)] = []

        var calls: NightContributionsModel.Calls {
            NightContributionsModel.Calls(
                load: { id in
                    self.loads.append(id)
                    if let e = self.loadError { throw e }
                    return self.loaded
                },
                resolve: { urls in Dictionary(uniqueKeysWithValues: urls.map { ($0, $0 + "?signed") }) },
                addPhoto: { _, _ in
                    self.photos += 1
                    if let e = self.photoError { throw e }
                },
                setLine: { _, body in self.lines.append(body) },
                addStop: { _, name, area, time in self.stops.append((name, area, time)) },
                remove: { kind, id, url in
                    self.removed.append((kind, id, url))
                    return self.removeAnswer
                },
                nudge: { _ in
                    self.nudges += 1
                    return self.nudgeAnswer
                },
                mute: { night, muted in self.mutes.append((night, muted)) })
        }
    }

    func testTheFlagIsOnInDebugBuilds() {
        XCTAssertTrue(SharedNightFlags.enabled, "DEBUG (tests, screenshots) runs with it on; release has it off")
    }

    // MARK: Before the migration

    func testAMissingFunctionShowsNothing() async {
        let fake = Fake()
        fake.loadError = SupabaseAPI.Err.http(status: 404, code: "PGRST202", message: "Could not find the function")
        let model = NightContributionsModel(calls: fake.calls)
        await model.load(nightId: "n1")
        XCTAssertNil(model.contributions)
        XCTAssertEqual(model.state, .unavailable)
        XCTAssertFalse(showsAddYours(model.contributions), "no Add yours before Ben applies the migration")
    }

    func testAnyOtherFailureShowsNothingToo() async {
        let fake = Fake()
        fake.loadError = URLError(.notConnectedToInternet)
        let model = NightContributionsModel(calls: fake.calls)
        await model.load(nightId: "n1")
        XCTAssertNil(model.contributions)
        XCTAssertEqual(model.state, .unavailable)
    }

    func testNoNightNoCall() async {
        let fake = Fake()
        let model = NightContributionsModel(calls: fake.calls)
        await model.load(nightId: nil)
        XCTAssertTrue(fake.loads.isEmpty, "a night nobody else was on never asks the server")
        XCTAssertEqual(model.state, .idle)
    }

    func testTheServerAnswersNullForSomeoneWhoCantSeeIt() throws {
        XCTAssertNil(try SupabaseAPI.nightContributions(from: Data("null".utf8)))
        XCTAssertNil(try SupabaseAPI.nightContributions(from: Data(" \n".utf8)))
        let c = try SupabaseAPI.nightContributions(
            from: Data(#"{"night_id":"n","owner_id":"o","role":"owner","photos":[],"nudgeable":1}"#.utf8))
        XCTAssertEqual(c?.role, .owner)
        XCTAssertEqual(c?.nudgeable, 1)
    }

    // MARK: Loading and adding

    func testLoadsAndShowsSignedPhotoURLs() async throws {
        let fake = Fake()
        fake.loaded = NightContributions(nightId: "n1", ownerId: "o", role: .owner,
                                         photos: [NightContribPhoto(id: "p", url: "https://x/1.jpg", userId: "s", name: "Sam")])
        let model = NightContributionsModel(calls: fake.calls)
        await model.load(nightId: "n1")
        XCTAssertEqual(model.state, .loaded)
        let photo = try XCTUnwrap(model.contributions?.photos.first)
        XCTAssertEqual(model.url(for: photo), "https://x/1.jpg?signed")
    }

    func testAddingPhotosUploadsEachThenReloads() async {
        let fake = Fake()
        let model = NightContributionsModel(calls: fake.calls)
        await model.load(nightId: "n1")
        await model.addPhotos([Data([1]), Data([2])])
        XCTAssertEqual(fake.photos, 2)
        XCTAssertEqual(fake.loads.count, 2, "reloaded after adding")
        XCTAssertNil(model.message)
        XCTAssertFalse(model.busy)
    }

    func testAPhotoThatFailsSaysSo() async {
        let fake = Fake()
        fake.photoError = SupabaseAPI.Err.http(status: 400, code: "54000", message: "photo_limit")
        let model = NightContributionsModel(calls: fake.calls)
        await model.load(nightId: "n1")
        await model.addPhotos([Data([1])])
        XCTAssertEqual(model.message, contributionErrorMessage("photo_limit"))
    }

    func testOnlyAsManyPhotosAsYouCanStillAdd() async {
        let fake = Fake()
        let mine = (0..<(nightContributionPhotoMax - 1)).map {
            NightContribPhoto(id: "p\($0)", url: "u\($0)", userId: "me", name: "Me", mine: true)
        }
        fake.loaded = NightContributions(nightId: "n1", ownerId: "o", role: .tagged, photos: mine)
        let model = NightContributionsModel(calls: fake.calls)
        await model.load(nightId: "n1")
        await model.addPhotos([Data([1]), Data([2]), Data([3])])
        XCTAssertEqual(fake.photos, 1, "one left of \(nightContributionPhotoMax)")
        XCTAssertEqual(model.message, contributionErrorMessage("photo_limit"))
    }

    func testYourLineIsSavedOnOneLineAndEmptyRemovesIt() async {
        let fake = Fake()
        let model = NightContributionsModel(calls: fake.calls)
        await model.load(nightId: "n1")
        let saved = await model.saveLine("  the cab driver\nwho sang ABBA ")
        XCTAssertTrue(saved)
        await model.saveLine("   ")
        XCTAssertEqual(fake.lines, ["the cab driver who sang ABBA", ""])
    }

    func testAStopNeedsAName() async {
        let fake = Fake()
        let model = NightContributionsModel(calls: fake.calls)
        await model.load(nightId: "n1")
        let empty = await model.addStop(name: "  ", area: "", timeMinutes: nil)
        XCTAssertFalse(empty)
        XCTAssertTrue(fake.stops.isEmpty)
        let added = await model.addStop(name: " Joe's Pizza ", area: " ", timeMinutes: 150)
        XCTAssertTrue(added)
        XCTAssertEqual(fake.stops.first?.0, "Joe's Pizza")
        XCTAssertNil(fake.stops.first?.1, "an empty neighborhood is sent as none")
        XCTAssertEqual(fake.stops.first?.2, 150)
    }

    func testRemovingPassesWhatAndSaysWhenItWasAlreadyGone() async {
        let fake = Fake()
        let model = NightContributionsModel(calls: fake.calls)
        await model.load(nightId: "n1")
        await model.remove(.photo, id: "p1", photoURL: "https://x/p.jpg")
        XCTAssertEqual(fake.removed.first?.0, .photo)
        XCTAssertEqual(fake.removed.first?.1, "p1")
        XCTAssertEqual(fake.removed.first?.2, "https://x/p.jpg")
        XCTAssertNil(model.message)
        fake.removeAnswer = false
        await model.remove(.line, id: "l1")
        XCTAssertEqual(model.message, "That was already removed.")
    }

    // MARK: The nudge

    func testOneNudgeFromThePage() async {
        let fake = Fake()
        let model = NightContributionsModel(calls: fake.calls)
        await model.load(nightId: "n1")
        let reached = await model.sendNudge()
        XCTAssertEqual(reached, 2)
        XCTAssertTrue(model.nudgeSent)
        let again = await model.sendNudge()
        XCTAssertNil(again)
        XCTAssertEqual(fake.nudges, 1, "never a second one")
    }

    func testANudgeThatReachesNobodySaysWhy() async {
        let fake = Fake()
        fake.nudgeAnswer = 0
        let model = NightContributionsModel(calls: fake.calls)
        await model.load(nightId: "n1")
        await model.sendNudge()
        XCTAssertEqual(model.message, "They've all had a nudge for this night already.")
    }

    func testMuting() async {
        let fake = Fake()
        let model = NightContributionsModel(calls: fake.calls)
        await model.load(nightId: "n1")
        await model.muteNudges(allNights: false)
        await model.muteNudges(allNights: true)
        XCTAssertEqual(fake.mutes.map { $0.0 }, ["n1", nil])
        XCTAssertTrue(fake.mutes.allSatisfy { $0.1 })
        XCTAssertEqual(model.message, "Nudges are muted for every night.")
    }

    func testTheNudgePushRoutesToTheFeedAndItsActionsMute() {
        let night = "0DE00000-0000-4000-8000-00000000E0A1"
        XCTAssertEqual(PushRoute(userInfo: ["type": "verdict_nudge", "night_id": night]),
                       PushRoute.feedNight(nightId: night.lowercased()))
        XCTAssertEqual(PushRoute(userInfo: ["type": "night_digest", "night_id": night]),
                       PushRoute.feedNight(nightId: night.lowercased()))
        XCTAssertEqual(NudgeMute(action: NudgeMute.muteNightAction, userInfo: ["night_id": night]),
                       NudgeMute.night(night.lowercased()))
        XCTAssertEqual(NudgeMute(action: NudgeMute.muteAllAction, userInfo: [:]), NudgeMute.all)
        XCTAssertNil(NudgeMute(action: NudgeMute.muteNightAction, userInfo: ["night_id": "nope"]))
        XCTAssertNil(NudgeMute(action: "com.apple.UNNotificationDefaultActionIdentifier", userInfo: ["night_id": night]))
        XCTAssertNil(NudgeMute.all.nightId)
        let category = NudgeMute.notificationCategory
        XCTAssertEqual(category.identifier, "VERDICT_NUDGE", "push-notify's lib.ts sends this category")
        XCTAssertEqual(category.actions.map(\.title), ["Mute nudges for this night", "Mute all nudges"])
    }

    // MARK: The reveal

    func testTheRevealOpensOnItsOwnOncePerNightAndAccount() throws {
        let suite = "SharedNightPageTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = VerdictSeenStore(defaults: defaults)
        XCTAssertFalse(store.hasSeen(userId: "U", nightId: "N"))
        store.markSeen(userId: "U", nightId: "N")
        XCTAssertTrue(store.hasSeen(userId: "u", nightId: "n"))
        XCTAssertFalse(store.hasSeen(userId: "other", nightId: "n"))
    }

    func testTheConsensusReadsAsASentence() {
        XCTAssertEqual(verdictSentence("Top 3 for all four of you"), "Top 3 for all four of you.")
        XCTAssertEqual(verdictSentence("Your #1. Sam's #2."), "Your #1. Sam's #2.")
    }

    func testTheShareCardDrawsAt1080By1920() throws {
        let verdict = try XCTUnwrap(groupVerdict([CompareSide(name: "You", position: 1, bucket: .loved, isMe: true),
                                                  CompareSide(name: "Sam", position: 2, bucket: .loved, isMe: false)]))
        let card = VerdictShareCardView(eyebrow: "HALLOWEEN · SAT, OCT 31", verdict: verdict, topLine: nil, route: [])
        let image = try XCTUnwrap(card.rendered())
        XCTAssertEqual(image.size.width * image.scale, 1080, accuracy: 1)
        XCTAssertEqual(image.size.height * image.scale, 1920, accuracy: 1)
    }

    // MARK: The screenshot nights match the mockups

    #if DEBUG
    func testScreenshotNights() throws {
        let shared = NightPageShots.screen("night-page-shared").fixture
        let contributions = try XCTUnwrap(shared.contributions)
        XCTAssertEqual(contributions.role, .owner)
        XCTAssertTrue(contributionGridShowsLabels(contributions.photos), "four people added photos")
        let db = NightPageShots.database
        let own = (db.evenings[NightPageShots.halloweenId]?.stopIds ?? []).compactMap { db.items[$0]?.timeMinutes }
        let route = sharedRoute(ownTimes: own, added: contributions.stops)
        XCTAssertEqual(route.count, 5)
        XCTAssertEqual(route[3], .added(contributions.stops[0]), "Ben's 1:15 AM stop sits between Insa and Joe's")

        let tagged = try XCTUnwrap(NightPageShots.screen("night-page-add-yours").fixture.contributions)
        XCTAssertTrue(showsAddYours(tagged))
        XCTAssertEqual(addYoursLine(tagged, ownerName: "Sam Okafor"), "Sam started it. What do you remember?")

        let waiting = try XCTUnwrap(groupVerdict(NightPageShots.screen("night-page-waiting").fixture.sides))
        XCTAssertEqual(verdictWaitingLine(waiting), "Waiting on Sam, Ben and Maya")
        XCTAssertTrue(verdictShowsNudge(waiting, nudgeable: 3, sent: false))

        let nudge = try XCTUnwrap(groupVerdict(NightPageShots.screen("night-page-nudge").fixture.sides))
        XCTAssertEqual(nudge.consensus(), "Top 3 for you and Ben")
        XCTAssertEqual(verdictNudgeTitle(nudge.waitingOn), "Nudge Sam and Maya?")
        XCTAssertEqual(NightPageShots.screen("night-page-nudge").fixture.opens, .nudge)

        let reveal = try XCTUnwrap(groupVerdict(NightPageShots.screen("night-page-verdict").fixture.sides))
        XCTAssertEqual(reveal.consensus(), "Top 3 for all four of you")
        let edge = try XCTUnwrap(groupVerdict(NightPageShots.screen("night-page-verdict-edge").fixture.sides))
        XCTAssertEqual(edge.people.map { $0.rank.label }, ["#1", "#2", "Ranked", nil])
        XCTAssertEqual(edge.consensus(), "Your #1. Sam's #2.")

        XCTAssertEqual(Set(NightPageShots.screens).count, NightPageShots.screens.count, "no screen listed twice")
    }
    #endif
}
