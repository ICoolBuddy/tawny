import AVFoundation
import TawnyKit
import WatchKit

/// Saved posts at the best quality the Watch can show. Pictures are the untouched original. A video is first the site's largest MP4, playable at once; then its original is loaded
/// for the sound, which goes under the picture without being encoded again.
@MainActor
final class Library: ObservableObject {
    static let shared = Library()

    struct Entry: Codable, Identifiable {
        enum Stage: String, Codable { case media, sound, done }
        /// The comic it is a page of. `alone`: it was saved by itself before, and stays when the comic goes.
        struct Page: Codable { var comic: Int, title: String, number: Int, of: Int, alone: Bool }
        var post: Post
        var added = Date()
        var stage = Stage.media
        var file: String?
        var bytes: Int64 = 0
        var hasOriginalSound = false
        /// Why it stopped for good. A missing connection is no reason: it goes on by itself.
        var problem: String?
        var page: Page?
        var id: Int { post.id }
        var isAlone: Bool { page?.alone ?? true }
    }

    /// The saved pages of a comic, in its order.
    struct Comic: Identifiable {
        let id: Int, title: String, of: Int
        let entries: [Entry]
        var posts: [Post] { entries.map(\.post) }
        var bytes: Int64 { entries.reduce(0) { $0 + $1.bytes } }
    }

    /// The newest first.
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var progress: [Int: Double] = [:]
    @Published private(set) var isWaitingForNetwork = false
    /// The viewer moves through the library like through any list. Pages of comics are read in the comic.
    let list = FeedModel(feed: nil)

