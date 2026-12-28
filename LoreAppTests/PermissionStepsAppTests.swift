import XCTest
import CoreLocation
import UserNotifications
import LoreCore
@testable import LoreApp

/// First run's steps 4 to 6 in the app: the real SHA-256 test vectors, the people step on fake
/// contacts and a fake server (only hashes are sent), Follow all, the five-pick limit, step 5's
/// While Using only, no location ask at a first run's sign-up, and Not now on
/// notifications. All offline.
@MainActor
final class PermissionStepsAppTests: XCTestCase {

    // MARK: Hashing: test vectors

    func testPhoneHashVectors() {
        XCTAssertEqual(PhoneHash.sha256Hex("+15552010001"),
                       "74be353cde383ad65d836254153b9d25613fb7fbf989d172a643ce170e44791d")
        XCTAssertEqual(PhoneHash.sha256Hex("+442079460958"),
                       "f0bf0228144d9fe2bdf1da2d8ca698f17bf1410ee688b075c27062e47b6f0b6d")
    }

    func testEverySpellingOfANumberSendsTheSameHash() {
        let spellings = ["(555) 201-0001", "555.201.0001", "1 555 201 0001", "+1 (555) 201-0001"]
        let req = ContactHashRequest(contacts: spellings.enumerated().map { (id: "c\($0.offset)", phones: [$0.element]) },
                                     hash: PhoneHash.sha256Hex)
        XCTAssertEqual(req.hashes, ["74be353cde383ad65d836254153b9d25613fb7fbf989d172a643ce170e44791d"])
        XCTAssertEqual(req.contactIdsByHash[req.hashes[0]], ["c0", "c1", "c2", "c3"])
    }

    // MARK: The people step on fakes

    private let sam = "0de00000-0000-4000-8000-0000000000a1"
    private let ava = "0de00000-0000-4000-8000-0000000000a2"

    private final class Recorder {
        var sent: [[String]] = []
        var followed: [String] = []
        var unfollowed: [String] = []
        var cancelled: [String] = []
    }

    private func services(_ rec: Recorder, status: ContactPermission = .granted,
                          following: Set<String> = []) -> PermissionStepsServices {
        var s = PermissionStepsServices()
        let sam = self.sam, ava = self.ava
        s.contactsStatus = { status }
        s.requestContacts = { true }
        s.fetchContacts = {
            [DeviceContact(id: "card-sam", name: "Sam Park", phone: "(555) 201-0001", allPhones: ["(555) 201-0001"]),
             DeviceContact(id: "card-ava", name: "Ava Brooks", phone: "+44 20 7946 0958", allPhones: ["+44 20 7946 0958"]),
             DeviceContact(id: "card-dana", name: "Dana Cole", phone: "555-201-0009", allPhones: ["555-201-0009"])]
        }
        s.matchHashes = { batches in
            rec.sent += batches
            return [
                SBProfile(id: sam, username: "sam.k", phone: nil, displayName: "Sam", bio: nil, avatarUrl: nil,
                          tasteTags: nil, inviteCode: nil,
                          matchedHash: "74be353cde383ad65d836254153b9d25613fb7fbf989d172a643ce170e44791d"),
                SBProfile(id: ava, username: "ava", phone: nil, displayName: "Ava", bio: nil, avatarUrl: nil,
                          tasteTags: nil, inviteCode: nil,
                          matchedHash: "f0bf0228144d9fe2bdf1da2d8ca698f17bf1410ee688b075c27062e47b6f0b6d"),
            ]
        }
        s.followingAmong = { _ in following }
        s.follow = { id in rec.followed.append(id); return .following }
        s.unfollow = { id in rec.unfollowed.append(id); return true }
        s.cancelRequest = { id in rec.cancelled.append(id); return true }
        return s
    }

    private let fresh = PermissionStepsFlow(contacts: .notAsked, location: .notAsked, notifications: .notAsked)

