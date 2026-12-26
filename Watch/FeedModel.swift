import Foundation
import TawnyKit

/// A list of posts that grows as it is scrolled.
@MainActor
final class FeedModel: ObservableObject {
    enum State: Equatable { case idle, loading, failed(String) }

    /// Nil: a list from elsewhere (the library).
    let feed: Feed?
    @Published private(set) var posts: [Post] = []
    @Published private(set) var state = State.idle
    @Published private(set) var hasMore: Bool
    /// Left out by the account's blacklist.
    @Published private(set) var hidden = 0
    /// The post that was last on the whole screen.
    var lastOpened: Int?
    private var next: Feed.Page?
    private var known: Set<Int> = []
    private var loadedAt = Date.distantPast
    private var round = 0
    private var running: Task<Void, Never>?

    /// The first pages stay for the whole run, with their place, and are there at the next start.
    private static var kept: [Feed: FeedModel] = [:]
    static let first: [Feed] = [.subscriptions, .hot, .favourites]
    private static let folder = URL.cachesDirectory.appending(path: "Feeds", directoryHint: .isDirectory)

    static func of(_ feed: Feed) -> FeedModel {
        if let model = kept[feed] { return model }
        let model = FeedModel(feed: feed)
        if first.contains(feed) { kept[feed] = model }
        return model
    }

    static func forgetAll() {
        kept = [:]
        try? FileManager.default.removeItem(at: folder)
    }

    init(feed: Feed?) {
        self.feed = feed
        hasMore = feed != nil
        if case .pool(let id)? = feed, let saved = Library.shared.comic(id) {
            // All pages are here: nothing has to be asked. "Refresh" at the end finds new ones.
            posts = saved.posts
            if posts.count >= saved.of { hasMore = false; loadedAt = Date() }
        }
        if let file = cache, let data = try? Data(contentsOf: file), let old = try? JSONDecoder().decode([Post].self, from: data) { posts = visible(old) }
    }

    private var cache: URL? {
        guard let feed, let at = Self.first.firstIndex(of: feed) else { return nil }
        return Self.folder.appending(path: "\(at).json")
    }

    func show(_ posts: [Post]) { self.posts = posts }

    /// On first sight, and again when the list is old.
    func open() async { if Date().timeIntervalSince(loadedAt) > 1800 { await refresh() } }

    func refresh() async {
        guard feed != nil else { return }
        round += 1
        running?.cancel()
        running = nil
        next = nil
        await load(fresh: true)
    }

    func more() async {
        guard hasMore, feed != nil, loadedAt != .distantPast else { return }
        await load(fresh: false)
    }

    /// Loads on until there is enough or nothing more comes. False when the site did not answer.
    func load(until enough: () -> Bool) async -> Bool {
        await open()
        while !enough(), hasMore, !Task.isCancelled {
            if case .failed = state { return false }
            let before = next
            await more()
            // Nothing moved: without this it would ask for ever.
            if hasMore, next == before { return false }
        }
        if case .failed = state { return false }
        return !Task.isCancelled
    }

    private func load(fresh: Bool) async {
        if let running { return await running.value }
        let this = round
        let task = Task { await fetch(fresh, this) }
        running = task
        await task.value
        if this == round { running = nil }
    }

    private func fetch(_ fresh: Bool, _ this: Int) async {
        guard let feed else { return }
        state = .loading
        var isFirst = fresh
        do {
            // A page can be empty after the blacklist: then the next one, a few times.
            for _ in 0..<5 {
                let (page, after) = try await Session.shared.site.posts(feed, page: next)
                guard this == round, !Task.isCancelled else { return }
                if isFirst { known = []; hidden = 0 }
                let available = page.filter { $0.isAvailable && known.insert($0.id).inserted }
                let new = visible(available)
                hidden += available.count - new.count
                if isFirst {
                    posts = new
                    loadedAt = Date()
                    store(page)
                } else { posts += new }
                isFirst = false
                next = after
                hasMore = after != nil
                if !new.isEmpty || !hasMore { break }
            }
            state = .idle
        } catch {
            guard this == round, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
            state = .failed(explain(error))
        }
    }

    private func visible(_ posts: [Post]) -> [Post] {
        let blacklist = Session.shared.blacklist
        return blacklist.isEmpty ? posts : posts.filter { !blacklist.hides($0) }
    }

    private func store(_ posts: [Post]) {
        guard let cache, let data = try? JSONEncoder().encode(posts) else { return }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? data.write(to: cache, options: .atomic)
    }
}
