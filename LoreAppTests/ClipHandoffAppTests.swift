import XCTest
import LoreCore
@testable import LoreApp

/// The App Clip's hand-off (docs/app-clip.md): someone who added their take in the clip and then
/// installed Lore is signed in at launch. In-memory Keychain, no network, no App Group.
final class ClipHandoffAppTests: XCTestCase {
    func testTheClipsSessionIsAdoptedWhenSignedOut() {
        let session = TestSession.begin()
        defer { session.end() }
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        SupabaseAPI.shared.adoptClipSession(accessToken: "clip-access", refreshToken: "clip-refresh",
                                            userId: "00000000-0000-4000-a000-00000000c1b0", username: "sam_park")
        XCTAssertTrue(SupabaseAPI.shared.isLoggedIn)
        XCTAssertEqual(SupabaseAPI.shared.userId, "00000000-0000-4000-a000-00000000c1b0")
        XCTAssertEqual(session.refreshToken, "clip-refresh")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "sb.username"), "sam_park")
    }

    func testItNeverReplacesASessionThePhoneHas() {
        let session = TestSession.signedIn("00000000-0000-4000-a000-0000000000aa", refresh: "mine")
        defer { session.end() }
        SupabaseAPI.shared.adoptClipSession(accessToken: "clip-access", refreshToken: "clip-refresh",
                                            userId: "00000000-0000-4000-a000-00000000c1b0", username: "sam_park")
        XCTAssertEqual(SupabaseAPI.shared.userId, "00000000-0000-4000-a000-0000000000aa")
        XCTAssertEqual(session.refreshToken, "mine")
    }

    func testNoAppGroupMeansNothingHappens() {
        // The test host has no App Group entitlement, so there's no container to read.
        let session = TestSession.begin()
        defer { session.end() }
        SupabaseAPI.shared.importClipHandoff()
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
    }

    func testTheProjectIsTheOneTheAppAlwaysUsed() {
        XCTAssertEqual(SupabaseAPI.liveBase, SupabaseProject.url)
        XCTAssertEqual(URL(string: SupabaseProject.url)?.host, "uuvmkntzriiwnrqbjdtg.supabase.co")
        XCTAssertTrue(SupabaseProject.anonKey.hasPrefix("eyJ"))
    }
}
