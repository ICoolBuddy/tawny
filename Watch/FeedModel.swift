import Foundation
import TawnyKit

/// A list of posts that grows as it is scrolled.
@MainActor
final class FeedModel: ObservableObject {
    enum State: Equatable { case idle, loading, failed(String) }

    /// Nil: a list from elsewhere (the library).
    let feed: Feed?
    @Published private var list: FeedList
    @Published private(set) var state = State.idle
    /// The list is asked for from its beginning.
    @Published private(set) var isRefreshing = false
    /// A newer beginning of the list, held back because the reader is further down.
    @Published private(set) var arrived: (count: Int, page: [Post], next: Feed.Page?)?
    /// The view says so. A list never changes under someone who is reading.
    var isAtTop = true
    /// The post that was last on the whole screen.
    var lastOpened: Int?
    private var loadedAt = Date.distantPast
    private var round = 0
    private var running: Task<Void, Never>?
    private let account = Session.shared.round

    #if DEBUG
    /// For the UI test: a refresh is over before it could be seen there.
    @Published private(set) var refreshes = 0
    #endif

    var posts: [Post] { list.posts }
    var hasMore: Bool { feed != nil && list.hasMore }
    var hidden: Int { list.hidden }

    /// The first pages stay for the whole run, with their place, and are there at the next start.
    private static var kept: [Feed: FeedModel] = [:]
    private static let all = NSHashTable<FeedModel>.weakObjects()
    static let first: [Feed] = [.subscriptions, .hot, .favourites]
    private static let folder = URL.cachesDirectory.appending(path: "Feeds", directoryHint: .isDirectory)

    static func of(_ feed: Feed) -> FeedModel {
        if let model = kept[feed] { return model }
        let model = FeedModel(feed: feed)
        if first.contains(feed) { kept[feed] = model }
        return model
    }

    /// The old lists may still get answers; they belong to nobody and are not stored.
    static func accountChanged(keeping accounts: [String]) {
        for model in all.allObjects where model.feed != nil { model.running?.cancel() }
        kept = [:]
        // Only what belongs to accounts that are gone, and what 0.3.0 left.
        let names = Set(accounts)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !names.contains(name) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }

    static func blacklistChanged() { for model in all.allObjects where model.feed != nil { model.list.hide(by: Session.shared.blacklist) } }

    static func change(_ id: Int, _ change: (inout Post) -> Void) { for model in all.allObjects { model.list.change(id, change) } }

    init(feed: Feed?) {
        self.feed = feed
        list = FeedList(blacklist: feed == nil ? Blacklist("") : Session.shared.blacklist)
        Self.all.add(self)
        if case .pool(let id)? = feed, let saved = Library.shared.comic(id) {
            // All pages are here: nothing has to be asked. "Refresh" at the end finds new ones.
            list.begin(Library.shared.posts(saved.posts), next: nil)
            loadedAt = Date()
        }
        if let file = cache, let data = try? Data(contentsOf: file), let old = try? JSONDecoder().decode([Post].self, from: data) { list.remember(old) }
    }

    private var cache: URL? {
        guard let feed, let at = Self.first.firstIndex(of: feed), !Session.shared.id.isEmpty else { return nil }
        return Self.folder.appending(path: Session.shared.id, directoryHint: .isDirectory).appending(path: "\(at).json")
    }

    func show(_ posts: [Post]) { list.begin(posts, next: nil) }

    /// On first sight, and again when the list is old.
    func open() async {
        guard feed != nil, Date().timeIntervalSince(loadedAt) > 1800 else { return }
        // Two views may open the same list.
        if isRefreshing, let running { return await running.value }
        await begin(byHand: false)
    }

    /// Asked for by the reader: the list starts anew.
    func refresh() async {
        guard feed != nil else { return }
        #if DEBUG
        refreshes += 1
        #endif
        await begin(byHand: true)
    }

    func showArrived() {
        guard let new = arrived else { return }
        arrived = nil
        list.begin(new.page, next: new.next)
    }

    func more() async {
        guard hasMore else { return }
        // Only remembered posts are here: nothing can follow them.
        guard list.isFresh else { return await begin(byHand: true) }
        await run { await self.fetchMore($0) }
    }

    /// Loads on until there is enough or nothing more comes. False when the site did not answer.
    func load(until enough: () -> Bool) async -> Bool {
        await open()
        while !enough(), hasMore, !Task.isCancelled {
            if case .failed = state { return false }
            let before = list.next
            await more()
            // Nothing moved: without this it would ask for ever.
            if hasMore, list.next == before { return false }
        }
        if case .failed = state { return false }
        return !Task.isCancelled
    }

    private func begin(byHand: Bool) async {
        // Something that loads already has to give way, or its page would end up in the new list.
        round += 1
        running?.cancel()
        running = nil
        isRefreshing = true
        await run { await self.fetchFirst($0, byHand: byHand) }
        isRefreshing = running != nil && isRefreshing
    }

    private func run(_ work: @escaping (Int) async -> Void) async {
        if let running { return await running.value }
        let this = round
        let task = Task { await work(this) }
        running = task
        await task.value
        if this == round { running = nil; isRefreshing = false }
    }

    private func isCurrent(_ this: Int) -> Bool { this == round && !Task.isCancelled && account == Session.shared.round }

    private func fetchFirst(_ this: Int, byHand: Bool) async {
        guard let feed else { return }
        state = .loading
        do {
            let (page, next) = try await Session.shared.site.posts(feed, page: nil)
            guard isCurrent(this) else { return }
            loadedAt = Date()
            store(page)
            let new = list.countNew(in: page)
            if byHand || isAtTop || posts.isEmpty { arrived = nil; list.begin(page, next: next) } else {
                arrived = new > 0 ? (new, page, next) : nil
                if !list.isFresh { list.goOn(from: next) }
            }
            state = .idle
            // Everything on it may be hidden by the blacklist.
            if posts.isEmpty, hasMore { await fetchMore(this) }
        } catch { failed(error, this) }
    }

    private func fetchMore(_ this: Int) async {
        guard let feed else { return }
        state = .loading
        do {
            for _ in 0..<5 {
                let (page, next) = try await Session.shared.site.posts(feed, page: list.next)
                guard isCurrent(this) else { return }
                if list.append(page, next: next) > 0 || !hasMore { break }
            }
            state = .idle
        } catch { failed(error, this) }
    }

    private func failed(_ error: Error, _ this: Int) {
        guard this == round else { return }
        state = error is CancellationError || (error as? URLError)?.code == .cancelled ? .idle : .failed(explain(error))
    }

    private func store(_ posts: [Post]) {
        guard let cache else { return }
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(posts) else { return }
            try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: cache, options: .atomic)
        }
    }
}