    func testFindMyPeopleSendsOnlyHashesAndShowsWhoIsOnLore() async {
        let rec = Recorder()
        let model = PermissionStepsModel(flow: fresh, services: services(rec))
        model.userId = { nil }
        await model.findMyPeople()

        XCTAssertEqual(model.screen, .peopleFound)
        let sent = rec.sent.flatMap { $0 }
        XCTAssertEqual(sent.count, 3, "one hash per number")
        for h in sent {
            XCTAssertNotNil(h.range(of: "^[0-9a-f]{64}$", options: .regularExpression), "only hashes leave the phone: \(h)")
        }
        // Names come from the contact card on the phone, not from the server.
        XCTAssertEqual(model.foundPeople.map(\.name), ["Sam Park", "Ava Brooks"])
        XCTAssertEqual(model.foundPeople.map(\.detail), ["@sam.k", "@ava"])
    }

    func testFollowAllFollowsEveryoneNotFollowedYet() async {
        let rec = Recorder()
        let model = PermissionStepsModel(flow: fresh, services: services(rec, following: [sam]))
        model.userId = { nil }
        await model.findMyPeople()
        XCTAssertTrue(model.found.isFollowed(sam))
        XCTAssertFalse(model.found.allFollowed)

        await model.followAll(reduceMotion: true)
        XCTAssertTrue(model.found.allFollowed)
        XCTAssertEqual(rec.followed, [ava], "Sam was already followed")
        XCTAssertEqual(Set(model.landed), [sam, ava])
        XCTAssertGreaterThan(model.backdrop.pulses, 0)

        // A second tap follows nobody twice.
        await model.followAll(reduceMotion: true)
        XCTAssertEqual(rec.followed, [ava])
    }

    /// Undone while Follow all is still sending: they aren't followed after all.
    func testSomeoneUndoneDuringFollowAllStaysUnfollowed() async {
        let rec = Recorder()
        var fakes = services(rec)
        var undo: (() async -> Void)?
        let sam = self.sam
        fakes.follow = { id in
            rec.followed.append(id)
            if id == sam { await undo?() }
            return .following
        }
        let model = PermissionStepsModel(flow: fresh, services: fakes)
        model.userId = { nil }
        await model.findMyPeople()
        let people = model.foundPeople
        // While Sam's follow is out, both Sam and Ava are tapped back to Follow.
        undo = { for p in people { await model.toggleFollow(p) } }
        await model.followAll(reduceMotion: true)
        XCTAssertFalse(model.found.isFollowed(sam))
        XCTAssertFalse(model.found.isFollowed(ava))
        XCTAssertEqual(rec.followed, [sam], "Ava's follow never went out")
        XCTAssertEqual(rec.unfollowed.last, sam, "Sam's follow is taken back once it lands")
    }

    /// Couldn't ask is said, not shown as nobody: the step stays where the button tries again.
    func testAFailedContactCheckSaysSo() async {
        var fakes = services(Recorder())
        let answer = fakes.matchHashes
        var offline = true
        fakes.matchHashes = { batches in
            if offline { throw URLError(.notConnectedToInternet) }
            return try await answer(batches)
        }
        let model = PermissionStepsModel(flow: fresh, services: fakes)
        model.userId = { nil }
        await model.findMyPeople()
        XCTAssertEqual(model.toast, "Couldn't check your contacts. Try again.")
        XCTAssertTrue(model.foundPeople.isEmpty)
        XCTAssertEqual(model.screen, .peoplePrime, "no results screen that says nobody is on Lore")

        offline = false
        await model.findMyPeople()
        XCTAssertEqual(model.screen, .peopleFound)
        XCTAssertEqual(model.foundPeople.count, 2)
    }

    /// Audit #33: an unfollow that didn't reach the server shows Following again.
    func testAnUnfollowThatFailsShowsFollowingAgain() async throws {
        var fakes = services(Recorder(), following: [sam])
        fakes.unfollow = { _ in false }
        let model = PermissionStepsModel(flow: fresh, services: fakes)
        model.userId = { nil }
        await model.findMyPeople()
        let person = try XCTUnwrap(model.foundPeople.first { $0.userId == sam })
        await model.toggleFollow(person)
        XCTAssertTrue(model.found.isFollowed(person.key))
        XCTAssertEqual(model.toast, "Couldn't undo that. Try again.")
    }

