import XCTest
import LoreCore
@testable import LoreApp

/// Your take on a friend's night, in one tap. Offline: the server calls are passed in.
@MainActor
final class NightTakesAppTests: XCTestCase {
    private let me = "0de00000-0000-4000-8000-0000000000c1"
    private let ben = "0de00000-0000-4000-8000-0000000000a2"
    private let night = "0de00000-0000-4000-8000-000000000001"

    private func model(_ answer: NightTakesAnswer,
                       add: @escaping (String, ClipGut, String?) async throws -> ClipTakeResult = { _, _, _ in .onNight })
        -> NightTakesModel {
        NightTakesModel(nightId: night, service: NightTakesService(load: { _ in answer }, add: add),
                        meId: { [me] in me }, blockedIds: { [] })
    }

    func testATakeMadeInTheAppClipIsThereAndKeepsItsFavorite() async {
        var sent: [String?] = []
        let m = model(.everyone([NightTake(userId: me, name: "Sam", gut: .fine, favoriteStop: "Smalls"),
                                 NightTake(userId: ben, name: "Ben", gut: .loved)]),
                      add: { _, _, favorite in sent.append(favorite); return .onNight })
        await m.load()
        XCTAssertEqual(m.mine?.gut, .fine)
        XCTAssertEqual(m.others.map(\.name), ["Ben"])
        await m.add(.loved)
        XCTAssertEqual(m.mine?.gut, .loved)
        XCTAssertEqual(sent, ["Smalls"])
        await m.add(.loved)
        XCTAssertEqual(sent.count, 1, "the same word again sends nothing")
    }

    func testAFailedTakeGoesBackAndSaysSo() async {
        let m = model(.mineOnly(nil), add: { _, _, _ in throw URLError(.notConnectedToInternet) })
        await m.load()
        XCTAssertFalse(m.isShared)
        await m.add(.loved)
        XCTAssertNil(m.mine)
        XCTAssertEqual(m.problem, NightTakes.failed)
        XCTAssertFalse(m.busy)
    }

    func testARefusedTakeIsNotShownAsSaved() async {
        let m = model(.everyone([]), add: { _, _, _ in .invalid })
        await m.load()
        await m.add(.meh)
        XCTAssertNil(m.mine)
        XCTAssertEqual(m.problem, NightTakes.refused)
    }

    func testNothingIsAskedWithoutTheServersHalf() async {
        let none = model(.unavailable)
        await none.load()
        XCTAssertFalse(none.canAdd)
        let half = model(.mineOnly(nil), add: { _, _, _ in
            throw SupabaseAPI.Err.http(status: 404, code: "PGRST202", message: "no function")
        })
        await half.load()
        await half.add(.loved)
        XCTAssertFalse(half.canAdd)
        XCTAssertNil(half.mine)
    }
}
