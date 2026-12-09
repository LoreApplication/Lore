import SwiftUI

@main
struct LoreApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var auth = AuthModel()
    @StateObject private var location = LocationManager.shared

    init() {
        #if DEBUG
        // Screenshot mode: no network, no error reports, made-up data (see DemoMode).
        if DemoMode.isOn { DemoMode.prepare(); return }
        #endif
        // Crash and error reporting: MetricKit diagnostics and app errors, sent to Supabase.
        ErrorReporter.start()
        // AsyncImage loads through URLSession.shared, whose default cache (about 512 KB in memory)
        // is too small to hold a screen of photos, so feeds and profiles re-downloaded them on
        // every scroll. 50 MB in memory and 200 MB on disk keeps recent photos and avatars.
        URLCache.shared = URLCache(memoryCapacity: 50 * 1024 * 1024,
                                   diskCapacity: 200 * 1024 * 1024)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if auth.isLoggedIn {
                    RootView(auth: auth)
                } else {
                    LoginView(auth: auth)
                }
            }
            .tint(Theme.accent)
            .foregroundColor(Theme.text)
            .onOpenURL { url in
                if PasswordResetLink.isResetLink(url) {
                    Task { await auth.handlePasswordResetLink(url) }
                } else {
                    handleInvite(url)
                }
            }
            .sheet(isPresented: $auth.passwordRecoveryPending) {
                SetNewPasswordView(auth: auth)
            }
            .task {
                #if DEBUG
                if DemoMode.isOn { return }
                #endif
                if auth.isLoggedIn {
                    location.requestPermission()
                    location.startMonitoring()
                }
            }
        }
    }

    private func handleInvite(_ url: URL) {
        if let code = Invite.code(from: url) {
            auth.pendingInviteCode = code
        }
    }
}

#if DEBUG
// MARK: - Demo mode (DEBUG builds only)

/// App Store screenshot / preview mode. Launch with `-LoreDemoMode -LoreDemoScreen <screen>`.
/// It skips sign-in, fills the app with made-up nights and friends, and blocks every
/// network request, so nothing touches the real backend or real people's data.
/// Screens: nights, stops, compare, reveal, feed, signup, sharecards, sharecard1-3, preview.
/// Placeholder photos are read from the app's Documents/demo-photos folder (copied in by
/// the asset script); none of this code exists in Release builds.
enum DemoMode {
    static let isOn = ProcessInfo.processInfo.arguments.contains("-LoreDemoMode")
    static var screen: String { UserDefaults.standard.string(forKey: "LoreDemoScreen") ?? "feed" }

    static func prepare() {
        URLProtocol.registerClass(DemoURLProtocol.self)
        UserDefaults.standard.set(true, forKey: "push.promptDismissed")
        Onboarding.markDone()
    }

    /// The stops step scrolls to the bottom in screenshots and the preview, so all three
    /// stops and "Rank this night →" are on screen. Nil leaves normal scrolling alone. On iPad
    /// the demo sheet is tall enough to fit it all, so it needs no anchor.
    static var stopsScrollAnchor: UnitPoint? {
        isOn && ["stops", "preview"].contains(screen) && UIDevice.current.userInterfaceIdiom != .pad
            ? .bottom : nil
    }

    /// The add flow's starting state for the current screen.
    static func initialFlow() -> FlowState? {
        var f = FlowState()
        f.title = "NYE on the Lower East Side"
        f.person = "the crew"
        f.date = "2026-12-31"
        switch screen {
        case "stops":
            f.phase = "stops"; f.stops = DemoData.nyeStops()
        case "compare", "reveal":
            f.phase = "rank"; f.stops = DemoData.nyeStops()
        case "preview":
            f.phase = "details"
        default:
            return nil
        }
        return f
    }

