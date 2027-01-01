import Foundation
import UIKit

/// Collects non-fatal errors and MetricKit diagnostics and writes them to the
/// `app_errors` table in Supabase (CB-26). Nothing leaves the app for any
/// other service.
///
/// Every event is saved to disk first and sent once someone is logged in, so a
/// report survives a crash, an expired session, or a table that isn't there yet.
///
/// What a row holds: a kind, a short fixed label for where it happened, the
/// server's status and error code, a scrubbed message, and the app, OS and
/// device versions. Never a request body, a query string, or text a person typed.
actor ErrorReporter {
    static let shared = ErrorReporter()

    /// The values `app_errors.kind` can take.
    enum Kind: String, Codable {
        case api      // Supabase answered with an error, or the request never got an answer
        case client   // something unexpected inside the app
        case crash, hang, cpu, disk, launch   // MetricKit diagnostics
        case exit     // MetricKit's daily count of abnormal exits
    }

    /// The build and device an event came from. A MetricKit diagnostic can
    /// describe an older build than the one running now, so it brings its own.
    struct Origin {
        var appVersion: String
        var build: String
        var osVersion: String
        var deviceModel: String

        static let current: Origin = {
            let os = ProcessInfo.processInfo.operatingSystemVersion
            return Origin(
                appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
                osVersion: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
                deviceModel: machineIdentifier())
        }()
    }

    /// One queued report, as it is kept on disk until it is sent.
    private struct Event: Codable {
        /// Chosen here rather than by the database, so sending the same event
        /// twice (a lost response, then a retry) can't store it twice.
        let id: String
        let occurredAt: Date
        /// Who was logged in when it happened. Nil if nobody was.
        let userId: String?
        let kind: Kind
        let source: String
        let message: String
        let httpStatus: Int?
        let errorCode: String?
        let appVersion: String
        let build: String
        let osVersion: String
        let deviceModel: String
        let buildType: String
        /// A MetricKit diagnostic as JSON text. Nil for ordinary errors.
        let payloadJSON: String?
    }

    private static let maxQueued = 50
    private static let maxAge: TimeInterval = 7 * 24 * 60 * 60
    /// The same error again inside this window is not queued a second time.
    private static let repeatWindow: TimeInterval = 5 * 60
    /// How long to leave the server alone after it turns a report away.
    private static let retryDelay: TimeInterval = 10 * 60

    private var queue: [Event] = []
    private var loaded = false
    private var isFlushing = false
    private var flushScheduled = false
    private var retryAfter = Date.distantPast
    private var lastSeen: [String: Date] = [:]

    @MainActor private static var started = false

    // MARK: Start

    /// Call once at launch. Subscribes to MetricKit, then sends whatever is
    /// waiting from earlier runs, now and each time the app comes to the front.
    @MainActor
    static func start() {
        guard !started else { return }
        started = true
        MetricKitReporter.shared.start()
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                               object: nil, queue: nil) { _ in
            ErrorReporter.shared.flush()
        }
        #if DEBUG
        // Run a Debug build with this launch argument to put one test row in
        // app_errors and check the whole path.
        if ProcessInfo.processInfo.arguments.contains("-LoreTestErrorReport") {
            shared.report(message: "Test report from a Debug build", source: "debug.test")
        }
        #endif
        shared.flush()
    }

    // MARK: Reporting (safe to call from any thread)

    /// An unexpected error caught in app code. `source` is a short fixed label
    /// such as "contacts.enumerate", never anything a person typed.
    nonisolated func report(_ error: Error, source: String) {
        guard let described = Self.describe(error) else { return }
        submit(kind: .client, source: source, message: described.message, errorCode: described.code)
    }

    /// A failure with no `Error` to hand over. `message` must be a fixed string.
    nonisolated func report(message: String, source: String) {
        submit(kind: .client, source: source, message: message)
    }

    /// Supabase answered `request` (for example "POST /rest/v1/nights") with an error status.
    nonisolated func reportHTTP(status: Int, body: Data, request: String) {
        let source = Self.requestLabel(request)
        // A wrong password or a taken email is the person's to fix, not a fault.
        if source.contains("/auth/v1/"), status == 400 || status == 422 { return }
        let server = Self.serverError(in: body)
        submit(kind: .api, source: source, message: server.message ?? "HTTP \(status)",
               httpStatus: status, errorCode: server.code)
    }

    /// `request` never got an answer: a timeout, or a DNS or TLS failure.
    nonisolated func reportTransport(_ error: Error, request: String) {
        guard let described = Self.describe(error) else { return }
        submit(kind: .api, source: Self.requestLabel(request),
               message: described.message, errorCode: described.code)
    }

    /// A MetricKit diagnostic. `payloadJSON` is the diagnostic itself, already
    /// trimmed by `MetricKitReporter`.
    nonisolated func reportDiagnostic(kind: Kind, message: String, occurredAt: Date,
                                      origin: Origin, payloadJSON: String?) {
        submit(kind: kind, source: "metrickit", message: message,
               occurredAt: occurredAt, origin: origin, payloadJSON: payloadJSON ?? "{}")
    }

    /// Sends whatever is waiting. Called at launch, when the app comes to the
    /// front, and after logging in.
    nonisolated func flush() {
        Task(priority: .utility) { await self.flushQueue(force: true) }
    }

    private nonisolated func submit(kind: Kind, source: String, message: String,
                                    httpStatus: Int? = nil, errorCode: String? = nil,
                                    occurredAt: Date = Date(), origin: Origin = .current,
                                    payloadJSON: String? = nil) {
        #if DEBUG
        let buildType = "debug"
        #else
        let buildType = "release"
        #endif
        let event = Event(
            id: UUID().uuidString.lowercased(),
            occurredAt: occurredAt,
            userId: SupabaseAPI.shared.userId,
            kind: kind,
            source: Self.scrub(source, limit: 120),
            message: Self.scrub(message, limit: 300),
            httpStatus: httpStatus,
            errorCode: errorCode.map { Self.scrub($0, limit: 80) },
            appVersion: String(origin.appVersion.prefix(40)),
            build: String(origin.build.prefix(40)),
            osVersion: String(origin.osVersion.prefix(80)),
            deviceModel: String(origin.deviceModel.prefix(80)),
            buildType: buildType,
            payloadJSON: payloadJSON)
        Task(priority: .utility) { await self.enqueue(event) }
    }

    // MARK: Queue

    private func enqueue(_ event: Event) {
        loadIfNeeded()
        // A failing screen can throw the same error on every retry; one row is
        // enough. Diagnostics are never dropped this way.
        if event.payloadJSON == nil {
            let now = Date()
            let key = [event.kind.rawValue, event.source, event.errorCode ?? "",
                       event.httpStatus.map(String.init) ?? "", event.message].joined(separator: "|")
            if let last = lastSeen[key], now.timeIntervalSince(last) < Self.repeatWindow { return }
            lastSeen = lastSeen.filter { now.timeIntervalSince($0.value) < Self.repeatWindow }
            lastSeen[key] = now
        }
        queue.append(event)
        save(event)
        trim()
        #if DEBUG
        print("[ErrorReporter] queued \(event.kind.rawValue) \(event.source): \(event.message)")
        #endif
        scheduleFlush()
    }

    /// Waits a moment before sending, so a burst goes up together and the
    /// report doesn't compete with the request that just failed.
    private func scheduleFlush() {
        guard !flushScheduled else { return }
        flushScheduled = true
        Task(priority: .utility) {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            self.flushScheduled = false
            await self.flushQueue(force: false)
        }
    }

    private func flushQueue(force: Bool) async {
        #if DEBUG
        // Unit tests and screenshots: no test sees a request (or a session renewal) it didn't make.
        if LiveServerBlock.isOn, !FakeServer.isActive { return }
        #endif
        loadIfNeeded()
        guard !isFlushing, !queue.isEmpty else { return }
        guard force || Date() >= retryAfter else { return }
        guard let uid = SupabaseAPI.shared.userId, SupabaseAPI.shared.accessToken != nil else { return }
        isFlushing = true
        defer { isFlushing = false }

        // One row per request, oldest first, so each answer is about one event.
        // Events from before anyone logged in go up under whoever logs in next;
        // another account's events wait for that account. Looking at the queue
        // again on every pass picks up anything queued while this was running.
        var tried = Set<String>()
        while let event = queue.first(where: {
            !tried.contains($0.id) && ($0.userId == nil || $0.userId == uid)
        }) {
            tried.insert(event.id)
            // Logged out, or someone else logged in, while this was running.
            guard SupabaseAPI.shared.userId == uid else { return }
            let outcome = await SupabaseAPI.shared.postErrorReport(Self.row(for: event, userId: uid))
            #if DEBUG
            print("[ErrorReporter] sent \(event.kind.rawValue) \(event.source): \(outcome)")
            #endif
            switch outcome {
            case .stored, .rejected:
                // The server is answering, so later reports needn't wait.
                retryAfter = .distantPast
                remove(event.id)
            case .retryLater:
                retryAfter = Date().addingTimeInterval(Self.retryDelay)
                return
            }
        }
    }

    /// Keeps the queue bounded. Ordinary errors go first, oldest first;
    /// diagnostics are harder to come by and are dropped last.
    private func trim() {
        while queue.count > Self.maxQueued {
            let victim = queue.first { $0.payloadJSON == nil } ?? queue[0]
            remove(victim.id)
        }
    }

    private func remove(_ id: String) {
        queue.removeAll { $0.id == id }
        if let url = Self.fileURL(id) { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: Disk

    /// One small JSON file per event, outside backups.
    private static let directory: URL? = {
        guard var dir = FileManager.default.urls(for: .applicationSupportDirectory,
                                                 in: .userDomainMask).first else { return nil }
        dir.appendPathComponent("ErrorReports", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }()

    private static func fileURL(_ id: String) -> URL? {
        directory?.appendingPathComponent("\(id).json")
    }

    private func save(_ event: Event) {
        guard let url = Self.fileURL(event.id), let data = try? JSONEncoder().encode(event) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let dir = Self.directory,
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return }
        let cutoff = Date().addingTimeInterval(-Self.maxAge)
        for url in files where url.pathExtension == "json" {
            // A file that can't be read right now (the phone hasn't been
            // unlocked since it restarted) is left for the next launch.
            guard let data = try? Data(contentsOf: url) else { continue }
            if let event = try? JSONDecoder().decode(Event.self, from: data), event.occurredAt > cutoff {
                queue.append(event)
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        }
        queue.sort { $0.occurredAt < $1.occurredAt }
        trim()
    }

    // MARK: Rows

    /// The JSON body for one `app_errors` insert. The keys are exactly the
    /// columns the migration lets the app write.
    private static func row(for event: Event, userId: String) -> [String: Any] {
        let stamp = ISO8601DateFormatter()
        stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var row: [String: Any] = [
            "id": event.id,
            "user_id": userId,
            "occurred_at": stamp.string(from: event.occurredAt),
            "kind": event.kind.rawValue,
            "source": event.source,
            "message": event.message,
            "app_version": event.appVersion,
            "build": event.build,
            "os_version": event.osVersion,
            "device_model": event.deviceModel,
            "build_type": event.buildType
        ]
        if let status = event.httpStatus { row["http_status"] = status }
        if let code = event.errorCode { row["error_code"] = code }
        if let json = event.payloadJSON,
           let payload = try? JSONSerialization.jsonObject(with: Data(json.utf8)) {
            row["payload"] = payload
        }
        return row
    }

    // MARK: Describing errors

    /// Connection states that are nobody's bug: cancelled, offline, dropped
    /// mid-request, cellular data off, roaming off, on a call.
    private static let quietURLCodes: Set<Int> = [
        NSURLErrorCancelled, NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost,
        NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff, NSURLErrorCallIsActive
    ]

    /// A code and a short message for an error, or nil if it isn't worth a row.
    private static func describe(_ error: Error) -> (code: String?, message: String)? {
        if error is CancellationError { return nil }
        // Already reported where the response came back, and its text can
        // quote what the person typed ("Username 'x' is already taken.").
        if error is SupabaseAPI.Err { return nil }
        if let decoding = error as? DecodingError {
            return ("DecodingError", describe(decoding))
        }
        let ns = error as NSError
        // MapKit and others wrap the connection error; look one level down too.
        for candidate in [ns, ns.userInfo[NSUnderlyingErrorKey] as? NSError].compactMap({ $0 }) {
            if candidate.domain == NSURLErrorDomain, quietURLCodes.contains(candidate.code) { return nil }
        }
        return ("\(ns.domain) \(ns.code)", ns.localizedDescription)
    }

    /// Which key and which type, but never the value that failed to decode.
    private static func describe(_ error: DecodingError) -> String {
        func path(_ context: DecodingError.Context) -> String {
            let keys = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }
            return keys.isEmpty ? "the top level" : keys.joined(separator: ".")
        }
        switch error {
        case .keyNotFound(let key, let context):
            return "Missing key \(key.stringValue) at \(path(context))"
        case .typeMismatch(let type, let context):
            return "Expected \(type) at \(path(context)). \(context.debugDescription)"
        case .valueNotFound(let type, let context):
            return "Expected \(type) at \(path(context)), found null"
        case .dataCorrupted(let context):
            // Foundation's own text is never passed on: it quotes the value
            // ("Parsed JSON number <3.5> does not fit in Int"), at the top
            // level too when a bare number or enum is what's being decoded.
            // A body that isn't JSON at all is the one case that arrives with
            // the parser's error attached, so that is what marks it.
            if context.codingPath.isEmpty, context.underlyingError != nil {
                return "Unreadable data at the top level. The body is not valid JSON"
            }
            return "Unreadable data at \(path(context))"
        @unknown default:
            return "Decoding failed"
        }
    }

    /// Pulls the code and message out of a PostgREST, Auth or Storage error
    /// body. `details` and `hint` are left behind: they quote row values.
    private static func serverError(in body: Data) -> (code: String?, message: String?) {
        guard let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            return (nil, nil)
        }
        func text(_ key: String) -> String? {
            if let s = json[key] as? String { return s.isEmpty ? nil : s }
            if let n = json[key] as? NSNumber { return n.stringValue }
            return nil
        }
        let message = text("message") ?? text("msg") ?? text("error_description") ?? text("error")
        let code = text("error_code") ?? text("code") ?? (text("error") == message ? nil : text("error"))
        return (code, message)
    }

    /// "GET /rest/v1/users?id=eq.…" becomes "GET /rest/v1/users". Query strings
    /// carry ids, usernames and phone numbers.
    private static func requestLabel(_ request: String) -> String {
        String(request.prefix { $0 != "?" })
    }

    // MARK: Scrubbing

    /// Tokens, emails, ids and phone-length numbers, each swapped for a placeholder.
    private static let redactions: [(NSRegularExpression, String)] = [
        (#"eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}"#, "<token>"),
        (#"(?i)bearer\s+[A-Za-z0-9._~+/=-]{16,}"#, "Bearer <token>"),
        (#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, "<email>"),
        (#"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"#, "<uuid>"),
        (#"\+?\d(?:[\s().-]{0,2}\d){6,}"#, "<number>")
    ].compactMap { pattern, placeholder in
        (try? NSRegularExpression(pattern: pattern)).map { ($0, placeholder) }
    }

    /// Removes what could identify a person or open an account, flattens line
    /// breaks, and caps the length. Everything stored as text goes through here.
    static func scrub(_ text: String, limit: Int) -> String {
        var out = text
        for (regex, placeholder) in redactions {
            out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out),
                                                 withTemplate: placeholder)
        }
        out = out.replacingOccurrences(of: "\n", with: " ")
        return out.count > limit ? String(out.prefix(limit - 1)) + "…" : out
    }

    // MARK: Device

    /// The hardware identifier, such as "iPhone15,2".
    private static func machineIdentifier() -> String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return "Simulator \(simulated)"
        }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: info.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
