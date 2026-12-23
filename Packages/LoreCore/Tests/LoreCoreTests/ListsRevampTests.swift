import XCTest
@testable import LoreCore

/// The Lists tab's revamp (ListsRevamp.swift): the Want to try card's states, a list's preview,
/// its count of places and nights, and the section label's count.
final class ListsRevampTests: XCTestCase {

    // MARK: Want to try

    func testWantToTryIsLoadingUntilTheFirstAnswer() {
        let state = ListsSavedState.make(loaded: false, failed: false, openCount: 0, knownCount: 0)
        XCTAssertEqual(state, .loading)
        XCTAssertNil(state.count, "no count, and no \"0\", while it isn't known")
        XCTAssertNotEqual(state.subtitle, ListsSaved.wantToTrySubtitle(0),
                          "someone with saved places is never told to save their first while it loads")
    }

    func testAFailedFirstLoadSaysSoAndWhatToDo() {
        let state = ListsSavedState.make(loaded: true, failed: true, openCount: 0, knownCount: 0)
        XCTAssertEqual(state, .failed)
        XCTAssertNil(state.count)
        XCTAssertTrue(state.subtitle.hasPrefix("Couldn't load"))
        XCTAssertTrue(state.subtitle.contains("try again"))
    }

    func testPlacesOnScreenStayUpThroughAFailedRefresh() {
        XCTAssertEqual(ListsSavedState.make(loaded: true, failed: true, openCount: 4, knownCount: 6), .filled(4))
        XCTAssertEqual(ListsSavedState.make(loaded: false, failed: false, openCount: 2, knownCount: 2), .filled(2))
    }

    func testAFailedRefreshOverDoneRowsIsStillARealEmpty() {
        let state = ListsSavedState.make(loaded: true, failed: true, openCount: 0, knownCount: 3)
        XCTAssertEqual(state, .empty)
        XCTAssertEqual(state.count, 0)
    }

    func testEmptyAndFilledUseTheSavedCopy() {
        let empty = ListsSavedState.make(loaded: true, failed: false, openCount: 0, knownCount: 0)
        XCTAssertEqual(empty, .empty)
        XCTAssertEqual(empty.subtitle, "Save places for a night out")
        XCTAssertNil(ListsSaved.wantToTryCount(empty.count), "no \"0\" on the card")
        let filled = ListsSavedState.make(loaded: true, failed: false, openCount: 18, knownCount: 20)
        XCTAssertEqual(filled.count, 18)
        XCTAssertEqual(filled.subtitle, "Places you saved")
        XCTAssertEqual(ListsSaved.wantToTrySpoken(filled.count), "Want to try, 18 places")
    }

    func testAFixedCountIsNeverLoadingOrFailed() {
        XCTAssertEqual(ListsSavedState.fixed(18), .filled(18))
        XCTAssertEqual(ListsSavedState.fixed(0), .empty)
        XCTAssertEqual(ListsSavedState.fixed(-2), .empty)
    }

    // MARK: Previews

    func testAPreviewShowsTheFirstThreeAndCountsTheRest() {
        let preview = ListPreview.make(names: ["Attaboy", "Dante", "Smalls", "Lilia", "Le Bain"])
        XCTAssertEqual(preview.names, ["Attaboy", "Dante", "Smalls"])
        XCTAssertEqual(preview.more, 2)
        XCTAssertEqual(preview.line, "Attaboy · Dante · Smalls · +2")
        XCTAssertEqual(preview.moreLine, "and 2 more")
        XCTAssertEqual(preview.spoken, "Attaboy, Dante, Smalls and 2 more")
    }

    func testAPreviewCleansNamesAndShowsAPlaceOnce() {
        let preview = ListPreview.make(names: ["  Trick   Dog ", "trick dog", "", "   ", "Dante"])
        XCTAssertEqual(preview.names, ["Trick Dog", "Dante"])
        XCTAssertEqual(preview.more, 0)
        XCTAssertEqual(preview.line, "Trick Dog · Dante")
        XCTAssertNil(preview.moreLine)
        XCTAssertEqual(preview.spoken, "Trick Dog, Dante")
    }

    func testAPreviewUsesTheListsOwnTotalWhenItKnowsIt() {
        let preview = ListPreview.make(names: ["Attaboy", "Dante", "Smalls"], total: 18)
        XCTAssertEqual(preview.more, 15)
        XCTAssertEqual(preview.moreLine, "and 15 more")
        // A total smaller than the names in hand never gives a negative "more".
        XCTAssertEqual(ListPreview.make(names: ["Attaboy", "Dante"], total: 1).more, 0)
    }

