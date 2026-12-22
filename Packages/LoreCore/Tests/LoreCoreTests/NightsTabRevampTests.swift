import XCTest
@testable import LoreCore

/// The Nights tab's header, filters and month sections (Launch 1.1, Option A). All of it is your
/// own nights; a filter is only offered while a night matches it, so none opens an empty list.
final class NightsTabRevampTests: XCTestCase {
    private let english = Locale(identifier: "en_US")

    /// Six ranked nights, best first: three in December 2026, two in November, one in 2025.
    private var library: [NightsTabNight] {
        NightsTab.nights(
            rankedIds: ["a", "b", "c", "d", "e", "f"],
            dates: ["a": "2026-11-07", "b": "2026-12-19", "c": "2025-06-01", "d": "2026-12-19",
                    "e": "2026-12-05", "f": "2026-11-21"],
            lovedIds: ["a", "b", "d"],
            hallOfFameIds: ["A"],
            photoCounts: ["b": 4, "e": 1, "f": 0])
    }

    // MARK: Building the nights

    func testNightsKeepTheRankingAndReadTheirMarks() {
        let nights = library
        XCTAssertEqual(nights.map(\.id), ["a", "b", "c", "d", "e", "f"])
        XCTAssertEqual(nights.map(\.rank), [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(nights.filter(\.loved).map(\.id), ["a", "b", "d"])
        XCTAssertEqual(nights.filter(\.hasPhotos).map(\.id), ["b", "e"], "a night with 0 photos has none")
    }

    func testHallOfFameIdsMatchWhateverTheirCase() {
        XCTAssertEqual(library.filter(\.hallOfFame).map(\.id), ["a"], "the server's ids are lowercase")
        let upper = NightsTab.nights(rankedIds: ["ABC-1"], dates: [:], hallOfFameIds: ["abc-1"])
        XCTAssertTrue(upper[0].hallOfFame)
    }

    func testARepeatedIdIsListedOnceAtItsFirstRank() {
        let nights = NightsTab.nights(rankedIds: ["a", "b", "a", "c"], dates: [:])
        XCTAssertEqual(nights.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(nights.map(\.rank), [1, 2, 3])
    }

    func testANightWithNoStoredDateHasAnEmptyOne() {
        XCTAssertEqual(NightsTab.nights(rankedIds: ["x"], dates: [:])[0].date, "")
    }

    // MARK: Filters

    func testFiltersAreOfferedOnlyWhileANightMatches() {
        XCTAssertEqual(NightsTab.availableFilters(library), [.all, .hallOfFame, .loved, .photos])
        let plain = NightsTab.nights(rankedIds: ["a", "b"], dates: [:], lovedIds: ["b"])
        XCTAssertEqual(NightsTab.availableFilters(plain), [.all, .loved])
        XCTAssertEqual(NightsTab.availableFilters([]), [], "nothing to filter with no nights")
    }

    func testTheRailShowsOnlyWithSomethingToNarrowTo() {
        XCTAssertTrue(NightsTab.showsFilters(library))
        XCTAssertFalse(NightsTab.showsFilters(NightsTab.nights(rankedIds: ["a"], dates: [:])), "All alone is no choice")
        XCTAssertFalse(NightsTab.showsFilters([]))
    }

    func testAFilterWithNoNightsLeftFallsBackToAll() {
        let noneMarked = NightsTab.nights(rankedIds: ["a", "b"], dates: [:], lovedIds: ["a"])
        XCTAssertEqual(NightsTab.resolved(.hallOfFame, nights: noneMarked), .all)
        XCTAssertEqual(NightsTab.resolved(.loved, nights: noneMarked), .loved)
        XCTAssertEqual(NightsTab.listed(noneMarked, filter: .hallOfFame, order: .best).map(\.id), ["a", "b"],
                       "never an empty list")
    }

    func testEachFilterKeepsItsOwnNights() {
        XCTAssertEqual(NightsTab.listed(library, filter: .all, order: .best).map(\.id), ["a", "b", "c", "d", "e", "f"])
        XCTAssertEqual(NightsTab.listed(library, filter: .hallOfFame, order: .best).map(\.id), ["a"])
        XCTAssertEqual(NightsTab.listed(library, filter: .loved, order: .best).map(\.id), ["a", "b", "d"])
        XCTAssertEqual(NightsTab.listed(library, filter: .photos, order: .best).map(\.id), ["b", "e"])
    }

    func testNoFilterSinglesOutALowNight() {
        // Emotion guardrails: the rail narrows to what you loved, marked or photographed, never to
        // what went badly.
        let titles = NightsTabFilter.allCases.flatMap { [$0.title, $0.heading] }.map { $0.lowercased() }
        for word in ["meh", "not great", "worst", "bad", "fine"] {
            XCTAssertFalse(titles.contains { $0.contains(word) }, word)
        }
    }

    func testTheHallOfFameIsNamedAsItIsEverywhere() {
        XCTAssertEqual(NightsTabFilter.hallOfFame.title, "Hall of Fame")
        XCTAssertEqual(NightsTabFilter.hallOfFame.heading, "Hall of Fame")
        XCTAssertEqual(NightsTab.hallOfFameSpoken, "In your Hall of Fame")
    }

    func testTitlesAndHeadings() {
        XCTAssertEqual(NightsTabFilter.allCases.map(\.title), ["All", "Hall of Fame", "Loved it", "Photos"])
        XCTAssertEqual(NightsTabFilter.all.heading, "Every night")
        XCTAssertEqual(SpruceTitle.text(NightsTabFilter.all.heading), "every night")
        XCTAssertEqual(NightsTabFilter.photos.heading, "With photos")
        XCTAssertEqual(Set(NightsTabFilter.allCases.map(\.id)).count, NightsTabFilter.allCases.count)
    }

    // MARK: Order

    func testNewestFirstSortsByDateAndKeepsTheRankingWithinADay() {
        let ids = NightsTab.listed(library, filter: .all, order: .newest).map(\.id)
        XCTAssertEqual(ids, ["b", "d", "e", "f", "a", "c"], "b (#2) and d (#4) share Dec 19: the better one first")
    }

    func testNewestFirstMatchesTheTimelineTheTabAlreadyShowed() {
        let ranked = ["a", "b", "c", "d", "e", "f"]
        let dates = Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0.date) })
        XCTAssertEqual(NightsTab.listed(library, filter: .all, order: .newest).map(\.id),
                       profileTimelineNightIds(rankedIds: ranked, dates: dates))
    }