    /// Answers the rank step to reach the screen asked for. In `preview` it waits between
    /// steps so the recording shows each one.
    @MainActor
    static func autoRank(_ session: RankSession) {
        let target = screen
        guard ["compare", "reveal", "preview"].contains(target) else { return }
        let slow = target == "preview"
        Task { @MainActor in
            // Screenshots still wait a beat per step: answering in the same turn the sheet
            // appears hung the add flow's form sheet on iPad.
            func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64((slow ? s : 0.05) * 1e9)) }
            if !slow { try? await Task.sleep(nanoseconds: 800_000_000) }   // let the sheet settle
            await pause(0.35)
            // Each stop: "Loved it" (no earlier ranked stops, so no stop comparisons).
            while session.stage == "venue" && session.mode == "triage" {
                session.beginSearch(.loved)
                await pause(0.35)
            }
            // The whole night.
            await pause(1.65)
            session.beginSearch(.loved)
            if target == "compare" { return }
            await pause(1.6)
            session.answerCompare(newIsBetter: true)    // NYE beats "Tacos and a long walk"
            await pause(1.4)
            if session.mode == "compare" { session.answerCompare(newIsBetter: false) }
        }
    }

    /// Renders the three example share cards to Documents/demo-out as 1080x1920 PNGs.
    @MainActor
    static func renderShareCards() {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("demo-out")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (i, card) in DemoData.shareCards().enumerated() {
            let view = ShareCardView(data: card.data, layout: card.layout, theme: card.theme,
                                     images: card.images, picked: nil)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 3
            if let png = renderer.uiImage?.pngData() {
                try? png.write(to: dir.appendingPathComponent("share-card-\(i + 1).png"))
            }
        }
        try? Data("done".utf8).write(to: dir.appendingPathComponent("done.txt"))
    }
}

/// iPad screenshots: the add flow's form sheet is too short to show all three stops, so in
/// demo mode on iPad the sheet uses the taller page size. Normal runs are unchanged.
struct DemoSheetSizing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), DemoMode.isOn, UIDevice.current.userInterfaceIdiom == .pad {
            content.presentationSizing(.page)
        } else {
            content
        }
    }
}

/// Demo `stops` and `preview`: the stops step opens at the bottom and stays there as stops
/// are added. Only the starting offset and size changes are anchored. Anchoring alignment
/// too (what the role-less `defaultScrollAnchor` does) pushes content shorter than the sheet,
/// like the preview's stops step before any stops, to the bottom with a gap above the header.
/// On iOS 17, which has no anchor roles, the step scrolls normally.
struct DemoStopsScrollAnchor: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let anchor = DemoMode.stopsScrollAnchor {
            content
                .defaultScrollAnchor(anchor, for: .initialOffset)
                .defaultScrollAnchor(anchor, for: .sizeChanges)
        } else {
            content
        }
    }
}

/// Demo screens `sharecard1`…`sharecard3`: one example share card at its real size
/// (360x640 pt), centered on black over the whole app. On a 3x screen the card is exactly
/// 1080x1920 px, so a simulator screenshot can be cropped to the clean card.
struct DemoShareCardScreen: View {
    var body: some View {
        if DemoMode.isOn, DemoMode.screen.hasPrefix("sharecard"),
           let n = Int(DemoMode.screen.dropFirst("sharecard".count)),
           DemoData.shareCards().indices.contains(n - 1) {
            let card = DemoData.shareCards()[n - 1]
            ZStack {
                Color.black
                ShareCardView(data: card.data, layout: card.layout, theme: card.theme,
                              images: card.images, picked: nil)
            }
            .ignoresSafeArea()
        }
    }
}

/// Fails every request, except demo photos, which it serves from Documents/demo-photos.
final class DemoURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if let url = request.url, url.host == DemoData.photoHost,
           let data = DemoData.photoData(url.lastPathComponent),
           let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                      headerFields: ["Content-Type": "image/jpeg"]) {
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        }
    }
    override func stopLoading() {}
}

/// Made-up people, nights and places. Names are placeholders.
enum DemoData {
    static let photoHost = "demo.lore.invalid"
    static func photoURL(_ name: String) -> String { "https://\(photoHost)/\(name).jpg" }
    static func photoData(_ file: String) -> Data? {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("demo-photos")
        return try? Data(contentsOf: dir.appendingPathComponent(file))
    }
    static func image(_ name: String) -> UIImage? { photoData("\(name).jpg").flatMap { UIImage(data: $0) } }
    /// URLs for the named photos that are installed. A missing photo is left off the post,
    /// so a simulator without Documents/demo-photos shows text-only posts, not broken images.
    static func photoURLs(_ names: String...) -> [String] {
        names.filter { photoData("\($0).jpg") != nil }.map(photoURL)
    }

    struct Stop { let name: String; let category: Category; var subtype: String? = nil; let area: String; let time: Int }
    struct Night { let id: String; let title: String; let person: String; let date: String; let bucket: Bucket; let stops: [Stop] }

