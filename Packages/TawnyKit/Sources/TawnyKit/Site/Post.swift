import Foundation

public enum Rating: String, Codable, Sendable, CaseIterable { case safe = "s", questionable = "q", explicit = "e" }

/// A post in the site's current format (`mode=extended`).
public struct Post: Codable, Identifiable, Hashable, Sendable {
    public struct Picture: Codable, Hashable, Sendable {
        public var url: URL?
        public var width: Int
        public var height: Int
        /// The same picture in a form that is 40 % smaller.
        public var webp: URL?
    }

    public struct Video: Codable, Hashable, Sendable {
        public var url: URL?
        public var width: Int
        public var height: Int
        public var size: Int
        /// "vp9", "av01.0.00M.08", "avc1.4D401E" ...
        public var codec: String
    }

    public enum Kind: String, Codable, Sendable { case picture, gif, video, unsupported }

    public var id: Int
    public var createdAt: Date?
    public var ext: String
    public var size: Int
    public var duration: Double?
    public var original: Picture
    public var preview: Picture?
    public var sample: Picture?
    public var originalVideo: Video?
    /// The site's MP4s, the largest first.
    public var mp4s: [Video]
    public var rating: Rating
    /// By category: "artist", "character", "species", "general" ...
    public var tags: [String: [String]]
    public var score: Int
    /// The two parts of the score; `down` is negative or 0.
    public var up = 0
    public var down = 0
    /// There are translations on the picture.
    public var hasNotes = false
    public var uploaderName: String?
    public var favourites: Int
    public var isFavourite: Bool
    /// 1, 0 or -1.
    public var vote: Int
    public var comments: Int
    public var isDeleted: Bool
    public var description: String
    public var sources: [String]
    public var pools: [Int]
    public var parent: Int?
    public var children: [Int]
    public var uploader: Int?
    /// False: the site made no version for screens, and what it calls one is the original.
    public var hasSample: Bool?

    public var allTags: Set<String> { Set(tags.values.joined()) }
    public var artists: [String] {
        (tags["artist"] ?? []).filter { !["conditional_dnp", "sound_warning", "epilepsy_warning", "avoid_posting", "third-party_edit"].contains($0) }
    }
    public var hasSound: Bool { kind == .video && (tags["meta"] ?? []).contains("sound") }
    public var kind: Kind {
        switch ext {
        case "webm", "mp4": .video
        case "gif": .gif
        case "png", "jpg", "jpeg", "webp", "avif": .picture
        default: .unsupported
        }
    }
    /// False for deleted posts and for those only shown to members: the site sends no address.
    public var isAvailable: Bool { original.url != nil && kind != .unsupported }
    public var aspect: Double { original.height > 0 ? Double(original.width) / Double(original.height) : 1 }

    /// The largest MP4 whose shorter side is at most this; the smallest there is when all are larger.
    public func stream(shortSide: Int) -> Video? {
        let playable = mp4s.filter { $0.url != nil }
        return playable.first { min($0.width, $0.height) <= shortSide } ?? playable.last
    }
}

/// Posts are kept on the device. A version of the app that knows more about them has to read what an older one wrote, so only what a post cannot be without is required.
extension Post {
    private enum Key: String, CodingKey {
        case id, createdAt, ext, size, duration, original, preview, sample, originalVideo, mp4s, rating, tags, score, up, down, hasNotes, uploaderName, favourites, isFavourite, vote, comments, isDeleted
        case description, sources, pools, parent, children, uploader, hasSample
    }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        func read<T: Decodable>(_ key: Key, _ missing: T) -> T { (try? box.decode(T.self, forKey: key)) ?? missing }
        func maybe<T: Decodable>(_ key: Key) -> T? { try? box.decode(T.self, forKey: key) }
        self.init(id: try box.decode(Int.self, forKey: .id), createdAt: maybe(.createdAt), ext: try box.decode(String.self, forKey: .ext), size: read(.size, 0), duration: maybe(.duration),
                  original: try box.decode(Picture.self, forKey: .original), preview: maybe(.preview), sample: maybe(.sample), originalVideo: maybe(.originalVideo), mp4s: read(.mp4s, []),
                  rating: read(.rating, .explicit), tags: read(.tags, [:]), score: read(.score, 0), up: read(.up, 0), down: read(.down, 0), hasNotes: read(.hasNotes, false),
                  uploaderName: maybe(.uploaderName), favourites: read(.favourites, 0), isFavourite: read(.isFavourite, false), vote: read(.vote, 0), comments: read(.comments, 0),
                  isDeleted: read(.isDeleted, false), description: read(.description, ""), sources: read(.sources, []), pools: read(.pools, []), parent: maybe(.parent),
                  children: read(.children, []), uploader: maybe(.uploader), hasSample: maybe(.hasSample))
    }
}

