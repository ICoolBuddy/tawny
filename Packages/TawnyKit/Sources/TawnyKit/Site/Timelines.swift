import Foundation

extension Feed {
    /// The same for the same list, today and after an update: names of files and pages. 0, 1 and 2 are what 0.4.0 called its three lists.
    public var key: String {
        switch self {
        case .subscriptions: "0"
        case .hot: "1"
        case .favourites: "2"
        case .newest: "newest"
        case .upvoted: "upvoted"
        case .popular(let scale): "popular-\(scale.rawValue)"
        case .saved(let id): "saved-\(id)"
        case .pool(let id): "pool-\(id)"
        case .search(let text):
            // FNV-1a: Swift's own hash is another one at every start.
            "search-" + String(text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ").utf8.reduce(0xcbf2_9ce4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }, radix: 16)
        }
    }
}

/// The lists one swipes through on the main screen, in the reader's order.
public struct Timelines: Codable, Equatable, Sendable {
    public struct Entry: Codable, Hashable, Sendable, Identifiable {
        public let feed: Feed
        public let title: String
        public var id: String { feed.key }
        public init(_ feed: Feed, _ title: String) { self.feed = feed; self.title = title }
    }

    public static let most = 8
    public static let standard = Timelines([Entry(.subscriptions, "Following"), Entry(.hot, "Hot"), Entry(.favourites, "Favourites")])
    /// Never empty.
    public private(set) var entries: [Entry]

    public init(_ entries: [Entry]) {
        var seen: Set<String> = []
        let good = entries.filter { if case .pool = $0.feed { return false }; return seen.insert($0.id).inserted }
        self.entries = good.isEmpty ? [Entry(.subscriptions, "Following")] : Array(good.prefix(Self.most))
    }

    public var isFull: Bool { entries.count >= Self.most }
    public func contains(_ feed: Feed) -> Bool { entries.contains { $0.id == feed.key } }

    /// False when it is there already or there is no room.
    @discardableResult
    public mutating func add(_ entry: Entry) -> Bool {
        let new = Timelines(entries + [entry])
        defer { self = new }
        return new.entries.count > entries.count
    }

    /// The last one stays.
    @discardableResult
    public mutating func remove(_ id: String) -> Bool {
        guard entries.count > 1, let at = entries.firstIndex(where: { $0.id == id }) else { return false }
        entries.remove(at: at)
        return true
    }

    public mutating func move(_ id: String, to place: Int) {
        guard let at = entries.firstIndex(where: { $0.id == id }) else { return }
        let entry = entries.remove(at: at)
        entries.insert(entry, at: min(max(0, place), entries.count))
    }

    /// A list this version does not know is left out; the others stay.
    private struct Lenient: Decodable {
        let entry: Entry?
        init(from decoder: Decoder) throws { entry = try? Entry(from: decoder) }
    }
    private enum CodingKeys: CodingKey { case entries }
    public init(from decoder: Decoder) throws {
        self.init(try decoder.container(keyedBy: CodingKeys.self).decode([Lenient].self, forKey: .entries).compactMap(\.entry))
    }
}
