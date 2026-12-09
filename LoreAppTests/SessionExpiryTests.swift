import XCTest
@testable import LoreApp

/// Which replies make `send` refresh the session and retry once.
final class SessionExpiryTests: XCTestCase {

    private func reply(_ status: Int, _ body: String = "") -> (Data, URLResponse) {
        let url = URL(string: "https://example.supabase.co/rest/v1/nights")!
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (Data(body.utf8), response)
    }

    func test401IsExpired() {
        XCTAssertTrue(SupabaseAPI.isExpiredSession(reply(401)))
    }

    func testJWTExpiredMessageIsExpired() {
        XCTAssertTrue(SupabaseAPI.isExpiredSession(reply(400, #"{"message":"jwt expired"}"#)))
    }

    func testStorageExpClaimFailureIsExpired() {
        let body = #"{"statusCode":"403","error":"Unauthorized","message":"\"exp\" claim timestamp check failed"}"#
        XCTAssertTrue(SupabaseAPI.isExpiredSession(reply(403, body)))
    }

    func testPostgRESTJWTCodeIsExpired() {
        XCTAssertTrue(SupabaseAPI.isExpiredSession(reply(400, #"{"code":"PGRST301","message":"JWSError"}"#)))
    }

    func testSuccessIsNotExpired() {
        XCTAssertFalse(SupabaseAPI.isExpiredSession(reply(200, #"{"message":"jwt expired"}"#)))
    }

    func testOtherErrorsAreNotExpired() {
        XCTAssertFalse(SupabaseAPI.isExpiredSession(reply(404, #"{"code":"PGRST205","message":"no such table"}"#)))
        XCTAssertFalse(SupabaseAPI.isExpiredSession(reply(500, "upstream error")))
    }
}