/// What the site sends. Only a missing id or file block makes a post unreadable; the rest has a sensible empty value.
struct RawPost: Decodable {
    struct Files: Decodable {
        struct Meta: Decodable { var ext: String, size: Int?, duration: Double?, has_sample: Bool? }
        struct Image: Decodable {
            var width: Int?, height: Int?, url: URL?, jpg: URL?, webp: URL?
            var picture: Post.Picture? { width.flatMap { w in height.map { .init(url: url ?? jpg, width: w, height: $0, webp: webp) } } }
        }
        struct Movie: Decodable {
            var url: URL?, width: Int?, height: Int?, size: Int?, codec: String?
            var video: Post.Video? {
                guard let width, let height else { return nil }
                return .init(url: url, width: width, height: height, size: size ?? 0, codec: codec ?? "")
            }
        }
        struct Movies: Decodable {
            var original: Movie?
            var variants: Lenient<[String: Movie]>?
            var samples: Lenient<[String: Movie]>?
        }
        var meta: Meta
        var original: Image
        var preview: Lenient<Image>?
        var sample: Lenient<Image>?
        var video: Lenient<Movies>?
    }
    struct Stats: Decodable {
        struct Score: Decodable { var total: Int?, up: Int?, down: Int? }
        var score: Score?, fav_count: Int?, is_favorited: Bool?, vote: Int?, comment_count: Int?
    }
    struct Has: Decodable { var notes: Bool? }
    struct Flags: Decodable { var deleted: Bool? }
    struct Relations: Decodable { var parent_id: Int?, children: [Int]? }

    var id: Int
    var created_at: String?
    var files: Files
    var stats: Stats?
    var flags: Flags?
    var has: Lenient<Has>?
    var uploader_name: String?
    var relationships: Relations?
    var pools: [Int]?
    var rating: Rating
    var sources: [String]?
    var description: String?
    var tags: [String: [String]]
    var uploader_id: Int?

    var post: Post {
        let movies = files.video?.value
        let original = movies?.original?.video
        var mp4s = ((movies?.variants?.value ?? [:]).filter { $0.key == "mp4" }.map(\.value) + Array((movies?.samples?.value ?? [:]).values)).compactMap(\.video)
        // An MP4 that was uploaded as one is its own best version, if the system can play it.
        if files.meta.ext == "mp4", let original { mp4s.append(original) }
        mp4s = mp4s.filter { $0.codec.isEmpty || $0.codec.hasPrefix("avc") || $0.codec.hasPrefix("hvc") || $0.codec.hasPrefix("hev") }
            .sorted { ($0.width * $0.height, $0.size) > ($1.width * $1.height, $1.size) }
        return Post(id: id, createdAt: created_at.flatMap(SiteDate.parse), ext: files.meta.ext, size: files.meta.size ?? 0, duration: files.meta.duration,
                    original: files.original.picture ?? .init(url: files.original.url, width: 0, height: 0),
                    preview: files.preview?.value?.picture, sample: files.sample?.value?.picture, originalVideo: original, mp4s: mp4s, rating: rating, tags: tags,
                    score: stats?.score?.total ?? 0, up: stats?.score?.up ?? 0, down: stats?.score?.down ?? 0, hasNotes: has?.value?.notes ?? false, uploaderName: uploader_name,
                    favourites: stats?.fav_count ?? 0, isFavourite: stats?.is_favorited ?? false, vote: stats?.vote ?? 0,
                    comments: stats?.comment_count ?? 0, isDeleted: flags?.deleted ?? false, description: description ?? "", sources: sources ?? [],
                    pools: pools ?? [], parent: relationships?.parent_id, children: relationships?.children ?? [], uploader: uploader_id, hasSample: files.meta.has_sample)
    }
}

/// The site sends `[]` or `{}` where there is nothing: that is no error.
struct Lenient<Value: Decodable>: Decodable {
    var value: Value?
    init(from decoder: Decoder) { value = try? Value(from: decoder) }
}

enum SiteDate {
    static func parse(_ text: String) -> Date? {
        let whole = ISO8601DateFormatter()
        whole.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = whole.date(from: text) { return date }
        whole.formatOptions = .withInternetDateTime
        return whole.date(from: text)
    }
}
