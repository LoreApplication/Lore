import XCTest
@testable import LoreApp

/// Screens reach the server through `LoreAPI`, one feature at a time, while the rest of the app
/// still calls `SupabaseAPI.shared`. Both have to be the same object, or a screen would have its
/// own session, caches and block list. Nothing here sends a request.
final class LoreAPITests: XCTestCase {
    func testEveryFeatureIsTheSharedClient() {
        let features: [(name: String, api: AnyObject)] = [
            ("session", LoreAPI.session), ("auth", LoreAPI.auth), ("account", LoreAPI.account),
            ("nights", LoreAPI.nights), ("nightEditing", LoreAPI.nightEditing), ("nightTags", LoreAPI.nightTags),
            ("sharedNights", LoreAPI.sharedNights), ("feed", LoreAPI.feed), ("social", LoreAPI.social),
            ("follows", LoreAPI.follows), ("people", LoreAPI.people), ("profiles", LoreAPI.profiles),
            ("safety", LoreAPI.safety), ("nightPhotos", LoreAPI.nightPhotos), ("photoUploads", LoreAPI.photoUploads),
            ("photoLinks", LoreAPI.photoLinks), ("shareCards", LoreAPI.shareCards), ("explore", LoreAPI.explore),
            ("lists", LoreAPI.lists), ("plans", LoreAPI.plans), ("push", LoreAPI.push), ("appConfig", LoreAPI.appConfig)
        ]
        for feature in features {
            XCTAssertTrue(feature.api === SupabaseAPI.shared, "LoreAPI.\(feature.name)")
        }
    }
}
