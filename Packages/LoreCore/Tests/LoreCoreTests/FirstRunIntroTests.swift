import XCTest
@testable import LoreCore

/// First run's 7-second intro (`FirstRunIntro`): the mockup's beats, without a clock.
final class FirstRunIntroTests: XCTestCase {
    func testEasesStartAndEndWhereTheyShould() {
        for ease in [CubicEase.linear, .spring, .out, .fold, .draw] {
            XCTAssertEqual(ease(0), 0)
            XCTAssertEqual(ease(1), 1)
            XCTAssertEqual(ease(-1), 0)
            XCTAssertEqual(ease(2), 1)
        }
        XCTAssertEqual(CubicEase.linear(0.3), 0.3, accuracy: 1e-9)
        // The spring goes past the end before it settles; the plain ease-out never does.
        XCTAssertGreaterThan(stride(from: 0.0, through: 1, by: 0.02).map { CubicEase.spring($0) }.max()!, 1)
        XCTAssertLessThanOrEqual(stride(from: 0.0, through: 1, by: 0.02).map { CubicEase.out($0) }.max()!, 1 + 1e-9)
    }

    func testATrackHoldsBetweenMoves() {
        let t = IntroTrack(5, [.init(100, 200, 10, .linear), .init(300, 400, 0, .linear)])
        XCTAssertEqual(t.value(at: 0), 5)
        XCTAssertEqual(t.value(at: 100), 5)
        XCTAssertEqual(t.value(at: 150), 7.5, accuracy: 1e-6)
        XCTAssertEqual(t.value(at: 250), 10)
        XCTAssertEqual(t.value(at: 350), 5, accuracy: 1e-6)
        XCTAssertEqual(t.value(at: 9_000), 0)
    }

    func testTheNightsStackThenDealIntoARankedList() {
        // Stacked: the last one down is in front, the first is furthest back.
        let stacked = (0..<3).map { FirstRunIntro.card($0, at: 1600) }
        XCTAssertEqual(stacked.map(\.y), [64, 80, 96])
        XCTAssertGreaterThan(stacked[0].veil, stacked[1].veil)
        XCTAssertTrue(stacked.allSatisfy { $0.badge == 0 })
        // Dealt out, best first, every number up.
        let dealt = (0..<3).map { FirstRunIntro.card($0, at: 3000) }
        XCTAssertEqual(dealt.map(\.y), [0, 96, 192])
        for card in dealt {
            XCTAssertEqual(card.scale, 1)
            XCTAssertEqual(card.opacity, 1)
            XCTAssertEqual(card.badge, 1)
            XCTAssertEqual(card.veil, 0)
        }
        XCTAssertEqual(FirstRunIntro.nights.map(\.rank), [1, 2, 3])
    }

    func testTheNightsFoldIntoYou() {
        let you = FirstRunIntro.orbitTop + FirstRunIntro.orbitCenter
        for i in 0..<3 {
            let card = FirstRunIntro.card(i, at: 3700)
            XCTAssertEqual(card.opacity, 0)
            XCTAssertEqual(FirstRunIntro.stackTop + card.y + FirstRunIntro.cardHeight / 2, you, accuracy: 0.001)
        }
        XCTAssertEqual(FirstRunIntro.me(at: 3400).opacity, 0)
        XCTAssertEqual(FirstRunIntro.me(at: 4000).scale, 1)
    }

    func testEveryoneIsOnTheirRingByTheEnd() {
        for i in FirstRunIntro.friends.indices {
            XCTAssertEqual(FirstRunIntro.friend(i, at: 3900).opacity, 0)
            let f = FirstRunIntro.friend(i, at: FirstRunIntro.duration)
            XCTAssertEqual(f.opacity, 1)
            XCTAssertEqual(f.scale, 1)
            XCTAssertEqual((f.x * f.x + f.y * f.y).squareRoot(),
                           FirstRunIntro.ringRadii[FirstRunIntro.friends[i].ring], accuracy: 0.001)
            XCTAssertLessThan(FirstRunIntro.arrives(i).to, FirstRunIntro.buttonReady)
        }
        for i in 0..<3 {
            XCTAssertEqual(FirstRunIntro.ring(i, at: FirstRunIntro.duration).drawn, 1)
        }
    }

