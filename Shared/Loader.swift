import CryptoKit
import Foundation
import TawnyKit

/// Pictures, GIFs and videos from the site, kept while there is room. What was not looked at for the longest time goes first.
final class Store: @unchecked Sendable {
    static let shared = Store()
    static let sizes: [Int64] = Device.isPhone ? [2_000_000_000, 5_000_000_000, 10_000_000_000, 20_000_000_000] : [200_000_000, 500_000_000, 1_000_000_000, 2_000_000_000]

    private let lock = NSLock()
    private let folder = URL.cachesDirectory.appending(path: "Media", directoryHint: .isDirectory)
    private let indexFile = URL.cachesDirectory.appending(path: "media-index.json")
    private var index = CacheIndex()
    private var pins: [String: Int] = [:]
    private var writes = false

    private init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexFile), let old = try? JSONDecoder().decode(CacheIndex.self, from: data) { index = old }
        Task.detached(priority: .background) {
            // Up to 0.3.0.
            try? FileManager.default.removeItem(at: .cachesDirectory.appending(path: "Pictures"))
            self.compare()
        }
    }

    private static func name(_ url: URL) -> String { SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() }
    private func size(_ file: URL) -> Int64 { ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.int64Value ?? 0 }

    /// The system may empty the folder, and the app may have been stopped before the index was written.
    private func compare() {
        let there = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        lock.withLock {
            for name in index.entries.keys where !there.contains(name) { index.forget(name) }
            for name in there where index.entries[name] == nil { index.add(name, bytes: size(folder.appending(path: name)), pool: .pictures, at: .distantPast) }
        }
        makeRoom()
    }

    func find(_ url: URL) -> URL? {
        if url.isFileURL { return url }
        let name = Self.name(url), file = folder.appending(path: name)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        lock.withLock { index.use(name, at: Date()) }
        writeSoon()
        return file
    }

    func keep(_ loaded: URL, as url: URL, _ pool: CacheIndex.Pool) throws -> URL {
        let name = Self.name(url), file = folder.appending(path: name)
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: loaded, to: file)
        let bytes = size(file)
        lock.withLock { index.add(name, bytes: bytes, pool: pool, at: Date()) }
        makeRoom()
        writeSoon()
        return file
    }

    /// Playing or on screen: it has to stay.
    func pin(_ url: URL) { lock.withLock { pins[Self.name(url), default: 0] += 1 } }
    func unpin(_ url: URL) { lock.withLock { let name = Self.name(url); pins[name] = pins[name].flatMap { $0 > 1 ? $0 - 1 : nil } } }

    var bytes: Int64 { lock.withLock { index.bytes } }

    func makeRoom() {
        let free = Library.free, total = Int64(UserDefaults.standard.integer(forKey: Prefs.cacheSize))
        let gone = lock.withLock { index.evict(total: total, free: free, pinned: Set(pins.keys)) }
        for name in gone { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
        if !gone.isEmpty { Task { @MainActor in Log.add("cache: \(gone.count) files cleared away") } }
    }

    /// Empty at once; the files themselves go in the background.
    func clear() {
        let old = URL.cachesDirectory.appending(path: "Media-old-\(UUID().uuidString)", directoryHint: .isDirectory)
        lock.withLock {
            index = CacheIndex()
            try? FileManager.default.moveItem(at: folder, to: old)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        writeSoon()
        Task.detached(priority: .background) {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: URL.cachesDirectory.path)) ?? [] where name.hasPrefix("Media-old-") {
                try? FileManager.default.removeItem(at: .cachesDirectory.appending(path: name))
            }
        }
    }

    private func writeSoon() {
        let begins = lock.withLock { () -> Bool in defer { writes = true }; return !writes }
        guard begins else { return }
        Task.detached(priority: .background) {
            try? await Task.sleep(for: .seconds(8))
            self.write()
        }
    }

    func write() {
        let now = lock.withLock { () -> CacheIndex in writes = false; return index }
        if let data = try? JSONEncoder().encode(now) { try? data.write(to: indexFile, options: .atomic) }
    }
}

