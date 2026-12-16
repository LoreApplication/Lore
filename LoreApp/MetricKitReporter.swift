import Foundation
import MetricKit
import os

/// Subscribes to Apple's MetricKit (CB-26). iOS collects crash, hang, CPU,
/// disk-write and slow-launch diagnostics on the device and hands them to the
/// app, usually the next time it launches. Each one goes to `ErrorReporter`,
/// which stores it in `app_errors` with its call stack as JSON.
///
/// MetricKit needs no entitlement, capability or Info.plist key, and asks the
/// person nothing. It delivers nothing in the Simulator.
///
/// Call stacks arrive unsymbolicated: a binary UUID and an offset per frame.
/// Keep each build's dSYM to turn them into function names.
final class MetricKitReporter: NSObject, MXMetricManagerSubscriber {
    static let shared = MetricKitReporter()

    /// One day's report can hold many diagnostics of one kind. Crashes matter
    /// most; hangs are large and repeat.
    private static let maxCrashes = 5
    private static let maxHangs = 3
    private static let maxOther = 2
    /// Upper bound on one stored diagnostic, in bytes of JSON. The table's
    /// check constraint allows more than this.
    private static let maxPayloadBytes = 150_000

    func start() {
        MXMetricManager.shared.add(self)
    }

    // MARK: Diagnostics

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            let when = payload.timeStampEnd
            for d in (payload.crashDiagnostics ?? []).prefix(Self.maxCrashes) {
                record(.crash, d, message: Self.crashSummary(d), at: when)
            }
            for d in (payload.hangDiagnostics ?? []).prefix(Self.maxHangs) {
                record(.hang, d, message: "Main thread hung for \(Self.seconds(d.hangDuration))", at: when)
            }
            for d in (payload.cpuExceptionDiagnostics ?? []).prefix(Self.maxOther) {
                record(.cpu, d, message: "CPU limit exceeded: \(Self.seconds(d.totalCPUTime)) of CPU in \(Self.seconds(d.totalSampledTime))", at: when)
            }
            for d in (payload.diskWriteExceptionDiagnostics ?? []).prefix(Self.maxOther) {
                let megabytes = d.totalWritesCaused.converted(to: .megabytes).value
                record(.disk, d, message: String(format: "Disk write limit exceeded: %.0f MB written", megabytes), at: when)
            }
            for d in (payload.appLaunchDiagnostics ?? []).prefix(Self.maxOther) {
                record(.launch, d, message: "Slow launch: \(Self.seconds(d.launchDuration))", at: when)
            }
        }
    }

    private func record(_ kind: ErrorReporter.Kind, _ diagnostic: MXDiagnostic, message: String, at when: Date) {
        let meta = diagnostic.metaData
        let origin = ErrorReporter.Origin(appVersion: diagnostic.applicationVersion,
                                          build: meta.applicationBuildVersion,
                                          osVersion: meta.osVersion,
                                          deviceModel: meta.deviceType)
        ErrorReporter.shared.reportDiagnostic(kind: kind, message: message, occurredAt: when, origin: origin,
                                              payloadJSON: Self.trimmedPayload(diagnostic.jsonRepresentation()))
    }

    // MARK: Exit counts

    /// The daily metrics report counts how the app's runs ended. A crash shows
    /// up as a diagnostic too, but a run killed for memory or by the watchdog
    /// does not, so those counts are the only sign of it.
    func didReceive(_ payloads: [MXMetricPayload]) {
        for payload in payloads {
            guard let exits = payload.applicationExitMetrics else { continue }
            let fg = exits.foregroundExitData
            let bg = exits.backgroundExitData
            let abnormal: [(String, Int)] = [
                ("fg_abnormal", fg.cumulativeAbnormalExitCount),
                ("fg_watchdog", fg.cumulativeAppWatchdogExitCount),
                ("fg_bad_access", fg.cumulativeBadAccessExitCount),
                ("fg_illegal_instruction", fg.cumulativeIllegalInstructionExitCount),
                ("fg_memory_limit", fg.cumulativeMemoryResourceLimitExitCount),
                ("bg_abnormal", bg.cumulativeAbnormalExitCount),
                ("bg_watchdog", bg.cumulativeAppWatchdogExitCount),
                ("bg_bad_access", bg.cumulativeBadAccessExitCount),
                ("bg_illegal_instruction", bg.cumulativeIllegalInstructionExitCount),
                ("bg_memory_limit", bg.cumulativeMemoryResourceLimitExitCount),
                ("bg_cpu_limit", bg.cumulativeCPUResourceLimitExitCount),
                ("bg_locked_file", bg.cumulativeSuspendedWithLockedFileExitCount),
                ("bg_task_timeout", bg.cumulativeBackgroundTaskAssertionTimeoutExitCount)
            ].filter { $0.1 > 0 }
            // A day with only normal exits is not worth a row.
            guard !abnormal.isEmpty else { continue }

            let stamp = ISO8601DateFormatter()
            var counts: [String: Any] = [
                "from": stamp.string(from: payload.timeStampBegin),
                "to": stamp.string(from: payload.timeStampEnd),
                // For scale. Being closed normally, or cleared from memory
                // while suspended, is not a fault.
                "fg_normal": fg.cumulativeNormalAppExitCount,
                "bg_normal": bg.cumulativeNormalAppExitCount,
                "bg_memory_pressure": bg.cumulativeMemoryPressureExitCount
            ]
            for (name, count) in abnormal { counts[name] = count }

            let current = ErrorReporter.Origin.current
            let origin = ErrorReporter.Origin(appVersion: payload.latestApplicationVersion,
                                              build: payload.metaData?.applicationBuildVersion ?? current.build,
                                              osVersion: payload.metaData?.osVersion ?? current.osVersion,
                                              deviceModel: payload.metaData?.deviceType ?? current.deviceModel)
            let message = "Abnormal exits: " + abnormal.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
            ErrorReporter.shared.reportDiagnostic(kind: .exit, message: message,
                                                  occurredAt: payload.timeStampEnd, origin: origin,
                                                  payloadJSON: Self.jsonText(counts))
        }
    }

    // MARK: Summaries

    private static let exceptionNames = [1: "EXC_BAD_ACCESS", 2: "EXC_BAD_INSTRUCTION", 3: "EXC_ARITHMETIC",
                                         5: "EXC_SOFTWARE", 6: "EXC_BREAKPOINT", 10: "EXC_CRASH",
                                         11: "EXC_RESOURCE", 12: "EXC_GUARD"]
    private static let signalNames = [4: "SIGILL", 5: "SIGTRAP", 6: "SIGABRT", 8: "SIGFPE", 9: "SIGKILL",
                                      10: "SIGBUS", 11: "SIGSEGV", 13: "SIGPIPE", 15: "SIGTERM"]

    /// For example "EXC_BREAKPOINT, SIGTRAP, Namespace SIGNAL, Code 5 Trace/BPT trap: 5".
    private static func crashSummary(_ d: MXCrashDiagnostic) -> String {
        var parts: [String] = []
        if let type = d.exceptionType?.intValue { parts.append(exceptionNames[type] ?? "exception \(type)") }
        if let signal = d.signal?.intValue { parts.append(signalNames[signal] ?? "signal \(signal)") }
        if let reason = d.exceptionReason {
            parts.append("\(reason.exceptionName): \(reason.composedMessage)")
        } else if let reason = d.terminationReason, !reason.isEmpty {
            parts.append(reason)
        }
        return parts.isEmpty ? "Crash" : parts.joined(separator: ", ")
    }

    private static func seconds(_ duration: Measurement<UnitDuration>) -> String {
        String(format: "%.1f s", duration.converted(to: .seconds).value)
    }

    // MARK: Payload

    /// The diagnostic as JSON text, small enough to store and with the fields
    /// that could say something about the person taken out.
    private static func trimmedPayload(_ data: Data) -> String? {
        guard var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }

        if var meta = root["diagnosticMetaData"] as? [String: Any] {
            // The person's region setting. Not needed to fix a crash.
            meta["regionFormat"] = nil
            // An Objective-C exception's arguments are values from the running
            // app. Keep the exception's name and scrubbed message, drop the values.
            if var reason = meta["objectiveCexceptionReason"] as? [String: Any] {
                reason["arguments"] = nil
                if let composed = reason["composedMessage"] as? String {
                    reason["composedMessage"] = ErrorReporter.scrub(composed, limit: 500)
                }
                meta["objectiveCexceptionReason"] = reason
            }
            root["diagnosticMetaData"] = meta
        }

        if let text = jsonText(root), text.utf8.count <= maxPayloadBytes { return text }

        // Too big. Keep only the thread the system blames.
        if var tree = root["callStackTree"] as? [String: Any],
           let stacks = tree["callStacks"] as? [[String: Any]] {
            tree["callStacks"] = stacks.filter { ($0["threadAttributed"] as? Bool) == true }
            root["callStackTree"] = tree
            root["truncated"] = "other threads dropped"
            if let text = jsonText(root), text.utf8.count <= maxPayloadBytes { return text }
        }

        // Still too big. The summary and metadata are worth having on their own.
        root["callStackTree"] = nil
        root["truncated"] = "call stack dropped"
        return jsonText(root)
    }

    private static func jsonText(_ object: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

// MARK: - Perf signposts

/// Timing points for performance testing (docs/perf/README.md). Measures only: it changes no
/// behavior, and nothing is stored or sent. Each interval shows in Instruments (os_signpost,
/// subsystem = the bundle id, category "perf") and as one debug-level log line,
/// `perf <name> <ms> ms`, in `log stream --level debug` or Console with debug messages on.
/// Debug-level lines stay in memory; they aren't written to the on-disk log store.
enum PerfSignpost {
    struct Interval {
        fileprivate let name: StaticString
        fileprivate let state: OSSignpostIntervalState
        fileprivate let start: ContinuousClock.Instant
    }

    private static let subsystem = Bundle.main.bundleIdentifier ?? "LoreApp"
    private static let signposter = OSSignposter(subsystem: subsystem, category: "perf")
    private static let logger = Logger(subsystem: subsystem, category: "perf")

    /// Each interval gets its own signpost id, so overlapping ones (two feed pages) stay apart.
    static func begin(_ name: StaticString) -> Interval {
        Interval(name: name, state: signposter.beginInterval(name, id: signposter.makeSignpostID()), start: .now)
    }

    static func end(_ interval: Interval) {
        signposter.endInterval(interval.name, interval.state)
        let elapsed = (ContinuousClock.now - interval.start).components
        let ms = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
        logger.debug("perf \(interval.name.description, privacy: .public) \(ms, format: .fixed(precision: 1), privacy: .public) ms")
    }

    /// App start to the first screen. Both calls happen on the main thread.
    private static var launch: Interval?
    static func beginLaunch() { launch = begin("launch.firstScreen") }
    /// Only the first call after launch counts.
    static func endLaunch() {
        guard let interval = launch else { return }
        launch = nil
        end(interval)
    }
}