    func testTheRingsKeepTurningWithoutAJump() {
        for ring in [1, 2] {
            let end = FirstRunIntro.turn(ring: ring, at: FirstRunIntro.duration)
            let after = FirstRunIntro.turn(ring: ring, at: FirstRunIntro.duration + 16)
            XCTAssertGreaterThan(after, end)
            XCTAssertLessThan(after - end, 0.1)
        }
    }

    func testTheHeadlineScramblesFromOneBeatToTheNext() {
        XCTAssertEqual(FirstRunIntro.headline(at: 0), FirstRunIntro.ranked)
        XCTAssertEqual(FirstRunIntro.headline(at: 2000), FirstRunIntro.ranked)
        let mid = FirstRunIntro.headline(at: 3500)
        XCTAssertNotEqual(mid, FirstRunIntro.ranked)
        XCTAssertNotEqual(mid, FirstRunIntro.people)
        XCTAssertEqual(FirstRunIntro.headline(at: 3800), FirstRunIntro.people)
        // Any moment of it draws two lines.
        for ms in stride(from: 0.0, through: 7000, by: 15) {
            XCTAssertEqual(FirstRunIntro.headline(at: ms).count, 2)
        }
    }

    func testReduceMotionNeverMovesAnything() {
        for ms in stride(from: 0.0, through: 9000, by: 250) {
            for i in 0..<3 {
                XCTAssertEqual(FirstRunIntro.card(i, at: ms, reduceMotion: true),
                               FirstRunIntro.card(i, at: 0, reduceMotion: true))
            }
            for i in FirstRunIntro.friends.indices {
                XCTAssertEqual(FirstRunIntro.friend(i, at: ms, reduceMotion: true),
                               FirstRunIntro.friend(i, at: 0, reduceMotion: true))
            }
            XCTAssertNil(FirstRunIntro.shimmer(at: ms, reduceMotion: true))
            let headline = FirstRunIntro.headline(at: ms, reduceMotion: true)
            XCTAssertTrue(headline == FirstRunIntro.ranked || headline == FirstRunIntro.people)
        }
        // The list and the orbit are never both up.
        XCTAssertEqual(FirstRunIntro.listOpacity(at: 3400, reduceMotion: true), 0)
        XCTAssertEqual(FirstRunIntro.orbitOpacity(at: 3400, reduceMotion: true), 0)
        XCTAssertEqual(FirstRunIntro.orbitOpacity(at: 4000, reduceMotion: true), 1)
    }

    func testTheButtonComesAtTheEndAndHapticsAreInOrder() {
        XCTAssertEqual(FirstRunIntro.buttonShown(at: 6000), 0)
        XCTAssertEqual(FirstRunIntro.buttonShown(at: 7000), 1)
        let beats = FirstRunIntro.beats()
        XCTAssertEqual(beats.map(\.ms), beats.map(\.ms).sorted())
        XCTAssertEqual(beats.filter { $0.beat == .cardLanded }.count, FirstRunIntro.nights.count)
        XCTAssertEqual(beats.filter { $0.beat == .faceLanded }.count, FirstRunIntro.friends.count)
        XCTAssertEqual(beats.filter { $0.beat == .ranked }.count, 1)
        XCTAssertEqual(FirstRunIntro.beats(reduceMotion: true).count, 1)
    }

    func testOnlyANewPhoneSeesIt() {
        XCTAssertTrue(FirstRunIntro.shows(hasHadAccount: false, watched: false))
        XCTAssertFalse(FirstRunIntro.shows(hasHadAccount: false, watched: true))
        XCTAssertFalse(FirstRunIntro.shows(hasHadAccount: true, watched: false))
    }
}
