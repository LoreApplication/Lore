import XCTest

// MARK: - 9. Saving a place and going back to it

final class ListsPlaceJourneyTests: SimTestCase {
    /// Lists > Want to try: save a place, open it, see a friend's night there and that it's saved,
    /// then back to the list and to Lists, where its picture opens the same page.
    func testASavedPlaceOpensItsPageAndGoesBack() {
        launch("regular")
        waitForFeed()
        goToTab("lists")
        tap(button("lists.wantToTry"), "the Want to try card")

        // In Maya's headline night (FakeSeed.addHeadline).
        type("Corner Bar", into: field("Search or type a name…"))
        tap(button("Add to list"))
        let tile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Corner Bar, Place")).firstMatch
        wait(tile, "Corner Bar on Want to try")
        dismissKeyboard()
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
}