    nonisolated static let folder: URL = {
        var url = URL.applicationSupportDirectory.appending(path: "Library", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }()
    private let index = Library.folder.appending(path: "index.json")
    private var worker: Task<Void, Never>?
    /// Its files are between two names at times.
    private var busy: Int?
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["User-Agent": Site.agent]
        configuration.timeoutIntervalForRequest = 30
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    private init() {
        if let data = try? Data(contentsOf: index) {
            if let saved = try? JSONDecoder().decode([Entry].self, from: data) {
                entries = saved
                sweep()
            } else {
                // Never write over a list that could not be read.
                try? FileManager.default.moveItem(at: index, to: Self.folder.appending(path: "index-unreadable-\(Int(Date().timeIntervalSince1970)).json"))
            }
        }
        list.show(alone.map(\.post))
    }

    var alone: [Entry] { entries.filter(\.isAlone) }

    func comic(_ id: Int) -> Comic? {
        let pages = entries.filter { $0.page?.comic == id }.sorted { ($0.page?.number ?? 0) < ($1.page?.number ?? 0) }
        return pages.first?.page.map { Comic(id: id, title: $0.title, of: $0.of, entries: pages) }
    }

    /// The one saved last comes first.
    var comics: [Comic] {
        var seen: Set<Int> = []
        return entries.compactMap { $0.page?.comic }.filter { seen.insert($0).inserted }.compactMap { comic($0) }
    }

    var bytes: Int64 { entries.reduce(0) { $0 + $1.bytes } }
    nonisolated static var free: Int64 { ((try? FileManager.default.attributesOfFileSystem(forPath: folder.path))?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0 }

    func entry(_ post: Post) -> Entry? { entries.first { $0.id == post.id } }

    func file(for post: Post) -> URL? {
        guard let name = entry(post)?.file else { return nil }
        let url = Self.folder.appending(path: name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func poster(for post: Post) -> URL? {
        let url = Self.folder.appending(path: "\(post.id)-poster")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func add(_ post: Post) {
        guard post.isAvailable, entry(post) == nil else { return }
        entries.insert(Entry(post: post), at: 0)
        save()
        goOn()
    }

    /// Many at once, loaded in this order. `comic`: the posts of the whole comic in its order; those that are here already become its pages, too.
    func add(_ posts: [Post], comic: (id: Int, title: String, posts: [Int])? = nil) {
        let have = Set(entries.map(\.id)), now = Date()
        entries.insert(contentsOf: posts.filter { $0.canBeSaved && !have.contains($0.id) }.enumerated().map { Entry(post: $1, added: now.addingTimeInterval(Double($0) / 1000)) }, at: 0)
        if let comic {
            let numbers = Dictionary(comic.posts.enumerated().map { ($1, $0 + 1) }, uniquingKeysWith: { first, _ in first })
            for at in entries.indices {
                guard let number = numbers[entries[at].id] else { continue }
                entries[at].page = .init(comic: comic.id, title: comic.title, number: number, of: comic.posts.count, alone: have.contains(entries[at].id) && entries[at].isAlone)
            }
        }
        save()
        goOn()
    }

    func remove(_ post: Post) { remove([post.id]) }

    func remove(_ comic: Comic) {
        for at in entries.indices where entries[at].page?.comic == comic.id && entries[at].isAlone { entries[at].page = nil }
        remove(Set(entries.filter { $0.page?.comic == comic.id }.map(\.id)))
    }

    private func remove(_ ids: Set<Int>) {
        entries.removeAll { ids.contains($0.id) }
        for id in ids {
            progress[id] = nil
            Courier.shared.cancel("\(id)")
        }
        save()
        sweep()
    }

    func tryAgain(_ comic: Comic) {
        for entry in comic.entries where entry.problem != nil { change(entry.id) { $0.problem = nil } }
        goOn()
    }

    func tryAgain(_ post: Post) {
        change(post.id) { $0.problem = nil }
        goOn()
    }

    /// Loads what is still missing. Called whenever the app comes to the front, too.
    func goOn() {
        guard worker == nil, pending != nil else { return }
        worker = Task {
            await work()
            worker = nil
        }
    }

    /// What is wanted first: something to watch for every post, the better sound after that.
    private var pending: Entry? {
        let open = entries.filter { $0.problem == nil && $0.stage != .done }.sorted { $0.added < $1.added }
        return open.first { $0.stage == .media } ?? open.first { $0.stage == .sound }
    }

    private func change(_ id: Int, _ change: (inout Entry) -> Void) {
        guard let at = entries.firstIndex(where: { $0.id == id }) else { return }
        change(&entries[at])
        save()
    }

    private func save() {
        list.show(alone.map(\.post))
        do { try JSONEncoder().encode(entries).write(to: index, options: .atomic) } catch { Session.shared.notice = "The Watch could not save the list." }
    }

    /// Removes files that belong to no post, except the one that is playing.
    private func sweep() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Self.folder.path)) ?? []
        for name in names where !name.hasPrefix("index") {
            let id = Int(name.prefix { $0.isNumber }), entry = entries.first { $0.id == id }
            if let busy, busy == id { continue }
            if name == entry?.file || (entry != nil && name.hasSuffix("-poster")) || name == Player.file?.lastPathComponent { continue }
            try? FileManager.default.removeItem(at: Self.folder.appending(path: name))
        }
        let ids = Set(entries.filter { $0.stage != .done }.map(\.id))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: Courier.folder.path)) ?? [] {
            let file = Piece(fileName: name)?.file ?? String(name.dropFirst("part-".count))
            if let id = Int(file.prefix { $0.isNumber }), ids.contains(id) { continue }
            try? FileManager.default.removeItem(at: Courier.folder.appending(path: name))
        }
    }

    // MARK: Working

    private enum Trouble: Error { case gone, full }

    /// The next file of a post: its name while loading, where it is, and how large the site says it is.
    private static func source(of entry: Entry) -> (name: String, url: URL, size: Int64)? {
        let post = entry.post
        if entry.stage == .sound { return post.original.url.map { ("\(post.id)-original.\(post.ext)", $0, Int64(post.size)) } }
        if post.kind == .video {
            guard let best = post.mp4s.first(where: { $0.url != nil }), let url = best.url else { return nil }
            return ("\(post.id)-site.mp4", url, Int64(best.size))
        }
        return post.original.url.map { ("\(post.id)-picture.\(post.ext)", $0, Int64(post.size)) }
    }

