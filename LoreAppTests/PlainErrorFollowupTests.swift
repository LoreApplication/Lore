import XCTest
import UIKit
import LoreCore
@testable import LoreApp

/// Follow-up to BB-17 (#164): the screens #164 didn't reach still showed the server's raw reply
/// (`error.localizedDescription`: "HTTP 503", a Postgres message, a PostgREST JSON body). These
/// lock in the plain sentences that replace it:
/// - Compare's load error, Edit profile's Save and photo, the login / password / delete screens;
/// - the save banners from the night-save queue (`AppModel`): a new night, Edit Night, a re-rank,
///   a newly ranked stop, who you were with, and tagged friends.
/// Offline is "No connection. Try again."; a plain server sentence passes through unchanged.
final class PlainErrorFollowupTests: XCTestCase {

    private typealias Err = SupabaseAPI.Err

    static let offline = "No connection. Try again."

    /// Raw replies that must never reach the screen. Each case is (label, error).
    static var rawErrors: [(String, Error)] {
        [
            ("HTTP 503 with no body", Err.http(status: 503, code: nil, message: "HTTP 503")),
            ("Postgres RLS message", Err.http(status: 403, code: "42501",
                                              message: "new row violates row-level security policy for table \"nights\"")),
            ("PostgREST missing column", Err.http(status: 400, code: "PGRST204",
                                                  message: "Could not find the 'bucket' column of 'stops' in the schema cache")),
            ("PostgREST missing table", Err.missingTable("Could not find the table 'public.compare_night' in the schema cache")),
            ("JSON body wrapped as .api", Err.api(#"{"code":"XX000","message":"boom"}"#)),
            ("Raw HTTP text wrapped as .api", Err.api("HTTP 502")),
            ("Decode error", DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "bad JSON {"))),
        ]
    }

    // MARK: Compare

    func testCompareLoadErrorIsPlain() {
        for (label, error) in Self.rawErrors {
            XCTAssertEqual(compareLoadFailedMessage(error), "Couldn't load the comparison. Try again.", label)
        }
        XCTAssertEqual(compareLoadFailedMessage(URLError(.notConnectedToInternet)),
                       "Couldn't load the comparison. No connection. Try again.")
        XCTAssertEqual(compareLoadFailedMessage(URLError(.timedOut)),
                       "Couldn't load the comparison. No connection. Try again.")
        XCTAssertEqual(compareLoadFailedMessage(Err.api("Sign in to compare.")),
                       "Couldn't load the comparison. Sign in to compare.")
    }

    // MARK: Edit profile

    func testProfileSaveErrorIsPlain() {
        for (label, error) in Self.rawErrors {
            XCTAssertEqual(ProfileModel.saveErrorMessage(error), "Couldn't save your profile. Try again.", label)
        }
        XCTAssertEqual(ProfileModel.saveErrorMessage(URLError(.notConnectedToInternet)), Self.offline)
        XCTAssertEqual(ProfileModel.saveErrorMessage(Err.api("Not signed in.")), "Not signed in.")
    }

    /// The upload's own refusal keeps #164's sentence; every other failure is plain too.
    func testAvatarErrorIsPlain() {
        for (label, error) in Self.rawErrors {
            XCTAssertEqual(ProfileModel.avatarErrorMessage(error), "Couldn't change your photo. Try again.", label)
        }
        XCTAssertEqual(ProfileModel.avatarErrorMessage(URLError(.networkConnectionLost)), Self.offline)
        XCTAssertEqual(ProfileModel.avatarErrorMessage(StorageUploadError(status: 403)),
                       "The upload didn't go through. Try again.")
        XCTAssertEqual(ProfileModel.avatarErrorMessage(StorageUploadError(status: 413)),
                       "That image is too big to upload.")
    }

    // MARK: Login, password reset, delete account

    func testAuthScreensNeverShowRawText() {
        let fallback = "Couldn't log in. Try again."
        for (label, error) in Self.rawErrors {
            XCTAssertEqual(authFailureMessage(error, fallback: fallback), fallback, label)
        }
        XCTAssertEqual(authFailureMessage(URLError(.notConnectedToInternet), fallback: fallback), Self.offline)
        XCTAssertEqual(authFailureMessage(URLError(.cancelled), fallback: fallback), fallback)
    }

