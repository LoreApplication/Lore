import XCTest

// MARK: - 9. Saving a place and going back to it

final class ListsPlaceJourneyTests: SimTestCase {
    /// Lists > Want to try: open a place saved earlier (`FakeServerSeed`), see a friend's night there and that it's saved,
    /// then back to the list and to Lists, where its picture opens the same page.
    func testASavedPlaceOpensItsPageAndGoesBack() {
        launch("regular")
        waitForFeed()
        goToTab("lists")
        tap(button("lists.wantToTry"), "the Want to try card")

        // In Maya's headline night (FakeSeed.addHeadline).
        let tile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Corner Bar, Place")).firstMatch
        // On a small phone at the largest text it's under the fold.
        scrollTo(tile, "Corner Bar on Want to try")
        tap(tile, "Corner Bar on Want to try")

        wait(app.navigationBars["Place"], "the place page")
        wait(button("Open in Apple Maps"), "the Apple Maps button")
        wait(button("Saved to Want to try"), "Save saying it's saved")
        shot("place-page")
        let night = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", Seed.headline)).firstMatch
        scrollTo(night, "Maya's night at Corner Bar")

        // The bar's only button. Its label is the last screen's title or "Back", by iOS version.
        tap(app.navigationBars["Place"].buttons.firstMatch, "Back")
        wait(tile, "Want to try again")
        tap(app.navigationBars["Want to try"].buttons["Done"].firstMatch, "Done")

        let picture = app.buttons.matching(NSPredicate(format: "label == %@", "Corner Bar")).firstMatch
        wait(picture, "Corner Bar's picture on Lists")
        shot("lists-with-a-saved-place")
        tap(picture, "Corner Bar's picture on Lists")
        wait(app.navigationBars["Place"], "the same page from Lists")
        tap(app.navigationBars["Place"].buttons["Done"].firstMatch, "Done")
        wait(button("lists.wantToTry"), "Lists again")
    }

    /// Someone with nothing saved can bring their places in from Maps.
    func testImportFromMapsIsThereWithNothingSaved() {
        launch("empty")
        wait(button("tab.lists"), "the tabs", timeout: 40)
        goToTab("lists")
        let row = button("lists.importMaps")
        scrollTo(row, "Import from Maps")
        XCTAssertFalse(button("lists.wantToTry").exists, "no empty Want to try")
        shot("lists-import-row")
        tap(row, "Import from Maps")
        wait(text(containing: "Bring your Google Maps saves"), "the import")
    }

    /// The map folds out, a tapped pin says when you were last there, its line opens the place, and the
    /// map folds back.
    func testTheMapFoldsOutAndAPinOpensItsPlace() {
        launch("regular")
        waitForFeed()
        goToTab("lists")
        tap(button("lists.map.toggle"), "Open map")
        let pin = button("lists.map.pin.1")
        wait(pin, "the #1 pin on the open map")
        shot("lists-map-open")
        tap(pin, "the #1 pin")
        tap(button("lists.map.place"), "the line under the map")
        wait(app.navigationBars["Place"], "the pin's place")
        tap(app.navigationBars["Place"].buttons["Done"].firstMatch, "Done")
        tap(button("lists.map.toggle"), "Close map")
        wait(app.buttons["Open map"].firstMatch, "the map folded again")
    }
}