    private func work() async {
        var failures = 0
        defer { busy = nil }
        while let entry = pending {
            busy = entry.id
            do {
                guard let source = Self.source(of: entry) else { throw Trouble.gone }
                let part = try await fetch(source.name, source.url, source.size, for: entry.id)
                // Removed meanwhile.
                guard entries.contains(where: { $0.id == entry.id }) else { busy = nil; sweep(); continue }
                if entry.stage == .media { try await keep(part, source.name, entry.post) } else { await improve(part, entry) }
                failures = 0
                isWaitingForNetwork = false
            } catch Trouble.gone {
                change(entry.id) { if $0.stage == .sound { $0.stage = .done } else { $0.problem = "Not on the site any more" } }
            } catch Trouble.full {
                change(entry.id) { if $0.stage == .sound { $0.stage = .done } else { $0.problem = "The Watch is full" } }
            } catch {
                failures += 1
                isWaitingForNetwork = true
                Log.add("download: \((error as NSError).domain) \((error as NSError).code)")
                // Later, when the app is opened again. What has arrived stays.
                if failures > 5 { break }
                try? await Task.sleep(for: .seconds(min(30, 2 << failures)))
            }
            progress[entry.id] = nil
        }
        if pending == nil { isWaitingForNetwork = false }
    }

    private func keep(_ part: URL, _ name: String, _ post: Post) async throws {
        if poster(for: post) == nil, let small = post.sample?.url ?? post.preview?.url, let picture = try? await Pictures.shared.file(small) {
            try? FileManager.default.copyItem(at: picture, to: Self.folder.appending(path: "\(post.id)-poster"))
        }
        let target = Self.folder.appending(path: name)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: part, to: target)
        let better = post.needsOriginal(forSound: Prefs.isOn(Prefs.originalSound))
        change(post.id) {
            $0.file = name
            $0.bytes = Self.size(target)
            $0.stage = better ? .sound : .done
            $0.hasOriginalSound = post.ext == "mp4"
        }
        Log.add("saved \(Self.size(target) / 1_000_000) MB")
        if !better { tellIfDone() }
    }

    /// One tap on the wrist for the last file, not one for each of fifty.
    private func tellIfDone() { if pending == nil { WKInterfaceDevice.current().play(.success) } }

    /// Puts the original's sound under the picture that is here already. When that is not possible, the site's sound stays.
    private func improve(_ original: URL, _ entry: Entry) async {
        defer { try? FileManager.default.removeItem(at: original) }
        guard let old = file(for: entry.post) else { return change(entry.id) { $0.stage = .media } }
        let name = "\(entry.id)-best.mp4", new = Self.folder.appending(path: name)
        let made = await Task.detached(priority: .utility) { () -> Bool in
            do {
                try Repack.mp4(pictureOf: old, soundOf: original, to: new)
                let asset = AVURLAsset(url: new), before = AVURLAsset(url: old)
                let (playable, length, wanted) = try await (asset.load(.isPlayable), asset.load(.duration).seconds, before.load(.duration).seconds)
                return playable && abs(length - wanted) < 2.5
            } catch { return false }
        }.value
        Log.add("original sound: \(made ? "yes" : "no")")
        guard made, entries.contains(where: { $0.id == entry.id }) else {
            try? FileManager.default.removeItem(at: new)
            return change(entry.id) { $0.stage = .done }
        }
        change(entry.id) {
            $0.file = name
            $0.bytes = Self.size(new)
            $0.hasOriginalSound = true
            $0.stage = .done
        }
        busy = nil
        sweep()
        tellIfDone()
    }

    // MARK: Loading a file

    nonisolated private static func size(_ url: URL) -> Int64 { ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0 }

    /// 2 MB after the other into a file that survives a broken connection, a suspended app and a restart. With the wrist down the system loads pieces (`Courier`), which are put in here.
    private func fetch(_ name: String, _ url: URL, _ expected: Int64, for id: Int) async throws -> URL {
        let part = Courier.folder.appending(path: "part-\(name)")
        if url.isFileURL {
            try? FileManager.default.removeItem(at: part)
            try FileManager.default.copyItem(at: url, to: part)
            return part
        }
        #if DEBUG
        if Demo.isOn { try Demo.picture(url).write(to: part); return part }
        #endif
        if !FileManager.default.fileExists(atPath: part.path) { FileManager.default.createFile(atPath: part.path, contents: nil) }
        var total = expected, isSure = false
        while true {
            guard entries.contains(where: { $0.id == id }) else { return part }
            let done = Self.size(part)
            if total > 0 {
                progress[id] = min(1, Double(done) / Double(total))
                if done == total { return part }
                if let piece = Courier.piece(of: name, at: done, total: total) {
                    try await Task.detached { try Self.join(piece, to: part, at: done) }.value
                    continue
                }
                if let received = await Courier.shared.progress(of: name, at: done, total: total) {
                    progress[id] = min(1, Double(done + received) / Double(total))
                    try await Task.sleep(for: .seconds(1))
                    continue
                }
            }
            // The repackaged copy needs its place, too.
            if Self.free < max(0, total - done) * 2 + 300_000_000 { throw Trouble.full }
            var request = URLRequest(url: url)
            request.setValue("bytes=\(done)-\(done + 2_097_151)", forHTTPHeaderField: "Range")
            let (data, response) = try await session.data(for: request)
            let answer = response as? HTTPURLResponse
            switch answer?.statusCode {
            case 206:
                guard let range = ContentRange(answer?.value(forHTTPHeaderField: "Content-Range")), range.start == done, range.count == data.count else { throw URLError(.badServerResponse) }
                total = range.total
                isSure = true
                try Self.append(data, to: part)
            case 200:
                try data.write(to: part, options: .atomic)
                return part
            case 416:
                // More is here than the file has: begin again, once.
                if isSure { throw Trouble.gone }
                isSure = true
                total = 0
                try Data().write(to: part)
            case 403, 404, 410: throw Trouble.gone
            default: throw URLError(.badServerResponse)
            }
        }
    }

    nonisolated private static func append(_ data: Data, to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    nonisolated private static func join(_ piece: Piece, to file: URL, at place: Int64) throws {
        let url = Courier.folder.appending(path: piece.fileName), from = try FileHandle(forReadingFrom: url)
        defer { try? from.close(); try? FileManager.default.removeItem(at: url) }
        try from.seek(toOffset: UInt64(place - piece.offset))
        while let data = try from.read(upToCount: 1_048_576), !data.isEmpty { try append(data, to: file) }
    }

    /// The app is about to be suspended: the system may load the rest.
    func handOver() {
        // After a while the app is opened again; hundreds of tasks at once help nobody.
        Courier.shared.handOver(entries.filter { $0.stage != .done && $0.problem == nil }.sorted { $0.added < $1.added }.prefix(20).compactMap { entry in
            guard let source = Self.source(of: entry), !source.url.isFileURL, source.size > 0 else { return nil }
            return Courier.Job(file: source.name, url: source.url, done: Self.size(Courier.folder.appending(path: "part-\(source.name)")), total: source.size)
        })
    }

    /// Woken by the system because pieces arrived.
    func finishArrived() async {
        goOn()
        for _ in 0..<40 where worker != nil { try? await Task.sleep(for: .milliseconds(500)) }
    }
}

