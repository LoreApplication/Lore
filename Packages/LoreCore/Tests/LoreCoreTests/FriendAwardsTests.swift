import XCTest
@testable import LoreCore

final class FriendAwardsTests: XCTestCase {
    private let sam = AwardPerson(id: "S", name: "Sam")
    private let ava = AwardPerson(id: "A", name: "Ava")

    private func stop(_ name: String, at minutes: Int? = nil, bar: Bool = true, isPrivate: Bool = false) -> AwardStop {
        AwardStop(id: name, name: name, isBar: bar, isPrivate: isPrivate, minutes: minutes)
    }
    private func night(_ day: Int, _ stops: [AwardStop], _ people: [AwardPerson], score: Double? = nil,
                       title: String = "A night", loved: Bool = true, onlyMe: Bool = false) -> AwardNight {
        AwardNight(title: title, date: String(format: "2026-05-%02d", day), score: score, isLoved: loved,
                   isOnlyMe: onlyMe, stops: stops, people: people)
    }
    private func lines(_ nights: [AwardNight]) -> [String] { FriendAwards.awards(nights).map(\.spoken) }

    func testAFullYear() {
        var nights = (1...6).map { night($0, [stop("Smalls", at: 23 * 60)], [sam], score: 7) }
        nights.append(night(7, [stop("Dante", at: 22 * 60), stop("Employees Only", at: 3 * 60 + 40)], [ava, sam], score: 9.4,
                            title: "WV Holiday Bar Crawl"))
        XCTAssertEqual(lines(nights), ["Most loyal bar: Smalls, 6 nights with Sam",
                                       "Latest stop: 3:40 AM, Employees Only with Ava and Sam",
                                       "Best night: WV Holiday Bar Crawl, with Ava and Sam"])
    }

    func testTooLittleIsNotShown() {
        XCTAssertEqual(lines([]), [])
        XCTAssertEqual(lines([night(1, [stop("Smalls", at: 23 * 60)], [sam], score: 9)]), [])
        let two = [night(1, [stop("Smalls")], [sam], score: 9), night(2, [stop("Smalls")], [sam], score: 8)]
        XCTAssertEqual(lines(two), [])
        XCTAssertEqual(lines(two + [night(3, [stop("Smalls")], [], score: 7)]), ["Best night: A night, with Sam"],
                       "a night without Sam doesn't count toward Sam's three")
    }

    /// One late night with a friend is enough for someone with few nights.
    func testAFewNights() {
        XCTAssertEqual(lines([night(1, [stop("Smalls", at: 75)], [ava])]), ["Latest stop: 1:15 AM, Smalls with Ava"])
    }

    func testFriendsOnTheSameNightsAreNamedTogether() {
        let nights = (1...3).map { night($0, [stop("Dante", bar: false)], [sam, ava]) }
        XCTAssertEqual(lines(nights), ["Most loyal spot: Dante, 3 nights with Ava and Sam"])
    }

    func testTwoNightsOnOneDateCountOnce() {
        XCTAssertEqual(lines([1, 1, 2].map { night($0, [stop("Smalls")], [sam]) }), [])
    }

    func testAFriendAtSomeStopsIsOnlyAtThose() {
        let early = AwardPerson(id: "S", name: "Sam", stopIds: ["DANTE"])
        let nights = (1...3).map { night($0, [stop("Dante", at: 22 * 60), stop("Smalls", at: 60)], [early]) }
        XCTAssertEqual(lines(nights), ["Most loyal bar: Dante, 3 nights with Sam"], "Sam wasn't at Smalls at 1 AM")
    }

    func testSomeonesPlaceIsNeverNamed() {
        let nights = (1...3).map { night($0, [stop("Sam's place", at: 120, isPrivate: true)], [sam]) }
        XCTAssertEqual(lines(nights), ["Latest stop: 2:00 AM, with Sam"])
    }

    func testABestNightIsLovedAndAlone() {
        let filler = [night(1, [], [sam], score: 4), night(2, [], [sam], score: 5)]
        XCTAssertEqual(lines(filler + [night(3, [], [sam], score: 6, loved: false)]), [])
        XCTAssertEqual(lines(filler + [night(3, [], [sam], score: 9), night(4, [], [ava], score: 9)]), [])
        XCTAssertEqual(lines(filler + [night(3, [], [], score: 9)]), [], "nobody on it: no friend award")
    }

    // MARK: Sharing

    func testOnlyMeNightsNeverReachTheSharedCard() {
        let nights = [night(1, [stop("Smalls", at: 200)], [ava], score: 9, title: "Ours", onlyMe: true),
                      night(2, [stop("Dante", at: 60)], [sam], score: 8, title: "Second"),
                      night(3, [stop("Dante")], [sam], score: 7), night(4, [stop("Dante")], [sam], score: 6)]
        XCTAssertEqual(FriendAwards.awards(nights).map(\.value), ["Dante", "3:20 AM", "Ours"])
        XCTAssertEqual(FriendAwards.shareable(nights).map(\.value), ["Dante"],
                       "the second latest and second best aren't the latest and the best")
    }

    func testASharedCountLeavesOutOnlyMeNights() {
        let nights = (1...4).map { night($0, [stop("Smalls")], [sam], onlyMe: $0 == 4) }
        XCTAssertEqual(FriendAwards.awards(nights).first?.detail, "4 nights with Sam")
        XCTAssertEqual(FriendAwards.shareable(nights).first?.detail, "3 nights with Sam")
    }
}
