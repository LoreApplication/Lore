import XCTest
@testable import LoreCore

final class CommentThreadTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_798_000_000)

    private func item(_ id: String, _ user: String, minutes: Double?) -> CommentThread.Item {
        CommentThread.Item(id: id, userId: user, date: minutes.map { start.addingTimeInterval($0 * 60) })
    }

    func testSeveralInARowShowTheFaceOnce() {
        let rows = CommentThread.rows([item("1", "sam", minutes: 0), item("2", "SAM", minutes: 3),
                                       item("3", "sam", minutes: 7), item("4", "ava", minutes: 8),
                                       item("5", "sam", minutes: 9), item("6", "sam", minutes: 30)], me: "jo", owner: nil)
        XCTAssertEqual(rows.map(\.startsRun), [true, false, false, true, true, true],
                       "someone else between, or a longer gap, starts again")
    }

    func testATimeThatCantBeReadStartsItsOwnRun() {
        let rows = CommentThread.rows([item("1", "sam", minutes: 0), item("2", "sam", minutes: nil),
                                       item("3", "sam", minutes: 1)], me: nil, owner: nil)
        XCTAssertEqual(rows.map(\.startsRun), [true, true, true])
    }

    func testWithoutMergingEveryCommentHasItsName() {
        let rows = CommentThread.rows([item("1", "sam", minutes: 0), item("2", "sam", minutes: 1)], me: nil,
                                      owner: nil, merges: false)
        XCTAssertEqual(rows.map(\.startsRun), [true, true])
    }

    func testYoursAndTheOwnersAreMarked() {
        let rows = CommentThread.rows([item("1", "SAM", minutes: 0), item("2", "jo", minutes: 1),
                                       item("3", "ava", minutes: 2)], me: "JO", owner: "sam")
        XCTAssertEqual(rows.map(\.isMine), [false, true, false])
        XCTAssertEqual(rows.map { CommentThread.ownerMark($0) }, ["their night", nil, nil])
        let own = CommentThread.rows([item("1", "jo", minutes: 0)], me: "jo", owner: "jo")[0]
        XCTAssertEqual(CommentThread.ownerMark(own), "your night")
        let loggedOut = CommentThread.rows([item("1", "", minutes: 0)], me: "", owner: nil)[0]
        XCTAssertFalse(loggedOut.isMine)
        XCTAssertFalse(loggedOut.isOwner)
    }

    func testTheLineUnderTheNight() {
        XCTAssertEqual(CommentThread.nightLine(who: "Sam", isMine: false, date: "Dec 19"), "Sam's night · Dec 19")
        XCTAssertEqual(CommentThread.nightLine(who: "you", isMine: true, date: nil), "Your night")
        XCTAssertEqual(CommentThread.nightLine(who: "", isMine: false, date: "Dec 19"), "Dec 19", "never a guess")
        XCTAssertEqual(CommentThread.nightLine(who: "someone", isMine: false, date: nil), "")
        XCTAssertEqual(CommentThread.meta(when: "2h", mark: "their night"), "2h · their night")
    }

    // MARK: Not posted yet

    func testWhatYouWroteIsKeptForItsNight() throws {
        var kept = UnsentComments()
        let comment = UnsentComment(id: "a", text: "Smalls next time", at: start, known: ["c1"])
        kept.set(draft: "and Dante", comments: [comment], on: "N1")
        let back = try JSONDecoder().decode(UnsentComments.self, from: JSONEncoder().encode(kept))
        XCTAssertEqual(back.night("n1").draft, "and Dante")
        XCTAssertEqual(back.night("n1").comments, [comment])
        XCTAssertEqual(back.night("n2"), UnsentComments.Night())
    }

    func testNothingLeftTakesTheNightOut() {
        var kept = UnsentComments()
        kept.set(draft: "hi", comments: [], on: "n1")
        kept.set(draft: "  \n", comments: [], on: "n1")
        XCTAssertEqual(kept, UnsentComments())
    }

    func testOldDraftsMakeRoomButACommentThatDidntSendStays() {
        var kept = UnsentComments()
        kept.set(draft: "", comments: [UnsentComment(id: "a", text: "hi")], on: "first", now: start)
        for i in 0...UnsentComments.draftLimit {
            kept.set(draft: "draft", comments: [], on: "n\(i)", now: start.addingTimeInterval(Double(i + 1)))
        }
        XCTAssertEqual(kept.night("first").comments.count, 1)
        XCTAssertEqual(kept.night("n0").draft, "", "the oldest draft")
        XCTAssertEqual(kept.night("n1").draft, "draft")
    }

    // MARK: Readable bubbles

    func testBothBubblesReadWellInLightAndDark() {
        for bubble in [Palette.surface, Palette.accentWash] {
            XCTAssertGreaterThanOrEqual(contrast(Palette.text.light, bubble.light), 7)
            XCTAssertGreaterThanOrEqual(contrast(Palette.text.dark, bubble.dark), 7)
        }
    }

    private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func light(_ hex: UInt32) -> Double {
            let parts = [hex >> 16, hex >> 8, hex].map { v -> Double in
                let c = Double(v & 0xFF) / 255
                return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        let x = light(a), y = light(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