/// Loads on while the app is suspended. The system does it whenever it sees fit; the app loads what is still missing itself, so a slow or refused piece costs nothing.
@MainActor
final class Courier: NSObject, URLSessionDownloadDelegate {
    static let shared = Courier()
    /// Small enough that little is lost with a broken one, at most forty of them for a file.
    private static let pieceBytes: Int64 = 16 * 1_048_576, mostPieces: Int64 = 40

    struct Job { let file: String, url: URL, done: Int64, total: Int64 }

    nonisolated static let folder: URL = {
        let url = URL.applicationSupportDirectory.appending(path: "Partial", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: "tawny.library")
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = true
        // The files are public: nothing of the login goes along.
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpAdditionalHeaders = ["User-Agent": Site.agent]
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    /// Not on screen with the wrist up. Also right after a start in the background.
    var isAway = true
    private var handingOver = false
    private var eventsEnded = false
    private var watched: [String: (piece: Piece, received: Int64, since: Date)] = [:]

    func handOver(_ jobs: [Job]) {
        guard !jobs.isEmpty, !handingOver else { return }
        handingOver = true
        let finished = DispatchSemaphore(value: 0)
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Downloads go on") { expired in
            // Called a second time, on another thread, when the time is up early.
            if expired { finished.signal() } else { _ = finished.wait(timeout: .now() + 10) }
        }
        Task {
            defer { handingOver = false; finished.signal() }
            var have = Self.pieces() + (await running()).map(\.piece)
            for job in jobs {
                let new = Piece.missing(of: job.file, from: job.done, total: job.total, have: have, size: max(Self.pieceBytes, (job.total - job.done) / Self.mostPieces + 1))
                // Only a look at the clock: the wrist is up again.
                guard isAway else { return }
                for piece in new {
                    var request = URLRequest(url: job.url)
                    request.setValue("bytes=\(piece.offset)-\(piece.end - 1)", forHTTPHeaderField: "Range")
                    let task = session.downloadTask(with: request)
                    task.taskDescription = piece.fileName
                    task.countOfBytesClientExpectsToReceive = piece.length
                    task.resume()
                }
                have += new
                if !new.isEmpty { Log.add("background: \(new.count) pieces handed over") }
            }
        }
    }

