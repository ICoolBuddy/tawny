import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct Login: Codable, Hashable, Sendable {
    public var name: String
    public var key: String

    public init(name: String, key: String) {
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var header: String { "Basic " + Data("\(name):\(key)".utf8).base64EncodedString() }
}

// So that a key never ends up in a log or a crash report.
extension Login: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "Login" }
    public var debugDescription: String { "Login" }
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

public enum SiteError: Error, Equatable, Sendable {
    /// Name or key is wrong, or the account is banned.
    case login
    /// The site's own words, when it sends some.
    case refused(String?)
    case notFound
    case tooFast
    case down(Int)
    /// The answer is not in the form this app knows.
    case format
}

public struct Account: Codable, Sendable, Equatable {
    public var id: Int?
    public var name: String?
    public var blacklisted_tags: String?
    public var favorite_count: Int?
}

public struct SavedSearch: Decodable, Identifiable, Sendable, Hashable {
    public var id: Int
    public var name: String?
    public var query: String?
    public var is_tracked: Bool?
    public var new_count: Int?
    /// The followed tags as a search: that is the subscriptions list itself.
    public var is_subscription: Bool?
}

public struct Subscription: Decodable, Identifiable, Sendable, Hashable {
    public var id: Int
    public var tag_name: String?
}

public struct Suggestion: Decodable, Identifiable, Sendable, Hashable {
    public var id: Int
    public var name: String
    public var post_count: Int?
    public var category: Int?

    /// The category in words, as posts have it.
    public var kind: String {
        [0: "general", 1: "artist", 2: "contributor", 3: "copyright", 4: "character", 5: "species", 6: "invalid", 7: "meta", 8: "lore"][category ?? 0] ?? "general"
    }
}

public struct Comment: Decodable, Identifiable, Sendable, Hashable {
    public var id: Int
    public var creator_name: String?
    public var body: String
    public var score: Int?
    public var is_hidden: Bool?
}

public struct Pool: Decodable, Identifiable, Sendable, Hashable {
    public var id: Int
    public var name: String
    public var post_ids: [Int]
    public var is_active: Bool?
    public var post_count: Int?
    public var title: String { name.replacingOccurrences(of: "_", with: " ") }
}

