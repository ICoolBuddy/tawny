import Foundation

/// A list of posts the site can give.
public enum Feed: Hashable, Codable, Sendable {
    public enum Scale: String, Codable, Sendable, CaseIterable { case day, week, month }

    /// Posts with any tag the account follows.
    case subscriptions
    case hot
    case newest
    case favourites
    case upvoted
    case popular(Scale)
    case search(String)
    /// One of the account's saved searches, by its number.
    case saved(Int)
    case pool(Int)

    /// Which part of the list comes next.
    public enum Page: Hashable, Codable, Sendable {
        case number(Int)
        /// The posts older than this one: a list that grows meanwhile does not shift.
        case before(Int)
    }

    var path: String {
        switch self {
        case .favourites: "/favorites.json"
        case .popular: "/popular.json"
        default: "/posts.json"
        }
    }

    var tags: String? {
        switch self {
        case .subscriptions: "search:subscriptions"
        case .hot: "order:hot"
        case .newest: ""
        case .upvoted: "votedup:me"
        case .search(let text): text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        case .saved(let id): "search:\(id)"
        case .pool(let id): "pool:\(id) order:pool"
        case .favourites, .popular: nil
        }
    }

    /// Newest first by number, so the next page can be asked for by the last post.
    var isByNumber: Bool {
        guard let tags else { return false }
        return !tags.split(separator: " ").contains { $0.hasPrefix("order:") }
    }

    /// What follows a list that was remembered from last time. The same posts may come again, they are known by their numbers.
    public func page(afterRemembered ids: [Int], limit: Int = 40) -> Page? {
        guard !ids.isEmpty else { return nil }
        if case .popular = self { return nil }
        return isByNumber ? ids.min().map(Page.before) : .number(max(1, ids.count / limit) + 1)
    }

    /// What the account can keep of this list. Nil: the site takes no wildcards, no other saved searches and nothing longer than 500 letters, and single posts are no search.
    public var savable: String? {
        guard case .search = self, let tags, !tags.isEmpty, tags.count <= 500 else { return nil }
        let parts = tags.split(separator: " ")
        guard !tags.contains("*"), !parts.contains(where: { part in ["search:", "id:", "parent:", "order:random"].contains { part.drop { "-~".contains($0) }.hasPrefix($0) } }) else { return nil }
        return tags
    }

    /// The newest is on top, so there is a border between seen and new.
    public var isByDate: Bool { isByNumber }

    /// Nil at the end. `received` is what the site sent, before anything was hidden.
    public func page(after page: Page?, received: [Int], limit: Int) -> Page? {
        guard !received.isEmpty else { return nil }
        if case .popular = self { return nil }
        if isByNumber { return received.min().map(Page.before) }
        // Favourites and ordered lists: a short page can still be followed by more, an empty one cannot.
        guard case .number(let number) = page ?? .number(1), number < 750 else { return nil }
        return .number(number + 1)
    }
}
