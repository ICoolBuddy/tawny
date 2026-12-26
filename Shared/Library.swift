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
    /// Put together beside the one the app loads: the system may finish later ones earlier.
    private var putting: Set<Int> = []
    /// That did not work: they wait for their turn.
    private var notPut: Set<Int> = []
    private var meters: [Int: LoadMeter] = [:]
    private var watcher: Task<Void, Never>?
    private var steps = Steps()
    /// The server did not want several at once: for some minutes one after the other.
    private var refused = Date.distantPast
    /// One for each piece that is loaded at the same time: within one session the answers to the same address were mixed up on the Watch.
    private let sessions: [URLSession] = (0..<3).map { _ in
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["User-Agent": Site.agent]
        configuration.timeoutIntervalForRequest = 60
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }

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
        #if os(watchOS)
        Sync.shared.tell()
        #endif
        let gone = before.subtracting(shelf.items.keys)
        guard !gone.isEmpty else { return }
        for id in gone {
            progress[id] = nil
            meters[id] = nil
            Courier.shared.cancel("\(id)")
        }
        sweep()
    }

    /// The list could be opened: only then what is in it says what is here.
    var isReadable: Bool { if !mayWrite { read() }; return mayWrite }

    /// The list from the iPhone. False when it changed nothing, or when ours cannot be opened now: then it has to come again.
    func take(_ list: (inout Shelf) -> Bool) -> Bool {
        guard isReadable else { return false }
        var took = false
        change { took = list(&$0) }
        if took { writeNow(); goOn() }
        return took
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
            if let id, busy == id || putting.contains(id) { continue }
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
        watch()
        guard worker == nil else { return }
        worker = Task {
            await work()
            worker = nil
        }
    }

    private func update(_ id: Int, _ work: (inout Entry) -> Void) { change { $0.change(id, work) } }

    /// The next file of a post: its name while loading, where it is, and how large the site says it is.
    /// The iPhone keeps what was uploaded, picture and sound; the Watch cannot show it.
    private static func keepsWhole(_ entry: Entry) -> Bool { Device.isPhone && entry.post.hasPlayableOriginal && !entry.originalFails }

    private static func source(of entry: Entry, _ stage: Entry.Stage) -> (name: String, url: URL, size: Int64)? {
        let post = entry.post
        if stage == .sound || keepsWhole(entry) { return post.original.url.map { ("\(post.id)-original.\(post.ext)", $0, Int64(post.size)) } }
        if post.kind == .video {
            guard let best = post.mp4s.first(where: { $0.url != nil }), let url = best.url else { return nil }
            return ("\(post.id)-site.mp4", url, Int64(best.size))
        }
        return post.original.url.map { ("\(post.id)-picture.\(post.ext)", $0, Int64(post.size)) }
    }

    private func work() async {
        var broken = 0, before: (id: Int, bytes: Int64) = (0, 0)
        defer { busy = nil }
        while let entry = upNext {
            busy = entry.id
            // Something came since the last break: this is a slow connection, not a dead one.
            func gained() -> Bool {
                let bytes = Self.source(of: entry, entry.stage).map { Self.size(Courier.folder.appending(path: "part-\($0.name)")) } ?? 0
                defer { before = (entry.id, bytes) }
                return before.id == entry.id && bytes > before.bytes
            }
            do {
                let sent = Self.sentSound(entry.id)
                if entry.stage == .sound, FileManager.default.fileExists(atPath: sent.path) {
                    await improve(sent, entry, isSent: true)
                    if shelf.items[entry.id] == nil { busy = nil; sweep() }
                    continue
                }
                guard let source = Self.source(of: entry, entry.stage) else { throw Trouble.gone }
                let part = try await fetch(source.name, source.url, source.size, for: entry.id)
                // Removed meanwhile.
                guard shelf.items[entry.id] != nil else { busy = nil; sweep(); continue }
                if entry.stage == .media { try await keep(part, source.name, entry) } else if Self.keepsWhole(entry) { try await whole(part, entry) } else { await improve(part, entry) }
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

    private func keep(_ part: URL, _ name: String, _ entry: Entry) async throws {
        let post = entry.post
        if poster(for: post) == nil, let small = post.still(webp: Pictures.readsWebp, for: Device.appetite) ?? post.preview?.url, let picture = try? await Loader.shared.file(small, .later) {
            try? FileManager.default.copyItem(at: picture, to: Self.folder.appending(path: "\(post.id)-poster"))
        }
        if Self.keepsWhole(entry) { return try await whole(part, entry) }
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
            $0.isOriginal = post.ext == "mp4"
        }
        Log.add("saved \(Self.size(target) / 1_000_000) MB")
        if !better { tellIfDone() }
    }

    /// One tap on the wrist for the last file, not one for each of fifty.
    /// The page of the downloads is open: then there is nothing to tell.
    var isLookedAt = false
    private func tellIfDone() {
        #if os(iOS)
        Sync.shared.sendSounds()
        #endif
        if shelf.pending == nil, !isLookedAt { Haptics.play(.finished) }
    }

    /// The upload itself, moved into a file the iPhone can play; nothing in it is converted. What was here before stays until this one is seen to work.
    private func whole(_ original: URL, _ entry: Entry) async throws {
        // No room for the second file is no fault of the video.
        guard Self.free > Self.size(original) + 200_000_000 else { throw Trouble.full }
        let name = "\(entry.id)-original.mp4", new = Self.folder.appending(path: name), part = Self.folder.appending(path: "\(entry.id)-new.mp4")
        let sounds = entry.post.hasSound, length = entry.post.duration
        let problem = await Task.detached(priority: .utility) { () -> String? in
            do {
                try? FileManager.default.removeItem(at: part)
                try Repack.mp4(fromWebM: original, to: part)
                return await Self.problem(with: part, sounds: sounds, length: length)
            } catch { return "not moved: \(error)" }
        }.value
        let made = problem == nil
        Log.add("original: \(problem ?? "yes")")
        #if DEBUG
        lastProblem = problem
        #endif
        guard shelf.items[entry.id] != nil else { return remove(part, original) }
        if made { remove(new) }
        guard made, (try? FileManager.default.moveItem(at: part, to: new)) != nil else {
            // The site's copy instead, with this one's sound when that is possible.
            update(entry.id) { $0.originalFails = true }
            remove(part)
            return entry.stage == .sound ? await improve(original, entry) : remove(original)
        }
        remove(original)
        update(entry.id) {
            $0.file = name
            $0.bytes = Self.size(new)
            $0.hasOriginalSound = true
            $0.isOriginal = true
            $0.failures = 0
            $0.stage = .done
        }
        if busy == entry.id { busy = nil }
        sweep()
        tellIfDone()
    }

    private func remove(_ files: URL...) { for file in files { try? FileManager.default.removeItem(at: file) } }

    #if DEBUG
    /// Why an original was not kept, for the tests.
    private(set) var lastProblem: String?
    #endif

    /// Nil when a picture really comes out of it. `isPlayable` is of no use: the iPhone denies it for VP9 and shows it all the same (measured on an iPhone 15 Pro), the simulators affirm it for files that stay black.
    nonisolated private static func problem(with url: URL, sounds: Bool, length: Double?) async -> String? {
        #if os(iOS)
        let asset = AVURLAsset(url: url)
        do {
            let duration = try await asset.load(.duration).seconds
            if let length, length > 0, abs(duration - length) > 2.5 { return "length \(duration) instead of \(length)" }
            if sounds, try await asset.loadTracks(withMediaType: .audio).isEmpty { return "no sound" }
            guard let track = try await asset.loadTracks(withMediaType: .video).first else { return "no picture track" }
            let reader = try AVAssetReader(asset: asset)
            let frames = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
            reader.add(frames)
            guard reader.startReading() else { return "not read: \((reader.error as NSError?)?.code ?? 0)" }
            defer { reader.cancelReading() }
            // The first ones may come without a picture.
            for _ in 0..<5 { if let one = frames.copyNextSampleBuffer(), CMSampleBufferGetImageBuffer(one) != nil { return nil } }
            return "no picture: \((reader.error as NSError?)?.code ?? 0)"
        } catch { return "not opened: \((error as NSError).domain) \((error as NSError).code)" }
        #else
        return "not on this device"
        #endif
    }

    // MARK: Only the sound, from the iPhone

    /// Where it waits until the picture is here.
    nonisolated static func sentSound(_ id: Int) -> URL { Courier.folder.appending(path: "part-\(id)-sound.mp4") }

    #if os(watchOS)
    func soundCame(_ id: Int) {
        guard let entry = shelf.items[id], entry.stage != .done else { return remove(Self.sentSound(id)) }
        Log.add("sound from the iPhone")
        update(id) { $0.soundBy = nil }
        goOn()
    }
    #else
    /// It has, or will have, the sound of the original: the Watch need not load that.
    func hasSound(for post: Post) -> Bool {
        guard post.needsOriginal(forSound: true), let entry = entry(post), entry.problem == nil else { return false }
        return entry.stage != .done || entry.hasOriginalSound && entry.file?.hasSuffix(".mp4") == true
    }

    /// The sound of a saved video in a file of its own. Nil while the video is not here yet.
    func sound(of id: Int) async -> URL? {
        guard let entry = shelf.items[id], entry.stage == .done, entry.hasOriginalSound, let file = file(for: entry.post) else { return nil }
        let target = URL.temporaryDirectory.appending(path: "\(id)-sound.mp4")
        let made = await Task.detached(priority: .utility) { (try? Repack.sound(of: file, to: target)) != nil }.value
        return made ? target : nil
    }
    #endif

    /// Videos saved before the iPhone kept originals.
    var withoutOriginal: [Entry] { shelf.items.values.filter { $0.stage == .done && $0.problem == nil && !$0.isOriginal && Self.keepsWhole($0) } }
    func getOriginals() {
        let ids = withoutOriginal.map(\.id)
        change { shelf in for id in ids { shelf.change(id) { $0.stage = .sound; $0.failures = 0 } } }
        goOn()
    }

    /// Puts the original's sound under the picture that is here already. When that is not possible, the site's sound stays.
    /// The iPhone's sound does not fit: then the original is loaded after all.
    private func improve(_ original: URL, _ entry: Entry, isSent: Bool = false) async {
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
            return update(entry.id) { $0.soundBy = nil; if !isSent { $0.stage = .done } }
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

    // MARK: Behind the one the app loads

    private var upNext: Entry? { shelf.waiting.first { !putting.contains($0.id) } }

    private func show(_ id: Int, _ file: String, _ done: Int64, _ total: Int64, _ finished: [Piece], _ running: [(piece: Piece, received: Int64)] = []) {
        let part = meters[id, default: LoadMeter()].part(of: file, done: done, total: total, finished: finished, running: running)
        if progress[id] != part { progress[id] = part }
    }

    private func watch() {
        guard watcher == nil else { return }
        watcher = Task {
            while shelf.pending != nil, !Courier.shared.isAway {
                await lookAtOthers()
                try? await Task.sleep(for: .seconds(isLookedAt ? 1 : 3))
            }
            watcher = nil
        }
    }

    /// What the system loads of the later ones: each shows how far it is, and is ready as soon as all of it is here, not when its turn comes.
    private func lookAtOthers() async {
        let running = await Courier.shared.loading(), finished = Courier.pieces()
        for entry in shelf.waiting.prefix(40) where entry.stage == .media && entry.id != busy && !putting.contains(entry.id) {
            guard let source = Self.source(of: entry, .media) else { continue }
            let its = finished.filter { $0.file == source.name }, loads = running.filter { $0.piece.file == source.name }
            let done = Self.size(Courier.folder.appending(path: "part-\(source.name)")), total = its.first?.total ?? loads.first?.piece.total ?? source.size
            guard total > 0, done > 0 || !its.isEmpty || loads.contains(where: { $0.received > 0 }) else { continue }
            show(entry.id, source.name, done, total, its, loads)
            if !notPut.contains(entry.id), Piece.missing(of: source.name, from: done, total: total, have: its, size: total).isEmpty { put(entry, source.name, total) }
        }
    }

    private func put(_ entry: Entry, _ name: String, _ total: Int64) {
        putting.insert(entry.id)
        Task {
            let part = Courier.folder.appending(path: "part-\(name)")
            do {
                if !FileManager.default.fileExists(atPath: part.path) { FileManager.default.createFile(atPath: part.path, contents: nil) }
                while Self.size(part) < total, let piece = Courier.piece(of: name, at: Self.size(part), total: total) {
                    let done = Self.size(part)
                    try await Task.detached { try Self.join(piece, to: part, at: done) }.value
                }
                if Self.size(part) == total, shelf.items[entry.id]?.stage == .media { try await keep(part, name, entry) } else { notPut.insert(entry.id) }
            } catch {
                Log.add("put together: \((error as NSError).domain) \((error as NSError).code)")
                notPut.insert(entry.id)
            }
            putting.remove(entry.id)
            if shelf.items[entry.id]?.stage != .media { progress[entry.id] = nil }
            sweep()
            goOn()
        }
    }

    #if DEBUG
    private var hasHeld = false, arrived: Set<String> = []
    /// As when the system loads: half of each file, later the rest.
    private func arrive() {
        let first = busy ?? upNext?.id
        for entry in shelf.waiting where entry.stage == .media && entry.id != first {
            guard let source = Self.source(of: entry, .media), arrived.insert(source.name).inserted else { continue }
            Task {
                guard let data = source.url.isFileURL ? try? Data(contentsOf: source.url) : try? Demo.picture(source.url) else { return }
                let half = data.count / 2
                for (from, to) in [(0, half), (half, data.count)] {
                    try? await Task.sleep(for: .seconds(from == 0 ? 1 : 14))
                    try? data[from..<to].write(to: Courier.folder.appending(path: Piece(file: source.name, offset: Int64(from), length: Int64(to - from), total: Int64(data.count)).fileName))
                }
            }
        }
    }
    #endif

    // MARK: Loading a file

    nonisolated private static func size(_ url: URL) -> Int64 { ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0 }

    /// Piece by piece into a file that survives a broken connection, a suspended app and a restart. The system loads pieces at the same time, also with the wrist down (`Courier`); they are put in here.
    private func fetch(_ name: String, _ url: URL, _ expected: Int64, for id: Int) async throws -> URL {
        let part = Courier.folder.appending(path: "part-\(name)")
        #if DEBUG
        if Demo.arrives, !hasHeld { hasHeld = true; progress[id] = 0.2; try await Task.sleep(for: .seconds(40)) }
        #endif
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
        if progress[id] == nil { meters[id] = nil }
        var own: Int64 = 0, spent = 0.0
        while true {
            guard shelf.items[id] != nil else { return part }
            let done = Self.size(part)
            if total > 0 {
                show(id, name, done, total, Courier.pieces())
                if done == total { return part }
                // Longer than the site said: ask it again.
                if done > total { total = 0; continue }
                if let piece = Courier.piece(of: name, at: done, total: total) {
                    try await Task.detached { try Self.join(piece, to: part, at: done) }.value
                    continue
                }
                if let running = await Courier.shared.progress(of: name, at: done, total: total) {
                    show(id, name, done, total, Courier.pieces(), running)
                    try await Task.sleep(for: .seconds(1))
                    continue
                }
            }
            // The repackaged copy needs its place, too.
            if Self.free < max(0, total - done) * 2 + 300_000_000 { throw Trouble.full }
            // Someone looks at it: several pieces at once. In the background the system does the most of it.
            let lanes = Courier.shared.isAway || Date().timeIntervalSince(refused) < 300 ? 1 : 3
            let ranges = steps.next(done: done, total: total, count: lanes, taken: await Courier.shared.begun(name, total: total)), sessions = sessions, began = Date()
            let round = await Round.ask(ranges) { range, lane in
                var request = URLRequest(url: url)
                request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
                let (data, response) = try await sessions[lane % sessions.count].data(for: request)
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
                meters[id]?.restart()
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
        if Demo.isOn { if Demo.arrives { arrive() }; return }
        #endif
        var room = Self.free - 300_000_000, jobs: [Courier.Job] = []
        // Hundreds of tasks at once help nobody; the next ones follow with every finished file.
        // The files with the better sound come after all the videos, perhaps when nobody looks any more.
        let next = shelf.waiting.filter { !putting.contains($0.id) }.prefix(20), first = busy ?? next.first?.id
        let sounds = next.filter { entry in entry.stage == .media && !Self.keepsWhole(entry) && entry.soundBy == nil && !FileManager.default.fileExists(atPath: Self.sentSound(entry.id).path) && entry.post.needsOriginal(forSound: Prefs.isOn(Prefs.originalSound)) }
        for (entry, stage) in next.map({ ($0, $0.stage) }) + sounds.map({ ($0, Entry.Stage.sound) }) {
            // On the screen the app loads this one itself, faster than the system does for it.
            if !Courier.shared.isAway, entry.id == first, stage == entry.stage { continue }
            guard let source = Self.source(of: entry, stage), !source.url.isFileURL, source.size > 0, Store.shared.find(source.url) == nil else { continue }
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
        await lookAtOthers()
        // See `Courier.wake`: four seconds of the fifteen are used already.
        for _ in 0..<8 where worker != nil || !putting.isEmpty { try? await Task.sleep(for: .milliseconds(500)) }
    }
}
