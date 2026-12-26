import Foundation

/// What of a list is shown.
public enum Only: String, Codable, Sendable, CaseIterable {
    case all, pictures, video, sound

    public func shows(_ post: Post) -> Bool {
        switch self {
        case .all: true
        case .pictures: post.kind != .video
        case .video: post.kind == .video
        case .sound: post.hasSound
        }
    }
}

extension Feed {
    /// The same list in no order. Nil: the site has no such thing, then what is loaded gets mixed. `name` is the account's.
    public func shuffled(for name: String) -> Feed? {
        switch self {
        case .subscriptions: .search("search:subscriptions order:random")
        case .newest: .search("order:random")
        case .favourites: name.isEmpty ? nil : .search("fav:\(name) order:random")
        case .upvoted: .search("votedup:me order:random")
        case .saved(let id): .search("search:\(id) order:random")
        case .search(let text): text.contains("order:") ? nil : .search(text + " order:random")
        case .hot, .popular, .pool: nil
        }
    }
}

/// Playlists that make themselves from what is saved. Nothing of them is stored, and none is ever empty.
public struct SmartList: Equatable, Identifiable, Sendable {
    public enum Kind: Hashable, Sendable { case favourites, loops, newest, artist(String) }
    public var kind: Kind
    public var posts: [Int]
    public var id: Kind { kind }

    public var name: String {
        switch kind {
        case .favourites: "Favourites"
        case .loops: "Short loops"
        case .newest: "Newest saved"
        case .artist(let tag): tag.replacingOccurrences(of: "_", with: " ")
        }
    }

    public static func all(of shelf: Shelf) -> [SmartList] {
        let videos = shelf.items.values.filter { $0.post.kind == .video && $0.file != nil }.sorted { ($0.added, $0.id) > ($1.added, $1.id) }
        guard videos.count > 1 else { return [] }
        var lists = [SmartList(kind: .favourites, posts: videos.filter { $0.post.isFavourite && $0.post.hasSound }.map(\.id)),
                     SmartList(kind: .loops, posts: videos.filter { ($0.post.duration ?? .infinity) < 30 }.map(\.id)),
                     SmartList(kind: .newest, posts: Array(videos.prefix(20).map(\.id)))]
        var byArtist: [String: [Int]] = [:]
        for video in videos { for artist in video.post.artists { byArtist[artist, default: []].append(video.id) } }
        lists += byArtist.filter { $0.value.count >= 5 }.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.prefix(6).map { SmartList(kind: .artist($0.key), posts: $0.value) }
        return lists.filter { !$0.posts.isEmpty }
    }
}

/// A name for a new playlist without typing. Made only of names and of the time, never of general tags: those can be explicit, and a list's name is seen by others.
public func playlistNames(for posts: [Post], taken: [String], at now: Date, calendar: Calendar = .current) -> [String] {
    var names: [String] = []
    for (kind, share) in [("artist", 0.6), ("character", 0.6), ("copyright", 0.7)] {
        var counts: [String: Int] = [:]
        for post in posts { for tag in kind == "artist" ? post.artists : post.tags[kind] ?? [] { counts[tag, default: 0] += 1 } }
        if let best = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), Double(best.value) >= share * Double(posts.count) { names.append(best.key.replacingOccurrences(of: "_", with: " ")) }
    }
    let day = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][(calendar.component(.weekday, from: now) - 1) % 7]
    let hour = calendar.component(.hour, from: now), part = hour < 5 ? "night" : hour < 12 ? "morning" : hour < 18 ? "afternoon" : hour < 22 ? "evening" : "night"
    names.append("\(day) \(part)")
    names += ["Slow and quiet", "Evening mix", "On the way", "Round and round", "Small hours", "Again and again", "Rainy day", "Best of", "Warm lights", "Long way home"]
    let used = Set(taken.map { $0.lowercased() })
    var seen: Set<String> = []
    return names.map { name in
        var free = name, number = 2
        while used.contains(free.lowercased()) { free = "\(name) \(number)"; number += 1 }
        return free
    }.filter { seen.insert($0).inserted }
}
