import Foundation

/// How the first posts of each list looked the last time. What stands there while a list loads has its shapes, not the same ones everywhere.
public struct Shapes: Codable, Equatable, Sendable {
    public struct Shape: Codable, Equatable, Sendable {
        /// Width by height.
        public let aspect: Double
        public let isVideo: Bool
        public init(_ aspect: Double, isVideo: Bool = false) { self.aspect = (min(4, max(0.2, aspect)) * 100).rounded() / 100; self.isVideo = isVideo }
    }

    private static let most = 60, perList = 4
    private var known: [String: [Shape]] = [:]
    /// The list seen last is at the end.
    private var order: [String] = []

    public init() {}

    public mutating func learn(_ feed: Feed, _ posts: [Post]) {
        guard !posts.isEmpty else { return }
        let key = feed.key
        known[key] = posts.prefix(Self.perList).map { Shape(Double($0.aspect), isVideo: $0.kind == .video) }
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > Self.most { known[order.removeFirst()] = nil }
    }

    public func expected(_ feed: Feed?, only: Only = .all) -> [Shape] {
        let isVideo = only == .video || only == .sound || (feed.flatMap { feed -> Bool? in if case .search(let text) = feed { return text.contains("type:webm") || text.contains("type:mp4") }; return nil } ?? false)
        if let feed, let there = known[feed.key], !there.isEmpty {
            let fitting = isVideo ? there.filter(\.isVideo) : only == .pictures ? there.filter { !$0.isVideo } : there
            if !fitting.isEmpty { return fitting }
        }
        return isVideo ? Self.videos : Self.pictures
    }

    /// Never opened: what is most common on the site, in turn (measured, RESEARCH.md).
    static let pictures = [Shape(0.74), Shape(1.33), Shape(0.89), Shape(0.74)]
    static let videos = [Shape(1.78, isVideo: true), Shape(0.56, isVideo: true), Shape(1.33, isVideo: true)]
}
