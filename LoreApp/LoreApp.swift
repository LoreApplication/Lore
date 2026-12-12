import SwiftUI
import LoreCore

@main
struct LoreApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var auth = AuthModel()
    @StateObject private var location = LocationManager.shared
    /// Settings → Display → Appearance.
    @AppStorage(AppearancePreference.storageKey)
    private var appearanceRaw = AppearancePreference.defaultValue.rawValue

    init() {
        // Ends when RootView (or, signed out, LoginView) first appears.
        PerfSignpost.beginLaunch()
        #if DEBUG
        // Screenshot hook for the signed night photo screens: made-up nights, no network.
        if PhotoShots.isOn { PhotoShots.prepare(); return }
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
            #if DEBUG
            if PhotoShots.isOn {
                PhotoShotsScreen()
                    .tint(Theme.accent)
                    .foregroundColor(Theme.text)
            } else {
                app
            }
            #else
            app
            #endif
        }
    }

    private var app: some View {
        Group {
            if auth.isLoggedIn {
                // A reset link for another account switches accounts without a log out:
                // a new identity gives the new account its own RootView and AppModel.
                RootView(auth: auth)
                    .id(auth.accountSwitches)
            } else {
                LoginView(auth: auth)
                    .onAppear { PerfSignpost.endLaunch() }
            }
        }
        .tint(Theme.accent)
        .foregroundColor(Theme.text)
        // Light, Dark, or nil to follow the phone. Login, sheets and pushed screens all
        // sit under this.
        .preferredColorScheme(AppearancePreference(stored: appearanceRaw).colorScheme)
        .onChange(of: appearanceRaw, initial: true) { _, raw in
            AppearancePreference(stored: raw).applyToWindows()
        }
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
            // Signed in at launch. Sign-in, sign-up and a new password call the same thing
            // themselves (AuthModel), so someone who signs in later is asked too.
            if auth.isLoggedIn {
                location.sessionDidStart()
            }
        }
        .task {
            // A session left by a sign-up that stopped partway has no profile: sign out
            // and send the person back to the sign-up form to finish it.
            await auth.signOutIfSignUpUnfinished()
        }
    }

    private func handleInvite(_ url: URL) {
        if let code = Invite.code(from: url) {
            auth.pendingInviteCode = code
        }
    }
}

#if DEBUG
// MARK: - Signed photo screenshots (DEBUG builds only)

/// Screenshot hook for the screens that show night photos through signed links (security audit
/// H1). Launch with `-LorePhotoShots nights` (Profile → Nights with photo strips) or
/// `-LorePhotoShots sharecard` (the share card editor for the top night).
///
/// It shows the real screens over three made-up nights, and answers every request on the phone
/// (`PhotoShotsURLProtocol`), so nothing reaches Supabase. The night-photos bucket is played as
/// private: a public link gets "not found", and only a signed link returns a picture. Signed
/// links point at a `.invalid` host, so even a request that slipped past the stand-in couldn't
/// reach a real server. Photo rows mix new-style paths and old-style full public URLs.
///
/// Named apart from `DemoMode` on ben/app-store-assets so both can land without clashing.
enum PhotoShots {
    static var screen: String? { UserDefaults.standard.string(forKey: "LorePhotoShots") }
    static var isOn: Bool { screen != nil }

    static func prepare() {
        URLProtocol.registerClass(PhotoShotsURLProtocol.self)
        // No disk cache, so a run never shows a picture left over from an earlier one.
        URLCache.shared = URLCache(memoryCapacity: 20 * 1024 * 1024, diskCapacity: 0)
    }

    static let uid = "5e1f0000-0000-4000-8000-000000000001"
    static let projectBase = "https://uuvmkntzriiwnrqbjdtg.supabase.co"
    static let photoHost = "photos.lore-shots.invalid"

    struct Stop { let id: String; let server: String; let name: String; let category: Category; let area: String; let time: Int; let photos: Int }
    struct Night { let id: String; let title: String; let person: String; let date: String; let bucket: Bucket; let stops: [Stop]; let loose: Int; let oldStyle: Int }