    /// BB-2's Auth sentences, the sign-up sentences and the delete-account sentences are kept.
    func testAuthScreenSentencesPassThrough() {
        let fallback = "Couldn't log in. Try again."
        let body = Data(#"{"code":400,"error_code":"invalid_credentials","msg":"Invalid login credentials"}"#.utf8)
        let authSentence = SupabaseAPI.errorMessage(path: "/auth/v1/token", status: 400, body: body)
        XCTAssertEqual(authFailureMessage(Err.http(status: 400, code: "invalid_credentials", message: authSentence),
                                          fallback: fallback),
                       "That email and password don't match.")
        for sentence in [signUpUnfinishedMessage, accountAlreadyExistsMessage, unfinishedSignUpNotice,
                         signInUnfinishedMessage, "That reset link has expired. Ask for a new one."] {
            XCTAssertEqual(authFailureMessage(Err.api(sentence), fallback: fallback), sentence)
        }
        XCTAssertEqual(authFailureMessage(DeleteAccountError.offline(filesRemoved: false), fallback: fallback),
                       "No connection. Nothing was deleted. Try again.")
        XCTAssertEqual(authFailureMessage(DeleteAccountError.notAvailable, fallback: fallback),
                       "Deleting accounts isn't switched on yet. Nothing was deleted.")
    }

    // MARK: Night-save banners

    func testSaveBannerLeadsWithPlainReason() {
        let leads = ["Your night didn't save to the server.", "Your changes didn't save to the server.",
                     "Your stop changes didn't save.", "Who you were with didn't save.", AppModel.rankSaveLead]
        for lead in leads {
            for (label, error) in Self.rawErrors {
                XCTAssertEqual(saveFailureMessage(error, lead: lead), "\(lead) Try again.", "\(lead) \(label)")
            }
            XCTAssertEqual(saveFailureMessage(URLError(.notConnectedToInternet), lead: lead), "\(lead) \(Self.offline)")
            XCTAssertEqual(saveFailureMessage(Err.api("Not signed in."), lead: lead), "\(lead) Not signed in.")
        }
    }

    /// The app's own save sentences show as they are, without a second lead.
    func testSaveBannerKeepsTheAppsOwnSentences() {
        let lead = AppModel.rankSaveLead
        XCTAssertEqual(saveFailureMessage(RankingColumnsMissingError(), lead: lead),
                       RankingColumnsMissingError().localizedDescription)
        XCTAssertEqual(saveFailureMessage(NightSavedStopsFailedError(reason: Self.offline), lead: lead),
                       "Your night saved, but its stops didn't. No connection. Try again.")
        XCTAssertEqual(saveFailureMessage(EditedStopsFailedError(reason: "Try again."), lead: lead),
                       "Your stop changes didn't save. Try again.")
    }

    /// Even if raw text is ever handed to them again, the stop and tag lines don't show it.
    func testStopAndTagLinesHideRawReasons() {
        for raw in ["HTTP 503", #"{"message":"boom"}"#, "new row violates row-level security policy",
                    "Could not find the 'bucket' column of 'stops' in the schema cache", "JWT expired"] {
            XCTAssertEqual(nightSavedStopsMessage(saved: 0, total: 2, reason: raw),
                           "Your night saved, but its stops didn't. Try again.", raw)
            XCTAssertEqual(nightSavedStopsMessage(saved: 1, total: 3, reason: raw),
                           "Your night saved, but 2 of its 3 stops didn't. Try again.", raw)
            XCTAssertEqual(nightTagsFailedMessage(count: 1, reason: raw),
                           "Your night saved, but 1 tagged friend didn't. Try again.", raw)
            XCTAssertEqual(EditedStopsFailedError(reason: raw).localizedDescription,
                           "Your stop changes didn't save. Try again.", raw)
        }
        XCTAssertEqual(nightTagsFailedMessage(count: 2, reason: "Not signed in."),
                       "Your night saved, but 2 tagged friends didn't. Not signed in.")
    }
}

/// The banners as `AppModel` actually shows them, with a fake server that fails each write.
/// Nothing goes over the network.
@MainActor
final class SaveBannerPlainTests: XCTestCase {

    private typealias Err = SupabaseAPI.Err

    /// Both of `AppModel`'s servers: Edit Night's writes, and a new night's first save.
    private final class FailingServer: EditNightServer, NightSyncServer, @unchecked Sendable {
        let userId: String? = "99999999-9999-4999-8999-999999999999"
        var saveNightError: Error?
        var updateNightError: Error?
        var editedStopsError: Error?
        var rankError: Error?
        func fetchMyLibrary() async throws -> MyLibrary {
            MyLibrary(db: emptyDatabase(), rankingColumnsAvailable: true)
        }
        func savePendingNight(_ night: PendingNight) async throws -> [String] {
            if let e = saveNightError { throw e }
            return []
        }
        func updateSavedNight(_ night: PendingNight, newTags: [PendingTag]) async throws -> [String] { [] }
        func putNightPhoto(_ jpeg: Data, id: String, nightId: String) async throws -> String { "" }
        func attachNightPhoto(url: String, nightId: String, mayBeThere: Bool) async throws {}
        func updateNight(id: String, title: String, person: String, date: String) async throws {
            if let e = updateNightError { throw e }
        }
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {
            if let e = editedStopsError { throw e }
        }
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
            if let e = rankError { throw e }
        }
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws {}
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
    }