/// The one way media come in. What is on screen overtakes what is loaded ahead, and nothing is loaded twice.
actor Loader {
    static let shared = Loader()
    private var queue = LoadQueue(slots: Device.appetite.slots, largeSlots: Device.appetite.largeSlots)
    private var waiting: [URL: [Int: CheckedContinuation<URL, Error>]] = [:]
    private var tasks: [URL: Task<Void, Never>] = [:]
    private var pools: [URL: CacheIndex.Pool] = [:]
    private var meter = LinkMeter()
    private var ticket = 0
    /// The site will not give these, however often it is asked.
    private var refused: Set<URL> = []

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.httpAdditionalHeaders = ["User-Agent": Site.agent]
        configuration.timeoutIntervalForRequest = Device.isPhone ? 10 : 20
        configuration.timeoutIntervalForResource = 180
        // The wrist is often up before the connection is back.
        configuration.waitsForConnectivity = true
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()

    var link: LinkState { LinkState(bytesPerSecond: meter.speed(at: Date()), isSaving: ProcessInfo.processInfo.isLowPowerModeEnabled || Net.shared.isConstrained) }

    func file(_ url: URL, _ rank: Want.Rank, _ pool: CacheIndex.Pool = .pictures) async throws -> URL {
        if let here = Store.shared.find(url) { return here }
        if refused.contains(url) { throw URLError(.fileDoesNotExist) }
        ticket += 1
        let this = ticket
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled { return continuation.resume(throwing: CancellationError()) }
                waiting[url, default: [:]][this] = continuation
                pools[url] = pool
                queue.ask(url, rank)
                pump()
            }
        } onCancel: { Task { await self.leave(url, this) } }
    }

    private func leave(_ url: URL, _ this: Int) {
        guard let one = waiting[url]?.removeValue(forKey: this) else { return }
        one.resume(throwing: CancellationError())
        guard waiting[url]?.isEmpty ?? true else { return }
        waiting[url] = nil
        if queue.leave(url) { tasks[url]?.cancel() }
    }

    /// Replaces what is loaded ahead.
    func plan(_ wants: [Want]) {
        for url in queue.plan(wants.filter { !refused.contains($0.url) && Store.shared.find($0.url) == nil }) { tasks[url]?.cancel() }
        pump()
    }

    private func pump() {
        while let url = queue.next() { tasks[url] = Task { await load(url) } }
    }

    private func load(_ url: URL) async {
        var result: Result<URL, Error> = .failure(CancellationError())
        for attempt in 0..<3 {
            do {
                result = .success(try await fetch(url))
                break
            } catch {
                result = .failure(error)
                if Task.isCancelled || refused.contains(url) || waiting[url] == nil { break }
                try? await Task.sleep(for: .seconds(0.7 * Double(1 << attempt)))
            }
        }
        queue.finished(url)
        tasks[url] = nil
        if case .failure = result, Task.isCancelled, waiting[url] != nil {
            // Stopped, and asked for again in the same moment.
            queue.ask(url, .shownLarge)
        } else {
            for one in (waiting.removeValue(forKey: url) ?? [:]).values { one.resume(with: result) }
            pools[url] = nil
        }
        pump()
    }

    private func fetch(_ url: URL) async throws -> URL {
        #if DEBUG
        if Demo.isOn {
            try await Task.sleep(for: .milliseconds(250))
            let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try Demo.picture(url).write(to: file)
            return try Store.shared.keep(file, as: url, pools[url] ?? .pictures)
        }
        #endif
        let began = Date()
        let (loaded, response) = try await session.download(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            try? FileManager.default.removeItem(at: loaded)
            switch status {
            case 429, 503:
                queue.rest(until: Date().addingTimeInterval(30))
                Task { try? await Task.sleep(for: .seconds(31)); pump() }
            case 400..<500 where status != 408: refused.insert(url)
            default: break
            }
            throw URLError(.badServerResponse)
        }
        let file = try Store.shared.keep(loaded, as: url, pools[url] ?? .pictures)
        meter.add(bytes: Int(response.expectedContentLength), seconds: Date().timeIntervalSince(began), at: Date())
        return file
    }
}

/// Loads ahead of a list that is being read.
@MainActor
final class Lookahead {
    private var scroll = ScrollMeter()
    private var seen: [Int] = []
    private var resting: Task<Void, Never>?
    private var warming: Task<Void, Never>?

    /// The posts on screen, by their numbers.
    func see(_ ids: [Int], in model: FeedModel) {
        guard ids != seen, !ids.isEmpty else { return }
        seen = ids
        // In the order of the list, whatever order they are told in.
        if let first = model.posts.first(where: { ids.contains($0.id) }) { model.place = first.id }
        let places = Dictionary(model.posts.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        scroll.see(ids.compactMap { places[$0] }, at: Date())
        plan(model)
        resting?.cancel()
        resting = Task {
            try? await Task.sleep(for: .seconds(0.6))
            guard !Task.isCancelled else { return }
            scroll.rest()
            plan(model)
        }
    }

    /// The list has grown or is another one.
    func changed(_ model: FeedModel) { if scroll.visible != nil { plan(model) } }

    private func plan(_ model: FeedModel) {
        let posts = model.posts, scroll = scroll
        warming?.cancel()
        warming = Task {
            let link = await Loader.shared.link
            guard !Task.isCancelled else { return }
            if LoadPlan.needsMore(posts.count, scroll, link, Device.appetite) { Task { await model.more() } }
            await Loader.shared.plan(LoadPlan.ahead(posts, scroll, link, webp: Pictures.readsWebp, Device.appetite))
            // The very next ones are drawn already, too: a file alone is still a moment of nothing.
            let appetite = Device.appetite
            guard scroll.speed <= appetite.flick, let visible = scroll.visible else { return }
            let next = scroll.isForward ? Array(posts.dropFirst(visible.upperBound + 1).prefix(appetite.drawnSmall)) : posts.prefix(visible.lowerBound).suffix(appetite.drawnSmall).reversed()
            for post in next {
                if Task.isCancelled { return }
                if let small = post.small(webp: Pictures.readsWebp) { if let image = try? await Pictures.shared.image(small, Pictures.smallPixels, .aheadSmall) { Washes.shared.learn(post.id, image) } }
            }
            for post in next.prefix(link.isFast(appetite) ? appetite.drawnLarge : 1) where !link.isSaving {
                if Task.isCancelled { return }
                if let still = post.still(webp: Pictures.readsWebp, for: Device.appetite) { _ = try? await Pictures.shared.image(still, Card.pixels(post), .aheadLarge) }
            }
        }
    }
}
