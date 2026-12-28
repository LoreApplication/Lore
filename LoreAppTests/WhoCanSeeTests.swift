import XCTest
import LoreCore
@testable import LoreApp

/// Whether your account is private, for the words about who can see something. Nothing leaves the phone.
@MainActor
final class WhoCanSeeAppTests: XCTestCase {
    private let me = "71717171-7171-4171-8171-717171717171"

    private func store(_ id: String?) -> MyAccountPrivacy {
        let store = MyAccountPrivacy()
        store.userId = { id }
        return store
    }

    func testNothingIsClaimedBeforeTheServerHasSaid() {
        XCTAssertNil(store(me).isPrivate)
        let answered = store(me)
        answered.read(true, for: me.uppercased(), asked: answered.changes)
        XCTAssertEqual(answered.isPrivate, true)
    }

    /// Someone else signs in on the same phone.
    func testAnAnswerIsOnlyForItsAccount() {
        let store = store(me)
        store.read(false, for: me, asked: 0)
        store.userId = { "72727272-7272-4272-8272-727272727272" }
        XCTAssertNil(store.isPrivate)
        store.userId = { nil }
        XCTAssertNil(store.isPrivate)
    }

    /// The switch was flipped while a read was out: the read is the setting from before.
    func testAnOlderReadNeverUndoesAChange() {
        let store = store(me)
        let asked = store.changes
        store.changing()
        XCTAssertNil(store.isPrivate, "neither one nor the other on its way")
        store.read(false, for: me, asked: asked)
        XCTAssertNil(store.isPrivate)
        store.changed(to: true, for: me)
        store.read(false, for: me, asked: asked)
        XCTAssertEqual(store.isPrivate, true)
    }

    func testOnlySavedTagsAreNamed() {
        let id = NightPageShots.crawlId
        let model = AppModel()
        model.db = NightPageShots.database
        let ava = NightTag(friend: NightPageShots.ava, stopId: nil)
        // Sam was only added on this phone, and may still be on the way.
        model.db.nightTags[id] = [NightTag(friend: NightPageShots.sam, stopId: nil)]
        XCTAssertEqual(NightTagFetch.loaded([id: [ava]]).savedFirstNames(on: id, model: model), ["Ava"])
        XCTAssertNil(NightTagFetch.idle.savedFirstNames(on: id, model: model), "offline: not known")
    }
}
