import XCTest
@testable import LoreCore

/// The decisions behind writes on a bad connection (WriteResilience.swift): which failures are
/// tried again, double taps, stale answers, and rollbacks when changes overlap.
final class WriteResilienceTests: XCTestCase {

    // MARK: Which failures pass on their own

    func testTroubleOnTheWayIsPassingAndARefusalIsNot() {
        XCTAssertEqual(SendFailureKind.connection, .passing)
        for status in [401, 408, 425, 429, 500, 502, 503, 504, 520, 599] {
            XCTAssertEqual(SendFailureKind.http(status: status), .passing, "HTTP \(status)")
        }
        for status in [400, 403, 404, 409, 410, 413, 422] {
            XCTAssertEqual(SendFailureKind.http(status: status), .refused, "HTTP \(status)")
        }
    }

    func testTheDatabasesOwnCodeDecidesBeforeTheStatus() {
        for code in ["PGRST301", "PGRST303", "40001", "40P01", "55P03", "57014"] {
            XCTAssertEqual(SendFailureKind.http(status: 400, code: code), .passing, code)
        }
        for code in ["42501", "23514", "PGRST204"] {
            XCTAssertEqual(SendFailureKind.http(status: 403, code: code), .refused, code)
        }
    }

    /// The server's hourly cap answers 400 with P0001. A night it holds back is never given up on.
    func testTheHourlyCapNeverUsesUpANightsTries() {
        let kind = SendFailureKind.http(status: 400, code: "P0001")
        XCTAssertEqual(kind, .passing)
        let start = Date(timeIntervalSince1970: 1_798_000_000)
        let id = "0de00000-0000-4000-8000-000000000001"
        var night = OutboxNight(ownerId: "me", evening: Evening(id: id, title: "Smalls", person: "",
                                                                date: "2026-11-07", stopIds: []),
                                stops: [], createdAt: start)
        for i in 0..<20 {
            night.recordFailure("Try again.", at: start.addingTimeInterval(Double(i) * 900), kind: kind, random: 0.5)
        }
        XCTAssertEqual(night.state, .waiting)
        XCTAssertEqual(night.refusals, 0)
        XCTAssertNotNil(night.nextAttemptAt)
    }

    // MARK: One write at a time, and answers older than a write

    func testASecondTapWhileTheFirstIsOutIsIgnored() {
        var ledger = WriteLedger<String>()
        XCTAssertTrue(ledger.begin("n1"))
        XCTAssertFalse(ledger.begin("n1"))
        XCTAssertTrue(ledger.begin("n2"), "another night is not held up")
        ledger.end("n1")
        XCTAssertTrue(ledger.begin("n1"))
    }

    func testAnAnswerAskedForBeforeOrDuringAWriteIsOld() {
        var ledger = WriteLedger<String>()
        let before = ledger.stamp("n1")
        XCTAssertTrue(ledger.isCurrent(before, for: "n1"))
        XCTAssertTrue(ledger.begin("n1"))
        XCTAssertFalse(ledger.isCurrent(before, for: "n1"), "the write is out")
        let during = ledger.stamp("n1")
        XCTAssertNil(during)
        ledger.end("n1")
        XCTAssertFalse(ledger.isCurrent(before, for: "n1"), "read before the write")
        XCTAssertFalse(ledger.isCurrent(during, for: "n1"), "read while it was out")
        XCTAssertTrue(ledger.isCurrent(ledger.stamp("n1"), for: "n1"))
    }

    func testAnEndWithNoWriteChangesNothing() {
        var ledger = WriteLedger<String>()
        let stamp = ledger.stamp("n1")
        ledger.end("n1")
        XCTAssertTrue(ledger.isCurrent(stamp, for: "n1"))
    }

