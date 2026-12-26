import Foundation

/// The posts of a list as far as they are loaded, and what comes next. A failed request changes nothing here.
public struct FeedList: Sendable {
    public private(set) var posts: [Post] = []
    public private(set) var next: Feed.Page?
    /// Loaded from the site in this run, not only remembered.
    public private(set) var isFresh = false
    /// Left out by the blacklist.
    public private(set) var hidden = 0
    /// All that came, also the hidden ones: another blacklist can then be applied without asking again.
    private var all: [Post] = []
    private var known: Set<Int> = []
    private var blacklist: Blacklist

    public init(blacklist: Blacklist = Blacklist("")) { self.blacklist = blacklist }

    public var hasMore: Bool { !isFresh || next != nil }

    /// What was on screen last time.
    public mutating func remember(_ old: [Post]) { take(old); isFresh = false; next = nil }

    /// The list from its beginning.
    public mutating func begin(_ page: [Post], next: Feed.Page?) {
        take(page)
        self.next = next
        isFresh = true
    }

    /// The remembered posts stay where they are under the reader; older ones are added below from `next` on.
    public mutating func goOn(from next: Feed.Page?) { self.next = next; isFresh = true }

    /// How many posts were added that can be seen.
    @discardableResult
    public mutating func append(_ page: [Post], next: Feed.Page?) -> Int {
        guard isFresh else { return 0 }
        let new = page.filter { $0.isAvailable && known.insert($0.id).inserted }, seen = new.filter { !blacklist.hides($0) }
        all += new
        posts += seen
        hidden += new.count - seen.count
        self.next = next
        return seen.count
    }

    public mutating func hide(by new: Blacklist) {
        guard new != blacklist else { return }
        blacklist = new
        posts = all.filter { !new.hides($0) }
        hidden = all.count - posts.count
    }

    /// How many of these would be new here, and visible.
    public func countNew(in page: [Post]) -> Int { page.filter { $0.isAvailable && !known.contains($0.id) && !blacklist.hides($0) }.count }

    public mutating func change(_ id: Int, _ change: (inout Post) -> Void) {
        if let at = all.firstIndex(where: { $0.id == id }) { change(&all[at]) }
        if let at = posts.firstIndex(where: { $0.id == id }) { change(&posts[at]) }
    }

    private mutating func take(_ page: [Post]) {
        known = []
        all = page.filter { $0.isAvailable && known.insert($0.id).inserted }
        posts = all.filter { !blacklist.hides($0) }
        hidden = all.count - posts.count
    }
}

/// A favourite or a vote that was tapped: shown at once, sent one after the other. When the site refuses, what it said last counts, and only if nothing newer is on its way.
public struct Wish<Value: Equatable & Sendable>: Sendable {
    /// What the site has.
    public private(set) var known: Value
    /// What is shown.
    public private(set) var shown: Value
    private var open = 0

    public init(_ known: Value) { self.known = known; shown = known }

    public mutating func want(_ value: Value) { shown = value; open += 1 }

    /// The answer to the oldest open wish.
    public mutating func answered(_ value: Value, accepted: Bool) {
        open = max(0, open - 1)
        if accepted { known = value }
        if open == 0 { shown = known }
    }
}
