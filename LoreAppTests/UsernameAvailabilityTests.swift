import XCTest
@testable import LoreApp

final class UsernameAvailabilityTests: XCTestCase {

    func testTrueMeansAvailable() {
        let body = Data("true".utf8)
        XCTAssertEqual(usernameAvailability(fromRPCBody: body), .available)
        XCTAssertNil(usernameAvailabilityMessage(.available, username: "ada"))
    }

    func testFalseMeansTaken() {
        let body = Data("false".utf8)
        XCTAssertEqual(usernameAvailability(fromRPCBody: body), .taken)
        XCTAssertEqual(
            usernameAvailabilityMessage(.taken, username: "ada"),
            "Username 'ada' is already taken."
        )
    }

    func testNonBooleanIsNotReportedAsTaken() {
        for raw in ["null", "\"true\"", "", "{}", "1"] {
            XCTAssertEqual(
                usernameAvailability(fromRPCBody: Data(raw.utf8)),
                .unreadable,
                raw
            )
        }
        let message = usernameAvailabilityMessage(.unreadable, username: "ada")
        XCTAssertNotNil(message)
        XCTAssertFalse(message?.contains("already taken") ?? true)
        XCTAssertEqual(message, "We couldn't check that username. Nothing was created. Try again.")
    }

    func testMissingFunctionCodesAreTheUsernameCheck() {
        let missing = SupabaseAPI.Err.http(
            status: 404,
            code: "PGRST202",
            message: "Could not find the function public.username_is_available(name) in the schema cache"
        )
        XCTAssertTrue(missing.isMissingUsernameCheck)

        let undefined = SupabaseAPI.Err.http(status: 404, code: "42883", message: "undefined function")
        XCTAssertTrue(undefined.isMissingUsernameCheck)

        let unnamed404 = SupabaseAPI.Err.http(
            status: 404,
            code: nil,
            message: "Could not find the function public.username_is_available(name) in the schema cache"
        )
        XCTAssertTrue(unnamed404.isMissingUsernameCheck)

        let other = SupabaseAPI.Err.http(status: 500, code: "XX000", message: "boom")
        XCTAssertFalse(other.isMissingUsernameCheck)
        XCTAssertFalse(SupabaseAPI.Err.api("Username 'ada' is already taken.").isMissingUsernameCheck)
    }
}