    static let nye = Night(id: "demo-nye", title: "NYE on the Lower East Side", person: "the crew", date: "2026-12-31", bucket: .loved, stops: [
        Stop(name: "Pizza Place", category: .dinner, area: "Lower East Side", time: 20 * 60),
        Stop(name: "Cocktail Bar", category: .drinks, area: "Lower East Side", time: 22 * 60 + 30),
        Stop(name: "Dance Spot", category: .club, area: "Lower East Side", time: 30),
    ])
    static let lateShow = Night(id: "demo-lateshow", title: "Late show and a diner", person: "Jess", date: "2026-07-18", bucket: .loved, stops: [
        Stop(name: "Comedy Club", category: .activity, subtype: "Comedy", area: "Greenwich Village", time: 21 * 60),
        Stop(name: "Corner Diner", category: .dinner, area: "Greenwich Village", time: 23 * 60 + 30),
    ])
    static let tacos = Night(id: "demo-tacos", title: "Tacos and a long walk", person: "Maya", date: "2026-11-14", bucket: .loved, stops: [
        Stop(name: "Taco Spot", category: .dinner, area: "East Village", time: 19 * 60 + 30),
        Stop(name: "Wine Bar", category: .drinks, area: "West Village", time: 21 * 60 + 30),
    ])
    static let birthday = Night(id: "demo-birthday", title: "Birthday that ran until 3am", person: "Sam", date: "2026-10-23", bucket: .loved, stops: [
        Stop(name: "Dive Bar", category: .drinks, area: "Williamsburg", time: 22 * 60),
        Stop(name: "Dance Club", category: .club, area: "Bushwick", time: 60),
    ])
    static let rooftop = Night(id: "demo-rooftop", title: "Rooftop before the rain", person: "Jess", date: "2026-09-12", bucket: .fine, stops: [
        Stop(name: "Rooftop Bar", category: .drinks, area: "Midtown", time: 19 * 60),
    ])
    static let dumplings = Night(id: "demo-dumplings", title: "Dumplings, then karaoke", person: "the crew", date: "2026-08-07", bucket: .fine, stops: [
        Stop(name: "Dumpling House", category: .dinner, area: "Chinatown", time: 19 * 60 + 30),
        Stop(name: "Karaoke Room", category: .activity, area: "Koreatown", time: 22 * 60),
    ])

    /// Profile → Nights: five ranked nights, NYE on top.
    static func nightsDB() -> AppDatabase { build([nye, tacos, birthday, rooftop, dumplings]) }
    /// Before logging NYE: five ranked nights, so NYE lands at #2 of 6.
    static func addFlowDB() -> AppDatabase { build([lateShow, tacos, birthday, rooftop, dumplings]) }

    /// Stops start unranked, so no stop comparisons are asked and stop scores stay hidden.
    static func build(_ nights: [Night]) -> AppDatabase {
        var db = AppDatabase()
        for c in Category.allCases { db.catRanks[c] = [] }
        for n in nights {
            var ids: [String] = []
            for (i, s) in n.stops.enumerated() {
                let sid = "\(n.id)-s\(i)"
                db.items[sid] = Venue(id: sid, name: s.name, category: s.category, eveningId: n.id,
                                      bucket: nil, subtype: s.subtype, area: s.area, price: nil,
                                      timeMinutes: s.time)
                ids.append(sid)
            }
            db.evenings[n.id] = Evening(id: n.id, title: n.title, person: n.person, date: n.date, stopIds: ids)
            db.eveningRank.append(n.id)
            db.eveningBucket[n.id] = n.bucket
        }
        return db
    }

    static func nyeStops() -> [StopDraft] {
        nye.stops.enumerated().map { i, s in
            StopDraft(tmpId: "demo-nye-draft-\(i)", name: s.name, category: s.category,
                      subtype: s.subtype, area: s.area, timeMinutes: s.time)
        }
    }

