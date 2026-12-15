import Foundation

/// Where an item ranked in `bucket` goes in a best-to-worst list whose items are ranked in
/// `order` (nil for an item with no bucket), as close to `preferred` as the buckets allow: after
/// every item in a better bucket and before the first worse (or unranked) item that follows them.
///
/// Used to put back a night kept on the phone because it never reached the server: its rank
/// index is from when it was logged, and the list it goes back into may have changed since (a
/// night logged or re-ranked on another phone), so the index alone could split a bucket.
public func bucketedInsertIndex(preferred: Int, bucket: Bucket, in order: [Bucket?]) -> Int {
    var lower = 0
    for (i, b) in order.enumerated() {
        if let b, b.rank < bucket.rank { lower = i + 1 }
    }
    var upper = order.count
    for i in lower..<order.count {
        if let b = order[i], b.rank <= bucket.rank { continue }
        upper = i
        break
    }
    return min(max(preferred, lower), upper)
}
