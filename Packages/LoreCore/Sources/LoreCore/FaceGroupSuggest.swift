import Foundation

// MARK: - The same face in a stop's photos
//
// Groups the faces in one stop's photos by how alike they look, so the app could say "these people
// were in your photos" when asking who was there. It never says who: a group is a number, a few
// photos, and a face to show. The person picks the friend.
//
// Everything stays on the phone and in memory. The app's Vision calls (FaceGrouper.swift) make a
// print per face, this groups them, and the prints are gone when the screen is. Nothing here can be
// written to disk: `FacePrint` is deliberately not Codable.

/// A face found in a photo, as numbers that are close for faces that look alike.
public struct FacePrint: Equatable, Sendable {
    /// Which face this is (made up for this run, not an identity).
    public let id: String
    public let photoId: String
    public let vector: [Float]

    public init(id: String, photoId: String, vector: [Float]) {
        self.id = id
        self.photoId = photoId
        self.vector = vector
    }
}

/// One person's faces across a stop's photos.
public struct FaceGroup: Equatable, Sendable {
    /// In the order they were given. The first is the one to show.
    public let faceIds: [String]
    /// The photos they're in, in order, each once.
    public let photoIds: [String]
}

public enum FaceGroupSuggest {
    /// Faces further apart than this (0 the same, 2 opposite) are different people. Set on the
    /// cautious side: one person split in two is a smaller mistake than two people made one.
    public static let maxDistance = 0.6
    /// The most faces grouped for a stop. A crowd shot isn't who you were with.
    public static let maxFaces = 120

    /// The faces grouped by person, the one in the most photos first. Two faces in the same photo
    /// are never the same person. Each pass joins the two groups closest on average, until none are
    /// within `maxDistance`.
    public static func groups(_ prints: [FacePrint], maxDistance: Double = FaceGroupSuggest.maxDistance) -> [FaceGroup] {
        let faces = prints.filter { length($0.vector) > 0 }.prefix(maxFaces).map { ($0, unit($0.vector)) }
        let distances = faces.map { a in faces.map { b in distance(a.1, b.1) } }
        var groups = faces.indices.map { [$0] }
        while true {
            var best: (a: Int, b: Int, distance: Double)?
            for a in groups.indices {
                let photos = Set(groups[a].map { faces[$0].0.photoId })
                for b in groups.indices where b > a {
                    guard !groups[b].contains(where: { photos.contains(faces[$0].0.photoId) }) else { continue }
                    let pairs = groups[a].flatMap { i in groups[b].map { distances[i][$0] } }
                    let average = pairs.reduce(0, +) / Double(pairs.count)
                    if average <= maxDistance, average < (best?.distance ?? .infinity) { best = (a, b, average) }
                }
            }
            guard let join = best else { break }
            groups[join.a] += groups[join.b]
            groups.remove(at: join.b)
        }
        return groups.map { members in
            let sorted = members.sorted()
            var seen = Set<String>()
            return (first: sorted[0],
                    group: FaceGroup(faceIds: sorted.map { faces[$0].0.id },
                                     photoIds: sorted.map { faces[$0].0.photoId }.filter { seen.insert($0).inserted }))
        }
        .sorted { ($1.group.photoIds.count, $0.first) < ($0.group.photoIds.count, $1.first) }
        .map(\.group)
    }

    /// The people worth asking about: in at least two of the stop's photos. Someone in just one may
    /// have been walking by. One of them may be the person whose phone it is.
    public static func companions(_ prints: [FacePrint], maxDistance: Double = FaceGroupSuggest.maxDistance) -> [FaceGroup] {
        groups(prints, maxDistance: maxDistance).filter { $0.photoIds.count >= 2 }
    }

    private static func length(_ v: [Float]) -> Double {
        let sum = v.reduce(0.0) { $0 + Double($1) * Double($1) }
        return sum.isFinite ? sum.squareRoot() : 0
    }

    private static func unit(_ v: [Float]) -> [Double] {
        let n = length(v)
        return v.map { Double($0) / n }
    }

    /// Straight-line distance between two prints of length 1. Prints of different sizes (from two
    /// versions of Vision) can't be compared.
    private static func distance(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count else { return .infinity }
        return zip(a, b).reduce(0.0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot()
    }
}
