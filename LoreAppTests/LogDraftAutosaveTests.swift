import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// New night out keeps what's entered as a draft on the phone, puts it back when the screen
/// reopens, deletes it once the night is saved or discarded, and its X asks before discarding a
/// filled form (Ben, Dec 10: options 1 and 2 together). Each test uses its own temp folder.
@MainActor
final class LogDraftAutosaveTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("LogDraftAutosaveTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func store(owner: String? = "user-a") -> LogDraftStore {
        LogDraftStore(folder: folder, ownerId: { owner })
    }

    /// A new night's screen opening: today's date, nothing entered.
    private func open(_ session: LogDraftSession, prefillDate: String? = nil) -> FlowState {
        var flow = FlowState()
        flow.date = "2026-12-10"
        session.begin(&flow, prefillDate: prefillDate)
        return flow
    }

    private func photo(_ color: UIColor = .orange) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30), format: format).image { ctx in
            color.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        }
    }

    private func stop(_ name: String, _ category: LoreCore.Category = .dinner, minutes: Int = 19 * 60) -> StopDraft {
        StopDraft(tmpId: IDGen.next(), name: name, category: category, timeMinutes: minutes)
    }

    // MARK: Saved once anything is entered

    /// Put back later, the draft still knows which stops Lore filled in, so a new date takes them off.
    func testARestoredDraftKnowsWhatLoreFilledIn() {
        let first = LogDraftSession(store: store())
        var flow = open(first)
        var filled = stop("Employees Only", .drinks)
        filled.photos = [photo()]
        filled.fill = LogStopFill(night: "2026-12-10")
        flow.stops = [filled, stop("Taco Spot")]
        flow.title = "Employees Only, then home"
        flow.filled = LogNightFill(night: "2026-12-10", title: flow.title)
        first.flowChanged(flow)

        let back = open(LogDraftSession(store: store()))
        XCTAssertEqual(back.stops.map(\.fill), [LogStopFill(night: "2026-12-10"), nil], "its photos coming back isn't a change")
        XCTAssertEqual(back.stops[0].photos.count, 1)
        XCTAssertEqual(back.filled, flow.filled)
        XCTAssertEqual(back.stops.filter { LogDateChange.stays($0.fill, on: "2026-12-06") }.map(\.name), ["Taco Spot"])
    }

    func testAnEmptyFormSavesNoDraft() {
        let s = store()
        let session = LogDraftSession(store: s)
        let flow = open(session)
        session.flowChanged(flow)
        XCTAssertFalse(s.hasDraft)
    }

    func testTypingANameSavesTheDraft() {
        let s = store()
        let session = LogDraftSession(store: s)
        var flow = open(session)
        flow.title = "WV Holiday Bar Crawl"
        session.flowChanged(flow)
        XCTAssertTrue(s.hasDraft)
        XCTAssertEqual(s.savedDraft()?.title, "WV Holiday Bar Crawl")
        XCTAssertEqual(s.savedDraft()?.ownerId, "user-a")
    }

    /// Regression: Only me by itself wasn't kept, so the night came back shared.
    func testOnlyMeAloneIsKept() {
        let s = store()
        let session = LogDraftSession(store: s)
        var flow = open(session)
        flow.onlyMe = true
        session.flowChanged(flow)
        XCTAssertEqual(session.closeAction(for: flow), .closeNow, "nothing to ask about")
        let next = LogDraftSession(store: store())
        XCTAssertTrue(open(next).onlyMe)
        XCTAssertTrue(next.restored)
        flow.onlyMe = false
        session.flowChanged(flow)
        XCTAssertFalse(s.hasDraft)
    }

    /// A form that opens as Only me because the typed night is still puts that night back.
    func testANightOpenedAsOnlyMeStillPicksUpWhatWasTyped() {
        let first = LogDraftSession(store: store())
        var flow = open(first)
        flow.onlyMe = true
        flow.stops = [stop("Taco Spot")]
        first.flowChanged(flow)
        var again = FlowState()
        again.date = "2026-12-10"
        again.onlyMe = true
        LogDraftSession(store: store()).begin(&again, prefillDate: nil)
        XCTAssertEqual(again.stops.map(\.name), ["Taco Spot"])
        XCTAssertTrue(again.onlyMe)
    }

    func testChangingOnlyTheDateSavesTheDraft() {
        let s = store()
        let session = LogDraftSession(store: s)
        var flow = open(session)
        flow.date = "2026-12-06"
        session.flowChanged(flow)
        XCTAssertEqual(s.savedDraft()?.date, "2026-12-06")
    }

    /// A stop, then its time, star and photos: each change lands in the draft.
    func testStopsTimesStarAndPhotosAreSaved() throws {
        let s = store()
        let session = LogDraftSession(store: s)
        var flow = open(session)
        flow.stops = [stop("Taco Spot")]
        session.flowChanged(flow)
        XCTAssertEqual(s.savedDraft()?.stops.map(\.name), ["Taco Spot"])

        flow.stops[0].timeMinutes = 20 * 60 + 15
        flow.stops[0].highlight = true
        flow.stops[0].photos = [photo(), photo(.blue)]
        session.flowChanged(flow)
        let saved = try XCTUnwrap(s.savedDraft()?.stops.first)
        XCTAssertEqual(saved.timeMinutes, 20 * 60 + 15)
        XCTAssertTrue(saved.highlight)
        XCTAssertEqual(saved.photoFiles.count, 2)
        XCTAssertEqual(s.photoFiles(), saved.photoFiles.sorted())
    }

    /// Typing on the name re-saves the draft; the photos already on disk are not written again.
    func testPhotosAreWrittenOnce() throws {
        let s = store()
        let session = LogDraftSession(store: s)
        var flow = open(session)
        flow.stops = [stop("Taco Spot")]
        flow.stops[0].photos = [photo()]
        session.flowChanged(flow)
        let first = try XCTUnwrap(s.savedDraft()?.stops.first?.photoFiles)
        flow.title = "T"
        session.flowChanged(flow)
        flow.title = "Ta"
        session.flowChanged(flow)
        XCTAssertEqual(s.savedDraft()?.stops.first?.photoFiles, first)
        XCTAssertEqual(s.photoFiles(), first)
    }

    func testRemovingAPhotoDeletesItsFile() throws {
        let s = store()
        let session = LogDraftSession(store: s)
        var flow = open(session)
        flow.stops = [stop("Taco Spot")]
        flow.stops[0].photos = [photo(), photo(.blue)]
        session.flowChanged(flow)
        XCTAssertEqual(s.photoFiles().count, 2)
        flow.stops[0].photos.removeFirst()
        session.flowChanged(flow)
        XCTAssertEqual(s.photoFiles().count, 1)
        XCTAssertEqual(s.photoFiles(), s.savedDraft()?.stops.first?.photoFiles)
    }

    /// When the JSON can't be written, the photos the JSON on disk still names are kept; the
    /// next save that works tidies them up.
    func testAFailedSaveKeepsThePhotosTheLastDraftNames() throws {
        let s = store()
        let session = LogDraftSession(store: s)
        var flow = open(session)
        flow.stops = [stop("Taco Spot")]
        flow.stops[0].photos = [photo()]
        session.flowChanged(flow)
        let first = try XCTUnwrap(s.savedDraft()?.stops.first?.photoFiles)
        XCTAssertEqual(first.count, 1)

        // draft.json becomes a non-empty folder, so writing the JSON over it fails.
        let jsonPath = folder.appendingPathComponent("draft.json")
        try FileManager.default.removeItem(at: jsonPath)
        try FileManager.default.createDirectory(at: jsonPath, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: jsonPath.appendingPathComponent("blocker"))
        flow.stops[0].photos = [photo(.blue)]
        session.flowChanged(flow)
        XCTAssertEqual(s.photoFiles().count, 2, "a failed save deleted a photo the last draft names")
        XCTAssertTrue(s.photoFiles().contains(first[0]))

        // The next save that works keeps only the photo now on the stop.
        try FileManager.default.removeItem(at: jsonPath)
        flow.title = "Tacos"
        session.flowChanged(flow)
        let now = try XCTUnwrap(s.savedDraft()?.stops.first?.photoFiles)
        XCTAssertEqual(now.count, 1)
        XCTAssertFalse(now.contains(first[0]))
        XCTAssertEqual(s.photoFiles(), now)
    }

    /// Erasing everything again leaves no draft (and no photos) behind.
    func testEmptyingTheFormDeletesTheDraft() {
        let s = store()
        let session = LogDraftSession(store: s)
        var flow = open(session)
        flow.stops = [stop("Taco Spot")]
        flow.stops[0].photos = [photo()]
        session.flowChanged(flow)
        flow.stops = []
        session.flowChanged(flow)
        XCTAssertFalse(s.hasDraft)
        XCTAssertEqual(s.photoFiles(), [])
    }

    // MARK: Restored on reopen

    func testReopeningPutsTheDraftBack() throws {
        let first = LogDraftSession(store: store())
        var flow = open(first)
        flow.title = "WV Holiday Bar Crawl"
        flow.date = "2026-12-06"
        var tacos = stop("Taco Spot", .dinner, minutes: 19 * 60 + 30)
        tacos.area = "Chelsea"
        tacos.price = 1
        tacos.latitude = 40.74
        tacos.longitude = -74.0
        tacos.photos = [photo(), photo(.blue)]
        var bar = stop("Wine Bar", .drinks, minutes: 22 * 60 + 30)
        bar.highlight = true
        flow.stops = [tacos, bar]
        first.flowChanged(flow)

        // The app quits; New night out opens again, empty, with a new store on the same folder.
        let second = LogDraftSession(store: store())
        let reopened = open(second)
        XCTAssertTrue(second.restored)
        XCTAssertEqual(reopened.phase, "log")
        XCTAssertEqual(reopened.title, "WV Holiday Bar Crawl")
        XCTAssertEqual(reopened.date, "2026-12-06")
        XCTAssertEqual(reopened.stops.map(\.name), ["Taco Spot", "Wine Bar"])
        XCTAssertEqual(reopened.stops.map(\.tmpId), [tacos.tmpId, bar.tmpId])
        XCTAssertEqual(reopened.stops.map(\.category), [.dinner, .drinks])
        XCTAssertEqual(reopened.stops.map(\.timeMinutes), [19 * 60 + 30, 22 * 60 + 30])
        XCTAssertEqual(reopened.stops.map(\.highlight), [false, true])
        XCTAssertEqual(reopened.stops[0].area, "Chelsea")
        XCTAssertEqual(reopened.stops[0].price, 1)
        XCTAssertEqual(reopened.stops[0].latitude, 40.74)
        XCTAssertEqual(reopened.stops[0].photos.count, 2)
        XCTAssertEqual(reopened.stops[0].photos[0].size, CGSize(width: 40, height: 30))
        XCTAssertTrue(reopened.stops[1].photos.isEmpty)
        // The X now asks before throwing it away.
        XCTAssertEqual(second.closeAction(for: reopened), .confirmDiscard)

        // Emptying the restored form deletes the draft and drops the "picked up" note.
        var emptied = reopened
        emptied.title = ""
        emptied.date = "2026-12-10"
        emptied.stops = []
        second.flowChanged(emptied)
        XCTAssertFalse(second.restored)
        XCTAssertFalse(store().hasDraft)
    }

    /// A stop still looking up its place when the app quit comes back usable, not spinning
    /// forever (which would keep "Rank this night" disabled).
    func testAStopThatWasStillLookingUpComesBackUsable() {
        let first = LogDraftSession(store: store())
        var flow = open(first)
        var typed = stop("Typed bar", .drinks)
        typed.pending = true
        flow.stops = [typed]
        first.flowChanged(flow)

        let reopened = open(LogDraftSession(store: store()))
        XCTAssertEqual(reopened.stops.map(\.pending), [false])
        XCTAssertEqual(reopened.stops.first?.category, .drinks)
    }

    /// "Smalls?" put back is still a guess, with its Check, not a place Lore is sure of; and
    /// checking it is a change worth saving.
    func testABestGuessComesBackAsAGuess() {
        let first = LogDraftSession(store: store())
        var flow = open(first)
        var guess = stop("Smalls", .drinks, minutes: 80)
        guess.bestGuess = true
        guess.photosInLibrary = 2
        flow.stops = [guess, stop("Wine Bar", .drinks)]
        first.flowChanged(flow)

        let second = LogDraftSession(store: store())
        var reopened = open(second)
        XCTAssertEqual(reopened.stops.map(\.bestGuess), [true, false])
        XCTAssertEqual(reopened.stops.map(\.photosInLibrary), [2, 0])
        reopened.stops[0].bestGuess = false
        second.flowChanged(reopened)
        XCTAssertEqual(open(LogDraftSession(store: store())).stops.map(\.bestGuess), [false, false])
    }

    /// Restored photos are known to the store, so the next save doesn't copy them again.
    func testRestoredPhotosAreNotWrittenAgain() throws {
        let first = LogDraftSession(store: store())
        var flow = open(first)
        flow.stops = [stop("Taco Spot")]
        flow.stops[0].photos = [photo()]
        first.flowChanged(flow)
        let files = store().photoFiles()

        let second = LogDraftSession(store: store())
        var reopened = open(second)
        reopened.title = "Tacos"
        second.flowChanged(reopened)
        XCTAssertEqual(store().photoFiles(), files)
    }

    /// Morning debrief opens the screen on yesterday. With a saved draft, the draft's own date
    /// is the one shown, and the debrief's day isn't counted as something entered.
    func testADraftWinsOverTheDebriefDate() {
        let first = LogDraftSession(store: store())
        var flow = open(first)
        flow.title = "Saturday"
        flow.date = "2026-12-05"
        first.flowChanged(flow)

        let second = LogDraftSession(store: store())
        let reopened = open(second, prefillDate: "2026-12-09")
        XCTAssertEqual(reopened.date, "2026-12-05")
        XCTAssertEqual(second.startDate, "2026-12-09")

        let empty = LogDraftSession(store: LogDraftStore(folder: folder.appendingPathComponent("other"),
                                                         ownerId: { "user-a" }))
        let fresh = open(empty, prefillDate: "2026-12-09")
        XCTAssertEqual(fresh.date, "2026-12-09")
        XCTAssertEqual(empty.closeAction(for: fresh), .closeNow)
    }

    // MARK: Drafts expire after 7 days (Ben, Dec 10)

    /// Saves a draft with two photos at `saved`, then reopens New night out at `reopenedAt`.
    private func reopenDraft(savedAt saved: Date, reopenedAt: Date) -> (LogDraftSession, FlowState, LogDraftStore) {
        let first = LogDraftSession(store: LogDraftStore(folder: folder, ownerId: { "user-a" }, now: { saved }))
        var flow = open(first)
        flow.title = "Last week"
        flow.stops = [stop("Taco Spot")]
        flow.stops[0].photos = [photo(), photo(.blue)]
        first.flowChanged(flow)
        XCTAssertEqual(store().photoFiles().count, 2)
        XCTAssertEqual(store().savedDraft()?.savedAt, saved)

        let later = LogDraftStore(folder: folder, ownerId: { "user-a" }, now: { reopenedAt })
        let second = LogDraftSession(store: later)
        return (second, open(second), later)
    }

    func testASixDayOldDraftIsRestored() {
        let saved = Date(timeIntervalSince1970: 1_800_000_000)
        let (session, reopened, s) = reopenDraft(savedAt: saved, reopenedAt: saved.addingTimeInterval(6 * 86_400))
        XCTAssertTrue(session.restored)
        XCTAssertEqual(reopened.title, "Last week")
        XCTAssertEqual(reopened.stops.first?.photos.count, 2)
        XCTAssertTrue(s.hasDraft)
        XCTAssertEqual(s.photoFiles().count, 2)
    }

    /// An 8-day-old draft isn't put back: it is deleted, photo files included.
    func testAnEightDayOldDraftIsDiscardedWithItsPhotos() {
        let saved = Date(timeIntervalSince1970: 1_800_000_000)
        let (session, reopened, s) = reopenDraft(savedAt: saved, reopenedAt: saved.addingTimeInterval(8 * 86_400))
        XCTAssertFalse(session.restored)
        XCTAssertEqual(reopened.title, "")
        XCTAssertTrue(reopened.stops.isEmpty)
        XCTAssertFalse(s.hasDraft)
        XCTAssertEqual(s.photoFiles(), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertEqual(session.closeAction(for: reopened), .closeNow)
    }

    /// Opening a draft without editing it doesn't restart its 7 days.
    func testReopeningWithoutAnEditKeepsItsAge() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let (session, _, _) = reopenDraft(savedAt: start, reopenedAt: start.addingTimeInterval(6 * 86_400))
        XCTAssertTrue(session.restored)
        XCTAssertEqual(store().savedDraft()?.savedAt, start)

        let later = LogDraftSession(store: LogDraftStore(folder: folder, ownerId: { "user-a" },
                                                         now: { start.addingTimeInterval(8 * 86_400) }))
        let again = open(later)
        XCTAssertFalse(later.restored)
        XCTAssertEqual(again.title, "")
    }

    /// Shows New night out for real, in a window, on `store`'s draft, and lets it settle.
    private func show(_ store: LogDraftStore, prefill: FlowState? = nil, size: DynamicTypeSize = .large,
                      style: UIUserInterfaceStyle = .light, inSteps: Bool = LaunchFlags.nightInSteps,
                      isPresented: Binding<Bool> = .constant(true)) -> UIWindow {
        // The add flow loads your nights as it opens. Signed out, it never tries the network, even
        // on a simulator where someone is signed in.
        let model = AppModel()
        model.isSignedIn = { false }
        let view = AddFlowView(model: model, auth: AuthModel(), isPresented: isPresented,
                               didLogNight: .constant(false), prefill: prefill, draftStore: store, inSteps: inSteps)
            .environment(\.dynamicTypeSize, size)
        let frame = CGRect(origin: .zero, size: XLLayoutProbe.phone)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: frame)
        window.frame = frame
        window.overrideUserInterfaceStyle = style
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        settle()
        return window
    }

    private func settle(_ seconds: TimeInterval = 0.5) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func close(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    /// The same on the real screen: putting the draft back changes the form, which the screen's
    /// own change watcher sees. That isn't an edit, so it must not restart the 7 days either.
    func testTheScreenReopeningADraftKeepsItsAge() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let first = LogDraftSession(store: LogDraftStore(folder: folder, ownerId: { "user-a" }, now: { start }))
        var flow = open(first)
        flow.title = "Last week"
        flow.stops = [stop("Taco Spot")]
        flow.stops[0].photos = [photo()]
        first.flowChanged(flow)

        let window = show(LogDraftStore(folder: folder, ownerId: { "user-a" },
                                        now: { start.addingTimeInterval(6 * 86_400) }))
        defer { close(window) }
        XCTAssertEqual(store().savedDraft()?.title, "Last week")
        XCTAssertEqual(store().savedDraft()?.savedAt, start, "opening the screen restarted the draft's 7 days")
    }

    /// Only a real change is written, but a form emptied and filled in the same way again is.
    func testAnUnchangedFormIsNotSavedAgainButARetypedOneIs() {
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let start = clock
        let s = LogDraftStore(folder: folder, ownerId: { "user-a" }, now: { clock })
        let session = LogDraftSession(store: s)
        let empty = open(session)
        var flow = empty
        flow.title = "Tacos"
        session.flowChanged(flow)
        clock = start.addingTimeInterval(60)
        session.flowChanged(flow)
        XCTAssertEqual(s.savedDraft()?.savedAt, start)

        session.flowChanged(empty)
        XCTAssertFalse(s.hasDraft)
        session.flowChanged(flow)
        XCTAssertEqual(s.savedDraft()?.title, "Tacos")
        XCTAssertEqual(s.savedDraft()?.savedAt, clock)
    }

    /// A save that failed isn't taken for one that worked: the same form is written next time.
    func testAFailedSaveIsTriedAgainForTheSameForm() throws {
        let s = store()
        let session = LogDraftSession(store: s)
        var flow = open(session)
        flow.title = "Tacos"
        // A file where the draft's folder goes, so the folder can't be made.
        try Data("x".utf8).write(to: folder)
        session.flowChanged(flow)
        XCTAssertFalse(s.hasDraft)

        try FileManager.default.removeItem(at: folder)
        session.flowChanged(flow)
        XCTAssertEqual(s.savedDraft()?.title, "Tacos")
    }

    /// "Discard this night?" is the app's own card at every text size, which (unlike a system
    /// dialog) leaves the keyboard up unless told to, covering its buttons.
    func testAskingToDiscardPutsTheKeyboardAway() throws {
        for size in [DynamicTypeSize.large, .accessibility3] {
            var flow = FlowState()
            flow.title = "Tacos"
            let window = show(store(), prefill: flow, size: size, inSteps: false)
            defer { close(window) }
            func field(in view: UIView) -> UIView? {
                if view is UITextField || view is UITextView { return view }
                return view.subviews.lazy.compactMap(field).first
            }
            let name = try XCTUnwrap(field(in: window), "\(size): no text field on New night out")
            XCTAssertTrue(name.becomeFirstResponder(), "\(size)")
            settle(0.2)
            XCTAssertTrue(name.isFirstResponder, "\(size)")

            tap(ScreenshotHarness.tapCloseNotification)
            XCTAssertFalse(name.isFirstResponder, "\(size): the keyboard is still up over the dialog")
            XCTAssertTrue(store().hasDraft, "\(size): asking must not delete the draft")
        }
    }

    /// Runs what one of New night out's buttons runs (see `ScreenshotHarness`), and lets it settle.
    private func tap(_ button: Notification.Name) {
        NotificationCenter.default.post(name: button, object: nil)
        settle()
    }

    /// The RGB of every point down `window` at `x`, as drawn.
    private func column(_ window: UIWindow, x: Int) throws -> [[Int]] {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let cg = try XCTUnwrap(image.cgImage)
        var data = [UInt8](repeating: 0, count: 4 * cg.height)
        data.withUnsafeMutableBytes { bytes in
            let ctx = CGContext(data: bytes.baseAddress, width: 1, height: cg.height, bitsPerComponent: 8,
                                bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.draw(cg, in: CGRect(x: -x, y: 0, width: cg.width, height: cg.height))
        }
        return (0..<cg.height).map { y in (0..<3).map { Int(data[4 * y + $0]) } }
    }

    /// iOS 26's own dialog is see-through glass, and the form's title and date showed through it.
    /// At standard and accessibility text, light and dark, the app's card shows instead: nothing
    /// is presented, the form behind is dimmed, and the card is one solid colour, centered.
    func testTheDiscardDialogIsASolidCenteredCardAtEveryTextSize() throws {
        for style in [UIUserInterfaceStyle.light, .dark] {
            for size in [DynamicTypeSize.large, .accessibility3] {
                let what = "\(style == .dark ? "dark" : "light") \(size)"
                var flow = FlowState()
                flow.title = "WV Holiday Bar Crawl"
                flow.stops = [stop("Taco Spot"), stop("Wine Bar", .drinks, minutes: 22 * 60)]
                let window = show(store(), prefill: flow, size: size, style: style)
                defer { close(window) }
                let formEdge = try column(window, x: 6)

                tap(ScreenshotHarness.tapCloseNotification)
                XCTAssertNil(window.rootViewController?.presentedViewController, "\(what): a system dialog is up")
                let middle = Int(window.bounds.midY)
                let dimmedEdge = try column(window, x: 6)
                XCTAssertLessThan(dimmedEdge[middle].reduce(0, +), formEdge[middle].reduce(0, +),
                                  "\(what): the form isn't dimmed")

                // Down the card's own left padding (between its edge and its text).
                let x = Int(AddFlowView.edgePadding + Theme.spaceLG + Theme.spaceXL / 2)
                let rows = try column(window, x: x)
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                UIColor(Theme.surface).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
                    .getRed(&r, green: &g, blue: &b, alpha: &a)
                let surface = [r, g, b].map { Int(($0 * 255).rounded()) }
                func isCard(_ y: Int) -> Bool { zip(rows[y], surface).allSatisfy { abs($0 - $1) <= 3 } }
                XCTAssertTrue(isCard(middle), "\(what): \(rows[middle]) mid-card, not the surface \(surface)")
                var top = middle, bottom = middle
                while top > 0, isCard(top - 1) { top -= 1 }
                while bottom < rows.count - 1, isCard(bottom + 1) { bottom += 1 }
                XCTAssertGreaterThan(bottom - top, 180, "\(what): the form shows through the card")
                let safe = window.bounds.inset(by: window.safeAreaInsets)
                XCTAssertGreaterThanOrEqual(CGFloat(top), safe.minY, "\(what): card cut off at the top")
                XCTAssertLessThanOrEqual(CGFloat(bottom), safe.maxY, "\(what): card cut off at the bottom")
                XCTAssertEqual(CGFloat(top + bottom) / 2, safe.midY, accuracy: 4, "\(what): card not centered")
            }
        }
    }

    /// The X on the real screen, with an empty form: it closes without asking and leaves no draft.
    func testTheXOnAnEmptyFormClosesTheScreenAndLeavesNoDraft() {
        var shown = true
        let window = show(store(), isPresented: Binding(get: { shown }, set: { shown = $0 }))
        defer { close(window) }
        tap(ScreenshotHarness.tapCloseNotification)
        XCTAssertFalse(shown, "the X on an empty form didn't close it")
        XCTAssertFalse(store().hasDraft)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    /// The buttons on the real screen, with a filled form: the X asks, Keep editing keeps the
    /// draft, and Discard closes the screen and deletes it. Its own test, with one screen: every
    /// New night out still in memory answers these notifications, even one just closed.
    func testDiscardClosesTheScreenAndLeavesNoDraft() {
        var shown = true
        let isPresented = Binding(get: { shown }, set: { shown = $0 })
        var flow = FlowState()
        flow.title = "Tacos"
        flow.stops = [stop("Taco Spot")]
        flow.stops[0].photos = [photo()]
        let filled = show(store(), prefill: flow, isPresented: isPresented)
        defer { close(filled) }
        XCTAssertTrue(store().hasDraft)

        tap(ScreenshotHarness.tapCloseNotification)
        XCTAssertTrue(shown, "the X on a filled form closed it without asking")
        tap(ScreenshotHarness.tapKeepEditingNotification)
        XCTAssertTrue(shown)
        XCTAssertTrue(store().hasDraft, "Keep editing deleted the draft")

        tap(ScreenshotHarness.tapCloseNotification)
        tap(ScreenshotHarness.tapDiscardNotification)
        XCTAssertFalse(shown, "Discard didn't close the screen")
        XCTAssertFalse(store().hasDraft)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "photo files left behind")
    }

    /// Finish later on the real screen: it closes with the night and its photo kept, and the next opening
    /// picks it up.
    func testFinishLaterClosesTheScreenAndKeepsTheNight() {
        var shown = true
        var flow = FlowState()
        flow.title = "WV Holiday Bar Crawl"
        flow.stops = [stop("Dante")]
        flow.stops[0].photos = [photo()]
        let window = show(store(), prefill: flow, isPresented: Binding(get: { shown }, set: { shown = $0 }))
        defer { close(window) }
        tap(ScreenshotHarness.tapFinishLaterNotification)
        XCTAssertTrue(shown, "nothing was asked yet")

        tap(ScreenshotHarness.tapCloseNotification)
        tap(ScreenshotHarness.tapFinishLaterNotification)
        settle(1)
        XCTAssertFalse(shown, "Finish later didn't close the screen")
        let next = LogDraftSession(store: store())
        let back = open(next)
        XCTAssertTrue(next.restored)
        XCTAssertEqual(back.title, "WV Holiday Bar Crawl")
        XCTAssertEqual(back.stops.first?.photos.count, 1)
    }

    /// The question says what the night's opening can really do.
    func testTheCloseQuestionSaysWhatItDoes() throws {
        try ScreenElements.read(DiscardNightDialog(title: LogDraftRules.finishLaterTitle, message: LogDraftRules.finishLaterMessage,
                                                   onFinishLater: {}, onDiscard: {}, onKeepEditing: {})) { elements in
            XCTAssertNotNil(ScreenElements.button("Finish later", in: elements))
            XCTAssertNotNil(ScreenElements.button("Discard", in: elements))
            XCTAssertNil(ScreenElements.button("Keep editing", in: elements))
        }
        // Edit night, and a night this opening keeps no draft of.
        try ScreenElements.read(DiscardNightDialog(onDiscard: {}, onKeepEditing: {})) { elements in
            XCTAssertNil(ScreenElements.button("Finish later", in: elements))
            XCTAssertNotNil(ScreenElements.button("Keep editing", in: elements))
        }
    }

    /// The made-up feed is for screenshots: without `-LoreShotScreen` there is none.
    func testTheScreenshotFeedIsOffInNormalRuns() {
        XCTAssertNil(ScreenshotHarness.screen)
        XCTAssertNil(ScreenshotHarness.feed)
    }

    /// The screenshot screens on the real tabs show nothing while someone is signed in. They must
    /// not delete that person's draft either, or leave the made-up night in its place.
    func testTheRealTabsScreenshotsLeaveASignedInDraftAlone() {
        LogDraftStore.shared.clear()
        addTeardownBlock { @MainActor in LogDraftStore.shared.clear() }
        var mine = FlowState()
        mine.title = "My half-logged night"
        XCTAssertTrue(LogDraftStore.shared.save(mine))
        let auth = AuthModel()
        auth.isLoggedIn = true

        for screen in ["log-empty-close", "log-discard-close"] + ScreenshotHarness.ownFeedScreens.sorted() {
            let window = UIWindow(frame: CGRect(origin: .zero, size: XLLayoutProbe.phone))
            window.rootViewController = UIHostingController(rootView: ScreenshotHarness(screen: screen, auth: auth))
            window.makeKeyAndVisible()
            defer { close(window) }
            settle(0.2)
            XCTAssertEqual(LogDraftStore.shared.savedDraft()?.title, "My half-logged night", screen)
        }
    }

    /// The age counts from the last edit, not from when the draft was started.
    func testEditingADraftResetsItsAge() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let (session, reopened, _) = reopenDraft(savedAt: start, reopenedAt: start.addingTimeInterval(6 * 86_400))
        var edited = reopened
        edited.title = "Last week, still"
        session.flowChanged(edited)
        XCTAssertEqual(store().savedDraft()?.savedAt, start.addingTimeInterval(6 * 86_400))

        let later = LogDraftSession(store: LogDraftStore(folder: folder, ownerId: { "user-a" },
                                                         now: { start.addingTimeInterval(12 * 86_400) }))
        let again = open(later)
        XCTAssertTrue(later.restored)
        XCTAssertEqual(again.title, "Last week, still")
    }

    func testAnotherAccountsDraftIsNotRestoredAndIsDeleted() {
        let first = LogDraftSession(store: store(owner: "user-a"))
        var flow = open(first)
        flow.title = "Mine"
        flow.stops = [stop("Taco Spot")]
        flow.stops[0].photos = [photo()]
        first.flowChanged(flow)

        let other = LogDraftSession(store: store(owner: "user-b"))
        let reopened = open(other)
        XCTAssertFalse(other.restored)
        XCTAssertEqual(reopened.title, "")
        XCTAssertTrue(reopened.stops.isEmpty)
        XCTAssertFalse(store().hasDraft)
        XCTAssertEqual(store().photoFiles(), [])
    }

    /// Who was there is on the page now: kept with the rest, on their own too, and added to whoever a new
    /// opening is for ("Log a night with Mia").
    func testWhoWasThereSurvivesAClose() {
        let ava = SBFriend(id: "ava", username: "ava", displayName: "Ava", avatarUrl: nil)
        let first = LogDraftSession(store: store())
        var flow = open(first)
        XCTAssertEqual(first.closeAction(for: flow), .closeNow)
        flow.tagged = [ava]
        flow.person = "Ava and Leo"
        first.flowChanged(flow)
        XCTAssertEqual(first.closeAction(for: flow), .confirmDiscard)

        let reopened = open(LogDraftSession(store: store()))
        XCTAssertEqual(reopened.tagged, [ava])
        XCTAssertEqual(reopened.person, "Ava and Leo")

        var withMia = FlowState()
        withMia.person = "Mia"
        LogDraftSession(store: store()).begin(&withMia, prefillDate: nil)
        XCTAssertEqual(withMia.tagged, [ava])
        XCTAssertEqual(Set(WhoPeople(person: withMia.person, tagged: withMia.tagged).pending), ["Mia", "Leo"])
    }

    /// Who joined your plan is ticked by Lore as the page opens: with nothing touched there's no draft, and
    /// X just closes. (A draft here would also keep the plan's places out of the night the next morning.)
    func testPeopleLoreTickedAreNotADraft() {
        let ava = SBFriend(id: "ava", username: "ava", displayName: "Ava", avatarUrl: nil)
        let session = LogDraftSession(store: store())
        var flow = open(session)
        let empty = WhoPeople(person: "", tagged: [])
        session.peopleFilledIn(WhoPeople(person: "", tagged: [ava]), before: empty)
        flow.tagged = [ava]
        session.flowChanged(flow)
        XCTAssertFalse(store().hasDraft)
        XCTAssertEqual(session.closeAction(for: flow), .closeNow)

        // Taking her off is yours.
        flow.tagged = []
        session.flowChanged(flow)
        XCTAssertTrue(store().hasDraft)
        XCTAssertEqual(session.closeAction(for: flow), .confirmDiscard)
    }

    /// A form that opens already filled in (screenshots, a future prefill) is a draft at once.
    func testAFilledNewNightIsSavedWhenItOpens() {
        let s = store()
        let session = LogDraftSession(store: s)
        var flow = FlowState()
        flow.title = "Prefilled"
        session.begin(&flow, prefillDate: nil)
        XCTAssertFalse(session.restored)
        XCTAssertEqual(s.savedDraft()?.title, "Prefilled")
    }

    // MARK: Cleared after a successful save

    /// A night opened filled in wrote over a night typed earlier.
    func testAFilledNewNightLeavesAnotherNightsDraftAlone() {
        let s = store()
        let typed = LogDraftSession(store: s)
        var friday = open(typed)
        friday.title = "Smalls"
        typed.flowChanged(friday)

        let filled = LogDraftSession(store: s)
        var saturday = FlowState()
        saturday.date = "2026-12-12"
        saturday.stops = [stop("Dante")]
        filled.begin(&saturday, prefillDate: nil)
        saturday.title = "Dante"
        filled.flowChanged(saturday)
        XCTAssertEqual(s.savedDraft()?.title, "Smalls")
        filled.nightSaved()
        XCTAssertEqual(s.savedDraft()?.title, "Smalls", "still there to finish")

        // The same night opened again is the newer version of it.
        let again = LogDraftSession(store: s)
        var same = FlowState()
        same.date = friday.date
        same.stops = [stop("Dante")]
        again.begin(&same, prefillDate: nil)
        XCTAssertEqual(s.savedDraft()?.stops.map(\.name), ["Dante"])
    }

    /// "Rank it" on the morning draft, then X: its details opened with nothing kept, so what was changed
    /// there was gone if Lore was closed.
    func testRankItThenXKeepsTheNight() {
        let s = store()
        var flow = FlowState()
        flow.phase = "rank"
        flow.date = "2026-12-12"
        flow.title = "Dante, then Smalls"
        flow.stops = [stop("Dante"), stop("Smalls")]
        let session = LogDraftSession.opening(flow, store: s)
        XCTAssertFalse(s.hasDraft)
        flow.phase = "log"
        session.begin(&flow, prefillDate: nil)
        flow.stops.append(stop("Bar Pisellino"))
        session.flowChanged(flow)

        let next = LogDraftSession(store: store())
        XCTAssertEqual(open(next).stops.map(\.name), ["Dante", "Smalls", "Bar Pisellino"])
        session.nightSaved()
        XCTAssertFalse(s.hasDraft)
    }

    /// Ranked without going back, it leaves the night you were typing alone. So do "Rank it too" and a
    /// suggested past night.
    func testRankingAMorningDraftLeavesATypedNightAlone() {
        let s = store()
        let typed = LogDraftSession(store: s)
        var friday = open(typed)
        friday.title = "Smalls"
        typed.flowChanged(friday)
        var ranking = FlowState()
        ranking.phase = "rank"
        ranking.date = "2026-12-12"
        LogDraftSession.opening(ranking, store: s).nightSaved()
        XCTAssertEqual(s.savedDraft()?.title, "Smalls")
        ranking.isImport = true
        XCTAssertNil(LogDraftSession.opening(ranking, store: s).store)
        ranking.isImport = false
        ranking.taggedFromNightId = "6f1c2a3b-4d5e-4f60-8a7b-9c0d1e2f3a4b"
        XCTAssertNil(LogDraftSession.opening(ranking, store: s).store)
    }

    /// Ranked from the morning draft, the night's own typed draft stayed, and "+" opened it again.
    func testANightLoggedAnotherWayTakesItsTypedDraft() {
        let s = store()
        let typed = LogDraftSession(store: s)
        var flow = open(typed)
        flow.title = "Smalls"
        typed.flowChanged(flow)
        s.nightLogged(date: "2026-12-11")
        XCTAssertTrue(s.hasDraft, "another night's stays")
        s.nightLogged(date: flow.date)
        XCTAssertFalse(s.hasDraft)
    }

    func testSavingTheNightDeletesTheDraftAndItsPhotos() {
        let s = store()
        let session = LogDraftSession(store: s)
        var flow = open(session)
        flow.title = "Tacos"
        flow.stops = [stop("Taco Spot")]
        flow.stops[0].photos = [photo()]
        session.flowChanged(flow)
        XCTAssertTrue(s.hasDraft)

        session.nightSaved()
        XCTAssertFalse(s.hasDraft)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "photo files left behind")

        // Nothing after the save writes it back, and the next New night out opens empty.
        session.flowChanged(flow)
        XCTAssertFalse(s.hasDraft)
        let next = LogDraftSession(store: store())
        XCTAssertEqual(open(next).title, "")
        XCTAssertFalse(next.restored)
    }

    // MARK: The X

    func testEmptyFormClosesStraightAway() {
        let session = LogDraftSession(store: store())
        var flow = open(session)
        XCTAssertEqual(session.closeAction(for: flow), .closeNow)
        flow.title = "   "
        XCTAssertEqual(session.closeAction(for: flow), .closeNow, "spaces aren't a name")
    }

    func testFilledFormAsksBeforeDiscarding() {
        let session = LogDraftSession(store: store())
        let empty = open(session)

        var named = empty
        named.title = "Tacos"
        XCTAssertEqual(session.closeAction(for: named), .confirmDiscard)

        var dated = empty
        dated.date = "2026-12-06"
        XCTAssertEqual(session.closeAction(for: dated), .closeNow, "a date alone is nothing to lose")

        var stopped = empty
        stopped.stops = [stop("Taco Spot")]
        XCTAssertEqual(session.closeAction(for: stopped), .confirmDiscard)
    }

    /// Discard deletes the draft, and a photo that finishes loading as the sheet slides away
    /// doesn't bring it back.
    func testDiscardedDraftStaysGone() {
        let s = store()
        let session = LogDraftSession(store: s)
        var flow = open(session)
        flow.stops = [stop("Taco Spot")]
        flow.stops[0].photos = [photo()]
        session.flowChanged(flow)

        session.discard()
        XCTAssertFalse(s.hasDraft)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "photo files left behind")

        flow.stops[0].photos.append(photo(.blue))
        session.flowChanged(flow)
        XCTAssertFalse(s.hasDraft)
        XCTAssertFalse(LogDraftSession(store: store()).restored)
        XCTAssertEqual(open(LogDraftSession(store: store())).stops.count, 0)
    }

    // MARK: Finish later

    /// Closed while a photo was still being encoded, the draft was left without it.
    func testFinishLaterWaitsForPhotosBeingSaved() async {
        let session = LogDraftSession(store: store(), encodesInBackground: true)
        var flow = open(session)
        flow.title = "Smalls"
        flow.onlyMe = true
        flow.person = "Leo"
        flow.stops = [stop("Dante")]
        flow.stops[0].photos = [photo()]
        session.flowChanged(flow)
        XCTAssertEqual(store().photoFiles(), [], "still being encoded")

        let night = flow
        let kept = await session.keepForLater { night }
        XCTAssertTrue(kept)
        let next = LogDraftSession(store: store())
        let back = open(next)
        XCTAssertEqual(back.stops.first?.photos.count, 1)
        XCTAssertTrue(back.onlyMe)
        XCTAssertEqual(back.person, "Leo")

        // Nothing that lands as the sheet slides away changes it.
        flow.title = "Later"
        session.flowChanged(flow)
        XCTAssertEqual(store().savedDraft()?.title, "Smalls")
    }

    /// "7 days" counts from Finish later, on a night opened again and closed as it was too.
    func testFinishLaterStartsTheSevenDaysAgain() async {
        let start = Date(timeIntervalSince1970: 1_800_000_000), sixDays = start.addingTimeInterval(6 * 86_400)
        let (session, reopened, _) = reopenDraft(savedAt: start, reopenedAt: sixDays)
        XCTAssertEqual(store().savedDraft()?.savedAt, start)
        let kept = await session.keepForLater { reopened }
        XCTAssertTrue(kept)
        XCTAssertEqual(store().savedDraft()?.savedAt, sixDays)
    }

    /// It never says a night is kept when it isn't.
    func testFinishLaterSaysWhenItCouldntSave() async throws {
        let session = LogDraftSession(store: store())
        var flow = open(session)
        flow.title = "Smalls"
        try Data("x".utf8).write(to: folder)
        let night = flow
        let failed = await session.keepForLater { night }
        XCTAssertFalse(failed)
        try FileManager.default.removeItem(at: folder)
        let kept = await session.keepForLater { night }
        XCTAssertTrue(kept, "it can be tried again")
    }

    /// There is one draft. A filled-in opening that leaves another night's alone can't keep its own.
    func testFinishLaterIsOnlyOfferedWhereTheNightIsKept() {
        let s = store()
        let typed = LogDraftSession(store: s)
        var friday = open(typed)
        friday.title = "Smalls"
        typed.flowChanged(friday)
        XCTAssertTrue(typed.canFinishLater(friday))

        let other = LogDraftSession(store: s)
        var filled = FlowState()
        filled.date = "2026-01-10"
        filled.stops = [stop("Dante")]
        other.begin(&filled, prefillDate: nil)
        XCTAssertFalse(other.canFinishLater(filled))
        XCTAssertEqual(other.closeAction(for: filled), .confirmDiscard, "it still asks")
        XCTAssertFalse(LogDraftSession(store: nil).canFinishLater(friday))
    }

    // MARK: Only a new night

    func testRankItTooKeepsNoDraftAndLeavesTheSavedOneAlone() {
        let s = store()
        let first = LogDraftSession(store: s)
        var mine = open(first)
        mine.title = "My half-logged night"
        first.flowChanged(mine)

        var rankToo = FlowState()
        rankToo.phase = "rank"
        rankToo.taggedFromNightId = "6f1c2a3b-4d5e-4f60-8a7b-9c0d1e2f3a4b"
        rankToo.title = "Sam's Friday night"
        XCTAssertFalse(LogDraftSession.keepsDraft(rankToo))

        // Even handed a store, a Rank it too flow neither restores nor overwrites the draft.
        let session = LogDraftSession(store: s)
        session.begin(&rankToo, prefillDate: nil)
        session.flowChanged(rankToo)
        XCTAssertFalse(session.restored)
        XCTAssertEqual(rankToo.title, "Sam's Friday night")
        XCTAssertEqual(s.savedDraft()?.title, "My half-logged night")

        // Leaving logging for ranking doesn't overwrite it either.
        var ranking = mine
        ranking.phase = "rank"
        ranking.title = "Auto title"
        first.flowChanged(ranking)
        XCTAssertEqual(s.savedDraft()?.title, "My half-logged night")
        XCTAssertTrue(LogDraftSession.keepsDraft(FlowState()))
    }

    /// "Rank this night" can wait for your nights to load, with a way back to the details. The
    /// draft stays on the phone through the wait, and edits made after going back are saved.
    func testGoingBackFromTheRankWaitKeepsTheDraftAndKeepsSaving() {
        let s = store()
        let session = LogDraftSession(store: s)
        var flow = open(session)
        flow.title = "Tacos"
        flow.stops = [stop("Taco Spot")]
        session.flowChanged(flow)

        flow.phase = "rank"
        session.flowChanged(flow)
        XCTAssertEqual(s.savedDraft()?.title, "Tacos", "waiting to rank dropped the draft")

        // Back: the log screen appears again and asks the session to begin again.
        flow.phase = "log"
        session.begin(&flow, prefillDate: nil)
        XCTAssertEqual(flow.stops.map(\.name), ["Taco Spot"])
        XCTAssertFalse(session.restored, "going back isn't picking up a saved draft")
        flow.title = "WV Holiday Bar Crawl"
        session.flowChanged(flow)
        XCTAssertEqual(s.savedDraft()?.title, "WV Holiday Bar Crawl")
        XCTAssertEqual(session.closeAction(for: flow), .confirmDiscard)
    }

    /// The change signature notices every kind of entry, photos by identity.
    func testSignatureNoticesEveryEntry() {
        var flow = FlowState()
        flow.stops = [stop("Taco Spot")]
        let before = LogDraftSignature(flow)
        XCTAssertEqual(LogDraftSignature(flow), before)
        var changed = flow; changed.title = "x"
        XCTAssertNotEqual(LogDraftSignature(changed), before)
        changed = flow; changed.date = "2026-01-01"
        XCTAssertNotEqual(LogDraftSignature(changed), before)
        changed = flow; changed.stops[0].highlight = true
        XCTAssertNotEqual(LogDraftSignature(changed), before)
        changed = flow; changed.stops[0].timeMinutes += 15
        XCTAssertNotEqual(LogDraftSignature(changed), before)
        changed = flow; changed.stops[0].photos = [photo()]
        XCTAssertNotEqual(LogDraftSignature(changed), before)
        changed = flow; changed.stops[0].area = "Chelsea"
        XCTAssertNotEqual(LogDraftSignature(changed), before)
    }

    // MARK: Tap targets (Dec 10 review, L5)

    /// "Find a friend", "Rank it too", "Compare your ranks" and "Compare with friends" were
    /// about 22pt tall; "Hide" about 24pt. Each is at least 44 x 44pt at every text size.
    func testTextButtonsAreAtLeast44pt() {
        let titles = ["Find a friend", "Search everyone you follow", "I was there →",
                      "Compare your ranks →", "Compare with friends"]
        for size in [DynamicTypeSize.xSmall, .large, .accessibility3] {
            for title in titles {
                let fit = XLLayoutProbe.fittingSize(TextLinkButton(title: title) {}, width: 357, size: size)
                XCTAssertGreaterThanOrEqual(fit.height, 44, "\(title) at \(size): \(fit)")
            }
            let hide = XLLayoutProbe.fittingSize(GetStartedHideButton {}, width: 357, size: size)
            XCTAssertGreaterThanOrEqual(hide.height, 44, "Hide at \(size): \(hide)")
            XCTAssertGreaterThanOrEqual(hide.width, 44, "Hide at \(size): \(hide)")
        }
    }
}
