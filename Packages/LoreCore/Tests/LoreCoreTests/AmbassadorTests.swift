import XCTest
@testable import LoreCore

/// The ambassador seal: its drawing beside the Hall of Fame's, when the welcome shows, and that only
/// the service role can give it.
final class AmbassadorTests: XCTestCase {

    // MARK: The drawing

    /// The two seals share their drawing code, so these are the numbers the Hall of Fame's was drawn with before.
    func testTheHallOfFameSealIsDrawnAsBefore() {
        let s = SealStyle.hallOfFame
        XCTAssertEqual(s.ring, [.init("FFF0C4", 0), .init("ECC273", 0.32), .init("C99642", 0.68), .init("F7D998", 1)])
        XCTAssertEqual([s.ringFrom.x, s.ringFrom.y, s.ringTo.x, s.ringTo.y], [15.42, 11.78, 84.58, 88.22])
        XCTAssertEqual([s.ringWidth, s.smallRingWidth, s.backingOpacity], [2.3, 5, 0.94])
        XCTAssertEqual([s.innerRingOpacity, s.stemOpacity, s.tickOpacity, s.compassTickOpacity], [0.82, 0.92, 0.78, 0.95])
        XCTAssertEqual([s.tickOuter, s.letterRadius, s.letterSpace, s.dotRadius, s.dotDegrees], [42.8, 42.3, 1.05, 40.9, 52])
        XCTAssertEqual(s.tickGap, 42...138)
        XCTAssertEqual(s.word, "HALL OF FAME")
        XCTAssertEqual(HallOfFameSeal.detail(size: 29), .small)
        XCTAssertEqual(HallOfFameSeal.detail(size: 30), .full)
    }

    func testAnAmbassadorsIsNeverTakenForAHallOfFameNight() {
        let mine = SealStyle.ambassador, night = SealStyle.hallOfFame
        XCTAssertTrue(Set(mine.ring.map(\.hex)).isDisjoint(with: night.ring.map(\.hex)), "no gold in its ring")
        XCTAssertEqual(mine.ring.map(\.hex), ["F9A8C9", "FFCBA4", "CDB4F6"], "Lore's pastel")
        XCTAssertGreaterThan(mine.smallRingWidth, night.smallRingWidth, "the ring is what tells them apart when small")
        XCTAssertEqual(mine.word, "AMBASSADOR")
    }

    /// The word and its two dots fit in the arc that has no ticks.
    func testTheWordSitsInTheGapInTheTicks() {
        for s in [SealStyle.ambassador, .hallOfFame] {
            let step = 5.3 * 0.6 + s.letterSpace
            let half = Double(s.word.count) / 2 * step / s.letterRadius * 180 / .pi
            XCTAssertLessThan(half, s.dotDegrees, "\(s.word) runs into its dots")
            // Ticks are every 15 degrees outside the gap, which is the same on both sides.
            let nextTick = Double((s.tickGap.upperBound / 15 + 1) * 15)
            XCTAssertLessThan(90 + s.dotDegrees, nextTick - 1, "\(s.word)'s dot is on a tick")
            XCTAssertEqual(s.tickGap.lowerBound + s.tickGap.upperBound, 180)
        }
    }

    func testTheLetteringIsLeftOutWhereItCantBeRead() {
        XCTAssertEqual(Ambassador.detail(size: Ambassador.onPhoto), .small)
        XCTAssertEqual(Ambassador.detail(size: 44), .small)
        XCTAssertEqual(Ambassador.detail(size: 112), .full)
        XCTAssertEqual(Ambassador.detail(size: Ambassador.onWelcome), .full)
    }

    // MARK: The welcome

    func testTheWelcomeShowsOnce() {
        XCTAssertTrue(Ambassador.showsWelcome(due: true, shownHere: false))
        XCTAssertFalse(Ambassador.showsWelcome(due: true, shownHere: true), "the server just hasn't heard yet")
        XCTAssertFalse(Ambassador.showsWelcome(due: false, shownHere: false))
        XCTAssertTrue(Ambassador.owesServer(due: true, shownHere: true))
        XCTAssertFalse(Ambassador.owesServer(due: true, shownHere: false))
        XCTAssertFalse(Ambassador.owesServer(due: false, shownHere: true))
    }

    func testTheWords() {
        XCTAssertEqual(Ambassador.welcomeTitle, "You're a Lore ambassador.")
        XCTAssertEqual(Ambassador.welcomeText, "You were here at the start. Your seal is on your profile now.")
        XCTAssertEqual(Ambassador.welcomeButton, "See my profile")
        XCTAssertEqual(Ambassador.line, "Lore ambassador")
    }

    // MARK: The server

    /// supabase/tests/ambassador_seal.sql tries it for real; this catches a changed grant on every PR.
    func testOnlyTheServiceRoleGivesTheSeal() throws {
        let sql = try String(contentsOf: CopyLintTests.repoRoot
            .appendingPathComponent("supabase/migrations/20261229120000_ambassador_seal.sql"), encoding: .utf8)
        let grants = sql.components(separatedBy: "\n").filter { $0.hasPrefix("grant ") }
        XCTAssertEqual(grants, [
            "grant execute on function public.give_ambassador_seal(text[]) to service_role;",
            "grant execute on function public.take_ambassador_seal(text[]) to service_role;",
            "grant execute on function public.ambassador_status(uuid) to authenticated, service_role;",
            "grant execute on function public.ambassador_welcomed() to authenticated;",
        ])
        XCTAssertTrue(sql.contains("alter table lore_private.ambassadors enable row level security;"))
        XCTAssertFalse(sql.contains("alter table public.users"), "the seal is never a column on your own row")
    }
}
