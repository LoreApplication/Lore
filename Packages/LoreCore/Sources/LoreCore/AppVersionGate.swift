import Foundation

/// The remote "please update" switch. `app_config.min_ios_version` (Supabase) holds the oldest
/// version still allowed; a phone below it sees a blocking "Update Lore" screen. Everything here
/// fails open: a missing, empty or unreadable value never blocks anyone.
public enum AppVersionGate {
    /// The `app_config` key the app reads.
    public static let minimumKey = "min_ios_version"

    /// True only when both versions parse and `current` is below `minimum`.
    public static func mustUpdate(current: String?, minimum: String?) -> Bool {
        guard let current = parts(current), let minimum = parts(minimum) else { return false }
        let count = max(current.count, minimum.count)
        for i in 0..<count {
            let a = i < current.count ? current[i] : 0
            let b = i < minimum.count ? minimum[i] : 0
            if a != b { return a < b }
        }
        return false
    }

    /// "1.2.3" -> [1, 2, 3]. Nil for anything that isn't dot-separated whole numbers (at most 4).
    static func parts(_ version: String?) -> [Int]? {
        guard let text = version?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else { return nil }
        let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
        guard pieces.count <= 4 else { return nil }
        var out: [Int] = []
        for piece in pieces {
            guard !piece.isEmpty, piece.count <= 6, piece.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let n = Int(piece) else { return nil }
            out.append(n)
        }
        return out
    }

    /// The value from a PostgREST reply to `app_config?key=eq.min_ios_version&select=value`
    /// (`[{"value":"1.0.1"}]`). Nil for no row or anything unexpected.
    public static func minimum(fromResponse data: Data) -> String? {
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let value = rows.first?["value"] as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Lore's App Store page.
public enum AppStoreLink {
    /// The app's Apple ID from App Store Connect (App Information). Nil until it's filled in.
    public static let appId: String? = nil

    /// The App Store page, or an App Store search for Lore while `appId` is nil.
    public static var url: URL {
        if let id = appId, !id.isEmpty, id.allSatisfy(\.isNumber) {
            return URL(string: "https://apps.apple.com/app/id\(id)")!
        }
        return URL(string: "https://apps.apple.com/us/search?term=Lore")!
    }
}
