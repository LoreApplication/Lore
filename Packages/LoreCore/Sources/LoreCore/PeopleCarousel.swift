import Foundation

/// The cards on the people web, swiped side by side (Launch 1.1, item 14): the pages, which ones
/// load their photos, and where the carousel goes when someone leaves it.
public enum PeopleCarousel {
    /// The cards in the web's order, each person once: two pages with one id would fight over the
    /// scroll position.
    public static func pages(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    /// The card in view and its two neighbors: the ones that load a photo.
    public static func isNear(_ index: Int, to current: String?, in pages: [String]) -> Bool {
        guard let current, let at = pages.firstIndex(of: current) else { return false }
        return abs(index - at) <= 1
    }

    /// The cards to build with `current` in view: it and two either side, so a card is there
    /// before its edge shows. The rest hold their place until then.
    public static func building(around current: String?, in pages: [String]) -> [String] {
        guard let current, let at = pages.firstIndex(of: current) else { return [] }
        return Array(pages[max(0, at - 2)...min(pages.count - 1, at + 2)])
    }

    /// What decides how tall a person's card is.
    public struct CardShape {
        let id: String
        let kind: PeopleRowKind
        let hasPhoto: Bool
        let hasNights: Bool
        let nameLength: Int
        let lineLength: Int

        public init(id: String, kind: PeopleRowKind, hasPhoto: Bool, hasNights: Bool,
                    nameLength: Int, lineLength: Int) {
            self.id = id
            self.kind = kind
            self.hasPhoto = hasPhoto
            self.hasNights = hasNights
            self.nameLength = nameLength
            self.lineLength = lineLength
        }
    }

    /// The few cards that can be the tallest, laid out unseen to set the carousel's height: for
    /// each layout (kind, photo, nights) the longest name and the longest line. Its size stays
    /// small however many people there are.
    public static func sizers(_ cards: [CardShape]) -> [String] {
        let layouts = Dictionary(grouping: cards) { "\($0.kind)|\($0.hasPhoto)|\($0.hasNights)" }
        var picked = Set<String>()
        for group in layouts.values {
            if let name = group.max(by: { $0.nameLength < $1.nameLength }) { picked.insert(name.id) }
            if let line = group.max(by: { $0.lineLength < $1.lineLength }) { picked.insert(line.id) }
        }
        return cards.map(\.id).filter(picked.contains)
    }

    /// Whether a change of page is a swipe to feel (one selection tap): not the first card
    /// settling as the carousel opens, and not the same one again.
    public static func taps(from old: String?, to new: String?) -> Bool {
        guard let old, let new else { return false }
        return old != new
    }

    /// Where to be when the pages change under the open carousel (someone was blocked): the same
    /// card if it's still there, else the one that took its place, else the last. Nil when
    /// nobody is left.
    public static func landing(current: String?, old: [String], new: [String]) -> String? {
        guard !new.isEmpty else { return nil }
        guard let current else { return new.first }
        if new.contains(current) { return current }
        let at = old.firstIndex(of: current) ?? 0
        // The nearest one after it that stayed, else the nearest before it.
        let after = old.dropFirst(at + 1).first { new.contains($0) }
        return after ?? old.prefix(at).last { new.contains($0) } ?? new.first
    }

    /// A card's size and opacity off to the side: a step back, so the one in view leads.
    public static let sideScale = 0.95
    public static let sideOpacity = 0.7
}