    static let nights: [Night] = [
        Night(id: "5e1f0000-0000-4000-8000-0000000000a1", title: "Tacos and a long walk", person: "Maya",
              date: "2026-11-14", bucket: .loved, stops: [
                Stop(id: "shot-a1-0", server: "5e1f0000-0000-4000-8000-0000000000b1", name: "Taco Spot",
                     category: .dinner, area: "East Village", time: 19 * 60 + 30, photos: 2),
                Stop(id: "shot-a1-1", server: "5e1f0000-0000-4000-8000-0000000000b2", name: "Wine Bar",
                     category: .drinks, area: "West Village", time: 21 * 60 + 30, photos: 2),
              ], loose: 0, oldStyle: 1),
        Night(id: "5e1f0000-0000-4000-8000-0000000000a2", title: "Birthday that ran until 3am", person: "Sam",
              date: "2026-10-23", bucket: .loved, stops: [
                Stop(id: "shot-a2-0", server: "5e1f0000-0000-4000-8000-0000000000b3", name: "Dive Bar",
                     category: .drinks, area: "Williamsburg", time: 22 * 60, photos: 1),
                Stop(id: "shot-a2-1", server: "5e1f0000-0000-4000-8000-0000000000b4", name: "Dance Club",
                     category: .club, area: "Bushwick", time: 60, photos: 1),
              ], loose: 1, oldStyle: 0),
        Night(id: "5e1f0000-0000-4000-8000-0000000000a3", title: "Rooftop before the rain", person: "Jess",
              date: "2026-09-12", bucket: .fine, stops: [
                Stop(id: "shot-a3-0", server: "5e1f0000-0000-4000-8000-0000000000b5", name: "Rooftop Bar",
                     category: .drinks, area: "Midtown", time: 19 * 60, photos: 0),
              ], loose: 0, oldStyle: 2),
    ]

    static func database() -> AppDatabase {
        var db = AppDatabase()
        for c in Category.allCases { db.catRanks[c] = [] }
        for n in nights {
            for s in n.stops {
                db.items[s.id] = Venue(id: s.id, name: s.name, category: s.category, eveningId: n.id,
                                       area: s.area, timeMinutes: s.time)
            }
            db.evenings[n.id] = Evening(id: n.id, title: n.title, person: n.person, date: n.date,
                                        stopIds: n.stops.map(\.id))
            db.eveningRank.append(n.id)
            db.eveningBucket[n.id] = n.bucket
        }
        return db
    }

    /// `night_photos` rows for these nights, as the server would send them.
    static func photoRows(nightIds: Set<String>, withStops: Bool) -> [[String: Any]] {
        var rows: [[String: Any]] = []
        for n in nights where nightIds.contains(n.id) {
            func row(_ url: String, _ stop: String?) {
                var r: [String: Any] = ["night_id": n.id, "url": url]
                if withStops { r["stop_id"] = stop ?? NSNull() }
                rows.append(r)
            }
            for s in n.stops {
                for i in 0..<s.photos { row("\(uid)/\(n.id)/\(s.server)/photo-\(i).jpg", s.server) }
            }
            for i in 0..<n.loose { row("\(uid)/\(n.id)/loose-\(i).jpg", nil) }
            // Rows written before this change hold the full public URL.
            for i in 0..<n.oldStyle {
                row("\(projectBase)/storage/v1/object/public/night-photos/\(uid)/\(n.id)/old-\(i).jpg", nil)
            }
        }
        return rows
    }

    static func stopRows(nightIds: Set<String>) -> [[String: Any]] {
        nights.filter { nightIds.contains($0.id) }.flatMap { n in
            n.stops.enumerated().map { i, s in
                ["id": s.server, "night_id": n.id, "name": s.name, "sort_order": i] as [String: Any]
            }
        }
    }

    /// A made-up "photo" for an object path: a soft two-color gradient with a few out-of-focus lights.
    static func photo(for path: String) -> Data? {
        let palettes: [(UIColor, UIColor)] = [
            (UIColor(red: 0.93, green: 0.55, blue: 0.33, alpha: 1), UIColor(red: 0.45, green: 0.14, blue: 0.30, alpha: 1)),
            (UIColor(red: 0.20, green: 0.35, blue: 0.62, alpha: 1), UIColor(red: 0.08, green: 0.09, blue: 0.22, alpha: 1)),
            (UIColor(red: 0.96, green: 0.80, blue: 0.45, alpha: 1), UIColor(red: 0.62, green: 0.30, blue: 0.20, alpha: 1)),
            (UIColor(red: 0.55, green: 0.25, blue: 0.62, alpha: 1), UIColor(red: 0.12, green: 0.05, blue: 0.20, alpha: 1)),
            (UIColor(red: 0.35, green: 0.62, blue: 0.55, alpha: 1), UIColor(red: 0.10, green: 0.22, blue: 0.25, alpha: 1)),
        ]
        var seed = path.unicodeScalars.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1.value)) &* 1099511628211 }
        func next() -> CGFloat {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((seed >> 33) % 10_000) / 10_000
        }
        let (top, bottom) = palettes[Int(seed % UInt64(palettes.count))]
        let size = CGSize(width: 600, height: 800)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let colors = [top.cgColor, bottom.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width * 0.3, y: size.height), options: [])
            }
            for _ in 0..<9 {
                let r = 30 + next() * 90
                let rect = CGRect(x: next() * size.width - r / 2, y: next() * size.height * 0.7 - r / 2,
                                  width: r, height: r)
                UIColor(white: 1, alpha: 0.10 + next() * 0.22).setFill()
                cg.fillEllipse(in: rect)
            }
        }
        return image.jpegData(compressionQuality: 0.8)
    }
}

