import Foundation

/// The order a playlist plays in. Shuffling keeps what is on, plays everything once before anything comes again, and going back leads to what was really heard before.
public struct PlayQueue: Equatable, Sendable {
    public private(set) var order: [Int]
    public private(set) var at: Int
    public var again: Shelf.Playlist.Again
    public private(set) var shuffles: Bool
    /// As the playlist has them.
    private var list: [Int]

    /// Nil when nothing can be played. `first` is where it begins; without it a shuffled list begins anywhere.
    public init?(_ list: [Int], first: Int? = nil, again: Shelf.Playlist.Again = .all, shuffles: Bool = false) {
        var generator = SystemRandomNumberGenerator()
        self.init(list, first: first, again: again, shuffles: shuffles, using: &generator)
    }

    public init?(_ list: [Int], first: Int? = nil, again: Shelf.Playlist.Again = .all, shuffles: Bool = false, using generator: inout some RandomNumberGenerator) {
        guard !list.isEmpty else { return nil }
        self.list = list
        self.again = again
        self.shuffles = shuffles
        order = list
        at = first.flatMap { list.firstIndex(of: $0) } ?? 0
        if shuffles {
            if first == nil { at = list.indices.randomElement(using: &generator) ?? 0 }
            mix(using: &generator)
        }
    }

    public var current: Int { order[at] }
    /// What comes after this one, for "Up next".
    public var upcoming: [Int] { Array(order[(at + 1)...]) }

    private mutating func mix(using generator: inout some RandomNumberGenerator) {
        let now = current
        order = [now] + list.filter { $0 != now }.shuffled(using: &generator)
        at = 0
    }

    public mutating func shuffle(_ on: Bool) {
        var generator = SystemRandomNumberGenerator()
        shuffle(on, using: &generator)
    }

    public mutating func shuffle(_ on: Bool, using generator: inout some RandomNumberGenerator) {
        guard on != shuffles else { return }
        shuffles = on
        if on { mix(using: &generator) } else {
            let now = current
            order = list
            at = list.firstIndex(of: now) ?? 0
        }
    }

    /// Something ended by itself. Nil: it is over.
    public mutating func ended() -> Int? {
        switch again {
        case .one: current
        case .all: next()
        case .off: at + 1 < order.count ? next() : nil
        }
    }

    /// The button: also beyond the end, whatever repeats.
    @discardableResult
    public mutating func next() -> Int {
        if at + 1 < order.count { at += 1 } else {
            let last = current
            at = 0
            // A new round in another order, but not the same one twice in a row.
            if shuffles, order.count > 2 {
                order = list.shuffled()
                if order[0] == last { order.swapAt(0, order.count - 1) }
            }
        }
        return current
    }

    @discardableResult
    public mutating func previous() -> Int {
        at = at > 0 ? at - 1 : order.count - 1
        return current
    }

    /// Chosen by hand.
    public mutating func go(to post: Int) { if let found = order.firstIndex(of: post) { at = found } }

    /// Moves something of what is still to come.
    public mutating func move(_ post: Int, before other: Int?) {
        guard post != current, post != other, let from = order.firstIndex(of: post), from > at else { return }
        order.remove(at: from)
        let to = other.flatMap { order.firstIndex(of: $0) } ?? order.count
        order.insert(post, at: max(at + 1, to))
    }

    /// The playlist was changed while it plays. False when nothing is left.
    public mutating func change(to new: [Int]) -> Bool {
        guard !new.isEmpty else { return false }
        let now = current, there = Set(new), known = Set(list)
        // The one that is on was taken out: the next one that is left takes its place.
        let stays = there.contains(now) ? now : upcoming.first(where: there.contains) ?? new[0]
        list = new
        order = shuffles ? order.filter(there.contains) + new.filter { !known.contains($0) } : new
        at = order.firstIndex(of: stays) ?? 0
        return true
    }
}