    func testAnEmptyPreviewSaysNothing() {
        for preview in [ListPreview.make(names: []), ListPreview.make(names: ["", " "], total: 9),
                        ListPreview.make(names: ["Attaboy"], limit: 0)] {
            XCTAssertTrue(preview.isEmpty)
            XCTAssertEqual(preview.more, 0)
            XCTAssertNil(preview.line)
            XCTAssertNil(preview.moreLine)
            XCTAssertNil(preview.spoken)
        }
        XCTAssertEqual(ListPreview(names: ["Attaboy"], more: -3).more, 0)
    }

    // MARK: Places and nights

    func testARowWithANightIdIsANight() {
        XCTAssertEqual(ListItemKind.of(sourceNightId: nil), .place)
        XCTAssertEqual(ListItemKind.of(sourceNightId: "  "), .place, "a blank id saves a place")
        XCTAssertEqual(ListItemKind.of(sourceNightId: "n1"), .night)
        XCTAssertNil(ListItemKind.place.caption)
        XCTAssertEqual(ListItemKind.night.caption, "A whole night")
        XCTAssertEqual(ListItemKind.place.spoken(name: "Attaboy"), "Attaboy")
        XCTAssertEqual(ListItemKind.night.spoken(name: "Date night"), "Date night, a whole night")
    }

    func testTheCountLineNamesPlacesAndNights() {
        XCTAssertEqual(ListItems.countLine(places: 0, nights: 0), "No places yet")
        XCTAssertEqual(ListItems.countLine(places: 1, nights: 0), "1 place")
        XCTAssertEqual(ListItems.countLine(places: 12, nights: 0), "12 places")
        XCTAssertEqual(ListItems.countLine(places: 0, nights: 1), "1 night")
        XCTAssertEqual(ListItems.countLine(places: 0, nights: 2), "2 nights")
        XCTAssertEqual(ListItems.countLine(places: 3, nights: 1), "3 places · 1 night")
        XCTAssertEqual(ListItems.countLine(places: -1, nights: -4), "No places yet")
    }

    func testTheCountLineReadsTheRowsNightIds() {
        let ids: [String?] = [nil, "n1", "", nil, "n2"]
        let counts = ListItems.counts(sourceNightIds: ids)
        XCTAssertEqual(counts.places, 3)
        XCTAssertEqual(counts.nights, 2)
        XCTAssertEqual(ListItems.countLine(sourceNightIds: ids), "3 places · 2 nights")
        XCTAssertEqual(ListItems.countLine(sourceNightIds: []), UserLists.countLine(0))
        // Places only: the same words as before the revamp.
        XCTAssertEqual(ListItems.countLine(sourceNightIds: [nil, nil]), UserLists.countLine(2))
    }

    // MARK: Labels and copy

    func testTheListsLabelCountsOnlyWhatIsKnown() {
        XCTAssertNil(ListsOverview.listsTrailing(count: 0, known: true), "no \"0 lists\"")
        XCTAssertNil(ListsOverview.listsTrailing(count: 3, known: false), "not while the lists didn't load")
        XCTAssertEqual(ListsOverview.listsTrailing(count: 1, known: true), "1 list")
        XCTAssertEqual(ListsOverview.listsTrailing(count: 3, known: true), "3 lists")
    }

    func testTheCreateButtonSaysWhenItIsBusy() {
        XCTAssertEqual(ListsOverview.createTitle(saving: false), "Create list")
        XCTAssertEqual(ListsOverview.createTitle(saving: true), "Creating…")
    }

    func testTheCopyInvitesAndNeverCompares() {
        let lines = [ListsOverview.newListHelp, ListsOverview.emptyListLine, ListsOverview.goneLine,
                     ListsSavedState.loading.subtitle, ListsSavedState.failed.subtitle,
                     ListItemKind.night.caption ?? "", ListAddPlaces.emptyLine, ListAddPlaces.searchPrompt]
        for line in lines {
            let lower = line.lowercased()
            XCTAssertFalse(lower.contains("only you"), line)
            XCTAssertFalse(lower.contains("you haven't"), line)
            XCTAssertFalse(line.contains("!"), line)
        }
    }
}