    /// 200 taps at once on 4 nights: one request per night is ever out, whatever the order.
    func testAStormOfTapsNeverSendsTwoWritesForOneNightAtOnce() async {
        let gate = TapGate()
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<200 {
                group.addTask {
                    let key = "n\(i % 4)"
                    guard await gate.begin(key) else { return }
                    try? await Task.sleep(nanoseconds: UInt64.random(in: 0...400_000))
                    await gate.end(key)
                }
            }
        }
        let most = await gate.mostAtOnce
        let sent = await gate.sent
        let ignored = await gate.ignored
        XCTAssertEqual(most, 1)
        XCTAssertEqual(sent + ignored, 200)
        XCTAssertGreaterThanOrEqual(sent, 4, "each night's first tap goes")
    }

    // MARK: A switch flipped faster than it saves

    func testAFlipSavesAndStays() {
        var s = LatestValueSync(true)
        XCTAssertEqual(s.want(false), false)
        XCTAssertFalse(s.shown)
        XCTAssertNil(s.finish(saved: true))
        XCTAssertFalse(s.shown)
        XCTAssertFalse(s.confirmed)
        XCTAssertNil(s.want(false), "already there")
    }

    func testAFailedFlipGoesBackToWhatTheServerHas() {
        var s = LatestValueSync(true)
        XCTAssertEqual(s.want(false), false)
        XCTAssertNil(s.finish(saved: false))
        XCTAssertTrue(s.shown)
        XCTAssertFalse(s.isSending)
    }

    func testFlipsMadeWhileOneIsOutSendOnlyTheLast() {
        var s = LatestValueSync("a")
        XCTAssertEqual(s.want("b"), "b")
        XCTAssertNil(s.want("c"))
        XCTAssertNil(s.want("d"))
        XCTAssertEqual(s.finish(saved: true), "d")
        XCTAssertNil(s.finish(saved: false))
        XCTAssertEqual(s.shown, "b", "back to the last one that saved, not to c or a")
    }

    func testOverlappingFailuresNeverLeaveAnUnsavedValueShowing() {
        var s = LatestValueSync("a")
        XCTAssertEqual(s.want("b"), "b")
        XCTAssertNil(s.want("c"))
        XCTAssertEqual(s.finish(saved: false), "c")
        XCTAssertNil(s.finish(saved: false))
        XCTAssertEqual(s.shown, "a")
        XCTAssertEqual(s.confirmed, "a")
    }

    func testFlippingBackWhileAFlipIsOut() {
        var s = LatestValueSync(true)
        XCTAssertEqual(s.want(false), false)
        XCTAssertNil(s.want(true))
        XCTAssertEqual(s.finish(saved: true), true, "the server now has false: true has to go")
        var t = LatestValueSync(true)
        XCTAssertEqual(t.want(false), false)
        XCTAssertNil(t.want(true))
        XCTAssertNil(t.finish(saved: false), "the server still has true: nothing to send")
        XCTAssertTrue(t.shown)
    }

    func testALoadDuringASaveIsOlderThanTheFlip() {
        var s = LatestValueSync(true)
        _ = s.want(false)
        s.loaded(true)
        XCTAssertFalse(s.shown)
        _ = s.finish(saved: true)
        s.loaded(true)
        XCTAssertTrue(s.shown, "a load with nothing out is the truth")
    }

    /// Any mix of flips, saves and failures: once nothing is out, the screen shows exactly what
    /// the server has.
    func testAnyInterleavingEndsShowingWhatTheServerHas() {
        var rng = SeededRandom(seed: 22)
        for _ in 0..<2_000 {
            var server = 0
            var s = LatestValueSync(0)
            var out: Int? = nil
            for _ in 0..<Int.random(in: 1...12, using: &rng) {
                if out != nil, Bool.random(using: &rng) {
                    let saved = Bool.random(using: &rng)
                    if saved { server = out! }
                    out = s.finish(saved: saved)
                } else if let send = s.want(Int.random(in: 0...3, using: &rng)) {
                    XCTAssertNil(out, "never two out at once")
                    out = send
                }
            }
            while let sending = out {
                let saved = Bool.random(using: &rng)
                if saved { server = sending }
                out = s.finish(saved: saved)
            }
            XCTAssertEqual(s.shown, server)
            XCTAssertEqual(s.confirmed, server)
            XCTAssertFalse(s.isSending)
        }
    }

    // MARK: Swaps

    func testRemovalsGoBeforeAdds() {
        let order = removalsFirst(["c": true, "b": false, "a": true, "d": false])
        XCTAssertEqual(order.map(\.id), ["b", "d", "a", "c"])
        XCTAssertEqual(order.map(\.on), [false, false, true, true])
        XCTAssertTrue(removalsFirst([:]).isEmpty)
    }

    // MARK: A comment whose reply was lost

    private func comment(_ id: String, _ user: String = "me", _ body: String = "so good") -> PostedComment {
        PostedComment(id: id, userId: user, body: body)
    }

    func testALostReplyIsFoundInTheThread() {
        let thread = [comment("1", "sam"), comment("2")]
        XCTAssertEqual(commentAlreadyPosted(" so good\n", by: "ME", in: thread, knownBefore: ["1"]), "2")
    }

    func testTheSameWordsSaidEarlierOrBySomeoneElseAreNotIt() {
        XCTAssertNil(commentAlreadyPosted("so good", by: "me", in: [comment("ABC")], knownBefore: ["abc"]),
                     "that one was there before this try")
        XCTAssertNil(commentAlreadyPosted("so good", by: "me", in: [comment("1", "sam")], knownBefore: []))
        XCTAssertNil(commentAlreadyPosted("so good", by: "me", in: [comment("1", "me", "so bad")], knownBefore: []))
    }

    /// Retried over a connection that loses requests and replies at random: one comment, always.
    func testRetryingOverAFlakyConnectionPostsOnce() async {
        for seed in 0..<60 {
            let server = FlakyThread(seed: UInt64(seed))
            var posted = false
            let known = Set(await server.thread.map(\.id))
            var tries = 0
            while !posted {
                tries += 1
                if tries > 1 {
                    // Only a thread that could be read may answer "it isn't there".
                    guard let now = await server.read() else { continue }
                    if commentAlreadyPosted("so good", by: "me", in: now, knownBefore: known) != nil { break }
                }
                posted = await server.post("so good", by: "me")
            }
            let mine = await server.thread.filter { $0.userId == "me" }
            XCTAssertEqual(mine.count, 2, "the one from before and exactly one more (seed \(seed))")
        }
    }

    // MARK: Two taps where one was meant

    func testTheSecondTapOfADoubleTapDoesNotAnswerTheNextQuestion() {
        var gate = AnswerTapGate()
        gate.shown(at: 100)
        XCTAssertFalse(gate.accept(at: 100.1), "the tap that opened it")
        XCTAssertTrue(gate.accept(at: 101))
        XCTAssertFalse(gate.accept(at: 101.12), "the second half of a double tap")
        XCTAssertTrue(gate.accept(at: 101.3), "a quick, meant answer still counts")
    }

    func testAnIgnoredTapDoesNotPushTheWaitBack() {
        var gate = AnswerTapGate()
        gate.shown(at: 0)
        for t in [0.05, 0.1, 0.15, 0.2] { XCTAssertFalse(gate.accept(at: t)) }
        XCTAssertTrue(gate.accept(at: 0.26))
    }

    func testATapBeforeAnythingWasShownCounts() {
        var gate = AnswerTapGate()
        XCTAssertTrue(gate.accept(at: 5))
    }
}

