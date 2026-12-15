import XCTest
@testable import LoreCore

/// The Together card on a friend's profile (profile redesign): nights out together, counted
/// once each from your tags, their tags and your "Rank it too" copies; and the taste match over
/// the spots you've both ranked.
final class TogetherTests: XCTestCase {

    // MARK: Nights together

    func testNothingInCommonIsZero() {
        XCTAssertEqual(togetherNightCount(myNightsTaggingThem: [], theirNightsTaggingMe: [],
                                          myCopySources: [:], theirNightIds: ["t1", "t2"]), 0)
    }

    func testCountsEachSource() {
        // m1 tags them; t1 tags me; c1 is my copy of their t2.
        let n = togetherNightCount(myNightsTaggingThem: ["m1"], theirNightsTaggingMe: ["t1"],
                                   myCopySources: ["c1": "t2"], theirNightIds: ["t1", "t2", "t3"])
        XCTAssertEqual(n, 3)
    }

    /// Their night tagged me and I ranked it too: that's one night, not two.
    func testCopyOfANightThatTaggedMeCountsOnce() {
        let n = togetherNightCount(myNightsTaggingThem: [], theirNightsTaggingMe: ["t1"],
                                   myCopySources: ["c1": "t1"], theirNightIds: ["t1"])
        XCTAssertEqual(n, 1)
    }

    /// I tagged them on my copy of their night: still one night.
    func testMyCopyThatTagsThemCountsOnce() {
        let n = togetherNightCount(myNightsTaggingThem: ["c1"], theirNightsTaggingMe: ["t1"],
                                   myCopySources: ["c1": "t1"], theirNightIds: ["t1"])
        XCTAssertEqual(n, 1)
    }

    /// A copy of someone else's night isn't a night with this friend.
    func testCopyOfAnotherFriendsNightDoesNotCount() {
        let n = togetherNightCount(myNightsTaggingThem: [], theirNightsTaggingMe: [],
                                   myCopySources: ["c1": "other-night"], theirNightIds: ["t1"])
        XCTAssertEqual(n, 0)
    }

    func testIdsCompareWithoutCase() {
        let ids = togetherNightIds(myNightsTaggingThem: ["C1"], theirNightsTaggingMe: ["T1"],
                                   myCopySources: ["c1": "t1"], theirNightIds: ["t1"])
        XCTAssertEqual(ids, ["t1"])
    }

    func testTheSameNightListedTwiceCountsOnce() {
        let n = togetherNightCount(myNightsTaggingThem: ["m1", "m1"], theirNightsTaggingMe: ["t1", "T1"],
                                   myCopySources: [:], theirNightIds: ["t1"])
        XCTAssertEqual(n, 2)
    }

    // MARK: Taste match

    private func spot(_ name: String, _ area: String?, _ bucket: Bucket?) -> TasteSpot {
        TasteSpot(name: name, area: area, bucket: bucket)
    }

    func testKeyIgnoresCaseAccentsAndPunctuation() {
        XCTAssertEqual(tasteKey("Los Tacos No. 1"), "los tacos no 1")
        XCTAssertEqual(tasteKey("  Café   Lucía "), "cafe lucia")
        XCTAssertEqual(tasteKey("Bar & Grill"), "bar and grill")
        XCTAssertEqual(tasteKey(nil), "")
    }

    func testSameBandShare() {
        let mine = [spot("Dante", "West Village", .loved), spot("Los Tacos No. 1", "Chelsea", .loved),
                    spot("Lucien", "East Village", .fine), spot("Joe's Pizza", "Village", .meh)]
        let theirs = [spot("dante", "west village", .loved), spot("Los Tacos No 1", "Chelsea", .loved),
                      spot("Lucien", "East Village", .loved), spot("Joe's Pizza", "Village", .meh)]
        let match = tasteMatch(mine: mine, theirs: theirs)
        XCTAssertEqual(match.matched, 4)
        XCTAssertEqual(match.sameBand, 3)
        XCTAssertEqual(match.percent, 75)
        XCTAssertEqual(match.bothLoved, ["Dante", "Los Tacos No. 1"])
    }

    /// The ring needs three shared spots.
    func testNoPercentUnderThreeSharedSpots() {
        let mine = [spot("Dante", nil, .loved), spot("Lucien", nil, .loved)]
        let theirs = [spot("Dante", nil, .loved), spot("Lucien", nil, .loved), spot("Insa", nil, .loved)]
        let match = tasteMatch(mine: mine, theirs: theirs)
        XCTAssertEqual(match.matched, 2)
        XCTAssertNil(match.percent)
        XCTAssertNil(TogetherStats(nightsTogether: 0, taste: match).ringPercent)
    }

