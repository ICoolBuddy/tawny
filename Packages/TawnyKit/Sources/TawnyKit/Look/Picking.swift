import Foundation

/// Choosing several things of a grid: a tap changes one, a finger that slides changes everything between where it began and where it is.
public struct Picking: Equatable, Sendable {
    public private(set) var ids: Set<Int> = []
    /// While a finger slides: what was chosen before, where it began, and whether it chooses or takes back.
    private var before: Set<Int> = []
    private var start: Int?
    private var adds = true

    public init() {}

    public mutating func toggle(_ id: Int) { if ids.remove(id) == nil { ids.insert(id) } }

    /// `order` is what the grid shows. The first thing touched decides: if it was chosen, sliding takes back.
    public mutating func begin(at place: Int, in order: [Int]) {
        guard order.indices.contains(place) else { return }
        before = ids
        start = place
        adds = !ids.contains(order[place])
        slide(to: place, in: order)
    }

    /// Going back undoes what the same slide has done.
    public mutating func slide(to place: Int, in order: [Int]) {
        guard let start, order.indices.contains(start), !order.isEmpty else { return }
        let end = min(max(place, 0), order.count - 1)
        let touched = order[min(start, end)...max(start, end)]
        ids = adds ? before.union(touched) : before.subtracting(touched)
    }

    public mutating func end() { start = nil; before = [] }
    public var isSliding: Bool { start != nil }

    /// Something went away meanwhile.
    public mutating func keep(only there: Set<Int>) { ids.formIntersection(there); before.formIntersection(there) }
}

/// Which thing of a grid lies at a point.
public struct GridPlaces: Equatable, Sendable {
    public var columns: Int, gap: Double, aspect: Double
    public init(columns: Int, gap: Double, aspect: Double) { self.columns = columns; self.gap = gap; self.aspect = aspect }

    /// Beside the grid the nearest one counts; nil when there is nothing.
    public func place(x: Double, y: Double, width: Double, count: Int) -> Int? {
        guard count > 0, width > 0, columns > 0 else { return nil }
        let cell = (width - gap * Double(columns - 1)) / Double(columns), line = cell / aspect + gap
        guard cell > 0, line > 0 else { return nil }
        let column = min(columns - 1, max(0, Int((x / (cell + gap)).rounded(.down)))), row = max(0, Int((y / line).rounded(.down)))
        return min(count - 1, row * columns + column)
    }
}
