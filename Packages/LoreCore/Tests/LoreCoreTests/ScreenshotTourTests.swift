import Foundation
import XCTest

/// The PR screenshot tour (`DEFAULT_SCREENS` in scripts/ci-screenshots.sh) shoots the screens a PR
/// changes. #292 review S1: Settings > Privacy's "Link my nights with friends automatically" (on,
/// and after a failed save) wasn't in it. Reads the repo's files, like `GuardrailRegressionTests`,
/// so it stays offline.
final class ScreenshotTourTests: XCTestCase {

    private static let repoRoot: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }   // LoreCoreTests, Tests, LoreCore, Packages, repo
        return url
    }()

    private func text(_ path: String) throws -> String {
        guard let text = try? String(contentsOf: Self.repoRoot.appendingPathComponent(path), encoding: .utf8) else {
            throw XCTSkip("\(path) not reachable from this test run")
        }
        return text
    }

    /// The names in the script's `DEFAULT_SCREENS="…"`.
    private func defaultScreens() throws -> [String] { try screens(in: "DEFAULT_SCREENS") }

    /// The names in one of the script's lists: `DEFAULT_SCREENS`, or `XL_SCREENS` (only shot at the
    /// accessibility sizes).
    private func screens(in list: String) throws -> [String] {
        let script = try text("scripts/ci-screenshots.sh")
        guard let start = script.range(of: "\n\(list)=\""),
              let end = script.range(of: "\"", range: start.upperBound..<script.endIndex) else {
            XCTFail("no \(list) in scripts/ci-screenshots.sh")
            return []
        }
        return script[start.upperBound..<end.lowerBound]
            .split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
    }

    /// The #335 audit found no picture of the weekly recap, Year in Review or ranking, so nobody
    /// could see that streaks show on the recap's sheet, the image it shares and Year in
    /// Review (Ben, Dec 17 2026). They're shot on every PR, at standard and XL text.
    func testTheRecapYearAndRankingAreInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/LoreApp.swift")
        for name in ["rank-recap", "rank-recapimage", "rank-year", "rank-reveal",
                     "rank-board-top10", "rank-profile-top10", "rank-gut", "rank-showdown", "rank-compare",
                     "rank-night"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            let view = String(name.split(separator: "-")[1])
            XCTAssertTrue(harness.contains("\"\(view)\""), "\(name) isn't a harness screen")
        }
    }

    /// The App Store set (scripts/store-screenshots.sh, docs/app-store.md): 6 to 8 dark harness
    /// screens, all of them also shot on PRs, so a broken one is seen before it's in the store.
    func testTheStoreScreenshotsAreInTheTour() throws {
        let standard = try defaultScreens()
        let script = try text("scripts/store-screenshots.sh")
        let start = try XCTUnwrap(script.range(of: "\nSCREENS=\""))
        let end = try XCTUnwrap(script.range(of: "\"", range: start.upperBound..<script.endIndex))
        let store = script[start.upperBound..<end.lowerBound]
            .split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        XCTAssertTrue((6...8).contains(store.count), "\(store)")
        XCTAssertEqual(Set(store).subtracting(standard), [], "not shot on PRs")
        let listing = try text("docs/app-store.md")
        for name in store {
            XCTAssertTrue(name.hasSuffix("-dark"), name)
            XCTAssertTrue(listing.contains("`\(name)`"), "\(name) has no caption in docs/app-store.md")
        }
    }

    /// Each XL-only shot is a further page (`@2`) of a screen that is also shot from the top, and
    /// no screen is shot twice.
    func testXLPagesAreOfScreensInTheTour() throws {
        let standard = try defaultScreens()
        let xl = try screens(in: "XL_SCREENS")
        XCTAssertFalse(xl.isEmpty)
        XCTAssertEqual(Set(standard + xl).count, standard.count + xl.count, "a screen is listed twice")
        for name in xl {
            let parts = name.split(separator: "@")
            XCTAssertEqual(parts.count, 2, "\(name) has no page")
            XCTAssertTrue(standard.contains(String(parts[0])), "\(name)'s first page isn't shot")
        }
    }

    /// A suggested night, the one page it's edited on, and the same with a place added.
    func testTheSuggestedNightsPageIsInTheTour() throws {
        let screens = try defaultScreens()
        XCTAssertTrue(try text("LoreApp/LoreApp.swift").contains("\"import-one-page\""))
        for name in ["import-one-page", "import-one-page-added"] {
            XCTAssertTrue(screens.contains(name) && screens.contains("\(name)-dark"), "\(name) isn't shot on PRs")
        }
    }

    /// Explore in each of its states, on made-up nights, light and dark.
    func testExploreIsInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/LoreApp.swift")
        for name in ["explore-friends", "explore-friends-up", "explore-one-night", "explore-big-night", "explore-no-friends",
                     "explore-no-friends-up", "explore-sheet-mid", "explore-try", "explore-try-plan"] {
            XCTAssertTrue(screens.contains(name) && screens.contains(name + "-dark"), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// Takes on a night, and the morning a friend built last night, light and dark.
    func testTheTakesAreInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/Views/NightTakeViews.swift") + text("LoreApp/Views/AddedNightSheet.swift")
        XCTAssertTrue(try text("LoreApp/LoreApp.swift").contains("NightTakeShotScreen.screens.contains(name)"))
        for name in ["night-take", "night-take-dark", "night-take-in", "night-take-in-dark", "night-takes-own",
                     "night-takes-own-dark", "added-last-night", "added-last-night-dark"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// The permission row in each of its places, light and dark.
    func testThePermissionRowIsInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/Views/PermissionNudgeRow.swift")
        for name in ["nudge-location", "nudge-location-off", "nudge-motion", "nudge-notifications",
                     "nudge-always"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(screens.contains(name + "-dark"), "\(name)-dark isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// Lore picks on the feed, and Explore opened on one of them (Dec 23), light and dark.
    func testThePicksAndTheirPlaceAreInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/LoreApp.swift")
        for name in ["feed-picks", "explore-place"] {
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(screens.contains(name + "-dark"), "\(name)-dark isn't shot on PRs")
        }
    }

    func testTheAutoLinkSettingIsInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/LoreApp.swift")
        for name in ["overlap-settings", "overlap-settings-failed"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// The layout spruce-ups (big titles, edge-to-edge night cards, "the details") are shot on PRs
    /// at standard and XL text, light and dark.
    func testTheLayoutSpruceUpsAreInTheTour() throws {
        let screens = try defaultScreens()
        for name in ["lists", "lists-dark", "nav-activity", "nav-feed", "feed-card", "feed-card-dark",
                     "profile-v2-nights", "profile-v2-friend", "night-page", "night-page-dark",
                     "night-page-details", "night-page-details-dark",
                     "profile-v2-bio-short-dark", "profile-v2-bio-long-dark", "profile-v2-bio-none-dark"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
        }
        let profileShots = try text("LoreApp/Views/ProfileV2Screenshots.swift")
        for name in ["profile-v2-bio-short-dark", "profile-v2-bio-long-dark", "profile-v2-bio-none-dark"] {
            XCTAssertTrue(profileShots.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
        let nightPage = try text("LoreApp/Views/NightRecapView.swift")
        XCTAssertTrue(nightPage.contains("\"night-page-details\""), "night-page-details isn't a harness screen")
    }

    /// The Nights tab from the #1 down (Dec 23): with photos, without, one night, a hidden #1 and a
    /// friend's, plus the pages below the fold.
    func testTheNightsTabIsInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/Views/ProfileShelfScreenshots.swift")
        for name in ["shelf-own", "shelf-own-dark", "shelf-own-hidden", "shelf-own-card", "shelf-own-plain",
                     "shelf-own-plain-dark", "shelf-friend", "shelf-friend-dark"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
        for name in ["profile-v2-nights@2", "profile-v2-nights@3", "profile-v2-nights@4", "shelf-own-plain@2"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
        }
    }

    /// The short night card (Dec 23) is shot on PRs with photos and without, light and dark.
    func testTheShortNightCardIsInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/Views/NightBriefCard.swift")
        for name in ["night-card", "night-card-dark", "night-card-plain", "night-card-plain-dark"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
        XCTAssertNil(harness.range(of: #"\b(Map|MKMapView)\("#, options: .regularExpression),
                     "a live map would go in every card of the feed: it shows a picture of one")
    }

    /// The place page (with photos, without, never been, only a name) and Want to try are shot on
    /// PRs, light and dark, and each is a harness screen.
    func testThePlacePageAndWantToTryAreInTheTour() throws {
        let screens = try defaultScreens()
        let places = try text("LoreApp/Views/PlaceShots.swift")
        XCTAssertTrue(try text("LoreApp/LoreApp.swift").contains("PlaceShots.screens.contains(screen)"))
        for name in ["place-photos", "place-map", "place-new", "place-unknown"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(screens.contains(name + "-dark"), "\(name)-dark isn't shot on PRs")
            XCTAssertTrue(places.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
        let lists = try text("LoreApp/Views/ListsHomeView.swift")
        for name in ["lists-want-to-try", "lists-want-to-try-dark", "lists-map", "lists-map-dark", "lists-rerank-dark",
                     "lists-rerank-pick-dark"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(lists.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// The new-user empty states (Dec 17) are shot on PRs at standard and XL text, and each is a
    /// harness screen.
    func testTheEmptyStatesAreInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/LoreApp.swift") + text("LoreApp/Views/EmptyStateScreenshots.swift")
        for name in ["feed-quiet", "feed-quiet-own", "empty-profile-nights", "empty-profile-gallery",
                     "empty-profile-gallery-solo", "empty-activity", "empty-contacts-none", "empty-contacts-off"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// Only me (Dec 23): a private night's page and its switch are shot on PRs, light and dark.
    func testOnlyMeIsInTheTour() throws {
        let screens = try defaultScreens()
        XCTAssertTrue(try text("LoreApp/LoreApp.swift").contains("OnlyMeShotScreen.screens.contains(name)"))
        let harness = try text("LoreApp/Views/OnlyMe.swift")
        for name in ["night-only-me", "night-only-me-dark", "edit-only-me", "edit-only-me-dark"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// Loading (Dec 23): the feed, Explore and Lore opening are shot on PRs, light and dark.
    func testLoadingIsInTheTour() throws {
        let screens = try defaultScreens()
        XCTAssertTrue(try text("LoreApp/LoreApp.swift").contains("LoadingShots.screens.contains(screen)"))
        let harness = try text("LoreApp/Views/LoreLoader.swift")
        for name in ["loading-feed", "loading-explore", "loading-launch"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(screens.contains(name + "-dark"), "\(name)-dark isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// The Orbit nav (Dec 19 pick) is shot on PRs on Feed and on you, light and dark, as the
    /// mockup's sheet shows it.
    func testTheOrbitNavIsInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/Views/ProfileV2Screenshots.swift")
        for name in ["nav-orbit-feed", "nav-orbit-feed-dark", "nav-orbit-you", "nav-orbit-you-dark",
                     "nav-orbit-flip-dark"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// The People web in the facelift (Ben and Noah's picks, #356) is shot on PRs, at standard and
    /// XL text: your web, the card over it, the 40-person web, a friend's web and their profile
    /// leading with your shared web (many, one and no nights), and the list.
    func testThePeopleWebScreensAreInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/Views/PeopleListScreenshots.swift") + text("LoreApp/Views/ProfileV2Screenshots.swift")
        for name in ["people-web-8", "people-web-40", "people-web-private-card", "people-web-sam-card",
                     "people-web-friend", "people-web-follows", "people-list", "people-list-empty", "people-web-xl",
                     "profile-v2-people", "profile-v2-friend", "profile-v2-friend-dark", "profile-v2-friend-one",
                     "profile-v2-friend-zero", "profile-v2-friend-people", "profile-v2-friend-popup",
                     "profile-v2-friend-popup-dark", "profile-v2-friend-popup-one"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// Your web grows with you: every mockup screen is shot on PRs, and each is a harness screen.
    func testTheWebTierScreensAreInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/Views/WebMomentViews.swift") + text("LoreApp/Views/PeopleListScreenshots.swift")
        for name in ["web-tier-you-1", "web-tier-you-2", "web-tier-you-3", "web-tier-you-4", "web-tier-you-1-light",
                     "web-moment-table", "web-moment-orbit", "web-moment-sky", "web-moment-one",
                     "web-moment-one-light", "web-moment-same", "web-moment-new", "web-moment-solo", "web-import"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// Hall of Fame, reactions and the top-10 rank chip (Dec 19) are shot on PRs, so Noah and Ben
    /// can see the look, and each is a harness screen.
    func testTheHallOfFameIsInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/LoreApp.swift") + text("LoreApp/Views/HallOfFameScreenshots.swift")
        XCTAssertTrue(harness.contains("HallOfFameShots.screens.contains(name)"), "the harness doesn't open them")
        for name in ["hof-reveal-ask", "hof-reveal-ask-dark", "hof-reveal-marked", "hof-reveal-marked-dark",
                     "hof-reveal-full", "hof-reveal-full-dark", "hof-swap", "hof-swap-dark", "hof-orbs-dark", "hof-night", "hof-night-dark", "hof-profile", "hof-profile-dark", "hof-profile-friend",
                     "hof-card", "hof-feed", "hof-feed-dark", "hof-orbs"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// The invite loop (Dec 19): "Who was there?" (returning, added, new user, picked contacts,
    /// light and dark) and the ask rows are shot on PRs, and each is a harness screen.
    func testTheInviteLoopIsInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/Views/WhoSuggestions.swift") + text("LoreApp/Views/NightAsks.swift")
        for name in ["invite-who", "invite-who-dark", "invite-who-light", "invite-who-added", "invite-who-new", "invite-who-new-picked", "invite-who-new-dark", "invite-who-new-contacts", "invite-who-new-contacts-dark", "invite-who-story-hint", "invite-card", "invite-activity-ask", "invite-activity-ask-light", "invite-night-ask", "invite-night-asked", "invite-night-ask-light"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// The night a shared link opens (Dec 24): the whole night, the public version and "not available".
    func testTheSharedNightIsInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/LoreApp.swift")
        for name in ["night", "night-friend", "night-public", "night-gone"] {
            XCTAssertTrue(screens.contains(name) && screens.contains(name + "-dark"), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("case \"\(name)\":"), "\(name) isn't a harness screen")
        }
    }

    /// Adding people (Dec 23): matching an old night's name, the contacts row and Edit night's faces.
    func testAddingPeopleIsInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/Views/EditNightPeople.swift")
        for name in ["who-match", "who-contacts-ask", "who-contacts-limited", "edit-night-people", "edit-night-people-dark"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// The share card (Dec 23) and the page after logging are shot on PRs, and each is a harness screen.
    func testTheShareCardIsInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/Views/StoryCardView.swift") + text("LoreApp/Views/RevealStep.swift")
        for name in ["story-card", "story-card-bright", "story-card-none", "story-card-many", "story-card-long",
                     "story-card-solo", "share-end", "share-end-dark", "share-end-solo"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
        XCTAssertTrue(try text("LoreApp/LoreApp.swift").contains("StoryCardShotScreen(name: name)"), "not in the harness")
    }

    /// The two older card designs (the polaroids with the ticket, the sky card) are drawn only by the
    /// editor, and only when a debug screen asks for one (Noah, Dec 23: "These look terrible").
    func testTheOlderCardsAreOnlyOnDebugScreens() throws {
        let views = CopyLintTests.repoRoot.appendingPathComponent("LoreApp/Views")
        let own: Set<String> = ["ShareCard.swift", "NightSkyView.swift", "ShareCardEditor.swift"]
        for file in try FileManager.default.contentsOfDirectory(atPath: views.path)
        where file.hasSuffix(".swift") && !own.contains(file) {
            let code = try text("LoreApp/Views/\(file)")
            for old in ["ShareCardView(", "ShareCardView.render", "NightSkyCardView", "style: .sky", "style: .polaroids"] {
                XCTAssertFalse(code.contains(old), "\(file) draws an older share card: \(old)")
            }
        }
    }

    /// Activity's own rows (Dec 23) are shot on PRs, light and dark, and each is a harness screen.
    func testActivitysOwnRowsAreInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/Views/ActivityPromptRows.swift")
        for name in ["prompts-activity", "prompts-activity-dark", "prompts-activity-more", "prompts-activity-more-dark"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// "I was there" on a shared route (Dec 23), before and after the tap, light and dark.
    func testIWasThereOnTheRouteIsInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/Views/RouteWereYouThereViews.swift")
        XCTAssertTrue(try text("LoreApp/LoreApp.swift").contains("RouteWereYouThereShots.screens.contains(name)"))
        for name in ["route-were-you-there", "route-were-you-there-dark", "route-added", "route-added-dark"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// First run's intro is shot on PRs at each of its moments, light and dark.
    func testTheFirstRunIntroIsInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/Views/FirstRunIntroView.swift")
        for name in ["intro-stack", "intro-ranked", "intro-fold", "intro-faces", "intro-end", "intro-reduced"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(screens.contains(name + "-dark"), "\(name)-dark isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// New Year's: the look, the week's card and first run's photos step, light and dark.
    func testNewYearsIsInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/Views/NewYearsLookViews.swift")
        XCTAssertTrue(try text("LoreApp/LoreApp.swift").contains("NewYearsShot.screens.contains(name)"))
        for name in ["nye-feed", "nye-midnight", "nye-day", "nye-later", "nye-photos-eve", "nye-photos-after"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(screens.contains(name + "-dark"), "\(name)-dark isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// First run's permission steps (4 to 6 of 6) are shot on PRs, every screen, light and dark.
    func testThePermissionStepsAreInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/Views/PermissionStepsView.swift")
        for name in ["perm-people", "perm-people-later", "perm-people-found", "perm-people-all",
                     "perm-people-limited",
                     "perm-places", "perm-places-later", "perm-notify", "perm-notify-on", "perm-notify-off"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(screens.contains(name + "-dark"), "\(name)-dark isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// "Who can follow you?" at sign-up: as it opens, the other one picked, and not saved.
    func testWhoCanFollowYouIsInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/Views/FirstRunFollowView.swift")
        for name in ["first-run-follow", "first-run-follow-approved", "first-run-follow-unsaved"] {
            XCTAssertTrue(screens.contains(name) && screens.contains(name + "-dark"), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
        XCTAssertTrue(try text("LoreApp/LoreApp.swift").contains("FirstRunFollowShot.screens.contains(name)"))
    }

    /// Sign-up that ends on one night, and the ask on a night out.
    func testSimpleSignUpIsInTheTour() throws {
        let screens = try defaultScreens()
        for page in ["photos", "found", "last", "place", "rank", "card", "friends", "notify"] {
            XCTAssertTrue(screens.contains("simple-start-\(page)") && screens.contains("simple-start-\(page)-dark"),
                          "\(page) isn't shot on PRs")
        }
        XCTAssertTrue(try text("LoreApp/LoreApp.swift").contains("SimpleStartShot.screens.contains(name)"))
    }

    /// Log a night v2: every step of the approved mockup is shot on PRs (dark, plus the light
    /// ones the mockup shows), and each is a step of the harness's LogNightShotScreen.
    func testEveryLogANightStepIsInTheTour() throws {
        let screens = try defaultScreens()
        let shots = try text("LoreApp/Views/LogNightRitual.swift")
        let harness = try text("LoreApp/LoreApp.swift")
        XCTAssertTrue(harness.contains("LogNightShotScreen.screens.contains(name)"), "not in the harness")
        let steps = ["sun", "stars", "stops", "evening", "earlier", "named", "guess", "add", "nophotos", "photos", "photos-added",
                     "photos-empty", "photos-off", "gut", "gut-guess",
                     "showdown", "faceoff", "faceoff-plain", "landed", "landed-many", "night", "reveal", "reveal-good", "reveal-meh", "reveal-first", "reveal-many",
                     "reveal-reduce",
                     "end"]
        for step in steps {
            XCTAssertTrue(screens.contains("lognight-\(step)-dark"), "lognight-\(step)-dark isn't shot on PRs")
            XCTAssertTrue(shots.contains("\"\(step)\""), "\(step) isn't a LogNightShotScreen step")
        }
        for light in ["stops", "photos", "gut", "landed", "reveal", "end"] {
            XCTAssertTrue(screens.contains("lognight-\(light)"), "lognight-\(light) isn't shot on PRs")
        }
        // Its three short screens, in both.
        XCTAssertTrue(harness.contains("LogStepShotScreen.screens.contains(name)"), "not in the harness")
        for step in ["where", "who", "name"].flatMap({ [$0, "\($0)-dark"] }) {
            XCTAssertTrue(screens.contains("lognight-step-\(step)"), "lognight-step-\(step) isn't shot on PRs")
        }
    }

    /// The week's rhythm (Dec 19 mockup): every screen the mockup shows is shot on PRs, and each
    /// is a harness screen.
    func testTheWeeksRhythmIsInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/Views/WeekRhythmShots.swift")
        let names = ["week-mon-feed-dark", "week-mon-feed-quiet-dark", "week-thu-feed-dark", "week-sat-feed-dark",
                     "week-sat-plan-dark", "week-sat-send-dark", "week-thu-send-dark", "week-sat-caught-up-dark",
                     "week-mon-story-row-dark", "week-mon-feed", "week-sat-send", "week-sat-memory",
                     "week-sat-seen", "week-sat-seen-dark"]
        for name in names {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
        XCTAssertTrue(try text("LoreApp/LoreApp.swift").contains("WeekShotScreen(name: name)"), "the harness doesn't route week- screens")
    }

    /// What's mixed in among the feed's nights, light and dark.
    func testTheFeedsMixIsInTheTour() throws {
        let screens = try defaultScreens()
        let views = try text("LoreApp/Views/FeedMixViews.swift")
        for name in ["feed-mix", "feed-mix-dark"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(views.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
        XCTAssertTrue(try text("LoreApp/LoreApp.swift").contains("FeedMixShot.screens.contains(name)"))
    }

    /// The feed's guide and the unlit pieces, light and dark.
    func testTheGuideIsInTheTour() throws {
        let screens = try defaultScreens()
        let views = try text("LoreApp/Views/FirstStepsViews.swift")
        for name in ["guide-feed", "guide-plan", "guide-people", "guide-lit", "guide-sky", "guide-sky-new",
                     "guide-log", "guide-log-first"] {
            XCTAssertTrue(screens.contains(name) && screens.contains(name + "-dark"), "\(name) isn't shot on PRs")
            XCTAssertTrue(views.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
        XCTAssertTrue(try text("LoreApp/LoreApp.swift").contains("FirstStepsShot(name: name)"))
    }

    /// The first-open tips, light and dark.
    func testTheTipsAreInTheTour() throws {
        let screens = try defaultScreens()
        let views = try text("LoreApp/Views/FirstTipsViews.swift")
        for name in ["tips", "tips-dark"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(views.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
        XCTAssertTrue(try text("LoreApp/LoreApp.swift").contains("FirstTipsShot(name: name)"))
    }

    /// #396: `hof-profile` scrolled once, 1.5 s after it appeared, and was captured 4 s after
    /// launch, so a slow start was shot unscrolled, with no Hall of Fame shelf. It now keeps
    /// scrolling, and the script waits longer than the other still screens get.
    func testTheHallOfFameProfileShotHasTimeToScroll() throws {
        let script = try text("scripts/ci-screenshots.sh")
        XCTAssertTrue(script.contains("\n    hof-profile|hof-profile-dark) echo 7 ;;\n"),
                      "hof-profile is captured before its scroll can land")
        let shots = try text("LoreApp/Views/HallOfFameScreenshots.swift")
        XCTAssertTrue(shots.contains("for _ in 0..<10 {"), "hof-profile scrolls only once")
    }

    /// #396 audit: the reveal shots added the add flow's edge padding, which the add flow
    /// doesn't give the reveal, so they didn't look like the app.
    func testTheRevealShotsAreEdgeToEdge() throws {
        let shots = try text("LoreApp/Views/HallOfFameScreenshots.swift")
        XCTAssertFalse(shots.contains("edgePadding"), "a Hall of Fame shot pads the reveal")
        let harness = try text("LoreApp/LoreApp.swift")
        XCTAssertFalse(harness.contains("RevealStepView(result: result, onDone: {})\n                    .padding("),
                       "the reveal demo pads the reveal")
    }

    /// #396 audit: the feed shot had no header or tab bar, and the Make room sheet sat over nothing.
    func testTheHallOfFameShotsShowTheScreensAroundThem() throws {
        let shots = try text("LoreApp/Views/HallOfFameScreenshots.swift")
        XCTAssertTrue(shots.contains("FeedCardsShot(posts: HallOfFameShots.feedPosts"), "the feed has no header or tab bar")
        XCTAssertTrue(shots.contains("reveal.sheet(isPresented:"), "Make room isn't over the reveal")
        XCTAssertTrue(shots.contains("fixture.drawsMap = true"), "the night shot's map is blank offline")
    }

    /// #396 audit: the app fixes that only show on screen, held in the source.
    func testTheHallOfFameViewsKeepTheirAuditFixes() throws {
        let views = try text("LoreApp/Views/HallOfFameViews.swift")
        XCTAssertTrue(views.contains("personFaceColor(id)\n"), "a face differs from the person's avatar")
        XCTAssertTrue(views.contains(".padding(.horizontal, 14).padding(.vertical, 12)\n            .frame(maxWidth: .infinity, minHeight: 92"),
                      "the ask's words can reach the card's edges")
        XCTAssertTrue(views.contains(".overlay(alignment: .topLeading) {\n                        Ellipse()"),
                      "the friends line's glow can stretch its card again")
    }
}