    func testDifferentAreasAreDifferentPlaces() {
        let mine = [spot("Joe's Pizza", "Greenwich Village", .loved)]
        let theirs = [spot("Joe's Pizza", "Williamsburg", .loved)]
        XCTAssertEqual(tasteMatch(mine: mine, theirs: theirs).matched, 0)
    }

    /// Older stops have no area: they match the name in any area.
    func testMissingAreaMatchesByName() {
        let mine = [spot("Dante", nil, .fine)]
        let theirs = [spot("Dante", "West Village", .fine)]
        let match = tasteMatch(mine: mine, theirs: theirs)
        XCTAssertEqual(match.matched, 1)
        XCTAssertEqual(match.sameBand, 1)
    }

    /// A place ranked on three nights is one shared spot, at its best band.
    func testRepeatVisitsCountOnceAtTheirBestBand() {
        let mine = [spot("Dante", "WV", .fine), spot("Dante", "WV", .loved), spot("Dante", "WV", .meh)]
        let theirs = [spot("Dante", "WV", .loved), spot("Dante", "WV", .fine)]
        let match = tasteMatch(mine: mine, theirs: theirs)
        XCTAssertEqual(match.matched, 1)
        XCTAssertEqual(match.sameBand, 1)
        XCTAssertEqual(match.bothLoved, ["Dante"])
    }

    /// "You both loved …" came out in a different order on each render: the phone's list of
    /// your spots is a dictionary's values. The order is now most visits first, then by name.
    func testBothLovedIsMostVisitedFirstThenByName() {
        let theirs = [spot("Insa", nil, .loved), spot("Dante", nil, .loved), spot("Lucien", nil, .loved),
                      spot("Bar Lucia", nil, .loved), spot("Dante", nil, .loved)]
        let mine = [spot("Lucien", nil, .loved), spot("Insa", nil, .loved), spot("Dante", nil, .loved),
                    spot("bar lucia", nil, .loved), spot("Lucien", nil, .loved), spot("Lucien", nil, .loved)]
        // Lucien 3 + 1, Dante 1 + 2, then Bar Lucia and Insa at 2 each, by name.
        let expected = ["Lucien", "Dante", "bar lucia", "Insa"]
        XCTAssertEqual(tasteMatch(mine: mine, theirs: theirs).bothLoved, expected)
        // Every order of the same spots gives the same line.
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<50 {
            let match = tasteMatch(mine: mine.shuffled(using: &rng), theirs: theirs.shuffled(using: &rng))
            XCTAssertEqual(match.bothLoved, expected)
        }
    }

    func testSortedBothLovedBreaksTiesByName() {
        XCTAssertEqual(sortedBothLoved([("Insa", 2), ("Dante", 2), ("Lucien", 5), ("Café Lucía", 2)]),
                       ["Lucien", "Café Lucía", "Dante", "Insa"])
        XCTAssertEqual(sortedBothLoved([]), [])
    }

    func testUnrankedSpotsAreSkipped() {
        let mine = [spot("Dante", nil, nil), spot("Lucien", nil, .loved)]
        let theirs = [spot("Dante", nil, .loved), spot("Lucien", nil, nil)]
        XCTAssertEqual(tasteMatch(mine: mine, theirs: theirs).matched, 0)
    }

    func testPercentRounds() {
        let names = ["A", "B", "C"]
        let mine = names.map { spot($0, nil, .loved) }
        let theirs = [spot("A", nil, .loved), spot("B", nil, .fine), spot("C", nil, .meh)]
        XCTAssertEqual(tasteMatch(mine: mine, theirs: theirs).percent, 33)
    }

    func testBothLovedLine() {
        XCTAssertNil(bothLovedLine([]))
        XCTAssertEqual(bothLovedLine(["Dante"]), "You both loved Dante.")
        XCTAssertEqual(bothLovedLine(["Dante", "Los Tacos No. 1"]), "You both loved Dante and Los Tacos No. 1.")
        XCTAssertEqual(bothLovedLine(["A", "B", "C", "D"]), "You both loved A, B and 2 more.")
    }

    // MARK: Card

    func testCardLabelsAndVisibility() {
        XCTAssertEqual(TogetherStats(nightsTogether: 1, taste: nil).nightsLabel, "Night out together")
        XCTAssertEqual(TogetherStats(nightsTogether: 3, taste: nil).nightsLabel, "Nights out together")
        XCTAssertFalse(TogetherStats.none.showsCard)
        XCTAssertTrue(TogetherStats(nightsTogether: 1, taste: nil).showsCard)
        let ring = TasteMatch(matched: 4, sameBand: 3, bothLoved: [])
        XCTAssertTrue(TogetherStats(nightsTogether: 0, taste: ring).showsCard)
        XCTAssertEqual(TogetherStats(nightsTogether: 0, taste: ring).ringPercent, 75)
    }
}
