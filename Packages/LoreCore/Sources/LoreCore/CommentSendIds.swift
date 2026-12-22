import CryptoKit
import Foundation

/// The id each comment is sent with (`night_comments.client_id`), kept until the comment is known to
/// be posted. The same words on the same night by the same person get the same id, so a comment
/// sent again after a lost reply, or after the app was closed, is one comment on the server.
/// Once a comment has posted, its id is let go: the same words sent again are a new comment.
///
/// Holds the id and a hash of the words, not the words.
public struct CommentSendIds: Codable, Equatable, Sendable {
    private struct Entry: Codable, Equatable {
        let key: String
        let clientId: String
        let startedAt: Date
    }

    /// A try this old isn't the one being repeated.
    public static let lifetime: TimeInterval = 24 * 60 * 60
    static let limit = 20

    private var entries: [Entry] = []

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }

    /// The id to send this comment with. `makeId` gives a new one when it hasn't been tried before.
    public mutating func id(userId: String, nightId: String, body: String, now: Date,
                            makeId: () -> String = { UUID().uuidString.lowercased() }) -> String {
        entries.removeAll { now.timeIntervalSince($0.startedAt) > Self.lifetime }
        let key = Self.key(userId, nightId, body)
        if let known = entries.first(where: { $0.key == key }) { return known.clientId }
        let id = makeId()
        entries.append(Entry(key: key, clientId: id, startedAt: now))
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
        return id
    }

    /// The comment is on the server.
    public mutating func posted(_ clientId: String) {
        entries.removeAll { $0.clientId == clientId }
    }

    private static func key(_ userId: String, _ nightId: String, _ body: String) -> String {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let whole = "\(userId.lowercased())|\(nightId.lowercased())|\(text)"
        return SHA256.hash(data: Data(whole.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