    private let n1 = "11111111-1111-4111-8111-111111111111"
    private let n2 = "22222222-2222-4222-8222-222222222222"
    private let newNight = "33333333-3333-4333-8333-333333333333"
    private let newStop = "44444444-4444-4444-8444-444444444444"

    private func model(_ server: FailingServer) -> AppModel {
        // Nights kept in memory only, and no second try: each test is about the first failure.
        let m = AppModel(server: server, store: PendingWriteStore(directory: nil, ownerId: server.userId ?? ""),
                         sleep: { _ in try await Task.sleep(nanoseconds: 3_600_000_000_000) })
        var db = emptyDatabase()
        db.evenings[n1] = Evening(id: n1, title: "Tacos night", person: "Sam", date: "2026-12-01", stopIds: [])
        db.evenings[n2] = Evening(id: n2, title: "Ramen night", person: "Jo", date: "2026-11-01", stopIds: [])
        db.eveningRank = [n1, n2]
        db.eveningBucket = [n1: .loved, n2: .loved]
        m.finishLoad(MyLibrary(db: db, rankingColumnsAvailable: true), editsAtStart: 0)
        m.editNightServer = server
        return m
    }

    /// Edit Night's Save: each failed write gets its own plain line, none of the raw text.
    func testEditNightSaveBannerIsPlain() async {
        let server = FailingServer()
        server.updateNightError = Err.http(status: 503, code: nil, message: "HTTP 503")
        server.editedStopsError = URLError(.notConnectedToInternet)
        server.rankError = Err.http(status: 400, code: "PGRST204",
                                    message: "Could not find the 'rank_index' column of 'nights' in the schema cache")
        let m = model(server)

        m.updateNight(eveningId: n1, title: "Tacos night", person: "Sam", date: "2026-12-01", stops: [])
        await m.serverWritesDone()

        XCTAssertEqual(m.syncMessage, [
            "Your changes didn't save to the server. Try again.",
            "Your stop changes didn't save. No connection. Try again.",
            "Couldn't save your rankings. Try again.",
        ].joined(separator: "\n"))
    }

    /// A failed stop write keeps its own sentence, now with a plain reason.
    func testEditNightStopFailureKeepsItsSentence() async {
        let server = FailingServer()
        server.editedStopsError = EditedStopsFailedError(reason: plainMessage(
            Err.http(status: 500, code: "XX000", message: "boom"), fallback: "Try again."))
        let m = model(server)

        m.updateNight(eveningId: n1, title: "Tacos night", person: "Sam", date: "2026-12-01", stops: [])
        await m.serverWritesDone()

        XCTAssertEqual(m.syncMessage, "Your stop changes didn't save. Try again.")
    }

    /// A re-rank whose rows didn't reach the server.
    func testRerankBannerIsPlain() async {
        let server = FailingServer()
        server.rankError = URLError(.timedOut)
        let m = model(server)
        var ranked = m.db
        ranked.eveningRank = [n2, n1]

        m.applyRerank(ranked)
        await m.serverWritesDone()

        XCTAssertEqual(m.syncMessage, "Couldn't save your rankings. No connection. Try again.")
    }

    /// A new night whose first save failed. It isn't lost: it waits on the phone and is sent again,
    /// so the line says that instead of "Try again."
    func testNewNightBannerIsPlain() async {
        let raw = await newNightBanner(Err.http(
            status: 403, code: "42501", message: "new row violates row-level security policy for table \"nights\""))
        XCTAssertEqual(raw, "Couldn't save your night to the server yet. It's kept on this phone and Lore will keep trying.")
        let offline = await newNightBanner(URLError(.notConnectedToInternet))
        XCTAssertEqual(offline, "Couldn't save your night to the server yet. No connection. It's kept on this phone and Lore will keep trying.")
        let stops = await newNightBanner(NightSavedStopsFailedError(reason: "No connection. Try again.", saved: 1, total: 3))
        XCTAssertEqual(stops, "Your night saved, but 2 of its 3 stops didn't. No connection. They're kept on this phone and Lore will keep trying.")
    }

