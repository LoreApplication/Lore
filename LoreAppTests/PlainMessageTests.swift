import XCTest
@testable import LoreApp

/// BB-17: no screen shows the server's raw reply. `plainMessage` turns any failure into one plain
/// sentence: "No connection. Try again." when offline, a `.api` sentence as is, otherwise the
/// screen's own fallback.
final class PlainMessageTests: XCTestCase {

    private typealias Err = SupabaseAPI.Err

    private let fallback = "Couldn't load your list."

    /// What Storage sends back on a refused upload, word for word.
    private static let storageBody =
        #"{"statusCode":"403","error":"Unauthorized","message":"new row violates row-level security policy"}"#

    /// Raw replies that must never reach the screen. Each case is (label, error).
    private var rawErrors: [(String, Error)] {
        [
            ("HTTP 500 with no body", Err.http(status: 500, code: nil, message: "HTTP 500")),
            ("Postgres RLS message", Err.http(status: 403, code: "42501",
                                              message: "new row violates row-level security policy for table \"want_to_try\"")),
            ("Postgres unique violation", Err.http(status: 409, code: "23505",
                                                   message: "duplicate key value violates unique constraint \"want_to_try_pkey\"")),
            ("PostgREST missing table", Err.missingTable("Could not find the table 'public.want_to_try' in the schema cache")),
            // How Storage bodies used to be wrapped. Nothing throws this any more, but if one ever
            // does again it still must not show.
            ("Storage JSON body wrapped as .api", Err.api(Self.storageBody)),
            ("Old upload text wrapped as .api", Err.api("Upload failed (500)")),
            ("Raw HTTP text wrapped as .api", Err.api("HTTP 502")),
            ("Storage upload error", StorageUploadError(status: 403)),
            ("Decode error", DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "bad JSON {"))),
        ]
    }

    private func assertPlain(_ text: String, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        for bad in ["{", "HTTP ", "violates", "row-level"] {
            XCTAssertFalse(text.contains(bad), "\(label): \"\(text)\" contains \"\(bad)\"", file: file, line: line)
        }
        XCTAssertFalse(text.isEmpty, label, file: file, line: line)
    }

    func testRawServerRepliesBecomeTheFallback() {
        for (label, error) in rawErrors {
            let text = plainMessage(error, fallback: fallback)
            assertPlain(text, label)
            XCTAssertEqual(text, fallback, label)
        }
    }

    func testNoConnectionAndTimeoutSayNoConnection() {
        let cases: [(String, URLError.Code)] = [
            ("offline", .notConnectedToInternet),
            ("timeout", .timedOut),
            ("connection lost", .networkConnectionLost),
            ("host unreachable", .cannotConnectToHost),
        ]
        for (label, code) in cases {
            let text = plainMessage(URLError(code), fallback: fallback)
            XCTAssertEqual(text, "No connection. Try again.", label)
            assertPlain(text, label)
        }
    }

    func testCancelledRequestIsNotCalledOffline() {
        XCTAssertEqual(plainMessage(URLError(.cancelled), fallback: fallback), fallback)
    }

    func testApiSentencesPassThrough() {
        let sentences = [
            "Sign in to save places.",
            "That item is no longer on your list.",
            "Couldn't block that account. Try again.",
            "Reporting isn't switched on yet.",
            SupabaseAPI.cardNotSavedMessage,
            SupabaseAPI.cardNightNotOnServer,
        ]
        for sentence in sentences {
            XCTAssertEqual(plainMessage(Err.api(sentence), fallback: fallback), sentence)
            assertPlain(sentence, sentence)
        }
    }

    /// Storage failures now carry the status for logic and a plain description for any screen that
    /// still reads `localizedDescription` (the avatar save, the night photo list).
    func testStorageUploadErrorKeepsStatusAndReadsPlainly() {
        let refused = StorageUploadError(status: 403)
        XCTAssertEqual(refused.status, 403)
        XCTAssertEqual(refused.localizedDescription, "The upload didn't go through. Try again.")
        XCTAssertEqual(StorageUploadError(status: 413).localizedDescription, "That image is too big to upload.")
        assertPlain(refused.localizedDescription, "storage 403")
    }

    /// The stop-photo retry banner (`photoProblem`) uses the same rules.
    func testPhotoProblemNeverShowsRawText() {
        for (label, error) in rawErrors {
            let text = SupabaseAPI.photoProblem(error)
            assertPlain(text, "photoProblem \(label)")
        }
        XCTAssertEqual(SupabaseAPI.photoProblem(StorageUploadError(status: 403)),
                       "The photo didn't upload. Try again.")
        XCTAssertEqual(SupabaseAPI.photoProblem(URLError(.notConnectedToInternet)),
                       "No connection. The photos are kept on this phone for a retry.")
    }

    /// BB-2's Auth sentences are built by `errorMessage` and are untouched by this change.
    func testAuthMessagesUnchanged() {
        let body = Data(#"{"error":"invalid_grant","error_description":"Invalid login credentials"}"#.utf8)
        let text = SupabaseAPI.errorMessage(path: "/auth/v1/token", status: 400, body: body)
        XCTAssertFalse(text.contains("{"))
        XCTAssertEqual(SupabaseAPI.errorMessage(path: "/auth/v1/token", status: 429, body: Data()),
                       "Too many tries. Wait a minute and try again.")
    }
}
