import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Screenshots of the new screens, so they can be reviewed without a Mac. Each screen is drawn in
/// a real window (so text fields, pickers and scroll views render) in light mode, dark mode, and a
/// large accessibility text size. PNGs go to `Screens/` at the repo root (CI uploads them as the
/// "Screens" artifact) and are attached to the test result.
///
/// The assertions only check that each screen drew something; reviewing the pictures is the point.
@MainActor
final class ScreenSnapshotTests: XCTestCase {

    private static let outDir: URL = {
        var url = URL(fileURLWithPath: #filePath)
        url.deleteLastPathComponent()   // ScreenSnapshotTests.swift
        url.deleteLastPathComponent()   // LoreAppTests
        return url.appendingPathComponent("Screens", isDirectory: true)
    }()

    private let variants: [(style: UIUserInterfaceStyle, size: DynamicTypeSize, name: String)] = [
        (.light, .large, "light"),
        (.dark, .large, "dark"),
        (.light, .accessibility2, "large-text"),
    ]

    // MARK: Helpers

    /// A flow screen as the add flow shows it: 18pt padding on the page background.
    private func flowPage<V: View>(_ view: V) -> some View {
        view.padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.background)
    }

    private func snap<V: View>(_ name: String, height: CGFloat = 844, _ view: V) throws {
        try FileManager.default.createDirectory(at: Self.outDir, withIntermediateDirectories: true)
        for v in variants {
            let host = UIHostingController(rootView: AnyView(view.environment(\.dynamicTypeSize, v.size)))
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
            window.frame = CGRect(x: 0, y: 0, width: 390, height: height)
            window.overrideUserInterfaceStyle = v.style
            window.rootViewController = host
            window.isHidden = false
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            window.isHidden = true
            window.rootViewController = nil

            let file = "\(name)-\(v.name).png"
            let png = try XCTUnwrap(image.pngData(), file)
            XCTAssertGreaterThan(png.count, 2_000, "\(file) looks empty")
            try png.write(to: Self.outDir.appendingPathComponent(file))
            let attachment = XCTAttachment(image: image)
            attachment.name = file
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    private func stop(_ name: String, _ category: LoreCore.Category, _ minutes: Int, area: String? = nil) -> StopDraft {
        StopDraft(tmpId: IDGen.next(), name: name, category: category, highlight: false,
                  area: area, timeMinutes: minutes)
    }

    // MARK: Reveal (#106)

    func testRevealNewBestNight() throws {
        let result = RevealResult(
            nightScore: 9.4, position: 1, total: 12, aggregate: 8.8,
            stops: [], person: "Sam", title: "Tacos and a long walk", bucket: .loved,
            showNightScore: true, showStopScores: true,
            climb: RevealClimb(title: "Rooftop Fridays", wasPosition: 1, nowPosition: 2),
            date: "2026-12-06", nightId: "n")
        try snap("01-reveal-new-best", flowPage(RevealStepView(result: result, onDone: {})))
    }

    func testRevealScoresLocked() throws {
        let result = RevealResult(
            nightScore: 6.1, position: 3, total: 4, aggregate: 6.0,
            stops: [], person: "", title: "Noah's Friday night", bucket: .fine,
            showNightScore: false, showStopScores: false,
            climb: RevealClimb(title: "Karaoke on 2nd Ave", wasPosition: 3, nowPosition: 4),
            date: "2026-12-05", nightId: "n")
        try snap("02-reveal-scores-locked", flowPage(RevealStepView(result: result, onDone: {})))
    }

    // MARK: Logging and ranking (#107)

    func testLogNightEmpty() throws {
        try snap("03-log-empty", flowPage(LogNightView(flow: .constant(FlowState()), auth: AuthModel(), onClose: {})))
    }

    func testLogNightWithStops() throws {
        var flow = FlowState()
        flow.date = "2026-12-06"
        flow.title = "Tacos and a long walk"
        flow.stops = [stop("Los Tacos No. 1", .dinner, 19 * 60 + 40, area: "Chelsea"),
                      stop("High Line", .activity, 21 * 60 + 15, area: "Chelsea"),
                      stop("Dante", .drinks, 22 * 60 + 30, area: "West Village")]
        try snap("04-log-with-stops", flowPage(LogNightView(flow: .constant(flow), auth: AuthModel(), onClose: {})))
    }

    func testRankTriageNight() throws {
        let view = VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: "How did it stack up?", sub: "Now the night as a whole")
            TriageCardView(name: "Tacos and a long walk", isEvening: true, person: "Sam",
                           hint: "You've ranked the stops — but a night is more than its parts.",
                           seed: .loved, onPick: { _ in })
        }
        try snap("05-rank-triage-night", flowPage(view))
    }

    func testRankCompare() throws {
        let new = CardData(title: "Tacos and a long walk", sub: "Dec 6 · with Sam", isNight: true,
                           stops: [("Los Tacos No. 1", .dinner, false), ("Dante", .drinks, true)])
        let old = CardData(title: "Rooftop Fridays", sub: "Nov 21", isNight: true,
                           stops: [("Westlight", .drinks, false)])
        let view = VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: "How did it stack up?", sub: "Now the night as a whole")
            CompareCardView(newCard: new, oppCard: old, canUndo: true, onChoose: { _ in })
        }
        try snap("06-rank-compare", flowPage(view))
    }

    func testWhoWasThere() throws {
        let friends = [SBFriend(id: "1", username: "sam", displayName: "Sam", avatarUrl: nil),
                       SBFriend(id: "2", username: "priya", displayName: "Priya", avatarUrl: nil)]
        let view = WhoWasThereView(person: .constant(""), tagged: .constant(friends),
                                   onSave: { _, _ in }, onSkip: {})
        try snap("07-who-was-there", flowPage(view))
    }

    // MARK: Weekly recap (#108)

    func testWeeklyRecapSheet() throws {
        let recap = WeeklyRecap(weekStart: "2026-11-30", weekEnd: "2026-12-06", nights: 3, stops: 7,
                                best: RecapBest(title: "Tacos and a long walk", position: 1, total: 12),
                                newSpots: ["Dante", "Lucien"], people: ["Sam", "Priya", "Jordan", "Mo"])
        try snap("08-weekly-recap", WeeklyRecapView(recap: recap, streak: 3, isPresented: .constant(true)))
    }

    func testWeeklyRecapBanner() throws {
        let recap = WeeklyRecap(weekStart: "2026-11-30", weekEnd: "2026-12-06", nights: 3, stops: 7,
                                best: nil, newSpots: [], people: [])
        let view = VStack { WeeklyRecapBanner(recap: recap, onOpen: {}, onDismiss: {}) }
            .padding(Theme.spaceLG)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.background)
        try snap("09-weekly-recap-card", height: 300, view)
    }

    // MARK: Compare with friends (#109)

    func testCompareWithFriends() throws {
        let sides = [CompareSide(name: "noah", position: 1, bucket: .loved, isMe: true),
                     CompareSide(name: "Sam", position: 4, bucket: .fine, isMe: false),
                     CompareSide(name: "Priya", position: nil, bucket: nil, isMe: false)]
        let view = VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: "Tacos and a long walk", sub: "Dec 6 · you and Sam and Priya were there", onClose: {})
            CompareCards(sides: sides)
        }
        try snap("10-compare-friends", flowPage(view))
    }
}
