import Foundation

// The app side of `public.add_stop_with_rank`
// (supabase/migrations/20261209195335_add_stop_with_rank.sql): one database call that saves a
// stop together with its rank, so a stop never lands on the server without one.
// `SupabaseAPI.addStopWithRank` sends `rpcBody` and reads the reply with `addedStopWithRank`.

/// What `add_stop_with_rank` takes. A stop's rank is its `bucket` plus `categoryRank`, its
/// place among the user's stops in that category (0 = best), the same two `stops` columns
/// every ranked stop has. Both are required: there is no way to send a stop without them.
public struct AddStopWithRankParams: Equatable {
    /// The night the stop goes on. Must already be on the server and belong to the signed-in user.
    public let nightId: String
    /// The stop's id (a uuid). The app passes the id it already uses on the phone, so the two
    /// match. Nil lets the server make one.
    public let stopId: String?
    public let name: String
    public let category: Category
    public let subtype: String?
    public let area: String?
    public let highlight: Bool
    /// Place on the night's timeline (0 = first). Nil puts it after the night's other stops.
    public let sortOrder: Int?
    /// Minutes since midnight on the night's timeline.
    public let timeMinutes: Int?
    public let latitude: Double?
    public let longitude: Double?
    public let bucket: Bucket
    /// 0-based place among the user's stops in `category`, best first.
    public let categoryRank: Int
    /// When the night's last stop ended. The function has no input for it: it's saved right after.
    public let leftMinutes: Int?

    public init(nightId: String, stopId: String?, name: String, category: Category,
                subtype: String? = nil, area: String? = nil, highlight: Bool = false,
                sortOrder: Int? = nil, timeMinutes: Int? = nil,
                latitude: Double? = nil, longitude: Double? = nil,
                bucket: Bucket, categoryRank: Int, leftMinutes: Int? = nil) {
        self.nightId = nightId
        self.stopId = stopId
        self.name = name
        self.category = category
        self.subtype = subtype
        self.area = area
        self.highlight = highlight
        self.sortOrder = sortOrder
        self.timeMinutes = timeMinutes
        self.latitude = latitude
        self.longitude = longitude
        self.bucket = bucket
        self.categoryRank = categoryRank
        self.leftMinutes = leftMinutes
    }

    /// The JSON body for `POST /rest/v1/rpc/add_stop_with_rank`. Optional inputs that are nil
    /// are left out, so the function's defaults apply. Coordinates go only as a finite pair.
    public var rpcBody: [String: Any] {
        var body: [String: Any] = [
            "p_night_id": nightId,
            "p_name": name,
            "p_category": category.rawValue,
            "p_highlight": highlight,
            "p_bucket": bucket.rawValue,
            "p_category_rank": categoryRank
        ]
        if let v = stopId { body["p_stop_id"] = v }
        if let v = subtype { body["p_subtype"] = v }
        if let v = area { body["p_area"] = v }
        if let v = sortOrder { body["p_sort_order"] = v }
        if let v = timeMinutes { body["p_time_minutes"] = v }
        if let lat = latitude, let lng = longitude, lat.isFinite, lng.isFinite {
            body["p_latitude"] = lat
            body["p_longitude"] = lng
        }
        return body
    }
}

/// What `add_stop_with_rank` returns: the saved stop's id and the rank stored with it.
public struct AddedStopWithRank: Decodable, Equatable {
    public let id: String
    public let nightId: String
    public let bucket: Bucket
    public let categoryRank: Int
    public let sortOrder: Int?

    public init(id: String, nightId: String, bucket: Bucket, categoryRank: Int, sortOrder: Int?) {
        self.id = id
        self.nightId = nightId
        self.bucket = bucket
        self.categoryRank = categoryRank
        self.sortOrder = sortOrder
    }

    enum CodingKeys: String, CodingKey {
        case id, bucket
        case nightId = "night_id"
        case categoryRank = "category_rank"
        case sortOrder = "sort_order"
    }
}

/// Reads the reply from `add_stop_with_rank`. PostgREST sends the function's one row as a
/// one-element array (or as an object when asked for one); both are read. Anything else is nil.
public func addedStopWithRank(fromRPCBody data: Data) -> AddedStopWithRank? {
    let decoder = JSONDecoder()
    if let rows = try? decoder.decode([AddedStopWithRank].self, from: data) {
        return rows.count == 1 ? rows[0] : nil
    }
    return try? decoder.decode(AddedStopWithRank.self, from: data)
}