/// Keeps requests at least this far apart, in the order they were asked for.
public actor Pace {
    private let gap: Double
    private var next = Date.distantPast

    public init(gap: Double = 1) { self.gap = gap }

    func turn() async throws {
        let start = max(Date(), next)
        next = start.addingTimeInterval(gap)
        let wait = start.timeIntervalSinceNow
        if wait > 0 { try await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
    }

    func rest(_ seconds: Double) { next = max(next, Date().addingTimeInterval(seconds)) }
}

/// The site's API: one request a second, reads again after a pause when it was too fast, writes never twice.
public struct Site: Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)

    public var login: Login?
    private let base: URL
    private let pace: Pace
    private let transport: Transport
    public static let agent = "Tawny/0.4 (personal viewer)"

    public init(login: Login?, base: URL = URL(string: "https://e621.net")!, pace: Pace = Pace(), transport: @escaping Transport = Site.network) {
        self.login = login
        self.base = base
        self.pace = pace
        self.transport = transport
    }

    private static let session: URLSession = {
        // Nothing of an account's lists stays in a system cache, and no cookies.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 25
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        return URLSession(configuration: configuration)
    }()

    public static let network: Transport = { request in
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    // MARK: Reading

    /// Posts as the site sends them, and what comes after them. Unreadable posts are left out, unless all are.
    public func posts(_ feed: Feed, page: Feed.Page? = nil, limit: Int = 40) async throws -> (posts: [Post], next: Feed.Page?) {
        var query = [("mode", "extended"), ("limit", "\(limit)")]
        if let tags = feed.tags, !tags.isEmpty { query.append(("tags", tags)) }
        if case .popular(let scale) = feed { query.append(("scale", scale.rawValue)) }
        switch page {
        case .number(let number): query.append(("page", "\(number)"))
        case .before(let id): query.append(("page", "b\(id)"))
        case nil: break
        }
        let posts = try decodePosts(await get(feed.path, query))
        return (posts, feed.page(after: page, received: posts.map(\.id), limit: limit))
    }

    public func post(_ id: Int) async throws -> Post { try decode(RawPost.self, await get("/posts/\(id).json", [("mode", "extended")])).post }
    public func account() async throws -> Account { try decode(Account.self, await get("/users/me.json")) }
    public func savedSearches() async throws -> [SavedSearch] { try list(await get("/saved_searches.json")).filter { $0.is_subscription != true } }
    public func subscriptions() async throws -> [Subscription] { try list(await get("/tag_subscriptions.json")) }
    public func pool(_ id: Int) async throws -> Pool { try decode(Pool.self, await get("/pools/\(id).json")) }

    /// Comics and series, the ones with new pages first; with a text only those that have it in their name.
    public func pools(named text: String = "") async throws -> [Pool] {
        let words = text.split(whereSeparator: \.isWhitespace).joined(separator: "_")
        return try list(await get("/pools.json", [("limit", "40"), ("search[category]", "series")] + (words.isEmpty ? [] : [("search[name_matches]", "*\(words)*")])))
    }

    /// Which posts the site finds alike; often none for new ones.
    public func similar(to post: Int) async throws -> [Int] {
        struct Answer: Decodable { struct Result: Decodable { var post_id: Int }; var results: [Result] }
        return try decode(Answer.self, await get("/posts/\(post)/similar/tags.json")).results.map(\.post_id).filter { $0 != post }
    }

    public func pools(_ ids: [Int]) async throws -> [Pool] {
        try list(await get("/pools.json", [("search[id]", ids.map(String.init).joined(separator: ",")), ("limit", "100")]))
    }

    /// How many posts have it, and its category.
    public func count(of tag: String) async throws -> Int? {
        struct Tag: Decodable { var name: String; var post_count: Int }
        let tags: [Tag] = try list(await get("/tags.json", [("search[name_matches]", tag)]))
        return tags.first { $0.name == tag }?.post_count
    }

    public func comments(on post: Int) async throws -> [Comment] {
        try list(await get("/comments.json", [("group_by", "comment"), ("search[post_id]", "\(post)"), ("search[order]", "id_asc"), ("limit", "100")]))
            .filter { $0.is_hidden != true }
    }

    /// Up to ten tags that begin like this, the most used first. Fewer than three letters find nothing.
    public func suggestions(for text: String) async throws -> [Suggestion] {
        guard text.count >= 3 else { return [] }
        return try list(await get("/tags/autocomplete.json", [("search[name_matches]", text)]))
    }

    // MARK: Changing the account

    public func setFavourite(_ on: Bool, post: Int) async throws {
        _ = try await on ? send("POST", "/favorites.json", [("post_id", "\(post)")]) : send("DELETE", "/favorites/\(post).json")
    }

    /// 1 or -1; the same vote again keeps it. 0 takes the vote back.
    public func vote(_ value: Int, post: Int) async throws {
        let path = "/posts/\(post)/votes.json"
        _ = try await value == 0 ? send("DELETE", path) : send("POST", path, query: [("score", "\(value)"), ("no_unvote", "true")])
    }

    /// The followed tags, each with the number it is removed by.
    public func followed() async throws -> [String: Int] {
        Dictionary(try await subscriptions().compactMap { entry in entry.tag_name.map { ($0, entry.id) } }, uniquingKeysWith: { first, _ in first })
    }

    /// Follows a tag or stops it, and gives back what is followed afterwards. `known` is what the app knew before.
    public func follow(_ tag: String, _ on: Bool, known: [String: Int]) async throws -> [String: Int] {
        var known = known
        if on {
            // The site answers "200" also when it did not do it, and says why.
            struct Answer: Decodable { struct Skipped: Decodable { var reason: String? }; var added: [Subscription]?, skipped: [Skipped]? }
            let data = try await send("POST", "/tag_subscriptions.json", [("tag_name", tag)]), answer = try? JSONDecoder().decode(Answer.self, from: data)
            if let new = answer?.added?.first { known[tag] = new.id; return known }
            if let reason = answer?.skipped?.first?.reason, reason != "already subscribed" { throw SiteError.refused("Not followed: \(reason).") }
            return try await followed()
        }
        if let id = known[tag] {
            do { try await unsubscribe(id); known[tag] = nil; return known } catch SiteError.notFound {}
        }
        // Stopped already, or stopped and followed again on another device: then it has another number.
        known = try await followed()
        if let id = known[tag] { try await unsubscribe(id); known[tag] = nil }
        return known
    }
    /// With new posts counted, as long as the account has room for that (50 of its 250).
    public func save(search: String) async throws -> SavedSearch {
        func ask(_ counts: Bool) async throws -> SavedSearch {
            try decode(SavedSearch.self, await send("POST", "/saved_searches.json", [("saved_search[query]", search), ("saved_search[is_tracked]", "\(counts)")]))
        }
        do { return try await ask(true) } catch SiteError.refused { return try await ask(false) }
    }
    public func remove(savedSearch id: Int) async throws { _ = try await send("DELETE", "/saved_searches/\(id).json") }

    public func unsubscribe(_ subscription: Int) async throws { _ = try await send("DELETE", "/tag_subscriptions/\(subscription).json") }

    // MARK: Requests

    func request(_ method: String, _ path: String, _ query: [(String, String)] = [], form: [(String, String)] = []) -> URLRequest {
        var parts = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        parts.path = path
        if !query.isEmpty { parts.percentEncodedQuery = Self.encode(query) }
        var request = URLRequest(url: parts.url!)
        request.httpMethod = method
        request.setValue(Self.agent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let login { request.setValue(login.header, forHTTPHeaderField: "Authorization") }
        if !form.isEmpty {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(Self.encode(form).utf8)
        }
        return request
    }

    /// `+` in a tag has to arrive as one, so everything unusual is encoded.
    private static func encode(_ items: [(String, String)]) -> String {
        var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        allowed.insert(charactersIn: ":")
        return items.map { "\($0.0.addingPercentEncoding(withAllowedCharacters: allowed)!)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed)!)" }
            .joined(separator: "&")
    }

    private func get(_ path: String, _ query: [(String, String)] = []) async throws -> Data {
        let request = request("GET", path, query)
        do { return try await perform(request) } catch SiteError.tooFast {
            await pace.rest(5)
            return try await perform(request)
        }
    }

    private func send(_ method: String, _ path: String, _ form: [(String, String)] = [], query: [(String, String)] = []) async throws -> Data {
        guard login != nil else { throw SiteError.login }
        return try await perform(request(method, path, query, form: form))
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        try await pace.turn()
        let (data, status) = try await transport(request)
        switch status {
        case 200..<300: return data
        case 401: throw SiteError.login
        case 403: throw SiteError.refused(Self.message(data))
        case 404: throw SiteError.notFound
        case 429, 503: throw SiteError.tooFast
        case 500...: throw SiteError.down(status)
        default: throw SiteError.refused(Self.message(data))
        }
    }

    private static func message(_ data: Data) -> String? {
        struct Answer: Decodable { var message: String?, reason: String? }
        let answer = try? JSONDecoder().decode(Answer.self, from: data)
        return answer?.message ?? answer?.reason
    }

    // MARK: Answers

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw SiteError.format }
    }

    func decodePosts(_ data: Data) throws -> [Post] {
        let all = try decode([Lenient<RawPost>].self, data)
        let posts = all.compactMap { $0.value?.post }
        if posts.isEmpty, !all.isEmpty { throw SiteError.format }
        return posts
    }

    /// An empty list can come as an object with an empty list in it.
    private func list<T: Decodable>(_ data: Data) throws -> [T] {
        if let list = try? JSONDecoder().decode([T].self, from: data) { return list }
        if let wrapped = try? JSONDecoder().decode([String: [T]].self, from: data), wrapped.values.allSatisfy(\.isEmpty) { return [] }
        throw SiteError.format
    }
}
