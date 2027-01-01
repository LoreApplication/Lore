import Foundation

/// How long a request may go without an answer. On bar Wi-Fi that is connected but dead, iOS waits a
/// minute; a read gives up in ten seconds, and what the phone has saved stays on screen.
///
/// Only reads. A write, an upload, sign-in and deleting an account keep iOS's own wait: giving up on
/// one early leaves nobody knowing whether it landed.
public enum ReadLimits {
    public static let seconds: TimeInterval = 10

    /// Functions that only read. One that isn't listed waits as before.
    static let readFunctions: Set<String> = [
        "ambassador_status", "circle", "city_pulse", "compare_night", "friend_city_rank", "friend_profile", "heat_cells", "hot_routes",
        "my_activity", "my_badge_progress", "my_city_rank", "my_followers", "my_joined_plans",
        "my_left_nights", "my_night_asks", "my_username", "night_ask_openings", "night_hall_of_fame",
        "night_social_summary", "night_takes", "nights_together", "own_people", "plan_by_token",
        "plan_invite", "popular_spots", "profile_for_old_username", "profile_mutuals", "profile_people", "profile_shelf", "public_night",
        "ranked_feed", "shared_night", "suggested_follows", "together_stats",
        "venue_goes_with", "who_was_there_suggestions",
    ]

    /// Nil: iOS's own wait.
    public static func limit(method: String, path: String) -> TimeInterval? {
        switch method.uppercased() {
        case "GET":
            return path.hasPrefix("/rest/v1/") ? seconds : nil
        case "POST":
            if path.hasPrefix("/storage/v1/object/sign/") { return seconds }
            let rpc = "/rest/v1/rpc/"
            return path.hasPrefix(rpc) && readFunctions.contains(String(path.dropFirst(rpc.count))) ? seconds : nil
        default:
            return nil
        }
    }
}
