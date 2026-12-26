import Foundation

/// Everything that is saved on the device. Each file is here once; what was saved by itself, comics and playlists only point to it, and a file goes when nothing points to it any more.
/// The list has to survive every update of the app: unknown or damaged parts are left out one by one and never take the rest with them.
public struct Shelf: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Identifiable, Sendable {
        public enum Stage: String, Codable, Sendable { case media, sound, done }
        public var post: Post
        public var added: Date
        public var stage = Stage.media
        public var file: String?
        public var bytes: Int64 = 0
        public var hasOriginalSound = false
        /// The picture is the one that was uploaded, too, not the site's copy of it.
        public var isOriginal = false
        /// The original was here and could not be shown: the site's copy is taken.
        public var originalFails = false
        /// The iPhone sends the original's sound: until then it is not loaded here.
        public var soundBy: Date?
        /// Why it stopped for good. A missing connection is no reason.
        public var problem: String?
        /// Failures in a row that were not the connection's fault.
        public var failures = 0
        public var id: Int { post.id }

        public init(post: Post, added: Date) { self.post = post; self.added = added }
    }

    public struct Comic: Codable, Equatable, Identifiable, Sendable {
        /// The pool's number.
        public var id: Int
        public var title: String
        public var posts: [Int]
    }

    public struct Playlist: Codable, Equatable, Identifiable, Sendable {
        public enum Again: String, Codable, Sendable, CaseIterable { case all, one, off }
        public var id: Int
        public var name: String
        public var posts: [Int]
        /// Where it was left.
        public var post: Int?
        public var second = 0.0
        public var again = Again.all
        public var shuffles = false
        public var changed: Date
    }

    public private(set) var items: [Int: Item] = [:]
    /// Saved by themselves, the newest first.
    public private(set) var alone: [Int] = []
    /// The newest first.
    public private(set) var comics: [Comic] = []
    /// The one used last comes first.
    public private(set) var playlists: [Playlist] = []

    public init() {}

    // MARK: Saving and removing

    @discardableResult
    private mutating func put(_ post: Post, at date: Date) -> Bool {
        guard items[post.id] == nil else { return true }
        guard post.canBeSaved else { return false }
        items[post.id] = Item(post: post, added: date)
        return true
    }

    /// In the order they are to be loaded; the first of them stands on top.
    public mutating func save(_ posts: [Post], at now: Date) {
        var new: [Int] = []
        for (number, post) in posts.enumerated() where !alone.contains(post.id) && !new.contains(post.id) {
            if put(post, at: now.addingTimeInterval(Double(number) / 1000)) { new.append(post.id) }
        }
        alone = new + alone
    }

    /// The pages of a comic in its order, also the ones that are here already.
    public mutating func save(comic id: Int, _ title: String, _ posts: [Post], at now: Date) {
        var pages: [Int] = []
        for (number, post) in posts.enumerated() where !pages.contains(post.id) {
            if put(post, at: now.addingTimeInterval(Double(number) / 1000)) { pages.append(post.id) }
        }
        guard !pages.isEmpty else { return }
        comics.removeAll { $0.id == id }
        comics.insert(Comic(id: id, title: title, posts: pages), at: 0)
        clean()
    }

    /// Takes a post out of the list of single ones. Its file stays while a comic or a playlist needs it.
    public mutating func remove(_ posts: Set<Int>) { alone.removeAll(where: posts.contains); clean() }
    public mutating func remove(comic id: Int) { comics.removeAll { $0.id == id }; clean() }

    /// Out of every list, and the file with it.
    public mutating func erase(_ posts: Set<Int>) {
        alone.removeAll(where: posts.contains)
        for at in comics.indices { comics[at].posts.removeAll(where: posts.contains) }
        comics.removeAll { $0.posts.isEmpty }
        for at in playlists.indices { playlists[at].posts.removeAll(where: posts.contains) }
        clean()
    }

    private mutating func clean() {
        let used = Set(alone).union(comics.flatMap(\.posts)).union(playlists.flatMap(\.posts))
        items = items.filter { used.contains($0.key) }
    }

    public mutating func change(_ id: Int, _ change: (inout Item) -> Void) { if items[id] != nil { change(&items[id]!) } }

    // MARK: Playlists

    /// The number of the new list.
    public mutating func makePlaylist(_ name: String, _ posts: [Post] = [], at now: Date) -> Int {
        let id = (playlists.map(\.id).max() ?? 0) + 1
        playlists.insert(Playlist(id: id, name: name, posts: [], changed: now), at: 0)
        add(posts, to: id, at: now)
        return id
    }

    /// Posts that are not saved yet are saved with it.
    public mutating func add(_ posts: [Post], to id: Int, at now: Date) {
        guard let at = playlists.firstIndex(where: { $0.id == id }) else { return }
        for (number, post) in posts.enumerated() where !playlists[at].posts.contains(post.id) {
            if put(post, at: now.addingTimeInterval(Double(number) / 1000)) { playlists[at].posts.append(post.id) }
        }
        playlists[at].changed = now
    }

    /// Rename, order, take out, keep the place.
    public mutating func change(playlist id: Int, _ change: (inout Playlist) -> Void) {
        guard let at = playlists.firstIndex(where: { $0.id == id }) else { return }
        change(&playlists[at])
        playlists[at].posts = playlists[at].posts.filter { items[$0] != nil }
        clean()
    }

    public mutating func removePlaylist(_ id: Int) { playlists.removeAll { $0.id == id }; clean() }

    /// It was played: on top next time.
    public mutating func used(playlist id: Int, at now: Date) {
        guard let at = playlists.firstIndex(where: { $0.id == id }) else { return }
        var list = playlists.remove(at: at)
        list.changed = now
        playlists.insert(list, at: 0)
    }

    // MARK: Reading

    public func posts(_ ids: [Int]) -> [Post] { ids.compactMap { items[$0]?.post } }
    public func comic(_ id: Int) -> Comic? { comics.first { $0.id == id } }
    public func playlist(_ id: Int) -> Playlist? { playlists.first { $0.id == id } }
    /// Saved last comes first. What was saved together keeps the order it had in its list, as in the downloads: those stand a few thousandths of a second apart, for loading.
    public var newest: [Item] {
        var groups: [[Item]] = []
        for item in items.values.sorted(by: { ($0.added, $0.id) < ($1.added, $1.id) }) {
            if let last = groups.last?.last, item.added.timeIntervalSince(last.added) < 0.05 { groups[groups.count - 1].append(item) } else { groups.append([item]) }
        }
        return groups.reversed().flatMap { $0 }
    }
    public var largest: [Item] { items.values.filter { $0.bytes > 0 }.sorted { ($0.bytes, $0.id) > ($1.bytes, $1.id) } }
    public var bytes: Int64 { items.values.reduce(0) { $0 + $1.bytes } }

    /// What is loaded next: something to look at for every post first, the better sound after that; the oldest wish before newer ones.
    public var pending: Item? { waiting.first }
    public var waiting: [Item] {
        let now = Date()
        return items.values.filter { $0.problem == nil && $0.stage != .done && !($0.stage == .sound && $0.soundBy.map { $0 > now } ?? false) }
            .sorted { ($0.stage == .media ? 0 : 1, $0.added, $0.id) < ($1.stage == .media ? 0 : 1, $1.added, $1.id) }
    }

    // MARK: Storing

    private enum Key: String, CodingKey { case version, items, alone, comics, playlists }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        try box.encode(2, forKey: .version)
        try box.encode(items.values.sorted { $0.id < $1.id }, forKey: .items)
        try box.encode(alone, forKey: .alone)
        try box.encode(comics, forKey: .comics)
        try box.encode(playlists, forKey: .playlists)
    }

    public init(from decoder: Decoder) throws {
        self.init()
        // Up to 0.3.0 the file was a plain list.
        if let old = try? decoder.singleValueContainer().decode([Lenient<Old>].self) {
            self = Shelf(old.compactMap(\.value))
            isWhole = old.allSatisfy { $0.value != nil }
            return
        }
        let box = try decoder.container(keyedBy: Key.self)
        let all = try box.decode([Lenient<Item>].self, forKey: .items)
        items = Dictionary(all.compactMap(\.value).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        alone = ((try? box.decode([Int].self, forKey: .alone)) ?? []).filter { items[$0] != nil }
        comics = ((try? box.decode([Lenient<Comic>].self, forKey: .comics)) ?? []).compactMap(\.value)
        playlists = ((try? box.decode([Lenient<Playlist>].self, forKey: .playlists)) ?? []).compactMap(\.value)
        for at in comics.indices { comics[at].posts.removeAll { items[$0] == nil } }
        for at in playlists.indices { playlists[at].posts.removeAll { items[$0] == nil } }
        isWhole = all.allSatisfy { $0.value != nil }
        // Something of the lists could not be read: nothing that is here may get lost for it.
        let used = Set(alone).union(comics.flatMap(\.posts)).union(playlists.flatMap(\.posts))
        alone += newest.filter { !used.contains($0.id) }.map(\.id)
    }

    /// False when parts of the file could not be read: then no file on the disk may be removed as unknown.
    public private(set) var isWhole = true

    public static func == (a: Shelf, b: Shelf) -> Bool { a.items == b.items && a.alone == b.alone && a.comics == b.comics && a.playlists == b.playlists }

    /// An entry of 0.1.0 to 0.3.0.
    private struct Old: Decodable {
        struct Page: Decodable { var comic: Int, title: String, number: Int, alone: Bool }
        var item: Item
        var page: Page?
        private enum Key: String, CodingKey { case page }
        init(from decoder: Decoder) throws {
            item = try Item(from: decoder)
            page = try? decoder.container(keyedBy: Key.self).decodeIfPresent(Page.self, forKey: .page)
        }
    }

    private init(_ old: [Old]) {
        items = Dictionary(old.map { ($0.item.id, $0.item) }, uniquingKeysWith: { first, _ in first })
        alone = old.filter { $0.page?.alone ?? true }.map(\.item.id)
        var seen: Set<Int> = []
        for page in old.compactMap(\.page) where seen.insert(page.comic).inserted {
            let pages = old.filter { $0.page?.comic == page.comic }.sorted { ($0.page?.number ?? 0) < ($1.page?.number ?? 0) }
            comics.append(Comic(id: page.comic, title: page.title, posts: pages.map(\.item.id)))
        }
    }
}

