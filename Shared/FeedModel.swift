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
    /// The site could not be reached the last time; the posts are from before.
    @Published private(set) var isOffline = false
    /// The newest post of the visit before: the border between seen and new.
    @Published private(set) var seen: Int?
    /// Rises when the view shall go to its top.
    @Published private(set) var toTop = 0
    /// The first post on screen, for the next start.
    var place: Int?
    /// Where the view has to begin; asked for once.
    private var start: Int?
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
    private static var first: [Feed] { Lists.shared.feeds }
    private static let folder = URL.cachesDirectory.appending(path: "Feeds", directoryHint: .isDirectory)
    /// A list as it was left.
    private struct Kept: Codable { var posts: [Post], place: Int?, newest: Int?, at: Date }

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

    /// Not on the main screen any more: its place is not kept.
    static func forget(_ feed: Feed) {
        kept[feed] = nil
        if let file = file(feed) { try? FileManager.default.removeItem(at: file) }
    }

    private static func file(_ feed: Feed) -> URL? {
        Session.shared.id.isEmpty ? nil : folder.appending(path: Session.shared.id, directoryHint: .isDirectory).appending(path: "\(feed.key).json")
    }

    static func blacklistChanged(_ new: Blacklist) { for model in all.allObjects where model.feed != nil { model.list.hide(by: new) } }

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
        if let feed, let file = cache, let data = try? Data(contentsOf: file), let old = try? JSONDecoder().decode(Kept.self, from: data) {
            list.remember(old.posts)
            // Hot of yesterday is of no interest any more; what is sorted by date can be read on.
            if feed.isByDate || Date().timeIntervalSince(old.at) < 12 * 3600, let place = old.place, place != list.posts.first?.id, list.posts.contains(where: { $0.id == place }) {
                start = place
                isAtTop = false
            }
            if feed.isByDate { newest = old.newest }
        }
    }

    private var cache: URL? {
        guard let feed, Self.first.contains(feed) else { return nil }
        #if DEBUG
        // To see what stands there while loading, nothing may be known from before.
        if UserDefaults.standard.bool(forKey: "TawnyDemoSlow") { return nil }
        #endif
        return Self.file(feed)
    }

    /// The newest post when the list was left.
    private var newest: Int?

    func show(_ posts: [Post]) { list.begin(posts, next: nil) }

    /// Where the view begins, the first time only.
    func takeStart() -> Int? { defer { start = nil }; return start }

    var only: Only { list.only }
    func show(only: Only) {
        list.show(only: only)
        toTop += 1
        if posts.isEmpty, hasMore { Task { await more() } }
    }

    /// What is loaded, in no order. Only for lists made for it.
    func mix(first: Int? = nil) { list.mix(first: first) }

    /// The app leaves the screen: every first page is kept as it is now.
    static func keep() { for model in kept.values { model.store() } }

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
        renew(new.page, new.next)
        toTop += 1
    }

    /// The list begins anew; what was its newest post is the border.
    private func renew(_ page: [Post], _ next: Feed.Page?) {
        let before = list.isFresh ? posts.map(\.id).max() : newest ?? posts.map(\.id).max()
        let hasNew = !posts.isEmpty && list.countNew(in: page) > 0
        list.begin(page, next: next)
        if feed?.isByDate == true, hasNew, let before { seen = before }
        place = posts.first?.id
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
            let (page, next) = try await Session.shared.site.posts(feed, page: nil, limit: Device.page)
            guard isCurrent(this) else { return }
            loadedAt = Date()
            isOffline = false
            let new = list.countNew(in: page)
            if byHand || isAtTop || posts.isEmpty {
                arrived = nil
                renew(page, next)
            } else {
                // Nothing is put in above somebody who reads.
                arrived = new > 0 ? (new, page, next) : nil
                if !list.isFresh { list.goOn(from: feed.page(afterRemembered: list.all.map(\.id), limit: Device.page)) }
            }
            store()
            if only == .all { Lists.shared.learn(feed, page.filter { !Session.shared.blacklist.hides($0) && $0.isAvailable }) }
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
                let (page, next) = try await Session.shared.site.posts(feed, page: list.next, limit: Device.page)
                guard isCurrent(this) else { return }
                if list.append(page, next: next) > 0 || !hasMore { break }
            }
            state = .idle
        } catch { failed(error, this) }
    }

    private func failed(_ error: Error, _ this: Int) {
        guard this == round else { return }
        let stopped = error is CancellationError || (error as? URLError)?.code == .cancelled
        state = stopped ? .idle : .failed(explain(error))
        if !stopped { isOffline = !(error is SiteError) }
    }

    /// From its beginning to a bit beyond the place where it is read.
    private func store() {
        guard let cache, !list.all.isEmpty else { return }
        let at = place.flatMap { place in list.all.firstIndex { $0.id == place } } ?? 0
        let end = min(list.all.count, max(Device.page, at + 30))
        // Too far down to be kept: then it begins at the top again.
        let posts = Kept(posts: Array(list.all.prefix(min(end, Device.page * 10))), place: at < Device.page * 10 - 20 ? place : nil, newest: list.all.map(\.id).max(), at: Date())
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(posts) else { return }
            try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: cache, options: .atomic)
        }
    }
}
