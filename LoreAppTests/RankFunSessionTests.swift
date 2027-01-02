import XCTest
import UIKit
import LoreCore
@testable import LoreApp

/// The add flow's rank step drives LoreCore's capped `LogRanker` (mockups/rank-fun, R3): gut
/// takes, tonight's showdown, history face-offs, the night pre-filled from its
/// stops, and the Saved reveal. Offline: a local library only.
final class RankFunSessionTests: XCTestCase {

    /// Dinner: d1 (Loved), d2 (Good). One Great night, n1.
    private func library() -> AppDatabase {
        var db = emptyDatabase()
        db.evenings["n1"] = Evening(id: "n1", title: "Last call at Smalls", person: "", date: "2026-12-06",
                                    stopIds: ["d1", "d2"])
        db.items["d1"] = Venue(id: "d1", name: "Los Tacos No. 1", category: .dinner, eveningId: "n1", bucket: .loved)
        db.items["d2"] = Venue(id: "d2", name: "Joe's Pizza", category: .dinner, eveningId: "n1", bucket: .fine)
        db.catRanks[.dinner] = ["d1", "d2"]
        db.eveningRank = ["n1"]
        db.eveningBucket["n1"] = .loved
        return db
    }

    private func photo() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
    }

    /// Lucien (dinner, 7:30 PM), Dante (drinks, 10 PM), Insa (drinks, 11:45 PM), listed out of order.
    private func flow() -> FlowState {
        var f = FlowState()
        f.title = "Jazz at midnight, pizza at 3"
        f.date = "2026-12-12"
        var insa = StopDraft(tmpId: "t3", name: "Insa", category: .drinks, timeMinutes: 23 * 60 + 45)
        insa.photos = [photo()]
        f.stops = [insa,
                   StopDraft(tmpId: "t1", name: "Lucien", category: .dinner, highlight: true, timeMinutes: 19 * 60 + 30),
                   StopDraft(tmpId: "t2", name: "Dante", category: .drinks, timeMinutes: 22 * 60)]
        return f
    }

    private func id(_ s: RankSession, _ name: String) -> String {
        (s.work.evenings[s.eveningId]?.stopIds ?? []).first { s.work.items[$0]?.name == name } ?? "missing"
    }

    /// Back to the night's page is on the first question only: after an answer the same spot is Undo.
    @MainActor
    func testTheFirstQuestionGoesBackAndTheRestUndo() throws {
        let s = RankSession(flow: flow(), db: library())
        var wentBack = 0
        try ScreenElements.onScreen(RankFunFlowView(session: s, onBack: { wentBack += 1 }, loadsPhotos: false), height: 844) { root in
            @MainActor func button(_ label: String) -> NSObject? { ScreenElements.button(label, in: ScreenElements.elements(in: root)) }
            Until.spin { button("Back") != nil }
            XCTAssertNil(button("Undo"))
            XCTAssertTrue(try XCTUnwrap(button("Back")).accessibilityActivate())
            XCTAssertEqual(wentBack, 1)

            s.beginSearch(.loved)
            Until.spin { button("Undo") != nil && button("Back") == nil }
            XCTAssertNotNil(button("Undo"))
            XCTAssertNil(button("Back"))

            s.undoCompare()
            Until.spin { button("Back") != nil }
            XCTAssertNotNil(button("Back"), "nothing is answered again")
        }
        // Opened with an X instead ("Rank it too", a past night).
        try ScreenElements.read(RankFunFlowView(session: RankSession(flow: flow(), db: library()), onClose: {}, loadsPhotos: false),
                                height: 844) { elements in
            XCTAssertNil(ScreenElements.button("Back", in: elements))
        }
    }

    func testThreeStopNightRunsTheCappedFlow() throws {
        let s = RankSession(flow: flow(), db: library())
        let r0 = try XCTUnwrap(s.ranker)
        XCTAssertEqual(r0.stops.map { s.work.items[$0.id]?.name }, ["Lucien", "Dante", "Insa"], "route order")
        XCTAssertEqual(r0.step, .gut(stop: 0), "it opens on the first stop's gut take")
        XCTAssertNotNil(s.stopImages[id(s, "Insa")], "a stop's first photo is on its card")
        XCTAssertTrue(s.work.highlights.isEmpty, "no best-stop star")

        // Gut takes: one tap each, the tap is the answer.
        s.beginSearch(.fine)
        s.beginSearch(.loved)
        s.beginSearch(.loved)
        XCTAssertEqual(s.ranker?.step, .showdown(newId: id(s, "Insa"), opponentId: id(s, "Dante")))
        XCTAssertEqual(s.compareCards()?.newCard.title, "Insa")
        XCTAssertEqual(s.compareCards()?.oppCard.title, "Dante")

        // Undo takes back the gut take... and the showdown is asked again after it.
        s.undoCompare()
        XCTAssertEqual(s.ranker?.step, .gut(stop: 2))
        s.beginSearch(.loved)

        // Insa takes the showdown.
        s.answerCompare(newIsBetter: true)
        // Lucien (Good) against the one Good dinner.
        XCTAssertEqual(s.ranker?.step, .compare(stop: 0, opponentId: "d2"))
        XCTAssertEqual(s.compareCards()?.oppCard.title, "Joe's Pizza")
        XCTAssertFalse(s.finished)
        let landings = try XCTUnwrap(s.ranker?.landings(after: .choose(newIsBetter: false)))
        XCTAssertEqual(landings.map { s.work.items[$0.placement.stopId]?.name }, ["Lucien", "Dante", "Insa"])
        XCTAssertEqual(landings.map { RankFunCopy.rankText($0.placement) }, ["#3", "#2", "#1"], "what's shown between places")

        s.answerCompare(newIsBetter: false)
        // Lucien lands under Joe's; Dante is the first drinks spot; Insa goes above Dante with no
        // question (the showdown decided it). The stops average 6.7, a Good night, and there is
        // no other Good night, so the night needs no face-off: saved.
        XCTAssertTrue(s.finished)
        XCTAssertEqual(s.work.catRanks[.dinner], ["d1", "d2", id(s, "Lucien")])
        XCTAssertEqual(s.work.catRanks[.drinks], [id(s, "Insa"), id(s, "Dante")])
        XCTAssertEqual(s.work.items[id(s, "Lucien")]?.bucket, .fine)
        XCTAssertEqual(s.work.items[id(s, "Insa")]?.bucket, .loved)
        XCTAssertEqual(s.work.eveningRank, ["n1", s.eveningId])
        XCTAssertEqual(s.work.eveningBucket[s.eveningId], .fine)

        let result = try XCTUnwrap(s.result)
        XCTAssertEqual(result.position, 2)
        XCTAssertEqual(result.taps, 5, "3 gut takes, 1 showdown, 1 face-off")
        XCTAssertEqual(result.stopCount, 3)
        XCTAssertEqual(result.spots.map(\.name), ["Insa", "Dante", "Lucien"], "best rank first")
        XCTAssertEqual(result.spots.first?.placement.position, 1)
        XCTAssertFalse(result.anyEstimated)

        XCTAssertFalse(result.isFirstLog)

        // A late Undo after saving changes nothing.
        s.undoCompare()
        XCTAssertTrue(s.finished)
    }

    /// A past night's places are on the page after ranking too. One nobody asked about sits in the
    /// middle of its group, so its rank says it's a guess.
    func testAPastNightsPlacesAreOnThePageToo() throws {
        var f = FlowState()
        f.title = "Two dinners"
        f.date = "2026-11-12"
        f.isImport = true
        f.stops = [StopDraft(tmpId: "t1", name: "Lucien", category: .dinner, timeMinutes: 19 * 60),
                   StopDraft(tmpId: "t2", name: "Smalls", category: .club, timeMinutes: 23 * 60)]
        let s = RankSession(flow: f, db: library())
        s.beginSearch(.fine)
        while !s.finished { s.answerCompare(newIsBetter: false) }
        let result = try XCTUnwrap(s.result)
        XCTAssertEqual(result.stopCount, 2)
        XCTAssertEqual(result.spots.map(\.name), ["Smalls", "Lucien"])
        XCTAssertEqual(result.spots.map { RankFunCopy.inYourList($0.placement) }, ["first in your clubs", "in your restaurants"])
        XCTAssertEqual(result.spots.map(\.placement.estimated), [false, true])
        XCTAssertTrue(result.anyEstimated)
    }

    func testNightFaceOffStartsFromTheStopsBand() throws {
        var db = library()
        db.evenings["n2"] = Evening(id: "n2", title: "Rooftop Fridays", person: "", date: "2026-11-21", stopIds: [])
        db.eveningRank = ["n1", "n2"]
        db.eveningBucket["n2"] = .loved
        var f = FlowState()
        f.title = "Dinner first"
        f.date = "2026-12-12"
        f.stops = [StopDraft(tmpId: "t1", name: "Lucien", category: .coffee)]
        let s = RankSession(flow: f, db: db)
        s.beginSearch(.loved)   // the only coffee spot: no face-off, scores 10: a Great night
        XCTAssertEqual(s.ranker?.nightBand, .loved)
        guard case .night = s.ranker?.step else { return XCTFail("a night face-off") }
        XCTAssertEqual(s.mode, "compare")
        XCTAssertEqual(s.stage, "evening")
        XCTAssertEqual(s.compareCards()?.newCard.title, "Dinner first")
        // Changing the band is a tap; Meh has no other nights, so the night is saved.
        s.beginSearch(.meh)
        XCTAssertTrue(s.finished)
        XCTAssertEqual(s.work.eveningBucket[s.eveningId], .meh)
        XCTAssertEqual(s.result?.position, 3)
        XCTAssertEqual(s.result?.taps, 2)
    }

    /// The first log: nothing to compare against, so no face-offs; only
    /// tonight's showdown asks.
    func testFirstLogAsksOnlyTheShowdownAndCelebrates() throws {
        let s = RankSession(flow: flow(), db: emptyDatabase())
        XCTAssertEqual(s.ranker?.isFirstLog, true)
        s.beginSearch(.fine)    // Lucien
        s.beginSearch(.loved)   // Dante
        s.beginSearch(.loved)   // Insa: Dante and Insa share Drinks and Loved it
        XCTAssertEqual(s.ranker?.step, .showdown(newId: id(s, "Insa"), opponentId: id(s, "Dante")))
        s.answerCompare(newIsBetter: true)
        XCTAssertTrue(s.finished, "no history face-offs, and no other nights")
        let result = try XCTUnwrap(s.result)
        XCTAssertTrue(result.isFirstLog)
        XCTAssertEqual(result.position, 1)
        XCTAssertEqual(result.taps, 4, "3 gut takes and the showdown")
        XCTAssertEqual(s.work.catRanks[.drinks], [id(s, "Insa"), id(s, "Dante")])
    }

    /// Ben's XL review: the showdown's loser faded its text to about 2:1. Only its picture fades.
    func testTheShowdownLoserKeepsFullTextContrast() {
        XCTAssertEqual(RankPhotoCard.fade(true).textOpacity, 1)
        XCTAssertEqual(RankPhotoCard.fade(true).pictureSaturation, 0)
        XCTAssertEqual(RankPhotoCard.fade(false).pictureSaturation, 1)
    }

    // MARK: "Change" on a gut card

    /// None of the guesses were right, and it wasn't dinner either (a user's screenshot, Dec 29 2026).
    func testAStopCanBecomeAnotherPlaceOfAnotherKindOnItsGutCard() throws {
        let s = RankSession(flow: flow(), db: library())
        let lucien = id(s, "Lucien")
        s.changePlace(of: lucien, to: ImportPlace(name: "Employees Only", category: .drinks, area: "New York, NY",
                                                  latitude: 40.7335, longitude: -74.0061))
        XCTAssertEqual(s.work.items[lucien]?.name, "Employees Only")
        XCTAssertEqual(s.work.items[lucien]?.category, .drinks)
        XCTAssertEqual(s.work.items[lucien]?.timeMinutes, 19 * 60 + 30, "same time")
        XCTAssertEqual(s.ranker?.stops.map(\.category), [.drinks, .drinks, .drinks])
        XCTAssertEqual(s.ranker?.step, .gut(stop: 0), "still asking about it")

        // A typed name nothing could place gets no pin.
        s.changePlace(of: lucien, to: ImportPlace(name: "Juniper Room", category: .drinks, latitude: 0, longitude: 0))
        XCTAssertNil(s.work.items[lucien]?.latitude)

        s.logGut(.loved)
        s.changePlace(of: lucien, to: ImportPlace(name: "Dante", category: .drinks, latitude: 40.7, longitude: -74))
        s.logGut(.fine)
        s.logGut(.meh)
        s.changePlace(of: lucien, to: ImportPlace(name: "Smalls", category: .club, latitude: 40.7, longitude: -74))
        XCTAssertEqual(s.work.items[lucien]?.category, .drinks, "not once comparing has started")
    }

    // MARK: The ranking screenshots

    /// Each shot stops on the screen it's named for.
    func testTheRankingShotsReachTheirScreens() throws {
        let night = LogNightShotScreen.session("night")
        guard case .night? = night.ranker?.step else { return XCTFail("not the night's face-off") }

        for (step, places) in [("landed", 1), ("landed-many", 2)] {
            let landed = LogNightShotScreen.session(step)
            XCTAssertEqual(landed.ranker?.landings(after: LogNightShotScreen.settles).count, places, step)
        }

        let plain = LogNightShotScreen.session("faceoff-plain")
        XCTAssertTrue(plain.stopImages.isEmpty, "no photo on either side")
        guard case .compare? = plain.ranker?.step else { return XCTFail("not a face-off") }
    }
}
