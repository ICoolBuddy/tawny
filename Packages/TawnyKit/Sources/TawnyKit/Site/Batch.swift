import Foundation

extension Post {
    /// There is a file the Watch can keep and show.
    public var canBeSaved: Bool { isAvailable && (kind != .video || mp4s.contains { $0.url != nil }) }

    /// A WebM whose picture the iPhone can show without converting it. VP8 it cannot.
    public var hasPlayableOriginal: Bool {
        guard ext == "webm", original.url != nil, let codec = originalVideo?.codec.lowercased() else { return false }
        return ["vp9", "vp09", "av1", "av01"].contains { codec.hasPrefix($0) }
    }

    /// The original has to be loaded as well, for its sound alone.
    public func needsOriginal(forSound wanted: Bool) -> Bool { wanted && ext == "webm" && hasSound && original.url != nil }
}

/// Posts to save in one go, in the order of their list.
public struct Batch: Sendable, Equatable {
    public private(set) var posts: [Post] = []
    /// Bytes to load, and bytes that stay on the Watch afterwards.
    public private(set) var load: Int64 = 0
    public private(set) var keep: Int64 = 0
    private var largest: Int64 = 0

    /// The first `count` of the list (all when nil), without those that are saved already.
    public init(_ list: [Post], first count: Int? = nil, saved: Set<Int>, originalSound: Bool) {
        for post in list.prefix(count ?? list.count) where post.canBeSaved && !saved.contains(post.id) {
            let file = Int64(post.kind == .video ? post.mp4s.first { $0.url != nil }?.size ?? 0 : post.size)
            let all = file + (post.needsOriginal(forSound: originalSound) ? Int64(post.size) : 0)
            posts.append(post)
            keep += file
            load += all
            largest = max(largest, all)
        }
    }

    /// While one post is worked on, its original and a second copy are there too. 500 MB stay free for the system.
    public func fits(free: Int64) -> Bool { keep + largest + 500_000_000 <= free }
}

/// Where a comic was left.
public struct Bookmark: Codable, Identifiable, Hashable, Sendable {
    /// The pool's number.
    public var id: Int
    public var title: String
    public var post: Int
    public var page: Int
    public var pages: Int
    /// Of the page, small.
    public var picture: URL?

    public init(id: Int, title: String, post: Int, page: Int, pages: Int, picture: URL? = nil) {
        self.picture = picture
        self.id = id
        self.title = title
        self.post = post
        self.page = page
        self.pages = pages
    }
}

extension [Bookmark] {
    /// The one read last comes first; very old ones go.
    public func with(_ new: Bookmark, most: Int = 60) -> [Bookmark] { Array(([new] + filter { $0.id != new.id }).prefix(most)) }
}
