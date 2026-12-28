import XCTest
@testable import LoreCore

final class SharedWorkTests: XCTestCase {
    /// Work that waits to be told to end, and counts.
    private actor Gate {
        private(set) var starts = 0
        private var open = false
        func began() { starts += 1 }
        func release() { open = true }
        var isOpen: Bool { open }
        nonisolated func wait() async throws {
            while !(await isOpen) { try await Task.sleep(nanoseconds: 1_000_000) }
        }
    }
    private final class Kept: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [Int] = []
        func add(_ v: Int) { lock.withLock { all.append(v) } }
        var values: [Int] { lock.withLock { all } }
    }

    private func until(_ done: @escaping () async -> Bool) async throws {
        for _ in 0..<2000 {
            if await done() { return }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("never happened")
    }

    private func start(_ work: SharedWork<Int>, _ gate: Gate, _ kept: Kept, value: Int = 1) -> Task<Int, Error> {
        Task {
            try await work.value("a", subject: "photo") { keep in
                await gate.began()
                try await gate.wait()
                keep { kept.add(value) }
                return value
            }
        }
    }

    func testTwoCallersShareOneRun() async throws {
        let work = SharedWork<Int>(), gate = Gate(), kept = Kept()
        let one = start(work, gate, kept), two = start(work, gate, kept)
        try await until { work.waiting(for: "a") == 2 }
        await gate.release()
        let answers = try await [one.value, two.value]
        XCTAssertEqual(answers, [1, 1])
        let starts = await gate.starts
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(kept.values, [1])
        XCTAssertEqual(work.waiting(for: "a"), 0, "a failure or an answer is not kept here")
    }

    func testOneCallerLeavingDoesNotStopTheOther() async throws {
        let work = SharedWork<Int>(), gate = Gate(), kept = Kept()
        let one = start(work, gate, kept), two = start(work, gate, kept)
        try await until { work.waiting(for: "a") == 2 }
        one.cancel()
        try await until { work.waiting(for: "a") == 1 }
        await gate.release()
        let answer = try await two.value
        XCTAssertEqual(answer, 1)
    }

    func testTheLastCallerLeavingStopsTheWork() async throws {
        let work = SharedWork<Int>(), gate = Gate(), kept = Kept()
        let one = start(work, gate, kept)
        try await until { await gate.starts == 1 }
        one.cancel()
        do { _ = try await one.value; XCTFail("it was stopped") } catch {}
        XCTAssertEqual(kept.values, [])
        XCTAssertEqual(work.waiting(for: "a"), 0)
    }

    /// Someone is blocked while their photo downloads: it is not kept afterwards.
    func testNothingIsKeptAfterADrop() async throws {
        for dropsAll in [true, false] {
            let work = SharedWork<Int>(), gate = Gate(), kept = Kept()
            let one = start(work, gate, kept)
            try await until { await gate.starts == 1 }
            if dropsAll { work.dropAll() } else { work.drop(["photo"]) }
            // Asked for again: a run of its own, which may keep its answer.
            let two = start(work, gate, kept, value: 2)
            try await until { await gate.starts == 2 }
            await gate.release()
            let answers = try await [one.value, two.value]
            XCTAssertEqual(answers, [1, 2])
            XCTAssertEqual(kept.values, [2])
        }
    }

    func testDroppingAnotherPhotoChangesNothing() async throws {
        let work = SharedWork<Int>(), gate = Gate(), kept = Kept()
        let one = start(work, gate, kept)
        try await until { await gate.starts == 1 }
        work.drop(["other"])
        await gate.release()
        _ = try await one.value
        XCTAssertEqual(kept.values, [1])
    }

    func testPhotoSizes() {
        XCTAssertEqual(PhotoSize.step(filling: 96), 128)
        XCTAssertEqual(PhotoSize.step(filling: 128), 128)
        XCTAssertEqual(PhotoSize.step(filling: 132), 256)
        XCTAssertNil(PhotoSize.step(filling: 900), "too big: the whole photo")
        XCTAssertNil(PhotoSize.step(filling: nil))
        // Filling a square must stay sharp, so the shorter side is what counts.
        XCTAssertEqual(PhotoSize.longerSide(width: 1600, height: 1200, step: 256), 342)
        XCTAssertEqual(PhotoSize.longerSide(width: 1200, height: 1600, step: 256), 342)
        XCTAssertNil(PhotoSize.longerSide(width: 400, height: 256, step: 256), "never made bigger")
        XCTAssertTrue(PhotoSize.covers(nil, 128))
        XCTAssertTrue(PhotoSize.covers(256, 128))
        XCTAssertFalse(PhotoSize.covers(128, 256), "grew: asked for again")
        XCTAssertFalse(PhotoSize.covers(512, nil), "a tile's copy is never the full-screen photo")
    }

    func testDroppingAPhotoNamesEverySize() {
        let all = PhotoSize.allKeys("night-photos/a/b.jpg")
        XCTAssertEqual(Set(all).count, PhotoSize.steps.count + 1)
        for pixels in [1.0, 128, 129, 400, 512, 5000] {
            XCTAssertTrue(all.contains(PhotoSize.key("night-photos/a/b.jpg", step: PhotoSize.step(filling: pixels))))
        }
    }
}