    /// Audit #33: undoing a request to a private account takes the request back.
    func testUndoingARequestCancelsIt() async throws {
        let rec = Recorder()
        var fakes = services(rec)
        fakes.follow = { _ in .requested }
        let model = PermissionStepsModel(flow: fresh, services: fakes)
        model.userId = { nil }
        await model.findMyPeople()
        let person = try XCTUnwrap(model.foundPeople.first { $0.userId == ava })
        await model.toggleFollow(person)
        XCTAssertTrue(model.requested.contains(person.key))
        await model.toggleFollow(person)
        XCTAssertEqual(rec.cancelled, [ava])
        XCTAssertEqual(rec.unfollowed, [])
        XCTAssertFalse(model.requested.contains(person.key))
        XCTAssertFalse(model.found.isFollowed(person.key))
    }

    /// On a slow connection the button sat there grey with nothing said.
    func testTheButtonSaysItIsCheckingYourContacts() async {
        var during = ""
        var fakes = services(Recorder())
        let match = fakes.matchHashes
        weak var seen: PermissionStepsModel?
        fakes.matchHashes = { batches in
            during = await MainActor.run { seen?.peopleAction ?? "" }
            return try await match(batches)
        }
        let model = PermissionStepsModel(flow: fresh, services: fakes)
        seen = model
        XCTAssertEqual(model.peopleAction, "Continue")
        await model.findMyPeople()
        XCTAssertEqual(during, "Checking your contacts…")
        XCTAssertEqual(model.peopleAction, "Continue")
    }

    /// Regression: on New Year's Day the last button said "Open my profile" and opened a new night.
    func testTheLastButtonOnlyNamesTheProfileWhenItGoesThere() {
        let model = PermissionStepsModel(flow: fresh, services: services(Recorder()))
        XCTAssertEqual(model.lastAction, "Open my profile")
        model.endsOnProfile = false
        XCTAssertEqual(model.lastAction, "Next")
    }

    func testDontAllowGoesToNoRush() async {
        let model = PermissionStepsModel(flow: fresh, services: services(Recorder(), status: .denied))
        await model.findMyPeople()
        XCTAssertEqual(model.screen, .peopleLater)
        model.send(.next)
        XCTAssertEqual(model.screen, .placesPrime)
    }

    /// "I changed my mind" opens Settings; what was turned on there moves the step on.
    func testChangingYourMindInSettings() async {
        var allowed = false
        var s = services(Recorder())
        s.locationStatus = { allowed ? .allowed : .denied }
        let model = PermissionStepsModel(flow: fresh, services: s)
        model.send(.contactsAnswered(.denied, onLore: 0, contacts: 0)); model.send(.next)
        model.turnOnLocation(asked: false)
        XCTAssertEqual(model.screen, .placesLater)

        var opened = 0
        model.changeMind { opened += 1 }
        await model.returnedFromSettings(notificationsAllowed: false)
        XCTAssertEqual(opened, 1)
        XCTAssertEqual(model.screen, .placesLater, "nothing was turned on")

        allowed = true
        await model.returnedFromSettings(notificationsAllowed: false)
        XCTAssertEqual(model.screen, .placesLater, "only after the button")
        model.changeMind {}
        await model.returnedFromSettings(notificationsAllowed: false)
        XCTAssertEqual(model.screen, .notifyPrime)
    }

    func testLimitedAccessShowsResultsWithAddMore() async {
        let model = PermissionStepsModel(flow: fresh, services: services(Recorder(), status: .limited))
        model.userId = { nil }
        await model.findMyPeople()
        XCTAssertEqual(model.screen, .peopleFound)
        XCTAssertTrue(model.limited)
    }