/// `WriteLedger` as the main actor uses it, counting what was out at once.
private actor TapGate {
    private var ledger = WriteLedger<String>()
    private var out: [String: Int] = [:]
    private(set) var mostAtOnce = 0
    private(set) var sent = 0
    private(set) var ignored = 0

    func begin(_ key: String) -> Bool {
        guard ledger.begin(key) else { ignored += 1; return false }
        sent += 1
        out[key, default: 0] += 1
        mostAtOnce = max(mostAtOnce, out[key] ?? 0)
        return true
    }
    func end(_ key: String) {
        out[key, default: 0] -= 1
        ledger.end(key)
    }
}

/// A comment thread behind a connection that drops requests and replies.
private actor FlakyThread {
    private(set) var thread: [PostedComment]
    private var rng: SeededRandom

    init(seed: UInt64) {
        rng = SeededRandom(seed: seed)
        thread = [PostedComment(id: "old", userId: "me", body: "so good")]
    }
    /// True when the phone heard "saved". The row can be there without it.
    func post(_ body: String, by user: String) -> Bool {
        if Bool.random(using: &rng) { return false }               // never arrived
        thread.append(PostedComment(id: "c\(thread.count)", userId: user, body: body))
        return Bool.random(using: &rng)                            // or its reply was lost
    }
    func read() -> [PostedComment]? { Bool.random(using: &rng) ? thread : nil }
}

/// The same "random" run every time (SplitMix64).
struct SeededRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