    static func feedPosts() -> [FeedPost] {
        func friend(_ name: String) -> FeedTaggedFriend {
            FeedTaggedFriend(id: "00000000-0000-4000-8000-00000000c00" + (["maya": "1", "jess": "2", "sam": "3"][name] ?? "9"), username: name, avatarURL: nil)
        }
        return [
            FeedPost(id: "00000000-0000-4000-8000-000000000a01", who: "maya", initials: "M",
                     when: "2h", dateLabel: "Dec 5", title: "Oysters, then a jazz set", person: "Jess", score: 8.9,
                     stops: [FeedStop(name: "Oyster Bar", category: .dinner, subtype: nil, highlight: false, repeatCount: 1, timeMinutes: 19 * 60 + 30),
                             FeedStop(name: "Jazz Club", category: .activity, subtype: "Concert", highlight: false, repeatCount: 1, timeMinutes: 22 * 60)],
                     photoURLs: photoURLs("wine", "cheese"),
                     tagged: [friend("jess")], rankContext: "a standout night", streak: nil,
                     reactions: [:], comments: 3, isThrowback: false,
                     ownerId: "00000000-0000-4000-8000-000000000b01", nightId: "00000000-0000-4000-8000-000000000a01",
                     likes: 6),
            FeedPost(id: "00000000-0000-4000-8000-000000000a02", who: "sam", initials: "S",
                     when: "Yesterday", dateLabel: "Dec 4", title: "Rooftop, then late dumplings", person: "the crew", score: 7.6,
                     stops: [FeedStop(name: "Rooftop Bar", category: .drinks, subtype: nil, highlight: false, repeatCount: 1, timeMinutes: 18 * 60 + 30),
                             FeedStop(name: "Dumpling House", category: .dinner, subtype: nil, highlight: false, repeatCount: 1, timeMinutes: 21 * 60)],
                     photoURLs: photoURLs("rooftop", "dumplings"),
                     tagged: [friend("maya"), friend("jess")], rankContext: "a great night", streak: nil,
                     reactions: [:], comments: 1, isThrowback: false,
                     ownerId: "00000000-0000-4000-8000-000000000b02", nightId: "00000000-0000-4000-8000-000000000a02",
                     likes: 4),
            FeedPost(id: "00000000-0000-4000-8000-000000000a03", who: "jess", initials: "J",
                     when: "2d", dateLabel: "Dec 3", title: "Diner fries at 2am", person: "Sam", score: 8.2,
                     stops: [FeedStop(name: "Dive Bar", category: .drinks, subtype: nil, highlight: false, repeatCount: 1, timeMinutes: 22 * 60 + 30),
                             FeedStop(name: "Corner Diner", category: .dinner, subtype: nil, highlight: false, repeatCount: 1, timeMinutes: 2 * 60)],
                     photoURLs: photoURLs("diner", "3am"),
                     tagged: [friend("sam")], rankContext: "a great night", streak: nil,
                     reactions: [:], comments: 2, isThrowback: false,
                     ownerId: "00000000-0000-4000-8000-000000000b03", nightId: "00000000-0000-4000-8000-000000000a03",
                     likes: 5),
        ]
    }

    struct Card { let data: ShareCardData; let layout: CardLayout; let theme: CardTheme; let images: [String: UIImage] }

    static func shareCards() -> [Card] {
        func card(_ title: String, _ person: String, _ date: String, _ venues: [(String, Category)],
                  _ photos: [(String, Int)], _ layout: CardLayout, _ theme: CardTheme) -> Card {
            var images: [String: UIImage] = [:]
            var stops: [String: Int] = [:]
            for (name, stop) in photos {
                if let img = image(name) { images[name] = img }
                stops[name] = stop
            }
            let data = ShareCardData(title: title, person: person, score: nil, dateLabel: date,
                                     venues: venues.map { (name: $0.0, category: $0.1) },
                                     photoURLs: photos.map { $0.0 }, photoStops: stops,
                                     bandLabel: "Loved it")
            return Card(data: data, layout: layout, theme: theme, images: images)
        }
        return [
            card("NYE on the Lower East Side", "the crew", "Thu, Dec 31",
                 [("Cocktail Bar", .drinks), ("Pizza Place", .dinner), ("Dance Spot", .club)],
                 [("cocktails", 0), ("pizza", 1), ("dance", 2), ("sparklers", 2)], .scatter, .light),
            card("Tacos and a long walk", "Maya", "Sat, Nov 14",
                 [("Taco Spot", .dinner), ("Wine Bar", .drinks)],
                 [("tacos", 0), ("wine", 1), ("cheese", 1)], .column, .light),
            card("Birthday that ran until 3am", "Sam and the crew", "Fri, Oct 23",
                 [("Corner Bistro", .dinner), ("Dive Bar", .drinks), ("Dance Club", .club), ("Late Diner", .dinner)],
                 [("cake", 0), ("divebar", 1), ("club", 2), ("diner", 3)], .stack, .dark),
        ]
    }
}
#endif