    func testGoToPickStopsAtFiveAndSkipMovesOn() async {
        let model = PermissionStepsModel(flow: fresh, services: services(Recorder()))
        model.userId = { nil }
        await model.findMyPeople()
        model.send(.next)
        XCTAssertEqual(model.screen, .peopleGoTo)
        let people = (0..<6).map { PermPerson(key: "k\($0)", name: "Person \($0)", detail: "", userId: nil) }
        for p in people { model.togglePick(p) }
        XCTAssertEqual(model.pick.picked, ["k0", "k1", "k2", "k3", "k4"])
        XCTAssertEqual(model.toast, PermissionStepsCopy.goToFull)
        model.skipGoTo()
        XCTAssertEqual(model.screen, .placesPrime)
    }

    /// The pick used to open on the first people in the address book. Now only people already on Lore
    /// show without a search.
    func testContactsShowOnlyWhenSearchedFor() async {
        let model = PermissionStepsModel(flow: fresh, services: services(Recorder()))
        model.userId = { nil }
        await model.findMyPeople()
        model.send(.next)
        XCTAssertEqual(model.goToOnLore.map(\.name), ["Sam Park", "Ava Brooks"], "Dana isn't on Lore: never offered")
        XCTAssertEqual(model.goToMatches, [])
        model.goToQuery = "d"
        XCTAssertEqual(model.goToMatches, [])
        model.goToQuery = "co"
        XCTAssertEqual(model.goToMatches.map(\.name), ["Dana Cole"])
    }

    func testPickingFromTheSearchClearsItForTheNextName() async throws {
        let model = PermissionStepsModel(flow: fresh, services: services(Recorder()))
        model.userId = { nil }
        await model.findMyPeople()
        model.send(.next)
        model.goToQuery = "dana"
        model.pickFromSearch(try XCTUnwrap(model.goToMatches.first))
        XCTAssertEqual(model.goToQuery, "")
        XCTAssertEqual(model.pickedPeople.map(\.name), ["Dana Cole"])
        // Return picks the only match.
        model.goToQuery = "sam"
        model.submitGoToSearch()
        XCTAssertEqual(model.pickedPeople.map(\.name), ["Dana Cole", "Sam Park"])
        XCTAssertEqual(model.goToOnLore.map(\.name), ["Ava Brooks"], "picked: with the picks instead")
        // A tap on a picked face takes them off.
        model.togglePick(model.pickedPeople[0])
        XCTAssertEqual(model.pickedPeople.map(\.name), ["Sam Park"])
    }

    /// Done keeps them on the phone for last weekend's night, with no number, and sends nothing.
    func testDoneKeepsThemForTheNightAndSendsNothing() async throws {
        let suite = "weekend-picks-steps"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rec = Recorder()
        let model = PermissionStepsModel(flow: fresh, services: services(rec))
        model.userId = { "u1" }
        model.weekendPicks = WeekendPicksStore(defaults: defaults)
        await model.findMyPeople()
        let sentToMatch = rec.sent
        model.send(.next)
        await model.finishGoTo(reduceMotion: true)
        XCTAssertEqual(model.screen, .peopleGoTo, "nobody picked yet")
        XCTAssertEqual(model.toast, PermissionStepsCopy.goToNobodyYet)
        model.goToQuery = "dana"
        model.pickFromSearch(try XCTUnwrap(model.goToMatches.first))
        model.togglePick(try XCTUnwrap(model.goToOnLore.first))
        await model.finishGoTo(reduceMotion: true)
        XCTAssertEqual(model.screen, .placesPrime)
        let kept = try XCTUnwrap(WeekendPicksStore(defaults: defaults).load(userId: "u1"))
        XCTAssertEqual(kept.people, [
            WeekendPicks.Person(name: "Dana Cole", contactId: "card-dana"),
            WeekendPicks.Person(name: "Sam Park", userId: sam, username: "sam.k", displayName: "Sam"),
        ])
        XCTAssertEqual(rec.sent, sentToMatch, "nothing more goes out")
        XCTAssertEqual(rec.followed, [])
    }

