import Foundation

/// What the iPhone wants to have on the Watch: always everything at once, so that a lost, late or doubled message does no harm.
public struct Handover: Codable, Equatable, Sendable {
    public struct Wish: Codable, Equatable, Sendable {
        public var post: Post
        public var at: Date
        /// The iPhone has the original and sends its sound: the Watch loads a third of what it would have to.
        public var sound: Bool?
    }
    /// Counts the changes; the Watch answers with the one it has read.
    public private(set) var revision = 0
    public private(set) var wishes: [Int: Wish] = [:]
    /// Taken back by name. An empty list from an iPhone that was set up anew must never clear a Watch.
    public private(set) var removed: [Int: Date] = [:]

    public init() {}

    /// `posts` in the order they are to be loaded. A post asked for again counts anew: also one that was removed on the Watch.
    public mutating func want(_ posts: [Post], sounds: Set<Int> = [], at now: Date) {
        guard !posts.isEmpty else { return }
        for (number, post) in posts.enumerated() where post.canBeSaved {
            var plain = post
            // Hearts and votes belong to an account, and the Watch may have another one on.
            plain.isFavourite = false
            plain.vote = 0
            wishes[post.id] = Wish(post: plain, at: now.addingTimeInterval(Double(number) / 1000), sound: sounds.contains(post.id) ? true : nil)
            removed[post.id] = nil
        }
        next(now)
    }

    public mutating func drop(_ ids: Set<Int>, at now: Date) {
        let gone = ids.filter { wishes[$0] != nil }
        guard !gone.isEmpty else { return }
        for id in gone { wishes[id] = nil; removed[id] = now }
        // Read long ago by any Watch that is in use.
        removed = removed.filter { now.timeIntervalSince($0.value) < 180 * 86_400 }
        next(now)
    }

    /// Set up anew, the iPhone must not count from the beginning: the Watch would take its lists for old ones.
    private mutating func next(_ now: Date) { revision = max(revision + 1, Int(now.timeIntervalSince1970)) }
}

/// How it stands on the Watch, as the Watch says.
public struct WatchReport: Codable, Equatable, Sendable {
    public enum State: Equatable, Sendable { case waiting, loading(Double), here, failed(String), removed }
    public var revision: Int
    public var at: Date
    public var free: Int64
    public var states: [Int: State]
    /// Saved there without the iPhone.
    public var own: Set<Int>
    /// Waits for the sound from the iPhone.
    public var needs: Set<Int>

    public init(revision: Int, at: Date, free: Int64, states: [Int: State], own: Set<Int>, needs: Set<Int> = []) { self.revision = revision; self.at = at; self.free = free; self.states = states; self.own = own; self.needs = needs }

    // As short as it can be: the system takes only small ones. "w", "l62", "h", "fThe reason", "r".
    private enum Key: String, CodingKey { case revision = "v", at = "t", free = "f", states = "s", own = "o", needs = "n" }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        try box.encode(revision, forKey: .revision)
        try box.encode(at, forKey: .at)
        try box.encode(free, forKey: .free)
        try box.encode(own.sorted(), forKey: .own)
        if !needs.isEmpty { try box.encode(needs.sorted(), forKey: .needs) }
        try box.encode(Dictionary(uniqueKeysWithValues: states.map { id, state in
            switch state {
            case .waiting: ("\(id)", "w")
            case .loading(let part): ("\(id)", "l\(Int((min(1, max(0, part)) * 100).rounded()))")
            case .here: ("\(id)", "h")
            case .failed(let why): ("\(id)", "f\(why)")
            case .removed: ("\(id)", "r")
            }
        }), forKey: .states)
    }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        revision = try box.decode(Int.self, forKey: .revision)
        at = try box.decode(Date.self, forKey: .at)
        free = (try? box.decode(Int64.self, forKey: .free)) ?? 0
        own = Set((try? box.decode([Int].self, forKey: .own)) ?? [])
        needs = Set((try? box.decode([Int].self, forKey: .needs)) ?? [])
        states = [:]
        for (key, word) in (try? box.decode([String: String].self, forKey: .states)) ?? [:] {
            guard let id = Int(key), let kind = word.first else { continue }
            let rest = String(word.dropFirst())
            switch kind {
            case "w": states[id] = .waiting
            case "l": states[id] = .loading((Double(rest) ?? 0) / 100)
            case "h": states[id] = .here
            case "f": states[id] = .failed(rest)
            case "r": states[id] = .removed
            // A newer Watch app knows more.
            default: break
            }
        }
    }
}