    func testUndatedNightsGoLastNewestFirst() {
        let nights = NightsTab.nights(rankedIds: ["x", "y", "z"], dates: ["y": "2026-01-02", "z": "2026-03-04"])
        XCTAssertEqual(NightsTab.listed(nights, filter: .all, order: .newest).map(\.id), ["z", "y", "x"])
    }

    func testBestFirstIsTheRankingWithTheTopNightIncluded() {
        let shuffled = Array(library.reversed())
        XCTAssertEqual(NightsTab.listed(shuffled, filter: .all, order: .best).map(\.id), ["a", "b", "c", "d", "e", "f"])
    }

    // MARK: Sections

    func testNewestFirstIsGroupedByMonthNewestMonthFirst() {
        let listed = NightsTab.listed(library, filter: .all, order: .newest)
        let sections = NightsTab.sections(listed, order: .newest, locale: english)
        XCTAssertEqual(sections.map(\.id), ["2026-12", "2026-11", "2025-06"])
        XCTAssertEqual(sections.map(\.title), ["December 2026", "November 2026", "June 2025"])
        XCTAssertEqual(sections.map(\.countLabel), ["3 nights", "2 nights", "1 night"])
        XCTAssertEqual(sections.map(\.nightIds), [["b", "d", "e"], ["f", "a"], ["c"]])
    }

    func testEveryListedNightIsInExactlyOneSection() {
        for order in ProfileNightsOrder.allCases {
            for filter in NightsTabFilter.allCases {
                let listed = NightsTab.listed(library, filter: filter, order: order)
                let ids = NightsTab.sections(listed, order: order, locale: english).flatMap(\.nightIds)
                XCTAssertEqual(ids, listed.map(\.id), "\(order) \(filter)")
            }
        }
    }

