import Foundation

// Profile v2 (behind `LaunchFlags.profileV2`): the row at the top of a profile opened from a
// circle ("Noah › Ben › Dante"). Tapping a face pushes, Back pops one, and tapping a crumb jumps
// back to it. Only the last few show, with an ellipsis in front.

/// A trail of pages, oldest first. The last one is the page on screen.
public struct Breadcrumbs<Element> {
    public private(set) var items: [Element]

    public init(_ items: [Element] = []) {
        self.items = items
    }

    public var count: Int { items.count }
    public var isEmpty: Bool { items.isEmpty }
    /// The page on screen.
    public var current: Element? { items.last }

    /// A new page on top (a tap on a face).
    public mutating func push(_ element: Element) {
        items.append(element)
    }

    /// Back: one step. Returns the page left, or nil when there was none.
    @discardableResult
    public mutating func pop() -> Element? {
        items.popLast()
    }

    /// A tap on the crumb at `index`: everything after it goes. An index outside the trail
    /// changes nothing.
    public mutating func jump(to index: Int) {
        guard items.indices.contains(index) else { return }
        items.removeSubrange((index + 1)...)
    }

    /// What the row shows: at most `cap` crumbs (5 by default), the newest ones, with how many are hidden in
    /// front (drawn as "…"). A cap under 1 shows just the current page.
    public func visible(cap: Int = 5) -> VisibleBreadcrumbs<Element> {
        let shown = max(1, cap)
        let hidden = max(0, items.count - shown)
        let crumbs = items.enumerated().dropFirst(hidden).map { VisibleCrumb(index: $0.offset, element: $0.element) }
        return VisibleBreadcrumbs(hiddenCount: hidden, crumbs: crumbs)
    }
}

extension Breadcrumbs: Equatable where Element: Equatable {}

/// One crumb in the row, with its place in the whole trail (for `jump(to:)`).
public struct VisibleCrumb<Element> {
    public let index: Int
    public let element: Element
}

extension VisibleCrumb: Equatable where Element: Equatable {}

/// The crumbs the row draws.
public struct VisibleBreadcrumbs<Element> {
    /// Crumbs left out at the front. More than 0 draws an ellipsis before the first crumb.
    public let hiddenCount: Int
    public let crumbs: [VisibleCrumb<Element>]

    public var showsEllipsis: Bool { hiddenCount > 0 }
    /// Where a tap on the ellipsis goes: the newest hidden crumb.
    public var ellipsisIndex: Int? { hiddenCount > 0 ? hiddenCount - 1 : nil }
}

extension VisibleBreadcrumbs: Equatable where Element: Equatable {}
