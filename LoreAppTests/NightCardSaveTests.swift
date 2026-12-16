import XCTest
@testable import LoreApp

/// `saveNightCard` against `StubNetwork` (SessionExpiryTests.swift): nothing leaves the test.
/// BB-18: the card PATCH asks for the row back, and an empty answer (the night isn't on the
/// server yet) is a failure, not "Saved to your night.". BB-17: a refused upload throws
/// `StorageUploadError`, never Storage's JSON body.
@MainActor
final class NightCardSaveTests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private var saved: [String: Any] = [:]
    private let uid = "88888888-8888-4888-8888-888888888888"
    private let nightId = "99999999-9999-4999-8999-999999999999"
    private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xD9])

    /// The card PATCHes the test saw, as (query, Prefer header).
    private final class Patches: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [(query: String, prefer: String?)] = []
        func add(_ query: String, _ prefer: String?) { lock.withLock { list.append((query, prefer)) } }
        var all: [(query: String, prefer: String?)] { lock.withLock { list } }
    }

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("test-access", forKey: "sb.access")
        UserDefaults.standard.set("test-refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    private func stub(patches: Patches, upload: (Int, String) = (200, #"{"Key":"ok"}"#),
                      patchReply: (Int, String)) {
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path.hasPrefix("/storage/v1/object/night-cards/") { return upload }
            if path == "/rest/v1/nights", rq.httpMethod == "PATCH" {
                patches.add(rq.url?.query ?? "", rq.value(forHTTPHeaderField: "Prefer"))
                return patchReply
            }
            return (201, "")   // error reports and anything else
        }
    }

    /// The regression: the PATCH matched no row, and the save used to report success.
    func testEmptyPatchReplyThrowsAPlainError() async {
        let patches = Patches()
        stub(patches: patches, patchReply: (200, "[]"))

        do {
            _ = try await SupabaseAPI.shared.saveNightCard(jpeg, nightId: nightId)
            XCTFail("A PATCH that matched no night must not count as saved.")
        } catch {
            XCTAssertEqual(plainMessage(error, fallback: "fallback"), SupabaseAPI.cardNotSavedMessage)
            XCTAssertNotEqual(plainMessage(error, fallback: "fallback"), "Saved to your night.")
        }

        let sent = patches.all
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.prefer, "return=representation")
        XCTAssertTrue(sent.first?.query.contains("select=id") == true, "asks for the row back")
    }

    func testPatchThatReturnsTheRowSaves() async throws {
        let patches = Patches()
        let night = nightId
        stub(patches: patches, patchReply: (200, #"[{"id":"\#(night)"}]"#))

        let url = try await SupabaseAPI.shared.saveNightCard(jpeg, nightId: nightId)
        XCTAssertTrue(url.contains("/storage/v1/object/public/night-cards/"))
        XCTAssertEqual(patches.all.count, 1)
    }

    /// BB-17: Storage's JSON body is never the error's text.
    func testRefusedUploadThrowsStorageErrorNotTheBody() async {
        let patches = Patches()
        let body = #"{"statusCode":"403","error":"Unauthorized","message":"new row violates row-level security policy"}"#
        stub(patches: patches, upload: (403, body), patchReply: (200, "[]"))

        do {
            _ = try await SupabaseAPI.shared.saveNightCard(jpeg, nightId: nightId)
            XCTFail("A refused upload must throw.")
        } catch let error as StorageUploadError {
            XCTAssertEqual(error.status, 403)
            for bad in ["{", "violates", "row-level", "Unauthorized"] {
                XCTAssertFalse(error.localizedDescription.contains(bad))
            }
            let shown = plainMessage(error, fallback: "Couldn't save the card to your night. Try again.")
            XCTAssertEqual(shown, "Couldn't save the card to your night. Try again.")
        } catch {
            XCTFail("Expected StorageUploadError, got \(error)")
        }
        XCTAssertTrue(patches.all.isEmpty, "no PATCH after a failed upload")
    }
}