/// The Nights list or the share card editor over `PhotoShots` data.
struct PhotoShotsScreen: View {
    @StateObject private var model: AppModel = {
        let m = AppModel()
        m.db = PhotoShots.database()
        return m
    }()
    @State private var card: ShareCardData?
    @State private var showCard = true

    var body: some View {
        if PhotoShots.screen == "sharecard" {
            Group {
                if let card {
                    ShareCardEditor(nightId: PhotoShots.nights[0].id, data: card, isPresented: $showCard)
                } else {
                    ProgressView()
                }
            }
            .task {
                // The same path as Share on a night in the Nights list.
                guard let ev = model.db.evenings[PhotoShots.nights[0].id] else { return }
                let index = await SupabaseAPI.shared.photoIndex(for: [ev], db: model.db, perStop: true)
                card = NightsView.shareCardData(for: ev, db: model.db, score: nil, index: index)
            }
        } else {
            NavigationStack {
                ScrollView { NightsView(model: model) }
                    .navigationTitle("Nights")
                    .background(Theme.background.ignoresSafeArea())
            }
        }
    }
}

/// Answers every request for `PhotoShots`. Public night-photo links fail like a private bucket's.
final class PhotoShotsURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return fail() }
        let path = url.path
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func param(_ name: String) -> String { query.first { $0.name == name }?.value ?? "" }
        /// The ids in a PostgREST `in.(a,b)` filter.
        func ids(_ name: String) -> Set<String> {
            let v = param(name)
            guard v.hasPrefix("in.("), v.hasSuffix(")") else { return [] }
            return Set(v.dropFirst(4).dropLast().split(separator: ",").map { $0.lowercased() })
        }

        if url.host == PhotoShots.photoHost,
           let p = StorageObjectRef.path(path, bucket: "night-photos"),
           let jpeg = PhotoShots.photo(for: p) {
            return reply(200, jpeg, type: "image/jpeg")
        }
        switch (request.httpMethod ?? "GET", path) {
        case ("GET", "/rest/v1/night_photos"):
            return replyJSON(PhotoShots.photoRows(nightIds: ids("night_id"),
                                                  withStops: param("select").contains("stop_id")))
        case ("GET", "/rest/v1/stops"):
            return replyJSON(PhotoShots.stopRows(nightIds: ids("night_id")))
        case ("POST", "/storage/v1/object/sign/night-photos"):
            let body = Self.body(request).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            let paths = body?["paths"] as? [String] ?? []
            return replyJSON(paths.map { p in
                ["path": p, "error": NSNull(),
                 "signedURL": "https://\(PhotoShots.photoHost)/storage/v1/object/sign/night-photos/\(p)?token=shot"]
                    as [String: Any]
            })
        case ("GET", "/rest/v1/night_tags"):
            return replyJSON([[String: Any]]())
        default:
            if path.contains("/storage/v1/object/public/") {
                // What a private bucket says to a public link.
                return reply(400, Data(#"{"statusCode":"404","error":"not_found","message":"Object not found"}"#.utf8),
                             type: "application/json")
            }
            fail()
        }
    }

    override func stopLoading() {}

    private static func body(_ request: URLRequest) -> Data? {
        if let b = request.httpBody { return b }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }

    private func replyJSON(_ value: Any) {
        let data = (try? JSONSerialization.data(withJSONObject: value)) ?? Data("[]".utf8)
        reply(200, data, type: "application/json")
    }

    private func reply(_ status: Int, _ data: Data, type: String) {
        guard let url = request.url,
              let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                         headerFields: ["Content-Type": type]) else { return fail() }
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func fail() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
}
#endif