    /// Regression (#412 review): Done, Back, then Skip left the first picks on the phone, and they were
    /// still put on last weekend's night.
    func testSkipAfterDoneLetsThePicksGo() async throws {
        let suite = "weekend-picks-skip"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = PermissionStepsModel(flow: fresh, services: services(Recorder()))
        model.userId = { "u1" }
        model.weekendPicks = WeekendPicksStore(defaults: defaults)
        await model.findMyPeople()
        model.send(.next)
        model.togglePick(try XCTUnwrap(model.goToOnLore.first))
        await model.finishGoTo(reduceMotion: true)
        XCTAssertNotNil(WeekendPicksStore(defaults: defaults).load(userId: "u1"))
        XCTAssertTrue(model.back())
        XCTAssertEqual(model.screen, .peopleGoTo)
        model.skipGoTo()
        XCTAssertEqual(model.screen, .placesPrime)
        XCTAssertNil(WeekendPicksStore(defaults: defaults).load(userId: "u1"))
    }

    func testThePickOpensReadyToTypeOnlyWithNoFacesToTap() {
        XCTAssertTrue(PermissionStepsView.opensTyping(onLore: 0, picked: 0, voiceOver: false))
        XCTAssertFalse(PermissionStepsView.opensTyping(onLore: 1, picked: 0, voiceOver: false))
        XCTAssertFalse(PermissionStepsView.opensTyping(onLore: 0, picked: 2, voiceOver: false), "back on it, with people picked")
        XCTAssertFalse(PermissionStepsView.opensTyping(onLore: 0, picked: 0, voiceOver: true))
    }

    func testTheKeyboardsTopEdge() {
        XCTAssertEqual(PermissionStepsView.keyboardTop(endFrame: CGRect(x: 0, y: 516, width: 393, height: 336), screenHeight: 852), 516)
        XCTAssertNil(PermissionStepsView.keyboardTop(endFrame: CGRect(x: 0, y: 852, width: 393, height: 336), screenHeight: 852))
        XCTAssertNil(PermissionStepsView.keyboardTop(endFrame: .zero, screenHeight: 852))
    }

    func testBackStepsThroughHistory() {
        let model = PermissionStepsModel(flow: fresh, services: services(Recorder()))
        XCTAssertFalse(model.back(), "the first screen hands back to step 3")
        model.send(.contactsAnswered(.denied, onLore: 0, contacts: 0))
        XCTAssertEqual(model.screen, .peopleLater)
        XCTAssertTrue(model.back())
        XCTAssertEqual(model.screen, .peoplePrime)
    }

    // MARK: Notifications

    /// Add more read who you follow from the server alone, which doesn't list a request: a private
    /// account you had asked went back to Follow.
    func testAddMoreKeepsARequest() async throws {
        var fakes = services(Recorder(), status: .limited)
        fakes.follow = { _ in .requested }
        let model = PermissionStepsModel(flow: fresh, services: fakes)
        model.userId = { nil }
        await model.findMyPeople()
        let person = try XCTUnwrap(model.foundPeople.first { $0.userId == ava })
        await model.toggleFollow(person)
        await model.addedMore()
        XCTAssertTrue(model.found.isFollowed(person.key))
        XCTAssertTrue(model.requested.contains(person.key))
        XCTAssertEqual(model.landed, [person.key])
    }

    /// Add more while a follow was still going out: the follow was undone as soon as it landed.
    func testAddMoreKeepsAFollowOnItsWay() async throws {
        let rec = Recorder()
        var fakes = services(rec, status: .limited)
        var reload: (() async -> Void)?
        fakes.follow = { id in
            rec.followed.append(id)
            await reload?()
            return .following
        }
        let model = PermissionStepsModel(flow: fresh, services: fakes)
        model.userId = { nil }
        await model.findMyPeople()
        reload = { await model.addedMore() }
        await model.followAll(reduceMotion: true)
        XCTAssertTrue(model.found.allFollowed)
        XCTAssertEqual(Set(rec.followed), [sam, ava])
        XCTAssertEqual(rec.unfollowed, [])
    }