extension Shelf.Item {
    private enum Key: String, CodingKey { case post, added, stage, file, bytes, hasOriginalSound, isOriginal, originalFails, soundBy, problem, failures }

    /// Only the post itself has to be there.
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        self.init(post: try box.decode(Post.self, forKey: .post), added: (try? box.decode(Date.self, forKey: .added)) ?? .distantPast)
        stage = (try? box.decode(Stage.self, forKey: .stage)) ?? .media
        file = try? box.decode(String.self, forKey: .file)
        bytes = (try? box.decode(Int64.self, forKey: .bytes)) ?? 0
        hasOriginalSound = (try? box.decode(Bool.self, forKey: .hasOriginalSound)) ?? false
        isOriginal = (try? box.decode(Bool.self, forKey: .isOriginal)) ?? false
        originalFails = (try? box.decode(Bool.self, forKey: .originalFails)) ?? false
        soundBy = try? box.decode(Date.self, forKey: .soundBy)
        problem = try? box.decode(String.self, forKey: .problem)
        failures = (try? box.decode(Int.self, forKey: .failures)) ?? 0
    }
}

extension Shelf.Playlist {
    private enum Key: String, CodingKey { case id, name, posts, post, second, again, shuffles, changed }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        self.init(id: try box.decode(Int.self, forKey: .id), name: (try? box.decode(String.self, forKey: .name)) ?? "Playlist", posts: try box.decode([Int].self, forKey: .posts),
                  changed: (try? box.decode(Date.self, forKey: .changed)) ?? .distantPast)
        post = try? box.decode(Int.self, forKey: .post)
        second = (try? box.decode(Double.self, forKey: .second)) ?? 0
        again = (try? box.decode(Again.self, forKey: .again)) ?? .all
        shuffles = (try? box.decode(Bool.self, forKey: .shuffles)) ?? false
    }
}