/// The Watch's side: what came from the iPhone, and what of it was taken off here.
public struct Inbox: Codable, Equatable, Sendable {
    public private(set) var revision = 0
    /// Came from the iPhone; true when it was saved here before that.
    public private(set) var came: [Int: Bool] = [:]
    /// Removed here: they stay away until the iPhone asks again.
    public private(set) var declined: [Int: Date] = [:]
    static let patience = 3 * 3600.0

    public init() {}

    /// Puts the wishes into the downloads. False: an old list, or one that was read already.
    @discardableResult
    public mutating func read(_ list: Handover, into shelf: inout Shelf, at now: Date) -> Bool {
        notice(shelf, at: now)
        guard list.revision > revision else { return false }
        revision = list.revision
        var new: [Post] = []
        for (id, wish) in list.wishes.sorted(by: { ($0.value.at, $0.key) < ($1.value.at, $1.key) }) where came[id] == nil {
            if let no = declined[id], no >= wish.at { continue }
            guard wish.post.canBeSaved else { continue }
            declined[id] = nil
            came[id] = shelf.items[id] != nil
            if came[id] == false { new.append(wish.post) }
        }
        shelf.save(new, at: now)
        // It does not come when the iPhone is away for long: then as before.
        for post in new where list.wishes[post.id]?.sound == true { shelf.change(post.id) { $0.soundBy = now.addingTimeInterval(Self.patience) } }
        // Only what is named, and nothing that was saved here, too.
        let gone = list.removed.keys.filter { came[$0] != nil && list.wishes[$0] == nil }
        shelf.remove(Set(gone.filter { came[$0] == false }))
        for id in gone { came[id] = nil }
        for id in list.removed.keys { declined[id] = nil }
        return true
    }

    /// What came and is not in the downloads any more was removed here.
    public mutating func notice(_ shelf: Shelf, at now: Date) {
        for id in came.keys where shelf.items[id] == nil { came[id] = nil; declined[id] = now }
    }

    public func report(_ shelf: Shelf, progress: [Int: Double], free: Int64, at now: Date) -> WatchReport {
        var states: [Int: WatchReport.State] = [:]
        for id in declined.keys { states[id] = .removed }
        for id in came.keys {
            guard let item = shelf.items[id] else { states[id] = .removed; continue }
            // Something to look at is here as soon as there is a file; the better sound may follow.
            states[id] = item.problem.map { .failed($0) } ?? (item.file != nil ? .here : progress[id].map { .loading($0) } ?? .waiting)
        }
        return WatchReport(revision: revision, at: now, free: free, states: states, own: Set(shelf.items.keys).subtracting(came.keys),
                           needs: Set(shelf.items.values.filter { $0.soundBy != nil && $0.stage != .done && $0.problem == nil }.map(\.id)))
    }
}

/// The iPhone's view of one post.
public enum WatchState: Equatable, Sendable {
    /// Not handed over yet; handed over, but the Watch has not read it; and what the Watch says.
    case none, queued, sent, waiting, loading(Double), here, failed(String), removed

    public init(_ id: Int, _ list: Handover, _ report: WatchReport?, isDelivered: Bool) {
        guard list.wishes[id] != nil else { self = report?.own.contains(id) == true ? .here : .none; return }
        guard let report, report.revision >= list.revision || report.states[id] == .here else {
            // An older answer still tells of what it knew.
            if case .loading(let part)? = report?.states[id] { self = .loading(part) } else { self = isDelivered ? .sent : .queued }
            return
        }
        switch report.states[id] {
        case .here: self = .here
        case .loading(let part): self = .loading(part)
        case .failed(let why): self = .failed(why)
        case .removed: self = .removed
        case .waiting, nil: self = .waiting
        }
    }
}