    func testRefusingNotificationsSaysWhatYouGoWithout() {
        let model = PermissionStepsModel(flow: fresh, services: services(Recorder()))
        model.send(.contactsAnswered(.denied, onLore: 0, contacts: 0)); model.send(.next)
        model.send(.locationAnswered(granted: true))
        XCTAssertEqual(model.screen, .notifyPrime)
        model.notificationsAnswered(granted: false)
        XCTAssertEqual(model.screen, .notifyDone(on: false))
    }

    func testNotificationStatusMapping() {
        XCTAssertEqual(PermissionStepsModel.answer(notifications: nil), .notAsked)
        XCTAssertEqual(PermissionStepsModel.answer(notifications: .notDetermined), .notAsked)
        XCTAssertEqual(PermissionStepsModel.answer(notifications: .denied), .denied)
        XCTAssertEqual(PermissionStepsModel.answer(notifications: .authorized), .allowed)
    }
}

/// Step 5: While Using and nothing else (Noah, Dec 27 2026), and no ask at a first run's
/// sign-up, so the step's own screen comes first.
@MainActor
final class FirstRunLocationAskTests: XCTestCase {
    private let suiteName = "FirstRunLocationAskTests"
    private var fake: FakeVisitMonitor!
    private var realVisits: VisitMonitoring!
    private var realIsSignedIn: (() -> Bool)!
    private var realStore: AlwaysLocationAskStore!
    private var store: AlwaysLocationAskStore!
    private var location: LocationManager { LocationManager.shared }

    override func setUp() async throws {
        UserDefaults().removePersistentDomain(forName: suiteName)
        store = AlwaysLocationAskStore(defaults: UserDefaults(suiteName: suiteName)!)
        realVisits = location.visits
        realIsSignedIn = location.isSignedIn
        realStore = location.alwaysAskStore
        fake = FakeVisitMonitor()
        fake.authorizationStatus = .notDetermined
        location.visits = fake
        location.isSignedIn = { true }
        location.alwaysAskStore = store
    }

    override func tearDown() async throws {
        location.visits = realVisits
        location.isSignedIn = realIsSignedIn
        location.alwaysAskStore = realStore
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    func testFirstRunSignUpDoesNotAsk() {
        location.sessionDidStart()
        XCTAssertEqual(fake.permissionRequests, 0, "step 5 asks, after its own screen")
    }

    /// Regression: sign-up asked for While Using, then Always, then motion. It's one ask now, whatever
    /// iOS reports afterwards, at launch or back in front.
    func testSignUpAsksForWhileUsingOnly() {
        let answers = location.authorizationAnswers
        XCTAssertTrue(location.requestForFirstRun())
        XCTAssertEqual(fake.permissionRequests, 1)

        fake.authorizationStatus = .authorizedWhenInUse
        location.authorizationChanged(.authorizedWhenInUse)
        location.authorizationChanged(.authorizedWhenInUse)
        location.sessionDidStart()
        XCTAssertEqual(fake.alwaysRequests, 0)
        XCTAssertFalse(store.systemPromptShown, "the page after the first night can still ask")
        XCTAssertEqual(location.nudgeAccess, .whileUsing(canAskAlways: true))
        XCTAssertGreaterThan(location.authorizationAnswers, answers)
    }

    func testDontAllowAsksNothingMore() {
        XCTAssertTrue(location.requestForFirstRun())
        fake.authorizationStatus = .denied
        location.authorizationChanged(.denied)
        XCTAssertEqual(fake.alwaysRequests, 0)
        XCTAssertFalse(store.systemPromptShown)
    }

    func testAnsweredPhoneSkipsTheAsk() {
        fake.authorizationStatus = .authorizedWhenInUse
        XCTAssertFalse(location.requestForFirstRun())
        XCTAssertEqual(fake.permissionRequests, 0)
        XCTAssertEqual(FirstRunLocationAsk.answer(.denied), .denied)
        XCTAssertEqual(FirstRunLocationAsk.answer(.notDetermined), .notAsked)
    }
}
