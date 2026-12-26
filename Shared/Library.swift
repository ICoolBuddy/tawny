import AVFoundation
import TawnyKit
import SwiftUI

/// Saved posts at the best quality the Watch can show. Pictures are the untouched original. A video is first the site's largest MP4, playable at once; then its original is loaded
/// for the sound, which goes under the picture without being encoded again. What is saved and why is kept in `Shelf`.
@MainActor
final class Library: ObservableObject {
    static let shared = Library()
    typealias Entry = Shelf.Item

    @Published private(set) var shelf = Shelf()
    @Published private(set) var progress: [Int: Double] = [:]
    @Published private(set) var isWaitingForNetwork = false
    /// What was saved by itself, for the viewer to move through. Pages of comics are read in the comic.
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
    /// The index could not be read whole: then no file is removed for not being in it.
    private var mayRemove = true
    /// It could not even be opened (a locked Watch): nothing may be written over it.
    private var mayWrite = true
    private var worker: Task<Void, Never>?
    private var writing: Task<Void, Never>?
    /// Its files are between two names at times.
    private var busy: Int?
    private var meter = LoadMeter()
    private var steps = Steps()
    /// The server did not want several at once: for some minutes one after the other.
    private var refused = Date.distantPast
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["User-Agent": Site.agent]
        configuration.timeoutIntervalForRequest = 60
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    private init() {
        #if DEBUG && os(iOS)
        // Each test begins with an empty library.
        if Demo.isOn, !UserDefaults.standard.bool(forKey: "TawnyDemoKeeps") {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: Self.folder.path)) ?? [] { try? FileManager.default.removeItem(at: Self.folder.appending(path: name)) }
        }
        #endif
        read()
        list.show(shelf.posts(shelf.alone))
    }

    private func read() {
        mayWrite = true
        guard FileManager.default.fileExists(atPath: index.path) else { return sweep() }
        guard let data = try? Data(contentsOf: index) else { mayRemove = false; mayWrite = false; return Log.add("library: index not readable now") }
        do {
            shelf = try JSONDecoder().decode(Shelf.self, from: data)
            mayRemove = shelf.isWhole
            // The first time a new version writes, what the old one wrote stays beside it.
            if data.first == UInt8(ascii: "[") || !shelf.isWhole { try? data.write(to: Self.folder.appending(path: "index-before-\(Int(Date().timeIntervalSince1970)).json")) }
        } catch {
            mayRemove = false
            try? FileManager.default.moveItem(at: index, to: Self.folder.appending(path: "index-unreadable-\(Int(Date().timeIntervalSince1970)).json"))
            Log.add("library: index damaged")
        }
        sweep()
    }

    // MARK: What is here

    var bytes: Int64 { shelf.bytes }
    var isEmpty: Bool { shelf.items.isEmpty }
    nonisolated static var free: Int64 { ((try? FileManager.default.attributesOfFileSystem(forPath: folder.path))?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0 }

    func entry(_ post: Post) -> Entry? { shelf.items[post.id] }
    func comic(_ id: Int) -> Shelf.Comic? { shelf.comic(id) }
    func posts(_ ids: [Int]) -> [Post] { shelf.posts(ids) }
    func entries(_ ids: [Int]) -> [Entry] { ids.compactMap { shelf.items[$0] } }

    func file(for post: Post) -> URL? {
        guard let name = entry(post)?.file else { return nil }
        let url = Self.folder.appending(path: name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func poster(for post: Post) -> URL? {
        guard entry(post) != nil else { return nil }
        let url = Self.folder.appending(path: "\(post.id)-poster")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: Changing it

    /// Every change goes through here: shown at once, written soon, and files nobody needs any more go.
    private func change(_ work: (inout Shelf) -> Void) {
        let before = Set(shelf.items.keys), alone = shelf.alone
        work(&shelf)
        if shelf.alone != alone { list.show(shelf.posts(shelf.alone)) }
        writeSoon()
        let gone = before.subtracting(shelf.items.keys)
        guard !gone.isEmpty else { return }
        for id in gone {
            progress[id] = nil
            Courier.shared.cancel("\(id)")
        }
        sweep()
    }

    func add(_ posts: [Post]) { change { $0.save(posts, at: Date()) }; goOn() }
    func add(_ post: Post) { add([post]) }
    func add(comic id: Int, _ title: String, _ posts: [Post]) { change { $0.save(comic: id, title, posts, at: Date()) }; goOn() }
    func remove(_ post: Post) { remove([post]) }
    func remove(_ posts: [Post]) { change { $0.erase(Set(posts.map(\.id))) } }
    func remove(comic id: Int) { change { $0.remove(comic: id) } }
    func removeFromList(_ posts: Set<Int>) { change { $0.remove(posts) } }

    @discardableResult
    func makePlaylist(_ name: String, _ posts: [Post] = []) -> Int {
        var id = 0
        change { id = $0.makePlaylist(name, posts, at: Date()) }
        goOn()
        return id
    }
    func add(_ posts: [Post], to playlist: Int) { change { $0.add(posts, to: playlist, at: Date()) }; goOn() }
    func change(playlist id: Int, _ work: (inout Shelf.Playlist) -> Void) { change { $0.change(playlist: id, work) } }
    func removePlaylist(_ id: Int) { change { $0.removePlaylist(id) } }
    func used(playlist id: Int) { change { $0.used(playlist: id, at: Date()) } }

    func tryAgain(_ ids: [Int]) {
        change { shelf in for id in ids { shelf.change(id) { $0.problem = nil; $0.failures = 0 } } }
        goOn()
    }

    /// Something about the post itself is known better now (a favourite, a vote).
    func change(post id: Int, _ work: (inout Post) -> Void) {
        guard shelf.items[id] != nil else { return }
        change { $0.change(id) { work(&$0.post) } }
        list.show(shelf.posts(shelf.alone))
    }

    /// Another account is on: whose hearts these were does not count any more.
    func forgetMarks() {
        guard !isEmpty else { return }
        change { shelf in for id in shelf.items.keys { shelf.change(id) { $0.post.isFavourite = false; $0.post.vote = 0 } } }
        list.show(shelf.posts(shelf.alone))
    }

    // MARK: Writing

    /// With hundreds of posts this is a large file: put together off the main thread, and not for every change.
    private func writeSoon() {
        guard writing == nil else { return }
        writing = Task {
            try? await Task.sleep(for: .seconds(1.5))
            writing = nil
            await write()
        }
    }

    private func write() async {
        guard mayWrite else { return }
        let now = shelf, index = index
        let done = await Task.detached(priority: .utility) { (try? JSONEncoder().encode(now).write(to: index, options: .atomic)) != nil }.value
        if !done { Session.shared.notice = "The \(Device.name) could not save the list." }
    }

    /// The app leaves the screen: it may never come back to a write that waits.
    func writeNow() {
        guard writing != nil, mayWrite else { return }
        writing?.cancel()
        writing = nil
        try? JSONEncoder().encode(shelf).write(to: index, options: .atomic)
    }

    /// Removes files that belong to no post, except the ones that play.
    private func sweep() {
        guard mayRemove, mayWrite else { return }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Self.folder.path)) ?? []
        for name in names where !name.hasPrefix("index") {
            let id = Int(name.prefix { $0.isNumber }), entry = id.flatMap { shelf.items[$0] }
            if let busy, busy == id { continue }
            if name == entry?.file || (entry != nil && name.hasSuffix("-poster")) || Player.files.contains(name) { continue }
            try? FileManager.default.removeItem(at: Self.folder.appending(path: name))
        }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: Courier.folder.path)) ?? [] {
            let file = Piece(fileName: name)?.file ?? String(name.dropFirst("part-".count))
            if let id = Int(file.prefix { $0.isNumber }), let entry = shelf.items[id], entry.stage != .done { continue }
            try? FileManager.default.removeItem(at: Courier.folder.appending(path: name))
        }
    }

    // MARK: Working

    private enum Trouble: Error { case gone, full, busy }
    private static let notLoaded = "Could not be loaded"

    /// The app is opened again: what failed then may work now.
    func tryFailed() {
        let failed = shelf.items.values.filter { $0.problem == Self.notLoaded }.map(\.id)
        if failed.isEmpty { goOn() } else { tryAgain(failed) }
    }

    /// Loads what is still missing. Called whenever the app comes to the front, too.
    func goOn() {
        if !mayWrite { read() }
        guard shelf.pending != nil else { return }
        order()
        guard worker == nil else { return }
        worker = Task {
            await work()
            worker = nil
        }
    }

    private func update(_ id: Int, _ work: (inout Entry) -> Void) { change { $0.change(id, work) } }

    /// The next file of a post: its name while loading, where it is, and how large the site says it is.
    private static func source(of post: Post, _ stage: Entry.Stage) -> (name: String, url: URL, size: Int64)? {
        if stage == .sound { return post.original.url.map { ("\(post.id)-original.\(post.ext)", $0, Int64(post.size)) } }
        if post.kind == .video {
            guard let best = post.mp4s.first(where: { $0.url != nil }), let url = best.url else { return nil }
            return ("\(post.id)-site.mp4", url, Int64(best.size))
        }
        return post.original.url.map { ("\(post.id)-picture.\(post.ext)", $0, Int64(post.size)) }
    }

    private func work() async {
        var broken = 0, before: (id: Int, bytes: Int64) = (0, 0)
        defer { busy = nil }
        while let entry = shelf.pending {
            busy = entry.id
            // Something came since the last break: this is a slow connection, not a dead one.
            func gained() -> Bool {
                let bytes = Self.source(of: entry.post, entry.stage).map { Self.size(Courier.folder.appending(path: "part-\($0.name)")) } ?? 0
                defer { before = (entry.id, bytes) }
                return before.id == entry.id && bytes > before.bytes
            }
            do {
                guard let source = Self.source(of: entry.post, entry.stage) else { throw Trouble.gone }
                let part = try await fetch(source.name, source.url, source.size, for: entry.id)
                // Removed meanwhile.
                guard shelf.items[entry.id] != nil else { busy = nil; sweep(); continue }
                if entry.stage == .media { try await keep(part, source.name, entry.post) } else { await improve(part, entry) }
                broken = 0
                isWaitingForNetwork = false
                order()
            } catch Trouble.gone {
                update(entry.id) { if $0.stage == .sound { $0.stage = .done } else { $0.problem = "Not on the site any more" } }
            } catch Trouble.full {
                update(entry.id) { if $0.stage == .sound { $0.stage = .done } else { $0.problem = "The \(Device.name) is full" } }
            } catch Trouble.busy {
                broken = gained() ? 1 : broken + 1
                isWaitingForNetwork = true
                if broken > 5, Courier.shared.isAway { break }
                try? await Task.sleep(for: .seconds(min(120, 5 << min(broken, 5))))
            } catch {
                guard shelf.items[entry.id] != nil else { busy = nil; sweep(); continue }
                Log.add("download: \((error as NSError).domain) \((error as NSError).code)")
                if (error as? CocoaError)?.code == .fileWriteOutOfSpace {
                    update(entry.id) { if $0.stage == .sound { $0.stage = .done } else { $0.problem = "The \(Device.name) is full" } }
                } else if let code = (error as? URLError)?.code, code != .badServerResponse {
                    broken = gained() ? 1 : broken + 1
                    isWaitingForNetwork = true
                    // Later, when the app is opened again. What has arrived stays. While somebody looks at it, it goes on trying.
                    if broken > 5, Courier.shared.isAway { break }
                    try? await Task.sleep(for: .seconds(min(30, 1 << min(broken, 5))))
                } else {
                    // This file's own fault: it must not hold up all the others.
                    update(entry.id) {
                        $0.failures += 1
                        if $0.failures >= 3 { if $0.stage == .sound { $0.stage = .done } else { $0.problem = Self.notLoaded } }
                    }
                    try? await Task.sleep(for: .seconds(3))
                }
            }
            // A break in the connection is no reason to begin the bar again.
            if shelf.items[entry.id].map({ $0.stage != entry.stage || $0.problem != nil }) ?? true { progress[entry.id] = nil }
        }
        if shelf.pending == nil { isWaitingForNetwork = false }
    }

    private func keep(_ part: URL, _ name: String, _ post: Post) async throws {
        if poster(for: post) == nil, let small = post.still(webp: Pictures.readsWebp) ?? post.preview?.url, let picture = try? await Loader.shared.file(small, .later) {
            try? FileManager.default.copyItem(at: picture, to: Self.folder.appending(path: "\(post.id)-poster"))
        }
        let target = Self.folder.appending(path: name)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: part, to: target)
        let better = post.needsOriginal(forSound: Prefs.isOn(Prefs.originalSound))
        update(post.id) {
            $0.file = name
            $0.bytes = Self.size(target)
            $0.failures = 0
            $0.stage = better ? .sound : .done
            $0.hasOriginalSound = post.ext == "mp4"
        }
        Log.add("saved \(Self.size(target) / 1_000_000) MB")
        if !better { tellIfDone() }
    }

    /// One tap on the wrist for the last file, not one for each of fifty.
    private func tellIfDone() { if shelf.pending == nil { Haptics.play(.success) } }

    /// Puts the original's sound under the picture that is here already. When that is not possible, the site's sound stays.
    private func improve(_ original: URL, _ entry: Entry) async {
        defer { try? FileManager.default.removeItem(at: original) }
        guard let old = file(for: entry.post) else { return update(entry.id) { $0.stage = .media } }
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
        guard made, shelf.items[entry.id] != nil else {
            try? FileManager.default.removeItem(at: new)
            return update(entry.id) { $0.stage = .done }
        }
        update(entry.id) {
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

    /// 2 MB after the other into a file that survives a broken connection, a suspended app and a restart. The system loads pieces at the same time, also with the wrist down (`Courier`); they are put in here.
    private func fetch(_ name: String, _ url: URL, _ expected: Int64, for id: Int) async throws -> URL {
        let part = Courier.folder.appending(path: "part-\(name)")
        // Looked at before: it is here already.
        if let here = Store.shared.find(url) {
            try? FileManager.default.removeItem(at: part)
            try FileManager.default.copyItem(at: here, to: part)
            return part
        }
        #if DEBUG
        if Demo.isOn { try Demo.picture(url).write(to: part); return part }
        #endif
        if !FileManager.default.fileExists(atPath: part.path) { FileManager.default.createFile(atPath: part.path, contents: nil) }
        var total = expected, isSure = false
        // Begun anew, not gone on with: the bar of the same file from before does not count.
        if progress[id] == nil { meter.restart() }
        var own: Int64 = 0, spent = 0.0
        while true {
            guard shelf.items[id] != nil else { return part }
            let done = Self.size(part)
            if total > 0 {
                progress[id] = meter.part(of: name, done: done, total: total, finished: Courier.pieces())
                if done == total { return part }
                // Longer than the site said: ask it again.
                if done > total { total = 0; continue }
                if let piece = Courier.piece(of: name, at: done, total: total) {
                    try await Task.detached { try Self.join(piece, to: part, at: done) }.value
                    continue
                }
                if let running = await Courier.shared.progress(of: name, at: done, total: total) {
                    progress[id] = meter.part(of: name, done: done, total: total, finished: Courier.pieces(), running: running)
                    try await Task.sleep(for: .seconds(1))
                    continue
                }
            }
            // The repackaged copy needs its place, too.
            if Self.free < max(0, total - done) * 2 + 300_000_000 { throw Trouble.full }
            // Someone looks at it: several pieces at once. In the background the system does the most of it.
            let lanes = Courier.shared.isAway || Date().timeIntervalSince(refused) < 300 ? 1 : 3
            let ranges = steps.next(done: done, total: total, count: lanes, taken: await Courier.shared.begun(name, total: total)), session = session, began = Date()
            let round = await Round.ask(ranges) { range in
                var request = URLRequest(url: url)
                request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
                let (data, response) = try await session.data(for: request)
                let answer = response as? HTTPURLResponse
                return Round.Answer(status: answer?.statusCode ?? 0, range: ContentRange(answer?.value(forHTTPHeaderField: "Content-Range")), data: data)
            }
            guard shelf.items[id] != nil else { return part }
            if round.isCrowded { refused = Date(); Log.add("app: refused, one at a time now") }
            if round.hasBreak { steps.broke() }
            switch round.end {
            case .more: break
            case .whole(let data):
                try data.write(to: part, options: .atomic)
                return part
            case .tooFar:
                // More is here than the file has: begin again, once.
                if isSure { throw Trouble.gone }
                isSure = true
                total = 0
                meter.restart()
                try Data().write(to: part)
                continue
            case .gone: throw Trouble.gone
            case .busy(let status):
                refused = Date()
                Log.add("app: busy, \(status)")
                throw Trouble.busy
            case .refused(let what):
                refused = Date()
                Log.add("app: refused, \(what)")
                throw URLError(.badServerResponse)
            case .broken(let error): throw error
            }
            for data in round.pieces { try Self.append(data, to: part) }
            if let its = round.total { total = its; isSure = true }
            let here = done + round.bytes
            // The rest of a file says nothing about the connection.
            if here < total, !round.hasBreak { steps.loaded(round.bytes, in: Date().timeIntervalSince(began), count: ranges.count) }
            own += round.bytes
            spent += Date().timeIntervalSince(began)
            if here == total, own > 1_000_000 { Log.add("app: \(own / 1_000_000) MB in \(Int(spent.rounded())) s") }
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

    /// Lets the system load what is missing. As soon as something is saved, not only when the app is left: then it would have to wait for a convenient moment (see `Courier.order`).
    func order() {
        #if DEBUG
        if Demo.isOn { return }
        #endif
        var room = Self.free - 300_000_000, jobs: [Courier.Job] = []
        // Hundreds of tasks at once help nobody; the next ones follow with every finished file.
        // The files with the better sound come after all the videos, perhaps when nobody looks any more.
        let next = shelf.waiting.prefix(20), first = next.first?.id
        let sounds = next.filter { entry in entry.stage == .media && entry.post.needsOriginal(forSound: Prefs.isOn(Prefs.originalSound)) }
        for (entry, stage) in next.map({ ($0, $0.stage) }) + sounds.map({ ($0, Entry.Stage.sound) }) {
            // On the screen the app loads this one itself, faster than the system does for it.
            if !Courier.shared.isAway, entry.id == first, stage == entry.stage { continue }
            guard let source = Self.source(of: entry.post, stage), !source.url.isFileURL, source.size > 0, Store.shared.find(source.url) == nil else { continue }
            let done = Self.size(Courier.folder.appending(path: "part-\(source.name)"))
            room -= (source.size - done) * 2
            guard room > 0 else { break }
            if done < source.size { jobs.append(Courier.Job(file: source.name, url: source.url, done: done, total: source.size)) }
        }
        Courier.shared.order(jobs)
    }

    /// Woken by the system because pieces arrived.
    func finishArrived() async {
        goOn()
        // See `Courier.wake`: four seconds of the fifteen are used already.
        for _ in 0..<8 where worker != nil { try? await Task.sleep(for: .milliseconds(500)) }
    }
}