    func testBestFirstIsOneSectionWithNoLabel() {
        let listed = NightsTab.listed(library, filter: .all, order: .best)
        let sections = NightsTab.sections(listed, order: .best, locale: english)
        XCTAssertEqual(sections.count, 1)
        XCTAssertNil(sections[0].title, "a ranking doesn't run by month")
        XCTAssertNil(sections[0].countLabel)
        XCTAssertEqual(sections[0].nightIds, ["a", "b", "c", "d", "e", "f"])
    }

    func testUndatedNightsGetTheirOwnLabelledSection() {
        let nights = NightsTab.nights(rankedIds: ["x", "y"], dates: ["y": "2026-01-02", "x": "soon"])
        let listed = NightsTab.listed(nights, filter: .all, order: .newest)
        let sections = NightsTab.sections(listed, order: .newest, locale: english)
        XCTAssertEqual(Set(sections.map(\.id)), ["2026-01", "undated"])
        XCTAssertEqual(sections.first { $0.id == "undated" }?.title, NightsTab.undatedTitle)
        XCTAssertEqual(sections.first { $0.id == "undated" }?.nightIds, ["x"])
    }

    func testSectionIdsAreUnique() {
        let listed = NightsTab.listed(library, filter: .all, order: .newest)
        let ids = NightsTab.sections(listed, order: .newest, locale: english).map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testNoNightsNoSections() {
        XCTAssertEqual(NightsTab.sections([], order: .newest, locale: english), [])
        XCTAssertEqual(NightsTab.sections([], order: .best, locale: english), [])
    }

    func testAFilteredListKeepsItsMonths() {
        let listed = NightsTab.listed(library, filter: .loved, order: .newest)
        let sections = NightsTab.sections(listed, order: .newest, locale: english)
        XCTAssertEqual(sections.map(\.title), ["December 2026", "November 2026"])
        XCTAssertEqual(sections.map(\.countLabel), ["2 nights", "1 night"])
    }

    // MARK: Words

    func testCounts() {
        XCTAssertEqual(NightsTab.nightsLabel(1), "1 night")
        XCTAssertEqual(NightsTab.nightsLabel(24), "24 nights")
        XCTAssertEqual(NightsTab.nightsLabel(0), "0 nights")
        XCTAssertEqual(NightsTab.countLabel(shown: 24, total: 24), "24 nights")
        XCTAssertEqual(NightsTab.countLabel(shown: 3, total: 24), "3 of 24 nights")
        XCTAssertEqual(NightsTab.countLabel(shown: 1, total: 1), "1 night")
        XCTAssertEqual(NightsTab.countLabel(shown: 1, total: 2), "1 of 2 nights")
    }

    func testTheHeaderCountFollowsTheFilterInForce() {
        let total = library.count
        let loved = NightsTab.listed(library, filter: .loved, order: .newest).count
        XCTAssertEqual(NightsTab.countLabel(shown: loved, total: total), "3 of 6 nights")
        let all = NightsTab.listed(library, filter: .all, order: .newest).count
        XCTAssertEqual(NightsTab.countLabel(shown: all, total: total), "6 nights")
    }

    func testFilterPillsReadTheirCount() {
        XCTAssertEqual(NightsTab.filterSpoken(.all, nights: library), "All, 6 nights")
        XCTAssertEqual(NightsTab.filterSpoken(.hallOfFame, nights: library), "Hall of Fame, 1 night")
        XCTAssertEqual(NightsTab.filterSpoken(.photos, nights: library), "Photos, 2 nights")
    }

    func testCopyHasNoMiddleDots() {
        // The lines wrap on their own; a " · " would hang at a line's end at large text.
        let strings = [NightsTab.countLabel(shown: 3, total: 24), NightsTab.filterSpoken(.loved, nights: library),
                       NightsTab.monthSpoken(title: "December 2026", nightCount: 3), NightsTab.hallOfFameSpoken]
        for s in strings { XCTAssertFalse(s.contains("·"), s) }
    }

    // MARK: The calendar

    func testNightsInAMonth() {
        let days = library.map(\.date)
        XCTAssertEqual(NightsTab.nightCount(storedDays: days, in: CalendarMonth(year: 2026, month: 12)), 3)
        XCTAssertEqual(NightsTab.nightCount(storedDays: days, in: CalendarMonth(year: 2026, month: 11)), 2)
        XCTAssertEqual(NightsTab.nightCount(storedDays: days, in: CalendarMonth(year: 2026, month: 10)), 0)
        XCTAssertEqual(NightsTab.nightCount(storedDays: ["", "soon"], in: CalendarMonth(year: 2026, month: 12)), 0)
    }

    func testAQuietMonthIsNeverCountedOutLoud() {
        XCTAssertNil(NightsTab.monthCountLabel(0), "no \"0 nights\" on an empty month")
        XCTAssertEqual(NightsTab.monthCountLabel(1), "1 night")
        XCTAssertEqual(NightsTab.monthCountLabel(3), "3 nights")
        XCTAssertEqual(NightsTab.monthSpoken(title: "October 2026", nightCount: 0), "October 2026")
        XCTAssertEqual(NightsTab.monthSpoken(title: "December 2026", nightCount: 3), "December 2026, 3 nights")
    }

    func testASecondNightOnADayIsMarked() {
        XCTAssertNil(NightsTab.extraNightsMark(nightsOnDay: 0))
        XCTAssertNil(NightsTab.extraNightsMark(nightsOnDay: 1))
        XCTAssertEqual(NightsTab.extraNightsMark(nightsOnDay: 2), "+1")
        XCTAssertEqual(NightsTab.extraNightsMark(nightsOnDay: 3), "+2")
    }

    // MARK: Building the list

    /// The Pro Max profile freeze was a lazy stack of 3 nights that never settled.
    func testAShortListIsBuiltWhole() {
        for count in [0, 1, 3, NightsTab.builtWholeLimit] {
            XCTAssertTrue(NightsTab.buildsWholeList(count: count), "\(count) nights")
        }
    }

    /// #230: 60 cards at once were 924 accessibility elements.
    func testALongHistoryStaysLazy() {
        for count in [NightsTab.builtWholeLimit + 1, 60, 1_000] {
            XCTAssertFalse(NightsTab.buildsWholeList(count: count), "\(count) nights")
        }
    }

    // MARK: The card

    func testTheCardsLineIsWhoThenWhenThenWhere() {
        XCTAssertEqual(NightsTab.cardMetaParts(with: "with Sam", dateLabel: "Dec 5", area: "East Village"),
                       ["with Sam", "Dec 5", "East Village"])
        XCTAssertEqual(NightsTab.cardMetaParts(with: nil, dateLabel: "Dec 5", area: nil), ["Dec 5"])
        XCTAssertEqual(NightsTab.cardMetaParts(with: nil, dateLabel: "Dec 5", area: "  "), ["Dec 5"], "a blank area is left out")
        XCTAssertEqual(NightsTab.cardMetaParts(with: "with Sam", dateLabel: "", area: " Brooklyn, NY "),
                       ["with Sam", "Brooklyn, NY"])
    }

    func testTheCardsAreaIsWhereMostOfTheNightWas() {
        // The card reads the same rule as the night page's "where?" (`NightDetails.neighbourhood`).
        let stops = [NightDetailStop(name: "Lucien", area: "East Village", timeMinutes: nil, highlight: false),
                     NightDetailStop(name: "Insa", area: "Gowanus", timeMinutes: nil, highlight: true),
                     NightDetailStop(name: "Sunny's", area: "gowanus", timeMinutes: nil, highlight: false)]
        let area = NightDetails.neighbourhood(stops)
        XCTAssertEqual(NightsTab.cardMetaParts(with: nil, dateLabel: "Dec 5", area: area), ["Dec 5", "Gowanus"])
    }
}