    private func running() async -> [(task: URLSessionTask, piece: Piece)] {
        await session.allTasks.compactMap { task in
            guard task.state == .running || task.state == .suspended, let piece = task.taskDescription.flatMap({ Piece(fileName: $0) }) else { return nil }
            return (task, piece)
        }
    }

    nonisolated private static func pieces() -> [Piece] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).compactMap { Piece(fileName: $0) } }

    nonisolated static func piece(of file: String, at place: Int64, total: Int64) -> Piece? {
        pieces().filter { $0.file == file && $0.total == total && $0.covers(place) }.max { $0.end < $1.end }
    }

    /// Bytes the system has loaded of the piece at `place`; nil when the app should load on by itself. A piece that has not begun or stands still is taken back while the app is on screen.
    func progress(of file: String, at place: Int64, total: Int64) async -> Int64? {
        let all = await running().filter { $0.piece.file == file }
        for old in all where old.piece.total != total || old.piece.end <= place { old.task.cancel() }
        guard let now = all.first(where: { $0.piece.total == total && $0.piece.covers(place) }) else { return nil }
        let received = now.task.countOfBytesReceived
        if watched[file]?.piece != now.piece || watched[file]?.received != received { watched[file] = (now.piece, received, Date()) }
        let stands = watched[file].map { Date().timeIntervalSince($0.since) > 15 } ?? false
        if received > 0, !stands { return received }
        if !isAway { now.task.cancel() }
        return nil
    }

    /// `id` is the number every file name of a post begins with.
    func cancel(_ id: String) {
        Task { for (task, piece) in await running() where piece.file.hasPrefix(id + "-") { task.cancel() } }
    }

    /// The session has to exist to hear of finished pieces.
    func wake() async {
        _ = session
        for _ in 0..<40 where !eventsEnded { try? await Task.sleep(for: .milliseconds(200)) }
        eventsEnded = false
        await Library.shared.finishArrived()
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) { Task { @MainActor in self.eventsEnded = true } }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let piece = downloadTask.taskDescription.flatMap({ Piece(fileName: $0) }) else { return }
        let answer = downloadTask.response as? HTTPURLResponse
        let size = ((try? FileManager.default.attributesOfItem(atPath: location.path))?[.size] as? NSNumber)?.int64Value ?? 0
        // After a broken link the system may ask without our range; the file then has another length and is of no use.
        guard answer?.statusCode == 206, size == piece.length,
              ContentRange(answer?.value(forHTTPHeaderField: "Content-Range")) == ContentRange(start: piece.offset, count: piece.length, total: piece.total) else {
            Task { @MainActor in Log.add("background: piece refused, status \(answer?.statusCode ?? 0)") }
            return
        }
        // Now: the system deletes the file when this returns.
        let target = Self.folder.appending(path: piece.fileName)
        try? FileManager.default.removeItem(at: target)
        try? FileManager.default.moveItem(at: location, to: target)
        Task { @MainActor in Log.add("background: piece arrived") }
    }
}