    private func newNightBanner(_ error: Error) async -> String? {
        let server = FailingServer()
        server.saveNightError = error
        let m = model(server)
        var next = m.db
        next.items[newStop] = Venue(id: newStop, name: "Stop", category: .dinner, eveningId: newNight,
                                    bucket: .loved, timeMinutes: 20 * 60)
        next.catRanks[.dinner, default: []].insert(newStop, at: 0)
        next.evenings[newNight] = Evening(id: newNight, title: "New night", person: "",
                                          date: "2026-12-09", stopIds: [newStop])
        next.eveningRank.insert(newNight, at: 0)
        next.eveningBucket[newNight] = .loved

        m.commit(next, addedId: newNight)
        let deadline = Date().addingTimeInterval(5)
        while m.syncMessage == nil && Date() < deadline {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }

        return m.syncMessage
    }
}

/// Edit profile and Log in against `StubNetwork` / `SignUpStub` (offline `URLProtocol` stand-ins).
@MainActor
final class ProfileAndLoginPlainTests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.invite", "sb.blocked"]
    private var saved: [String: Any] = [:]
    private let uid = "55555555-5555-4555-8555-555555555555"

    override func setUp() async throws {
        for k in keys {
            saved[k] = UserDefaults.standard.object(forKey: k)
            UserDefaults.standard.removeObject(forKey: k)
        }
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        SignUpStub.stop()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    private func signInLocally() {
        UserDefaults.standard.set("test-access", forKey: "sb.access")
        UserDefaults.standard.set("test-refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
    }

    /// The profile loads, then the PATCH fails with the server's raw reply.
    private func loadedProfile(patchReply: (Int, String)) async -> ProfileModel {
        signInLocally()
        let row = #"[{"id":"\#(uid)","username":"tester","display_name":"Real Name","bio":"","taste_tags":[]}]"#
        StubNetwork.start { rq in
            guard rq.url?.path == "/rest/v1/users" else { return (500, "") }
            return (rq.httpMethod ?? "GET") == "GET" ? (200, row) : patchReply
        }
        let model = ProfileModel()
        await model.load()
        XCTAssertTrue(model.loaded)
        return model
    }

    func testProfileSaveShowsPlainSentenceForHTTP503() async {
        let model = await loadedProfile(patchReply: (503, ""))
        let message = await model.save()
        XCTAssertEqual(message, "Couldn't save your profile. Try again.")
    }

    func testProfileSaveShowsPlainSentenceForPostgresRefusal() async {
        let model = await loadedProfile(patchReply: (403,
            #"{"code":"42501","message":"new row violates row-level security policy for table \"users\""}"#))
        let message = await model.save()
        XCTAssertEqual(message, "Couldn't save your profile. Try again.")
    }

    func testAvatarRefusedByStorageIsPlain() async {
        signInLocally()
        StubNetwork.start { _ in (403, #"{"statusCode":"403","error":"Unauthorized","message":"new row violates row-level security policy"}"#) }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let message = await ProfileModel().uploadAvatar(image)
        XCTAssertEqual(message, "The upload didn't go through. Try again.")
    }

    /// Log in worked, but reading the profile afterwards failed: the login screen used to show
    /// "HTTP 503" (or the PostgREST body). The stored session is cleared as before.
    func testLoginWhoseProfileReadFailsIsPlain() async {
        let server = FakeSignUpServer()
        server.loginExists = true
        server.profileUsername = "dana"
        server.profileReadReply = (503, "")
        SignUpStub.start { server.handle($0) }

        let auth = AuthModel()
        let message = await auth.signIn(email: "dana@example.com", password: "hunter22")

        XCTAssertEqual(message, signInUnfinishedMessage)
        XCTAssertEqual(message, "Couldn't finish logging in. Try again.")
        XCTAssertFalse(auth.isLoggedIn)
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
    }

    func testLoginWhoseProfileReadDropsSaysNoConnection() async {
        let server = FakeSignUpServer()
        server.loginExists = true
        server.profileReadReply = (0, "")   // the connection drops
        SignUpStub.start { server.handle($0) }

        let message = await AuthModel().signIn(email: "dana@example.com", password: "hunter22")

        XCTAssertEqual(message, "No connection. Try again.")
    }

    /// BB-2's Auth sentence for a wrong password is unchanged.
    func testWrongPasswordSentenceUnchanged() async {
        let server = FakeSignUpServer()
        server.loginExists = true
        SignUpStub.start { server.handle($0) }

        let message = await AuthModel().signIn(email: "dana@example.com", password: "wrong-one")

        XCTAssertEqual(message, "That email and password don't match.")
    }
}
