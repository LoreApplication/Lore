import Foundation

/// One row of `my_left_nights`: a friend's night you left, and a night of yours that was a copy
/// of it ("Rank it too"), if you have one.
public struct LeftNightRow: Equatable {
    public let nightId: String
    public let copyId: String?

    public init(nightId: String, copyId: String?) {
        self.nightId = nightId
        self.copyId = copyId
    }
}

/// A friend's night you left and can put yourself back on.
public struct LeftNight: Equatable {
    public let nightId: String
    /// Your own nights that were copies of it.
    public let copyIds: [String]
    /// You left it a moment ago, on this phone.
    public let justLeft: Bool

    /// The button that puts you back.
    public var actionTitle: String { justLeft ? "Undo" : "Rejoin" }
}

/// The nights you left, for the places that still show one: a friend's feed card, and the recap
/// of your own copy. The server is the source of truth. Ids are compared without case.
public struct LeftNights: Equatable {
    private var nights: [String: LeftNight] = [:]

    public init() {}

    /// The list as the server has it. It only has nights you could rejoin now.
    public init(rows: [LeftNightRow]) {
        for (night, rows) in Dictionary(grouping: rows, by: { $0.nightId.lowercased() }) {
            nights[night] = LeftNight(nightId: night, copyIds: rows.compactMap { $0.copyId?.lowercased() },
                                      justLeft: false)
        }
    }

    public var isEmpty: Bool { nights.isEmpty }

    /// Set when you left this friend's night.
    public func left(_ nightId: String) -> LeftNight? { nights[nightId.lowercased()] }

    /// Set when this night of yours was a copy of a friend's night you left.
    public func left(copy copyId: String) -> LeftNight? {
        nights.values.first { $0.copyIds.contains(copyId.lowercased()) }
    }

    /// You just left `nightId`; `copy` is your own night ranked from it.
    public mutating func leave(_ nightId: String, copy: String?) {
        let id = nightId.lowercased()
        nights[id] = LeftNight(nightId: id, copyIds: [copy?.lowercased()].compactMap { $0 }, justLeft: true)
    }

    /// You're back on `nightId`. Returns what was known about it.
    @discardableResult
    public mutating func rejoin(_ nightId: String) -> LeftNight? {
        nights.removeValue(forKey: nightId.lowercased())
    }
}
